--!strict
--[[
	ASTREIA - Lore Fragments & Dormant Celestial Portal Client Controller (V7 Phase 4)
	Lightweight, streaming-safe client controller managing:
	  1. The 10 Lore Fragment crystal shrines tagged "AstreiaLoreFragment":
	     - Syncs local visual state with ClientState.GetProfile().FoundLoreFragments
	       (collected fragments disable CollectLorePrompt locally, dim crystal parts
	       to a calm translucent echo Transparency = 0.78, and turn off PointLights).
	     - Single lightweight Heartbeat loop animating gentle levitation + rotation
	       for uncollected crystals within 90 studs of the camera (respects ReducedMotion).
	     - Handles CollectLorePrompt.Triggered with per-fragment debounce, golden
	       sparkle burst via Debris, Audio feedback, and Toast notifications.
	  2. The Dormant Celestial Portal tagged "AstreiaDormantPortal":
	     - Handles ExaminePortalPrompt.Triggered with a 2.5s cooldown: plays a soft
	       audio cue, pulses engraved AstreiaDormantRune parts briefly (0.8s) toward
	       soft turquoise #68D8E8 then back to #283A5E (respecting ReducedMotion),
	       and displays the teaser toast.
]]

local CollectionService = game:GetService("CollectionService")
local Debris = game:GetService("Debris")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")

local Modules = script.Parent:WaitForChild("Modules")
local ClientState = require(Modules:WaitForChild("ClientState"))
local Net = require(Modules:WaitForChild("Net"))
local Audio = require(Modules:WaitForChild("Audio"))
local Toast = require(Modules:WaitForChild("Toast"))
local Settings = require(Modules:WaitForChild("Settings"))

-- Ensure ClientState is hydrating even if this script initializes early.
ClientState.Start()

-- ============================================================================
-- Constants
-- ============================================================================

local TAG_LORE_FRAGMENT = "AstreiaLoreFragment"
local TAG_DORMANT_PORTAL = "AstreiaDormantPortal"

local LORE_PROMPT_NAME = "CollectLorePrompt"
local PORTAL_PROMPT_NAME = "ExaminePortalPrompt"

local ANIM_MAX_DISTANCE = 90
local ANIM_MAX_DISTANCE_SQ = ANIM_MAX_DISTANCE * ANIM_MAX_DISTANCE

local COLLECTED_TRANSPARENCY = 0.78
local DEFAULT_CRYSTAL_TRANSPARENCY = 0.15

local PORTAL_EXAMINE_COOLDOWN = 2.5
local RUNE_DORMANT_COLOR = Color3.fromRGB(40, 58, 94) -- #283A5E
local RUNE_DORMANT_TRANSPARENCY = 0.55
local RUNE_PULSE_COLOR = Color3.fromRGB(104, 216, 232) -- #68D8E8
local RUNE_PULSE_TRANSPARENCY = 0.22
local RUNE_TWEEN_IN = TweenInfo.new(0.28, Enum.EasingStyle.Sine, Enum.EasingDirection.Out)
local RUNE_TWEEN_OUT = TweenInfo.new(0.52, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut)

local SPARKLE_GOLD_LIGHT = Color3.fromRGB(255, 232, 166)
local SPARKLE_GOLD_DEEP = Color3.fromRGB(230, 194, 122)

-- ============================================================================
-- Types & State
-- ============================================================================

type CrystalPartEntry = {
	part: BasePart,
	baseTransparency: number,
}

type LoreEntry = {
	model: Model,
	fragmentId: string,
	phase: number,
	anchorPos: Vector3,
	prompt: ProximityPrompt?,
	promptConn: RBXScriptConnection?,
	crystalGroup: Model?,
	crystalRing: Model?,
	crystalBasePivot: CFrame?,
	ringBasePivot: CFrame?,
	crystalParts: { CrystalPartEntry },
	crystalPartSet: { [BasePart]: boolean },
	lights: { PointLight },
	lightSet: { [PointLight]: boolean },
	isCollected: boolean,
	connections: { RBXScriptConnection },
}

type PortalEntry = {
	model: Model,
	prompt: ProximityPrompt?,
	promptConn: RBXScriptConnection?,
	pulseToken: number,
	connections: { RBXScriptConnection },
}

