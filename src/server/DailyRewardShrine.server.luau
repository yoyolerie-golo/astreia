--!strict
--[[
	ASTREIA - Daily Offering Shrine ("Coffre d'Offrande Quotidienne")
	3D cozy altar & chest on SanctuaryIsle (West) inside Workspace.SanctuaryProps.
	Unified with DailyLoginManager (V3 Phase 7): zero duplicated DataStore —
	opening the 3D chest [E] delegates directly to DailyLoginManager.ClaimDaily(player)
	and ResetPlayerDaily delegates to DailyLoginManager.ResetForStudio(player).
	ServerScriptService.Server.DailyRewardShrine
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))

local ServerFolder = assert(script.Parent, "[ASTREIA.DailyRewardShrine] script.Parent est introuvable.")
local Services = require(ServerFolder:WaitForChild("Services"))
local ServerTypes = require(ServerFolder:WaitForChild("ServerTypes"))

-- Wait for core dependencies (StarSpawner ensures FloatingIslands exist before raycasting)
local DailyLoginManager: ServerTypes.DailyLoginManagerApi = Services.WaitFor("DailyLoginManager")
Services.WaitFor("StarSpawner")

-- ============================================================================
-- Constants & Cozy Indigo / Gold Palette
-- ============================================================================

local MAX_INTERACTION_DISTANCE = 22

local PROPS_FOLDER_NAME = "SanctuaryProps"
local SHRINE_MODEL_NAME = "DailyRewardShrine"
local SHRINE_OFFSET_FROM_SANCTUARY = Vector3.new(-28, 0, -4)
local RAYCAST_START_OFFSET_Y = 80
local RAYCAST_LENGTH = 160

local STONE_BASE_COLOR = Color3.fromRGB(34, 28, 56)
local STONE_DAIS_COLOR = Color3.fromRGB(46, 38, 76)
local STONE_PLINTH_COLOR = Color3.fromRGB(38, 31, 64)
local CHEST_INDIGO_BODY = Color3.fromRGB(28, 22, 58)
local CHEST_INDIGO_LID = Color3.fromRGB(38, 30, 78)
local CHEST_INDIGO_CROWN = Color3.fromRGB(48, 38, 94)
local NEON_GOLD_COLOR = Color3.fromRGB(255, 214, 118)
local SOFT_GOLD_END_COLOR = Color3.fromRGB(255, 244, 206)
local UI_BG_COLOR = Color3.fromRGB(20, 16, 40)
local UI_SUBTITLE_COLOR = Color3.fromRGB(230, 224, 250)

-- ============================================================================
-- State
-- ============================================================================

local shrineAnchorPart: BasePart? = nil
local shrineParticles: ParticleEmitter? = nil

-- ============================================================================
-- Chest Interaction (Delegated to DailyLoginManager)
-- ============================================================================

local function handleShrinePromptTriggered(player: Player)
	if player.Parent ~= Players then
		return
	end

	-- Server-side distance check
	local anchor = shrineAnchorPart
	if anchor then
		local character = player.Character
		local hrp = if character then character:FindFirstChild("HumanoidRootPart") else nil
		if not hrp or not hrp:IsA("BasePart") then
			return
		end

		local distance = (hrp.Position - anchor.Position).Magnitude
		if distance > MAX_INTERACTION_DISTANCE then
			return
		end
	end

	local res = DailyLoginManager.ClaimDaily(player)
	if res.ok and res.data then
		if shrineParticles then
			shrineParticles:Emit(if res.data.isSpecialDay7 then 32 else 18)
		end
	elseif RunService:IsStudio() and res.errorCode == "ERR_DAILY_NOT_READY" then
		print(string.format(
			"[ASTREIA.DailyRewardShrine] %s : %s (Utilise /daily en Studio pour tester.)",
			player.Name,
			tostring(res.message)
		))
	end
end

-- ============================================================================
-- Service API (ServerTypes.DailyRewardShrineApi)
-- ============================================================================

local function resetPlayerDaily(player: Player): boolean
	return DailyLoginManager.ResetForStudio(player)
end

local dailyShrineApi: ServerTypes.DailyRewardShrineApi = {
	ResetPlayerDaily = resetPlayerDaily,
}

-- ============================================================================
-- 3D Shrine Construction on SanctuaryIsle
-- ============================================================================

