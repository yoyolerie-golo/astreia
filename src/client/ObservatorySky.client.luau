--!strict
--[[
	ASTREIA - Observatory Mode & Living Constellations in the Sky (V7 Phase 2)
	Client-only celestial sky dome + Telescope observatory camera & overlay.

	Responsibilities:
	  1. Builds 100% data-driven 3D constellations on the celestial sphere
	     (R = 460 studs around SanctuaryIsle) inside Workspace.AstreiaConstellationsSky,
	     using Config.Constellations (automatically supports Phase 3 SecretStars
	     or any future entries).
	  2. Dual visual state:
	     - Normal night sky: completed constellations glow subtly (soft twinkling
	       stars + fine gold beams at Transparency 0.52, labels hidden); incomplete
	       constellations stay invisible.
	     - Observatory mode: completed constellations shine clearly (beams at 0.14,
	       gold labels + bonus visible); incomplete constellations appear as gentle
	       celestial silhouettes (pale stars 0.65, soft dashed beams 0.80, "X/Y etoiles").
	  3. Smooth Telescope mode triggered by CollectionService tag
	     "AstreiaTelescopePrompt": cinematic camera transition, free PC/mobile
	     panning with exponential damping, clickable constellation focus chips,
	     cumulative passive bonuses bar, and bulletproof restoration on exit.
]]

