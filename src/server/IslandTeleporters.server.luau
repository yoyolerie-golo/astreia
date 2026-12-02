--!strict
--[[
	ASTREIA - Cozy Floating Island Teleporters (Server-Authoritative)
	Creates glowing stone teleporter steles on each of the 3 floating islands
	(SanctuaryIsle, WhisperingAtoll, CelestialSpire) inside Workspace.IslandTeleporters,
	allowing players to travel smoothly between islands with server-side validation.
	ServerScriptService.Server.IslandTeleporters
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Types = require(Shared:WaitForChild("Types"))

local Services = require(script.Parent:WaitForChild("Services"))
local ServerUtils = require(script.Parent:WaitForChild("ServerUtils"))

-- Wait for StarSpawner so placeholder floating islands (if needed) are built before raycasting
Services.WaitFor("StarSpawner")

-- ============================================================================
-- Constants & Configuration
-- ============================================================================

local TELEPORTERS_FOLDER_NAME = "IslandTeleporters"
local STELE_RADIUS_FACTOR = 0.52
local ARRIVAL_RADIUS_FACTOR = 0.36
local ARRIVAL_HEIGHT_OFFSET = 4.5
local RAYCAST_START_OFFSET_Y = 80
local RAYCAST_LENGTH = 160

local TELEPORT_COOLDOWN_SECONDS = 1.5
local TELEPORT_COOLDOWN_KEY = "IslandTeleport"
local MAX_PORTAL_ACTIVATION_DISTANCE = 22

local PROMPT_HOLD_DURATION = 0.25
local PROMPT_MAX_DISTANCE = 14

local STONE_BASE_COLOR = Color3.fromRGB(44, 39, 66)
local STONE_PILLAR_COLOR = Color3.fromRGB(54, 48, 82)
local LABEL_BG_COLOR = Color3.fromRGB(22, 18, 38)
local LABEL_TEXT_COLOR = Color3.fromRGB(246, 244, 255)

type PortalRoute = {
	SourceId: Types.IslandId,
	TargetId: Types.IslandId,
}

-- Target island accent colors: soft pastel lavender (Sanctuary), misty teal (Atoll), dusty violet (Spire)
local ISLAND_ACCENT_COLORS: { [Types.IslandId]: Color3 } = {
	SanctuaryIsle = Color3.fromRGB(178, 166, 224),
	WhisperingAtoll = Color3.fromRGB(128, 206, 202),
	CelestialSpire = Color3.fromRGB(178, 142, 218),
}

local PORTAL_ROUTES: { PortalRoute } = {
	{ SourceId = "SanctuaryIsle", TargetId = "WhisperingAtoll" },
	{ SourceId = "SanctuaryIsle", TargetId = "CelestialSpire" },
	{ SourceId = "WhisperingAtoll", TargetId = "SanctuaryIsle" },
	{ SourceId = "WhisperingAtoll", TargetId = "CelestialSpire" },
	{ SourceId = "CelestialSpire", TargetId = "SanctuaryIsle" },
	{ SourceId = "CelestialSpire", TargetId = "WhisperingAtoll" },
}

-- ============================================================================
-- Isolated Workspace Folder & State
-- ============================================================================

local function ensureTeleportersFolder(): Folder
	local existing = workspace:FindFirstChild(TELEPORTERS_FOLDER_NAME)
	if existing and existing:IsA("Folder") then
		return existing
	end

	local folder = Instance.new("Folder")
	folder.Name = TELEPORTERS_FOLDER_NAME
	folder.Parent = workspace
	return folder
end

local teleportersFolder = ensureTeleportersFolder()
local teleportCooldowns = ServerUtils.CreateCooldownTracker()

-- ============================================================================
-- Geometry & Raycast Helpers
-- ============================================================================

local function getHorizontalDirection(fromPos: Vector3, toPos: Vector3): Vector3
	local delta = Vector3.new(toPos.X - fromPos.X, 0, toPos.Z - fromPos.Z)
	if delta.Magnitude < 0.001 then
		return Vector3.new(0, 0, -1)
	end
	return delta.Unit
end

local function findGroundY(x: number, z: number, fallbackY: number): number
	local excluded: { Instance } = { teleportersFolder }

	local spawnedStars = workspace:FindFirstChild("SpawnedStars")
	if spawnedStars then
		table.insert(excluded, spawnedStars)
	end

	for _, player in ipairs(Players:GetPlayers()) do
		if player.Character then
			table.insert(excluded, player.Character)
		end
	end

	local rayParams = RaycastParams.new()
	rayParams.FilterType = Enum.RaycastFilterType.Exclude
	rayParams.FilterDescendantsInstances = excluded

	local origin = Vector3.new(x, fallbackY + RAYCAST_START_OFFSET_Y, z)
	local direction = Vector3.new(0, -RAYCAST_LENGTH, 0)
	local result = workspace:Raycast(origin, direction, rayParams)

	if result then
		return result.Position.Y
	end
	return fallbackY
end

local function computeSafeArrivalCFrame(
	sourceIsland: Types.IslandConfig,
	targetIsland: Types.IslandConfig
): CFrame
	-- Approach target island from the direction of the source island, shifted inward toward center
	local arrivalDir = getHorizontalDirection(targetIsland.Center, sourceIsland.Center)
	local offsetDist = targetIsland.Radius * ARRIVAL_RADIUS_FACTOR
	local destX = targetIsland.Center.X + arrivalDir.X * offsetDist
	local destZ = targetIsland.Center.Z + arrivalDir.Z * offsetDist

	local groundY = findGroundY(destX, destZ, targetIsland.Center.Y)
	local destPos = Vector3.new(destX, groundY + ARRIVAL_HEIGHT_OFFSET, destZ)
	local lookTarget = Vector3.new(targetIsland.Center.X, destPos.Y, targetIsland.Center.Z)

	if (lookTarget - destPos).Magnitude < 0.01 then
		return CFrame.new(destPos)
	end
	return CFrame.lookAt(destPos, lookTarget)
end

-- ============================================================================
-- Visual Stele Construction
-- ============================================================================

local function createCylinderPart(
	name: string,
	cframe: CFrame,
	diameter: number,
	height: number,
	color: Color3,
	material: Enum.Material,
	canCollide: boolean,
	parent: Instance
): Part
	local part = Instance.new("Part")
	part.Name = name
	part.Shape = Enum.PartType.Cylinder
	-- Align cylinder local X axis along vertical Y
	part.Size = Vector3.new(height, diameter, diameter)
	part.CFrame = cframe * CFrame.Angles(0, 0, math.rad(90))
	part.Anchored = true
	part.CanCollide = canCollide
	part.Material = material
	part.Color = color
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	part.Parent = parent
	return part
end

local function buildPortalStele(
	sourceIsland: Types.IslandConfig,
	targetIsland: Types.IslandConfig,
	accentColor: Color3
): (Model, BasePart, ProximityPrompt)
	local horizDir = getHorizontalDirection(sourceIsland.Center, targetIsland.Center)
	local placeDist = sourceIsland.Radius * STELE_RADIUS_FACTOR
	local posX = sourceIsland.Center.X + horizDir.X * placeDist
	local posZ = sourceIsland.Center.Z + horizDir.Z * placeDist
	local groundY = findGroundY(posX, posZ, sourceIsland.Center.Y)

	local basePos = Vector3.new(posX, groundY, posZ)
	local lookTarget = Vector3.new(targetIsland.Center.X, groundY, targetIsland.Center.Z)
	local baseCFrame = CFrame.lookAt(basePos, lookTarget)

	local model = Instance.new("Model")
	model.Name = string.format("Portal_%s_To_%s", sourceIsland.Id, targetIsland.Id)
	model:SetAttribute("SourceIslandId", sourceIsland.Id)
	model:SetAttribute("TargetIslandId", targetIsland.Id)

	-- Stepped dark twilight stone pedestal
	local lowerPedestal = createCylinderPart(
		"LowerPedestal",
		baseCFrame * CFrame.new(0, 0.45, 0),
		8.2,
		0.9,
		STONE_BASE_COLOR,
		Enum.Material.Slate,
		true,
		model
	)

	createCylinderPart(
		"UpperPedestal",
		baseCFrame * CFrame.new(0, 1.25, 0),
		5.8,
		0.7,
		STONE_PILLAR_COLOR,
		Enum.Material.Slate,
		true,
		model
	)

	-- Soft neon inlay ring around the upper plinth
	local runeRing = createCylinderPart(
		"RuneRing",
		baseCFrame * CFrame.new(0, 1.66, 0),
		6.1,
		0.2,
		accentColor,
		Enum.Material.Neon,
		false,
		model
	)
	runeRing.Transparency = 0.28
	runeRing.CanTouch = false
	runeRing.CanQuery = false
	runeRing.CastShadow = false

	-- Twin flanking dark stone stele pillars
	for _, side in ipairs({ -1, 1 }) do
		local sideLabel = if side < 0 then "Left" else "Right"

		local pillar = Instance.new("Part")
		pillar.Name = sideLabel .. "Pillar"
		pillar.Size = Vector3.new(0.85, 6.4, 0.85)
		pillar.CFrame = baseCFrame * CFrame.new(side * 2.55, 4.4, 0) * CFrame.Angles(0, 0, math.rad(-side * 5))
		pillar.Anchored = true
		pillar.CanCollide = true
		pillar.Material = Enum.Material.Slate
		pillar.Color = STONE_PILLAR_COLOR
		pillar.TopSurface = Enum.SurfaceType.Smooth
		pillar.BottomSurface = Enum.SurfaceType.Smooth
		pillar.Parent = model

		local pillarBand = Instance.new("Part")
		pillarBand.Name = sideLabel .. "Accent"
		pillarBand.Size = Vector3.new(0.95, 0.35, 0.95)
		pillarBand.CFrame = pillar.CFrame * CFrame.new(0, 2.5, 0)
		pillarBand.Anchored = true
		pillarBand.CanCollide = false
		pillarBand.CanTouch = false
		pillarBand.CanQuery = false
		pillarBand.CastShadow = false
		pillarBand.Material = Enum.Material.Neon
		pillarBand.Color = accentColor
		pillarBand.Transparency = 0.24
		pillarBand.Parent = model
	end

	-- Floating glowing neon crystal at the heart of the stele
	local crystal = Instance.new("Part")
	crystal.Name = "PortalCrystal"
	crystal.Size = Vector3.new(1.75, 2.45, 1.75)
	crystal.CFrame = baseCFrame * CFrame.new(0, 5.2, 0) * CFrame.Angles(math.rad(35), math.rad(45), math.rad(35))
	crystal.Anchored = true
	crystal.CanCollide = false
	crystal.CanTouch = false
	crystal.CanQuery = false
	crystal.CastShadow = false
	crystal.Material = Enum.Material.Neon
	crystal.Color = accentColor
	crystal.Transparency = 0.20
	crystal.TopSurface = Enum.SurfaceType.Smooth
	crystal.BottomSurface = Enum.SurfaceType.Smooth
	crystal.Parent = model

	-- Translucent celestial halo behind the crystal
	local halo = Instance.new("Part")
	halo.Name = "PortalHalo"
	halo.Shape = Enum.PartType.Cylinder
	halo.Size = Vector3.new(0.24, 4.4, 4.4)
	-- Align cylinder flat face toward target island (local X along local Z)
	halo.CFrame = baseCFrame * CFrame.new(0, 5.2, 0) * CFrame.Angles(0, math.rad(90), 0)
	halo.Anchored = true
	halo.CanCollide = false
	halo.CanTouch = false
	halo.CanQuery = false
	halo.CastShadow = false
	halo.Material = Enum.Material.Neon
	halo.Color = accentColor
	halo.Transparency = 0.72
	halo.Parent = model

	-- Soft warm/cool glow (capped <= 2.2)
	local light = Instance.new("PointLight")
	light.Name = "PortalLight"
	light.Color = accentColor
	light.Brightness = 1.6
	light.Range = 20
	light.Shadows = false
	light.Parent = crystal

	-- Gentle rising starlight motes
	local particles = Instance.new("ParticleEmitter")
	particles.Name = "PortalMotes"
	particles.Color = ColorSequence.new(accentColor, Color3.fromRGB(255, 255, 255))
	particles.LightEmission = 0.9
	particles.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.22),
		NumberSequenceKeypoint.new(0.7, 0.14),
		NumberSequenceKeypoint.new(1, 0),
	})
	particles.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.25),
		NumberSequenceKeypoint.new(1, 1),
	})
	particles.Lifetime = NumberRange.new(1.6, 2.6)
	particles.Rate = 4
	particles.Speed = NumberRange.new(0.6, 1.5)
	particles.SpreadAngle = Vector2.new(35, 35)
	particles.Parent = crystal

	-- Dedicated upright anchor for ProximityPrompt & BillboardGui
	local promptAnchor = Instance.new("Part")
	promptAnchor.Name = "PromptAnchor"
	promptAnchor.Size = Vector3.new(1, 1, 1)
	promptAnchor.CFrame = baseCFrame * CFrame.new(0, 4.6, 0)
	promptAnchor.Anchored = true
	promptAnchor.CanCollide = false
	promptAnchor.CanTouch = false
	promptAnchor.CanQuery = false
	promptAnchor.Transparency = 1
	promptAnchor.Parent = model

	-- Readable cozy floating destination label
	local billboard = Instance.new("BillboardGui")
	billboard.Name = "DestinationLabel"
	billboard.Adornee = promptAnchor
	billboard.Size = UDim2.fromOffset(220, 44)
	billboard.StudsOffset = Vector3.new(0, 4.3, 0)
	billboard.MaxDistance = 95
	billboard.LightInfluence = 0
	billboard.AlwaysOnTop = false
	billboard.Parent = promptAnchor

	local labelBg = Instance.new("Frame")
	labelBg.Name = "Pill"
	labelBg.Size = UDim2.fromScale(1, 1)
	labelBg.BackgroundColor3 = LABEL_BG_COLOR
	labelBg.BackgroundTransparency = 0.22
	labelBg.BorderSizePixel = 0
	labelBg.Parent = billboard

	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0.5, 0)
	corner.Parent = labelBg

	local stroke = Instance.new("UIStroke")
	stroke.Color = accentColor
	stroke.Thickness = 1.6
	stroke.Transparency = 0.2
	stroke.Parent = labelBg

	local padding = Instance.new("UIPadding")
	padding.PaddingLeft = UDim.new(0, 12)
	padding.PaddingRight = UDim.new(0, 12)
	padding.PaddingTop = UDim.new(0, 4)
	padding.PaddingBottom = UDim.new(0, 4)
	padding.Parent = labelBg

	local textLabel = Instance.new("TextLabel")
	textLabel.Name = "Title"
	textLabel.Size = UDim2.fromScale(1, 1)
	textLabel.BackgroundTransparency = 1
	textLabel.Font = Enum.Font.GothamBold
	textLabel.Text = targetIsland.DisplayName
	textLabel.TextColor3 = LABEL_TEXT_COLOR
	textLabel.TextScaled = true
	textLabel.TextStrokeColor3 = Color3.fromRGB(10, 8, 22)
	textLabel.TextStrokeTransparency = 0.45
	textLabel.Parent = labelBg

	local textConstraint = Instance.new("UITextSizeConstraint")
	textConstraint.MinTextSize = 11
	textConstraint.MaxTextSize = 18
	textConstraint.Parent = textLabel

	-- ProximityPrompt interaction
	local prompt = Instance.new("ProximityPrompt")
	prompt.Name = "TeleportPrompt"
	prompt.ActionText = "Voyager"
	prompt.ObjectText = targetIsland.DisplayName
	prompt.HoldDuration = PROMPT_HOLD_DURATION
	prompt.MaxActivationDistance = PROMPT_MAX_DISTANCE
	prompt.RequiresLineOfSight = false
	prompt.KeyboardKeyCode = Enum.KeyCode.E
	prompt.Parent = promptAnchor

	model.PrimaryPart = lowerPedestal
	model.Parent = teleportersFolder

	return model, promptAnchor, prompt
