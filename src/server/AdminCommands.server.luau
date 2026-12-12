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
	  /adminaura [liste|<numéro ou nom>|suivante|precedente|moment|qualite <high|medium|low|auto>|off]
	  /adminauraquality [high|medium|low|auto] (raccourci de /adminaura qualite)
	  /prelaunch (audit live complet pre-lancement : DataStore, Remotes, Services, Config IDs, Assets 3D & Fallback)
	  /testv3 [all|trade|mythic|daily|tutorial] (Studio uniquement : test rapide V3/V4)
	  /testv5 [all|forge|afk|ritual|badge] (Studio uniquement : test rapide V5)
	  /testv65 [all|streak [0..25]|tease [weatherId] [5..180]|podiums] (Studio / admin autorisé : test rapide V6.5)
	  /testv7 [all|telescope|constellation [id|all]|secret [starId]|lore|portal] (Studio / admin autorisé : test rapide V7)
	  /testauras [etat|unlock <auraId|all>|equip <auraId>|unequip|simulate catch <starId> [weatherId]|simulate comet|eval|reset [confirmer]] (Studio / admin autorisé : Auras Célestes)
	ServerScriptService.Server.AdminCommands
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local ServerStorage = game:GetService("ServerStorage")
local TextChatService = game:GetService("TextChatService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Types = require(Shared:WaitForChild("Types"))
local Remotes = require(Shared:WaitForChild("Remotes"))
local AuraConfig = require(Shared:WaitForChild("AuraConfig"))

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
local RequestAdminActionRemote = Remotes.GetFunction("RequestAdminAction")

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

local constellationLookupByLower: { [string]: Types.ConstellationId } = {}
for _, constellationCfg in ipairs(Config.Constellations) do
	constellationLookupByLower[string.lower(constellationCfg.Id)] = constellationCfg.Id
end

local secretStarLookupByLower: { [string]: Types.StarId } = {}
for _, starCfg in ipairs(Config.Stars) do
	if starCfg.SecretCondition ~= nil then
		secretStarLookupByLower[string.lower(starCfg.Id)] = starCfg.Id
	end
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
	adminaura = true,
	adminauraquality = true,
	prelaunch = true,
	testv3 = true,
	testv5 = true,
	testv65 = true,
	testv7 = true,
	testauras = true,
}

