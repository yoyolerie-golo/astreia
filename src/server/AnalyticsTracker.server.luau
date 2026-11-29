--!strict
--[[
	ASTREIA - Roblox Analytics & Onboarding Funnel Tracker
	Logs safe, pcall-wrapped onboarding funnel milestones to Roblox AnalyticsService
	so creator dashboards track J1/J7 retention once published. Zero errors in Studio.
	ServerScriptService.Server.AnalyticsTracker
]]

local AnalyticsService = game:GetService("AnalyticsService")
local Players = game:GetService("Players")

local ServerFolder = assert(script.Parent, "[ASTREIA.AnalyticsTracker] script.Parent est introuvable.")
local Services = require(ServerFolder:WaitForChild("Services"))
local ServerTypes = require(ServerFolder:WaitForChild("ServerTypes"))

-- ============================================================================
-- Funnel Steps Definition
-- ============================================================================

type FunnelStepDef = {
	Step: number,
	Name: string,
}

local FUNNEL_STEPS: { [string]: FunnelStepDef } = table.freeze({
	Joined = table.freeze({ Step = 1, Name = "JoinedAstreia" }),
	CatchComplete = table.freeze({ Step = 2, Name = "FirstStarCaught" }),
	SellStars = table.freeze({ Step = 3, Name = "FirstStarSold" }),
	GachaRoll = table.freeze({ Step = 4, Name = "FirstGachaRoll" }),
	BuyEquipment = table.freeze({ Step = 5, Name = "FirstEquipmentPurchased" }),
	ClaimDailyQuest = table.freeze({ Step = 6, Name = "FirstDailyQuestClaimed" }),
	ClaimIndexMilestone = table.freeze({ Step = 7, Name = "FirstIndexMilestoneClaimed" }),
})

local loggedStepsByUser: { [number]: { [number]: boolean } } = {}

-- ============================================================================
-- Helpers
-- ============================================================================

local function logOnboardingStep(player: Player, def: FunnelStepDef)
	if player.Parent ~= Players then
		return
	end

	local userId = player.UserId
	local userSteps = loggedStepsByUser[userId]
	if not userSteps then
		userSteps = {}
		loggedStepsByUser[userId] = userSteps
	end

	if userSteps[def.Step] then
		return
	end
	userSteps[def.Step] = true

	pcall(function()
		AnalyticsService:LogOnboardingFunnelStepEvent(player, def.Step, def.Name)
	end)
end

local function logCustomEvent(player: Player, eventName: string, value: number?)
	if player.Parent ~= Players then
		return
	end
	pcall(function()
		AnalyticsService:LogCustomEvent(player, eventName, value or 1)
	end)
end

-- ============================================================================
-- Service Registration
-- ============================================================================

local api: ServerTypes.AnalyticsTrackerApi = {
	OnProfileMutated = function(player: Player, reason: string)
		local stepDef = FUNNEL_STEPS[reason]
		if stepDef then
			logOnboardingStep(player, stepDef)
		end

		if reason == "CometHarvest" or reason == "DailyReward" or reason == "RedeemCode" then
			logCustomEvent(player, "Astreia_" .. reason, 1)
		end
	end,
}

Services.Register("AnalyticsTracker", api)

-- ============================================================================
-- Player Lifecycle
-- ============================================================================

local function onPlayerAdded(player: Player)
	loggedStepsByUser[player.UserId] = {}
	logOnboardingStep(player, FUNNEL_STEPS.Joined)
end

Players.PlayerAdded:Connect(onPlayerAdded)
Players.PlayerRemoving:Connect(function(player: Player)
	loggedStepsByUser[player.UserId] = nil
end)

for _, existingPlayer in ipairs(Players:GetPlayers()) do
	onPlayerAdded(existingPlayer)
end
