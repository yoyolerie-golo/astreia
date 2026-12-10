--!strict
--[[
	ASTREIA - Authoritative Global Weather & Celestial Events Service
	Manages the automatic global weather cycle (TwilightCalm, MeteorShower,
	AuroraBorealis, BloodMoon), replicates weather state via Workspace
	attributes and the WeatherChanged RemoteEvent, and exposes multipliers
	and admin/system control to other server services via Services.Register.
	ServerScriptService.Server.WeatherSystem
]]

local Lighting = game:GetService("Lighting")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Types = require(Shared:WaitForChild("Types"))
local Remotes = require(Shared:WaitForChild("Remotes"))

local Services = require(script.Parent:WaitForChild("Services"))
local ServerUtils = require(script.Parent:WaitForChild("ServerUtils"))
local ServerTypes = require(script.Parent:WaitForChild("ServerTypes"))

-- ============================================================================
-- Constants & State
-- ============================================================================

local CALM_WEATHER_ID: Types.WeatherId = "TwilightCalm"
local MAX_CONSECUTIVE_CALM_CYCLES = 2

local WeatherChangedRemote = Remotes.GetEvent("WeatherChanged")

local defaultWeatherConfig: Types.WeatherConfig = Config.WeathersById[CALM_WEATHER_ID]
if not defaultWeatherConfig then
	error(
		string.format(
			"[ASTREIA.WeatherSystem] Météo initiale '%s' introuvable dans Config.WeathersById.",
			CALM_WEATHER_ID
		)
	)
end

local rng = Random.new()
local cycleGeneration = 0
local consecutiveCalmCycles = 0
local activeCycleThread: thread? = nil
local preRolledNextWeatherId: Types.WeatherId = defaultWeatherConfig.Id
local forcedNextWeatherId: Types.WeatherId? = nil

type QueuedWeatherEntry = {
	WeatherId: Types.WeatherId,
	SponsorName: string?,
}

local weatherQueue: { QueuedWeatherEntry } = {}

-- ============================================================================
-- Helpers
-- ============================================================================

local function resolveUpcomingWeatherId(): Types.WeatherId
	local forcedId = forcedNextWeatherId
	if forcedId ~= nil and Config.WeathersById[forcedId] ~= nil then
		return forcedId
	end

	local queuedFirst = weatherQueue[1]
	if queuedFirst ~= nil and Config.WeathersById[queuedFirst.WeatherId] ~= nil then
		return queuedFirst.WeatherId
	end

	if Config.WeathersById[preRolledNextWeatherId] ~= nil then
		return preRolledNextWeatherId
	end

	return defaultWeatherConfig.Id
end

