--!strict
--[[
	ASTREIA - Hub Podiums Controller (V6.5 Phase 3)
	Detects TopPodiums (CollectionService tag "AstreiaTopPodiums") built by
	SocialHubBuilder on SanctuaryIsle, hydrates Top 3 rankings via
	GetLeaderboards + PodiumUpdated, renders cached client-side R15 avatars
	(with twilight celestial mannequin fallback), golden plaques, ProximityPrompt
	inspection via UIBus.InspectPlayer, #1 floating companion star + golden
	sparkle particles, and live 3D Celestial Auras (Domain Q) via
	AuraReplicationController.AttachShowToModel.
]]

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared", 15)
if not Shared then
	return
end
if
	not Shared:WaitForChild("Config", 15)
	or not Shared:WaitForChild("Remotes", 15)
	or not Shared:WaitForChild("AuraConfig", 15)
then
	return
end
local Config = require(Shared:WaitForChild("Config")) :: any
local Remotes = require(Shared:WaitForChild("Remotes"))
local AuraConfig = require(Shared:WaitForChild("AuraConfig"))

local ScriptParent = script.Parent
local Modules = if ScriptParent then ScriptParent:WaitForChild("Modules", 15) else nil
if not Modules then
	return
end
if
	not Modules:WaitForChild("Net", 15)
	or not Modules:WaitForChild("Settings", 15)
	or not Modules:WaitForChild("UIBus", 15)
	or not Modules:WaitForChild("WorldAssets", 15)
	or not Modules:WaitForChild("ClientState", 15)
	or not Modules:WaitForChild("AuraKit", 15)
	or not Modules:WaitForChild("CelestialAuraClient", 15)
	or not Modules:WaitForChild("AuraReplicationController", 15)
then
	return
end

local Net = require(script.Parent.Modules.Net)
local Settings = require(script.Parent.Modules.Settings)
local UIBus = require(script.Parent.Modules.UIBus)
local WorldAssets = require(script.Parent.Modules.WorldAssets)
local ClientState = require(script.Parent.Modules.ClientState)
local AuraKit = require(script.Parent.Modules.AuraKit)
local CelestialAuraClient = require(script.Parent.Modules.CelestialAuraClient)
local AuraReplicationController = require(script.Parent.Modules.AuraReplicationController)

-- Kick off non-blocking resolution of AssetModels immediately
WorldAssets.peek()

local localPlayer = Players.LocalPlayer

-- ============================================================================
-- Constants & Palette
-- ============================================================================

local PODIUM_TAG = "AstreiaTopPodiums"
local DEFAULT_STAR_ID = "AstreiaHeart"
local SPARKLE_TEXTURE = "rbxassetid://117030931093084"
local ANIMATE_MAX_DISTANCE = 110
local ANIMATE_MAX_DISTANCE_SQ = ANIMATE_MAX_DISTANCE * ANIMATE_MAX_DISTANCE
local DESCRIPTION_FAIL_RETRY_SECONDS = 60
local MAX_DESCRIPTION_CACHE = 24

local EQUIPPED_AURA_ATTR = "EquippedAuraId"
local QUALITY_ATTRIBUTE = "AstreiaAuraQuality"
local AURA_MOUNT_DIST = 105
local AURA_UNMOUNT_DIST = 120
local AURA_MOUNT_DIST_MEDIUM = 95
local AURA_UNMOUNT_DIST_MEDIUM = 110
local AURA_SYNC_INTERVAL = 0.35

local RANK_COLORS: { [number]: Color3 } = {
	[1] = Color3.fromRGB(230, 194, 122), -- #E6C27A Or
	[2] = Color3.fromRGB(214, 226, 245), -- #D6E2F5 Argent
	[3] = Color3.fromRGB(228, 162, 108), -- #E4A26C Bronze
}

local MANNEQUIN_NAVY = Color3.fromRGB(22, 30, 54) -- #161E36
local MANNEQUIN_INDIGO = Color3.fromRGB(29, 39, 69) -- #1D2745
local MANNEQUIN_HEAD = Color3.fromRGB(36, 48, 84)
local MANNEQUIN_RUNE = Color3.fromRGB(108, 229, 245) -- #6CE5F5

local DISABLED_HUMANOID_STATES: { Enum.HumanoidStateType } = {
	Enum.HumanoidStateType.Running,
	Enum.HumanoidStateType.RunningNoPhysics,
	Enum.HumanoidStateType.Climbing,
	Enum.HumanoidStateType.Swimming,
	Enum.HumanoidStateType.FallingDown,
	Enum.HumanoidStateType.Ragdoll,
	Enum.HumanoidStateType.GettingUp,
	Enum.HumanoidStateType.Jumping,
	Enum.HumanoidStateType.Freefall,
	Enum.HumanoidStateType.Seated,
	Enum.HumanoidStateType.StrafingNoPhysics,
	Enum.HumanoidStateType.Flying,
	Enum.HumanoidStateType.Landed,
	Enum.HumanoidStateType.PlatformStanding,
}

-- ============================================================================
-- Types & State
-- ============================================================================

type PodiumEntry = {
	rank: number,
	userId: number,
	displayName: string,
	value: number,
	statLabel: string,
	companionStarId: string?,
	rarestStarId: string?,
	titleId: string?,
}

type DescriptionCacheEntry = {
	ok: boolean,
	description: HumanoidDescription?,
	cachedAt: number,
}

type PodiumSlot = {
	rank: number,
	model: Model,
	standAnchor: BasePart,
	nameLabel: TextLabel?,
	statLabel: TextLabel?,
	promptAnchor: Attachment?,
	prompt: ProximityPrompt?,
	promptConn: RBXScriptConnection?,
	rig: Model?,
	rigUserId: number?,
	championVfxPart: BasePart?,
	championEmitter: ParticleEmitter?,
	companionModel: Model?,
	companionBaseCf: CFrame?,
	companionStarId: string?,
	companionUpgraded: boolean,
	companionGeneration: number,
	avatarUserId: number?,
	fullSignature: string,
	baseStatLabel: string,
	generation: number,
	currentUserId: number?,
	auraHandle: AuraKit.Handle?,
	mountedAuraId: string?,
	mountedAuraQuality: string?,
	desiredAuraId: string?,
	auraAttrConn: RBXScriptConnection?,
	auraWatchedPlayer: Player?,
	auraBuildingRig: Model?,
	auraGeneration: number,
}

type PodiumGroup = {
	root: Model,
	slots: { [number]: PodiumSlot },
	connections: { RBXScriptConnection },
	centerPos: Vector3,
}

type SignalDisconnectable = {
	Disconnect: (self: any) -> (),
}

local displayFolder = Instance.new("Folder")
displayFolder.Name = "AstreiaPodiumDisplays"
displayFolder.Parent = Workspace

local podiumGroups: { [Model]: PodiumGroup } = {}
local descriptionCache: { [number]: DescriptionCacheEntry } = {}
local currentEntries: { [number]: PodiumEntry } = {}
local hasAuthoritativeData = false
local scriptDestroyed = false
local nextAuraSyncAt = 0
local globalConnections: { RBXScriptConnection } = {}
local signalConnections: { SignalDisconnectable } = {}

-- ============================================================================
-- Helpers
-- ============================================================================

local function destroySafe(inst: Instance?)
	if inst then
		pcall(function()
			inst:Destroy()
		end)
	end
end

local function formatNumber(value: number): string
	local rounded = math.max(0, math.floor(value + 0.5))
	local text = tostring(rounded)
	while true do
		local nextText, count = string.gsub(text, "^(-?%d+)(%d%d%d)", "%1 %2")
		text = nextText
		if count == 0 then
			break
		end
	end
	return text
end

