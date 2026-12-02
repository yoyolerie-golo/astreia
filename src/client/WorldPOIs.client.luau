--!strict
--[[
	ASTREIA - World Points of Interest V5 (Client)
	Lightweight, streaming-safe 3D interactions & animations for:
	  1. Star Forge Prompt ("AstreiaForgePrompt" tag or ProximityPrompt named "StarForgePrompt")
	     -> Opens UIBus "Forge" on Triggered; hides while UIBus.IsFocused().
	  2. Star Forge Anvil ("AstreiaForgeAnvil" tag)
	     -> Gentle rotation + sine levitation on "ForgePrism" when player < 110 studs.
	        Cooperates seamlessly with WorldAmbience if ForgePrismGroup uses AstreiaFloat/AstreiaSpin.
	  3. Cooperative Ritual Altar ("AstreiaRitualAltar" tag)
	     -> Reacts to Workspace attributes RitualProgress, RitualTarget, RitualActive:
	        updates "RitualCrystal" + PointLight, "RitualRing1" & "RitualRing2" spin speed,
	        "StatusLabel" text ("Rituel • X / Y" or "BÉNÉDICTION COSMIQUE • x4 CHANCE"),
	        and "RitualBeam" transparency/width/colour (0% -> 100%, golden/turquoise blaze on x4).
	Respects Settings.reducedMotion(), distance-culled, zero connection leaks.
]]

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Modules = script.Parent:WaitForChild("Modules")
local UIBus = require(Modules:WaitForChild("UIBus"))
local Settings = require(Modules:WaitForChild("Settings"))

local localPlayer = Players.LocalPlayer

-- ============================================================================
-- Constants & Palette
-- ============================================================================

local TAG_FORGE_PROMPT = "AstreiaForgePrompt"
local TAG_GACHA_PROMPT = "AstreiaGachaPrompt"
local TAG_FORGE_ANVIL = "AstreiaForgeAnvil"
local TAG_RITUAL_ALTAR = "AstreiaRitualAltar"
local FALLBACK_FORGE_PROMPT_NAME = "StarForgePrompt"
local FALLBACK_GACHA_PROMPT_NAME = "GachaAltarPrompt"

local ANVIL_MAX_DIST = 110
local ANVIL_MAX_DIST_SQ = ANVIL_MAX_DIST * ANVIL_MAX_DIST
local ALTAR_MAX_DIST = 150
local ALTAR_MAX_DIST_SQ = ALTAR_MAX_DIST * ALTAR_MAX_DIST

local COLOR_IDLE_BLUE = Color3.fromRGB(92, 168, 255)
local COLOR_AURORA_TEAL = Color3.fromRGB(88, 236, 218)
local COLOR_GOLD_BRIGHT = Color3.fromRGB(255, 215, 122)
local COLOR_GOLD_LIGHT = Color3.fromRGB(255, 240, 194)
local COLOR_STATUS_IDLE = Color3.fromRGB(184, 224, 248)

-- ============================================================================
-- Helpers
-- ============================================================================

type AnimTarget = {
	instance: Instance,
	isModel: boolean,
	baseCFrame: CFrame,
	hasWorldAmbience: boolean,
}

local function hasAmbienceAttributes(inst: Instance?): boolean
	if not inst or not inst:IsA("Model") then
		return false
	end
	return type(inst:GetAttribute("AstreiaFloat")) == "number"
		or type(inst:GetAttribute("AstreiaSpin")) == "number"
end

local function makeAnimTarget(inst: Instance?): AnimTarget?
	if not inst then
		return nil
	end
	if inst:IsA("BasePart") then
		return {
			instance = inst,
			isModel = false,
			baseCFrame = inst.CFrame,
			hasWorldAmbience = hasAmbienceAttributes(inst.Parent),
		}
	elseif inst:IsA("Model") then
		return {
			instance = inst,
			isModel = true,
			baseCFrame = inst:GetPivot(),
			hasWorldAmbience = hasAmbienceAttributes(inst) or hasAmbienceAttributes(inst.Parent),
		}
	end
	return nil
end

