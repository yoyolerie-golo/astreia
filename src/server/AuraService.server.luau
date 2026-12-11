--!strict
--[[
	ASTREIA - Celestial Auras Service
	Unlocks and equips the 7 Celestial Auras declared in Shared.AuraConfig.
	  - State clauses (Codex, Lore, Forge, Daily Login, Mythic) are evaluated on profile load
	    and after every profile mutation (hook in DataStoreManager.mutateProfile).
	  - Event clauses come from CatchValidator (OnCatch) and CometEvent (OnCometHarvest).
	  - Unlocks are permanent; the mutator re-checks ownership, so an aura is never granted twice.
	  - RequestEquipCelestialAura equips one owned aura ("" unequips). The equipped id is
	    replicated as the Player attribute EquippedAuraId by DataStoreManager.syncPlayerAttributes.
	Data lives in the existing profile (CelestialAuras, EquippedCelestialAura): no DataStore access here.
	ServerScriptService.Server.AuraService
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Types = require(Shared:WaitForChild("Types"))
local Remotes = require(Shared:WaitForChild("Remotes"))
local AuraConfig = require(Shared:WaitForChild("AuraConfig"))

local ServerFolder = assert(script.Parent, "[ASTREIA.AuraService] script.Parent est introuvable.")
local Services = require(ServerFolder:WaitForChild("Services"))
local ServerUtils = require(ServerFolder:WaitForChild("ServerUtils"))
local ServerTypes = require(ServerFolder:WaitForChild("ServerTypes"))
local CodexRewards = require(ServerFolder:WaitForChild("CodexRewards"))
local SecurityGuard = require(ServerFolder:WaitForChild("SecurityGuard"))

type AuraUnlockClause = AuraConfig.AuraUnlockClause

type Grant = {
	auraId: string,
	source: string,
}

-- ============================================================================
-- Dependencies, Remotes & Constants
-- ============================================================================

local DataStoreManager: ServerTypes.DataStoreManagerApi = Services.WaitFor("DataStoreManager")

local RequestEquipCelestialAuraRemote = Remotes.GetFunction("RequestEquipCelestialAura")
local AuraUnlockedEvent = Remotes.GetEvent("AuraUnlocked")

local UNLOCK_REASON = "CelestialAuraUnlock"
local EQUIP_REASON = "EquipCelestialAura"
local COOLDOWN_EQUIP_SECONDS = 0.5
local EQUIP_RATE_LIMIT_PER_WINDOW = 16
local MAX_AURA_ID_LENGTH = 64

local cooldowns = ServerUtils.CreateCooldownTracker()

-- ============================================================================
-- Condition Checks (pure functions on the profile)
-- ============================================================================

local function ownsAura(profile: Types.PlayerProfile, auraId: string): boolean
	local owned = profile.CelestialAuras
	return owned ~= nil and owned[auraId] ~= nil
end

local function countFoundLoreFragments(profile: Types.PlayerProfile): number
	local found = profile.FoundLoreFragments
	if not found then
		return 0
	end
	local count = 0
	for fragId, isFound in pairs(found) do
		if isFound == true and Config.LoreFragmentsById[fragId] ~= nil then
			count += 1
		end
	end
	return count
end

-- Returns true only for state clauses that the saved profile satisfies; event clauses return false.
local function isStateClauseMet(profile: Types.PlayerProfile, clause: AuraUnlockClause, discovered: number): boolean
	if clause.Kind == "OwnStar" then
		local unlockedStars: { [string]: number } = profile.UnlockedAuras :: any
		local count = unlockedStars[clause.StarId]
		return count ~= nil and count > 0
	elseif clause.Kind == "IndexPercent" then
		return discovered >= AuraConfig.RequiredIndexStars(clause.Percent)
	elseif clause.Kind == "AllLoreFragments" then
		return #Config.LoreFragments > 0 and countFoundLoreFragments(profile) >= #Config.LoreFragments
	elseif clause.Kind == "ForgeCount" then
		return (profile.Stats.TotalForges or 0) >= clause.Count
	elseif clause.Kind == "OwnTitle" then
		local titles: { [string]: boolean } = profile.UnlockedTitles :: any
		return titles[clause.TitleId] == true
	elseif clause.Kind == "DailyStreak" then
		return profile.DailyLogin.StreakDay >= clause.Days
	elseif clause.Kind == "BestRarityOrder" then
		return profile.Stats.BestRarityOrder >= clause.Order
	end
	return false
end

-- ============================================================================
-- Granting
-- ============================================================================

-- Grants every aura of the list the player does not own yet, in one profile mutation.
-- Returns the grants actually applied (already owned or disabled auras are skipped).
local function grantAuras(player: Player, grants: { Grant }): { Grant }
	local applied: { Grant } = {}
	-- A leaving player's profile is being saved: a late grant could miss that save.
	if #grants == 0 or player.Parent ~= Players then
		return applied
	end

	local ok = DataStoreManager.MutateProfile(
		player,
		UNLOCK_REASON,
		function(profile: Types.PlayerProfile): (boolean, Types.ErrorCode?, string?)
			table.clear(applied)
			local owned = profile.CelestialAuras
			if owned == nil then
				owned = {}
				profile.CelestialAuras = owned
			end
			local now = os.time()
			for _, grant in grants do
				local aura = AuraConfig.AurasById[grant.auraId]
				if aura ~= nil and aura.Enabled and owned[grant.auraId] == nil then
					owned[grant.auraId] = now
					table.insert(applied, grant)
				end
			end
			-- Nothing new: report failure so MutateProfile does not mark the profile dirty.
			return #applied > 0, nil, nil
		end
	)

	if not ok then
		table.clear(applied)
		return applied
	end

	for _, grant in applied do
		local payload: Types.AuraUnlockedPayload = {
			auraId = grant.auraId,
			source = grant.source,
		}
		AuraUnlockedEvent:FireClient(player, payload)
		print(string.format(
			"[ASTREIA.AuraService] %s (%d) débloque %s (source %s).",
			player.Name,
			player.UserId,
			grant.auraId,
			grant.source
		))
	end
	return applied
end

local function evaluatePlayer(player: Player, _reason: string?)
	if player.Parent ~= Players then
		return
	end
	local profile = DataStoreManager.GetProfile(player)
	if not profile then
		return
	end

	local grants: { Grant } = {}
	local discovered = -1
	for _, aura in AuraConfig.Auras do
		if aura.Enabled and not ownsAura(profile, aura.Id) then
			if discovered < 0 then
				discovered = CodexRewards.CountDiscoveredStars(profile)
			end
			for _, clause in aura.UnlockAnyOf do
				if isStateClauseMet(profile, clause, discovered) then
					table.insert(grants, { auraId = aura.Id, source = clause.Source })
					break
				end
			end
		end
	end

	grantAuras(player, grants)
end

-- Grants auras whose event clause matches; `matches` decides per clause.
local function grantFromEvent(player: Player, matches: (clause: AuraUnlockClause) -> boolean)
	local profile = DataStoreManager.GetProfile(player)
	if not profile then
		return
	end

	local grants: { Grant } = {}
	for _, aura in AuraConfig.Auras do
		if aura.Enabled and not ownsAura(profile, aura.Id) then
			for _, clause in aura.UnlockAnyOf do
				if matches(clause) then
					table.insert(grants, { auraId = aura.Id, source = clause.Source })
					break
				end
			end
		end
	end

	grantAuras(player, grants)
end

-- Called by CatchValidator after a catch has been committed to the profile.
local function onCatch(player: Player, starId: string, weatherId: string)
	grantFromEvent(player, function(clause: AuraUnlockClause): boolean
		return clause.Kind == "CatchDuringWeather" and clause.StarId == starId and clause.WeatherId == weatherId
	end)
end

-- Called by CometEvent after a comet harvest has been committed to the profile.
local function onCometHarvest(player: Player)
	grantFromEvent(player, function(clause: AuraUnlockClause): boolean
		return clause.Kind == "CometHarvest"
	end)
end

-- ============================================================================
-- Passive Bonus (read by CatchValidator, the only place it applies)
-- ============================================================================

-- Multiplier of the equipped aura's PassiveBonus on catch Stardust; 1.0 when none (V1: all auras).
local function getCatchStardustMultiplier(player: Player): number
	local profile = DataStoreManager.GetProfile(player)
	local equippedId = if profile then profile.EquippedCelestialAura else nil
	local aura = if equippedId then AuraConfig.AurasById[equippedId] else nil
	if not aura or not aura.Enabled or not aura.PassiveBonus or not ownsAura(profile :: Types.PlayerProfile, aura.Id) then
		return 1.0
	end
	-- Same bounds as AuraConfig validation: a bad value can never exceed +10 %.
	return math.clamp(aura.PassiveBonus.CatchStardustMultiplier, 1.0, 1.1)
end

-- ============================================================================
-- RemoteFunction: RequestEquipCelestialAura
-- ============================================================================

-- Equips an owned aura, or unequips with "". Shared by the remote and /testauras.
local function equipAura(player: Player, auraId: string): (boolean, Types.ErrorCode?, string?, string)
	local targetId: string? = nil
	if auraId ~= "" then
		local validId = SecurityGuard.ValidateString(auraId, 1, MAX_AURA_ID_LENGTH)
		local aura = if validId then AuraConfig.AurasById[validId] else nil
		if not aura or not aura.Enabled then
			return false, "ERR_INVALID_AURA", "Cette aura n'existe pas.", ""
		end
		targetId = aura.Id
	end

	local ok, errCode, errMessage = DataStoreManager.MutateProfile(
		player,
		EQUIP_REASON,
		function(profile: Types.PlayerProfile): (boolean, Types.ErrorCode?, string?)
			if targetId ~= nil and not ownsAura(profile, targetId) then
				return false, "ERR_NOT_OWNED", "Tu n'as pas encore débloqué cette aura."
			end
			profile.EquippedCelestialAura = targetId
			return true, nil, nil
		end
	)
	return ok, errCode, errMessage, targetId or ""
end

RequestEquipCelestialAuraRemote.OnServerInvoke = function(
	player: Player,
	payload: any
): Types.ApiResponse<Types.EquipCelestialAuraResultData>
	if not SecurityGuard.CheckRateLimit(player, "RequestEquipCelestialAura", EQUIP_RATE_LIMIT_PER_WINDOW) then
		return SecurityGuard.RateLimitedError()
	end

	if not cooldowns:CheckAndConsume(player.UserId, "RequestEquipCelestialAura", COOLDOWN_EQUIP_SECONDS) then
		return ServerUtils.Err("ERR_COOLDOWN_ACTIVE", "Merci de patienter un instant avant de changer d'aura.")
	end

	local payloadTbl = SecurityGuard.ValidateTable(payload)
	if not payloadTbl or type(payloadTbl.auraId) ~= "string" then
		return ServerUtils.Err("ERR_INVALID_PAYLOAD", "Requête d'équipement d'aura invalide.")
	end

	local ok, errCode, errMessage, equipped = equipAura(player, payloadTbl.auraId)
	if not ok then
		return ServerUtils.Err(errCode or "ERR_INTERNAL", errMessage or "Impossible d'équiper cette aura.")
	end

	return ServerUtils.Ok({
		equipped = equipped,
	})
end

-- ============================================================================
-- QA helpers (only called by AdminCommands /testauras, which checks admin rights)
-- ============================================================================

-- Grants one aura with source "Admin". Returns false if unknown, disabled or already owned.
local function grantAura(player: Player, auraId: string): boolean
	local aura = AuraConfig.AurasById[auraId]
	if not aura or not aura.Enabled then
		return false
	end
	return #grantAuras(player, { { auraId = aura.Id, source = "Admin" } }) > 0
end

-- Clears the caller's Celestial Auras. The post-mutation evaluation then re-grants every aura
-- the profile still earns from state clauses; only admin grants and event unlocks stay removed.
local function resetForTest(player: Player): boolean
	local ok = DataStoreManager.MutateProfile(
		player,
		"CelestialAuraTestReset",
		function(profile: Types.PlayerProfile): (boolean, Types.ErrorCode?, string?)
			profile.CelestialAuras = {}
			profile.EquippedCelestialAura = nil
			return true, nil, nil
		end
	)
	return ok
end

-- ============================================================================
-- Player Lifecycle (retroactive unlocks for existing profiles)
-- ============================================================================

local function onPlayerAdded(player: Player)
	task.spawn(function()
		if DataStoreManager.WaitForProfile(player) then
			evaluatePlayer(player, "Load")
		end
	end)
end

Players.PlayerAdded:Connect(onPlayerAdded)
for _, player in Players:GetPlayers() do
	onPlayerAdded(player)
end

Players.PlayerRemoving:Connect(function(player: Player)
	cooldowns:ClearPlayer(player.UserId)
end)

-- ============================================================================
-- Public API
-- ============================================================================

local api: ServerTypes.AuraServiceApi = {
	EvaluatePlayer = evaluatePlayer,
	OnCatch = onCatch,
	OnCometHarvest = onCometHarvest,
	GetCatchStardustMultiplier = getCatchStardustMultiplier,
	EquipAura = function(player: Player, auraId: string): (boolean, Types.ErrorCode?, string?)
		local ok, errCode, errMessage = equipAura(player, auraId)
		return ok, errCode, errMessage
	end,
	GrantAura = grantAura,
	ResetForTest = resetForTest,
}

Services.Register("AuraService", api)