local function syncQueueAttribute()
	workspace:SetAttribute("WeatherQueueLength", #weatherQueue)
end

local function enforceQueueLimit()
	local maxQueued = math.max(0, Config.Social.MaxQueuedWeatherEvents)
	while #weatherQueue > maxQueued do
		table.remove(weatherQueue)
	end
	syncQueueAttribute()
end

local function cloneWeatherState(state: Types.WeatherState): Types.WeatherState
	return {
		WeatherId = state.WeatherId,
		StartedAt = state.StartedAt,
		EndsAt = state.EndsAt,
		LuckMultiplier = state.LuckMultiplier,
		SpawnRateMultiplier = state.SpawnRateMultiplier,
		MutationMultiplier = state.MutationMultiplier,
		NextWeatherId = state.NextWeatherId,
		NextWeatherStartTime = state.NextWeatherStartTime,
	}
end

local function buildWeatherState(
	weatherCfg: Types.WeatherConfig,
	durationSeconds: number,
	startedAt: number
): Types.WeatherState
	local endsAt = startedAt + durationSeconds
	return {
		WeatherId = weatherCfg.Id,
		StartedAt = startedAt,
		EndsAt = endsAt,
		LuckMultiplier = weatherCfg.LuckMultiplier,
		SpawnRateMultiplier = weatherCfg.SpawnRateMultiplier,
		MutationMultiplier = weatherCfg.MutationMultiplier,
		NextWeatherId = resolveUpcomingWeatherId(),
		NextWeatherStartTime = endsAt,
	}
end

local function syncWorkspaceAttributes(state: Types.WeatherState)
	workspace:SetAttribute("CurrentWeather", state.WeatherId)
	workspace:SetAttribute("WeatherStartedAt", state.StartedAt)
	workspace:SetAttribute("WeatherEndsAt", state.EndsAt)
	workspace:SetAttribute("WeatherLuckMultiplier", state.LuckMultiplier)
	workspace:SetAttribute("WeatherSpawnRateMultiplier", state.SpawnRateMultiplier)
	workspace:SetAttribute("WeatherMutationMultiplier", state.MutationMultiplier)
end

local function isSpecialWeather(weatherId: Types.WeatherId): boolean
	return weatherId ~= CALM_WEATHER_ID
end

local function pickWeightedWeather(candidates: { Types.WeatherConfig }): Types.WeatherConfig
	local totalWeight = 0
	for _, weatherCfg in ipairs(candidates) do
		if weatherCfg.Weight > 0 then
			totalWeight += weatherCfg.Weight
		end
	end

	if totalWeight <= 0 then
		return candidates[1] or defaultWeatherConfig
	end

	local roll = rng:NextNumber(0, totalWeight)
	local cumulative = 0
	for _, weatherCfg in ipairs(candidates) do
		if weatherCfg.Weight > 0 then
			cumulative += weatherCfg.Weight
			if roll <= cumulative then
				return weatherCfg
			end
		end
	end

	return candidates[#candidates]
end

local function pickNextWeather(previousWeatherId: Types.WeatherId): Types.WeatherConfig
	local candidates: { Types.WeatherConfig } = {}
	local avoidRepeatSpecial = isSpecialWeather(previousWeatherId)
	local forceSpecial = (previousWeatherId == CALM_WEATHER_ID)
		and (consecutiveCalmCycles >= MAX_CONSECUTIVE_CALM_CYCLES)

	for _, weatherCfg in ipairs(Config.Weathers) do
		if weatherCfg.Weight > 0 then
			local excluded = false
			if avoidRepeatSpecial and weatherCfg.Id == previousWeatherId then
				excluded = true
			elseif forceSpecial and weatherCfg.Id == CALM_WEATHER_ID then
				excluded = true
			end

			if not excluded then
				table.insert(candidates, weatherCfg)
			end
		end
	end

	if #candidates == 0 then
		for _, weatherCfg in ipairs(Config.Weathers) do
			if weatherCfg.Weight > 0 then
				table.insert(candidates, weatherCfg)
			end
		end
	end

	if #candidates == 0 then
		return defaultWeatherConfig
	end

	return pickWeightedWeather(candidates)
end

-- Initialized synchronously before service registration; overwritten on boot below.
local currentState: Types.WeatherState = buildWeatherState(
	defaultWeatherConfig,
	defaultWeatherConfig.DurationSeconds,
	workspace:GetServerTimeNow()
)

local function syncWorkspaceForecast()
	local upcomingId = resolveUpcomingWeatherId()
	currentState.NextWeatherId = upcomingId
	currentState.NextWeatherStartTime = currentState.EndsAt
	workspace:SetAttribute("NextWeather", upcomingId)
	workspace:SetAttribute("NextWeatherStartTime", currentState.EndsAt)
end

local function getCurrentWeatherState(): Types.WeatherState
	local upcomingId = resolveUpcomingWeatherId()
	local snapshot = cloneWeatherState(currentState)
	snapshot.NextWeatherId = upcomingId
	snapshot.NextWeatherStartTime = currentState.EndsAt
	return snapshot
end

-- ============================================================================
-- Weather Cycle Management
-- ============================================================================

local applyWeather: (weatherCfg: Types.WeatherConfig, durationSeconds: number, sponsorDisplayName: string?) -> ()

local function cancelActiveCycleThread()
	local threadToCancel = activeCycleThread
	activeCycleThread = nil
	if threadToCancel and threadToCancel ~= coroutine.running() then
		pcall(task.cancel, threadToCancel)
	end
end

local function scheduleNextTransition(expectedGeneration: number, targetEndsAt: number)
	cancelActiveCycleThread()
	local waitDuration = math.max(0.05, targetEndsAt - workspace:GetServerTimeNow())

	activeCycleThread = task.delay(waitDuration, function()
		if cycleGeneration ~= expectedGeneration then
			return
		end

		activeCycleThread = nil

		if forcedNextWeatherId ~= nil then
			local forcedId = forcedNextWeatherId
			forcedNextWeatherId = nil
			local forcedCfg = Config.WeathersById[forcedId]
			if forcedCfg then
				applyWeather(forcedCfg, forcedCfg.DurationSeconds, nil)
				return
			end
		end

		while #weatherQueue > 0 do
			local queued = table.remove(weatherQueue, 1)
			enforceQueueLimit()
			if queued then
				local queuedCfg = Config.WeathersById[queued.WeatherId]
				if queuedCfg then
					applyWeather(queuedCfg, queuedCfg.DurationSeconds, queued.SponsorName)
					return
				end
			end
		end

		local nextWeather = Config.WeathersById[preRolledNextWeatherId]
			or pickNextWeather(currentState.WeatherId)
		applyWeather(nextWeather, nextWeather.DurationSeconds, nil)
	end)
end

applyWeather = function(weatherCfg: Types.WeatherConfig, durationSeconds: number, sponsorDisplayName: string?)
	cycleGeneration += 1
	local myGeneration = cycleGeneration
	cancelActiveCycleThread()
	forcedNextWeatherId = nil

	if weatherCfg.Id == CALM_WEATHER_ID then
		consecutiveCalmCycles += 1
	else
		consecutiveCalmCycles = 0
	end

	preRolledNextWeatherId = pickNextWeather(weatherCfg.Id).Id
	enforceQueueLimit()

	local safeDuration = if ServerUtils.IsFiniteNumber(durationSeconds) and durationSeconds > 0
		then durationSeconds
		else defaultWeatherConfig.DurationSeconds

	local startedAt = workspace:GetServerTimeNow()
	local nextState = buildWeatherState(weatherCfg, safeDuration, startedAt)
	currentState = nextState

	syncWorkspaceAttributes(nextState)
	syncWorkspaceForecast()
	WeatherChangedRemote:FireAllClients(getCurrentWeatherState())

	local hasSponsor = sponsorDisplayName ~= nil and sponsorDisplayName ~= ""
	if isSpecialWeather(weatherCfg.Id) or hasSponsor then
		local socialManager = Services.GetOptional("SocialManager") :: ServerTypes.SocialManagerApi?
		if socialManager then
			if hasSponsor and sponsorDisplayName ~= nil then
				socialManager.AnnounceSystemEvent(
					"WeatherEvent",
					"Bénédiction Partagée • " .. weatherCfg.DisplayName,
					string.format("Merci à %s pour cette %s !", sponsorDisplayName, weatherCfg.DisplayName),
					weatherCfg.AtmosphereColor
				)
			else
				socialManager.AnnounceSystemEvent(
					"WeatherEvent",
					weatherCfg.DisplayName,
					weatherCfg.Description,
					weatherCfg.AtmosphereColor
				)
			end
		end
	end
	scheduleNextTransition(myGeneration, nextState.EndsAt)
end

-- ============================================================================
-- Service API
-- ============================================================================

local function forceWeather(weatherId: Types.WeatherId, durationSeconds: number?): boolean
	if type(weatherId) ~= "string" then
		return false
	end

	local weatherCfg = (Config.WeathersById :: { [string]: Types.WeatherConfig })[weatherId]
	if not weatherCfg then
		return false
	end

	local duration = weatherCfg.DurationSeconds
	if durationSeconds ~= nil and ServerUtils.IsFiniteNumber(durationSeconds) and durationSeconds > 0 then
		duration = durationSeconds
	end

	applyWeather(weatherCfg, duration, nil)
	return true
end

local function queuePurchasedWeather(weatherId: Types.WeatherId, sponsorDisplayName: string?): (boolean, number)
	if type(weatherId) ~= "string" then
		return false, 0
	end

	local weatherCfg = (Config.WeathersById :: { [string]: Types.WeatherConfig })[weatherId]
	if not weatherCfg then
		return false, 0
	end

	-- If calm twilight is active and no weather is queued, apply immediately
	if currentState.WeatherId == CALM_WEATHER_ID and #weatherQueue == 0 then
		applyWeather(weatherCfg, weatherCfg.DurationSeconds, sponsorDisplayName)
		return true, 0
	end

	local maxQueued = math.max(0, Config.Social.MaxQueuedWeatherEvents)
	if #weatherQueue >= maxQueued then
		enforceQueueLimit()
		return false, #weatherQueue
	end

	table.insert(weatherQueue, {
		WeatherId = weatherCfg.Id,
		SponsorName = sponsorDisplayName,
	})
	enforceQueueLimit()

	local position = #weatherQueue
	if position == 1 then
		forcedNextWeatherId = nil
		syncWorkspaceForecast()
		WeatherChangedRemote:FireAllClients(getCurrentWeatherState())
	end

	local socialManager = Services.GetOptional("SocialManager") :: ServerTypes.SocialManagerApi?
	if socialManager then
		local queueMsg = if sponsorDisplayName ~= nil and sponsorDisplayName ~= ""
			then string.format(
				"Merci à %s ! %s est mise en file d'attente (position #%d).",
				sponsorDisplayName,
				weatherCfg.DisplayName,
				position
			)
			else string.format(
				"%s a été ajoutée à la file d'attente météo (position #%d).",
				weatherCfg.DisplayName,
				position
			)
		socialManager.AnnounceSystemEvent(
			"WeatherEvent",
			"Bénédiction en File d'Attente",
			queueMsg,
			weatherCfg.AtmosphereColor
		)
	end

	return true, position
end

local function getQueueLength(): number
	return #weatherQueue
end

local function forceWeatherTease(weatherId: Types.WeatherId, secondsUntilStart: number): Types.WeatherState
	local weatherCfg: Types.WeatherConfig? = nil
	if type(weatherId) == "string" then
		weatherCfg = (Config.WeathersById :: { [string]: Types.WeatherConfig })[weatherId]
	end
	if not weatherCfg then
		warn(
			string.format(
				"[ASTREIA.WeatherSystem] ForceWeatherTease: weatherId invalide '%s'.",
				tostring(weatherId)
			)
		)
		return getCurrentWeatherState()
	end

	local rawSeconds = if ServerUtils.IsFiniteNumber(secondsUntilStart) then secondsUntilStart else 15
	local clampedSeconds = math.clamp(math.floor(rawSeconds), 5, 300)
	local newEndsAt = workspace:GetServerTimeNow() + clampedSeconds

	preRolledNextWeatherId = weatherCfg.Id
	forcedNextWeatherId = weatherCfg.Id
	currentState.EndsAt = newEndsAt

	cycleGeneration += 1
	local myGeneration = cycleGeneration

	syncWorkspaceAttributes(currentState)
	syncWorkspaceForecast()

	local snapshot = getCurrentWeatherState()
	WeatherChangedRemote:FireAllClients(snapshot)

	scheduleNextTransition(myGeneration, newEndsAt)
	return snapshot
end

local api: ServerTypes.WeatherSystemApi = {
	GetCurrentWeatherState = getCurrentWeatherState,
	ForceWeather = forceWeather,
	QueuePurchasedWeather = queuePurchasedWeather,
	GetQueueLength = getQueueLength,
	ForceWeatherTease = forceWeatherTease,
}

local function ensureDefaultTwilightLighting()
	-- Non-destructive: if a level designer already placed an Atmosphere in Lighting, leave Studio lighting untouched
	if Lighting:FindFirstChildOfClass("Atmosphere") then
		return
	end

	Lighting.ClockTime = 18.6
	Lighting.Brightness = 1.6
	Lighting.OutdoorAmbient = defaultWeatherConfig.AmbientColor
	Lighting.Ambient = defaultWeatherConfig.AmbientColor

	local atmosphere = Instance.new("Atmosphere")
	atmosphere.Name = "AstreiaTwilightAtmosphere"
	atmosphere.Density = 0.32
	atmosphere.Offset = 0.15
	atmosphere.Color = defaultWeatherConfig.AtmosphereColor
	atmosphere.Decay = defaultWeatherConfig.AmbientColor
	atmosphere.Glare = 0.25
	atmosphere.Haze = 1.8
	atmosphere.Parent = Lighting

	if not Lighting:FindFirstChildOfClass("BloomEffect") then
		local bloom = Instance.new("BloomEffect")
		bloom.Name = "AstreiaBloom"
		bloom.Intensity = 0.24
		bloom.Size = 20
		bloom.Threshold = 1.44
		bloom.Parent = Lighting
	end
end

-- ============================================================================
-- Boot
-- ============================================================================

ensureDefaultTwilightLighting()
syncQueueAttribute()

-- In Studio, shorten only the initial calm warmup (45s instead of 240s) so celestial events are visible quickly during playtests.
local initialDuration = if RunService:IsStudio()
	then math.min(45, defaultWeatherConfig.DurationSeconds)
	else defaultWeatherConfig.DurationSeconds

applyWeather(defaultWeatherConfig, initialDuration, nil)
Services.Register("WeatherSystem", api)