local CollectionService = game:GetService("CollectionService")
local ContextActionService = game:GetService("ContextActionService")
local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ProximityPromptService = game:GetService("ProximityPromptService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Types = require(Shared:WaitForChild("Types"))

local Modules = script.Parent:WaitForChild("Modules")
local ClientState = require(Modules:WaitForChild("ClientState"))
local Theme = require(Modules:WaitForChild("Theme"))
local Ornate = require(Modules:WaitForChild("Ornate"))
local Widgets = require(Modules:WaitForChild("Widgets"))
local UIUtil = require(Modules:WaitForChild("UIUtil"))
local UIBus = require(Modules:WaitForChild("UIBus"))
local Settings = require(Modules:WaitForChild("Settings"))
local Audio = require(Modules:WaitForChild("Audio"))

local create = UIUtil.create
local DS = Theme.DS
local D = DS.Colors
local DSF = DS.Fonts

local localPlayer = Players.LocalPlayer
local playerGui = localPlayer:WaitForChild("PlayerGui")
local isTouchOnly = UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled

-- ============================================================================
-- Constants & Visual Palette
-- ============================================================================

local TELESCOPE_PROMPT_TAG = "AstreiaTelescopePrompt"
local SKY_FOLDER_NAME = "AstreiaConstellationsSky"
local WORLD_LABELS_HIDDEN_ATTR = "AstreiaWorldLabelsHidden"
local OBSERVATORY_ACTIVE_ATTR = "AstreiaObservatoryActive"
local OBSERVATORY_REQUEST_ATTR = "AstreiaObservatoryRequest"
local MOVEMENT_SINK_ACTION = "AstreiaObservatoryMovementSink"

local STAR_IMAGE_ID = "rbxassetid://102648375149008"
local BEAM_TEXTURE_ID = "rbxassetid://104224046703361"

local SKY_RADIUS = 460
local PATTERN_SCALE_STUDS = 56
local FALLBACK_SKY_CENTER = Vector3.new(0, 60, 0)
local FALLBACK_CAMERA_ORIGIN = Vector3.new(0, 74, -15)

local DEFAULT_LOOK_AZIMUTH = 0
local DEFAULT_LOOK_ELEVATION = 42
local OBSERVATORY_FOV = 58

local BASE_MIN_YAW = -85
local BASE_MAX_YAW = 85
local BASE_MIN_PITCH = 18
local BASE_MAX_PITCH = 68

local ENTER_TWEEN_SECONDS = 0.9
local ENTER_REDUCED_SECONDS = 0.15
local EXIT_TWEEN_SECONDS = 0.55
local PAN_DAMPING = 7.5
local MOUSE_SENSITIVITY = 0.20
local TOUCH_SENSITIVITY = 0.26
local COMPACT_BREAKPOINT = 900

local GOLD_COLOR = Color3.fromHex("#E6C27A")
local GOLD_LIGHT = Color3.fromHex("#F5E6C4")
local NIGHT_BG = Color3.fromHex("#0D152B")
local NIGHT_CARD = Color3.fromHex("#121C36")
local IVORY_TEXT = Color3.fromHex("#F5F0E6")
local SOFT_TEXT = Color3.fromHex("#C8D3E8")
local MUTED_TEXT = Color3.fromHex("#8494B5")
local SILHOUETTE_STAR = Color3.fromHex("#A7B7D8")
local SILHOUETTE_BEAM_A = Color3.fromHex("#7D91B8")
local SILHOUETTE_BEAM_B = Color3.fromHex("#9FB1D4")

local PASSIVE_BONUS_ATTRIBUTES: { { attr: string, kind: "mult" | "add", label: string } } = {
	{ attr = "ConstellationWalkSpeedMultiplier", kind = "mult", label = "Vitesse" },
	{ attr = "ConstellationLuckMultiplier", kind = "mult", label = "Chance" },
	{ attr = "ConstellationMutationBonus", kind = "add", label = "Mutation" },
	{ attr = "ConstellationStardustMultiplier", kind = "mult", label = "Stardust" },
}

-- ============================================================================
-- Local Data Types
-- ============================================================================

type ConstellationEntry = {
	Id: string,
	DisplayName: string,
	Description: string?,
	BonusLabel: string,
	StarIds: { string },
	AzimuthDeg: number,
	ElevationDeg: number,
	Color: Color3,
}

type PatternPoint = {
	u: number,
	v: number,
	major: boolean?,
}

type ConstellationPattern = {
	points: { PatternPoint },
	edges: { { number } },
}

type StarVisualNode = {
	part: Part,
	attachment: Attachment,
	billboard: BillboardGui,
	image: ImageLabel,
	baseStudSize: number,
	phase: number,
	speed: number,
}

type ConstellationVisual = {
	config: ConstellationEntry,
	model: Folder,
	centerWorld: Vector3,
	stars: { StarVisualNode },
	beams: { Beam },
	labelPart: Part,
	labelGui: BillboardGui,
	labelTitle: TextLabel,
	labelSub: TextLabel,
	foundCount: number,
	totalCount: number,
	completed: boolean,
}

type ChipWidget = {
	id: string,
	button: TextButton,
	stroke: UIStroke,
	starIcon: Frame,
	nameLabel: TextLabel,
	subLabel: TextLabel,
}

type ObservatoryState = "Idle" | "Entering" | "Active" | "Exiting"

-- ============================================================================
-- Poetic 2D Astronomical Motifs (5-7 stars per ConstellationId)
-- ============================================================================

local PATTERNS_BY_ID: { [string]: ConstellationPattern } = {
	-- Crescent / Dawn Arc (6 stars)
	DawnTwilight = {
		points = {
			{ u = -0.92, v = -0.24, major = false },
			{ u = -0.60, v = 0.34, major = true },
			{ u = -0.06, v = 0.72, major = true },
			{ u = 0.56, v = 0.52, major = false },
			{ u = 0.94, v = 0.02, major = false },
			{ u = 0.08, v = -0.10, major = true },
		},
		edges = {
			{ 1, 2 },
			{ 2, 3 },
			{ 3, 4 },
			{ 4, 5 },
			{ 2, 6 },
			{ 6, 4 },
		},
	},
	-- Boreal Crystal & Mist Wave (6 stars)
	MistsAndShards = {
		points = {
			{ u = 0.00, v = 0.88, major = true },
			{ u = -0.54, v = 0.20, major = false },
			{ u = 0.54, v = 0.20, major = false },
			{ u = 0.00, v = -0.58, major = true },
			{ u = -0.98, v = -0.32, major = false },
			{ u = 0.98, v = -0.22, major = false },
		},
		edges = {
			{ 1, 2 },
			{ 1, 3 },
			{ 2, 4 },
			{ 3, 4 },
			{ 2, 3 },
			{ 5, 2 },
			{ 3, 6 },
		},
	},
	-- Solar Eclipse Corona & Twin Flare (7 stars)
	SolarEclipse = {
		points = {
			{ u = 0.00, v = 0.86, major = true },
			{ u = -0.62, v = 0.42, major = false },
			{ u = 0.62, v = 0.42, major = false },
			{ u = -0.54, v = -0.34, major = false },
			{ u = 0.54, v = -0.34, major = false },
			{ u = 0.00, v = -0.78, major = true },
			{ u = 0.00, v = 0.06, major = true },
		},
		edges = {
			{ 1, 2 },
			{ 2, 4 },
			{ 4, 6 },
			{ 6, 5 },
			{ 5, 3 },
			{ 3, 1 },
			{ 1, 7 },
			{ 7, 6 },
		},
	},
	-- Crowned Star-Heart of Astreia (7 stars)
	CrownOfAstreia = {
		points = {
			{ u = 0.00, v = 0.88, major = true },
			{ u = -0.52, v = 0.54, major = true },
			{ u = 0.52, v = 0.54, major = true },
			{ u = -0.92, v = 0.06, major = false },
			{ u = 0.92, v = 0.06, major = false },
			{ u = 0.00, v = -0.78, major = true },
			{ u = 0.00, v = 0.14, major = false },
		},
		edges = {
			{ 1, 2 },
			{ 1, 3 },
			{ 2, 4 },
			{ 3, 5 },
			{ 4, 6 },
			{ 5, 6 },
			{ 2, 7 },
			{ 3, 7 },
			{ 7, 6 },
		},
	},
	-- Secret Astral Compass (6 stars - ready for Phase 3 SecretStars)
	SecretStars = {
		points = {
			{ u = 0.00, v = 0.92, major = true },
			{ u = 0.88, v = 0.02, major = true },
			{ u = 0.00, v = -0.88, major = true },
			{ u = -0.88, v = 0.02, major = true },
			{ u = 0.36, v = 0.38, major = false },
			{ u = -0.36, v = -0.34, major = false },
		},
		edges = {
			{ 1, 2 },
			{ 2, 3 },
			{ 3, 4 },
			{ 4, 1 },
			{ 1, 5 },
			{ 5, 2 },
			{ 3, 6 },
			{ 6, 4 },
			{ 5, 6 },
		},
	},
}

local DEFAULT_PATTERN: ConstellationPattern = {
	points = {
		{ u = 0.00, v = 0.82, major = true },
		{ u = -0.68, v = 0.22, major = false },
		{ u = 0.68, v = 0.22, major = false },
		{ u = -0.44, v = -0.62, major = false },
		{ u = 0.44, v = -0.62, major = true },
	},
	edges = {
		{ 1, 2 },
		{ 1, 3 },
		{ 2, 4 },
		{ 3, 5 },
		{ 4, 5 },
		{ 2, 3 },
	},
}

-- ============================================================================
-- Pure Math & Config Helpers
-- ============================================================================

local function getSkyCenter(): Vector3
	local islandsById = (Config :: any).IslandsById
	if type(islandsById) == "table" and islandsById.SanctuaryIsle and typeof(islandsById.SanctuaryIsle.Center) == "Vector3" then
		return islandsById.SanctuaryIsle.Center
	end
	return FALLBACK_SKY_CENTER
end

local function readConstellationsConfig(): { ConstellationEntry }
	local raw = (Config :: any).Constellations
	if type(raw) ~= "table" then
		return {}
	end
	local list: { ConstellationEntry } = {}
	for _, item in ipairs(raw) do
		if type(item) == "table" and type(item.Id) == "string" then
			local starIds: { string } = {}
			if type(item.StarIds) == "table" then
				for _, sid in ipairs(item.StarIds) do
					if type(sid) == "string" then
						table.insert(starIds, sid)
					end
				end
			end
			local colorValue: Color3 = if typeof(item.Color) == "Color3" then item.Color else GOLD_COLOR
			table.insert(list, {
				Id = item.Id,
				DisplayName = if type(item.DisplayName) == "string" then item.DisplayName else item.Id,
				Description = if type(item.Description) == "string" then item.Description else nil,
				BonusLabel = if type(item.BonusLabel) == "string" then item.BonusLabel else "",
				StarIds = starIds,
				AzimuthDeg = if type(item.AzimuthDeg) == "number" then item.AzimuthDeg else 0,
				ElevationDeg = if type(item.ElevationDeg) == "number" then item.ElevationDeg else 42,
				Color = colorValue,
			})
		end
	end
	return list
end

-- Azimuth 0 deg = North (-Z), + = East (+X), - = West (-X); Elevation = height above horizon.
local function directionFromAzEl(azimuthDeg: number, elevationDeg: number): Vector3
	local az = math.rad(azimuthDeg)
	local el = math.rad(elevationDeg)
	local cosEl = math.cos(el)
	return Vector3.new(
		math.sin(az) * cosEl,
		math.sin(el),
		-math.cos(az) * cosEl
	)
end

local function azElFromDirection(dir: Vector3): (number, number)
	if dir.Magnitude < 1e-4 then
		return DEFAULT_LOOK_AZIMUTH, DEFAULT_LOOK_ELEVATION
	end
	local u = dir.Unit
	local yawDeg = math.deg(math.atan2(u.X, -u.Z))
	local horiz = math.sqrt(u.X * u.X + u.Z * u.Z)
	local pitchDeg = math.deg(math.atan2(u.Y, horiz))
	return yawDeg, pitchDeg
end

local function isStarUnlocked(profile: Types.PlayerProfile?, starId: string): boolean
	if not profile then
		return false
	end
	local unlockedMap = (profile :: any).UnlockedAuras
	if type(unlockedMap) ~= "table" then
		return false
	end
	local raw = unlockedMap[starId]
	if type(raw) == "boolean" then
		return raw == true
	elseif type(raw) == "number" then
		return raw > 0
	end
	return false
end

local function evaluateConstellationProgress(
	profile: Types.PlayerProfile?,
	entry: ConstellationEntry
): (number, number, boolean)
	local total = #entry.StarIds
	local found = 0
	for _, starId in ipairs(entry.StarIds) do
		if isStarUnlocked(profile, starId) then
			found += 1
		end
	end
	local completed = total > 0 and found >= total
	return found, total, completed
end

local function resolveAnchorPosition(instance: Instance?): Vector3?
	if not instance then
		return nil
	end
	if instance:IsA("BasePart") then
		return instance.Position
	elseif instance:IsA("Attachment") then
		return instance.WorldPosition
	end
	return nil
end

local function resolveTelescopeOrigin(prompt: Instance?): Vector3
	if prompt then
		local parent = prompt.Parent
		if parent then
			local direct = resolveAnchorPosition(parent:FindFirstChild("CameraAnchor"))
			if direct then
				return direct
			end
			local grandParent = parent.Parent
			if grandParent then
				local fromModel = resolveAnchorPosition(grandParent:FindFirstChild("CameraAnchor"))
				if fromModel then
					return fromModel
				end
			end
		end
	end

	-- Fallback lookup via SanctuaryIsle.Observatory.Telescope.CameraAnchor
	local islandsFolder = Workspace:FindFirstChild("FloatingIslands")
	local sanctuary = if islandsFolder then islandsFolder:FindFirstChild("SanctuaryIsle") else Workspace:FindFirstChild("SanctuaryIsle")
	if sanctuary then
		local observatory = sanctuary:FindFirstChild("Observatory")
		local telescope = if observatory then observatory:FindFirstChild("Telescope") else nil
		if telescope then
			local anchorPos = resolveAnchorPosition(telescope:FindFirstChild("CameraAnchor"))
			if anchorPos then
				return anchorPos
			end
		end
	end

	return FALLBACK_CAMERA_ORIGIN
end

-- ============================================================================
-- Runtime State
-- ============================================================================

ClientState.Start()

local skyCenter = getSkyCenter()
local constellationsConfig = readConstellationsConfig()
local visuals: { ConstellationVisual } = {}
local visualsById: { [string]: ConstellationVisual } = {}
local chipWidgets: { ChipWidget } = {}
local chipWidgetsById: { [string]: ChipWidget } = {}

local minYawDeg = BASE_MIN_YAW
local maxYawDeg = BASE_MAX_YAW
local minPitchDeg = BASE_MIN_PITCH
local maxPitchDeg = BASE_MAX_PITCH

local observatoryState: ObservatoryState = "Idle"
local isDestroyed = false
local transitionToken = 0

local savedCameraType: Enum.CameraType = Enum.CameraType.Custom
local savedCameraCFrame: CFrame = CFrame.new()
local savedFov: number = 70
local savedWorldLabelsHidden: any = nil
local savedPromptsEnabled: boolean = true
local controlsDisabled = false
local sinkBound = false

local currentOrigin: Vector3 = FALLBACK_CAMERA_ORIGIN
local yawDeg: number = DEFAULT_LOOK_AZIMUTH
local pitchDeg: number = DEFAULT_LOOK_ELEVATION
local targetYawDeg: number = DEFAULT_LOOK_AZIMUTH
local targetPitchDeg: number = DEFAULT_LOOK_ELEVATION
local selectedConstellationId: string? = nil

local isDragging = false
local activeTouchInput: InputObject? = nil
local lastDragPos = Vector2.zero

local activeCameraTween: Tween? = nil
local sessionConns: { RBXScriptConnection } = {}
local persistentConns: { RBXScriptConnection } = {}
local promptConns: { [Instance]: RBXScriptConnection } = {}

local function isObservatoryVisualMode(): boolean
	return observatoryState == "Entering" or observatoryState == "Active"
end

-- ============================================================================
-- 1. Build 3D Constellations on the Celestial Sphere
-- ============================================================================

local existingSky = Workspace:FindFirstChild(SKY_FOLDER_NAME)
if existingSky then
	existingSky:Destroy()
end

local skyFolder: Folder = create("Folder", {
	Name = SKY_FOLDER_NAME,
	Parent = Workspace,
})

local function makeAnchorPart(name: string, pos: Vector3, parent: Instance): Part
	return create("Part", {
		Name = name,
		Anchored = true,
		CanCollide = false,
		CanQuery = false,
		CanTouch = false,
		CastShadow = false,
		Transparency = 1,
		Size = Vector3.new(1, 1, 1),
		CFrame = CFrame.new(pos),
		Parent = parent,
	})
end

local function buildConstellation3D(entry: ConstellationEntry): ConstellationVisual
	local model: Folder = create("Folder", {
		Name = entry.Id,
		Parent = skyFolder,
	})

	local dir = directionFromAzEl(entry.AzimuthDeg, entry.ElevationDeg)
	local rightRaw = dir:Cross(Vector3.yAxis)
	local right = if rightRaw.Magnitude < 1e-4 then Vector3.xAxis else rightRaw.Unit
	local up = right:Cross(dir).Unit
	local centerWorld = skyCenter + dir * SKY_RADIUS

	-- Expand soft camera limits if any data-driven constellation sits outside defaults
	if entry.AzimuthDeg - 12 < minYawDeg then
		minYawDeg = math.max(-175, entry.AzimuthDeg - 12)
	end
	if entry.AzimuthDeg + 12 > maxYawDeg then
		maxYawDeg = math.min(175, entry.AzimuthDeg + 12)
	end
	if entry.ElevationDeg - 10 < minPitchDeg then
		minPitchDeg = math.max(10, entry.ElevationDeg - 10)
	end
	if entry.ElevationDeg + 10 > maxPitchDeg then
		maxPitchDeg = math.min(82, entry.ElevationDeg + 10)
	end

	local pattern = PATTERNS_BY_ID[entry.Id] or DEFAULT_PATTERN
	local stars: { StarVisualNode } = {}
	local minV = 0

	for idx, pt in ipairs(pattern.points) do
		if pt.v < minV then
			minV = pt.v
		end
		local offset = right * (pt.u * PATTERN_SCALE_STUDS) + up * (pt.v * PATTERN_SCALE_STUDS)
		local pointDir = (dir * SKY_RADIUS + offset).Unit
		local worldPos = skyCenter + pointDir * SKY_RADIUS

		local part = makeAnchorPart("Star_" .. tostring(idx), worldPos, model)
		local attachment: Attachment = create("Attachment", {
			Name = "StarAttachment",
			Parent = part,
		})

		local baseStudSize = if pt.major then 17.5 else 12.5
		local billboard: BillboardGui = create("BillboardGui", {
			Name = "StarGlow",
			Adornee = part,
			AlwaysOnTop = false,
			LightInfluence = 0,
			MaxDistance = 2000,
			Size = UDim2.fromScale(baseStudSize, baseStudSize),
			Enabled = false,
			Parent = part,
		})

		local image: ImageLabel = create("ImageLabel", {
			Name = "StarSprite",
			BackgroundTransparency = 1,
			Size = UDim2.fromScale(1, 1),
			Image = STAR_IMAGE_ID,
			ImageColor3 = GOLD_LIGHT:Lerp(entry.Color, 0.35),
			ImageTransparency = 0.2,
			ScaleType = Enum.ScaleType.Fit,
			Parent = billboard,
		})

		table.insert(stars, {
			part = part,
			attachment = attachment,
			billboard = billboard,
			image = image,
			baseStudSize = baseStudSize,
			phase = idx * 1.17 + entry.AzimuthDeg * 0.05,
			speed = 1.1 + (idx % 3) * 0.35,
		})
	end

	local beams: { Beam } = {}
	for edgeIdx, edge in ipairs(pattern.edges) do
		local starA = stars[edge[1]]
		local starB = stars[edge[2]]
		if starA and starB then
			local beam: Beam = create("Beam", {
				Name = "Edge_" .. tostring(edgeIdx),
				Attachment0 = starA.attachment,
				Attachment1 = starB.attachment,
				Color = ColorSequence.new(GOLD_COLOR, entry.Color),
				Transparency = NumberSequence.new(0.52),
				Width0 = 0.75,
				Width1 = 0.75,
				LightEmission = 1,
				LightInfluence = 0,
				FaceCamera = true,
				Texture = BEAM_TEXTURE_ID,
				TextureMode = Enum.TextureMode.Stretch,
				TextureSpeed = 0,
				Enabled = false,
				Parent = model,
			})
			table.insert(beams, beam)
		end
	end

	-- Celestial label centered below the constellation pattern
	local labelOffset = up * ((minV - 0.42) * PATTERN_SCALE_STUDS)
	local labelDir = (dir * SKY_RADIUS + labelOffset).Unit
	local labelPos = skyCenter + labelDir * SKY_RADIUS
	local labelPart = makeAnchorPart("LabelAnchor", labelPos, model)

	local labelGui: BillboardGui = create("BillboardGui", {
		Name = "ConstellationLabel",
		Adornee = labelPart,
		AlwaysOnTop = false,
		LightInfluence = 0,
		MaxDistance = 2000,
		Size = UDim2.fromOffset(250, 56),
		Enabled = false,
		Parent = labelPart,
	})

	local labelContainer: Frame = create("Frame", {
		Name = "Container",
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
		Parent = labelGui,
	})

	local labelTitle: TextLabel = create("TextLabel", {
		Name = "Title",
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(0, 0),
		Size = UDim2.new(1, 0, 0, 28),
		FontFace = DSF.Title,
		Text = entry.DisplayName,
		TextColor3 = GOLD_COLOR,
		TextSize = 20,
		TextStrokeColor3 = NIGHT_BG,
		TextStrokeTransparency = 0.30,
		TextXAlignment = Enum.TextXAlignment.Center,
		TextYAlignment = Enum.TextYAlignment.Bottom,
		Parent = labelContainer,
	})

	local labelSub: TextLabel = create("TextLabel", {
		Name = "Sub",
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(0, 28),
		Size = UDim2.new(1, 0, 0, 22),
		FontFace = DSF.Body,
		Text = entry.BonusLabel,
		TextColor3 = GOLD_LIGHT,
		TextSize = 14,
		TextStrokeColor3 = NIGHT_BG,
		TextStrokeTransparency = 0.35,
		TextXAlignment = Enum.TextXAlignment.Center,
		TextYAlignment = Enum.TextYAlignment.Top,
		Parent = labelContainer,
	})

	return {
		config = entry,
		model = model,
		centerWorld = centerWorld,
		stars = stars,
		beams = beams,
		labelPart = labelPart,
		labelGui = labelGui,
		labelTitle = labelTitle,
		labelSub = labelSub,
		foundCount = 0,
		totalCount = #entry.StarIds,
		completed = false,
	}
end

for _, entry in ipairs(constellationsConfig) do
	local visual = buildConstellation3D(entry)
	table.insert(visuals, visual)
	visualsById[entry.Id] = visual
end

-- ============================================================================
-- 2. Observatory Minimalist Overlay UI (Strict ASTREIA DA)
-- ============================================================================

local observatoryGui: ScreenGui = create("ScreenGui", {
	Name = "AstreiaObservatory",
	ResetOnSpawn = false,
	IgnoreGuiInset = true,
	DisplayOrder = 38,
	Enabled = false,
	ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
	Parent = playerGui,
})

-- Subtle top and bottom twilight edge scrims (never obscure the central sky)
create("Frame", {
	Name = "TopVignette",
	BackgroundColor3 = NIGHT_BG,
	BackgroundTransparency = 0.45,
	BorderSizePixel = 0,
	Position = UDim2.fromScale(0, 0),
	Size = UDim2.fromScale(1, 0.18),
	ZIndex = 1,
	Parent = observatoryGui,
}, {
	create("UIGradient", {
		Rotation = 90,
		Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0.25),
			NumberSequenceKeypoint.new(0.65, 0.78),
			NumberSequenceKeypoint.new(1, 1),
		}),
	}),
})

