--!strict
--[[
	ASTREIA - Character auras (Phase 4)
	Draws every player's equipped aura locally (NetworkContract C2/C3):
	  - source of truth: Player attribute "EquippedAura" (StarId or nil),
	    plus the PlayerAuraChanged event for instant updates;
	  - re-applied on CharacterAdded.

	AuraShows modules take precedence. Other auras scale with Config AuraTier (1..6):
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
local WorldAssets = require(Modules:WaitForChild("WorldAssets"))
local AuraKit = require(script.Parent.Modules.AuraKit)

type Show = {
	Id: string,
	Name: string,
	Tier: number,
	build: (Model, AuraKit.Context) -> AuraKit.Handle,
}

local shows: { [string]: Show } = {}
for _, module in Modules:WaitForChild("AuraShows"):GetChildren() do
	if module:IsA("ModuleScript") then
		local ok, result = pcall(require, module)
		if ok then
			local show: Show = result
			shows[show.Id] = show
		else
			warn("[ASTREIA.Auras] " .. module.Name .. ": " .. tostring(result))
		end
	end
end

local PREVIEW_ATTRIBUTE = "AstreiaAuraPreview"
local IN_STUDIO = RunService:IsStudio()
local localPlayer = Players.LocalPlayer

task.spawn(WorldAssets.get)

local create = UIUtil.create

local FOLDER_NAME = "AstreiaAura"

type Orbiter = { a0: Attachment, a1: Attachment, phase: number }
type PlayerAura = {
	requested: string?,
	id: string?,
	character: Model?,
	root: BasePart?,
	handle: AuraKit.Handle?,
	revision: number,
	playerConnections: { RBXScriptConnection },
	characterConnections: { RBXScriptConnection },
}
local states: { [Player]: PlayerAura } = {}

local function clear(state: PlayerAura)
	state.revision += 1
	local handle = state.handle
	state.handle = nil
	if handle then
		pcall(handle.Destroy)
	end
end

local function tag(owned: { Instance }, instance: Instance): Instance
	table.insert(owned, instance)
	instance:SetAttribute("AstreiaAura", true)
	return instance
end

local function buildLegacy(character: Model, root: BasePart, starId: string): AuraKit.Handle?
	local star = Config.StarsById[starId :: any]
	if not star then
		return nil
	end
	local rarity = Config.RaritiesById[star.Rarity]
	local tier = if rarity then rarity.AuraTier else 1

	local folder: Folder = create("Folder", { Name = FOLDER_NAME, Parent = character })
	local owned: { Instance } = { folder }
	local colors = ColorSequence.new(star.AuraColor, star.SecondaryColor)

	-- Rising motes around the body
	local body = tag(owned, create("Attachment", { Name = "AuraBody", Parent = root })) :: Attachment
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
		local feet = tag(owned, create("Attachment", { Name = "AuraFeet", Position = Vector3.new(0, -2.8, 0), Parent = root })) :: Attachment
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
			local a0 = tag(owned, create("Attachment", { Name = "Wisp" .. i, Parent = root })) :: Attachment
			local a1 = tag(owned, create("Attachment", { Name = "WispTail" .. i, Parent = root })) :: Attachment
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

	local radius = 2.4 + tier * 0.1
	local speed = 1.6 + tier * 0.15
	local baseBrightness = light.Brightness
	local nextPulse = os.clock() + 1.6
	return AuraKit.track(function(_, t, _, calm)
		if not root.Parent then
			return
		end
		for i, orbiter in orbiters do
			local angle = t * speed + orbiter.phase
			local bob = math.sin(t * 2 + i) * 0.6
			local pos = Vector3.new(math.cos(angle) * radius, bob, math.sin(angle) * radius)
			orbiter.a0.Position = pos
			orbiter.a1.Position = pos + Vector3.new(0, 0.25, 0)
		end
		light.Brightness = baseBrightness * (0.85 + math.sin(t * 2.2) * 0.15)
		if pulse and t >= nextPulse then
			nextPulse = t + 1.6
			if not calm then
				pulse:Emit(1)
			end
		end
	end, function()
		for _, instance in owned do
			instance:Destroy()
		end
	end)
end

local function stringAttribute(player: Player, name: string): string?
	local value = player:GetAttribute(name)
	return if type(value) == "string" and value ~= "" then value else nil
end

local function refresh(player: Player, state: PlayerAura)
	local preview = if IN_STUDIO then stringAttribute(player, PREVIEW_ATTRIBUTE) else nil
	local id = preview or state.requested
	local character = state.character
	local child = character and character:FindFirstChild("HumanoidRootPart")
	local root = if child and child:IsA("BasePart") then child else nil
	if state.id == id and state.root == root then
		return
	end
	state.id = id
	state.root = root
	clear(state)
	if not id or not character or not root then
		return
	end
	if not player.Parent or player.Character ~= character then
		return
	end
	local show = shows[id]
	if show then
		state.handle = show.build(character, { root = root, isLocal = player == localPlayer })
		return
	end

	-- WorldAssets may yield while the equip, preview, or character changes.
	local revision = state.revision
	task.spawn(function()
		local assetModels = WorldAssets.get()
		if state.revision ~= revision or not player.Parent or player.Character ~= character or root.Parent ~= character then
			return
		end
		if assetModels then
			local ok, handle = pcall(assetModels.AttachAura, character, id)
			if ok and handle then
				state.handle = AuraKit.track(function(_, now)
					if not player.Parent or player.Character ~= character or root.Parent ~= character then
						clear(state)
						return
					end
					handle.Update(now)
				end, function()
					pcall(handle.Destroy)
				end)
				return
			end
		end
		state.handle = buildLegacy(character, root, id)
	end)
end

local function disconnect(connections: { RBXScriptConnection })
	for _, connection in connections do
		connection:Disconnect()
	end
	table.clear(connections)
end

local function watchCharacter(player: Player, state: PlayerAura, character: Model?)
	disconnect(state.characterConnections)
	state.character = character
	if character then
		local function rootChanged(child: Instance)
			if child.Name == "HumanoidRootPart" and state.character == character then
				refresh(player, state)
			end
		end
		table.insert(state.characterConnections, character.ChildAdded:Connect(rootChanged))
		table.insert(state.characterConnections, character.ChildRemoved:Connect(rootChanged))
	else
		state.root = nil
		clear(state)
	end
	refresh(player, state)
end

local function watchPlayer(player: Player)
	local state: PlayerAura = {
		requested = stringAttribute(player, "EquippedAura"),
		revision = 0,
		playerConnections = {},
		characterConnections = {},
	}
	states[player] = state
	local connections = state.playerConnections
	table.insert(connections, player:GetAttributeChangedSignal("EquippedAura"):Connect(function()
		state.requested = stringAttribute(player, "EquippedAura")
		refresh(player, state)
	end))
	if IN_STUDIO then
		table.insert(connections, player:GetAttributeChangedSignal(PREVIEW_ATTRIBUTE):Connect(function()
			refresh(player, state)
		end))
	end
	table.insert(connections, player.CharacterAdded:Connect(function(character)
		watchCharacter(player, state, character)
	end))
	table.insert(connections, player.CharacterRemoving:Connect(function(character)
		if state.character == character then
			watchCharacter(player, state, nil)
		end
	end))
	watchCharacter(player, state, player.Character)
end

for _, player in Players:GetPlayers() do
	watchPlayer(player)
end
Players.PlayerAdded:Connect(watchPlayer)
Players.PlayerRemoving:Connect(function(player)
	local state = states[player]
	if state then
		states[player] = nil
		disconnect(state.playerConnections)
		disconnect(state.characterConnections)
		clear(state)
	end
end)

Remotes.GetEvent("PlayerAuraChanged").OnClientEvent:Connect(function(payload: Types.PlayerAuraChangedPayload)
	if type(payload) ~= "table" then
		return
	end
	local player = Players:GetPlayerByUserId(payload.userId)
	local state = player and states[player]
	if player and state then
		state.requested = payload.auraStarId
		refresh(player, state)
	end
end)
