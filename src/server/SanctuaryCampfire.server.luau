--!strict
--[[
	ASTREIA - Co-op Rest Campfire ("Feu du Crépuscule")
	Builds a cozy stellar campfire with 4 benches on the east side of SanctuaryIsle
	inside Workspace.SanctuaryProps. Players resting near the fire for 3 seconds
	receive a 3-minute Luck & Mutation buff that automatically upgrades to Co-op
	when 2+ players gather around the hearth.
	ServerScriptService.Server.SanctuaryCampfire
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))

local ServerFolder = assert(script.Parent, "[ASTREIA.SanctuaryCampfire] script.Parent est introuvable.")
local Services = require(ServerFolder:WaitForChild("Services"))
local ServerTypes = require(ServerFolder:WaitForChild("ServerTypes"))

-- Ensure floating islands are constructed before raycasting ground placement
local _starSpawner: ServerTypes.StarSpawnerApi = Services.WaitFor("StarSpawner")

-- ============================================================================
-- Constants
-- ============================================================================

local CAMPFIRE_MODEL_NAME = "TwilightCampfire"
local SANCTUARY_PROPS_FOLDER_NAME = "SanctuaryProps"

local CAMPFIRE_OFFSET = Vector3.new(28, 0, -4)
local RAYCAST_START_OFFSET_Y = 80
local RAYCAST_LENGTH = 160

local CAMPFIRE_RADIUS = 14
local WARMUP_SECONDS = 3
local BUFF_DURATION_SECONDS = 180
local TICK_INTERVAL_SECONDS = 1.0

local SOLO_LUCK_MULTIPLIER = 1.15
local SOLO_MUTATION_BONUS = 0.10
local COOP_LUCK_MULTIPLIER = 1.25
local COOP_MUTATION_BONUS = 0.15

local BENCH_COUNT = 4
local BENCH_RADIUS = 9.5

local COLOR_RUNIC_AMBER = Color3.fromRGB(192, 148, 88)
local COLOR_FIRE_CORE = Color3.fromRGB(214, 134, 70)
local COLOR_FIRE_INNER = Color3.fromRGB(236, 188, 124)
local COLOR_STONE_DARK = Color3.fromRGB(48, 44, 62)
local COLOR_STONE_MID = Color3.fromRGB(64, 58, 82)
local COLOR_ASH_BED = Color3.fromRGB(36, 28, 40)
local COLOR_EMBER_BED = Color3.fromRGB(186, 84, 46)
local COLOR_WOOD_DARK = Color3.fromRGB(88, 64, 62)
local COLOR_WOOD_TRIM = Color3.fromRGB(72, 52, 56)

-- ============================================================================
-- Internal State
-- ============================================================================

type PlayerCampfireRecord = {
	WarmupSeconds: number,
	Active: boolean,
	IsCoop: boolean,
	EndsAt: number,
	LuckMultiplier: number,
	MutationBonus: number,
}

local playerRecords: { [number]: PlayerCampfireRecord } = {}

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

local sanctuaryPropsFolder = ensureWorkspaceFolder(SANCTUARY_PROPS_FOLDER_NAME)

