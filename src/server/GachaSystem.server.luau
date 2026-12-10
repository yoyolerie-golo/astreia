--!strict
--[[
	ASTREIA - Authoritative Gacha & Aura Roll System
	Handles RequestGachaRoll (x1 / x10), server-side weighted RNG with weather & equipment luck,
	soft pity (50 = Epic+), hard pity (200 = Legendary+), server-side mutation rolls,
	duplicate aura Stardust refunds, and global rare discovery broadcasts.
	ServerScriptService.Server.GachaSystem
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Types = require(Shared:WaitForChild("Types"))
local Remotes = require(Shared:WaitForChild("Remotes"))

local ServerFolder = assert(script.Parent, "[ASTREIA.GachaSystem] script.Parent est introuvable.")
local Services = require(ServerFolder:WaitForChild("Services"))
local ServerUtils = require(ServerFolder:WaitForChild("ServerUtils"))
local ServerTypes = require(ServerFolder:WaitForChild("ServerTypes"))
local CodexRewards = require(ServerFolder:WaitForChild("CodexRewards"))
local SecurityGuard = require(ServerFolder:WaitForChild("SecurityGuard"))

-- ============================================================================
-- Dependencies & Remotes
-- ============================================================================

local DataStoreManager: ServerTypes.DataStoreManagerApi = Services.WaitFor("DataStoreManager")

local RequestGachaRollRemote = Remotes.GetFunction("RequestGachaRoll")
local RareDiscoveryAnnouncedRemote = Remotes.GetEvent("RareDiscoveryAnnounced")

-- ============================================================================
-- Constants & State
-- ============================================================================

local COOLDOWN_KEY_ROLL = "GachaRoll"
local HARD_PITY_MIN_RARITY_ORDER = 5 -- Legendary+
local SOFT_PITY_MIN_RARITY_ORDER = 4 -- Epic+
local LUCK_MIN_RARITY_ORDER = 3 -- Rare+
local LUCK_ORDER_SCALE_FACTOR = 0.45
local MAX_MUTATION_CHANCE = 0.85

local rng = Random.new()
local cooldowns = ServerUtils.CreateCooldownTracker()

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

local function rollWeightedStar(
	minRarityOrder: number,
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
		if rarity and rarity.Order >= minRarityOrder then
			local weight = star.Weight

			if star.PreferredWeather ~= nil and star.PreferredWeather == weather.WeatherId then
				weight *= Config.Gameplay.PreferredWeatherStarWeightMultiplier
			end

			if effectiveLuck > 1.0 and rarity.Order >= LUCK_MIN_RARITY_ORDER then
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

	-- Safety fallback (should never happen with valid Config.Stars; always non-secret)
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

		local chance = math.clamp(
			mutation.Chance * weather.MutationMultiplier * (1 + mutationBonus) * weatherBoost,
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
-- RemoteFunction: RequestGachaRoll (NetworkContract C1)
-- ============================================================================

RequestGachaRollRemote.OnServerInvoke = function(
	player: Player,
	rawPayload: any
): Types.ApiResponse<Types.GachaRollData>
	if not SecurityGuard.CheckRateLimit(player, "RequestGachaRoll", 12) then
		return SecurityGuard.RateLimitedError()
	end

	if type(rawPayload) ~= "table" then
		return ServerUtils.Err("ERR_INVALID_PAYLOAD", "Requête de tirage stellaire invalide.")
	end

	local payload = rawPayload :: { [any]: any }
	local rawCount = payload.count

	if
		type(rawCount) ~= "number"
		or not ServerUtils.IsFiniteNumber(rawCount)
		or math.floor(rawCount) ~= rawCount
		or (rawCount ~= 1 and rawCount ~= Config.Gacha.MultiRollCount)
	then
		return ServerUtils.Err("ERR_INVALID_COUNT", "Le nombre de tirages doit être 1 ou 10.")
	end

	local count = rawCount :: number

	if not cooldowns:CheckAndConsume(player.UserId, COOLDOWN_KEY_ROLL, Config.Gacha.RollCooldownSeconds) then
		return ServerUtils.Err("ERR_COOLDOWN_ACTIVE", "Patiente un instant avant de lancer un nouveau tirage.")
	end

	local cost = if count == Config.Gacha.MultiRollCount
		then Config.Gacha.MultiRollCost
		else Config.Gacha.SingleRollCost

	local results: { Types.GachaRollOutcome } = {}
	local rareAnnouncements: { Types.RareDiscoveryPayload } = {}
	local totalRefunded = 0
	local newStardustTotal = 0
	local finalPityCounter = 0
	local finalHardPityCounter = 0
	local previousDiscoveredCount = 0

	local ok, errCode, errMessage = DataStoreManager.MutateProfile(
		player,
		"GachaRoll",
		function(profile: Types.PlayerProfile): (boolean, Types.ErrorCode?, string?)
			if profile.Stardust < cost then
				return false,
					"ERR_INSUFFICIENT_STARDUST",
					"Tu n'as pas assez de Stardust pour effectuer ce tirage."
			end

			previousDiscoveredCount = CodexRewards.CountDiscoveredStars(profile)
			profile.Stardust -= cost

			local equipStats = Config.GetCombinedEquipmentStats(
				profile.Equipment.EquippedNet,
				profile.Equipment.EquippedLantern
			)
			local weather = getCurrentWeather()
			local codexBonus = CodexRewards.GetBonus(profile)
			local constBonus = CodexRewards.GetConstellationBonus(profile)
			local effectiveLuck = weather.LuckMultiplier * equipStats.LuckMultiplier * codexBonus.LuckMultiplier
			effectiveLuck *= constBonus.LuckMultiplier
			local mutationBonus = equipStats.MutationBonus + codexBonus.MutationBonus + constBonus.MutationBonus

			local campfire = Services.GetOptional("SanctuaryCampfire") :: ServerTypes.SanctuaryCampfireApi?
			if campfire then
				local campfireBuff = campfire.GetPlayerBuff(player)
				effectiveLuck *= campfireBuff.LuckMultiplier
				mutationBonus += campfireBuff.MutationBonus
			end

			local monetization = Services.GetOptional("MonetizationManager") :: ServerTypes.MonetizationManagerApi?
			if monetization then
				effectiveLuck *= monetization.GetCombinedLuckMultiplier(player)
			end

			local dailyLogin = Services.GetOptional("DailyLoginManager") :: ServerTypes.DailyLoginManagerApi?
			if dailyLogin then
				local boost = dailyLogin.GetActiveBoostMultipliers(player)
				effectiveLuck *= boost.LuckMultiplier
				mutationBonus += boost.MutationBonus
			end

			local launchBonuses = Services.GetOptional("LaunchBonuses") :: ServerTypes.LaunchBonusesApi?
			if launchBonuses then
				effectiveLuck *= launchBonuses.GetGroupLuckMultiplier(player)
			end

			local ritualManager = Services.GetOptional("RitualEventManager") :: ServerTypes.RitualEventManagerApi?
			if ritualManager then
				effectiveLuck *= ritualManager.GetActiveLuckMultiplier()
			end

			local catchValidator = Services.GetOptional("CatchValidator") :: ServerTypes.CatchValidatorApi?
			if catchValidator then
				local streakLuckBonus = catchValidator.GetPlayerStreakLuckBonus(player)
				if streakLuckBonus > 0 then
					effectiveLuck *= (1 + streakLuckBonus)
				end
			end

			for _ = 1, count do
				profile.PityCounter += 1
				profile.HardPityCounter += 1
				profile.Stats.TotalGachaRolls += 1

				local triggeredPity = false
				local triggeredHardPity = false
				local minRarityOrder = 1

				if profile.HardPityCounter >= Config.Gacha.HardPityThreshold then
					triggeredHardPity = true
					minRarityOrder = HARD_PITY_MIN_RARITY_ORDER
					profile.HardPityCounter = 0
					profile.PityCounter = 0
				elseif profile.PityCounter >= Config.Gacha.PityThreshold then
					triggeredPity = true
					minRarityOrder = SOFT_PITY_MIN_RARITY_ORDER
					profile.PityCounter = 0
				end

				local star, rarity = rollWeightedStar(minRarityOrder, weather, effectiveLuck)

				-- Natural pity reset if a high rarity was rolled
				if rarity.Order >= HARD_PITY_MIN_RARITY_ORDER then
					profile.HardPityCounter = 0
					profile.PityCounter = 0
				elseif rarity.Order >= SOFT_PITY_MIN_RARITY_ORDER then
					profile.PityCounter = 0
				end

				local mutationId = rollServerMutation(weather, mutationBonus)

				local previousCount = profile.UnlockedAuras[star.Id]
				local isNewAura = previousCount == nil
				profile.UnlockedAuras[star.Id] = (previousCount or 0) + 1

				local duplicateRefund = 0
				if not isNewAura then
					duplicateRefund = math.max(
						1,
						math.floor(star.BaseStardust * Config.Gacha.DuplicateAuraStardustRefundRatio + 0.5)
					)
					profile.Stardust += duplicateRefund
					profile.Stats.TotalStardustEarned += duplicateRefund
					totalRefunded += duplicateRefund
				end

				if mutationId ~= nil then
					profile.DiscoveredMutations[mutationId] = (profile.DiscoveredMutations[mutationId] or 0) + 1
				end

				if rarity.Order > profile.Stats.BestRarityOrder then
					profile.Stats.BestRarityOrder = rarity.Order
				end

				local outcome: Types.GachaRollOutcome = {
					starId = star.Id,
					rarity = star.Rarity,
					mutationId = mutationId,
					isNewAura = isNewAura,
					triggeredPity = triggeredPity,
					triggeredHardPity = triggeredHardPity,
					duplicateRefundStardust = duplicateRefund,
				}
				table.insert(results, outcome)

				if rarity.AnnounceGlobally or mutationId == "Celestial" then
					local announcement: Types.RareDiscoveryPayload = {
						userId = player.UserId,
						displayName = player.DisplayName,
						starId = star.Id,
						rarity = star.Rarity,
						mutationId = mutationId,
						source = "Gacha",
					}
					table.insert(rareAnnouncements, announcement)
				end
			end

			newStardustTotal = profile.Stardust
			finalPityCounter = profile.PityCounter
			finalHardPityCounter = profile.HardPityCounter
			return true, nil, nil
		end
	)

	if not ok then
		return ServerUtils.Err(
			errCode or "ERR_INTERNAL",
			errMessage or "Une perturbation stellaire a interrompu le tirage."
		)
	end

	local questManager = Services.GetOptional("QuestManager") :: ServerTypes.QuestManagerApi?
	if questManager then
		questManager.RecordProgress(player, "GachaRoll", count)
		local latestProfile = DataStoreManager.GetProfile(player)
		if latestProfile then
			newStardustTotal = latestProfile.Stardust
		end
	end

	local progressionManager = Services.GetOptional("ProgressionManager") :: ServerTypes.ProgressionManagerApi?
	if progressionManager then
		progressionManager.RecordDailyEvent(player, "GachaRoll", count)
		progressionManager.NotifyPossibleIndexUnlock(player, previousDiscoveredCount)
	end

	local socialManager = Services.GetOptional("SocialManager") :: ServerTypes.SocialManagerApi?
	for _, announcement in ipairs(rareAnnouncements) do
		RareDiscoveryAnnouncedRemote:FireAllClients(announcement)
		if socialManager then
			socialManager.AnnounceDrop(player, announcement.starId, announcement.mutationId, "Gacha")
		end
	end

	local gachaRollData: Types.GachaRollData = {
		results = results,
		stardustSpent = cost,
		stardustRefunded = totalRefunded,
		newStardustTotal = newStardustTotal,
		pityCounter = finalPityCounter,
		hardPityCounter = finalHardPityCounter,
	}

	return ServerUtils.Ok(gachaRollData)
end

-- ============================================================================
-- Cleanup
-- ============================================================================

Players.PlayerRemoving:Connect(function(player: Player)
	cooldowns:ClearPlayer(player.UserId)
end)
