--!strict
--[[
	ASTREIA - Co-op Server Ritual Event Manager (V5 Phase 13 + Live Ops Co-op Scaling & Top Contributor)
	Maintains a global cooperative capture gauge on the server:
	  - Co-op Scaling: target scales automatically to 60 captures on small servers (< 4 players)
	    and 100 captures on fuller servers (>= 4 players).
	  - Every star caught by any player increments the server gauge by +1 and records their contribution.
	  - Proportional milestone hype announcements fire at 50% and 90% of the active target.
	  - At 100%, triggers 3 minutes (180s) of "Benediction Cosmique (x4 Chance)" for the entire server
	    (Gacha + StarSpawner), spotlights the Top Contributor, and rewards them +1 free Gacha roll (+100 Stardust).
	Exposes GetRitualState (RemoteFunction), RitualStateChanged (RemoteEvent),
	and Workspace attributes (RitualProgress, RitualTarget, RitualActive, RitualEndsAt, RitualLuckMultiplier).
	ServerScriptService.Server.RitualEventManager
]]

local Players = game:GetService("Players")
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
-- Dependencies, Remotes & Constants
-- ============================================================================

local DataStoreManager: ServerTypes.DataStoreManagerApi = Services.WaitFor("DataStoreManager")

local GetRitualStateRemote = Remotes.GetFunction("GetRitualState")
local RitualStateChangedEvent = Remotes.GetEvent("RitualStateChanged")

local RITUAL_CFG = Config.Ritual
local FULL_SERVER_TARGET = math.max(1, RITUAL_CFG.TargetCaptures)
local SMALL_SERVER_THRESHOLD = math.max(1, RITUAL_CFG.SmallServerThresholdPlayers)
local SMALL_SERVER_TARGET = math.clamp(RITUAL_CFG.SmallServerTargetCaptures, 1, FULL_SERVER_TARGET)
local BLESSING_DURATION = math.max(10, RITUAL_CFG.BlessingDurationSeconds)
local BLESSING_LUCK_MULTIPLIER = math.max(1.0, RITUAL_CFG.BlessingLuckMultiplier)
local TOP_CONTRIBUTOR_FREE_ROLLS = math.max(0, RITUAL_CFG.TopContributorBonusFreeRolls)

local COLOR_COSMIC_BLESSING = Color3.fromRGB(255, 198, 128)
local COLOR_MILESTONE_HYPE = Color3.fromRGB(168, 214, 255)

-- ============================================================================
-- Server-Wide Ritual State
-- ============================================================================

type ContributorRecord = {
	UserId: number,
	DisplayName: string,
	Count: number,
}

local currentProgress = 0
local isActive = false
local startedAt = 0
local endsAt = 0
local lastContributorName: string? = nil
local activeTopContributorName: string? = nil
local activeTopContributorCount: number? = nil
local activeTargetSnapshot = SMALL_SERVER_TARGET
local lastSyncedTarget = SMALL_SERVER_TARGET
local announcedPercentMilestones: { [number]: boolean } = {}
local contributionsByUserId: { [number]: ContributorRecord } = {}

-- ============================================================================
-- Helpers & Co-op Scaling
-- ============================================================================

local function computeEffectiveTarget(): number
	if isActive then
		return activeTargetSnapshot
	end
	if #Players:GetPlayers() < SMALL_SERVER_THRESHOLD then
		return SMALL_SERVER_TARGET
	end
	return FULL_SERVER_TARGET
end

local function findTopContributor(): ContributorRecord?
	local best: ContributorRecord? = nil
	for _, rec in pairs(contributionsByUserId) do
		if best == nil or rec.Count > best.Count or (rec.Count == best.Count and rec.UserId < best.UserId) then
			best = rec
		end
	end
	return best
end

local function buildSnapshot(): Types.RitualStateData
	local topName = activeTopContributorName
	local topCount = activeTopContributorCount
	if not isActive then
		local leading = findTopContributor()
		if leading then
			topName = leading.DisplayName
			topCount = leading.Count
		end
	end

	return {
		Progress = currentProgress,
		Target = computeEffectiveTarget(),
		IsActive = isActive,
		LuckMultiplier = if isActive then BLESSING_LUCK_MULTIPLIER else 1.0,
		StartedAt = startedAt,
		EndsAt = endsAt,
		Label = RITUAL_CFG.BlessingLabel,
		LastContributorName = lastContributorName,
		TopContributorName = topName,
		TopContributorCount = topCount,
	}