local loreEntries: { [Model]: LoreEntry } = {}
local portalEntries: { [Model]: PortalEntry } = {}
local inFlightFragments: { [string]: boolean } = {}
local localFoundCache: { [string]: boolean } = {}
local lastPortalExamineAt = 0
local wasAnimating = false

-- ============================================================================
-- Helpers
-- ============================================================================

local function isFragmentFound(fragmentId: string): boolean
	if localFoundCache[fragmentId] then
		return true
	end
	local profileAny: any = ClientState.GetProfile()
	if type(profileAny) == "table" and type(profileAny.FoundLoreFragments) == "table" then
		local foundMap = profileAny.FoundLoreFragments :: { [string]: boolean }
		if foundMap[fragmentId] == true then
			return true
		end
	end
	return false
end

local function emitGoldenBurst(worldPos: Vector3)
	local host = Instance.new("Part")
	host.Name = "AstreiaLoreSparkleBurst"
	host.Anchored = true
	host.CanCollide = false
	host.CanQuery = false
	host.CanTouch = false
	host.CastShadow = false
	host.Transparency = 1
	host.Size = Vector3.new(0.5, 0.5, 0.5)
	host.CFrame = CFrame.new(worldPos)
	host.Parent = Workspace

	local emitter = Instance.new("ParticleEmitter")
	emitter.Name = "GoldenSparks"
	emitter.Color = ColorSequence.new(SPARKLE_GOLD_LIGHT, SPARKLE_GOLD_DEEP)
	emitter.LightEmission = 0.85
	emitter.LightInfluence = 0
	emitter.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.24),
		NumberSequenceKeypoint.new(0.5, 0.16),
		NumberSequenceKeypoint.new(1, 0),
	})
	emitter.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.05),
		NumberSequenceKeypoint.new(0.75, 0.35),
		NumberSequenceKeypoint.new(1, 1),
	})
	emitter.Lifetime = NumberRange.new(0.7, 1.35)
	emitter.Speed = NumberRange.new(2.5, 6.5)
	emitter.SpreadAngle = Vector2.new(180, 180)
	emitter.Acceleration = Vector3.new(0, 2.2, 0)
	emitter.Drag = 2.4
	emitter.Rate = 0
	emitter.Parent = host

	local burstCount = if Settings.reducedMotion() then 8 else 22
	emitter:Emit(burstCount)
	Debris:AddItem(host, 2.0)
end

local function resetCrystalPose(entry: LoreEntry)
	if entry.crystalGroup and entry.crystalGroup.Parent and entry.crystalBasePivot then
		entry.crystalGroup:PivotTo(entry.crystalBasePivot)
	end
	if entry.crystalRing and entry.crystalRing.Parent and entry.ringBasePivot then
		entry.crystalRing:PivotTo(entry.ringBasePivot)
	end
end

local function applyLoreVisualState(entry: LoreEntry, collected: boolean)
	entry.isCollected = collected

	if entry.prompt and entry.prompt.Parent then
		entry.prompt.Enabled = not collected
	end

	for _, rec in ipairs(entry.crystalParts) do
		if rec.part.Parent then
			rec.part.Transparency = if collected then COLLECTED_TRANSPARENCY else rec.baseTransparency
		end
	end

	for _, ptLight in ipairs(entry.lights) do
		if ptLight.Parent then
			ptLight.Enabled = not collected
		end
	end

	if collected then
		resetCrystalPose(entry)
	end
end

local function refreshAllLoreFragments()
	for _, entry in pairs(loreEntries) do
		applyLoreVisualState(entry, isFragmentFound(entry.fragmentId))
	end
end

-- ============================================================================
-- Lore Fragment Collection Flow
-- ============================================================================