local function ensurePropsFolder(): Folder
	local existing = workspace:FindFirstChild(PROPS_FOLDER_NAME)
	if existing and existing:IsA("Folder") then
		return existing
	end

	local folder = Instance.new("Folder")
	folder.Name = PROPS_FOLDER_NAME
	folder.Parent = workspace
	return folder
end

local function findGroundY(propsFolder: Folder, x: number, z: number, fallbackY: number): number
	local excluded: { Instance } = { propsFolder }

	local spawnedStars = workspace:FindFirstChild("SpawnedStars")
	if spawnedStars then
		table.insert(excluded, spawnedStars)
	end

	local sanctuaryBoards = workspace:FindFirstChild("SanctuaryBoards")
	if sanctuaryBoards then
		table.insert(excluded, sanctuaryBoards)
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

local function createBlockPart(
	parent: Instance,
	name: string,
	size: Vector3,
	cframe: CFrame,
	color: Color3,
	material: Enum.Material,
	canCollide: boolean,
	castShadow: boolean
): Part
	local part = Instance.new("Part")
	part.Name = name
	part.Size = size
	part.CFrame = cframe
	part.Color = color
	part.Material = material
	part.Anchored = true
	part.CanCollide = canCollide
	part.CastShadow = castShadow
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	part.Parent = parent
	return part
end

local function createCylinderPart(
	parent: Instance,
	name: string,
	diameter: number,
	height: number,
	cframe: CFrame,
	color: Color3,
	material: Enum.Material,
	canCollide: boolean,
	castShadow: boolean
): Part
	local part = Instance.new("Part")
	part.Name = name
	part.Shape = Enum.PartType.Cylinder
	-- Roblox cylinders align their height along local X; rotate Z by 90 deg to stand upright
	part.Size = Vector3.new(height, diameter, diameter)
	part.CFrame = cframe * CFrame.Angles(0, 0, math.rad(90))
	part.Color = color
	part.Material = material
	part.Anchored = true
	part.CanCollide = canCollide
	part.CastShadow = castShadow
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	part.Parent = parent
	return part
end

