--!strict
--[[
	ASTREIA - DataStore & Player Profile Manager
	Handles DataStore persistence (ASTREIA_PlayerData_v1) with session locking,
	exponential backoff retries, graceful Studio/offline memory fallback,
	lossless schema v1/v2 -> v3 migration & sanitization, periodic autosave,
	BindToClose flush, replicated Player attributes, and profile/inventory remotes.
	ServerScriptService.Server.DataStoreManager
]]

local DataStoreService = game:GetService("DataStoreService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Types = require(Shared:WaitForChild("Types"))
local Remotes = require(Shared:WaitForChild("Remotes"))
-- Isolated: a broken AuraConfig must never stop profiles from loading or saving.
local auraConfigLoaded, AuraConfigOrError = pcall(require, Shared:WaitForChild("AuraConfig"))
local celestialAurasById: { [string]: { Enabled: boolean } }? = if auraConfigLoaded then AuraConfigOrError.AurasById else nil
if not auraConfigLoaded then
	warn("[ASTREIA.DataStoreManager] AuraConfig indisponible : " .. tostring(AuraConfigOrError))
end

local ServerFolder = assert(script.Parent, "[ASTREIA.DataStoreManager] script.Parent est introuvable.")
local Services = require(ServerFolder:WaitForChild("Services"))
local ServerUtils = require(ServerFolder:WaitForChild("ServerUtils"))
local ServerTypes = require(ServerFolder:WaitForChild("ServerTypes"))
local CodexRewards = require(ServerFolder:WaitForChild("CodexRewards"))
local SecurityGuard = require(ServerFolder:WaitForChild("SecurityGuard"))

-- ============================================================================
-- Constants
-- ============================================================================

local DATASTORE_NAME = "ASTREIA_PlayerData_v1"
local SERVER_JOB_ID: string = if game.JobId ~= "" then game.JobId else "Studio"
local LOCK_EXPIRY_SECONDS = 300
local RETRY_BACKOFF_SECONDS: { number } = { 0.5, 1.5, 3.0 }
local DEFAULT_WAIT_PROFILE_TIMEOUT = 10
local BIND_TO_CLOSE_TIMEOUT_SECONDS = 25
local BIND_TO_CLOSE_STUDIO_TIMEOUT_SECONDS = 5
local AUTOSAVE_MIN_UPDATE_ASYNC_BUDGET = 5
local RETRY_WORKER_INTERVAL_SECONDS = 10
local RETRY_MIN_UPDATE_ASYNC_BUDGET = 3

local COOLDOWN_GET_PROFILE = 1.0
local COOLDOWN_EQUIP_AURA = 0.5
local COOLDOWN_SELL_STARS = 0.5
local COOLDOWN_TOGGLE_LOCK = 0.25

-- ============================================================================
-- Internal Types
-- ============================================================================

type SessionLock = {
	JobId: string,
	UpdatedAt: number,
}

type DataStoreEnvelope = {
	Profile: Types.PlayerProfile,
	_Lock: SessionLock?,
}

type PlayerSession = {
	UserId: number,
	Player: Player,
	Profile: Types.PlayerProfile,
	Dirty: boolean,
	MutationVersion: number,
	Released: boolean,
}

type ProfileWaiter = {
	Thread: thread,
	Resumed: boolean,
	TimeoutTask: thread?,
}

type SaveLockEntry = {
	Waiters: { thread },
}

-- ============================================================================
-- Remotes
-- ============================================================================

local GetPlayerProfileRemote = Remotes.GetFunction("GetPlayerProfile")
local RequestEquipAuraRemote = Remotes.GetFunction("RequestEquipAura")
local RequestSellStarsRemote = Remotes.GetFunction("RequestSellStars")
local RequestToggleStarLockRemote = Remotes.GetFunction("RequestToggleStarLock")

local ProfileUpdatedEvent = Remotes.GetEvent("ProfileUpdated")
local PlayerAuraChangedEvent = Remotes.GetEvent("PlayerAuraChanged")
local PlayerTitleChangedEvent = Remotes.GetEvent("PlayerTitleChanged")
local PlayerCompanionChangedEvent = Remotes.GetEvent("PlayerCompanionChanged")
local RequestMarkIntroSeenEvent = Remotes.GetEvent("RequestMarkIntroSeen")

-- ============================================================================
-- State
-- ============================================================================

local playerDataStore: GlobalDataStore? = nil
local memoryFallbackMode = false
local memoryStore: { [string]: DataStoreEnvelope } = {}

local sessions: { [number]: PlayerSession } = {}
local loadingUsers: { [number]: boolean } = {}
local loadFailedUsers: { [number]: boolean } = {}
local profileWaiters: { [number]: { ProfileWaiter } } = {}
local activeSaveLocks: { [number]: SaveLockEntry } = {}
local pendingRetryUsers: { [number]: boolean } = {}
local activeSaveCount = 0
local isShuttingDown = false
local bindToCloseRegistered = false

local cooldowns = ServerUtils.CreateCooldownTracker()

-- ============================================================================
-- Config Lookup & Sanitization Helpers
-- ============================================================================

local function getStarConfig(starId: string): Types.StarConfig?
	return (Config.StarsById :: { [string]: Types.StarConfig })[starId]
end

local function getMutationConfig(mutationId: string): Types.MutationConfig?
	return (Config.MutationsById :: { [string]: Types.MutationConfig })[mutationId]
end

local function getEquipmentConfig(equipmentId: string): Types.EquipmentConfig?
	return (Config.EquipmentById :: { [string]: Types.EquipmentConfig })[equipmentId]
end

local function getTitleConfig(titleId: string): Types.TitleConfig?
	return (Config.TitlesById :: { [string]: Types.TitleConfig })[titleId]
end

local function getIndexMilestoneConfig(milestoneId: string): Types.IndexMilestoneConfig?
	return (Config.IndexMilestonesById :: { [string]: Types.IndexMilestoneConfig })[milestoneId]
end

local function getDailyQuestConfig(questId: string): Types.DailyQuestConfig?
	return (Config.DailyQuestsById :: { [string]: Types.DailyQuestConfig })[questId]
end

local function getLoreFragmentConfig(fragmentId: string): Types.LoreFragmentConfig?
	return (Config.LoreFragmentsById :: { [string]: Types.LoreFragmentConfig })[fragmentId]
end

local function getDataStoreKey(userId: number): string
	return string.format("Player_%d", userId)
end

local function sanitizeNonNegativeInt(value: any, defaultValue: number): number
	if ServerUtils.IsFiniteNumber(value) then
		return math.max(0, math.floor(value :: number))
	end
	return defaultValue
end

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

	-- Deterministic Fisher-Yates shuffle keyed by UTC day so daily rotation is consistent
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

local function createDefaultProfile(): Types.PlayerProfile
	return {
		SchemaVersion = Config.Gameplay.SchemaVersion,
		Stardust = 0,
		PityCounter = 0,
		HardPityCounter = 0,
		EquippedAura = nil,
		EquippedCompanion = nil,
		UnlockedAuras = {},
		DiscoveredMutations = {},
		StarInventory = {},
		Equipment = {
			EquippedNet = "StarterNet",
			EquippedLantern = "StarterLantern",
			OwnedEquipment = {
				StarterNet = true,
				StarterLantern = true,
			},
		},
		Stats = {
			TotalStarsCaught = 0,
			TotalGachaRolls = 0,
			TotalStardustEarned = 0,
			BestRarityOrder = 0,
			TotalForges = 0,
		},
		EquippedTitle = "NoviceWatcher",
		UnlockedTitles = {
			NoviceWatcher = true,
		},
		ClaimedIndexMilestones = {},
		DailyQuests = generateDailyQuestsForDay(getCurrentUtcDayKey()),
		RedeemedCodes = {},
		DailyLogin = {
			LastClaimAt = 0,
			StreakDay = 0,
			TotalClaims = 0,
		},
		ActiveBoosts = {},
		GroupWelcomeClaimed = false,
		Tutorial = {
			Steps = {
				FirstCatch = false,
				FirstGacha = false,
				FirstEquipAura = false,
			},
			Completed = false,
			Skipped = false,
			RewardClaimed = false,
		},
		UnlockedBadges = {},
		IntroSeen = false,
		FoundLoreFragments = {},
		CelestialAuras = {},
		EquippedCelestialAura = nil,
	}
end

local function sanitizeProfile(rawData: any): Types.PlayerProfile
	local profile = createDefaultProfile()
	if type(rawData) ~= "table" then
		return profile
	end

	local raw = rawData :: { [any]: any }
	local rawSchemaVersion = sanitizeNonNegativeInt(raw.SchemaVersion, 1)

	profile.SchemaVersion = Config.Gameplay.SchemaVersion
	profile.Stardust = sanitizeNonNegativeInt(raw.Stardust, 0)
	profile.PityCounter = sanitizeNonNegativeInt(raw.PityCounter, 0)
	profile.HardPityCounter = sanitizeNonNegativeInt(raw.HardPityCounter, 0)

	-- UnlockedAuras
	local unlockedAuras: { [Types.StarId]: number } = {}
	if type(raw.UnlockedAuras) == "table" then
		for rawStarId, rawCount in pairs(raw.UnlockedAuras :: { [any]: any }) do
			if type(rawStarId) == "string" and getStarConfig(rawStarId) ~= nil then
				local count = sanitizeNonNegativeInt(rawCount, 0)
				if count > 0 then
					unlockedAuras[rawStarId :: Types.StarId] = count
				end
			end
		end
	end
	profile.UnlockedAuras = unlockedAuras

	-- EquippedAura (must exist in Config and be unlocked)
	if type(raw.EquippedAura) == "string" then
		local auraId = raw.EquippedAura :: string
		if getStarConfig(auraId) ~= nil and unlockedAuras[auraId :: Types.StarId] ~= nil then
			profile.EquippedAura = auraId :: Types.StarId
		end
	end

	-- EquippedCompanion (must exist in Config and be unlocked)
	if type(raw.EquippedCompanion) == "string" then
		local companionId = raw.EquippedCompanion :: string
		if getStarConfig(companionId) ~= nil and unlockedAuras[companionId :: Types.StarId] ~= nil then
			profile.EquippedCompanion = companionId :: Types.StarId
		end
	end

	-- DiscoveredMutations
	local discoveredMutations: { [Types.MutationId]: number } = {}
	if type(raw.DiscoveredMutations) == "table" then
		for rawMutationId, rawCount in pairs(raw.DiscoveredMutations :: { [any]: any }) do
			if type(rawMutationId) == "string" and getMutationConfig(rawMutationId) ~= nil then
				local count = sanitizeNonNegativeInt(rawCount, 0)
				if count > 0 then
					discoveredMutations[rawMutationId :: Types.MutationId] = count
				end
			end
		end
	end
	profile.DiscoveredMutations = discoveredMutations

	-- StarInventory (filter out corrupted entries and deduplicate EntryIds)
	local sanitizedInventory: { Types.CaughtStarEntry } = {}
	local seenEntryIds: { [string]: boolean } = {}
	if type(raw.StarInventory) == "table" then
		for _, rawEntry in pairs(raw.StarInventory :: { [any]: any }) do
			if type(rawEntry) == "table" then
				local entryTbl = rawEntry :: { [any]: any }
				if type(entryTbl.StarId) == "string" and getStarConfig(entryTbl.StarId) ~= nil then
					local starId = entryTbl.StarId :: Types.StarId

					local mutationId: Types.MutationId? = nil
					if type(entryTbl.MutationId) == "string" and getMutationConfig(entryTbl.MutationId) ~= nil then
						mutationId = entryTbl.MutationId :: Types.MutationId
					end

					local entryId: string
					if type(entryTbl.EntryId) == "string" and #(entryTbl.EntryId :: string) > 0 and not seenEntryIds[entryTbl.EntryId :: string] then
						entryId = entryTbl.EntryId :: string
					else
						entryId = ServerUtils.GenerateId()
					end
					seenEntryIds[entryId] = true

					local stardustValue = sanitizeNonNegativeInt(entryTbl.StardustValue, 0)
					if stardustValue <= 0 then
						stardustValue = Config.CalculateStarStardustValue(starId, mutationId, false)
					end

					local caughtAt = sanitizeNonNegativeInt(entryTbl.CaughtAt, os.time())
					local locked = entryTbl.Locked == true

					table.insert(sanitizedInventory, {
						EntryId = entryId,
						StarId = starId,
						MutationId = mutationId,
						StardustValue = stardustValue,
						CaughtAt = caughtAt,
						Locked = locked,
					})
				end
			end
		end
	end
	profile.StarInventory = sanitizedInventory

	-- Equipment
	local ownedEquipment: { [Types.EquipmentId]: boolean } = {
		StarterNet = true,
		StarterLantern = true,
	}
	local equippedNet: Types.EquipmentId = "StarterNet"
	local equippedLantern: Types.EquipmentId = "StarterLantern"

	if type(raw.Equipment) == "table" then
		local rawEquip = raw.Equipment :: { [any]: any }

		if type(rawEquip.OwnedEquipment) == "table" then
			for rawEqId, rawOwned in pairs(rawEquip.OwnedEquipment :: { [any]: any }) do
				if type(rawEqId) == "string" and rawOwned == true and getEquipmentConfig(rawEqId) ~= nil then
					ownedEquipment[rawEqId :: Types.EquipmentId] = true
				end
			end
		end

		ownedEquipment.StarterNet = true
		ownedEquipment.StarterLantern = true

		if type(rawEquip.EquippedNet) == "string" then
			local netCfg = getEquipmentConfig(rawEquip.EquippedNet)
			if netCfg ~= nil and netCfg.Category == "Net" and ownedEquipment[netCfg.Id] == true then
				equippedNet = netCfg.Id
			end
		end

		if type(rawEquip.EquippedLantern) == "string" then
			local lanternCfg = getEquipmentConfig(rawEquip.EquippedLantern)
			if lanternCfg ~= nil and lanternCfg.Category == "Lantern" and ownedEquipment[lanternCfg.Id] == true then
				equippedLantern = lanternCfg.Id
			end
		end
	end

	profile.Equipment = {
		EquippedNet = equippedNet,
		EquippedLantern = equippedLantern,
		OwnedEquipment = ownedEquipment,
	}

	-- Stats
	if type(raw.Stats) == "table" then
		local rawStats = raw.Stats :: { [any]: any }
		profile.Stats = {
			TotalStarsCaught = sanitizeNonNegativeInt(rawStats.TotalStarsCaught, 0),
			TotalGachaRolls = sanitizeNonNegativeInt(rawStats.TotalGachaRolls, 0),
			TotalStardustEarned = sanitizeNonNegativeInt(rawStats.TotalStardustEarned, 0),
			BestRarityOrder = sanitizeNonNegativeInt(rawStats.BestRarityOrder, 0),
			TotalForges = sanitizeNonNegativeInt(rawStats.TotalForges, 0),
		}
	end

	-- Schema v2: UnlockedTitles (filter against Config.TitlesById, always keep NoviceWatcher)
	local unlockedTitles: { [Types.TitleId]: boolean } = {
		NoviceWatcher = true,
	}
	if type(raw.UnlockedTitles) == "table" then
		for rawTitleId, rawOwned in pairs(raw.UnlockedTitles :: { [any]: any }) do
			if type(rawTitleId) == "string" and rawOwned == true then
				local titleCfg = getTitleConfig(rawTitleId)
				if titleCfg ~= nil then
					unlockedTitles[titleCfg.Id] = true
				end
			end
		end
	end

	-- Schema v2: ClaimedIndexMilestones (validate & ensure corresponding RewardTitleId is unlocked)
	local claimedMilestones: { [Types.IndexMilestoneId]: boolean } = {}
	if type(raw.ClaimedIndexMilestones) == "table" then
		for rawMilestoneId, rawClaimed in pairs(raw.ClaimedIndexMilestones :: { [any]: any }) do
			if type(rawMilestoneId) == "string" and rawClaimed == true then
				local milestoneCfg = getIndexMilestoneConfig(rawMilestoneId)
				if milestoneCfg ~= nil then
					claimedMilestones[milestoneCfg.Id] = true
					unlockedTitles[milestoneCfg.RewardTitleId] = true
				end
			end
		end
	end
	profile.UnlockedTitles = unlockedTitles
	profile.ClaimedIndexMilestones = claimedMilestones

	-- Schema v2: EquippedTitle
	-- Must exist in Config.TitlesById and be unlocked.
	-- During a v1 -> v2 migration where EquippedTitle was absent, default to "NoviceWatcher".
	-- In v2+, nil means the player explicitly unequipped their title.
	if type(raw.EquippedTitle) == "string" then
		local rawTitleStr = raw.EquippedTitle :: string
		local titleCfg = getTitleConfig(rawTitleStr)
		if titleCfg ~= nil and unlockedTitles[titleCfg.Id] == true then
			profile.EquippedTitle = titleCfg.Id
		else
			profile.EquippedTitle = if rawSchemaVersion < 2 then "NoviceWatcher" else nil
		end
	elseif raw.EquippedTitle == nil then
		profile.EquippedTitle = if rawSchemaVersion < 2 then "NoviceWatcher" else nil
	else
		profile.EquippedTitle = if rawSchemaVersion < 2 then "NoviceWatcher" else nil
	end

	-- Schema v2: DailyQuests (persistent per UTC DayKey; regenerate on new day or invalid data)
	local todayKey = getCurrentUtcDayKey()
	local validDailyState: Types.PlayerDailyQuestState? = nil
	if type(raw.DailyQuests) == "table" then
		local rawDaily = raw.DailyQuests :: { [any]: any }
		if rawDaily.DayKey == todayKey and type(rawDaily.Quests) == "table" then
			local sanitizedQuests: { Types.DailyQuestProgress } = {}
			local seenQuestIds: { [string]: boolean } = {}
			local expectedCount = math.min(Config.Gameplay.DailyQuestsPerDay, #Config.DailyQuests)

			for _, rawQuest in ipairs(rawDaily.Quests :: { any }) do
				if type(rawQuest) == "table" then
					local qTbl = rawQuest :: { [any]: any }
					if type(qTbl.QuestId) == "string" and not seenQuestIds[qTbl.QuestId :: string] then
						local questCfg = getDailyQuestConfig(qTbl.QuestId :: string)
						if questCfg ~= nil then
							seenQuestIds[questCfg.Id] = true
							local target = questCfg.Target
							local progress = math.clamp(sanitizeNonNegativeInt(qTbl.Progress, 0), 0, target)
							table.insert(sanitizedQuests, {
								QuestId = questCfg.Id,
								Progress = progress,
								Target = target,
								Claimed = qTbl.Claimed == true,
							})
						end
					end
				end
			end

			if #sanitizedQuests == expectedCount then
				validDailyState = {
					DayKey = todayKey,
					Quests = sanitizedQuests,
					AllCompletedBonusClaimed = rawDaily.AllCompletedBonusClaimed == true,
				}
			end
		end
	end

	profile.DailyQuests = validDailyState or generateDailyQuestsForDay(todayKey)

	-- Schema v3: RedeemedCodes (normalized uppercase keys -> true)
	local redeemedCodes: { [string]: boolean } = {}
	if type(raw.RedeemedCodes) == "table" then
		for rawCode, rawRedeemed in pairs(raw.RedeemedCodes :: { [any]: any }) do
			if type(rawCode) == "string" and rawRedeemed == true then
				local trimmed = string.match(rawCode, "^%s*(.-)%s*$") or ""
				local normalized = string.upper(trimmed)
				if #normalized > 0 then
					redeemedCodes[normalized] = true
				end
			end
		end
	end
	profile.RedeemedCodes = redeemedCodes

	-- Schema v3: DailyLogin (7-day streak state)
	local maxDailyDay = math.max(1, #Config.DailyLoginRewards)
	local dailyLogin: Types.PlayerDailyLoginState = {
		LastClaimAt = 0,
		StreakDay = 0,
		TotalClaims = 0,
	}
	if type(raw.DailyLogin) == "table" then
		local rawDailyLogin = raw.DailyLogin :: { [any]: any }
		dailyLogin.LastClaimAt = sanitizeNonNegativeInt(rawDailyLogin.LastClaimAt, 0)
		dailyLogin.StreakDay = math.clamp(sanitizeNonNegativeInt(rawDailyLogin.StreakDay, 0), 0, maxDailyDay)
		dailyLogin.TotalClaims = sanitizeNonNegativeInt(rawDailyLogin.TotalClaims, 0)
	end
	profile.DailyLogin = dailyLogin

	-- Schema v3: ActiveBoosts (keep only valid non-expired boosts)
	local now = os.time()
	local activeBoosts: { Types.ActiveBoostEntry } = {}
	if type(raw.ActiveBoosts) == "table" then
		for _, rawBoost in ipairs(raw.ActiveBoosts :: { any }) do
			if type(rawBoost) == "table" then
				local bTbl = rawBoost :: { [any]: any }
				local rawId = bTbl.Id
				local rawLabel = bTbl.Label
				local rawLuck = bTbl.LuckMultiplier
				local rawMut = bTbl.MutationBonus
				local rawExpiresAt = bTbl.ExpiresAt

				if
					type(rawId) == "string"
					and #(rawId :: string) > 0
					and type(rawLabel) == "string"
					and #(rawLabel :: string) > 0
					and ServerUtils.IsFiniteNumber(rawLuck)
					and (rawLuck :: number) >= 1.0
					and ServerUtils.IsFiniteNumber(rawMut)
					and (rawMut :: number) >= 0
					and ServerUtils.IsFiniteNumber(rawExpiresAt)
				then
					local expiresAt = math.floor(rawExpiresAt :: number)
					if expiresAt > now then
						local speedMult: number? = nil
						local rawSpeed = bTbl.SpeedMultiplier
						if ServerUtils.IsFiniteNumber(rawSpeed) and (rawSpeed :: number) > 1.0 then
							speedMult = math.min(2.5, rawSpeed :: number)
						end
						table.insert(activeBoosts, {
							Id = rawId :: string,
							Label = rawLabel :: string,
							LuckMultiplier = rawLuck :: number,
							MutationBonus = rawMut :: number,
							ExpiresAt = expiresAt,
							SpeedMultiplier = speedMult,
						})
					end
				end
			end
		end
	end
	profile.ActiveBoosts = activeBoosts

	-- Schema v3 (Phase 8): GroupWelcomeClaimed
	profile.GroupWelcomeClaimed = raw.GroupWelcomeClaimed == true

	-- V4 Phase 10: Onboarding Tutorial (with smart veteran migration if absent)
	if type(raw.Tutorial) == "table" then
		local rawTut = raw.Tutorial :: { [any]: any }
		local rawSteps = if type(rawTut.Steps) == "table" then (rawTut.Steps :: { [any]: any }) else {}
		local sCatch = rawSteps.FirstCatch == true
		local sGacha = rawSteps.FirstGacha == true
		local sAura = rawSteps.FirstEquipAura == true
		local allDone = sCatch and sGacha and sAura
		profile.Tutorial = {
			Steps = {
				FirstCatch = sCatch,
				FirstGacha = sGacha,
				FirstEquipAura = sAura,
			},
			Completed = rawTut.Completed == true or allDone,
			Skipped = rawTut.Skipped == true,
			RewardClaimed = rawTut.RewardClaimed == true,
		}
	else
		local alreadyCaught = profile.Stats.TotalStarsCaught > 0
		local alreadyRolled = profile.Stats.TotalGachaRolls > 0
		local alreadyEquipped = profile.EquippedAura ~= nil
		local veteranDone = alreadyCaught and alreadyRolled and alreadyEquipped
		profile.Tutorial = {
			Steps = {
				FirstCatch = alreadyCaught,
				FirstGacha = alreadyRolled,
				FirstEquipAura = alreadyEquipped,
			},
			Completed = veteranDone,
			Skipped = false,
			RewardClaimed = veteranDone,
		}
	end

	-- V5 Phase 13: UnlockedBadges (optional map validated against Config.BadgesByKey)
	local unlockedBadges: { [Types.BadgeKey]: boolean } = {}
	if type(raw.UnlockedBadges) == "table" then
		for rawKey, rawOwned in pairs(raw.UnlockedBadges :: { [any]: any }) do
			if type(rawKey) == "string" and rawOwned == true then
				local badgeCfg = Config.BadgesByKey[rawKey :: Types.BadgeKey]
				if badgeCfg ~= nil then
					unlockedBadges[badgeCfg.Key] = true
				end
			end
		end
	end
	profile.UnlockedBadges = unlockedBadges

	-- V6 Phase 1: IntroSeen (optional boolean with gentle migration for existing players)
	if type(raw.IntroSeen) == "boolean" then
		profile.IntroSeen = raw.IntroSeen == true
	else
		profile.IntroSeen = (profile.Stats.TotalStarsCaught > 0 or profile.Stats.TotalGachaRolls > 0)
	end

	-- V7 Phase 4: FoundLoreFragments (optional map validated against Config.LoreFragmentsById)
	local foundLoreFragments: { [Types.LoreFragmentId]: boolean } = {}
	local foundLoreCount = 0
	if type(raw.FoundLoreFragments) == "table" then
		for rawFragId, rawFound in pairs(raw.FoundLoreFragments :: { [any]: any }) do
			if type(rawFragId) == "string" and rawFound == true then
				local fragCfg = getLoreFragmentConfig(rawFragId)
				if fragCfg ~= nil and not foundLoreFragments[fragCfg.Id] then
					foundLoreFragments[fragCfg.Id] = true
					foundLoreCount += 1
				end
			end
		end
	end
	profile.FoundLoreFragments = foundLoreFragments
	if #Config.LoreFragments > 0 and foundLoreCount >= #Config.LoreFragments then
		profile.UnlockedTitles.StarArchivist = true
	end

	-- Celestial Auras: auraId -> unlock time. Ids unknown to AuraConfig are kept (never lose an
	-- unlock if an aura is renamed or removed later) but can never be equipped.
	local celestialAuras: { [string]: number } = {}
	local celestialCount = 0
	if type(raw.CelestialAuras) == "table" then
		for rawAuraId, rawUnlockedAt in pairs(raw.CelestialAuras :: { [any]: any }) do
			if
				type(rawAuraId) == "string"
				and #rawAuraId > 0
				and #rawAuraId <= 64
				and celestialCount < 64
				and ServerUtils.IsFiniteNumber(rawUnlockedAt)
			then
				celestialAuras[rawAuraId] = math.max(0, math.floor(rawUnlockedAt :: number))
				celestialCount += 1
			end
		end
	end
	profile.CelestialAuras = celestialAuras

	if type(raw.EquippedCelestialAura) == "string" then
		local equippedId = raw.EquippedCelestialAura :: string
		local auraCfg = if celestialAurasById then celestialAurasById[equippedId] else nil
		local equippable = if celestialAurasById then (auraCfg ~= nil and auraCfg.Enabled) else true
		if equippable and celestialAuras[equippedId] ~= nil then
			profile.EquippedCelestialAura = equippedId
		end
	end

	return profile
end

local function extractEnvelopeParts(rawStored: any): (any, SessionLock?)
	if type(rawStored) ~= "table" then
		return nil, nil
	end

	local tbl = rawStored :: { [any]: any }
	local lock: SessionLock? = nil
	if type(tbl._Lock) == "table" then
		local rawLock = tbl._Lock :: { [any]: any }
		if type(rawLock.JobId) == "string" and ServerUtils.IsFiniteNumber(rawLock.UpdatedAt) then
			lock = {
				JobId = rawLock.JobId :: string,
				UpdatedAt = rawLock.UpdatedAt :: number,
			}
		end
	end

	if type(tbl.Profile) == "table" then
		return tbl.Profile, lock
	end

	-- Backward compatibility if a raw profile table was ever stored directly
	if tbl.SchemaVersion ~= nil or tbl.Stardust ~= nil or tbl.Equipment ~= nil then
		return tbl, lock
	end

	return nil, lock
end

local function isLockHeldByOtherServer(lock: SessionLock?, now: number): boolean
	if lock == nil then
		return false
	end
	if lock.JobId == SERVER_JOB_ID then
		return false
	end
	return (now - lock.UpdatedAt) < LOCK_EXPIRY_SECONDS
end

-- ============================================================================
-- Studio / Offline Fallback Detection
-- ============================================================================

local function enableMemoryFallback(reason: string)
	if not memoryFallbackMode then
		memoryFallbackMode = true
		warn(string.format(
			"[ASTREIA.DataStoreManager] Accès DataStore indisponible (%s). Bascule en stockage mémoire de session (Studio / hors-ligne).",
			reason
		))
	end
end

local function isStudioOfflineError(errMsg: string): boolean
	local lower = string.lower(errMsg)
	return string.find(lower, "studio", 1, true) ~= nil
		or string.find(lower, "api services", 1, true) ~= nil
		or string.find(lower, "must publish", 1, true) ~= nil
		or string.find(lower, "not published", 1, true) ~= nil
		or string.find(lower, "cannot access", 1, true) ~= nil
		or string.find(lower, "cant access", 1, true) ~= nil
		or string.find(lower, "403", 1, true) ~= nil
		or string.find(lower, "502", 1, true) ~= nil
end

do
	local ok, result = pcall(function()
		return DataStoreService:GetDataStore(DATASTORE_NAME)
	end)
	if ok and result then
		playerDataStore = result
	else
		enableMemoryFallback(tostring(result))
	end
end

-- ============================================================================
-- Waiter & Per-Player Save Serialization Helpers
-- ============================================================================

local function resolveProfileWaiters(userId: number, profile: Types.PlayerProfile?)
	local list = profileWaiters[userId]
	if not list then
		return
	end
	profileWaiters[userId] = nil

	for _, waiter in ipairs(list) do
		if not waiter.Resumed then
			waiter.Resumed = true
			if waiter.TimeoutTask then
				pcall(task.cancel, waiter.TimeoutTask)
				waiter.TimeoutTask = nil
			end
			task.spawn(waiter.Thread, profile)
		end
	end
end

local function acquireSaveLock(userId: number)
	while activeSaveLocks[userId] ~= nil do
		local entry = activeSaveLocks[userId]
		table.insert(entry.Waiters, coroutine.running())
		coroutine.yield()
	end
	activeSaveLocks[userId] = { Waiters = {} }
	activeSaveCount += 1
end

local function releaseSaveLock(userId: number)
	local entry = activeSaveLocks[userId]
	activeSaveLocks[userId] = nil
	activeSaveCount = math.max(0, activeSaveCount - 1)
	if entry then
		for _, thread in ipairs(entry.Waiters) do
			task.spawn(thread)
		end
	end
end

-- ============================================================================
-- Replicated Attributes & Client Sync
-- ============================================================================

local function syncPlayerAttributes(player: Player, profile: Types.PlayerProfile)
	if player.Parent ~= Players then
		return
	end
	player:SetAttribute("EquippedAura", profile.EquippedAura)
	player:SetAttribute("EquippedAuraId", profile.EquippedCelestialAura or "")
	player:SetAttribute("EquippedCompanion", profile.EquippedCompanion)
	player:SetAttribute("EquippedNet", profile.Equipment.EquippedNet)
	player:SetAttribute("EquippedLantern", profile.Equipment.EquippedLantern)
	player:SetAttribute("EquippedTitle", profile.EquippedTitle)

	local equipStats = Config.GetCombinedEquipmentStats(
		profile.Equipment.EquippedNet,
		profile.Equipment.EquippedLantern
	)
	player:SetAttribute("ToolTimingZoneBonus", equipStats.TimingZoneBonus)
	player:SetAttribute("ToolCatchSpeedMultiplier", equipStats.CatchSpeedMultiplier)
	player:SetAttribute("ToolLuckMultiplier", equipStats.LuckMultiplier)
	player:SetAttribute("ToolCatchRange", equipStats.CatchRange)
	player:SetAttribute("ToolSetBonusActive", equipStats.SetBonusActive)
	player:SetAttribute("ToolSetBonusTier", equipStats.SetBonusTier)

	CodexRewards.SyncPlayerAttributes(player, profile)

	-- Schema v3: Active Boosts replicated attributes
	local now = os.time()
	local activeBoostLuck = 1.0
	local activeBoostMut = 0.0
	local activeBoostSpeed = 1.0
	local latestExpiresAt = 0
	for _, boost in ipairs(profile.ActiveBoosts) do
		if boost.ExpiresAt > now then
			activeBoostLuck *= math.max(1.0, boost.LuckMultiplier)
			activeBoostMut += math.max(0.0, boost.MutationBonus)
			if boost.SpeedMultiplier ~= nil and boost.SpeedMultiplier > 1.0 then
				activeBoostSpeed *= boost.SpeedMultiplier
			end
			if boost.ExpiresAt > latestExpiresAt then
				latestExpiresAt = boost.ExpiresAt
			end
		end
	end
	activeBoostSpeed = math.min(2.5, activeBoostSpeed)
	player:SetAttribute("ActiveBoostLuckMultiplier", activeBoostLuck)
	player:SetAttribute("ActiveBoostMutationBonus", activeBoostMut)
	player:SetAttribute("ActiveBoostSpeedMultiplier", activeBoostSpeed)
	player:SetAttribute("ActiveBoostExpiresAt", latestExpiresAt)
	CodexRewards.ApplyPlayerBaseWalkSpeed(player)

	-- Schema v3: Daily Login replicated attributes
	local dailyCooldown = Config.Gameplay.DailyLoginCooldownSeconds
	local dailyStreakWindow = Config.Gameplay.DailyLoginStreakWindowSeconds
	local maxDailyDay = math.max(1, #Config.DailyLoginRewards)
	local lastClaimAt = profile.DailyLogin.LastClaimAt
	local streakDay = math.clamp(profile.DailyLogin.StreakDay, 0, maxDailyDay)

	local dailyReady = false
	local nextRewardDay = 1
	local nextClaimAt = 0

	if lastClaimAt == 0 then
		dailyReady = true
		nextRewardDay = if streakDay >= maxDailyDay then 1 else (streakDay + 1)
		nextClaimAt = 0
	else
		local elapsed = now - lastClaimAt
		dailyReady = elapsed >= dailyCooldown
		local streakExpired = elapsed > dailyStreakWindow
		local currentDay = if streakExpired then 0 else streakDay
		nextRewardDay = if currentDay >= maxDailyDay then 1 else (currentDay + 1)
		nextClaimAt = if dailyReady then 0 else (lastClaimAt + dailyCooldown)
	end

	player:SetAttribute("DailyStreakDay", nextRewardDay)
	player:SetAttribute("DailyRewardReady", dailyReady)
	player:SetAttribute("DailyNextClaimAt", nextClaimAt)

	-- V4 Phase 10: Tutorial replicated attributes
	local tutorial = profile.Tutorial
	local tutorialDone = if tutorial then (tutorial.Completed == true or tutorial.Skipped == true) else false
	local tutorialStep = 4
	if not tutorialDone then
		if not tutorial or tutorial.Steps.FirstCatch ~= true then
			tutorialStep = 1
		elseif tutorial.Steps.FirstGacha ~= true then
			tutorialStep = 2
		elseif tutorial.Steps.FirstEquipAura ~= true then
			tutorialStep = 3
		end
	end
	player:SetAttribute("TutorialCompleted", tutorialDone)
	player:SetAttribute("TutorialCurrentStep", tutorialStep)
	player:SetAttribute("IntroSeen", profile.IntroSeen == true)

	-- V7 Phase 4: Lore Fragments & Stardust replicated attributes
	local loreFoundCount = 0
	if profile.FoundLoreFragments then
		for fragId, found in pairs(profile.FoundLoreFragments) do
			if found == true and getLoreFragmentConfig(fragId) ~= nil then
				loreFoundCount += 1
			end
		end
	end
	player:SetAttribute("LoreFragmentsFoundCount", loreFoundCount)
	player:SetAttribute("LoreFragmentsTotalCount", #Config.LoreFragments)
	player:SetAttribute("Stardust", profile.Stardust)

	local social = Services.GetOptional("SocialManager") :: ServerTypes.SocialManagerApi?
	if social then
		social.RefreshPlayerOverhead(player)
	end
end

local function pushProfileUpdate(player: Player, reason: string)
	if player.Parent ~= Players then
		return
	end
	local session = sessions[player.UserId]
	if not session then
		return
	end

	local payload: Types.ProfileUpdatedPayload = {
		reason = reason,
		profile = ServerUtils.DeepClone(session.Profile),
	}
	ProfileUpdatedEvent:FireClient(player, payload)
end

-- ============================================================================
-- DataStore Core Operations (Load / Save / Release Lock)
-- ============================================================================

local function loadProfileFromMemory(userId: number): Types.PlayerProfile
	local key = getDataStoreKey(userId)
	local existing = memoryStore[key]
	local rawProfile: any = nil
	if existing then
		rawProfile = existing.Profile
	end

	local sanitized = sanitizeProfile(rawProfile)
	memoryStore[key] = {
		Profile = ServerUtils.DeepClone(sanitized),
		_Lock = {
			JobId = SERVER_JOB_ID,
			UpdatedAt = os.time(),
		},
	}
	return sanitized
end

local function saveProfileToMemory(userId: number, profileSnapshot: Types.PlayerProfile, releaseLock: boolean): boolean
	local key = getDataStoreKey(userId)
	local lock: SessionLock? = nil
	if not releaseLock then
		lock = {
			JobId = SERVER_JOB_ID,
			UpdatedAt = os.time(),
		}
	end
	memoryStore[key] = {
		Profile = ServerUtils.DeepClone(profileSnapshot),
		_Lock = lock,
	}
	return true
end

local function loadProfileFromDataStore(userId: number): (boolean, Types.PlayerProfile?)
	if memoryFallbackMode or playerDataStore == nil then
		return true, loadProfileFromMemory(userId)
	end

	local store = playerDataStore
	local key = getDataStoreKey(userId)
	local maxAttempts = #RETRY_BACKOFF_SECONDS + 1

	for attempt = 1, maxAttempts do
		local lockContended = false
		local loadedProfile: Types.PlayerProfile? = nil

		local ok, err = pcall(function()
			store:UpdateAsync(key, function(oldData: any): (any, { number }?)
				lockContended = false
				loadedProfile = nil

				local now = os.time()
				local rawProfile, existingLock = extractEnvelopeParts(oldData)

				if isLockHeldByOtherServer(existingLock, now) then
					lockContended = true
					return nil, nil
				end

				local sanitized = sanitizeProfile(rawProfile)
				loadedProfile = sanitized

				local envelope: DataStoreEnvelope = {
					Profile = ServerUtils.DeepClone(sanitized),
					_Lock = {
						JobId = SERVER_JOB_ID,
						UpdatedAt = now,
					},
				}
				return envelope, { userId }
			end)
		end)

		if ok and not lockContended and loadedProfile ~= nil then
			return true, loadedProfile
		end

		if not ok then
			local errStr = tostring(err)
			if RunService:IsStudio() and isStudioOfflineError(errStr) then
				enableMemoryFallback(errStr)
				return true, loadProfileFromMemory(userId)
			end
			warn(string.format(
				"[ASTREIA.DataStoreManager] Échec chargement DataStore pour %d (tentative %d/%d): %s",
				userId,
				attempt,
				maxAttempts,
				errStr
			))
		elseif lockContended then
			warn(string.format(
				"[ASTREIA.DataStoreManager] Verrou de session actif sur un autre serveur pour %d (tentative %d/%d).",
				userId,
				attempt,
				maxAttempts
			))
		end

		if attempt < maxAttempts then
			task.wait(RETRY_BACKOFF_SECONDS[attempt])
		end
	end

	if RunService:IsStudio() then
		enableMemoryFallback("échec DataStore répété en environnement Studio")
		return true, loadProfileFromMemory(userId)
	end

	return false, nil
end

local function writeProfileToDataStore(
	userId: number,
	profileSnapshot: Types.PlayerProfile,
	releaseLock: boolean
): boolean
	if memoryFallbackMode or playerDataStore == nil then
		return saveProfileToMemory(userId, profileSnapshot, releaseLock)
	end

	local store = playerDataStore
	local key = getDataStoreKey(userId)
	local maxAttempts = #RETRY_BACKOFF_SECONDS + 1

	for attempt = 1, maxAttempts do
		local lockStolen = false

		local ok, err = pcall(function()
			store:UpdateAsync(key, function(oldData: any): (any, { number }?)
				lockStolen = false

				local now = os.time()
				local _, existingLock = extractEnvelopeParts(oldData)

				if isLockHeldByOtherServer(existingLock, now) then
					lockStolen = true
					return nil, nil
				end

				local nextLock: SessionLock? = nil
				if not releaseLock then
					nextLock = {
						JobId = SERVER_JOB_ID,
						UpdatedAt = now,
					}
				end

				local envelope: DataStoreEnvelope = {
					Profile = ServerUtils.DeepClone(profileSnapshot),
					_Lock = nextLock,
				}
				return envelope, { userId }
			end)
		end)

		if ok then
			if lockStolen then
				warn(string.format(
					"[ASTREIA.DataStoreManager] Sauvegarde annulée pour %d : verrou détenu par un autre serveur.",
					userId
				))
				return false
			end
			return true
		end

		local errStr = tostring(err)
		if RunService:IsStudio() and isStudioOfflineError(errStr) then
			enableMemoryFallback(errStr)
			return saveProfileToMemory(userId, profileSnapshot, releaseLock)
		end

		warn(string.format(
			"[ASTREIA.DataStoreManager] Échec sauvegarde DataStore pour %d (tentative %d/%d): %s",
			userId,
			attempt,
			maxAttempts,
			errStr
		))

		if attempt < maxAttempts then
			task.wait(RETRY_BACKOFF_SECONDS[attempt])
		end
	end

	if RunService:IsStudio() then
		enableMemoryFallback("échec sauvegarde DataStore répété en Studio")
		return saveProfileToMemory(userId, profileSnapshot, releaseLock)
	end

	return false
end

local function releaseDanglingLock(userId: number, profileSnapshot: Types.PlayerProfile)
	acquireSaveLock(userId)
	local ok, err = pcall(writeProfileToDataStore, userId, profileSnapshot, true)
	if not ok then
		warn(string.format("[ASTREIA.DataStoreManager] Erreur libération verrou orphelin pour %d: %s", userId, tostring(err)))
	end
	releaseSaveLock(userId)
end

local function getUpdateAsyncBudget(): number
	local ok, budget = pcall(function()
		return DataStoreService:GetRequestBudgetForRequestType(Enum.DataStoreRequestType.UpdateAsync)
	end)
	if ok and type(budget) == "number" and ServerUtils.IsFiniteNumber(budget) then
		return math.max(0, math.floor(budget))
	end
	return 0
end

local function saveSession(session: PlayerSession, releaseLock: boolean): boolean
	acquireSaveLock(session.UserId)

	if session.Released then
		pendingRetryUsers[session.UserId] = nil
		releaseSaveLock(session.UserId)
		return true
	end

	local snapshot = ServerUtils.DeepClone(session.Profile)
	local savedVersion = session.MutationVersion

	local callOk, saved = pcall(writeProfileToDataStore, session.UserId, snapshot, releaseLock)
	local success = callOk and saved == true

	if not callOk then
		warn(string.format("[ASTREIA.DataStoreManager] Exception lors de la sauvegarde pour %d: %s", session.UserId, tostring(saved)))
	end

	if success then
		if session.MutationVersion == savedVersion then
			session.Dirty = false
		end
		pendingRetryUsers[session.UserId] = nil
		if releaseLock then
			session.Released = true
		end
	else
		-- Preserve Dirty flag and enqueue in rescue retry queue while session remains active
		session.Dirty = true
		if not releaseLock and not isShuttingDown and sessions[session.UserId] == session then
			pendingRetryUsers[session.UserId] = true
		end
	end

	releaseSaveLock(session.UserId)
	return success
end

-- ============================================================================
-- Public Service API (ServerTypes.DataStoreManagerApi)
-- ============================================================================

local function getProfile(player: Player): Types.PlayerProfile?
	local session = sessions[player.UserId]
	return if session then session.Profile else nil
end

local function getProfileSnapshot(player: Player): Types.PlayerProfile?
	local session = sessions[player.UserId]
	return if session then ServerUtils.DeepClone(session.Profile) else nil
end

local function waitForProfile(player: Player, timeoutSeconds: number?): Types.PlayerProfile?
	local userId = player.UserId
	local existing = sessions[userId]
	if existing then
		return existing.Profile
	end

	if player.Parent ~= Players or loadFailedUsers[userId] then
		return nil
	end

	local timeout = timeoutSeconds or DEFAULT_WAIT_PROFILE_TIMEOUT
	local waiter: ProfileWaiter = {
		Thread = coroutine.running(),
		Resumed = false,
		TimeoutTask = nil,
	}

	local list = profileWaiters[userId]
	if not list then
		list = {}
		profileWaiters[userId] = list
	end
	table.insert(list, waiter)

	waiter.TimeoutTask = task.delay(timeout, function()
		if waiter.Resumed then
			return
		end
		waiter.Resumed = true

		local currentList = profileWaiters[userId]
		if currentList then
			local idx = table.find(currentList, waiter)
			if idx then
				table.remove(currentList, idx)
			end
			if #currentList == 0 then
				profileWaiters[userId] = nil
			end
		end

		task.spawn(waiter.Thread, nil)
	end)

	local resolved = coroutine.yield() :: Types.PlayerProfile?
	return resolved
end

local function mutateProfile(
	player: Player,
	reason: string,
	mutator: (profile: Types.PlayerProfile) -> (boolean, Types.ErrorCode?, string?)
): (boolean, Types.ErrorCode?, string?)
	local session = sessions[player.UserId]
	if not session then
		return false, "ERR_PROFILE_NOT_LOADED", "Ton profil stellaire est encore en cours de chargement."
	end

	local callOk, mutOk, errCode, errMessage = pcall(mutator, session.Profile)
	if not callOk then
		warn(string.format(
			"[ASTREIA.DataStoreManager] Erreur dans MutateProfile ('%s') pour %s: %s",
			reason,
			player.Name,
			tostring(mutOk)
		))
		return false, "ERR_INTERNAL", "Une perturbation stellaire est survenue."
	end

	if mutOk == true then
		session.Dirty = true
		session.MutationVersion += 1
		syncPlayerAttributes(player, session.Profile)
		pushProfileUpdate(player, reason)
		local analytics = Services.GetOptional("AnalyticsTracker") :: ServerTypes.AnalyticsTrackerApi?
		if analytics then
			analytics.OnProfileMutated(player, reason)
		end
		if reason ~= "TutorialProgress" and reason ~= "TutorialSkip" then
			local tutorialMgr = Services.GetOptional("TutorialManager") :: ServerTypes.TutorialManagerApi?
			if tutorialMgr then
				task.defer(tutorialMgr.OnProfileMutated, player, reason)
			end
		end
		if reason ~= "BadgeUnlock" then
			local badgeMgr = Services.GetOptional("BadgeManager") :: ServerTypes.BadgeManagerApi?
			if badgeMgr then
				task.defer(badgeMgr.EvaluatePlayer, player, reason)
			end
		end
		if reason ~= "CelestialAuraUnlock" and reason ~= "EquipCelestialAura" then
			local auraService = Services.GetOptional("AuraService") :: ServerTypes.AuraServiceApi?
			if auraService then
				task.defer(auraService.EvaluatePlayer, player, reason)
			end
		end
		return true, nil, nil
	end

	return false, errCode :: Types.ErrorCode?, errMessage :: string?
end

local function savePlayerNow(player: Player): boolean
	local session = sessions[player.UserId]
	if not session then
		return false
	end
	return saveSession(session, false)
end

local function getDiagnosticStatus(): ServerTypes.DataStoreDiagnosticStatus
	local activeCount = 0
	for _ in pairs(sessions) do
		activeCount += 1
	end

	local pendingRetriesCount = 0
	for _, isPending in pairs(pendingRetryUsers) do
		if isPending then
			pendingRetriesCount += 1
		end
	end

	return {
		MemoryFallbackMode = memoryFallbackMode,
		ActiveSessionsCount = activeCount,
		PendingRetriesCount = pendingRetriesCount,
		UpdateAsyncBudget = getUpdateAsyncBudget(),
		BindToCloseRegistered = bindToCloseRegistered,
	}
end

local api: ServerTypes.DataStoreManagerApi = {
	WaitForProfile = waitForProfile,
	GetProfile = getProfile,
	GetProfileSnapshot = getProfileSnapshot,
	MutateProfile = mutateProfile,
	PushProfileUpdate = pushProfileUpdate,
	SyncPlayerAttributes = syncPlayerAttributes,
	SavePlayerNow = savePlayerNow,
	GetDiagnosticStatus = getDiagnosticStatus,
}

Services.Register("DataStoreManager", api)

-- ============================================================================
-- Player Lifecycle (PlayerAdded, PlayerRemoving, AutoSave, BindToClose)
-- ============================================================================

local function onPlayerAdded(player: Player)
	local userId = player.UserId
	if sessions[userId] ~= nil or loadingUsers[userId] then
		return
	end

	loadingUsers[userId] = true
	loadFailedUsers[userId] = nil

	player.CharacterAdded:Connect(function(character: Model)
		task.spawn(function()
			character:WaitForChild("Humanoid", 5)
			if player.Parent ~= Players or player.Character ~= character then
				return
			end
			local activeSession = sessions[userId]
			if not activeSession then
				return
			end
			CodexRewards.SyncPlayerAttributes(player, activeSession.Profile)
			CodexRewards.ApplyPlayerBaseWalkSpeed(player)
		end)
	end)

	local ok, loadedProfile = loadProfileFromDataStore(userId)
	loadingUsers[userId] = nil

	if not ok or loadedProfile == nil then
		loadFailedUsers[userId] = true
		resolveProfileWaiters(userId, nil)
		return
	end

	-- If player left or server started shutting down during async load, release lock cleanly
	if player.Parent ~= Players or isShuttingDown then
		resolveProfileWaiters(userId, nil)
		task.spawn(releaseDanglingLock, userId, loadedProfile)
		return
	end

	local session: PlayerSession = {
		UserId = userId,
		Player = player,
		Profile = loadedProfile,
		Dirty = false,
		MutationVersion = 0,
		Released = false,
	}
	sessions[userId] = session

	syncPlayerAttributes(player, loadedProfile)
	resolveProfileWaiters(userId, loadedProfile)

	if loadedProfile.EquippedAura ~= nil then
		local auraPayload: Types.PlayerAuraChangedPayload = {
			userId = userId,
			auraStarId = loadedProfile.EquippedAura,
		}
		PlayerAuraChangedEvent:FireAllClients(auraPayload)
	end

	if loadedProfile.EquippedTitle ~= nil then
		local titlePayload: Types.PlayerTitleChangedPayload = {
			userId = userId,
			titleId = loadedProfile.EquippedTitle,
		}
		PlayerTitleChangedEvent:FireAllClients(titlePayload)
	end

	if loadedProfile.EquippedCompanion ~= nil then
		local companionPayload: Types.PlayerCompanionChangedPayload = {
			userId = userId,
			companionStarId = loadedProfile.EquippedCompanion,
		}
		PlayerCompanionChangedEvent:FireAllClients(companionPayload)
	end
end

local function onPlayerRemoving(player: Player)
	local userId = player.UserId

	cooldowns:ClearPlayer(userId)
	loadFailedUsers[userId] = nil
	resolveProfileWaiters(userId, nil)

	local session = sessions[userId]
	if not session then
		return
	end

	-- Detach immediately so no further mutations can happen after departure
	sessions[userId] = nil
	pendingRetryUsers[userId] = nil
	saveSession(session, true)
end

Players.PlayerAdded:Connect(onPlayerAdded)
Players.PlayerRemoving:Connect(onPlayerRemoving)

for _, existingPlayer in ipairs(Players:GetPlayers()) do
	task.spawn(onPlayerAdded, existingPlayer)
end

-- Periodic Auto-Save Loop (dirty profiles only, throttled to preserve budget for critical saves)
task.spawn(function()
	local interval = Config.Gameplay.ProfileAutoSaveIntervalSeconds
	while not isShuttingDown do
		task.wait(interval)
		if isShuttingDown then
			break
		end

		local dirtySessions: { PlayerSession } = {}
		for _, session in pairs(sessions) do
			if session.Dirty and not session.Released and session.Player.Parent == Players then
				table.insert(dirtySessions, session)
			end
		end

		if #dirtySessions == 0 then
			continue
		end

		if not memoryFallbackMode and getUpdateAsyncBudget() < AUTOSAVE_MIN_UPDATE_ASYNC_BUDGET then
			warn(string.format(
				"[ASTREIA.DataStoreManager] Autosave reporté au cycle suivant : budget UpdateAsync < %d (%d session(s) en attente).",
				AUTOSAVE_MIN_UPDATE_ASYNC_BUDGET,
				#dirtySessions
			))
			continue
		end

		for _, session in ipairs(dirtySessions) do
			if isShuttingDown then
				break
			end
			if not memoryFallbackMode and getUpdateAsyncBudget() < AUTOSAVE_MIN_UPDATE_ASYNC_BUDGET then
				warn(string.format(
					"[ASTREIA.DataStoreManager] Autosave interrompu pour préserver le budget critique (UpdateAsync < %d).",
					AUTOSAVE_MIN_UPDATE_ASYNC_BUDGET
				))
				break
			end
			if sessions[session.UserId] == session and session.Dirty then
				task.spawn(saveSession, session, false)
			end
		end
	end
end)

-- Rescue Retry Worker (retries failed saves every 10s when UpdateAsync budget >= 3)
task.spawn(function()
	while not isShuttingDown do
		task.wait(RETRY_WORKER_INTERVAL_SECONDS)
		if isShuttingDown then
			break
		end

		local retryUserIds: { number } = {}
		for userId, isPending in pairs(pendingRetryUsers) do
			if isPending then
				table.insert(retryUserIds, userId)
			end
		end

		if #retryUserIds == 0 then
			continue
		end

		if not memoryFallbackMode and getUpdateAsyncBudget() < RETRY_MIN_UPDATE_ASYNC_BUDGET then
			continue
		end

		for _, userId in ipairs(retryUserIds) do
			if isShuttingDown then
				break
			end

			local session = sessions[userId]
			if not session or session.Released or session.Player.Parent ~= Players or not session.Dirty then
				pendingRetryUsers[userId] = nil
				continue
			end

			if not memoryFallbackMode and getUpdateAsyncBudget() < RETRY_MIN_UPDATE_ASYNC_BUDGET then
				break
			end

			saveSession(session, false)
		end
	end
end)

-- Reliable Server Shutdown Flush (parallel saves, bounded 25s max in prod, fast flush in Studio)
game:BindToClose(function()
	isShuttingDown = true

	local pendingSessions: { PlayerSession } = {}
	for userId, session in pairs(sessions) do
		sessions[userId] = nil
		pendingRetryUsers[userId] = nil
		resolveProfileWaiters(userId, nil)
		table.insert(pendingSessions, session)
	end
	table.clear(pendingRetryUsers)

	local remainingCloseTasks = #pendingSessions
	for _, session in ipairs(pendingSessions) do
		task.spawn(function()
			local ok, err = pcall(saveSession, session, true)
			if not ok then
				warn(string.format(
					"[ASTREIA.DataStoreManager] Erreur BindToClose lors de la sauvegarde pour %d: %s",
					session.UserId,
					tostring(err)
				))
			end
			remainingCloseTasks -= 1
		end)
	end

	local maxWaitSeconds = if RunService:IsStudio()
		then BIND_TO_CLOSE_STUDIO_TIMEOUT_SECONDS
		else BIND_TO_CLOSE_TIMEOUT_SECONDS
	local deadline = os.clock() + maxWaitSeconds
	while (remainingCloseTasks > 0 or activeSaveCount > 0) and os.clock() < deadline do
		task.wait(0.05)
	end

	if remainingCloseTasks > 0 or activeSaveCount > 0 then
		warn(string.format(
			"[ASTREIA.DataStoreManager] BindToClose expiré après %.1fs (%d tâche(s) restante(s), %d sauvegarde(s) active(s)).",
			maxWaitSeconds,
			remainingCloseTasks,
			activeSaveCount
		))
	end
end)
bindToCloseRegistered = true

-- ============================================================================
-- Remotes Handled Directly by DataStoreManager
-- ============================================================================

GetPlayerProfileRemote.OnServerInvoke = function(player: Player): Types.ApiResponse<Types.PlayerProfile>
	if not SecurityGuard.CheckRateLimit(player, "GetPlayerProfile", 10) then
		return SecurityGuard.RateLimitedError()
	end

	if not cooldowns:CheckAndConsume(player.UserId, "GetPlayerProfile", COOLDOWN_GET_PROFILE) then
		return ServerUtils.Err("ERR_COOLDOWN_ACTIVE", "Merci de patienter un instant avant de recharger ton profil.")
	end

	local profile = waitForProfile(player, DEFAULT_WAIT_PROFILE_TIMEOUT)
	if not profile then
		return ServerUtils.Err("ERR_PROFILE_NOT_LOADED", "Ton profil stellaire est encore en cours de chargement.")
	end

	local progressionManager = Services.GetOptional("ProgressionManager") :: ServerTypes.ProgressionManagerApi?
	if progressionManager then
		progressionManager.EnsureDailyQuestsUpToDate(player)
		local refreshed = getProfile(player)
		if refreshed then
			profile = refreshed
		end
	end

	return ServerUtils.Ok(ServerUtils.DeepClone(profile))
end

RequestEquipAuraRemote.OnServerInvoke = function(player: Player, payload: any): Types.ApiResponse<Types.EquipAuraResultData>
	if not SecurityGuard.CheckRateLimit(player, "RequestEquipAura", 16) then
		return SecurityGuard.RateLimitedError()
	end

	if not cooldowns:CheckAndConsume(player.UserId, "RequestEquipAura", COOLDOWN_EQUIP_AURA) then
		return ServerUtils.Err("ERR_COOLDOWN_ACTIVE", "Merci de patienter un instant avant de changer d'aura.")
	end

	local payloadTbl = SecurityGuard.ValidateTable(payload)
	if not payloadTbl then
		return ServerUtils.Err("ERR_INVALID_PAYLOAD", "Requête d'équipement d'aura invalide.")
	end

	local rawStarId = payloadTbl.starId
	local targetStarId: Types.StarId? = nil
	if rawStarId ~= nil then
		local starIdStr = SecurityGuard.ValidateString(rawStarId, 1, 64)
		if not starIdStr then
			return ServerUtils.Err("ERR_INVALID_PAYLOAD", "Identifiant d'aura invalide.")
		end
		if getStarConfig(starIdStr) == nil then
			return ServerUtils.Err("ERR_INVALID_AURA", "Cette aura n'existe pas.")
		end
		targetStarId = starIdStr :: Types.StarId
	end

	local equippedAura: Types.StarId? = nil
	local ok, errCode, errMessage = mutateProfile(player, "EquipAura", function(profile: Types.PlayerProfile): (boolean, Types.ErrorCode?, string?)
		if targetStarId ~= nil then
			if profile.UnlockedAuras[targetStarId] == nil then
				return false, "ERR_NOT_OWNED", "Tu n'as pas encore débloqué cette aura."
			end
		end

		profile.EquippedAura = targetStarId
		equippedAura = targetStarId
		return true, nil, nil
	end)

	if not ok then
		return ServerUtils.Err(errCode or "ERR_INTERNAL", errMessage or "Impossible d'équiper cette aura.")
	end

	local broadcastPayload: Types.PlayerAuraChangedPayload = {
		userId = player.UserId,
		auraStarId = equippedAura,
	}
	PlayerAuraChangedEvent:FireAllClients(broadcastPayload)

	return ServerUtils.Ok({
		equippedAura = equippedAura,
	})
end

RequestSellStarsRemote.OnServerInvoke = function(player: Player, payload: any): Types.ApiResponse<Types.SellStarsResultData>
	if not SecurityGuard.CheckRateLimit(player, "RequestSellStars", 12) then
		return SecurityGuard.RateLimitedError()
	end

	if not cooldowns:CheckAndConsume(player.UserId, "RequestSellStars", COOLDOWN_SELL_STARS) then
		return ServerUtils.Err("ERR_COOLDOWN_ACTIVE", "Merci de patienter un instant avant de vendre à nouveau.")
	end

	local payloadTbl = SecurityGuard.ValidateTable(payload)
	if not payloadTbl then
		return ServerUtils.Err("ERR_INVALID_PAYLOAD", "Requête de vente d'étoiles invalide.")
	end

	local rawSellAll = payloadTbl.sellAllUnlocked
	local rawEntryIds = payloadTbl.entryIds

	if rawSellAll ~= nil and type(rawSellAll) ~= "boolean" then
		return ServerUtils.Err("ERR_INVALID_PAYLOAD", "Le paramètre sellAllUnlocked doit être un booléen.")
	end

	local sellAllUnlocked = rawSellAll == true
	local targetIds: { [string]: boolean } = {}
	local targetCount = 0

	if not sellAllUnlocked then
		local validatedEntryIds = SecurityGuard.ValidateStringArray(rawEntryIds, 300, 64)
		if not validatedEntryIds then
			return ServerUtils.Err("ERR_INVALID_PAYLOAD", "Liste d'étoiles à vendre invalide.")
		end

		for _, idStr in ipairs(validatedEntryIds) do
			if not targetIds[idStr] then
				targetIds[idStr] = true
				targetCount += 1
			end
		end

		if targetCount == 0 then
			return ServerUtils.Err("ERR_NO_STARS_TO_SELL", "Aucune étoile vendable sélectionnée.")
		end
	end

	local soldCount = 0
	local stardustEarned = 0
	local newStardustTotal = 0

	local ok, errCode, errMessage = mutateProfile(player, "SellStars", function(profile: Types.PlayerProfile): (boolean, Types.ErrorCode?, string?)
		local tradeManager = Services.GetOptional("TradeManager") :: ServerTypes.TradeManagerApi?
		local launchBonuses = Services.GetOptional("LaunchBonuses") :: ServerTypes.LaunchBonusesApi?
		local sellMult = CodexRewards.GetSellValueMultiplier(profile)
		local launchMult = if launchBonuses then launchBonuses.GetLaunchStardustMultiplier() else 1.0
		local totalSellMult = sellMult * launchMult

		if sellAllUnlocked then
			local remaining: { Types.CaughtStarEntry } = {}
			local localSoldCount = 0
			local localEarned = 0

			for _, entry in ipairs(profile.StarInventory) do
				local isLockedInTrade = tradeManager ~= nil
					and tradeManager.IsEntryLockedInTrade(player.UserId, entry.EntryId)
				if entry.Locked == true or isLockedInTrade then
					table.insert(remaining, entry)
				else
					localSoldCount += 1
					localEarned += math.max(0, math.floor(entry.StardustValue))
				end
			end

			if localSoldCount == 0 then
				return false, "ERR_NO_STARS_TO_SELL", "Aucune étoile vendable dans ton sac."
			end

			if localEarned > 0 then
				localEarned = math.max(1, math.floor(localEarned * totalSellMult + 0.5))
			end

			profile.StarInventory = remaining
			profile.Stardust += localEarned
			profile.Stats.TotalStardustEarned += localEarned

			soldCount = localSoldCount
			stardustEarned = localEarned
			newStardustTotal = profile.Stardust
			return true, nil, nil
		else
			-- Pass 1: validate before any mutation (refuse if any targeted star is in trade or locked)
			local matchedCount = 0
			for _, entry in ipairs(profile.StarInventory) do
				if targetIds[entry.EntryId] then
					if tradeManager ~= nil and tradeManager.IsEntryLockedInTrade(player.UserId, entry.EntryId) then
						return false,
							"ERR_TRADE_ITEM_LOCKED",
							"Impossible de vendre une étoile engagée dans un échange en cours."
					end
					if entry.Locked == true then
						return false, "ERR_STAR_LOCKED", "Déverrouille cette étoile avant de la vendre."
					end
					matchedCount += 1
				end
			end

			if matchedCount == 0 then
				return false, "ERR_NO_STARS_TO_SELL", "Aucune étoile vendable trouvée dans ton sac."
			end

			-- Pass 2: apply sale
			local remaining: { Types.CaughtStarEntry } = {}
			local localSoldCount = 0
			local localEarned = 0

			for _, entry in ipairs(profile.StarInventory) do
				if targetIds[entry.EntryId] then
					localSoldCount += 1
					localEarned += math.max(0, math.floor(entry.StardustValue))
				else
					table.insert(remaining, entry)
				end
			end

			if localEarned > 0 then
				localEarned = math.max(1, math.floor(localEarned * totalSellMult + 0.5))
			end

			profile.StarInventory = remaining
			profile.Stardust += localEarned
			profile.Stats.TotalStardustEarned += localEarned

			soldCount = localSoldCount
			stardustEarned = localEarned
			newStardustTotal = profile.Stardust
			return true, nil, nil
		end
	end)

	if not ok then
		return ServerUtils.Err(errCode or "ERR_INTERNAL", errMessage or "Impossible de vendre ces étoiles.")
	end

	return ServerUtils.Ok({
		soldCount = soldCount,
		stardustEarned = stardustEarned,
		newStardustTotal = newStardustTotal,
	})
end

RequestToggleStarLockRemote.OnServerInvoke = function(player: Player, payload: any): Types.ApiResponse<Types.ToggleStarLockResultData>
	if not SecurityGuard.CheckRateLimit(player, "RequestToggleStarLock", 20) then
		return SecurityGuard.RateLimitedError()
	end

	if not cooldowns:CheckAndConsume(player.UserId, "RequestToggleStarLock", COOLDOWN_TOGGLE_LOCK) then
		return ServerUtils.Err("ERR_COOLDOWN_ACTIVE", "Merci de patienter un instant.")
	end

	local payloadTbl = SecurityGuard.ValidateTable(payload)
	if not payloadTbl then
		return ServerUtils.Err("ERR_INVALID_PAYLOAD", "Requête de verrouillage invalide.")
	end

	local entryId = SecurityGuard.ValidateString(payloadTbl.entryId, 1, 64)
	local rawLocked = payloadTbl.locked

	if not entryId or type(rawLocked) ~= "boolean" then
		return ServerUtils.Err("ERR_INVALID_PAYLOAD", "Paramètres de verrouillage invalides.")
	end

	local tradeManager = Services.GetOptional("TradeManager") :: ServerTypes.TradeManagerApi?
	if tradeManager ~= nil and tradeManager.IsEntryLockedInTrade(player.UserId, entryId) then
		return ServerUtils.Err(
			"ERR_TRADE_ITEM_LOCKED",
			"Impossible de modifier le verrouillage d'une étoile en cours d'échange."
		)
	end

	local locked = rawLocked :: boolean

	local ok, errCode, errMessage = mutateProfile(player, "ToggleStarLock", function(profile: Types.PlayerProfile): (boolean, Types.ErrorCode?, string?)
		local activeTradeManager = Services.GetOptional("TradeManager") :: ServerTypes.TradeManagerApi?
		if activeTradeManager ~= nil and activeTradeManager.IsEntryLockedInTrade(player.UserId, entryId) then
			return false,
				"ERR_TRADE_ITEM_LOCKED",
				"Impossible de modifier le verrouillage d'une étoile en cours d'échange."
		end

		for _, entry in ipairs(profile.StarInventory) do
			if entry.EntryId == entryId then
				entry.Locked = locked
				return true, nil, nil
			end
		end
		return false, "ERR_STAR_NOT_FOUND", "Cette étoile est introuvable dans ton sac."
	end)

	if not ok then
		return ServerUtils.Err(errCode or "ERR_INTERNAL", errMessage or "Impossible de modifier le verrouillage.")
	end

	return ServerUtils.Ok({
		entryId = entryId,
		locked = locked,
	})
end

RequestMarkIntroSeenEvent.OnServerEvent:Connect(function(player: Player)
	if not SecurityGuard.CheckRateLimit(player, "RequestMarkIntroSeen", 5) then
		return
	end

	local profile = getProfile(player)
	if not profile or profile.IntroSeen == true then
		return
	end

	mutateProfile(player, "IntroSeen", function(p: Types.PlayerProfile): (boolean, Types.ErrorCode?, string?)
		if p.IntroSeen then
			return false, nil, nil
		end
		p.IntroSeen = true
		return true, nil, nil
	end)
end)
