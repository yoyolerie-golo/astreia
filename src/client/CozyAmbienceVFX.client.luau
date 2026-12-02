--!strict
--[[
	ASTREIA - Cozy Ambience VFX (Client-only, 60 FPS)
	Adds subtle, low-cost atmospheric life across the archipelago:
	  1. Slow warm fireflies around tree canopies / foliage in FloatingIslands
	     (min 22 studs spacing, max 24 emitters, distance-culled <= 150 studs every 0.6 s).
	  2. Ultra-light drifting twilight petals / stardust in the breeze ahead of
	     the camera (updated every 0.25 s, +12 studs forward).
	  3. Gentle pendulum sway (+-3 deg, 1.1-1.5 rad/s) on hanging lanterns
	     (<= 130 studs, capped at 20 lanterns/frame, resets cleanly on ReducedMotion).

	100% client-side, zero server load, all local instances live inside
	Workspace.AstreiaClientAmbience, and every effect respects Settings.reducedMotion().
]]

local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local clientFolder = script.Parent
assert(clientFolder ~= nil, "[ASTREIA.CozyAmbienceVFX] script.Parent manquant")

local Modules = clientFolder:WaitForChild("Modules")
local Settings = require(Modules:WaitForChild("Settings"))

-- ============================================================================
-- Configuration & performance budgets
-- ============================================================================

local INITIAL_SCAN_DELAY = 1.0

-- 1. Tree canopy fireflies
local FIREFLY_MIN_SPACING = 22
local FIREFLY_MIN_SPACING_SQ = FIREFLY_MIN_SPACING * FIREFLY_MIN_SPACING
local FIREFLY_MAX_POINTS = 24
local FIREFLY_CULL_DIST = 150
local FIREFLY_CULL_DIST_SQ = FIREFLY_CULL_DIST * FIREFLY_CULL_DIST
local FIREFLY_CULL_INTERVAL = 0.6

local COLOR_CHAMPAGNE_GOLD = Color3.fromRGB(242, 214, 143) -- #F2D68F
local COLOR_SOFT_MINT = Color3.fromRGB(207, 232, 184) -- #CFE8B8

-- 2. Drifting twilight petals / stardust
local WIND_UPDATE_INTERVAL = 0.25
local WIND_CAMERA_AHEAD = 12
local WIND_VERTICAL_OFFSET = 1.5
local WIND_LERP_ALPHA = 0.35
local WIND_SNAP_DIST_SQ = 80 * 80

local COLOR_SOFT_TURQUOISE = Color3.fromRGB(142, 214, 210)
local COLOR_WARM_IVORY = Color3.fromRGB(244, 238, 224)

-- 3. Hanging lantern pendulum sway
local LANTERN_CULL_DIST = 130
local LANTERN_CULL_DIST_SQ = LANTERN_CULL_DIST * LANTERN_CULL_DIST
local LANTERN_MAX_PER_FRAME = 20
local LANTERN_SWAY_PRIMARY_RAD = math.rad(2.85)
local LANTERN_SWAY_CROSS_RAD = math.rad(0.75) -- combined peak tilt <= 3.0 deg
local LANTERN_FREQ_MIN = 1.1
local LANTERN_FREQ_MAX = 1.5
local LANTERN_GROUP_RADIUS_SQ = 1.5 * 1.5

-- ============================================================================
-- Local ambience container (Workspace.AstreiaClientAmbience)
-- ============================================================================

local existingRoot = Workspace:FindFirstChild("AstreiaClientAmbience")
if existingRoot then
	existingRoot:Destroy()
end

local ambienceRoot = Instance.new("Folder")
ambienceRoot.Name = "AstreiaClientAmbience"
ambienceRoot.Parent = Workspace

local firefliesFolder = Instance.new("Folder")
firefliesFolder.Name = "Fireflies"
firefliesFolder.Parent = ambienceRoot

-- ============================================================================
-- Types & state
-- ============================================================================

type FireflyEntry = {
	source: Instance,
	position: Vector3,
	anchor: Part,
	emitter: ParticleEmitter,
	enabled: boolean,
	ancestryConn: RBXScriptConnection?,
}