local PRELAUNCH_EXPECTED_REMOTES = 63
local PRELAUNCH_KEY_SERVICES: { string } = {
	"DataStoreManager",
	"StarSpawner",
	"CatchValidator",
	"WeatherSystem",
	"GachaSystem",
	"MonetizationManager",
	"DailyLoginManager",
	"TradeManager",
	"TutorialManager",
	"StarForgeManager",
	"AfkZoneManager",
	"BadgeManager",
	"RitualEventManager",
	"GoldenHourManager",
	"SanctuaryCampfire",
	"ServerHealth",
	"ProgressionManager",
	"SocialManager",
	"LeaderboardBoard",
	"LaunchBonuses",
	"LoreManager",
	"AuraService",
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

-- Aura test bench. The attributes replicate from the server, so every player sees the admin's test aura.
local AURA_PREVIEW_ATTRIBUTE = "AstreiaAuraPreview"
local AURA_QUALITY_ATTRIBUTE = "AstreiaAuraQuality"
local AURA_MOMENT_ATTRIBUTE = "AstreiaAuraMoment"
local AURA_NOTE_ATTRIBUTE = "AstreiaAuraNote"
local auraNoteCount = 0

-- Sculpted auras are the client modules of Modules/AuraShows; a module is named after its aura id.
local function listAuraShows(): { string }
	local ids: { string } = {}
	local node: Instance? = game:GetService("StarterPlayer")
	for _, name in { "StarterPlayerScripts", "Client", "Modules", "AuraShows" } do
		node = if node then node:FindFirstChild(name) else nil
	end
	for _, module in if node then node:GetChildren() else {} do
		if module:IsA("ModuleScript") then
			table.insert(ids, module.Name)
		end
	end
	table.sort(ids)
	return ids
end

-- Short French and English names kept from the first /adminaura.
local AURA_ALIAS_LOOKUP: { [string]: string } = {
	silvermoth = "SilverMoth",
	moth = "SilverMoth",
	phalene = "SilverMoth",
	bloodpetals = "BloodPetals",
	petals = "BloodPetals",
	lotus = "BloodPetals",
	greatcometwake = "GreatCometWake",
	comet = "GreatCometWake",
	comete = "GreatCometWake",
	midnightmantle = "MidnightMantle",
	mantle = "MidnightMantle",
	manteau = "MidnightMantle",
	aurorawhale = "AuroraWhale",
	whale = "AuroraWhale",
	baleine = "AuroraWhale",
	astralclock = "AstralClock",
	clock = "AstralClock",
	horloge = "AstralClock",
	firmamentwolf = "FirmamentWolf",
	wolf = "FirmamentWolf",
	loup = "FirmamentWolf",
}

local function auraNote(player: Player, text: string)
	auraNoteCount += 1
	player:SetAttribute(AURA_NOTE_ATTRIBUTE, string.format("%d|%s", auraNoteCount, text))
	print(string.format("[ASTREIA.AdminCommands] /adminaura %s (%d) : %s", player.Name, player.UserId, text))
end

local function handleAdminAura(player: Player, rawArg: string?, rawValue: string?)
	local ids = listAuraShows()
	local arg = string.lower(rawArg or "liste")
	local current = player:GetAttribute(AURA_PREVIEW_ATTRIBUTE)
	local index = if type(current) == "string" then table.find(ids, current) else nil

	if arg == "liste" or arg == "list" then
		local lines: { string } = {}
		for i, id in ids do
			table.insert(lines, string.format("%d %s", i, id))
		end
		auraNote(player, table.concat(lines, " • ") .. " • puis : suivante, moment, qualite <high|medium|low|auto>, off")
		return
	elseif arg == "off" or arg == "none" or arg == "clear" or arg == "reset" then
		player:SetAttribute(AURA_PREVIEW_ATTRIBUTE, nil)
		auraNote(player, "aura de test retirée")
		return
	elseif arg == "moment" then
		player:SetAttribute(AURA_MOMENT_ATTRIBUTE, ((player:GetAttribute(AURA_MOMENT_ATTRIBUTE) :: number?) or 0) + 1)
		auraNote(player, "grand moment lancé")
		return
	elseif arg == "qualite" or arg == "quality" then
		local quality = string.lower(rawValue or "")
		if quality == "high" or quality == "medium" or quality == "low" then
			player:SetAttribute(AURA_QUALITY_ATTRIBUTE, quality)
			auraNote(player, "qualité forcée : " .. quality)
		elseif quality == "auto" or quality == "reset" or quality == "off" or quality == "none" then
			player:SetAttribute(AURA_QUALITY_ATTRIBUTE, nil)
			auraNote(player, "qualité automatique")
		else
			auraNote(player, "usage : /adminaura qualite <high|medium|low|auto>")
		end
		return
	end

	local chosen: string? = nil
	if #ids > 0 and (arg == "suivante" or arg == "next") then
		chosen = ids[(index or 0) % #ids + 1]
	elseif #ids > 0 and (arg == "precedente" or arg == "prev") then
		chosen = ids[((index or 1) - 2) % #ids + 1]
	elseif tonumber(arg) then
		chosen = ids[tonumber(arg) :: number]
	else
		-- Exact id first (sculpted aura or star), then the only sculpted aura whose id contains the text.
		local matches: { string } = {}
		for _, id in ids do
			if string.lower(id) == arg then
				chosen = id
			elseif string.find(string.lower(id), arg, 1, true) then
				table.insert(matches, id)
			end
		end
		chosen = chosen or AURA_ALIAS_LOOKUP[arg] or starLookupByLower[arg] or (if #matches == 1 then matches[1] else nil)
	end
	if not chosen then
		auraNote(player, string.format("aura inconnue '%s' • /adminaura liste pour les voir", rawArg or ""))
		return
	end
	player:SetAttribute(AURA_PREVIEW_ATTRIBUTE, chosen)
	auraNote(player, "aura de test : " .. chosen)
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

local function appendContainerIfPresent(list: { Instance }, inst: Instance?)
	if inst then
		table.insert(list, inst)
	end
end

local function countContainerModels(container: Instance?): number
	if not container then
		return 0
	end
	local count = 0
	local function scan(parent: Instance)
		for _, child in ipairs(parent:GetChildren()) do
			if child:IsA("Model") or child:IsA("BasePart") then
				count += 1
			elseif child:IsA("Folder") then
				scan(child)
			end
		end
	end
	scan(container)
	return count
end

local function hasImportedAsset(assetName: string): boolean
	local recursiveContainers: { Instance } = {}
	appendContainerIfPresent(recursiveContainers, ReplicatedStorage:FindFirstChild("AstreiaAssets"))
	appendContainerIfPresent(recursiveContainers, ServerStorage:FindFirstChild("AstreiaAssets"))
	appendContainerIfPresent(recursiveContainers, ReplicatedStorage:FindFirstChild("AstreiaMeshes"))
	appendContainerIfPresent(recursiveContainers, ServerStorage:FindFirstChild("AstreiaMeshes"))
	for _, container in ipairs(recursiveContainers) do
		local found = container:FindFirstChild(assetName, true)
		if found and (found:IsA("Model") or found:IsA("BasePart")) then
			return true
		end
	end

	local directContainers: { Instance } = {}
	appendContainerIfPresent(directContainers, ReplicatedStorage:FindFirstChild("AstreiaWorld"))
	table.insert(directContainers, ReplicatedStorage)
	for _, container in ipairs(directContainers) do
		local found = container:FindFirstChild(assetName)
		if found and (found:IsA("Model") or found:IsA("BasePart")) then
			return true
		end
	end

	return false
end

local function loadAssetModelsForAudit(): any
	local astreiaWorld = ReplicatedStorage:FindFirstChild("AstreiaWorld")
	if not astreiaWorld then
		return nil
	end
	local module = astreiaWorld:FindFirstChild("AssetModels")
	if not module or not module:IsA("ModuleScript") then
		return nil
	end
	local ok, result = pcall(require, module)
	if not ok then
		return nil
	end
	return result
end

local function handlePrelaunch(player: Player)
	local lines: { string } = {}
	local criticalErrors = 0

	local envLabel = if RunService:IsStudio() then "STUDIO" else "PRODUCTION"
	table.insert(lines, "========================================================================")
	table.insert(lines, string.format(
		"[ASTREIA.Prelaunch] AUDIT COMPLET LIVE (%s) | Demandé par %s (%d)",
		envLabel,
		player.Name,
		player.UserId
	))
	table.insert(lines, "========================================================================")

	-- 1. DataStore Diagnostics
	local dsStatus = DataStoreManager.GetDiagnosticStatus()
	local dsModeLabel = if dsStatus.MemoryFallbackMode
		then "MEMOIRE STUDIO (Fallback)"
		else "LIVE DATASTORE"
	local dsTag = "[OK]"
	if not dsStatus.BindToCloseRegistered then
		dsTag = "[ERR]"
		criticalErrors += 1
	elseif dsStatus.MemoryFallbackMode and not RunService:IsStudio() then
		dsTag = "[ERR]"
		criticalErrors += 1
	elseif dsStatus.PendingRetriesCount > 0 then
		dsTag = "[WARN]"
	end
	table.insert(lines, string.format(
		"1. DataStore %s : Mode=%s | Budget UpdateAsync=%d | Sessions=%d | Retries=%d | BindToClose=%s",
		dsTag,
		dsModeLabel,
		dsStatus.UpdateAsyncBudget,
		dsStatus.ActiveSessionsCount,
		dsStatus.PendingRetriesCount,
		if dsStatus.BindToCloseRegistered then "OUI" else "NON"
	))

	-- 2. Remotes Audit (60 attendus)
	local remotesFolder = ReplicatedStorage:FindFirstChild("Remotes")
	local expectedFuncCount = 0
	local okFuncCount = 0
	local expectedEventCount = 0
	local okEventCount = 0
	local faultyRemotes: { string } = {}

	for _, remoteName in pairs(Remotes.FunctionNames :: { [string]: string }) do
		expectedFuncCount += 1
		if remotesFolder and remotesFolder:IsA("Folder") then
			local inst = remotesFolder:FindFirstChild(remoteName)
			if inst and inst:IsA("RemoteFunction") then
				okFuncCount += 1
			elseif inst then
				table.insert(faultyRemotes, string.format("%s (classe=%s, attendu=RemoteFunction)", remoteName, inst.ClassName))
			else
				table.insert(faultyRemotes, string.format("%s (RemoteFunction manquant)", remoteName))
			end
		end
	end

	for _, remoteName in pairs(Remotes.EventNames :: { [string]: string }) do
		expectedEventCount += 1
		if remotesFolder and remotesFolder:IsA("Folder") then
			local inst = remotesFolder:FindFirstChild(remoteName)
			if inst and inst:IsA("RemoteEvent") then
				okEventCount += 1
			elseif inst then
				table.insert(faultyRemotes, string.format("%s (classe=%s, attendu=RemoteEvent)", remoteName, inst.ClassName))
			else
				table.insert(faultyRemotes, string.format("%s (RemoteEvent manquant)", remoteName))
			end
		end
	end

	local expectedTotalRemotes = expectedFuncCount + expectedEventCount
	local okTotalRemotes = okFuncCount + okEventCount
	local remotesOk = (remotesFolder ~= nil and remotesFolder:IsA("Folder"))
		and #faultyRemotes == 0
		and okTotalRemotes == expectedTotalRemotes
		and expectedTotalRemotes == PRELAUNCH_EXPECTED_REMOTES
	if not remotesOk then
		criticalErrors += 1
	end
	table.insert(lines, string.format(
		"2. Remotes %s : %d/%d valides (attendu=%d | RemoteFunction=%d/%d | RemoteEvent=%d/%d)",
		if remotesOk then "[OK]" else "[ERR]",
		okTotalRemotes,
		expectedTotalRemotes,
		PRELAUNCH_EXPECTED_REMOTES,
		okFuncCount,
		expectedFuncCount,
		okEventCount,
		expectedEventCount
	))
	if not remotesFolder or not remotesFolder:IsA("Folder") then
		table.insert(lines, "   -> ERREUR : ReplicatedStorage.Remotes introuvable.")
	elseif #faultyRemotes > 0 then
		table.insert(lines, "   -> Remotes défectueux : " .. table.concat(faultyRemotes, ", "))
	end

	-- 3. Services Serveur
	local presentServicesCount = 0
	local missingServices: { string } = {}
	local standaloneNotes: { string } = {}
	for _, serviceName in ipairs(PRELAUNCH_KEY_SERVICES) do
		local serviceApi = Services.GetOptional(serviceName)
		if serviceApi ~= nil then
			presentServicesCount += 1
		elseif serviceName == "GachaSystem" then
			local gachaScript = ServerFolder:FindFirstChild("GachaSystem")
			if gachaScript and gachaScript:IsA("BaseScript") and not gachaScript.Disabled then
				presentServicesCount += 1
				table.insert(standaloneNotes, "GachaSystem (script actif autonome)")
			else
				table.insert(missingServices, serviceName)
			end
		else
			table.insert(missingServices, serviceName)
		end
	end
	local servicesOk = #missingServices == 0
	if not servicesOk then
		criticalErrors += 1
	end
	table.insert(lines, string.format(
		"3. Services Serveur %s : %d/%d actifs%s",
		if servicesOk then "[OK]" else "[ERR]",
		presentServicesCount,
		#PRELAUNCH_KEY_SERVICES,
		if #standaloneNotes > 0 then " (" .. table.concat(standaloneNotes, ", ") .. ")" else ""
	))
	if #missingServices > 0 then
		table.insert(lines, "   -> Services manquants : " .. table.concat(missingServices, ", "))
	end

	-- 4. Audit IDs Config.luau encore a 0
	local zeroGamepasses: { string } = {}
	for _, gp in ipairs(Config.Gamepasses) do
		if gp.AssetId <= 0 then
			table.insert(zeroGamepasses, gp.Key)
		end
	end

	local zeroDevProducts: { string } = {}
	for _, dp in ipairs(Config.DevProducts) do
		if dp.ProductId <= 0 then
			table.insert(zeroDevProducts, dp.Key)
		end
	end

	local zeroBadges: { string } = {}
	for _, badge in ipairs(Config.Badges) do
		if badge.BadgeId <= 0 then
			table.insert(zeroBadges, badge.Key)
		end
	end

	local groupIdZero = Config.Launch.RobloxGroupId <= 0
	local invalidAdminIds = 0
	for _, adminId in ipairs(Config.AdminUserIds) do
		if type(adminId) ~= "number" or adminId <= 0 then
			invalidAdminIds += 1
		end
	end

	local zeroIdsCount = #zeroGamepasses
		+ #zeroDevProducts
		+ #zeroBadges
		+ (if groupIdZero then 1 else 0)
		+ invalidAdminIds

	table.insert(lines, string.format(
		"4. Config IDs %s : %d ID(s) à 0 | Gamepasses=%d/%d | DevProducts=%d/%d | Badges=%d/%d | RobloxGroupId=%s | AdminUserIds=%d (+CreatorId auto)",
		if zeroIdsCount == 0 then "[OK]" else "[TODO]",
		zeroIdsCount,
		#Config.Gamepasses - #zeroGamepasses,
		#Config.Gamepasses,
		#Config.DevProducts - #zeroDevProducts,
		#Config.DevProducts,
		#Config.Badges - #zeroBadges,
		#Config.Badges,
		if groupIdZero then "0 (NON CONFIGURE)" else tostring(Config.Launch.RobloxGroupId),
		#Config.AdminUserIds
	))
	if #zeroGamepasses > 0 then
		table.insert(lines, "   -> Gamepasses à 0 : " .. table.concat(zeroGamepasses, ", "))
	end
	if #zeroDevProducts > 0 then
		table.insert(lines, "   -> DevProducts à 0 : " .. table.concat(zeroDevProducts, ", "))
	end
	if #zeroBadges > 0 then
		table.insert(lines, "   -> Badges à 0 : " .. table.concat(zeroBadges, ", "))
	end
	if groupIdZero then
		table.insert(lines, "   -> Config.Launch.RobloxGroupId = 0")
	end
	if invalidAdminIds > 0 then
		table.insert(lines, string.format("   -> Config.AdminUserIds contient %d entrée(s) <= 0", invalidAdminIds))
	end

	-- 5. Audit Modeles 3D & Smoke-Test Fallback Compagnons
	local repAssetsCount = countContainerModels(ReplicatedStorage:FindFirstChild("AstreiaAssets"))
	local repMeshesCount = countContainerModels(ReplicatedStorage:FindFirstChild("AstreiaMeshes"))
	local srvAssetsCount = countContainerModels(ServerStorage:FindFirstChild("AstreiaAssets"))
	local genericCompanionImported = hasImportedAsset("AstreiaCompanion")

	local importedCompanions: { string } = {}
	local fallbackCompanions: { string } = {}
	for _, starCfg in ipairs(Config.Stars) do
		local assetName = "AstreiaCompanion_" .. starCfg.Id
		if hasImportedAsset(assetName) then
			table.insert(importedCompanions, starCfg.Id)
		else
			table.insert(fallbackCompanions, starCfg.Id)
		end
	end

	local assetModels = loadAssetModelsForAudit()
	local smokePassed = 0
	local smokeTotal = #Config.Stars
	local smokeErrors: { string } = {}

	if assetModels and type(assetModels.CreateCompanion) == "function" then
		local tempFolder = Instance.new("Folder")
		tempFolder.Name = "AstreiaPrelaunchSmokeTest"
		for _, starCfg in ipairs(Config.Stars) do
			local okCreate, companionOrErr = pcall(
				assetModels.CreateCompanion,
				starCfg.AuraColor,
				starCfg.SecondaryColor,
				tempFolder,
				starCfg.Id
			)
			if okCreate and type(companionOrErr) == "table" then
				local companionTbl = companionOrErr :: { [string]: any }
				local modelInst = companionTbl.Model
				if typeof(modelInst) == "Instance" then
					smokePassed += 1
				else
					table.insert(smokeErrors, string.format("%s (Model absent)", starCfg.Id))
				end
				local destroyFn = companionTbl.Destroy
				if type(destroyFn) == "function" then
					pcall(destroyFn)
				elseif typeof(modelInst) == "Instance" then
					modelInst:Destroy()
				end
			else
				table.insert(smokeErrors, string.format("%s (%s)", starCfg.Id, tostring(companionOrErr)))
			end
		end
		tempFolder:Destroy()
	else
		table.insert(smokeErrors, "AssetModels.CreateCompanion introuvable dans ReplicatedStorage.AstreiaWorld.AssetModels")
	end

	local smokeOk = #smokeErrors == 0 and smokePassed == smokeTotal
	if not smokeOk then
		criticalErrors += 1
	end

	table.insert(lines, string.format(
		"5. Assets 3D & Compagnons %s : RS.AstreiaAssets=%d | RS.AstreiaMeshes=%d | SS.AstreiaAssets=%d | AstreiaCompanion générique=%s",
		if smokeOk then "[OK]" else "[ERR]",
		repAssetsCount,
		repMeshesCount,
		srvAssetsCount,
		if genericCompanionImported then "IMPORTE" else "PROCEDURAL"
	))
	table.insert(lines, string.format(
		"   -> Compagnons par étoile (%d/%d importés) | Importés: [%s] | Fallback: [%s]",
		#importedCompanions,
		#Config.Stars,
		if #importedCompanions > 0 then table.concat(importedCompanions, ", ") else "aucun",
		if #fallbackCompanions > 0 then table.concat(fallbackCompanions, ", ") else "aucun"
	))
	table.insert(lines, string.format(
		"   -> Smoke-test AssetModels.CreateCompanion : %d/%d OK (0 erreur, modèles détruits immédiatement)",
		smokePassed,
		smokeTotal
	))
	if #smokeErrors > 0 then
		table.insert(lines, "   -> Erreurs smoke-test : " .. table.concat(smokeErrors, " | "))
	end

	-- 6. Verdict final
	local verdict: string
	if criticalErrors > 0 then
		verdict = string.format("ERREUR CRITIQUE (%d anomalie(s) bloquante(s))", criticalErrors)
	elseif zeroIdsCount > 0 then
		verdict = string.format("TODO CONFIG (%d IDs à 0)", zeroIdsCount)
	else
		verdict = "OK — PRÊT"
	end

	table.insert(lines, "------------------------------------------------------------------------")
	table.insert(lines, string.format("6. VERDICT FINAL : %s", verdict))
	table.insert(lines, "========================================================================")

	print(table.concat(lines, "\n"))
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

local function handleTestV65(player: Player, rawMode: string?, rawArg2: string?, rawArg3: string?)
	if not isAuthorizedAdmin(player) then
		warn("[ASTREIA.AdminCommands] /testv65 est réservé à Studio et aux administrateurs autorisés.")
		return
	end

	local mode = if rawMode and #rawMode > 0 then string.lower(rawMode) else "all"
	if mode ~= "all" and mode ~= "streak" and mode ~= "tease" and mode ~= "podiums" then
		warn(string.format(
			"[ASTREIA.TestV65] Sous-commande inconnue '%s'. Usage : /testv65 [all | streak [0..25] | tease [AuroraBorealis|MeteorShower|BloodMoon|TwilightCalm] [5..180] | podiums]",
			mode
		))
		return
	end

	local function runStreak(rawCount: string?): boolean
		local count = 10
		if rawCount and #rawCount > 0 then
			local parsed = tonumber(rawCount)
			if parsed == nil or not ServerUtils.IsFiniteNumber(parsed) then
				warn("[ASTREIA.TestV65] Usage : /testv65 streak [0..25, défaut=10]")
				return false
			end
			count = math.clamp(math.floor(parsed), 0, 25)
		end

		local catchValidator = Services.GetOptional("CatchValidator") :: ServerTypes.CatchValidatorApi?
		if not catchValidator then
			warn("[ASTREIA.TestV65] Service CatchValidator indisponible.")
			return false
		end

		local appliedStreak, luckBonus = catchValidator.SetPlayerStreak(player, count)
		local luckPct = math.floor(luckBonus * 100 + 0.5)
		print(string.format(
			"[ASTREIA.TestV65] Streak de %s (%d) défini à x%d (Bonus Chance : +%d%%).",
			player.Name,
			player.UserId,
			appliedStreak,
			luckPct
		))
		return true
	end

	local function runTease(rawWeather: string?, rawSeconds: string?): boolean
		local targetWeather: Types.WeatherId = "AuroraBorealis"
		if rawWeather and #rawWeather > 0 then
			local matched = weatherLookupByLower[string.lower(rawWeather)]
			if not matched then
				warn(string.format(
					"[ASTREIA.TestV65] Météo inconnue '%s'. Valeurs valides : AuroraBorealis, MeteorShower, BloodMoon, TwilightCalm.",
					rawWeather
				))
				return false
			end
			targetWeather = matched
		end

		local seconds = 15
		if rawSeconds and #rawSeconds > 0 then
			local parsed = tonumber(rawSeconds)
			if parsed == nil or not ServerUtils.IsFiniteNumber(parsed) then
				warn("[ASTREIA.TestV65] Usage : /testv65 tease [AuroraBorealis|MeteorShower|BloodMoon|TwilightCalm] [5..180, défaut=15]")
				return false
			end
			seconds = math.clamp(math.floor(parsed), 5, 180)
		end

		local snapshot = WeatherSystem.ForceWeatherTease(targetWeather, seconds)
		print(string.format(
			"[ASTREIA.TestV65] Teasing météo forcé par %s (%d) : '%s' dans %ds (météo actuelle=%s).",
			player.Name,
			player.UserId,
			tostring(snapshot.NextWeatherId or targetWeather),
			seconds,
			snapshot.WeatherId
		))
		return true
	end

	local function runPodiums(): boolean
		local leaderboardBoard = Services.GetOptional("LeaderboardBoard") :: ServerTypes.LeaderboardBoardApi?
		if not leaderboardBoard then
			warn("[ASTREIA.TestV65] Service LeaderboardBoard indisponible.")
			return false
		end

		leaderboardBoard.RefreshPodiums()
		print(string.format(
			"[ASTREIA.TestV65] Podiums Top 3 rafraîchis et diffusés à la demande de %s (%d).",
			player.Name,
			player.UserId
		))
		return true
	end

	if mode == "streak" then
		runStreak(rawArg2)
		return
	end

	if mode == "tease" then
		runTease(rawArg2, rawArg3)
		return
	end

	if mode == "podiums" then
		runPodiums()
		return
	end

	-- Mode "all" : exécute streak 10 + tease AuroraBorealis 15 + podiums
	local streakOk = runStreak("10")
	local teaseOk = runTease("AuroraBorealis", "15")
	local podiumsOk = runPodiums()
	print(string.format(
		"[ASTREIA.TestV65] Suite express V6.5 exécutée pour %s | Streak10=%s | TeaseAurora15s=%s | Podiums=%s",
		player.Name,
		tostring(streakOk),
		tostring(teaseOk),
		tostring(podiumsOk)
	))
end

-- ============================================================================
-- /testauras : Celestial Auras QA (unlock, equip, unequip, evaluate, reset own data)
-- ============================================================================

local auraLookupByLower: { [string]: string } = {}
for _, auraCfg in AuraConfig.Auras do
	auraLookupByLower[string.lower(auraCfg.Id)] = auraCfg.Id
end

local function handleTestAuras(player: Player, rawMode: string?, rawArg: string?, rawArg3: string?, rawArg4: string?)
	if not isAuthorizedAdmin(player) then
		warn("[ASTREIA.AdminCommands] /testauras est réservé à Studio et aux administrateurs autorisés.")
		return
	end

	local auraService = Services.GetOptional("AuraService") :: ServerTypes.AuraServiceApi?
	if not auraService then
		warn("[ASTREIA.TestAuras] AuraService indisponible.")
		return
	end

	local mode = if rawMode and #rawMode > 0 then string.lower(rawMode) else "etat"
	local arg = if rawArg and #rawArg > 0 then string.lower(rawArg) else ""
	local tag = string.format("[ASTREIA.TestAuras] %s (%d)", player.Name, player.UserId)

	local function printState()
		local profile = DataStoreManager.GetProfile(player)
		if not profile then
			warn(tag .. " : profil non chargé.")
			return
		end
		local owned = profile.CelestialAuras or {}
		local lines: { string } = {}
		for _, auraCfg in AuraConfig.Auras do
			local status = if owned[auraCfg.Id] ~= nil then "possédée" else "verrouillée"
			if profile.EquippedCelestialAura == auraCfg.Id then
				status ..= ", équipée"
			end
			table.insert(lines, string.format("%s (%s)", auraCfg.Id, status))
		end
		print(string.format(
			"%s : %s | profil EquippedCelestialAura=%s | attribut EquippedAuraId='%s'",
			tag,
			table.concat(lines, ", "),
			tostring(profile.EquippedCelestialAura),
			tostring(player:GetAttribute("EquippedAuraId"))
		))
	end

	if mode == "etat" or mode == "status" then
		printState()
	elseif mode == "unlock" then
		local targets: { string } = {}
		if arg == "all" then
			for _, auraCfg in AuraConfig.Auras do
				table.insert(targets, auraCfg.Id)
			end
		elseif auraLookupByLower[arg] then
			table.insert(targets, auraLookupByLower[arg])
		else
			warn(string.format("%s : aura inconnue '%s'. Usage : /testauras unlock <auraId|all>", tag, tostring(rawArg)))
			return
		end
		local granted = 0
		for _, auraId in targets do
			if auraService.GrantAura(player, auraId) then
				granted += 1
			end
		end
		print(string.format("%s : %d aura(s) débloquée(s) sur %d demandée(s).", tag, granted, #targets))
		printState()
	elseif mode == "equip" or mode == "unequip" then
		local auraId = if mode == "unequip" then "" else auraLookupByLower[arg]
		if auraId == nil then
			warn(string.format("%s : aura inconnue '%s'. Usage : /testauras equip <auraId>", tag, tostring(rawArg)))
			return
		end
		local ok, errCode, errMessage = auraService.EquipAura(player, auraId)
		if ok then
			print(string.format("%s : %s OK.", tag, if auraId == "" then "retrait" else "équipement de " .. auraId))
		else
			warn(string.format("%s : refusé (%s) %s", tag, tostring(errCode), tostring(errMessage)))
		end
		printState()
	elseif mode == "simulate" then
		-- Runs only the aura event hooks: no star, Stardust or comet is granted.
		if arg == "comet" then
			auraService.OnCometHarvest(player)
			print(tag .. " : récolte de comète simulée.")
		elseif arg == "catch" then
			local starId = if rawArg3 then starLookupByLower[string.lower(rawArg3)] else nil
			local weatherId = if rawArg4 then weatherLookupByLower[string.lower(rawArg4)] else WeatherSystem.GetCurrentWeatherState().WeatherId
			if not starId or not weatherId then
				warn(string.format(
					"%s : étoile '%s' ou météo '%s' inconnue. Usage : /testauras simulate catch <starId> [weatherId]",
					tag,
					tostring(rawArg3),
					tostring(rawArg4)
				))
				return
			end
			auraService.OnCatch(player, starId, weatherId)
			print(string.format("%s : capture simulée de %s pendant %s.", tag, starId, weatherId))
		else
			warn(tag .. " : usage : /testauras simulate catch <starId> [weatherId] | /testauras simulate comet")
			return
		end
		printState()
	elseif mode == "eval" then
		auraService.EvaluatePlayer(player, "AdminTest")
		printState()
	elseif mode == "reset" then
		-- Live servers touch real saved data: require an explicit confirmation word.
		if not RunService:IsStudio() and arg ~= "confirmer" then
			warn(tag .. " : reset efface TES Auras Célestes sauvegardées (les conditions d'état les redonnent aussitôt). Tape /testauras reset confirmer.")
			return
		end
		local ok = auraService.ResetForTest(player)
		print(string.format("%s : reset %s.", tag, if ok then "effectué (réévaluation en cours)" else "échoué"))
		task.delay(0.5, printState)
	else
		warn(string.format(
			"%s : sous-commande inconnue '%s'. Usage : /testauras [etat | unlock <auraId|all> | equip <auraId> | unequip | simulate catch <starId> [weatherId] | simulate comet | eval | reset [confirmer]]",
			tag,
			mode
		))
	end
end

local function handleTestV7(player: Player, rawMode: string?, rawArg2: string?)
	if not isAuthorizedAdmin(player) then
		warn("[ASTREIA.AdminCommands] /testv7 est réservé à Studio et aux administrateurs autorisés.")
		return
	end

	local mode = if rawMode and #rawMode > 0 then string.lower(rawMode) else "all"
	if
		mode ~= "all"
		and mode ~= "telescope"
		and mode ~= "constellation"
		and mode ~= "secret"
		and mode ~= "lore"
		and mode ~= "portal"
	then
		warn(string.format(
			"[ASTREIA.TestV7] Sous-commande inconnue '%s'. Usage : /testv7 [all | telescope | constellation [DawnTwilight|MistsAndShards|SolarEclipse|CrownOfAstreia|SecretStars|all] | secret [SanctuaryVeil|AtollPrism|SpireMeteorCore|CrimsonZenith] | lore | portal]",
			mode
		))
		return
	end

	local function teleportLookAt(position: Vector3, lookTarget: Vector3, label: string): boolean
		local character = player.Character
		local hrp = if character then character:FindFirstChild("HumanoidRootPart") else nil
		if not character or not hrp or not hrp:IsA("BasePart") then
			warn(string.format("[ASTREIA.TestV7] Personnage introuvable pour téléporter %s vers %s.", player.Name, label))
			return false
		end
		hrp.AssemblyLinearVelocity = Vector3.zero
		hrp.AssemblyAngularVelocity = Vector3.zero
		character:PivotTo(CFrame.lookAt(position, lookTarget))
		print(string.format("[ASTREIA.TestV7] %s (%d) téléporté devant %s.", player.Name, player.UserId, label))
		return true
	end

	local function runTelescope(): boolean
		return teleportLookAt(
			Vector3.new(0, 64, -5),
			Vector3.new(0, 64, -12),
			"le Télescope de l'Observatoire"
		)
	end

	local function runPortal(): boolean
		return teleportLookAt(
			Vector3.new(-243, 144, -267),
			Vector3.new(-254, 144, -276),
			"le Portail Céleste Éteint (CelestialSpire)"
		)
	end

	local function runConstellation(rawTarget: string?): boolean
		local arg = if rawTarget and #rawTarget > 0 then string.lower(rawTarget) else "dawntwilight"
		local targets: { Types.ConstellationConfig } = {}
		local targetLabel = arg

		if arg == "all" then
			for _, cfg in ipairs(Config.Constellations) do
				table.insert(targets, cfg)
			end
			targetLabel = "all (5 constellations)"
		else
			local matchedId = constellationLookupByLower[arg]
			local matchedCfg = if matchedId then Config.ConstellationsById[matchedId] else nil
			if not matchedCfg then
				warn(string.format(
					"[ASTREIA.TestV7] Constellation inconnue '%s'. Valeurs valides : DawnTwilight, MistsAndShards, SolarEclipse, CrownOfAstreia, SecretStars, all.",
					tostring(rawTarget)
				))
				return false
			end
			table.insert(targets, matchedCfg)
			targetLabel = matchedCfg.Id
		end

		local newlyUnlockedCount = 0
		local ok, errCode, errMsg = DataStoreManager.MutateProfile(
			player,
			"TestV7Constellation",
			function(profile: Types.PlayerProfile): (boolean, Types.ErrorCode?, string?)
				for _, constCfg in ipairs(targets) do
					for _, starId in ipairs(constCfg.StarIds) do
						local current = profile.UnlockedAuras[starId]
						if current == nil or current <= 0 then
							profile.UnlockedAuras[starId] = 1
							newlyUnlockedCount += 1
						end
						local starCfg = Config.StarsById[starId]
						local rarityCfg = if starCfg then Config.RaritiesById[starCfg.Rarity] else nil
						if rarityCfg and rarityCfg.Order > profile.Stats.BestRarityOrder then
							profile.Stats.BestRarityOrder = rarityCfg.Order
						end
					end
				end
				return true, nil, nil
			end
		)

		if not ok then
			warn(string.format(
				"[ASTREIA.TestV7] Échec déblocage constellation '%s' pour %s (%s): %s",
				targetLabel,
				player.Name,
				tostring(errCode),
				tostring(errMsg)
			))
			return false
		end

		local updatedProfile = DataStoreManager.GetProfile(player)
		if updatedProfile then
			CodexRewards.SyncPlayerAttributes(player, updatedProfile)
			CodexRewards.ApplyPlayerBaseWalkSpeed(player)
			DataStoreManager.PushProfileUpdate(player, "TestV7Constellation")

			local bonus = CodexRewards.GetConstellationBonus(updatedProfile)
			local luckPct = math.floor((bonus.LuckMultiplier - 1) * 100 + 0.5)
			local mutPct = math.floor(bonus.MutationBonus * 100 + 0.5)
			local speedPct = math.floor((bonus.WalkSpeedMultiplier - 1) * 100 + 0.5)
			local dustPct = math.floor((bonus.StardustMultiplier - 1) * 100 + 0.5)
			print(string.format(
				"[ASTREIA.TestV7] Constellation '%s' débloquée pour %s (+%d étoile(s)) | Complétées: %d/%d | Bonus passifs actifs : Chance +%d%% | Mutation +%d%% | Vitesse +%d%% | Stardust +%d%%",
				targetLabel,
				player.Name,
				newlyUnlockedCount,
				bonus.CompletedCount,
				#Config.Constellations,
				luckPct,
				mutPct,
				speedPct,
				dustPct
			))
		end
		return true
	end

	local function runSecret(rawStar: string?): boolean
		local targetStarId: Types.StarId = "AtollPrism"
		if rawStar and #rawStar > 0 then
			local matched = secretStarLookupByLower[string.lower(rawStar)]
			if not matched then
				warn(string.format(
					"[ASTREIA.TestV7] Étoile secrète inconnue '%s'. Valeurs valides : SanctuaryVeil, AtollPrism, SpireMeteorCore, CrimsonZenith.",
					rawStar
				))
				return false
			end
			targetStarId = matched
		end

		local spawned = StarSpawner.ForceSpawnSecretStar(targetStarId, player)
		if spawned then
			print(string.format(
				"[ASTREIA.TestV7] Étoile Secrète '%s' apparue devant %s (%d).",
				targetStarId,
				player.Name,
				player.UserId
			))
		else
			warn(string.format(
				"[ASTREIA.TestV7] Impossible de faire apparaître l'Étoile Secrète '%s' (plafond actif atteint ou étoile invalide).",
				targetStarId
			))
		end
		return spawned
	end

	local function runLore(): boolean
		local loreManager = Services.GetOptional("LoreManager") :: ServerTypes.LoreManagerApi?
		if not loreManager then
			warn("[ASTREIA.TestV7] Service LoreManager indisponible.")
			return false
		end

		local newlyCollected = loreManager.CollectAllForPlayer(player)
		local totalLore = #Config.LoreFragments
		local completionBonus = Config.LoreCompletionReward.Stardust
		print(string.format(
			"[ASTREIA.TestV7] Carnet complété pour %s (%d) : +%d nouveau(x) fragment(s) (%d/%d) | Titre « Archiviste des Étoiles » + %d Stardust.",
			player.Name,
			player.UserId,
			newlyCollected,
			totalLore,
			totalLore,
			completionBonus
		))
		return true
	end

	if mode == "telescope" then
		runTelescope()
		return
	elseif mode == "portal" then
		runPortal()
		return
	elseif mode == "constellation" then
		runConstellation(rawArg2)
		return
	elseif mode == "secret" then
		runSecret(rawArg2)
		return
	elseif mode == "lore" then
		runLore()
		return
	end

	-- Mode "all" : DawnTwilight + 10 fragments Lore + TP Télescope + spawn AtollPrism devant le joueur
	local constOk = runConstellation("DawnTwilight")
	local loreOk = runLore()
	local tpOk = runTelescope()
	local secretOk = runSecret("AtollPrism")
	print(string.format(
		"[ASTREIA.TestV7] Suite express V7 exécutée pour %s | DawnTwilight=%s | Lore10=%s | TelescopeTP=%s | AtollPrism=%s",
		player.Name,
		tostring(constOk),
		tostring(loreOk),
		tostring(tpOk),
		tostring(secretOk)
	))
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
	elseif lowerCmd == "adminaura" then
		handleAdminAura(player, tokens[2], tokens[3])
	elseif lowerCmd == "adminauraquality" then
		handleAdminAura(player, "qualite", tokens[2] or "auto")
	elseif lowerCmd == "prelaunch" then
		handlePrelaunch(player)
	elseif lowerCmd == "testv3" then
		handleTestV3(player, tokens[2])
	elseif lowerCmd == "testv5" then
		handleTestV5(player, tokens[2])
	elseif lowerCmd == "testv65" then
		handleTestV65(player, tokens[2], tokens[3], tokens[4])
	elseif lowerCmd == "testv7" then
		handleTestV7(player, tokens[2], tokens[3])
	elseif lowerCmd == "testauras" then
		handleTestAuras(player, tokens[2], tokens[3], tokens[4], tokens[5])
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
		{ name = "AstreiaAdminAura", primary = "/adminaura", secondary = "!adminaura" },
		{ name = "AstreiaAdminAuraQuality", primary = "/adminauraquality", secondary = "!adminauraquality" },
		{ name = "AstreiaAdminPrelaunch", primary = "/prelaunch", secondary = "!prelaunch" },
		{ name = "AstreiaAdminTestV3", primary = "/testv3", secondary = "!testv3" },
		{ name = "AstreiaAdminTestV5", primary = "/testv5", secondary = "!testv5" },
		{ name = "AstreiaAdminTestV65", primary = "/testv65", secondary = "!testv65" },
		{ name = "AstreiaAdminTestV7", primary = "/testv7", secondary = "!testv7" },
		{ name = "AstreiaAdminTestAuras", primary = "/testauras", secondary = "!testauras" },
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

-- ============================================================================
-- RemoteFunction: RequestAdminAction (Server-Locked In-Game Admin Panel)
-- ============================================================================

local function handleAdminPanelAction(
	player: Player,
	payload: any
): Types.ApiResponse<Types.AdminActionResultData>
	if not isAuthorizedAdmin(player) then
		SecurityGuard.RecordSuspiciousActivity(player, "UnauthorizedAdminPanel")
		return ServerUtils.Err("ERR_NOT_AUTHORIZED", "Accès réservé aux administrateurs.")
	end

	if not SecurityGuard.CheckRateLimit(player, "AdminCommand", 25) then
		return SecurityGuard.RateLimitedError()
	end

	local payloadTbl = SecurityGuard.ValidateTable(payload)
	if not payloadTbl or type(payloadTbl.action) ~= "string" then
		return ServerUtils.Err("ERR_INVALID_PAYLOAD", "Action admin invalide.")
	end

	local action = string.lower(payloadTbl.action :: string)
	local args: { [string]: any } = if type(payloadTbl.args) == "table" then payloadTbl.args :: { [string]: any } else {}

	if action == "boost_luck" then
		local rawMult = tonumber(args.mult) or 5.0
		local rawDur = tonumber(args.duration) or 600
		local mult = math.clamp(rawMult, MIN_BOOST_LUCK, MAX_BOOST_LUCK)
		local dur = math.clamp(math.floor(rawDur), MIN_BOOST_DURATION, MAX_BOOST_DURATION)
		local dailyLogin = Services.GetOptional("DailyLoginManager") :: ServerTypes.DailyLoginManagerApi?
		if not dailyLogin then
			return ServerUtils.Err("ERR_INTERNAL", "DailyLoginManager indisponible.")
		end
		local label = string.format("Boost Admin (Chance x%.0f)", mult)
		local granted = dailyLogin.GrantTemporaryBoost(player, "AdminBoost", label, mult, 0, dur)
		if not granted then
			return ServerUtils.Err("ERR_INTERNAL", "Impossible d'appliquer le boost.")
		end
		return ServerUtils.Ok({
			message = string.format("Boost Luck x%.0f activé (%d min) !", mult, math.max(1, math.floor(dur / 60))),
		})
	elseif action == "add_stardust" then
		local rawAmt = tonumber(args.amount) or 100_000
		local amount = math.clamp(math.floor(rawAmt), MIN_STARDUST_GRANT, MAX_STARDUST_GRANT)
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
		if not ok then
			return ServerUtils.Err(errCode or "ERR_INTERNAL", errMsg or "Échec ajout Stardust.")
		end
		return ServerUtils.Ok({
			message = string.format("+%d Stardust ajoutés (Total: %d)", amount, newTotal),
		})
	elseif action == "golden_hour" then
		local dur = math.clamp(math.floor(tonumber(args.duration) or 900), 30, 3600)
		local goldenHour = Services.GetOptional("GoldenHourManager") :: ServerTypes.GoldenHourManagerApi?
		if not goldenHour then
			return ServerUtils.Err("ERR_INTERNAL", "GoldenHourManager indisponible.")
		end
		goldenHour.TriggerForAdmin(player, dur)
		return ServerUtils.Ok({
			message = string.format("Heure Dorée activée (x2 Stardust + Météores, %d min) !", math.max(1, math.floor(dur / 60))),
		})
	elseif action == "trigger_ritual" then
		local ritualManager = Services.GetOptional("RitualEventManager") :: ServerTypes.RitualEventManagerApi?
		if not ritualManager then
			return ServerUtils.Err("ERR_INTERNAL", "RitualEventManager indisponible.")
		end
		ritualManager.TriggerBlessingForAdmin(player)
		return ServerUtils.Ok({
			message = "Bénédiction Cosmique (Rituel x4 Luck) activée !",
		})
	elseif action == "set_streak" then
		local targetStreak = math.clamp(math.floor(tonumber(args.streak) or 10), 0, 25)
		local catchValidator = Services.GetOptional("CatchValidator") :: ServerTypes.CatchValidatorApi?
		if not catchValidator then
			return ServerUtils.Err("ERR_INTERNAL", "CatchValidator indisponible.")
		end
		local appliedStreak, luckBonus = catchValidator.SetAdminStreak(player, targetStreak)
		return ServerUtils.Ok({
			message = string.format("Série Perfect x%d activée (+%d%% Luck) !", appliedStreak, math.floor(luckBonus * 100 + 0.5)),
		})
	elseif action == "unlock_all_auras" then
		local auraService = Services.GetOptional("AuraService") :: ServerTypes.AuraServiceApi?
		if not auraService then
			return ServerUtils.Err("ERR_INTERNAL", "AuraService indisponible.")
		end
		local newlyGranted = 0
		for _, auraCfg in AuraConfig.Auras do
			if auraService.GrantAura(player, auraCfg.Id) then
				newlyGranted += 1
			end
		end
		return ServerUtils.Ok({
			message = if newlyGranted > 0
				then string.format("%d nouvelle(s) Aura(s) Céleste(s) débloquée(s) (7/7 disponibles) !", newlyGranted)
				else "Les 7 Auras Célestes sont déjà débloquées dans ta garde-robe !",
		})
	elseif action == "equip_aura" then
		local auraService = Services.GetOptional("AuraService") :: ServerTypes.AuraServiceApi?
		if not auraService then
			return ServerUtils.Err("ERR_INTERNAL", "AuraService indisponible.")
		end
		local rawAuraId = if type(args.auraId) == "string" then args.auraId :: string else ""
		-- Clear any /adminaura test preview so the real equipped aura shows immediately.
		player:SetAttribute(AURA_PREVIEW_ATTRIBUTE, nil)
		if rawAuraId == "" then
			local ok, errCode, errMsg = auraService.EquipAura(player, "")
			if not ok then
				return ServerUtils.Err(errCode or "ERR_INTERNAL", errMsg or "Impossible de retirer l'aura.")
			end
			return ServerUtils.Ok({ message = "Aura retirée." })
		end
		local matchedAuraId = auraLookupByLower[string.lower(rawAuraId)]
		if not matchedAuraId then
			return ServerUtils.Err("ERR_INVALID_AURA", "Aura inconnue : " .. rawAuraId)
		end
		auraService.GrantAura(player, matchedAuraId)
		local ok, errCode, errMsg = auraService.EquipAura(player, matchedAuraId)
		if not ok then
			return ServerUtils.Err(errCode or "ERR_INTERNAL", errMsg or "Impossible d'équiper l'aura.")
		end
		local auraCfg = AuraConfig.AurasById[matchedAuraId]
		return ServerUtils.Ok({
			message = "Aura équipée : " .. (if auraCfg then auraCfg.DisplayName else matchedAuraId),
		})
	elseif action == "drop_star" then
		local rawStarId = if type(args.starId) == "string" then args.starId :: string else "AstreiaHeart"
		local rawMutId = if type(args.mutationId) == "string" then args.mutationId :: string else "Celestial"
		local matchedStar = starLookupByLower[string.lower(rawStarId)]
		if not matchedStar then
			return ServerUtils.Err("ERR_STAR_NOT_FOUND", "Étoile inconnue : " .. rawStarId)
		end
		handleAdminDrop(player, matchedStar, rawMutId, "Gacha")
		local starCfg = Config.StarsById[matchedStar]
		return ServerUtils.Ok({
			message = string.format(
				"Étoile reçue : %s (%s)",
				if starCfg then starCfg.DisplayName else matchedStar,
				if string.lower(rawMutId) == "none" then "Sans mutation" else rawMutId
			),
		})
	elseif action == "unlock_all_codex" then
		handleTestV7(player, "constellation", "all")
		return ServerUtils.Ok({
			message = "Codex complet (14/14 étoiles) + 5 Constellations allumées !",
		})
	elseif action == "unlock_all_lore" then
		local loreManager = Services.GetOptional("LoreManager") :: ServerTypes.LoreManagerApi?
		if not loreManager then
			return ServerUtils.Err("ERR_INTERNAL", "LoreManager indisponible.")
		end
		local newlyCollected = loreManager.CollectAllForPlayer(player)
		return ServerUtils.Ok({
			message = string.format("Carnet Lore complet (%d/10, +%d nouveau(x)) !", #Config.LoreFragments, newlyCollected),
		})
	elseif action == "star_burst" then
		local count = math.clamp(math.floor(tonumber(args.count) or 10), MIN_BURST_COUNT, MAX_BURST_COUNT)
		local playerPos = SecurityGuard.GetAlivePlayerPosition(player)
		if not playerPos then
			return ServerUtils.Err("ERR_INTERNAL", "Position personnage introuvable.")
		end
		local spawned = StarSpawner.SpawnAdminBurst(playerPos, count)
		return ServerUtils.Ok({
			message = string.format("Pluie de %d étoile(s) invoquée autour de toi !", spawned),
		})
	elseif action == "set_weather" then
		local rawWeather = if type(args.weatherId) == "string" then args.weatherId :: string else "AuroraBorealis"
		local weatherId = weatherLookupByLower[string.lower(rawWeather)]
		if not weatherId then
			return ServerUtils.Err("ERR_INVALID_PAYLOAD", "Météo inconnue : " .. rawWeather)
		end
		local dur = math.clamp(math.floor(tonumber(args.duration) or 300), MIN_WEATHER_DURATION, MAX_WEATHER_DURATION)
		local ok = WeatherSystem.ForceWeather(weatherId, dur)
		if not ok then
			return ServerUtils.Err("ERR_INTERNAL", "Impossible de changer la météo.")
		end
		local weatherCfg = Config.WeathersById[weatherId]
		return ServerUtils.Ok({
			message = "Météo activée : " .. (if weatherCfg then weatherCfg.DisplayName else weatherId),
		})
	elseif action == "spawn_comet" then
		local cometEvent = Services.GetOptional("CometEvent") :: ServerTypes.CometEventApi?
		if not cometEvent then
			return ServerUtils.Err("ERR_INTERNAL", "CometEvent indisponible.")
		end
		local spawned = cometEvent.SpawnComet(nil)
		if not spawned then
			return ServerUtils.Err("ERR_COOLDOWN_ACTIVE", "Une Comète d'Astreia est déjà active !")
		end
		return ServerUtils.Ok({ message = "Comète d'Astreia invoquée !" })
	elseif action == "teleport" then
		local target = if type(args.target) == "string" then string.lower(args.target :: string) else "sanctuaryisle"
		if target == "telescope" then
			handleTestV7(player, "telescope")
			return ServerUtils.Ok({ message = "Téléporté au Télescope de l'Observatoire." })
		elseif target == "portal" then
			handleTestV7(player, "portal")
			return ServerUtils.Ok({ message = "Téléporté au Portail Céleste." })
		else
			local matchedIsland = islandLookupByLower[target]
			if not matchedIsland then
				return ServerUtils.Err("ERR_INVALID_PAYLOAD", "Destination inconnue : " .. target)
			end
			handleAdminTp(player, matchedIsland)
			local islandCfg = Config.IslandsById[matchedIsland]
			return ServerUtils.Ok({
				message = "Téléporté vers " .. (if islandCfg then islandCfg.DisplayName else matchedIsland),
			})
		end
	elseif action == "refresh_podiums" then
		local leaderboardBoard = Services.GetOptional("LeaderboardBoard") :: ServerTypes.LeaderboardBoardApi?
		if not leaderboardBoard then
			return ServerUtils.Err("ERR_INTERNAL", "LeaderboardBoard indisponible.")
		end
		leaderboardBoard.RefreshPodiums()
		return ServerUtils.Ok({ message = "Podiums Top 3 rafraîchis !" })
	end

	return ServerUtils.Err("ERR_INVALID_PAYLOAD", "Action admin inconnue : " .. action)
end

RequestAdminActionRemote.OnServerInvoke = handleAdminPanelAction

local function hookPlayer(player: Player)
	local userId = player.UserId
	player:SetAttribute("AstreiaIsAdmin", isAuthorizedAdmin(player))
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

print("[ASTREIA.AdminCommands] Actif — Commandes (/ ou !) : /adminweather | /admindrop | /adminstardust | /admincomet | /adminburst | /adminboost | /admintp | /adminperf | /adminritual | /admingoldenhour | /adminaura | /adminauraquality | /prelaunch | /testv3 | /testv5 | /testv65 | /testv7 | /testauras")
