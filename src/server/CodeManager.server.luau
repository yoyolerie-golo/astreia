--!strict
--[[
	ASTREIA - Launch & Community Promo Codes Manager (V3 Phase 7)
	Handles one-time per-player promo codes via RequestRedeemCode (RemoteFunction)
	and chat command `/code <CODE>` (`!code` via TextChatService + legacy Chatted).
	Persists redeemed codes directly in DataStoreManager (`profile.RedeemedCodes`),
	unlocks exclusive titles (`profile.UnlockedTitles`), grants temporary boosts
	(`profile.ActiveBoosts`), and emits `ActiveBoostsUpdated` when applicable.
	ServerScriptService.Server.CodeManager
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TextChatService = game:GetService("TextChatService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Types = require(Shared:WaitForChild("Types"))
local Remotes = require(Shared:WaitForChild("Remotes"))

local ServerFolder = assert(script.Parent, "[ASTREIA.CodeManager] script.Parent est introuvable.")
local Services = require(ServerFolder:WaitForChild("Services"))
local ServerUtils = require(ServerFolder:WaitForChild("ServerUtils"))
local ServerTypes = require(ServerFolder:WaitForChild("ServerTypes"))
local SecurityGuard = require(ServerFolder:WaitForChild("SecurityGuard"))

-- ============================================================================
-- Dependencies & Remotes
-- ============================================================================

local DataStoreManager: ServerTypes.DataStoreManagerApi = Services.WaitFor("DataStoreManager")
local DailyLoginManager: ServerTypes.DailyLoginManagerApi = Services.WaitFor("DailyLoginManager")

local RequestRedeemCodeRemote = Remotes.GetFunction("RequestRedeemCode")
local ActiveBoostsUpdatedEvent = Remotes.GetEvent("ActiveBoostsUpdated")

-- ============================================================================
-- Constants & State
-- ============================================================================

local COOLDOWN_REDEEM_SECONDS = 1.0
local RATE_LIMIT_REDEEM = 10

local lastChatCommandAt: { [number]: number } = {}
local cooldowns = ServerUtils.CreateCooldownTracker()

-- ============================================================================
-- Helpers
-- ============================================================================

local function normalizeCode(raw: string): string
	local trimmed = string.match(raw, "^%s*(.-)%s*$") or ""
	return string.upper(trimmed)
end

local function upsertBoostInProfile(
	profile: Types.PlayerProfile,
	now: number,
	id: string,
	label: string,
	luckMultiplier: number,
	mutationBonus: number,
	durationSeconds: number
): Types.ActiveBoostEntry
	local safeLuck = math.max(1.0, luckMultiplier)
	local safeMut = math.max(0.0, mutationBonus)
	local safeDuration = math.max(1, math.floor(durationSeconds))

	local cleanBoosts: { Types.ActiveBoostEntry } = {}
	local mergedEntry: Types.ActiveBoostEntry? = nil

	for _, existing in ipairs(profile.ActiveBoosts) do
		if existing.ExpiresAt > now then
			if existing.Id == id and mergedEntry == nil then
				local extended: Types.ActiveBoostEntry = {
					Id = id,
					Label = label,
					LuckMultiplier = math.max(existing.LuckMultiplier, safeLuck),
					MutationBonus = math.max(existing.MutationBonus, safeMut),
					ExpiresAt = math.max(existing.ExpiresAt, now) + safeDuration,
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
		}
		table.insert(cleanBoosts, created)
		resultEntry = created
	end

	profile.ActiveBoosts = cleanBoosts
	return ServerUtils.DeepClone(resultEntry)
end

-- ============================================================================
-- Core Redeem Logic
-- ============================================================================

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

	local now = os.time()
	local newStardustTotal = 0
	local unlockedTitleId: Types.TitleId? = nil
	local grantedBoost: Types.ActiveBoostEntry? = nil

	local ok, errCode, errMsg = DataStoreManager.MutateProfile(
		player,
		"RedeemCode",
		function(profile: Types.PlayerProfile): (boolean, Types.ErrorCode?, string?)
			if profile.RedeemedCodes[normalized] == true then
				return false, "ERR_CODE_ALREADY_REDEEMED", "Tu as déjà utilisé ce code !"
			end

			profile.RedeemedCodes[normalized] = true
			profile.Stardust += promoCfg.RewardStardust
			profile.Stats.TotalStardustEarned += promoCfg.RewardStardust

			if promoCfg.RewardTitleId ~= nil then
				profile.UnlockedTitles[promoCfg.RewardTitleId] = true
				unlockedTitleId = promoCfg.RewardTitleId
			end

			if promoCfg.RewardBoostDurationSeconds ~= nil and promoCfg.RewardBoostDurationSeconds > 0 then
				local boostId = "Promo_" .. promoCfg.Code
				local boostLabel = "Code " .. promoCfg.Code
				local boostLuck = promoCfg.RewardBoostLuck or 1.0
				local boostMut = promoCfg.RewardBoostMutation or 0.0
				grantedBoost = upsertBoostInProfile(
					profile,
					now,
					boostId,
					boostLabel,
					boostLuck,
					boostMut,
					promoCfg.RewardBoostDurationSeconds
				)
			end

			newStardustTotal = profile.Stardust
			return true, nil, nil
		end
	)

	if not ok then
		return ServerUtils.Err(
			errCode or "ERR_INTERNAL",
			errMsg or "Impossible d'appliquer la récompense du code."
		)
	end

	if grantedBoost ~= nil then
		local summary = DailyLoginManager.GetActiveBoostMultipliers(player)
		local boostPayload: Types.ActiveBoostsUpdatedPayload = {
			activeBoosts = summary.ActiveBoosts,
			combinedLuckMultiplier = summary.LuckMultiplier,
			combinedMutationBonus = summary.MutationBonus,
			combinedSpeedMultiplier = summary.SpeedMultiplier,
		}
		ActiveBoostsUpdatedEvent:FireClient(player, boostPayload)
	end

	local result: Types.RedeemCodeResultData = {
		code = promoCfg.Code,
		stardustEarned = promoCfg.RewardStardust,
		newStardustTotal = newStardustTotal,
		description = promoCfg.Description,
		unlockedTitleId = unlockedTitleId,
		grantedBoost = grantedBoost,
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
			"[ASTREIA.CodeManager] %s a activé le code %s (+%d Stardust, Titre: %s, Boost: %s).",
			player.Name,
			res.data.code,
			res.data.stardustEarned,
			if res.data.unlockedTitleId then tostring(res.data.unlockedTitleId) else "aucun",
			if res.data.grantedBoost then res.data.grantedBoost.Id else "aucun"
		))
	elseif RunService:IsStudio() then
		warn(string.format(
			"[ASTREIA.CodeManager] Code refusé pour %s (%s): %s",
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
	player.Chatted:Connect(function(message: string)
		handleChatCode(player, message)
	end)
end

Players.PlayerAdded:Connect(onPlayerAdded)
Players.PlayerRemoving:Connect(function(player: Player)
	local userId = player.UserId
	lastChatCommandAt[userId] = nil
	cooldowns:ClearPlayer(userId)
end)

for _, existingPlayer in ipairs(Players:GetPlayers()) do
	onPlayerAdded(existingPlayer)
end
