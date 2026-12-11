--!strict
--[[
	ASTREIA - Authoritative Catch Validator & Anti-Cheat
	Validates star catch start/completion/cancellation, distance, timing windows,
	inventory limits, server-side mutation rolls, stardust rewards, and rare announcements.
	ServerScriptService.Server.CatchValidator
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
local CodexRewards = require(script.Parent:WaitForChild("CodexRewards"))
local SecurityGuard = require(script.Parent:WaitForChild("SecurityGuard"))

-- ============================================================================
-- Dependencies & Remotes
-- ============================================================================

local DataStoreManager: ServerTypes.DataStoreManagerApi = Services.WaitFor("DataStoreManager")
local StarSpawner: ServerTypes.StarSpawnerApi = Services.WaitFor("StarSpawner")

local RequestCatchStartRemote = Remotes.GetFunction("RequestCatchStart")
local RequestCatchCompleteRemote = Remotes.GetFunction("RequestCatchComplete")
local CatchCancelledRemote = Remotes.GetEvent("CatchCancelled")
local RareDiscoveryAnnouncedRemote = Remotes.GetEvent("RareDiscoveryAnnounced")

-- ============================================================================
-- Constants & Internal State
-- ============================================================================

local START_RANGE_LATENCY_TOLERANCE = 4
local COMPLETE_RANGE_LATENCY_TOLERANCE = 24
local MIN_DURATION_LATENCY_TOLERANCE = 0.15
local SESSION_JANITOR_INTERVAL_SECONDS = 3.0
local SESSION_JANITOR_EXTRA_GRACE_SECONDS = 5.0
local MAX_MUTATION_CHANCE = 0.85
local CATCH_IMMEDIATE_STARDUST_RATIO = 0.25
local CATCH_COOLDOWN_KEY = "Catch"
local MAX_STREAK_BONUS_LEVEL = 5
local STREAK_MUTATION_BONUS_PER_LEVEL = 0.05
local STREAK_STARDUST_BONUS_PER_LEVEL = 0.04
local STREAK_LUCK_PER_PERFECT = 0.02
local STREAK_LUCK_CAP = 0.20
local STREAK_INACTIVITY_TIMEOUT = 300
local STREAK_INACTIVITY_CHECK_INTERVAL_SECONDS = 15
local STREAK_MILESTONES: { [number]: boolean } = {
	[3] = true,
	[5] = true,
	[10] = true,
}

type ActiveCatchSession = {
	sessionId: string,
	userId: number,
	starInstanceId: string,
	starId: Types.StarId,
	starPosition: Vector3,
	difficulty: number,
	minDuration: number,
	maxDuration: number,
	effectiveCatchBonus: number,
	catchRange: number,
	serverStartTime: number,
}

local rng = Random.new()
local activeSessions: { [number]: ActiveCatchSession } = {}
local perfectStreaks: { [number]: number } = {}
local streakLastCatchAt: { [number]: number } = {}
local catchCooldowns = ServerUtils.CreateCooldownTracker()

-- ============================================================================
-- Helpers
-- ============================================================================

local function computeStreakLuckBonus(streak: number): number
	return math.min(math.max(0, math.floor(streak)) * STREAK_LUCK_PER_PERFECT, STREAK_LUCK_CAP)
end

local function syncStreakAttributes(player: Player, streak: number)
	local sanitizedStreak = math.max(0, math.floor(streak))
	player:SetAttribute("PerfectCatchStreak", sanitizedStreak)
	player:SetAttribute("CatchStreakLuckBonus", computeStreakLuckBonus(sanitizedStreak))
	player:SetAttribute(
		"StreakMutationBonus",
		math.min(sanitizedStreak, MAX_STREAK_BONUS_LEVEL) * STREAK_MUTATION_BONUS_PER_LEVEL
	)
end

local function resetPlayerStreak(player: Player)
	local userId = player.UserId
	perfectStreaks[userId] = 0
	streakLastCatchAt[userId] = nil
	syncStreakAttributes(player, 0)
end

local function initPlayerStreak(player: Player)
	local userId = player.UserId
	local streak = perfectStreaks[userId] or 0
	perfectStreaks[userId] = streak
	syncStreakAttributes(player, streak)
end

local function getPlayerStreak(player: Player): number
	local userId = player.UserId
	local current = perfectStreaks[userId] or 0
	if current > 0 then
		local lastAt = streakLastCatchAt[userId]
		if lastAt ~= nil and (os.clock() - lastAt) > STREAK_INACTIVITY_TIMEOUT then
			resetPlayerStreak(player)
			return 0
		end
	end
	return current
end

local function getPlayerStreakLuckBonus(player: Player): number
	return computeStreakLuckBonus(getPlayerStreak(player))
end

local function setPlayerStreak(player: Player, newStreak: number): (number, number)
	local sanitizedStreak = if ServerUtils.IsFiniteNumber(newStreak)
		then math.max(0, math.floor(newStreak))
		else 0
	local userId = player.UserId
	perfectStreaks[userId] = sanitizedStreak
	if sanitizedStreak > 0 then
		streakLastCatchAt[userId] = os.clock()
	else
		streakLastCatchAt[userId] = nil
	end
	syncStreakAttributes(player, sanitizedStreak)
	return sanitizedStreak, computeStreakLuckBonus(sanitizedStreak)
end

local function getCurrentWeather(): Types.WeatherState
	local weatherService = Services.GetOptional("WeatherSystem") :: ServerTypes.WeatherSystemApi?
	if weatherService then
		return weatherService.GetCurrentWeatherState()
	end
	return ServerUtils.GetDefaultWeatherState()
end

local function getEffectiveMaxInventory(player: Player): number
	local monetization = Services.GetOptional("MonetizationManager") :: ServerTypes.MonetizationManagerApi?
	if monetization then
		return monetization.GetEffectiveMaxInventory(player)
	end
	return Config.Gameplay.MaxInventoryStars
end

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

local function isSessionStale(session: ActiveCatchSession, now: number): boolean
	local elapsed = now - session.serverStartTime
	return elapsed > (session.maxDuration + Config.Gameplay.CatchDurationToleranceSeconds + SESSION_JANITOR_EXTRA_GRACE_SECONDS)
end

local function rollServerMutation(
	weather: Types.WeatherState,
	mutationBonus: number
): Types.MutationId?
	-- Config.Mutations is ordered Lunar -> Astral -> Prismatic -> Celestial.
	-- Iterate from rarest (Celestial) to most common (Lunar); first hit wins.
	for i = #Config.Mutations, 1, -1 do
		local mutation = Config.Mutations[i]
		local weatherBoost = if mutation.BoostedByWeather == weather.WeatherId
			then Config.Gameplay.WeatherMutationBoostMultiplier
			else 1

		local effectiveChance = math.clamp(
			mutation.Chance * weather.MutationMultiplier * (1 + mutationBonus) * weatherBoost,
			0,
			MAX_MUTATION_CHANCE
		)

		if rng:NextNumber() < effectiveChance then
			return mutation.Id
		end
	end

	return nil
end

-- ============================================================================
-- RemoteFunction: RequestCatchStart
-- ============================================================================

RequestCatchStartRemote.OnServerInvoke = function(
	player: Player,
	rawPayload: any
): Types.ApiResponse<Types.CatchSessionData>
	if not SecurityGuard.CheckRateLimit(player, "RequestCatchStart", 12) then
		return SecurityGuard.RateLimitedError()
	end

	local payload = SecurityGuard.ValidateTable(rawPayload)
	if not payload then
		return ServerUtils.Err("ERR_INVALID_PAYLOAD", "Requête de capture invalide.")
	end

	local starInstanceId = SecurityGuard.ValidateString(payload.starInstanceId, 1, 64)
	if not starInstanceId then
		return ServerUtils.Err("ERR_INVALID_PAYLOAD", "Identifiant d'étoile invalide.")
	end

	local profile = DataStoreManager.GetProfile(player)
	if not profile then
		return ServerUtils.Err("ERR_PROFILE_NOT_LOADED", "Ton profil est encore en cours de chargement.")
	end

	local userId = player.UserId
	local now = workspace:GetServerTimeNow()

	-- Check existing catch session (reap immediately if already stale)
	local existingSession = activeSessions[userId]
	if existingSession then
		if isSessionStale(existingSession, now) then
			activeSessions[userId] = nil
			resetPlayerStreak(player)
			StarSpawner.ReleaseStar(existingSession.starInstanceId, userId)
		else
			return ServerUtils.Err("ERR_ALREADY_CATCHING", "Tu es déjà en train de capturer une étoile.")
		end
	end

	-- Explicit cooldown check without consuming before validation passes
	if catchCooldowns:GetRemaining(userId, CATCH_COOLDOWN_KEY, Config.Gameplay.CatchCooldownSeconds) > 0 then
		return ServerUtils.Err("ERR_COOLDOWN_ACTIVE", "Patiente un instant avant de relancer ton filet.")
	end

	if #profile.StarInventory >= getEffectiveMaxInventory(player) then
		return ServerUtils.Err(
			"ERR_INVENTORY_FULL",
			"Ton sac d'étoiles est plein ! Vends des étoiles avant d'en capturer d'autres."
		)
	end

	local star = StarSpawner.GetActiveStar(starInstanceId)
	if not star then
		return ServerUtils.Err("ERR_STAR_NOT_FOUND", "Cette étoile n'existe plus.")
	end

	if star.IsReserved or now >= star.ExpiresAt then
		return ServerUtils.Err("ERR_STAR_UNAVAILABLE", "Un autre veilleur capture déjà cette étoile.")
	end

	local starCfg = Config.StarsById[star.StarId]
	if not starCfg then
		return ServerUtils.Err("ERR_INTERNAL", "Configuration d'étoile introuvable.")
	end

	local equipStats = Config.GetCombinedEquipmentStats(
		profile.Equipment.EquippedNet,
		profile.Equipment.EquippedLantern
	)

	local playerPos = getPlayerPosition(player)
	if not playerPos then
		return ServerUtils.Err("ERR_OUT_OF_RANGE", "Impossible de localiser ton personnage près de l'étoile.")
	end

	local distance = (playerPos - star.Position).Magnitude
	if distance > (equipStats.CatchRange + START_RANGE_LATENCY_TOLERANCE) then
		return ServerUtils.Err("ERR_OUT_OF_RANGE", "Approche-toi davantage de l'étoile pour lancer ton filet.")
	end

	-- Atomically reserve the star on the server
	local reserved, reserveErr = StarSpawner.ReserveStar(starInstanceId, userId)
	if not reserved then
		if reserveErr == "ERR_STAR_NOT_FOUND" then
			return ServerUtils.Err("ERR_STAR_NOT_FOUND", "Cette étoile vient de disparaître.")
		end
		return ServerUtils.Err("ERR_STAR_UNAVAILABLE", "Un autre veilleur capture déjà cette étoile.")
	end

	local sessionId = ServerUtils.GenerateId()
	local serverStartTime = workspace:GetServerTimeNow()
	local boostSpeedMult = 1.0
	local dailyLoginMgr = Services.GetOptional("DailyLoginManager") :: ServerTypes.DailyLoginManagerApi?
	if dailyLoginMgr then
		boostSpeedMult = math.clamp(dailyLoginMgr.GetActiveBoostMultipliers(player).SpeedMultiplier, 1.0, 2.5)
	end
	local effectiveSpeedMultiplier = math.clamp(
		math.max(1.0, equipStats.CatchSpeedMultiplier) * boostSpeedMult,
		1.0,
		3.0
	)
	local effectiveMinDuration = math.max(
		1.0,
		starCfg.MinCatchDuration / effectiveSpeedMultiplier
	)

	local session: ActiveCatchSession = {
		sessionId = sessionId,
		userId = userId,
		starInstanceId = starInstanceId,
		starId = star.StarId,
		starPosition = star.Position,
		difficulty = starCfg.CatchDifficulty,
		minDuration = effectiveMinDuration,
		maxDuration = starCfg.MaxCatchDuration,
		effectiveCatchBonus = equipStats.CatchBonus,
		catchRange = equipStats.CatchRange,
		serverStartTime = serverStartTime,
	}
	activeSessions[userId] = session

	local sessionData: Types.CatchSessionData = {
		sessionId = sessionId,
		starInstanceId = starInstanceId,
		starId = star.StarId,
		difficulty = starCfg.CatchDifficulty,
		minDuration = effectiveMinDuration,
		maxDuration = starCfg.MaxCatchDuration,
		effectiveCatchBonus = equipStats.CatchBonus,
		serverStartTime = serverStartTime,
		timingZoneBonus = equipStats.TimingZoneBonus,
		catchSpeedMultiplier = effectiveSpeedMultiplier,
		equippedNet = profile.Equipment.EquippedNet,
		equippedLantern = profile.Equipment.EquippedLantern,
	}

	return ServerUtils.Ok(sessionData)
end

-- ============================================================================
-- RemoteFunction: RequestCatchComplete
-- ============================================================================

RequestCatchCompleteRemote.OnServerInvoke = function(
	player: Player,
	rawPayload: any
): Types.ApiResponse<Types.CatchResultData>
	if not SecurityGuard.CheckRateLimit(player, "RequestCatchComplete", 12) then
		return SecurityGuard.RateLimitedError()
	end

	local payload = SecurityGuard.ValidateTable(rawPayload)
	if not payload then
		return ServerUtils.Err("ERR_INVALID_PAYLOAD", "Données de fin de capture invalides.")
	end

	local sessionId = SecurityGuard.ValidateString(payload.sessionId, 1, 64)
	local success = payload.success
	local accuracy = payload.accuracy

	if not sessionId or type(success) ~= "boolean" or type(accuracy) ~= "number" then
		return ServerUtils.Err("ERR_INVALID_PAYLOAD", "Format de fin de capture invalide.")
	end

	if not ServerUtils.IsFiniteNumber(accuracy) or accuracy < 0 or accuracy > 1 then
		SecurityGuard.RecordSuspiciousActivity(player, "CatchComplete:ERR_INVALID_ACCURACY")
		return ServerUtils.Err("ERR_INVALID_ACCURACY", "Précision de capture invalide.")
	end

	local userId = player.UserId
	local session = activeSessions[userId]
	if not session or session.sessionId ~= sessionId then
		return ServerUtils.Err("ERR_SESSION_NOT_FOUND", "Session de capture introuvable ou expirée.")
	end

	-- Remove active session and trigger catch cooldown immediately
	activeSessions[userId] = nil
	catchCooldowns:CheckAndConsume(userId, CATCH_COOLDOWN_KEY, 0)

	-- Failed mini-game: release star cleanly and reset perfect catch streak
	if not success then
		resetPlayerStreak(player)
		StarSpawner.ReleaseStar(session.starInstanceId, userId)
		local currentProfile = DataStoreManager.GetProfile(player)
		local currentStardust = if currentProfile then currentProfile.Stardust else 0

		local failResult: Types.CatchResultData = {
			caught = false,
			starId = session.starId,
			mutationId = nil,
			stardustEarned = 0,
			entry = nil,
			isNewDiscovery = false,
			perfectBonusApplied = false,
			newStardustTotal = currentStardust,
			streak = 0,
			streakLuckBonus = 0,
			streakTierUp = false,
		}
		return ServerUtils.Ok(failResult)
	end

	-- Anti-cheat timing window verification
	local now = workspace:GetServerTimeNow()
	local elapsed = now - session.serverStartTime

	if elapsed < (session.minDuration - MIN_DURATION_LATENCY_TOLERANCE) then
		SecurityGuard.RecordSuspiciousActivity(player, "CatchComplete:ERR_INVALID_DURATION")
		StarSpawner.ReleaseStar(session.starInstanceId, userId)
		return ServerUtils.Err("ERR_INVALID_DURATION", "Durée de capture invalide.")
	end

	if elapsed > (session.maxDuration + Config.Gameplay.CatchDurationToleranceSeconds) then
		resetPlayerStreak(player)
		StarSpawner.ReleaseStar(session.starInstanceId, userId)
		return ServerUtils.Err("ERR_SESSION_EXPIRED", "L'étoile s'est envolée avant la fin de la capture.")
	end

	-- Anti-teleport distance verification
	local playerPos = getPlayerPosition(player)
	if not playerPos or (playerPos - session.starPosition).Magnitude > (session.catchRange + COMPLETE_RANGE_LATENCY_TOLERANCE) then
		SecurityGuard.RecordSuspiciousActivity(player, "CatchComplete:OutOfRangeTeleport")
		StarSpawner.ReleaseStar(session.starInstanceId, userId)
		return ServerUtils.Err("ERR_OUT_OF_RANGE", "Tu t'es trop éloigné de l'étoile pendant la capture.")
	end

	-- Pre-check profile & inventory space before consuming the world star
	local currentProfile = DataStoreManager.GetProfile(player)
	if not currentProfile then
		StarSpawner.ReleaseStar(session.starInstanceId, userId)
		return ServerUtils.Err("ERR_PROFILE_NOT_LOADED", "Ton profil n'est pas disponible.")
	end

	if #currentProfile.StarInventory >= getEffectiveMaxInventory(player) then
		StarSpawner.ReleaseStar(session.starInstanceId, userId)
		return ServerUtils.Err(
			"ERR_INVENTORY_FULL",
			"Ton sac d'étoiles est plein ! Vends des étoiles avant d'en capturer d'autres."
		)
	end

	local starCfg = Config.StarsById[session.starId]
	local rarityCfg = if starCfg then Config.RaritiesById[starCfg.Rarity] else nil
	if not starCfg or not rarityCfg then
		StarSpawner.ReleaseStar(session.starInstanceId, userId)
		return ServerUtils.Err("ERR_INTERNAL", "Configuration d'étoile invalide.")
	end

	-- Atomically consume the star from the world
	local consumed = StarSpawner.ConsumeStar(session.starInstanceId, "Caught", userId)
	if not consumed then
		return ServerUtils.Err("ERR_STAR_UNAVAILABLE", "Cette étoile n'est plus disponible.")
	end

	-- Authoritative server-side mutation roll & stardust computation
	local weather = getCurrentWeather()
	local equipStats = Config.GetCombinedEquipmentStats(
		currentProfile.Equipment.EquippedNet,
		currentProfile.Equipment.EquippedLantern
	)
	local codexBonus = CodexRewards.GetBonus(currentProfile)
	local constBonus = CodexRewards.GetConstellationBonus(currentProfile)

	-- Inactivity timeout check before computing the new streak
	local nowClock = os.clock()
	local lastCatchAt = streakLastCatchAt[userId]
	if lastCatchAt ~= nil and (nowClock - lastCatchAt) > STREAK_INACTIVITY_TIMEOUT then
		perfectStreaks[userId] = 0
		streakLastCatchAt[userId] = nil
	end

	local perfectBonusApplied = accuracy >= Config.Gameplay.PerfectAccuracyThreshold
	local currentStreak = perfectStreaks[userId] or 0
	local nextStreak = if perfectBonusApplied then currentStreak + 1 else 0
	local streakLuckBonus = computeStreakLuckBonus(nextStreak)
	local streakTierUp = perfectBonusApplied and (STREAK_MILESTONES[nextStreak] == true)
	local effectiveStreakLevel = math.min(nextStreak, MAX_STREAK_BONUS_LEVEL)
	local streakMutationBonus = effectiveStreakLevel * STREAK_MUTATION_BONUS_PER_LEVEL
	local streakStardustMultiplier = 1 + effectiveStreakLevel * STREAK_STARDUST_BONUS_PER_LEVEL

	local campfireMutationBonus = 0.0
	local campfire = Services.GetOptional("SanctuaryCampfire") :: ServerTypes.SanctuaryCampfireApi?
	if campfire then
		local campfireBuff = campfire.GetPlayerBuff(player)
		if campfireBuff.Active then
			campfireMutationBonus = campfireBuff.MutationBonus
		end
	end

	local activeBoostMutationBonus = 0.0
	local dailyLogin = Services.GetOptional("DailyLoginManager") :: ServerTypes.DailyLoginManagerApi?
	if dailyLogin then
		local boost = dailyLogin.GetActiveBoostMultipliers(player)
		activeBoostMutationBonus = boost.MutationBonus
	end

	local mutationId = rollServerMutation(
		weather,
		equipStats.MutationBonus
			+ codexBonus.MutationBonus
			+ constBonus.MutationBonus
			+ streakMutationBonus
			+ streakLuckBonus
			+ campfireMutationBonus
			+ activeBoostMutationBonus
	)
	local launchBonuses = Services.GetOptional("LaunchBonuses") :: ServerTypes.LaunchBonusesApi?
	local launchStardustMultiplier = if launchBonuses then launchBonuses.GetLaunchStardustMultiplier() else 1.0
	local goldenHour = Services.GetOptional("GoldenHourManager") :: ServerTypes.GoldenHourManagerApi?
	local goldenHourMultiplier = if goldenHour then goldenHour.GetStardustMultiplier() else 1.0
	local auraServiceForBonus = Services.GetOptional("AuraService") :: ServerTypes.AuraServiceApi?
	local auraStardustMultiplier = if auraServiceForBonus then auraServiceForBonus.GetCatchStardustMultiplier(player) else 1.0

	local stardustValue = Config.CalculateStarStardustValue(session.starId, mutationId, perfectBonusApplied)
	local baseCatchStardust = math.max(1, math.floor(stardustValue * CATCH_IMMEDIATE_STARDUST_RATIO + 0.5))
	local baseStardustEarned = math.max(
		1,
		math.floor(
			baseCatchStardust
				* streakStardustMultiplier
				* launchStardustMultiplier
				* goldenHourMultiplier
				* constBonus.StardustMultiplier
				* auraStardustMultiplier
				+ 0.5
		)
	)
	local stardustEarned = baseStardustEarned

	local entry: Types.CaughtStarEntry = {
		EntryId = ServerUtils.GenerateId(),
		StarId = session.starId,
		MutationId = mutationId,
		StardustValue = stardustValue,
		CaughtAt = os.time(),
		Locked = false,
	}

	local previousDiscoveredCount = CodexRewards.CountDiscoveredStars(currentProfile)
	local isNewDiscovery = false
	local newStardustTotal = currentProfile.Stardust

	local mutated, mutateErrCode, mutateErrMsg = DataStoreManager.MutateProfile(
		player,
		"CatchComplete",
		function(profile: Types.PlayerProfile): (boolean, Types.ErrorCode?, string?)
			if #profile.StarInventory >= getEffectiveMaxInventory(player) then
				return false,
					"ERR_INVENTORY_FULL",
					"Ton sac d'étoiles est plein ! Vends des étoiles avant d'en capturer d'autres."
			end

			table.insert(profile.StarInventory, entry)

			local previousCount = profile.UnlockedAuras[session.starId]
			isNewDiscovery = previousCount == nil
			profile.UnlockedAuras[session.starId] = (previousCount or 0) + 1

			if mutationId then
				profile.DiscoveredMutations[mutationId] = (profile.DiscoveredMutations[mutationId] or 0) + 1
			end

			local earnedForCatch = baseStardustEarned
			if isNewDiscovery then
				earnedForCatch += CodexRewards.GetFirstDiscoveryStardustBonus(session.starId)
				CodexRewards.SyncPlayerAttributes(player, profile)
			end
			stardustEarned = earnedForCatch

			profile.Stardust += earnedForCatch
			profile.Stats.TotalStardustEarned += earnedForCatch
			profile.Stats.TotalStarsCaught += 1
			if rarityCfg.Order > profile.Stats.BestRarityOrder then
				profile.Stats.BestRarityOrder = rarityCfg.Order
			end

			newStardustTotal = profile.Stardust
			return true, nil, nil
		end
	)

	if not mutated then
		return ServerUtils.Err(
			mutateErrCode or "ERR_INTERNAL",
			mutateErrMsg or "Une perturbation stellaire a empêché l'enregistrement de ta capture."
		)
	end

	local auraService = Services.GetOptional("AuraService") :: ServerTypes.AuraServiceApi?
	if auraService then
		auraService.OnCatch(player, session.starId, weather.WeatherId)
	end

	perfectStreaks[userId] = nextStreak
	if nextStreak > 0 then
		streakLastCatchAt[userId] = nowClock
	else
		streakLastCatchAt[userId] = nil
	end
	syncStreakAttributes(player, nextStreak)

	local afkZone = Services.GetOptional("AfkZoneManager") :: ServerTypes.AfkZoneManagerApi?
	if afkZone then
		afkZone.ResetSessionCapOnActivePlay(player)
	end

	local ritualManager = Services.GetOptional("RitualEventManager") :: ServerTypes.RitualEventManagerApi?
	if ritualManager then
		ritualManager.RecordServerCatch(player, 1)
	end

	local questManager = Services.GetOptional("QuestManager") :: ServerTypes.QuestManagerApi?
	if questManager then
		questManager.RecordProgress(player, "Catch", 1)
		if perfectBonusApplied then
			questManager.RecordProgress(player, "PerfectCatch", 1)
		end
	end

	local progressionManager = Services.GetOptional("ProgressionManager") :: ServerTypes.ProgressionManagerApi?
	if progressionManager then
		progressionManager.RecordDailyEvent(player, "Catch", 1)
		if perfectBonusApplied then
			progressionManager.RecordDailyEvent(player, "PerfectCatch", 1)
		end
		if rarityCfg.Order >= 3 then
			progressionManager.RecordDailyEvent(player, "CatchRarePlus", 1)
		end
		if mutationId ~= nil then
			progressionManager.RecordDailyEvent(player, "CatchMutated", 1)
		end
		progressionManager.NotifyPossibleIndexUnlock(player, previousDiscoveredCount)
	end

	-- Broadcast global discovery banner for Legendary, Mythic, or Celestial mutation
	if rarityCfg.AnnounceGlobally or mutationId == "Celestial" then
		local announcement: Types.RareDiscoveryPayload = {
			userId = userId,
			displayName = player.DisplayName,
			starId = session.starId,
			rarity = starCfg.Rarity,
			mutationId = mutationId,
			source = "Catch",
		}
		RareDiscoveryAnnouncedRemote:FireAllClients(announcement)

		local socialManager = Services.GetOptional("SocialManager") :: ServerTypes.SocialManagerApi?
		if socialManager then
			socialManager.AnnounceDrop(player, session.starId, mutationId, "Catch")
		end
	end

	local resultData: Types.CatchResultData = {
		caught = true,
		starId = session.starId,
		mutationId = mutationId,
		stardustEarned = stardustEarned,
		entry = ServerUtils.DeepClone(entry),
		isNewDiscovery = isNewDiscovery,
		perfectBonusApplied = perfectBonusApplied,
		newStardustTotal = newStardustTotal,
		streak = nextStreak,
		streakLuckBonus = streakLuckBonus,
		streakTierUp = streakTierUp,
	}

	return ServerUtils.Ok(resultData)
end

-- ============================================================================
-- RemoteEvent: CatchCancelled (Client -> Server)
-- ============================================================================

CatchCancelledRemote.OnServerEvent:Connect(function(player: Player, rawPayload: any)
	if not SecurityGuard.CheckRateLimit(player, "CatchCancelled", 15) then
		return
	end

	local payload = SecurityGuard.ValidateTable(rawPayload)
	if not payload then
		return
	end

	local sessionId = SecurityGuard.ValidateString(payload.sessionId, 1, 64)
	if not sessionId then
		return
	end

	local userId = player.UserId
	local session = activeSessions[userId]
	if session and session.sessionId == sessionId then
		activeSessions[userId] = nil
		resetPlayerStreak(player)
		StarSpawner.ReleaseStar(session.starInstanceId, userId)
	end
end)

-- ============================================================================
-- Service Registration
-- ============================================================================

local CatchValidatorApi: ServerTypes.CatchValidatorApi = {
	GetPlayerStreak = getPlayerStreak,
	GetPlayerStreakLuckBonus = getPlayerStreakLuckBonus,
	SetPlayerStreak = setPlayerStreak,
}

Services.Register("CatchValidator", CatchValidatorApi)

-- ============================================================================
-- Lifecycle: PlayerAdded, PlayerRemoving & Periodic Session/Streak Janitors
-- ============================================================================

Players.PlayerAdded:Connect(initPlayerStreak)

for _, existingPlayer in ipairs(Players:GetPlayers()) do
	initPlayerStreak(existingPlayer)
end

Players.PlayerRemoving:Connect(function(player: Player)
	local userId = player.UserId
	local session = activeSessions[userId]
	if session then
		activeSessions[userId] = nil
		StarSpawner.ReleaseStar(session.starInstanceId, userId)
	end
	perfectStreaks[userId] = nil
	streakLastCatchAt[userId] = nil
	catchCooldowns:ClearPlayer(userId)
end)

task.spawn(function()
	while true do
		task.wait(SESSION_JANITOR_INTERVAL_SECONDS)

		local now = workspace:GetServerTimeNow()
		local expiredSessions: { ActiveCatchSession } = {}

		for userId, session in pairs(activeSessions) do
			if isSessionStale(session, now) then
				table.insert(expiredSessions, session)
				activeSessions[userId] = nil
			end
		end

		for _, session in ipairs(expiredSessions) do
			local timedOutPlayer = Players:GetPlayerByUserId(session.userId)
			if timedOutPlayer then
				resetPlayerStreak(timedOutPlayer)
			else
				perfectStreaks[session.userId] = 0
				streakLastCatchAt[session.userId] = nil
			end
			StarSpawner.ReleaseStar(session.starInstanceId, session.userId)
		end
	end
end)

task.spawn(function()
	while true do
		task.wait(STREAK_INACTIVITY_CHECK_INTERVAL_SECONDS)

		local nowClock = os.clock()
		for _, player in ipairs(Players:GetPlayers()) do
			local userId = player.UserId
			if (perfectStreaks[userId] or 0) > 0 then
				local lastCatchAt = streakLastCatchAt[userId] or 0
				if (nowClock - lastCatchAt) > STREAK_INACTIVITY_TIMEOUT then
					resetPlayerStreak(player)
				end
			end
		end
	end
end)