end

local function syncWorkspaceAttributes()
	local targetNow = computeEffectiveTarget()
	lastSyncedTarget = targetNow
	workspace:SetAttribute("RitualProgress", currentProgress)
	workspace:SetAttribute("RitualTarget", targetNow)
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

local function grantTopContributorFreeRoll(topRecord: ContributorRecord?): boolean
	if not topRecord or TOP_CONTRIBUTOR_FREE_ROLLS <= 0 then
		return false
	end

	local topPlayer = Players:GetPlayerByUserId(topRecord.UserId)
	if not topPlayer or topPlayer.Parent ~= Players then
		return false
	end

	local bonusStardust = TOP_CONTRIBUTOR_FREE_ROLLS * Config.Gacha.SingleRollCost
	local ok = DataStoreManager.MutateProfile(
		topPlayer,
		"RitualTopContributor",
		function(profile: Types.PlayerProfile): (boolean, Types.ErrorCode?, string?)
			profile.Stardust += bonusStardust
			profile.Stats.TotalStardustEarned += bonusStardust
			return true, nil, nil
		end
	)

	if ok and RunService:IsStudio() then
		print(string.format(
			"[ASTREIA.RitualEventManager] Top Contributeur %s (%d captures) récompensé : +%d Stardust (%d tirage Gacha gratuit).",
			topPlayer.Name,
			topRecord.Count,
			bonusStardust,
			TOP_CONTRIBUTOR_FREE_ROLLS
		))
	end

	return ok
end

