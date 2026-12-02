--!strict
--[[
	ASTREIA - Community Wishing Well ("Puits a Etoiles")
	Cozy communal Stardust well located on SanctuaryIsle inside Workspace.SanctuaryProps.
	Players contribute 100 Stardust per wish; at 1 000 Stardust the well overflows,
	queuing a Meteor Shower (60%) or Aurora Borealis (40%), spawning an Astreia Comet
	on SanctuaryIsle (if none is active), and announcing the blessing server-wide.
	ServerScriptService.Server.WishingWell
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Types = require(Shared:WaitForChild("Types"))

local ServerFolder = assert(script.Parent, "[ASTREIA.WishingWell] script.Parent est introuvable.")
local Services = require(ServerFolder:WaitForChild("Services"))
local ServerUtils = require(ServerFolder:WaitForChild("ServerUtils"))
local ServerTypes = require(ServerFolder:WaitForChild("ServerTypes"))
local SecurityGuard = require(ServerFolder:WaitForChild("SecurityGuard"))

-- Wait for core server services (StarSpawner guarantees FloatingIslands exist before raycasting)
local DataStoreManager: ServerTypes.DataStoreManagerApi = Services.WaitFor("DataStoreManager")
local _StarSpawner: ServerTypes.StarSpawnerApi = Services.WaitFor("StarSpawner")
local WeatherSystem: ServerTypes.WeatherSystemApi = Services.WaitFor("WeatherSystem")

-- ============================================================================
-- Constants & Palette
-- ============================================================================

local WISH_COST = 100
local TARGET_STARDUST = 1000
local COOLDOWN_SECONDS = 1.0
local MAX_DISTANCE = 20

local RATE_LIMIT_KEY = "WishingWell"
local RATE_LIMIT_MAX_CALLS = 10
local COOLDOWN_ACTION_KEY = "MakeWish"

local PROPS_FOLDER_NAME = "SanctuaryProps"
local WELL_MODEL_NAME = "WishingWell"
local WELL_OFFSET_FROM_SANCTUARY = Vector3.new(0, 0, 24)
local RAYCAST_START_OFFSET_Y = 80
local RAYCAST_LENGTH = 160

local METEOR_SHOWER_CHANCE = 0.60
local MAX_DISPLAYED_CONTRIBUTORS = 5

-- Cozy Twilight Indigo, Turquoise/Lavender Water & Gold Palette
local COLOR_STONE_BASE = Color3.fromRGB(34, 28, 56)
local COLOR_STONE_MID = Color3.fromRGB(48, 40, 78)
local COLOR_STONE_RIM = Color3.fromRGB(64, 54, 98)
local COLOR_STONE_TRIM = Color3.fromRGB(118, 102, 166)
local COLOR_ARCH_GLOW = Color3.fromRGB(168, 224, 255)
local COLOR_GOLD = Color3.fromRGB(255, 214, 118)
local COLOR_GOLD_SOFT = Color3.fromRGB(255, 242, 196)

local COLOR_WATER_LOW = Color3.fromRGB(92, 164, 218)
local COLOR_WATER_MID = Color3.fromRGB(142, 178, 255)
local COLOR_WATER_HIGH = Color3.fromRGB(152, 248, 244)

local COLOR_UI_BG = Color3.fromRGB(20, 16, 40)
local COLOR_UI_STROKE = Color3.fromRGB(142, 128, 214)
local COLOR_UI_BAR_BG = Color3.fromRGB(36, 30, 64)
local COLOR_UI_SUBTITLE = Color3.fromRGB(218, 224, 248)

-- ============================================================================
-- State
-- ============================================================================

local rng = Random.new()
local cooldowns = ServerUtils.CreateCooldownTracker()

local currentPool = 0
local contributors: { string } = {}
local contributorSeen: { [string]: boolean } = {}
local isProcessingWish = false

type WellVisualRefs = {
	Model: Model,
	WellCenter: Vector3,
	WaterPart: Part,
	WaterBaseY: number,
	WaterLight: PointLight,
	AmbientEmitter: ParticleEmitter,
	BurstEmitter: ParticleEmitter,
	GaugeLabel: TextLabel,
	ProgressFill: Frame,
	Prompt: ProximityPrompt,
}

local wellRefs: WellVisualRefs? = nil

-- ============================================================================
-- Workspace & Ground Raycast Helpers
-- ============================================================================

local function ensureWorkspaceFolder(name: string): Folder
	local existing = workspace:FindFirstChild(name)
	if existing and existing:IsA("Folder") then
		return existing
	end

	local folder = Instance.new("Folder")
	folder.Name = name
	folder.Parent = workspace
	return folder
end

local sanctuaryPropsFolder = ensureWorkspaceFolder(PROPS_FOLDER_NAME)

local function buildGroundRaycastParams(): RaycastParams
	local excluded: { Instance } = { sanctuaryPropsFolder }
	local excludedFolderNames = {
		"SpawnedStars",
		"SanctuaryBoards",
		"CelestialEvents",
		"IslandTeleporters",
	}

	for _, folderName in ipairs(excludedFolderNames) do
		local folder = workspace:FindFirstChild(folderName)
		if folder then
			table.insert(excluded, folder)
		end
	end

	for _, player in ipairs(Players:GetPlayers()) do
		if player.Character then
			table.insert(excluded, player.Character)
		end
	end

	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = excluded
	return params
end

local function sampleGroundY(x: number, z: number, fallbackY: number, rayParams: RaycastParams): number
	local origin = Vector3.new(x, fallbackY + RAYCAST_START_OFFSET_Y, z)
	local direction = Vector3.new(0, -RAYCAST_LENGTH, 0)
	local result = workspace:Raycast(origin, direction, rayParams)
	if result then
		return result.Position.Y
	end
	return fallbackY
end

-- ============================================================================
-- 3D Geometry Builders
-- ============================================================================

local function createStaticPart(
	name: string,
	size: Vector3,
	cframe: CFrame,
	color: Color3,
	material: Enum.Material,
	canCollide: boolean,
	parent: Instance
): Part
	local part = Instance.new("Part")
	part.Name = name
	part.Size = size
	part.CFrame = cframe
	part.Anchored = true
	part.CanCollide = canCollide
	part.Color = color
	part.Material = material
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	part.Parent = parent
	return part
end

local function createHorizontalCylinder(
	name: string,
	center: Vector3,
	diameter: number,
	thickness: number,
	color: Color3,
	material: Enum.Material,
	canCollide: boolean,
	parent: Instance
): Part
	local part = Instance.new("Part")
	part.Name = name
	part.Shape = Enum.PartType.Cylinder
	part.Size = Vector3.new(thickness, diameter, diameter)
	part.CFrame = CFrame.new(center) * CFrame.Angles(0, 0, math.rad(90))
	part.Anchored = true
	part.CanCollide = canCollide
	part.Color = color
	part.Material = material
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	part.Parent = parent
	return part
end

local function buildCircularRing(
	parent: Instance,
	namePrefix: string,
	center: Vector3,
	radius: number,
	segmentCount: number,
	width: number,
	height: number,
	color: Color3,
	material: Enum.Material,
	canCollide: boolean
)
	local arcLength = (2 * math.pi * radius) / segmentCount
	for i = 1, segmentCount do
		local a0 = ((i - 1) / segmentCount) * math.pi * 2
		local a1 = (i / segmentCount) * math.pi * 2
		local p0 = Vector3.new(center.X + math.cos(a0) * radius, center.Y, center.Z + math.sin(a0) * radius)
		local p1 = Vector3.new(center.X + math.cos(a1) * radius, center.Y, center.Z + math.sin(a1) * radius)
		local mid = (p0 + p1) * 0.5
		local tangent = (p1 - p0).Unit

		local segment = createStaticPart(
			namePrefix .. "_" .. tostring(i),
			Vector3.new(width, height, arcLength * 1.12),
			CFrame.lookAt(mid, mid + tangent),
			color,
			material,
			canCollide,
			parent
		)
		if material == Enum.Material.Neon then
			segment.CastShadow = false
		end
	end
end

local function buildLuminousArch(
	parent: Instance,
	namePrefix: string,
	pStart: Vector3,
	pEnd: Vector3,
	archHeight: number,
	segments: number
)
	local points: { Vector3 } = {}
	for i = 0, segments do
		local t = i / segments
		local basePos = pStart:Lerp(pEnd, t)
		local lift = math.sin(t * math.pi) * archHeight
		table.insert(points, basePos + Vector3.new(0, lift, 0))
	end

	for i = 1, segments do
		local a = points[i]
		local b = points[i + 1]
		local mid = (a + b) * 0.5
		local len = (b - a).Magnitude
		local cf = CFrame.lookAt(mid, b)

		createStaticPart(
			namePrefix .. "_Stone_" .. tostring(i),
			Vector3.new(0.55, 0.55, len * 1.12),
			cf,
			COLOR_STONE_RIM,
			Enum.Material.Slate,
			false,
			parent
		)

		local trim = createStaticPart(
			namePrefix .. "_Glow_" .. tostring(i),
			Vector3.new(0.22, 0.22, len * 1.08),
			cf * CFrame.new(0, 0.24, 0),
			COLOR_ARCH_GLOW,
			Enum.Material.Neon,
			false,
			parent
		)
		trim.CastShadow = false
		trim.CanTouch = false
		trim.CanQuery = false
	end
end

local function buildWishingWell(groundCenter: Vector3): WellVisualRefs
	local existing = sanctuaryPropsFolder:FindFirstChild(WELL_MODEL_NAME)
	if existing then
		existing:Destroy()
	end

	local model = Instance.new("Model")
	model.Name = WELL_MODEL_NAME

	-- Tiered dark indigo stone plinth & basin base
	local basePlinth = createHorizontalCylinder(
		"BasePlinth",
		Vector3.new(groundCenter.X, groundCenter.Y + 0.35, groundCenter.Z),
		12.6,
		0.7,
		COLOR_STONE_BASE,
		Enum.Material.Slate,
		true,
		model
	)
	model.PrimaryPart = basePlinth

	createHorizontalCylinder(
		"InnerStep",
		Vector3.new(groundCenter.X, groundCenter.Y + 0.9, groundCenter.Z),
		10.8,
		0.5,
		COLOR_STONE_MID,
		Enum.Material.Slate,
		true,
		model
	)

	-- Dark basin floor beneath the water
	createHorizontalCylinder(
		"BasinFloor",
		Vector3.new(groundCenter.X, groundCenter.Y + 1.3, groundCenter.Z),
		8.2,
		0.45,
		COLOR_STONE_BASE,
		Enum.Material.Slate,
		true,
		model
	)

	-- Stepped circular stone wall (margelle etagee)
	buildCircularRing(
		model,
		"BasinWallLower",
		Vector3.new(groundCenter.X, groundCenter.Y + 2.0, groundCenter.Z),
		4.35,
		18,
		1.1,
		1.7,
		COLOR_STONE_MID,
		Enum.Material.Slate,
		true
	)
	buildCircularRing(
		model,
		"BasinRimUpper",
		Vector3.new(groundCenter.X, groundCenter.Y + 2.95, groundCenter.Z),
		4.55,
		18,
		1.45,
		0.55,
		COLOR_STONE_RIM,
		Enum.Material.Slate,
		true
	)
	buildCircularRing(
		model,
		"RimRuneTrim",
		Vector3.new(groundCenter.X, groundCenter.Y + 3.26, groundCenter.Z),
		4.55,
		18,
		0.22,
		0.1,
		COLOR_GOLD,
		Enum.Material.Neon,
		false
	)

	-- Luminous turquoise/lavender stellar water surface
	local waterBaseY = groundCenter.Y + 2.52
	local waterPart = createHorizontalCylinder(
		"StellarWater",
		Vector3.new(groundCenter.X, waterBaseY, groundCenter.Z),
		7.6,
		0.32,
		COLOR_WATER_LOW,
		Enum.Material.Neon,
		false,
		model
	)
	waterPart.Transparency = 0.24
	waterPart.CastShadow = false
	waterPart.CanTouch = false

	-- Soft PointLight emanating from the well water
	local waterLight = Instance.new("PointLight")
	waterLight.Name = "WellGlowLight"
	waterLight.Color = COLOR_WATER_LOW
	waterLight.Brightness = 1.5
	waterLight.Range = 22
	waterLight.Parent = waterPart

	-- Continuous rising sparkle ParticleEmitter
	local ambientEmitter = Instance.new("ParticleEmitter")
	ambientEmitter.Name = "RisingSparks"
	ambientEmitter.Color = ColorSequence.new({
		ColorSequenceKeypoint.new(0, COLOR_WATER_LOW),
		ColorSequenceKeypoint.new(0.55, COLOR_WATER_MID),
		ColorSequenceKeypoint.new(1, COLOR_GOLD_SOFT),
	})
	ambientEmitter.LightEmission = 0.9
	ambientEmitter.LightInfluence = 0
	ambientEmitter.Rate = 12
	ambientEmitter.Lifetime = NumberRange.new(1.8, 3.2)
	ambientEmitter.Speed = NumberRange.new(1.2, 2.8)
	ambientEmitter.EmissionDirection = Enum.NormalId.Right -- Horizontal cylinder is rotated +90 deg on Z, so +X points UP
	ambientEmitter.SpreadAngle = Vector2.new(18, 18)
	ambientEmitter.Acceleration = Vector3.new(0, 1.4, 0)
	ambientEmitter.Drag = 0.6
	ambientEmitter.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.24),
		NumberSequenceKeypoint.new(0.6, 0.16),
		NumberSequenceKeypoint.new(1, 0),
	})
	ambientEmitter.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.1),
		NumberSequenceKeypoint.new(0.75, 0.45),
		NumberSequenceKeypoint.new(1, 1),
	})
	ambientEmitter.Parent = waterPart

	-- Golden burst ParticleEmitter (triggered on each wish and at 100%)
	local burstEmitter = Instance.new("ParticleEmitter")
	burstEmitter.Name = "GoldenWishBurst"
	burstEmitter.Color = ColorSequence.new(COLOR_GOLD, COLOR_GOLD_SOFT)
	burstEmitter.LightEmission = 1
	burstEmitter.LightInfluence = 0
	burstEmitter.Rate = 0
	burstEmitter.Lifetime = NumberRange.new(1.2, 2.4)
	burstEmitter.Speed = NumberRange.new(5.0, 11.5)
	burstEmitter.EmissionDirection = Enum.NormalId.Right
	burstEmitter.SpreadAngle = Vector2.new(42, 42)
	burstEmitter.Acceleration = Vector3.new(0, 2.8, 0)
	burstEmitter.Drag = 1.4
	burstEmitter.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.45),
		NumberSequenceKeypoint.new(0.5, 0.28),
		NumberSequenceKeypoint.new(1, 0),
	})
	burstEmitter.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0),
		NumberSequenceKeypoint.new(0.7, 0.35),
		NumberSequenceKeypoint.new(1, 1),
	})
	burstEmitter.Parent = waterPart

	-- 4 small columns around the rim supporting crossed luminous arches
	local columnRadius = 4.65
	local columnHeight = 5.4
	local columnTops: { Vector3 } = {}

	for i = 1, 4 do
		local angle = math.rad(45 + (i - 1) * 90)
		local cx = groundCenter.X + math.cos(angle) * columnRadius
		local cz = groundCenter.Z + math.sin(angle) * columnRadius
		local baseY = groundCenter.Y + 3.2

		-- Column plinth
		createStaticPart(
			"ColumnBase_" .. tostring(i),
			Vector3.new(1.15, 0.5, 1.15),
			CFrame.new(cx, baseY + 0.25, cz) * CFrame.Angles(0, -angle, 0),
			COLOR_STONE_BASE,
			Enum.Material.Slate,
			true,
			model
		)

		-- Column shaft
		createStaticPart(
			"ColumnShaft_" .. tostring(i),
			Vector3.new(0.78, columnHeight, 0.78),
			CFrame.new(cx, baseY + 0.5 + (columnHeight * 0.5), cz) * CFrame.Angles(0, -angle, 0),
			COLOR_STONE_MID,
			Enum.Material.Slate,
			true,
			model
		)

		-- Column capital
		local topY = baseY + 0.5 + columnHeight
		createStaticPart(
			"ColumnCapital_" .. tostring(i),
			Vector3.new(1.1, 0.42, 1.1),
			CFrame.new(cx, topY + 0.21, cz) * CFrame.Angles(0, -angle, 0),
			COLOR_STONE_TRIM,
			Enum.Material.Slate,
			false,
			model
		)

		table.insert(columnTops, Vector3.new(cx, topY + 0.4, cz))
	end

	-- Two crossed luminous arches spanning diagonal columns
	buildLuminousArch(model, "ArchA", columnTops[1], columnTops[3], 3.1, 10)
	buildLuminousArch(model, "ArchB", columnTops[2], columnTops[4], 3.1, 10)

	-- Floating golden keystone orb at arch apex
	local apexPos = Vector3.new(groundCenter.X, columnTops[1].Y + 3.1, groundCenter.Z)
	local apexOrb = Instance.new("Part")
	apexOrb.Name = "ArchKeystoneOrb"
	apexOrb.Shape = Enum.PartType.Ball
	apexOrb.Size = Vector3.new(1.15, 1.15, 1.15)
	apexOrb.Position = apexPos
	apexOrb.Anchored = true
	apexOrb.CanCollide = false
	apexOrb.CanTouch = false
	apexOrb.CanQuery = false
	apexOrb.CastShadow = false
	apexOrb.Material = Enum.Material.Neon
	apexOrb.Color = COLOR_GOLD
	apexOrb.TopSurface = Enum.SurfaceType.Smooth
	apexOrb.BottomSurface = Enum.SurfaceType.Smooth
	apexOrb.Parent = model

	-- Invisible interaction anchor at center of the well
	local wellCenter = Vector3.new(groundCenter.X, groundCenter.Y + 3.0, groundCenter.Z)
	local promptAnchor = createStaticPart(
		"PromptAnchor",
		Vector3.new(2, 2, 2),
		CFrame.new(wellCenter),
		COLOR_STONE_BASE,
		Enum.Material.SmoothPlastic,
		false,
		model
	)
	promptAnchor.Transparency = 1
	promptAnchor.CanTouch = false
	promptAnchor.CastShadow = false

	-- ProximityPrompt
	local prompt = Instance.new("ProximityPrompt")
	prompt.Name = "WishingWellPrompt"
	prompt.ActionText = "Offrir 100 Stardust (Météo Serveur)"
	prompt.ObjectText = "Puits Communautaire"
	prompt.HoldDuration = 0.2
	prompt.MaxActivationDistance = 14
	prompt.RequiresLineOfSight = false
	prompt.Parent = promptAnchor

	-- Overhead BillboardGui
	local billboard = Instance.new("BillboardGui")
	billboard.Name = "WishingWellBillboard"
	billboard.Adornee = apexOrb
	billboard.Size = UDim2.fromOffset(310, 114)
	billboard.StudsOffset = Vector3.new(0, 3.2, 0)
	billboard.MaxDistance = 120
	billboard.LightInfluence = 0
	billboard.AlwaysOnTop = false
	billboard.Parent = apexOrb

	local container = Instance.new("Frame")
	container.Name = "Panel"
	container.Size = UDim2.fromScale(1, 1)
	container.BackgroundColor3 = COLOR_UI_BG
	container.BackgroundTransparency = 0.18
	container.BorderSizePixel = 0
	container.Parent = billboard

	local containerCorner = Instance.new("UICorner")
	containerCorner.CornerRadius = UDim.new(0, 12)
	containerCorner.Parent = container

	local containerStroke = Instance.new("UIStroke")
	containerStroke.Color = COLOR_UI_STROKE
	containerStroke.Thickness = 1.6
	containerStroke.Transparency = 0.25
	containerStroke.Parent = container

	local padding = Instance.new("UIPadding")
	padding.PaddingTop = UDim.new(0, 8)
	padding.PaddingBottom = UDim.new(0, 8)
	padding.PaddingLeft = UDim.new(0, 12)
	padding.PaddingRight = UDim.new(0, 12)
	padding.Parent = container

	local titleLabel = Instance.new("TextLabel")
	titleLabel.Name = "Title"
	titleLabel.BackgroundTransparency = 1
	titleLabel.Size = UDim2.new(1, 0, 0, 26)
	titleLabel.Position = UDim2.fromOffset(0, 0)
	titleLabel.Font = Enum.Font.GothamBold
	titleLabel.Text = "Puits Communautaire (Météo)"
	titleLabel.TextColor3 = COLOR_GOLD
	titleLabel.TextStrokeColor3 = Color3.fromRGB(16, 12, 30)
	titleLabel.TextStrokeTransparency = 0.3
	titleLabel.TextScaled = true
	titleLabel.Parent = container

	local gaugeLabel = Instance.new("TextLabel")
	gaugeLabel.Name = "GaugeText"
	gaugeLabel.BackgroundTransparency = 1
	gaugeLabel.Size = UDim2.new(1, 0, 0, 22)
	gaugeLabel.Position = UDim2.fromOffset(0, 28)
	gaugeLabel.Font = Enum.Font.GothamSemibold
	gaugeLabel.Text = string.format("%d / %d Stardust", currentPool, TARGET_STARDUST)
	gaugeLabel.TextColor3 = Color3.fromRGB(246, 248, 255)
	gaugeLabel.TextStrokeColor3 = Color3.fromRGB(16, 12, 30)
	gaugeLabel.TextStrokeTransparency = 0.35
	gaugeLabel.TextScaled = true
	gaugeLabel.Parent = container

	local barTrack = Instance.new("Frame")
	barTrack.Name = "ProgressTrack"
	barTrack.Size = UDim2.new(1, 0, 0, 14)
	barTrack.Position = UDim2.fromOffset(0, 54)
	barTrack.BackgroundColor3 = COLOR_UI_BAR_BG
	barTrack.BorderSizePixel = 0
	barTrack.ClipsDescendants = true
	barTrack.Parent = container

	local trackCorner = Instance.new("UICorner")
	trackCorner.CornerRadius = UDim.new(0, 7)
	trackCorner.Parent = barTrack

	local trackStroke = Instance.new("UIStroke")
	trackStroke.Color = COLOR_UI_STROKE
	trackStroke.Thickness = 1
	trackStroke.Transparency = 0.45
	trackStroke.Parent = barTrack

	local progressFill = Instance.new("Frame")
	progressFill.Name = "ProgressFill"
	progressFill.Size = UDim2.fromScale(0, 1)
	progressFill.BackgroundColor3 = COLOR_WATER_HIGH
	progressFill.BorderSizePixel = 0
	progressFill.Parent = barTrack

	local fillCorner = Instance.new("UICorner")
	fillCorner.CornerRadius = UDim.new(0, 7)
	fillCorner.Parent = progressFill

	local fillGradient = Instance.new("UIGradient")
	fillGradient.Color = ColorSequence.new({
		ColorSequenceKeypoint.new(0, COLOR_WATER_MID),
		ColorSequenceKeypoint.new(0.65, COLOR_WATER_HIGH),
		ColorSequenceKeypoint.new(1, COLOR_GOLD),
	})
	fillGradient.Parent = progressFill

	local subtitleLabel = Instance.new("TextLabel")
	subtitleLabel.Name = "Subtitle"
	subtitleLabel.BackgroundTransparency = 1
	subtitleLabel.Size = UDim2.new(1, 0, 0, 20)
	subtitleLabel.Position = UDim2.fromOffset(0, 74)
	subtitleLabel.Font = Enum.Font.GothamMedium
	subtitleLabel.Text = "Objectif : Pluie de Meteores + Comete !"
	subtitleLabel.TextColor3 = COLOR_UI_SUBTITLE
	subtitleLabel.TextStrokeColor3 = Color3.fromRGB(16, 12, 30)
	subtitleLabel.TextStrokeTransparency = 0.4
	subtitleLabel.TextScaled = true
	subtitleLabel.Parent = container

	model.Parent = sanctuaryPropsFolder

	return {
		Model = model,
		WellCenter = wellCenter,
		WaterPart = waterPart,
		WaterBaseY = waterBaseY,
		WaterLight = waterLight,
		AmbientEmitter = ambientEmitter,
		BurstEmitter = burstEmitter,
		GaugeLabel = gaugeLabel,
		ProgressFill = progressFill,
		Prompt = prompt,
	}