local function buildDailyRewardShrine()
	local propsFolder = ensurePropsFolder()

	local existing = propsFolder:FindFirstChild(SHRINE_MODEL_NAME)
	if existing then
		existing:Destroy()
	end

	local sanctuary = Config.IslandsById.SanctuaryIsle
	local targetPos = sanctuary.Center + SHRINE_OFFSET_FROM_SANCTUARY
	local groundY = findGroundY(propsFolder, targetPos.X, targetPos.Z, sanctuary.Center.Y)

	local baseOrigin = Vector3.new(targetPos.X, groundY, targetPos.Z)
	local lookTarget = Vector3.new(sanctuary.Center.X, groundY, sanctuary.Center.Z)
	local baseCFrame = if (lookTarget - baseOrigin).Magnitude > 0.01
		then CFrame.lookAt(baseOrigin, lookTarget)
		else CFrame.new(baseOrigin)

	local model = Instance.new("Model")
	model.Name = SHRINE_MODEL_NAME
	model.Parent = propsFolder

	-- 1. Dark Stone Stepped Pedestal
	local baseHeight = 0.7
	local daisHeight = 0.55
	local plinthHeight = 0.85

	createCylinderPart(
		model,
		"PedestalBase",
		7.4,
		baseHeight,
		baseCFrame * CFrame.new(0, baseHeight * 0.5, 0),
		STONE_BASE_COLOR,
		Enum.Material.Slate,
		true,
		true
	)

	local daisCenterY = baseHeight + daisHeight * 0.5
	createCylinderPart(
		model,
		"PedestalDais",
		5.6,
		daisHeight,
		baseCFrame * CFrame.new(0, daisCenterY, 0),
		STONE_DAIS_COLOR,
		Enum.Material.SmoothPlastic,
		true,
		true
	)

	-- Golden inlaid rune ring around the dais
	createCylinderPart(
		model,
		"DaisGoldRing",
		5.85,
		0.12,
		baseCFrame * CFrame.new(0, baseHeight + 0.08, 0),
		NEON_GOLD_COLOR,
		Enum.Material.Neon,
		false,
		false
	)

	local plinthCenterY = baseHeight + daisHeight + plinthHeight * 0.5
	createBlockPart(
		model,
		"AltarPlinth",
		Vector3.new(4.3, plinthHeight, 3.0),
		baseCFrame * CFrame.new(0, plinthCenterY, 0),
		STONE_PLINTH_COLOR,
		Enum.Material.Slate,
		true,
		true
	)

	-- 2. Celestial Chest (Indigo & Neon Gold)
	local chestBottomY = baseHeight + daisHeight + plinthHeight
	local chestBodyHeight = 1.5
	local chestLidHeight = 0.55
	local chestBodyCenterY = chestBottomY + chestBodyHeight * 0.5
	local chestLidCenterY = chestBottomY + chestBodyHeight + chestLidHeight * 0.5

	local chestBody = createBlockPart(
		model,
		"ChestBody",
		Vector3.new(3.4, chestBodyHeight, 2.2),
		baseCFrame * CFrame.new(0, chestBodyCenterY, 0),
		CHEST_INDIGO_BODY,
		Enum.Material.SmoothPlastic,
		true,
		true
	)
	model.PrimaryPart = chestBody
	shrineAnchorPart = chestBody

	createBlockPart(
		model,
		"ChestLid",
		Vector3.new(3.55, chestLidHeight, 2.35),
		baseCFrame * CFrame.new(0, chestLidCenterY, 0),
		CHEST_INDIGO_LID,
		Enum.Material.SmoothPlastic,
		true,
		true
	)

	createBlockPart(
		model,
		"ChestLidCrown",
		Vector3.new(3.15, 0.24, 1.85),
		baseCFrame * CFrame.new(0, chestLidCenterY + chestLidHeight * 0.5 + 0.12, 0),
		CHEST_INDIGO_CROWN,
		Enum.Material.SmoothPlastic,
		false,
		true
	)

	-- Golden Neon Trim & Straps
	createBlockPart(
		model,
		"GoldTrimBottom",
		Vector3.new(3.52, 0.14, 2.32),
		baseCFrame * CFrame.new(0, chestBottomY + 0.08, 0),
		NEON_GOLD_COLOR,
		Enum.Material.Neon,
		false,
		false
	)

	createBlockPart(
		model,
		"GoldTrimSeam",
		Vector3.new(3.64, 0.14, 2.44),
		baseCFrame * CFrame.new(0, chestBottomY + chestBodyHeight, 0),
		NEON_GOLD_COLOR,
		Enum.Material.Neon,
		false,
		false
	)

	for _, xOffset in ipairs({ -1.15, 1.15 }) do
		createBlockPart(
			model,
			if xOffset < 0 then "GoldStrapLeft" else "GoldStrapRight",
			Vector3.new(0.22, chestBodyHeight + chestLidHeight + 0.12, 2.46),
			baseCFrame * CFrame.new(xOffset, chestBottomY + (chestBodyHeight + chestLidHeight) * 0.5, 0),
			NEON_GOLD_COLOR,
			Enum.Material.Neon,
			false,
			false
		)
	end

	-- Front clasp facing SanctuaryIsle center (-Z in CFrame.lookAt)
	createBlockPart(
		model,
		"GoldFrontClasp",
		Vector3.new(0.56, 0.68, 0.24),
		baseCFrame * CFrame.new(0, chestBottomY + chestBodyHeight - 0.05, -1.18),
		NEON_GOLD_COLOR,
		Enum.Material.Neon,
		false,
		false
	)

	-- 3. Floating Celestial Crystal above the Chest
	local crystalBaseY = chestBottomY + chestBodyHeight + chestLidHeight + 1.55
	local crystalStartCFrame = baseCFrame
		* CFrame.new(0, crystalBaseY, 0)
		* CFrame.Angles(math.rad(35), math.rad(45), math.rad(35))

	local crystal = createBlockPart(
		model,
		"FloatingCrystal",
		Vector3.new(1.0, 1.4, 1.0),
		crystalStartCFrame,
		NEON_GOLD_COLOR,
		Enum.Material.Neon,
		false,
		false
	)

	local floatTween = TweenService:Create(
		crystal,
		TweenInfo.new(2.2, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true),
		{ CFrame = crystalStartCFrame + Vector3.new(0, 0.45, 0) }
	)
	floatTween:Play()

	-- Soft warm golden PointLight
	local pointLight = Instance.new("PointLight")
	pointLight.Name = "ShrineGlow"
	pointLight.Color = NEON_GOLD_COLOR
	pointLight.Brightness = 1.65
	pointLight.Range = 18
	pointLight.Shadows = false
	pointLight.Parent = crystal

	-- Subtle golden ParticleEmitter
	local particles = Instance.new("ParticleEmitter")
	particles.Name = "GoldenMotes"
	particles.Color = ColorSequence.new(NEON_GOLD_COLOR, SOFT_GOLD_END_COLOR)
	particles.LightEmission = 0.85
	particles.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.22),
		NumberSequenceKeypoint.new(0.65, 0.14),
		NumberSequenceKeypoint.new(1, 0),
	})
	particles.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.2),
		NumberSequenceKeypoint.new(1, 1),
	})
	particles.Lifetime = NumberRange.new(1.6, 2.8)
	particles.Rate = 7
	particles.Speed = NumberRange.new(0.7, 1.6)
	particles.SpreadAngle = Vector2.new(40, 40)
	particles.Parent = crystal
	shrineParticles = particles

	-- 4. Dedicated Upright Anchor for BillboardGui & ProximityPrompt
	local promptAnchor = Instance.new("Part")
	promptAnchor.Name = "PromptAnchor"
	promptAnchor.Size = Vector3.new(1, 1, 1)
	promptAnchor.CFrame = baseCFrame * CFrame.new(0, chestBodyCenterY + 0.4, -0.4)
	promptAnchor.Anchored = true
	promptAnchor.CanCollide = false
	promptAnchor.CanTouch = false
	promptAnchor.CanQuery = false
	promptAnchor.Transparency = 1
	promptAnchor.Parent = model

	-- Cozy BillboardGui
	local billboard = Instance.new("BillboardGui")
	billboard.Name = "ShrineLabel"
	billboard.Adornee = promptAnchor
	billboard.Size = UDim2.fromOffset(280, 62)
	billboard.StudsOffset = Vector3.new(0, 4.4, 0)
	billboard.MaxDistance = 85
	billboard.LightInfluence = 0
	billboard.AlwaysOnTop = false
	billboard.Parent = promptAnchor

	local bg = Instance.new("Frame")
	bg.Name = "Background"
	bg.Size = UDim2.fromScale(1, 1)
	bg.BackgroundColor3 = UI_BG_COLOR
	bg.BackgroundTransparency = 0.18
	bg.BorderSizePixel = 0
	bg.Parent = billboard

	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 10)
	corner.Parent = bg

	local stroke = Instance.new("UIStroke")
	stroke.Color = NEON_GOLD_COLOR
	stroke.Thickness = 1.6
	stroke.Transparency = 0.2
	stroke.Parent = bg

	local titleLabel = Instance.new("TextLabel")
	titleLabel.Name = "Title"
	titleLabel.Size = UDim2.new(1, -16, 0, 28)
	titleLabel.Position = UDim2.new(0, 8, 0, 5)
	titleLabel.BackgroundTransparency = 1
	titleLabel.Font = Enum.Font.GothamBold
	titleLabel.Text = "Offrande Quotidienne"
	titleLabel.TextColor3 = NEON_GOLD_COLOR
	titleLabel.TextSize = 18
	titleLabel.TextXAlignment = Enum.TextXAlignment.Center
	titleLabel.Parent = bg

	local subtitleLabel = Instance.new("TextLabel")
	subtitleLabel.Name = "Subtitle"
	subtitleLabel.Size = UDim2.new(1, -16, 0, 22)
	subtitleLabel.Position = UDim2.new(0, 8, 0, 34)
	subtitleLabel.BackgroundTransparency = 1
	subtitleLabel.Font = Enum.Font.GothamMedium
	subtitleLabel.Text = "Jour 1 à 7 • Jusqu'à 1 500 Stardust"
	subtitleLabel.TextColor3 = UI_SUBTITLE_COLOR
	subtitleLabel.TextSize = 13
	subtitleLabel.TextXAlignment = Enum.TextXAlignment.Center
	subtitleLabel.Parent = bg

	-- ProximityPrompt
	local prompt = Instance.new("ProximityPrompt")
	prompt.Name = "OpenDailyRewardPrompt"
	prompt.ActionText = "Ouvrir l'Offrande"
	prompt.ObjectText = "Coffre Quotidien"
	prompt.HoldDuration = 0.25
	prompt.MaxActivationDistance = 14
	prompt.RequiresLineOfSight = false
	prompt.Parent = promptAnchor

	prompt.Triggered:Connect(function(player: Player)
		handleShrinePromptTriggered(player)
	end)
end

-- ============================================================================
-- Initialization
-- ============================================================================

buildDailyRewardShrine()
Services.Register("DailyRewardShrine", dailyShrineApi)