local function applyAnimCFrame(target: AnimTarget, cf: CFrame)
	if not target.instance.Parent then
		return
	end
	if target.isModel then
		(target.instance :: Model):PivotTo(cf)
	else
		(target.instance :: BasePart).CFrame = cf
	end
end

-- Applies an additive world-Y rotation to the child parts of a ring model
-- around its hub position so it composes cleanly with WorldAmbience's PivotTo.
local function rotateRingPartsAdditive(ringModel: Model, deltaRadians: number)
	if math.abs(deltaRadians) < 1e-6 then
		return
	end
	local hubPos = ringModel:GetPivot().Position
	local pivot = CFrame.new(hubPos)
	local step = pivot * CFrame.Angles(0, deltaRadians, 0) * pivot:Inverse()
	local primary = ringModel.PrimaryPart
	for _, desc in ipairs(ringModel:GetDescendants()) do
		if desc:IsA("BasePart") and desc ~= primary then
			desc.CFrame = step * desc.CFrame
		end
	end
end

local function getPlayerOrigin(): Vector3?
	local character = localPlayer.Character
	if character then
		local root = character:FindFirstChild("HumanoidRootPart")
		if root and root:IsA("BasePart") then
			return root.Position
		end
	end
	local camera = Workspace.CurrentCamera
	if camera then
		return camera.CFrame.Position
	end
	return nil
end

local function getInstancePosition(inst: Instance): Vector3?
	if inst:IsA("BasePart") then
		return inst.Position
	elseif inst:IsA("Model") then
		return inst:GetPivot().Position
	end
	local part = inst:FindFirstChildWhichIsA("BasePart", true)
	return if part then part.Position else nil
end

-- ============================================================================
-- Shared Heartbeat Management (active only while at least 1 anvil or altar exists)
-- ============================================================================

local heartbeatConn: RBXScriptConnection? = nil
-- No-op until the real one is assigned below: the first scan of the map calls it before that line runs.
local updateHeartbeatState: () -> () = function() end

-- ============================================================================
-- 1. Star Forge Prompt ("AstreiaForgePrompt" / "StarForgePrompt")
-- ============================================================================

type PromptRecord = {
	triggeredConn: RBXScriptConnection,
	ancestryConn: RBXScriptConnection,
}

local trackedPrompts: { [ProximityPrompt]: PromptRecord } = {}
local taggedPromptContainers: { [Instance]: RBXScriptConnection } = {}

local function untrackForgePrompt(prompt: ProximityPrompt)
	local rec = trackedPrompts[prompt]
	if not rec then
		return
	end
	rec.triggeredConn:Disconnect()
	rec.ancestryConn:Disconnect()
	trackedPrompts[prompt] = nil
end

local function trackPanelPrompt(prompt: ProximityPrompt, panelName: UIBus.PanelName)
	if trackedPrompts[prompt] or not prompt:IsDescendantOf(Workspace) then
		return
	end
	prompt.Enabled = not UIBus.IsFocused()

	local triggeredConn = prompt.Triggered:Connect(function(triggerPlayer: Player)
		if triggerPlayer ~= localPlayer or UIBus.IsFocused() then
			return
		end
		UIBus.OpenPanel:Fire(panelName)
	end)

	local ancestryConn = prompt.AncestryChanged:Connect(function(_, parent)
		if parent == nil then
			untrackForgePrompt(prompt)
		end
	end)

	trackedPrompts[prompt] = {
		triggeredConn = triggeredConn,
		ancestryConn = ancestryConn,
	}
end

local function makePromptTagHandlers(panelName: UIBus.PanelName): ((Instance) -> (), (Instance) -> ())
	local function onTagged(inst: Instance)
		if inst:IsA("ProximityPrompt") then
			trackPanelPrompt(inst, panelName)
			return
		end
		for _, desc in ipairs(inst:GetDescendants()) do
			if desc:IsA("ProximityPrompt") then
				trackPanelPrompt(desc, panelName)
			end
		end
		if not taggedPromptContainers[inst] then
			taggedPromptContainers[inst] = inst.DescendantAdded:Connect(function(desc: Instance)
				if desc:IsA("ProximityPrompt") then
					trackPanelPrompt(desc, panelName)
				end
			end)
		end
	end

	local function onUntagged(inst: Instance)
		if inst:IsA("ProximityPrompt") then
			untrackForgePrompt(inst)
			return
		end
		local conn = taggedPromptContainers[inst]
		if conn then
			conn:Disconnect()
			taggedPromptContainers[inst] = nil
		end
		for _, desc in ipairs(inst:GetDescendants()) do
			if desc:IsA("ProximityPrompt") then
				untrackForgePrompt(desc)
			end
		end
	end

	return onTagged, onUntagged
