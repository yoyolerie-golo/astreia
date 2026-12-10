--!strict
--[[
	ASTREIA - Roblox Badges Manager (V5 Phase 13)
	Integrates Roblox BadgeService cleanly with 6 configurable badges in Config.Badges:
	  - FirstStar      : Premiere Etoile (TotalStarsCaught >= 1)
	  - FirstMythic    : Premiere Mythique (BestRarityOrder >= 6 or AstreiaHeart unlocked)
	  - MutationHunter : Chasseur de Mutations (3+ distinct mutations or 10+ mutated catches)
	  - Index100       : Index 100 % (all 10 Codex stars discovered)
	  - DawnKeeperDay7 : Gardien de l'Aube (DailyLogin StreakDay >= 7 or DawnKeeper title)
	  - ForgeMaster    : Maitre de la Forge (TotalForges >= 5)
	When BadgeId == 0, AwardBadge is safely skipped (0 errors in Studio/pre-launch) while still
	tracking profile.UnlockedBadges and emitting BadgeUnlocked to the client.
	ServerScriptService.Server.BadgeManager
]]

local BadgeService = game:GetService("BadgeService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Types = require(Shared:WaitForChild("Types"))
local Remotes = require(Shared:WaitForChild("Remotes"))

local ServerFolder = assert(script.Parent, "[ASTREIA.BadgeManager] script.Parent est introuvable.")
local Services = require(ServerFolder:WaitForChild("Services"))
local ServerTypes = require(ServerFolder:WaitForChild("ServerTypes"))
local CodexRewards = require(ServerFolder:WaitForChild("CodexRewards"))

-- ============================================================================
-- Dependencies & Remotes
-- ============================================================================

local DataStoreManager: ServerTypes.DataStoreManagerApi = Services.WaitFor("DataStoreManager")
local BadgeUnlockedEvent = Remotes.GetEvent("BadgeUnlocked")

-- ============================================================================
-- Constants & In-Flight Deduplication State
-- ============================================================================

local MUTATION_HUNTER_DISTINCT_REQUIRED = 3
local MUTATION_HUNTER_TOTAL_REQUIRED = 10
local FORGE_MASTER_REQUIRED = 5
local MYTHIC_RARITY_ORDER = 6

-- userId -> { [BadgeKey]: boolean } preventing concurrent BadgeService calls for the same badge
local robloxSyncedByUser: { [number]: { [Types.BadgeKey]: boolean } } = {}
local inFlightByUser: { [number]: { [Types.BadgeKey]: boolean } } = {}

-- ============================================================================
-- Eligibility Checks (Pure Functions on PlayerProfile)
-- ============================================================================

local function countMutations(profile: Types.PlayerProfile): (number, number)
	local distinct = 0
	local total = 0
	for _, count in pairs(profile.DiscoveredMutations) do
		if type(count) == "number" and count > 0 then
			distinct += 1
			total += count
		end
	end
	return distinct, total
end

local function isBadgeEarned(profile: Types.PlayerProfile, badgeKey: Types.BadgeKey): boolean
	if badgeKey == "FirstStar" then
		return profile.Stats.TotalStarsCaught >= 1
	elseif badgeKey == "FirstMythic" then
		return profile.Stats.BestRarityOrder >= MYTHIC_RARITY_ORDER
			or (profile.UnlockedAuras.AstreiaHeart or 0) >= 1
	elseif badgeKey == "MutationHunter" then
		local distinct, total = countMutations(profile)
		return distinct >= MUTATION_HUNTER_DISTINCT_REQUIRED or total >= MUTATION_HUNTER_TOTAL_REQUIRED
	elseif badgeKey == "Index100" then
		local index100Milestone = Config.IndexMilestonesById.Index100
		local requiredStars = if index100Milestone then index100Milestone.RequiredStars else 10
		return CodexRewards.CountDiscoveredStars(profile) >= requiredStars
	elseif badgeKey == "DawnKeeperDay7" then
		return profile.DailyLogin.StreakDay >= 7 or profile.UnlockedTitles.DawnKeeper == true
	elseif badgeKey == "ForgeMaster" then
		return (profile.Stats.TotalForges or 0) >= FORGE_MASTER_REQUIRED
	end

	return false
end

-- ============================================================================
-- Roblox BadgeService Safe Award Helper
-- ============================================================================

local function awardViaRobloxAsync(player: Player, badgeCfg: Types.BadgeConfig): boolean
	if badgeCfg.BadgeId <= 0 then
		return false
	end

	local userId = player.UserId
	local syncedMap = robloxSyncedByUser[userId]
	if syncedMap and syncedMap[badgeCfg.Key] then
		return true
	end

	local inFlightMap = inFlightByUser[userId]
	if not inFlightMap then
		inFlightMap = {}
		inFlightByUser[userId] = inFlightMap
	end
	if inFlightMap[badgeCfg.Key] then
		return false
	end
	inFlightMap[badgeCfg.Key] = true

	local awarded = false
	local hasOk, alreadyHas = pcall(function(): boolean
		return BadgeService:UserHasBadgeAsync(userId, badgeCfg.BadgeId)
	end)

	if hasOk and alreadyHas then
		awarded = true
	else
		local awardOk, awardRes = pcall(function(): boolean
			return BadgeService:AwardBadge(userId, badgeCfg.BadgeId)
		end)
		if awardOk and awardRes then
			awarded = true
		elseif not awardOk and RunService:IsStudio() then
			warn(string.format(
				"[ASTREIA.BadgeManager] Échec AwardBadge (%s / %d) pour %s : %s",
				badgeCfg.Key,
				badgeCfg.BadgeId,
				player.Name,
				tostring(awardRes)
			))
		end
	end

	if player.Parent == Players then
		if awarded then
			local map = robloxSyncedByUser[userId]
			if not map then
				map = {}
				robloxSyncedByUser[userId] = map
			end
			map[badgeCfg.Key] = true
		end
	end

	if inFlightByUser[userId] then
		inFlightByUser[userId][badgeCfg.Key] = nil
	end

	return awarded
end

-- ============================================================================
-- Main Player Badge Evaluation
-- ============================================================================

local function evaluatePlayer(player: Player, _reason: string?)
	if player.Parent ~= Players then
		return
	end

	local profile = DataStoreManager.GetProfile(player)
	if not profile then
		return
	end

	local existingMap = profile.UnlockedBadges or {}
	local newlyUnlocked: { Types.BadgeConfig } = {}
	local retroactiveSync: { Types.BadgeConfig } = {}

	for _, badgeCfg in ipairs(Config.Badges) do
		local alreadyRecorded = existingMap[badgeCfg.Key] == true
		if alreadyRecorded then
			-- Retroactively award via BadgeService if BadgeId was configured after player earned it
			if badgeCfg.BadgeId > 0 then
				local synced = robloxSyncedByUser[player.UserId]
				if not synced or not synced[badgeCfg.Key] then
					table.insert(retroactiveSync, badgeCfg)
				end
			end
		elseif isBadgeEarned(profile, badgeCfg.Key) then
			table.insert(newlyUnlocked, badgeCfg)
		end
	end

	-- Sync any retroactive Roblox badges quietly in background
	if #retroactiveSync > 0 then
		task.spawn(function()
			for _, badgeCfg in ipairs(retroactiveSync) do
				if player.Parent ~= Players then
					return
				end
				awardViaRobloxAsync(player, badgeCfg)
			end
		end)
	end

	if #newlyUnlocked == 0 then
		return
	end

	local committedKeys: { Types.BadgeConfig } = {}
	local ok = DataStoreManager.MutateProfile(
		player,
		"BadgeUnlock",
		function(mutableProfile: Types.PlayerProfile): (boolean, Types.ErrorCode?, string?)
			local badges = mutableProfile.UnlockedBadges
			if not badges then
				badges = {}
				mutableProfile.UnlockedBadges = badges
			end

			local changed = false
			for _, badgeCfg in ipairs(newlyUnlocked) do
				if not badges[badgeCfg.Key] then
					badges[badgeCfg.Key] = true
					table.insert(committedKeys, badgeCfg)
					changed = true
				end
			end

			return changed, nil, nil
		end
	)

	if not ok or #committedKeys == 0 then
		return
	end

	-- Award via BadgeService asynchronously and notify client
	for _, badgeCfg in ipairs(committedKeys) do
		task.spawn(function()
			if player.Parent ~= Players then
				return
			end

			local awardedViaRoblox = awardViaRobloxAsync(player, badgeCfg)

			if RunService:IsStudio() then
				print(string.format(
					"[ASTREIA.BadgeManager] Badge '%s' (%s) débloqué pour %s (BadgeId=%d, Roblox=%s).",
					badgeCfg.DisplayName,
					badgeCfg.Key,
					player.Name,
					badgeCfg.BadgeId,
					tostring(awardedViaRoblox)
				))
			end

			if player.Parent == Players then
				local payload: Types.BadgeUnlockedPayload = {
					badgeKey = badgeCfg.Key,
					badgeId = badgeCfg.BadgeId,
					displayName = badgeCfg.DisplayName,
					description = badgeCfg.Description,
					awardedViaRoblox = awardedViaRoblox,
				}
				BadgeUnlockedEvent:FireClient(player, payload)
			end
		end)
	end
end

-- ============================================================================
-- Lifecycle & Service Registration
-- ============================================================================

local function onPlayerAdded(player: Player)
	task.spawn(function()
		local profile = DataStoreManager.WaitForProfile(player, 15)
		if not profile or player.Parent ~= Players then
			return
		end
		evaluatePlayer(player, "InitialSync")
	end)
end

Players.PlayerAdded:Connect(onPlayerAdded)
Players.PlayerRemoving:Connect(function(player: Player)
	robloxSyncedByUser[player.UserId] = nil
	inFlightByUser[player.UserId] = nil
end)

for _, existingPlayer in ipairs(Players:GetPlayers()) do
	onPlayerAdded(existingPlayer)
end

local function emitTestBadgeForStudio(player: Player, badgeKey: Types.BadgeKey?): boolean
	if not RunService:IsStudio() then
		return false
	end

	if player.Parent ~= Players then
		return false
	end

	local targetKey: Types.BadgeKey = badgeKey or "ForgeMaster"
	local badgeCfg = Config.BadgesByKey[targetKey] or Config.BadgesByKey.ForgeMaster or Config.Badges[1]
	if not badgeCfg then
		return false
	end

	local payload: Types.BadgeUnlockedPayload = {
		badgeKey = badgeCfg.Key,
		badgeId = badgeCfg.BadgeId,
		displayName = badgeCfg.DisplayName,
		description = badgeCfg.Description,
		awardedViaRoblox = false,
	}
	BadgeUnlockedEvent:FireClient(player, payload)

	print(string.format(
		"[ASTREIA.BadgeManager] Badge de démonstration '%s' (%s) émis en Studio pour %s (profil non modifié).",
		badgeCfg.DisplayName,
		badgeCfg.Key,
		player.Name
	))

	return true
end

local api: ServerTypes.BadgeManagerApi = {
	EvaluatePlayer = evaluatePlayer,
	EmitTestBadgeForStudio = emitTestBadgeForStudio,
}

Services.Register("BadgeManager", api)
print(string.format("[ASTREIA.BadgeManager] Actif (%d badges configurés).", #Config.Badges))