local function resolveValidStarId(candidate: string?): string
	if type(candidate) == "string" and candidate ~= "" then
		if Config.StarsById and Config.StarsById[candidate] ~= nil then
			return candidate
		end
	end
	return DEFAULT_STAR_ID
end

local function fireInspectPlayer(userId: number)
	UIBus.InspectPlayer:Fire(userId)
end

local function makeStaticPart(
	parent: Instance,
	name: string,
	size: Vector3,
	cf: CFrame,
	color: Color3,
	material: Enum.Material,
	transparency: number?,
	shape: Enum.PartType?
): Part
	local p = Instance.new("Part")
	p.Name = name
	p.Size = size
	p.CFrame = cf
	p.Color = color
	p.Material = material
	p.Transparency = transparency or 0
	if shape then
		p.Shape = shape
	end
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	p.Massless = true
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Parent = parent
	return p
end

-- ============================================================================
-- Stylized Celestial Mannequin Fallback (offline / Studio Local Server)
-- ============================================================================

local function buildCelestialMannequin(rank: number): Model
	local accent = RANK_COLORS[rank] or RANK_COLORS[1]
	local rig = Instance.new("Model")
	rig.Name = "CelestialMannequin_" .. tostring(rank)

	local root = makeStaticPart(rig, "HumanoidRootPart", Vector3.new(1.6, 1.8, 0.9), CFrame.new(0, 3.0, 0), MANNEQUIN_NAVY, Enum.Material.SmoothPlastic, 1)
	rig.PrimaryPart = root

	-- Legs & golden boot cuffs
	for _, side in { -1, 1 } do
		local x = side * 0.44
		local legName = if side < 0 then "LeftLeg" else "RightLeg"
		makeStaticPart(rig, legName, Vector3.new(0.66, 2.0, 0.72), CFrame.new(x, 1.0, 0), MANNEQUIN_INDIGO, Enum.Material.SmoothPlastic)
		makeStaticPart(rig, legName .. "Boot", Vector3.new(0.72, 0.24, 0.8), CFrame.new(x, 0.14, -0.04), accent, Enum.Material.Metal)
		makeStaticPart(rig, legName .. "KneeTrim", Vector3.new(0.7, 0.12, 0.76), CFrame.new(x, 1.08, 0), accent, Enum.Material.Metal)
	end

	-- Torso, golden sash & glowing turquoise chest rune
	makeStaticPart(rig, "LowerTorso", Vector3.new(1.56, 0.65, 0.86), CFrame.new(0, 2.32, 0), MANNEQUIN_NAVY, Enum.Material.SmoothPlastic)
	makeStaticPart(rig, "Belt", Vector3.new(1.66, 0.18, 0.94), CFrame.new(0, 2.3, 0), accent, Enum.Material.Metal)
	makeStaticPart(rig, "UpperTorso", Vector3.new(1.76, 1.38, 0.96), CFrame.new(0, 3.3, 0), MANNEQUIN_NAVY, Enum.Material.SmoothPlastic)
	makeStaticPart(rig, "ChestTrimTop", Vector3.new(1.86, 0.14, 1.02), CFrame.new(0, 3.94, 0), accent, Enum.Material.Metal)
	makeStaticPart(rig, "ChestRune", Vector3.new(0.32, 0.32, 0.08), CFrame.new(0, 3.35, -0.5) * CFrame.Angles(0, 0, math.rad(45)), MANNEQUIN_RUNE, Enum.Material.Neon, 0.24)
	makeStaticPart(rig, "ChestRuneStem", Vector3.new(0.08, 0.76, 0.06), CFrame.new(0, 3.35, -0.49), MANNEQUIN_RUNE, Enum.Material.Neon, 0.28)

	-- Twilight mantle cape behind shoulders
	makeStaticPart(rig, "Cape", Vector3.new(1.58, 2.4, 0.12), CFrame.new(0, 2.75, 0.58) * CFrame.Angles(math.rad(-7), 0, 0), MANNEQUIN_INDIGO, Enum.Material.Fabric)
	makeStaticPart(rig, "CapeTrim", Vector3.new(1.62, 0.14, 0.14), CFrame.new(0, 1.56, 0.72) * CFrame.Angles(math.rad(-7), 0, 0), accent, Enum.Material.Metal)

	-- Arms with pauldrons and bracers
	for _, side in { -1, 1 } do
		local x = side * 1.24
		local armName = if side < 0 then "LeftArm" else "RightArm"
		makeStaticPart(rig, armName .. "Shoulder", Vector3.new(0.76, 0.42, 0.86), CFrame.new(x, 3.82, 0) * CFrame.Angles(0, 0, math.rad(-side * 10)), accent, Enum.Material.Metal)
		makeStaticPart(rig, armName, Vector3.new(0.58, 1.85, 0.64), CFrame.new(x + side * 0.06, 2.86, 0) * CFrame.Angles(0, 0, math.rad(-side * 6)), MANNEQUIN_INDIGO, Enum.Material.SmoothPlastic)
		makeStaticPart(rig, armName .. "Bracer", Vector3.new(0.64, 0.22, 0.7), CFrame.new(x + side * 0.12, 2.18, 0) * CFrame.Angles(0, 0, math.rad(-side * 6)), accent, Enum.Material.Metal)
	end

	-- Smooth head + bioluminescent eyes
	local head = makeStaticPart(rig, "Head", Vector3.new(1.16, 1.16, 1.16), CFrame.new(0, 4.66, 0), MANNEQUIN_HEAD, Enum.Material.SmoothPlastic, 0, Enum.PartType.Ball)
	for _, side in { -1, 1 } do
		makeStaticPart(rig, "Eye", Vector3.new(0.18, 0.1, 0.08), head.CFrame * CFrame.new(side * 0.22, 0.06, -0.52), MANNEQUIN_RUNE, Enum.Material.Neon, 0.22)
	end

	-- Celestial circlet / halo crown
	local crownCf = CFrame.new(0, if rank == 1 then 5.52 else 5.38, 0)
	local ringSegments = 10
	local ringRadius = if rank == 1 then 0.72 else 0.62
	local segLen = (2 * math.pi * ringRadius / ringSegments) * 0.82
	for i = 1, ringSegments do
		local a = (i / ringSegments) * math.pi * 2
		local segCf = crownCf * CFrame.Angles(0, a, 0) * CFrame.new(0, 0, -ringRadius)
		makeStaticPart(rig, "HaloSegment", Vector3.new(segLen, 0.09, 0.09), segCf, accent, Enum.Material.Metal)
	end
	if rank == 1 then
		makeStaticPart(rig, "CrownGem", Vector3.new(0.24, 0.24, 0.12), crownCf * CFrame.new(0, 0.14, -ringRadius) * CFrame.Angles(0, 0, math.rad(45)), MANNEQUIN_RUNE, Enum.Material.Neon, 0.22)
	end

	return rig
end

-- ============================================================================
-- Avatar Preparation & Exact Pedestal Placement
-- ============================================================================

local function resolvePodiumTopY(slot: PodiumSlot): number
	local capitalTop = slot.model:FindFirstChild("CapitalTop")
	if capitalTop and capitalTop:IsA("BasePart") then
		return capitalTop.Position.Y + capitalTop.Size.Y * 0.5
	end
	local attrTopY = slot.standAnchor:GetAttribute("TopSurfaceY")
	if type(attrTopY) == "number" then
		return attrTopY
	end
	return slot.standAnchor.Position.Y
end

local function getUprightSurfaceCFrame(slot: PodiumSlot): CFrame
	local targetTopY = resolvePodiumTopY(slot)
	local anchorPos = slot.standAnchor.Position
	local pos = Vector3.new(anchorPos.X, targetTopY, anchorPos.Z)
	local look = slot.standAnchor.CFrame.LookVector
	local flatLook = Vector3.new(look.X, 0, look.Z)
	if flatLook.Magnitude < 0.001 then
		flatLook = Vector3.new(0, 0, -1)
	else
		flatLook = flatLook.Unit
	end
	return CFrame.lookAt(pos, pos + flatLook)
