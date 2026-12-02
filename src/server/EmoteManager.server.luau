--!strict
--[[
	ASTREIA - Server-Authoritative Cozy Emotes Manager (V6 Phase 2 - Domain N)
	Validates and synchronizes cozy player emotes across all clients:
	  - "SitSky"       (S'asseoir & contempler le ciel)
	  - "RaiseLantern" (Lever la lanterne)
	  - "Celebrate"    (Célébrer — one-shot, auto-reset after 2.6 s)
	  - "Meditate"     (Méditer / Flotter — unlocked at 5+ Codex stars or VIP)
	Replicates Player.ActiveEmote (string?) and broadcasts PlayerEmoteChanged.
	ServerScriptService.Server.EmoteManager
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Types = require(Shared:WaitForChild("Types"))
local Remotes = require(Shared:WaitForChild("Remotes"))

local ServerFolder = assert(script.Parent, "[ASTREIA.EmoteManager] script.Parent est introuvable.")
local Services = require(ServerFolder:WaitForChild("Services"))
local CodexRewards = require(ServerFolder:WaitForChild("CodexRewards"))
local SecurityGuard = require(ServerFolder:WaitForChild("SecurityGuard"))
local ServerUtils = require(ServerFolder:WaitForChild("ServerUtils"))
local ServerTypes = require(ServerFolder:WaitForChild("ServerTypes"))

-- ============================================================================
-- Dependencies & Remotes (Domain N)
-- ============================================================================

local DataStoreManager: ServerTypes.DataStoreManagerApi = Services.WaitFor("DataStoreManager")

local RequestSetEmoteEvent = Remotes.GetEvent("RequestSetEmote")
local PlayerEmoteChangedEvent = Remotes.GetEvent("PlayerEmoteChanged")

-- ============================================================================
-- Constants & State
-- ============================================================================

local RATE_LIMIT_SET_EMOTE = 12
local COOLDOWN_SET_EMOTE_SECONDS = 0.45
local CELEBRATE_DURATION_SECONDS = 2.6
local MEDITATE_REQUIRED_STARS = 5

local validEmotesTable: { [string]: Types.EmoteId } = {
	SitSky = "SitSky",
	RaiseLantern = "RaiseLantern",
	Celebrate = "Celebrate",
	Meditate = "Meditate",
}
local VALID_EMOTES: { [string]: Types.EmoteId } = table.freeze(validEmotesTable)

local cooldowns = ServerUtils.CreateCooldownTracker()
local activeEmoteByUser: { [number]: Types.EmoteId? } = {}
local emoteGenByUser: { [number]: number } = {}
local charRemovingConnsByUser: { [number]: RBXScriptConnection } = {}

-- ============================================================================
-- Helpers
-- ============================================================================

local function isPlayerAlive(player: Player): boolean
	local character = player.Character
	if not character then
		return false
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if not humanoid or humanoid.Health <= 0 then
		return false
	end
	return true
end

local function isMeditateUnlocked(player: Player): boolean
	local profile = DataStoreManager.GetProfile(player)
	if profile and CodexRewards.CountDiscoveredStars(profile) >= MEDITATE_REQUIRED_STARS then
		return true
	end

	local monetization = Services.GetOptional("MonetizationManager") :: ServerTypes.MonetizationManagerApi?
	if monetization then
		return monetization.GetPlayerState(player).IsVIP == true
	end

	return false
end

local function broadcastEmoteChanged(userId: number, emoteId: Types.EmoteId?)
	local payload: Types.PlayerEmoteChangedPayload = {
		userId = userId,
		emoteId = emoteId,
	}
	PlayerEmoteChangedEvent:FireAllClients(payload)
end

local function clearPlayerEmote(player: Player, broadcast: boolean)
	local userId = player.UserId
	local hadEmote = activeEmoteByUser[userId] ~= nil

	emoteGenByUser[userId] = (emoteGenByUser[userId] or 0) + 1
	activeEmoteByUser[userId] = nil

	if player.Parent == Players then
		player:SetAttribute("ActiveEmote", nil)
	end

	if broadcast and hadEmote then
		broadcastEmoteChanged(userId, nil)
	end
end

local function setPlayerEmote(player: Player, emoteId: Types.EmoteId)
	local userId = player.UserId
	local nextGen = (emoteGenByUser[userId] or 0) + 1
	emoteGenByUser[userId] = nextGen
	activeEmoteByUser[userId] = emoteId

	player:SetAttribute("ActiveEmote", emoteId)
	broadcastEmoteChanged(userId, emoteId)

	if emoteId == "Celebrate" then
		task.delay(CELEBRATE_DURATION_SECONDS, function()
			if player.Parent ~= Players then
				return
			end
			if emoteGenByUser[userId] ~= nextGen then
				return
			end
			if activeEmoteByUser[userId] ~= "Celebrate" then
				return
			end
			clearPlayerEmote(player, true)
		end)
	end
end

-- ============================================================================
-- RemoteEvent: RequestSetEmote (Domain N1)
-- ============================================================================

RequestSetEmoteEvent.OnServerEvent:Connect(function(player: Player, rawPayload: any)
	if not SecurityGuard.CheckRateLimit(player, "RequestSetEmote", RATE_LIMIT_SET_EMOTE) then
		return
	end

	local payload = SecurityGuard.ValidateTable(rawPayload)
	if not payload then
		SecurityGuard.RecordSuspiciousActivity(player, "InvalidEmotePayload")
		return
	end

	local rawEmoteId = payload.emoteId
	if rawEmoteId == nil then
		-- Stopping an active emote is allowed immediately (still guarded by CheckRateLimit)
		-- so moving right after triggering an emote never leaves other clients desynced.
		if activeEmoteByUser[player.UserId] ~= nil then
			clearPlayerEmote(player, true)
		else
			player:SetAttribute("ActiveEmote", nil)
		end
		return
	end

	local emoteStr = SecurityGuard.ValidateString(rawEmoteId, 1, 32)
	if not emoteStr then
		SecurityGuard.RecordSuspiciousActivity(player, "InvalidEmoteIdType")
		return
	end

	local validEmoteId = VALID_EMOTES[emoteStr]
	if not validEmoteId then
		SecurityGuard.RecordSuspiciousActivity(player, "UnknownEmoteId")
		return
	end

	if not cooldowns:CheckAndConsume(player.UserId, "RequestSetEmote", COOLDOWN_SET_EMOTE_SECONDS) then
		return
	end

	if not isPlayerAlive(player) then
		return
	end

	if validEmoteId == "Meditate" and not isMeditateUnlocked(player) then
		return
	end

	setPlayerEmote(player, validEmoteId)
end)

-- ============================================================================
-- Player Lifecycle & Cleanup
-- ============================================================================

local function bindPlayer(player: Player)
	local userId = player.UserId
	local existingConn = charRemovingConnsByUser[userId]
	if existingConn then
		existingConn:Disconnect()
	end

	player:SetAttribute("ActiveEmote", nil)
	charRemovingConnsByUser[userId] = player.CharacterRemoving:Connect(function()
		clearPlayerEmote(player, true)
	end)
end

Players.PlayerAdded:Connect(bindPlayer)
for _, existingPlayer in ipairs(Players:GetPlayers()) do
	bindPlayer(existingPlayer)
end

Players.PlayerRemoving:Connect(function(player: Player)
	local userId = player.UserId
	local conn = charRemovingConnsByUser[userId]
	if conn then
		conn:Disconnect()
		charRemovingConnsByUser[userId] = nil
	end

	local hadEmote = activeEmoteByUser[userId] ~= nil
	activeEmoteByUser[userId] = nil
	emoteGenByUser[userId] = nil
	cooldowns:ClearPlayer(userId)

	if hadEmote then
		broadcastEmoteChanged(userId, nil)
	end
end)
