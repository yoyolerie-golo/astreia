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
local TextChatService = game:GetService("TextChatService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Types = require(Shared:WaitForChild("Types"))
local Remotes = require(Shared:WaitForChild("Remotes"))

local Modules = script.Parent:WaitForChild("Modules")
local UIUtil = require(Modules:WaitForChild("UIUtil"))
local Toast = require(Modules:WaitForChild("Toast"))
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

-- Set by the server for /adminaura (admins only). A client that writes it on itself only changes its own screen.
local PREVIEW_ATTRIBUTE = "AstreiaAuraPreview"
local NOTE_ATTRIBUTE = "AstreiaAuraNote"
local localPlayer = Players.LocalPlayer
local ENTER_DISTANCE2 = 220 ^ 2
local EXIT_DISTANCE2 = 240 ^ 2
local SCAN_INTERVAL = 0.2
local REMOTE_LIMIT: { [AuraKit.Quality]: number } = { high = math.huge, medium = 6, low = 3 }

local create = UIUtil.create

local FOLDER_NAME = "AstreiaAura"

type Orbiter = { a0: Attachment, a1: Attachment?, phase: number }
type PlayerAura = {
	player: Player,
	requested: string?,
	id: string?,
	character: Model?,
	root: BasePart?,
	handle: AuraKit.Handle?,
	revision: number,
	quality: AuraKit.Quality?, -- Set when a build is dispatched; also records failed attempts.
	rankDistance2: number,
	playerConnections: { RBXScriptConnection },
	characterConnections: { RBXScriptConnection },
}
local states: { [Player]: PlayerAura } = {}
local candidates: { PlayerAura } = {}
local cursor, candidateCount = 1, 0
local dirty = true
local assetModels: any = nil
local assetsReady = false
task.spawn(function()
	assetModels = WorldAssets.get()
	assetsReady = true
	dirty = true
end)

local function clear(state: PlayerAura)
	state.revision += 1
	state.quality = nil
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

local function buildLegacy(character: Model, root: BasePart, starId: string, quality: AuraKit.Quality, isLocal: boolean): AuraKit.Handle?
	local star = Config.StarsById[starId :: any]
	if not star then
		return nil
	end
	local rarity = Config.RaritiesById[star.Rarity]
	local tier = if rarity then rarity.AuraTier else 1
	local low = quality == "low"
	local particleScale = if quality == "high" then 1 elseif low then 0.35 else 0.6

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
		Rate = (5 + tier * 5) * particleScale,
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
	if tier >= 5 and not low then
		local feet = tag(owned, create("Attachment", { Name = "AuraFeet", Position = Vector3.new(0, -2.8, 0), Parent = root })) :: Attachment
		create("ParticleEmitter", {
			Name = "Ground",
			Color = colors,
			LightEmission = 1,
			LightInfluence = 0,
			Size = NumberSequence.new(0.25, 0),
			Transparency = NumberSequence.new(0, 1),
			Lifetime = NumberRange.new(0.6, 1.1),
			Rate = 18 * particleScale,
			Speed = NumberRange.new(2, 4),
			SpreadAngle = Vector2.new(5, 180),
			EmissionDirection = Enum.NormalId.Top,
			Acceleration = Vector3.new(0, -3, 0),
			Parent = feet,
		})
	end

	-- Pulsing halo (Mythic)
	local pulse: ParticleEmitter? = nil
	if tier >= 6 and not low then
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
	if tier >= 3 and (not low or isLocal) then
		local count = if low then 1 elseif tier >= 5 then 3 else 2
		for i = 1, count do
			local a0 = tag(owned, create("Attachment", { Name = "Wisp" .. i, Parent = root })) :: Attachment
			local a1: Attachment? = nil
			create("ParticleEmitter", {
				Name = "Wisp",
				Color = colors,
				LightEmission = 1,
				LightInfluence = 0,
				Size = NumberSequence.new(0.35, 0),
				Transparency = NumberSequence.new(0, 1),
				Lifetime = NumberRange.new(0.3, 0.5),
				Rate = 30 * particleScale,
				Speed = NumberRange.new(0),
				Parent = a0,
			})
			if tier >= 4 and quality == "high" then
				a1 = tag(owned, create("Attachment", { Name = "WispTail" .. i, Parent = root })) :: Attachment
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
			if orbiter.a1 then
				orbiter.a1.Position = pos + Vector3.new(0, 0.25, 0)
			end
		end
		if not low or isLocal then
			light.Brightness = baseBrightness * (0.85 + math.sin(t * 2.2) * 0.15)
		end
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
	end, isLocal)