type SwayPartInfo = {
	part: BasePart,
	baseCF: CFrame,
	relCF: CFrame,
	ancestryConn: RBXScriptConnection?,
}

type LanternEntry = {
	kind: "Parts" | "Model",
	parentRef: Instance?,
	model: Model?,
	baseModelPivot: CFrame?,
	relModelPivot: CFrame?,
	modelAncestryConn: RBXScriptConnection?,
	parts: { SwayPartInfo },
	baseCenter: Vector3,
	maxHalfY: number,
	pivotCF: CFrame,
	freq: number,
	phase: number,
	isNeutral: boolean,
}

local fireflies: { FireflyEntry } = {}
local trackedFireflySources: { [Instance]: boolean } = {}

local lanterns: { LanternEntry } = {}
local trackedLanternInstances: { [Instance]: boolean } = {}

local watchedRoots: { [Instance]: { RBXScriptConnection } } = {}
local reducedMotion: boolean = Settings.reducedMotion()

-- ============================================================================
-- Helpers
-- ============================================================================

local function distSq(a: Vector3, b: Vector3): number
	local dx = a.X - b.X
	local dy = a.Y - b.Y
	local dz = a.Z - b.Z
	return dx * dx + dy * dy + dz * dz
end

local function startsWith(text: string, prefix: string): boolean
	return string.sub(text, 1, #prefix) == prefix
end

local function createInvisibleAnchor(name: string, size: Vector3, cf: CFrame, parent: Instance): Part
	local part = Instance.new("Part")
	part.Name = name
	part.Size = size
	part.CFrame = cf
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	part.Transparency = 1
	part.Material = Enum.Material.SmoothPlastic
	part.Parent = parent
	return part
end

local function isUnderExcludedContainer(inst: Instance, stopAt: Instance?): boolean
	local cur: Instance? = inst
	while cur ~= nil and cur ~= stopAt do
		if cur.Name == "AstreiaClientAmbience" or cur.Name == "Displays" then
			return true
		end
		if cur:GetAttribute("AstreiaFloat") ~= nil or cur:GetAttribute("AstreiaSpin") ~= nil then
			return true
		end
		if cur:GetAttribute("EquipmentId") ~= nil then
			return true
		end
		cur = cur.Parent
	end
	return false
end

local function isFoliageName(name: string): boolean
	return startsWith(name, "Canopy")
		or startsWith(name, "Tree")
		or startsWith(name, "StarTree")
		or startsWith(name, "Foliage")
		or startsWith(name, "Bush")
end

local function isLanternName(name: string): boolean
	if
		string.find(name, "Post", 1, true) ~= nil
		or string.find(name, "Pole", 1, true) ~= nil
		or string.find(name, "Arm", 1, true) ~= nil
		or string.find(name, "Stand", 1, true) ~= nil
		or string.find(name, "Base", 1, true) ~= nil
		or string.find(name, "Pillar", 1, true) ~= nil
		or string.find(name, "Prompt", 1, true) ~= nil
		or string.find(name, "Display", 1, true) ~= nil
	then
		return false
	end
	return startsWith(name, "Lantern")
		or startsWith(name, "Lamp")
		or startsWith(name, "HangingLantern")
end

local function hasLanternModelAncestor(inst: Instance, stopAt: Instance?): boolean
	local cur = inst.Parent
	while cur ~= nil and cur ~= stopAt do
		if cur:IsA("Model") and isLanternName(cur.Name) then
			return true
		end
		cur = cur.Parent
	end
	return false
end

-- ============================================================================
-- 1. Slow warm fireflies around tree canopies & bushes
-- ============================================================================

local function removeFireflyEntry(entry: FireflyEntry)
	trackedFireflySources[entry.source] = nil
	if entry.ancestryConn then
		entry.ancestryConn:Disconnect()
		entry.ancestryConn = nil
	end
	if entry.anchor.Parent then
		entry.anchor:Destroy()
	end
	for i = #fireflies, 1, -1 do
		if fireflies[i] == entry then
			table.remove(fireflies, i)
			break
		end
	end
end

local function isFarEnoughFromFireflies(pos: Vector3): boolean
	for _, entry in fireflies do
		if distSq(entry.position, pos) < FIREFLY_MIN_SPACING_SQ then
			return false
		end
	end
	return true
end

local function addFireflyPoint(source: Instance, pos: Vector3)
	if #fireflies >= FIREFLY_MAX_POINTS then
		return
	end
	if trackedFireflySources[source] or not source.Parent then
		return
	end
	if not isFarEnoughFromFireflies(pos) then
		return
	end

	local anchor = createInvisibleAnchor("FireflyAnchor", Vector3.new(7, 4.5, 7), CFrame.new(pos), firefliesFolder)

	local emitter = Instance.new("ParticleEmitter")
	emitter.Name = "CozyFireflies"
	emitter.Color = ColorSequence.new(COLOR_CHAMPAGNE_GOLD, COLOR_SOFT_MINT)
	emitter.Rate = 1.8
	emitter.Lifetime = NumberRange.new(3, 5)
	emitter.Speed = NumberRange.new(0.4, 1.0)
	emitter.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.14),
		NumberSequenceKeypoint.new(0.5, 0.22),
		NumberSequenceKeypoint.new(1, 0.14),
	})
	emitter.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1),
		NumberSequenceKeypoint.new(0.22, 0.15),
		NumberSequenceKeypoint.new(0.5, 0.42),
		NumberSequenceKeypoint.new(0.78, 0.15),
		NumberSequenceKeypoint.new(1, 1),
	})
	emitter.LightEmission = 0.55
	emitter.LightInfluence = 0.2
	emitter.SpreadAngle = Vector2.new(180, 180)
	emitter.Drag = 0.7
	emitter.LockedToPart = false

	local initialEnabled = false
	if not reducedMotion then
		local camera = Workspace.CurrentCamera
		if camera and distSq(pos, camera.CFrame.Position) <= FIREFLY_CULL_DIST_SQ then
			initialEnabled = true
		end
	end
	emitter.Enabled = initialEnabled
	emitter.Parent = anchor

	local entry: FireflyEntry = {
		source = source,
		position = pos,
		anchor = anchor,
		emitter = emitter,
		enabled = initialEnabled,
		ancestryConn = nil,
	}

	entry.ancestryConn = source.AncestryChanged:Connect(function(_, parent)
		if parent == nil then
			removeFireflyEntry(entry)
		end
	end)

	trackedFireflySources[source] = true
	table.insert(fireflies, entry)