local function buildGroundRaycastParams(): RaycastParams
	local excluded: { Instance } = { sanctuaryPropsFolder }

	local excludedFolderNames = {
		"SpawnedStars",
		"SanctuaryBoards",
		"CelestialEvents",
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
-- 3D Campfire & Cozy Bench Construction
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

local function buildRunicRing(parent: Instance, groundCenter: Vector3)
	local ringRadius = 4.6
	local segmentCount = 20
	local segmentArc = (2 * math.pi * ringRadius) / segmentCount
	local ringY = groundCenter.Y + 0.08

	for i = 1, segmentCount do
		local angle = ((i - 1) / segmentCount) * math.pi * 2
		local nextAngle = (i / segmentCount) * math.pi * 2
		local p0 = Vector3.new(
			groundCenter.X + math.cos(angle) * ringRadius,
			ringY,
			groundCenter.Z + math.sin(angle) * ringRadius
		)
		local p1 = Vector3.new(
			groundCenter.X + math.cos(nextAngle) * ringRadius,
			ringY,
			groundCenter.Z + math.sin(nextAngle) * ringRadius
		)
		local mid = (p0 + p1) * 0.5
		local tangent = (p1 - p0).Unit

		local segment = createStaticPart(
			"RunicRing_" .. tostring(i),
			Vector3.new(0.28, 0.14, segmentArc * 1.06),
			CFrame.lookAt(mid, mid + tangent),
			COLOR_RUNIC_AMBER,
			Enum.Material.Neon,
			false,
			parent
		)
		segment.Transparency = 0.30
		segment.CanTouch = false
		segment.CanQuery = false
		segment.CastShadow = false
	end

	-- 4 subtle runic anchor stones at cardinal points of the amber ring
	for i = 1, 4 do
		local angle = ((i - 1) / 4) * math.pi * 2
		local pos = Vector3.new(
			groundCenter.X + math.cos(angle) * (ringRadius + 0.45),
			groundCenter.Y + 0.14,
			groundCenter.Z + math.sin(angle) * (ringRadius + 0.45)
		)
		local runePip = createStaticPart(
			"RunicNode_" .. tostring(i),
			Vector3.new(0.55, 0.24, 0.55),
			CFrame.new(pos) * CFrame.Angles(0, angle + math.rad(45), 0),
			COLOR_RUNIC_AMBER,
			Enum.Material.Neon,
			false,
			parent
		)
		runePip.Transparency = 0.30
		runePip.CanTouch = false
		runePip.CanQuery = false
		runePip.CastShadow = false
	end
end

local function buildHearthStonesAndLogs(parent: Instance, groundCenter: Vector3)
	-- Ash & glowing ember bed
	createHorizontalCylinder(
		"AshBed",
		Vector3.new(groundCenter.X, groundCenter.Y + 0.12, groundCenter.Z),
		5.4,
		0.24,
		COLOR_ASH_BED,
		Enum.Material.Slate,
		true,
		parent
	)

	local emberBed = createHorizontalCylinder(
		"EmberBed",
		Vector3.new(groundCenter.X, groundCenter.Y + 0.26, groundCenter.Z),
		3.6,
		0.14,
		COLOR_EMBER_BED,
		Enum.Material.Neon,
		false,
		parent
	)
	emberBed.Transparency = 0.42
	emberBed.CanTouch = false
	emberBed.CanQuery = false
	emberBed.CastShadow = false

	-- Circular ring of dark twilight stones
	local stoneCount = 12
	local stoneRingRadius = 3.0
	for i = 1, stoneCount do
		local angle = ((i - 1) / stoneCount) * math.pi * 2
		local stoneHeight = if i % 2 == 0 then 1.05 else 0.85
		local stoneWidth = if i % 3 == 0 then 1.65 else 1.45
		local stonePos = Vector3.new(
			groundCenter.X + math.cos(angle) * stoneRingRadius,
			groundCenter.Y + stoneHeight * 0.5,
			groundCenter.Z + math.sin(angle) * stoneRingRadius
		)
		local lookTarget = Vector3.new(groundCenter.X, stonePos.Y, groundCenter.Z)
		local stoneColor = if i % 2 == 0 then COLOR_STONE_DARK else COLOR_STONE_MID
		createStaticPart(
			"HearthStone_" .. tostring(i),
			Vector3.new(stoneWidth, stoneHeight, 1.15),
			CFrame.lookAt(stonePos, lookTarget) * CFrame.Angles(math.rad(6), 0, math.rad((i % 3 - 1) * 4)),
			stoneColor,
			Enum.Material.Slate,
			true,
			parent
		)
	end

	-- Crossed twilight logs cradling the stellar flame
	local logAngles = { 18, 78, 138 }
	for i, deg in ipairs(logAngles) do
		local log = Instance.new("Part")
		log.Name = "CampfireLog_" .. tostring(i)
		log.Shape = Enum.PartType.Cylinder
		log.Size = Vector3.new(3.4, 0.52, 0.52)
		log.CFrame = CFrame.new(groundCenter + Vector3.new(0, 0.58, 0))
			* CFrame.Angles(0, math.rad(deg), math.rad(14))
		log.Anchored = true
		log.CanCollide = false
		log.CanTouch = false
		log.Color = COLOR_WOOD_DARK
		log.Material = Enum.Material.Wood
		log.TopSurface = Enum.SurfaceType.Smooth
		log.BottomSurface = Enum.SurfaceType.Smooth
		log.Parent = parent
	end
end

local function buildCozyBench(
	parent: Instance,
	index: number,
	groundCenter: Vector3,
	angle: number,
	rayParams: RaycastParams
)
	local benchX = groundCenter.X + math.cos(angle) * BENCH_RADIUS
	local benchZ = groundCenter.Z + math.sin(angle) * BENCH_RADIUS
	local benchGroundY = sampleGroundY(benchX, benchZ, groundCenter.Y, rayParams)

	local benchModel = Instance.new("Model")
	benchModel.Name = "CozyBench_" .. tostring(index)
	benchModel.Parent = parent

	-- CFrame.lookAt orients -Z (Seat facing direction) straight toward the campfire
	local basePos = Vector3.new(benchX, benchGroundY, benchZ)
	local lookTarget = Vector3.new(groundCenter.X, benchGroundY, groundCenter.Z)
	local benchFrame = CFrame.lookAt(basePos, lookTarget)

	-- Seat plank (twilight wood)
	local seat = Instance.new("Seat")
	seat.Name = "BenchSeat"
	seat.Size = Vector3.new(5.6, 0.55, 2.1)
	seat.CFrame = benchFrame * CFrame.new(0, 1.55, 0)
	seat.Anchored = true
	seat.CanCollide = true
	seat.Color = COLOR_WOOD_DARK
	seat.Material = Enum.Material.WoodPlanks
	seat.TopSurface = Enum.SurfaceType.Smooth
	seat.BottomSurface = Enum.SurfaceType.Smooth
	seat.Parent = benchModel
	benchModel.PrimaryPart = seat

	-- Gentle angled backrest (+Z is behind the seated player)
	createStaticPart(
		"Backrest",
		Vector3.new(5.4, 1.35, 0.36),
		benchFrame * CFrame.new(0, 2.55, 0.96) * CFrame.Angles(math.rad(-12), 0, 0),
		COLOR_WOOD_TRIM,
		Enum.Material.WoodPlanks,
		true,
		benchModel
	)

	-- Two carved twilight stone legs
	for _, sideX in ipairs({ -2.1, 2.1 }) do
		createStaticPart(
			if sideX < 0 then "StoneLegLeft" else "StoneLegRight",
			Vector3.new(0.75, 1.35, 1.9),
			benchFrame * CFrame.new(sideX, 0.675, 0.05),
			COLOR_STONE_MID,
			Enum.Material.Slate,
			true,
			benchModel
		)
	end

	-- Small low footrest in front of the bench (-Z is toward the fire)
	createStaticPart(
		"Footrest",
		Vector3.new(4.2, 0.34, 0.72),
		benchFrame * CFrame.new(0, 0.24, -1.48),
		COLOR_STONE_DARK,
		Enum.Material.Slate,
		true,
		benchModel
	)

	createStaticPart(
		"FootrestPlank",
		Vector3.new(4.4, 0.16, 0.78),
		benchFrame * CFrame.new(0, 0.48, -1.48),
		COLOR_WOOD_TRIM,
		Enum.Material.Wood,
		true,
		benchModel
	)
end

local function buildCampfireStructure(): (Model, Vector3)
	-- Remove previous instance if present (non-destructive to other SanctuaryProps)
	local existing = sanctuaryPropsFolder:FindFirstChild(CAMPFIRE_MODEL_NAME)
	if existing then
		existing:Destroy()
	end

	local sanctuary = Config.IslandsById.SanctuaryIsle
	local sanctuaryCenter = if sanctuary then sanctuary.Center else Vector3.new(0, 60, 0)
	local targetXY = sanctuaryCenter + CAMPFIRE_OFFSET

	local rayParams = buildGroundRaycastParams()
	local groundY = sampleGroundY(targetXY.X, targetXY.Z, sanctuaryCenter.Y, rayParams)
	local groundCenter = Vector3.new(targetXY.X, groundY, targetXY.Z)

	local model = Instance.new("Model")
	model.Name = CAMPFIRE_MODEL_NAME
	model:SetAttribute("Radius", CAMPFIRE_RADIUS)
	model.Parent = sanctuaryPropsFolder

	-- Stone hearth, crossed logs, and amber runic ring
	buildHearthStonesAndLogs(model, groundCenter)
	buildRunicRing(model, groundCenter)

	-- Warm neon stellar fire core
	local fireCore = Instance.new("Part")
	fireCore.Name = "StellarFireCore"
	fireCore.Shape = Enum.PartType.Ball
	fireCore.Size = Vector3.new(2.2, 2.6, 2.2)
	fireCore.Position = groundCenter + Vector3.new(0, 1.75, 0)
	fireCore.Anchored = true
	fireCore.CanCollide = false
	fireCore.CanTouch = false
	fireCore.CanQuery = false
	fireCore.CastShadow = false
	fireCore.Material = Enum.Material.Neon
	fireCore.Color = COLOR_FIRE_CORE
	fireCore.Transparency = 0.22
	fireCore.TopSurface = Enum.SurfaceType.Smooth
	fireCore.BottomSurface = Enum.SurfaceType.Smooth
	fireCore.Parent = model
	model.PrimaryPart = fireCore

	-- Inner luminous heart
	local fireInner = Instance.new("Part")
	fireInner.Name = "StellarFireInner"
	fireInner.Shape = Enum.PartType.Ball
	fireInner.Size = Vector3.new(1.25, 1.5, 1.25)
	fireInner.Position = groundCenter + Vector3.new(0, 1.8, 0)
	fireInner.Anchored = true
	fireInner.CanCollide = false
	fireInner.CanTouch = false
	fireInner.CanQuery = false
	fireInner.CastShadow = false
	fireInner.Material = Enum.Material.Neon
	fireInner.Color = COLOR_FIRE_INNER
	fireInner.Transparency = 0.26
	fireInner.TopSurface = Enum.SurfaceType.Smooth
	fireInner.BottomSurface = Enum.SurfaceType.Smooth
	fireInner.Parent = model

	-- Warm campfire PointLight
	local fireLight = Instance.new("PointLight")
	fireLight.Name = "CampfireLight"
	fireLight.Color = COLOR_FIRE_CORE
	fireLight.Range = 28
	fireLight.Brightness = 1.6
	fireLight.Parent = fireCore

	-- Gentle rising embers/sparks ParticleEmitter
	local sparks = Instance.new("ParticleEmitter")
	sparks.Name = "RisingEmbers"
	sparks.Color = ColorSequence.new({
		ColorSequenceKeypoint.new(0, COLOR_FIRE_INNER),
		ColorSequenceKeypoint.new(0.5, COLOR_FIRE_CORE),
		ColorSequenceKeypoint.new(1, Color3.fromRGB(204, 114, 68)),
	})
	sparks.LightEmission = 0.9
	sparks.LightInfluence = 0
	sparks.EmissionDirection = Enum.NormalId.Top
	sparks.Rate = 12
	sparks.Lifetime = NumberRange.new(2.0, 3.6)
	sparks.Speed = NumberRange.new(1.2, 2.5)
	sparks.SpreadAngle = Vector2.new(24, 24)
	sparks.Acceleration = Vector3.new(0, 0.75, 0)
	sparks.Drag = 0.8
	sparks.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.22),
		NumberSequenceKeypoint.new(0.5, 0.16),
		NumberSequenceKeypoint.new(1, 0),
	})
	sparks.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.1),
		NumberSequenceKeypoint.new(0.75, 0.45),
		NumberSequenceKeypoint.new(1, 1),
	})
	sparks.Parent = fireCore

	-- Soft BillboardGui above the fire
	local billboard = Instance.new("BillboardGui")
	billboard.Name = "CampfireBillboard"
	billboard.Adornee = fireCore
	billboard.Size = UDim2.fromOffset(310, 62)
	billboard.StudsOffset = Vector3.new(0, 4.6, 0)
	billboard.MaxDistance = 95
	billboard.AlwaysOnTop = false
	billboard.LightInfluence = 0
	billboard.Parent = fireCore

	local titleLabel = Instance.new("TextLabel")
	titleLabel.Name = "Title"
	titleLabel.BackgroundTransparency = 1
	titleLabel.Size = UDim2.new(1, 0, 0.52, 0)
	titleLabel.Position = UDim2.fromScale(0, 0)
	titleLabel.Font = Enum.Font.GothamBold
	titleLabel.Text = "Feu du Crépuscule"
	titleLabel.TextColor3 = Color3.fromRGB(255, 224, 166)
	titleLabel.TextStrokeColor3 = Color3.fromRGB(28, 20, 40)
	titleLabel.TextStrokeTransparency = 0.3
	titleLabel.TextScaled = true
	titleLabel.Parent = billboard

	local subtitleLabel = Instance.new("TextLabel")
	subtitleLabel.Name = "Subtitle"
	subtitleLabel.BackgroundTransparency = 1
	subtitleLabel.Size = UDim2.new(1, 0, 0.46, 0)
	subtitleLabel.Position = UDim2.fromScale(0, 0.54)
	subtitleLabel.Font = Enum.Font.GothamMedium
	subtitleLabel.Text = "Repose-toi 3 s • +15 % Chance • Stardust AFK / 60 s"
	subtitleLabel.TextColor3 = Color3.fromRGB(238, 218, 192)
	subtitleLabel.TextStrokeColor3 = Color3.fromRGB(24, 18, 36)
	subtitleLabel.TextStrokeTransparency = 0.35
	subtitleLabel.TextScaled = true
	subtitleLabel.Parent = billboard

	-- 4 cozy benches arranged around the hearth (diagonal offsets keep cardinal walkways open)
	for i = 1, BENCH_COUNT do
		local angle = math.rad(45 + (i - 1) * 90)
		buildCozyBench(model, i, groundCenter, angle, rayParams)
	end

	return model, groundCenter
