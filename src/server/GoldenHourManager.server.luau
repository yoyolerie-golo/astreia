--!strict
--[[
	ASTREIA - Hourly Scheduled Golden Hour Manager ("Heure Doree" - V5 Live Ops)
	Automatically activates a 15-minute server-wide Golden Hour every top of the UTC hour
	(minute == 0): triggers MeteorShower + x2.0 Stardust on star catches & comet harvests,
	with a 5-minute pre-warning banner at minute 55.
	Replicates Workspace attributes:
	  - GoldenHourActive (boolean)
	  - GoldenHourEndsAt (number, server time)
	  - GoldenHourNextAt (number, Unix timestamp of next scheduled hour)
	  - GoldenHourStardustMultiplier (number: 1.0 or 2.0)
	ServerScriptService.Server.GoldenHourManager
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))

local ServerFolder = assert(script.Parent, "[ASTREIA.GoldenHourManager] script.Parent est introuvable.")
local Services = require(ServerFolder:WaitForChild("Services"))
local ServerTypes = require(ServerFolder:WaitForChild("ServerTypes"))

-- ============================================================================
-- Dependencies & Constants
-- ============================================================================

local WeatherSystem: ServerTypes.WeatherSystemApi = Services.WaitFor("WeatherSystem")

local GH_CFG = Config.GoldenHour
local POLL_INTERVAL_SECONDS = 5.0
local COLOR_GOLDEN_HOUR = Color3.fromRGB(255, 212, 108)
local COLOR_GOLDEN_WARN = Color3.fromRGB(255, 232, 166)

-- ============================================================================
-- State
-- ============================================================================

local isActive = false
local endsAtServerTime = 0
local lastTriggeredHourKey = ""
local lastWarnedHourKey = ""

-- ============================================================================
-- Helpers
-- ============================================================================

local function computeNextGoldenHourUnix(nowUnix: number): number
	local secondsIntoHour = nowUnix % 3600
	local currentHourStart = nowUnix - secondsIntoHour
	local triggerOffset = math.clamp(GH_CFG.TriggerUtcMinute, 0, 59) * 60
	local candidate = currentHourStart + triggerOffset
	if candidate <= nowUnix then
		candidate += 3600
	end
	return candidate
end

local function getUtcHourKey(nowUnix: number): string
	local t = os.date("!*t", nowUnix)
	return string.format("%04d-%02d-%02d-%02d", t.year, t.month, t.day, t.hour)
end

local function syncWorkspaceAttributes()
	local nowUnix = os.time()
	workspace:SetAttribute("GoldenHourActive", isActive)
	workspace:SetAttribute("GoldenHourEndsAt", if isActive then endsAtServerTime else 0)
	workspace:SetAttribute("GoldenHourNextAt", computeNextGoldenHourUnix(nowUnix))
	workspace:SetAttribute(
		"GoldenHourStardustMultiplier",
		if isActive then math.max(1.0, GH_CFG.StardustMultiplier) else 1.0
	)
end

local function activateGoldenHour(durationSeconds: number, triggeredByAdmin: Player?)
	local safeDuration = math.clamp(math.floor(durationSeconds), 30, 3600)
	local nowServer = workspace:GetServerTimeNow()

	isActive = true
	endsAtServerTime = nowServer + safeDuration
	syncWorkspaceAttributes()

	WeatherSystem.ForceWeather(GH_CFG.WeatherId, safeDuration)

	local socialManager = Services.GetOptional("SocialManager") :: ServerTypes.SocialManagerApi?
	if socialManager then
		local minutesText = math.max(1, math.floor(safeDuration / 60 + 0.5))
		local suffix = if triggeredByAdmin ~= nil
			then string.format(" (lancé par %s)", triggeredByAdmin.DisplayName)
			else ""
		socialManager.AnnounceSystemEvent(
			"WeatherEvent",
			"HEURE DORÉE ACTIVE",
			string.format(
				"Pluie de Météores + Stardust x%.1f sur les captures et comètes pendant %d minutes%s !",
				GH_CFG.StardustMultiplier,
				minutesText,
				suffix
			),
			COLOR_GOLDEN_HOUR
		)
	end

	if RunService:IsStudio() then
		print(string.format(
			"[ASTREIA.GoldenHourManager] Heure Dorée activée (x%.1f Stardust, météo=%s, durée=%ds).",
			GH_CFG.StardustMultiplier,
			GH_CFG.WeatherId,
			safeDuration
		))
	end
end

