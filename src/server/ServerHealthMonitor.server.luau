--!strict
--[[
	ASTREIA - Server Health Monitor & Orphan Instance Sweeper (V3 Phase 9)
	Monitors live server health metrics (active stars, SpawnedStars folder count,
	weather & queue state, comet state, uptime) and periodically sweeps orphan
	instances from Workspace.SpawnedStars and Workspace.CelestialEvents.
	ServerScriptService.Server.ServerHealthMonitor
]]

local Players = game:GetService("Players")

local ServerFolder = assert(script.Parent, "[ASTREIA.ServerHealth] script.Parent est introuvable.")
local Services = require(ServerFolder:WaitForChild("Services"))
local ServerTypes = require(ServerFolder:WaitForChild("ServerTypes"))

-- ============================================================================
-- Dependencies & State
-- ============================================================================

local StarSpawner: ServerTypes.StarSpawnerApi = Services.WaitFor("StarSpawner")
local WeatherSystem: ServerTypes.WeatherSystemApi = Services.WaitFor("WeatherSystem")

local ORPHAN_SWEEP_INTERVAL_SECONDS = 60.0

local bootTime: number = os.clock()
local orphansCleanedTotal: number = 0

-- ============================================================================
-- Orphan Sweep & Snapshot
-- ============================================================================

local function runOrphanSweep(): number
	local cleaned = 0

	-- 1. Inspect Workspace.SpawnedStars for untracked orphan instances
	local spawnedStarsFolder = workspace:FindFirstChild("SpawnedStars")
	if spawnedStarsFolder and spawnedStarsFolder:IsA("Folder") then
		for _, child in ipairs(spawnedStarsFolder:GetChildren()) do
			local rawInstanceId = child:GetAttribute("StarInstanceId")
			local isTracked = false
			if type(rawInstanceId) == "string" and rawInstanceId ~= "" then
				isTracked = StarSpawner.GetActiveStar(rawInstanceId) ~= nil
			end

			if not isTracked then
				child:Destroy()
				cleaned += 1
			end
		end
	end

	-- 2. Inspect Workspace.CelestialEvents for residual AstreiaComet models when no comet is active
	local cometEvent = Services.GetOptional("CometEvent") :: ServerTypes.CometEventApi?
	if cometEvent and not cometEvent.IsCometActive() then
		local celestialEventsFolder = workspace:FindFirstChild("CelestialEvents")
		if celestialEventsFolder and celestialEventsFolder:IsA("Folder") then
			for _, child in ipairs(celestialEventsFolder:GetChildren()) do
				if child.Name == "AstreiaComet" then
					child:Destroy()
					cleaned += 1
				end
			end
		end
	end

	if cleaned > 0 then
		orphansCleanedTotal += cleaned
		warn(string.format(
			"[ASTREIA.ServerHealth] Balayage orphelins : %d instance(s) nettoyée(s) (total session : %d).",
			cleaned,
			orphansCleanedTotal
		))
	end

	return cleaned
end

local function getSnapshot(): ServerTypes.ServerHealthSnapshot
	local weatherState = WeatherSystem.GetCurrentWeatherState()
	local cometEvent = Services.GetOptional("CometEvent") :: ServerTypes.CometEventApi?

	local spawnedStarsFolder = workspace:FindFirstChild("SpawnedStars")
	local folderCount = if spawnedStarsFolder and spawnedStarsFolder:IsA("Folder")
		then #spawnedStarsFolder:GetChildren()
		else 0

	return {
		PlayersCount = #Players:GetPlayers(),
		ActiveStarsCount = StarSpawner.GetActiveStarCount(),
		SpawnedStarsFolderCount = folderCount,
		OrphansCleanedTotal = orphansCleanedTotal,
		WeatherId = weatherState.WeatherId,
		WeatherQueueLength = WeatherSystem.GetQueueLength(),
		CometActive = if cometEvent then cometEvent.IsCometActive() else false,
		UptimeSeconds = math.max(0, math.floor(os.clock() - bootTime)),
	}
end

-- ============================================================================
-- Service Registration & Background Loop
-- ============================================================================

local api: ServerTypes.ServerHealthApi = {
	GetSnapshot = getSnapshot,
	RunOrphanSweep = runOrphanSweep,
}

Services.Register("ServerHealth", api)

task.spawn(function()
	while true do
		task.wait(ORPHAN_SWEEP_INTERVAL_SECONDS)
		runOrphanSweep()
	end
end)
