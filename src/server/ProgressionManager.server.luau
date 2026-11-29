--!strict
--[[
	ASTREIA - Progression Manager (V2 Phase 4)
	Manages persistent UTC Daily Quests, Codex Index Milestones (25% / 50% / 100%),
	and unlockable/equippable Player Titles.
	ServerScriptService.Server.ProgressionManager
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Types = require(Shared:WaitForChild("Types"))
local Remotes = require(Shared:WaitForChild("Remotes"))

local ServerFolder = assert(script.Parent, "[ASTREIA.ProgressionManager] script.Parent est introuvable.")
local Services = require(ServerFolder:WaitForChild("Services"))
local ServerUtils = require(ServerFolder:WaitForChild("ServerUtils"))
local ServerTypes = require(ServerFolder:WaitForChild("ServerTypes"))
local CodexRewards = require(ServerFolder:WaitForChild("CodexRewards"))
local SecurityGuard = require(ServerFolder:WaitForChild("SecurityGuard"))

-- ============================================================================
-- Dependencies & Remotes
-- ============================================================================

local DataStoreManager: ServerTypes.DataStoreManagerApi = Services.WaitFor("DataStoreManager")

local RequestClaimDailyQuestRemote = Remotes.GetFunction("RequestClaimDailyQuest")
local RequestClaimIndexMilestoneRemote = Remotes.GetFunction("RequestClaimIndexMilestone")
local RequestEquipTitleRemote = Remotes.GetFunction("RequestEquipTitle")

local DailyQuestUpdatedEvent = Remotes.GetEvent("DailyQuestUpdated")
local IndexMilestoneUnlockedEvent = Remotes.GetEvent("IndexMilestoneUnlocked")
local PlayerTitleChangedEvent = Remotes.GetEvent("PlayerTitleChanged")

-- ============================================================================
-- Constants & State
-- ============================================================================

local COOLDOWN_CLAIM_DAILY_QUEST = 0.5
local COOLDOWN_CLAIM_INDEX_MILESTONE = 0.5
local COOLDOWN_EQUIP_TITLE = 0.5

local cooldowns = ServerUtils.CreateCooldownTracker()

-- ============================================================================
-- Helpers: UTC Day Key & Daily Quest Generation
-- ============================================================================

local function getCurrentUtcDayKey(): string
	return tostring(os.date("!%Y-%m-%d"))
end

local function hashDayKey(dayKey: string): number
	local hash = 5381
	for i = 1, #dayKey do
		hash = ((hash * 33) + string.byte(dayKey, i)) % 2147483647
	end
	return hash
end

local function generateDailyQuestsForDay(dayKey: string): Types.PlayerDailyQuestState
	local pool: { Types.DailyQuestConfig } = {}
	for _, questCfg in ipairs(Config.DailyQuests) do
		table.insert(pool, questCfg)
	end

	local dayRng = Random.new(hashDayKey(dayKey))
	for i = #pool, 2, -1 do
		local j = dayRng:NextInteger(1, i)
		pool[i], pool[j] = pool[j], pool[i]
	end

	local targetCount = math.min(Config.Gameplay.DailyQuestsPerDay, #pool)
	local quests: { Types.DailyQuestProgress } = {}
	for i = 1, targetCount do
		local q = pool[i]
		table.insert(quests, {
			QuestId = q.Id,
			Progress = 0,
			Target = q.Target,
			Claimed = false,
		})
	end

	return {
		DayKey = dayKey,
		Quests = quests,
		AllCompletedBonusClaimed = false,
	}
end

local function getDailyQuestConfig(questId: string): Types.DailyQuestConfig?
	return (Config.DailyQuestsById :: { [string]: Types.DailyQuestConfig })[questId]
end

local function getIndexMilestoneConfig(milestoneId: string): Types.IndexMilestoneConfig?
	return (Config.IndexMilestonesById :: { [string]: Types.IndexMilestoneConfig })[milestoneId]
end

local function getTitleConfig(titleId: string): Types.TitleConfig?
	return (Config.TitlesById :: { [string]: Types.TitleConfig })[titleId]
end

local function fireDailyQuestUpdated(
	player: Player,
	dailyQuests: Types.PlayerDailyQuestState,
	newlyCompletedQuestIds: { string }
)
	if player.Parent ~= Players then
		return
	end

	local payload: Types.DailyQuestUpdatedPayload = {
		dailyQuests = ServerUtils.DeepClone(dailyQuests),
		newlyCompletedQuestIds = newlyCompletedQuestIds,
	}
	DailyQuestUpdatedEvent:FireClient(player, payload)
end

-- ============================================================================
-- Public Service API (ServerTypes.ProgressionManagerApi)
-- ============================================================================

local function ensureDailyQuestsUpToDate(player: Player)
	local profile = DataStoreManager.GetProfile(player)
	if not profile then
		return
	end

	local todayKey = getCurrentUtcDayKey()
	local currentDaily = profile.DailyQuests
	local expectedCount = math.min(Config.Gameplay.DailyQuestsPerDay, #Config.DailyQuests)

	if currentDaily ~= nil and currentDaily.DayKey == todayKey and #currentDaily.Quests == expectedCount then
		return
	end

	local updatedDaily: Types.PlayerDailyQuestState? = nil
	local ok = DataStoreManager.MutateProfile(
		player,
		"DailyQuestReset",
		function(p: Types.PlayerProfile): (boolean, Types.ErrorCode?, string?)
			if p.DailyQuests ~= nil and p.DailyQuests.DayKey == todayKey and #p.DailyQuests.Quests == expectedCount then
				return false, nil, nil
			end
			p.DailyQuests = generateDailyQuestsForDay(todayKey)
			updatedDaily = ServerUtils.DeepClone(p.DailyQuests)
			return true, nil, nil
		end
	)

	if ok and updatedDaily ~= nil then
		fireDailyQuestUpdated(player, updatedDaily, {})
	end
end

local function recordDailyEvent(
	player: Player,
	eventType: Types.DailyQuestEventType,
	amount: number?
)
	local delta = if amount ~= nil then math.max(1, math.floor(amount)) else 1
	if delta <= 0 then
		return
	end

	local profile = DataStoreManager.GetProfile(player)
	if not profile then
		return
	end

	-- Ensure daily quests match today's UTC DayKey before evaluating progress
	local todayKey = getCurrentUtcDayKey()
	if profile.DailyQuests == nil or profile.DailyQuests.DayKey ~= todayKey then
		ensureDailyQuestsUpToDate(player)
		profile = DataStoreManager.GetProfile(player)
		if not profile or profile.DailyQuests == nil then
			return
		end
	end

	-- Fast pre-check to avoid unnecessary ProfileUpdated mutations when no quest matches
	local hasEligibleQuest = false
	for _, entry in ipairs(profile.DailyQuests.Quests) do
		local questCfg = getDailyQuestConfig(entry.QuestId)
		if questCfg ~= nil and questCfg.EventType == eventType and not entry.Claimed and entry.Progress < entry.Target then
			hasEligibleQuest = true
			break
		end
	end

	if not hasEligibleQuest then
		return
	end

	local newlyCompleted: { string } = {}
	local updatedDaily: Types.PlayerDailyQuestState? = nil

	local ok = DataStoreManager.MutateProfile(
		player,
		"DailyQuestProgress",
		function(p: Types.PlayerProfile): (boolean, Types.ErrorCode?, string?)
			if p.DailyQuests == nil or p.DailyQuests.DayKey ~= todayKey then
				p.DailyQuests = generateDailyQuestsForDay(todayKey)
			end

			local changed = false
			for _, entry in ipairs(p.DailyQuests.Quests) do
				local questCfg = getDailyQuestConfig(entry.QuestId)
				if questCfg ~= nil and questCfg.EventType == eventType and not entry.Claimed and entry.Progress < entry.Target then
					local previousProgress = entry.Progress
					entry.Progress = math.min(entry.Target, entry.Progress + delta)
					if entry.Progress ~= previousProgress then
						changed = true
						if previousProgress < entry.Target and entry.Progress >= entry.Target then
							table.insert(newlyCompleted, entry.QuestId)
						end
					end
				end
			end

			if not changed then
				return false, nil, nil
			end

			updatedDaily = ServerUtils.DeepClone(p.DailyQuests)
			return true, nil, nil
		end
	)

	if ok and updatedDaily ~= nil then
		fireDailyQuestUpdated(player, updatedDaily, newlyCompleted)
	end
end

local function notifyPossibleIndexUnlock(player: Player, previousDiscoveredCount: number)
	if player.Parent ~= Players then
		return
	end

	local profile = DataStoreManager.GetProfile(player)
	if not profile then
		return
	end

	local discovered = CodexRewards.CountDiscoveredStars(profile)
	if discovered <= previousDiscoveredCount then
		return
	end

	local totalStars = #Config.Stars
	for _, milestone in ipairs(Config.IndexMilestones) do
		if
			previousDiscoveredCount < milestone.RequiredStars
			and discovered >= milestone.RequiredStars
			and not profile.ClaimedIndexMilestones[milestone.Id]
		then
			local payload: Types.IndexMilestoneUnlockedPayload = {
				milestoneId = milestone.Id,
				discoveredCount = discovered,
				totalStars = totalStars,
			}
			IndexMilestoneUnlockedEvent:FireClient(player, payload)
		end
	end
end

local function resetPlayerDailyQuests(player: Player): boolean
	local todayKey = getCurrentUtcDayKey()
	local updatedDaily: Types.PlayerDailyQuestState? = nil

	local ok = DataStoreManager.MutateProfile(
		player,
		"DailyQuestReset",
		function(p: Types.PlayerProfile): (boolean, Types.ErrorCode?, string?)
			p.DailyQuests = generateDailyQuestsForDay(todayKey)
			updatedDaily = ServerUtils.DeepClone(p.DailyQuests)
			return true, nil, nil
		end
	)

	if ok and updatedDaily ~= nil then
		fireDailyQuestUpdated(player, updatedDaily, {})
		return true
	end

	return false
end

local api: ServerTypes.ProgressionManagerApi = {
	RecordDailyEvent = recordDailyEvent,
	NotifyPossibleIndexUnlock = notifyPossibleIndexUnlock,
	ResetPlayerDailyQuests = resetPlayerDailyQuests,
	EnsureDailyQuestsUpToDate = ensureDailyQuestsUpToDate,
}

Services.Register("ProgressionManager", api)

-- ============================================================================
-- RemoteFunction: RequestClaimDailyQuest (NetworkContract F1)
-- ============================================================================

RequestClaimDailyQuestRemote.OnServerInvoke = function(
	player: Player,
	rawPayload: any
): Types.ApiResponse<Types.ClaimDailyQuestResultData>
	if not SecurityGuard.CheckRateLimit(player, "RequestClaimDailyQuest", 12) then
		return SecurityGuard.RateLimitedError()
	end

	if not cooldowns:CheckAndConsume(player.UserId, "RequestClaimDailyQuest", COOLDOWN_CLAIM_DAILY_QUEST) then
		return ServerUtils.Err("ERR_COOLDOWN_ACTIVE", "Merci de patienter un instant avant de réclamer à nouveau.")
	end

	local payloadTbl = SecurityGuard.ValidateTable(rawPayload)
	if not payloadTbl then
		return ServerUtils.Err("ERR_INVALID_PAYLOAD", "Requête de réclamation de quête invalide.")
	end

	local rawQuestId = payloadTbl.questId
	local rawClaimAllBonus = payloadTbl.claimAllBonus

	if rawClaimAllBonus ~= nil and type(rawClaimAllBonus) ~= "boolean" then
		return ServerUtils.Err("ERR_INVALID_PAYLOAD", "Paramètre claimAllBonus invalide.")
	end

	local validatedQuestId: string? = nil
	if rawQuestId ~= nil then
		validatedQuestId = SecurityGuard.ValidateString(rawQuestId, 1, 64)
		if not validatedQuestId then
			return ServerUtils.Err("ERR_INVALID_PAYLOAD", "Identifiant de quête invalide.")
		end
	end

	local claimAllBonus = rawClaimAllBonus == true
	local targetQuestId: string? = nil
	if not claimAllBonus then
		if not validatedQuestId then
			return ServerUtils.Err("ERR_INVALID_PAYLOAD", "Identifiant de quête manquant.")
		end
		targetQuestId = validatedQuestId
	end

	-- Ensure daily quests are synchronized with today's UTC day before attempting a claim
	ensureDailyQuestsUpToDate(player)

	local todayKey = getCurrentUtcDayKey()
	local stardustEarned = 0
	local newStardustTotal = 0
	local updatedDaily: Types.PlayerDailyQuestState? = nil

	local ok, errCode, errMessage = DataStoreManager.MutateProfile(
		player,
		"ClaimDailyQuest",
		function(profile: Types.PlayerProfile): (boolean, Types.ErrorCode?, string?)
			if profile.DailyQuests == nil or profile.DailyQuests.DayKey ~= todayKey then
				return false, "ERR_QUEST_NOT_FOUND", "Les quêtes journalières viennent d'être renouvelées."
			end

			if claimAllBonus then
				if #profile.DailyQuests.Quests == 0 then
					return false, "ERR_QUEST_INCOMPLETE", "Aucune quête journalière disponible."
				end

				for _, entry in ipairs(profile.DailyQuests.Quests) do
					if entry.Progress < entry.Target then
						return false,
							"ERR_QUEST_INCOMPLETE",
							"Termine toutes tes quêtes journalières avant de réclamer le bonus !"
					end
				end

				if profile.DailyQuests.AllCompletedBonusClaimed then
					return false,
						"ERR_QUEST_ALREADY_CLAIMED",
						"Tu as déjà réclamé le bonus journalier aujourd'hui."
				end

				local bonusAmount = Config.Gameplay.DailyAllCompletedBonusStardust
				profile.DailyQuests.AllCompletedBonusClaimed = true
				profile.Stardust += bonusAmount
				profile.Stats.TotalStardustEarned += bonusAmount

				stardustEarned = bonusAmount
				newStardustTotal = profile.Stardust
				updatedDaily = ServerUtils.DeepClone(profile.DailyQuests)
				return true, nil, nil
			else
				local questIdStr = targetQuestId :: string
				local matchedEntry: Types.DailyQuestProgress? = nil
				for _, entry in ipairs(profile.DailyQuests.Quests) do
					if entry.QuestId == questIdStr then
						matchedEntry = entry
						break
					end
				end

				local questCfg = getDailyQuestConfig(questIdStr)
				if matchedEntry == nil or questCfg == nil then
					return false, "ERR_QUEST_NOT_FOUND", "Cette quête ne fait pas partie de tes quêtes du jour."
				end

				if matchedEntry.Progress < matchedEntry.Target then
					return false, "ERR_QUEST_INCOMPLETE", "Cette quête n'est pas encore terminée."
				end

				if matchedEntry.Claimed then
					return false, "ERR_QUEST_ALREADY_CLAIMED", "Tu as déjà réclamé la récompense de cette quête."
				end

				local reward = questCfg.RewardStardust
				matchedEntry.Claimed = true
				profile.Stardust += reward
				profile.Stats.TotalStardustEarned += reward

				stardustEarned = reward
				newStardustTotal = profile.Stardust
				updatedDaily = ServerUtils.DeepClone(profile.DailyQuests)
				return true, nil, nil
			end
		end
	)

	if not ok or updatedDaily == nil then
		return ServerUtils.Err(errCode or "ERR_INTERNAL", errMessage or "Impossible de réclamer cette quête.")
	end

	fireDailyQuestUpdated(player, updatedDaily, {})

	local resultData: Types.ClaimDailyQuestResultData = {
		questId = if claimAllBonus then nil else targetQuestId,
		claimedAllBonus = claimAllBonus,
		stardustEarned = stardustEarned,
		newStardustTotal = newStardustTotal,
		dailyQuests = ServerUtils.DeepClone(updatedDaily),
	}

	return ServerUtils.Ok(resultData)
end

-- ============================================================================
-- RemoteFunction: RequestClaimIndexMilestone (NetworkContract F2)
-- ============================================================================

RequestClaimIndexMilestoneRemote.OnServerInvoke = function(
	player: Player,
	rawPayload: any
): Types.ApiResponse<Types.ClaimIndexMilestoneResultData>
	if not SecurityGuard.CheckRateLimit(player, "RequestClaimIndexMilestone", 12) then
		return SecurityGuard.RateLimitedError()
	end

	if not cooldowns:CheckAndConsume(player.UserId, "RequestClaimIndexMilestone", COOLDOWN_CLAIM_INDEX_MILESTONE) then
		return ServerUtils.Err("ERR_COOLDOWN_ACTIVE", "Merci de patienter un instant avant de réclamer ce palier.")
	end

	local payloadTbl = SecurityGuard.ValidateTable(rawPayload)
	if not payloadTbl then
		return ServerUtils.Err("ERR_INVALID_PAYLOAD", "Requête de palier d'Index invalide.")
	end

	local milestoneId = SecurityGuard.ValidateString(payloadTbl.milestoneId, 1, 64)
	if not milestoneId then
		return ServerUtils.Err("ERR_INVALID_PAYLOAD", "Identifiant de palier invalide.")
	end

	local milestoneCfg = getIndexMilestoneConfig(milestoneId)
	if milestoneCfg == nil then
		return ServerUtils.Err("ERR_MILESTONE_NOT_FOUND", "Ce palier du Codex n'existe pas.")
	end

	local newStardustTotal = 0
	local activeLuckMultiplier = milestoneCfg.LuckMultiplier
	local activeMutationBonus = milestoneCfg.MutationBonus

	local ok, errCode, errMessage = DataStoreManager.MutateProfile(
		player,
		"ClaimIndexMilestone",
		function(profile: Types.PlayerProfile): (boolean, Types.ErrorCode?, string?)
			local discovered = CodexRewards.CountDiscoveredStars(profile)
			if discovered < milestoneCfg.RequiredStars then
				return false,
					"ERR_MILESTONE_LOCKED",
					string.format(
						"Découvre au moins %d étoiles dans le Codex pour débloquer ce palier.",
						milestoneCfg.RequiredStars
					)
			end

			if profile.ClaimedIndexMilestones[milestoneCfg.Id] == true then
				return false, "ERR_MILESTONE_ALREADY_CLAIMED", "Tu as déjà réclamé ce palier du Codex."
			end

			profile.ClaimedIndexMilestones[milestoneCfg.Id] = true
			profile.Stardust += milestoneCfg.RewardStardust
			profile.Stats.TotalStardustEarned += milestoneCfg.RewardStardust
			profile.UnlockedTitles[milestoneCfg.RewardTitleId] = true

			local codexBonus = CodexRewards.GetBonus(profile)
			activeLuckMultiplier = codexBonus.LuckMultiplier
			activeMutationBonus = codexBonus.MutationBonus
			newStardustTotal = profile.Stardust

			return true, nil, nil
		end
	)

	if not ok then
		return ServerUtils.Err(errCode or "ERR_INTERNAL", errMessage or "Impossible de réclamer ce palier du Codex.")
	end

	if milestoneCfg.Id == "Index100" then
		local socialManager = Services.GetOptional("SocialManager") :: ServerTypes.SocialManagerApi?
		if socialManager then
			socialManager.AnnounceIndexComplete(player)
		end
	end

	local resultData: Types.ClaimIndexMilestoneResultData = {
		milestoneId = milestoneCfg.Id,
		stardustEarned = milestoneCfg.RewardStardust,
		unlockedTitleId = milestoneCfg.RewardTitleId,
		newStardustTotal = newStardustTotal,
		luckMultiplier = activeLuckMultiplier,
		mutationBonus = activeMutationBonus,
	}

	return ServerUtils.Ok(resultData)
end

-- ============================================================================
-- RemoteFunction: RequestEquipTitle (NetworkContract F3)
-- ============================================================================

RequestEquipTitleRemote.OnServerInvoke = function(
	player: Player,
	rawPayload: any
): Types.ApiResponse<Types.EquipTitleResultData>
	if not SecurityGuard.CheckRateLimit(player, "RequestEquipTitle", 16) then
		return SecurityGuard.RateLimitedError()
	end

	if not cooldowns:CheckAndConsume(player.UserId, "RequestEquipTitle", COOLDOWN_EQUIP_TITLE) then
		return ServerUtils.Err("ERR_COOLDOWN_ACTIVE", "Merci de patienter un instant avant de changer de titre.")
	end

	local payloadTbl = SecurityGuard.ValidateTable(rawPayload)
	if not payloadTbl then
		return ServerUtils.Err("ERR_INVALID_PAYLOAD", "Requête d'équipement de titre invalide.")
	end

	local rawTitleId = payloadTbl.titleId
	local targetTitleId: Types.TitleId? = nil
	if rawTitleId ~= nil then
		local titleIdStr = SecurityGuard.ValidateString(rawTitleId, 1, 64)
		if not titleIdStr then
			return ServerUtils.Err("ERR_INVALID_PAYLOAD", "Identifiant de titre invalide.")
		end
		local titleCfg = getTitleConfig(titleIdStr)
		if titleCfg == nil then
			return ServerUtils.Err("ERR_INVALID_TITLE", "Ce titre n'existe pas.")
		end
		targetTitleId = titleCfg.Id
	end

	local equippedTitle: Types.TitleId? = nil
	local ok, errCode, errMessage = DataStoreManager.MutateProfile(
		player,
		"EquipTitle",
		function(profile: Types.PlayerProfile): (boolean, Types.ErrorCode?, string?)
			if targetTitleId ~= nil and profile.UnlockedTitles[targetTitleId] ~= true then
				return false, "ERR_NOT_OWNED", "Tu n'as pas encore débloqué ce titre."
			end

			profile.EquippedTitle = targetTitleId
			equippedTitle = targetTitleId
			return true, nil, nil
		end
	)

	if not ok then
		return ServerUtils.Err(errCode or "ERR_INTERNAL", errMessage or "Impossible d'équiper ce titre.")
	end

	local broadcastPayload: Types.PlayerTitleChangedPayload = {
		userId = player.UserId,
		titleId = equippedTitle,
	}
	PlayerTitleChangedEvent:FireAllClients(broadcastPayload)

	local resultData: Types.EquipTitleResultData = {
		equippedTitle = equippedTitle,
	}

	return ServerUtils.Ok(resultData)
end

-- ============================================================================
-- Cleanup
-- ============================================================================

Players.PlayerRemoving:Connect(function(player: Player)
	cooldowns:ClearPlayer(player.UserId)
end)
