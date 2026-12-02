--!strict
--[[
	ASTREIA - Tutorial Starlight Guide Beam (V6 Phase 1)
	Cozy bioluminescent ground-hugging ribbon (Beam + gentle golden sparkles) guiding
	new players through onboarding steps:
	  - Step 1 (FirstCatch): nearest active unreserved star in Workspace.SpawnedStars
	    (prioritizing SanctuaryIsle / < 220 studs), auto-retargeting on capture/despawn.
	  - Step 2 (FirstGacha): Liora (Workspace.SanctuaryNPCs), WishingWell
	    (Workspace.SanctuaryProps), GachaAltar (Workspace.FloatingIslands.SanctuaryIsle),
	    or fallback SanctuaryIsle.Center + (0, 1.5, 0).
	  - Step 3 (FirstEquipAura) or UIBus.IsFocused(): cleanly hidden.
	  - TutorialCompleted == true: destroys Beam, Attachments, target Part, particles,
	    and disconnects all connections (0 CPU cost post-tutorial).
	Respects LocalPlayer CharacterAdded/CharacterRemoving and Settings.reducedMotion().
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Types = require(Shared:WaitForChild("Types"))

local Modules = script.Parent:WaitForChild("Modules")
local ClientState = require(Modules:WaitForChild("ClientState"))
local UIBus = require(Modules:WaitForChild("UIBus"))
local Settings = require(Modules:WaitForChild("Settings"))

local localPlayer = Players.LocalPlayer

-- ============================================================================
-- Constants & Palette
-- ============================================================================

local COLOR_GOLD = Color3.fromHex("#E6C27A")
local COLOR_AURORA = Color3.fromHex("#76CECC")

local START_ATTACHMENT_OFFSET = Vector3.new(0, -1.8, 0)
local FALLBACK_SANCTUARY_CENTER = Vector3.new(0, 60, 0)
local STEP2_FALLBACK_OFFSET = Vector3.new(0, 1.5, 0)

local PREFERRED_STAR_DISTANCE = 220
local MIN_BEAM_DISTANCE = 2.5
local STAR_RESCAN_INTERVAL = 0.45
local STEP2_RESCAN_INTERVAL = 1.0

local PARTICLE_RATE_NORMAL = 5
local PARTICLE_RATE_REDUCED = 2

-- ============================================================================
-- Helpers
-- ============================================================================

local function getSanctuaryCenter(): Vector3
	local islandsById = Config.IslandsById
	if islandsById and islandsById.SanctuaryIsle then
		return islandsById.SanctuaryIsle.Center
	end
	return FALLBACK_SANCTUARY_CENTER
end

local function getInstancePosition(inst: Instance): Vector3?
	if inst:IsA("BasePart") then
		return inst.Position
	elseif inst:IsA("Model") then
		local primary = inst.PrimaryPart
		if primary then
			return primary.Position
		end
		return inst:GetPivot().Position
	end
	return nil
end

local function isTutorialDoneFromProfile(profile: Types.PlayerProfile?): boolean
	if profile == nil then
		return false
	end
	local tutorial = profile.Tutorial
	if tutorial == nil then
		return false
	end
	return tutorial.Completed == true or tutorial.Skipped == true
end

local function isStarAvailable(star: Instance, now: number): boolean
	if not star.Parent then
		return false
	end
	if star:GetAttribute("IsReserved") == true then
		return false
	end
	local expiresAt = star:GetAttribute("ExpiresAt")
	if type(expiresAt) == "number" and expiresAt <= now then
		return false
	end
	return true
end

local function findNearestStar(hrpPos: Vector3): Instance?
	local folder = Workspace:FindFirstChild("SpawnedStars")
	if not folder then
		return nil
	end

	local now = Workspace:GetServerTimeNow()
	local bestSanctuaryNear: Instance? = nil
	local bestSanctuaryNearDist = PREFERRED_STAR_DISTANCE

	local bestAnyNear: Instance? = nil
	local bestAnyNearDist = PREFERRED_STAR_DISTANCE

	local bestFallback: Instance? = nil
	local bestFallbackDist = math.huge

	for _, child in folder:GetChildren() do
		if isStarAvailable(child, now) then
			local pos = getInstancePosition(child)
			if pos then
				local dist = (pos - hrpPos).Magnitude
				local islandId = child:GetAttribute("IslandId")

				if islandId == "SanctuaryIsle" and dist < bestSanctuaryNearDist then
					bestSanctuaryNear = child
					bestSanctuaryNearDist = dist
				end
				if dist < bestAnyNearDist then
					bestAnyNear = child
					bestAnyNearDist = dist
				end
				if dist < bestFallbackDist then
					bestFallback = child
					bestFallbackDist = dist
				end
			end
		end
	end

	return bestSanctuaryNear or bestAnyNear or bestFallback
end

local function findChildMatchingName(parent: Instance, exactNames: { string }, substring: string?): Instance?
	for _, exact in exactNames do
		local found = parent:FindFirstChild(exact)
		if found then
			return found
		end
	end
	if substring then
		for _, child in parent:GetChildren() do
			if string.find(child.Name, substring, 1, true) ~= nil then
				return child
			end
		end
	end
	return nil
end

local function resolveStep2Target(): (Instance?, Vector3)
	-- 1. Liora in Workspace.SanctuaryNPCs
	local npcsFolder = Workspace:FindFirstChild("SanctuaryNPCs")
	if npcsFolder then
		local liora = findChildMatchingName(npcsFolder, { "Liora", "LioraAstronomer" }, "Liora")
		if liora then
			local pos = getInstancePosition(liora)
			if pos then
				return liora, pos + Vector3.new(0, 1.2, 0)
			end
		end
	end

	-- 2. WishingWell (or LioraAstronomer) in Workspace.SanctuaryProps
	local propsFolder = Workspace:FindFirstChild("SanctuaryProps")
	if propsFolder then
		local well = propsFolder:FindFirstChild("WishingWell")
		if well then
			local pos = getInstancePosition(well)
			if pos then
				return well, pos + Vector3.new(0, 1.5, 0)
			end
		end
		local lioraProp = findChildMatchingName(propsFolder, { "LioraAstronomer", "Liora" }, "Liora")
		if lioraProp then
			local pos = getInstancePosition(lioraProp)
			if pos then
				return lioraProp, pos + Vector3.new(0, 1.2, 0)
			end
		end
	end

	-- 3. GachaAltar in Workspace.FloatingIslands.SanctuaryIsle
	local islandsFolder = Workspace:FindFirstChild("FloatingIslands")
	local sanctuary = if islandsFolder then islandsFolder:FindFirstChild("SanctuaryIsle") else nil
	if sanctuary then
		local altar = sanctuary:FindFirstChild("GachaAltar", true)
		if not altar then
			for _, desc in sanctuary:GetDescendants() do
				if desc:IsA("Model") and desc:GetAttribute("AstreiaRole") == "GachaAltar" then
					altar = desc
					break
				end
			end
		end
		if altar then
			local pos = getInstancePosition(altar)
			if pos then
				return altar, pos + Vector3.new(0, 1.5, 0)
			end
		end
	end

	-- 4. Fallback: SanctuaryIsle center + (0, 1.5, 0)
	return nil, getSanctuaryCenter() + STEP2_FALLBACK_OFFSET
end

-- ============================================================================
-- Active Guide Controller (zero-overhead teardown on completion)
-- ============================================================================

local active = false
local connections: { RBXScriptConnection } = {}
local starWatchConns: { RBXScriptConnection } = {}
local completedWatchConn: RBXScriptConnection? = nil

local targetPart: Part? = nil
local attachment0: Attachment? = nil
local attachment1: Attachment? = nil
local guideBeam: Beam? = nil
local targetEmitter: ParticleEmitter? = nil

local currentHrp: BasePart? = nil
local currentStep: number? = nil
local isFocused = false

local trackedStar: Instance? = nil
local step2TargetInst: Instance? = nil
local step2CachedPos: Vector3? = nil

local starRescanTimer = 0
local step2RescanTimer = 0
local charBindToken = 0

local function disconnectList(list: { RBXScriptConnection })
	for _, conn in list do
		conn:Disconnect()
	end
	table.clear(list)
end

local function clearTrackedStar()
	disconnectList(starWatchConns)
	trackedStar = nil
end

local function setVisualsEnabled(beamOn: boolean, emitterOn: boolean)
	if guideBeam then
		guideBeam.Enabled = beamOn
	end
	if targetEmitter then
		targetEmitter.Enabled = emitterOn
	end
end

local function detachCharacter()
	charBindToken += 1
	currentHrp = nil
	if guideBeam then
		guideBeam.Attachment0 = nil
		guideBeam.Enabled = false
	end
	if attachment0 then
		attachment0:Destroy()
		attachment0 = nil
	end
	if targetEmitter then
		targetEmitter.Enabled = false
	end
end

local function bindCharacter(character: Model?)
	detachCharacter()
	if not active or not character then
		return
	end

	local token = charBindToken
	task.spawn(function()
		local root = character:FindFirstChild("HumanoidRootPart") or character:WaitForChild("HumanoidRootPart", 10)
		if not active or token ~= charBindToken or localPlayer.Character ~= character then
			return
		end
		if not root or not root:IsA("BasePart") or not root.Parent then
			return
		end

		local a0 = Instance.new("Attachment")
		a0.Name = "AstreiaGuideStart"
		a0.Position = START_ATTACHMENT_OFFSET
		a0.Parent = root

		attachment0 = a0
		currentHrp = root

		if guideBeam and guideBeam.Parent then
			guideBeam.Attachment0 = a0
		end
	end)
end

local function selectStarTarget(forceRescan: boolean)
	local hrp = currentHrp
	if not hrp or not hrp.Parent then
		clearTrackedStar()
		return
	end

	local now = Workspace:GetServerTimeNow()
	if not forceRescan and trackedStar and isStarAvailable(trackedStar, now) then
		return
	end

	local candidate = findNearestStar(hrp.Position)
	if candidate == trackedStar then
		return
	end

	clearTrackedStar()
	trackedStar = candidate

	if candidate then
		table.insert(
			starWatchConns,
			candidate:GetAttributeChangedSignal("IsReserved"):Connect(function()
				if active and currentStep == 1 and candidate:GetAttribute("IsReserved") == true then
					selectStarTarget(true)
				end
			end)
		)
		table.insert(
			starWatchConns,
			candidate.AncestryChanged:Connect(function(_, parent)
				if active and currentStep == 1 and parent == nil then
					selectStarTarget(true)
				end
			end)
		)
	end
end

local function updateEmitterRate()
	if targetEmitter then
		targetEmitter.Rate = if Settings.reducedMotion() then PARTICLE_RATE_REDUCED else PARTICLE_RATE_NORMAL
	end
end

local function updateBeamGeometry(hrp: BasePart, goalPos: Vector3)
	local part = targetPart
	local a0 = attachment0
	local a1 = attachment1
	local beam = guideBeam
	if not part or not a0 or not a1 or not beam then
		return
	end

	part.CFrame = CFrame.new(goalPos)

	local startPos = hrp.Position + START_ATTACHMENT_OFFSET
	local delta = goalPos - startPos
	local dist = delta.Magnitude

	if dist < MIN_BEAM_DISTANCE then
		setVisualsEnabled(false, true)
		return
	end

	local flatDelta = Vector3.new(delta.X, 0, delta.Z)
	local flatDir = if flatDelta.Magnitude > 0.05 then flatDelta.Unit else Vector3.new(0, 0, 1)

	-- Gentle ground-hugging curve pointing cleanly from player toward the target
	local startTangentWorld = (flatDir + Vector3.new(0, 0.14, 0)).Unit
	local endTangentWorld = (flatDir - Vector3.new(0, 0.22, 0)).Unit

	a0.Axis = hrp.CFrame:VectorToObjectSpace(startTangentWorld)
	a1.Axis = endTangentWorld

	local curveMag = math.clamp(dist * 0.16, 0.5, 5.5)
	beam.CurveSize0 = curveMag
	beam.CurveSize1 = curveMag

	setVisualsEnabled(true, true)
end

local function stepUpdate(dt: number)
	if not active then
		return
	end

	if isFocused or currentStep == 3 or currentStep == nil or currentStep >= 4 then
		setVisualsEnabled(false, false)
		return
	end

	local hrp = currentHrp
	if not hrp or not hrp.Parent then
		setVisualsEnabled(false, false)
		return
	end

	if currentStep == 1 then
		starRescanTimer += dt
		local now = Workspace:GetServerTimeNow()
		if trackedStar == nil or not isStarAvailable(trackedStar, now) or starRescanTimer >= STAR_RESCAN_INTERVAL then
			starRescanTimer = 0
			selectStarTarget(true)
		end

		local targetPos = if trackedStar then getInstancePosition(trackedStar) else nil
		if targetPos then
			updateBeamGeometry(hrp, targetPos)
		else
			setVisualsEnabled(false, false)
		end
	elseif currentStep == 2 then
		step2RescanTimer += dt
		local needsResolve = step2CachedPos == nil
			or (step2TargetInst ~= nil and step2TargetInst.Parent == nil)
			or (step2TargetInst == nil and step2RescanTimer >= STEP2_RESCAN_INTERVAL)

		if needsResolve then
			step2RescanTimer = 0
			local inst, pos = resolveStep2Target()
			step2TargetInst = inst
			step2CachedPos = pos
		elseif step2TargetInst and step2TargetInst.Parent then
			local livePos = getInstancePosition(step2TargetInst)
			if livePos then
				step2CachedPos = livePos + Vector3.new(0, 1.4, 0)
			end
		end

		if step2CachedPos then
			updateBeamGeometry(hrp, step2CachedPos)
		else
			setVisualsEnabled(false, false)
		end
	else
		setVisualsEnabled(false, false)
	end
end

local function stopGuide(permanent: boolean)
	active = false
	clearTrackedStar()
	disconnectList(connections)
	detachCharacter()

	if guideBeam then
		guideBeam:Destroy()
		guideBeam = nil
	end
	if targetEmitter then
		targetEmitter:Destroy()
		targetEmitter = nil
	end
	if attachment1 then
		attachment1:Destroy()
		attachment1 = nil
	end
	if targetPart then
		targetPart:Destroy()
		targetPart = nil
	end

	step2TargetInst = nil
	step2CachedPos = nil

	if permanent and completedWatchConn then
		completedWatchConn:Disconnect()
		completedWatchConn = nil
	end
end

local function bindSpawnedStarsFolder(folder: Instance)
	table.insert(
		connections,
		folder.ChildAdded:Connect(function()
			if active and currentStep == 1 then
				selectStarTarget(true)
			end
		end)
	)
	table.insert(
		connections,
		folder.ChildRemoved:Connect(function(child: Instance)
			if active and currentStep == 1 and child == trackedStar then
				selectStarTarget(true)
			end
		end)
	)
end

local function startGuide()
	if active or localPlayer:GetAttribute("TutorialCompleted") == true then
		return
	end
	active = true

	-- Invisible, non-interactive world anchor for Attachment1 + sparkles
	local part = Instance.new("Part")
	part.Name = "AstreiaTutorialGuideTarget"
	part.Size = Vector3.new(1, 1, 1)
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	part.Transparency = 1
	part.CFrame = CFrame.new(getSanctuaryCenter() + STEP2_FALLBACK_OFFSET)
	part.Parent = Workspace
	targetPart = part

	local a1 = Instance.new("Attachment")
	a1.Name = "AstreiaGuideEnd"
	a1.Position = Vector3.zero
	a1.Parent = part
	attachment1 = a1

	local beam = Instance.new("Beam")
	beam.Name = "AstreiaTutorialBeam"
	beam.Attachment1 = a1
	beam.Color = ColorSequence.new(COLOR_GOLD, COLOR_AURORA)
	beam.Width0 = 0.22
	beam.Width1 = 0.55
	beam.LightEmission = 0.65
	beam.LightInfluence = 0
	beam.FaceCamera = true
	beam.Segments = 18
	beam.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.72),
		NumberSequenceKeypoint.new(0.15, 0.28),
		NumberSequenceKeypoint.new(0.85, 0.24),
		NumberSequenceKeypoint.new(1, 0.58),
	})
	beam.Enabled = false
	beam.Parent = part
	guideBeam = beam

	local emitter = Instance.new("ParticleEmitter")
	emitter.Name = "AstreiaTutorialSparks"
	emitter.Color = ColorSequence.new(COLOR_GOLD, COLOR_AURORA)
	emitter.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.12),
		NumberSequenceKeypoint.new(0.4, 0.24),
		NumberSequenceKeypoint.new(1, 0),
	})
	emitter.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1),
		NumberSequenceKeypoint.new(0.25, 0.22),
		NumberSequenceKeypoint.new(1, 1),
	})
	emitter.LightEmission = 0.65
	emitter.LightInfluence = 0
	emitter.Lifetime = NumberRange.new(1.4, 2.4)
	emitter.Speed = NumberRange.new(0.5, 1.4)
	emitter.SpreadAngle = Vector2.new(35, 35)
	emitter.EmissionDirection = Enum.NormalId.Top
	emitter.Acceleration = Vector3.new(0, 0.35, 0)
	emitter.Rate = if Settings.reducedMotion() then PARTICLE_RATE_REDUCED else PARTICLE_RATE_NORMAL
	emitter.Enabled = false
	emitter.Parent = a1
	targetEmitter = emitter

	-- Read initial step & focus states
	local stepAttr = localPlayer:GetAttribute("TutorialCurrentStep")
	currentStep = if type(stepAttr) == "number" then stepAttr else nil
	isFocused = UIBus.IsFocused()
	starRescanTimer = STAR_RESCAN_INTERVAL
	step2RescanTimer = STEP2_RESCAN_INTERVAL

	-- Character lifecycle
	table.insert(
		connections,
		localPlayer.CharacterAdded:Connect(function(character: Model)
			bindCharacter(character)
		end)
	)
	table.insert(
		connections,
		localPlayer.CharacterRemoving:Connect(function()
			detachCharacter()
		end)
	)
	if localPlayer.Character then
		bindCharacter(localPlayer.Character)
	end

	-- Step changes
	table.insert(
		connections,
		localPlayer:GetAttributeChangedSignal("TutorialCurrentStep"):Connect(function()
			local nextStep = localPlayer:GetAttribute("TutorialCurrentStep")
			currentStep = if type(nextStep) == "number" then nextStep else nil
			clearTrackedStar()
			step2TargetInst = nil
			step2CachedPos = nil
			starRescanTimer = STAR_RESCAN_INTERVAL
			step2RescanTimer = STEP2_RESCAN_INTERVAL
			if currentStep == 3 or currentStep == nil or currentStep >= 4 then
				setVisualsEnabled(false, false)
			end
		end)
	)

	-- Focus mode (intro, catch minigame, gacha reveal, mythic cutscene)
	table.insert(
		connections,
		UIBus.FocusModeChanged:Connect(function(focused: boolean)
			isFocused = focused
			if focused then
				setVisualsEnabled(false, false)
			end
		end)
	)

	-- Reduced motion live toggle
	table.insert(
		connections,
		Settings.Changed:Connect(function(key: Settings.Key)
			if key == "ReducedMotion" then
				updateEmitterRate()
			end
		end)
	)

	-- Watch SpawnedStars folder (live retargeting on spawn/despawn)
	local existingStars = Workspace:FindFirstChild("SpawnedStars")
	if existingStars then
		bindSpawnedStarsFolder(existingStars)
	else
		table.insert(
			connections,
			Workspace.ChildAdded:Connect(function(child: Instance)
				if active and child.Name == "SpawnedStars" then
					bindSpawnedStarsFolder(child)
					if currentStep == 1 then
						selectStarTarget(true)
					end
				end
			end)
		)
	end

	-- Frame update (disconnected immediately once TutorialCompleted == true)
	table.insert(connections, RunService.Heartbeat:Connect(stepUpdate))
