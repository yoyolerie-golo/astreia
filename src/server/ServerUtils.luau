--!strict
--[[
	ASTREIA - Server Utilities
	Standardized ApiResponse builders, per-player rate limiter, deep cloning,
	and default weather fallback (until Phase 3 WeatherSystem registers itself).
	ServerScriptService.Server.ServerUtils
]]

local HttpService = game:GetService("HttpService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Types = require(Shared:WaitForChild("Types"))

export type ApiResponse<T> = Types.ApiResponse<T>
export type ErrorCode = Types.ErrorCode
export type WeatherState = Types.WeatherState

local ServerUtils = {}

function ServerUtils.Ok<T>(data: T): ApiResponse<T>
	return {
		ok = true,
		data = data,
		errorCode = nil,
		message = nil,
	}
end

function ServerUtils.Err<T>(errorCode: ErrorCode, message: string): ApiResponse<T>
	return {
		ok = false,
		data = nil,
		errorCode = errorCode,
		message = message,
	}
end

function ServerUtils.DeepClone<T>(value: T): T
	if type(value) ~= "table" then
		return value
	end

	local copy: { [any]: any } = {}
	for k, v in pairs(value :: any) do
		copy[k] = ServerUtils.DeepClone(v)
	end
	return (copy :: any) :: T
end

function ServerUtils.GenerateId(): string
	return HttpService:GenerateGUID(false)
end

function ServerUtils.IsFiniteNumber(value: any): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

-- Per-player action cooldown tracker
export type CooldownTracker = {
	CheckAndConsume: (self: CooldownTracker, userId: number, actionKey: string, cooldownSeconds: number) -> boolean,
	GetRemaining: (self: CooldownTracker, userId: number, actionKey: string, cooldownSeconds: number) -> number,
	ClearPlayer: (self: CooldownTracker, userId: number) -> (),
}

function ServerUtils.CreateCooldownTracker(): CooldownTracker
	local timestamps: { [number]: { [string]: number } } = {}

	local tracker = {} :: any

	function tracker:GetRemaining(userId: number, actionKey: string, cooldownSeconds: number): number
		local playerMap = timestamps[userId]
		if not playerMap then
			return 0
		end
		local lastTime = playerMap[actionKey]
		if not lastTime then
			return 0
		end
		local elapsed = os.clock() - lastTime
		local remaining = cooldownSeconds - elapsed
		return if remaining > 0 then remaining else 0
	end

	function tracker:CheckAndConsume(userId: number, actionKey: string, cooldownSeconds: number): boolean
		local now = os.clock()
		local playerMap = timestamps[userId]
		if not playerMap then
			playerMap = {}
			timestamps[userId] = playerMap
		end

		local lastTime = playerMap[actionKey]
		if lastTime and (now - lastTime) < cooldownSeconds then
			return false
		end

		playerMap[actionKey] = now
		return true
	end

	function tracker:ClearPlayer(userId: number)
		timestamps[userId] = nil
	end

	return tracker :: CooldownTracker
end

-- Default calm weather fallback used before Phase 3 WeatherSystem is active
function ServerUtils.GetDefaultWeatherState(): WeatherState
	local calm = Config.WeathersById.TwilightCalm
	local now = workspace:GetServerTimeNow()
	return {
		WeatherId = calm.Id,
		StartedAt = now,
		EndsAt = now + calm.DurationSeconds,
		LuckMultiplier = calm.LuckMultiplier,
		SpawnRateMultiplier = calm.SpawnRateMultiplier,
		MutationMultiplier = calm.MutationMultiplier,
	}
end

return table.freeze(ServerUtils)
