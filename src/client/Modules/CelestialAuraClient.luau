--!strict
--[[
	ASTREIA - CelestialAuraClient
	Client-side state & backend access layer for the 7 Celestial Auras (Domaine Q).
	Reads exclusively from ReplicatedStorage.Shared.AuraConfig, ClientState (profile),
	the replicated Player attribute EquippedAuraId, and the AuraUnlocked RemoteEvent.
	Mutations go through RequestEquipCelestialAura with strict busy locking and
	zero optimistic fake-success.

	Server stays 100% authoritative; GetProgress is purely indicative for UI display.
	StarterPlayerScripts.Client.Modules.CelestialAuraClient
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Types = require(Shared:WaitForChild("Types"))
local Remotes = require(Shared:WaitForChild("Remotes"))
local AuraConfig = require(Shared:WaitForChild("AuraConfig"))

local ClientState = require(script.Parent.ClientState)
local Net = require(script.Parent.Net)
local Signal = require(script.Parent.Signal)

export type AuraConfigEntry = AuraConfig.AuraConfigEntry
export type AuraUnlockSource = AuraConfig.AuraUnlockSource

export type AuraUnlockPayload = {
	auraId: string,
	source: string,
}

export type ProgressInfo = {
	current: number,
	target: number,
	label: string,
}

-- ============================================================================
-- Constants & Error Copy (French)
-- ============================================================================

local EQUIP_REMOTE_NAME: Remotes.FunctionName = "RequestEquipCelestialAura"
local UNLOCK_EVENT_NAME: Remotes.EventName = "AuraUnlocked"
local EQUIPPED_ATTR_NAME = "EquippedAuraId"
local EQUIP_TIMEOUT_SECONDS = 10
-- Small grace window so the live AuraUnlocked event (carrying exact server source)
-- takes precedence over a post-boot ProfileChanged diff before fallback emission.
local DIFF_UNLOCK_FALLBACK_DELAY = 0.25

local ERROR_MESSAGES_FR: { [string]: string } = {
	ERR_RATE_LIMITED = "Doucement, veilleur... réessaie dans un instant.",
	ERR_COOLDOWN_ACTIVE = "Patiente un instant avant de changer d'aura.",
	ERR_NOT_OWNED = "Tu n'as pas encore débloqué cette aura.",
	ERR_INVALID_AURA = "Cette aura n'est pas disponible.",
	ERR_INVALID_PAYLOAD = "Requête d'aura invalide.",
	ERR_PROFILE_NOT_LOADED = "Ton profil se charge encore. Patiente un instant.",
	ERR_TIMEOUT = "Le serveur met trop de temps à répondre. Réessaie dans un instant.",
	ERR_INTERNAL = "Une perturbation stellaire est survenue. Réessaie dans un instant.",
}

-- Typed views of frozen Config lookup tables (no chained casts).
local starsById = Config.StarsById :: { [string]: Types.StarConfig }
local loreFragmentsById = Config.LoreFragmentsById :: { [string]: any }
local totalLoreFragments: number = #Config.LoreFragments

-- ============================================================================
-- Static Catalog (Enabled entries sorted by SortOrder)
-- ============================================================================

local ENABLED_CATALOG: { AuraConfigEntry } = {}
do
	for _, entry in ipairs(AuraConfig.Auras) do
		if entry.Enabled then
			table.insert(ENABLED_CATALOG, entry)
		end
	end
	table.sort(ENABLED_CATALOG, function(a: AuraConfigEntry, b: AuraConfigEntry): boolean
		return a.SortOrder < b.SortOrder
	end)
	table.freeze(ENABLED_CATALOG)
end

-- ============================================================================
-- Module & Signals
-- ============================================================================

local CelestialAuraClient = {}

CelestialAuraClient.StateChanged = Signal.new() :: Signal.Signal<()>
CelestialAuraClient.BusyChanged = Signal.new() :: Signal.Signal<boolean>
CelestialAuraClient.AuraUnlocked = Signal.new() :: Signal.Signal<AuraUnlockPayload>

-- ============================================================================
-- Internal State
-- ============================================================================

local started = false
local busy = false
local hasBaselineProfile = false

-- Valid enabled auraIds known to be owned by the local player.
local knownUnlocked: { [string]: boolean } = {}
-- Server-confirmed timestamps from AuraUnlocked events (handles boot race before ProfileUpdated).
local serverConfirmedUnlocks: { [string]: number } = {}
-- Strict per-session deduplication for AuraUnlocked signal emissions.
local notifiedSessionUnlocks: { [string]: boolean } = {}
-- Pending deferred fallback tasks keyed by auraId (cancelled if live event arrives first).
local pendingDiffFallbacks: { [string]: thread } = {}

-- Short-lived server-confirmed equipped id returned by Equip RPC if ProfileUpdated lags by a frame.
local rpcEquippedOverride: string? = nil
local lastEmittedEquipped = ""
local lastProgressSignature = ""

-- ============================================================================
-- Validation & Pure Helpers
-- ============================================================================

local function getEnabledEntry(auraId: any): AuraConfigEntry?
	if type(auraId) ~= "string" or auraId == "" then
		return nil
	end
	local entry = AuraConfig.AurasById[auraId]
	if entry ~= nil and entry.Enabled then
		return entry
	end
	return nil
end

local function readAttributeEquipped(player: Player): string
	local raw = player:GetAttribute(EQUIPPED_ATTR_NAME)
	local entry = getEnabledEntry(raw)
	return if entry ~= nil then entry.Id else ""
end

local function readProfileEquipped(profile: Types.PlayerProfile?): string
	if profile == nil then
		return ""
	end
	local entry = getEnabledEntry(profile.EquippedCelestialAura)
	return if entry ~= nil then entry.Id else ""
end

local function getEffectiveEquippedId(): string
	if rpcEquippedOverride ~= nil then
		return rpcEquippedOverride
	end
	local profile = ClientState.GetProfile()
	if profile ~= nil then
		return readProfileEquipped(profile)
	end
	return readAttributeEquipped(Players.LocalPlayer)
end

local function countDiscoveredStars(profile: Types.PlayerProfile): number
	local unlockedAuras = profile.UnlockedAuras
	if type(unlockedAuras) ~= "table" then
		return 0
	end
	local count = 0
	for starId, amount in pairs(unlockedAuras :: { [string]: any }) do
		if type(amount) == "number" and amount > 0 and starsById[starId] ~= nil then
			count += 1
		end
	end
	return count
end

local function countFoundLoreFragments(profile: Types.PlayerProfile): number
	local found = profile.FoundLoreFragments
	if type(found) ~= "table" then
		return 0
	end
	local count = 0
	for fragId, isFound in pairs(found :: { [string]: any }) do
		if isFound == true and loreFragmentsById[fragId] ~= nil then
			count += 1
		end
	end
	return count
end

local function computeProgressSignature(profile: Types.PlayerProfile): string
	local discovered = countDiscoveredStars(profile)
	local loreCount = countFoundLoreFragments(profile)
	local stats = profile.Stats
	local totalForges = if type(stats) == "table" and type(stats.TotalForges) == "number"
		then stats.TotalForges
		else 0
	local bestRarity = if type(stats) == "table" and type(stats.BestRarityOrder) == "number"
		then stats.BestRarityOrder
		else 0
	local dailyLogin = profile.DailyLogin
	local streakDay = if type(dailyLogin) == "table" and type(dailyLogin.StreakDay) == "number"
		then dailyLogin.StreakDay
		else 0
	return string.format("%d:%d:%d:%d:%d", discovered, loreCount, totalForges, bestRarity, streakDay)
end

local function inferFallbackSource(entry: AuraConfigEntry, reason: string?): string
	if reason == "AdminGrant" or reason == "Admin" then
		return "Admin"
	end
	local firstClause = entry.UnlockAnyOf[1]
	if firstClause ~= nil then
		return firstClause.Source
	end
	return "Codex"
end

local function translateError(code: string?, serverMessage: string?, timedOut: boolean?): (string, string)
	if timedOut == true then
		return "ERR_TIMEOUT", ERROR_MESSAGES_FR.ERR_TIMEOUT
	end
	local normalizedCode = if type(code) == "string" and code ~= "" then code else "ERR_INTERNAL"
	local mapped = ERROR_MESSAGES_FR[normalizedCode]
	if mapped ~= nil then
		return normalizedCode, mapped
	end
	if type(serverMessage) == "string" and serverMessage ~= "" then
		return normalizedCode, serverMessage
	end
	return normalizedCode, ERROR_MESSAGES_FR.ERR_INTERNAL
end

-- ============================================================================
-- Unlock Notification Deduplication & State Sync
-- ============================================================================

local function cancelPendingDiffFallback(auraId: string)
	local pending = pendingDiffFallbacks[auraId]
	if pending ~= nil then
		pendingDiffFallbacks[auraId] = nil
		pcall(task.cancel, pending)
	end
end

local function emitUnlockOnce(auraId: string, source: string)
	if notifiedSessionUnlocks[auraId] then
		return
	end
	notifiedSessionUnlocks[auraId] = true
	cancelPendingDiffFallback(auraId)
	CelestialAuraClient.AuraUnlocked:Fire({
		auraId = auraId,
		source = source,
	})
end

local function scheduleDiffUnlockFallback(entry: AuraConfigEntry, reason: string?)
	local auraId = entry.Id
	if notifiedSessionUnlocks[auraId] or pendingDiffFallbacks[auraId] ~= nil then
		return
	end
	local fallbackSource = inferFallbackSource(entry, reason)
	pendingDiffFallbacks[auraId] = task.delay(DIFF_UNLOCK_FALLBACK_DELAY, function()
		pendingDiffFallbacks[auraId] = nil
		emitUnlockOnce(auraId, fallbackSource)
	end)
end

local function syncFromProfile(profile: Types.PlayerProfile, reason: string?, fireStateIfChanged: boolean)
	local isInitialBaseline = not hasBaselineProfile
	hasBaselineProfile = true

	-- Profile is now fresh from the server; clear any temporary RPC bridge.
	rpcEquippedOverride = nil

	local ownedChanged = false
	local newlyUnlocked: { AuraConfigEntry } = {}
	local currentOwned: { [string]: boolean } = {}

	local rawOwned = profile.CelestialAuras
	if type(rawOwned) == "table" then
		for rawId, _ in pairs(rawOwned :: { [string]: any }) do
			local entry = getEnabledEntry(rawId)
			if entry ~= nil then
				currentOwned[entry.Id] = true
				if not knownUnlocked[entry.Id] then
					knownUnlocked[entry.Id] = true
					ownedChanged = true
					if not isInitialBaseline then
						table.insert(newlyUnlocked, entry)
					end
				end
			end
		end
	end

	-- Keep state consistent if an aura was ever removed from profile (e.g. data reset).
	for existingId, _ in pairs(knownUnlocked) do
		if not currentOwned[existingId] and serverConfirmedUnlocks[existingId] == nil then
			knownUnlocked[existingId] = nil
			cancelPendingDiffFallback(existingId)
			ownedChanged = true
		end
	end

	local nextEquipped = readProfileEquipped(profile)
	local equippedChanged = nextEquipped ~= lastEmittedEquipped
	lastEmittedEquipped = nextEquipped

	local nextProgressSig = computeProgressSignature(profile)
	local progressChanged = nextProgressSig ~= lastProgressSignature
	lastProgressSignature = nextProgressSig

	if fireStateIfChanged and (isInitialBaseline or ownedChanged or equippedChanged or progressChanged) then
		CelestialAuraClient.StateChanged:Fire()
	end

	-- Only schedule diff-based unlock signals for post-baseline unlocks (zero boot spam).
	if not isInitialBaseline and #newlyUnlocked > 0 then
		table.sort(newlyUnlocked, function(a: AuraConfigEntry, b: AuraConfigEntry): boolean
			return a.SortOrder < b.SortOrder
		end)
		for _, entry in ipairs(newlyUnlocked) do
			scheduleDiffUnlockFallback(entry, reason)
		end
	end
end

-- ============================================================================
-- Public Lifecycle
-- ============================================================================

function CelestialAuraClient.Start()
	if started then
		return
	end
	started = true

	ClientState.Start()

	-- Seed initial state synchronously if ClientState already hydrated before Start().
	local existingProfile = ClientState.GetProfile()
	if existingProfile ~= nil then
		syncFromProfile(existingProfile, "Initial", false)
	else
		lastEmittedEquipped = readAttributeEquipped(Players.LocalPlayer)
	end

	ClientState.ProfileChanged:Connect(function(profile: Types.PlayerProfile, reason: string)
		syncFromProfile(profile, reason, true)
	end)

	Players.LocalPlayer:GetAttributeChangedSignal(EQUIPPED_ATTR_NAME):Connect(function()
		local attrEquipped = readAttributeEquipped(Players.LocalPlayer)
		if rpcEquippedOverride ~= nil and attrEquipped == rpcEquippedOverride then
			local currentProfile = ClientState.GetProfile()
			if currentProfile == nil or readProfileEquipped(currentProfile) == rpcEquippedOverride then
				rpcEquippedOverride = nil
			end
		end
		local effectiveEquipped = getEffectiveEquippedId()
		if effectiveEquipped ~= lastEmittedEquipped then
			lastEmittedEquipped = effectiveEquipped
			CelestialAuraClient.StateChanged:Fire()
		end
	end)

	local unlockRemote = Remotes.GetEvent(UNLOCK_EVENT_NAME)
	unlockRemote.OnClientEvent:Connect(function(payload: any)
		if type(payload) ~= "table" then
			return
		end
		local payloadTbl = payload :: { [string]: any }
		local entry = getEnabledEntry(payloadTbl.auraId)
		if entry == nil then
			return
		end

		local rawSource = payloadTbl.source
		local source = if type(rawSource) == "string" and rawSource ~= ""
			then rawSource
			else inferFallbackSource(entry, nil)

		local auraId = entry.Id
		local wasKnown = knownUnlocked[auraId] == true
		knownUnlocked[auraId] = true
		if serverConfirmedUnlocks[auraId] == nil then
			serverConfirmedUnlocks[auraId] = os.time()
		end

		if not wasKnown then
			CelestialAuraClient.StateChanged:Fire()
		end

		emitUnlockOnce(auraId, source)
	end)
end

-- ============================================================================
-- Public Read / Catalog API
-- ============================================================================

function CelestialAuraClient.GetCatalog(): { AuraConfigEntry }
	return ENABLED_CATALOG
end

function CelestialAuraClient.GetById(auraId: string): AuraConfigEntry?
	return getEnabledEntry(auraId)
end

function CelestialAuraClient.IsUnlocked(auraId: string): boolean
	local entry = getEnabledEntry(auraId)
	if entry == nil then
		return false
	end
	local profile = ClientState.GetProfile()
	if profile ~= nil and type(profile.CelestialAuras) == "table" then
		if (profile.CelestialAuras :: { [string]: any })[entry.Id] ~= nil then
			return true
		end
	end
	return serverConfirmedUnlocks[entry.Id] ~= nil
end

function CelestialAuraClient.GetUnlockedAt(auraId: string): number?
	local entry = getEnabledEntry(auraId)
	if entry == nil then
		return nil
	end
	local profile = ClientState.GetProfile()
	if profile ~= nil and type(profile.CelestialAuras) == "table" then
		local ts = (profile.CelestialAuras :: { [string]: any })[entry.Id]
		if type(ts) == "number" then
			return ts
		end
	end
	return serverConfirmedUnlocks[entry.Id]
end

function CelestialAuraClient.GetUnlockedCount(): (number, number)
	local unlockedCount = 0
	for _, entry in ipairs(ENABLED_CATALOG) do
		if CelestialAuraClient.IsUnlocked(entry.Id) then
			unlockedCount += 1
		end
	end
	return unlockedCount, #ENABLED_CATALOG
end

function CelestialAuraClient.GetEquippedId(): string
	return getEffectiveEquippedId()
end

function CelestialAuraClient.GetPlayerEquippedId(player: Player): string?
	if typeof(player) ~= "Instance" or not player:IsA("Player") then
		return nil
	end
	local raw = player:GetAttribute(EQUIPPED_ATTR_NAME)
	local entry = getEnabledEntry(raw)
	return if entry ~= nil then entry.Id else nil
end

-- Purely indicative UI progress computed from profile and AuraConfig.RequiredIndexStars.
-- Never used for validation; server AuraService is the sole unlock authority.
function CelestialAuraClient.GetProgress(auraId: string): ProgressInfo?
	local entry = getEnabledEntry(auraId)
	if entry == nil then
		return nil
	end
	local profile = ClientState.GetProfile()
	if profile == nil then
		return nil
	end

	local bestProgress: ProgressInfo? = nil
	local bestRatio = -1

	local discoveredStars: number? = nil
	local foundLore: number? = nil

	local function considerCandidate(currentValue: number, targetValue: number, label: string)
		if targetValue <= 0 then
			return
		end
		local clamped = math.clamp(math.floor(currentValue), 0, targetValue)
		local ratio = clamped / targetValue
		if bestProgress == nil or ratio > bestRatio then
			bestRatio = ratio
			bestProgress = {
				current = clamped,
				target = targetValue,
				label = label,
			}
		end
	end

	for _, clause in ipairs(entry.UnlockAnyOf) do
		if clause.Kind == "IndexPercent" then
			local target = AuraConfig.RequiredIndexStars(clause.Percent)
			local discovered = discoveredStars
			if discovered == nil then
				discovered = countDiscoveredStars(profile)
				discoveredStars = discovered
			end
			local cur = math.clamp(discovered, 0, target)
			considerCandidate(
				cur,
				target,
				string.format("Index : %d/%d (%d %%)", cur, target, clause.Percent)
			)
		elseif clause.Kind == "AllLoreFragments" then
			if totalLoreFragments > 0 then
				local lore = foundLore
				if lore == nil then
					lore = countFoundLoreFragments(profile)
					foundLore = lore
				end
				local cur = math.clamp(lore, 0, totalLoreFragments)
				considerCandidate(
					cur,
					totalLoreFragments,
					string.format("Carnet d'Histoire : %d/%d", cur, totalLoreFragments)
				)
			end
		elseif clause.Kind == "ForgeCount" then
			local target = math.max(1, clause.Count)
			local stats = profile.Stats
			local rawForges = if type(stats) == "table" and type(stats.TotalForges) == "number"
				then stats.TotalForges
				else 0
			local cur = math.clamp(math.floor(rawForges), 0, target)
			considerCandidate(cur, target, string.format("Forge : %d/%d", cur, target))
		elseif clause.Kind == "DailyStreak" then
			local target = math.max(1, clause.Days)
			local dailyLogin = profile.DailyLogin
			local rawStreak = if type(dailyLogin) == "table" and type(dailyLogin.StreakDay) == "number"
				then dailyLogin.StreakDay
				else 0
			local cur = math.clamp(math.floor(rawStreak), 0, target)
			considerCandidate(cur, target, string.format("Connexion : %d/%d jours", cur, target))
		end
	end

	return bestProgress
end

-- ============================================================================
-- Public Mutation API (Server-Authoritative, Anti-Double-Click)
-- ============================================================================

function CelestialAuraClient.IsBusy(): boolean
	return busy
end

function CelestialAuraClient.Equip(auraId: string): (boolean, string?, string?)
	if not started then
		CelestialAuraClient.Start()
	end

	if busy then
		return false, "ERR_COOLDOWN_ACTIVE", ERROR_MESSAGES_FR.ERR_COOLDOWN_ACTIVE
	end

	if type(auraId) ~= "string" then
		return false, "ERR_INVALID_PAYLOAD", ERROR_MESSAGES_FR.ERR_INVALID_PAYLOAD
	end

	-- Local pre-checks to prevent wasted remote calls (server still re-validates everything).
	if auraId ~= "" then
		local entry = getEnabledEntry(auraId)
		if entry == nil then
			return false, "ERR_INVALID_AURA", ERROR_MESSAGES_FR.ERR_INVALID_AURA
		end
		if ClientState.GetProfile() == nil and serverConfirmedUnlocks[entry.Id] == nil then
			return false, "ERR_PROFILE_NOT_LOADED", ERROR_MESSAGES_FR.ERR_PROFILE_NOT_LOADED
		end
		if not CelestialAuraClient.IsUnlocked(entry.Id) then
			return false, "ERR_NOT_OWNED", ERROR_MESSAGES_FR.ERR_NOT_OWNED
		end
	else
		if ClientState.GetProfile() == nil then
			return false, "ERR_PROFILE_NOT_LOADED", ERROR_MESSAGES_FR.ERR_PROFILE_NOT_LOADED
		end
	end

	busy = true
	CelestialAuraClient.BusyChanged:Fire(true)

	local callOk, rawResult = pcall(function(): Net.Response
		return Net.invoke(EQUIP_REMOTE_NAME, { auraId = auraId }, EQUIP_TIMEOUT_SECONDS)
	end)

	busy = false
	CelestialAuraClient.BusyChanged:Fire(false)

	if not callOk or type(rawResult) ~= "table" then
		local errCode, errMsg = translateError("ERR_INTERNAL", nil, false)
		return false, errCode, errMsg
	end

	local response = rawResult :: Net.Response
	if response.ok == true and type(response.data) == "table" then
		local dataTbl = response.data :: { [string]: any }
		local rawEquipped = dataTbl.equipped
		if type(rawEquipped) == "string" then
			local confirmedEntry = getEnabledEntry(rawEquipped)
			local confirmedId = if confirmedEntry ~= nil then confirmedEntry.Id else ""
			local profile = ClientState.GetProfile()
			if profile == nil or readProfileEquipped(profile) ~= confirmedId then
				rpcEquippedOverride = confirmedId
			else
				rpcEquippedOverride = nil
			end
			lastEmittedEquipped = confirmedId
			CelestialAuraClient.StateChanged:Fire()
			return true, nil, nil
		end
	end

	local errCode, errMsg = translateError(response.errorCode, response.message, response.timedOut)
	return false, errCode, errMsg
end

function CelestialAuraClient.Unequip(): (boolean, string?, string?)
	return CelestialAuraClient.Equip("")
end

return CelestialAuraClient
