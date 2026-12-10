--!strict
--[[
	ASTREIA - Authoritative Star Spawner Service
	Manages non-destructive placeholder floating islands (for immediate Studio testing),
	weighted star spawning influenced by islands & weather, star lifetimes, reservations,
	and the GetWorldState RemoteFunction.
	ServerScriptService.Server.StarSpawner
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Types = require(Shared:WaitForChild("Types"))
local Remotes = require(Shared:WaitForChild("Remotes"))

local Services = require(script.Parent:WaitForChild("Services"))
local ServerUtils = require(script.Parent:WaitForChild("ServerUtils"))
local ServerTypes = require(script.Parent:WaitForChild("ServerTypes"))
local SecurityGuard = require(script.Parent:WaitForChild("SecurityGuard"))

-- ============================================================================
-- Constants & State
-- ============================================================================

local INITIAL_BURST_STARS = 5
local STAR_HEIGHT_ABOVE_SURFACE = 3.5
local RAYCAST_START_OFFSET_Y = 80
local RAYCAST_LENGTH = 160
local MIN_STAR_SEPARATION = 8
local POSITION_ATTEMPTS = 4
local RESERVATION_TIMEOUT_SECONDS = 30
local EXPIRATION_POLL_INTERVAL = 2.0
local ORPHAN_SWEEP_EVERY_CYCLES = 15
local WORLD_STATE_COOLDOWN_SECONDS = 1.0
local ADMIN_BURST_MIN_COUNT = 1
local ADMIN_BURST_MAX_COUNT = 12
local ADMIN_BURST_MIN_RADIUS = 10
local ADMIN_BURST_MAX_RADIUS = 26
local ADMIN_BURST_SAFETY_OVERFLOW = 12
local SECRET_STAR_PLAYER_RADIUS_MARGIN = 25
local SECRET_STAR_WEIGHT_BOOST = 1.5
local SECRET_ANNOUNCEMENT_COOLDOWN_SECONDS = 45

type StarRecord = {
	data: Types.ActiveStarData,
	anchor: BasePart,
	reservedBy: number?,
	reservedUntil: number?,
}

local rng = Random.new()
local activeStars: { [string]: StarRecord } = {}
local activeStarCount: number = 0
local worldStateCooldowns = ServerUtils.CreateCooldownTracker()
local lastSecretAnnouncementByIsland: { [Types.IslandId]: number } = {}

local spawnRaycastParams = RaycastParams.new()
spawnRaycastParams.FilterType = Enum.RaycastFilterType.Exclude

-- Remotes
local GetWorldStateRemote = Remotes.GetFunction("GetWorldState")
local StarSpawnedRemote = Remotes.GetEvent("StarSpawned")
local StarDespawnedRemote = Remotes.GetEvent("StarDespawned")
local GlobalAnnouncementRemote = Remotes.GetEvent("GlobalAnnouncement")

-- ============================================================================
-- Workspace Folders & Non-Destructive Placeholder Islands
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

local floatingIslandsFolder = ensureWorkspaceFolder("FloatingIslands")
local spawnedStarsFolder = ensureWorkspaceFolder("SpawnedStars")

local ISLAND_VISUAL_THEMES: {
	[Types.IslandId]: {
		TopColor: Color3,
		RimColor: Color3,
		RockColor: Color3,
	},
} = {
	SanctuaryIsle = {
		TopColor = Color3.fromRGB(78, 72, 114),
		RimColor = Color3.fromRGB(168, 206, 255),
		RockColor = Color3.fromRGB(48, 42, 72),
	},
	WhisperingAtoll = {
		TopColor = Color3.fromRGB(64, 92, 122),
		RimColor = Color3.fromRGB(122, 234, 218),
		RockColor = Color3.fromRGB(40, 56, 78),
	},
	CelestialSpire = {
		TopColor = Color3.fromRGB(88, 62, 124),
		RimColor = Color3.fromRGB(224, 168, 255),
		RockColor = Color3.fromRGB(52, 36, 76),
	},
}

local function createHorizontalCylinder(
	name: string,
	centerPosition: Vector3,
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
	-- Cylinder axis is local X; rotating 90 deg around Z aligns local X with world Y
	part.Size = Vector3.new(thickness, diameter, diameter)
	part.CFrame = CFrame.new(centerPosition) * CFrame.Angles(0, 0, math.rad(90))
	part.Anchored = true
	part.CanCollide = canCollide
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	part.Color = color
	part.Material = material
	part.Parent = parent
	return part
end

local function buildPlaceholderIsland(island: Types.IslandConfig, parent: Instance): SpawnLocation?
	local theme = ISLAND_VISUAL_THEMES[island.Id] or ISLAND_VISUAL_THEMES.SanctuaryIsle
	local model = Instance.new("Model")
	model.Name = island.Id
	model.Parent = parent

	local diameter = island.Radius * 2
	local deckThickness = 8

	-- Main walkable deck: top surface sits right at island.Center.Y
	local mainDeck = createHorizontalCylinder(
		"MainDeck",
		Vector3.new(island.Center.X, island.Center.Y - deckThickness * 0.5, island.Center.Z),
		diameter,
		deckThickness,
		theme.TopColor,
		Enum.Material.SmoothPlastic,
		true,
		model
	)
	model.PrimaryPart = mainDeck

	-- Soft crystalline glowing rim hugging the edge of the island
	createHorizontalCylinder(
		"CrystalRim",
		Vector3.new(island.Center.X, island.Center.Y - 1.4, island.Center.Z),
		diameter + 2.6,
		1.4,
		theme.RimColor,
		Enum.Material.Neon,
		false,
		model
	)

	-- Tapered rocky underside for a cozy floating island silhouette
	local rockTiers = {
		{ offsetY = -12, scale = 0.84, thickness = 10 },
		{ offsetY = -22, scale = 0.62, thickness = 12 },
		{ offsetY = -33, scale = 0.36, thickness = 14 },
		{ offsetY = -43, scale = 0.16, thickness = 12 },
	}
	for index, tier in ipairs(rockTiers) do
		createHorizontalCylinder(
			"RockTier" .. tostring(index),
			Vector3.new(island.Center.X, island.Center.Y + tier.offsetY, island.Center.Z),
			diameter * tier.scale,
			tier.thickness,
			theme.RockColor,
			Enum.Material.Slate,
			true,
			model
		)
	end

	-- Discreet central SpawnLocation on SanctuaryIsle for immediate Studio playtesting
	if island.Id == "SanctuaryIsle" then
		local spawnPad = Instance.new("SpawnLocation")
		spawnPad.Name = "SanctuarySpawn"
		spawnPad.Size = Vector3.new(10, 0.8, 10)
		spawnPad.Position = Vector3.new(island.Center.X, island.Center.Y + 0.4, island.Center.Z)
		spawnPad.Anchored = true
		spawnPad.CanCollide = true
		spawnPad.Neutral = true
		spawnPad.Duration = 0
		spawnPad.Material = Enum.Material.SmoothPlastic
		spawnPad.Color = Color3.fromRGB(196, 186, 236)
		spawnPad.Transparency = 0.2
		spawnPad.TopSurface = Enum.SurfaceType.Smooth
		spawnPad.BottomSurface = Enum.SurfaceType.Smooth
		spawnPad.Parent = model

		local spawnLight = Instance.new("PointLight")
		spawnLight.Color = Color3.fromRGB(224, 212, 255)
		spawnLight.Brightness = 0.9
		spawnLight.Range = 22
		spawnLight.Parent = spawnPad

		return spawnPad
	end

	return nil
end

local function buildSteppingStoneBridge(
	bridgeName: string,
	fromIsland: Types.IslandConfig,
	toIsland: Types.IslandConfig,
	accentColor: Color3,
	parent: Instance
)
	local bridgeModel = Instance.new("Model")
	bridgeModel.Name = bridgeName
	bridgeModel.Parent = parent

	local horizVec = Vector3.new(
		toIsland.Center.X - fromIsland.Center.X,
		0,
		toIsland.Center.Z - fromIsland.Center.Z
	)
	if horizVec.Magnitude < 1 then
		return
	end

	local horizDir = horizVec.Unit
	local startEdge = Vector3.new(fromIsland.Center.X, fromIsland.Center.Y, fromIsland.Center.Z)
		+ horizDir * (fromIsland.Radius - 3)
	local endEdge = Vector3.new(toIsland.Center.X, toIsland.Center.Y, toIsland.Center.Z)
		- horizDir * (toIsland.Radius - 3)

	local span = endEdge - startEdge
	local horizSpan = Vector3.new(span.X, 0, span.Z).Magnitude
	local vertSpan = math.abs(span.Y)
	local stoneCount = math.max(6, math.ceil(horizSpan / 8.5), math.ceil(vertSpan / 2.75))

	for i = 1, stoneCount do
		local alpha = i / (stoneCount + 1)
		local stoneCenter = startEdge:Lerp(endEdge, alpha)
		-- Place top surface at stoneCenter.Y
		local stonePos = Vector3.new(stoneCenter.X, stoneCenter.Y - 0.8, stoneCenter.Z)
		local stoneCFrame = CFrame.lookAt(stonePos, stonePos + horizDir)

		local stone = Instance.new("Part")
		stone.Name = "Stone_" .. tostring(i)
		stone.Size = Vector3.new(11, 1.6, 8.5)
		stone.CFrame = stoneCFrame
		stone.Anchored = true
		stone.CanCollide = true
		stone.Material = Enum.Material.SmoothPlastic
		stone.Color = Color3.fromRGB(86, 80, 126)
		stone.TopSurface = Enum.SurfaceType.Smooth
		stone.BottomSurface = Enum.SurfaceType.Smooth
		stone.Parent = bridgeModel

		local glowTrim = Instance.new("Part")
		glowTrim.Name = "Glow_" .. tostring(i)
		glowTrim.Size = Vector3.new(11.5, 0.35, 9.0)
		glowTrim.CFrame = stoneCFrame * CFrame.new(0, -0.85, 0)
		glowTrim.Anchored = true
		glowTrim.CanCollide = false
		glowTrim.Material = Enum.Material.Neon
		glowTrim.Color = accentColor
		glowTrim.Parent = bridgeModel

		if i % 4 == 1 then
			local light = Instance.new("PointLight")
			light.Color = accentColor
			light.Brightness = 0.85
			light.Range = 18
			light.Parent = glowTrim
		end
	end
end

local function tryBuildAstreiaWorld(): SpawnLocation?
	local astreiaWorld = ReplicatedStorage:FindFirstChild("AstreiaWorld")
	if not astreiaWorld then
		return nil
	end

	local lightingModule = astreiaWorld:FindFirstChild("LightingSetup")
	if lightingModule and lightingModule:IsA("ModuleScript") then
		local okLight, errLight = pcall(function()
			local lightingSetup = require(lightingModule) :: any
			if type(lightingSetup) == "table" and type(lightingSetup.Apply) == "function" then
				lightingSetup.Apply()
			end
		end)
		if not okLight then
			warn("[ASTREIA.StarSpawner] Échec LightingSetup.Apply():", tostring(errLight))
		end
	end

	local mapModule = astreiaWorld:FindFirstChild("MapBuilder")
	if not mapModule or not mapModule:IsA("ModuleScript") then
		return nil
	end

	local okMap, errMap = pcall(function()
		local mapBuilder = require(mapModule) :: any
		if type(mapBuilder) == "table" and type(mapBuilder.Build) == "function" then
			mapBuilder.Build()
		end
	end)
	if not okMap then
		warn("[ASTREIA.StarSpawner] Échec MapBuilder.Build():", tostring(errMap))
		return nil
	end

	local foundSpawn = floatingIslandsFolder:FindFirstChildWhichIsA("SpawnLocation", true)
	return if foundSpawn and foundSpawn:IsA("SpawnLocation") then foundSpawn else nil
end

local function ensurePlaceholderIslands(): SpawnLocation?
	-- 100% non-destructive: if Studio already contains custom island geometry, keep it and reuse its SpawnLocation
	if #floatingIslandsFolder:GetChildren() > 0 then
		local existingSpawn = floatingIslandsFolder:FindFirstChildWhichIsA("SpawnLocation", true)
		return if existingSpawn and existingSpawn:IsA("SpawnLocation") then existingSpawn else nil
	end

	-- Prefer Claude Code's stylized 3D archipelago (ReplicatedStorage.AstreiaWorld) when present
	local worldSpawn = tryBuildAstreiaWorld()
	if #floatingIslandsFolder:GetChildren() > 0 then
		return worldSpawn
	end

	-- Fallback: build simple placeholder islands if AstreiaWorld is not present
	for _, child in ipairs(workspace:GetChildren()) do
		if child:IsA("SpawnLocation") and child.Position.Y < 20 then
			child.Enabled = false
		end
	end

	local sanctuarySpawn: SpawnLocation? = nil
	for _, island in ipairs(Config.Islands) do
		local createdSpawn = buildPlaceholderIsland(island, floatingIslandsFolder)
		if createdSpawn then
			sanctuarySpawn = createdSpawn
		end
	end

	local bridgesFolder = Instance.new("Model")
	bridgesFolder.Name = "LuminousBridges"
	bridgesFolder.Parent = floatingIslandsFolder

	local sanctuary = Config.IslandsById.SanctuaryIsle
	local atoll = Config.IslandsById.WhisperingAtoll
	local spire = Config.IslandsById.CelestialSpire

	if sanctuary and atoll then
		buildSteppingStoneBridge(
			"Bridge_SanctuaryToAtoll",
			sanctuary,
			atoll,
			Color3.fromRGB(132, 232, 224),
			bridgesFolder
		)
	end

	if sanctuary and spire then
		buildSteppingStoneBridge(
			"Bridge_SanctuaryToSpire",
			sanctuary,
			spire,
			Color3.fromRGB(218, 168, 255),
			bridgesFolder
		)
	end

	return sanctuarySpawn
end

local function setupPlaceholderPlayerSpawn(sanctuarySpawn: SpawnLocation)
	local sanctuary = Config.IslandsById.SanctuaryIsle
	if not sanctuary then
		return
	end

	local safeCFrame = CFrame.new(sanctuary.Center.X, sanctuary.Center.Y + 5, sanctuary.Center.Z)
	local minSafeY = sanctuary.Center.Y - 12

	local function ensureCharacterOnIsland(character: Model)
		local hrp = character:WaitForChild("HumanoidRootPart", 5)
		if not hrp or not hrp:IsA("BasePart") then
			return
		end

		-- If character spawned on the default Baseplate (Y=0) or underneath the island, lift them up immediately
		task.defer(function()
			if character.Parent and hrp.Parent and hrp.Position.Y < minSafeY then
				character:PivotTo(safeCFrame)
			end
		end)
	end

	local function bindPlayer(player: Player)
		player.RespawnLocation = sanctuarySpawn
		player.CharacterAdded:Connect(ensureCharacterOnIsland)
		if player.Character then
			task.spawn(ensureCharacterOnIsland, player.Character)
		end
	end

	Players.PlayerAdded:Connect(bindPlayer)
	for _, existingPlayer in ipairs(Players:GetPlayers()) do
		bindPlayer(existingPlayer)
	end

	-- Cozy void-fall rescue: gently return players to SanctuaryIsle if they slip off a floating island
	task.spawn(function()
		while true do
			task.wait(1.0)
			for _, player in ipairs(Players:GetPlayers()) do
				local character = player.Character
				local hrp = if character then character:FindFirstChild("HumanoidRootPart") else nil
				if character and hrp and hrp:IsA("BasePart") and hrp.Position.Y < -35 then
					hrp.AssemblyLinearVelocity = Vector3.zero
					character:PivotTo(safeCFrame)
				end
			end
		end
	end)
end

-- ============================================================================
-- Helpers
-- ============================================================================

local function getCurrentWeather(): Types.WeatherState
	local weatherService = Services.GetOptional("WeatherSystem") :: ServerTypes.WeatherSystemApi?
	if weatherService then
		return weatherService.GetCurrentWeatherState()
	end
	return ServerUtils.GetDefaultWeatherState()
end

local function cloneActiveStarData(data: Types.ActiveStarData): Types.ActiveStarData
	return {
		InstanceId = data.InstanceId,
		StarId = data.StarId,
		IslandId = data.IslandId,
		Position = data.Position,
		SpawnedAt = data.SpawnedAt,
		ExpiresAt = data.ExpiresAt,
		IsReserved = data.IsReserved,
	}
end

local function countActiveStars(): number
	return activeStarCount
end

local function findNearestIsland(origin: Vector3): Types.IslandConfig
	local nearest = Config.Islands[1]
	local bestDistance = math.huge
	for _, island in ipairs(Config.Islands) do
		local dist = (island.Center - origin).Magnitude
		if dist < bestDistance then
			bestDistance = dist
			nearest = island
		end
	end
	return nearest
end

local ADMIN_BURST_WEIGHT_BY_ORDER: { [number]: number } = {
	[1] = 10, -- Common
	[2] = 20, -- Uncommon
	[3] = 55, -- Rare
	[4] = 45, -- Epic
	[5] = 28, -- Legendary
	[6] = 8, -- Mythic
}

local function selectAdminBurstStar(weather: Types.WeatherState): Types.StarConfig
	local candidates: { { star: Types.StarConfig, weight: number } } = {}
	local totalWeight = 0

	for _, star in ipairs(Config.Stars) do
		if star.SecretCondition ~= nil then
			continue
		end

		local rarity = Config.RaritiesById[star.Rarity]
		local order = if rarity then rarity.Order else 1
		local weight = ADMIN_BURST_WEIGHT_BY_ORDER[order] or 15

		if star.PreferredWeather ~= nil and star.PreferredWeather == weather.WeatherId then
			weight *= 1.35
		end

		if weight > 0 then
			totalWeight += weight
			table.insert(candidates, { star = star, weight = weight })
		end
	end

	if #candidates == 0 then
		return Config.Stars[1]
	end

	local roll = rng:NextNumber() * totalWeight
	local cumulative = 0
	for _, entry in ipairs(candidates) do
		cumulative += entry.weight
		if roll <= cumulative then
			return entry.star
		end
	end

	return candidates[#candidates].star
end

local function refreshSpawnRaycastFilter()
	local excludedInstances: { Instance } = { spawnedStarsFolder }
	for _, player in ipairs(Players:GetPlayers()) do
		if player.Character then
			table.insert(excludedInstances, player.Character)
		end
	end
	spawnRaycastParams.FilterDescendantsInstances = excludedInstances
end

local function sweepOrphanStarAnchors(): number
	local cleaned = 0
	for _, child in ipairs(spawnedStarsFolder:GetChildren()) do
		local attrId = child:GetAttribute("StarInstanceId")
		local lookupId = if type(attrId) == "string" and attrId ~= "" then attrId else child.Name
		local record = activeStars[lookupId]
		if not record or record.anchor ~= child then
			child:Destroy()
			cleaned += 1
		end
	end
	return cleaned
end

local function getActiveStarsSnapshot(): { Types.ActiveStarData }
	local list: { Types.ActiveStarData } = {}
	for _, record in pairs(activeStars) do
		table.insert(list, cloneActiveStarData(record.data))
	end
	return list
end

local function selectWeightedIsland(): Types.IslandConfig
	local totalWeight = 0
	for _, island in ipairs(Config.Islands) do
		totalWeight += island.SpawnWeight
	end

	local roll = rng:NextNumber() * totalWeight
	local cumulative = 0
	for _, island in ipairs(Config.Islands) do
		cumulative += island.SpawnWeight
		if roll <= cumulative then
			return island
		end
	end

	return Config.Islands[1]
end

local function isAnyPlayerNearIsland(island: Types.IslandConfig): boolean
	local maxDistance = island.Radius + SECRET_STAR_PLAYER_RADIUS_MARGIN
	for _, player in ipairs(Players:GetPlayers()) do
		local character = player.Character
		if character then
			local humanoid = character:FindFirstChildOfClass("Humanoid")
			local hrp = character:FindFirstChild("HumanoidRootPart")
			if hrp and hrp:IsA("BasePart") and (humanoid == nil or humanoid.Health > 0) then
				if (hrp.Position - island.Center).Magnitude <= maxDistance then
					return true
				end
			end
		end
	end
	return false
end

local function announceSecretStarSpawn(starConfig: Types.StarConfig, island: Types.IslandConfig)
	local now = os.clock()
	local lastAt = lastSecretAnnouncementByIsland[island.Id]
	if lastAt ~= nil and (now - lastAt) < SECRET_ANNOUNCEMENT_COOLDOWN_SECONDS then
		return
	end
	lastSecretAnnouncementByIsland[island.Id] = now

	local payload: Types.GlobalAnnouncementPayload = {
		kind = "WeatherEvent",
		title = "Astre Secret",
		message = string.format("Un astre secret vient d'effleurer %s...", island.DisplayName),
		accentColor = starConfig.AuraColor,
		crossServer = false,
	}
	GlobalAnnouncementRemote:FireAllClients(payload)
end

local function selectWeightedStar(island: Types.IslandConfig, weather: Types.WeatherState): Types.StarConfig
	local candidates: { { star: Types.StarConfig, weight: number } } = {}
	local totalWeight = 0

	local ritualLuck = 1.0
	local ritualManager = Services.GetOptional("RitualEventManager") :: ServerTypes.RitualEventManagerApi?
	if ritualManager then
		ritualLuck = ritualManager.GetActiveLuckMultiplier()
	end
	local effectiveWorldLuck = weather.LuckMultiplier * ritualLuck
	local hasPlayerNearIsland: boolean? = nil

	for _, star in ipairs(Config.Stars) do
		local secretCondition = star.SecretCondition
		local isSecretEligible = false

		if secretCondition ~= nil then
			if secretCondition.RequiredIsland ~= island.Id or secretCondition.RequiredWeather ~= weather.WeatherId then
				continue
			end
			if hasPlayerNearIsland == nil then
				hasPlayerNearIsland = isAnyPlayerNearIsland(island)
			end
			if not hasPlayerNearIsland then
				continue
			end
			isSecretEligible = true
		elseif table.find(star.Biomes, island.Id) == nil then
			continue
		end

		local weight = star.Weight
		if isSecretEligible then
			weight *= SECRET_STAR_WEIGHT_BOOST
		end

		if star.PreferredWeather ~= nil and star.PreferredWeather == weather.WeatherId then
			weight *= Config.Gameplay.PreferredWeatherStarWeightMultiplier
		end

		local rarity = Config.RaritiesById[star.Rarity]
		if effectiveWorldLuck > 1.0 and rarity and rarity.Order >= 3 then
			weight *= 1 + (effectiveWorldLuck - 1) * (rarity.Order - 2) * 0.35
		end

		if weight > 0 then
			totalWeight += weight
			table.insert(candidates, { star = star, weight = weight })
		end
	end

	if #candidates == 0 then
		return Config.Stars[1]
	end

	local roll = rng:NextNumber() * totalWeight
	local cumulative = 0
	for _, entry in ipairs(candidates) do
		cumulative += entry.weight
		if roll <= cumulative then
			return entry.star
		end
	end

	return candidates[#candidates].star
end

local function isPositionFarEnough(candidate: Vector3): boolean
	for _, record in pairs(activeStars) do
		if (record.data.Position - candidate).Magnitude < MIN_STAR_SEPARATION then
			return false
		end
	end
	return true
end

local function computeSpawnPosition(island: Types.IslandConfig): Vector3
	refreshSpawnRaycastFilter()

	local chosenPosition = Vector3.new(island.Center.X, island.Center.Y + STAR_HEIGHT_ABOVE_SURFACE, island.Center.Z)

	for _ = 1, POSITION_ATTEMPTS do
		local r = math.sqrt(rng:NextNumber()) * (island.Radius * 0.85)
		local theta = rng:NextNumber() * math.pi * 2
		local x = island.Center.X + math.cos(theta) * r
		local z = island.Center.Z + math.sin(theta) * r

		local rayOrigin = Vector3.new(x, island.Center.Y + RAYCAST_START_OFFSET_Y, z)
		local rayDirection = Vector3.new(0, -RAYCAST_LENGTH, 0)
		local rayResult = workspace:Raycast(rayOrigin, rayDirection, spawnRaycastParams)

		local candidate: Vector3
		if rayResult then
			candidate = Vector3.new(x, rayResult.Position.Y + STAR_HEIGHT_ABOVE_SURFACE, z)
		else
			candidate = Vector3.new(x, island.Center.Y + STAR_HEIGHT_ABOVE_SURFACE, z)
		end

		chosenPosition = candidate
		if isPositionFarEnough(candidate) then
			break
		end
	end

	return chosenPosition
end

local function createStarAnchor(
	instanceId: string,
	starConfig: Types.StarConfig,
	island: Types.IslandConfig,
	position: Vector3,
	expiresAt: number
): Part
	local anchor = Instance.new("Part")
	anchor.Name = instanceId
	anchor.Shape = Enum.PartType.Ball
	anchor.Size = Vector3.new(2.2, 2.2, 2.2)
	anchor.Position = position
	anchor.Anchored = true
	anchor.CanCollide = false
	anchor.CanTouch = false
	anchor.CanQuery = false
	anchor.CastShadow = false
	anchor.Material = Enum.Material.Neon
	anchor.Color = starConfig.AuraColor
	anchor.TopSurface = Enum.SurfaceType.Smooth
	anchor.BottomSurface = Enum.SurfaceType.Smooth

	-- Replicated attributes documented in NetworkContract.md Section 6.2
	anchor:SetAttribute("StarInstanceId", instanceId)
	anchor:SetAttribute("StarId", starConfig.Id)
	anchor:SetAttribute("IslandId", island.Id)
	anchor:SetAttribute("ExpiresAt", expiresAt)
	anchor:SetAttribute("IsReserved", false)

	local pointLight = Instance.new("PointLight")
	pointLight.Name = "StarGlow"
	pointLight.Color = starConfig.AuraColor
	pointLight.Brightness = 1.6
	pointLight.Range = 14
	pointLight.Parent = anchor

	anchor.Parent = spawnedStarsFolder
	return anchor
end

-- ============================================================================
-- Core Spawning, Reservation & Consumption Operations
-- ============================================================================

local function clearReservationIfStale(record: StarRecord, now: number)
	if record.reservedBy ~= nil and record.reservedUntil ~= nil and now >= record.reservedUntil then
		record.reservedBy = nil
		record.reservedUntil = nil
		record.data.IsReserved = false
		if record.anchor.Parent then
			record.anchor:SetAttribute("IsReserved", false)
		end
	end
end

local function consumeStar(
	instanceId: string,
	reason: Types.StarDespawnReason,
	caughtByUserId: number?
): boolean
	local record = activeStars[instanceId]
	if not record then
		return false
	end

	activeStars[instanceId] = nil
	activeStarCount = math.max(0, activeStarCount - 1)

	if record.anchor and record.anchor.Parent then
		record.anchor:Destroy()
	end

	local payload: Types.StarDespawnedPayload = {
		starInstanceId = instanceId,
		reason = reason,
		caughtByUserId = caughtByUserId,
	}
	StarDespawnedRemote:FireAllClients(payload)

	return true
end

local function spawnStarRecord(
	starConfig: Types.StarConfig,
	island: Types.IslandConfig,
	position: Vector3
): Types.ActiveStarData
	local instanceId = ServerUtils.GenerateId()
	local now = workspace:GetServerTimeNow()
	local expiresAt = now + Config.Gameplay.StarLifetimeSeconds

	local anchor = createStarAnchor(instanceId, starConfig, island, position, expiresAt)

	local data: Types.ActiveStarData = {
		InstanceId = instanceId,
		StarId = starConfig.Id,
		IslandId = island.Id,
		Position = position,
		SpawnedAt = now,
		ExpiresAt = expiresAt,
		IsReserved = false,
	}

	activeStars[instanceId] = {
		data = data,
		anchor = anchor,
		reservedBy = nil,
		reservedUntil = nil,
	}
	activeStarCount += 1

	StarSpawnedRemote:FireAllClients(cloneActiveStarData(data))
	return data
end

local function spawnOneStar()
	if activeStarCount >= Config.Gameplay.MaxActiveStars then
		return
	end

	local weather = getCurrentWeather()
	local island = selectWeightedIsland()
	local starConfig = selectWeightedStar(island, weather)
	local position = computeSpawnPosition(island)

	spawnStarRecord(starConfig, island, position)

	if starConfig.SecretCondition ~= nil then
		announceSecretStarSpawn(starConfig, island)
	end
end

local function spawnAdminBurst(origin: Vector3, count: number): number
	if typeof(origin) ~= "Vector3" or not ServerUtils.IsFiniteNumber(count) then
		return 0
	end

	local clampedCount = math.clamp(math.floor(count), ADMIN_BURST_MIN_COUNT, ADMIN_BURST_MAX_COUNT)
	local maxBurstCeiling = Config.Gameplay.MaxActiveStars + ADMIN_BURST_SAFETY_OVERFLOW
	local remainingSlots = maxBurstCeiling - activeStarCount
	if remainingSlots <= 0 then
		return 0
	end

	local targetCount = math.min(clampedCount, remainingSlots)
	local nearestIsland = findNearestIsland(origin)
	local weather = getCurrentWeather()
	refreshSpawnRaycastFilter()

	local baseAngle = rng:NextNumber(0, math.pi * 2)
	local spawned = 0

	for i = 1, targetCount do
		if activeStarCount >= maxBurstCeiling then
			break
		end

		local angle = baseAngle + ((i - 1) / targetCount) * math.pi * 2 + rng:NextNumber(-0.22, 0.22)
		local radius = rng:NextNumber(ADMIN_BURST_MIN_RADIUS, ADMIN_BURST_MAX_RADIUS)
		local x = origin.X + math.cos(angle) * radius
		local z = origin.Z + math.sin(angle) * radius

		local rayOrigin = Vector3.new(x, origin.Y + RAYCAST_START_OFFSET_Y, z)
		local rayDirection = Vector3.new(0, -RAYCAST_LENGTH, 0)
		local rayResult = workspace:Raycast(rayOrigin, rayDirection, spawnRaycastParams)

		local position: Vector3
		if rayResult then
			position = Vector3.new(x, rayResult.Position.Y + STAR_HEIGHT_ABOVE_SURFACE, z)
		else
			position = Vector3.new(x, origin.Y + STAR_HEIGHT_ABOVE_SURFACE, z)
		end

		local starConfig = selectAdminBurstStar(weather)
		spawnStarRecord(starConfig, nearestIsland, position)
		spawned += 1
	end

	return spawned
end

local function forceSpawnSecretStar(starId: Types.StarId, nearPlayer: Player?): boolean
	local starConfig = Config.StarsById[starId]
	if not starConfig or starConfig.SecretCondition == nil then
		return false
	end

	local maxCeiling = Config.Gameplay.MaxActiveStars + ADMIN_BURST_SAFETY_OVERFLOW
	if activeStarCount >= maxCeiling then
		return false
	end

	local requiredIsland = Config.IslandsById[starConfig.SecretCondition.RequiredIsland] or Config.Islands[1]
	local targetIsland = requiredIsland
	local position: Vector3

	local hrp: BasePart? = nil
	if nearPlayer ~= nil and nearPlayer.Character then
		local rootPart = nearPlayer.Character:FindFirstChild("HumanoidRootPart")
		if rootPart and rootPart:IsA("BasePart") then
			hrp = rootPart
		end
	end

	if hrp ~= nil then
		refreshSpawnRaycastFilter()
		local look = hrp.CFrame.LookVector
		local flatDir = Vector3.new(look.X, 0, look.Z)
		if flatDir.Magnitude < 0.01 then
			flatDir = Vector3.new(0, 0, -1)
		else
			flatDir = flatDir.Unit
		end

		local targetXZ = hrp.Position + flatDir * 10
		local rayOrigin = Vector3.new(targetXZ.X, hrp.Position.Y + 24, targetXZ.Z)
		local rayDirection = Vector3.new(0, -64, 0)
		local rayResult = workspace:Raycast(rayOrigin, rayDirection, spawnRaycastParams)

		if rayResult then
			position = Vector3.new(targetXZ.X, rayResult.Position.Y + STAR_HEIGHT_ABOVE_SURFACE, targetXZ.Z)
		else
			position = Vector3.new(targetXZ.X, hrp.Position.Y + 1.5, targetXZ.Z)
		end
		targetIsland = findNearestIsland(position)
	else
		position = computeSpawnPosition(requiredIsland)
	end

	spawnStarRecord(starConfig, targetIsland, position)
	return true
end

-- ============================================================================
-- Service API Registration (ServerTypes.StarSpawnerApi)
-- ============================================================================

local StarSpawnerApi: ServerTypes.StarSpawnerApi = {
	GetActiveStar = function(instanceId: string): Types.ActiveStarData?
		local record = activeStars[instanceId]
		if not record then
			return nil
		end
		clearReservationIfStale(record, workspace:GetServerTimeNow())
		return cloneActiveStarData(record.data)
	end,

	GetActiveStars = function(): { Types.ActiveStarData }
		local now = workspace:GetServerTimeNow()
		for _, record in pairs(activeStars) do
			clearReservationIfStale(record, now)
		end
		return getActiveStarsSnapshot()
	end,

	ReserveStar = function(instanceId: string, userId: number): (boolean, Types.ErrorCode?)
		local record = activeStars[instanceId]
		if not record then
			return false, "ERR_STAR_NOT_FOUND"
		end

		local now = workspace:GetServerTimeNow()
		clearReservationIfStale(record, now)

		if record.reservedBy ~= nil or now >= record.data.ExpiresAt then
			return false, "ERR_STAR_UNAVAILABLE"
		end

		record.reservedBy = userId
		record.reservedUntil = now + RESERVATION_TIMEOUT_SECONDS
		record.data.IsReserved = true
		if record.anchor.Parent then
			record.anchor:SetAttribute("IsReserved", true)
		end

		return true, nil
	end,

	ReleaseStar = function(instanceId: string, userId: number)
		local record = activeStars[instanceId]
		if not record then
			return
		end

		if record.reservedBy == userId or userId == 0 then
			record.reservedBy = nil
			record.reservedUntil = nil
			record.data.IsReserved = false
			if record.anchor.Parent then
				record.anchor:SetAttribute("IsReserved", false)
			end
		end
	end,

	ConsumeStar = consumeStar,
	SpawnAdminBurst = spawnAdminBurst,
	ForceSpawnSecretStar = forceSpawnSecretStar,
	GetActiveStarCount = countActiveStars,
}

-- ============================================================================
-- RemoteFunction: GetWorldState
-- ============================================================================

GetWorldStateRemote.OnServerInvoke = function(player: Player): Types.ApiResponse<Types.WorldStateData>
	if not SecurityGuard.CheckRateLimit(player, "GetWorldState", 10) then
		return SecurityGuard.RateLimitedError()
	end

	if not worldStateCooldowns:CheckAndConsume(player.UserId, "GetWorldState", WORLD_STATE_COOLDOWN_SECONDS) then
		return ServerUtils.Err("ERR_COOLDOWN_ACTIVE", "Veuillez patienter avant de synchroniser l'état du monde.")
	end

	local worldState: Types.WorldStateData = {
		ServerTime = workspace:GetServerTimeNow(),
		Weather = getCurrentWeather(),
		ActiveStars = StarSpawnerApi.GetActiveStars(),
	}

	return ServerUtils.Ok(worldState)
end

Players.PlayerRemoving:Connect(function(player: Player)
	worldStateCooldowns:ClearPlayer(player.UserId)
end)

-- ============================================================================
-- Bootstrap & Background Loops
-- ============================================================================

local placeholderSpawn = ensurePlaceholderIslands()
if placeholderSpawn then
	setupPlaceholderPlayerSpawn(placeholderSpawn)
end
Services.Register("StarSpawner", StarSpawnerApi)

-- Initial burst so the archipelago feels alive right away in Studio testing
task.spawn(function()
	local burstCount = math.min(INITIAL_BURST_STARS, Config.Gameplay.MaxActiveStars)
	for _ = 1, burstCount do
		spawnOneStar()
		task.wait(0.1)
	end

	-- Continuous weather-scaled spawn loop
	while true do
		local weather = getCurrentWeather()
		local spawnRateMult = math.max(0.1, weather.SpawnRateMultiplier)
		local interval = math.max(1.0, Config.Gameplay.BaseSpawnIntervalSeconds / spawnRateMult)
		task.wait(interval)

		if activeStarCount < Config.Gameplay.MaxActiveStars then
			spawnOneStar()
		end
	end
end)

-- Expiration & orphan-anchor janitor loop (every 2 s; orphan folder sweep every 15 cycles ~ 30 s)
task.spawn(function()
	local janitorCycles = 0

	while true do
		task.wait(EXPIRATION_POLL_INTERVAL)
		janitorCycles += 1

		local now = workspace:GetServerTimeNow()
		local expiredIds: { string } = {}

		for instanceId, record in pairs(activeStars) do
			clearReservationIfStale(record, now)
			if record.reservedBy == nil and now >= record.data.ExpiresAt then
				table.insert(expiredIds, instanceId)
			end
		end

		for _, instanceId in ipairs(expiredIds) do
			consumeStar(instanceId, "Expired", nil)
		end

		if janitorCycles >= ORPHAN_SWEEP_EVERY_CYCLES then
			janitorCycles = 0
			local cleanedOrphans = sweepOrphanStarAnchors()
			if cleanedOrphans > 0 then
				warn(string.format(
					"[ASTREIA.StarSpawner] Janitor : %d ancre(s) d'étoile orpheline(s) supprimée(s).",
					cleanedOrphans
				))
			end
		end
	end
end)
