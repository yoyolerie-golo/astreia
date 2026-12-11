--!strict
--[[
	ASTREIA - Co-op Celestial Event: Comète d'Astreia (Server-Side)
	Spawns periodic & manually-triggerable comets in Workspace.CelestialEvents
	during special weather events (MeteorShower, AuroraBorealis, BloodMoon).
	Each player can harvest an active comet once via ProximityPrompt for bonus
	Stardust and a Rare+ star with boosted mutation odds.
	ServerScriptService.Server.CometEvent
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Types = require(Shared:WaitForChild("Types"))
local Remotes = require(Shared:WaitForChild("Remotes"))

local ServerFolder = assert(script.Parent, "[ASTREIA.CometEvent] script.Parent est introuvable.")
local Services = require(ServerFolder:WaitForChild("Services"))
local ServerUtils = require(ServerFolder:WaitForChild("ServerUtils"))
local ServerTypes = require(ServerFolder:WaitForChild("ServerTypes"))
local CodexRewards = require(ServerFolder:WaitForChild("CodexRewards"))

-- ============================================================================
-- Dependencies & Remotes
-- ============================================================================

local DataStoreManager: ServerTypes.DataStoreManagerApi = Services.WaitFor("DataStoreManager")
local _StarSpawner: ServerTypes.StarSpawnerApi = Services.WaitFor("StarSpawner")
local WeatherSystem: ServerTypes.WeatherSystemApi = Services.WaitFor("WeatherSystem")

local RareDiscoveryAnnouncedRemote = Remotes.GetEvent("RareDiscoveryAnnounced")

-- ============================================================================
-- Constants & Palettes
-- ============================================================================

local WATCHER_INTERVAL_SECONDS = if RunService:IsStudio() then 25 else 35
local NATURAL_COMET_COOLDOWN_SECONDS = 90
local COMET_DURATION_SECONDS = 60

local COMET_SPAWN_MAX_RADIUS = 28
local COMET_HEIGHT_ABOVE_SURFACE = 4.5
local RAYCAST_START_OFFSET_Y = 80
local RAYCAST_LENGTH = 160
local POSITION_ATTEMPTS = 4

local MAX_HARVEST_DISTANCE = 26
local PROMPT_ACTIVATION_DISTANCE = 18
local PROMPT_HOLD_DURATION = 0.4

local BASE_COMET_STARDUST = 180
local MIN_COMET_RARITY_ORDER = 3 -- Rare+
local LUCK_ORDER_SCALE_FACTOR = 0.45
local COMET_MUTATION_MULTIPLIER = 1.5
local MAX_MUTATION_CHANCE = 0.85

local NATURAL_SPAWN_CHANCE_BY_WEATHER: { [Types.WeatherId]: number? } = {
	MeteorShower = 0.45,
	BloodMoon = 0.45,
	AuroraBorealis = 0.30,
}

type CometPalette = {
	CoreColor: Color3,
	RingColor: Color3,
	AccentColor: Color3,
}

local COMET_PALETTES: { [Types.WeatherId]: CometPalette } = {
	TwilightCalm = {
		CoreColor = Color3.fromRGB(255, 214, 120),
		RingColor = Color3.fromRGB(255, 238, 184),
		AccentColor = Color3.fromRGB(255, 186, 112),
	},
	MeteorShower = {
		CoreColor = Color3.fromRGB(255, 202, 92),
		RingColor = Color3.fromRGB(255, 162, 108),
		AccentColor = Color3.fromRGB(255, 238, 172),
	},
	AuroraBorealis = {
		CoreColor = Color3.fromRGB(92, 240, 230),
		RingColor = Color3.fromRGB(132, 174, 255),
		AccentColor = Color3.fromRGB(178, 255, 242),
	},
	BloodMoon = {
		CoreColor = Color3.fromRGB(255, 92, 178),
		RingColor = Color3.fromRGB(255, 194, 112),
		AccentColor = Color3.fromRGB(255, 146, 208),
	},
}

-- ============================================================================
-- Workspace Folder & Internal State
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

-- Dedicated folder: NEVER place the comet inside Workspace.SpawnedStars
local celestialEventsFolder = ensureWorkspaceFolder("CelestialEvents")

type ActiveCometState = {
	Generation: number,
	Model: Model,
	Core: Part,
	CountdownLabel: TextLabel,
	PromptConnection: RBXScriptConnection,
	Position: Vector3,
	IslandId: Types.IslandId,
	EndsAt: number,
}

local rng = Random.new()
local cometGeneration = 0
local activeComet: ActiveCometState? = nil
local claimedUsers: { [number]: boolean } = {}
local lastNaturalCometAt = -math.huge

-- ============================================================================
-- Helpers: Positioning, RNG & Player Checks
-- ============================================================================

local function getPlayerPosition(player: Player): Vector3?
	local character = player.Character
	if not character then
		return nil
	end

	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if humanoid and humanoid.Health <= 0 then
		return nil
	end

	local hrp = character:FindFirstChild("HumanoidRootPart")
	if not hrp or not hrp:IsA("BasePart") then
		return nil
	end

	return hrp.Position
end

local function computeCometPosition(island: Types.IslandConfig): Vector3
	local excludedInstances: { Instance } = { celestialEventsFolder }
	local spawnedStarsFolder = workspace:FindFirstChild("SpawnedStars")
	if spawnedStarsFolder then
		table.insert(excludedInstances, spawnedStarsFolder)
	end

	for _, player in ipairs(Players:GetPlayers()) do
		if player.Character then
			table.insert(excludedInstances, player.Character)
		end
	end

	local rayParams = RaycastParams.new()
	rayParams.FilterType = Enum.RaycastFilterType.Exclude
	rayParams.FilterDescendantsInstances = excludedInstances

	local maxRadius = math.min(COMET_SPAWN_MAX_RADIUS, island.Radius * 0.8)
	local fallbackPos = Vector3.new(island.Center.X, island.Center.Y + COMET_HEIGHT_ABOVE_SURFACE, island.Center.Z)

	for _ = 1, POSITION_ATTEMPTS do
		local r = math.sqrt(rng:NextNumber()) * maxRadius
		local theta = rng:NextNumber() * math.pi * 2
		local x = island.Center.X + math.cos(theta) * r
		local z = island.Center.Z + math.sin(theta) * r

		local rayOrigin = Vector3.new(x, island.Center.Y + RAYCAST_START_OFFSET_Y, z)
		local rayDirection = Vector3.new(0, -RAYCAST_LENGTH, 0)
		local rayResult = workspace:Raycast(rayOrigin, rayDirection, rayParams)

		if rayResult then
			return Vector3.new(x, rayResult.Position.Y + COMET_HEIGHT_ABOVE_SURFACE, z)
		end

		fallbackPos = Vector3.new(x, island.Center.Y + COMET_HEIGHT_ABOVE_SURFACE, z)
	end

	return fallbackPos
end

local function rollCometStar(
	weather: Types.WeatherState,
	effectiveLuck: number
): (Types.StarConfig, Types.RarityConfig)
	local candidates: { Types.StarConfig } = {}
	local candidateRarities: { Types.RarityConfig } = {}
	local weights: { number } = {}
	local totalWeight = 0

	for _, star in ipairs(Config.Stars) do
		if star.SecretCondition ~= nil then
			continue
		end

		local rarity = Config.RaritiesById[star.Rarity]
		if rarity and rarity.Order >= MIN_COMET_RARITY_ORDER then
			local weight = star.Weight

			if star.PreferredWeather ~= nil and star.PreferredWeather == weather.WeatherId then
				weight *= Config.Gameplay.PreferredWeatherStarWeightMultiplier
			end

			if effectiveLuck > 1.0 then
				weight *= 1 + (effectiveLuck - 1) * (rarity.Order - 2) * LUCK_ORDER_SCALE_FACTOR
			end

			if weight > 0 then
				totalWeight += weight
				table.insert(candidates, star)
				table.insert(candidateRarities, rarity)
				table.insert(weights, weight)
			end
		end
	end

	if #candidates == 0 then
		local fallbackStar = Config.StarsById.AstreiaHeart or Config.Stars[1]
		local fallbackRarity = Config.RaritiesById[fallbackStar.Rarity]
		return fallbackStar, fallbackRarity
	end

	local roll = rng:NextNumber(0, totalWeight)
	local cumulative = 0
	for i = 1, #candidates do
		cumulative += weights[i]
		if roll <= cumulative then
			return candidates[i], candidateRarities[i]
		end
	end

	local lastIndex = #candidates
	return candidates[lastIndex], candidateRarities[lastIndex]
end

local function rollCometMutation(
	weather: Types.WeatherState,
	mutationBonus: number
): Types.MutationId?
	-- Iterate from rarest (Celestial) to most common (Lunar); first hit wins.
	for i = #Config.Mutations, 1, -1 do
		local mutation = Config.Mutations[i]
		local weatherBoost = if mutation.BoostedByWeather == weather.WeatherId
			then Config.Gameplay.WeatherMutationBoostMultiplier
			else 1

		local chance = math.clamp(
			mutation.Chance
				* weather.MutationMultiplier
				* (1 + mutationBonus)
				* weatherBoost
				* COMET_MUTATION_MULTIPLIER,
			0,
			MAX_MUTATION_CHANCE
		)

		if rng:NextNumber() < chance then
			return mutation.Id
		end
	end

	return nil
end

-- ============================================================================
-- Visual Comet Model Construction
-- ============================================================================

local function buildOrbitalRing(parent: Model, centerPos: Vector3, ringColor: Color3)
	local ringRadius = 5.4
	local segmentCount = 16
	local segmentArc = (2 * math.pi * ringRadius) / segmentCount
	local ringTilt = CFrame.new(centerPos) * CFrame.Angles(math.rad(26), math.rad(18), math.rad(-20))

	for i = 1, segmentCount do
		local angle = ((i - 1) / segmentCount) * math.pi * 2
		local localOffset = Vector3.new(math.cos(angle) * ringRadius, 0, math.sin(angle) * ringRadius)
		local nextAngle = (i / segmentCount) * math.pi * 2
		local nextOffset = Vector3.new(math.cos(nextAngle) * ringRadius, 0, math.sin(nextAngle) * ringRadius)
		local midOffset = (localOffset + nextOffset) * 0.5
		local tangent = (nextOffset - localOffset).Unit

		local segment = Instance.new("Part")
		segment.Name = "OrbitalRing_" .. tostring(i)
		segment.Size = Vector3.new(0.32, 0.32, segmentArc * 1.08)
		segment.CFrame = ringTilt * CFrame.lookAt(midOffset, midOffset + tangent)
		segment.Anchored = true
		segment.CanCollide = false
		segment.CanTouch = false
		segment.CanQuery = false
		segment.CastShadow = false
		segment.Material = Enum.Material.Neon
		segment.Color = ringColor
		segment.Transparency = 0.15
		segment.TopSurface = Enum.SurfaceType.Smooth
		segment.BottomSurface = Enum.SurfaceType.Smooth
		segment.Parent = parent
	end
end

local function createCometModel(
	position: Vector3,
	island: Types.IslandConfig,
	weatherId: Types.WeatherId,
	endsAt: number
): (Model, Part, TextLabel, ProximityPrompt)
	local palette = COMET_PALETTES[weatherId] or COMET_PALETTES.TwilightCalm

	local model = Instance.new("Model")
	model.Name = "AstreiaComet"
	model:SetAttribute("IslandId", island.Id)
	model:SetAttribute("WeatherId", weatherId)
	model:SetAttribute("EndsAt", endsAt)

	-- Glowing crystalline core (6x6x6 Neon Ball)
	local core = Instance.new("Part")
	core.Name = "CometCore"
	core.Shape = Enum.PartType.Ball
	core.Size = Vector3.new(6, 6, 6)
	core.Position = position
	core.Anchored = true
	core.CanCollide = false
	core.CanTouch = false
	core.CastShadow = false
	core.Material = Enum.Material.Neon
	core.Color = palette.CoreColor
	core.TopSurface = Enum.SurfaceType.Smooth
	core.BottomSurface = Enum.SurfaceType.Smooth
	core.Parent = model

	model.PrimaryPart = core

	-- Inclined orbital ring around the core
	buildOrbitalRing(model, position, palette.RingColor)

	-- Wide warm/colored PointLight
	local light = Instance.new("PointLight")
	light.Name = "CometLight"
	light.Color = palette.CoreColor
	light.Brightness = 2.6
	light.Range = 36
	light.Parent = core

	-- Discreet stellar sparkle ParticleEmitter
	local emitter = Instance.new("ParticleEmitter")
	emitter.Name = "StellarSparks"
	emitter.Color = ColorSequence.new(palette.CoreColor, palette.AccentColor)
	emitter.LightEmission = 0.85
	emitter.LightInfluence = 0
	emitter.Rate = 14
	emitter.Lifetime = NumberRange.new(1.2, 2.2)
	emitter.Speed = NumberRange.new(1.5, 4.5)
	emitter.SpreadAngle = Vector2.new(180, 180)
	emitter.Drag = 1.5
	emitter.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.35),
		NumberSequenceKeypoint.new(0.6, 0.2),
		NumberSequenceKeypoint.new(1, 0),
	})
	emitter.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.15),
		NumberSequenceKeypoint.new(0.8, 0.5),
		NumberSequenceKeypoint.new(1, 1),
	})
	emitter.Parent = core

	-- Long-range BillboardGui
	local billboard = Instance.new("BillboardGui")
	billboard.Name = "CometBillboard"
	billboard.Adornee = core
	billboard.Size = UDim2.fromOffset(250, 68)
	billboard.StudsOffset = Vector3.new(0, 5.8, 0)
	billboard.MaxDistance = 320
	billboard.AlwaysOnTop = true
	billboard.Parent = core

	local titleLabel = Instance.new("TextLabel")
	titleLabel.Name = "Title"
	titleLabel.BackgroundTransparency = 1
	titleLabel.Size = UDim2.new(1, 0, 0.55, 0)
	titleLabel.Position = UDim2.fromScale(0, 0)
	titleLabel.Font = Enum.Font.GothamBold
	titleLabel.Text = "Comète d'Astreia"
	titleLabel.TextColor3 = Color3.fromRGB(255, 244, 214)
	titleLabel.TextStrokeColor3 = Color3.fromRGB(24, 18, 42)
	titleLabel.TextStrokeTransparency = 0.25
	titleLabel.TextScaled = true
	titleLabel.Parent = billboard

	local countdownLabel = Instance.new("TextLabel")
	countdownLabel.Name = "Countdown"
	countdownLabel.BackgroundTransparency = 1
	countdownLabel.Size = UDim2.new(1, 0, 0.45, 0)
	countdownLabel.Position = UDim2.fromScale(0, 0.55)
	countdownLabel.Font = Enum.Font.GothamMedium
	countdownLabel.Text = string.format("%d s • Récoltable !", COMET_DURATION_SECONDS)
	countdownLabel.TextColor3 = palette.AccentColor
	countdownLabel.TextStrokeColor3 = Color3.fromRGB(20, 14, 34)
	countdownLabel.TextStrokeTransparency = 0.3
	countdownLabel.TextScaled = true
	countdownLabel.Parent = billboard

	-- Co-op ProximityPrompt
	local prompt = Instance.new("ProximityPrompt")
	prompt.Name = "HarvestPrompt"
	prompt.ActionText = "Récolter l'Éclat"
	prompt.ObjectText = "Comète d'Astreia"
	prompt.HoldDuration = PROMPT_HOLD_DURATION
	prompt.MaxActivationDistance = PROMPT_ACTIVATION_DISTANCE
	prompt.RequiresLineOfSight = false
	prompt.Parent = core

	model.Parent = celestialEventsFolder

	return model, core, countdownLabel, prompt