local function expireIfNeeded()
	if not isActive then
		return
	end
	if workspace:GetServerTimeNow() < endsAtServerTime then
		return
	end

	isActive = false
	endsAtServerTime = 0
	syncWorkspaceAttributes()

	local socialManager = Services.GetOptional("SocialManager") :: ServerTypes.SocialManagerApi?
	if socialManager then
		socialManager.AnnounceSystemEvent(
			"WeatherEvent",
			"FIN DE L'HEURE DORÉE",
			"L'Heure Dorée touche à sa fin. Prochaine Heure Dorée à la prochaine heure pile !",
			COLOR_GOLDEN_WARN
		)
	end

	if RunService:IsStudio() then
		print("[ASTREIA.GoldenHourManager] Heure Dorée terminée.")
	end
end

-- ============================================================================
-- Public Service API
-- ============================================================================

local function getIsActive(): boolean
	expireIfNeeded()
	return isActive
end

local function getStardustMultiplier(): number
	expireIfNeeded()
	if isActive then
		return math.max(1.0, GH_CFG.StardustMultiplier)
	end
	return 1.0
end

local function getNextAt(): number
	return computeNextGoldenHourUnix(os.time())
end

local function triggerForAdmin(player: Player, durationSeconds: number?): boolean
	local duration = if durationSeconds ~= nil and durationSeconds > 0
		then durationSeconds
		else GH_CFG.DurationSeconds
	activateGoldenHour(duration, player)
	return true
end

local api: ServerTypes.GoldenHourManagerApi = {
	IsActive = getIsActive,
	GetStardustMultiplier = getStardustMultiplier,
	GetNextAt = getNextAt,
	TriggerForAdmin = triggerForAdmin,
}

Services.Register("GoldenHourManager", api)

-- ============================================================================
-- Initial Sync & Hourly UTC Scheduler Loop
-- ============================================================================

-- If the server boots inside an active Golden Hour window (e.g. UTC minute 0..14), join it seamlessly
if GH_CFG.Enabled then
	local bootUnix = os.time()
	local bootDate = os.date("!*t", bootUnix)
	local secondsIntoHour = bootDate.min * 60 + bootDate.sec
	local triggerOffset = math.clamp(GH_CFG.TriggerUtcMinute, 0, 59) * 60
	if secondsIntoHour >= triggerOffset and secondsIntoHour < (triggerOffset + GH_CFG.DurationSeconds) then
		local remaining = (triggerOffset + GH_CFG.DurationSeconds) - secondsIntoHour
		if remaining >= 60 then
			lastTriggeredHourKey = getUtcHourKey(bootUnix)
			activateGoldenHour(remaining, nil)
		end
	end
end

syncWorkspaceAttributes()

task.spawn(function()
	while true do
		task.wait(POLL_INTERVAL_SECONDS)
		expireIfNeeded()

		if GH_CFG.Enabled then
			local nowUnix = os.time()
			local utc = os.date("!*t", nowUnix)
			local hourKey = getUtcHourKey(nowUnix)
			local triggerMinute = math.clamp(GH_CFG.TriggerUtcMinute, 0, 59)
			local warnMinute = (triggerMinute - math.clamp(GH_CFG.PreWarningMinutes, 1, 30)) % 60

			-- 5-minute pre-warning banner
			if not isActive and utc.min == warnMinute and lastWarnedHourKey ~= hourKey then
				lastWarnedHourKey = hourKey
				local socialManager = Services.GetOptional("SocialManager") :: ServerTypes.SocialManagerApi?
				if socialManager then
					socialManager.AnnounceSystemEvent(
						"WeatherEvent",
						string.format("HEURE DORÉE DANS %d MINUTES", GH_CFG.PreWarningMinutes),
						string.format(
							"Prépare ton filet ! Pluie de Météores + Stardust x%.1f pendant 15 minutes à l'heure pile !",
							GH_CFG.StardustMultiplier
						),
						COLOR_GOLDEN_WARN
					)
				end
			end

			-- Trigger at top of the UTC hour
			if not isActive and utc.min == triggerMinute and lastTriggeredHourKey ~= hourKey then
				lastTriggeredHourKey = hourKey
				activateGoldenHour(GH_CFG.DurationSeconds, nil)
			else
				syncWorkspaceAttributes()
			end
		end
	end
end)

print(string.format(
	"[ASTREIA.GoldenHourManager] Prêt (chaque heure pile UTC : %s + x%.1f Stardust / %d min).",
	GH_CFG.WeatherId,
	GH_CFG.StardustMultiplier,
	math.floor(GH_CFG.DurationSeconds / 60)
))