end

local function tryRegisterFoliage(instance: Instance, root: Instance)
	if #fireflies >= FIREFLY_MAX_POINTS or trackedFireflySources[instance] then
		return
	end
	if not isFoliageName(instance.Name) then
		return
	end
	if isUnderExcludedContainer(instance, root) then
		return
	end

	if instance:IsA("BasePart") then
		if instance.Transparency >= 0.99 or instance.Name == "Trunk" then
			return
		end
		addFireflyPoint(instance, instance.Position + Vector3.new(0, 0.4, 0))
	elseif instance:IsA("Model") then
		-- Prefer Canopy* parts when present; fallback to model crown for imported trees/bushes.
		local canopyPart: BasePart? = nil
		for _, desc in instance:GetDescendants() do
			if desc:IsA("BasePart") and startsWith(desc.Name, "Canopy") and desc.Transparency < 0.99 then
				canopyPart = desc
				break
			end
		end
		if canopyPart then
			addFireflyPoint(instance, canopyPart.Position + Vector3.new(0, 0.4, 0))
			return
		end
		local hasAnyPart = instance:FindFirstChildWhichIsA("BasePart", true) ~= nil
		if hasAnyPart then
			local boxCf, boxSize = instance:GetBoundingBox()
			if boxSize.Magnitude > 0.5 then
				local crownPos = boxCf.Position + Vector3.new(0, boxSize.Y * 0.22, 0)
				addFireflyPoint(instance, crownPos)
			end
		end
	end
end

