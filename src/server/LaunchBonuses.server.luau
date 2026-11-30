--!strict
--[[
	ASTREIA - Roblox Group Perks & Launch Week Bonuses (V3 Phase 8)
	Replicates Launch Week attributes on Workspace, checks Roblox group
	membership per player (with one-time +500 Stardust welcome bonus persisted
	in profile.GroupWelcomeClaimed), and exposes LaunchBonusesApi to server
	services for group luck and launch event Stardust multipliers.
	ServerScriptService.Server.LaunchBonuses
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Types = require(Shared:WaitForChild("Types"))

local ServerFolder = assert(script.Parent, "[ASTREIA.LaunchBonuses] script.Parent est introuvable.")
local Services = require(ServerFolder:WaitForChild("Services"))
local ServerTypes = require(ServerFolder:WaitForChild("ServerTypes"))

-- ============================================================================
-- Dependencies
-- ============================================================================

local DataStoreManager: ServerTypes.DataStoreManagerApi = Services.WaitFor("DataStoreManager")

-- ============================================================================
-- Constants & State
-- ============================================================================

local PROFILE_WAIT_TIMEOUT_SECONDS = 15

local groupMembershipByUser: { [number]: boolean } = {}

-- ============================================================================
-- Replicated Workspace Launch Event Attributes
-- ============================================================================

local function getLaunchStardustMultiplier(): number
	if Config.Launch.LaunchEventActive then
		return Config.Launch.LaunchEventStardustMultiplier
	end
	return 1.0
end

workspace:SetAttribute("LaunchEventActive", Config.Launch.LaunchEventActive)
workspace:SetAttribute("LaunchEventStardustMultiplier", getLaunchStardustMultiplier())
workspace:SetAttribute("LaunchEventLabel", Config.Launch.LaunchEventLabel)

-- ============================================================================
-- Group Membership & One-Time Welcome Bonus
-- ============================================================================

local function isGroupMember(player: Player): boolean
	return groupMembershipByUser[player.UserId] == true
end

local function getGroupLuckMultiplier(player: Player): number
	if isGroupMember(player) then
		return Config.Launch.GroupMemberLuckMultiplier
	end
	return 1.0
end

local function checkPlayerGroupMembership(player: Player): boolean
	local groupId = Config.Launch.RobloxGroupId
	if groupId <= 0 then
		return false
	end

	local ok, result = pcall(player.IsInGroup, player, groupId)
	if not ok then
		warn(string.format(
			"[ASTREIA.LaunchBonuses] Echec verification groupe (%d) pour %s: %s",
			groupId,
			player.Name,
			tostring(result)
		))
		return false
	end

	return result == true
end

local function initializePlayer(player: Player)
	local userId = player.UserId

	-- Initialize attributes immediately with safe defaults before async group check
	player:SetAttribute("IsGroupMember", false)
	player:SetAttribute("GroupLuckMultiplier", 1.0)

	local member = checkPlayerGroupMembership(player)
	if player.Parent ~= Players then
		return
	end

	groupMembershipByUser[userId] = member
	player:SetAttribute("IsGroupMember", member)
	player:SetAttribute("GroupLuckMultiplier", if member then Config.Launch.GroupMemberLuckMultiplier else 1.0)

	if not member then
		return
	end

	local profile = DataStoreManager.WaitForProfile(player, PROFILE_WAIT_TIMEOUT_SECONDS)
	if not profile or player.Parent ~= Players then
		return
	end

	if profile.GroupWelcomeClaimed == true then
		return
	end

	local welcomeBonus = Config.Launch.GroupWelcomeStardust
	if welcomeBonus <= 0 then
		return
	end

	DataStoreManager.MutateProfile(
		player,
		"GroupWelcomeBonus",
		function(p: Types.PlayerProfile): (boolean, Types.ErrorCode?, string?)
			if p.GroupWelcomeClaimed == true then
				return false, nil, nil
			end

			p.GroupWelcomeClaimed = true
			p.Stardust += welcomeBonus
			p.Stats.TotalStardustEarned += welcomeBonus
			return true, nil, nil
		end
	)
end

-- ============================================================================
-- Service Registration (ServerTypes.LaunchBonusesApi)
-- ============================================================================

local api: ServerTypes.LaunchBonusesApi = {
	GetGroupLuckMultiplier = getGroupLuckMultiplier,
	GetLaunchStardustMultiplier = getLaunchStardustMultiplier,
	IsGroupMember = isGroupMember,
}

Services.Register("LaunchBonuses", api)

-- ============================================================================
-- Player Lifecycle
-- ============================================================================

Players.PlayerAdded:Connect(function(player: Player)
	task.spawn(initializePlayer, player)
end)

Players.PlayerRemoving:Connect(function(player: Player)
	groupMembershipByUser[player.UserId] = nil
end)

for _, existingPlayer in ipairs(Players:GetPlayers()) do
	task.spawn(initializePlayer, existingPlayer)
end
