--!strict
--[[
	ASTREIA - ClientState
	Single client-side store, hydrated from the server and kept in sync with
	ProfileUpdated / WeatherChanged. Every UI script reads from here instead of
	invoking remotes itself, so the server only sees one GetPlayerProfile and one
	GetWorldState per client (NetworkContract §6.1).

	The server stays authoritative: this module only mirrors what it receives.

	Usage:
		local ClientState = require(script.Parent.Modules.ClientState)
		ClientState.Start()
		ClientState.ProfileChanged:Connect(function(profile, reason) ... end)
		local weather = ClientState.GetWeather()
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Players = game:GetService("Players")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config")) :: any
local Types = require(Shared:WaitForChild("Types"))
local Remotes = require(Shared:WaitForChild("Remotes"))

local Signal = require(script.Parent.Signal)

type PlayerProfile = Types.PlayerProfile
type WeatherState = Types.WeatherState
type WorldStateData = Types.WorldStateData
type ActiveStarData = Types.ActiveStarData
type ActiveBoostEntry = Types.ActiveBoostEntry
type ActiveBoostsUpdatedPayload = Types.ActiveBoostsUpdatedPayload

export type ActiveBoostsState = {
	ActiveBoosts: { ActiveBoostEntry },
	CombinedLuckMultiplier: number,
	CombinedMutationBonus: number,
	CombinedSpeedMultiplier: number,
}

-- GetPlayerProfile / GetWorldState have a 1.0 s server cooldown: stay above it.
local RETRY_DELAY_SECONDS = 1.5
local MAX_ATTEMPTS = 12

local ClientState = {}

ClientState.ProfileChanged = Signal.new() :: Signal.Signal<PlayerProfile, string>
ClientState.WeatherChanged = Signal.new() :: Signal.Signal<WeatherState, boolean>
-- V6.5 Phase 4: next scheduled weather forecast (NextWeatherId, NextWeatherStartTime).
ClientState.WeatherForecastChanged = Signal.new() :: Signal.Signal<Types.WeatherId?, number?>
-- Fired once the initial world snapshot lands (for Phase 2 star markers).
ClientState.WorldHydrated = Signal.new() :: Signal.Signal<WorldStateData>
-- V2: Robux / friends state (GetMonetizationState + MonetizationUpdated).
ClientState.MonetizationChanged = Signal.new() :: Signal.Signal<any>
-- V2: daily quests (profile.DailyQuests + DailyQuestUpdated). Second arg = newly completed ids.
ClientState.DailyQuestsChanged = Signal.new() :: Signal.Signal<any, { string }>
-- V3/V5: active temporary boosts (profile.ActiveBoosts + ActiveBoostsUpdated).
ClientState.BoostsChanged = Signal.new() :: Signal.Signal<ActiveBoostsState>
-- Fired when hydration definitively fails (HUD shows a soft error state).
ClientState.HydrationFailed = Signal.new() :: Signal.Signal<string, string>

local profile: PlayerProfile? = nil
local weather: WeatherState? = nil
local nextWeatherId: Types.WeatherId? = nil
local nextWeatherStartTime: number? = nil
local worldSnapshot: WorldStateData? = nil
local started = false
local monetization: any = nil
local hasBoostsEvent = false
local activeBoostsState: ActiveBoostsState = {
	ActiveBoosts = {},
	CombinedLuckMultiplier = 1,
	CombinedMutationBonus = 0,
	CombinedSpeedMultiplier = 1,
}

local function invokeWithRetry<T>(remoteName: Remotes.FunctionName): (Types.ApiResponse<T>?, string?)
	local remote = Remotes.GetFunction(remoteName)
	local lastCode: string? = nil

	for attempt = 1, MAX_ATTEMPTS do
		local okCall, result = pcall(function()
			return remote:InvokeServer()
		end)

		if okCall and type(result) == "table" then
			local response = result :: Types.ApiResponse<T>
			if response.ok then
				return response, nil
			end
			lastCode = response.errorCode
			-- Only these two are worth retrying; anything else is final.
			if response.errorCode ~= "ERR_PROFILE_NOT_LOADED" and response.errorCode ~= "ERR_COOLDOWN_ACTIVE" then
				return response, response.errorCode
			end
		else
			lastCode = "ERR_INTERNAL"
			warn(string.format("[ASTREIA.ClientState] %s attempt %d failed: %s", remoteName, attempt, tostring(result)))
		end

		task.wait(RETRY_DELAY_SECONDS)
	end

	return nil, lastCode or "ERR_INTERNAL"
end

local function buildBoostsState(
	entries: { ActiveBoostEntry }?,
	combinedLuck: number?,
	combinedMutation: number?,
	combinedSpeed: number?
): ActiveBoostsState
	local now = workspace:GetServerTimeNow()
	local valid: { ActiveBoostEntry } = {}
	local calcLuck = 1
	local calcMutation = 0
	local calcSpeed = 1

	if type(entries) == "table" then
		for _, entry in entries do
			if type(entry) == "table" and type(entry.ExpiresAt) == "number" and entry.ExpiresAt > now then
				table.insert(valid, entry)
				local luck = if type(entry.LuckMultiplier) == "number" and entry.LuckMultiplier > 0 then entry.LuckMultiplier else 1
				local mutation = if type(entry.MutationBonus) == "number" then entry.MutationBonus else 0
				local speed = if type(entry.SpeedMultiplier) == "number" and entry.SpeedMultiplier > 0 then entry.SpeedMultiplier else 1
				calcLuck *= luck
				calcMutation += mutation
				calcSpeed *= speed
			end
		end
	end

	return {
		ActiveBoosts = valid,
		CombinedLuckMultiplier = if type(combinedLuck) == "number" and combinedLuck > 0 then combinedLuck else calcLuck,
		CombinedMutationBonus = if type(combinedMutation) == "number" then combinedMutation else calcMutation,
		CombinedSpeedMultiplier = if type(combinedSpeed) == "number" and combinedSpeed > 0 then combinedSpeed else calcSpeed,
	}
end

local function setActiveBoosts(newState: ActiveBoostsState)
	activeBoostsState = newState
	if profile then
		(profile :: any).ActiveBoosts = newState.ActiveBoosts
	end
	ClientState.BoostsChanged:Fire(newState)
end

local function setProfile(newProfile: PlayerProfile, reason: string)
	profile = newProfile
	if reason ~= "Initial" or not hasBoostsEvent then
		local list = (newProfile :: any).ActiveBoosts
		if type(list) == "table" then
			activeBoostsState = buildBoostsState(list, nil, nil, nil)
			ClientState.BoostsChanged:Fire(activeBoostsState)
		end
	end
	ClientState.ProfileChanged:Fire(newProfile, reason)
end

local function parseWeatherId(raw: any): Types.WeatherId?
	if type(raw) == "string" and Config.WeathersById[raw] ~= nil then
		return (raw :: any) :: Types.WeatherId
	end
	return nil
end

local function setWeatherForecast(rawId: any, rawStart: any)
	local parsedId = parseWeatherId(rawId)
	local parsedStart: number? = if type(rawStart) == "number" and rawStart > 0 then rawStart else nil
	if parsedId ~= nextWeatherId or parsedStart ~= nextWeatherStartTime then
		nextWeatherId = parsedId
		nextWeatherStartTime = parsedStart
		ClientState.WeatherForecastChanged:Fire(nextWeatherId, nextWeatherStartTime)
	end
end

local function setWeather(newWeather: WeatherState, isInitial: boolean)
	local previous = weather
	weather = newWeather

	local stateAny: any = newWeather
	local rawNextId = stateAny.NextWeatherId
	local rawNextStart = stateAny.NextWeatherStartTime
	if rawNextId == nil then
		rawNextId = Workspace:GetAttribute("NextWeather")
	end
	if rawNextStart == nil then
		rawNextStart = Workspace:GetAttribute("NextWeatherStartTime")
	end
	if rawNextStart == nil and rawNextId ~= nil then
		rawNextStart = newWeather.EndsAt
	end

	local parsedNextId = parseWeatherId(rawNextId)
	local parsedNextStart: number? = if type(rawNextStart) == "number" and rawNextStart > 0 then rawNextStart else nil
	local forecastChanged = parsedNextId ~= nextWeatherId or parsedNextStart ~= nextWeatherStartTime
	if forecastChanged then
		nextWeatherId = parsedNextId
		nextWeatherStartTime = parsedNextStart
	end

	-- isInitial = true means "do not play transition stingers / banners".
	local changed = previous == nil or previous.WeatherId ~= newWeather.WeatherId or previous.StartedAt ~= newWeather.StartedAt
	if changed then
		ClientState.WeatherChanged:Fire(newWeather, isInitial)
	end
	if forecastChanged then
		ClientState.WeatherForecastChanged:Fire(nextWeatherId, nextWeatherStartTime)
	end
end

function ClientState.Start()
	if started then
		return
	end
	started = true

	-- 1. Listeners first, so nothing emitted during hydration is lost.
	Remotes.GetEvent("ProfileUpdated").OnClientEvent:Connect(function(payload: Types.ProfileUpdatedPayload)
		if type(payload) == "table" and type(payload.profile) == "table" then
			setProfile(payload.profile, payload.reason or "Update")
		end
	end)

	Remotes.GetEvent("WeatherChanged").OnClientEvent:Connect(function(state: WeatherState)
		if type(state) == "table" and state.WeatherId then
			setWeather(state, false)
		end
	end)

	-- V6.5 Phase 4: mirror Workspace forecast attributes in case a purchased weather updates the queue mid-cycle.
	local function syncForecastFromWorkspace(allowClear: boolean)
		local attrId = Workspace:GetAttribute("NextWeather")
		local attrStart = Workspace:GetAttribute("NextWeatherStartTime")
		if allowClear or attrId ~= nil or attrStart ~= nil then
			setWeatherForecast(attrId, attrStart)
		end
	end
	syncForecastFromWorkspace(false)
	Workspace:GetAttributeChangedSignal("NextWeather"):Connect(function()
		syncForecastFromWorkspace(true)
	end)
	Workspace:GetAttributeChangedSignal("NextWeatherStartTime"):Connect(function()
		syncForecastFromWorkspace(true)
	end)

	Remotes.GetEvent("DailyQuestUpdated").OnClientEvent:Connect(function(payload: any)
		if type(payload) ~= "table" or type(payload.dailyQuests) ~= "table" then
			return
		end
		if profile then
			(profile :: any).DailyQuests = payload.dailyQuests
		end
		ClientState.DailyQuestsChanged:Fire(payload.dailyQuests, payload.newlyCompletedQuestIds or {})
	end)

	Remotes.GetEvent("MonetizationUpdated").OnClientEvent:Connect(function(state: any)
		if type(state) == "table" then
			monetization = state
			ClientState.MonetizationChanged:Fire(state)
		end
	end)

	Remotes.GetEvent("ActiveBoostsUpdated").OnClientEvent:Connect(function(payload: ActiveBoostsUpdatedPayload)
		if type(payload) ~= "table" then
			return
		end
		hasBoostsEvent = true
		local nextState = buildBoostsState(
			payload.activeBoosts,
			payload.combinedLuckMultiplier,
			payload.combinedMutationBonus,
			payload.combinedSpeedMultiplier
		)
		setActiveBoosts(nextState)
	end)

	-- 2. Hydrate profile and world in parallel.
	task.spawn(function()
		local response, errorCode = invokeWithRetry("GetPlayerProfile")
		if response and response.ok and response.data then
			-- Do not overwrite a fresher ProfileUpdated that may have arrived meanwhile.
			if profile == nil then
				setProfile(response.data :: any, "Initial")
			end
		else
			ClientState.HydrationFailed:Fire("Profile", errorCode or "ERR_INTERNAL")
		end
	end)

	task.spawn(function()
		local response = invokeWithRetry("GetMonetizationState")
		if response and response.ok and response.data and monetization == nil then
			monetization = response.data
			ClientState.MonetizationChanged:Fire(monetization)
		end
	end)

	task.spawn(function()
		local response, errorCode = invokeWithRetry("GetWorldState")
		if response and response.ok and response.data then
			local data = (response.data :: any) :: WorldStateData
			worldSnapshot = data
			if weather == nil and data.Weather then
				setWeather(data.Weather, true)
			end
			ClientState.WorldHydrated:Fire(data)
		else
			ClientState.HydrationFailed:Fire("World", errorCode or "ERR_INTERNAL")
		end
	end)
end

function ClientState.GetProfile(): PlayerProfile?
	return profile
end

function ClientState.GetMonetization(): any
	return monetization
end

function ClientState.GetActiveBoosts(): ActiveBoostsState
	return activeBoostsState
end

-- Effective bag capacity (Gamepasses can raise it above Config's 200).
function ClientState.GetMaxInventory(): number
	local attr = Players.LocalPlayer:GetAttribute("MaxInventoryStars")
	if type(attr) == "number" and attr > 0 then
		return attr
	end
	if monetization and type(monetization.EffectiveMaxInventory) == "number" then
		return monetization.EffectiveMaxInventory
	end
	local Config = require(Shared:WaitForChild("Config")) :: any
	return Config.Gameplay.MaxInventoryStars
end

function ClientState.GetWeather(): WeatherState?
	return weather
end

function ClientState.GetNextWeather(): (Types.WeatherId?, number?)
	if nextWeatherId ~= nil and nextWeatherStartTime ~= nil then
		return nextWeatherId, nextWeatherStartTime
	end
	local attrId = parseWeatherId(Workspace:GetAttribute("NextWeather"))
	local attrStart = Workspace:GetAttribute("NextWeatherStartTime")
	local startNum: number? = if type(attrStart) == "number" and attrStart > 0 then attrStart else nil
	if attrId ~= nil and startNum ~= nil then
		return attrId, startNum
	end
	return nextWeatherId, nextWeatherStartTime
end

function ClientState.GetWorldSnapshot(): WorldStateData?
	return worldSnapshot
end

-- Server-synced clock, matching ExpiresAt / EndsAt timestamps.
function ClientState.Now(): number
	return workspace:GetServerTimeNow()
end

function ClientState.GetLocalPlayer(): Player
	return Players.LocalPlayer
end

-- Yields until a profile is available (or timeout). Handy for Phase 2/3 scripts.
function ClientState.WaitForProfile(timeoutSeconds: number?): PlayerProfile?
	if profile then
		return profile
	end
	local deadline = os.clock() + (timeoutSeconds or 30)
	while profile == nil and os.clock() < deadline do
		task.wait(0.1)
	end
	return profile
end

return ClientState
