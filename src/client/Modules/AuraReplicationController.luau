--!strict
--[[
	ASTREIA - Celestial & Star Aura 3D Replication Controller (Phase 1)
	Single client owner for mounting 3D auras onto player characters (and
	reusable 3D models such as Phase 3 Hub Podium mannequins).

	Display priority (strictly one aura per character, NetworkContract Domain Q / C):
	  1. Player attribute "AstreiaAuraPreview" (admin /adminaura test bench)
	  2. Local wardrobe preview                (localPlayer only, via SetLocalPreview)
	  3. Player attribute "EquippedAuraId"     (replicated Celestial Aura, validated via AuraConfig & AuraShows)
	  4. Player attribute "EquippedAura"       (legacy Domain C star aura + PlayerAuraChanged event)

	Features:
	  - Connects all 7 sculpted 3D models in Modules/AuraShows via AuraKit without replacement.
	  - Full multiplayer lifecycle: existing players on join, PlayerAdded, PlayerRemoving,
	    CharacterAdded/Removing, late HumanoidRootPart arrival, rapid aura switches (revision guard),
	    orphan "AstreiaAura" / "AstreiaAura_*" folder purge, and clean Destroy().
	  - Respects all 3 AuraKit quality tiers ("high", "medium", "low") + "auto" (nil override),
	    distance-ranked scheduler with hysteresis, and 1 build/frame throttling on mobile tiers.
	  - Photo Mode ("Carte Postale") safe: auras stay visible and camera-tracking while orbiting.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local AuraConfig = require(Shared:WaitForChild("AuraConfig"))
local Types = require(Shared:WaitForChild("Types"))
local Remotes = require(Shared:WaitForChild("Remotes"))

local UIUtil = require(script.Parent.UIUtil)
local WorldAssets = require(script.Parent.WorldAssets)
local AuraKit = require(script.Parent.AuraKit)
local UIBus = require(script.Parent.UIBus)
local Signal = require(script.Parent.Signal)

export type Stats = {
	trackedPlayers: number,
	mountedHandles: number,
	mountedRemotes: number,
	localMounted: boolean,
	attachedModels: number,
	activeCandidates: number,
	activeConnections: number,
	quality: AuraKit.Quality,
	remoteLimit: number,
	enterDistance: number,
	exitDistance: number,
	scanInterval: number,
}

type QualityBudget = {
	enterDistance: number,
	exitDistance: number,
	enterDistance2: number,
	exitDistance2: number,
	remoteLimit: number,
	scanInterval: number,
}

type Show = {
	Id: string,
	Name: string,
	Tier: number,
	build: (Model, AuraKit.Context) -> AuraKit.Handle,
}

type Orbiter = {
	a0: Attachment,
	a1: Attachment?,
	phase: number,
}

type PlayerAura = {
	player: Player,
	legacyRequested: string?,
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

local PREVIEW_ATTRIBUTE = "AstreiaAuraPreview"
local CELESTIAL_AURA_ATTRIBUTE = "EquippedAuraId"
local LEGACY_AURA_ATTRIBUTE = "EquippedAura"
local MOMENT_ATTRIBUTE = "AstreiaAuraMoment"
local QUALITY_ATTRIBUTE = "AstreiaAuraQuality"
local PHOTO_MODE_ATTRIBUTE = "AstreiaPhotoMode"

local LEGACY_FOLDER_NAME = "AstreiaAura"
local SHOW_FOLDER_PREFIX = "AstreiaAura_"
local LEGACY_TAG_ATTRIBUTE = "AstreiaAura"

local QUALITY_BUDGETS: { [AuraKit.Quality]: QualityBudget } = {
	-- Windows / PC: no artificial range or remote cap so the full hub spectacle shines.
	high = {
		enterDistance = math.huge,
		exitDistance = math.huge,
		enterDistance2 = math.huge,
		exitDistance2 = math.huge,
		remoteLimit = math.huge,
		scanInterval = 0.2,
	},
	-- Mid-range mobile / tablet: balanced distance hysteresis and 5 closest remotes.
	medium = {
		enterDistance = 160,
		exitDistance = 180,
		enterDistance2 = 160 ^ 2,
		exitDistance2 = 180 ^ 2,
		remoteLimit = 5,
		scanInterval = 0.25,
	},
	-- Entry / mid-range phone: tight mobile fill-rate budget (local player + 2 closest remotes).
	low = {
		enterDistance = 115,
		exitDistance = 135,
		enterDistance2 = 115 ^ 2,
		exitDistance2 = 135 ^ 2,
		remoteLimit = 2,
		scanInterval = 0.35,
	},
}

local localPlayer = Players.LocalPlayer
local create = UIUtil.create
local starsById: { [string]: Types.StarConfig } = Config.StarsById :: any
local raritiesById: { [string]: Types.RarityConfig } = Config.RaritiesById :: any

-- Load all 7 sculpted AuraShows modules once.
local shows: { [string]: Show } = {}
local orderedShowIds: { string } = {}

do
	local modulesParent = script.Parent :: Instance
	local auraShowsFolder = modulesParent:WaitForChild("AuraShows")
	for _, module in auraShowsFolder:GetChildren() do
		if module:IsA("ModuleScript") then
			local ok, result = pcall(require, module)
			if ok and type(result) == "table" and type(result.Id) == "string" and type(result.build) == "function" then
				local show: Show = result
				shows[show.Id] = show
				table.insert(orderedShowIds, show.Id)
			else
				warn("[ASTREIA.Auras] " .. module.Name .. ": " .. tostring(result))
			end
		end
	end

	table.sort(orderedShowIds, function(a: string, b: string): boolean
		local cfgA = AuraConfig.AurasById[a]
		local cfgB = AuraConfig.AurasById[b]
		local orderA = if cfgA then cfgA.SortOrder else math.huge
		local orderB = if cfgB then cfgB.SortOrder else math.huge
		if orderA ~= orderB then
			return orderA < orderB
		end
		return a < b
	end)
end

local AuraReplicationController = {}

local states: { [Player]: PlayerAura } = {}
local candidates: { PlayerAura } = {}
local controllerConnections: { RBXScriptConnection } = {}
local photoPanelConn: Signal.Connection? = nil

local started = false
local cursor = 1
local candidateCount = 0
local dirty = true
local nextScan = 0
local rankedQuality: AuraKit.Quality? = nil
local building = false
local buildToken = 0
local attachedModelCount = 0
local photoModeActive = false
local localPreviewAuraId: string? = nil

local assetModels: any = nil
local assetsReady = false
local assetLoadStarted = false

local function startAssetLoad()
	if assetLoadStarted then
		return
	end
	assetLoadStarted = true
	task.spawn(function()
		assetModels = WorldAssets.get()
		assetsReady = true
		dirty = true
	end)
end

local function disconnectList(connections: { RBXScriptConnection })
	for _, connection in connections do
		connection:Disconnect()
	end
	table.clear(connections)
end

local function stringAttribute(player: Player, name: string): string?
	local value = player:GetAttribute(name)
	return if type(value) == "string" and value ~= "" then value else nil
end

local function isValidCelestialAuraId(id: string): boolean
	local entry = AuraConfig.AurasById[id]
	return entry ~= nil and entry.Enabled and shows[id] ~= nil
end

local function isRenderableAuraId(id: string): boolean
	return shows[id] ~= nil or starsById[id] ~= nil
end

local function purgeOrphanAuras(model: Model?, root: BasePart?)
	if model and model.Parent then
		for _, child in model:GetChildren() do
			if child:IsA("Folder") then
				local name = child.Name
				if name == LEGACY_FOLDER_NAME or string.sub(name, 1, #SHOW_FOLDER_PREFIX) == SHOW_FOLDER_PREFIX then
					child:Destroy()
				end
			end
		end
	end
	if root and root.Parent then
		for _, child in root:GetChildren() do
			if child:GetAttribute(LEGACY_TAG_ATTRIBUTE) == true then
				child:Destroy()
			end
		end
	end
end

local function clear(state: PlayerAura)
	state.revision += 1
	state.quality = nil
	local handle = state.handle
	state.handle = nil
	if handle then
		pcall(handle.Destroy)
	end
	purgeOrphanAuras(state.character, state.root)
end

local function tag(owned: { Instance }, instance: Instance): Instance
	table.insert(owned, instance)
	instance:SetAttribute(LEGACY_TAG_ATTRIBUTE, true)
	return instance
end

local function buildLegacy(
	character: Model,
	root: BasePart,
	starId: string,
	quality: AuraKit.Quality,
	isLocal: boolean
): AuraKit.Handle?
	local star = starsById[starId]
	if not star then
		return nil
	end
	local rarity = raritiesById[star.Rarity]
	local tier = if rarity then rarity.AuraTier else 1
	local low = quality == "low"
	local particleScale = if quality == "high" then 1 elseif low then 0.35 else 0.6

	local folder: Folder = create("Folder", { Name = LEGACY_FOLDER_NAME, Parent = character })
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
		local feet = tag(
			owned,
			create("Attachment", { Name = "AuraFeet", Position = Vector3.new(0, -2.8, 0), Parent = root })
		) :: Attachment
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

local function build(
	character: Model,
	root: BasePart,
	id: string,
	quality: AuraKit.Quality,
	isLocal: boolean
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

-- Exact Domain Q display priority:
--   1. AstreiaAuraPreview (admin preview / test bench)
--   2. localPreviewAuraId (localPlayer only, temporary wardrobe 3D preview)
--   3. EquippedAuraId     (server-replicated Celestial Aura, validated via AuraConfig + AuraShows)
--   4. EquippedAura       (legacy Domain C star aura + PlayerAuraChanged event)
function AuraReplicationController.ResolvePlayerAuraId(player: Player): string?
	local preview = stringAttribute(player, PREVIEW_ATTRIBUTE)
	if preview and isRenderableAuraId(preview) then
		return preview
	end

	if player == localPlayer and localPreviewAuraId and shows[localPreviewAuraId] ~= nil then
		return localPreviewAuraId
	end

	local celestial = stringAttribute(player, CELESTIAL_AURA_ATTRIBUTE)
	if celestial and isValidCelestialAuraId(celestial) then
		return celestial
	end

	local state = states[player]
	local legacy = if state then state.legacyRequested else stringAttribute(player, LEGACY_AURA_ATTRIBUTE)
	if legacy and isRenderableAuraId(legacy) then
		return legacy
	end

	return nil
end

local function refresh(player: Player, state: PlayerAura)
	local id = AuraReplicationController.ResolvePlayerAuraId(player)
	local character = state.character
	local child = if character and character:IsDescendantOf(workspace)
		then character:FindFirstChild("HumanoidRootPart")
		else nil
	local root = if child and child:IsA("BasePart") then child else nil
	if state.id == id and state.root == root then
		return
	end
	state.id = id
	state.root = root
	clear(state)
	dirty = true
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
	if quality == "high" then
		return distance2
	end
	local budget = QUALITY_BUDGETS[quality]
	local limit = if state.quality then budget.exitDistance2 else budget.enterDistance2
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
		local distance2 = if id and isRenderableAuraId(id) then eligibleDistance2(state, eye, quality) else nil
		if distance2 then
			-- Bias only the rank, not the range check. The score uses squared distance.
			state.rankDistance2 = if quality ~= "high" and state.handle then distance2 * 0.75 ^ 2 else distance2
			table.insert(candidates, state)
		elseif state.quality then
			clear(state)
		end
	end
	table.sort(candidates, nearestFirst)
	local limit = QUALITY_BUDGETS[quality].remoteLimit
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

local function buildCandidate(
	state: PlayerAura,
	character: Model,
	root: BasePart,
	id: string,
	quality: AuraKit.Quality
)
	clear(state)
	state.quality = quality
	local revision = state.revision
	local ok, handle = pcall(build, character, root, id, quality, state.player == localPlayer)
	if not ok then
		warn("[ASTREIA.Auras] " .. id .. ": " .. tostring(handle))
	elseif handle then
		if
			started
			and states[state.player] == state
			and state.revision == revision
			and state.quality == quality
			and root.Parent == character
			and character:IsDescendantOf(workspace)
		then
			state.handle = handle
		else
			pcall(handle.Destroy)
			-- Only purge orphans if no newer build is active/in-flight for this state.
			if states[state.player] ~= state or (state.handle == nil and state.quality == nil) then
				purgeOrphanAuras(character, root)
			end
		end
	end
end

local function onRenderStepped()
	local now = os.clock()
	local quality = AuraKit.quality()
	if not dirty and quality == rankedQuality and now < nextScan and cursor > candidateCount then
		return
	end
	local camera = workspace.CurrentCamera
	local eye = if camera then camera.CFrame.Position else nil
	if dirty or quality ~= rankedQuality or now >= nextScan then
		dirty, rankedQuality, nextScan = false, quality, now + QUALITY_BUDGETS[quality].scanInterval
		rankCandidates(quality, eye)
	end
	if building and quality ~= "high" then
		return
	end
	while cursor <= candidateCount do
		local state = candidates[cursor]
		cursor += 1
		if not state or states[state.player] ~= state then
			continue
		end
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
			-- One mobile/low-tier build per render frame (and serialized across yields), ordered local first, then by rank.
			building = true
			buildToken += 1
			local token = buildToken
			task.spawn(function()
				buildCandidate(state, character, root, id, quality)
				if buildToken == token then
					building = false
				end
			end)
			break
		end
	end
end

local function watchCharacter(player: Player, state: PlayerAura, character: Model?)
	disconnectList(state.characterConnections)
	if state.character ~= character then
		clear(state)
		state.root = nil
		state.character = character
		dirty = true
	end
	if character then
		local function rootChanged(child: Instance)
			if child.Name == "HumanoidRootPart" and state.character == character then
				refresh(player, state)
			end
		end
		table.insert(state.characterConnections, character.ChildAdded:Connect(rootChanged))
		table.insert(state.characterConnections, character.ChildRemoved:Connect(rootChanged))
		table.insert(
			state.characterConnections,
			character.AncestryChanged:Connect(function()
				if state.character == character then
					refresh(player, state)
				end
			end)
		)
	end
	refresh(player, state)
end

local function watchPlayer(player: Player)
	if not started or states[player] then
		return
	end
	local state: PlayerAura = {
		player = player,
		rankDistance2 = 0,
		legacyRequested = stringAttribute(player, LEGACY_AURA_ATTRIBUTE),
		revision = 0,
		playerConnections = {},
		characterConnections = {},
	}
	states[player] = state

	local connections = state.playerConnections
	table.insert(
		connections,
		player:GetAttributeChangedSignal(CELESTIAL_AURA_ATTRIBUTE):Connect(function()
			refresh(player, state)
		end)
	)
	table.insert(
		connections,
		player:GetAttributeChangedSignal(LEGACY_AURA_ATTRIBUTE):Connect(function()
			state.legacyRequested = stringAttribute(player, LEGACY_AURA_ATTRIBUTE)
			refresh(player, state)
		end)
	)
	table.insert(
		connections,
		player:GetAttributeChangedSignal(PREVIEW_ATTRIBUTE):Connect(function()
			refresh(player, state)
		end)
	)
	table.insert(
		connections,
		player:GetAttributeChangedSignal(MOMENT_ATTRIBUTE):Connect(function()
			dirty = true
			nextScan = 0
		end)
	)
	table.insert(
		connections,
		player.CharacterAdded:Connect(function(character)
			watchCharacter(player, state, character)
		end)
	)
	table.insert(
		connections,
		player.CharacterRemoving:Connect(function(character)
			if state.character == character then
				watchCharacter(player, state, nil)
			end
		end)
	)

	watchCharacter(player, state, player.Character)
end

local function unwatchPlayer(player: Player)
	local state = states[player]
	if not state then
		return
	end
	states[player] = nil
	disconnectList(state.playerConnections)
	disconnectList(state.characterConnections)
	clear(state)
	state.character = nil
	state.root = nil
	state.id = nil
	state.legacyRequested = nil
	for i = #candidates, 1, -1 do
		if candidates[i] == state then
			table.remove(candidates, i)
			if i <= candidateCount then
				candidateCount -= 1
				if cursor > i then
					cursor -= 1
				end
			end
		end
	end
	dirty = true
end

-- ============================================================================
-- Public API
-- ============================================================================

function AuraReplicationController.Start()
	if started then
		return
	end
	started = true
	dirty = true
	nextScan = 0
	rankedQuality = nil
	cursor = 1
	candidateCount = 0
	photoModeActive = localPlayer:GetAttribute(PHOTO_MODE_ATTRIBUTE) == true

	startAssetLoad()

	table.insert(controllerConnections, RunService.RenderStepped:Connect(onRenderStepped))
	table.insert(controllerConnections, Players.PlayerAdded:Connect(watchPlayer))
	table.insert(controllerConnections, Players.PlayerRemoving:Connect(unwatchPlayer))

	table.insert(
		controllerConnections,
		localPlayer:GetAttributeChangedSignal(QUALITY_ATTRIBUTE):Connect(function()
			dirty = true
			nextScan = 0
		end)
	)
	table.insert(
		controllerConnections,
		localPlayer:GetAttributeChangedSignal(PHOTO_MODE_ATTRIBUTE):Connect(function()
			photoModeActive = localPlayer:GetAttribute(PHOTO_MODE_ATTRIBUTE) == true
			dirty = true
			nextScan = 0
		end)
	)
	table.insert(
		controllerConnections,
		workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(function()
			dirty = true
			nextScan = 0
		end)
	)

	-- Keep auras visible and responsive when Photo Mode toggles without hiding or clearing handles.
	photoPanelConn = UIBus.PanelStateChanged:Connect(function(name: UIBus.PanelName, isOpen: boolean)
		if name == "Photo" then
			photoModeActive = isOpen
			dirty = true
			nextScan = 0
		end
	end)

	table.insert(
		controllerConnections,
		Remotes.GetEvent("PlayerAuraChanged").OnClientEvent:Connect(function(payload: Types.PlayerAuraChangedPayload)
			if type(payload) ~= "table" then
				return
			end
			local player = Players:GetPlayerByUserId(payload.userId)
			local state = if player then states[player] else nil
			if player and state then
				local starId = payload.auraStarId
				state.legacyRequested = if type(starId) == "string" and starId ~= "" then starId else nil
				refresh(player, state)
			end
		end)
	)

	for _, player in Players:GetPlayers() do
		watchPlayer(player)
	end
end

function AuraReplicationController.Destroy()
	localPreviewAuraId = nil
	if not started then
		return
	end
	started = false

	disconnectList(controllerConnections)
	if photoPanelConn then
		photoPanelConn:Disconnect()
		photoPanelConn = nil
	end

	for player, state in states do
		states[player] = nil
		disconnectList(state.playerConnections)
		disconnectList(state.characterConnections)
		clear(state)
		state.character = nil
		state.root = nil
		state.id = nil
		state.legacyRequested = nil
	end

	table.clear(candidates)
	cursor = 1
	candidateCount = 0
	rankedQuality = nil
	dirty = true
	nextScan = 0
	buildToken += 1
	building = false
	photoModeActive = false
end

function AuraReplicationController.GetShowIds(): { string }
	return table.clone(orderedShowIds)
end

function AuraReplicationController.HasShow(auraId: string): boolean
	return type(auraId) == "string" and shows[auraId] ~= nil
end

function AuraReplicationController.GetShowName(auraId: string): string?
	local show = if type(auraId) == "string" then shows[auraId] else nil
	return if show then show.Name else nil
end

function AuraReplicationController.SetLocalPreview(auraId: string?)
	local nextPreview: string? = if type(auraId) == "string" and shows[auraId] ~= nil then auraId else nil
	localPreviewAuraId = nextPreview

	local state = states[localPlayer]
	if state then
		refresh(localPlayer, state)
	end
end

function AuraReplicationController.GetLocalPreview(): string?
	return localPreviewAuraId
end

function AuraReplicationController.TriggerLocalMoment()
	local current = localPlayer:GetAttribute(MOMENT_ATTRIBUTE)
	local nextValue = if type(current) == "number" then current + 1 else 1
	localPlayer:SetAttribute(MOMENT_ATTRIBUTE, nextValue)
end

function AuraReplicationController.IsPhotoModeActive(): boolean
	return photoModeActive or localPlayer:GetAttribute(PHOTO_MODE_ATTRIBUTE) == true
end

-- Reusable 3D show mounter for Phase 3 (e.g. HubPodiums mannequins) using the exact same
-- AuraShows + AuraKit pipeline and deterministic cleanup.
function AuraReplicationController.AttachShowToModel(
	model: Model,
	auraId: string,
	isLocal: boolean?
): AuraKit.Handle?
	if typeof(model) ~= "Instance" or not model:IsA("Model") then
		return nil
	end
	if type(auraId) ~= "string" or auraId == "" then
		return nil
	end
	local show = shows[auraId]
	if not show then
		return nil
	end

	local hrp = model:FindFirstChild("HumanoidRootPart")
	local root: BasePart? = if hrp and hrp:IsA("BasePart")
		then hrp
		elseif model.PrimaryPart then model.PrimaryPart
		else model:FindFirstChildWhichIsA("BasePart")
	if not root then
		return nil
	end

	purgeOrphanAuras(model, root)

	local destroyed = false
	local counted = false
	local rawHandle: AuraKit.Handle? = nil
	local destroyingConn: RBXScriptConnection? = nil

	local function destroy()
		if destroyed then
			return
		end
		destroyed = true
		if counted then
			counted = false
			attachedModelCount = math.max(0, attachedModelCount - 1)
		end
		if destroyingConn then
			destroyingConn:Disconnect()
			destroyingConn = nil
		end
		local activeHandle = rawHandle
		rawHandle = nil
		if activeHandle then
			pcall(activeHandle.Destroy)
		end
		purgeOrphanAuras(model, root)
	end

	destroyingConn = model.Destroying:Connect(destroy)

	local ok, built = pcall(show.build, model, { root = root, isLocal = isLocal == true })
	if not ok then
		warn("[ASTREIA.Auras] AttachShowToModel(" .. auraId .. "): " .. tostring(built))
		destroy()
		return nil
	end
	if not built then
		destroy()
		return nil
	end

	if destroyed or not model.Parent or not root.Parent then
		pcall(built.Destroy)
		destroy()
		return nil
	end

	rawHandle = built
	counted = true
	attachedModelCount += 1

	return {
		Destroy = destroy,
	}
end

function AuraReplicationController.GetStats(): Stats
	local trackedPlayers = 0
	local mountedHandles = 0
	local mountedRemotes = 0
	local localMounted = false
	local activeConnections = #controllerConnections + (if photoPanelConn then 1 else 0)
	for _, state in states do
		trackedPlayers += 1
		activeConnections += #state.playerConnections + #state.characterConnections
		if state.handle ~= nil then
			mountedHandles += 1
			if state.player == localPlayer then
				localMounted = true
			else
				mountedRemotes += 1
			end
		end
	end
	local quality = AuraKit.quality()
	local budget = QUALITY_BUDGETS[quality]
	return {
		trackedPlayers = trackedPlayers,
		mountedHandles = mountedHandles,
		mountedRemotes = mountedRemotes,
		localMounted = localMounted,
		attachedModels = attachedModelCount,
		activeCandidates = candidateCount,
		activeConnections = activeConnections,
		quality = quality,
		remoteLimit = budget.remoteLimit,
		enterDistance = budget.enterDistance,
		exitDistance = budget.exitDistance,
		scanInterval = budget.scanInterval,
	}
end

return AuraReplicationController