end

-- ============================================================================
-- Buff State, Attribute Replication & Player Lifecycle
-- ============================================================================

local function createInactiveRecord(): PlayerCampfireRecord
	return {
		WarmupSeconds = 0,
		Active = false,
		IsCoop = false,
		EndsAt = 0,
		LuckMultiplier = 1.0,
		MutationBonus = 0.0,
	}
end

local function clearBuffFields(record: PlayerCampfireRecord)
	record.Active = false
	record.IsCoop = false
	record.EndsAt = 0
	record.LuckMultiplier = 1.0
	record.MutationBonus = 0.0
end

local function syncPlayerAttributes(player: Player, record: PlayerCampfireRecord)
	player:SetAttribute("CampfireBuffActive", record.Active)
	player:SetAttribute("CampfireBuffIsCoop", record.IsCoop)
	player:SetAttribute("CampfireBuffEndsAt", record.EndsAt)
	player:SetAttribute("CampfireLuckMultiplier", record.LuckMultiplier)
	player:SetAttribute("CampfireMutationBonus", record.MutationBonus)
end

local function initPlayer(player: Player)
	local userId = player.UserId
	local record = playerRecords[userId]
	if not record then
		record = createInactiveRecord()
		playerRecords[userId] = record
	end
	syncPlayerAttributes(player, record)
