--!strict
--[[
	ASTREIA - Authoritative Monetization, Gamepasses, DevProducts & Friend Luck Manager (V2 Phase 6)
	Handles:
	- Gamepass ownership verification (UserOwnsGamePassAsync + PromptGamePassPurchaseFinished)
	- VIPGolden title unlocking, inventory capacity bonuses, luck multipliers & AutoRoll unlock
	- Idempotent Developer Product processing via MarketplaceService.ProcessReceipt
	  backed by ASTREIA_Receipts_v1 DataStore (with automatic Studio/offline memory fallback)
	- Shared Blessing server weather purchases + thank-you Stardust rolls
	- Roblox Friend luck bonus (+5% per friend on server, capped at +20%) with pair caching
	- Replicated Player attributes & Domain H Remotes (GetMonetizationState, RequestPromptPurchase, MonetizationUpdated)
	ServerScriptService.Server.MonetizationManager
]]

local DataStoreService = game:GetService("DataStoreService")
local MarketplaceService = game:GetService("MarketplaceService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Types = require(Shared:WaitForChild("Types"))
local Remotes = require(Shared:WaitForChild("Remotes"))

local ServerFolder = assert(script.Parent, "[ASTREIA.MonetizationManager] script.Parent est introuvable.")
local Services = require(ServerFolder:WaitForChild("Services"))
local ServerUtils = require(ServerFolder:WaitForChild("ServerUtils"))
local ServerTypes = require(ServerFolder:WaitForChild("ServerTypes"))
local SecurityGuard = require(ServerFolder:WaitForChild("SecurityGuard"))

-- ============================================================================
-- Dependencies & Remotes
-- ============================================================================

local DataStoreManager: ServerTypes.DataStoreManagerApi = Services.WaitFor("DataStoreManager")
local WeatherSystem: ServerTypes.WeatherSystemApi = Services.WaitFor("WeatherSystem")

local GetMonetizationStateRemote = Remotes.GetFunction("GetMonetizationState")
local RequestPromptPurchaseRemote = Remotes.GetFunction("RequestPromptPurchase")
local MonetizationUpdatedEvent = Remotes.GetEvent("MonetizationUpdated")

-- ============================================================================
-- Constants
-- ============================================================================

local RECEIPTS_DATASTORE_NAME = "ASTREIA_Receipts_v1"
local RETRY_BACKOFF_SECONDS: { number } = { 0.5, 1.5, 3.0 }

local COOLDOWN_GET_STATE = 1.0
local COOLDOWN_PROMPT_PURCHASE = 1.0

local RATE_LIMIT_GET_STATE = 12
local RATE_LIMIT_PROMPT_PURCHASE = 10

local NOT_CONFIGURED_MESSAGE =
	"ID Roblox non encore configuré dans Config.luau (teste en Studio avec /grantpass ou /buyproduct)."

-- ============================================================================
-- Catalog Lookup Maps
-- ============================================================================

local gamepassByAssetId: { [number]: Types.GamepassConfig } = {}
for _, passCfg in ipairs(Config.Gamepasses) do
	if passCfg.AssetId > 0 then
		gamepassByAssetId[passCfg.AssetId] = passCfg
	end
end

local devProductByProductId: { [number]: Types.DevProductConfig } = {}
for _, prodCfg in ipairs(Config.DevProducts) do
	if prodCfg.ProductId > 0 then
		devProductByProductId[prodCfg.ProductId] = prodCfg
	end
end

-- ============================================================================
-- Internal State
-- ============================================================================

local receiptsDataStore: GlobalDataStore? = nil
local receiptsMemoryFallback = false
local processedReceiptsCache: { [string]: boolean } = {}
local processingReceiptsInFlight: { [string]: boolean } = {}

local ownedPasses: { [number]: { [Types.GamepassKey]: boolean } } = {}
local initializedUsers: { [number]: boolean } = {}
local friendCountByUser: { [number]: number } = {}
local friendshipCache: { [string]: boolean } = {}

local isRecalculatingFriends = false
local recalcFriendsPending = false

local cooldowns = ServerUtils.CreateCooldownTracker()

-- ============================================================================
-- Receipt DataStore Initialization & Helpers
-- ============================================================================

local function isStudioApiUnavailableError(errText: string): boolean
	if not RunService:IsStudio() then
		return false
	end
	local lower = string.lower(errText)
	return string.find(lower, "studio access to apis", 1, true) ~= nil
		or string.find(lower, "403", 1, true) ~= nil
		or string.find(lower, "502", 1, true) ~= nil
		or string.find(lower, "api services", 1, true) ~= nil
end

local function enableReceiptsMemoryFallback(reason: string)
	if not receiptsMemoryFallback then
		receiptsMemoryFallback = true
		warn(string.format(
			"[ASTREIA.MonetizationManager] Bascule en cache mémoire pour %s (Studio/hors-ligne) : %s",
			RECEIPTS_DATASTORE_NAME,
			reason
		))
	end
end

do
	local ok, storeOrErr = pcall(function(): GlobalDataStore
		return DataStoreService:GetDataStore(RECEIPTS_DATASTORE_NAME)
	end)
	if ok and storeOrErr then
		receiptsDataStore = storeOrErr
	else
		enableReceiptsMemoryFallback(tostring(storeOrErr))
	end
end

local function buildReceiptKey(purchaseId: string): string
	local prefix = "rcpt_"
	local maxIdLen = 50 - #prefix
	local safeId = if #purchaseId > maxIdLen then string.sub(purchaseId, 1, maxIdLen) else purchaseId
	return prefix .. safeId
end

-- Returns (checkSucceeded, alreadyProcessed)
local function checkReceiptAlreadyProcessed(purchaseId: string): (boolean, boolean)
	if processedReceiptsCache[purchaseId] then
		return true, true
	end

	local store = receiptsDataStore
	if receiptsMemoryFallback or not store then
		return true, false
	end

	local key = buildReceiptKey(purchaseId)
	local lastErr = "unknown"

	for attempt = 1, #RETRY_BACKOFF_SECONDS + 1 do
		local ok, value = pcall(function(): any
			return store:GetAsync(key)
		end)
		if ok then
			if value ~= nil then
				processedReceiptsCache[purchaseId] = true
				return true, true
			end
			return true, false
		end

		lastErr = tostring(value)
		if isStudioApiUnavailableError(lastErr) then
			enableReceiptsMemoryFallback(lastErr)
			return true, processedReceiptsCache[purchaseId] == true
		end

		local backoff = RETRY_BACKOFF_SECONDS[attempt]
		if backoff then
			task.wait(backoff)
		end
	end

	warn(string.format(
		"[ASTREIA.MonetizationManager] Impossible de vérifier le reçu '%s' dans %s : %s",
		purchaseId,
		RECEIPTS_DATASTORE_NAME,
		lastErr
	))
	return false, false
end

local function persistProcessedReceipt(
	purchaseId: string,
	playerId: number,
	productId: number,
	productKey: Types.DevProductKey
): boolean
	processedReceiptsCache[purchaseId] = true

	local store = receiptsDataStore
	if receiptsMemoryFallback or not store then
		return true
	end

	local key = buildReceiptKey(purchaseId)
	local record = {
		PlayerId = playerId,
		ProductId = productId,
		Key = productKey,
		ProcessedAt = os.time(),
	}

	local lastErr = "unknown"
	for attempt = 1, #RETRY_BACKOFF_SECONDS + 1 do
		local ok, err = pcall(function()
			store:SetAsync(key, record)
		end)
		if ok then
			return true
		end

		lastErr = tostring(err)
		if isStudioApiUnavailableError(lastErr) then
			enableReceiptsMemoryFallback(lastErr)
			return true
		end

		local backoff = RETRY_BACKOFF_SECONDS[attempt]
		if backoff then
			task.wait(backoff)
		end
	end

	warn(string.format(
		"[ASTREIA.MonetizationManager] Échec d'écriture du reçu '%s' dans %s : %s",
		purchaseId,
		RECEIPTS_DATASTORE_NAME,
		lastErr
	))
	return false
end

-- ============================================================================
-- Gamepass & Perks Computation Helpers
-- ============================================================================

local function createDefaultOwnedPasses(): { [Types.GamepassKey]: boolean }
	return {
		DoubleLuck = false,
		VIPGolden = false,
		ExtraStorage50 = false,
		AutoRollGacha = false,
	}
end

local function getOrInitOwnedPasses(userId: number): { [Types.GamepassKey]: boolean }
	local map = ownedPasses[userId]
	if not map then
		map = createDefaultOwnedPasses()
		ownedPasses[userId] = map
	end
	return map
end

local function cloneOwnedPasses(map: { [Types.GamepassKey]: boolean }): { [Types.GamepassKey]: boolean }
	local copy: { [Types.GamepassKey]: boolean } = {
		DoubleLuck = map.DoubleLuck == true,
		VIPGolden = map.VIPGolden == true,
		ExtraStorage50 = map.ExtraStorage50 == true,
		AutoRollGacha = map.AutoRollGacha == true,
	}
	return copy
end

local function computeGamepassPerks(userId: number): (number, number, boolean, boolean, boolean)
	local owned = getOrInitOwnedPasses(userId)
	local gamepassLuck = 1.0
	local extraSlots = 0
	local hasAutoRoll = false
	local isVIP = false
	local hasDoubleLuck = false

	for _, cfg in ipairs(Config.Gamepasses) do
		if owned[cfg.Key] == true then
			if cfg.LuckMultiplier ~= nil and cfg.LuckMultiplier > 0 then
				gamepassLuck *= cfg.LuckMultiplier
			end
			if cfg.ExtraInventorySlots ~= nil and cfg.ExtraInventorySlots > 0 then
				extraSlots += cfg.ExtraInventorySlots
			end
			if cfg.UnlocksAutoRoll == true then
				hasAutoRoll = true
			end
			if cfg.Key == "VIPGolden" then
				isVIP = true
			elseif cfg.Key == "DoubleLuck" then
				hasDoubleLuck = true
			end
		end
	end

	local effectiveMaxInventory = Config.Gameplay.MaxInventoryStars + extraSlots
	return gamepassLuck, effectiveMaxInventory, hasAutoRoll, isVIP, hasDoubleLuck
end

local function getFriendLuckMultiplier(friendCount: number): number
	local clampedCount = math.max(0, friendCount)
	local bonus = math.min(Config.Social.MaxFriendLuckBonus, clampedCount * Config.Social.FriendLuckPerFriend)
	return 1 + bonus
end

local function buildPlayerState(player: Player): Types.PlayerMonetizationState
	local userId = player.UserId
	local owned = getOrInitOwnedPasses(userId)
	local gamepassLuck, effectiveMaxInventory, hasAutoRoll, isVIP = computeGamepassPerks(userId)
	local friendCount = friendCountByUser[userId] or 0
	local friendLuck = getFriendLuckMultiplier(friendCount)

	return {
		OwnedGamepasses = cloneOwnedPasses(owned),
		EffectiveMaxInventory = effectiveMaxInventory,
		GamepassLuckMultiplier = gamepassLuck,
		FriendLuckMultiplier = friendLuck,
		FriendCountOnServer = friendCount,
		HasAutoRoll = hasAutoRoll,
		IsVIP = isVIP,
		QueuedWeatherCount = WeatherSystem.GetQueueLength(),
	}
end

local function syncPlayerAttributes(player: Player)
	if player.Parent == nil then
		return
	end

	local userId = player.UserId
	local _, effectiveMaxInventory, hasAutoRoll, isVIP, hasDoubleLuck = computeGamepassPerks(userId)
	local friendCount = friendCountByUser[userId] or 0
	local friendLuck = getFriendLuckMultiplier(friendCount)

	player:SetAttribute("HasDoubleLuck", hasDoubleLuck)
	player:SetAttribute("IsVIP", isVIP)
	player:SetAttribute("HasAutoRoll", hasAutoRoll)
	player:SetAttribute("MaxInventoryStars", effectiveMaxInventory)
	player:SetAttribute("FriendCountOnServer", friendCount)
	player:SetAttribute("FriendLuckMultiplier", friendLuck)
end

local function pushMonetizationUpdate(player: Player)
	if player.Parent == nil then
		return
	end
	MonetizationUpdatedEvent:FireClient(player, buildPlayerState(player))
end

local function ensureRewardTitlesUnlocked(player: Player)
	local userId = player.UserId
	local owned = getOrInitOwnedPasses(userId)

	local titlesToUnlock: { Types.TitleId } = {}
	for _, cfg in ipairs(Config.Gamepasses) do
		if owned[cfg.Key] == true and cfg.RewardTitleId ~= nil then
			table.insert(titlesToUnlock, cfg.RewardTitleId)
		end
	end

	if #titlesToUnlock == 0 then
		return
	end

	task.spawn(function()
		local profile = DataStoreManager.GetProfile(player) or DataStoreManager.WaitForProfile(player, 15)
		if not profile or player.Parent == nil then
			return
		end

		local needsUnlock = false
		for _, titleId in ipairs(titlesToUnlock) do
			if not profile.UnlockedTitles[titleId] then
				needsUnlock = true
				break
			end
		end

		if not needsUnlock then
			return
		end

		DataStoreManager.MutateProfile(
			player,
			"VIPTitleUnlock",
			function(p: Types.PlayerProfile): (boolean, Types.ErrorCode?, string?)
				local changed = false
				for _, titleId in ipairs(titlesToUnlock) do
					if not p.UnlockedTitles[titleId] then
						p.UnlockedTitles[titleId] = true
						changed = true
					end
				end
				if not changed then
					return false, "ERR_ALREADY_OWNED", nil
				end
				return true, nil, nil
			end
		)
	end)
end

local function grantGamepassInternal(player: Player, key: Types.GamepassKey)
	if player.Parent == nil then
		return
	end

	local owned = getOrInitOwnedPasses(player.UserId)
	owned[key] = true

	syncPlayerAttributes(player)
	ensureRewardTitlesUnlocked(player)
	pushMonetizationUpdate(player)
end

local function queryGamepassOwnershipWithRetry(userId: number, assetId: number): boolean
	for attempt = 1, #RETRY_BACKOFF_SECONDS + 1 do
		local ok, owns = pcall(function(): boolean
			return MarketplaceService:UserOwnsGamePassAsync(userId, assetId)
		end)
		if ok then
			return owns == true
		end

		local backoff = RETRY_BACKOFF_SECONDS[attempt]
		if backoff then
			task.wait(backoff)
		end
	end

	return false
end

local function loadPlayerGamepasses(player: Player)
	local userId = player.UserId
	getOrInitOwnedPasses(userId)
	syncPlayerAttributes(player)

	task.spawn(function()
		local anyOwned = false
		for _, cfg in ipairs(Config.Gamepasses) do
			if player.Parent == nil then
				return
			end
			if cfg.AssetId > 0 then
				local owns = queryGamepassOwnershipWithRetry(userId, cfg.AssetId)
				if player.Parent == nil then
					return
				end
				if owns then
					local owned = getOrInitOwnedPasses(userId)
					owned[cfg.Key] = true
					anyOwned = true
				end
			end
		end

		if player.Parent == nil then
			return
		end

		syncPlayerAttributes(player)
		if anyOwned then
			ensureRewardTitlesUnlocked(player)
		end
		pushMonetizationUpdate(player)
	end)
end

-- ============================================================================
-- Developer Product Granting & Idempotent ProcessReceipt
-- ============================================================================

local function grantDevProduct(player: Player, prodCfg: Types.DevProductConfig): (boolean, string)
	if prodCfg.TriggerWeatherId ~= nil then
		local weatherId = prodCfg.TriggerWeatherId
		local weatherCfg = Config.WeathersById[weatherId]
		local weatherName = if weatherCfg then weatherCfg.DisplayName else tostring(weatherId)

		-- WeatherSystem.QueuePurchasedWeather applies immediately (if TwilightCalm & empty queue)
		-- or enqueues and broadcasts the Shared Blessing announcement via SocialManager.
		local queuedOk, queuePosition = WeatherSystem.QueuePurchasedWeather(weatherId, player.DisplayName)
		if not queuedOk then
			return false,
				string.format(
					"La file d'attente météo du serveur est pleine (%d/%d).",
					WeatherSystem.GetQueueLength(),
					Config.Social.MaxQueuedWeatherEvents
				)
		end

		local bonusStardust = 0
		if prodCfg.BonusFreeRolls ~= nil and prodCfg.BonusFreeRolls > 0 then
			bonusStardust = prodCfg.BonusFreeRolls * Config.Gacha.SingleRollCost
			local creditOk, errCode, errMsg = DataStoreManager.MutateProfile(
				player,
				"SharedBlessingThankYou",
				function(profile: Types.PlayerProfile): (boolean, Types.ErrorCode?, string?)
					profile.Stardust += bonusStardust
					profile.Stats.TotalStardustEarned += bonusStardust
					return true, nil, nil
				end
			)
			if not creditOk then
				warn(string.format(
					"[ASTREIA.MonetizationManager] Impossible de créditer le bonus de remerciement (%d Stardust) à %s : %s (%s)",
					bonusStardust,
					player.Name,
					tostring(errMsg),
					tostring(errCode)
				))
			end
		end

		local detail = if queuePosition == 0
			then string.format("%s déclenchée immédiatement (+%d Stardust de remerciement).", weatherName, bonusStardust)
			else string.format(
				"%s ajoutée en file (#%d) (+%d Stardust de remerciement).",
				weatherName,
				queuePosition,
				bonusStardust
			)
		return true, detail
	end

	if prodCfg.GrantStardust ~= nil and prodCfg.GrantStardust > 0 then
		local amount = prodCfg.GrantStardust
		local newTotal = 0
		local ok, errCode, errMsg = DataStoreManager.MutateProfile(
			player,
			"DevProductStardust",
			function(profile: Types.PlayerProfile): (boolean, Types.ErrorCode?, string?)
				profile.Stardust += amount
				profile.Stats.TotalStardustEarned += amount
				newTotal = profile.Stardust
				return true, nil, nil
			end
		)
		if not ok then
			return false,
				errMsg or string.format("Impossible de créditer les Stardust (%s).", tostring(errCode))
		end

		return true, string.format("+%d Stardust crédités (Total: %d).", amount, newTotal)
	end

	return false, "Configuration de produit développeur sans effet défini."
end

local function processReceiptInternal(
	purchaseId: string,
	playerId: number,
	productId: number
): Enum.ProductPurchaseDecision
	local prodCfg = devProductByProductId[productId]
	if not prodCfg then
		warn(string.format(
			"[ASTREIA.MonetizationManager] ProcessReceipt : ProductId %d inconnu dans Config.DevProducts.",
			productId
		))
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end

	local checkOk, alreadyProcessed = checkReceiptAlreadyProcessed(purchaseId)
	if not checkOk then
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end
	if alreadyProcessed then
		return Enum.ProductPurchaseDecision.PurchaseGranted
	end

	local player = Players:GetPlayerByUserId(playerId)
	if not player or player.Parent == nil then
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end

	local profile = DataStoreManager.GetProfile(player) or DataStoreManager.WaitForProfile(player, 10)
	if not profile or player.Parent == nil then
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end

	local grantedOk, detail = grantDevProduct(player, prodCfg)
	if not grantedOk then
		warn(string.format(
			"[ASTREIA.MonetizationManager] ProcessReceipt reporté pour %s (%s) : %s",
			player.Name,
			prodCfg.Key,
			detail
		))
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end

	persistProcessedReceipt(purchaseId, playerId, productId, prodCfg.Key)
	pcall(DataStoreManager.SavePlayerNow, player)
	pushMonetizationUpdate(player)

	print(string.format(
		"[ASTREIA.MonetizationManager] Achat DevProduct confirmé pour %s (%s) : %s",
		player.Name,
		prodCfg.Key,
		detail
	))

	return Enum.ProductPurchaseDecision.PurchaseGranted
end

MarketplaceService.ProcessReceipt = function(receiptInfo: { [string]: any }): Enum.ProductPurchaseDecision
	local rawPurchaseId = receiptInfo.PurchaseId
	local rawPlayerId = receiptInfo.PlayerId
	local rawProductId = receiptInfo.ProductId

	if type(rawPurchaseId) ~= "string" or type(rawPlayerId) ~= "number" or type(rawProductId) ~= "number" then
		warn("[ASTREIA.MonetizationManager] ProcessReceipt : payload receiptInfo invalide.")
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end

	local purchaseId = rawPurchaseId :: string
	local playerId = rawPlayerId :: number
	local productId = rawProductId :: number

	if processedReceiptsCache[purchaseId] then
		return Enum.ProductPurchaseDecision.PurchaseGranted
	end

	if processingReceiptsInFlight[purchaseId] then
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end

	processingReceiptsInFlight[purchaseId] = true
	local ok, decision = pcall(processReceiptInternal, purchaseId, playerId, productId)
	processingReceiptsInFlight[purchaseId] = nil

	if not ok then
		warn(string.format(
			"[ASTREIA.MonetizationManager] Erreur interne dans ProcessReceipt (%s) : %s",
			purchaseId,
			tostring(decision)
		))
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end

	return decision :: Enum.ProductPurchaseDecision
end

MarketplaceService.PromptGamePassPurchaseFinished:Connect(
	function(player: Player, gamePassId: number, wasPurchased: boolean)
		if not wasPurchased then
			return
		end
		if not player or player.Parent == nil then
			return
		end

		local passCfg = gamepassByAssetId[gamePassId]
		if not passCfg then
			return
		end

		grantGamepassInternal(player, passCfg.Key)
		print(string.format(
			"[ASTREIA.MonetizationManager] Gamepass '%s' accordé à %s (AssetId=%d).",
			passCfg.Key,
			player.Name,
			gamePassId
		))
	end
)

-- ============================================================================
-- Roblox Friend Bonus Calculation (Cached by Pair)
-- ============================================================================

local function makePairKey(userIdA: number, userIdB: number): string
	if userIdA < userIdB then
		return tostring(userIdA) .. ":" .. tostring(userIdB)
	end
	return tostring(userIdB) .. ":" .. tostring(userIdA)
end

local function pruneFriendshipCacheForUser(userId: number)
	local prefix = tostring(userId) .. ":"
	local suffix = ":" .. tostring(userId)
	local keysToDelete: { string } = {}

	for pairKey in pairs(friendshipCache) do
		if string.sub(pairKey, 1, #prefix) == prefix or string.sub(pairKey, -#suffix) == suffix then
			table.insert(keysToDelete, pairKey)
		end
	end

	for _, pairKey in ipairs(keysToDelete) do
		friendshipCache[pairKey] = nil
	end
end

local function arePlayersFriends(playerA: Player, playerB: Player): boolean
	local idA = playerA.UserId
	local idB = playerB.UserId
	if idA == idB or idA <= 0 or idB <= 0 then
		return false
	end

	local pairKey = makePairKey(idA, idB)
	local cached = friendshipCache[pairKey]
	if cached ~= nil then
		return cached
	end

	local ok, isFriend = pcall(function(): boolean
		return playerA:IsFriendsWith(idB)
	end)
	if ok and type(isFriend) == "boolean" then
		friendshipCache[pairKey] = isFriend
		return isFriend
	end

	return false
end

local function scheduleFriendRecalc()
	if isRecalculatingFriends then
		recalcFriendsPending = true
		return
	end

	isRecalculatingFriends = true
	task.spawn(function()
		repeat
			recalcFriendsPending = false

			local currentPlayers = Players:GetPlayers()
			local counts: { [number]: number } = {}
			for _, p in ipairs(currentPlayers) do
				counts[p.UserId] = 0
			end

			for i = 1, #currentPlayers do
				local playerA = currentPlayers[i]
				if playerA.Parent ~= nil then
					for j = i + 1, #currentPlayers do
						local playerB = currentPlayers[j]
						if playerB.Parent ~= nil and arePlayersFriends(playerA, playerB) then
							if playerA.Parent ~= nil and playerB.Parent ~= nil then
								counts[playerA.UserId] = (counts[playerA.UserId] or 0) + 1
								counts[playerB.UserId] = (counts[playerB.UserId] or 0) + 1
							end
						end
					end
				end
			end

			for _, p in ipairs(Players:GetPlayers()) do
				local uid = p.UserId
				local previousCount = friendCountByUser[uid]
				local nextCount = counts[uid] or 0
				friendCountByUser[uid] = nextCount
				syncPlayerAttributes(p)
				if previousCount ~= nextCount then
					pushMonetizationUpdate(p)
				end
			end
		until not recalcFriendsPending

		isRecalculatingFriends = false
	end)
end

-- ============================================================================
-- Remotes (NetworkContract Domain H)
-- ============================================================================

GetMonetizationStateRemote.OnServerInvoke = function(player: Player): Types.ApiResponse<Types.PlayerMonetizationState>
	if not SecurityGuard.CheckRateLimit(player, "GetMonetizationState", RATE_LIMIT_GET_STATE) then
		return SecurityGuard.RateLimitedError()
	end

	if not cooldowns:CheckAndConsume(player.UserId, "GetMonetizationState", COOLDOWN_GET_STATE) then
		return ServerUtils.Err("ERR_COOLDOWN_ACTIVE", "Patiente un instant avant de rafraîchir la boutique.")
	end

	return ServerUtils.Ok(buildPlayerState(player))
end

RequestPromptPurchaseRemote.OnServerInvoke = function(
	player: Player,
	rawPayload: any
): Types.ApiResponse<Types.PromptPurchaseResultData>
	if not SecurityGuard.CheckRateLimit(player, "RequestPromptPurchase", RATE_LIMIT_PROMPT_PURCHASE) then
		return SecurityGuard.RateLimitedError()
	end

	if not cooldowns:CheckAndConsume(player.UserId, "RequestPromptPurchase", COOLDOWN_PROMPT_PURCHASE) then
		return ServerUtils.Err("ERR_COOLDOWN_ACTIVE", "Patiente un instant avant de relancer un achat.")
	end

	local payload = SecurityGuard.ValidateTable(rawPayload)
	if not payload then
		return ServerUtils.Err("ERR_INVALID_PAYLOAD", "Requête d'achat invalide.")
	end

	local rawKind = payload.kind
	if rawKind ~= "Gamepass" and rawKind ~= "Product" then
		return ServerUtils.Err("ERR_INVALID_PAYLOAD", "Type de produit invalide ('Gamepass' ou 'Product' attendu).")
	end

	local key = SecurityGuard.ValidateString(payload.key, 1, 64)
	if not key then
		return ServerUtils.Err("ERR_INVALID_PAYLOAD", "Clé de produit invalide.")
	end

	if rawKind == "Gamepass" then
		local passCfg = (Config.GamepassesByKey :: { [string]: Types.GamepassConfig })[key]
		if not passCfg then
			return ServerUtils.Err("ERR_INVALID_PRODUCT", "Ce Gamepass est introuvable dans le catalogue.")
		end

		local owned = getOrInitOwnedPasses(player.UserId)
		if owned[passCfg.Key] == true then
			return ServerUtils.Err("ERR_ALREADY_OWNED", "Tu possèdes déjà ce Gamepass !")
		end

		if passCfg.AssetId <= 0 then
			return ServerUtils.Err("ERR_PRODUCT_NOT_CONFIGURED", NOT_CONFIGURED_MESSAGE)
		end

		local ok, err = pcall(function()
			MarketplaceService:PromptGamePassPurchase(player, passCfg.AssetId)
		end)
		if not ok then
			warn(string.format(
				"[ASTREIA.MonetizationManager] PromptGamePassPurchase a échoué pour %s (%s) : %s",
				player.Name,
				passCfg.Key,
				tostring(err)
			))
			return ServerUtils.Err("ERR_INTERNAL", "Impossible d'ouvrir la fenêtre d'achat Roblox.")
		end

		local responseData: Types.PromptPurchaseResultData = {
			prompted = true,
			kind = "Gamepass",
			key = passCfg.Key,
			assetId = passCfg.AssetId,
		}
		return ServerUtils.Ok(responseData)
	else
		local prodCfg = (Config.DevProductsByKey :: { [string]: Types.DevProductConfig })[key]
		if not prodCfg then
			return ServerUtils.Err("ERR_INVALID_PRODUCT", "Ce produit développeur est introuvable dans le catalogue.")
		end

		if
			prodCfg.TriggerWeatherId ~= nil
			and WeatherSystem.GetQueueLength() >= Config.Social.MaxQueuedWeatherEvents
		then
			return ServerUtils.Err(
				"ERR_COOLDOWN_ACTIVE",
				string.format(
					"La file d'attente météo du serveur est pleine (%d/%d). Réessaie dans un instant.",
					WeatherSystem.GetQueueLength(),
					Config.Social.MaxQueuedWeatherEvents
				)
			)
		end

		if prodCfg.ProductId <= 0 then
			return ServerUtils.Err("ERR_PRODUCT_NOT_CONFIGURED", NOT_CONFIGURED_MESSAGE)
		end

		local ok, err = pcall(function()
			MarketplaceService:PromptProductPurchase(player, prodCfg.ProductId)
		end)
		if not ok then
			warn(string.format(
				"[ASTREIA.MonetizationManager] PromptProductPurchase a échoué pour %s (%s) : %s",
				player.Name,
				prodCfg.Key,
				tostring(err)
			))
			return ServerUtils.Err("ERR_INTERNAL", "Impossible d'ouvrir la fenêtre d'achat Roblox.")
		end

		local responseData: Types.PromptPurchaseResultData = {
			prompted = true,
			kind = "Product",
			key = prodCfg.Key,
			assetId = prodCfg.ProductId,
		}
		return ServerUtils.Ok(responseData)
	end
end

-- ============================================================================
-- Service API (ServerTypes.MonetizationManagerApi)
-- ============================================================================

local function getPlayerState(player: Player): Types.PlayerMonetizationState
	return buildPlayerState(player)
end

local function getEffectiveMaxInventory(player: Player): number
	local _, effectiveMaxInventory = computeGamepassPerks(player.UserId)
	return effectiveMaxInventory
end

local function getCombinedLuckMultiplier(player: Player): number
	local userId = player.UserId
	local gamepassLuck = computeGamepassPerks(userId)
	local friendCount = friendCountByUser[userId] or 0
	local friendLuck = getFriendLuckMultiplier(friendCount)
	return gamepassLuck * friendLuck
end

local function simulateGamepassGrant(player: Player, key: Types.GamepassKey): boolean
	if not RunService:IsStudio() then
		return false
	end

	local passCfg = (Config.GamepassesByKey :: { [string]: Types.GamepassConfig })[key]
	if not passCfg then
		return false
	end

	grantGamepassInternal(player, passCfg.Key)
	return true
end

local function simulateDevProductPurchase(player: Player, key: Types.DevProductKey): (boolean, string)
	if not RunService:IsStudio() then
		return false, "Simulation réservée à Roblox Studio."
	end

	local prodCfg = (Config.DevProductsByKey :: { [string]: Types.DevProductConfig })[key]
	if not prodCfg then
		return false, "Clé de produit développeur inconnue."
	end

	local profile = DataStoreManager.GetProfile(player) or DataStoreManager.WaitForProfile(player, 10)
	if not profile or player.Parent == nil then
		return false, "Profil joueur non chargé."
	end

	local ok, message = grantDevProduct(player, prodCfg)
	if ok then
		pushMonetizationUpdate(player)
	end
	return ok, message
end

local api: ServerTypes.MonetizationManagerApi = {
	GetPlayerState = getPlayerState,
	GetEffectiveMaxInventory = getEffectiveMaxInventory,
	GetCombinedLuckMultiplier = getCombinedLuckMultiplier,
	SimulateGamepassGrant = simulateGamepassGrant,
	SimulateDevProductPurchase = simulateDevProductPurchase,
}

-- ============================================================================
-- Lifecycle & Weather Queue Sync
-- ============================================================================

local function onPlayerAdded(player: Player)
	local userId = player.UserId
	if initializedUsers[userId] then
		return
	end
	initializedUsers[userId] = true
	friendCountByUser[userId] = friendCountByUser[userId] or 0
	loadPlayerGamepasses(player)
	scheduleFriendRecalc()
end

local function onPlayerRemoving(player: Player)
	local userId = player.UserId
	initializedUsers[userId] = nil
	ownedPasses[userId] = nil
	friendCountByUser[userId] = nil
	cooldowns:ClearPlayer(userId)
	pruneFriendshipCacheForUser(userId)
	scheduleFriendRecalc()
end

Players.PlayerAdded:Connect(onPlayerAdded)
Players.PlayerRemoving:Connect(onPlayerRemoving)

workspace:GetAttributeChangedSignal("WeatherQueueLength"):Connect(function()
	for _, player in ipairs(Players:GetPlayers()) do
		pushMonetizationUpdate(player)
	end
end)

for _, existingPlayer in ipairs(Players:GetPlayers()) do
	onPlayerAdded(existingPlayer)
end

Services.Register("MonetizationManager", api)
