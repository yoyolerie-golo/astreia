--!strict
--[[
	ASTREIA - Daily Login 7-Day Streak & Temporary Boosts Manager (V3 Phase 7)
	Manages the 7-day UTC login streak (20h cooldown, 48h streak window, special Day 7),
	temporary Luck & Mutation boosts persisted in profile.ActiveBoosts,
	periodic expiration pruning, replicated Player attributes, and the
	GetDailyLoginState / RequestClaimDailyLogin / ActiveBoostsUpdated remotes.
	ServerScriptService.Server.DailyLoginManager
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Types = require(Shared:WaitForChild("Types"))
local Remotes = require(Shared:WaitForChild("Remotes"))

local ServerFolder = assert(script.Parent, "[ASTREIA.DailyLoginManager] script.Parent est introuvable.")
local Services = require(ServerFolder:WaitForChild("Services"))
local ServerUtils = require(ServerFolder:WaitForChild("ServerUtils"))
local ServerTypes = require(ServerFolder:WaitForChild("ServerTypes"))
local SecurityGuard = require(ServerFolder:WaitForChild("SecurityGuard"))

-- ============================================================================
-- Dependencies & Remotes
-- ============================================================================

local DataStoreManager: ServerTypes.DataStoreManagerApi = Services.WaitFor("DataStoreManager")

local GetDailyLoginStateRemote = Remotes.GetFunction("GetDailyLoginState")
local RequestClaimDailyLoginRemote = Remotes.GetFunction("RequestClaimDailyLogin")
local ActiveBoostsUpdatedEvent = Remotes.GetEvent("ActiveBoostsUpdated")

-- ============================================================================
-- Constants & State
-- ============================================================================

local DAILY_COOLDOWN_SECONDS = Config.Gameplay.DailyLoginCooldownSeconds
local STREAK_WINDOW_SECONDS = Config.Gameplay.DailyLoginStreakWindowSeconds
local MAX_STREAK_DAY = math.max(1, #Config.DailyLoginRewards)

local COOLDOWN_GET_STATE_SECONDS = 1.0
local COOLDOWN_CLAIM_DAILY_SECONDS = 1.0
local RATE_LIMIT_GET_STATE = 10
local RATE_LIMIT_CLAIM_DAILY = 10
local BOOST_PURGE_INTERVAL_SECONDS = 10
local WAIT_PROFILE_TIMEOUT_SECONDS = 10

local cooldowns = ServerUtils.CreateCooldownTracker()

-- ============================================================================
-- Pure Calculation Helpers
-- ============================================================================

local function formatRemainingTime(totalSeconds: number): string
	local secs = math.max(1, math.ceil(totalSeconds))
	local hours = secs // 3600
	local minutes = (secs % 3600) // 60
	local remSecs = secs % 60

	if hours > 0 then
		return string.format("%dh %02dmin", hours, minutes)
	elseif minutes > 0 then
		return string.format("%dmin %02ds", minutes, remSecs)
	end
	return string.format("%ds", remSecs)
end

local function computeDailyLoginState(profile: Types.PlayerProfile, now: number): Types.DailyLoginStateData
	local lastClaimAt = profile.DailyLogin.LastClaimAt
	local storedStreak = math.clamp(profile.DailyLogin.StreakDay, 0, MAX_STREAK_DAY)

	local canClaim = false
	local currentDay = 0
	local nextRewardDay = 1
	local nextClaimAt = 0
	local streakExpiresAt = 0

	if lastClaimAt == 0 then
		canClaim = true
		-- Keep storedStreak when reset via Studio /daily so testers can chain Day 1 -> Day 7;
		-- new players have storedStreak == 0 so currentDay = 0 and nextRewardDay = 1.
		currentDay = storedStreak
		nextRewardDay = if currentDay >= MAX_STREAK_DAY then 1 else (currentDay + 1)
		nextClaimAt = 0
		streakExpiresAt = 0
	else
		local elapsed = now - lastClaimAt
		canClaim = elapsed >= DAILY_COOLDOWN_SECONDS
		local streakExpired = elapsed > STREAK_WINDOW_SECONDS

		if streakExpired then
			currentDay = 0
			nextRewardDay = 1
			streakExpiresAt = 0
		else
			currentDay = storedStreak
			nextRewardDay = if currentDay >= MAX_STREAK_DAY then 1 else (currentDay + 1)
			streakExpiresAt = lastClaimAt + STREAK_WINDOW_SECONDS
		end

		nextClaimAt = if canClaim then 0 else (lastClaimAt + DAILY_COOLDOWN_SECONDS)
	end

	return {
		CurrentDay = currentDay,
		NextRewardDay = nextRewardDay,
		CanClaim = canClaim,
		ClaimedToday = not canClaim,
		NextClaimAt = nextClaimAt,
		StreakExpiresAt = streakExpiresAt,
		TotalClaims = profile.DailyLogin.TotalClaims,
		Rewards = Config.DailyLoginRewards,
	}
end

local function computeBoostSummary(profile: Types.PlayerProfile, now: number): ServerTypes.ActiveBoostSummary
	local luckMultiplier = 1.0
	local mutationBonus = 0.0
	local speedMultiplier = 1.0
	local latestExpiresAt = 0
	local validBoosts: { Types.ActiveBoostEntry } = {}

	for _, entry in ipairs(profile.ActiveBoosts) do
		if entry.ExpiresAt > now then
			local safeLuck = math.max(1.0, entry.LuckMultiplier)
			local safeMut = math.max(0.0, entry.MutationBonus)
			local safeSpeed: number? = nil
			if entry.SpeedMultiplier ~= nil and entry.SpeedMultiplier > 1.0 then
				safeSpeed = math.min(2.5, entry.SpeedMultiplier)
				speedMultiplier *= safeSpeed :: number
			end
			luckMultiplier *= safeLuck
			mutationBonus += safeMut
			if entry.ExpiresAt > latestExpiresAt then
				latestExpiresAt = entry.ExpiresAt
			end
			table.insert(validBoosts, {
				Id = entry.Id,
				Label = entry.Label,
				LuckMultiplier = safeLuck,
				MutationBonus = safeMut,
				ExpiresAt = entry.ExpiresAt,
				SpeedMultiplier = safeSpeed,
			})
		end
	end

	return {
		LuckMultiplier = luckMultiplier,
		MutationBonus = mutationBonus,
		SpeedMultiplier = math.min(2.5, speedMultiplier),
		LatestExpiresAt = latestExpiresAt,
		ActiveBoosts = validBoosts,
	}
end

local function applyPlayerSpeedBoost(player: Player, speedMultiplier: number)
	local character = player.Character
	if not character then
		return
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if not humanoid then
		return
	end

	local baseWalkSpeed = 16 * (tonumber(player:GetAttribute("ConstellationWalkSpeedMultiplier")) or 1)
	if speedMultiplier > 1.0 then
		local walkFactor = math.min(1.25, 1.0 + (speedMultiplier - 1.0) * 0.45)
		humanoid.WalkSpeed = math.floor(baseWalkSpeed * walkFactor + 0.5)
	else
		humanoid.WalkSpeed = baseWalkSpeed
	end
end

local function upsertBoostInProfile(
	profile: Types.PlayerProfile,
	now: number,
	id: string,
	label: string,
	luckMultiplier: number,
	mutationBonus: number,
	durationSeconds: number,
	speedMultiplier: number?
): Types.ActiveBoostEntry
	local safeLuck = math.max(1.0, luckMultiplier)
	local safeMut = math.max(0.0, mutationBonus)
	local safeSpeed: number? = if speedMultiplier ~= nil and speedMultiplier > 1.0
		then math.min(2.5, speedMultiplier)
		else nil
	local safeDuration = math.max(1, math.floor(durationSeconds))

	local cleanBoosts: { Types.ActiveBoostEntry } = {}
	local mergedEntry: Types.ActiveBoostEntry? = nil

	for _, existing in ipairs(profile.ActiveBoosts) do
		if existing.ExpiresAt > now then
			if existing.Id == id and mergedEntry == nil then
				local existingSpeed = existing.SpeedMultiplier or 1.0
				local nextSpeedNum = math.max(existingSpeed, safeSpeed or 1.0)
				local extended: Types.ActiveBoostEntry = {
					Id = id,
					Label = label,
					LuckMultiplier = math.max(existing.LuckMultiplier, safeLuck),
					MutationBonus = math.max(existing.MutationBonus, safeMut),
					ExpiresAt = math.max(existing.ExpiresAt, now) + safeDuration,
					SpeedMultiplier = if nextSpeedNum > 1.0 then nextSpeedNum else nil,
				}
				mergedEntry = extended
				table.insert(cleanBoosts, extended)
			else
				table.insert(cleanBoosts, existing)
			end
		end
	end

	local resultEntry: Types.ActiveBoostEntry
	if mergedEntry ~= nil then
		resultEntry = mergedEntry
	else
		local created: Types.ActiveBoostEntry = {
			Id = id,
			Label = label,
			LuckMultiplier = safeLuck,
			MutationBonus = safeMut,
			ExpiresAt = now + safeDuration,
			SpeedMultiplier = safeSpeed,
		}
		table.insert(cleanBoosts, created)
		resultEntry = created
	end

	profile.ActiveBoosts = cleanBoosts
	return ServerUtils.DeepClone(resultEntry)
end

local function emitActiveBoosts(player: Player, summary: ServerTypes.ActiveBoostSummary)
	if player.Parent ~= Players then
		return
	end

	applyPlayerSpeedBoost(player, summary.SpeedMultiplier)

	local payload: Types.ActiveBoostsUpdatedPayload = {
		activeBoosts = summary.ActiveBoosts,
		combinedLuckMultiplier = summary.LuckMultiplier,
		combinedMutationBonus = summary.MutationBonus,
		combinedSpeedMultiplier = summary.SpeedMultiplier,
	}
	ActiveBoostsUpdatedEvent:FireClient(player, payload)
end

-- ============================================================================
-- Public Service Methods (ServerTypes.DailyLoginManagerApi)
-- ============================================================================

local function getState(player: Player): Types.DailyLoginStateData?
	local profile = DataStoreManager.GetProfile(player)
	if not profile then
		return nil
	end
	return computeDailyLoginState(profile, os.time())
end

local function getActiveBoostMultipliers(player: Player): ServerTypes.ActiveBoostSummary
	local profile = DataStoreManager.GetProfile(player)
	if not profile then
		return {
			LuckMultiplier = 1.0,
			MutationBonus = 0.0,
			SpeedMultiplier = 1.0,
			LatestExpiresAt = 0,
			ActiveBoosts = {},
		}
	end
	return computeBoostSummary(profile, os.time())
end

local function grantTemporaryBoost(
	player: Player,
	id: string,
	label: string,
	luckMultiplier: number,
	mutationBonus: number,
	durationSeconds: number,
	speedMultiplier: number?
): Types.ActiveBoostEntry?
	if player.Parent ~= Players then
		return nil
	end
	if #id == 0 or #label == 0 or not ServerUtils.IsFiniteNumber(durationSeconds) or durationSeconds <= 0 then
		return nil
	end

	local grantedEntry: Types.ActiveBoostEntry? = nil
	local now = os.time()

	local ok = DataStoreManager.MutateProfile(
		player,
		"BoostGranted",
		function(profile: Types.PlayerProfile): (boolean, Types.ErrorCode?, string?)
			grantedEntry = upsertBoostInProfile(
				profile,
				now,
				id,
				label,
				luckMultiplier,
				mutationBonus,
				durationSeconds,
				speedMultiplier
			)
			return true, nil, nil
		end
	)

	if not ok or grantedEntry == nil then
		return nil
	end

	emitActiveBoosts(player, getActiveBoostMultipliers(player))
	return grantedEntry
end

local function claimDaily(player: Player): Types.ApiResponse<Types.ClaimDailyLoginResultData>
	if player.Parent ~= Players then
		return ServerUtils.Err("ERR_PROFILE_NOT_LOADED", "Joueur introuvable.")
	end

	if not SecurityGuard.CheckRateLimit(player, "RequestClaimDailyLogin", RATE_LIMIT_CLAIM_DAILY) then
		return SecurityGuard.RateLimitedError()
	end

	if not cooldowns:CheckAndConsume(player.UserId, "ClaimDailyLogin", COOLDOWN_CLAIM_DAILY_SECONDS) then
		return ServerUtils.Err("ERR_COOLDOWN_ACTIVE", "Merci de patienter un instant avant de réessayer.")
	end

	local now = os.time()
	local claimedDay = 1
	local stardustEarned = 0
	local newStardustTotal = 0
	local unlockedTitleId: Types.TitleId? = nil
	local grantedBoost: Types.ActiveBoostEntry? = nil
	local nextClaimAt = now + DAILY_COOLDOWN_SECONDS
	local isSpecialDay7 = false

	local ok, errCode, errMsg = DataStoreManager.MutateProfile(
		player,
		"DailyReward",
		function(profile: Types.PlayerProfile): (boolean, Types.ErrorCode?, string?)
			local state = computeDailyLoginState(profile, now)
			if not state.CanClaim then
				local remaining = math.max(1, state.NextClaimAt - now)
				return false,
					"ERR_DAILY_NOT_READY",
					string.format(
						"Tu as déjà récupéré ton offrande quotidienne. Reviens dans %s !",
						formatRemainingTime(remaining)
					)
			end

			local targetDay = math.clamp(state.NextRewardDay, 1, MAX_STREAK_DAY)
			local rewardCfg = Config.DailyLoginRewardsByDay[targetDay]
			if not rewardCfg then
				return false, "ERR_INTERNAL", "Configuration de récompense journalière introuvable."
			end

			profile.Stardust += rewardCfg.RewardStardust
			profile.Stats.TotalStardustEarned += rewardCfg.RewardStardust

			if rewardCfg.RewardTitleId ~= nil then
				profile.UnlockedTitles[rewardCfg.RewardTitleId] = true
				unlockedTitleId = rewardCfg.RewardTitleId
			end

			if rewardCfg.RewardBoostDurationSeconds ~= nil and rewardCfg.RewardBoostDurationSeconds > 0 then
				local boostId = string.format("DailyDay%d", targetDay)
				local boostLuck = rewardCfg.RewardBoostLuck or 1.0
				local boostMut = rewardCfg.RewardBoostMutation or 0.0
				grantedBoost = upsertBoostInProfile(
					profile,
					now,
					boostId,
					rewardCfg.DisplayName,
					boostLuck,
					boostMut,
					rewardCfg.RewardBoostDurationSeconds
				)
			end

			profile.DailyLogin.LastClaimAt = now
			profile.DailyLogin.StreakDay = targetDay
			profile.DailyLogin.TotalClaims += 1

			claimedDay = targetDay
			stardustEarned = rewardCfg.RewardStardust
			newStardustTotal = profile.Stardust
			nextClaimAt = now + DAILY_COOLDOWN_SECONDS
			isSpecialDay7 = rewardCfg.IsSpecial == true or targetDay == MAX_STREAK_DAY
			return true, nil, nil
		end
	)

	if not ok then
		return ServerUtils.Err(
			errCode or "ERR_INTERNAL",
			errMsg or "Impossible de récupérer ton offrande quotidienne."
		)
	end

	if grantedBoost ~= nil then
		emitActiveBoosts(player, getActiveBoostMultipliers(player))
	end

	if isSpecialDay7 then
		local socialManager = Services.GetOptional("SocialManager") :: ServerTypes.SocialManagerApi?
		if socialManager then
			local dawnTitle = Config.TitlesById.DawnKeeper
			local accentColor = if dawnTitle then dawnTitle.Color else Color3.fromRGB(255, 164, 198)
			socialManager.AnnounceSystemEvent(
				"WeatherEvent",
				"BÉNÉDICTION DE L'AUBE (JOUR 7)",
				string.format(
					"%s a complété sa série de 7 jours sur Astreia et débloqué Gardien de l'Aube !",
					player.DisplayName
				),
				accentColor
			)
		end
	end

	if RunService:IsStudio() then
		print(string.format(
			"[ASTREIA.DailyLoginManager] %s a réclamé le Jour %d/%d (+%d Stardust, Total: %d, Boost: %s, Titre: %s).",
			player.Name,
			claimedDay,
			MAX_STREAK_DAY,
			stardustEarned,
			newStardustTotal,
			if grantedBoost then grantedBoost.Id else "aucun",
			if unlockedTitleId then tostring(unlockedTitleId) else "aucun"
		))
	end

	local result: Types.ClaimDailyLoginResultData = {
		claimedDay = claimedDay,
		stardustEarned = stardustEarned,
		newStardustTotal = newStardustTotal,
		unlockedTitleId = unlockedTitleId,
		grantedBoost = grantedBoost,
		nextClaimAt = nextClaimAt,
		isSpecialDay7 = isSpecialDay7,
	}

	return ServerUtils.Ok(result)
end

local function resetForStudio(player: Player): boolean
	if not RunService:IsStudio() then
		return false
	end
	if player.Parent ~= Players then
		return false
	end

	local ok = DataStoreManager.MutateProfile(
		player,
		"StudioResetDaily",
		function(profile: Types.PlayerProfile): (boolean, Types.ErrorCode?, string?)
			profile.DailyLogin.LastClaimAt = 0
			return true, nil, nil
		end
	)
	return ok
end

local api: ServerTypes.DailyLoginManagerApi = {
	GetState = getState,
	ClaimDaily = claimDaily,
	ResetForStudio = resetForStudio,
	GrantTemporaryBoost = grantTemporaryBoost,
	GetActiveBoostMultipliers = getActiveBoostMultipliers,
}

Services.Register("DailyLoginManager", api)

-- ============================================================================
-- RemoteFunctions: GetDailyLoginState & RequestClaimDailyLogin
-- ============================================================================

GetDailyLoginStateRemote.OnServerInvoke = function(player: Player): Types.ApiResponse<Types.DailyLoginStateData>
	if not SecurityGuard.CheckRateLimit(player, "GetDailyLoginState", RATE_LIMIT_GET_STATE) then
		return SecurityGuard.RateLimitedError()
	end

	if not cooldowns:CheckAndConsume(player.UserId, "GetDailyLoginState", COOLDOWN_GET_STATE_SECONDS) then
		return ServerUtils.Err("ERR_COOLDOWN_ACTIVE", "Merci de patienter un instant avant de rafraîchir le calendrier.")
	end

	local profile = DataStoreManager.WaitForProfile(player, WAIT_PROFILE_TIMEOUT_SECONDS)
	if not profile then
		return ServerUtils.Err("ERR_PROFILE_NOT_LOADED", "Ton profil stellaire est encore en cours de chargement.")
	end

	return ServerUtils.Ok(computeDailyLoginState(profile, os.time()))
end

RequestClaimDailyLoginRemote.OnServerInvoke = function(
	player: Player
): Types.ApiResponse<Types.ClaimDailyLoginResultData>
	return claimDaily(player)
end

-- ============================================================================
-- Player Lifecycle & Periodic Boost Expiration / Daily Attribute Refresh
-- ============================================================================

local function onPlayerAdded(player: Player)
	player.CharacterAdded:Connect(function()
		task.defer(function()
			local summary = getActiveBoostMultipliers(player)
			if summary.SpeedMultiplier > 1.0 then
				applyPlayerSpeedBoost(player, summary.SpeedMultiplier)
			end
		end)
	end)

	task.spawn(function()
		local profile = DataStoreManager.WaitForProfile(player, WAIT_PROFILE_TIMEOUT_SECONDS + 5)
		if not profile or player.Parent ~= Players then
			return
		end

		local summary = computeBoostSummary(profile, os.time())
		if #summary.ActiveBoosts > 0 then
			emitActiveBoosts(player, summary)
		end
	end)
end

Players.PlayerAdded:Connect(onPlayerAdded)
Players.PlayerRemoving:Connect(function(player: Player)
	cooldowns:ClearPlayer(player.UserId)
end)

for _, existingPlayer in ipairs(Players:GetPlayers()) do
	onPlayerAdded(existingPlayer)
end

task.spawn(function()
	while true do
		task.wait(BOOST_PURGE_INTERVAL_SECONDS)

		local now = os.time()
		for _, player in ipairs(Players:GetPlayers()) do
			local profile = DataStoreManager.GetProfile(player)
			if profile then
				-- Check if any temporary boost has just expired
				local hasExpiredBoost = false
				for _, entry in ipairs(profile.ActiveBoosts) do
					if entry.ExpiresAt <= now then
						hasExpiredBoost = true
						break
					end
				end

				if hasExpiredBoost then
					local purged = DataStoreManager.MutateProfile(
						player,
						"BoostExpired",
						function(mutableProfile: Types.PlayerProfile): (boolean, Types.ErrorCode?, string?)
							local remaining: { Types.ActiveBoostEntry } = {}
							local removedAny = false
							for _, entry in ipairs(mutableProfile.ActiveBoosts) do
								if entry.ExpiresAt > now then
									table.insert(remaining, entry)
								else
									removedAny = true
								end
							end
							if not removedAny then
								return false, nil, nil
							end
							mutableProfile.ActiveBoosts = remaining
							return true, nil, nil
						end
					)

					if purged then
						emitActiveBoosts(player, getActiveBoostMultipliers(player))
					end
				else
					-- Keep DailyRewardReady / DailyStreakDay live for players who stay online past cooldown
					local dailyState = computeDailyLoginState(profile, now)
					local currentAttrReady = player:GetAttribute("DailyRewardReady")
					local currentAttrDay = player:GetAttribute("DailyStreakDay")
					if currentAttrReady ~= dailyState.CanClaim or currentAttrDay ~= dailyState.NextRewardDay then
						DataStoreManager.SyncPlayerAttributes(player, profile)
					end
				end
			end
		end
	end
end)