end

local function isPlayerNearCampfire(player: Player, campfireModel: Model, center: Vector3): boolean
	local character = player.Character
	if not character then
		return false
	end

	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if not humanoid or humanoid.Health <= 0 then
		return false
	end

	local seatPart = humanoid.SeatPart
	if seatPart and seatPart:IsDescendantOf(campfireModel) then
		return true
	end

	local hrp = character:FindFirstChild("HumanoidRootPart")
	if not hrp or not hrp:IsA("BasePart") then
		return false
	end

	return (hrp.Position - center).Magnitude <= CAMPFIRE_RADIUS
end

-- ============================================================================
-- Build Structure, Register Service & Start Buff Loop
-- ============================================================================

local campfireModel, campfireCenter = buildCampfireStructure()

Players.PlayerAdded:Connect(initPlayer)
for _, existingPlayer in ipairs(Players:GetPlayers()) do
	initPlayer(existingPlayer)
end

Players.PlayerRemoving:Connect(function(player: Player)
	playerRecords[player.UserId] = nil
end)

local function getPlayerBuff(player: Player): ServerTypes.CampfireBuffState
	local record = playerRecords[player.UserId]
	if not record or not record.Active then
		return {
			Active = false,
			IsCoop = false,
			EndsAt = 0,
			LuckMultiplier = 1.0,
			MutationBonus = 0.0,
		}
	end

	local now = workspace:GetServerTimeNow()
	if now >= record.EndsAt then
		clearBuffFields(record)
		syncPlayerAttributes(player, record)
		return {
			Active = false,
			IsCoop = false,
			EndsAt = 0,
			LuckMultiplier = 1.0,
			MutationBonus = 0.0,
		}
	end

	return {
		Active = true,
		IsCoop = record.IsCoop,
		EndsAt = record.EndsAt,
		LuckMultiplier = record.LuckMultiplier,
		MutationBonus = record.MutationBonus,
	}