end

local function getPartLowestY(part: BasePart): number
	local cf = part.CFrame
	local half = part.Size * 0.5
	local right = cf.RightVector
	local up = cf.UpVector
	local look = cf.LookVector
	local extentY = math.abs(right.Y) * half.X + math.abs(up.Y) * half.Y + math.abs(look.Y) * half.Z
	return cf.Position.Y - extentY
end

local function computeFeetBottomY(rig: Model): number
	local hrpInst = rig:FindFirstChild("HumanoidRootPart")
	local hrp: BasePart? = if hrpInst and hrpInst:IsA("BasePart") then hrpInst else nil
	local humanoid = rig:FindFirstChildOfClass("Humanoid")

	local function isPlausibleFootY(y: number): boolean
		if not hrp then
			return true
		end
		return y >= (hrp.Position.Y - 10.0) and y <= (hrp.Position.Y + 2.0)
	end

	-- Priority 1 (R15): direct LeftFoot / RightFoot children (ignores Accessories, capes, wings, tools)
	local leftFoot = rig:FindFirstChild("LeftFoot")
	local rightFoot = rig:FindFirstChild("RightFoot")
	local r15MinY: number? = nil
	if leftFoot and leftFoot:IsA("BasePart") then
		local y = getPartLowestY(leftFoot)
		if isPlausibleFootY(y) then
			r15MinY = y
		end
	end
	if rightFoot and rightFoot:IsA("BasePart") then
		local y = getPartLowestY(rightFoot)
		if isPlausibleFootY(y) then
			r15MinY = if r15MinY then math.min(r15MinY, y) else y
		end
	end
	if r15MinY then
		return r15MinY
	end

	-- Priority 2 (R6): direct Left Leg / Right Leg children
	local leftLegR6 = rig:FindFirstChild("Left Leg")
	local rightLegR6 = rig:FindFirstChild("Right Leg")
	local r6MinY: number? = nil
	if leftLegR6 and leftLegR6:IsA("BasePart") then
		local y = getPartLowestY(leftLegR6)
		if isPlausibleFootY(y) then
			r6MinY = y
		end
	end
	if rightLegR6 and rightLegR6:IsA("BasePart") then
		local y = getPartLowestY(rightLegR6)
		if isPlausibleFootY(y) then
			r6MinY = if r6MinY then math.min(r6MinY, y) else y
		end
	end
	if r6MinY then
		return r6MinY
	end

	-- Priority 3: Humanoid HipHeight formula
	if humanoid and hrp then
		return hrp.Position.Y - (humanoid.HipHeight + hrp.Size.Y * 0.5)
	end

	-- Priority 4: Stylized Celestial Mannequin boots / legs
	local mannequinMinY: number? = nil
	for _, partName in { "LeftLegBoot", "RightLegBoot", "LeftLeg", "RightLeg" } do
		local legPart = rig:FindFirstChild(partName)
		if legPart and legPart:IsA("BasePart") then
			local y = getPartLowestY(legPart)
			mannequinMinY = if mannequinMinY then math.min(mannequinMinY, y) else y
		end
	end
	if mannequinMinY then
		return mannequinMinY
	end

	-- Final fallback
	local boxCf, boxSize = rig:GetBoundingBox()
	return boxCf.Position.Y - boxSize.Y * 0.5
end

local function freezeHumanoid(humanoid: Humanoid)
	humanoid.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None
	humanoid.HealthDisplayType = Enum.HumanoidHealthDisplayType.AlwaysOff
	humanoid.NameDisplayDistance = 0
	humanoid.HealthDisplayDistance = 0
	humanoid.AutoRotate = false
	humanoid.WalkSpeed = 0
	humanoid.JumpPower = 0
	pcall(function()
		humanoid.EvaluateStateMachine = false
	end)
	for _, state in ipairs(DISABLED_HUMANOID_STATES) do
		pcall(function()
			humanoid:SetStateEnabled(state, false)
		end)
	end
end

local function sanitizeAndPlaceRig(rig: Model, slot: PodiumSlot, gen: number): boolean
	local humanoid: Humanoid? = nil
	for _, desc in rig:GetDescendants() do
		if
			desc:IsA("Script")
			or desc:IsA("LocalScript")
			or desc:IsA("ModuleScript")
			or desc:IsA("Sound")
			or desc:IsA("ForceField")
			or desc:IsA("BillboardGui")
			or desc:IsA("Animator")
		then
			desc:Destroy()
		elseif desc:IsA("BasePart") then
			desc.CanCollide = false
			desc.CanQuery = false
			desc.CanTouch = false
			desc.CastShadow = false
			desc.AssemblyLinearVelocity = Vector3.zero
			desc.AssemblyAngularVelocity = Vector3.zero
		elseif desc:IsA("Motor6D") then
			desc.Transform = CFrame.identity
		elseif desc:IsA("Humanoid") then
			humanoid = desc
			freezeHumanoid(desc)
		end
	end

	local hrpInst = rig:FindFirstChild("HumanoidRootPart")
	local hrp: BasePart? = if hrpInst and hrpInst:IsA("BasePart") then hrpInst else nil
	if hrp then
		rig.PrimaryPart = hrp
		hrp.PivotOffset = CFrame.identity
	end

	local surfaceCf = getUprightSurfaceCFrame(slot)
	local targetTopY = surfaceCf.Position.Y

	if humanoid and hrp then
		-- Anchor ONLY HumanoidRootPart while limbs remain unanchored so Motor6D joints
		-- assemble the real standing R15/R6 pose inside Workspace before measuring feet.
		for _, desc in rig:GetDescendants() do
			if desc:IsA("BasePart") then
				desc.Anchored = (desc == hrp)
			end
		end

		local tempCf = surfaceCf * CFrame.new(0, 3.5, 0)
		hrp.CFrame = tempCf
		rig:PivotTo(tempCf)

		-- Parent into Workspace BEFORE waiting for joint assembly & measuring feet
		rig.Parent = displayFolder

		-- Wait 2 Heartbeats so Roblox's Motor6D solver snaps legs, feet and accessories into place
		RunService.Heartbeat:Wait()
		RunService.Heartbeat:Wait()

		if slot.generation ~= gen or slot.model.Parent == nil or slot.standAnchor.Parent == nil or rig.Parent == nil then
			destroySafe(rig)
			return false
		end

		local finalTopY = resolvePodiumTopY(slot)
		local feetBottomY = computeFeetBottomY(rig)
		local liftY = finalTopY - feetBottomY

		-- Translate vertically so the soles of LeftFoot/RightFoot rest flush on CapitalTop
		rig:PivotTo(rig:GetPivot() + Vector3.new(0, liftY, 0))

		-- Lock every part in place and freeze the Humanoid
		for _, desc in rig:GetDescendants() do
			if desc:IsA("BasePart") then
				desc.Anchored = true
				desc.AssemblyLinearVelocity = Vector3.zero
				desc.AssemblyAngularVelocity = Vector3.zero
			end
		end
		freezeHumanoid(humanoid)
		return true
	end

	-- Static Celestial Mannequin (no Humanoid / no Motor6D)
	for _, desc in rig:GetDescendants() do
		if desc:IsA("BasePart") then
			desc.Anchored = true
		end
	end
	rig:PivotTo(surfaceCf)
	local feetBottomY = computeFeetBottomY(rig)
	local liftY = targetTopY - feetBottomY
	rig:PivotTo(rig:GetPivot() + Vector3.new(0, liftY, 0))
	rig.Parent = displayFolder
	return true
