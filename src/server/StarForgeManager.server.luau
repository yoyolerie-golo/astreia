--!strict
--[[
	ASTREIA - Star Forge Manager (V5 Phase 12)
	Server-authoritative crafting & fusion system:
	  - Star Ascension: sacrifice 5 unlocked, non-trade-locked stars of a rarity
	    (+ Stardust catalyst) to forge 1 guaranteed higher-rarity star with bonus mutation odds.
	  - Temporary Elixirs: distill duplicate stars or pure Stardust into persistent
	    Luck / Speed / Mutation / Twilight boosts stored in profile.ActiveBoosts.
	Exposes GetForgeCatalog & RequestForgeCraft (RemoteFunction) and ForgeCompleted (RemoteEvent).
	ServerScriptService.Server.StarForgeManager
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Types = require(Shared:WaitForChild("Types"))
local Remotes = require(Shared:WaitForChild("Remotes"))

local ServerFolder = assert(script.Parent, "[ASTREIA.StarForgeManager] script.Parent est introuvable.")
local Services = require(ServerFolder:WaitForChild("Services"))
local ServerUtils = require(ServerFolder:WaitForChild("ServerUtils"))
local ServerTypes = require(ServerFolder:WaitForChild("ServerTypes"))
local SecurityGuard = require(ServerFolder:WaitForChild("SecurityGuard"))
local CodexRewards = require(ServerFolder:WaitForChild("CodexRewards"))

-- ============================================================================
-- Dependencies & Remotes
-- ============================================================================

local DataStoreManager: ServerTypes.DataStoreManagerApi = Services.WaitFor("DataStoreManager")

local GetForgeCatalogRemote = Remotes.GetFunction("GetForgeCatalog")
local RequestForgeCraftRemote = Remotes.GetFunction("RequestForgeCraft")
local ForgeCompletedEvent = Remotes.GetEvent("ForgeCompleted")
local ActiveBoostsUpdatedEvent = Remotes.GetEvent("ActiveBoostsUpdated")
local RareDiscoveryAnnouncedEvent = Remotes.GetEvent("RareDiscoveryAnnounced")

-- ============================================================================
-- Constants & Precomputed Star Pools by Rarity
-- ============================================================================

local FORGE_COOLDOWN_SECONDS = 1.0
local RATE_LIMIT_GET_CATALOG = 12
local RATE_LIMIT_CRAFT = 10
local MAX_MUTATION_CHANCE = 0.75
local FORGE_MUTATION_PITY = 5
local IMMEDIATE_SAVE_MIN_RARITY_ORDER = 4 -- Epic, Legendary, Mythic
local STUDIO_TEST_STARDUST_GRANT = 1000

local rng = Random.new()
local cooldowns = ServerUtils.CreateCooldownTracker()

local starsByRarity: { [Types.RarityId]: { Types.StarConfig } } = {}
for _, starCfg in ipairs(Config.Stars) do
	if starCfg.SecretCondition ~= nil then
		continue
	end
	local bucket = starsByRarity[starCfg.Rarity]
	if not bucket then
		bucket = {}
		starsByRarity[starCfg.Rarity] = bucket
	end
	table.insert(bucket, starCfg)
end

-- ============================================================================
-- Helpers
-- ============================================================================

local function getEffectiveMaxInventory(player: Player): number
	local monetization = Services.GetOptional("MonetizationManager") :: ServerTypes.MonetizationManagerApi?
	if monetization then
		return monetization.GetEffectiveMaxInventory(player)
	end
	return Config.Gameplay.MaxInventoryStars
end

local function isEntryLockedInTrade(userId: number, entryId: string): boolean
	local tradeManager = Services.GetOptional("TradeManager") :: ServerTypes.TradeManagerApi?
	if tradeManager then
		return tradeManager.IsEntryLockedInTrade(userId, entryId)
	end
	return false
end

local function rollStarForRarity(targetRarity: Types.RarityId): Types.StarConfig?
	local pool = starsByRarity[targetRarity]
	if not pool or #pool == 0 then
		return nil
	end

	local totalWeight = 0
	for _, starCfg in ipairs(pool) do
		totalWeight += math.max(1, starCfg.Weight)
	end

	local roll = rng:NextNumber(0, totalWeight)
	local acc = 0
	for _, starCfg in ipairs(pool) do
		acc += math.max(1, starCfg.Weight)
		if roll <= acc then
			return starCfg
		end
	end

	return pool[#pool]
end

local function rollForgeMutation(player: Player, profile: Types.PlayerProfile, recipeBonus: number): Types.MutationId?
	local equipStats = Config.GetCombinedEquipmentStats(
		profile.Equipment.EquippedNet,
		profile.Equipment.EquippedLantern
	)
	local codexBonus = CodexRewards.GetBonus(profile).MutationBonus
	local constBonus = CodexRewards.GetConstellationBonus(profile)
	local boostMut = 0.0
	local dailyLogin = Services.GetOptional("DailyLoginManager") :: ServerTypes.DailyLoginManagerApi?
	if dailyLogin then
		boostMut = dailyLogin.GetActiveBoostMultipliers(player).MutationBonus
	end

	local totalBonus = equipStats.MutationBonus + codexBonus + constBonus.MutationBonus + boostMut + math.max(0, recipeBonus)

	for i = #Config.Mutations, 1, -1 do
		local mutCfg = Config.Mutations[i]
		local effectiveChance = math.clamp(mutCfg.Chance * (1 + totalBonus), 0, MAX_MUTATION_CHANCE)
		if rng:NextNumber() < effectiveChance then
			return mutCfg.Id
		end
	end

	return nil
end

local function rollGuaranteedPityMutation(): Types.MutationId
	local totalWeight = 0
	for _, mutCfg in ipairs(Config.Mutations) do
		totalWeight += math.max(0.001, mutCfg.Chance)
	end

	if totalWeight <= 0 or #Config.Mutations == 0 then
		return "Lunar"
	end

	local roll = rng:NextNumber(0, totalWeight)
	local acc = 0
	for _, mutCfg in ipairs(Config.Mutations) do
		acc += math.max(0.001, mutCfg.Chance)
		if roll <= acc then
			return mutCfg.Id
		end
	end

	return Config.Mutations[#Config.Mutations].Id
end

local function upsertBoostEntry(
	profile: Types.PlayerProfile,
	now: number,
	id: string,
	label: string,
	luckMultiplier: number,
	mutationBonus: number,
	speedMultiplier: number,
	durationSeconds: number
): Types.ActiveBoostEntry
	local safeLuck = math.max(1.0, luckMultiplier)
	local safeMut = math.max(0.0, mutationBonus)
	local safeSpeed: number? = if speedMultiplier > 1.0 then math.min(2.5, speedMultiplier) else nil
	local safeDuration = math.max(1, math.floor(durationSeconds))

	local cleanBoosts: { Types.ActiveBoostEntry } = {}
	local mergedEntry: Types.ActiveBoostEntry? = nil

	for _, existing in ipairs(profile.ActiveBoosts) do
		if existing.ExpiresAt > now then
			if existing.Id == id and mergedEntry == nil then
				local nextSpeedNum = math.max(existing.SpeedMultiplier or 1.0, safeSpeed or 1.0)
				local extended: Types.ActiveBoostEntry = {
					Id = id,
					Label = label,
					LuckMultiplier = math.max(existing.LuckMultiplier, safeLuck),
					MutationBonus = math.max(existing.MutationBonus, safeMut),
					ExpiresAt = math.max(existing.ExpiresAt, now) + safeDuration,
					SpeedMultiplier = if nextSpeedNum > 1.0 then nextSpeedNum else nil,
				}
				mergedEntry = extended
				table.insert(cleanBoosts, extended)
			else
				table.insert(cleanBoosts, existing)
			end
		end
	end

	local resultEntry: Types.ActiveBoostEntry
	if mergedEntry ~= nil then
		resultEntry = mergedEntry
	else
		local created: Types.ActiveBoostEntry = {
			Id = id,
			Label = label,
			LuckMultiplier = safeLuck,
			MutationBonus = safeMut,
			ExpiresAt = now + safeDuration,
			SpeedMultiplier = safeSpeed,
		}
		table.insert(cleanBoosts, created)
		resultEntry = created
	end

	profile.ActiveBoosts = cleanBoosts
	return ServerUtils.DeepClone(resultEntry)
end

local function applySpeedWalkBonus(player: Player, speedMultiplier: number)
	local character = player.Character
	if not character then
		return
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if not humanoid then
		return
	end
	local baseWalkSpeed = 16 * (tonumber(player:GetAttribute("ConstellationWalkSpeedMultiplier")) or 1)
	if speedMultiplier > 1.0 then
		local walkFactor = math.min(1.25, 1.0 + (speedMultiplier - 1.0) * 0.45)
		humanoid.WalkSpeed = math.floor(baseWalkSpeed * walkFactor + 0.5)
	else
		humanoid.WalkSpeed = baseWalkSpeed
	end
end

local function selectEntriesToSacrifice(
	userId: number,
	profile: Types.PlayerProfile,
	recipe: Types.ForgeRecipeConfig,
	requestedEntryIds: { string }?,
	autoSelect: boolean
): ({ [string]: boolean }?, number, Types.ErrorCode?, string?)
	local requiredCount = recipe.RequiredStarCount
	if requiredCount <= 0 then
		return {}, 0, nil, nil
	end

	local requiredRarity = recipe.RequiredRarity
	if not requiredRarity then
		return nil, 0, "ERR_INTERNAL", "Configuration de recette invalide."
	end

	-- Index current inventory by EntryId
	local entriesById: { [string]: Types.CaughtStarEntry } = {}
	for _, entry in ipairs(profile.StarInventory) do
		entriesById[entry.EntryId] = entry
	end

	-- Mode 1: explicit list of EntryIds provided by client
	if requestedEntryIds ~= nil and #requestedEntryIds > 0 then
		if #requestedEntryIds ~= requiredCount then
			return nil,
				0,
				"ERR_INSUFFICIENT_STARS",
				string.format("Cette recette nécessite exactement %d étoiles de rareté %s.", requiredCount, requiredRarity)
		end

		local selectedSet: { [string]: boolean } = {}
		for _, entryId in ipairs(requestedEntryIds) do
			if selectedSet[entryId] then
				return nil, 0, "ERR_INVALID_PAYLOAD", "Une même étoile ne peut pas être sacrifiée deux fois."
			end

			local entry = entriesById[entryId]
			if not entry then
				return nil, 0, "ERR_STAR_NOT_FOUND", "Une des étoiles sélectionnées est introuvable dans ton sac."
			end

			if entry.Locked then
				return nil, 0, "ERR_STAR_LOCKED", "Déverrouille d'abord tes étoiles favorites avant de les forger."
			end

			if isEntryLockedInTrade(userId, entryId) then
				return nil, 0, "ERR_TRADE_ITEM_LOCKED", "Une des étoiles sélectionnées est engagée dans un échange."
			end

			local starCfg = Config.StarsById[entry.StarId]
			if not starCfg or starCfg.Rarity ~= requiredRarity then
				return nil,
					0,
					"ERR_INVALID_STAR_RARITY",
					string.format("Toutes les étoiles sacrifiées doivent être de rareté %s.", requiredRarity)
			end

			selectedSet[entryId] = true
		end

		return selectedSet, requiredCount, nil, nil
	end

	-- Mode 2: deterministic auto-selection (prefers non-mutated, lowest value, oldest stars first)
	if not autoSelect then
		return nil,
			0,
			"ERR_INSUFFICIENT_STARS",
			string.format("Sélectionne %d étoiles de rareté %s à sacrifier.", requiredCount, requiredRarity)
	end

	local candidates: { Types.CaughtStarEntry } = {}
	for _, entry in ipairs(profile.StarInventory) do
		if not entry.Locked and not isEntryLockedInTrade(userId, entry.EntryId) then
			local starCfg = Config.StarsById[entry.StarId]
			if starCfg and starCfg.Rarity == requiredRarity then
				table.insert(candidates, entry)
			end
		end
	end

	if #candidates < requiredCount then
		return nil,
			0,
			"ERR_INSUFFICIENT_STARS",
			string.format(
				"Il te faut %d étoiles déverrouillées de rareté %s (%d disponibles).",
				requiredCount,
				requiredRarity,
				#candidates
			)
	end

	table.sort(candidates, function(a: Types.CaughtStarEntry, b: Types.CaughtStarEntry): boolean
		local aHasMut = if a.MutationId ~= nil then 1 else 0
		local bHasMut = if b.MutationId ~= nil then 1 else 0
		if aHasMut ~= bHasMut then
			return aHasMut < bHasMut
		end
		if a.StardustValue ~= b.StardustValue then
			return a.StardustValue < b.StardustValue
		end
		return a.CaughtAt < b.CaughtAt
	end)

	local selectedSet: { [string]: boolean } = {}
	for i = 1, requiredCount do
		selectedSet[candidates[i].EntryId] = true
	end

	return selectedSet, requiredCount, nil, nil
end

-- ============================================================================
-- RemoteFunction L1: GetForgeCatalog
-- ============================================================================

GetForgeCatalogRemote.OnServerInvoke = function(player: Player): Types.ApiResponse<Types.ForgeCatalogData>
	if not SecurityGuard.CheckRateLimit(player, "GetForgeCatalog", RATE_LIMIT_GET_CATALOG) then
		return SecurityGuard.RateLimitedError()
	end

	local profile = DataStoreManager.WaitForProfile(player, 10)
	if not profile then
		return ServerUtils.Err("ERR_PROFILE_NOT_LOADED", "Ton profil stellaire est encore en cours de chargement.")
	end

	local dailyLogin = Services.GetOptional("DailyLoginManager") :: ServerTypes.DailyLoginManagerApi?
	local summary: ServerTypes.ActiveBoostSummary = if dailyLogin
		then dailyLogin.GetActiveBoostMultipliers(player)
		else {
			LuckMultiplier = 1.0,
			MutationBonus = 0.0,
			SpeedMultiplier = 1.0,
			LatestExpiresAt = 0,
			ActiveBoosts = {},
		}

	local totalForges = profile.Stats.TotalForges or 0
	local data: Types.ForgeCatalogData = {
		Recipes = Config.ForgeRecipes,
		TotalForges = totalForges,
		ActiveBoosts = summary.ActiveBoosts,
		CombinedLuckMultiplier = summary.LuckMultiplier,
		CombinedMutationBonus = summary.MutationBonus,
		CombinedSpeedMultiplier = summary.SpeedMultiplier,
		PityThreshold = FORGE_MUTATION_PITY,
		ForgesUntilGuaranteedMutation = FORGE_MUTATION_PITY - (totalForges % FORGE_MUTATION_PITY),
	}

	return ServerUtils.Ok(data)
end

-- ============================================================================
-- RemoteFunction L2: RequestForgeCraft
-- ============================================================================

RequestForgeCraftRemote.OnServerInvoke = function(
	player: Player,
	rawPayload: any
): Types.ApiResponse<Types.ForgeCraftResultData>
	if not SecurityGuard.CheckRateLimit(player, "RequestForgeCraft", RATE_LIMIT_CRAFT) then
		return SecurityGuard.RateLimitedError()
	end

	local payload = SecurityGuard.ValidateTable(rawPayload)
	if not payload then
		return ServerUtils.Err("ERR_INVALID_PAYLOAD", "Requête de forge invalide.")
	end

	local rawRecipeId = SecurityGuard.ValidateString(payload.recipeId, 1, 48)
	if not rawRecipeId then
		return ServerUtils.Err("ERR_INVALID_RECIPE", "Identifiant de recette de forge invalide.")
	end

	local recipe = Config.ForgeRecipesById[rawRecipeId :: Types.ForgeRecipeId]
	if not recipe then
		return ServerUtils.Err("ERR_INVALID_RECIPE", "Recette de forge inconnue.")
	end

	local autoSelect = payload.autoSelect == true
	local requestedEntryIds: { string }? = nil

	if payload.sacrificedEntryIds ~= nil then
		local validIds = SecurityGuard.ValidateStringArray(payload.sacrificedEntryIds, 20, 64)
		if not validIds then
			return ServerUtils.Err("ERR_INVALID_PAYLOAD", "Liste d'étoiles à sacrifier invalide.")
		end
		requestedEntryIds = validIds
	end

	local userId = player.UserId
	if not cooldowns:CheckAndConsume(userId, "ForgeCraft", FORGE_COOLDOWN_SECONDS) then
		return ServerUtils.Err("ERR_COOLDOWN_ACTIVE", "La Forge Stellaire refroidit un instant, réessaie.")
	end

	local previousDiscoveredCount = 0
	local sacrificedCount = 0
	local newStardustTotal = 0
	local totalForges = 0
	local forgedEntry: Types.CaughtStarEntry? = nil
	local isNewDiscovery = false
	local grantedBoost: Types.ActiveBoostEntry? = nil
	local forgedRarityOrder = 0
	local forgedStarCfg: Types.StarConfig? = nil
	local triggeredMutationPity = false

	local ok, errCode, errMsg = DataStoreManager.MutateProfile(
		player,
		"ForgeCraft",
		function(profile: Types.PlayerProfile): (boolean, Types.ErrorCode?, string?)
			triggeredMutationPity = false

			if profile.Stardust < recipe.StardustCost then
				return false,
					"ERR_INSUFFICIENT_STARDUST",
					string.format("Il te faut %d Stardust pour activer cette recette.", recipe.StardustCost)
			end

			local selectedSet, countToRemove, selectErrCode, selectErrMsg =
				selectEntriesToSacrifice(userId, profile, recipe, requestedEntryIds, autoSelect)
			if not selectedSet then
				return false, selectErrCode or "ERR_INSUFFICIENT_STARS", selectErrMsg
			end

			-- Check inventory capacity for Ascension (sacrificing N stars and adding 1)
			if recipe.Category == "Ascension" then
				local maxSlots = getEffectiveMaxInventory(player)
				local projectedSize = #profile.StarInventory - countToRemove + 1
				if projectedSize > maxSlots then
					return false,
						"ERR_INVENTORY_FULL",
						"Ton sac d'étoiles est plein ! Libère de la place avant de forger."
				end
			end

			-- Pre-roll & pre-build all outputs BEFORE any mutation so any failure leaves profile strictly untouched
			local rolledStar: Types.StarConfig? = nil
			local rolledMutation: Types.MutationId? = nil
			local preparedEntry: Types.CaughtStarEntry? = nil
			local preparedRarityCfg: Types.RarityConfig? = nil
			local nextTotalForges = (profile.Stats.TotalForges or 0) + 1

			if recipe.Category == "Ascension" then
				local targetRarity = recipe.OutputRarity
				if not targetRarity then
					return false, "ERR_INTERNAL", "Rareté de sortie manquante pour cette recette."
				end
				rolledStar = rollStarForRarity(targetRarity)
				if not rolledStar then
					return false, "ERR_INTERNAL", "Aucune étoile configurée pour cette rareté."
				end
				rolledMutation = rollForgeMutation(player, profile, recipe.MutationRollBonus or 0)
				if rolledMutation == nil and (nextTotalForges % FORGE_MUTATION_PITY == 0) then
					rolledMutation = rollGuaranteedPityMutation()
					triggeredMutationPity = true
				end

				local starCfg = rolledStar
				preparedRarityCfg = Config.RaritiesById[starCfg.Rarity]
				local stardustValue = Config.CalculateStarStardustValue(starCfg.Id, rolledMutation, false)
				preparedEntry = {
					EntryId = ServerUtils.GenerateId(),
					StarId = starCfg.Id,
					MutationId = rolledMutation,
					StardustValue = stardustValue,
					CaughtAt = os.time(),
					Locked = false,
				}
			elseif recipe.Category == "Elixir" then
				if
					not recipe.BoostId
					or not recipe.BoostLabel
					or not recipe.BoostDurationSeconds
					or recipe.BoostDurationSeconds <= 0
				then
					return false, "ERR_INTERNAL", "Configuration d'élixir incomplète."
				end
			else
				return false, "ERR_INVALID_RECIPE", "Catégorie de recette inconnue."
			end

			-- Pre-build remaining inventory and assert exact sacrificed count before mutating anything
			local remainingInventory: { Types.CaughtStarEntry }? = nil
			if countToRemove > 0 then
				local remaining: { Types.CaughtStarEntry } = {}
				local removedCount = 0
				for _, entry in ipairs(profile.StarInventory) do
					if selectedSet[entry.EntryId] then
						removedCount += 1
					else
						table.insert(remaining, entry)
					end
				end
				if removedCount ~= countToRemove then
					return false,
						"ERR_STAR_NOT_FOUND",
						"Certaines étoiles sélectionnées ne sont plus disponibles dans ton sac."
				end
				remainingInventory = remaining
			end

			previousDiscoveredCount = CodexRewards.CountDiscoveredStars(profile)

			-- Atomic profile commit (all checks & pre-builds succeeded)
			profile.Stardust -= recipe.StardustCost
			newStardustTotal = profile.Stardust

			if remainingInventory ~= nil then
				profile.StarInventory = remainingInventory
				sacrificedCount = countToRemove
			end

			if recipe.Category == "Ascension" and rolledStar ~= nil and preparedEntry ~= nil then
				local starCfg = rolledStar
				table.insert(profile.StarInventory, preparedEntry)

				local prevCount = profile.UnlockedAuras[starCfg.Id] or 0
				isNewDiscovery = prevCount == 0
				profile.UnlockedAuras[starCfg.Id] = prevCount + 1

				if rolledMutation ~= nil then
					profile.DiscoveredMutations[rolledMutation] = (profile.DiscoveredMutations[rolledMutation] or 0) + 1
				end

				if preparedRarityCfg then
					forgedRarityOrder = preparedRarityCfg.Order
					if preparedRarityCfg.Order > profile.Stats.BestRarityOrder then
						profile.Stats.BestRarityOrder = preparedRarityCfg.Order
					end
				end

				forgedEntry = ServerUtils.DeepClone(preparedEntry)
				forgedStarCfg = starCfg
			elseif recipe.Category == "Elixir" then
				grantedBoost = upsertBoostEntry(
					profile,
					os.time(),
					recipe.BoostId :: string,
					recipe.BoostLabel :: string,
					recipe.BoostLuckMultiplier or 1.0,
					recipe.BoostMutationBonus or 0.0,
					recipe.BoostSpeedMultiplier or 1.0,
					recipe.BoostDurationSeconds :: number
				)
			end

			totalForges = nextTotalForges
			profile.Stats.TotalForges = totalForges
			return true, nil, nil
		end
	)

	if not ok then
		return ServerUtils.Err(errCode or "ERR_INTERNAL", errMsg or "Échec de la Forge Stellaire.")
	end

	-- Post-commit side effects
	if grantedBoost ~= nil then
		local dailyLogin = Services.GetOptional("DailyLoginManager") :: ServerTypes.DailyLoginManagerApi?
		if dailyLogin then
			local summary = dailyLogin.GetActiveBoostMultipliers(player)
			applySpeedWalkBonus(player, summary.SpeedMultiplier)
			local boostPayload: Types.ActiveBoostsUpdatedPayload = {
				activeBoosts = summary.ActiveBoosts,
				combinedLuckMultiplier = summary.LuckMultiplier,
				combinedMutationBonus = summary.MutationBonus,
				combinedSpeedMultiplier = summary.SpeedMultiplier,
			}
			ActiveBoostsUpdatedEvent:FireClient(player, boostPayload)
		end
	end

	if forgedEntry ~= nil and forgedStarCfg ~= nil then
		local progressionManager = Services.GetOptional("ProgressionManager") :: ServerTypes.ProgressionManagerApi?
		if progressionManager then
			progressionManager.NotifyPossibleIndexUnlock(player, previousDiscoveredCount)
		end

		-- Immediate DataStore flush on high-rarity Ascensions (Epic+) for strict anti-duplication
		if forgedRarityOrder >= IMMEDIATE_SAVE_MIN_RARITY_ORDER then
			local forgedStarId = forgedStarCfg.Id
			local forgedRarity = forgedStarCfg.Rarity
			local recipeId = recipe.Id
			task.spawn(function()
				local saved = DataStoreManager.SavePlayerNow(player)
				if not saved then
					warn(string.format(
						"[ASTREIA.StarForgeManager] SAVE_DEFERRED | player=%s(%d) | recipe=%s | star=%s (%s) | Profil conserve Dirty=true dans la file retry DataStoreManager.",
						player.Name,
						userId,
						recipeId,
						forgedStarId,
						forgedRarity
					))
				end
			end)
		end

		local rarityCfg = Config.RaritiesById[forgedStarCfg.Rarity]
		if (rarityCfg and rarityCfg.AnnounceGlobally) or forgedEntry.MutationId == "Celestial" then
			local announcement: Types.RareDiscoveryPayload = {
				userId = userId,
				displayName = if player.DisplayName ~= "" then player.DisplayName else player.Name,
				starId = forgedStarCfg.Id,
				rarity = forgedStarCfg.Rarity,
				mutationId = forgedEntry.MutationId,
				source = "Gacha",
			}
			RareDiscoveryAnnouncedEvent:FireAllClients(announcement)

			local socialManager = Services.GetOptional("SocialManager") :: ServerTypes.SocialManagerApi?
			if socialManager then
				socialManager.AnnounceDrop(player, forgedStarCfg.Id, forgedEntry.MutationId, "Gacha")
			end
		end
	end

	local completedPayload: Types.ForgeCompletedPayload = {
		recipeId = recipe.Id,
		category = recipe.Category,
		displayName = recipe.DisplayName,
		forgedEntry = forgedEntry,
		isNewDiscovery = isNewDiscovery,
		grantedBoost = grantedBoost,
		totalForges = totalForges,
		triggeredMutationPity = triggeredMutationPity,
	}
	ForgeCompletedEvent:FireClient(player, completedPayload)

	if RunService:IsStudio() then
		print(string.format(
			"[ASTREIA.StarForgeManager] %s a forgé '%s' (sacrifiées=%d, -%d Stardust, TotalForges=%d, pityMut=%s).",
			player.Name,
			recipe.Id,
			sacrificedCount,
			recipe.StardustCost,
			totalForges,
			tostring(triggeredMutationPity)
		))
	end

	local result: Types.ForgeCraftResultData = {
		recipeId = recipe.Id,
		category = recipe.Category,
		stardustSpent = recipe.StardustCost,
		newStardustTotal = newStardustTotal,
		sacrificedCount = sacrificedCount,
		forgedEntry = forgedEntry,
		isNewDiscovery = isNewDiscovery,
		grantedBoost = grantedBoost,
		totalForges = totalForges,
		triggeredMutationPity = triggeredMutationPity,
	}

	return ServerUtils.Ok(result)
end

-- ============================================================================
-- Service Registration & Cleanup
-- ============================================================================

Players.PlayerRemoving:Connect(function(player: Player)
	cooldowns:ClearPlayer(player.UserId)
end)

local function getTotalForges(player: Player): number
	local profile = DataStoreManager.GetProfile(player)
	if not profile then
		return 0
	end
	return profile.Stats.TotalForges or 0
end

local function grantTestSuppliesForStudio(player: Player): boolean
	if not RunService:IsStudio() then
		return false
	end

	if player.Parent ~= Players then
		return false
	end

	local profile = DataStoreManager.WaitForProfile(player, 5)
	if not profile then
		return false
	end

	local addedStars = 0
	local newStardust = 0

	local ok = DataStoreManager.MutateProfile(
		player,
		"StudioForgeSupplies",
		function(mutableProfile: Types.PlayerProfile): (boolean, Types.ErrorCode?, string?)
			mutableProfile.Stardust += STUDIO_TEST_STARDUST_GRANT
			mutableProfile.Stats.TotalStardustEarned += STUDIO_TEST_STARDUST_GRANT
			newStardust = mutableProfile.Stardust

			local maxSlots = getEffectiveMaxInventory(player)
			local now = os.time()
			local supplies: { { starId: Types.StarId, count: number } } = {
				{ starId = "DawnSpark", count = 5 },
				{ starId = "VesperaTear", count = 5 },
			}

			addedStars = 0
			for _, batch in ipairs(supplies) do
				local starCfg = Config.StarsById[batch.starId]
				if starCfg then
					local rarityCfg = Config.RaritiesById[starCfg.Rarity]
					local stardustValue = Config.CalculateStarStardustValue(starCfg.Id, nil, false)
					for _ = 1, batch.count do
						if #mutableProfile.StarInventory >= maxSlots then
							break
						end
						local entry: Types.CaughtStarEntry = {
							EntryId = ServerUtils.GenerateId(),
							StarId = starCfg.Id,
							MutationId = nil,
							StardustValue = stardustValue,
							CaughtAt = now,
							Locked = false,
						}
						table.insert(mutableProfile.StarInventory, entry)
						mutableProfile.UnlockedAuras[starCfg.Id] = (mutableProfile.UnlockedAuras[starCfg.Id] or 0) + 1
						if rarityCfg and rarityCfg.Order > mutableProfile.Stats.BestRarityOrder then
							mutableProfile.Stats.BestRarityOrder = rarityCfg.Order
						end
						addedStars += 1
					end
				end
			end

			return true, nil, nil
		end
	)

	if ok then
		print(string.format(
			"[ASTREIA.StarForgeManager] Kit Studio accordé à %s : +%d Stardust (total=%d) + %d étoiles déverrouillées (5x DawnSpark, 5x VesperaTear max).",
			player.Name,
			STUDIO_TEST_STARDUST_GRANT,
			newStardust,
			addedStars
		))
	end

	return ok
end

local api: ServerTypes.StarForgeManagerApi = {
	GetTotalForges = getTotalForges,
	GrantTestSuppliesForStudio = grantTestSuppliesForStudio,
}

Services.Register("StarForgeManager", api)
print(string.format("[ASTREIA.StarForgeManager] Prêt (%d recettes chargées).", #Config.ForgeRecipes))
