--!strict
--[[
	ASTREIA - Production & Studio Admin Commands (TikTok Showcase & Live Ops - V3 Phase 9)
	Strictly locked to:
	  1. RunService:IsStudio() == true, OR
	  2. Place creator (game.CreatorType == Enum.CreatorType.User and player.UserId == game.CreatorId), OR
	  3. UserId listed in Config.AdminUserIds.

	Commands (/ and ! aliases, zero conflict with StudioDevCommands):
	  /adminweather <TwilightCalm|MeteorShower|AuroraBorealis|BloodMoon> [durationSeconds]
	  /admindrop [StarId=AstreiaHeart] [MutationId=Celestial|none] [source=Gacha|Catch]
	  /adminstardust <1..10000000>
	  /admincomet [SanctuaryIsle|WhisperingAtoll|CelestialSpire]
	  /adminburst [count=8]
	  /adminboost [luckMult=2.0] [durationSeconds=300]
	  /admintp <SanctuaryIsle|WhisperingAtoll|CelestialSpire>
	  /adminperf
	  /adminritual [amount|trigger]
	  /admingoldenhour [durationSeconds=900]
	  /testv3 [all|trade|mythic|daily|tutorial] (Studio uniquement : test rapide V3/V4)
	  /testv5 [all|forge|afk|ritual|badge] (Studio uniquement : test rapide V5)
	ServerScriptService.Server.AdminCommands
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TextChatService = game:GetService("TextChatService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Types = require(Shared:WaitForChild("Types"))
local Remotes = require(Shared:WaitForChild("Remotes"))

local ServerFolder = assert(script.Parent, "[ASTREIA.AdminCommands] script.Parent est introuvable.")
local Services = require(ServerFolder:WaitForChild("Services"))
local ServerUtils = require(ServerFolder:WaitForChild("ServerUtils"))
local ServerTypes = require(ServerFolder:WaitForChild("ServerTypes"))
local CodexRewards = require(ServerFolder:WaitForChild("CodexRewards"))
local SecurityGuard = require(ServerFolder:WaitForChild("SecurityGuard"))

-- ============================================================================
-- Dependencies & Remotes
-- ============================================================================

local DataStoreManager: ServerTypes.DataStoreManagerApi = Services.WaitFor("DataStoreManager")
local StarSpawner: ServerTypes.StarSpawnerApi = Services.WaitFor("StarSpawner")
local WeatherSystem: ServerTypes.WeatherSystemApi = Services.WaitFor("WeatherSystem")

local RareDiscoveryAnnouncedRemote = Remotes.GetEvent("RareDiscoveryAnnounced")

-- ============================================================================
-- Constants & Lookup Tables
-- ============================================================================

local DEDUP_WINDOW_SECONDS = 0.2
local ADMIN_RATE_LIMIT_PER_WINDOW = 15

local MIN_STARDUST_GRANT = 1
local MAX_STARDUST_GRANT = 10_000_000

local MIN_WEATHER_DURATION = 10
local MAX_WEATHER_DURATION = 3600

local DEFAULT_BURST_COUNT = 8
local MIN_BURST_COUNT = 1
local MAX_BURST_COUNT = 12

local DEFAULT_BOOST_LUCK = 2.0
local MIN_BOOST_LUCK = 1.05
local MAX_BOOST_LUCK = 20.0
local DEFAULT_BOOST_DURATION = 300
local MIN_BOOST_DURATION = 10
local MAX_BOOST_DURATION = 86400

local weatherLookupByLower: { [string]: Types.WeatherId } = {}
for _, weatherCfg in ipairs(Config.Weathers) do
	weatherLookupByLower[string.lower(weatherCfg.Id)] = weatherCfg.Id
end

local islandLookupByLower: { [string]: Types.IslandId } = {}
for _, islandCfg in ipairs(Config.Islands) do
	islandLookupByLower[string.lower(islandCfg.Id)] = islandCfg.Id
end

local starLookupByLower: { [string]: Types.StarId } = {}
for _, starCfg in ipairs(Config.Stars) do
	starLookupByLower[string.lower(starCfg.Id)] = starCfg.Id
end

local mutationLookupByLower: { [string]: Types.MutationId } = {}
for _, mutationCfg in ipairs(Config.Mutations) do
	mutationLookupByLower[string.lower(mutationCfg.Id)] = mutationCfg.Id
end

local ADMIN_COMMAND_NAMES: { [string]: boolean } = {
	adminweather = true,
	admindrop = true,
	adminstardust = true,
	admincomet = true,
	adminburst = true,
	adminboost = true,
	admintp = true,
	adminperf = true,
	adminritual = true,
	admingoldenhour = true,
	testv3 = true,
	testv5 = true,
}

local hookedUsers: { [number]: boolean } = {}
local lastCommandAt: { [number]: number } = {}

-- ============================================================================
-- Strict Access Control & Parsing Helpers
-- ============================================================================

local function isAuthorizedAdmin(player: Player): boolean
	if RunService:IsStudio() then
		return true
	end

	if game.CreatorType == Enum.CreatorType.User and player.UserId == game.CreatorId then
		return true
	end

	if table.find(Config.AdminUserIds, player.UserId) ~= nil then
		return true
	end

	return false
end

local function tokenize(message: string): { string }
	local tokens: { string } = {}
	for token in string.gmatch(message, "%S+") do
		table.insert(tokens, token)
	end
	return tokens
end

local function formatUptime(totalSeconds: number): string
	local secs = math.max(0, math.floor(totalSeconds))
	local hours = secs // 3600
	local minutes = (secs % 3600) // 60
	local remSecs = secs % 60
	return string.format("%02dh %02dm %02ds", hours, minutes, remSecs)
end

-- ============================================================================
-- Command Handlers
-- ============================================================================

local function handleAdminWeather(player: Player, rawWeather: string?, rawDuration: string?)
	if not rawWeather or #rawWeather == 0 then
		warn("[ASTREIA.AdminCommands] Usage : /adminweather <TwilightCalm|MeteorShower|AuroraBorealis|BloodMoon> [durationSeconds]")
		return
	end

	local weatherId = weatherLookupByLower[string.lower(rawWeather)]
	if not weatherId then
		warn(string.format(
			"[ASTREIA.AdminCommands] Météo inconnue '%s'. Valeurs valides : TwilightCalm, MeteorShower, AuroraBorealis, BloodMoon.",
			rawWeather
		))
		return
	end

	local durationSeconds: number? = nil
	if rawDuration and #rawDuration > 0 then
		local parsed = tonumber(rawDuration)
		if parsed == nil or not ServerUtils.IsFiniteNumber(parsed) then
			warn("[ASTREIA.AdminCommands] Durée invalide pour /adminweather (attendu : nombre de secondes).")
			return
		end
		durationSeconds = math.clamp(math.floor(parsed), MIN_WEATHER_DURATION, MAX_WEATHER_DURATION)
	end

	local ok = WeatherSystem.ForceWeather(weatherId, durationSeconds)
	if ok then
		print(string.format(
			"[ASTREIA.AdminCommands] %s (%d) a forcé la météo '%s' (durée=%s).",
			player.Name,
			player.UserId,
			weatherId,
			if durationSeconds ~= nil then tostring(durationSeconds) .. "s" else "défaut"
		))
	else
		warn(string.format("[ASTREIA.AdminCommands] Échec /adminweather pour '%s'.", weatherId))
	end
end

local function handleAdminDrop(
	player: Player,
	rawStarId: string?,
	rawMutationId: string?,
	rawSource: string?
)
	local targetStarId: Types.StarId = "AstreiaHeart"
	if rawStarId and #rawStarId > 0 then
		local matchedStar = starLookupByLower[string.lower(rawStarId)]
		if not matchedStar then
			warn(string.format("[ASTREIA.AdminCommands] StarId inconnu '%s' pour /admindrop.", rawStarId))
			return
		end
		targetStarId = matchedStar
	end

	local targetMutationId: Types.MutationId? = "Celestial"
	if rawMutationId and #rawMutationId > 0 then
		local lowerMut = string.lower(rawMutationId)
		if lowerMut == "none" or lowerMut == "nil" then
			targetMutationId = nil
		else
			local matchedMut = mutationLookupByLower[lowerMut]
			if not matchedMut then
				warn(string.format(
					"[ASTREIA.AdminCommands] MutationId inconnue '%s'. Valeurs valides : Lunar, Astral, Prismatic, Celestial, none.",
					rawMutationId
				))
				return
			end
			targetMutationId = matchedMut
		end
	end

	local targetSource: "Gacha" | "Catch" = "Gacha"
	if rawSource and #rawSource > 0 then
		local lowerSource = string.lower(rawSource)
		if lowerSource == "gacha" then
			targetSource = "Gacha"
		elseif lowerSource == "catch" then
			targetSource = "Catch"
		else
			warn(string.format("[ASTREIA.AdminCommands] Source inconnue '%s'. Valeurs valides : Gacha, Catch.", rawSource))
			return
		end
	end

	local starCfg = Config.StarsById[targetStarId]
	if not starCfg then
		warn(string.format("[ASTREIA.AdminCommands] Configuration introuvable pour '%s'.", targetStarId))
		return
	end

	local rarityCfg = Config.RaritiesById[starCfg.Rarity]
	local previousDiscoveredCount = 0
	local addedToInventory = false

	local ok, errCode, errMsg = DataStoreManager.MutateProfile(
		player,
		"AdminDrop",
		function(profile: Types.PlayerProfile): (boolean, Types.ErrorCode?, string?)
			previousDiscoveredCount = CodexRewards.CountDiscoveredStars(profile)

			profile.UnlockedAuras[starCfg.Id] = (profile.UnlockedAuras[starCfg.Id] or 0) + 1
			if targetMutationId ~= nil then
				profile.DiscoveredMutations[targetMutationId] = (profile.DiscoveredMutations[targetMutationId] or 0) + 1
			end

			if rarityCfg and rarityCfg.Order > profile.Stats.BestRarityOrder then
				profile.Stats.BestRarityOrder = rarityCfg.Order
			end

			local monetization = Services.GetOptional("MonetizationManager") :: ServerTypes.MonetizationManagerApi?
			local maxInventory = if monetization
				then monetization.GetEffectiveMaxInventory(player)
				else Config.Gameplay.MaxInventoryStars

			if #profile.StarInventory < maxInventory then
				local entry: Types.CaughtStarEntry = {
					EntryId = ServerUtils.GenerateId(),
					StarId = starCfg.Id,
					MutationId = targetMutationId,
					StardustValue = Config.CalculateStarStardustValue(starCfg.Id, targetMutationId, false),
					CaughtAt = os.time(),
					Locked = false,
				}
				table.insert(profile.StarInventory, entry)
				addedToInventory = true
			end

			return true, nil, nil
		end
	)

	if not ok then
		warn(string.format(
			"[ASTREIA.AdminCommands] Échec /admindrop pour %s (%s): %s",
			player.Name,
			tostring(errCode),
			tostring(errMsg)
		))
		return
	end

	local progressionManager = Services.GetOptional("ProgressionManager") :: ServerTypes.ProgressionManagerApi?
	if progressionManager then
		progressionManager.NotifyPossibleIndexUnlock(player, previousDiscoveredCount)
	end

	local rarePayload: Types.RareDiscoveryPayload = {
		userId = player.UserId,
		displayName = if player.DisplayName ~= "" then player.DisplayName else player.Name,
		starId = starCfg.Id,
		rarity = starCfg.Rarity,
		mutationId = targetMutationId,
		source = targetSource,
	}
	RareDiscoveryAnnouncedRemote:FireAllClients(rarePayload)

	local socialManager = Services.GetOptional("SocialManager") :: ServerTypes.SocialManagerApi?
	if socialManager then
		socialManager.AnnounceDrop(player, starCfg.Id, targetMutationId, targetSource)
	end

	print(string.format(
		"[ASTREIA.AdminCommands] %s (%d) a déclenché /admindrop : star=%s | mutation=%s | source=%s | addedToBag=%s.",
		player.Name,
		player.UserId,
		starCfg.Id,
		if targetMutationId ~= nil then targetMutationId else "none",
		targetSource,
		tostring(addedToInventory)
	))
end

local function handleAdminStardust(player: Player, rawAmount: string?)
	local parsed = if rawAmount then tonumber(rawAmount) else nil
	if parsed == nil or not ServerUtils.IsFiniteNumber(parsed) then
		warn("[ASTREIA.AdminCommands] Usage : /adminstardust <1..10000000>")
		return
	end

	local amount = math.clamp(math.floor(parsed), MIN_STARDUST_GRANT, MAX_STARDUST_GRANT)
	local newTotal = 0

	local ok, errCode, errMsg = DataStoreManager.MutateProfile(
		player,
		"AdminGrant",
		function(profile: Types.PlayerProfile): (boolean, Types.ErrorCode?, string?)
			profile.Stardust += amount
			profile.Stats.TotalStardustEarned += amount
			newTotal = profile.Stardust
			return true, nil, nil
		end
	)

	if ok then
		print(string.format(
			"[ASTREIA.AdminCommands] +%d Stardust accordés à %s (%d) (Total: %d).",
			amount,
			player.Name,
			player.UserId,
			newTotal
		))
	else
		warn(string.format(
			"[ASTREIA.AdminCommands] Échec /adminstardust pour %s (%s): %s",
			player.Name,
			tostring(errCode),
			tostring(errMsg)
		))
	end
end

local function handleAdminComet(player: Player, rawIslandId: string?)
	local targetIslandId: Types.IslandId? = nil
	if rawIslandId and #rawIslandId > 0 then
		local matched = islandLookupByLower[string.lower(rawIslandId)]
		if not matched then
			warn(string.format(
				"[ASTREIA.AdminCommands] Île inconnue '%s'. Valeurs valides : SanctuaryIsle, WhisperingAtoll, CelestialSpire.",
				rawIslandId
			))
			return
		end
		targetIslandId = matched
	end

	local cometEvent = Services.GetOptional("CometEvent") :: ServerTypes.CometEventApi?
	if not cometEvent then
		warn("[ASTREIA.AdminCommands] CometEvent indisponible.")
		return
	end

	local spawned = cometEvent.SpawnComet(targetIslandId)
	if spawned then
		print(string.format(
			"[ASTREIA.AdminCommands] %s (%d) a invoqué une Comète d'Astreia (île=%s).",
			player.Name,
			player.UserId,
			if targetIslandId ~= nil then targetIslandId else "aléatoire"
		))
	else
		warn("[ASTREIA.AdminCommands] Impossible d'invoquer la comète (une comète est peut-être déjà active).")
	end
end

local function handleAdminBurst(player: Player, rawCount: string?)
	local count = DEFAULT_BURST_COUNT
	if rawCount and #rawCount > 0 then
		local parsed = tonumber(rawCount)
		if parsed == nil or not ServerUtils.IsFiniteNumber(parsed) then
			warn("[ASTREIA.AdminCommands] Usage : /adminburst [count=8] (plage 1..12)")
			return
		end
		count = math.clamp(math.floor(parsed), MIN_BURST_COUNT, MAX_BURST_COUNT)
	end

	local playerPos = SecurityGuard.GetAlivePlayerPosition(player)
	if not playerPos then
		warn(string.format("[ASTREIA.AdminCommands] Position joueur introuvable pour /adminburst (%s).", player.Name))
		return
	end

	local spawned = StarSpawner.SpawnAdminBurst(playerPos, count)
	print(string.format(
		"[ASTREIA.AdminCommands] %s (%d) a lancé /adminburst : %d/%d étoile(s) apparue(s) autour du joueur (actives=%d).",
		player.Name,
		player.UserId,
		spawned,
		count,
		StarSpawner.GetActiveStarCount()
	))
end

local function handleAdminBoost(player: Player, rawLuckMult: string?, rawDuration: string?)
	local luckMult = DEFAULT_BOOST_LUCK
	if rawLuckMult and #rawLuckMult > 0 then
		local parsedLuck = tonumber(rawLuckMult)
		if parsedLuck == nil or not ServerUtils.IsFiniteNumber(parsedLuck) then
			warn("[ASTREIA.AdminCommands] Usage : /adminboost [luckMult=2.0] [durationSeconds=300]")
			return
		end
		luckMult = math.clamp(parsedLuck, MIN_BOOST_LUCK, MAX_BOOST_LUCK)
	end

	local durationSeconds = DEFAULT_BOOST_DURATION
	if rawDuration and #rawDuration > 0 then
		local parsedDuration = tonumber(rawDuration)
		if parsedDuration == nil or not ServerUtils.IsFiniteNumber(parsedDuration) then
			warn("[ASTREIA.AdminCommands] Durée invalide pour /adminboost (attendu : nombre de secondes).")
			return
		end
		durationSeconds = math.clamp(math.floor(parsedDuration), MIN_BOOST_DURATION, MAX_BOOST_DURATION)
	end

	local dailyLogin = Services.GetOptional("DailyLoginManager") :: ServerTypes.DailyLoginManagerApi?
	if not dailyLogin then
		warn("[ASTREIA.AdminCommands] DailyLoginManager indisponible pour /adminboost.")
		return
	end

	local label = string.format("Boost Admin (Chance x%.2f)", luckMult)
	local granted = dailyLogin.GrantTemporaryBoost(player, "AdminBoost", label, luckMult, 0, durationSeconds)
	if granted then
		print(string.format(
			"[ASTREIA.AdminCommands] %s (%d) a activé '%s' pendant %ds.",
			player.Name,
			player.UserId,
			label,
			durationSeconds
		))
	else
		warn(string.format("[ASTREIA.AdminCommands] Échec /adminboost pour %s.", player.Name))
	end
end

local function handleAdminTp(player: Player, rawIslandId: string?)
	if not rawIslandId or #rawIslandId == 0 then
		warn("[ASTREIA.AdminCommands] Usage : /admintp <SanctuaryIsle|WhisperingAtoll|CelestialSpire>")
		return
	end

	local targetIslandId = islandLookupByLower[string.lower(rawIslandId)]
	if not targetIslandId then
		warn(string.format(
			"[ASTREIA.AdminCommands] Île inconnue '%s'. Valeurs valides : SanctuaryIsle, WhisperingAtoll, CelestialSpire.",
			rawIslandId
		))
		return
	end

	local islandCfg = Config.IslandsById[targetIslandId]
	if not islandCfg then
		warn(string.format("[ASTREIA.AdminCommands] Configuration introuvable pour '%s'.", targetIslandId))
		return
	end

	local character = player.Character
	local hrp = if character then character:FindFirstChild("HumanoidRootPart") else nil
	if not character or not hrp or not hrp:IsA("BasePart") then
		warn(string.format("[ASTREIA.AdminCommands] Personnage introuvable pour téléporter %s.", player.Name))
		return
	end

	hrp.AssemblyLinearVelocity = Vector3.zero
	character:PivotTo(CFrame.new(islandCfg.Center + Vector3.new(0, 5, 0)))
	print(string.format(
		"[ASTREIA.AdminCommands] %s (%d) téléporté vers '%s'.",
		player.Name,
		player.UserId,
		targetIslandId
	))
end

local function handleAdminPerf(player: Player)
	local serverHealth = Services.GetOptional("ServerHealth") :: ServerTypes.ServerHealthApi?
	if not serverHealth then
		warn("[ASTREIA.AdminCommands] Service ServerHealth indisponible.")
		return
	end

	local cleanedNow = serverHealth.RunOrphanSweep()
	local snapshot = serverHealth.GetSnapshot()

	print(string.format(
		"[ASTREIA.ServerPerf] Demandé par %s (%d) | Joueurs: %d | Étoiles actives: %d | Dossier SpawnedStars: %d | Orphelins nettoyés: %d (total: %d) | Météo: %s (queue: %d) | Comète active: %s | Uptime: %s",
		player.Name,
		player.UserId,
		snapshot.PlayersCount,
		snapshot.ActiveStarsCount,
		snapshot.SpawnedStarsFolderCount,
		cleanedNow,
		snapshot.OrphansCleanedTotal,
		snapshot.WeatherId,
		snapshot.WeatherQueueLength,
		tostring(snapshot.CometActive),
		formatUptime(snapshot.UptimeSeconds)
	))
end

local function handleAdminRitual(player: Player, rawArg: string?)
	local ritualManager = Services.GetOptional("RitualEventManager") :: ServerTypes.RitualEventManagerApi?
	if not ritualManager then
		warn("[ASTREIA.AdminCommands] Service RitualEventManager indisponible.")
		return
	end

	local arg = if rawArg and #rawArg > 0 then string.lower(rawArg) else "trigger"
	if arg == "trigger" or arg == "now" then
		local state = ritualManager.TriggerBlessingForAdmin(player)
		print(string.format(
			"[ASTREIA.AdminCommands] %s a déclenché la Bénédiction Cosmique (x%.0f Luck, actif=%s).",
			player.Name,
			state.LuckMultiplier,
			tostring(state.IsActive)
		))
		return
	end

	local amount = tonumber(arg)
	if amount == nil or not ServerUtils.IsFiniteNumber(amount) or amount < 1 then
		warn("[ASTREIA.AdminCommands] Usage : /adminritual [1..100 | trigger]")
		return
	end

	local clamped = math.clamp(math.floor(amount), 1, Config.Ritual.TargetCaptures)
	local state = ritualManager.RecordServerCatch(player, clamped)
	print(string.format(
		"[ASTREIA.AdminCommands] %s a ajouté +%d au Rituel Coopératif (%d/%d, actif=%s).",
		player.Name,
		clamped,
		state.Progress,
		state.Target,
		tostring(state.IsActive)
	))
end

local function handleAdminGoldenHour(player: Player, rawDuration: string?)
	local goldenHour = Services.GetOptional("GoldenHourManager") :: ServerTypes.GoldenHourManagerApi?
	if not goldenHour then
		warn("[ASTREIA.AdminCommands] Service GoldenHourManager indisponible.")
		return
	end

	local duration: number? = nil
	if rawDuration and #rawDuration > 0 then
		local parsed = tonumber(rawDuration)
		if parsed == nil or not ServerUtils.IsFiniteNumber(parsed) or parsed < 30 then
			warn("[ASTREIA.AdminCommands] Usage : /admingoldenhour [durationSeconds=30..3600]")
			return
		end
		duration = math.clamp(math.floor(parsed), 30, 3600)
	end

	goldenHour.TriggerForAdmin(player, duration)
	print(string.format(
		"[ASTREIA.AdminCommands] %s a déclenché l'Heure Dorée (durée=%ds).",
		player.Name,
		duration or Config.GoldenHour.DurationSeconds
	))
end

local function handleTestV3(player: Player, rawMode: string?)
	if not RunService:IsStudio() then
		warn("[ASTREIA.AdminCommands] /testv3 est réservé exclusivement à Roblox Studio.")
		return
	end

	local mode = if rawMode and #rawMode > 0 then string.lower(rawMode) else "all"
	if mode ~= "all" and mode ~= "trade" and mode ~= "mythic" and mode ~= "daily" and mode ~= "tutorial" then
		warn(string.format(
			"[ASTREIA.AdminCommands] Sous-commande /testv3 inconnue '%s'. Usage : /testv3 [all|trade|mythic|daily|tutorial]",
			mode
		))
		return
	end

	local dailyLogin = Services.GetOptional("DailyLoginManager") :: ServerTypes.DailyLoginManagerApi?
	local tradeManager = Services.GetOptional("TradeManager") :: ServerTypes.TradeManagerApi?
	local tutorialManager = Services.GetOptional("TutorialManager") :: ServerTypes.TutorialManagerApi?

	if mode == "daily" then
		if dailyLogin then
			local ok = dailyLogin.ResetForStudio(player)
			print(string.format("[ASTREIA.TestV3] Reset Daily Login pour %s : %s", player.Name, tostring(ok)))
		else
			warn("[ASTREIA.TestV3] Service DailyLoginManager indisponible.")
		end
		return
	end

	if mode == "tutorial" then
		if tutorialManager then
			local ok = tutorialManager.ResetForStudio(player)
			print(string.format("[ASTREIA.TestV3] Reset Tutoriel 3 étapes pour %s : %s", player.Name, tostring(ok)))
		else
			warn("[ASTREIA.TestV3] Service TutorialManager indisponible.")
		end
		return
	end

	if mode == "mythic" then
		handleAdminDrop(player, "AstreiaHeart", "Celestial", "Gacha")
		return
	end

	if mode == "trade" then
		if tradeManager then
			local ok = tradeManager.StartSimulatedStudioTrade(player)
			print(string.format("[ASTREIA.TestV3] Ouverture du trade simulé (Orin Bot Test) pour %s : %s", player.Name, tostring(ok)))
		else
			warn("[ASTREIA.TestV3] Service TradeManager indisponible.")
		end
		return
	end

	-- Mode "all" : enchaîne reset Daily Login + cinématique Mythique + ouverture d'un trade simulé
	local dailyOk = false
	if dailyLogin then
		dailyOk = dailyLogin.ResetForStudio(player)
	end

	handleAdminDrop(player, "AstreiaHeart", "Celestial", "Gacha")

	print(string.format(
		"[ASTREIA.TestV3] Suite V3 lancée pour %s | DailyReset=%s | Cinématique Mythique déclenchée | Trade simulé dans 3.0s...",
		player.Name,
		tostring(dailyOk)
	))

	task.delay(3.0, function()
		if player.Parent ~= Players then
			return
		end
		if tradeManager then
			local tradeOk = tradeManager.StartSimulatedStudioTrade(player)
			print(string.format(
				"[ASTREIA.TestV3] Trade simulé (Orin Bot Test) ouvert pour %s : %s (ajoute un item ou Stardust puis clique Prêt -> Confirmer).",
				player.Name,
				tostring(tradeOk)
			))
		else
			warn("[ASTREIA.TestV3] Service TradeManager indisponible.")
		end
	end)
end

local function handleTestV5(player: Player, rawMode: string?)
	if not RunService:IsStudio() then
		warn("[ASTREIA.AdminCommands] /testv5 est réservé exclusivement à Roblox Studio.")
		return
	end

	local mode = if rawMode and #rawMode > 0 then string.lower(rawMode) else "all"
	if mode ~= "all" and mode ~= "forge" and mode ~= "afk" and mode ~= "ritual" and mode ~= "badge" then
		warn(string.format(
			"[ASTREIA.AdminCommands] Sous-commande /testv5 inconnue '%s'. Usage : /testv5 [all|forge|afk|ritual|badge]",
			mode
		))
		return
	end

	local starForge = Services.GetOptional("StarForgeManager") :: ServerTypes.StarForgeManagerApi?
	local afkZone = Services.GetOptional("AfkZoneManager") :: ServerTypes.AfkZoneManagerApi?
	local ritualManager = Services.GetOptional("RitualEventManager") :: ServerTypes.RitualEventManagerApi?
	local badgeManager = Services.GetOptional("BadgeManager") :: ServerTypes.BadgeManagerApi?

	if mode == "forge" then
		if starForge then
			local ok = starForge.GrantTestSuppliesForStudio(player)
			print(string.format("[ASTREIA.TestV5] Kit Forge Stellaire pour %s : %s", player.Name, tostring(ok)))
		else
			warn("[ASTREIA.TestV5] Service StarForgeManager indisponible.")
		end
		return
	end

	if mode == "afk" then
		if afkZone then
			local ok = afkZone.SimulateTickForStudio(player)
			print(string.format("[ASTREIA.TestV5] Simulation tick AFK (Feu du Crépuscule) pour %s : %s", player.Name, tostring(ok)))
		else
			warn("[ASTREIA.TestV5] Service AfkZoneManager indisponible.")
		end
		return
	end

	if mode == "ritual" then
		if ritualManager then
			local state = ritualManager.TriggerBlessingForAdmin(player)
			print(string.format(
				"[ASTREIA.TestV5] Bénédiction Cosmique déclenchée pour %s (x%.0f Luck, actif=%s).",
				player.Name,
				state.LuckMultiplier,
				tostring(state.IsActive)
			))
		else
			warn("[ASTREIA.TestV5] Service RitualEventManager indisponible.")
		end
		return
	end

	if mode == "badge" then
		if badgeManager then
			local ok = badgeManager.EmitTestBadgeForStudio(player, "ForgeMaster")
			print(string.format("[ASTREIA.TestV5] Badge démo 'ForgeMaster' émis pour %s : %s", player.Name, tostring(ok)))
		else
			warn("[ASTREIA.TestV5] Service BadgeManager indisponible.")
		end
		return
	end

	-- Mode "all" : t=0s forge + badge, t=1.5s ritual, t=3.0s afk
	local forgeOk = false
	if starForge then
		forgeOk = starForge.GrantTestSuppliesForStudio(player)
	else
		warn("[ASTREIA.TestV5] Service StarForgeManager indisponible.")
	end

	local badgeOk = false
	if badgeManager then
		badgeOk = badgeManager.EmitTestBadgeForStudio(player, "ForgeMaster")
	else
		warn("[ASTREIA.TestV5] Service BadgeManager indisponible.")
	end

	print(string.format(
		"[ASTREIA.TestV5] Suite V5 lancée pour %s (t=0s) | ForgeSupplies=%s | BadgeDemo=%s | Rituel dans 1.5s | Tick AFK dans 3.0s...",
		player.Name,
		tostring(forgeOk),
		tostring(badgeOk)
	))

	task.delay(1.5, function()
		if player.Parent ~= Players then
			return
		end
		if ritualManager then
			local state = ritualManager.TriggerBlessingForAdmin(player)
			print(string.format(
				"[ASTREIA.TestV5] (t=1.5s) Rituel Coopératif activé pour %s (x%.0f Luck, actif=%s).",
				player.Name,
				state.LuckMultiplier,
				tostring(state.IsActive)
			))
		else
			warn("[ASTREIA.TestV5] (t=1.5s) Service RitualEventManager indisponible.")
		end
	end)

	task.delay(3.0, function()
		if player.Parent ~= Players then
			return
		end
		if afkZone then
			local afkOk = afkZone.SimulateTickForStudio(player)
			print(string.format(
				"[ASTREIA.TestV5] (t=3.0s) Tick AFK simulé au Feu du Crépuscule pour %s : %s.",
				player.Name,
				tostring(afkOk)
			))
		else
			warn("[ASTREIA.TestV5] (t=3.0s) Service AfkZoneManager indisponible.")
		end
	end)
end

-- ============================================================================
-- Message Router & Deduplication
-- ============================================================================

local function onAdminMessage(player: Player, message: string)
	if type(message) ~= "string" or #message < 2 then
		return
	end

	local prefix = string.sub(message, 1, 1)
	if prefix ~= "/" and prefix ~= "!" then
		return
	end

	local tokens = tokenize(message)
	local rawCommand = tokens[1]
	if not rawCommand or #rawCommand < 2 then
		return
	end

	local lowerCmd = string.lower(string.sub(rawCommand, 2))
	if not ADMIN_COMMAND_NAMES[lowerCmd] then
		return
	end

	-- Deduplicate dual firing between TextChatCommand.Triggered and player.Chatted
	local now = os.clock()
	local previousAt = lastCommandAt[player.UserId]
	if previousAt ~= nil and (now - previousAt) < DEDUP_WINDOW_SECONDS then
		return
	end
	lastCommandAt[player.UserId] = now

	-- Strict authorization gate
	if not isAuthorizedAdmin(player) then
		SecurityGuard.RecordSuspiciousActivity(player, "UnauthorizedAdminCommand:" .. lowerCmd)
		return
	end

	-- Rate limit protection
	if not SecurityGuard.CheckRateLimit(player, "AdminCommand", ADMIN_RATE_LIMIT_PER_WINDOW) then
		warn(string.format("[ASTREIA.AdminCommands] Rate limit atteint pour %s (%d).", player.Name, player.UserId))
		return
	end

	if lowerCmd == "adminweather" then
		handleAdminWeather(player, tokens[2], tokens[3])
	elseif lowerCmd == "admindrop" then
		handleAdminDrop(player, tokens[2], tokens[3], tokens[4])
	elseif lowerCmd == "adminstardust" then
		handleAdminStardust(player, tokens[2])
	elseif lowerCmd == "admincomet" then
		handleAdminComet(player, tokens[2])
	elseif lowerCmd == "adminburst" then
		handleAdminBurst(player, tokens[2])
	elseif lowerCmd == "adminboost" then
		handleAdminBoost(player, tokens[2], tokens[3])
	elseif lowerCmd == "admintp" then
		handleAdminTp(player, tokens[2])
	elseif lowerCmd == "adminperf" then
		handleAdminPerf(player)
	elseif lowerCmd == "adminritual" then
		handleAdminRitual(player, tokens[2])
	elseif lowerCmd == "admingoldenhour" then
		handleAdminGoldenHour(player, tokens[2])
	elseif lowerCmd == "testv3" then
		handleTestV3(player, tokens[2])
	elseif lowerCmd == "testv5" then
		handleTestV5(player, tokens[2])
	end
end

-- ============================================================================
-- TextChatCommand Registration & Legacy Chatted Fallback
-- ============================================================================

local function registerTextChatCommands()
	local commandsFolder = TextChatService:WaitForChild("TextChatCommands", 10)
	if not commandsFolder then
		return
	end

	local defs = {
		{ name = "AstreiaAdminWeather", primary = "/adminweather", secondary = "!adminweather" },
		{ name = "AstreiaAdminDrop", primary = "/admindrop", secondary = "!admindrop" },
		{ name = "AstreiaAdminStardust", primary = "/adminstardust", secondary = "!adminstardust" },
		{ name = "AstreiaAdminComet", primary = "/admincomet", secondary = "!admincomet" },
		{ name = "AstreiaAdminBurst", primary = "/adminburst", secondary = "!adminburst" },
		{ name = "AstreiaAdminBoost", primary = "/adminboost", secondary = "!adminboost" },
		{ name = "AstreiaAdminTp", primary = "/admintp", secondary = "!admintp" },
		{ name = "AstreiaAdminPerf", primary = "/adminperf", secondary = "!adminperf" },
		{ name = "AstreiaAdminRitual", primary = "/adminritual", secondary = "!adminritual" },
		{ name = "AstreiaAdminGoldenHour", primary = "/admingoldenhour", secondary = "!admingoldenhour" },
		{ name = "AstreiaAdminTestV3", primary = "/testv3", secondary = "!testv3" },
		{ name = "AstreiaAdminTestV5", primary = "/testv5", secondary = "!testv5" },
	}

	for _, def in ipairs(defs) do
		local cmd = commandsFolder:FindFirstChild(def.name)
		if not cmd then
			local newCmd = Instance.new("TextChatCommand")
			newCmd.Name = def.name
			newCmd.PrimaryAlias = def.primary
			newCmd.SecondaryAlias = def.secondary
			newCmd.Parent = commandsFolder
			cmd = newCmd
		end

		if cmd and cmd:IsA("TextChatCommand") then
			cmd.Triggered:Connect(function(textSource: TextSource, unfilteredText: string)
				local player = Players:GetPlayerByUserId(textSource.UserId)
				if player then
					onAdminMessage(player, unfilteredText)
				end
			end)
		end
	end
end

task.spawn(function()
	pcall(registerTextChatCommands)
end)

local function hookPlayer(player: Player)
	local userId = player.UserId
	if hookedUsers[userId] then
		return
	end
	hookedUsers[userId] = true

	player.Chatted:Connect(function(message: string)
		onAdminMessage(player, message)
	end)
end

Players.PlayerAdded:Connect(hookPlayer)
Players.PlayerRemoving:Connect(function(player: Player)
	hookedUsers[player.UserId] = nil
	lastCommandAt[player.UserId] = nil
end)

for _, existingPlayer in ipairs(Players:GetPlayers()) do
	hookPlayer(existingPlayer)
end

print("[ASTREIA.AdminCommands] Actif — Commandes (/ ou !) : /adminweather | /admindrop | /adminstardust | /admincomet | /adminburst | /adminboost | /admintp | /adminperf | /adminritual | /admingoldenhour | /testv3 | /testv5")