end

local function pruneDescriptionCache()
	local count = 0
	local oldestKey: number? = nil
	local oldestAt = math.huge
	for userId, entry in pairs(descriptionCache) do
		count += 1
		if entry.cachedAt < oldestAt then
			oldestAt = entry.cachedAt
			oldestKey = userId
		end
	end
	if count > MAX_DESCRIPTION_CACHE and oldestKey ~= nil then
		local evicted = descriptionCache[oldestKey]
		descriptionCache[oldestKey] = nil
		if evicted then
			destroySafe(evicted.description)
		end
	end
end

local function fetchAvatarRig(userId: number, rank: number): Model
	if userId <= 0 then
		return buildCelestialMannequin(rank)
	end

	local now = os.clock()
	local cached = descriptionCache[userId]
	local descToUse: HumanoidDescription? = nil

	if cached then
		if cached.ok and cached.description then
			local okClone, cloned = pcall(function()
				return cached.description:Clone()
			end)
			if okClone and typeof(cloned) == "Instance" and cloned:IsA("HumanoidDescription") then
				descToUse = cloned
			end
		elseif not cached.ok and (now - cached.cachedAt) < DESCRIPTION_FAIL_RETRY_SECONDS then
			return buildCelestialMannequin(rank)
		end
	end

	if not descToUse then
		local okDesc, fetched = pcall(function()
			return Players:GetHumanoidDescriptionFromUserId(userId)
		end)
		if okDesc and typeof(fetched) == "Instance" and fetched:IsA("HumanoidDescription") then
			local okStore, stored = pcall(function()
				return fetched:Clone()
			end)
			if okStore and typeof(stored) == "Instance" and stored:IsA("HumanoidDescription") then
				local previous = descriptionCache[userId]
				if previous and previous.description then
					destroySafe(previous.description)
				end
				descriptionCache[userId] = {
					ok = true,
					description = stored,
					cachedAt = now,
				}
				pruneDescriptionCache()
			end
			descToUse = fetched
		else
			descriptionCache[userId] = {
				ok = false,
				description = nil,
				cachedAt = now,
			}
			return buildCelestialMannequin(rank)
		end
	end

	if descToUse then
		local okModel, built = pcall(function()
			return Players:CreateHumanoidModelFromDescription(descToUse, Enum.HumanoidRigType.R15)
		end)
		destroySafe(descToUse)
		if okModel and typeof(built) == "Instance" and built:IsA("Model") then
			built.Name = "PodiumAvatar_" .. tostring(rank) .. "_" .. tostring(userId)
			return built
		end
	end

	return buildCelestialMannequin(rank)
end

-- ============================================================================
-- Champion #1 Companion Star & Discreet Golden Sparkles
-- ============================================================================

local function sanitizeStarModel(starModel: Model)
	for _, desc in starModel:GetDescendants() do
		if desc:IsA("Script") or desc:IsA("LocalScript") then
			desc:Destroy()
		elseif desc:IsA("BasePart") then
			if desc.Material == Enum.Material.ForceField then
				desc:Destroy()
			else
				desc.Anchored = true
				desc.CanCollide = false
				desc.CanQuery = false
				desc.CanTouch = false
				desc.CastShadow = false
				desc.Massless = true
			end
		elseif desc:IsA("PointLight") then
			desc.Brightness = math.min(desc.Brightness, 0.75)
			desc.Range = math.min(desc.Range, 6)
			desc.Shadows = false
		end
	end
end

local function buildFallbackCompanionStar(starId: string): Model
	local starCfg = if Config.StarsById then Config.StarsById[starId] else nil
	local mainColor: Color3 = if starCfg and typeof(starCfg.AuraColor) == "Color3" then starCfg.AuraColor else Color3.fromRGB(230, 194, 122)
	local accentColor: Color3 = if starCfg and typeof(starCfg.SecondaryColor) == "Color3" then starCfg.SecondaryColor else MANNEQUIN_RUNE

	local m = Instance.new("Model")
	m.Name = "PodiumCompanionFallback_" .. starId
	local core = makeStaticPart(m, "Core", Vector3.one * 0.68, CFrame.identity, mainColor, Enum.Material.Neon, 0.18, Enum.PartType.Ball)
	makeStaticPart(m, "RingA", Vector3.new(1.15, 0.12, 0.12), CFrame.Angles(0, 0, math.rad(45)), accentColor, Enum.Material.Neon, 0.24)
	makeStaticPart(m, "RingB", Vector3.new(0.12, 1.15, 0.12), CFrame.Angles(0, 0, math.rad(45)), accentColor, Enum.Material.Neon, 0.24)

	local pt = Instance.new("PointLight")
	pt.Color = mainColor
	pt.Brightness = 0.65
	pt.Range = 6
	pt.Shadows = false
	pt.Parent = core

	m.PrimaryPart = core
	return m
end

local function buildCompanionStar(starId: string, assetModels: any): (Model, boolean)
	if assetModels and type(assetModels.BuildStar) == "function" then
		local ok, built = pcall(assetModels.BuildStar, starId, { anchored = true, scale = 0.55 })
		if ok and typeof(built) == "Instance" and built:IsA("Model") then
			built.Name = "PodiumCompanion_" .. starId
			sanitizeStarModel(built)
			return built, true
		elseif ok and typeof(built) == "Instance" then
			destroySafe(built)
		end
	end
	return buildFallbackCompanionStar(starId), false
end

local function updateChampionSparklesState(slot: PodiumSlot)
	if slot.rank ~= 1 then
		return
	end
	local emitter = slot.championEmitter
	if not emitter or not emitter.Parent then
		return
	end
	if slot.auraHandle ~= nil then
		emitter.Enabled = false
		emitter.Rate = 0
		emitter:Clear()
	else
		emitter.Enabled = true
		emitter.Rate = if Settings.reducedMotion() then 3 else 8
	end
end

local function ensureChampionSparkles(slot: PodiumSlot)
	if slot.rank ~= 1 then
		return
	end
	local surfaceCf = getUprightSurfaceCFrame(slot)
	local vfxCf = surfaceCf * CFrame.new(0, 2.7, 0)
	if slot.championVfxPart and slot.championVfxPart.Parent then
		slot.championVfxPart.CFrame = vfxCf
		updateChampionSparklesState(slot)
		return
	end

	local vfxPart = makeStaticPart(
		displayFolder,
		"ChampionPodiumSparkles",
		Vector3.new(2.2, 4.2, 2.2),
		vfxCf,
		RANK_COLORS[1],
		Enum.Material.SmoothPlastic,
		1
	)

	local emitter = Instance.new("ParticleEmitter")
	emitter.Name = "GoldChampionSparkles"
	emitter.Texture = SPARKLE_TEXTURE
	emitter.Color = ColorSequence.new(Color3.fromRGB(255, 228, 152), Color3.fromRGB(230, 194, 122))
	emitter.LightEmission = 1
	emitter.LightInfluence = 0
	emitter.Rate = if Settings.reducedMotion() then 3 else 8
	emitter.Lifetime = NumberRange.new(1.8, 3.0)
	emitter.Speed = NumberRange.new(0.25, 0.75)
	emitter.SpreadAngle = Vector2.new(180, 180)
	emitter.Acceleration = Vector3.new(0, 0.32, 0)
	emitter.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0),
		NumberSequenceKeypoint.new(0.3, 0.28),
		NumberSequenceKeypoint.new(1, 0),
	})
	emitter.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1),
		NumberSequenceKeypoint.new(0.25, 0.14),
		NumberSequenceKeypoint.new(1, 1),
	})
	emitter.Parent = vfxPart

	slot.championVfxPart = vfxPart
	slot.championEmitter = emitter
	updateChampionSparklesState(slot)