create("Frame", {
	Name = "BottomVignette",
	BackgroundColor3 = NIGHT_BG,
	BackgroundTransparency = 0.45,
	BorderSizePixel = 0,
	AnchorPoint = Vector2.new(0, 1),
	Position = UDim2.fromScale(0, 1),
	Size = UDim2.fromScale(1, 0.24),
	ZIndex = 1,
	Parent = observatoryGui,
}, {
	create("UIGradient", {
		Rotation = 90,
		Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 1),
			NumberSequenceKeypoint.new(0.35, 0.76),
			NumberSequenceKeypoint.new(1, 0.22),
		}),
	}),
})

local canvas: Frame = create("Frame", {
	Name = "Canvas",
	BackgroundTransparency = 1,
	ZIndex = 2,
	Parent = observatoryGui,
})
local canvasScale = UIUtil.attachAutoScale(canvas)

-- Delicate golden telescope corner brackets (optical framing without obstructing the sky)
local function addCornerReticle(ax: number, ay: number, px: number, py: number)
	local holder: Frame = create("Frame", {
		Name = "Reticle",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(ax, ay),
		Position = UDim2.new(ax, px, ay, py),
		Size = UDim2.fromOffset(26, 26),
		ZIndex = 3,
		Parent = canvas,
	})
	create("Frame", {
		BackgroundColor3 = GOLD_COLOR,
		BackgroundTransparency = 0.48,
		BorderSizePixel = 0,
		AnchorPoint = Vector2.new(ax, ay),
		Position = UDim2.fromScale(ax, ay),
		Size = UDim2.fromOffset(24, 1.5),
		ZIndex = 3,
		Parent = holder,
	})
	create("Frame", {
		BackgroundColor3 = GOLD_COLOR,
		BackgroundTransparency = 0.48,
		BorderSizePixel = 0,
		AnchorPoint = Vector2.new(ax, ay),
		Position = UDim2.fromScale(ax, ay),
		Size = UDim2.fromOffset(1.5, 24),
		ZIndex = 3,
		Parent = holder,
	})
