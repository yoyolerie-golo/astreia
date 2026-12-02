--!strict
--[[
	ASTREIA - Secure Anti-Duplication P2P Trading System (V3 Phase 8)
	Handles Domain J remotes (RequestTradeInvite, RequestTradeRespond,
	RequestTradeUpdateOffer, RequestTradeSetReady, RequestTradeConfirm,
	RequestTradeCancel, TradeInviteReceived, TradeStateChanged).
	Enforces strict EntryId locking, two-step confirmation with anti-scam
	safety delay, post-trade inventory capacity validation, synchronous
	atomic swap without Codex manipulation, immediate dual DataStore save,
	and full rollback/unlock on cancellation or disconnect.
	ServerScriptService.Server.TradeManager
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Types = require(Shared:WaitForChild("Types"))
local Remotes = require(Shared:WaitForChild("Remotes"))

local ServerFolder = assert(script.Parent, "[ASTREIA.TradeManager] script.Parent est introuvable.")
local Services = require(ServerFolder:WaitForChild("Services"))
local ServerUtils = require(ServerFolder:WaitForChild("ServerUtils"))
local ServerTypes = require(ServerFolder:WaitForChild("ServerTypes"))
local SecurityGuard = require(ServerFolder:WaitForChild("SecurityGuard"))

-- ============================================================================
-- Dependencies & Remotes (Domain J)
-- ============================================================================

local DataStoreManager: ServerTypes.DataStoreManagerApi = Services.WaitFor("DataStoreManager")

local RequestTradeInviteRemote = Remotes.GetFunction("RequestTradeInvite")
local RequestTradeRespondRemote = Remotes.GetFunction("RequestTradeRespond")
local RequestTradeUpdateOfferRemote = Remotes.GetFunction("RequestTradeUpdateOffer")
local RequestTradeSetReadyRemote = Remotes.GetFunction("RequestTradeSetReady")
local RequestTradeConfirmRemote = Remotes.GetFunction("RequestTradeConfirm")
local RequestTradeCancelRemote = Remotes.GetFunction("RequestTradeCancel")

local TradeInviteReceivedEvent = Remotes.GetEvent("TradeInviteReceived")
local TradeStateChangedEvent = Remotes.GetEvent("TradeStateChanged")

-- ============================================================================
-- Constants & Internal Types
-- ============================================================================

local INVITE_COOLDOWN_SECONDS = 1.5
local INVITE_JANITOR_INTERVAL_SECONDS = 2.0
local MAX_RAW_ENTRY_IDS_CHECK = 64
local MAX_USER_ID = 1e15

type PendingInvite = {
	inviteId: string,
	fromUserId: number,
	fromDisplayName: string,
	toUserId: number,
	createdAt: number,
	expiresAt: number,
}

type TradeSideState = {
	userId: number,
	displayName: string,
	offeredEntryIds: { string },
	offeredStars: { Types.CaughtStarEntry },
	stardustOffer: number,
	isReady: boolean,
	isConfirmed: boolean,
}

type TradeSession = {
	tradeId: string,
	status: Types.TradeStatus,
	sideA: TradeSideState,
	sideB: TradeSideState,
	lastOfferUpdatedAt: number,
	confirmUnlockAt: number,
	cancelReason: string?,
	executing: boolean,
	isSimulatedBot: boolean?,
}

-- ============================================================================
-- Authoritative In-Memory State
-- ============================================================================

local pendingInvitesById: { [string]: PendingInvite } = {}
local activeSessionsById: { [string]: TradeSession } = {}
local activeTradeIdByUser: { [number]: string } = {}
local lockedEntriesByUser: { [number]: { [string]: boolean } } = {}
local tradeCooldownUntilByUser: { [number]: number } = {}

local cooldowns = ServerUtils.CreateCooldownTracker()

-- ============================================================================
-- Helpers
-- ============================================================================

local function getPlayerDisplayName(player: Player): string
	return if player.DisplayName ~= "" then player.DisplayName else player.Name
end

local function cloneStarEntryForSnapshot(entry: Types.CaughtStarEntry): Types.CaughtStarEntry
	return {
		EntryId = entry.EntryId,
		StarId = entry.StarId,
		MutationId = entry.MutationId,
		StardustValue = entry.StardustValue,
		CaughtAt = entry.CaughtAt,
		Locked = entry.Locked,
	}
end

local function buildPostTradeInventory(
	currentInventory: { Types.CaughtStarEntry },
	idsToRemove: { [string]: boolean },
	expectedRemoveCount: number,
	itemsToReceive: { Types.CaughtStarEntry }
): ({ Types.CaughtStarEntry }?, boolean)
	local updatedInv: { Types.CaughtStarEntry } = {}
	local retainedIds: { [string]: boolean } = {}
	local removedCount = 0

	for _, entry in ipairs(currentInventory) do
		if idsToRemove[entry.EntryId] then
			removedCount += 1
		else
			retainedIds[entry.EntryId] = true
			table.insert(updatedInv, entry)
		end
	end

	if removedCount ~= expectedRemoveCount then
		return nil, false
	end

	for _, received in ipairs(itemsToReceive) do
		local entryCopy = cloneStarEntryForSnapshot(received)
		entryCopy.Locked = false
		if retainedIds[entryCopy.EntryId] then
			entryCopy.EntryId = ServerUtils.GenerateId()
		end
		retainedIds[entryCopy.EntryId] = true
		table.insert(updatedInv, entryCopy)
	end

	return updatedInv, true
end

local function flushTradeSave(targetPlayer: Player, targetUserId: number, tradeId: string, sideLabel: string)
	task.spawn(function()
		local saved = DataStoreManager.SavePlayerNow(targetPlayer)
		if not saved then
			warn(string.format(
				"[ASTREIA.TradeAudit] SAVE_DEFERRED | tradeId=%s | side=%s | player=%s(%d) | Profil conserve Dirty=true dans la file retry DataStoreManager.",
				tradeId,
				sideLabel,
				targetPlayer.Name,
				targetUserId
			))
		end
	end)
end

local function getEffectiveMaxInventory(player: Player): number
	local monetization = Services.GetOptional("MonetizationManager") :: ServerTypes.MonetizationManagerApi?
	if monetization then
		return monetization.GetEffectiveMaxInventory(player)
	end
	return Config.Gameplay.MaxInventoryStars
end

local function setPlayerInTradeAttribute(userId: number, inTrade: boolean)
	local player = Players:GetPlayerByUserId(userId)
	if player and player.Parent == Players then
		player:SetAttribute("IsInTrade", inTrade)
	end
end

local function isPlayerInTrade(userId: number): boolean
	return activeTradeIdByUser[userId] ~= nil
end

local function isEntryLockedInTrade(userId: number, entryId: string): boolean
	local lockedSet = lockedEntriesByUser[userId]
	if not lockedSet then
		return false
	end
	return lockedSet[entryId] == true
end

local function setLockedEntriesForUser(userId: number, entryIds: { string })
	if #entryIds == 0 then
		lockedEntriesByUser[userId] = nil
		return
	end

	local lockedSet: { [string]: boolean } = {}
	for _, entryId in ipairs(entryIds) do
		lockedSet[entryId] = true
	end
	lockedEntriesByUser[userId] = lockedSet
end

local function clearLockedEntriesForUser(userId: number)
	lockedEntriesByUser[userId] = nil
end

local function isInPostTradeCooldown(userId: number): boolean
	local cooldownUntil = tradeCooldownUntilByUser[userId]
	if cooldownUntil == nil then
		return false
	end
	if os.clock() >= cooldownUntil then
		tradeCooldownUntilByUser[userId] = nil
		return false
	end
	return true
end

local function buildSideSnapshot(side: TradeSideState): Types.TradeSideSnapshot
	local starsCopy: { Types.CaughtStarEntry } = {}
	for _, entry in ipairs(side.offeredStars) do
		table.insert(starsCopy, cloneStarEntryForSnapshot(entry))
	end

	return {
		userId = side.userId,
		displayName = side.displayName,
		offeredStars = starsCopy,
		stardustOffer = side.stardustOffer,
		isReady = side.isReady,
		isConfirmed = side.isConfirmed,
	}
end

local function buildSessionSnapshot(session: TradeSession): Types.TradeSessionSnapshot
	return {
		tradeId = session.tradeId,
		status = session.status,
		sideA = buildSideSnapshot(session.sideA),
		sideB = buildSideSnapshot(session.sideB),
		lastOfferUpdatedAt = session.lastOfferUpdatedAt,
		confirmUnlockAt = session.confirmUnlockAt,
		cancelReason = session.cancelReason,
	}
end

local function emitTradeStateToParticipants(session: TradeSession): Types.TradeSessionSnapshot
	local snapshot = buildSessionSnapshot(session)

	local playerA = Players:GetPlayerByUserId(session.sideA.userId)
	if playerA and playerA.Parent == Players then
		TradeStateChangedEvent:FireClient(playerA, snapshot)
	end

	local playerB = Players:GetPlayerByUserId(session.sideB.userId)
	if playerB and playerB.Parent == Players then
		TradeStateChangedEvent:FireClient(playerB, snapshot)
	end

	return snapshot
end

local function getSideForUser(session: TradeSession, userId: number): TradeSideState?
	if session.sideA.userId == userId then
		return session.sideA
	elseif session.sideB.userId == userId then
		return session.sideB
	end
	return nil
end

local function clearPendingInvitesForUser(userId: number)
	local toRemove: { string } = {}
	for inviteId, invite in pairs(pendingInvitesById) do
		if invite.fromUserId == userId or invite.toUserId == userId then
			table.insert(toRemove, inviteId)
		end
	end
	for _, inviteId in ipairs(toRemove) do
		pendingInvitesById[inviteId] = nil
	end
end

local function closeAndUnlockSession(
	session: TradeSession,
	finalStatus: Types.TradeStatus,
	cancelReason: string?,
	applyPostTradeCooldown: boolean
): Types.TradeSessionSnapshot
	session.status = finalStatus
	session.cancelReason = cancelReason
	session.executing = false

	activeSessionsById[session.tradeId] = nil

	local userA = session.sideA.userId
	local userB = session.sideB.userId

	if activeTradeIdByUser[userA] == session.tradeId then
		activeTradeIdByUser[userA] = nil
	end
	if activeTradeIdByUser[userB] == session.tradeId then
		activeTradeIdByUser[userB] = nil
	end

	clearLockedEntriesForUser(userA)
	clearLockedEntriesForUser(userB)

	setPlayerInTradeAttribute(userA, false)
	setPlayerInTradeAttribute(userB, false)

	if applyPostTradeCooldown then
		local cooldownUntil = os.clock() + Config.Trading.TradeCooldownSeconds
		tradeCooldownUntilByUser[userA] = cooldownUntil
		tradeCooldownUntilByUser[userB] = cooldownUntil
	end

	return emitTradeStateToParticipants(session)
end

local function validateOfferEntryIds(rawEntryIds: any): ({ string }?, Types.ErrorCode?, string?)
	if type(rawEntryIds) ~= "table" then
		return nil, "ERR_INVALID_PAYLOAD", "Liste d'étoiles invalide."
	end

	local tbl = rawEntryIds :: { [any]: any }
	local rawCount = 0
	for k, _ in pairs(tbl) do
		if type(k) ~= "number" or math.floor(k) ~= k or k < 1 then
			return nil, "ERR_INVALID_PAYLOAD", "Format de liste d'étoiles invalide."
		end
		rawCount += 1
		if rawCount > MAX_RAW_ENTRY_IDS_CHECK then
			return nil, "ERR_TRADE_TOO_MANY_ITEMS", string.format(
				"Tu ne peux proposer que %d étoiles maximum par échange.",
				Config.Trading.MaxItemsPerSide
			)
		end
	end

	if rawCount > Config.Trading.MaxItemsPerSide then
		return nil, "ERR_TRADE_TOO_MANY_ITEMS", string.format(
			"Tu ne peux proposer que %d étoiles maximum par échange.",
			Config.Trading.MaxItemsPerSide
		)
	end

	local validated = SecurityGuard.ValidateStringArray(rawEntryIds, Config.Trading.MaxItemsPerSide, 64)
	if not validated then
		return nil, "ERR_INVALID_PAYLOAD", "Identifiants d'étoiles invalides."
	end

	local seen: { [string]: boolean } = {}
	for _, entryId in ipairs(validated) do
		if seen[entryId] then
			return nil, "ERR_INVALID_PAYLOAD", "Doublon détecté dans les étoiles proposées."
		end
		seen[entryId] = true
	end

	return validated, nil, nil
end

local function collectAndVerifyOfferedEntries(
	profile: Types.PlayerProfile,
	offeredEntryIds: { string }
): ({ Types.CaughtStarEntry }?, { [string]: boolean }?, Types.ErrorCode?, string?)
	local inventoryById: { [string]: Types.CaughtStarEntry } = {}
	for _, entry in ipairs(profile.StarInventory) do
		inventoryById[entry.EntryId] = entry
	end

	local verifiedEntries: { Types.CaughtStarEntry } = {}
	local entryIdSet: { [string]: boolean } = {}

	for _, entryId in ipairs(offeredEntryIds) do
		if entryIdSet[entryId] then
			return nil, nil, "ERR_INVALID_PAYLOAD", "Doublon détecté dans l'offre d'échange."
		end
		entryIdSet[entryId] = true

		local entry = inventoryById[entryId]
		if not entry then
			return nil, nil, "ERR_STAR_NOT_FOUND", "Une étoile proposée est introuvable dans l'inventaire."
		end

		if entry.Locked == true then
			return nil, nil, "ERR_STAR_LOCKED", "Déverrouille cette étoile avant de l'échanger."
		end

		table.insert(verifiedEntries, {
			EntryId = entry.EntryId,
			StarId = entry.StarId,
			MutationId = entry.MutationId,
			StardustValue = entry.StardustValue,
			CaughtAt = entry.CaughtAt,
			Locked = false,
		})
	end

	return verifiedEntries, entryIdSet, nil, nil
end

-- ============================================================================
-- RemoteFunction J1: RequestTradeInvite
-- ============================================================================

RequestTradeInviteRemote.OnServerInvoke = function(
	player: Player,
	rawPayload: any
): Types.ApiResponse<Types.TradeInviteResultData>
	if not SecurityGuard.CheckRateLimit(player, "RequestTradeInvite", 10) then
		return SecurityGuard.RateLimitedError()
	end

	local payload = SecurityGuard.ValidateTable(rawPayload)
	if not payload then
		return ServerUtils.Err("ERR_INVALID_PAYLOAD", "Requête d'invitation d'échange invalide.")
	end

	local targetUserId = SecurityGuard.ValidateIntInRange(payload.targetUserId, 1, MAX_USER_ID)
	if not targetUserId then
		return ServerUtils.Err("ERR_INVALID_PAYLOAD", "Identifiant de joueur cible invalide.")
	end

	local userId = player.UserId
	if targetUserId == userId then
		return ServerUtils.Err("ERR_TRADE_SELF", "Tu ne peux pas échanger avec toi-même.")
	end

	if isInPostTradeCooldown(userId) then
		return ServerUtils.Err("ERR_COOLDOWN_ACTIVE", "Patiente quelques secondes après ton dernier échange.")
	end

	if not cooldowns:CheckAndConsume(userId, "TradeInvite", INVITE_COOLDOWN_SECONDS) then
		return ServerUtils.Err("ERR_COOLDOWN_ACTIVE", "Patiente un instant avant d'envoyer une nouvelle invitation.")
	end

	local targetPlayer = Players:GetPlayerByUserId(targetUserId)
	if not targetPlayer or targetPlayer.Parent ~= Players then
		return ServerUtils.Err("ERR_TARGET_NOT_FOUND", "Ce joueur n'est plus sur le serveur.")
	end

	if isPlayerInTrade(userId) or isPlayerInTrade(targetUserId) or isInPostTradeCooldown(targetUserId) then
		return ServerUtils.Err("ERR_TRADE_BUSY", "Ce joueur ou toi-même êtes déjà occupé pour le moment.")
	end

	if DataStoreManager.GetProfile(player) == nil or DataStoreManager.GetProfile(targetPlayer) == nil then
		return ServerUtils.Err("ERR_PROFILE_NOT_LOADED", "Un profil joueur est encore en cours de chargement.")
	end

	local now = workspace:GetServerTimeNow()
	for inviteId, existing in pairs(pendingInvitesById) do
		if now >= existing.expiresAt then
			pendingInvitesById[inviteId] = nil
		elseif existing.fromUserId == userId and existing.toUserId == targetUserId then
			return ServerUtils.Err("ERR_TRADE_BUSY", "Une invitation d'échange est déjà en attente pour ce joueur.")
		end
	end

	local inviteId = ServerUtils.GenerateId()
	local expiresAt = now + Config.Trading.InviteTimeoutSeconds

	local invite: PendingInvite = {
		inviteId = inviteId,
		fromUserId = userId,
		fromDisplayName = player.DisplayName,
		toUserId = targetUserId,
		createdAt = now,
		expiresAt = expiresAt,
	}
	pendingInvitesById[inviteId] = invite

	local receivedPayload: Types.TradeInviteReceivedPayload = {
		inviteId = inviteId,
		fromUserId = userId,
		fromDisplayName = player.DisplayName,
		expiresAt = expiresAt,
	}
	TradeInviteReceivedEvent:FireClient(targetPlayer, receivedPayload)

	local result: Types.TradeInviteResultData = {
		inviteId = inviteId,
		targetUserId = targetUserId,
		expiresAt = expiresAt,
	}
	return ServerUtils.Ok(result)
end

-- ============================================================================
-- RemoteFunction J2: RequestTradeRespond
-- ============================================================================

RequestTradeRespondRemote.OnServerInvoke = function(
	player: Player,
	rawPayload: any
): Types.ApiResponse<Types.TradeRespondResultData>
	if not SecurityGuard.CheckRateLimit(player, "RequestTradeRespond", 12) then
		return SecurityGuard.RateLimitedError()
	end

	local payload = SecurityGuard.ValidateTable(rawPayload)
	if not payload then
		return ServerUtils.Err("ERR_INVALID_PAYLOAD", "Réponse d'invitation d'échange invalide.")
	end

	local inviteId = SecurityGuard.ValidateString(payload.inviteId, 1, 64)
	local rawAccept = payload.accept
	if not inviteId or type(rawAccept) ~= "boolean" then
		return ServerUtils.Err("ERR_INVALID_PAYLOAD", "Paramètres de réponse d'échange invalides.")
	end

	local accept = rawAccept :: boolean
	local invite = pendingInvitesById[inviteId]
	if not invite or invite.toUserId ~= player.UserId then
		return ServerUtils.Err("ERR_INVITE_NOT_FOUND", "Cette invitation d'échange est introuvable ou expirée.")
	end

	local now = workspace:GetServerTimeNow()
	if now >= invite.expiresAt then
		pendingInvitesById[inviteId] = nil
		return ServerUtils.Err("ERR_INVITE_NOT_FOUND", "Cette invitation d'échange a expiré.")
	end

	pendingInvitesById[inviteId] = nil

	if not accept then
		local declineResult: Types.TradeRespondResultData = {
			accepted = false,
			trade = nil,
		}
		return ServerUtils.Ok(declineResult)
	end

	local fromPlayer = Players:GetPlayerByUserId(invite.fromUserId)
	if not fromPlayer or fromPlayer.Parent ~= Players then
		return ServerUtils.Err("ERR_TRADE_BUSY", "Le joueur qui t'a invité n'est plus disponible.")
	end

	if
		isPlayerInTrade(invite.fromUserId)
		or isPlayerInTrade(player.UserId)
		or isInPostTradeCooldown(invite.fromUserId)
		or isInPostTradeCooldown(player.UserId)
	then
		return ServerUtils.Err("ERR_TRADE_BUSY", "L'un des joueurs est déjà occupé dans un autre échange.")
	end

	if DataStoreManager.GetProfile(fromPlayer) == nil or DataStoreManager.GetProfile(player) == nil then
		return ServerUtils.Err("ERR_PROFILE_NOT_LOADED", "Un profil joueur est encore en cours de chargement.")
	end

	clearPendingInvitesForUser(fromPlayer.UserId)
	clearPendingInvitesForUser(player.UserId)

	local tradeId = ServerUtils.GenerateId()
	local session: TradeSession = {
		tradeId = tradeId,
		status = "Negotiating",
		sideA = {
			userId = fromPlayer.UserId,
			displayName = fromPlayer.DisplayName,
			offeredEntryIds = {},
			offeredStars = {},
			stardustOffer = 0,
			isReady = false,
			isConfirmed = false,
		},
		sideB = {
			userId = player.UserId,
			displayName = player.DisplayName,
			offeredEntryIds = {},
			offeredStars = {},
			stardustOffer = 0,
			isReady = false,
			isConfirmed = false,
		},
		lastOfferUpdatedAt = now,
		confirmUnlockAt = now + Config.Trading.ConfirmSafetyDelaySeconds,
		cancelReason = nil,
		executing = false,
	}

	activeSessionsById[tradeId] = session
	activeTradeIdByUser[fromPlayer.UserId] = tradeId
	activeTradeIdByUser[player.UserId] = tradeId

	setPlayerInTradeAttribute(fromPlayer.UserId, true)
	setPlayerInTradeAttribute(player.UserId, true)

	local snapshot = emitTradeStateToParticipants(session)

	local acceptResult: Types.TradeRespondResultData = {
		accepted = true,
		trade = snapshot,
	}
	return ServerUtils.Ok(acceptResult)
end

-- ============================================================================
-- RemoteFunction J3: RequestTradeUpdateOffer
-- ============================================================================

RequestTradeUpdateOfferRemote.OnServerInvoke = function(
	player: Player,
	rawPayload: any
): Types.ApiResponse<Types.TradeActionResultData>
	if not SecurityGuard.CheckRateLimit(player, "RequestTradeUpdateOffer", 20) then
		return SecurityGuard.RateLimitedError()
	end

	local payload = SecurityGuard.ValidateTable(rawPayload)
	if not payload then
		return ServerUtils.Err("ERR_INVALID_PAYLOAD", "Mise à jour d'offre d'échange invalide.")
	end

	local tradeId = SecurityGuard.ValidateString(payload.tradeId, 1, 64)
	if not tradeId then
		return ServerUtils.Err("ERR_INVALID_PAYLOAD", "Identifiant d'échange invalide.")
	end

	local session = activeSessionsById[tradeId]
	if not session then
		return ServerUtils.Err("ERR_TRADE_NOT_FOUND", "Session d'échange introuvable.")
	end

	local side = getSideForUser(session, player.UserId)
	if not side then
		return ServerUtils.Err("ERR_TRADE_NOT_FOUND", "Tu ne participes pas à cette session d'échange.")
	end

	if session.executing or (session.status ~= "Negotiating" and session.status ~= "Confirming") then
		return ServerUtils.Err("ERR_TRADE_INVALID_STATE", "Impossible de modifier l'offre dans cet état.")
	end

	local entryIds, entryErrCode, entryErrMsg = validateOfferEntryIds(payload.entryIds)
	if not entryIds then
		return ServerUtils.Err(entryErrCode or "ERR_INVALID_PAYLOAD", entryErrMsg or "Offre d'étoiles invalide.")
	end

	local stardustOffer = 0
	if payload.stardustOffer ~= nil then
		local validatedStardust = SecurityGuard.ValidateIntInRange(
			payload.stardustOffer,
			0,
			Config.Trading.MaxStardustOffer
		)
		if validatedStardust == nil then
			return ServerUtils.Err("ERR_INVALID_PAYLOAD", "Montant de Stardust proposé invalide.")
		end
		stardustOffer = validatedStardust
	end

	local profile = DataStoreManager.GetProfile(player)
	if not profile then
		return ServerUtils.Err("ERR_PROFILE_NOT_LOADED", "Ton profil stellaire n'est pas disponible.")
	end

	if profile.Stardust < stardustOffer then
		return ServerUtils.Err("ERR_INSUFFICIENT_STARDUST", "Tu n'as pas assez de Stardust pour cette offre.")
	end

	local verifiedStars, _, verifyErrCode, verifyErrMsg = collectAndVerifyOfferedEntries(profile, entryIds)
	if not verifiedStars then
		return ServerUtils.Err(
			verifyErrCode or "ERR_STAR_NOT_FOUND",
			verifyErrMsg or "Certaines étoiles proposées ne sont pas disponibles."
		)
	end

	-- Commit updated offer & lock offered EntryIds
	side.offeredEntryIds = entryIds
	side.offeredStars = verifiedStars
	side.stardustOffer = stardustOffer
	setLockedEntriesForUser(player.UserId, entryIds)

	-- Anti-scam reset: invalidate Ready & Confirm for BOTH participants and arm safety delay
	local now = workspace:GetServerTimeNow()
	session.sideA.isReady = false
	session.sideA.isConfirmed = false
	session.sideB.isReady = false
	session.sideB.isConfirmed = false
	session.status = "Negotiating"
	session.lastOfferUpdatedAt = now
	session.confirmUnlockAt = now + Config.Trading.ConfirmSafetyDelaySeconds

	local snapshot = emitTradeStateToParticipants(session)
	return ServerUtils.Ok({ trade = snapshot })
end

-- ============================================================================
-- RemoteFunction J4: RequestTradeSetReady
-- ============================================================================

RequestTradeSetReadyRemote.OnServerInvoke = function(
	player: Player,
	rawPayload: any
): Types.ApiResponse<Types.TradeActionResultData>
	if not SecurityGuard.CheckRateLimit(player, "RequestTradeSetReady", 20) then
		return SecurityGuard.RateLimitedError()
	end

	local payload = SecurityGuard.ValidateTable(rawPayload)
	if not payload then
		return ServerUtils.Err("ERR_INVALID_PAYLOAD", "Requête de validation d'échange invalide.")
	end

	local tradeId = SecurityGuard.ValidateString(payload.tradeId, 1, 64)
	local rawReady = payload.ready
	if not tradeId or type(rawReady) ~= "boolean" then
		return ServerUtils.Err("ERR_INVALID_PAYLOAD", "Paramètres de préparation d'échange invalides.")
	end

	local session = activeSessionsById[tradeId]
	if not session then
		return ServerUtils.Err("ERR_TRADE_NOT_FOUND", "Session d'échange introuvable.")
	end

	local side = getSideForUser(session, player.UserId)
	if not side then
		return ServerUtils.Err("ERR_TRADE_NOT_FOUND", "Tu ne participes pas à cette session d'échange.")
	end

	if session.executing or (session.status ~= "Negotiating" and session.status ~= "Confirming") then
		return ServerUtils.Err("ERR_TRADE_INVALID_STATE", "Action impossible dans l'état actuel de l'échange.")
	end

	local ready = rawReady :: boolean
	side.isReady = ready

	-- In Studio simulated trade mode, the bot partner mirrors readiness automatically
	if RunService:IsStudio() and session.isSimulatedBot == true then
		session.sideB.isReady = ready
	end

	if not ready then
		session.status = "Negotiating"
		session.sideA.isConfirmed = false
		session.sideB.isConfirmed = false
	else
		if session.sideA.isReady and session.sideB.isReady then
			local now = workspace:GetServerTimeNow()
			session.status = "Confirming"
			session.confirmUnlockAt = math.max(
				session.confirmUnlockAt,
				now + Config.Trading.ConfirmSafetyDelaySeconds
			)
		end
	end

	local snapshot = emitTradeStateToParticipants(session)
	return ServerUtils.Ok({ trade = snapshot })
end

-- ============================================================================
-- RemoteFunction J5: RequestTradeConfirm (Atomic Swap + Dual Immediate Save)
-- ============================================================================

RequestTradeConfirmRemote.OnServerInvoke = function(
	player: Player,
	rawPayload: any
): Types.ApiResponse<Types.TradeActionResultData>
	if not SecurityGuard.CheckRateLimit(player, "RequestTradeConfirm", 15) then
		return SecurityGuard.RateLimitedError()
	end

	local payload = SecurityGuard.ValidateTable(rawPayload)
	if not payload then
		return ServerUtils.Err("ERR_INVALID_PAYLOAD", "Requête de confirmation d'échange invalide.")
	end

	local tradeId = SecurityGuard.ValidateString(payload.tradeId, 1, 64)
	if not tradeId then
		return ServerUtils.Err("ERR_INVALID_PAYLOAD", "Identifiant d'échange invalide.")
	end

	local session = activeSessionsById[tradeId]
	if not session then
		return ServerUtils.Err("ERR_TRADE_NOT_FOUND", "Session d'échange introuvable.")
	end

	local side = getSideForUser(session, player.UserId)
	if not side then
		return ServerUtils.Err("ERR_TRADE_NOT_FOUND", "Tu ne participes pas à cette session d'échange.")
	end

	if session.executing or session.status ~= "Confirming" or not session.sideA.isReady or not session.sideB.isReady then
		return ServerUtils.Err("ERR_TRADE_INVALID_STATE", "Les deux joueurs doivent d'abord valider leur offre.")
	end

	local now = workspace:GetServerTimeNow()
	if now < session.confirmUnlockAt then
		return ServerUtils.Err("ERR_TRADE_SAFETY_DELAY", "Patiente la fin du délai de sécurité avant de confirmer.")
	end

	side.isConfirmed = true

	-- Studio-only simulated trade completion with Bot Partner (never active in production)
	if RunService:IsStudio() and session.isSimulatedBot == true then
		session.sideB.isConfirmed = true
		session.executing = true

		local sideA = session.sideA
		local sideB = session.sideB
		local profileA = DataStoreManager.GetProfile(player)
		if not profileA then
			closeAndUnlockSession(session, "Cancelled", "Profil joueur indisponible.", false)
			return ServerUtils.Err("ERR_PROFILE_NOT_LOADED", "Ton profil n'est pas disponible.")
		end

		local itemsFromA, idsFromA, errCodeA, errMsgA = collectAndVerifyOfferedEntries(profileA, sideA.offeredEntryIds)
		if not itemsFromA or not idsFromA then
			closeAndUnlockSession(session, "Cancelled", errMsgA or "Offre invalide.", false)
			return ServerUtils.Err(errCodeA or "ERR_STAR_NOT_FOUND", errMsgA or "Une étoile proposée n'est plus disponible.")
		end

		if profileA.Stardust < sideA.stardustOffer then
			closeAndUnlockSession(session, "Cancelled", "Solde de Stardust insuffisant.", false)
			return ServerUtils.Err("ERR_INSUFFICIENT_STARDUST", "Tu n'as pas assez de Stardust.")
		end

		local maxInvA = getEffectiveMaxInventory(player)
		if (#profileA.StarInventory - #itemsFromA + #sideB.offeredStars) > maxInvA then
			closeAndUnlockSession(session, "Cancelled", "Ton sac d'étoiles n'a pas assez de place.", false)
			return ServerUtils.Err("ERR_INVENTORY_FULL", "Ton sac d'étoiles est plein.")
		end

		local netDelta = sideB.stardustOffer - sideA.stardustOffer
		local botItemsClone = ServerUtils.DeepClone(sideB.offeredStars)

		local okSim, simErrCode, simErrMsg = DataStoreManager.MutateProfile(
			player,
			"TradeComplete",
			function(pA: Types.PlayerProfile): (boolean, Types.ErrorCode?, string?)
				if pA.Stardust < sideA.stardustOffer then
					return false, "ERR_INSUFFICIENT_STARDUST", "Tu n'as pas assez de Stardust."
				end
				local updatedInv, invOk = buildPostTradeInventory(pA.StarInventory, idsFromA, #itemsFromA, botItemsClone)
				if not invOk or not updatedInv then
					return false, "ERR_STAR_NOT_FOUND", "Une étoile proposée n'est plus disponible."
				end
				pA.StarInventory = updatedInv
				pA.Stardust = math.max(0, pA.Stardust + netDelta)
				return true, nil, nil
			end
		)

		if not okSim then
			closeAndUnlockSession(session, "Cancelled", simErrMsg or "Échec du trade simulé.", false)
			return ServerUtils.Err(simErrCode or "ERR_INTERNAL", simErrMsg or "Impossible de finaliser le trade simulé.")
		end

		local completedSnapshot = closeAndUnlockSession(session, "Completed", nil, false)
		print(string.format(
			"[ASTREIA.TradeAudit] SIMULATED_STUDIO_OK | tradeId=%s | %s(%d) <-> Orin(Bot)",
			session.tradeId,
			player.Name,
			player.UserId
		))
		return ServerUtils.Ok({ trade = completedSnapshot })
	end

	if not (session.sideA.isConfirmed and session.sideB.isConfirmed) then
		local snapshot = emitTradeStateToParticipants(session)
		return ServerUtils.Ok({ trade = snapshot })
	end

	-- ========================================================================
	-- SYNCHRONOUS ATOMIC SWAP (ZERO YIELD UNTIL COMPLETION)
	-- ========================================================================
	session.executing = true

	local sideA = session.sideA
	local sideB = session.sideB

	local playerA = Players:GetPlayerByUserId(sideA.userId)
	local playerB = Players:GetPlayerByUserId(sideB.userId)
	if not playerA or playerA.Parent ~= Players or not playerB or playerB.Parent ~= Players then
		warn(string.format(
			"[ASTREIA.TradeAudit] ABORT | tradeId=%s | reason=ParticipantDisconnected | userA=%d | userB=%d",
			session.tradeId,
			sideA.userId,
			sideB.userId
		))
		closeAndUnlockSession(session, "Cancelled", "Un participant s'est déconnecté avant la fin de l'échange.", false)
		return ServerUtils.Err("ERR_TARGET_NOT_FOUND", "L'autre joueur s'est déconnecté.")
	end

	local profileA = DataStoreManager.GetProfile(playerA)
	local profileB = DataStoreManager.GetProfile(playerB)
	if not profileA or not profileB then
		warn(string.format(
			"[ASTREIA.TradeAudit] ABORT | tradeId=%s | reason=ProfileUnavailable | userA=%s(%d) | userB=%s(%d)",
			session.tradeId,
			playerA.Name,
			sideA.userId,
			playerB.Name,
			sideB.userId
		))
		closeAndUnlockSession(session, "Cancelled", "Un profil joueur était indisponible.", false)
		return ServerUtils.Err("ERR_PROFILE_NOT_LOADED", "Un profil joueur n'est pas disponible.")
	end

	-- Reject completely empty trade cleanly without closing session
	if
		#sideA.offeredEntryIds == 0
		and #sideB.offeredEntryIds == 0
		and sideA.stardustOffer == 0
		and sideB.stardustOffer == 0
	then
		session.executing = false
		sideA.isReady = false
		sideA.isConfirmed = false
		sideB.isReady = false
		sideB.isConfirmed = false
		session.status = "Negotiating"
		emitTradeStateToParticipants(session)
		return ServerUtils.Err("ERR_TRADE_INVALID_STATE", "Propose au moins une étoile ou des Stardust pour échanger.")
	end

	-- Re-verify every offered EntryId on both sides (presence, unlocked, no duplicates)
	local itemsFromA, idsFromA, errCodeA, errMsgA = collectAndVerifyOfferedEntries(profileA, sideA.offeredEntryIds)
	if not itemsFromA or not idsFromA then
		warn(string.format(
			"[ASTREIA.TradeAudit] ABORT | tradeId=%s | reason=OfferInvalidA(%s) | userA=%s(%d) | userB=%s(%d)",
			session.tradeId,
			tostring(errCodeA),
			playerA.Name,
			sideA.userId,
			playerB.Name,
			sideB.userId
		))
		closeAndUnlockSession(session, "Cancelled", errMsgA or "L'offre d'un joueur n'est plus valide.", false)
		return ServerUtils.Err(errCodeA or "ERR_STAR_NOT_FOUND", errMsgA or "Une étoile proposée n'est plus disponible.")
	end

	local itemsFromB, idsFromB, errCodeB, errMsgB = collectAndVerifyOfferedEntries(profileB, sideB.offeredEntryIds)
	if not itemsFromB or not idsFromB then
		warn(string.format(
			"[ASTREIA.TradeAudit] ABORT | tradeId=%s | reason=OfferInvalidB(%s) | userA=%s(%d) | userB=%s(%d)",
			session.tradeId,
			tostring(errCodeB),
			playerA.Name,
			sideA.userId,
			playerB.Name,
			sideB.userId
		))
		closeAndUnlockSession(session, "Cancelled", errMsgB or "L'offre d'un joueur n'est plus valide.", false)
		return ServerUtils.Err(errCodeB or "ERR_STAR_NOT_FOUND", errMsgB or "Une étoile proposée n'est plus disponible.")
	end

	-- Re-verify Stardust balances on both sides
	if profileA.Stardust < sideA.stardustOffer or profileB.Stardust < sideB.stardustOffer then
		warn(string.format(
			"[ASTREIA.TradeAudit] ABORT | tradeId=%s | reason=InsufficientStardust | %s(%d) has %d/%d SD | %s(%d) has %d/%d SD",
			session.tradeId,
			playerA.Name,
			sideA.userId,
			profileA.Stardust,
			sideA.stardustOffer,
			playerB.Name,
			sideB.userId,
			profileB.Stardust,
			sideB.stardustOffer
		))
		closeAndUnlockSession(session, "Cancelled", "Solde de Stardust insuffisant pour finaliser l'échange.", false)
		return ServerUtils.Err("ERR_INSUFFICIENT_STARDUST", "Solde de Stardust insuffisant pour finaliser l'échange.")
	end

	-- Verify post-trade inventory capacities on both sides
	local maxInvA = getEffectiveMaxInventory(playerA)
	local maxInvB = getEffectiveMaxInventory(playerB)
	local postCountA = #profileA.StarInventory - #itemsFromA + #itemsFromB
	local postCountB = #profileB.StarInventory - #itemsFromB + #itemsFromA

	if postCountA > maxInvA or postCountB > maxInvB then
		warn(string.format(
			"[ASTREIA.TradeAudit] ABORT | tradeId=%s | reason=InventoryFull | %s(%d) post=%d/%d | %s(%d) post=%d/%d",
			session.tradeId,
			playerA.Name,
			sideA.userId,
			postCountA,
			maxInvA,
			playerB.Name,
			sideB.userId,
			postCountB,
			maxInvB
		))
		closeAndUnlockSession(
			session,
			"Cancelled",
			"Capacité du sac insuffisante pour recevoir les étoiles échangées.",
			false
		)
		return ServerUtils.Err(
			"ERR_INVENTORY_FULL",
			"L'un des sacs d'étoiles n'a pas assez de place pour finaliser cet échange."
		)
	end

	local netStardustDeltaA = sideB.stardustOffer - sideA.stardustOffer
	local netStardustDeltaB = sideA.stardustOffer - sideB.stardustOffer

	-- Keep an immutable deep-cloned backup of A before mutating so a B failure guarantees 0 loss / 0 duplication
	local previousInventoryA = ServerUtils.DeepClone(profileA.StarInventory)
	local previousStardustA = profileA.Stardust

	-- Pre-build post-trade inventories for both sides in memory before any mutation
	local nextInventoryA, invOkA = buildPostTradeInventory(profileA.StarInventory, idsFromA, #itemsFromA, itemsFromB)
	local nextInventoryB, invOkB = buildPostTradeInventory(profileB.StarInventory, idsFromB, #itemsFromB, itemsFromA)
	if not invOkA or not nextInventoryA or not invOkB or not nextInventoryB then
		warn(string.format(
			"[ASTREIA.TradeAudit] ABORT | tradeId=%s | reason=PreSwapInventoryIntegrityFailed | userA=%s(%d) | userB=%s(%d)",
			session.tradeId,
			playerA.Name,
			sideA.userId,
			playerB.Name,
			sideB.userId
		))
		closeAndUnlockSession(session, "Cancelled", "Intégrité des inventaires modifiée avant la finalisation.", false)
		return ServerUtils.Err("ERR_STAR_NOT_FOUND", "Une étoile proposée n'est plus disponible.")
	end

	-- Mutate A synchronously (no Codex/UnlockedAuras/Stats modification)
	local okA, mutErrCodeA, mutErrMsgA = DataStoreManager.MutateProfile(
		playerA,
		"TradeComplete",
		function(pA: Types.PlayerProfile): (boolean, Types.ErrorCode?, string?)
			if pA.Stardust < sideA.stardustOffer then
				return false, "ERR_INSUFFICIENT_STARDUST", "Solde de Stardust insuffisant."
			end
			pA.StarInventory = nextInventoryA
			pA.Stardust = math.max(0, pA.Stardust + netStardustDeltaA)
			return true, nil, nil
		end
	)

	if not okA then
		warn(string.format(
			"[ASTREIA.TradeAudit] ABORT | tradeId=%s | reason=MutateProfileFailedA(%s) | userA=%s(%d) | userB=%s(%d)",
			session.tradeId,
			tostring(mutErrCodeA),
			playerA.Name,
			sideA.userId,
			playerB.Name,
			sideB.userId
		))
		closeAndUnlockSession(session, "Cancelled", mutErrMsgA or "Erreur lors de la mise à jour du profil.", false)
		return ServerUtils.Err(mutErrCodeA or "ERR_INTERNAL", mutErrMsgA or "Impossible de finaliser l'échange.")
	end

	-- Mutate B synchronously (no Codex/UnlockedAuras/Stats modification)
	local okB, mutErrCodeB, mutErrMsgB = DataStoreManager.MutateProfile(
		playerB,
		"TradeComplete",
		function(pB: Types.PlayerProfile): (boolean, Types.ErrorCode?, string?)
			if pB.Stardust < sideB.stardustOffer then
				return false, "ERR_INSUFFICIENT_STARDUST", "Solde de Stardust insuffisant."
			end
			pB.StarInventory = nextInventoryB
			pB.Stardust = math.max(0, pB.Stardust + netStardustDeltaB)
			return true, nil, nil
		end
	)

	if not okB then
		-- Complete synchronous rollback of playerA if playerB unexpectedly failed
		local rollbackOk, rollbackErrCode, rollbackErrMsg = DataStoreManager.MutateProfile(
			playerA,
			"TradeRollback",
			function(pA: Types.PlayerProfile): (boolean, Types.ErrorCode?, string?)
				pA.StarInventory = ServerUtils.DeepClone(previousInventoryA)
				pA.Stardust = previousStardustA
				return true, nil, nil
			end
		)
		if not rollbackOk then
			profileA.StarInventory = ServerUtils.DeepClone(previousInventoryA)
			profileA.Stardust = previousStardustA
			warn(string.format(
				"[ASTREIA.TradeAudit] ROLLBACK_FALLBACK | tradeId=%s | userA=%s(%d) | err=%s (%s)",
				session.tradeId,
				playerA.Name,
				sideA.userId,
				tostring(rollbackErrCode),
				tostring(rollbackErrMsg)
			))
		end
		warn(string.format(
			"[ASTREIA.TradeAudit] ABORT | tradeId=%s | reason=MutateProfileFailedB_RollbackA(%s) | userA=%s(%d) | userB=%s(%d)",
			session.tradeId,
			tostring(mutErrCodeB),
			playerA.Name,
			sideA.userId,
			playerB.Name,
			sideB.userId
		))
		closeAndUnlockSession(session, "Cancelled", mutErrMsgB or "Échange annulé suite à une erreur interne.", false)
		return ServerUtils.Err(mutErrCodeB or "ERR_INTERNAL", mutErrMsgB or "Impossible de finaliser l'échange.")
	end

	-- Release locks, apply 5s cooldown, notify participants, log audit, and save BOTH profiles immediately
	local completedSnapshot = closeAndUnlockSession(session, "Completed", nil, true)

	print(string.format(
		"[ASTREIA.TradeAudit] OK | tradeId=%s | %s(%d) gave %d stars + %d SD <-> %s(%d) gave %d stars + %d SD",
		session.tradeId,
		playerA.Name,
		sideA.userId,
		#itemsFromA,
		sideA.stardustOffer,
		playerB.Name,
		sideB.userId,
		#itemsFromB,
		sideB.stardustOffer
	))

	flushTradeSave(playerA, sideA.userId, session.tradeId, "A")
	flushTradeSave(playerB, sideB.userId, session.tradeId, "B")

	return ServerUtils.Ok({ trade = completedSnapshot })
end

-- ============================================================================
-- RemoteFunction J6: RequestTradeCancel
-- ============================================================================

RequestTradeCancelRemote.OnServerInvoke = function(
	player: Player,
	rawPayload: any
): Types.ApiResponse<Types.TradeActionResultData>
	if not SecurityGuard.CheckRateLimit(player, "RequestTradeCancel", 15) then
		return SecurityGuard.RateLimitedError()
	end

	local payload = SecurityGuard.ValidateTable(rawPayload)
	if not payload then
		return ServerUtils.Err("ERR_INVALID_PAYLOAD", "Requête d'annulation d'échange invalide.")
	end

	local tradeId = SecurityGuard.ValidateString(payload.tradeId, 1, 64)
	if not tradeId then
		return ServerUtils.Err("ERR_INVALID_PAYLOAD", "Identifiant d'échange invalide.")
	end

	local session = activeSessionsById[tradeId]
	if not session then
		return ServerUtils.Err("ERR_TRADE_NOT_FOUND", "Session d'échange introuvable.")
	end

	if getSideForUser(session, player.UserId) == nil then
		return ServerUtils.Err("ERR_TRADE_NOT_FOUND", "Tu ne participes pas à cette session d'échange.")
	end

	if session.executing or (session.status ~= "Negotiating" and session.status ~= "Confirming") then
		return ServerUtils.Err("ERR_TRADE_INVALID_STATE", "Cet échange ne peut plus être annulé.")
	end

	local cancelReason = string.format("%s a annulé l'échange.", player.DisplayName)
	local cancelledSnapshot = closeAndUnlockSession(session, "Cancelled", cancelReason, false)

	return ServerUtils.Ok({ trade = cancelledSnapshot })
end

-- ============================================================================
-- Service Registration (ServerTypes.TradeManagerApi)
-- ============================================================================

local function startSimulatedStudioTrade(player: Player): boolean
	if not RunService:IsStudio() then
		return false
	end

	local userId = player.UserId
	if isPlayerInTrade(userId) then
		local existingId = activeTradeIdByUser[userId]
		if existingId and activeSessionsById[existingId] then
			closeAndUnlockSession(activeSessionsById[existingId], "Cancelled", "Nouveau test de trade lancé.", false)
		end
	end

	local profile = DataStoreManager.GetProfile(player)
	if not profile then
		return false
	end

	local botUserId = -9999
	local botStarValue = Config.CalculateStarStardustValue("BorealShard", "Prismatic", true)
	local botEntry: Types.CaughtStarEntry = {
		EntryId = ServerUtils.GenerateId(),
		StarId = "BorealShard",
		MutationId = "Prismatic",
		StardustValue = botStarValue,
		CaughtAt = os.time(),
		Locked = false,
	}

	local now = workspace:GetServerTimeNow()
	local tradeId = "SIM_" .. ServerUtils.GenerateId()

	local session: TradeSession = {
		tradeId = tradeId,
		status = "Negotiating",
		sideA = {
			userId = userId,
			displayName = getPlayerDisplayName(player),
			offeredEntryIds = {},
			offeredStars = {},
			stardustOffer = 0,
			isReady = false,
			isConfirmed = false,
		},
		sideB = {
			userId = botUserId,
			displayName = "Orin (Bot Test)",
			offeredEntryIds = { botEntry.EntryId },
			offeredStars = { botEntry },
			stardustOffer = 250,
			isReady = true,
			isConfirmed = false,
		},
		lastOfferUpdatedAt = now,
		confirmUnlockAt = now + Config.Trading.ConfirmSafetyDelaySeconds,
		cancelReason = nil,
		executing = false,
		isSimulatedBot = true,
	}

	activeSessionsById[tradeId] = session
	activeTradeIdByUser[userId] = tradeId
	lockedEntriesByUser[userId] = {}
	setPlayerInTradeAttribute(userId, true)

	emitTradeStateToParticipants(session)
	return true
end

local api: ServerTypes.TradeManagerApi = {
	IsPlayerInTrade = isPlayerInTrade,
	IsEntryLockedInTrade = isEntryLockedInTrade,
	StartSimulatedStudioTrade = startSimulatedStudioTrade,
}

Services.Register("TradeManager", api)

-- ============================================================================
-- Lifecycle: PlayerAdded, PlayerRemoving & Invite Janitor
-- ============================================================================

local function onPlayerAdded(player: Player)
	player:SetAttribute("IsInTrade", false)
end

local function onPlayerRemoving(player: Player)
	local userId = player.UserId

	clearPendingInvitesForUser(userId)

	local activeTradeId = activeTradeIdByUser[userId]
	if activeTradeId then
		local session = activeSessionsById[activeTradeId]
		if session and not session.executing then
			local reason = string.format("%s a quitté le serveur.", player.DisplayName)
			closeAndUnlockSession(session, "Cancelled", reason, false)
		end
	end

	activeTradeIdByUser[userId] = nil
	clearLockedEntriesForUser(userId)
	tradeCooldownUntilByUser[userId] = nil
	cooldowns:ClearPlayer(userId)
end

Players.PlayerAdded:Connect(onPlayerAdded)
Players.PlayerRemoving:Connect(onPlayerRemoving)

for _, existingPlayer in ipairs(Players:GetPlayers()) do
	onPlayerAdded(existingPlayer)
end

task.spawn(function()
	while true do
		task.wait(INVITE_JANITOR_INTERVAL_SECONDS)

		local now = workspace:GetServerTimeNow()
		local expiredIds: { string } = {}

		for inviteId, invite in pairs(pendingInvitesById) do
			local fromPlayer = Players:GetPlayerByUserId(invite.fromUserId)
			local toPlayer = Players:GetPlayerByUserId(invite.toUserId)
			if
				now >= invite.expiresAt
				or not fromPlayer
				or fromPlayer.Parent ~= Players
				or not toPlayer
				or toPlayer.Parent ~= Players
			then
				table.insert(expiredIds, inviteId)
			end
		end

		for _, inviteId in ipairs(expiredIds) do
			pendingInvitesById[inviteId] = nil
		end
	end
end)