end

local function clearChampionEffects(slot: PodiumSlot)
	slot.companionGeneration += 1
	destroySafe(slot.companionModel)
	slot.companionModel = nil
	slot.companionBaseCf = nil
	slot.companionStarId = nil
	slot.companionUpgraded = false

	destroySafe(slot.championVfxPart)
	slot.championVfxPart = nil
	slot.championEmitter = nil
end

local function updateChampionCompanion(slot: PodiumSlot, starId: string)
	if slot.rank ~= 1 then
		return
	end

	ensureChampionSparkles(slot)

	-- Frame companion gracefully outside/above the champion's shoulder & wide accessories (targetTopY + 5.25)
	local surfaceCf = getUprightSurfaceCFrame(slot)
	local baseCf = surfaceCf * CFrame.new(2.95, 5.25, -0.20)
	slot.companionBaseCf = baseCf

	if slot.companionModel and slot.companionModel.Parent and slot.companionStarId == starId and slot.companionUpgraded then
		slot.companionModel:PivotTo(baseCf)
		return
	end

	slot.companionGeneration += 1
	local compGen = slot.companionGeneration

	destroySafe(slot.companionModel)
	slot.companionModel = nil
	slot.companionStarId = starId

	local starModel, isFullAsset = buildCompanionStar(starId, WorldAssets.peek())
	starModel:PivotTo(baseCf)
	starModel.Parent = displayFolder
	slot.companionModel = starModel
	slot.companionUpgraded = isFullAsset

	if not isFullAsset then
		task.spawn(function()
			local resolvedAssets = WorldAssets.get()
			if not resolvedAssets or slot.companionGeneration ~= compGen or slot.model.Parent == nil or slot.companionStarId ~= starId then
				return
			end
			local upgraded, okFull = buildCompanionStar(starId, resolvedAssets)
			if not okFull then
				destroySafe(upgraded)
				return
			end
			if slot.companionGeneration ~= compGen or slot.model.Parent == nil or slot.companionStarId ~= starId then
				destroySafe(upgraded)
				return
			end
			destroySafe(slot.companionModel)
			upgraded:PivotTo(baseCf)
			upgraded.Parent = displayFolder
			slot.companionModel = upgraded
			slot.companionUpgraded = true
		end)
	end
end

-- ============================================================================
-- ProximityPrompt per Populated Podium
-- ============================================================================

local function updateSlotPrompt(slot: PodiumSlot, entry: PodiumEntry?)
	if not entry then
		if slot.prompt then
			slot.prompt.Enabled = false
		end
		slot.currentUserId = nil
		return
	end

	slot.currentUserId = entry.userId

	local anchor = slot.promptAnchor
	if not anchor or not anchor.Parent then
		anchor = Instance.new("Attachment")
		anchor.Name = "PodiumInspectAnchor"
		anchor.Position = Vector3.new(0, 1.4, -1.35)
		anchor.Parent = slot.standAnchor
		slot.promptAnchor = anchor
	end

	local prompt = slot.prompt
	if not prompt or not prompt.Parent then
		prompt = Instance.new("ProximityPrompt")
		prompt.Name = "AstreiaPodiumInspectPrompt"
		prompt.ActionText = "Inspecter"
		prompt.KeyboardKeyCode = Enum.KeyCode.E
		prompt.GamepadKeyCode = Enum.KeyCode.ButtonX
		prompt.HoldDuration = 0
		prompt.MaxActivationDistance = 14
		prompt.RequiresLineOfSight = false
		prompt.Parent = anchor
		slot.prompt = prompt

		if slot.promptConn then
			slot.promptConn:Disconnect()
		end
		slot.promptConn = prompt.Triggered:Connect(function()
			local targetId = slot.currentUserId
			if targetId ~= nil then
				fireInspectPlayer(targetId)
			end
		end)
	end

	prompt.ActionText = "Inspecter"
	prompt.ObjectText = entry.displayName
	prompt.Enabled = not UIBus.IsFocused()
end

-- ============================================================================
-- Celestial Auras on Podium Avatars (Domain Q, Quality & Distance Managed)
-- ============================================================================

local function getViewerPosition(): Vector3?
	local character = localPlayer.Character
	if character then
		local root = character:FindFirstChild("HumanoidRootPart")
		if root and root:IsA("BasePart") then
			return root.Position
		end
	end
	local cam = Workspace.CurrentCamera
	return if cam then cam.CFrame.Position else nil
end

local function getAuraCameraPosition(): Vector3?
	local cam = Workspace.CurrentCamera
	if cam then
		return cam.CFrame.Position
	end
	return getViewerPosition()
end

local function resolveOnlinePlayerAuraId(onlinePlayer: Player?): string?
	if not onlinePlayer then
		return nil
	end
	local auraId = CelestialAuraClient.GetPlayerEquippedId(onlinePlayer)
	if auraId and CelestialAuraClient.GetById(auraId) ~= nil then
		return auraId
	end
	return nil
end

local function updateSlotPlaqueStat(slot: PodiumSlot)
	local statLabel = slot.statLabel
	if not statLabel then
		return
	end
	local baseText = slot.baseStatLabel
	local auraId = slot.desiredAuraId
	if auraId and auraId ~= "" then
		local auraCfg = AuraConfig.AurasById[auraId]
		if auraCfg and auraCfg.Enabled then
			statLabel.Text = string.format("%s  •  %s", baseText, auraCfg.DisplayName)
			return
		end
	end
	statLabel.Text = baseText
end

local function disconnectSlotAuraWatcher(slot: PodiumSlot)
	if slot.auraAttrConn then
		slot.auraAttrConn:Disconnect()
		slot.auraAttrConn = nil
	end
	slot.auraWatchedPlayer = nil
end

local function clearSlotAura(slot: PodiumSlot)
	slot.auraGeneration += 1
	local handle = slot.auraHandle
	slot.auraHandle = nil
	slot.mountedAuraId = nil
	slot.mountedAuraQuality = nil
	if handle then
		pcall(handle.Destroy)
	end
	updateChampionSparklesState(slot)
end

local function isSlotAuraEligible(
	group: PodiumGroup,
	slot: PodiumSlot,
	quality: AuraKit.Quality,
	cameraPos: Vector3?
): boolean
	if quality == "low" then
		return false
	end
	if quality == "medium" and slot.rank ~= 1 then
		return false
	end
	if not cameraPos then
		return false
	end

	local isCurrentlyActive = slot.mountedAuraId ~= nil
	local maxDist: number
	if quality == "medium" then
		maxDist = if isCurrentlyActive then AURA_UNMOUNT_DIST_MEDIUM else AURA_MOUNT_DIST_MEDIUM
	else
		maxDist = if isCurrentlyActive then AURA_UNMOUNT_DIST else AURA_MOUNT_DIST
	end

	local delta = group.centerPos - cameraPos
	local distSq = delta.X * delta.X + delta.Y * delta.Y + delta.Z * delta.Z
	return distSq <= maxDist * maxDist
end

