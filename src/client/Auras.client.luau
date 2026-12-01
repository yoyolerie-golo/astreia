--!strict
--[[
	ASTREIA - Character auras (Phase 4)
	Draws every player's equipped aura locally (NetworkContract C2/C3):
	  - source of truth: Player attribute "EquippedAura" (StarId or nil),
	    plus the PlayerAuraChanged event for instant updates;
	  - re-applied on CharacterAdded.

	Intensity scales with Config rarity AuraTier (1..6):
	  tier 1-2 : soft rising motes + warm light
	  tier 3+  : orbiting wisps around the body
	  tier 4+  : wisps leave light trails
	  tier 5+  : third wisp, ground sparkles, stronger light
	  tier 6   : slow pulsing halo burst
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Types = require(Shared:WaitForChild("Types"))
local Remotes = require(Shared:WaitForChild("Remotes"))

local Modules = script.Parent:WaitForChild("Modules")
local UIUtil = require(Modules:WaitForChild("UIUtil"))
local Settings = require(Modules:WaitForChild("Settings"))
local WorldAssets = require(Modules:WaitForChild("WorldAssets"))

-- Richer per-star auras from src/world/AssetModels when it is replicated.
local worldHandles: { [Player]: any } = {}
task.spawn(WorldAssets.get)

local create = UIUtil.create

local FOLDER_NAME = "AstreiaAura"

type Orbiter = { a0: Attachment, a1: Attachment, phase: number }
type AuraState = {
	folder: Folder,
	root: BasePart,
	orbiters: { Orbiter },
	radius: number,
	speed: number,
	pulse: ParticleEmitter?,
	light: PointLight,
	baseBrightness: number,
}

local active: { [Player]: AuraState } = {}
local requested: { [Player]: string? } = {}

local function clear(player: Player)
	local handle = worldHandles[player]
	if handle then
		worldHandles[player] = nil
		pcall(handle.Destroy)
	end
	local state = active[player]
	if state then
		state.folder:Destroy()
		active[player] = nil
	end
	-- Attachments/emitters live under the root part; remove any leftovers.
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if root then
		for _, child in root:GetChildren() do
			if child:GetAttribute("AstreiaAura") then
				child:Destroy()
			end
		end
	end
end

local function tag(instance: Instance): Instance
	instance:SetAttribute("AstreiaAura", true)
	return instance
end

local function build(player: Player, starId: string)
	clear(player)

	local assetModels = WorldAssets.get()
	if assetModels and player.Character then
		local ok, handle = pcall(assetModels.AttachAura, player.Character, starId)
		if ok and handle then
			worldHandles[player] = handle
			return
		end
	end
	local star = Config.StarsById[starId :: any]
	if not star then
		return
	end
	local rarity = Config.RaritiesById[star.Rarity]
	local tier = if rarity then rarity.AuraTier else 1

	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not root then
		return
	end

	local folder: Folder = create("Folder", { Name = FOLDER_NAME, Parent = character })
	local colors = ColorSequence.new(star.AuraColor, star.SecondaryColor)

	-- Rising motes around the body
	local body = tag(create("Attachment", { Name = "AuraBody", Parent = root })) :: Attachment
	create("ParticleEmitter", {
		Name = "Motes",
		Color = colors,
		LightEmission = 1,
		LightInfluence = 0,
		Size = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0),
			NumberSequenceKeypoint.new(0.25, 0.18 + tier * 0.03),
			NumberSequenceKeypoint.new(1, 0),
		}),
		Transparency = NumberSequence.new(0.15, 1),
		Lifetime = NumberRange.new(1.2, 2.2),
		Rate = 5 + tier * 5,
		Speed = NumberRange.new(0.4, 1.2),
		SpreadAngle = Vector2.new(180, 180),
		Acceleration = Vector3.new(0, 1.6, 0),
		Drag = 1.5,
		Parent = body,
	})

	local light: PointLight = create("PointLight", {
		Name = "AuraLight",
		Color = star.AuraColor,
		Brightness = 0.5 + tier * 0.3,
		Range = 6 + tier * 2,
		Shadows = false,
		Parent = body,
	})

	-- Ground sparkles at the feet
	if tier >= 5 then
		local feet = tag(create("Attachment", { Name = "AuraFeet", Position = Vector3.new(0, -2.8, 0), Parent = root })) :: Attachment
		create("ParticleEmitter", {
			Name = "Ground",
			Color = colors,
			LightEmission = 1,
			LightInfluence = 0,
			Size = NumberSequence.new(0.25, 0),
			Transparency = NumberSequence.new(0, 1),
			Lifetime = NumberRange.new(0.6, 1.1),
			Rate = 18,
			Speed = NumberRange.new(2, 4),
			SpreadAngle = Vector2.new(5, 180),
			EmissionDirection = Enum.NormalId.Top,
			Acceleration = Vector3.new(0, -3, 0),
			Parent = feet,
		})
	end

	-- Pulsing halo (Mythic)
	local pulse: ParticleEmitter? = nil
	if tier >= 6 then
		pulse = create("ParticleEmitter", {
			Name = "Pulse",
			Color = ColorSequence.new(star.SecondaryColor),
			LightEmission = 1,
			LightInfluence = 0,
			Size = NumberSequence.new(0.5, 7),
			Transparency = NumberSequence.new(0.7, 1),
			Lifetime = NumberRange.new(0.9),
			Rate = 0,
			Speed = NumberRange.new(0),
			LockedToPart = true,
			Parent = body,
		})
	end

	-- Orbiting wisps
	local orbiters: { Orbiter } = {}
	if tier >= 3 then
		local count = if tier >= 5 then 3 else 2
		for i = 1, count do
			local a0 = tag(create("Attachment", { Name = "Wisp" .. i, Parent = root })) :: Attachment
			local a1 = tag(create("Attachment", { Name = "WispTail" .. i, Parent = root })) :: Attachment
			create("ParticleEmitter", {
				Name = "Wisp",
				Color = colors,
				LightEmission = 1,
				LightInfluence = 0,
				Size = NumberSequence.new(0.35, 0),
				Transparency = NumberSequence.new(0, 1),
				Lifetime = NumberRange.new(0.3, 0.5),
				Rate = 30,
				Speed = NumberRange.new(0),
				Parent = a0,
			})
			if tier >= 4 then
				create("Trail", {
					Name = "WispTrail",
					Attachment0 = a0,
					Attachment1 = a1,
					Color = colors,
					LightEmission = 1,
					LightInfluence = 0,
					Lifetime = 0.35,
					Transparency = NumberSequence.new(0.2, 1),
					WidthScale = NumberSequence.new(1, 0),
					FaceCamera = true,
					Parent = a0,
				})
			end
			table.insert(orbiters, { a0 = a0, a1 = a1, phase = (i - 1) / count * math.pi * 2 })
		end
	end

	active[player] = {
		folder = folder,
		root = root,
		orbiters = orbiters,
		radius = 2.4 + tier * 0.1,
		speed = 1.6 + tier * 0.15,
		pulse = pulse,
		light = light,
		baseBrightness = light.Brightness,
	}