end

addCornerReticle(0, 0, 18, 68)
addCornerReticle(1, 0, -18, 68)
addCornerReticle(0, 1, 18, -18)
addCornerReticle(1, 1, -18, -18)

-- Top-center Header: VOUTE D'ASTREIA + X / Y Constellations allumees
local headerFrame: Frame = create("Frame", {
	Name = "Header",
	BackgroundTransparency = 1,
	AnchorPoint = Vector2.new(0.5, 0),
	Position = UDim2.new(0.5, 0, 0, 62),
	Size = UDim2.fromOffset(480, 92),
	ZIndex = 5,
	Parent = canvas,
})

local titleLabel: TextLabel = create("TextLabel", {
	Name = "Title",
	BackgroundTransparency = 1,
	AnchorPoint = Vector2.new(0.5, 0),
	Position = UDim2.new(0.5, 0, 0, 0),
	Size = UDim2.new(1, 0, 0, 34),
	FontFace = DSF.Title,
	Text = "VO\u{00DB}TE D'ASTREIA",
	TextColor3 = GOLD_COLOR,
	TextSize = 28,
	TextTruncate = Enum.TextTruncate.AtEnd,
	TextStrokeColor3 = NIGHT_BG,
	TextStrokeTransparency = 0.45,
	TextXAlignment = Enum.TextXAlignment.Center,
	ZIndex = 6,
	Parent = headerFrame,
})

-- Thin gold horizontal rule with UI star emblem under title
Ornate.line(headerFrame, {
	AnchorPoint = Vector2.new(1, 0.5),
	Position = UDim2.new(0.5, -10, 0, 40),
	Size = UDim2.fromOffset(110, 1),
	BackgroundTransparency = 0.25,
	ZIndex = 6,
}, true, false)

Ornate.line(headerFrame, {
	AnchorPoint = Vector2.new(0, 0.5),
	Position = UDim2.new(0.5, 10, 0, 40),
	Size = UDim2.fromOffset(110, 1),
	BackgroundTransparency = 0.25,
	ZIndex = 6,
}, false, true)

local headerStar = Ornate.star(headerFrame, 12, GOLD_LIGHT, 0, 6)
headerStar.Position = UDim2.new(0.5, 0, 0, 40)

local subtitleLabel: TextLabel = create("TextLabel", {
	Name = "Subtitle",
	BackgroundTransparency = 1,
	AnchorPoint = Vector2.new(0.5, 0),
	Position = UDim2.new(0.5, 0, 0, 48),
	Size = UDim2.new(1, 0, 0, 22),
	FontFace = DSF.Body,
	Text = "0 / 0 Constellations allum\u{00E9}es",
	TextColor3 = SOFT_TEXT,
	TextSize = 15,
	TextTruncate = Enum.TextTruncate.AtEnd,
	TextStrokeColor3 = NIGHT_BG,
	TextStrokeTransparency = 0.50,
	TextXAlignment = Enum.TextXAlignment.Center,
	ZIndex = 6,
	Parent = headerFrame,
})

local hintLabel: TextLabel = create("TextLabel", {
	Name = "Hint",
	BackgroundTransparency = 1,
	AnchorPoint = Vector2.new(0.5, 0),
	Position = UDim2.new(0.5, 0, 0, 70),
	Size = UDim2.new(1, 0, 0, 18),
	FontFace = DSF.Body,
	Text = if isTouchOnly
		then "Glisse pour explorer le ciel  \u{2022}  Touche une constellation"
		else "Maintiens clic et glisse pour explorer  \u{2022}  \u{00C9}chap pour quitter",
	TextColor3 = MUTED_TEXT,
	TextSize = 12,
	TextTruncate = Enum.TextTruncate.AtEnd,
	TextStrokeColor3 = NIGHT_BG,
	TextStrokeTransparency = 0.55,
	TextXAlignment = Enum.TextXAlignment.Center,
	ZIndex = 6,
	Parent = headerFrame,
})

-- Top-right Quit button (Or Champagne primary button, safe margin under TopBar)
local quitButton = Widgets.button({
	text = "Quitter",
	variant = "primary",
	size = Vector2.new(124, 42),
	anchor = Vector2.new(1, 0),
	position = UDim2.new(1, -24, 0, 66),
	textSize = 16,
	z = 10,
	parent = canvas,
})
quitButton.Name = "QuitButton"

-- Bottom-center Observatory Dock (Double Gold Frame, Constellation Chips + Passive Bonuses)
local bottomDock = Ornate.frame({
	Name = "ConstellationsDock",
	AnchorPoint = Vector2.new(0.5, 1),
	Position = UDim2.new(0.5, 0, 1, -18),
	Size = UDim2.fromOffset(920, 114),
	BackgroundTransparency = 0.14,
	ZIndex = 6,
	Parent = canvas,
}, { corners = false })

local dockSizeConstraint: UISizeConstraint = create("UISizeConstraint", {
	MaxSize = Vector2.new(980, 140),
	MinSize = Vector2.new(320, 96),
	Parent = bottomDock,
})
local _ = dockSizeConstraint

local chipsScroller: ScrollingFrame = create("ScrollingFrame", {
	Name = "ChipsScroller",
	BackgroundTransparency = 1,
	BorderSizePixel = 0,
	Position = UDim2.new(0, 14, 0, 10),
	Size = UDim2.new(1, -28, 0, 62),
	CanvasSize = UDim2.fromOffset(0, 0),
	AutomaticCanvasSize = Enum.AutomaticSize.X,
	ScrollingDirection = Enum.ScrollingDirection.X,
	ScrollBarThickness = 0,
	ScrollBarImageColor3 = GOLD_COLOR,
	ScrollBarImageTransparency = 0.45,
	ElasticBehavior = Enum.ElasticBehavior.WhenScrollable,
	ClipsDescendants = true,
	ZIndex = 8,
	Parent = bottomDock,
})