end

local onForgePromptTagged, onForgePromptUntagged = makePromptTagHandlers("Forge")
local onGachaPromptTagged, onGachaPromptUntagged = makePromptTagHandlers("Gacha")

UIBus.FocusModeChanged:Connect(function(focused: boolean)
	for prompt in pairs(trackedPrompts) do
		if prompt.Parent then
			prompt.Enabled = not focused
		end
	end
end)

for _, inst in ipairs(CollectionService:GetTagged(TAG_FORGE_PROMPT)) do
	onForgePromptTagged(inst)
end
CollectionService:GetInstanceAddedSignal(TAG_FORGE_PROMPT):Connect(onForgePromptTagged)
CollectionService:GetInstanceRemovedSignal(TAG_FORGE_PROMPT):Connect(onForgePromptUntagged)

for _, inst in ipairs(CollectionService:GetTagged(TAG_GACHA_PROMPT)) do
	onGachaPromptTagged(inst)
end
CollectionService:GetInstanceAddedSignal(TAG_GACHA_PROMPT):Connect(onGachaPromptTagged)
CollectionService:GetInstanceRemovedSignal(TAG_GACHA_PROMPT):Connect(onGachaPromptUntagged)

-- Fallback discovery for ProximityPrompts named "StarForgePrompt" / "GachaAltarPrompt" anywhere in Workspace.
Workspace.DescendantAdded:Connect(function(desc: Instance)
	if desc:IsA("ProximityPrompt") then
		if desc.Name == FALLBACK_FORGE_PROMPT_NAME then
			trackPanelPrompt(desc, "Forge")
		elseif desc.Name == FALLBACK_GACHA_PROMPT_NAME then
			trackPanelPrompt(desc, "Gacha")
		end
	end
end)
task.spawn(function()
	for _, desc in ipairs(Workspace:GetDescendants()) do
		if desc:IsA("ProximityPrompt") then
			if desc.Name == FALLBACK_FORGE_PROMPT_NAME then
				trackPanelPrompt(desc, "Forge")
			elseif desc.Name == FALLBACK_GACHA_PROMPT_NAME then
				trackPanelPrompt(desc, "Gacha")
			end
		end
	end
end)

-- ============================================================================
-- 2. Star Forge Anvil ("AstreiaForgeAnvil" -> "ForgePrism" hover & spin)
-- ============================================================================

type AnvilEntry = {
	root: Instance,
	prism: AnimTarget?,
	phase: number,
	resting: boolean,
	descConn: RBXScriptConnection?,
	ancestryConn: RBXScriptConnection?,
}

local forgeAnvils: { [Instance]: AnvilEntry } = {}

local function resolveAnvilPrism(entry: AnvilEntry)
	if entry.prism and entry.prism.instance.Parent then
		return
	end
	local found = entry.root:FindFirstChild("ForgePrism", true)
	if found then
		entry.prism = makeAnimTarget(found)
		entry.resting = true
	end
end

local function removeForgeAnvil(inst: Instance)
	local entry = forgeAnvils[inst]
	if not entry then
		return
	end
	if entry.descConn then
		entry.descConn:Disconnect()
	end
	if entry.ancestryConn then
		entry.ancestryConn:Disconnect()
	end
	forgeAnvils[inst] = nil
	updateHeartbeatState()
end

local function addForgeAnvil(inst: Instance)
	if forgeAnvils[inst] or not inst:IsDescendantOf(Workspace) then
		return
	end
	local entry: AnvilEntry = {
		root = inst,
		prism = nil,
		phase = math.random() * math.pi * 2,
		resting = true,
		descConn = nil,
		ancestryConn = nil,
	}
	resolveAnvilPrism(entry)

	entry.descConn = inst.DescendantAdded:Connect(function(desc: Instance)
		if desc.Name == "ForgePrism" then
			entry.prism = makeAnimTarget(desc)
			entry.resting = true
		end
	end)
	entry.ancestryConn = inst.AncestryChanged:Connect(function(_, parent)
		if parent == nil then
			removeForgeAnvil(inst)
		end
	end)

	forgeAnvils[inst] = entry
	updateHeartbeatState()