end

local function stringAttribute(player: Player, name: string): string?
	local value = player:GetAttribute(name)
	return if type(value) == "string" and value ~= "" then value else nil
end

local function refresh(player: Player, state: PlayerAura)
	local preview = stringAttribute(player, PREVIEW_ATTRIBUTE)
	local id = preview or state.requested
	local character = state.character
	local child = if character and character:IsDescendantOf(workspace) then character:FindFirstChild("HumanoidRootPart") else nil
	local root = if child and child:IsA("BasePart") then child else nil
	if state.id == id and state.root == root then
		return
	end
	state.id = id
	state.root = root
	clear(state)
	dirty = true
end

local function build(
	character: Model, root: BasePart, id: string, quality: AuraKit.Quality, isLocal: boolean
): AuraKit.Handle?
	local show = shows[id]
	if show then
		return show.build(character, { root = root, isLocal = isLocal })
	end
	if assetModels and quality == "high" then
		local ok, handle = pcall(assetModels.AttachAura, character, id)
		if ok and handle then
			return AuraKit.track(function(_, now)
				if root.Parent ~= character or not character:IsDescendantOf(workspace) then
					return
				end
				handle.Update(now)
			end, function()
				pcall(handle.Destroy)
			end)
		end
	end
	return buildLegacy(character, root, id, quality, isLocal)
end

local function eligibleDistance2(state: PlayerAura, eye: Vector3?, quality: AuraKit.Quality): number?
	local root, character = state.root, state.character
	if not root or not character or root.Parent ~= character or not character:IsDescendantOf(workspace) then
		return nil
	end
	if state.player == localPlayer then
		return 0
	end
	if not eye then
		return if quality == "high" then 0 else nil
	end
	local delta = root.Position - eye
	local distance2 = delta:Dot(delta)
	local limit = if quality == "high" then math.huge elseif state.quality then EXIT_DISTANCE2 else ENTER_DISTANCE2
	return if distance2 <= limit then distance2 else nil
end

local function nearestFirst(a: PlayerAura, b: PlayerAura): boolean
	if a.player == localPlayer or b.player == localPlayer then
		return a.player == localPlayer and b.player ~= localPlayer
	end
	if a.rankDistance2 == b.rankDistance2 then
		return a.player.UserId < b.player.UserId
	end
	return a.rankDistance2 < b.rankDistance2
end