end

-- ============================================================================
-- State Replication & Visual Updates
-- ============================================================================

local function syncWorkspaceAttributes()
	workspace:SetAttribute("WishingWellStardust", currentPool)
	workspace:SetAttribute("WishingWellTarget", TARGET_STARDUST)
end

local function computeWaterColor(ratio: number): Color3
	if ratio < 0.5 then
		return COLOR_WATER_LOW:Lerp(COLOR_WATER_MID, ratio * 2)
	end
	return COLOR_WATER_MID:Lerp(COLOR_WATER_HIGH, (ratio - 0.5) * 2)
end

local function refreshWellVisuals()
	syncWorkspaceAttributes()

	local refs = wellRefs
	if not refs then
		return
	end

	local ratio = math.clamp(currentPool / TARGET_STARDUST, 0, 1)
	local waterColor = computeWaterColor(ratio)
	local targetTransparency = 0.24 - (ratio * 0.20)
	local targetBrightness = 1.5 + (ratio * 2.1)
	local targetRange = 22 + (ratio * 14)
	local targetWaterY = refs.WaterBaseY + (ratio * 0.28)
	local targetPos = Vector3.new(refs.WaterPart.Position.X, targetWaterY, refs.WaterPart.Position.Z)

	if refs.GaugeLabel.Parent then
		refs.GaugeLabel.Text = string.format("%d / %d Stardust", currentPool, TARGET_STARDUST)
	end

	if refs.ProgressFill.Parent then
		TweenService:Create(
			refs.ProgressFill,
			TweenInfo.new(0.35, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
			{ Size = UDim2.fromScale(ratio, 1) }
		):Play()
	end

	if refs.WaterPart.Parent then
		TweenService:Create(
			refs.WaterPart,
			TweenInfo.new(0.4, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
			{
				Color = waterColor,
				Transparency = targetTransparency,
				Position = targetPos,
			}
		):Play()
	end

	if refs.WaterLight.Parent then
		TweenService:Create(
			refs.WaterLight,
			TweenInfo.new(0.4, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
			{
				Color = waterColor,
				Brightness = targetBrightness,
				Range = targetRange,
			}
		):Play()
	end

	if refs.AmbientEmitter.Parent then
		refs.AmbientEmitter.Rate = math.floor(12 + (ratio * 20))
	end
end

local function formatContributorSuffix(names: { string }): string
	if #names == 0 then
		return ""
	end

	local shown: { string } = {}
	local limit = math.min(#names, MAX_DISPLAYED_CONTRIBUTORS)
	for i = 1, limit do
		table.insert(shown, names[i])
	end

	local joined = table.concat(shown, ", ")
	if #names > MAX_DISPLAYED_CONTRIBUTORS then
		joined = joined .. string.format(" (+%d)", #names - MAX_DISPLAYED_CONTRIBUTORS)
	end

	return " • Veilleurs : " .. joined
end

-- ============================================================================
-- Community Wish Logic
-- ============================================================================

local function triggerWellOverflow(cycleContributors: { string })
	local refs = wellRefs
	if refs then
		if refs.BurstEmitter.Parent then
			refs.BurstEmitter:Emit(95)
		end
		if refs.AmbientEmitter.Parent then
			refs.AmbientEmitter:Emit(35)
		end
	end

	local chosenWeather: Types.WeatherId = if rng:NextNumber() < METEOR_SHOWER_CHANCE
		then "MeteorShower"
		else "AuroraBorealis"

	WeatherSystem.QueuePurchasedWeather(chosenWeather, "le Puits a Etoiles")

	local cometEvent = Services.GetOptional("CometEvent") :: ServerTypes.CometEventApi?
	if cometEvent and not cometEvent.IsCometActive() then
		cometEvent.SpawnComet("SanctuaryIsle")
	end

	local socialManager = Services.GetOptional("SocialManager") :: ServerTypes.SocialManagerApi?
	if socialManager then
		local message = "Le Puits a Etoiles deborde ! Pluie celeste et Comete offertes grace aux veilleurs !"
			.. formatContributorSuffix(cycleContributors)
		socialManager.AnnounceSystemEvent(
			"WeatherEvent",
			"PUITS A ETOILES EXAUCE",
			message,
			COLOR_GOLD
		)
	end
end

local function handleWishTriggered(player: Player)
	local refs = wellRefs
	if not refs then
		return
	end

	if not SecurityGuard.CheckRateLimit(player, RATE_LIMIT_KEY, RATE_LIMIT_MAX_CALLS) then
		return
	end

	if not SecurityGuard.IsPlayerWithinRange(player, refs.WellCenter, MAX_DISTANCE) then
		return
	end

	if not cooldowns:CheckAndConsume(player.UserId, COOLDOWN_ACTION_KEY, COOLDOWN_SECONDS) then
		return
	end

	if isProcessingWish then
		return
	end
	isProcessingWish = true

	local overflowContributors: { string }? = nil

	local callOk, callErr = pcall(function()
		local ok = DataStoreManager.MutateProfile(
			player,
			"WishingWell",
			function(profile: Types.PlayerProfile): (boolean, Types.ErrorCode?, string?)
				if profile.Stardust < WISH_COST then
					return false, "ERR_INSUFFICIENT_STARDUST", "Il te faut 100 Stardust pour faire un voeu."
				end

				profile.Stardust -= WISH_COST
				return true, nil, nil
			end
		)

		if not ok then
			return
		end

		currentPool += WISH_COST

		local displayName = player.DisplayName
		if displayName ~= "" and not contributorSeen[displayName] then
			contributorSeen[displayName] = true
			table.insert(contributors, displayName)
		end

		if refs.BurstEmitter.Parent then
			refs.BurstEmitter:Emit(28)
		end

		if currentPool >= TARGET_STARDUST then
			currentPool = 0
			local snapshot: { string } = {}
			for _, name in ipairs(contributors) do
				table.insert(snapshot, name)
			end
			table.clear(contributors)
			table.clear(contributorSeen)
			overflowContributors = snapshot
		end

		refreshWellVisuals()
	end)

	isProcessingWish = false

	if not callOk then
		warn(string.format("[ASTREIA.WishingWell] Erreur lors d'un voeu de %s : %s", player.Name, tostring(callErr)))
		return
	end

	local contributorsToAnnounce = overflowContributors
	if contributorsToAnnounce ~= nil then
		triggerWellOverflow(contributorsToAnnounce)
	end
end

-- ============================================================================
-- Cleanup & Boot
-- ============================================================================

Players.PlayerRemoving:Connect(function(player: Player)
	cooldowns:ClearPlayer(player.UserId)
end)

local sanctuary = Config.IslandsById.SanctuaryIsle
local fallbackCenter = if sanctuary then sanctuary.Center else Vector3.new(0, 60, 0)
local targetPos = fallbackCenter + WELL_OFFSET_FROM_SANCTUARY

local rayParams = buildGroundRaycastParams()
local groundY = sampleGroundY(targetPos.X, targetPos.Z, fallbackCenter.Y, rayParams)
local groundCenter = Vector3.new(targetPos.X, groundY, targetPos.Z)

local builtRefs = buildWishingWell(groundCenter)
wellRefs = builtRefs
refreshWellVisuals()
builtRefs.Prompt.Triggered:Connect(handleWishTriggered)