end

-- ============================================================================
-- Co-op Harvest Handling & Lifecycle
-- ============================================================================

local function cleanupActiveComet(expectedGeneration: number?)
	local comet = activeComet
	if not comet then
		return
	end
	if expectedGeneration ~= nil and comet.Generation ~= expectedGeneration then
		return
	end

	activeComet = nil
	table.clear(claimedUsers)

	comet.PromptConnection:Disconnect()
	if comet.Model.Parent then
		comet.Model:Destroy()
	end
end

local function handleCometHarvest(player: Player, expectedGeneration: number)
	local comet = activeComet
	if not comet or comet.Generation ~= expectedGeneration then
		return
	end

	local userId = player.UserId
	if claimedUsers[userId] then
		return
	end

	local playerPos = getPlayerPosition(player)
	if not playerPos or (playerPos - comet.Position).Magnitude > MAX_HARVEST_DISTANCE then
		return
	end

	-- Mark claimed immediately to prevent concurrent double-claims
	claimedUsers[userId] = true

	local weather = WeatherSystem.GetCurrentWeatherState()
	local rareAnnouncement: Types.RareDiscoveryPayload? = nil
	local previousDiscoveredCount = 0

	local ok = DataStoreManager.MutateProfile(
		player,
		"CometHarvest",
		function(profile: Types.PlayerProfile): (boolean, Types.ErrorCode?, string?)
			previousDiscoveredCount = CodexRewards.CountDiscoveredStars(profile)
			local launchBonuses = Services.GetOptional("LaunchBonuses") :: ServerTypes.LaunchBonusesApi?
			local launchStardustMultiplier = if launchBonuses
				then launchBonuses.GetLaunchStardustMultiplier()
				else 1.0
			local groupLuckMultiplier = if launchBonuses
				then launchBonuses.GetGroupLuckMultiplier(player)
				else 1.0
			local goldenHour = Services.GetOptional("GoldenHourManager") :: ServerTypes.GoldenHourManagerApi?
			local goldenHourMultiplier = if goldenHour then goldenHour.GetStardustMultiplier() else 1.0

			local bonusStardust = math.max(
				1,
				math.floor(BASE_COMET_STARDUST * weather.LuckMultiplier * launchStardustMultiplier * goldenHourMultiplier + 0.5)
			)
			profile.Stardust += bonusStardust
			profile.Stats.TotalStardustEarned += bonusStardust

			local monetization = Services.GetOptional("MonetizationManager") :: ServerTypes.MonetizationManagerApi?
			local maxInventory = if monetization
				then monetization.GetEffectiveMaxInventory(player)
				else Config.Gameplay.MaxInventoryStars

			if #profile.StarInventory < maxInventory then
				local equipStats = Config.GetCombinedEquipmentStats(
					profile.Equipment.EquippedNet,
					profile.Equipment.EquippedLantern
				)
				local codexBonus = CodexRewards.GetBonus(profile)
				local campfireLuckMultiplier = 1.0
				local campfireMutationBonus = 0.0
				local campfire = Services.GetOptional("SanctuaryCampfire") :: ServerTypes.SanctuaryCampfireApi?
				if campfire then
					local campfireBuff = campfire.GetPlayerBuff(player)
					if campfireBuff.Active then
						campfireLuckMultiplier = campfireBuff.LuckMultiplier
						campfireMutationBonus = campfireBuff.MutationBonus
					end
				end

				local monetizationLuckMultiplier = if monetization
					then monetization.GetCombinedLuckMultiplier(player)
					else 1.0

				local activeBoostLuckMultiplier = 1.0
				local activeBoostMutationBonus = 0.0
				local dailyLogin = Services.GetOptional("DailyLoginManager") :: ServerTypes.DailyLoginManagerApi?
				if dailyLogin then
					local boost = dailyLogin.GetActiveBoostMultipliers(player)
					activeBoostLuckMultiplier = boost.LuckMultiplier
					activeBoostMutationBonus = boost.MutationBonus
				end

				local effectiveLuck = weather.LuckMultiplier
					* equipStats.LuckMultiplier
					* codexBonus.LuckMultiplier
					* campfireLuckMultiplier
					* monetizationLuckMultiplier
					* activeBoostLuckMultiplier
					* groupLuckMultiplier
				local mutationBonus = equipStats.MutationBonus
					+ codexBonus.MutationBonus
					+ campfireMutationBonus
					+ activeBoostMutationBonus

				local star, rarity = rollCometStar(weather, effectiveLuck)
				local mutationId = rollCometMutation(weather, mutationBonus)
				local stardustValue = Config.CalculateStarStardustValue(star.Id, mutationId, false)

				local entry: Types.CaughtStarEntry = {
					EntryId = ServerUtils.GenerateId(),
					StarId = star.Id,
					MutationId = mutationId,
					StardustValue = stardustValue,
					CaughtAt = os.time(),
					Locked = false,
				}
				table.insert(profile.StarInventory, entry)

				profile.UnlockedAuras[star.Id] = (profile.UnlockedAuras[star.Id] or 0) + 1
				if mutationId ~= nil then
					profile.DiscoveredMutations[mutationId] = (profile.DiscoveredMutations[mutationId] or 0) + 1
				end

				profile.Stats.TotalStarsCaught += 1
				if rarity.Order > profile.Stats.BestRarityOrder then
					profile.Stats.BestRarityOrder = rarity.Order
				end

				if rarity.AnnounceGlobally or mutationId == "Celestial" then
					rareAnnouncement = {
						userId = userId,
						displayName = player.DisplayName,
						starId = star.Id,
						rarity = star.Rarity,
						mutationId = mutationId,
						source = "Catch",
					}
				end
			end

			return true, nil, nil
		end
	)

	if not ok then
		-- Allow retry if profile was temporarily unavailable
		if activeComet and activeComet.Generation == expectedGeneration then
			claimedUsers[userId] = nil
		end
		return
	end

	local auraService = Services.GetOptional("AuraService") :: ServerTypes.AuraServiceApi?
	if auraService then
		auraService.OnCometHarvest(player)
	end

	local questManager = Services.GetOptional("QuestManager") :: ServerTypes.QuestManagerApi?
	if questManager then
		questManager.RecordProgress(player, "CometHarvest", 1)
	end

	local progressionManager = Services.GetOptional("ProgressionManager") :: ServerTypes.ProgressionManagerApi?
	if progressionManager then
		progressionManager.RecordDailyEvent(player, "CometHarvest", 1)
		progressionManager.NotifyPossibleIndexUnlock(player, previousDiscoveredCount)
	end

	if rareAnnouncement ~= nil then
		RareDiscoveryAnnouncedRemote:FireAllClients(rareAnnouncement)

		local socialManager = Services.GetOptional("SocialManager") :: ServerTypes.SocialManagerApi?
		if socialManager then
			socialManager.AnnounceDrop(player, rareAnnouncement.starId, rareAnnouncement.mutationId, "Catch")
		end
	end
