--!strict
--[[
	ASTREIA - Server-Authoritative Onboarding Tutorial Manager (V4 Phase 10)
	Tracks 3 persistent onboarding steps in DataStoreManager (PlayerProfile.Tutorial):
	  1. FirstCatch     (Première capture d'étoile)
	  2. FirstGacha     (Premier tirage Gacha)
	  3. FirstEquipAura (Premier équipement d'aura)
	Automatically grants the welcome Stardust reward (+150 Stardust) once all 3 steps
	are completed, exposes GetTutorialState / RequestSkipTutorial / TutorialUpdated
	(Domain K in NetworkContract.md), and keeps replicated Player attributes in sync.
	ServerScriptService.Server.TutorialManager
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Types = require(Shared:WaitForChild("Types"))
local Remotes = require(Shared:WaitForChild("Remotes"))

local ServerFolder = assert(script.Parent, "[ASTREIA.TutorialManager] script.Parent est introuvable.")
local Services = require(ServerFolder:WaitForChild("Services"))
local ServerUtils = require(ServerFolder:WaitForChild("ServerUtils"))
local ServerTypes = require(ServerFolder:WaitForChild("ServerTypes"))
local SecurityGuard = require(ServerFolder:WaitForChild("SecurityGuard"))

-- ============================================================================
-- Dependencies & Remotes (Domain K)
-- ============================================================================

local DataStoreManager: ServerTypes.DataStoreManagerApi = Services.WaitFor("DataStoreManager")

local GetTutorialStateRemote = Remotes.GetFunction("GetTutorialState")
local RequestSkipTutorialRemote = Remotes.GetFunction("RequestSkipTutorial")
local TutorialUpdatedEvent = Remotes.GetEvent("TutorialUpdated")

-- ============================================================================
-- Constants & State
-- ============================================================================

local COOLDOWN_GET_STATE = 1.0
local COOLDOWN_SKIP = 1.0
local RATE_LIMIT_GET_STATE = 12
local RATE_LIMIT_SKIP = 8

local ORDERED_STEPS: { Types.TutorialStepId } = {
	"FirstCatch",
	"FirstGacha",
	"FirstEquipAura",
}

local cooldowns = ServerUtils.CreateCooldownTracker()

-- ============================================================================
-- Helpers
-- ============================================================================

local function ensureTutorialTable(profile: Types.PlayerProfile): Types.PlayerTutorialState
	if profile.Tutorial == nil then
		profile.Tutorial = {
			Steps = {
				FirstCatch = false,
				FirstGacha = false,
				FirstEquipAura = false,
			},
			Completed = false,
			Skipped = false,
			RewardClaimed = false,
		}
	end
	return profile.Tutorial :: Types.PlayerTutorialState
end

local function buildStateData(tutorial: Types.PlayerTutorialState): Types.TutorialStateData
	local completedCount = 0
	local currentStepId: Types.TutorialStepId? = nil
	local stepsCopy: { [Types.TutorialStepId]: boolean } = {
		FirstCatch = tutorial.Steps.FirstCatch == true,
		FirstGacha = tutorial.Steps.FirstGacha == true,
		FirstEquipAura = tutorial.Steps.FirstEquipAura == true,
	}

	for _, stepId in ipairs(ORDERED_STEPS) do
		if stepsCopy[stepId] then
			completedCount += 1
		elseif currentStepId == nil and not tutorial.Completed and not tutorial.Skipped then
			currentStepId = stepId
		end
	end

	return {
		Steps = stepsCopy,
		CompletedCount = completedCount,
		TotalSteps = #ORDERED_STEPS,
		CurrentStepId = currentStepId,
		Completed = tutorial.Completed == true,
		Skipped = tutorial.Skipped == true,
		RewardClaimed = tutorial.RewardClaimed == true,
		RewardStardust = Config.Tutorial.CompletionRewardStardust,
	}
end

local function emitTutorialUpdated(
	player: Player,
	stateData: Types.TutorialStateData,
	newlyCompletedStepId: Types.TutorialStepId?,
	justCompletedTutorial: boolean,
	stardustRewarded: number
)
	if player.Parent ~= Players then
		return
	end

	local payload: Types.TutorialUpdatedPayload = {
		state = stateData,
		newlyCompletedStepId = newlyCompletedStepId,
		justCompletedTutorial = justCompletedTutorial,
		stardustRewarded = stardustRewarded,
	}
	TutorialUpdatedEvent:FireClient(player, payload)
end

-- ============================================================================
-- Step Completion Logic
-- ============================================================================

local function determineStepForMutation(reason: string, profile: Types.PlayerProfile): Types.TutorialStepId?
	if reason == "CatchComplete" then
		return "FirstCatch"
	elseif reason == "GachaRoll" then
		return "FirstGacha"
	elseif reason == "EquipAura" and profile.EquippedAura ~= nil then
		return "FirstEquipAura"
	end
	return nil
end

local function onProfileMutated(player: Player, reason: string)
	if reason == "TutorialProgress" or reason == "TutorialSkip" then
		return
	end

	local profile = DataStoreManager.GetProfile(player)
	if not profile then
		return
	end

	local targetStep = determineStepForMutation(reason, profile)
	if not targetStep then
		return
	end

	local tutorial = ensureTutorialTable(profile)
	if tutorial.Completed or tutorial.Skipped or tutorial.Steps[targetStep] == true then
		return
	end

	local justCompletedTutorial = false
	local stardustRewarded = 0
	local updatedStateData: Types.TutorialStateData? = nil

	local ok = DataStoreManager.MutateProfile(
		player,
		"TutorialProgress",
		function(liveProfile: Types.PlayerProfile): (boolean, Types.ErrorCode?, string?)
			local liveTutorial = ensureTutorialTable(liveProfile)
			if liveTutorial.Completed or liveTutorial.Skipped or liveTutorial.Steps[targetStep] == true then
				return false, nil, nil
			end

			liveTutorial.Steps[targetStep] = true

			local allDone = liveTutorial.Steps.FirstCatch == true
				and liveTutorial.Steps.FirstGacha == true
				and liveTutorial.Steps.FirstEquipAura == true

			if allDone then
				liveTutorial.Completed = true
				if not liveTutorial.RewardClaimed then
					liveTutorial.RewardClaimed = true
					local reward = Config.Tutorial.CompletionRewardStardust
					liveProfile.Stardust += reward
					liveProfile.Stats.TotalStardustEarned += reward
					stardustRewarded = reward
					justCompletedTutorial = true
				end
			end

			updatedStateData = buildStateData(liveTutorial)
			return true, nil, nil
		end
	)

	if ok and updatedStateData then
		emitTutorialUpdated(player, updatedStateData, targetStep, justCompletedTutorial, stardustRewarded)
	end
end

-- ============================================================================
-- RemoteFunction: GetTutorialState (Domain K1)
-- ============================================================================

GetTutorialStateRemote.OnServerInvoke = function(player: Player): Types.ApiResponse<Types.TutorialStateData>
	if not SecurityGuard.CheckRateLimit(player, "GetTutorialState", RATE_LIMIT_GET_STATE) then
		return SecurityGuard.RateLimitedError()
	end

	if not cooldowns:CheckAndConsume(player.UserId, "GetTutorialState", COOLDOWN_GET_STATE) then
		return ServerUtils.Err("ERR_COOLDOWN_ACTIVE", "Merci de patienter un instant.")
	end

	local profile = DataStoreManager.WaitForProfile(player, 10)
	if not profile then
		return ServerUtils.Err("ERR_PROFILE_NOT_LOADED", "Ton profil est encore en cours de chargement.")
	end

	local tutorial = ensureTutorialTable(profile)
	return ServerUtils.Ok(buildStateData(tutorial))
end

-- ============================================================================
-- RemoteFunction: RequestSkipTutorial (Domain K2)
-- ============================================================================

RequestSkipTutorialRemote.OnServerInvoke = function(player: Player): Types.ApiResponse<Types.TutorialStateData>
	if not SecurityGuard.CheckRateLimit(player, "RequestSkipTutorial", RATE_LIMIT_SKIP) then
		return SecurityGuard.RateLimitedError()
	end

	if not cooldowns:CheckAndConsume(player.UserId, "RequestSkipTutorial", COOLDOWN_SKIP) then
		return ServerUtils.Err("ERR_COOLDOWN_ACTIVE", "Merci de patienter un instant.")
	end

	local resultState: Types.TutorialStateData? = nil
	local alreadyDone = false

	local ok, errCode, errMsg = DataStoreManager.MutateProfile(
		player,
		"TutorialSkip",
		function(profile: Types.PlayerProfile): (boolean, Types.ErrorCode?, string?)
			local tutorial = ensureTutorialTable(profile)
			if tutorial.Completed or tutorial.Skipped then
				alreadyDone = true
				resultState = buildStateData(tutorial)
				return false, nil, nil
			end

			tutorial.Skipped = true
			resultState = buildStateData(tutorial)
			return true, nil, nil
		end
	)

	if alreadyDone and resultState then
		return ServerUtils.Ok(resultState)
	end

	if not ok or not resultState then
		return ServerUtils.Err(errCode or "ERR_INTERNAL", errMsg or "Impossible de passer le tutoriel.")
	end

	emitTutorialUpdated(player, resultState, nil, false, 0)
	return ServerUtils.Ok(resultState)
end

-- ============================================================================
-- Service Registration & Cleanup
-- ============================================================================

local function resetForStudio(player: Player): boolean
	if not RunService:IsStudio() then
		return false
	end

	local resetState: Types.TutorialStateData? = nil
	local ok = DataStoreManager.MutateProfile(
		player,
		"TutorialProgress",
		function(profile: Types.PlayerProfile): (boolean, Types.ErrorCode?, string?)
			local fresh: Types.PlayerTutorialState = {
				Steps = {
					FirstCatch = false,
					FirstGacha = false,
					FirstEquipAura = false,
				},
				Completed = false,
				Skipped = false,
				RewardClaimed = false,
			}
			profile.Tutorial = fresh
			profile.IntroSeen = false
			resetState = buildStateData(fresh)
			return true, nil, nil
		end
	)

	if ok and resetState then
		emitTutorialUpdated(player, resetState, nil, false, 0)
		return true
	end
	return false
end

local api: ServerTypes.TutorialManagerApi = {
	GetState = function(player: Player): Types.TutorialStateData?
		local profile = DataStoreManager.GetProfile(player)
		if not profile then
			return nil
		end
		return buildStateData(ensureTutorialTable(profile))
	end,
	OnProfileMutated = onProfileMutated,
	ResetForStudio = resetForStudio,
}

Services.Register("TutorialManager", api)

Players.PlayerRemoving:Connect(function(player: Player)
	cooldowns:ClearPlayer(player.UserId)
end)
