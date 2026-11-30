--!strict
--[[
	ASTREIA - Studio-Only Developer Chat Commands
	Active exclusively when RunService:IsStudio() is true (no-op in production).
	Commands:
	  /stardust <1..1000000>
	  /weather <TwilightCalm|MeteorShower|AuroraBorealis|BloodMoon>
	  /pity <0..199>
	  /comet [SanctuaryIsle|WhisperingAtoll|CelestialSpire]
	  /tp <SanctuaryIsle|WhisperingAtoll|CelestialSpire>
	  /quests
	  /daily
	  /index <1..10>
	  /announce
	  /grantpass <DoubleLuck|VIPGolden|ExtraStorage50|AutoRollGacha>
	  /buyproduct <ServerMeteorShower|ServerAuroraBorealis|ServerBloodMoon|StardustPouchSmall|StardustPouchLarge>
	ServerScriptService.Server.StudioDevCommands
]]

local RunService = game:GetService("RunService")

-- Strictly disabled outside Roblox Studio
if not RunService:IsStudio() then
	return
end

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TextChatService = game:GetService("TextChatService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Types = require(Shared:WaitForChild("Types"))

local ServerFolder = assert(script.Parent, "[ASTREIA.StudioDevCommands] script.Parent est introuvable.")
local Services = require(ServerFolder:WaitForChild("Services"))
local ServerUtils = require(ServerFolder:WaitForChild("ServerUtils"))
local ServerTypes = require(ServerFolder:WaitForChild("ServerTypes"))
local CodexRewards = require(ServerFolder:WaitForChild("CodexRewards"))

-- ============================================================================
-- Dependencies
-- ============================================================================

local DataStoreManager: ServerTypes.DataStoreManagerApi = Services.WaitFor("DataStoreManager")
local WeatherSystem: ServerTypes.WeatherSystemApi = Services.WaitFor("WeatherSystem")
local CometEvent: ServerTypes.CometEventApi = Services.WaitFor("CometEvent")

-- ============================================================================
-- Constants & Helpers
-- ============================================================================

local MIN_STARDUST_GRANT = 1
local MAX_STARDUST_GRANT = 1_000_000
local MIN_PITY_VALUE = 0
local MAX_PITY_VALUE = Config.Gacha.HardPityThreshold - 1 -- 199

local weatherLookupByLower: { [string]: Types.WeatherId } = {}
for _, weatherCfg in ipairs(Config.Weathers) do
	weatherLookupByLower[string.lower(weatherCfg.Id)] = weatherCfg.Id
end

local islandLookupByLower: { [string]: Types.IslandId } = {}
for _, islandCfg in ipairs(Config.Islands) do
	islandLookupByLower[string.lower(islandCfg.Id)] = islandCfg.Id
end

local gamepassLookupByLower: { [string]: Types.GamepassKey } = {}
for _, passCfg in ipairs(Config.Gamepasses) do
	gamepassLookupByLower[string.lower(passCfg.Key)] = passCfg.Key
end

local devProductLookupByLower: { [string]: Types.DevProductKey } = {}
for _, prodCfg in ipairs(Config.DevProducts) do
	devProductLookupByLower[string.lower(prodCfg.Key)] = prodCfg.Key
end

local hookedUsers: { [number]: boolean } = {}

local function tokenize(message: string): { string }
	local tokens: { string } = {}
	for token in string.gmatch(message, "%S+") do
		table.insert(tokens, token)
	end
	return tokens
end

-- ============================================================================
-- Command Handlers
-- ============================================================================

local function handleStardustCommand(player: Player, rawArg: string?)
	local parsed = if rawArg then tonumber(rawArg) else nil
	if parsed == nil or not ServerUtils.IsFiniteNumber(parsed) then
		warn("[ASTREIA.StudioDevCommands] Usage : /stardust <montant> (ex: /stardust 5000)")
		return
	end

	local amount = math.clamp(math.floor(parsed), MIN_STARDUST_GRANT, MAX_STARDUST_GRANT)
	local newTotal = 0

	local ok, errCode, errMsg = DataStoreManager.MutateProfile(
		player,
		"StudioDevGrant",
		function(profile: Types.PlayerProfile): (boolean, Types.ErrorCode?, string?)
			profile.Stardust += amount
			profile.Stats.TotalStardustEarned += amount
			newTotal = profile.Stardust
			return true, nil, nil
		end
	)

	if ok then
		print(string.format(
			"[ASTREIA.StudioDevCommands] +%d Stardust accordés à %s (Total: %d).",
			amount,
			player.Name,
			newTotal
		))
	else
		warn(string.format(
			"[ASTREIA.StudioDevCommands] Échec /stardust pour %s (%s): %s",
			player.Name,
			tostring(errCode),
			tostring(errMsg)
		))
	end
end

local function handleWeatherCommand(player: Player, rawArg: string?)
	if not rawArg or #rawArg == 0 then
		warn("[ASTREIA.StudioDevCommands] Usage : /weather <TwilightCalm|MeteorShower|AuroraBorealis|BloodMoon>")
		return
	end

	local weatherId = weatherLookupByLower[string.lower(rawArg)]
	if not weatherId then
		warn(string.format(
			"[ASTREIA.StudioDevCommands] Météo inconnue '%s'. Valeurs valides : TwilightCalm, MeteorShower, AuroraBorealis, BloodMoon.",
			rawArg
		))
		return
	end

	local forced = WeatherSystem.ForceWeather(weatherId)
	if forced then
		print(string.format("[ASTREIA.StudioDevCommands] %s a forcé la météo sur '%s'.", player.Name, weatherId))
	else
		warn(string.format("[ASTREIA.StudioDevCommands] Impossible de forcer la météo sur '%s'.", weatherId))
	end
end

local function handlePityCommand(player: Player, rawArg: string?)
	local parsed = if rawArg then tonumber(rawArg) else nil
	if parsed == nil or not ServerUtils.IsFiniteNumber(parsed) then
		warn("[ASTREIA.StudioDevCommands] Usage : /pity <0..199> (ex: /pity 49 ou /pity 199)")
		return
	end

	local clampedHardPity = math.clamp(math.floor(parsed), MIN_PITY_VALUE, MAX_PITY_VALUE)
	local clampedSoftPity = math.min(clampedHardPity, Config.Gacha.PityThreshold - 1)

	local ok, errCode, errMsg = DataStoreManager.MutateProfile(
		player,
		"StudioDevPity",
		function(profile: Types.PlayerProfile): (boolean, Types.ErrorCode?, string?)
			profile.PityCounter = clampedSoftPity
			profile.HardPityCounter = clampedHardPity
			return true, nil, nil
		end
	)

	if ok then
		print(string.format(
			"[ASTREIA.StudioDevCommands] Pity de %s défini : PityCounter=%d, HardPityCounter=%d.",
			player.Name,
			clampedSoftPity,
			clampedHardPity
		))
	else
		warn(string.format(
			"[ASTREIA.StudioDevCommands] Échec /pity pour %s (%s): %s",
			player.Name,
			tostring(errCode),
			tostring(errMsg)
		))
	end
end

local function handleCometCommand(player: Player, rawArg: string?)
	local targetIslandId: Types.IslandId = "SanctuaryIsle"
	if rawArg and #rawArg > 0 then
		local matched = islandLookupByLower[string.lower(rawArg)]
		if not matched then
			warn(string.format(
				"[ASTREIA.StudioDevCommands] Île inconnue '%s'. Valeurs valides : SanctuaryIsle, WhisperingAtoll, CelestialSpire.",
				rawArg
			))
			return
		end
		targetIslandId = matched
	end

	local spawned = CometEvent.SpawnComet(targetIslandId)
	if spawned then
		print(string.format(
			"[ASTREIA.StudioDevCommands] %s a fait apparaître une Comète d'Astreia sur '%s'.",
			player.Name,
			targetIslandId
		))
	else
		warn(string.format(
			"[ASTREIA.StudioDevCommands] Impossible de faire apparaître une comète sur '%s' (une comète est peut-être déjà active).",
			targetIslandId
		))
	end
end

local function handleTpCommand(player: Player, rawArg: string?)
	if not rawArg or #rawArg == 0 then
		warn("[ASTREIA.StudioDevCommands] Usage : /tp <SanctuaryIsle|WhisperingAtoll|CelestialSpire>")
		return
	end

	local targetIslandId = islandLookupByLower[string.lower(rawArg)]
	if not targetIslandId then
		warn(string.format(
			"[ASTREIA.StudioDevCommands] Île inconnue '%s'. Valeurs valides : SanctuaryIsle, WhisperingAtoll, CelestialSpire.",
			rawArg
		))
		return
	end

	local islandCfg = Config.IslandsById[targetIslandId]
	if not islandCfg then
		warn(string.format("[ASTREIA.StudioDevCommands] Configuration introuvable pour '%s'.", targetIslandId))
		return
	end

	local character = player.Character
	local hrp = if character then character:FindFirstChild("HumanoidRootPart") else nil
	if not character or not hrp or not hrp:IsA("BasePart") then
		warn(string.format("[ASTREIA.StudioDevCommands] Personnage introuvable pour téléporter %s.", player.Name))
		return
	end

	hrp.AssemblyLinearVelocity = Vector3.zero
	character:PivotTo(CFrame.new(islandCfg.Center + Vector3.new(0, 5, 0)))
	print(string.format("[ASTREIA.StudioDevCommands] %s téléporté vers '%s'.", player.Name, targetIslandId))
end

local function handleQuestsCommand(player: Player)
	local questManager = Services.GetOptional("QuestManager") :: ServerTypes.QuestManagerApi?
	local progressionManager = Services.GetOptional("ProgressionManager") :: ServerTypes.ProgressionManagerApi?
	local resetAny = false

	if questManager then
		questManager.ResetPlayerQuests(player)
		resetAny = true
	else
		warn("[ASTREIA.StudioDevCommands] QuestManager indisponible — vœux cosmiques non réinitialisés.")
	end

	if progressionManager then
		local dailyOk = progressionManager.ResetPlayerDailyQuests(player)
		if dailyOk then
			resetAny = true
		else
			warn(string.format(
				"[ASTREIA.StudioDevCommands] Impossible de réinitialiser les quêtes journalières V2 pour %s.",
				player.Name
			))
		end
	else
		warn("[ASTREIA.StudioDevCommands] ProgressionManager indisponible — quêtes journalières V2 non réinitialisées.")
	end

	if resetAny then
		print(string.format(
			"[ASTREIA.StudioDevCommands] Quêtes (Vœux cosmiques + Quêtes journalières V2) réinitialisées pour %s.",
			player.Name
		))
	end
end

local function handleDailyCommand(player: Player)
	local resetOk = false
	local dailyLogin = Services.GetOptional("DailyLoginManager") :: ServerTypes.DailyLoginManagerApi?
	if dailyLogin then
		resetOk = dailyLogin.ResetForStudio(player)
	else
		local dailyShrine = Services.GetOptional("DailyRewardShrine") :: ServerTypes.DailyRewardShrineApi?
		if not dailyShrine then
			warn("[ASTREIA.StudioDevCommands] DailyLoginManager et DailyRewardShrine indisponibles — impossible de réinitialiser le coffre quotidien.")
			return
		end
		resetOk = dailyShrine.ResetPlayerDaily(player)
	end

	if resetOk then
		print(string.format(
			"[ASTREIA.StudioDevCommands] Coffre d'Offrande Quotidienne immédiatement ouvrable pour %s (Jour %s).",
			player.Name,
			tostring(player:GetAttribute("DailyStreakDay") or 1)
		))
	else
		warn(string.format(
			"[ASTREIA.StudioDevCommands] Impossible de réinitialiser l'offrande quotidienne pour %s.",
			player.Name
		))
	end
end

local function handleIndexCommand(player: Player, rawArg: string?)
	local totalStars = #Config.Stars
	local parsed = if rawArg then tonumber(rawArg) else nil
	if parsed == nil or not ServerUtils.IsFiniteNumber(parsed) then
		warn(string.format(
			"[ASTREIA.StudioDevCommands] Usage : /index <1..%d> (ex: /index 3, /index 5, /index 10)",
			totalStars
		))
		return
	end

	local targetCount = math.clamp(math.floor(parsed), 1, totalStars)
	local previousDiscoveredCount = 0
	local newDiscoveredCount = 0

	local ok, errCode, errMsg = DataStoreManager.MutateProfile(
		player,
		"StudioDevIndex",
		function(profile: Types.PlayerProfile): (boolean, Types.ErrorCode?, string?)
			previousDiscoveredCount = CodexRewards.CountDiscoveredStars(profile)
			for i = 1, targetCount do
				local starCfg = Config.Stars[i]
				if starCfg then
					if (profile.UnlockedAuras[starCfg.Id] or 0) == 0 then
						profile.UnlockedAuras[starCfg.Id] = 1
					end
				end
			end
			newDiscoveredCount = CodexRewards.CountDiscoveredStars(profile)
			return true, nil, nil
		end
	)

	if not ok then
		warn(string.format(
			"[ASTREIA.StudioDevCommands] Échec /index pour %s (%s): %s",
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

	print(string.format(
		"[ASTREIA.StudioDevCommands] Index de %s mis à jour : %d/%d étoiles découvertes (avant: %d).",
		player.Name,
		newDiscoveredCount,
		totalStars,
		previousDiscoveredCount
	))
end

local function handleAnnounceCommand(player: Player)
	local socialManager = Services.GetOptional("SocialManager") :: ServerTypes.SocialManagerApi?
	if not socialManager then
		warn("[ASTREIA.StudioDevCommands] SocialManager indisponible — impossible d'émettre l'annonce globale de test.")
		return
	end

	socialManager.AnnounceDrop(player, "AstreiaHeart", "Celestial", "Gacha")
	print(string.format(
		"[ASTREIA.StudioDevCommands] Annonce globale Mythique de test déclenchée par %s (AstreiaHeart • Celestial).",
		player.Name
	))
end

local function handleGrantPassCommand(player: Player, rawArg: string?)
	if not rawArg or #rawArg == 0 then
		warn("[ASTREIA.StudioDevCommands] Usage : /grantpass <DoubleLuck|VIPGolden|ExtraStorage50|AutoRollGacha>")
		return
	end

	local key = gamepassLookupByLower[string.lower(rawArg)]
	if not key then
		warn(string.format(
			"[ASTREIA.StudioDevCommands] Gamepass inconnu '%s'. Valeurs valides : DoubleLuck, VIPGolden, ExtraStorage50, AutoRollGacha.",
			rawArg
		))
		return
	end

	local monetization = Services.GetOptional("MonetizationManager") :: ServerTypes.MonetizationManagerApi?
	if not monetization then
		warn("[ASTREIA.StudioDevCommands] MonetizationManager indisponible — impossible de simuler le Gamepass.")
		return
	end

	local ok = monetization.SimulateGamepassGrant(player, key)
	if ok then
		print(string.format(
			"[ASTREIA.StudioDevCommands] Gamepass '%s' simulé et accordé à %s.",
			key,
			player.Name
		))
	else
		warn(string.format(
			"[ASTREIA.StudioDevCommands] Échec de simulation du Gamepass '%s' pour %s.",
			key,
			player.Name
		))
	end
end

local function handleBuyProductCommand(player: Player, rawArg: string?)
	if not rawArg or #rawArg == 0 then
		warn(
			"[ASTREIA.StudioDevCommands] Usage : /buyproduct <ServerMeteorShower|ServerAuroraBorealis|ServerBloodMoon|StardustPouchSmall|StardustPouchLarge>"
		)
		return
	end

	local key = devProductLookupByLower[string.lower(rawArg)]
	if not key then
		warn(string.format(
			"[ASTREIA.StudioDevCommands] Produit développeur inconnu '%s'. Valeurs valides : ServerMeteorShower, ServerAuroraBorealis, ServerBloodMoon, StardustPouchSmall, StardustPouchLarge.",
			rawArg
		))
		return
	end

	local monetization = Services.GetOptional("MonetizationManager") :: ServerTypes.MonetizationManagerApi?
	if not monetization then
		warn("[ASTREIA.StudioDevCommands] MonetizationManager indisponible — impossible de simuler le produit.")
		return
	end

	local ok, detail = monetization.SimulateDevProductPurchase(player, key)
	if ok then
		print(string.format(
			"[ASTREIA.StudioDevCommands] Produit '%s' simulé pour %s : %s",
			key,
			player.Name,
			detail
		))
	else
		warn(string.format(
			"[ASTREIA.StudioDevCommands] Échec de simulation du produit '%s' pour %s : %s",
			key,
			player.Name,
			detail
		))
	end
end

local lastCommandAt: { [number]: number } = {}

local function onPlayerChatted(player: Player, message: string)
	local prefix = string.sub(message, 1, 1)
	if prefix ~= "/" and prefix ~= "!" then
		return
	end

	local now = os.clock()
	if lastCommandAt[player.UserId] and (now - lastCommandAt[player.UserId]) < 0.15 then
		return
	end

	local tokens = tokenize(message)
	local command = tokens[1]
	if not command then
		return
	end

	local lowerCmd = string.lower(string.sub(command, 2))
	if lowerCmd == "stardust" then
		lastCommandAt[player.UserId] = now
		handleStardustCommand(player, tokens[2])
	elseif lowerCmd == "weather" then
		lastCommandAt[player.UserId] = now
		handleWeatherCommand(player, tokens[2])
	elseif lowerCmd == "pity" then
		lastCommandAt[player.UserId] = now
		handlePityCommand(player, tokens[2])
	elseif lowerCmd == "comet" then
		lastCommandAt[player.UserId] = now
		handleCometCommand(player, tokens[2])
	elseif lowerCmd == "tp" then
		lastCommandAt[player.UserId] = now
		handleTpCommand(player, tokens[2])
	elseif lowerCmd == "quests" then
		lastCommandAt[player.UserId] = now
		handleQuestsCommand(player)
	elseif lowerCmd == "daily" then
		lastCommandAt[player.UserId] = now
		handleDailyCommand(player)
	elseif lowerCmd == "index" then
		lastCommandAt[player.UserId] = now
		handleIndexCommand(player, tokens[2])
	elseif lowerCmd == "announce" then
		lastCommandAt[player.UserId] = now
		handleAnnounceCommand(player)
	elseif lowerCmd == "grantpass" then
		lastCommandAt[player.UserId] = now
		handleGrantPassCommand(player, tokens[2])
	elseif lowerCmd == "buyproduct" then
		lastCommandAt[player.UserId] = now
		handleBuyProductCommand(player, tokens[2])
	end
end

-- Register TextChatCommands so slash commands work reliably under modern TextChatService
local function registerTextChatCommands()
	local commandsFolder = TextChatService:WaitForChild("TextChatCommands", 10)
	if not commandsFolder then
		return
	end

	local defs = {
		{ name = "AstreiaDevStardust", primary = "/stardust", secondary = "!stardust" },
		{ name = "AstreiaDevWeather", primary = "/weather", secondary = "!weather" },
		{ name = "AstreiaDevPity", primary = "/pity", secondary = "!pity" },
		{ name = "AstreiaDevComet", primary = "/comet", secondary = "!comet" },
		{ name = "AstreiaDevTp", primary = "/tp", secondary = "!tp" },
		{ name = "AstreiaDevQuests", primary = "/quests", secondary = "!quests" },
		{ name = "AstreiaDevDaily", primary = "/daily", secondary = "!daily" },
		{ name = "AstreiaDevIndex", primary = "/index", secondary = "!index" },
		{ name = "AstreiaDevAnnounce", primary = "/announce", secondary = "!announce" },
		{ name = "AstreiaDevGrantPass", primary = "/grantpass", secondary = "!grantpass" },
		{ name = "AstreiaDevBuyProduct", primary = "/buyproduct", secondary = "!buyproduct" },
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
					onPlayerChatted(player, unfilteredText)
				end
			end)
		end
	end
end

task.spawn(function()
	pcall(registerTextChatCommands)
end)

-- ============================================================================
-- Lifecycle Hook
-- ============================================================================

local function hookPlayer(player: Player)
	local userId = player.UserId
	if hookedUsers[userId] then
		return
	end
	hookedUsers[userId] = true

	player.Chatted:Connect(function(message: string)
		onPlayerChatted(player, message)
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

print("[ASTREIA.StudioDevCommands] Actif (Studio) — Commandes : /stardust <1-1000000> | /weather <TwilightCalm|MeteorShower|AuroraBorealis|BloodMoon> | /pity <0-199> | /comet [SanctuaryIsle|WhisperingAtoll|CelestialSpire] | /tp <SanctuaryIsle|WhisperingAtoll|CelestialSpire> | /quests | /daily | /index <1-10> | /announce | /grantpass <DoubleLuck|VIPGolden|ExtraStorage50|AutoRollGacha> | /buyproduct <ServerMeteorShower|ServerAuroraBorealis|ServerBloodMoon|StardustPouchSmall|StardustPouchLarge>")