local function updateFireflyCulling(forceSync: boolean)
	local camera = Workspace.CurrentCamera
	local camPos = if camera then camera.CFrame.Position else nil

	for i = #fireflies, 1, -1 do
		local entry = fireflies[i]
		if not entry.source.Parent or not entry.anchor.Parent then
			removeFireflyEntry(entry)
			continue
		end

		local shouldEnable = false
		if not reducedMotion and camPos ~= nil then
			shouldEnable = distSq(entry.position, camPos) <= FIREFLY_CULL_DIST_SQ
		end

		if forceSync or shouldEnable ~= entry.enabled then
			entry.enabled = shouldEnable
			entry.emitter.Enabled = shouldEnable
		end
	end
end

-- ============================================================================
-- 2. Drifting twilight petals / stardust ahead of the camera
-- ============================================================================

local windAnchor = createInvisibleAnchor(
	"WindPetalAnchor",
	Vector3.new(20, 10, 20),
	CFrame.new(0, 30, 0),
	ambienceRoot
)

local windEmitter = Instance.new("ParticleEmitter")
windEmitter.Name = "TwilightWindPetals"
windEmitter.Color = ColorSequence.new({
	ColorSequenceKeypoint.new(0, COLOR_SOFT_TURQUOISE),
	ColorSequenceKeypoint.new(0.5, COLOR_WARM_IVORY),
	ColorSequenceKeypoint.new(1, COLOR_CHAMPAGNE_GOLD),
})
windEmitter.Rate = 5
windEmitter.Lifetime = NumberRange.new(4, 6)
windEmitter.Speed = NumberRange.new(1.2, 2.2)
windEmitter.Acceleration = Vector3.new(0.6, -0.15, 0.35)
windEmitter.EmissionDirection = Enum.NormalId.Right
windEmitter.SpreadAngle = Vector2.new(45, 22)
windEmitter.Size = NumberSequence.new({
	NumberSequenceKeypoint.new(0, 0.08),
	NumberSequenceKeypoint.new(0.45, 0.14),
	NumberSequenceKeypoint.new(1, 0.08),
})
windEmitter.Transparency = NumberSequence.new({
	NumberSequenceKeypoint.new(0, 1),
	NumberSequenceKeypoint.new(0.18, 0.18),
	NumberSequenceKeypoint.new(0.78, 0.24),
	NumberSequenceKeypoint.new(1, 1),
})
windEmitter.LightEmission = 0.45
windEmitter.LightInfluence = 0.25
windEmitter.Rotation = NumberRange.new(0, 360)
windEmitter.RotSpeed = NumberRange.new(-30, 30)
windEmitter.Drag = 0.35
windEmitter.LockedToPart = false
windEmitter.Enabled = not reducedMotion
windEmitter.Parent = windAnchor

local windAnchorInitialized = false

local function updateWindAnchor()
	local camera = Workspace.CurrentCamera
	if not camera then
		return
	end
	local camCF = camera.CFrame
	local targetPos = camCF.Position + camCF.LookVector * WIND_CAMERA_AHEAD + Vector3.new(0, WIND_VERTICAL_OFFSET, 0)

	if not windAnchorInitialized or distSq(windAnchor.Position, targetPos) > WIND_SNAP_DIST_SQ then
		windAnchorInitialized = true
		windAnchor.CFrame = CFrame.new(targetPos)
	else
		local nextPos = windAnchor.Position:Lerp(targetPos, WIND_LERP_ALPHA)
		windAnchor.CFrame = CFrame.new(nextPos)
	end
end

-- ============================================================================
-- 3. Gentle pendulum sway on hanging lanterns
-- ============================================================================

local function resetLanternToNeutral(entry: LanternEntry)
	if entry.isNeutral then
		return
	end
	if entry.kind == "Model" then
		local m = entry.model
		local basePivot = entry.baseModelPivot
		if m and m.Parent and basePivot then
			m:PivotTo(basePivot)
		end
	else
		for _, info in entry.parts do
			if info.part.Parent then
				info.part.CFrame = info.baseCF
			end
		end
	end
	entry.isNeutral = true
end

local function resetAllLanternsToNeutral()
	for i = #lanterns, 1, -1 do
		resetLanternToNeutral(lanterns[i])
	end
end