local chipsLayout: UIListLayout = create("UIListLayout", {
	FillDirection = Enum.FillDirection.Horizontal,
	HorizontalAlignment = Enum.HorizontalAlignment.Center,
	VerticalAlignment = Enum.VerticalAlignment.Center,
	Padding = UDim.new(0, 10),
	SortOrder = Enum.SortOrder.LayoutOrder,
	Parent = chipsScroller,
})

create("UIPadding", {
	PaddingLeft = UDim.new(0, 4),
	PaddingRight = UDim.new(0, 4),
	PaddingTop = UDim.new(0, 3),
	PaddingBottom = UDim.new(0, 3),
	Parent = chipsScroller,
})

Ornate.line(bottomDock, {
	Name = "BonusDivider",
	AnchorPoint = Vector2.new(0.5, 1),
	Position = UDim2.new(0.5, 0, 1, -34),
	Size = UDim2.new(0.92, 0, 0, 1),
	BackgroundTransparency = 0.45,
	ZIndex = 8,
}, true, true)

local bonusRowLabel: TextLabel = create("TextLabel", {
	Name = "PassiveBonuses",
	BackgroundTransparency = 1,
	AnchorPoint = Vector2.new(0.5, 1),
	Position = UDim2.new(0.5, 0, 1, -7),
	Size = UDim2.new(1, -32, 0, 22),
	FontFace = DSF.Body,
	Text = "Bonus passifs : Compl\u{00E8}te une constellation du Codex pour illuminer le ciel",
	TextColor3 = MUTED_TEXT,
	TextSize = 13,
	TextTruncate = Enum.TextTruncate.AtEnd,
	TextXAlignment = Enum.TextXAlignment.Center,
	ZIndex = 8,
	Parent = bottomDock,
})

-- Forward declaration for chip click focus
local focusConstellation: (constellationId: string) -> ()

local function buildConstellationChip(entry: ConstellationEntry, order: number): ChipWidget
	local button: TextButton = create("TextButton", {
		Name = "Chip_" .. entry.Id,
		AutoButtonColor = false,
		BackgroundColor3 = NIGHT_CARD,
		BackgroundTransparency = 0.12,
		Size = UDim2.fromOffset(186, 54),
		Text = "",
		LayoutOrder = order,
		ZIndex = 9,
		Parent = chipsScroller,
	}, {
		create("UICorner", { CornerRadius = DS.CardCorner }),
	})

	local stroke: UIStroke = create("UIStroke", {
		Name = "ChipStroke",
		Color = D.CardStroke,
		Thickness = 1.2,
		Transparency = 0.40,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		Parent = button,
	})

	local starIcon = Ornate.star(button, 16, MUTED_TEXT, 0, 10)
	starIcon.Position = UDim2.new(0, 18, 0.5, 0)

	local nameLabel: TextLabel = create("TextLabel", {
		Name = "DisplayName",
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(34, 7),
		Size = UDim2.new(1, -42, 0, 20),
		FontFace = DSF.BodyBold,
		Text = entry.DisplayName,
		TextColor3 = SOFT_TEXT,
		TextSize = 13,
		TextTruncate = Enum.TextTruncate.AtEnd,
		TextXAlignment = Enum.TextXAlignment.Left,
		ZIndex = 10,
		Parent = button,
	})

	local subLabel: TextLabel = create("TextLabel", {
		Name = "Status",
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(34, 28),
		Size = UDim2.new(1, -42, 0, 18),
		FontFace = DSF.Body,
		Text = "0/0 \u{00E9}toiles",
		TextColor3 = MUTED_TEXT,
		TextSize = 12,
		TextTruncate = Enum.TextTruncate.AtEnd,
		TextXAlignment = Enum.TextXAlignment.Left,
		ZIndex = 10,
		Parent = button,
	})

	Ornate.hover(button)

	button.Activated:Connect(function()
		if observatoryState ~= "Active" and observatoryState ~= "Entering" then
			return
		end
		Audio.PlayUI("Click", 1.05)
		focusConstellation(entry.Id)
	end)

	return {
		id = entry.Id,
		button = button,
		stroke = stroke,
		starIcon = starIcon,
		nameLabel = nameLabel,
		subLabel = subLabel,
	}
end

for idx, entry in ipairs(constellationsConfig) do
	local chip = buildConstellationChip(entry, idx)
	table.insert(chipWidgets, chip)
	chipWidgetsById[entry.Id] = chip
end

-- ============================================================================
-- 3. Responsive Layout (PC & Mobile/Tablet < 900px)
-- ============================================================================