local function syncSlotAura(
	group: PodiumGroup,
	slot: PodiumSlot,
	qualityOverride: AuraKit.Quality?,
	cameraPosOverride: Vector3?
)
	if scriptDestroyed then
		return
	end

	local desiredAuraId = slot.desiredAuraId
	local rig = slot.rig
	if
		not desiredAuraId
		or desiredAuraId == ""
		or not rig
		or rig.Parent == nil
		or slot.model.Parent == nil
		or slot.currentUserId == nil
		or slot.rigUserId ~= slot.currentUserId
		or not AuraReplicationController.HasShow(desiredAuraId)
	then
		if slot.auraHandle ~= nil or slot.mountedAuraId ~= nil then
			clearSlotAura(slot)
		end
		return
	end

	local quality: AuraKit.Quality = qualityOverride or AuraKit.quality()
	local cameraPos = cameraPosOverride or getAuraCameraPosition()
	if not isSlotAuraEligible(group, slot, quality, cameraPos) then
		if slot.auraHandle ~= nil or slot.mountedAuraId ~= nil then
			clearSlotAura(slot)
		end
		return
	end

	if slot.mountedAuraId == desiredAuraId and slot.mountedAuraQuality == quality then
		return
	end

	clearSlotAura(slot)

	-- Serialize async AttachShowToModel builds per rig so stale cleanup cannot purge a newer show.
	if slot.auraBuildingRig == rig then
		return
	end

	local auraGen = slot.auraGeneration
	slot.mountedAuraId = desiredAuraId
	slot.mountedAuraQuality = quality
	slot.auraBuildingRig = rig

	task.spawn(function()
		local handle = AuraReplicationController.AttachShowToModel(rig, desiredAuraId, false)
		local isStale = scriptDestroyed
			or slot.auraGeneration ~= auraGen
			or slot.rig ~= rig
			or rig.Parent == nil
			or slot.model.Parent == nil
			or slot.desiredAuraId ~= desiredAuraId
			or AuraKit.quality() ~= quality

		if isStale then
			if handle then
				pcall(handle.Destroy)
			end
			if slot.auraGeneration == auraGen then
				slot.mountedAuraId = nil
				slot.mountedAuraQuality = nil
			end
		elseif handle then
			slot.auraHandle = handle
			updateChampionSparklesState(slot)
		end

		if slot.auraBuildingRig == rig then
			slot.auraBuildingRig = nil
		end

		if not scriptDestroyed and slot.model.Parent ~= nil and isStale then
			syncSlotAura(group, slot)
		end
	end)
end

local function syncAllPodiumAuras()
	if scriptDestroyed or next(podiumGroups) == nil then
		return
	end
	local quality = AuraKit.quality()
	local cameraPos = getAuraCameraPosition()
	for _, group in pairs(podiumGroups) do
		for rank = 1, 3 do
			local slot = group.slots[rank]
			if slot then
				syncSlotAura(group, slot, quality, cameraPos)
			end
		end
	end
end

local function refreshSlotAuraState(group: PodiumGroup, slot: PodiumSlot, leavingPlayer: Player?)
	local userId = slot.currentUserId
	if userId == nil or userId == 0 then
		disconnectSlotAuraWatcher(slot)
		slot.desiredAuraId = nil
		clearSlotAura(slot)
		return
	end

	local onlinePlayer = Players:GetPlayerByUserId(userId)
	if onlinePlayer == leavingPlayer then
		onlinePlayer = nil
	end

	if onlinePlayer then
		if slot.auraWatchedPlayer ~= onlinePlayer then
			disconnectSlotAuraWatcher(slot)
			slot.auraWatchedPlayer = onlinePlayer
			slot.auraAttrConn = onlinePlayer:GetAttributeChangedSignal(EQUIPPED_AURA_ATTR):Connect(function()
				if
					scriptDestroyed
					or slot.model.Parent == nil
					or slot.auraWatchedPlayer ~= onlinePlayer
					or slot.currentUserId ~= onlinePlayer.UserId
				then
					return
				end
				slot.desiredAuraId = resolveOnlinePlayerAuraId(onlinePlayer)
				updateSlotPlaqueStat(slot)
				syncSlotAura(group, slot)
			end)
		end
		slot.desiredAuraId = resolveOnlinePlayerAuraId(onlinePlayer)
	else
		disconnectSlotAuraWatcher(slot)
		slot.desiredAuraId = nil
	end

	updateSlotPlaqueStat(slot)
	syncSlotAura(group, slot)
end

-- ============================================================================
-- Slot Rendering & Cleanup
-- ============================================================================

local function clearSlot(slot: PodiumSlot)
	slot.generation += 1
	disconnectSlotAuraWatcher(slot)
	slot.desiredAuraId = nil
	slot.auraBuildingRig = nil
	clearSlotAura(slot)

	slot.fullSignature = ""
	slot.baseStatLabel = ""
	slot.avatarUserId = nil
	slot.rigUserId = nil
	slot.currentUserId = nil

	destroySafe(slot.rig)
	slot.rig = nil
	clearChampionEffects(slot)

	if slot.promptConn then
		slot.promptConn:Disconnect()
		slot.promptConn = nil
	end
	destroySafe(slot.prompt)
	slot.prompt = nil
	destroySafe(slot.promptAnchor)
	slot.promptAnchor = nil
end

local function applyEntryToSlot(group: PodiumGroup, slot: PodiumSlot, entry: PodiumEntry?)
	if not entry then
		if slot.fullSignature == "__EMPTY__" then
			return
		end
		slot.generation += 1
		slot.fullSignature = "__EMPTY__"
		slot.baseStatLabel = "0 capture"
		slot.avatarUserId = nil
		slot.rigUserId = nil

		disconnectSlotAuraWatcher(slot)
		slot.desiredAuraId = nil
		slot.auraBuildingRig = nil
		clearSlotAura(slot)

		if slot.nameLabel then
			slot.nameLabel.Text = "En attente..."
		end
		if slot.statLabel then
			slot.statLabel.Text = "0 capture"
		end

		destroySafe(slot.rig)
		slot.rig = nil
		clearChampionEffects(slot)
		updateSlotPrompt(slot, nil)
		return
	end

	local resolvedStarId = if slot.rank == 1 then resolveValidStarId(entry.companionStarId or entry.rarestStarId) else ""
	local nextSignature = string.format(
		"%d|%s|%s|%s|%s",
		entry.userId,
		tostring(entry.value),
		entry.displayName,
		entry.statLabel,
		resolvedStarId
	)

	if nextSignature == slot.fullSignature then
		return
	end
	slot.fullSignature = nextSignature
	slot.baseStatLabel = entry.statLabel

	if slot.nameLabel then
		slot.nameLabel.Text = entry.displayName
	end

	local playerChanged = slot.avatarUserId ~= entry.userId
	if playerChanged then
		clearSlotAura(slot)
	end

	updateSlotPrompt(slot, entry)

	if slot.rank == 1 then
		updateChampionCompanion(slot, resolvedStarId)
	end

	refreshSlotAuraState(group, slot)

	-- Avoid rebuilding the 3D avatar if the same player remains on this rank
	if not playerChanged and slot.rig ~= nil and slot.rig.Parent ~= nil then
		return
	end

	slot.avatarUserId = entry.userId
	slot.generation += 1
	local gen = slot.generation
	local targetUserId = entry.userId
	local rank = slot.rank

	task.spawn(function()
		local rig = fetchAvatarRig(targetUserId, rank)
		if scriptDestroyed or slot.generation ~= gen or slot.model.Parent == nil or slot.standAnchor.Parent == nil then
			destroySafe(rig)
			return
		end
		clearSlotAura(slot)
		slot.rigUserId = nil
		destroySafe(slot.rig)
		slot.rig = nil
		local mounted = sanitizeAndPlaceRig(rig, slot, gen)
		if not mounted then
			return
		end
		if scriptDestroyed or slot.generation ~= gen or slot.model.Parent == nil or slot.standAnchor.Parent == nil then
			destroySafe(rig)
			return
		end
		slot.rig = rig
		slot.rigUserId = targetUserId
		syncSlotAura(group, slot)
	end)
end

local function renderAllGroups()
	for _, group in pairs(podiumGroups) do
		for rank = 1, 3 do
			local slot = group.slots[rank]
			if slot then
				applyEntryToSlot(group, slot, currentEntries[rank])
			end
		end
	end
end