end

for _, inst in ipairs(CollectionService:GetTagged(TAG_FORGE_ANVIL)) do
	addForgeAnvil(inst)
end
CollectionService:GetInstanceAddedSignal(TAG_FORGE_ANVIL):Connect(addForgeAnvil)
CollectionService:GetInstanceRemovedSignal(TAG_FORGE_ANVIL):Connect(removeForgeAnvil)

-- ============================================================================
-- 3. Cooperative Ritual Altar ("AstreiaRitualAltar")
-- ============================================================================

type RitualSnapshot = {
	progress: number,
	target: number,
	active: boolean,
	ratio: number,
}

type AltarEntry = {
	root: Instance,
	crystalPart: BasePart?,
	crystalTarget: AnimTarget?,
	crystalLight: PointLight?,
	ring1: AnimTarget?,
	ring2: AnimTarget?,
	ring1Angle: number,
	ring2Angle: number,
	statusLabel: TextLabel?,
	statusStroke: UIStroke?,
	beam: Beam?,
	beamBaseWidth0: number,
	beamBaseWidth1: number,
	resting: boolean,
	descConn: RBXScriptConnection?,
	ancestryConn: RBXScriptConnection?,
}

local ritualAltars: { [Instance]: AltarEntry } = {}

local function readRitualSnapshot(): RitualSnapshot
	local rawTarget = Workspace:GetAttribute("RitualTarget")
	local target = if type(rawTarget) == "number" and rawTarget > 0 then math.floor(rawTarget + 0.5) else 100
	local rawProgress = Workspace:GetAttribute("RitualProgress")
	local progress = if type(rawProgress) == "number" then math.clamp(math.floor(rawProgress + 0.5), 0, target) else 0
	local active = Workspace:GetAttribute("RitualActive") == true
	local ratio = if active then 1 else math.clamp(progress / math.max(1, target), 0, 1)
	return {
		progress = progress,
		target = target,
		active = active,
		ratio = ratio,
	}
end

local ritualState: RitualSnapshot = readRitualSnapshot()

local function applyAltarVisuals(entry: AltarEntry, snap: RitualSnapshot)
	local ratio = snap.ratio
	local active = snap.active

	local crystalColor = if active
		then COLOR_GOLD_BRIGHT
		else COLOR_IDLE_BLUE:Lerp(COLOR_AURORA_TEAL, ratio)

	-- Crystal & PointLight
	local crystal = entry.crystalPart
	if crystal and crystal.Parent then
		crystal.Color = crystalColor
	end
	local light = entry.crystalLight
	if light and light.Parent then
		light.Color = crystalColor
		light.Brightness = if active then 5.2 else (1.1 + ratio * 3.0)
		light.Range = if active then 46 else (16 + ratio * 22)
	end

	-- StatusLabel (BillboardGui / SurfaceGui TextLabel)
	local label = entry.statusLabel
	if label and label.Parent then
		if active then
			label.Text = "BÉNÉDICTION COSMIQUE • x4 CHANCE"
			label.TextColor3 = COLOR_GOLD_BRIGHT
		else
			label.Text = string.format("Rituel • %d / %d", snap.progress, snap.target)
			label.TextColor3 = if ratio >= 0.75 then COLOR_GOLD_LIGHT else COLOR_STATUS_IDLE
		end
	end
	local stroke = entry.statusStroke
	if stroke and stroke.Parent then
		stroke.Color = if active then COLOR_GOLD_BRIGHT else COLOR_AURORA_TEAL
	end

	-- Celestial Beam ("RitualBeam")
	local beam = entry.beam
	if beam and beam.Parent then
		beam.Enabled = true
		beam.LightEmission = 1
		if active then
			beam.Color = ColorSequence.new({
				ColorSequenceKeypoint.new(0, COLOR_GOLD_BRIGHT),
				ColorSequenceKeypoint.new(0.45, COLOR_AURORA_TEAL),
				ColorSequenceKeypoint.new(1, COLOR_GOLD_LIGHT),
			})
			beam.Transparency = NumberSequence.new({
				NumberSequenceKeypoint.new(0, 0.14),
				NumberSequenceKeypoint.new(0.75, 0.24),
				NumberSequenceKeypoint.new(1, 0.88),
			})
			beam.Width0 = math.max(entry.beamBaseWidth0 * 1.65, 5.0)
			beam.Width1 = math.max(entry.beamBaseWidth1 * 1.85, 8.5)
		else
			local coreTrans = 0.96 - ratio * 0.64 -- 0.96 at 0% -> 0.32 at 100%
			local midTrans = math.clamp(coreTrans + 0.08, 0, 1)
			local widthScale = 0.35 + ratio * 0.80 -- 0.35x at 0% -> 1.15x at 100%
			beam.Color = ColorSequence.new({
				ColorSequenceKeypoint.new(0, crystalColor),
				ColorSequenceKeypoint.new(1, COLOR_AURORA_TEAL),
			})
			beam.Transparency = NumberSequence.new({
				NumberSequenceKeypoint.new(0, coreTrans),
				NumberSequenceKeypoint.new(0.7, midTrans),
				NumberSequenceKeypoint.new(1, 0.98),
			})
			beam.Width0 = entry.beamBaseWidth0 * widthScale
			beam.Width1 = entry.beamBaseWidth1 * widthScale
		end
	end