end

-- ============================================================================
-- Server-Validated Teleport Handler
-- ============================================================================

local function bindPortalPrompt(
	sourceIsland: Types.IslandConfig,
	targetIsland: Types.IslandConfig,
	portalAnchor: BasePart,
	prompt: ProximityPrompt
)
	prompt.Triggered:Connect(function(player: Player)
		local character = player.Character
		if not character then
			return
		end

		local humanoid = character:FindFirstChildOfClass("Humanoid")
		if not humanoid or humanoid.Health <= 0 then
			return
		end

		local hrp = character:FindFirstChild("HumanoidRootPart")
		if not hrp or not hrp:IsA("BasePart") then
			return
		end

		-- Server-authoritative distance check
		local distance = (hrp.Position - portalAnchor.Position).Magnitude
		if distance > MAX_PORTAL_ACTIVATION_DISTANCE then
			return
		end

		-- Anti-spam cooldown check
		if not teleportCooldowns:CheckAndConsume(player.UserId, TELEPORT_COOLDOWN_KEY, TELEPORT_COOLDOWN_SECONDS) then
			return
		end

		if humanoid.Sit then
			humanoid.Sit = false
		end

		local destCFrame = computeSafeArrivalCFrame(sourceIsland, targetIsland)
		hrp.AssemblyLinearVelocity = Vector3.zero
		hrp.AssemblyAngularVelocity = Vector3.zero
		character:PivotTo(destCFrame)
	end)
end

-- ============================================================================
-- Bootstrap & Cleanup
-- ============================================================================

for _, route in ipairs(PORTAL_ROUTES) do
	local sourceIsland = Config.IslandsById[route.SourceId]
	local targetIsland = Config.IslandsById[route.TargetId]
	if sourceIsland and targetIsland then
		local accentColor = ISLAND_ACCENT_COLORS[targetIsland.Id] or Color3.fromRGB(178, 166, 224)
		local _, promptAnchor, prompt = buildPortalStele(sourceIsland, targetIsland, accentColor)
		bindPortalPrompt(sourceIsland, targetIsland, promptAnchor, prompt)
	end
end

Players.PlayerRemoving:Connect(function(player: Player)
	teleportCooldowns:ClearPlayer(player.UserId)
end)
