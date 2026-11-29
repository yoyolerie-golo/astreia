--!strict
--[[
	ASTREIA - Launch & Community Promo Codes Manager
	Handles one-time per-player promo codes via RequestRedeemCode (RemoteFunction)
	AND native chat command `/code <CODE>` (TextChatService + legacy Chatted),
	backed by dedicated DataStore `ASTREIA_RedeemedCodes_v1` with Studio memory fallback.
	ServerScriptService.Server.CodesManager
]]

local DataStoreService = game:GetService("DataStoreService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TextChatService = game:GetService("TextChatService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Types = require(Shared:WaitForChild("Types"))
local Remotes = require(Shared:WaitForChild("Remotes"))

local ServerFolder = assert(script.Parent, "[ASTREIA.CodesManager] script.Parent est introuvable.")
local Services = require(ServerFolder:WaitForChild("Services"))
local ServerUtils = require(ServerFolder:WaitForChild("ServerUtils"))
local ServerTypes = require(ServerFolder:WaitForChild("ServerTypes"))
local SecurityGuard = require(ServerFolder:WaitForChild("SecurityGuard"))

-- ============================================================================
-- Dependencies & Remotes
-- ============================================================================

local DataStoreManager: ServerTypes.DataStoreManagerApi = Services.WaitFor("DataStoreManager")
local RequestRedeemCodeRemote = Remotes.GetFunction("RequestRedeemCode")

-- ============================================================================
-- Constants & State
-- ============================================================================

local DATASTORE_NAME = "ASTREIA_RedeemedCodes_v1"
local KEY_PREFIX = "Codes_"
local COOLDOWN_REDEEM_SECONDS = 1.0
local RATE_LIMIT_REDEEM = 10
local RETRY_BACKOFF_SECONDS: { number } = { 0.5, 1.5, 3.0 }

local codesDataStore: GlobalDataStore? = nil
local memoryFallbackMode = false
local hasWarnedFallback = false
local memoryStore: { [string]: { [string]: boolean } } = {}

local redeemedByUser: { [number]: { [string]: boolean } } = {}
local loadingUsers: { [number]: boolean } = {}
local redeemingUsers: { [number]: boolean } = {}
local lastChatCommandAt: { [number]: number } = {}
local cooldowns = ServerUtils.CreateCooldownTracker()

-- ============================================================================
-- DataStore Helpers (with graceful Studio memory fallback)
-- ============================================================================

local function isStudioOfflineError(errText: string): boolean
	if not RunService:IsStudio() then
		return false
	end
	local lower = string.lower(errText)
	return string.find(lower, "studio access", 1, true) ~= nil
		or string.find(lower, "api services", 1, true) ~= nil
		or string.find(lower, "403", 1, true) ~= nil
		or string.find(lower, "502", 1, true) ~= nil
		or string.find(lower, "not published", 1, true) ~= nil
end

local function enableMemoryFallback(reason: string)
	memoryFallbackMode = true
	if not hasWarnedFallback then
		hasWarnedFallback = true
		warn(string.format(
			"[ASTREIA.CodesManager] DataStore indisponible, bascule en cache mémoire locale (Studio) : %s",
			reason
		))
	end
end

do
	local ok, storeOrErr = pcall(function()
		return DataStoreService:GetDataStore(DATASTORE_NAME)
	end)
	if ok and storeOrErr then
		codesDataStore = storeOrErr :: GlobalDataStore
	else
		enableMemoryFallback(tostring(storeOrErr))
	end
end

local function getRecordKey(userId: number): string
	return KEY_PREFIX .. tostring(userId)
end

local function sanitizeRedeemedMap(raw: any): { [string]: boolean }
	local clean: { [string]: boolean } = {}
	if type(raw) ~= "table" then
		return clean
	end
	for k, v in pairs(raw :: { [any]: any }) do
		if type(k) == "string" and v == true then
			clean[string.upper(k)] = true
		end
	end
	return clean
end

local function loadRedeemedCodes(userId: number): { [string]: boolean }
	local key = getRecordKey(userId)
	if memoryFallbackMode or codesDataStore == nil then
		local existing = memoryStore[key]
		return if existing then ServerUtils.DeepClone(existing) else {}
	end

	local store = codesDataStore
	for attempt = 1, #RETRY_BACKOFF_SECONDS + 1 do
		local ok, result = pcall(function()
			return store:GetAsync(key)
		end)
		if ok then
			return sanitizeRedeemedMap(result)
		end

		local errStr = tostring(result)
		if isStudioOfflineError(errStr) then
			enableMemoryFallback(errStr)
			local existing = memoryStore[key]
			return if existing then ServerUtils.DeepClone(existing) else {}
		end

		if attempt <= #RETRY_BACKOFF_SECONDS then
			task.wait(RETRY_BACKOFF_SECONDS[attempt])
		end
	end

	return {}
end

local function persistRedeemedCode(userId: number, normalizedCode: string): boolean
	local key = getRecordKey(userId)
	if memoryFallbackMode or codesDataStore == nil then
		local map = memoryStore[key]
		if not map then
			map = {}
			memoryStore[key] = map
		end
		map[normalizedCode] = true
		return true
	end

	local store = codesDataStore
	for attempt = 1, #RETRY_BACKOFF_SECONDS + 1 do
		local alreadyRedeemed = false
		local ok, err = pcall(function()
			store:UpdateAsync(key, function(oldData: any): (any, { number }?)
				alreadyRedeemed = false
				local map = sanitizeRedeemedMap(oldData)
				if map[normalizedCode] == true then
					alreadyRedeemed = true
					return nil, nil
				end
				map[normalizedCode] = true
				return map, { userId }
			end)
		end)

		if ok then
			return not alreadyRedeemed
		end

		local errStr = tostring(err)
		if isStudioOfflineError(errStr) then
			enableMemoryFallback(errStr)
			local map = memoryStore[key]
			if not map then
				map = {}
				memoryStore[key] = map
			end
			if map[normalizedCode] == true then
				return false
			end
			map[normalizedCode] = true
			return true
		end

		if attempt <= #RETRY_BACKOFF_SECONDS then
			task.wait(RETRY_BACKOFF_SECONDS[attempt])
		end
	end

	return false
end

-- ============================================================================
-- Core Redeem Logic
-- ============================================================================

local function normalizeCode(raw: string): string
	local trimmed = string.match(raw, "^%s*(.-)%s*$") or ""
	return string.upper(trimmed)
end

local function redeemCodeForPlayer(player: Player, rawCode: any): Types.ApiResponse<Types.RedeemCodeResultData>
	if not SecurityGuard.CheckRateLimit(player, "RequestRedeemCode", RATE_LIMIT_REDEEM) then
		return SecurityGuard.RateLimitedError()
	end

	if not cooldowns:CheckAndConsume(player.UserId, "RedeemCode", COOLDOWN_REDEEM_SECONDS) then
		return ServerUtils.Err("ERR_COOLDOWN_ACTIVE", "Merci de patienter un instant avant d'essayer un autre code.")
	end

	local codeStr = SecurityGuard.ValidateString(rawCode, 1, 32)
	if not codeStr then
		return ServerUtils.Err("ERR_INVALID_PAYLOAD", "Format de code invalide.")
	end

	local normalized = normalizeCode(codeStr)
	if #normalized == 0 then
		return ServerUtils.Err("ERR_INVALID_CODE", "Ce code est invalide.")
	end

	local promoCfg = (Config.PromoCodesByCode :: { [string]: Types.PromoCodeConfig })[normalized]
	if not promoCfg then
		return ServerUtils.Err("ERR_INVALID_CODE", "Code inconnu. Vérifie l'orthographe !")
	end

	if not promoCfg.Active then
		return ServerUtils.Err("ERR_CODE_EXPIRED", "Ce code promotionnel a expiré.")
	end

	local userId = player.UserId
	if loadingUsers[userId] then
		return ServerUtils.Err("ERR_PROFILE_NOT_LOADED", "Ton profil est encore en cours de chargement.")
	end

	if redeemingUsers[userId] then
		return ServerUtils.Err("ERR_COOLDOWN_ACTIVE", "Validation du code déjà en cours...")
	end

	local userMap = redeemedByUser[userId]
	if not userMap then
		userMap = {}
		redeemedByUser[userId] = userMap
	end

	if userMap[normalized] == true then
		return ServerUtils.Err("ERR_CODE_ALREADY_REDEEMED", "Tu as déjà utilisé ce code !")
	end

	redeemingUsers[userId] = true

	local persisted = persistRedeemedCode(userId, normalized)
	if not persisted then
		redeemingUsers[userId] = nil
		userMap[normalized] = true
		return ServerUtils.Err("ERR_CODE_ALREADY_REDEEMED", "Tu as déjà utilisé ce code !")
	end

	userMap[normalized] = true

	local newStardustTotal = 0
	local ok, errCode, errMsg = DataStoreManager.MutateProfile(
		player,
		"RedeemCode",
		function(profile: Types.PlayerProfile): (boolean, Types.ErrorCode?, string?)
			profile.Stardust += promoCfg.RewardStardust
			profile.Stats.TotalStardustEarned += promoCfg.RewardStardust
			newStardustTotal = profile.Stardust
			return true, nil, nil
		end
	)

	redeemingUsers[userId] = nil

	if not ok then
		return ServerUtils.Err(errCode or "ERR_INTERNAL", errMsg or "Impossible d'appliquer la récompense du code.")
	end

	local result: Types.RedeemCodeResultData = {
		code = promoCfg.Code,
		stardustEarned = promoCfg.RewardStardust,
		newStardustTotal = newStardustTotal,
		description = promoCfg.Description,
	}

	return ServerUtils.Ok(result)
end

-- ============================================================================
-- RemoteFunction: RequestRedeemCode
-- ============================================================================

RequestRedeemCodeRemote.OnServerInvoke = function(
	player: Player,
	rawPayload: any
): Types.ApiResponse<Types.RedeemCodeResultData>
	local payload = SecurityGuard.ValidateTable(rawPayload)
	if not payload then
		return ServerUtils.Err("ERR_INVALID_PAYLOAD", "Requête de code invalide.")
	end

	return redeemCodeForPlayer(player, payload.code)
end

-- ============================================================================
-- Production-Safe Chat Command: /code <CODE> (or !code <CODE>)
-- ============================================================================

local function handleChatCode(player: Player, message: string)
	local prefix = string.sub(message, 1, 1)
	if prefix ~= "/" and prefix ~= "!" then
		return
	end

	local tokens: { string } = {}
	for tok in string.gmatch(message, "%S+") do
		table.insert(tokens, tok)
	end
	if not tokens[1] or string.lower(string.sub(tokens[1], 2)) ~= "code" then
		return
	end

	local now = os.clock()
	if lastChatCommandAt[player.UserId] and (now - lastChatCommandAt[player.UserId]) < 0.25 then
		return
	end
	lastChatCommandAt[player.UserId] = now

	local res = redeemCodeForPlayer(player, tokens[2])
	if res.ok and res.data then
		print(string.format(
			"[ASTREIA.CodesManager] %s a activé le code %s (+%d Stardust).",
			player.Name,
			res.data.code,
			res.data.stardustEarned
		))
	elseif RunService:IsStudio() then
		warn(string.format(
			"[ASTREIA.CodesManager] Code refusé pour %s (%s): %s",
			player.Name,
			tostring(res.errorCode),
			tostring(res.message)
		))
	end
end

task.spawn(function()
	pcall(function()
		local commandsFolder = TextChatService:WaitForChild("TextChatCommands", 10)
		if not commandsFolder then
			return
		end
		local existing = commandsFolder:FindFirstChild("AstreiaRedeemCode")
		local cmd: TextChatCommand
		if existing and existing:IsA("TextChatCommand") then
			cmd = existing
		else
			local created = Instance.new("TextChatCommand")
			created.Name = "AstreiaRedeemCode"
			created.PrimaryAlias = "/code"
			created.SecondaryAlias = "!code"
			created.Parent = commandsFolder
			cmd = created
		end

		cmd.Triggered:Connect(function(textSource: TextSource, unfilteredText: string)
			local player = Players:GetPlayerByUserId(textSource.UserId)
			if player then
				handleChatCode(player, unfilteredText)
			end
		end)
	end)
end)

-- ============================================================================
-- Player Lifecycle
-- ============================================================================

local function onPlayerAdded(player: Player)
	local userId = player.UserId
	loadingUsers[userId] = true

	player.Chatted:Connect(function(message: string)
		handleChatCode(player, message)
	end)

	task.spawn(function()
		local map = loadRedeemedCodes(userId)
		loadingUsers[userId] = nil
		if player.Parent == Players then
			redeemedByUser[userId] = map
		end
	end)
end

Players.PlayerAdded:Connect(onPlayerAdded)
Players.PlayerRemoving:Connect(function(player: Player)
	local userId = player.UserId
	redeemedByUser[userId] = nil
	loadingUsers[userId] = nil
	redeemingUsers[userId] = nil
	lastChatCommandAt[userId] = nil
	cooldowns:ClearPlayer(userId)
end)

for _, existingPlayer in ipairs(Players:GetPlayers()) do
	onPlayerAdded(existingPlayer)
end