end

local function bindAltarPart(entry: AltarEntry, desc: Instance)
	local name = desc.Name
	if name == "RitualCrystal" then
		if desc:IsA("BasePart") then
			entry.crystalPart = desc
			entry.crystalTarget = makeAnimTarget(desc)
			local light = desc:FindFirstChildOfClass("PointLight")
			if light then
				entry.crystalLight = light
			end
		elseif desc:IsA("Model") then
			entry.crystalTarget = makeAnimTarget(desc)
			local part = desc.PrimaryPart or desc:FindFirstChildWhichIsA("BasePart", true)
			if part then
				entry.crystalPart = part
			end
			local light = desc:FindFirstChildWhichIsA("PointLight", true)
			if light then
				entry.crystalLight = light
			end
		end
	elseif desc:IsA("PointLight") and (not entry.crystalLight or not entry.crystalLight.Parent) then
		if desc.Parent and (desc.Parent.Name == "RitualCrystal" or desc.Name == "RitualLight") then
			entry.crystalLight = desc
		end
	elseif name == "RitualRing1" then
		entry.ring1 = makeAnimTarget(desc)
	elseif name == "RitualRing2" then
		entry.ring2 = makeAnimTarget(desc)
	elseif name == "StatusLabel" and desc:IsA("TextLabel") then
		entry.statusLabel = desc
		local parentObj = desc.Parent
		if parentObj then
			local stroke = parentObj:FindFirstChildOfClass("UIStroke")
			if stroke then
				entry.statusStroke = stroke
			end
		end
	elseif name == "RitualBeam" and desc:IsA("Beam") then
		entry.beam = desc
		entry.beamBaseWidth0 = if desc.Width0 > 0.1 then desc.Width0 else 1.6
		entry.beamBaseWidth1 = if desc.Width1 > 0.1 then desc.Width1 else 3.2
	end
end

local function resolveAltarParts(entry: AltarEntry)
	for _, desc in ipairs(entry.root:GetDescendants()) do
		bindAltarPart(entry, desc)
	end
	if not entry.crystalLight then
		local fallbackLight = entry.root:FindFirstChildWhichIsA("PointLight", true)
		if fallbackLight then
			entry.crystalLight = fallbackLight
		end
	end
end

local function removeRitualAltar(inst: Instance)
	local entry = ritualAltars[inst]
	if not entry then
		return
	end
	if entry.descConn then
		entry.descConn:Disconnect()
	end
	if entry.ancestryConn then
		entry.ancestryConn:Disconnect()
	end
	ritualAltars[inst] = nil
	updateHeartbeatState()
end