local function updateResponsiveLayout()
	local camera = Workspace.CurrentCamera
	if not camera then
		return
	end
	local viewport = camera.ViewportSize
	if viewport.X <= 0 or viewport.Y <= 0 then
		return
	end

	local scale = math.max(0.25, canvasScale.Scale)
	local topInsetVec = GuiService:GetGuiInset()
	local rawTopInset = math.max(56, topInsetVec.Y)
	local safeTop = math.clamp(math.ceil(rawTopInset / scale) + 8, 56, 118)
	local compact = viewport.X < COMPACT_BREAKPOINT
	local virtualViewportWidth = viewport.X / scale

	local quitWidth = if compact then 104 else 124
	local quitRightMargin = if compact then 14 else 24
	local safeHeaderMaxWidth = math.max(220, math.floor(virtualViewportWidth - (quitWidth + quitRightMargin + 16) * 2))
	local headerWidth = math.min(480, safeHeaderMaxWidth)

	headerFrame.Position = UDim2.new(0.5, 0, 0, safeTop - 4)
	headerFrame.Size = UDim2.fromOffset(headerWidth, 92)
	titleLabel.TextSize = if compact then 21 else 28
	subtitleLabel.TextSize = if compact then 13 else 15

	quitButton.Position = UDim2.new(1, -quitRightMargin, 0, safeTop)
	quitButton.Size = if compact then UDim2.fromOffset(quitWidth, 40) else UDim2.fromOffset(quitWidth, 42)
	quitButton.TextSize = if compact then 15 else 16

	local chipWidth = if compact then 154 else 172
	local chipHeight = if compact then 50 else 54
	for _, chip in ipairs(chipWidgets) do
		chip.button.Size = UDim2.fromOffset(chipWidth, chipHeight)
	end

	local count = math.max(1, #chipWidgets)
	local contentRowWidth = count * chipWidth + math.max(0, count - 1) * 10 + 8
	local idealDockWidth = contentRowWidth + 32
	local maxDockWidth = math.min(980, math.floor(virtualViewportWidth - 28))
	local dockWidth = math.clamp(idealDockWidth, math.min(340, maxDockWidth), math.max(320, maxDockWidth))
	local dockHeight = if compact then 108 else 114

	bottomDock.Size = UDim2.fromOffset(dockWidth, dockHeight)
	bottomDock.Position = UDim2.new(0.5, 0, 1, if compact then -12 else -18)
	chipsScroller.Size = UDim2.new(1, -24, 0, chipHeight + 8)
	chipsScroller.Position = UDim2.new(0, 12, 0, 9)

	-- Center chips when all 5 fit; align left with a subtle gold scrollbar on compact screens
	local innerScrollerWidth = dockWidth - 24
	if contentRowWidth > innerScrollerWidth then
		chipsLayout.HorizontalAlignment = Enum.HorizontalAlignment.Left
		chipsScroller.ScrollBarThickness = 3
	else
		chipsLayout.HorizontalAlignment = Enum.HorizontalAlignment.Center
		chipsScroller.ScrollBarThickness = 0
	end
end

-- ============================================================================
-- 4. Visual Synchronization (3D Sky + Overlay Chips + Passive Bonuses)
-- ============================================================================

local function recolorStarIcon(starHolder: Frame, color: Color3)
	for _, child in ipairs(starHolder:GetChildren()) do
		if child:IsA("Frame") and child.Rotation ~= 45 then
			child.BackgroundColor3 = color
		end
	end
end

local function updatePassiveBonusSummary()
	local parts: { string } = {}

	-- 1. Prefer authoritative replicated LocalPlayer attributes from ConstellationService
	for _, spec in ipairs(PASSIVE_BONUS_ATTRIBUTES) do
		local raw = localPlayer:GetAttribute(spec.attr)
		if type(raw) == "number" then
			if spec.kind == "mult" and raw > 1.0001 then
				local pct = math.floor((raw - 1) * 100 + 0.5)
				if pct > 0 then
					table.insert(parts, string.format("+%d %% %s", pct, spec.label))
				end
			elseif spec.kind == "add" and raw > 0.0001 then
				local pct = math.floor(raw * 100 + 0.5)
				if pct > 0 then
					table.insert(parts, string.format("+%d %% %s", pct, spec.label))
				end
			end
		end
	end

	-- 2. Fallback: aggregate BonusLabels of completed constellations from profile
	if #parts == 0 then
		for _, visual in ipairs(visuals) do
			if visual.completed and visual.config.BonusLabel ~= "" then
				table.insert(parts, visual.config.BonusLabel)
			end
		end
	end

	if #parts > 0 then
		bonusRowLabel.Text = "Bonus actifs : " .. table.concat(parts, "  \u{2022}  ")
		bonusRowLabel.TextColor3 = GOLD_LIGHT
	else
		bonusRowLabel.Text = "Bonus passifs : Compl\u{00E8}te une constellation du Codex pour illuminer le ciel"
		bonusRowLabel.TextColor3 = MUTED_TEXT
	end
end

local function updateChipsSelectionAndState()
	local litCount = 0
	for _, visual in ipairs(visuals) do
		if visual.completed then
			litCount += 1
		end
		local chip = chipWidgetsById[visual.config.Id]
		if chip then
			local isSelected = selectedConstellationId == visual.config.Id
			chip.nameLabel.Text = visual.config.DisplayName
			if visual.completed then
				chip.subLabel.Text = if visual.config.BonusLabel ~= "" then visual.config.BonusLabel else "Allum\u{00E9}e"
				chip.subLabel.TextColor3 = GOLD_COLOR
				chip.nameLabel.TextColor3 = IVORY_TEXT
				chip.button.BackgroundColor3 = if isSelected then Color3.fromHex("#1B2A4E") else NIGHT_CARD
				chip.button.BackgroundTransparency = if isSelected then 0.04 else 0.12
				chip.stroke.Color = if isSelected then GOLD_LIGHT else GOLD_COLOR
				chip.stroke.Thickness = if isSelected then 2.2 else 1.5
				chip.stroke.Transparency = if isSelected then 0.05 else 0.18
				recolorStarIcon(chip.starIcon, visual.config.Color)
			else
				chip.subLabel.Text = string.format("%d/%d \u{00E9}toiles", visual.foundCount, visual.totalCount)
				chip.subLabel.TextColor3 = MUTED_TEXT
				chip.nameLabel.TextColor3 = SOFT_TEXT
				chip.button.BackgroundColor3 = if isSelected then Color3.fromHex("#162340") else NIGHT_BG
				chip.button.BackgroundTransparency = if isSelected then 0.10 else 0.24
				chip.stroke.Color = if isSelected then GOLD_COLOR else D.CardStroke
				chip.stroke.Thickness = if isSelected then 1.8 else 1.2
				chip.stroke.Transparency = if isSelected then 0.25 else 0.45
				recolorStarIcon(chip.starIcon, MUTED_TEXT)
			end
		end
	end

	subtitleLabel.Text = string.format("%d / %d Constellations allum\u{00E9}es", litCount, #visuals)
	updatePassiveBonusSummary()
end

local function applySingleConstellationVisual(visual: ConstellationVisual, inObservatory: boolean)
	local cfg = visual.config
	local completed = visual.completed
	local reduced = Settings.reducedMotion()

	if not inObservatory then
		-- Ambient night sky: completed constellations glow subtly, labels hidden, incomplete invisible
		visual.labelGui.Enabled = false
		if completed then
			local starTint = GOLD_LIGHT:Lerp(cfg.Color, 0.32)
			for _, s in ipairs(visual.stars) do
				s.billboard.Enabled = true
				s.billboard.Size = UDim2.fromScale(s.baseStudSize, s.baseStudSize)
				s.image.ImageColor3 = starTint
				s.image.ImageTransparency = 0.24
			end
			local beamColor = ColorSequence.new(GOLD_COLOR, cfg.Color)
			local beamTrans = NumberSequence.new(0.52)
			for _, beam in ipairs(visual.beams) do
				beam.Enabled = true
				beam.Color = beamColor
				beam.Transparency = beamTrans
				beam.TextureMode = Enum.TextureMode.Stretch
				beam.TextureSpeed = 0
				beam.Width0 = 0.75
				beam.Width1 = 0.75
			end
		else
			for _, s in ipairs(visual.stars) do
				s.billboard.Enabled = false
			end
			for _, beam in ipairs(visual.beams) do
				beam.Enabled = false
			end
		end
	else
		-- Observatory mode: completed shine brightly + labels visible; incomplete show soft silhouettes
		visual.labelGui.Enabled = true
		if completed then
			local starTint = GOLD_LIGHT:Lerp(cfg.Color, 0.28)
			for _, s in ipairs(visual.stars) do
				s.billboard.Enabled = true
				local boosted = s.baseStudSize * 1.12
				s.billboard.Size = UDim2.fromScale(boosted, boosted)
				s.image.ImageColor3 = starTint
				s.image.ImageTransparency = 0.08
			end
			local beamColor = ColorSequence.new(GOLD_COLOR, cfg.Color)
			local beamTrans = NumberSequence.new(0.14)
			for _, beam in ipairs(visual.beams) do
				beam.Enabled = true
				beam.Color = beamColor
				beam.Transparency = beamTrans
				beam.TextureMode = Enum.TextureMode.Stretch
				beam.TextureSpeed = if reduced then 0 else 0.04
				beam.Width0 = 0.75
				beam.Width1 = 0.75
			end
			visual.labelTitle.Text = cfg.DisplayName
			visual.labelTitle.TextColor3 = GOLD_COLOR
			visual.labelTitle.TextTransparency = 0.02
			visual.labelSub.Text = if cfg.BonusLabel ~= "" then cfg.BonusLabel else "Constellation allum\u{00E9}e"
			visual.labelSub.TextColor3 = GOLD_LIGHT
			visual.labelSub.TextTransparency = 0.06
		else
			for _, s in ipairs(visual.stars) do
				s.billboard.Enabled = true
				local dimmed = s.baseStudSize * 0.86
				s.billboard.Size = UDim2.fromScale(dimmed, dimmed)
				s.image.ImageColor3 = SILHOUETTE_STAR
				s.image.ImageTransparency = 0.65
			end
			local beamColor = ColorSequence.new(SILHOUETTE_BEAM_A, SILHOUETTE_BEAM_B)
			local beamTrans = NumberSequence.new(0.80)
			for _, beam in ipairs(visual.beams) do
				beam.Enabled = true
				beam.Color = beamColor
				beam.Transparency = beamTrans
				beam.TextureMode = Enum.TextureMode.Wrap
				beam.TextureLength = 14
				beam.TextureSpeed = 0
				beam.Width0 = 0.70
				beam.Width1 = 0.70
			end
			visual.labelTitle.Text = cfg.DisplayName
			visual.labelTitle.TextColor3 = SOFT_TEXT
			visual.labelTitle.TextTransparency = 0.36
			visual.labelSub.Text = string.format("%d/%d \u{00E9}toiles", visual.foundCount, visual.totalCount)
			visual.labelSub.TextColor3 = MUTED_TEXT
			visual.labelSub.TextTransparency = 0.25
		end
	end
end

local function refreshAllFromProfile(profile: Types.PlayerProfile?)
	local inObservatory = isObservatoryVisualMode()
	for _, visual in ipairs(visuals) do
		local found, total, completed = evaluateConstellationProgress(profile, visual.config)
		visual.foundCount = found
		visual.totalCount = total
		visual.completed = completed
		applySingleConstellationVisual(visual, inObservatory)
	end
	updateChipsSelectionAndState()
end

local function applyAllConstellationVisuals()
	local inObservatory = isObservatoryVisualMode()
	for _, visual in ipairs(visuals) do
		applySingleConstellationVisual(visual, inObservatory)
	end
	updateChipsSelectionAndState()
end

-- Gentle low-cost twinkle heartbeat for visible completed stars (skipped when reducedMotion is on)
local twinkleAccum = 0
table.insert(
	persistentConns,
	RunService.Heartbeat:Connect(function(dt: number)
		if isDestroyed or Settings.reducedMotion() then
			return
		end
		twinkleAccum += dt
		if twinkleAccum < 0.08 then
			return
		end
		twinkleAccum = 0

		local now = os.clock()
		local inObs = isObservatoryVisualMode()
		local baseTrans = if inObs then 0.08 else 0.24
		local amp = if inObs then 0.07 else 0.09

		for _, visual in ipairs(visuals) do
			if visual.completed then
				for _, s in ipairs(visual.stars) do
					if s.billboard.Enabled then
						local wave = math.sin(now * s.speed + s.phase)
						s.image.ImageTransparency = math.clamp(baseTrans + wave * amp, 0.02, 0.42)
					end
				end
			end
		end
	end)
)

-- ============================================================================
-- 5. Character Movement Sink (Never modifies Humanoid.WalkSpeed)
-- ============================================================================

local function sinkMovementAction(
	_actionName: string,
	_inputState: Enum.UserInputState,
	_inputObject: InputObject
): Enum.ContextActionResult
	return Enum.ContextActionResult.Sink
end

local function setMovementLocked(locked: boolean)
	if locked then
		if not controlsDisabled then
			controlsDisabled = true
			pcall(function()
				local playerScripts = localPlayer:FindFirstChild("PlayerScripts")
				local playerModule = if playerScripts then playerScripts:FindFirstChild("PlayerModule") else nil
				if playerModule and playerModule:IsA("ModuleScript") then
					local controls = (require(playerModule) :: any):GetControls()
					if controls and controls.Disable then
						controls:Disable()
					end
				end
			end)
		end
		if not sinkBound then
			sinkBound = true
			ContextActionService:BindActionAtPriority(
				MOVEMENT_SINK_ACTION,
				sinkMovementAction,
				false,
				Enum.ContextActionPriority.High.Value,
				Enum.PlayerActions.CharacterForward,
				Enum.PlayerActions.CharacterBackward,
				Enum.PlayerActions.CharacterLeft,
				Enum.PlayerActions.CharacterRight,
				Enum.PlayerActions.CharacterJump
			)
		end
	else
		if sinkBound then
			sinkBound = false
			ContextActionService:UnbindAction(MOVEMENT_SINK_ACTION)
		end
		if controlsDisabled then
			controlsDisabled = false
			pcall(function()
				local playerScripts = localPlayer:FindFirstChild("PlayerScripts")
				local playerModule = if playerScripts then playerScripts:FindFirstChild("PlayerModule") else nil
				if playerModule and playerModule:IsA("ModuleScript") then
					local controls = (require(playerModule) :: any):GetControls()
					if controls and controls.Enable then
						controls:Enable()
					end
				end
			end)
		end
	end
end

-- ============================================================================
-- 6. Observatory Camera Control, Free Panning & Safe Exit
-- ============================================================================

local function disconnectSessionConns()
	for _, conn in ipairs(sessionConns) do
		conn:Disconnect()
	end
	table.clear(sessionConns)
end

local function cancelActiveCameraTween()
	if activeCameraTween then
		activeCameraTween:Cancel()
		activeCameraTween = nil
	end
end

local function clampAngles(yaw: number, pitch: number): (number, number)
	return math.clamp(yaw, minYawDeg, maxYawDeg), math.clamp(pitch, minPitchDeg, maxPitchDeg)
end

local function buildLookCFrame(origin: Vector3, yaw: number, pitch: number): CFrame
	local lookDir = directionFromAzEl(yaw, pitch)
	return CFrame.lookAt(origin, origin + lookDir * 100, Vector3.yAxis)
end

focusConstellation = function(constellationId: string)
	local visual = visualsById[constellationId]
	if not visual then
		return
	end
	selectedConstellationId = constellationId
	local yaw, pitch = azElFromDirection(visual.centerWorld - currentOrigin)
	targetYawDeg, targetPitchDeg = clampAngles(yaw, pitch)
	if Settings.reducedMotion() then
		yawDeg = targetYawDeg
		pitchDeg = targetPitchDeg
	end
	updateChipsSelectionAndState()
end

local function finalizeExit()
	disconnectSessionConns()
	cancelActiveCameraTween()
	isDragging = false
	activeTouchInput = nil
	selectedConstellationId = nil

	local camera = Workspace.CurrentCamera
	if camera then
		camera.CameraType = savedCameraType
		camera.FieldOfView = savedFov
	end

	setMovementLocked(false)
	ProximityPromptService.Enabled = savedPromptsEnabled
	playerGui:SetAttribute(WORLD_LABELS_HIDDEN_ATTR, savedWorldLabelsHidden == true)
	localPlayer:SetAttribute(OBSERVATORY_ACTIVE_ATTR, false)
	observatoryGui.Enabled = false

	observatoryState = "Idle"
	applyAllConstellationVisuals()
	UIBus.SetFocus("Observatory", false)
end

local function exitObservatory(immediate: boolean?)
	if observatoryState == "Idle" then
		return
	end
	if observatoryState == "Exiting" and not immediate then
		return
	end

	transitionToken += 1
	local myToken = transitionToken

	disconnectSessionConns()
	cancelActiveCameraTween()
	isDragging = false
	activeTouchInput = nil
	observatoryGui.Enabled = false

	if not immediate then
		Audio.PlayUI("Close")
	end

	local camera = Workspace.CurrentCamera
	local playerTeleportedFar = false
	local character = localPlayer.Character
	local root = if character then character:FindFirstChild("HumanoidRootPart") else nil
	if root and root:IsA("BasePart") then
		if (root.Position - savedCameraCFrame.Position).Magnitude > 48 then
			playerTeleportedFar = true
		end
	end
	local shouldTweenBack = (not immediate) and (not playerTeleportedFar) and (not Settings.reducedMotion()) and camera ~= nil

	if shouldTweenBack and camera then
		observatoryState = "Exiting"
		applyAllConstellationVisuals()
		local tween = TweenService:Create(
			camera,
			TweenInfo.new(EXIT_TWEEN_SECONDS, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut),
			{
				CFrame = savedCameraCFrame,
				FieldOfView = savedFov,
			}
		)
		activeCameraTween = tween
		tween.Completed:Once(function()
			if activeCameraTween == tween then
				activeCameraTween = nil
			end
			if transitionToken == myToken and observatoryState == "Exiting" then
				finalizeExit()
			end
		end)
		tween:Play()
	else
		if camera then
			camera.CFrame = savedCameraCFrame
			camera.FieldOfView = savedFov
		end
		finalizeExit()
	end
end

local function bindSessionInputs()
	disconnectSessionConns()

	-- Escape / ButtonB quick exit (active during Entering and Active)
	table.insert(
		sessionConns,
		UserInputService.InputBegan:Connect(function(input: InputObject, gameProcessed: boolean)
			if observatoryState ~= "Entering" and observatoryState ~= "Active" then
				return
			end
			if input.KeyCode == Enum.KeyCode.Escape or input.KeyCode == Enum.KeyCode.ButtonB then
				exitObservatory(false)
				return
			end
			if observatoryState ~= "Active" or gameProcessed then
				return
			end

			if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.MouseButton2 then
				isDragging = true
				lastDragPos = Vector2.new(input.Position.X, input.Position.Y)
			elseif input.UserInputType == Enum.UserInputType.Touch and activeTouchInput == nil then
				isDragging = true
				activeTouchInput = input
				lastDragPos = Vector2.new(input.Position.X, input.Position.Y)
			end
		end)
	)

	table.insert(
		sessionConns,
		UserInputService.InputChanged:Connect(function(input: InputObject)
			if observatoryState ~= "Active" or not isDragging then
				return
			end
			if input.UserInputType == Enum.UserInputType.MouseMovement then
				if activeTouchInput ~= nil then
					return
				end
				local pos = Vector2.new(input.Position.X, input.Position.Y)
				local delta = pos - lastDragPos
				lastDragPos = pos
				if delta.Magnitude > 0.05 then
					if selectedConstellationId ~= nil then
						selectedConstellationId = nil
						updateChipsSelectionAndState()
					end
					targetYawDeg, targetPitchDeg = clampAngles(
						targetYawDeg - delta.X * MOUSE_SENSITIVITY,
						targetPitchDeg + delta.Y * MOUSE_SENSITIVITY
					)
				end
			elseif input.UserInputType == Enum.UserInputType.Touch and input == activeTouchInput then
				local pos = Vector2.new(input.Position.X, input.Position.Y)
				local delta = pos - lastDragPos
				lastDragPos = pos
				if delta.Magnitude > 0.05 then
					if selectedConstellationId ~= nil then
						selectedConstellationId = nil
						updateChipsSelectionAndState()
					end
					targetYawDeg, targetPitchDeg = clampAngles(
						targetYawDeg - delta.X * TOUCH_SENSITIVITY,
						targetPitchDeg + delta.Y * TOUCH_SENSITIVITY
					)
				end
			end
		end)
	)

	table.insert(
		sessionConns,
		UserInputService.InputEnded:Connect(function(input: InputObject)
			if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.MouseButton2 then
				if activeTouchInput == nil then
					isDragging = false
				end
			elseif input.UserInputType == Enum.UserInputType.Touch and input == activeTouchInput then
				isDragging = false
				activeTouchInput = nil
			end
		end)
	)

	table.insert(
		sessionConns,
		RunService.RenderStepped:Connect(function(dt: number)
			if observatoryState ~= "Active" then
				return
			end
			local camera = Workspace.CurrentCamera
			if not camera then
				return
			end
			if camera.CameraType ~= Enum.CameraType.Scriptable then
				camera.CameraType = Enum.CameraType.Scriptable
			end

			local alpha = if Settings.reducedMotion() then 1 else (1 - math.exp(-dt * PAN_DAMPING))
			yawDeg += (targetYawDeg - yawDeg) * alpha
			pitchDeg += (targetPitchDeg - pitchDeg) * alpha
			camera.CFrame = buildLookCFrame(currentOrigin, yawDeg, pitchDeg)
		end)
	)
end

local function enterObservatory(originOverride: Vector3?)
	if isDestroyed or observatoryState ~= "Idle" or UIBus.IsFocused() then
		return
	end
	local camera = Workspace.CurrentCamera
	if not camera then
		return
	end

	transitionToken += 1
	local myToken = transitionToken
	observatoryState = "Entering"

	UIBus.CloseAllPanels:Fire()
	UIBus.SetFocus("Observatory", true)
	localPlayer:SetAttribute(OBSERVATORY_ACTIVE_ATTR, true)

	savedWorldLabelsHidden = playerGui:GetAttribute(WORLD_LABELS_HIDDEN_ATTR)
	playerGui:SetAttribute(WORLD_LABELS_HIDDEN_ATTR, true)

	savedPromptsEnabled = ProximityPromptService.Enabled
	ProximityPromptService.Enabled = false

	setMovementLocked(true)
	Audio.PlayUI("Open", 0.9)

	savedCameraType = if camera.CameraType == Enum.CameraType.Scriptable then Enum.CameraType.Custom else camera.CameraType
	savedCameraCFrame = camera.CFrame
	savedFov = camera.FieldOfView

	currentOrigin = originOverride or resolveTelescopeOrigin(nil)

	-- Aim toward the 1st completed constellation, or center North (0 deg, 42 deg)
	local firstCompleted: ConstellationVisual? = nil
	for _, visual in ipairs(visuals) do
		if visual.completed then
			firstCompleted = visual
			break
		end
	end

	if firstCompleted then
		selectedConstellationId = firstCompleted.config.Id
		local initYaw, initPitch = azElFromDirection(firstCompleted.centerWorld - currentOrigin)
		yawDeg, pitchDeg = clampAngles(initYaw, initPitch)
	else
		selectedConstellationId = nil
		yawDeg, pitchDeg = clampAngles(DEFAULT_LOOK_AZIMUTH, DEFAULT_LOOK_ELEVATION)
	end
	targetYawDeg = yawDeg
	targetPitchDeg = pitchDeg

	applyAllConstellationVisuals()
	updateResponsiveLayout()
	observatoryGui.Enabled = true

	camera.CameraType = Enum.CameraType.Scriptable
	bindSessionInputs()

	local targetCFrame = buildLookCFrame(currentOrigin, yawDeg, pitchDeg)
	local duration = if Settings.reducedMotion() then ENTER_REDUCED_SECONDS else ENTER_TWEEN_SECONDS

	cancelActiveCameraTween()
	local tween = TweenService:Create(
		camera,
		TweenInfo.new(duration, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut),
		{
			CFrame = targetCFrame,
			FieldOfView = OBSERVATORY_FOV,
		}
	)
	activeCameraTween = tween
	tween.Completed:Once(function()
		if activeCameraTween == tween then
			activeCameraTween = nil
		end
		if transitionToken == myToken and observatoryState == "Entering" then
			observatoryState = "Active"
		end
	end)
	tween:Play()
end

-- ============================================================================
-- 7. Wire Buttons, Prompts, Profile, Attributes & Lifecycle Cleanup
-- ============================================================================

UIUtil.bindButton(quitButton, function()
	exitObservatory(false)
end)

local function bindTelescopePrompt(instance: Instance)
	if not instance:IsA("ProximityPrompt") or promptConns[instance] ~= nil then
		return
	end
	promptConns[instance] = instance.Triggered:Connect(function(triggerPlayer: Player)
		if triggerPlayer ~= localPlayer then
			return
		end
		enterObservatory(resolveTelescopeOrigin(instance))
	end)
end

local function unbindTelescopePrompt(instance: Instance)
	local conn = promptConns[instance]
	if conn then
		conn:Disconnect()
		promptConns[instance] = nil
	end
end

for _, tagged in ipairs(CollectionService:GetTagged(TELESCOPE_PROMPT_TAG)) do
	bindTelescopePrompt(tagged)
end
table.insert(persistentConns, CollectionService:GetInstanceAddedSignal(TELESCOPE_PROMPT_TAG):Connect(bindTelescopePrompt))
table.insert(persistentConns, CollectionService:GetInstanceRemovedSignal(TELESCOPE_PROMPT_TAG):Connect(unbindTelescopePrompt))

-- Profile & passive bonus attributes live sync
table.insert(
	persistentConns,
	ClientState.ProfileChanged:Connect(function(profile: Types.PlayerProfile)
		refreshAllFromProfile(profile)
	end)
)

for _, spec in ipairs(PASSIVE_BONUS_ATTRIBUTES) do
	table.insert(
		persistentConns,
		localPlayer:GetAttributeChangedSignal(spec.attr):Connect(updatePassiveBonusSummary)
	)
end

-- ReducedMotion live update
table.insert(
	persistentConns,
	Settings.Changed:Connect(function(key: string)
		if key == "ReducedMotion" then
			applyAllConstellationVisuals()
		end
	end)
)

-- External panel / QA attribute / character safety hooks
table.insert(
	persistentConns,
	UIBus.OpenPanel:Connect(function()
		if observatoryState ~= "Idle" then
			exitObservatory(true)
		end
	end)
)

table.insert(
	persistentConns,
	UIBus.TogglePanel:Connect(function()
		if observatoryState ~= "Idle" then
			exitObservatory(true)
		end
	end)
)

table.insert(
	persistentConns,
	localPlayer:GetAttributeChangedSignal(OBSERVATORY_REQUEST_ATTR):Connect(function()
		local req = localPlayer:GetAttribute(OBSERVATORY_REQUEST_ATTR)
		if req == "Enter" then
			localPlayer:SetAttribute(OBSERVATORY_REQUEST_ATTR, nil)
			enterObservatory(nil)
		elseif req == "Exit" then
			localPlayer:SetAttribute(OBSERVATORY_REQUEST_ATTR, nil)
			exitObservatory(false)
		end
	end)
)

table.insert(
	persistentConns,
	localPlayer.CharacterRemoving:Connect(function()
		if observatoryState ~= "Idle" then
			exitObservatory(true)
		end
	end)
)

-- Responsive viewport tracking
local viewportConn: RBXScriptConnection? = nil
local function bindCameraViewport()
	if viewportConn then
		viewportConn:Disconnect()
		viewportConn = nil
	end
	local camera = Workspace.CurrentCamera
	if camera then
		viewportConn = camera:GetPropertyChangedSignal("ViewportSize"):Connect(updateResponsiveLayout)
	end
	updateResponsiveLayout()
end

table.insert(persistentConns, Workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(bindCameraViewport))
table.insert(persistentConns, canvasScale:GetPropertyChangedSignal("Scale"):Connect(updateResponsiveLayout))
bindCameraViewport()

-- Initial state sync
localPlayer:SetAttribute(OBSERVATORY_ACTIVE_ATTR, false)
refreshAllFromProfile(ClientState.GetProfile())

-- Clean teardown on script destruction
script.Destroying:Connect(function()
	isDestroyed = true
	exitObservatory(true)

	if viewportConn then
		viewportConn:Disconnect()
		viewportConn = nil
	end
	for _, conn in ipairs(persistentConns) do
		conn:Disconnect()
	end
	table.clear(persistentConns)

	for inst, conn in promptConns do
		conn:Disconnect()
		promptConns[inst] = nil
	end

	if skyFolder.Parent then
		skyFolder:Destroy()
	end
	if observatoryGui.Parent then
		observatoryGui:Destroy()
	end
end)