local function onLorePromptTriggered(entry: LoreEntry)
	local fragId = entry.fragmentId
	if fragId == "" or entry.isCollected or inFlightFragments[fragId] then
		return
	end

	inFlightFragments[fragId] = true

	task.spawn(function()
		local response = Net.invoke(("RequestCollectLoreFragment" :: any), { fragmentId = fragId }, 10)
		inFlightFragments[fragId] = nil

		if response.ok == true then
			localFoundCache[fragId] = true

			local burstPos = entry.anchorPos
			if entry.crystalGroup and entry.crystalGroup.Parent then
				burstPos = entry.crystalGroup:GetPivot().Position
			end
			emitGoldenBurst(burstPos)

			-- Immediately transition matching shrine(s) to collected state.
			for _, other in pairs(loreEntries) do
				if other.fragmentId == fragId then
					applyLoreVisualState(other, true)
				end
			end

			Audio.PlayUI("GachaReveal", 1.15)

			local data: any = response.data
			local foundCount = if type(data) == "table" and type(data.foundCount) == "number" then data.foundCount else 1
			local totalCount = if type(data) == "table" and type(data.totalCount) == "number" then data.totalCount else 10
			local title = if type(data) == "table" and type(data.title) == "string" and data.title ~= ""
				then data.title
				else "Fragment d'Histoire"
			local completedAll = type(data) == "table" and data.completedAll == true

			Toast.show(
				string.format("Fragment %d/%d : %s — Ouvre ton Carnet (C) !", foundCount, totalCount, title),
				"Success"
			)

			if completedAll then
				Audio.PlayUI("GachaLegendary", 1.0)
				Toast.show(
					"Carnet complet (10/10) ! Titre « Archiviste des Étoiles » + 1 000 Stardust débloqués !",
					"Rare"
				)
			end
		else
			Toast.fromError(response)
			if response.errorCode == "ERR_FRAGMENT_ALREADY_FOUND" then
				localFoundCache[fragId] = true
			end
			if isFragmentFound(fragId) then
				applyLoreVisualState(entry, true)
			end
		end
	end)
end

-- ============================================================================
-- Lore Fragment Registration (Streaming-safe)
-- ============================================================================

local function inspectLoreDescendant(entry: LoreEntry, desc: Instance)
	if desc:IsA("ProximityPrompt") and desc.Name == LORE_PROMPT_NAME then
		if entry.prompt ~= desc then
			if entry.promptConn then
				entry.promptConn:Disconnect()
				entry.promptConn = nil
			end
			entry.prompt = desc
			desc.Enabled = not entry.isCollected
			entry.promptConn = desc.Triggered:Connect(function()
				onLorePromptTriggered(entry)
			end)
		end
	elseif desc:IsA("Model") and desc.Name == "CrystalGroup" then
		if entry.crystalGroup ~= desc then
			entry.crystalGroup = desc
			if desc.PrimaryPart then
				entry.crystalBasePivot = desc:GetPivot()
				entry.anchorPos = desc.PrimaryPart.Position
			end
		end
	elseif desc:IsA("Model") and desc.Name == "CrystalRing" then
		if entry.crystalRing ~= desc then
			entry.crystalRing = desc
			if desc.PrimaryPart then
				entry.ringBasePivot = desc:GetPivot()
			end
		end
	elseif desc:IsA("BasePart") then
		if desc.Name == "Crystal" and entry.crystalBasePivot == nil then
			local parentGroup = desc.Parent
			if parentGroup and parentGroup:IsA("Model") and parentGroup.Name == "CrystalGroup" then
				entry.crystalGroup = parentGroup
				entry.crystalBasePivot = CFrame.new(desc.Position)
				entry.anchorPos = desc.Position
			end
		elseif desc.Name == "RingPivot" and entry.ringBasePivot == nil then
			local parentRing = desc.Parent
			if parentRing and parentRing:IsA("Model") and parentRing.Name == "CrystalRing" then
				entry.crystalRing = parentRing
				entry.ringBasePivot = CFrame.new(desc.Position)
			end
		end
		local isCrystalPart = desc:GetAttribute("AstreiaLoreCrystalPart") == true or desc.Name == "Crystal"
		if isCrystalPart and not entry.crystalPartSet[desc] then
			entry.crystalPartSet[desc] = true
			local rawBase = desc:GetAttribute("BaseTransparency")
			local baseTrans = if type(rawBase) == "number" then rawBase else DEFAULT_CRYSTAL_TRANSPARENCY
			table.insert(entry.crystalParts, {
				part = desc,
				baseTransparency = baseTrans,
			})
			desc.Transparency = if entry.isCollected then COLLECTED_TRANSPARENCY else baseTrans
		end
	elseif desc:IsA("PointLight") then
		if not entry.lightSet[desc] then
			entry.lightSet[desc] = true
			table.insert(entry.lights, desc)
			desc.Enabled = not entry.isCollected
		end
	end
