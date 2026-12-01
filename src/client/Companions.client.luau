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

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config")) :: any
local Remotes = require(Shared:WaitForChild("Remotes"))

local Modules = script.Parent:WaitForChild("Modules")
local WorldAssets = require(Modules:WaitForChild("WorldAssets"))
local Settings = require(Modules:WaitForChild("Settings"))
local UIBus = require(Modules:WaitForChild("UIBus"))

local AssetModels = WorldAssets.get()

local DEFAULT_MAIN = Color3.fromRGB(150, 240, 230)
local DEFAULT_ACCENT = Color3.fromRGB(255, 220, 160)

local folder = Instance.new("Folder")
folder.Name = "AstreiaCompanions"
folder.Parent = Workspace

type Entry = {
	spirit: any?, -- AssetModels companion (Lumi)
	star: Model?, -- orbiting companion star
	starId: string?,
	phase: number,
}
local entries: { [Player]: Entry } = {}
local companionOverride: { [Player]: string? } = {}
local hasOverride: { [Player]: boolean } = {}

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
		id = if type(aura) == "string" then aura else nil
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
	if AssetModels and AssetModels.BuildStar then
		local ok, model = pcall(AssetModels.BuildStar, starId, { anchored = true, scale = 0.4 })
		if ok and model then
			model.Name = "CompanionStar_" .. starId
			model.Parent = folder
			return model
		end
	end
	-- Fallback: a small glowing orb with sparkles
	local model = Instance.new("Model")
	model.Name = "CompanionStar_" .. starId
	local orb = Instance.new("Part")
	orb.Name = "Core"
	orb.Shape = Enum.PartType.Ball
	orb.Material = Enum.Material.Neon
	orb.Color = star.AuraColor
	orb.Size = Vector3.one * 0.6
	orb.Anchored = true
	orb.CanCollide = false
	orb.CanQuery = false
	orb.CanTouch = false
	orb.CastShadow = false
	orb.Parent = model
	local light = Instance.new("PointLight")
	light.Color = star.AuraColor
	light.Range = 8
	light.Brightness = 1.2
	light.Parent = orb
	local sparkles = Instance.new("ParticleEmitter")
	sparkles.Color = ColorSequence.new(star.SecondaryColor)
	sparkles.LightEmission = 1
	sparkles.Size = NumberSequence.new(0.15, 0)
	sparkles.Rate = 8
	sparkles.Lifetime = NumberRange.new(0.6, 1)
	sparkles.Speed = NumberRange.new(0.3, 0.8)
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
		pcall(entry.spirit.Destroy)
	end
	if entry.star then
		entry.star:Destroy()
	end
end

local function createSpirit(player: Player, equippedStarId: string?): any?
	if not (AssetModels and AssetModels.CreateCompanion) then
		return nil
	end
	local main, accent = colorsFor(player)
	local ok, spirit = pcall(AssetModels.CreateCompanion, main, accent, folder, equippedStarId)
	if ok and spirit then
		spirit.Model.Name = "Companion_" .. player.Name
		return spirit
	end
	return nil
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
		entry.star:Destroy()
		entry.star = nil
	end
	entry.starId = id
	if id then
		entry.star = buildStar(id)
	end
	-- Recreate the companion model so per-star AstreiaCompanion_<StarId> assets
	-- mount/unmount automatically when EquippedCompanion changes.
	if entry.spirit then
		pcall(entry.spirit.Destroy)
		entry.spirit = nil
	end
	entry.spirit = createSpirit(player, id)
end

local function spawnFor(player: Player)
	remove(player)
	if not player.Character then
		return
	end
	local equippedStarId = companionId(player)
	local entry: Entry = {
		spirit = createSpirit(player, equippedStarId),
		star = if equippedStarId then buildStar(equippedStarId) else nil,
		starId = equippedStarId,
		phase = math.random() * math.pi * 2,
	}
	entries[player] = entry
end

local function watch(player: Player)
	player.CharacterAdded:Connect(function(character)
		character:WaitForChild("HumanoidRootPart", 10)
		if not player.Parent or player.Character ~= character then
			return
		end
		spawnFor(player)
	end)
	player.CharacterRemoving:Connect(function()
		remove(player)
	end)
	player:GetAttributeChangedSignal("EquippedAura"):Connect(function()
		local entry = entries[player]
		if entry and entry.spirit then
			entry.spirit.SetColors(colorsFor(player))
		end
	end)
	player:GetAttributeChangedSignal("EquippedCompanion"):Connect(function()
		hasOverride[player] = nil
		companionOverride[player] = nil
		refreshStar(player)
	end)
	local initialCharacter = player.Character
	if initialCharacter then
		task.spawn(function()
			initialCharacter:WaitForChild("HumanoidRootPart", 10)
			if not player.Parent or player.Character ~= initialCharacter then
				return
			end
			spawnFor(player)
		end)
	end
end

for _, player in Players:GetPlayers() do
	watch(player)
end
Players.PlayerAdded:Connect(watch)
Players.PlayerRemoving:Connect(function(player)
	remove(player)
	hasOverride[player] = nil
	companionOverride[player] = nil
end)

Remotes.GetEvent("PlayerCompanionChanged").OnClientEvent:Connect(function(payload: any)
	if type(payload) ~= "table" then
		return
	end
	local player = Players:GetPlayerByUserId(payload.userId)
	if player then
		hasOverride[player] = true
		companionOverride[player] = payload.companionStarId
		refreshStar(player)
	end
end)

-- Lumi cheers after a catch and droops after a miss (local player only).
UIBus.CatchFinished:Connect(function(caught: boolean)
	local entry = entries[Players.LocalPlayer]
	if entry and entry.spirit and entry.spirit.React then
		entry.spirit.React(if caught then "Happy" else "Sad")
	end
end)

RunService.RenderStepped:Connect(function(dt)
	local t = os.clock()
	local calm = Settings.reducedMotion()
	local clock = if calm then t * 0.4 else t
	for player, entry in entries do
		local character = player.Character
		local root = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
		if root then
			if entry.spirit then
				entry.spirit.Update(root.CFrame, dt, clock)
			end
			local star = entry.star
			if star then
				-- Orbit around Lumi if present, else around the right shoulder.
				local center = if entry.spirit
					then entry.spirit.Model:GetPivot().Position
					else (root.CFrame * CFrame.new(1.6, 1.8, 0.4)).Position
				local speed = if calm then 0.8 else 1.8
				local angle = clock * speed + entry.phase
				local radius = if entry.spirit then 1.6 else 1.2
				local pos = center + Vector3.new(math.cos(angle) * radius, math.sin(clock * 2.3) * 0.35, math.sin(angle) * radius)
				star:PivotTo(CFrame.new(pos) * CFrame.Angles(0, clock * 1.5, 0))
			end
		end
	end
end)