local function addRitualAltar(inst: Instance)
	if ritualAltars[inst] or not inst:IsDescendantOf(Workspace) then
		return
	end
	local entry: AltarEntry = {
		root = inst,
		crystalPart = nil,
		crystalTarget = nil,
		crystalLight = nil,
		ring1 = nil,
		ring2 = nil,
		ring1Angle = 0,
		ring2Angle = 0,
		statusLabel = nil,
		statusStroke = nil,
		beam = nil,
		beamBaseWidth0 = 1.6,
		beamBaseWidth1 = 3.2,
		resting = true,
		descConn = nil,
		ancestryConn = nil,
	}
	resolveAltarParts(entry)
	applyAltarVisuals(entry, ritualState)

	entry.descConn = inst.DescendantAdded:Connect(function(desc: Instance)
		bindAltarPart(entry, desc)
		applyAltarVisuals(entry, ritualState)
	end)
	entry.ancestryConn = inst.AncestryChanged:Connect(function(_, parent)
		if parent == nil then
			removeRitualAltar(inst)
		end
	end)

	ritualAltars[inst] = entry
	updateHeartbeatState()
end

local function onRitualAttributesChanged()
	ritualState = readRitualSnapshot()
	for _, entry in pairs(ritualAltars) do
		applyAltarVisuals(entry, ritualState)
	end
end

Workspace:GetAttributeChangedSignal("RitualProgress"):Connect(onRitualAttributesChanged)
Workspace:GetAttributeChangedSignal("RitualTarget"):Connect(onRitualAttributesChanged)
Workspace:GetAttributeChangedSignal("RitualActive"):Connect(onRitualAttributesChanged)

for _, inst in ipairs(CollectionService:GetTagged(TAG_RITUAL_ALTAR)) do
	addRitualAltar(inst)
end
CollectionService:GetInstanceAddedSignal(TAG_RITUAL_ALTAR):Connect(addRitualAltar)
CollectionService:GetInstanceRemovedSignal(TAG_RITUAL_ALTAR):Connect(removeRitualAltar)

-- ============================================================================
-- Heartbeat Animation Loop (distance-culled & ReducedMotion-aware)
-- ============================================================================

local function snapToRest()
	for _, anvil in pairs(forgeAnvils) do
		if not anvil.resting and anvil.prism and not anvil.prism.hasWorldAmbience then
			applyAnimCFrame(anvil.prism, anvil.prism.baseCFrame)
		end
		anvil.resting = true
	end
	for _, altar in pairs(ritualAltars) do
		if not altar.resting then
			if altar.ring1 and not altar.ring1.hasWorldAmbience then
				applyAnimCFrame(altar.ring1, altar.ring1.baseCFrame)
			end
			if altar.ring2 and not altar.ring2.hasWorldAmbience then
				applyAnimCFrame(altar.ring2, altar.ring2.baseCFrame)
			end
			if altar.crystalTarget and not altar.crystalTarget.hasWorldAmbience then
				applyAnimCFrame(altar.crystalTarget, altar.crystalTarget.baseCFrame)
			end
			if altar.crystalLight and altar.crystalLight.Parent then
				altar.crystalLight.Brightness = if ritualState.active then 5.2 else (1.1 + ritualState.ratio * 3.0)
			end
			altar.resting = true
		end
	end
end

