--!strict
--[[
	ASTREIA - Codex / Star Index Progression Rewards (Server-Side)
	Computes passive luck & mutation bonuses from a player's discovered stars
	(profile.UnlockedAuras) and first-discovery Stardust bonuses.
	100% additive & backwards-compatible with Types.PlayerProfile and NetworkContract.md.
	ServerScriptService.Server.CodexRewards
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Types = require(Shared:WaitForChild("Types"))

export type CodexBonus = {
	DiscoveredCount: number,
	TotalStars: number,
	LuckMultiplier: number,
	MutationBonus: number,
	TierName: string,
}

local FIRST_DISCOVERY_STARDUST_RATIO = 0.50
local MUTATION_MASTERY_SELL_MULTIPLIER = 1.15

local CodexRewards = {}

function CodexRewards.CountDiscoveredStars(profile: Types.PlayerProfile): number
	local count = 0
	for starId, amount in pairs(profile.UnlockedAuras) do
		if amount > 0 and (Config.StarsById :: { [string]: Types.StarConfig })[starId] ~= nil then
			count += 1
		end
	end
	return count
end

function CodexRewards.CountDiscoveredMutations(profile: Types.PlayerProfile): number
	local count = 0
	for mutationId, amount in pairs(profile.DiscoveredMutations) do
		if amount > 0 and (Config.MutationsById :: { [string]: Types.MutationConfig })[mutationId] ~= nil then
			count += 1
		end
	end
	return count
end

function CodexRewards.HasMutationMastery(profile: Types.PlayerProfile): boolean
	return CodexRewards.CountDiscoveredMutations(profile) >= #Config.Mutations
end

function CodexRewards.GetSellValueMultiplier(profile: Types.PlayerProfile): number
	return if CodexRewards.HasMutationMastery(profile) then MUTATION_MASTERY_SELL_MULTIPLIER else 1.0
end

function CodexRewards.GetBonus(profile: Types.PlayerProfile): CodexBonus
	local discovered = CodexRewards.CountDiscoveredStars(profile)
	local total = #Config.Stars
	local milestones = Config.IndexMilestones

	-- Traverse Config.IndexMilestones from highest (Index100) to lowest (Index25)
	for i = #milestones, 1, -1 do
		local milestone = milestones[i]
		if discovered >= milestone.RequiredStars then
			local titleCfg = Config.TitlesById[milestone.RewardTitleId]
			local tierName = if titleCfg then titleCfg.DisplayName else milestone.DisplayName
			return {
				DiscoveredCount = discovered,
				TotalStars = total,
				LuckMultiplier = milestone.LuckMultiplier,
				MutationBonus = milestone.MutationBonus,
				TierName = tierName,
			}
		end
	end

	local defaultTitle = Config.TitlesById.NoviceWatcher
	return {
		DiscoveredCount = discovered,
		TotalStars = total,
		LuckMultiplier = 1.0,
		MutationBonus = 0.0,
		TierName = if defaultTitle then defaultTitle.DisplayName else "Veilleur Débutant",
	}
end

function CodexRewards.GetFirstDiscoveryStardustBonus(starId: Types.StarId): number
	local starCfg = Config.StarsById[starId]
	if not starCfg then
		return 0
	end
	return math.max(5, math.floor(starCfg.BaseStardust * FIRST_DISCOVERY_STARDUST_RATIO + 0.5))
end

function CodexRewards.SyncPlayerAttributes(player: Player, profile: Types.PlayerProfile)
	local bonus = CodexRewards.GetBonus(profile)
	local mutationMastery = CodexRewards.HasMutationMastery(profile)
	player:SetAttribute("CodexDiscoveredCount", bonus.DiscoveredCount)
	player:SetAttribute("CodexLuckMultiplier", bonus.LuckMultiplier)
	player:SetAttribute("CodexTierName", bonus.TierName)
	player:SetAttribute("MutationMasteryUnlocked", mutationMastery)
	player:SetAttribute("CodexSellMultiplier", if mutationMastery then MUTATION_MASTERY_SELL_MULTIPLIER else 1.0)
end

return table.freeze(CodexRewards)