-- ============================================================================
-- Podium Discovery (CollectionService "AstreiaTopPodiums")
-- ============================================================================

local function tryRegisterSlot(group: PodiumGroup, child: Instance)
	if not child:IsA("Model") then
		return
	end

	local rankAttr = child:GetAttribute("Rank")
	local rank: number? = if type(rankAttr) == "number" then math.floor(rankAttr) else nil
	if not rank then
		local match = string.match(child.Name, "^Podium_(%d+)$")
		if match then
			rank = tonumber(match)
		end
	end
	if not rank or rank < 1 or rank > 3 then
		return
	end
	if group.slots[rank] ~= nil then
		return
	end

	local standAnchor = child:FindFirstChild("StandAnchor")
	if not standAnchor then
		standAnchor = child:WaitForChild("StandAnchor", 5)
	end
	if scriptDestroyed or podiumGroups[group.root] ~= group or not standAnchor or not standAnchor:IsA("BasePart") then
		return
	end

	local plaqueGui = child:FindFirstChild("PlaqueGui", true)
	local nameLabelInst = if plaqueGui then plaqueGui:FindFirstChild("NameLabel", true) else nil
	local statLabelInst = if plaqueGui then plaqueGui:FindFirstChild("StatLabel", true) else nil

	local slot: PodiumSlot = {
		rank = rank,
		model = child,
		standAnchor = standAnchor,
		nameLabel = if nameLabelInst and nameLabelInst:IsA("TextLabel") then nameLabelInst else nil,
		statLabel = if statLabelInst and statLabelInst:IsA("TextLabel") then statLabelInst else nil,
		promptAnchor = nil,
		prompt = nil,
		promptConn = nil,
		rig = nil,
		rigUserId = nil,
		championVfxPart = nil,
		championEmitter = nil,
		companionModel = nil,
		companionBaseCf = nil,
		companionStarId = nil,
		companionUpgraded = false,
		companionGeneration = 0,
		avatarUserId = nil,
		fullSignature = "",
		baseStatLabel = "",
		generation = 0,
		currentUserId = nil,
		auraHandle = nil,
		mountedAuraId = nil,
		mountedAuraQuality = nil,
		desiredAuraId = nil,
		auraAttrConn = nil,
		auraWatchedPlayer = nil,
		auraBuildingRig = nil,
		auraGeneration = 0,
	}

	group.slots[rank] = slot
	if rank == 1 then
		group.centerPos = standAnchor.Position
	end

	applyEntryToSlot(group, slot, currentEntries[rank])
end

local function unregisterGroup(root: Model)
	local group = podiumGroups[root]
	if not group then
		return
	end
	podiumGroups[root] = nil
	for _, conn in ipairs(group.connections) do
		conn:Disconnect()
	end
	for _, slot in pairs(group.slots) do
		clearSlot(slot)
	end
end

local function registerGroup(instance: Instance)
	if not instance:IsA("Model") or podiumGroups[instance] ~= nil then
		return
	end

	local group: PodiumGroup = {
		root = instance,
		slots = {},
		connections = {},
		centerPos = instance:GetPivot().Position,
	}
	podiumGroups[instance] = group

	for _, child in ipairs(instance:GetChildren()) do
		task.spawn(tryRegisterSlot, group, child)
	end

	table.insert(group.connections, instance.ChildAdded:Connect(function(child: Instance)
		task.spawn(tryRegisterSlot, group, child)
	end))

	table.insert(group.connections, instance.AncestryChanged:Connect(function(_, parent)
		if parent == nil then
			unregisterGroup(instance)
		end
	end))
end

for _, tagged in ipairs(CollectionService:GetTagged(PODIUM_TAG)) do
	registerGroup(tagged)
end
table.insert(globalConnections, CollectionService:GetInstanceAddedSignal(PODIUM_TAG):Connect(registerGroup))
table.insert(
	globalConnections,
	CollectionService:GetInstanceRemovedSignal(PODIUM_TAG):Connect(function(inst: Instance)
		if inst:IsA("Model") then
			unregisterGroup(inst)
		end
	end)
)

-- ============================================================================
-- Data Normalization, Hydration & PodiumUpdated Listener
-- ============================================================================

local function normalizeEntry(raw: any, fallbackRank: number): PodiumEntry?
	if type(raw) ~= "table" then
		return nil
	end

	local rank = tonumber(raw.rank) or fallbackRank
	if rank < 1 or rank > 3 then
		return nil
	end

	local userId = tonumber(raw.userId) or 0
	local displayName = if type(raw.displayName) == "string" and raw.displayName ~= "" then raw.displayName else "Veilleur"
	local value = tonumber(raw.value) or tonumber(raw.score) or 0

	local statLabel: string
	if type(raw.statLabel) == "string" and raw.statLabel ~= "" then
		statLabel = raw.statLabel
	elseif type(raw.label) == "string" and raw.label ~= "" then
		statLabel = raw.label
	else
		local unit = if value == 1 then "capture" else "captures"
		statLabel = string.format("%s %s", formatNumber(value), unit)
	end

	local companionStarId: string? = if type(raw.companionStarId) == "string" and raw.companionStarId ~= "" then raw.companionStarId else nil
	local rarestStarId: string? = if type(raw.rarestStarId) == "string" and raw.rarestStarId ~= "" then raw.rarestStarId else nil
	local titleId: string? = if type(raw.titleId) == "string" and raw.titleId ~= "" then raw.titleId else nil

	-- Enrich online champions with live player attributes if missing from snapshot
	if userId ~= 0 and (companionStarId == nil or rarestStarId == nil) then
		local onlinePlayer = Players:GetPlayerByUserId(userId)
		if onlinePlayer then
			if companionStarId == nil then
				local attrComp = onlinePlayer:GetAttribute("EquippedCompanion")
				if type(attrComp) == "string" and attrComp ~= "" then
					companionStarId = attrComp
				end
			end
			if rarestStarId == nil then
				local attrAura = onlinePlayer:GetAttribute("EquippedAura")
				if type(attrAura) == "string" and attrAura ~= "" then
					rarestStarId = attrAura
				end
			end
		end
	end

	return {
		rank = rank,
		userId = userId,
		displayName = displayName,
		value = value,
		statLabel = statLabel,
		companionStarId = companionStarId,
		rarestStarId = rarestStarId,
		titleId = titleId,
	}
end