end

-- ============================================================================
-- Bootstrap & Completion Lifecycle
-- ============================================================================

local function handleCompletedAttributeChanged()
	if localPlayer:GetAttribute("TutorialCompleted") == true then
		-- Permanently disconnect even the completion listener outside Studio (0 CPU / 0 connections)
		stopGuide(not RunService:IsStudio())
	elseif RunService:IsStudio() and localPlayer:GetAttribute("TutorialCompleted") == false and not active then
		startGuide()
	end
end

if localPlayer:GetAttribute("TutorialCompleted") == true then
	if RunService:IsStudio() then
		completedWatchConn = localPlayer:GetAttributeChangedSignal("TutorialCompleted"):Connect(handleCompletedAttributeChanged)
	end
	return
end

ClientState.Start()

task.spawn(function()
	-- Wait briefly for profile/attributes so returning players never flash a beam on join
	local profile = ClientState.WaitForProfile(15)
	if localPlayer:GetAttribute("TutorialCompleted") == true or isTutorialDoneFromProfile(profile) then
		if RunService:IsStudio() then
			completedWatchConn = localPlayer:GetAttributeChangedSignal("TutorialCompleted"):Connect(handleCompletedAttributeChanged)
		end
		return
	end

	completedWatchConn = localPlayer:GetAttributeChangedSignal("TutorialCompleted"):Connect(handleCompletedAttributeChanged)
	startGuide()
end)