local function activateBlessing(triggerPlayer: Player?)
	local wasActive = isActive
	local targetNow = computeEffectiveTarget()
	local now = workspace:GetServerTimeNow()

	local topRecord: ContributorRecord? = nil
	local rewardedTop = false
	if not wasActive then
		topRecord = findTopContributor()
		rewardedTop = grantTopContributorFreeRoll(topRecord)
		-- Clear contributions immediately on activation to strictly prevent duplicate rewards on re-trigger
		table.clear(contributionsByUserId)
		table.clear(announcedPercentMilestones)
	end

	isActive = true
	activeTargetSnapshot = targetNow
	currentProgress = targetNow
	startedAt = now
	endsAt = now + BLESSING_DURATION
	if triggerPlayer then
		lastContributorName = if triggerPlayer.DisplayName ~= "" then triggerPlayer.DisplayName else triggerPlayer.Name
	end

	if not wasActive then
		if topRecord then
			activeTopContributorName = topRecord.DisplayName
			activeTopContributorCount = topRecord.Count
		else
			activeTopContributorName = lastContributorName
			activeTopContributorCount = nil
		end
	end

	local snapshot = broadcastState()

	local socialManager = Services.GetOptional("SocialManager") :: ServerTypes.SocialManagerApi?
	if socialManager then
		local topText = ""
		if topRecord then
			local rewardNote = if rewardedTop
				then string.format(" (+%d tirage Gacha offert)", TOP_CONTRIBUTOR_FREE_ROLLS)
				else ""
			topText = string.format(" • Top Contributeur : %s (%d captures)%s", topRecord.DisplayName, topRecord.Count, rewardNote)
		end

		local durationMinutes = math.max(1, math.floor(BLESSING_DURATION / 60 + 0.5))
		socialManager.AnnounceSystemEvent(
			"WeatherEvent",
			"BÉNÉDICTION COSMIQUE (x4 CHANCE)",
			string.format(
				"Rituel Coopératif complété (%d/%d) ! Chance x%.0f pour tout le serveur pendant %d minutes%s !",
				targetNow,
				targetNow,
				BLESSING_LUCK_MULTIPLIER,
				durationMinutes,
				topText
			),
			COLOR_COSMIC_BLESSING
		)
	end

	if RunService:IsStudio() then
		print(string.format(
			"[ASTREIA.RitualEventManager] Bénédiction Cosmique activée ! (objectif=%d, x%.1f Luck / %ds, top=%s, refresh=%s).",
			targetNow,
			BLESSING_LUCK_MULTIPLIER,
			BLESSING_DURATION,
			tostring(activeTopContributorName),
			tostring(wasActive)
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
	activeTopContributorName = nil
	activeTopContributorCount = nil
	table.clear(announcedPercentMilestones)
	table.clear(contributionsByUserId)

	local nextTarget = computeEffectiveTarget()
	broadcastState()

	local socialManager = Services.GetOptional("SocialManager") :: ServerTypes.SocialManagerApi?
	if socialManager then
		socialManager.AnnounceSystemEvent(
			"WeatherEvent",
			"FIN DE LA BÉNÉDICTION COSMIQUE",
			string.format(
				"La jauge du Rituel Coopératif est réinitialisée (0/%d). Capturez ensemble pour la réveiller !",
				nextTarget
			),
			COLOR_MILESTONE_HYPE
		)
	end

	if RunService:IsStudio() then
		print(string.format("[ASTREIA.RitualEventManager] Bénédiction terminée. Jauge remise à 0/%d.", nextTarget))
	end
end

local function onServerPopulationChanged(joiningPlayer: Player?)
	expireBlessingIfNeeded()
	if isActive then
		if joiningPlayer and joiningPlayer.Parent == Players then
			RitualStateChangedEvent:FireClient(joiningPlayer, buildSnapshot())
		end
		return
	end

	local targetNow = computeEffectiveTarget()
	if currentProgress >= targetNow then
		activateBlessing(nil)
	elseif targetNow ~= lastSyncedTarget then
		broadcastState()
	elseif joiningPlayer and joiningPlayer.Parent == Players then
		RitualStateChangedEvent:FireClient(joiningPlayer, buildSnapshot())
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

	local delta = if amount ~= nil and ServerUtils.IsFiniteNumber(amount) and amount > 0
		then math.floor(amount)
		else 1
	if isActive then
		return buildSnapshot()
	end

	local targetNow = computeEffectiveTarget()
	currentProgress = math.min(targetNow, currentProgress + delta)

	if player then
		local displayName = if player.DisplayName ~= "" then player.DisplayName else player.Name
		lastContributorName = displayName

		local existing = contributionsByUserId[player.UserId]
		if existing then
			existing.Count += delta
			existing.DisplayName = displayName
		else
			contributionsByUserId[player.UserId] = {
				UserId = player.UserId,
				DisplayName = displayName,
				Count = delta,
			}
		end
	end

	if currentProgress >= targetNow then
		return activateBlessing(player)
	end

	-- Proportional milestone hype announcements (e.g. 50% and 90% of active target)
	local socialManager = Services.GetOptional("SocialManager") :: ServerTypes.SocialManagerApi?
	if socialManager then
		local durationMinutes = math.max(1, math.floor(BLESSING_DURATION / 60 + 0.5))
		for _, percent in ipairs(RITUAL_CFG.MilestoneThresholds) do
			local scaledThreshold = math.max(1, math.floor((targetNow * percent) / 100 + 0.5))
			if currentProgress >= scaledThreshold and not announcedPercentMilestones[percent] then
				announcedPercentMilestones[percent] = true
				local remaining = targetNow - currentProgress
				socialManager.AnnounceSystemEvent(
					"WeatherEvent",
					string.format("RITUEL COOPÉRATIF : %d / %d", currentProgress, targetNow),
					string.format(
						"Plus que %d captures sur le serveur pour éveiller la Bénédiction Cosmique (x%.0f Chance, %d min) !",
						remaining,
						BLESSING_LUCK_MULTIPLIER,
						durationMinutes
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
-- Population Listeners, Expiration Loop & Service Registration
-- ============================================================================

Players.PlayerAdded:Connect(function(player: Player)
	onServerPopulationChanged(player)
end)
Players.PlayerRemoving:Connect(function(player: Player)
	contributionsByUserId[player.UserId] = nil
	task.defer(onServerPopulationChanged, nil)
end)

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
	"[ASTREIA.RitualEventManager] Prêt (scaling=%d/<%d joueurs sinon %d, x%.0f Chance / %ds, Top Contributeur +%d tirage).",
	SMALL_SERVER_TARGET,
	SMALL_SERVER_THRESHOLD,
	FULL_SERVER_TARGET,
	BLESSING_LUCK_MULTIPLIER,
	BLESSING_DURATION,
	TOP_CONTRIBUTOR_FREE_ROLLS
))