end

local function resolveTargetIsland(islandId: Types.IslandId?): Types.IslandConfig?
	if islandId ~= nil then
		return Config.IslandsById[islandId]
	end
	if #Config.Islands == 0 then
		return nil
	end
	return Config.Islands[rng:NextInteger(1, #Config.Islands)]
end

local function spawnComet(islandId: Types.IslandId?): boolean
	if activeComet ~= nil then
		return false
	end

	local island = resolveTargetIsland(islandId)
	if not island then
		return false
	end

	local weather = WeatherSystem.GetCurrentWeatherState()
	local now = workspace:GetServerTimeNow()
	local endsAt = now + COMET_DURATION_SECONDS
	local position = computeCometPosition(island)

	cometGeneration += 1
	local myGeneration = cometGeneration
	table.clear(claimedUsers)

	local model, core, countdownLabel, prompt = createCometModel(position, island, weather.WeatherId, endsAt)
	local palette = COMET_PALETTES[weather.WeatherId] or COMET_PALETTES.TwilightCalm

	local promptConnection = prompt.Triggered:Connect(function(player: Player)
		handleCometHarvest(player, myGeneration)
	end)

	activeComet = {
		Generation = myGeneration,
		Model = model,
		Core = core,
		CountdownLabel = countdownLabel,
		PromptConnection = promptConnection,
		Position = position,
		IslandId = island.Id,
		EndsAt = endsAt,
	}

	local socialManager = Services.GetOptional("SocialManager") :: ServerTypes.SocialManagerApi?
	if socialManager then
		socialManager.AnnounceSystemEvent(
			"CometSpawned",
			"Comète d'Astreia",
			"Une comète céleste vient de tomber sur " .. island.DisplayName .. " !",
			palette.CoreColor
		)
	end

	-- Dynamic countdown & clean dissipation after 60 s
	task.spawn(function()
		while activeComet ~= nil and activeComet.Generation == myGeneration do
			local remaining = math.max(0, math.ceil(endsAt - workspace:GetServerTimeNow()))
			if countdownLabel.Parent then
				countdownLabel.Text = string.format("%d s • Récoltable !", remaining)
			end
			if remaining <= 0 then
				break
			end
			task.wait(1.0)
		end

		cleanupActiveComet(myGeneration)
	end)

	return true
end

local function isCometActive(): boolean
	return activeComet ~= nil
end

-- ============================================================================
-- Service Registration (ServerTypes.CometEventApi)
-- ============================================================================

local api: ServerTypes.CometEventApi = {
	SpawnComet = spawnComet,
	IsCometActive = isCometActive,
}

Services.Register("CometEvent", api)

-- ============================================================================
-- Automatic Special-Weather Watcher Loop
-- ============================================================================

task.spawn(function()
	while true do
		task.wait(WATCHER_INTERVAL_SECONDS)

		if activeComet == nil and (os.clock() - lastNaturalCometAt) >= NATURAL_COMET_COOLDOWN_SECONDS then
			local weather = WeatherSystem.GetCurrentWeatherState()
			local spawnChance = NATURAL_SPAWN_CHANCE_BY_WEATHER[weather.WeatherId]
			if spawnChance ~= nil and rng:NextNumber() < spawnChance then
				if spawnComet(nil) then
					lastNaturalCometAt = os.clock()
				end
			end
		end
	end
end)
