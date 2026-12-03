--!strict
--[[
	ASTREIA - Companions (client)
	Two layers, all local visuals:
	  - Lumi, the spirit pet (src/world AssetModels.CreateCompanion), follows
	    every player. Tinted with the equipped companion star (V2
	    EquippedCompanion), else the equipped aura, else soft turquoise.
	  - V2 orbital companion star (RequestEquipCompanion): the chosen star
	    orbits the player's shoulder (around Lumi when present). Uses the 3D
	    star model when AssetModels is replicated, else a glowing orb.
	Sources: Player attributes EquippedCompanion / EquippedAura,
	PlayerCompanionChanged (instant), GetSocialRoster is not needed since the
	attributes replicate.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared", 15)
if not Shared then
	return
end
local ConfigModule = Shared:WaitForChild("Config", 15)
local RemotesModule = Shared:WaitForChild("Remotes", 15)
if not ConfigModule or not RemotesModule then
	return
end
local Config = require(ConfigModule) :: any
local Remotes = require(RemotesModule)

local ScriptParent = script.Parent
local Modules = if ScriptParent then ScriptParent:WaitForChild("Modules", 15) else nil
if not Modules then
	return
end
local WorldAssetsModule = Modules:WaitForChild("WorldAssets", 15)
local SettingsModule = Modules:WaitForChild("Settings", 15)
local UIBusModule = Modules:WaitForChild("UIBus", 15)
if not WorldAssetsModule or not SettingsModule or not UIBusModule then
	return
end
local WorldAssets = require(WorldAssetsModule)
local Settings = require(SettingsModule)
local UIBus = require(UIBusModule)

local AssetModels = WorldAssets.get()

-- Effect budget shared with the auras (AstreiaAuraQuality forces a tier); the sculpted Lumi follows it.
local AuraKitModule = Modules:FindFirstChild("AuraKit")
local auraKitOk, AuraKit = false, nil :: any
if AuraKitModule and AuraKitModule:IsA("ModuleScript") then
	auraKitOk, AuraKit = pcall(require, AuraKitModule)
end
local function effectQuality(): string
	if auraKitOk and type(AuraKit) == "table" and type(AuraKit.quality) == "function" then
		local ok, quality = pcall(AuraKit.quality)
		if ok and type(quality) == "string" then
			return quality
		end
	end
	return "high"
end

local DEFAULT_MAIN = Color3.fromRGB(150, 240, 230)
local DEFAULT_ACCENT = Color3.fromRGB(255, 220, 160)
local TEX_SPARKLE = "rbxassetid://117030931093084"
local FAR_DETAIL_DISTANCE = 95
local FAR_DETAIL_DISTANCE_SQ = FAR_DETAIL_DISTANCE * FAR_DETAIL_DISTANCE
local FAR_UPDATE_INTERVAL = 0.1

local folder = Instance.new("Folder")
folder.Name = "AstreiaCompanions"
folder.Parent = Workspace

type Entry = {
	spirit: any?, -- AssetModels companion (Lumi)
	star: Model?, -- orbiting companion star
	starId: string?,
	phase: number,
	lastFarUpdate: number,
	quality: string?, -- last tier given to `spirit`
	qualitySpirit: any?,
}
local entries: { [Player]: Entry } = {}
local companionOverride: { [Player]: string? } = {}
local hasOverride: { [Player]: boolean } = {}
local playerConnections: { [Player]: { RBXScriptConnection } } = {}
local globalConnections: { RBXScriptConnection } = {}

local function destroyInstanceSafe(inst: Instance?)
	if inst then
		pcall(function()
			inst:Destroy()
		end)
	end
end

local function destroySpiritSafe(spirit: any?)
	if type(spirit) ~= "table" then
		return
	end
	if type(spirit.Destroy) == "function" then
		pcall(spirit.Destroy)
	end
	local model = spirit.Model
	if typeof(model) == "Instance" and model.Parent ~= nil then
		destroyInstanceSafe(model)
	end
end

local function companionId(player: Player): string?
	if hasOverride[player] then
		return companionOverride[player]
	end
	local value = player:GetAttribute("EquippedCompanion")
	return if type(value) == "string" and value ~= "" then value else nil
end

local function colorsFor(player: Player): (Color3, Color3)
	local id = companionId(player)
	if not id then
		local aura = player:GetAttribute("EquippedAura")
		id = if type(aura) == "string" and aura ~= "" then aura else nil
	end
	local star = id and Config.StarsById[id]
	if star then
		return star.AuraColor, star.SecondaryColor
	end
	return DEFAULT_MAIN, DEFAULT_ACCENT
end

local function buildStar(starId: string): Model?
	local star = Config.StarsById[starId]
	if not star then
		return nil
	end
	if AssetModels and type(AssetModels.BuildStar) == "function" then
		local ok, model = pcall(AssetModels.BuildStar, starId, { anchored = true, scale = 0.4 })
		if ok and typeof(model) == "Instance" and model:IsA("Model") then
			model.Name = "CompanionStar_" .. starId
			-- Keep companion star light cozy and moderate; ensure no soap-bubble parts remain.
			for _, desc in model:GetDescendants() do
				if desc:IsA("PointLight") then
					desc.Brightness = math.min(desc.Brightness, 0.65)
					desc.Range = math.min(desc.Range, 5)
					desc.Shadows = false
				elseif desc:IsA("BasePart") and desc.Material == Enum.Material.ForceField then
					desc:Destroy()
				end
			end
			model.Parent = folder
			return model
		elseif ok and typeof(model) == "Instance" then
			destroyInstanceSafe(model)
		end
	end
	-- Fallback: a small glowing orb with fine stardust sparkles (no soap bubble)
	local model = Instance.new("Model")
	model.Name = "CompanionStar_" .. starId
	local orb = Instance.new("Part")
	orb.Name = "Core"
	orb.Shape = Enum.PartType.Ball
	orb.Material = Enum.Material.Neon
	orb.Color = star.AuraColor
	orb.Size = Vector3.one * 0.52
	orb.Anchored = true
	orb.CanCollide = false
	orb.CanQuery = false
	orb.CanTouch = false
	orb.CastShadow = false
	orb.Massless = true
	orb.Parent = model
	local light = Instance.new("PointLight")
	light.Color = star.AuraColor
	light.Range = 5
	light.Brightness = 0.65
	light.Shadows = false
	light.Parent = orb
	local sparkles = Instance.new("ParticleEmitter")
	sparkles.Texture = TEX_SPARKLE
	sparkles.Color = ColorSequence.new(star.SecondaryColor)
	sparkles.LightEmission = 1
	sparkles.LightInfluence = 0
	sparkles.Size = NumberSequence.new(0.14, 0)
	sparkles.Rate = 6
	sparkles.Lifetime = NumberRange.new(0.6, 1)
	sparkles.Speed = NumberRange.new(0.25, 0.65)
	sparkles.SpreadAngle = Vector2.new(180, 180)
	sparkles.Parent = orb
	model.PrimaryPart = orb
	model.Parent = folder
	return model
end

local function remove(player: Player)
	local entry = entries[player]
	if not entry then
		return
	end
	entries[player] = nil
	if entry.spirit then
		destroySpiritSafe(entry.spirit)
	end
	if entry.star then
		destroyInstanceSafe(entry.star)
	end
end

local function disconnectPlayer(player: Player)
	local conns = playerConnections[player]
	if conns then
		playerConnections[player] = nil
		for _, conn in conns do
			if conn.Connected then
				conn:Disconnect()
			end
		end
	end
end

local function createSpirit(player: Player, equippedStarId: string?): any?
	if not (AssetModels and type(AssetModels.CreateCompanion) == "function") then
		return nil
	end
	local main, accent = colorsFor(player)
	local ok, spirit = pcall(AssetModels.CreateCompanion, main, accent, folder, equippedStarId)
	if not ok or type(spirit) ~= "table" then
		return nil
	end
	local spiritModel = spirit.Model
	if typeof(spiritModel) ~= "Instance" or not spiritModel:IsA("Model") or type(spirit.Update) ~= "function" then
		destroySpiritSafe(spirit)
		return nil
	end
	local nameOk = pcall(function()
		spiritModel.Name = "Companion_" .. player.Name
	end)
	if not nameOk then
		destroySpiritSafe(spirit)
		return nil
	end
	return spirit
end

local function refreshStar(player: Player)
	local entry = entries[player]
	if not entry then
		return
	end
	local id = companionId(player)
	if id == entry.starId then
		return
	end
	if entry.star then
		destroyInstanceSafe(entry.star)
		entry.star = nil
	end
	entry.starId = id
	if id then
		entry.star = buildStar(id)
	end
	-- Recreate the companion model so per-star AstreiaCompanion_<StarId> assets
	-- mount/unmount automatically when EquippedCompanion changes.
	if entry.spirit then
		destroySpiritSafe(entry.spirit)
		entry.spirit = nil
	end
	entry.spirit = createSpirit(player, id)
end

local function spawnFor(player: Player)
	remove(player)
	if player.Parent ~= Players or not player.Character then
		return
	end
	local equippedStarId = companionId(player)
	local entry: Entry = {
		spirit = createSpirit(player, equippedStarId),
		star = if equippedStarId then buildStar(equippedStarId) else nil,
		starId = equippedStarId,
		phase = math.random() * math.pi * 2,
		lastFarUpdate = 0,
	}
	entries[player] = entry
end

local function watchCharacter(player: Player, character: Model)
	local root = character:WaitForChild("HumanoidRootPart", 10)
	if not root or player.Parent ~= Players or player.Character ~= character then
		return
	end
	spawnFor(player)
end

local function watch(player: Player)
	if playerConnections[player] then
		return
	end
	local conns: { RBXScriptConnection } = {}
	playerConnections[player] = conns

	table.insert(conns, player.CharacterAdded:Connect(function(character)
		watchCharacter(player, character)
	end))
	table.insert(conns, player.CharacterRemoving:Connect(function(character)
		if player.Character == nil or player.Character == character then
			remove(player)
		end
	end))
	table.insert(conns, player:GetAttributeChangedSignal("EquippedAura"):Connect(function()
		local entry = entries[player]
		if entry and entry.spirit and type(entry.spirit.SetColors) == "function" then
			local main, accent = colorsFor(player)
			pcall(entry.spirit.SetColors, main, accent)
		end
	end))
	table.insert(conns, player:GetAttributeChangedSignal("EquippedCompanion"):Connect(function()
		hasOverride[player] = nil
		companionOverride[player] = nil
		refreshStar(player)
	end))

	local initialCharacter = player.Character
	if initialCharacter then
		task.spawn(watchCharacter, player, initialCharacter)
	end
end

for _, player in Players:GetPlayers() do
	watch(player)
end
table.insert(globalConnections, Players.PlayerAdded:Connect(watch))
table.insert(globalConnections, Players.PlayerRemoving:Connect(function(player)
	disconnectPlayer(player)
	remove(player)
	hasOverride[player] = nil
	companionOverride[player] = nil
end))

table.insert(globalConnections, Remotes.GetEvent("PlayerCompanionChanged").OnClientEvent:Connect(function(payload: any)
	if type(payload) ~= "table" or type(payload.userId) ~= "number" then
		return
	end
	local player = Players:GetPlayerByUserId(payload.userId)
	if player and player.Parent == Players then
		local newId: string? = if type(payload.companionStarId) == "string" and payload.companionStarId ~= ""
			then payload.companionStarId
			else nil
		hasOverride[player] = true
		companionOverride[player] = newId
		refreshStar(player)
	end
end))

-- Lumi cheers after a catch and droops after a miss (local player only).
local catchFinishedConn = UIBus.CatchFinished:Connect(function(caught: boolean)
	local entry = entries[Players.LocalPlayer]
	if entry and entry.spirit and type(entry.spirit.React) == "function" then
		pcall(entry.spirit.React, if caught then "Happy" else "Sad")
	end
end)

table.insert(globalConnections, RunService.RenderStepped:Connect(function(dt)
	local t = os.clock()
	local calm = Settings.reducedMotion()
	local clock = if calm then t * 0.4 else t
	local camera = Workspace.CurrentCamera
	local camPos: Vector3? = if camera then camera.CFrame.Position else nil
	local localPlayer = Players.LocalPlayer
	local quality = effectQuality()
	for player, entry in entries do
		local character = player.Character
		local rootInst = if character then character:FindFirstChild("HumanoidRootPart") else nil
		if rootInst and rootInst:IsA("BasePart") then
			local rootCFrame = rootInst.CFrame
			local isFar = false
			if player ~= localPlayer and camPos then
				local diff = rootCFrame.Position - camPos
				isFar = (diff.X * diff.X + diff.Y * diff.Y + diff.Z * diff.Z) > FAR_DETAIL_DISTANCE_SQ
			end

			local effectiveDt = dt
			if isFar then
				if (t - entry.lastFarUpdate) < FAR_UPDATE_INTERVAL then
					continue
				end
				effectiveDt = math.min(t - entry.lastFarUpdate, 0.25)
				entry.lastFarUpdate = t
			end

			local spiritCenter: Vector3? = nil
			local spirit = entry.spirit
			if spirit then
				local spiritModel = spirit.Model
				if typeof(spiritModel) ~= "Instance" or spiritModel.Parent == nil or type(spirit.Update) ~= "function" then
					destroySpiritSafe(spirit)
					entry.spirit = nil
				else
					if type(spirit.SetQuality) == "function" and (entry.quality ~= quality or entry.qualitySpirit ~= spirit) then
						entry.quality, entry.qualitySpirit = quality, spirit
						pcall(spirit.SetQuality, quality)
					end
					local okUpdate = pcall(spirit.Update, rootCFrame, effectiveDt, clock, isFar)
					if okUpdate then
						local okPivot, pivotCf = pcall(function(): CFrame
							return (spiritModel :: Model):GetPivot()
						end)
						if okPivot and typeof(pivotCf) == "CFrame" then
							spiritCenter = pivotCf.Position
						end
					else
						destroySpiritSafe(spirit)
						entry.spirit = nil
					end
				end
			end

			local star = entry.star
			if star then
				if star.Parent == nil then
					entry.star = nil
				else
					-- Orbit around Lumi if present, else around the right shoulder.
					local center = spiritCenter or (rootCFrame * CFrame.new(1.6, 1.8, 0.4)).Position
					local speed = if calm then 0.8 else 1.8
					local angle = clock * speed + entry.phase
					local radius = if spiritCenter then 2.45 else 1.2
					local yLift = if spiritCenter then 0.35 else 0
					local pos = center + Vector3.new(math.cos(angle) * radius, yLift + math.sin(clock * 2.1) * 0.35, math.sin(angle) * radius)
					pcall(star.PivotTo, star, CFrame.new(pos) * CFrame.Angles(0, clock * 1.5, 0))
				end
			end
		end
	end
end))

script.Destroying:Connect(function()
	if catchFinishedConn.Connected then
		catchFinishedConn:Disconnect()
	end
	for _, conn in globalConnections do
		if conn.Connected then
			conn:Disconnect()
		end
	end
	table.clear(globalConnections)
	for player in playerConnections do
		disconnectPlayer(player)
	end
	for player in entries do
		remove(player)
	end
	table.clear(hasOverride)
	table.clear(companionOverride)
	destroyInstanceSafe(folder)
end)