end

local function registerLoreFragment(instance: Instance)
	if not instance:IsA("Model") or loreEntries[instance] then
		return
	end

	local rawId = instance:GetAttribute("FragmentId")
	local fragmentId = if type(rawId) == "string" and rawId ~= ""
		then rawId
		else (string.gsub(instance.Name, "^LoreCrystal_", ""))
	local rawIndex = instance:GetAttribute("FragmentIndex")
	local fragIndex = if type(rawIndex) == "number" then rawIndex else 1

	local entry: LoreEntry = {
		model = instance,
		fragmentId = fragmentId,
		phase = fragIndex * 0.73,
		anchorPos = instance:GetPivot().Position,
		prompt = nil,
		promptConn = nil,
		crystalGroup = nil,
		crystalRing = nil,
		crystalBasePivot = nil,
		ringBasePivot = nil,
		crystalParts = {},
		crystalPartSet = {},
		lights = {},
		lightSet = {},
		isCollected = isFragmentFound(fragmentId),
		connections = {},
	}
	loreEntries[instance] = entry

	for _, desc in ipairs(instance:GetDescendants()) do
		inspectLoreDescendant(entry, desc)
	end

	table.insert(
		entry.connections,
		instance.DescendantAdded:Connect(function(desc: Instance)
			inspectLoreDescendant(entry, desc)
		end)
	)

	applyLoreVisualState(entry, isFragmentFound(fragmentId))
end

local function unregisterLoreFragment(instance: Instance)
	if not instance:IsA("Model") then
		return
	end
	local entry = loreEntries[instance]
	if not entry then
		return
	end
	loreEntries[instance] = nil
	if entry.promptConn then
		entry.promptConn:Disconnect()
		entry.promptConn = nil
	end
	for _, conn in ipairs(entry.connections) do
		conn:Disconnect()
	end
end

-- ============================================================================
-- Dormant Celestial Portal Registration & Interaction
-- ============================================================================

local function pulsePortalRunes(entry: PortalEntry)
	if Settings.reducedMotion() then
		return
	end

	local runes: { BasePart } = {}
	for _, desc in ipairs(entry.model:GetDescendants()) do
		if desc:IsA("BasePart") and desc:GetAttribute("AstreiaDormantRune") == true then
			table.insert(runes, desc)
		end
	end
	if #runes == 0 then
		return
	end

	entry.pulseToken += 1
	local myToken = entry.pulseToken

	for _, rune in ipairs(runes) do
		TweenService:Create(rune, RUNE_TWEEN_IN, {
			Color = RUNE_PULSE_COLOR,
			Transparency = RUNE_PULSE_TRANSPARENCY,
		}):Play()
	end

	task.delay(0.28, function()
		if entry.pulseToken ~= myToken or not entry.model.Parent then
			return
		end
		for _, rune in ipairs(runes) do
			if rune.Parent then
				TweenService:Create(rune, RUNE_TWEEN_OUT, {
					Color = RUNE_DORMANT_COLOR,
					Transparency = RUNE_DORMANT_TRANSPARENCY,
				}):Play()
			end
		end
	end)
end

local function onPortalPromptTriggered(entry: PortalEntry)
	local now = os.clock()
	if now - lastPortalExamineAt < PORTAL_EXAMINE_COOLDOWN then
		return
	end
	lastPortalExamineAt = now

	Audio.PlayUI("Open", 0.72)
	pulsePortalRunes(entry)
	Toast.show("Les courants stellaires vers l'Archipel des Aurores ne sont pas encore alignés...", "Info")
end