local function removeLanternEntry(entry: LanternEntry)
	if entry.model then
		trackedLanternInstances[entry.model] = nil
	end
	if entry.modelAncestryConn then
		entry.modelAncestryConn:Disconnect()
		entry.modelAncestryConn = nil
	end
	for _, info in entry.parts do
		trackedLanternInstances[info.part] = nil
		if info.ancestryConn then
			info.ancestryConn:Disconnect()
			info.ancestryConn = nil
		end
	end
	table.clear(entry.parts)
	for i = #lanterns, 1, -1 do
		if lanterns[i] == entry then
			table.remove(lanterns, i)
			break
		end
	end
end

local function recomputePartsGroupPivot(entry: LanternEntry)
	local pivotPos = entry.baseCenter + Vector3.new(0, math.max(0.65, entry.maxHalfY), 0)
	local pivotCF = CFrame.new(pivotPos)
	entry.pivotCF = pivotCF
	for _, info in entry.parts do
		info.relCF = pivotCF:ToObjectSpace(info.baseCF)
	end
end

local function findSiblingLanternGroup(parent: Instance?, pos: Vector3): LanternEntry?
	if not parent then
		return nil
	end
	for _, entry in lanterns do
		if entry.kind == "Parts" and entry.parentRef == parent then
			if distSq(entry.baseCenter, pos) <= LANTERN_GROUP_RADIUS_SQ then
				return entry
			end
		end
	end
	return nil
end

local function registerLanternPart(part: BasePart, root: Instance)
	if trackedLanternInstances[part] or not part.Parent then
		return
	end
	if not part.Anchored or part.Transparency >= 0.99 then
		return
	end
	if hasLanternModelAncestor(part, root) then
		return
	end

	local existingGroup = findSiblingLanternGroup(part.Parent, part.Position)
	if existingGroup then
		trackedLanternInstances[part] = true
		local halfY = part.Size.Y * 0.5
		local partInfo: SwayPartInfo = {
			part = part,
			baseCF = part.CFrame,
			relCF = existingGroup.pivotCF:ToObjectSpace(part.CFrame),
			ancestryConn = nil,
		}
		partInfo.ancestryConn = part.AncestryChanged:Connect(function(_, newParent)
			if newParent == nil then
				trackedLanternInstances[part] = nil
				if partInfo.ancestryConn then
					partInfo.ancestryConn:Disconnect()
					partInfo.ancestryConn = nil
				end
				for idx = #existingGroup.parts, 1, -1 do
					if existingGroup.parts[idx] == partInfo then
						table.remove(existingGroup.parts, idx)
						break
					end
				end
				if #existingGroup.parts == 0 then
					removeLanternEntry(existingGroup)
				end
			end
		end)
		table.insert(existingGroup.parts, partInfo)
		if halfY > existingGroup.maxHalfY then
			existingGroup.maxHalfY = halfY
			recomputePartsGroupPivot(existingGroup)
		end
		return
	end

	local baseCenter = part.Position
	local halfY = part.Size.Y * 0.5
	local pivotPos = baseCenter + Vector3.new(0, math.max(0.65, halfY), 0)
	local pivotCF = CFrame.new(pivotPos)

	local partInfo: SwayPartInfo = {
		part = part,
		baseCF = part.CFrame,
		relCF = pivotCF:ToObjectSpace(part.CFrame),
		ancestryConn = nil,
	}

	local entry: LanternEntry = {
		kind = "Parts",
		parentRef = part.Parent,
		model = nil,
		baseModelPivot = nil,
		relModelPivot = nil,
		modelAncestryConn = nil,
		parts = { partInfo },
		baseCenter = baseCenter,
		maxHalfY = halfY,
		pivotCF = pivotCF,
		freq = LANTERN_FREQ_MIN + math.random() * (LANTERN_FREQ_MAX - LANTERN_FREQ_MIN),
		phase = math.random() * math.pi * 2,
		isNeutral = true,
	}

	partInfo.ancestryConn = part.AncestryChanged:Connect(function(_, newParent)
		if newParent == nil then
			trackedLanternInstances[part] = nil
			if partInfo.ancestryConn then
				partInfo.ancestryConn:Disconnect()
				partInfo.ancestryConn = nil
			end
			for idx = #entry.parts, 1, -1 do
				if entry.parts[idx] == partInfo then
					table.remove(entry.parts, idx)
					break
				end
			end
			if #entry.parts == 0 then
				removeLanternEntry(entry)
			end
		end
	end)

	trackedLanternInstances[part] = true
	table.insert(lanterns, entry)
