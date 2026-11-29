--!strict
--[[
	ASTREIA - Centralized Security & Anti-Cheat Guard (V2 Phase 6)
	Provides global per-player burst rate limiting across all RemoteEvents &
	RemoteFunctions, strict input sanitization helpers (finite numbers, string
	length caps, array size caps), and server-authoritative distance checks.
	ServerScriptService.Server.SecurityGuard
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Types = require(Shared:WaitForChild("Types"))

local ServerFolder = assert(script.Parent, "[ASTREIA.SecurityGuard] script.Parent est introuvable.")
local ServerUtils = require(ServerFolder:WaitForChild("ServerUtils"))

-- ============================================================================
-- Constants & State
-- ============================================================================

local WINDOW_SECONDS = 5.0
local DEFAULT_MAX_CALLS_PER_WINDOW = 22
local GLOBAL_MAX_CALLS_PER_WINDOW = 45
local STRIKE_WARN_THRESHOLD = 5

type BucketState = {
	WindowStart: number,
	Count: number,
}

type PlayerSecurityState = {
	GlobalBucket: BucketState,
	RemoteBuckets: { [string]: BucketState },
	Strikes: number,
	LastWarnAt: number,
}

local playerStates: { [number]: PlayerSecurityState } = {}

-- ============================================================================
-- Internal Helpers
-- ============================================================================

local function getOrCreateState(userId: number): PlayerSecurityState
	local state = playerStates[userId]
	if not state then
		local now = os.clock()
		state = {
			GlobalBucket = { WindowStart = now, Count = 0 },
			RemoteBuckets = {},
			Strikes = 0,
			LastWarnAt = 0,
		}
		playerStates[userId] = state
	end
	return state
end

local function consumeBucket(bucket: BucketState, now: number, limit: number): boolean
	if (now - bucket.WindowStart) >= WINDOW_SECONDS then
		bucket.WindowStart = now
		bucket.Count = 1
		return true
	end

	bucket.Count += 1
	return bucket.Count <= limit
end

-- ============================================================================
-- Public API
-- ============================================================================

local SecurityGuard = {}

function SecurityGuard.RecordSuspiciousActivity(player: Player, reason: string)
	local state = getOrCreateState(player.UserId)
	state.Strikes += 1

	local now = os.clock()
	if state.Strikes >= STRIKE_WARN_THRESHOLD and (now - state.LastWarnAt) >= 10 then
		state.LastWarnAt = now
		warn(string.format(
			"[ASTREIA.SecurityGuard] Activité suspecte de %s (%d) — %d alertes (%s).",
			player.Name,
			player.UserId,
			state.Strikes,
			reason
		))
	end
end

function SecurityGuard.CheckRateLimit(
	player: Player,
	remoteName: string,
	maxPerWindow: number?
): boolean
	local now = os.clock()
	local state = getOrCreateState(player.UserId)

	if not consumeBucket(state.GlobalBucket, now, GLOBAL_MAX_CALLS_PER_WINDOW) then
		SecurityGuard.RecordSuspiciousActivity(player, "GlobalFlood:" .. remoteName)
		return false
	end

	local remoteBucket = state.RemoteBuckets[remoteName]
	if not remoteBucket then
		remoteBucket = { WindowStart = now, Count = 0 }
		state.RemoteBuckets[remoteName] = remoteBucket
	end

	local limit = maxPerWindow or DEFAULT_MAX_CALLS_PER_WINDOW
	if not consumeBucket(remoteBucket, now, limit) then
		SecurityGuard.RecordSuspiciousActivity(player, "RemoteFlood:" .. remoteName)
		return false
	end

	return true
end

function SecurityGuard.RateLimitedError<T>(): Types.ApiResponse<T>
	return ServerUtils.Err("ERR_RATE_LIMITED", "Trop de requêtes envoyées. Patiente quelques instants.")
end

function SecurityGuard.ValidateTable(value: any): { [any]: any }?
	if type(value) ~= "table" then
		return nil
	end
	return value :: { [any]: any }
end

function SecurityGuard.ValidateString(value: any, minLen: number?, maxLen: number?): string?
	if type(value) ~= "string" then
		return nil
	end
	local str = value :: string
	local len = #str
	if len < (minLen or 1) or len > (maxLen or 128) then
		return nil
	end
	return str
end

function SecurityGuard.ValidateFiniteInRange(value: any, minVal: number, maxVal: number): number?
	if not ServerUtils.IsFiniteNumber(value) then
		return nil
	end
	local num = value :: number
	if num < minVal or num > maxVal then
		return nil
	end
	return num
end

function SecurityGuard.ValidateIntInRange(value: any, minVal: number, maxVal: number): number?
	local num = SecurityGuard.ValidateFiniteInRange(value, minVal, maxVal)
	if num == nil or math.floor(num) ~= num then
		return nil
	end
	return num
end

function SecurityGuard.ValidateStringArray(
	value: any,
	maxItems: number,
	maxItemLen: number?
): { string }?
	if type(value) ~= "table" then
		return nil
	end
	local tbl = value :: { [any]: any }
	local out: { string } = {}
	local count = 0
	local itemMax = maxItemLen or 128

	for k, v in pairs(tbl) do
		if type(k) ~= "number" or math.floor(k) ~= k or k < 1 then
			return nil
		end
		count += 1
		if count > maxItems then
			return nil
		end
		local str = SecurityGuard.ValidateString(v, 1, itemMax)
		if not str then
			return nil
		end
		table.insert(out, str)
	end

	return out
end

function SecurityGuard.GetAlivePlayerPosition(player: Player): Vector3?
	local character = player.Character
	if not character then
		return nil
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if not humanoid or humanoid.Health <= 0 then
		return nil
	end
	local hrp = character:FindFirstChild("HumanoidRootPart")
	if not hrp or not hrp:IsA("BasePart") then
		return nil
	end
	return hrp.Position
end

function SecurityGuard.IsPlayerWithinRange(player: Player, targetPosition: Vector3, maxDistance: number): boolean
	local pos = SecurityGuard.GetAlivePlayerPosition(player)
	if not pos then
		return false
	end
	return (pos - targetPosition).Magnitude <= maxDistance
end

Players.PlayerRemoving:Connect(function(player: Player)
	playerStates[player.UserId] = nil
end)

return table.freeze(SecurityGuard)
