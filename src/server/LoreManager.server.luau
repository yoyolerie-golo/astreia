--!strict
--[[
	ASTREIA - Lore Fragments Manager (V7 Phase 4)
	Server-authoritative collection of the 10 poetic Lore Fragments scattered
	across SanctuaryIsle, WhisperingAtoll, and CelestialSpire.
	Enforces SecurityGuard rate limiting, strict anti-duplication, 3D + horizontal
	proximity validation, Stardust rewards, and automatic unlock of the exclusive
	"StarArchivist" ("Archiviste des Étoiles") title upon collecting all 10 fragments.
	ServerScriptService.Server.LoreManager
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Types = require(Shared:WaitForChild("Types"))
local Remotes = require(Shared:WaitForChild("Remotes"))

local ServerFolder = assert(script.Parent, "[ASTREIA.LoreManager] script.Parent est introuvable.")
local Services = require(ServerFolder:WaitForChild("Services"))
local ServerUtils = require(ServerFolder:WaitForChild("ServerUtils"))
local ServerTypes = require(ServerFolder:WaitForChild("ServerTypes"))
local SecurityGuard = require(ServerFolder:WaitForChild("SecurityGuard"))

-- ============================================================================
-- Constants & Dependencies
-- ============================================================================

local RATE_LIMIT_COLLECT_PER_WINDOW = 10
local MAX_COLLECT_DISTANCE_3D = 38
local MAX_COLLECT_DISTANCE_HORIZONTAL = 32

local DataStoreManager: ServerTypes.DataStoreManagerApi = Services.WaitFor("DataStoreManager")
local RequestCollectLoreFragmentRemote = Remotes.GetFunction("RequestCollectLoreFragment")

-- ============================================================================
-- Helpers
-- ============================================================================

local function getLoreFragmentConfig(fragmentId: string): Types.LoreFragmentConfig?
	return (Config.LoreFragmentsById :: { [string]: Types.LoreFragmentConfig })[fragmentId]
end

local function countFoundFragments(foundMap: { [Types.LoreFragmentId]: boolean }?): number
	if not foundMap then
		return 0
	end
	local count = 0
	for fragId, found in pairs(foundMap) do
		if found == true and getLoreFragmentConfig(fragId) ~= nil then
			count += 1
		end
	end
	return count
end

-- ============================================================================
-- RemoteFunction: RequestCollectLoreFragment
-- ============================================================================

RequestCollectLoreFragmentRemote.OnServerInvoke = function(
	player: Player,
	payload: any
): Types.ApiResponse<Types.CollectLoreFragmentResult>
	if not SecurityGuard.CheckRateLimit(player, "RequestCollectLoreFragment", RATE_LIMIT_COLLECT_PER_WINDOW) then
		return SecurityGuard.RateLimitedError()
	end

	local payloadTbl = SecurityGuard.ValidateTable(payload)
	if not payloadTbl then
		return ServerUtils.Err("ERR_INVALID_PAYLOAD", "Requête de fragment d'histoire invalide.")
	end

	local rawFragmentId = SecurityGuard.ValidateString(payloadTbl.fragmentId, 1, 32)
	if not rawFragmentId then
		return ServerUtils.Err("ERR_FRAGMENT_NOT_FOUND", "Ce fragment d'histoire est introuvable.")
	end

	local fragCfg = getLoreFragmentConfig(rawFragmentId)
	if not fragCfg then
		return ServerUtils.Err("ERR_FRAGMENT_NOT_FOUND", "Ce fragment d'histoire est introuvable.")
	end

	local currentProfile = DataStoreManager.GetProfile(player)
	if not currentProfile then
		return ServerUtils.Err("ERR_PROFILE_NOT_LOADED", "Ton profil stellaire est encore en cours de chargement.")
	end

	if currentProfile.FoundLoreFragments and currentProfile.FoundLoreFragments[fragCfg.Id] == true then
		return ServerUtils.Err("ERR_FRAGMENT_ALREADY_FOUND", "Tu as déjà recueilli ce fragment d'histoire.")
	end

	local playerPos = SecurityGuard.GetAlivePlayerPosition(player)
	if not playerPos then
		return ServerUtils.Err("ERR_OUT_OF_RANGE", "Approche-toi de la stèle pour déchiffrer ce fragment.")
	end

	local delta = playerPos - fragCfg.Position
	local dist3D = delta.Magnitude
	local distHorizontal = math.sqrt(delta.X * delta.X + delta.Z * delta.Z)
	if dist3D > MAX_COLLECT_DISTANCE_3D or distHorizontal > MAX_COLLECT_DISTANCE_HORIZONTAL then
		SecurityGuard.RecordSuspiciousActivity(player, "LoreOutOfRange:" .. fragCfg.Id)
		return ServerUtils.Err("ERR_OUT_OF_RANGE", "Tu es trop loin de cette stèle pour recueillir le fragment.")
	end

	local totalCount = #Config.LoreFragments
	local foundCount = 0
	local stardustGranted = 0
	local completedAll = false
	local unlockedTitleId: Types.TitleId? = nil

	local ok, errCode, errMessage = DataStoreManager.MutateProfile(
		player,
		"LoreFragmentCollected",
		function(profile: Types.PlayerProfile): (boolean, Types.ErrorCode?, string?)
			local foundMap = profile.FoundLoreFragments
			if not foundMap then
				foundMap = {}
				profile.FoundLoreFragments = foundMap
			end

			if foundMap[fragCfg.Id] == true then
				return false, "ERR_FRAGMENT_ALREADY_FOUND", "Tu as déjà recueilli ce fragment d'histoire."
			end

			foundMap[fragCfg.Id] = true

			local baseReward = math.max(0, math.floor(fragCfg.StardustReward))
			local granted = baseReward
			if baseReward > 0 then
				profile.Stardust += baseReward
				profile.Stats.TotalStardustEarned += baseReward
			end

			local currentFound = countFoundFragments(foundMap)
			local isComplete = totalCount > 0 and currentFound >= totalCount
			local titleUnlocked: Types.TitleId? = nil

			if isComplete then
				local completionTitleId = Config.LoreCompletionReward.TitleId
				if profile.UnlockedTitles[completionTitleId] ~= true then
					profile.UnlockedTitles[completionTitleId] = true
					titleUnlocked = completionTitleId

					local completionBonus = math.max(0, math.floor(Config.LoreCompletionReward.Stardust))
					if completionBonus > 0 then
						profile.Stardust += completionBonus
						profile.Stats.TotalStardustEarned += completionBonus
						granted += completionBonus
					end
				end
			end

			foundCount = currentFound
			stardustGranted = granted
			completedAll = isComplete
			unlockedTitleId = titleUnlocked
			return true, nil, nil
		end
	)

	if not ok then
		return ServerUtils.Err(
			errCode or "ERR_INTERNAL",
			errMessage or "Impossible de recueillir ce fragment d'histoire."
		)
	end

	if unlockedTitleId ~= nil then
		local social = Services.GetOptional("SocialManager") :: ServerTypes.SocialManagerApi?
		if social then
			social.RefreshPlayerOverhead(player)
		end
	end

	return ServerUtils.Ok({
		fragmentId = fragCfg.Id,
		title = fragCfg.Title,
		loreText = fragCfg.LoreText,
		foundCount = foundCount,
		totalCount = totalCount,
		stardustGranted = stardustGranted,
		completedAll = completedAll,
		unlockedTitleId = unlockedTitleId,
	})
end

-- ============================================================================
-- Internal Service API (used by /testv7 in Phase 5)
-- ============================================================================

local function collectAllForPlayer(player: Player): number
	local newlyCollected = 0
	local unlockedTitle = false

	local ok = DataStoreManager.MutateProfile(
		player,
		"LoreCollectAll",
		function(profile: Types.PlayerProfile): (boolean, Types.ErrorCode?, string?)
			local foundMap = profile.FoundLoreFragments
			if not foundMap then
				foundMap = {}
				profile.FoundLoreFragments = foundMap
			end

			local addedCount = 0
			local grantedStardust = 0
			for _, fragCfg in ipairs(Config.LoreFragments) do
				if foundMap[fragCfg.Id] ~= true then
					foundMap[fragCfg.Id] = true
					addedCount += 1
					grantedStardust += math.max(0, math.floor(fragCfg.StardustReward))
				end
			end

			local completionTitleId = Config.LoreCompletionReward.TitleId
			local justUnlockedTitle = false
			if #Config.LoreFragments > 0 and profile.UnlockedTitles[completionTitleId] ~= true then
				profile.UnlockedTitles[completionTitleId] = true
				justUnlockedTitle = true
				grantedStardust += math.max(0, math.floor(Config.LoreCompletionReward.Stardust))
			end

			if addedCount == 0 and not justUnlockedTitle then
				return false, nil, nil
			end

			if grantedStardust > 0 then
				profile.Stardust += grantedStardust
				profile.Stats.TotalStardustEarned += grantedStardust
			end

			newlyCollected = addedCount
			unlockedTitle = justUnlockedTitle
			return true, nil, nil
		end
	)

	if ok and unlockedTitle then
		local social = Services.GetOptional("SocialManager") :: ServerTypes.SocialManagerApi?
		if social then
			social.RefreshPlayerOverhead(player)
		end
	end

	return newlyCollected
end

local api: ServerTypes.LoreManagerApi = {
	CollectAllForPlayer = collectAllForPlayer,
}

Services.Register("LoreManager", api)