end

local function registerLanternModel(m: Model)
	if trackedLanternInstances[m] or not m.Parent then
		return
	end

	-- Skip models that contain a grounded structural post/pole so we only sway hanging lanterns.
	local hasAnchoredPart = false
	for _, desc in m:GetDescendants() do
		if desc:IsA("BasePart") then
			if
				string.find(desc.Name, "Post", 1, true) ~= nil
				or string.find(desc.Name, "Pole", 1, true) ~= nil
			then
				return
			end
			if desc.Anchored then
				hasAnchoredPart = true
			end
		end
	end
	if not hasAnchoredPart then
		return
	end

	local boxCf, boxSize = m:GetBoundingBox()
	if boxSize.Magnitude <= 0.05 then
		return
	end

	local pivotPos = boxCf.Position + Vector3.new(0, boxSize.Y * 0.5, 0)
	local pivotCF = CFrame.new(pivotPos)
	local basePivot = m:GetPivot()

	local entry: LanternEntry = {
		kind = "Model",
		parentRef = m.Parent,
		model = m,
		baseModelPivot = basePivot,
		relModelPivot = pivotCF:ToObjectSpace(basePivot),
		modelAncestryConn = nil,
		parts = {},
		baseCenter = boxCf.Position,
		maxHalfY = boxSize.Y * 0.5,
		pivotCF = pivotCF,
		freq = LANTERN_FREQ_MIN + math.random() * (LANTERN_FREQ_MAX - LANTERN_FREQ_MIN),
		phase = math.random() * math.pi * 2,
		isNeutral = true,
	}

	entry.modelAncestryConn = m.AncestryChanged:Connect(function(_, newParent)
		if newParent == nil then
			removeLanternEntry(entry)
		end
	end)

	trackedLanternInstances[m] = true
	table.insert(lanterns, entry)
end

local function tryRegisterLantern(instance: Instance, root: Instance)
	if trackedLanternInstances[instance] or not instance.Parent then
		return
	end
	if not isLanternName(instance.Name) then
		return
	end
	if isUnderExcludedContainer(instance, root) then
		return
	end

	if instance:IsA("BasePart") then
		registerLanternPart(instance, root)
	elseif instance:IsA("Model") then
		registerLanternModel(instance)
	end
end

-- ============================================================================
-- FloatingIslands scanner (deferred initial scan + dynamic DescendantAdded)
-- ============================================================================

local function inspectDescendant(desc: Instance, root: Instance)
	if not desc.Parent or not root.Parent then
		return
	end
	tryRegisterFoliage(desc, root)
	tryRegisterLantern(desc, root)
end

local function watchFloatingIslands(root: Instance)
	if watchedRoots[root] then
		return
	end

	local conns: { RBXScriptConnection } = {}
	watchedRoots[root] = conns

	table.insert(conns, root.AncestryChanged:Connect(function(_, newParent)
		if newParent == nil then
			local list = watchedRoots[root]
			watchedRoots[root] = nil
			if list then
				for _, conn in list do
					conn:Disconnect()
				end
			end
		end
	end))

	table.insert(conns, root.DescendantAdded:Connect(function(descendant)
		-- Wait a frame so newly parented models have their parts populated.
		task.defer(inspectDescendant, descendant, root)
	end))

	-- Deferred initial scan (1 s) to let MapBuilder finish constructing the archipelago.
	task.delay(INITIAL_SCAN_DELAY, function()
		if not root.Parent or not ambienceRoot.Parent then
			return
		end
		for _, descendant in root:GetDescendants() do
			inspectDescendant(descendant, root)
		end
		updateFireflyCulling(true)
	end)
end

task.spawn(function()
	local islands = Workspace:WaitForChild("FloatingIslands", 60)
	if islands then
		watchFloatingIslands(islands)
	end
end)

Workspace.ChildAdded:Connect(function(child)
	if child.Name == "FloatingIslands" then
		task.defer(watchFloatingIslands, child)
	end
end)