local function buildPlayersFallback(): { [number]: PodiumEntry }
	local list = Players:GetPlayers()
	table.sort(list, function(a: Player, b: Player)
		if a == localPlayer then
			return true
		end
		if b == localPlayer then
			return false
		end
		return a.UserId < b.UserId
	end)

	local result: { [number]: PodiumEntry } = {}
	for i = 1, math.min(3, #list) do
		local plr = list[i]
		local compAttr = plr:GetAttribute("EquippedCompanion")
		local auraAttr = plr:GetAttribute("EquippedAura")
		result[i] = {
			rank = i,
			userId = plr.UserId,
			displayName = if plr.DisplayName ~= "" then plr.DisplayName else plr.Name,
			value = 0,
			statLabel = "Veilleur du Sanctuaire",
			companionStarId = if type(compAttr) == "string" and compAttr ~= "" then compAttr else nil,
			rarestStarId = if type(auraAttr) == "string" and auraAttr ~= "" then auraAttr else nil,
			titleId = nil,
		}
	end
	return result
end

local function setEntriesFromList(rawList: any, authoritative: boolean)
	local nextEntries: { [number]: PodiumEntry } = {}
	local count = 0
	if type(rawList) == "table" then
		for i = 1, 3 do
			local normalized = normalizeEntry(rawList[i], i)
			if normalized then
				nextEntries[normalized.rank] = normalized
				count += 1
			end
		end
	end

	if count > 0 then
		if authoritative then
			hasAuthoritativeData = true
		end
		currentEntries = nextEntries
		renderAllGroups()
	elseif not hasAuthoritativeData then
		currentEntries = buildPlayersFallback()
		renderAllGroups()
	end
end

local function applyLeaderboardSnapshot(snapshot: any)
	if type(snapshot) ~= "table" then
		if not hasAuthoritativeData then
			currentEntries = buildPlayersFallback()
			renderAllGroups()
		end
		return
	end

	if type(snapshot.podium) == "table" and #snapshot.podium > 0 then
		setEntriesFromList(snapshot.podium, true)
		return
	end

	if type(snapshot.stardust) == "table" and #snapshot.stardust > 0 then
		setEntriesFromList(snapshot.stardust, true)
		return
	end

	if not hasAuthoritativeData then
		currentEntries = buildPlayersFallback()
		renderAllGroups()
	end
end

local function handlePodiumUpdated(payload: any)
	if type(payload) ~= "table" then
		return
	end
	local entries = if type(payload.entries) == "table" then payload.entries else payload
	setEntriesFromList(entries, true)
end

-- Subscribe to PodiumUpdated RemoteEvent (safe even while server wires it in parallel)
task.spawn(function()
	local ok, ev = pcall(function()
		return Remotes.GetEvent("PodiumUpdated", 15)
	end)
	if scriptDestroyed then
		return
	end
	if ok and typeof(ev) == "Instance" and ev:IsA("RemoteEvent") then
		table.insert(globalConnections, ev.OnClientEvent:Connect(handlePodiumUpdated))
		return
	end

	local okFolder, folder = pcall(Remotes.GetFolder, 10)
	if scriptDestroyed then
		return
	end
	if okFolder and folder then
		local existing = folder:FindFirstChild("PodiumUpdated")
		if existing and existing:IsA("RemoteEvent") then
			table.insert(globalConnections, existing.OnClientEvent:Connect(handlePodiumUpdated))
		else
			table.insert(
				globalConnections,
				folder.ChildAdded:Connect(function(child: Instance)
					if not scriptDestroyed and child.Name == "PodiumUpdated" and child:IsA("RemoteEvent") then
						table.insert(globalConnections, child.OnClientEvent:Connect(handlePodiumUpdated))
					end
				end)
			)
		end
	end
end)

-- Initial hydration via GetLeaderboards with gentle retry on cooldown
task.spawn(function()
	ClientState.Start()
	task.wait(0.8)

	local retryDelays = { 2.5, 4.5, 7.0 }
	for attempt = 1, #retryDelays + 1 do
		if scriptDestroyed or hasAuthoritativeData then
			break
		end
		local response = Net.invoke("GetLeaderboards", nil, 10)
		if scriptDestroyed then
			break
		end
		if response.ok and response.data then
			applyLeaderboardSnapshot(response.data)
			break
		end
		if not hasAuthoritativeData and next(currentEntries) == nil then
			currentEntries = buildPlayersFallback()
			renderAllGroups()
		end
		local waitSec = retryDelays[attempt]
		if waitSec then
			task.wait(waitSec)
		end
	end
end)

-- Refresh displayed podium slots when ranked players join/leave, and keep offline fallback fresh
table.insert(
	globalConnections,
	Players.PlayerAdded:Connect(function(joiningPlayer: Player)
		if scriptDestroyed then
			return
		end
		if not hasAuthoritativeData then
			task.defer(function()
				if not scriptDestroyed and not hasAuthoritativeData then
					currentEntries = buildPlayersFallback()
					renderAllGroups()
				end
			end)
		end
		for _, group in pairs(podiumGroups) do
			for rank = 1, 3 do
				local slot = group.slots[rank]
				if slot and slot.currentUserId == joiningPlayer.UserId then
					refreshSlotAuraState(group, slot)
				end
			end
		end
	end)
)

table.insert(
	globalConnections,
	Players.PlayerRemoving:Connect(function(leavingPlayer: Player)
		if scriptDestroyed then
			return
		end
		for _, group in pairs(podiumGroups) do
			for rank = 1, 3 do
				local slot = group.slots[rank]
				if slot and (slot.currentUserId == leavingPlayer.UserId or slot.auraWatchedPlayer == leavingPlayer) then
					refreshSlotAuraState(group, slot, leavingPlayer)
				end
			end
		end
	end)
)

-- Immediately re-evaluate podium 3D auras when the local player's aura quality tier override changes
table.insert(
	globalConnections,
	localPlayer:GetAttributeChangedSignal(QUALITY_ATTRIBUTE):Connect(function()
		task.defer(function()
			if not scriptDestroyed then
				nextAuraSyncAt = os.clock() + AURA_SYNC_INTERVAL
				syncAllPodiumAuras()
			end
		end)
	end)
)

table.insert(
	signalConnections,
	UIBus.FocusModeChanged:Connect(function(focused: boolean)
		for _, group in pairs(podiumGroups) do
			for _, slot in pairs(group.slots) do
				if slot.prompt and slot.prompt.Parent then
					slot.prompt.Enabled = (not focused) and (slot.currentUserId ~= nil)
				end
			end
		end
	end)
)

table.insert(
	signalConnections,
	Settings.Changed:Connect(function(key)
		if key == "ReducedMotion" then
			local reduced = Settings.reducedMotion()
			for _, group in pairs(podiumGroups) do
				local first = group.slots[1]
				if first then
					updateChampionSparklesState(first)
					if reduced and first.companionModel and first.companionBaseCf then
						first.companionModel:PivotTo(first.companionBaseCf)
					end
				end
			end
		end
	end)
)

-- ============================================================================
-- Single Micro-Loop for #1 Companion Star (<= 110 studs) & Throttled Aura Culling
-- ============================================================================

table.insert(
	globalConnections,
	RunService.Heartbeat:Connect(function()
		if scriptDestroyed or next(podiumGroups) == nil then
			return
		end

		local t = os.clock()
		if t >= nextAuraSyncAt then
			nextAuraSyncAt = t + AURA_SYNC_INTERVAL
			syncAllPodiumAuras()
		end

		if Settings.reducedMotion() then
			return
		end

		local viewerPos = getViewerPosition()
		if not viewerPos then
			return
		end

		local bobY = math.sin(t * 2.0) * 0.24
		local swayX = math.cos(t * 1.15) * 0.22
		local swayZ = math.sin(t * 1.15) * 0.16
		local spin = CFrame.Angles(0, t * 0.9, 0)

		for _, group in pairs(podiumGroups) do
			local delta = group.centerPos - viewerPos
			if delta.X * delta.X + delta.Y * delta.Y + delta.Z * delta.Z < ANIMATE_MAX_DISTANCE_SQ then
				local first = group.slots[1]
				if first and first.companionModel and first.companionModel.Parent and first.companionBaseCf then
					local targetCf = first.companionBaseCf * CFrame.new(swayX, bobY, swayZ) * spin
					first.companionModel:PivotTo(targetCf)
				end
			end
		end
	end)
)

script.Destroying:Connect(function()
	if scriptDestroyed then
		return
	end
	scriptDestroyed = true

	for _, conn in ipairs(globalConnections) do
		conn:Disconnect()
	end
	table.clear(globalConnections)

	for _, conn in ipairs(signalConnections) do
		conn:Disconnect()
	end
	table.clear(signalConnections)

	local rootsToClear: { Model } = {}
	for root in pairs(podiumGroups) do
		table.insert(rootsToClear, root)
	end
	for _, root in ipairs(rootsToClear) do
		unregisterGroup(root)
	end

	for userId, entry in pairs(descriptionCache) do
		destroySafe(entry.description)
		descriptionCache[userId] = nil
	end

	destroySafe(displayFolder)
end)