local function inspectPortalDescendant(entry: PortalEntry, desc: Instance)
	if desc:IsA("ProximityPrompt") and desc.Name == PORTAL_PROMPT_NAME then
		if entry.prompt ~= desc then
			if entry.promptConn then
				entry.promptConn:Disconnect()
				entry.promptConn = nil
			end
			entry.prompt = desc
			entry.promptConn = desc.Triggered:Connect(function()
				onPortalPromptTriggered(entry)
			end)
		end
	end
end

local function registerDormantPortal(instance: Instance)
	if not instance:IsA("Model") or portalEntries[instance] then
		return
	end

	local entry: PortalEntry = {
		model = instance,
		prompt = nil,
		promptConn = nil,
		pulseToken = 0,
		connections = {},
	}
	portalEntries[instance] = entry

	for _, desc in ipairs(instance:GetDescendants()) do
		inspectPortalDescendant(entry, desc)
	end

	table.insert(
		entry.connections,
		instance.DescendantAdded:Connect(function(desc: Instance)
			inspectPortalDescendant(entry, desc)
		end)
	)
end

local function unregisterDormantPortal(instance: Instance)
	if not instance:IsA("Model") then
		return
	end
	local entry = portalEntries[instance]
	if not entry then
		return
	end
	portalEntries[instance] = nil
	if entry.promptConn then
		entry.promptConn:Disconnect()
		entry.promptConn = nil
	end
	for _, conn in ipairs(entry.connections) do
		conn:Disconnect()
	end
end

-- ============================================================================
-- Animation Loop (Single Heartbeat, Distance-Culled < 90 studs, ReducedMotion)
-- ============================================================================

RunService.Heartbeat:Connect(function()
	if Settings.reducedMotion() then
		if wasAnimating then
			wasAnimating = false
			for _, entry in pairs(loreEntries) do
				resetCrystalPose(entry)
			end
		end
		return
	end

	local camera = Workspace.CurrentCamera
	if not camera then
		return
	end

	wasAnimating = true
	local camPos = camera.CFrame.Position
	local now = os.clock()

	for _, entry in pairs(loreEntries) do
		if not entry.isCollected then
			local delta = entry.anchorPos - camPos
			if delta:Dot(delta) <= ANIM_MAX_DISTANCE_SQ then
				local bobY = math.sin(now * 1.9 + entry.phase) * 0.24
				local rotY = (now * 0.65 + entry.phase) % (math.pi * 2)
				if entry.crystalGroup and entry.crystalGroup.Parent and entry.crystalBasePivot then
					entry.crystalGroup:PivotTo(
						entry.crystalBasePivot * CFrame.new(0, bobY, 0) * CFrame.Angles(0, rotY, 0)
					)
				end
				if entry.crystalRing and entry.crystalRing.Parent and entry.ringBasePivot then
					local ringRotY = (-now * 0.45 + entry.phase) % (math.pi * 2)
					entry.crystalRing:PivotTo(
						entry.ringBasePivot * CFrame.new(0, bobY * 0.85, 0) * CFrame.Angles(0, ringRotY, 0)
					)
				end
			end
		end
	end
end)

-- ============================================================================
-- Wiring & Initial Scan
-- ============================================================================

ClientState.ProfileChanged:Connect(function()
	refreshAllLoreFragments()
end)

Settings.Changed:Connect(function(key: string)
	if key == "ReducedMotion" and Settings.reducedMotion() then
		for _, entry in pairs(loreEntries) do
			resetCrystalPose(entry)
		end
	end
end)

CollectionService:GetInstanceAddedSignal(TAG_LORE_FRAGMENT):Connect(registerLoreFragment)
CollectionService:GetInstanceRemovedSignal(TAG_LORE_FRAGMENT):Connect(unregisterLoreFragment)
for _, inst in ipairs(CollectionService:GetTagged(TAG_LORE_FRAGMENT)) do
	registerLoreFragment(inst)
end

CollectionService:GetInstanceAddedSignal(TAG_DORMANT_PORTAL):Connect(registerDormantPortal)
CollectionService:GetInstanceRemovedSignal(TAG_DORMANT_PORTAL):Connect(unregisterDormantPortal)
for _, inst in ipairs(CollectionService:GetTagged(TAG_DORMANT_PORTAL)) do
	registerDormantPortal(inst)
end

refreshAllLoreFragments()