local function rankCandidates(quality: AuraKit.Quality, eye: Vector3?)
	table.clear(candidates)
	for _, state in states do
		local id = state.id
		local distance2 = if id and (shows[id] or Config.StarsById[id :: any]) then eligibleDistance2(state, eye, quality) else nil
		if distance2 then
			-- Bias only the rank, not the range check. The score uses squared distance.
			state.rankDistance2 = if quality ~= "high" and state.handle then distance2 * 0.75 ^ 2 else distance2
			table.insert(candidates, state)
		elseif state.quality then
			clear(state)
		end
	end
	table.sort(candidates, nearestFirst)
	local limit = REMOTE_LIMIT[quality]
	if candidates[1] and candidates[1].player == localPlayer then
		limit += 1
	end
	candidateCount = math.min(#candidates, limit)
	for i = #candidates, candidateCount + 1, -1 do
		local state = candidates[i]
		if state.quality then
			clear(state)
		end
		candidates[i] = nil
	end
	cursor = 1
end

local function buildCandidate(state: PlayerAura, character: Model, root: BasePart, id: string, quality: AuraKit.Quality)
	clear(state)
	state.quality = quality
	local revision = state.revision
	local ok, handle = pcall(build, character, root, id, quality, state.player == localPlayer)
	if not ok then
		warn("[ASTREIA.Auras] " .. id .. ": " .. tostring(handle))
	elseif handle then
		if state.revision == revision and root.Parent == character and character:IsDescendantOf(workspace) then
			state.handle = handle
		else
			handle.Destroy()
		end
	end
end

local nextScan = 0
local rankedQuality: AuraKit.Quality? = nil
local building = false
RunService.RenderStepped:Connect(function()
	local now = os.clock()
	local quality = AuraKit.quality()
	if not dirty and quality == rankedQuality and now < nextScan and cursor > candidateCount then
		return
	end
	local camera = workspace.CurrentCamera
	local eye = if camera then camera.CFrame.Position else nil
	if dirty or quality ~= rankedQuality or now >= nextScan then
		dirty, rankedQuality, nextScan = false, quality, now + SCAN_INTERVAL
		rankCandidates(quality, eye)
	end
	if building and quality ~= "high" then
		return
	end
	while cursor <= candidateCount do
		local state = candidates[cursor]
		cursor += 1
		local id, character, root = state.id, state.character, state.root
		if not id or not character or not root or state.quality == quality then
			continue
		end
		if quality == "high" and not shows[id] and not assetsReady then
			continue
		end
		if not eligibleDistance2(state, eye, quality) then
			if state.quality then
				clear(state)
			end
			continue
		end
		if quality == "high" then
			-- A yielding mesh load must not block other desktop auras from mounting.
			task.spawn(buildCandidate, state, character, root, id, quality)
		else
			-- One phone build per render frame, ordered local first, then by rank.
			building = true
			buildCandidate(state, character, root, id, quality)
			building = false
			break
		end
	end
end)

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
		table.insert(state.characterConnections, character.AncestryChanged:Connect(function()
			if state.character == character then
				refresh(player, state)
			end
		end))
	else
		state.root = nil
		clear(state)
	end
	refresh(player, state)
end

local function watchPlayer(player: Player)
	local state: PlayerAura = {
		player = player,
		rankDistance2 = 0,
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
	table.insert(connections, player:GetAttributeChangedSignal(PREVIEW_ATTRIBUTE):Connect(function()
		refresh(player, state)
	end))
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

-- /adminaura answers with a toast and a chat line: the server writes "<counter>|<text>" on the admin's own Player.
localPlayer:GetAttributeChangedSignal(NOTE_ATTRIBUTE):Connect(function()
	local note = stringAttribute(localPlayer, NOTE_ATTRIBUTE)
	local text = if note then string.match(note, "^%d+|(.+)$") else nil
	local channels = TextChatService:FindFirstChild("TextChannels")
	local general = if channels then channels:FindFirstChild("RBXGeneral") else nil
	if not text then
		return
	end
	for _, id in string.split(text, " ") do
		local show = shows[id]
		if show then
			text = (string.gsub(text, id, show.Name .. " (" .. id .. ")", 1))
		end
	end
	-- The list is too long for a toast: it goes to the chat only.
	if #text <= 90 then
		Toast.show(text, "Info", 4)
	else
		Toast.show("Liste des auras envoyée dans le chat", "Info", 4)
	end
	if general and general:IsA("TextChannel") then
		general:DisplaySystemMessage("[Auras] " .. text)
	end
end)

for _, player in Players:GetPlayers() do
	watchPlayer(player)
end
Players.PlayerAdded:Connect(watchPlayer)
Players.PlayerRemoving:Connect(function(player)
	local state = states[player]
	if state then
		states[player] = nil
		dirty = true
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