local function onHeartbeat(dt: number)
	if Settings.reducedMotion() then
		snapToRest()
		return
	end

	local origin = getPlayerOrigin()
	if not origin then
		return
	end

	local now = os.clock()

	-- Animate Forge Anvil prisms (< 110 studs)
	for _, anvil in pairs(forgeAnvils) do
		local prism = anvil.prism
		if prism and prism.instance.Parent then
			local currentPos = if prism.isModel
				then (prism.instance :: Model):GetPivot().Position
				else (prism.instance :: BasePart).Position
			local delta = currentPos - origin
			if delta.X * delta.X + delta.Y * delta.Y + delta.Z * delta.Z < ANVIL_MAX_DIST_SQ then
				if prism.hasWorldAmbience and not prism.isModel then
					-- Parent ForgePrismGroup is already levitated/spun by WorldAmbience:
					-- gently counter-spin the inner prism core around its own center without detaching it.
					local part = prism.instance :: BasePart
					part.CFrame = part.CFrame * CFrame.Angles(0, -dt * 0.9, 0)
				elseif not prism.hasWorldAmbience then
					local bob = math.sin(now * 1.85 + anvil.phase) * 0.5
					local yaw = now * 0.75 + anvil.phase
					local pos = prism.baseCFrame.Position + Vector3.new(0, bob, 0)
					applyAnimCFrame(prism, CFrame.new(pos) * CFrame.Angles(0, yaw, 0) * prism.baseCFrame.Rotation)
				end
				anvil.resting = false
			end
		end
	end

	-- Animate Ritual Altar rings & crystal pulse (< 150 studs)
	local active = ritualState.active
	local ratio = ritualState.ratio
	local fullSpeed1 = if active then 2.8 else (0.38 + ratio * 1.35)
	local fullSpeed2 = if active then -3.5 else -(0.45 + ratio * 1.65)
	-- Additive speed layered smoothly over WorldAmbience's base ring rotation.
	local extraSpeed1 = if active then 2.45 else (ratio * 1.30)
	local extraSpeed2 = if active then -3.15 else -(ratio * 1.55)

	for _, altar in pairs(ritualAltars) do
		local anchorPos = if altar.crystalPart and altar.crystalPart.Parent
			then altar.crystalPart.Position
			else getInstancePosition(altar.root)
		if anchorPos then
			local delta = anchorPos - origin
			if delta.X * delta.X + delta.Y * delta.Y + delta.Z * delta.Z <= ALTAR_MAX_DIST_SQ then
				altar.ring1Angle = (altar.ring1Angle + dt * fullSpeed1) % (math.pi * 2)
				altar.ring2Angle = (altar.ring2Angle + dt * fullSpeed2) % (math.pi * 2)

				if altar.ring1 and altar.ring1.instance.Parent then
					if altar.ring1.hasWorldAmbience and altar.ring1.isModel then
						rotateRingPartsAdditive(altar.ring1.instance :: Model, dt * extraSpeed1)
					else
						local base = altar.ring1.baseCFrame
						applyAnimCFrame(altar.ring1, CFrame.new(base.Position) * CFrame.Angles(0, altar.ring1Angle, 0) * base.Rotation)
					end
				end

				if altar.ring2 and altar.ring2.instance.Parent then
					if altar.ring2.hasWorldAmbience and altar.ring2.isModel then
						rotateRingPartsAdditive(altar.ring2.instance :: Model, dt * extraSpeed2)
					else
						local base = altar.ring2.baseCFrame
						applyAnimCFrame(altar.ring2, CFrame.new(base.Position) * CFrame.Angles(0, altar.ring2Angle, 0) * base.Rotation)
					end
				end

				if altar.crystalTarget and altar.crystalTarget.instance.Parent and not altar.crystalTarget.hasWorldAmbience then
					local base = altar.crystalTarget.baseCFrame
					local bobAmp = if active then 0.55 else (0.2 + ratio * 0.25)
					local bobFreq = if active then 3.2 else 1.7
					local bob = math.sin(now * bobFreq) * bobAmp
					applyAnimCFrame(
						altar.crystalTarget,
						CFrame.new(base.Position + Vector3.new(0, bob, 0)) * CFrame.Angles(0, altar.ring1Angle * 0.5, 0) * base.Rotation
					)
				end

				if active and altar.crystalLight and altar.crystalLight.Parent then
					altar.crystalLight.Brightness = 5.2 + math.sin(now * 4.5) * 0.9
				end
				altar.resting = false
			end
		end
	end
end

updateHeartbeatState = function()
	local hasWork = next(forgeAnvils) ~= nil or next(ritualAltars) ~= nil
	if hasWork and not heartbeatConn then
		heartbeatConn = RunService.Heartbeat:Connect(onHeartbeat)
	elseif not hasWork and heartbeatConn then
		heartbeatConn:Disconnect()
		heartbeatConn = nil
	end
end

Settings.Changed:Connect(function(key: Settings.Key)
	if key == "ReducedMotion" and Settings.reducedMotion() then
		snapToRest()
	end
end)

updateHeartbeatState()