-- ============================================================================
-- Settings reactivity (ReducedMotion)
-- ============================================================================

local function applyReducedMotionState(isReduced: boolean)
	reducedMotion = isReduced
	windEmitter.Enabled = not isReduced
	if isReduced then
		for i = #fireflies, 1, -1 do
			local entry = fireflies[i]
			if entry.enabled then
				entry.enabled = false
				entry.emitter.Enabled = false
			end
		end
		resetAllLanternsToNeutral()
	else
		updateFireflyCulling(true)
	end
end

Settings.Changed:Connect(function(key, _value)
	if key == "ReducedMotion" then
		applyReducedMotionState(Settings.reducedMotion())
	end
end)

-- ============================================================================
-- Main client loop (throttled culling + 60 FPS lantern sway)
-- ============================================================================

local fireflyCullAccum = 0
local windUpdateAccum = WIND_UPDATE_INTERVAL -- update on first available frame

RunService.RenderStepped:Connect(function(dt: number)
	if not ambienceRoot.Parent then
		return
	end

	-- 1. Throttled wind petals anchor update (every 0.25 s)
	windUpdateAccum += dt
	if windUpdateAccum >= WIND_UPDATE_INTERVAL then
		windUpdateAccum = 0
		if not reducedMotion then
			updateWindAnchor()
		end
	end

	-- 2. Throttled firefly distance culling (every 0.6 s)
	fireflyCullAccum += dt
	if fireflyCullAccum >= FIREFLY_CULL_INTERVAL then
		fireflyCullAccum = 0
		updateFireflyCulling(false)
	end

	-- 3. Smooth pendulum sway on nearby lanterns (paused & reset when ReducedMotion is active)
	if reducedMotion then
		return
	end

	local camera = Workspace.CurrentCamera
	if not camera then
		return
	end
	local camPos = camera.CFrame.Position
	local t = os.clock()
	local animatedCount = 0

	for i = #lanterns, 1, -1 do
		local entry = lanterns[i]

		if entry.kind == "Model" then
			local m = entry.model
			local relPivot = entry.relModelPivot
			if not m or not m.Parent or not relPivot then
				removeLanternEntry(entry)
				continue
			end

			if animatedCount < LANTERN_MAX_PER_FRAME and distSq(entry.baseCenter, camPos) <= LANTERN_CULL_DIST_SQ then
				animatedCount += 1
				local angleZ = LANTERN_SWAY_PRIMARY_RAD * math.sin(t * entry.freq + entry.phase)
				local angleX = LANTERN_SWAY_CROSS_RAD * math.cos(t * (entry.freq * 0.65) + entry.phase)
				local swayCF = entry.pivotCF * CFrame.Angles(angleX, 0, angleZ)
				m:PivotTo(swayCF * relPivot)
				entry.isNeutral = false
			elseif not entry.isNeutral then
				resetLanternToNeutral(entry)
			end
		else
			if #entry.parts == 0 then
				removeLanternEntry(entry)
				continue
			end

			if animatedCount < LANTERN_MAX_PER_FRAME and distSq(entry.baseCenter, camPos) <= LANTERN_CULL_DIST_SQ then
				animatedCount += 1
				local angleZ = LANTERN_SWAY_PRIMARY_RAD * math.sin(t * entry.freq + entry.phase)
				local angleX = LANTERN_SWAY_CROSS_RAD * math.cos(t * (entry.freq * 0.65) + entry.phase)
				local swayCF = entry.pivotCF * CFrame.Angles(angleX, 0, angleZ)

				for pIdx = #entry.parts, 1, -1 do
					local info = entry.parts[pIdx]
					if info.part.Parent then
						info.part.CFrame = swayCF * info.relCF
					else
						trackedLanternInstances[info.part] = nil
						if info.ancestryConn then
							info.ancestryConn:Disconnect()
							info.ancestryConn = nil
						end
						table.remove(entry.parts, pIdx)
					end
				end

				if #entry.parts == 0 then
					removeLanternEntry(entry)
				else
					entry.isNeutral = false
				end
			elseif not entry.isNeutral then
				resetLanternToNeutral(entry)
			end
		end
	end
end)