end

local function getCampfireInfo(): (Model?, Vector3, number)
	return campfireModel, campfireCenter, CAMPFIRE_RADIUS
end

local api: ServerTypes.SanctuaryCampfireApi = {
	GetPlayerBuff = getPlayerBuff,
	GetCampfireInfo = getCampfireInfo,
}

Services.Register("SanctuaryCampfire", api)

-- Periodic 1.0s proximity & buff expiration loop
task.spawn(function()
	while true do
		local dt = task.wait(TICK_INTERVAL_SECONDS)
		local now = workspace:GetServerTimeNow()
		local players = Players:GetPlayers()

		local nearbySet: { [number]: boolean } = {}
		local nearbyCount = 0

		for _, player in ipairs(players) do
			if isPlayerNearCampfire(player, campfireModel, campfireCenter) then
				nearbySet[player.UserId] = true
				nearbyCount += 1
			end
		end

		local isCoopNow = nearbyCount >= 2

		for _, player in ipairs(players) do
			local userId = player.UserId
			local record = playerRecords[userId]
			if not record then
				record = createInactiveRecord()
				playerRecords[userId] = record
			end

			local changed = false

			-- Automatic expiration when server time reaches EndsAt
			if record.Active and now >= record.EndsAt then
				clearBuffFields(record)
				changed = true
			end

			if nearbySet[userId] then
				record.WarmupSeconds += dt
				if record.WarmupSeconds >= WARMUP_SECONDS then
					local newEndsAt = now + BUFF_DURATION_SECONDS
					if isCoopNow then
						record.Active = true
						record.IsCoop = true
						record.EndsAt = newEndsAt
						record.LuckMultiplier = COOP_LUCK_MULTIPLIER
						record.MutationBonus = COOP_MUTATION_BONUS
						changed = true
					elseif not (record.Active and record.IsCoop and now < record.EndsAt) then
						-- Solo activation/refresh (does not downgrade an already-earned Co-op buff)
						record.Active = true
						record.IsCoop = false
						record.EndsAt = newEndsAt
						record.LuckMultiplier = SOLO_LUCK_MULTIPLIER
						record.MutationBonus = SOLO_MUTATION_BONUS
						changed = true
					end
				end
			else
				record.WarmupSeconds = 0
			end

			if changed then
				syncPlayerAttributes(player, record)
			end
		end
	end
end)
