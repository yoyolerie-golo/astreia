--!strict
--[[
	ASTREIA - Co-op Server Ritual Event Manager (V5 Phase 13)
	Maintains a global cooperative capture gauge on the server:
	  - Every star caught by any player increments the server gauge by +1.
	  - Milestone hype announcements fire at 50/100 and 90/100.
	  - At 100/100 captures, automatically triggers 3 minutes (180s) of
	    "Benediction Cosmique (x4 Chance)" for the entire server (Gacha + StarSpawner).
	Exposes GetRitualState (RemoteFunction), RitualStateChanged (RemoteEvent),
	and Workspace attributes (RitualProgress, RitualTarget, RitualActive, RitualEndsAt, RitualLuckMultiplier).
	ServerScriptService.Server.RitualEventManager
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Types = require(Shared:WaitForChild("Types"))
local Remotes = require(Shared:WaitForChild("Remotes"))

local ServerFolder = assert(script.Parent, "[ASTREIA.RitualEventManager] script.Parent est introuvable.")
local Services = require(ServerFolder:WaitForChild("Services"))
local ServerUtils = require(ServerFolder:WaitForChild("ServerUtils"))
local ServerTypes = require(ServerFolder:WaitForChild("ServerTypes"))
local SecurityGuard = require(ServerFolder:WaitForChild("SecurityGuard"))

-- ============================================================================
-- Remotes & Constants
-- ============================================================================

local GetRitualStateRemote = Remotes.GetFunction("GetRitualState")
local RitualStateChangedEvent = Remotes.GetEvent("RitualStateChanged")

local RITUAL_CFG = Config.Ritual
local TARGET_CAPTURES = math.max(1, RITUAL_CFG.TargetCaptures)
local BLESSING_DURATION = math.max(10, RITUAL_CFG.BlessingDurationSeconds)
local BLESSING_LUCK_MULTIPLIER = math.max(1.0, RITUAL_CFG.BlessingLuckMultiplier)
local COLOR_COSMIC_BLESSING = Color3.fromRGB(255, 198, 128)
local COLOR_MILESTONE_HYPE = Color3.fromRGB(168, 214, 255)

-- ============================================================================
-- Server-Wide Ritual State
-- ============================================================================

local currentProgress = 0
local isActive = false
local startedAt = 0
local endsAt = 0
local lastContributorName: string? = nil
local announcedMilestones: { [number]: boolean } = {}

-- ============================================================================
-- Helpers & Attribute Replication
-- ============================================================================

local function buildSnapshot(): Types.RitualStateData
	return {
		Progress = currentProgress,
		Target = TARGET_CAPTURES,
		IsActive = isActive,
		LuckMultiplier = if isActive then BLESSING_LUCK_MULTIPLIER else 1.0,
		StartedAt = startedAt,
		EndsAt = endsAt,
		Label = RITUAL_CFG.BlessingLabel,
		LastContributorName = lastContributorName,
	}
end

local function syncWorkspaceAttributes()
	workspace:SetAttribute("RitualProgress", currentProgress)
	workspace:SetAttribute("RitualTarget", TARGET_CAPTURES)
	workspace:SetAttribute("RitualActive", isActive)
	workspace:SetAttribute("RitualEndsAt", endsAt)
	workspace:SetAttribute("RitualLuckMultiplier", if isActive then BLESSING_LUCK_MULTIPLIER else 1.0)
end

local function broadcastState(): Types.RitualStateData
	syncWorkspaceAttributes()
	local snapshot = buildSnapshot()
	RitualStateChangedEvent:FireAllClients(snapshot)
	return snapshot
end

local function activateBlessing(triggerPlayer: Player?)
	local now = workspace:GetServerTimeNow()
	isActive = true
	currentProgress = TARGET_CAPTURES
	startedAt = now
	endsAt = now + BLESSING_DURATION
	if triggerPlayer then
		lastContributorName = if triggerPlayer.DisplayName ~= "" then triggerPlayer.DisplayName else triggerPlayer.Name
	end

	local snapshot = broadcastState()

	local socialManager = Services.GetOptional("SocialManager") :: ServerTypes.SocialManagerApi?
	if socialManager then
		local finisherText = if lastContributorName ~= nil
			then string.format(" (finalisé par %s)", lastContributorName)
			else ""
		socialManager.AnnounceSystemEvent(
			"WeatherEvent",
			"BÉNÉDICTION COSMIQUE (x4 CHANCE)",
			string.format(
				"Le Rituel Coopératif a atteint %d/%d captures%s ! Chance x%.0f pour tout le serveur pendant 3 minutes !",
				TARGET_CAPTURES,
				TARGET_CAPTURES,
				finisherText,
				BLESSING_LUCK_MULTIPLIER
			),
			COLOR_COSMIC_BLESSING
		)
	end

	if RunService:IsStudio() then
		print(string.format(
			"[ASTREIA.RitualEventManager] Bénédiction Cosmique activée ! (x%.1f Luck pendant %ds).",
			BLESSING_LUCK_MULTIPLIER,
			BLESSING_DURATION
		))
	end

	return snapshot
end

local function expireBlessingIfNeeded()
	if not isActive then
		return
	end

	local now = workspace:GetServerTimeNow()
	if now < endsAt then
		return
	end

	isActive = false
	currentProgress = 0
	startedAt = 0
	endsAt = 0
	lastContributorName = nil
	table.clear(announcedMilestones)

	broadcastState()

	local socialManager = Services.GetOptional("SocialManager") :: ServerTypes.SocialManagerApi?
	if socialManager then
		socialManager.AnnounceSystemEvent(
			"WeatherEvent",
			"FIN DE LA BÉNÉDICTION COSMIQUE",
			"La jauge du Rituel Coopératif est réinitialisée (0/100). Capturez ensemble des étoiles pour la réveiller !",
			COLOR_MILESTONE_HYPE
		)
	end

	if RunService:IsStudio() then
		print("[ASTREIA.RitualEventManager] Bénédiction Cosmique terminée. Jauge remise à 0/100.")
	end
end

-- ============================================================================
-- Public Service API
-- ============================================================================

local function getState(): Types.RitualStateData
	expireBlessingIfNeeded()
	return buildSnapshot()
end

local function getActiveLuckMultiplier(): number
	expireBlessingIfNeeded()
	if isActive then
		return BLESSING_LUCK_MULTIPLIER
	end
	return 1.0
end

local function recordServerCatch(player: Player?, amount: number?): Types.RitualStateData
	expireBlessingIfNeeded()

	local delta = if amount ~= nil and amount > 0 then math.floor(amount) else 1
	if isActive then
		return buildSnapshot()
	end

	local previous = currentProgress
	currentProgress = math.min(TARGET_CAPTURES, currentProgress + delta)

	if player then
		lastContributorName = if player.DisplayName ~= "" then player.DisplayName else player.Name
	end

	if currentProgress >= TARGET_CAPTURES then
		return activateBlessing(player)
	end

	-- Milestone hype announcements (e.g. 50/100, 90/100)
	local socialManager = Services.GetOptional("SocialManager") :: ServerTypes.SocialManagerApi?
	if socialManager then
		for _, threshold in ipairs(RITUAL_CFG.MilestoneThresholds) do
			if previous < threshold and currentProgress >= threshold and not announcedMilestones[threshold] then
				announcedMilestones[threshold] = true
				local remaining = TARGET_CAPTURES - currentProgress
				socialManager.AnnounceSystemEvent(
					"WeatherEvent",
					string.format("RITUEL COOPÉRATIF : %d / %d", currentProgress, TARGET_CAPTURES),
					string.format(
						"Plus que %d captures sur le serveur pour éveiller la Bénédiction Cosmique (x%.0f Chance, 3 min) !",
						remaining,
						BLESSING_LUCK_MULTIPLIER
					),
					COLOR_MILESTONE_HYPE
				)
			end
		end
	end

	return broadcastState()
end

local function triggerBlessingForAdmin(player: Player): Types.RitualStateData
	return activateBlessing(player)
end

-- ============================================================================
-- RemoteFunction M1: GetRitualState
-- ============================================================================

GetRitualStateRemote.OnServerInvoke = function(player: Player): Types.ApiResponse<Types.RitualStateData>
	if not SecurityGuard.CheckRateLimit(player, "GetRitualState", 12) then
		return SecurityGuard.RateLimitedError()
	end

	return ServerUtils.Ok(getState())
end

-- ============================================================================
-- Expiration Loop & Service Registration
-- ============================================================================

syncWorkspaceAttributes()

task.spawn(function()
	while true do
		task.wait(1.0)
		expireBlessingIfNeeded()
	end
end)

local api: ServerTypes.RitualEventManagerApi = {
	GetState = getState,
	GetActiveLuckMultiplier = getActiveLuckMultiplier,
	RecordServerCatch = recordServerCatch,
	TriggerBlessingForAdmin = triggerBlessingForAdmin,
}

Services.Register("RitualEventManager", api)
print(string.format(
	"[ASTREIA.RitualEventManager] Prêt (objectif=%d captures, Bénédiction x%.0f Chance / %ds).",
	TARGET_CAPTURES,
	BLESSING_LUCK_MULTIPLIER,
	BLESSING_DURATION
))