end

local function apply(player: Player, starId: string?)
	requested[player] = starId
	if starId and player.Character then
		build(player, starId)
	else
		clear(player)
	end
end

local function attributeAura(player: Player): string?
	local value = player:GetAttribute("EquippedAura")
	return if type(value) == "string" and value ~= "" then value else nil
end

local function watchPlayer(player: Player)
	player:GetAttributeChangedSignal("EquippedAura"):Connect(function()
		apply(player, attributeAura(player))
	end)
	player.CharacterAdded:Connect(function(character)
		character:WaitForChild("HumanoidRootPart", 10)
		if not player.Parent or player.Character ~= character then
			return
		end
		apply(player, requested[player] or attributeAura(player))
	end)
	player.CharacterRemoving:Connect(function()
		local handle = worldHandles[player]
		if handle then
			worldHandles[player] = nil
			pcall(handle.Destroy)
		end
		active[player] = nil
	end)
	local initialCharacter = player.Character
	if initialCharacter then
		task.spawn(function()
			initialCharacter:WaitForChild("HumanoidRootPart", 10)
			if not player.Parent or player.Character ~= initialCharacter then
				return
			end
			apply(player, attributeAura(player))
		end)
	end
end

for _, player in Players:GetPlayers() do
	watchPlayer(player)
end
Players.PlayerAdded:Connect(watchPlayer)
Players.PlayerRemoving:Connect(function(player)
	clear(player)
	requested[player] = nil
end)

Remotes.GetEvent("PlayerAuraChanged").OnClientEvent:Connect(function(payload: Types.PlayerAuraChangedPayload)
	if type(payload) ~= "table" then
		return
	end
	local player = Players:GetPlayerByUserId(payload.userId)
	if player then
		apply(player, payload.auraStarId)
	end
end)

-- Orbit + pulse animation for every active aura.
local pulseTimer = 0
RunService.RenderStepped:Connect(function()
	local now = os.clock()
	for player, handle in worldHandles do
		if not player.Parent or not player.Character then
			worldHandles[player] = nil
			pcall(handle.Destroy)
		else
			handle.Update(now)
		end
	end
end)

RunService.RenderStepped:Connect(function(dt)
	local t = os.clock()
	pulseTimer += dt
	local doPulse = pulseTimer >= 1.6
	if doPulse then
		pulseTimer = 0
	end
	local calm = Settings.reducedMotion()

	for player, state in active do
		if not state.root.Parent then
			active[player] = nil
			continue
		end
		for i, orbiter in state.orbiters do
			local angle = t * state.speed + orbiter.phase
			local bob = math.sin(t * 2 + i) * 0.6
			local pos = Vector3.new(math.cos(angle) * state.radius, bob, math.sin(angle) * state.radius)
			orbiter.a0.Position = pos
			orbiter.a1.Position = pos + Vector3.new(0, 0.25, 0)
		end
		state.light.Brightness = state.baseBrightness * (0.85 + math.sin(t * 2.2) * 0.15)
		if doPulse and state.pulse and not calm then
			state.pulse:Emit(1)
		end
	end
end)
