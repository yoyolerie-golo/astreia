--!strict
--[[
	ASTREIA - Social, Flex, 3D Overhead & Global Announcements Manager (V2 Phase 5)
	Manages 3D player overhead flex badges (Title + Aura + Codex progress),
	orbital Star Companions (RequestEquipCompanion / PlayerCompanionChanged),
	server social roster snapshots (GetSocialRoster), and global + cross-server
	announcements (GlobalAnnouncement + MessagingService ASTREIA_MythicDrops_v1).
	ServerScriptService.Server.SocialManager
]]

local MessagingService = game:GetService("MessagingService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Types = require(Shared:WaitForChild("Types"))
local Remotes = require(Shared:WaitForChild("Remotes"))

local ServerFolder = assert(script.Parent, "[ASTREIA.SocialManager] script.Parent est introuvable.")
local Services = require(ServerFolder:WaitForChild("Services"))
local ServerUtils = require(ServerFolder:WaitForChild("ServerUtils"))
local ServerTypes = require(ServerFolder:WaitForChild("ServerTypes"))
local CodexRewards = require(ServerFolder:WaitForChild("CodexRewards"))
local SecurityGuard = require(ServerFolder:WaitForChild("SecurityGuard"))

-- ============================================================================
-- Dependencies & Remotes
-- ============================================================================

local DataStoreManager: ServerTypes.DataStoreManagerApi = Services.WaitFor("DataStoreManager")

local RequestEquipCompanionRemote = Remotes.GetFunction("RequestEquipCompanion")
local GetSocialRosterRemote = Remotes.GetFunction("GetSocialRoster")
local GetPlayerInspectRemote = Remotes.GetFunction("GetPlayerInspect")

local PlayerCompanionChangedEvent = Remotes.GetEvent("PlayerCompanionChanged")
local GlobalAnnouncementEvent = Remotes.GetEvent("GlobalAnnouncement")

-- ============================================================================
-- Constants & State
-- ============================================================================

local OVERHEAD_GUI_NAME = "AstreiaFlexOverhead"
local OVERHEAD_OFFSET = Vector3.new(0, 2.75, 0)
local OVERHEAD_SIZE = UDim2.fromOffset(230, 56)
local OVERHEAD_MAX_DISTANCE = 68

local COOLDOWN_EQUIP_COMPANION = 0.5
local COOLDOWN_GET_SOCIAL_ROSTER = 1.0
local COOLDOWN_GET_PLAYER_INSPECT = 0.75
local MAX_INSPECT_USER_ID = 1e15
local OFFLINE_NAME_CACHE_LIMIT = 256

local MUTATION_PRIORITY: { [Types.MutationId]: number } = {
	Lunar = 1,
	Astral = 2,
	Prismatic = 3,
	Celestial = 4,
}

local RARITY_ID_BY_ORDER: { [number]: Types.RarityId } = {}
for _, rarityCfg in ipairs(Config.Rarities) do
	RARITY_ID_BY_ORDER[rarityCfg.Order] = rarityCfg.Id
end

local MESSAGING_TOPIC_MYTHIC_DROPS = "ASTREIA_MythicDrops_v1"
local SERVER_JOB_ID: string = if game.JobId ~= "" then game.JobId else ("Studio_" .. ServerUtils.GenerateId())

local VALID_ANNOUNCEMENT_KINDS: { [string]: Types.GlobalAnnouncementKind } = {
	MythicDrop = "MythicDrop",
	LegendaryDrop = "LegendaryDrop",
	CelestialMutation = "CelestialMutation",
	IndexComplete = "IndexComplete",
	CometSpawned = "CometSpawned",
	WeatherEvent = "WeatherEvent",
}

local UI_BADGE_BG = Color3.fromRGB(18, 14, 34)
local UI_BADGE_STROKE = Color3.fromRGB(142, 130, 188)
local UI_TEXT_STROKE = Color3.fromRGB(14, 10, 26)
local UI_INDEX_HEX = "#D8D2F2"
local UI_MUTED_HEX = "#B8B0DC"

local cooldowns = ServerUtils.CreateCooldownTracker()
local characterConnections: { [number]: RBXScriptConnection } = {}
local offlineUsernameCache: { [number]: string } = {}
local offlineUsernameCacheCount = 0
local messagingAvailable = true
local hasWarnedMessaging = false

-- ============================================================================
-- Helpers
-- ============================================================================

local function getStarConfig(starId: string): Types.StarConfig?
	return (Config.StarsById :: { [string]: Types.StarConfig })[starId]
end

local function getMutationConfig(mutationId: string): Types.MutationConfig?
	return (Config.MutationsById :: { [string]: Types.MutationConfig })[mutationId]
end

local function getRarityConfig(rarityId: string): Types.RarityConfig?
	return (Config.RaritiesById :: { [string]: Types.RarityConfig })[rarityId]
end

local function getDisplayName(player: Player): string
	return if player.DisplayName ~= "" then player.DisplayName else player.Name
end

local function color3ToHex(color: Color3): string
	local r = math.clamp(math.floor(color.R * 255 + 0.5), 0, 255)
	local g = math.clamp(math.floor(color.G * 255 + 0.5), 0, 255)
	local b = math.clamp(math.floor(color.B * 255 + 0.5), 0, 255)
	return string.format("#%02X%02X%02X", r, g, b)
end

local function escapeRichText(text: string): string
	local escaped = string.gsub(text, "&", "&amp;")
	escaped = string.gsub(escaped, "<", "&lt;")
	escaped = string.gsub(escaped, ">", "&gt;")
	return escaped
end

local function warnMessagingOnce(context: string, errMsg: string)
	messagingAvailable = false
	if not hasWarnedMessaging then
		hasWarnedMessaging = true
		if RunService:IsStudio() then
			warn(string.format(
				"[ASTREIA.SocialManager] MessagingService indisponible en Studio (%s) — annonces locales uniquement : %s",
				context,
				errMsg
			))
		else
			warn(string.format(
				"[ASTREIA.SocialManager] Échec MessagingService (%s) : %s",
				context,
				errMsg
			))
		end
	end
end

-- ============================================================================
-- 3D Overhead Flex Display (AstreiaFlexOverhead)
-- ============================================================================

local function createOverheadBillboard(head: BasePart): BillboardGui
	local billboard = Instance.new("BillboardGui")
	billboard.Name = OVERHEAD_GUI_NAME
	billboard.Adornee = head
	billboard.StudsOffset = OVERHEAD_OFFSET
	billboard.Size = OVERHEAD_SIZE
	billboard.MaxDistance = OVERHEAD_MAX_DISTANCE
	billboard.AlwaysOnTop = false
	billboard.LightInfluence = 0
	billboard.ResetOnSpawn = false

	local container = Instance.new("Frame")
	container.Name = "Container"
	container.Size = UDim2.fromScale(1, 1)
	container.BackgroundTransparency = 1
	container.BorderSizePixel = 0
	container.Parent = billboard

	local layout = Instance.new("UIListLayout")
	layout.FillDirection = Enum.FillDirection.Vertical
	layout.HorizontalAlignment = Enum.HorizontalAlignment.Center
	layout.VerticalAlignment = Enum.VerticalAlignment.Bottom
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Padding = UDim.new(0, 3)
	layout.Parent = container

	-- Line 1: Equipped Title
	local titleLabel = Instance.new("TextLabel")
	titleLabel.Name = "TitleLabel"
	titleLabel.LayoutOrder = 1
	titleLabel.Size = UDim2.new(1, 0, 0, 24)
	titleLabel.BackgroundTransparency = 1
	titleLabel.Font = Enum.Font.GothamBold
	titleLabel.Text = ""
	titleLabel.TextColor3 = Color3.fromRGB(235, 240, 255)
	titleLabel.TextStrokeColor3 = UI_TEXT_STROKE
	titleLabel.TextStrokeTransparency = 0.2
	titleLabel.TextSize = 15
	titleLabel.TextTruncate = Enum.TextTruncate.AtEnd
	titleLabel.Visible = false
	titleLabel.Parent = container

	-- Line 2: Discreet Flex Badge (Equipped Aura + Codex Progress)
	local badgeFrame = Instance.new("Frame")
	badgeFrame.Name = "FlexBadge"
	badgeFrame.LayoutOrder = 2
	badgeFrame.AutomaticSize = Enum.AutomaticSize.X
	badgeFrame.Size = UDim2.new(0, 0, 0, 22)
	badgeFrame.BackgroundColor3 = UI_BADGE_BG
	badgeFrame.BackgroundTransparency = 0.35
	badgeFrame.BorderSizePixel = 0
	badgeFrame.Parent = container

	local badgeCorner = Instance.new("UICorner")
	badgeCorner.CornerRadius = UDim.new(1, 0)
	badgeCorner.Parent = badgeFrame

	local badgeStroke = Instance.new("UIStroke")
	badgeStroke.Name = "BadgeStroke"
	badgeStroke.Color = UI_BADGE_STROKE
	badgeStroke.Thickness = 1
	badgeStroke.Transparency = 0.45
	badgeStroke.Parent = badgeFrame

	local badgePadding = Instance.new("UIPadding")
	badgePadding.PaddingLeft = UDim.new(0, 10)
	badgePadding.PaddingRight = UDim.new(0, 10)
	badgePadding.Parent = badgeFrame

	local flexLabel = Instance.new("TextLabel")
	flexLabel.Name = "FlexLabel"
	flexLabel.AutomaticSize = Enum.AutomaticSize.X
	flexLabel.Size = UDim2.new(0, 0, 1, 0)
	flexLabel.BackgroundTransparency = 1
	flexLabel.Font = Enum.Font.GothamMedium
	flexLabel.RichText = true
	flexLabel.Text = ""
	flexLabel.TextColor3 = Color3.fromRGB(224, 218, 246)
	flexLabel.TextStrokeColor3 = UI_TEXT_STROKE
	flexLabel.TextStrokeTransparency = 0.35
	flexLabel.TextSize = 12
	flexLabel.Parent = badgeFrame

	billboard.Parent = head
	return billboard
end

local function updateOverheadOnHead(player: Player, head: BasePart)
	if player.Parent ~= Players or head.Parent == nil then
		return
	end

	local existing = head:FindFirstChild(OVERHEAD_GUI_NAME)
	local billboard: BillboardGui
	if existing and existing:IsA("BillboardGui") then
		billboard = existing
	else
		if existing then
			existing:Destroy()
		end
		billboard = createOverheadBillboard(head)
	end

	local container = billboard:FindFirstChild("Container")
	if not container then
		return
	end

	local titleLabel = container:FindFirstChild("TitleLabel")
	local badgeFrame = container:FindFirstChild("FlexBadge")
	if not titleLabel or not titleLabel:IsA("TextLabel") or not badgeFrame or not badgeFrame:IsA("Frame") then
		return
	end

	local flexLabel = badgeFrame:FindFirstChild("FlexLabel")
	local badgeStroke = badgeFrame:FindFirstChild("BadgeStroke")
	if not flexLabel or not flexLabel:IsA("TextLabel") then
		return
	end

	local profile = DataStoreManager.GetProfile(player)
	local totalStars = #Config.Stars
	local discoveredCount = if profile then CodexRewards.CountDiscoveredStars(profile) else 0

	-- Line 1: Equipped Title
	local titleCfg: Types.TitleConfig? = nil
	if profile and profile.EquippedTitle ~= nil then
		titleCfg = Config.TitlesById[profile.EquippedTitle]
	end

	if titleCfg then
		titleLabel.Text = titleCfg.DisplayName
		titleLabel.TextColor3 = titleCfg.Color
		titleLabel.Visible = true
	else
		titleLabel.Text = ""
		titleLabel.Visible = false
	end

	-- Line 2: Aura Name (tinted by AuraColor) + Index Progression (X/10)
	local auraCfg: Types.StarConfig? = nil
	if profile and profile.EquippedAura ~= nil then
		auraCfg = Config.StarsById[profile.EquippedAura]
	end

	if auraCfg then
		local auraHex = color3ToHex(auraCfg.AuraColor)
		flexLabel.Text = string.format(
			'<font color="%s">%s</font> <font color="%s">•</font> <font color="%s">%d/%d</font>',
			auraHex,
			escapeRichText(auraCfg.DisplayName),
			UI_MUTED_HEX,
			UI_INDEX_HEX,
			discoveredCount,
			totalStars
		)
		if badgeStroke and badgeStroke:IsA("UIStroke") then
			badgeStroke.Color = auraCfg.AuraColor
			badgeStroke.Transparency = 0.35
		end
	else
		flexLabel.Text = string.format(
			'<font color="%s">Codex %d/%d</font>',
			UI_INDEX_HEX,
			discoveredCount,
			totalStars
		)
		if badgeStroke and badgeStroke:IsA("UIStroke") then
			badgeStroke.Color = UI_BADGE_STROKE
			badgeStroke.Transparency = 0.45
		end
	end
end

local function refreshPlayerOverhead(player: Player)
	if player.Parent ~= Players then
		return
	end

	local character = player.Character
	if not character then
		return
	end

	local head = character:FindFirstChild("Head")
	if head and head:IsA("BasePart") then
		updateOverheadOnHead(player, head)
	end
end

local function attachOverheadToCharacter(player: Player, character: Model)
	task.spawn(function()
		local head = character:FindFirstChild("Head") or character:WaitForChild("Head", 5)
		if not head or not head:IsA("BasePart") then
			return
		end
		if player.Parent ~= Players or player.Character ~= character then
			return
		end

		updateOverheadOnHead(player, head)
	end)
end

local function setupPlayerOverhead(player: Player)
	local userId = player.UserId
	local existingConn = characterConnections[userId]
	if existingConn then
		existingConn:Disconnect()
		characterConnections[userId] = nil
	end

	characterConnections[userId] = player.CharacterAdded:Connect(function(character: Model)
		attachOverheadToCharacter(player, character)
	end)

	if player.Character then
		attachOverheadToCharacter(player, player.Character)
	end

	-- Refresh as soon as the player's profile finishes loading
	task.spawn(function()
		local profile = DataStoreManager.WaitForProfile(player, 15)
		if profile and player.Parent == Players then
			refreshPlayerOverhead(player)
		end
	end)
end

-- ============================================================================
-- Global Announcements & Cross-Server MessagingService
-- ============================================================================

local function buildDropAnnouncement(
	player: Player,
	starCfg: Types.StarConfig,
	rarityCfg: Types.RarityConfig,
	mutationId: Types.MutationId?,
	source: "Catch" | "Gacha"
): Types.GlobalAnnouncementPayload
	local displayName = getDisplayName(player)
	local actionVerb = if source == "Gacha" then "a invoqué" else "a capturé"
	local mutationCfg = if mutationId ~= nil then Config.MutationsById[mutationId] else nil

	local kind: Types.GlobalAnnouncementKind
	local title: string
	local message: string
	local accentColor: Color3

	if starCfg.Rarity == "Mythic" then
		kind = "MythicDrop"
		title = "DÉCOUVERTE MYTHIQUE"
		accentColor = rarityCfg.Color
		if mutationCfg then
			message = string.format(
				"%s %s %s (%s • %s) !",
				displayName,
				actionVerb,
				starCfg.DisplayName,
				rarityCfg.DisplayName,
				mutationCfg.DisplayName
			)
		else
			message = string.format(
				"%s %s %s (%s) !",
				displayName,
				actionVerb,
				starCfg.DisplayName,
				rarityCfg.DisplayName
			)
		end
	elseif starCfg.Rarity == "Legendary" then
		kind = "LegendaryDrop"
		title = "ÉTOILE LÉGENDAIRE"
		accentColor = rarityCfg.Color
		if mutationCfg then
			message = string.format(
				"%s %s %s (%s • %s) !",
				displayName,
				actionVerb,
				starCfg.DisplayName,
				rarityCfg.DisplayName,
				mutationCfg.DisplayName
			)
		else
			message = string.format(
				"%s %s %s (%s) !",
				displayName,
				actionVerb,
				starCfg.DisplayName,
				rarityCfg.DisplayName
			)
		end
	else
		kind = "CelestialMutation"
		title = "MUTATION CÉLESTE"
		local celestialCfg = Config.MutationsById.Celestial
		accentColor = if celestialCfg then celestialCfg.Color else rarityCfg.Color
		message = string.format(
			"%s %s %s avec la rare mutation Céleste !",
			displayName,
			actionVerb,
			starCfg.DisplayName
		)
	end

	return {
		kind = kind,
		title = title,
		message = message,
		accentColor = accentColor,
		crossServer = false,
		userId = player.UserId,
		displayName = displayName,
		starId = starCfg.Id,
		mutationId = mutationId,
		rarity = starCfg.Rarity,
	}
end

local function publishCrossServerAnnouncement(payload: Types.GlobalAnnouncementPayload)
	if not messagingAvailable then
		return
	end

	local wireData = {
		jobId = SERVER_JOB_ID,
		kind = payload.kind,
		title = payload.title,
		message = payload.message,
		colorR = payload.accentColor.R,
		colorG = payload.accentColor.G,
		colorB = payload.accentColor.B,
		userId = payload.userId,
		displayName = payload.displayName,
		starId = payload.starId,
		mutationId = payload.mutationId,
		rarity = payload.rarity,
	}

	task.spawn(function()
		local ok, err = pcall(function()
			MessagingService:PublishAsync(MESSAGING_TOPIC_MYTHIC_DROPS, wireData)
		end)
		if not ok then
			warnMessagingOnce("PublishAsync", tostring(err))
		end
	end)
end

local function subscribeCrossServerAnnouncements()
	task.spawn(function()
		local ok, err = pcall(function()
			MessagingService:SubscribeAsync(MESSAGING_TOPIC_MYTHIC_DROPS, function(envelope: any)
				if type(envelope) ~= "table" then
					return
				end

				local rawData = (envelope :: { [any]: any }).Data
				if type(rawData) ~= "table" then
					return
				end

				local data = rawData :: { [any]: any }
				if type(data.jobId) ~= "string" or data.jobId == SERVER_JOB_ID then
					return
				end

				local rawKind = data.kind
				local rawTitle = data.title
				local rawMessage = data.message
				if type(rawKind) ~= "string" or type(rawTitle) ~= "string" or type(rawMessage) ~= "string" then
					return
				end

				local kind = VALID_ANNOUNCEMENT_KINDS[rawKind]
				if not kind then
					return
				end

				local accentColor = Color3.fromRGB(255, 118, 196)
				if
					ServerUtils.IsFiniteNumber(data.colorR)
					and ServerUtils.IsFiniteNumber(data.colorG)
					and ServerUtils.IsFiniteNumber(data.colorB)
				then
					accentColor = Color3.new(
						math.clamp(data.colorR :: number, 0, 1),
						math.clamp(data.colorG :: number, 0, 1),
						math.clamp(data.colorB :: number, 0, 1)
					)
				end

				local starId: Types.StarId? = nil
				if type(data.starId) == "string" and getStarConfig(data.starId :: string) ~= nil then
					starId = data.starId :: Types.StarId
				end

				local mutationId: Types.MutationId? = nil
				if type(data.mutationId) == "string" and getMutationConfig(data.mutationId :: string) ~= nil then
					mutationId = data.mutationId :: Types.MutationId
				end

				local rarity: Types.RarityId? = nil
				if type(data.rarity) == "string" and getRarityConfig(data.rarity :: string) ~= nil then
					rarity = data.rarity :: Types.RarityId
				end

				local userId: number? = if ServerUtils.IsFiniteNumber(data.userId) then math.floor(data.userId :: number) else nil
				local displayName: string? = if type(data.displayName) == "string" then data.displayName :: string else nil

				local relayedPayload: Types.GlobalAnnouncementPayload = {
					kind = kind,
					title = rawTitle,
					message = rawMessage,
					accentColor = accentColor,
					crossServer = true,
					userId = userId,
					displayName = displayName,
					starId = starId,
					mutationId = mutationId,
					rarity = rarity,
				}
				GlobalAnnouncementEvent:FireAllClients(relayedPayload)
			end)
		end)

		if not ok then
			warnMessagingOnce("SubscribeAsync", tostring(err))
		end
	end)
end

-- ============================================================================
-- Public Service API (ServerTypes.SocialManagerApi)
-- ============================================================================

local function announceDrop(
	player: Player,
	starId: Types.StarId,
	mutationId: Types.MutationId?,
	source: "Catch" | "Gacha"
)
	local starCfg = Config.StarsById[starId]
	if not starCfg then
		return
	end

	local rarityCfg = Config.RaritiesById[starCfg.Rarity]
	if not rarityCfg then
		return
	end

	if starCfg.Rarity ~= "Legendary" and starCfg.Rarity ~= "Mythic" and mutationId ~= "Celestial" then
		return
	end

	local payload = buildDropAnnouncement(player, starCfg, rarityCfg, mutationId, source)
	GlobalAnnouncementEvent:FireAllClients(payload)

	if starCfg.Rarity == "Mythic" then
		publishCrossServerAnnouncement(payload)
	end
end

local function announceIndexComplete(player: Player)
	local displayName = getDisplayName(player)
	local totalStars = #Config.Stars
	local archivistTitle = Config.TitlesById.CelestialArchivist
	local accentColor = if archivistTitle then archivistTitle.Color else Color3.fromRGB(255, 152, 224)

	local payload: Types.GlobalAnnouncementPayload = {
		kind = "IndexComplete",
		title = "CODEX D'ASTREIA COMPLÉTÉ",
		message = string.format(
			"%s a complété 100 %% du Codex d'Astreia (%d/%d) !",
			displayName,
			totalStars,
			totalStars
		),
		accentColor = accentColor,
		crossServer = false,
		userId = player.UserId,
		displayName = displayName,
		starId = nil,
		mutationId = nil,
		rarity = nil,
	}

	GlobalAnnouncementEvent:FireAllClients(payload)
end

local function announceSystemEvent(
	kind: Types.GlobalAnnouncementKind,
	title: string,
	message: string,
	accentColor: Color3
)
	local payload: Types.GlobalAnnouncementPayload = {
		kind = kind,
		title = title,
		message = message,
		accentColor = accentColor,
		crossServer = false,
		userId = nil,
		displayName = nil,
		starId = nil,
		mutationId = nil,
		rarity = nil,
	}

	GlobalAnnouncementEvent:FireAllClients(payload)
end

local api: ServerTypes.SocialManagerApi = {
	RefreshPlayerOverhead = refreshPlayerOverhead,
	AnnounceDrop = announceDrop,
	AnnounceIndexComplete = announceIndexComplete,
	AnnounceSystemEvent = announceSystemEvent,
}

Services.Register("SocialManager", api)

-- ============================================================================
-- RemoteFunction: RequestEquipCompanion (NetworkContract G1)
-- ============================================================================

RequestEquipCompanionRemote.OnServerInvoke = function(
	player: Player,
	rawPayload: any
): Types.ApiResponse<Types.EquipCompanionResultData>
	if not SecurityGuard.CheckRateLimit(player, "RequestEquipCompanion", 16) then
		return SecurityGuard.RateLimitedError()
	end

	if not cooldowns:CheckAndConsume(player.UserId, "RequestEquipCompanion", COOLDOWN_EQUIP_COMPANION) then
		return ServerUtils.Err("ERR_COOLDOWN_ACTIVE", "Merci de patienter un instant avant de changer de compagnon.")
	end

	local payloadTbl = SecurityGuard.ValidateTable(rawPayload)
	if not payloadTbl then
		return ServerUtils.Err("ERR_INVALID_PAYLOAD", "Requête d'équipement de compagnon invalide.")
	end

	local rawStarId = payloadTbl.starId
	local targetStarId: Types.StarId? = nil
	if rawStarId ~= nil then
		local starIdStr = SecurityGuard.ValidateString(rawStarId, 1, 64)
		if not starIdStr then
			return ServerUtils.Err("ERR_INVALID_PAYLOAD", "Identifiant de compagnon invalide.")
		end
		if getStarConfig(starIdStr) == nil then
			return ServerUtils.Err("ERR_INVALID_AURA", "Cette étoile compagnon n'existe pas.")
		end
		targetStarId = starIdStr :: Types.StarId
	end

	local equippedCompanion: Types.StarId? = nil
	local ok, errCode, errMessage = DataStoreManager.MutateProfile(
		player,
		"EquipCompanion",
		function(profile: Types.PlayerProfile): (boolean, Types.ErrorCode?, string?)
			if targetStarId ~= nil then
				if (profile.UnlockedAuras[targetStarId] or 0) <= 0 then
					return false, "ERR_NOT_OWNED", "Tu dois d'abord découvrir cette étoile pour l'équiper en compagnon."
				end
			end

			profile.EquippedCompanion = targetStarId
			equippedCompanion = targetStarId
			return true, nil, nil
		end
	)

	if not ok then
		return ServerUtils.Err(errCode or "ERR_INTERNAL", errMessage or "Impossible d'équiper ce compagnon.")
	end

	local broadcastPayload: Types.PlayerCompanionChangedPayload = {
		userId = player.UserId,
		companionStarId = equippedCompanion,
	}
	PlayerCompanionChangedEvent:FireAllClients(broadcastPayload)

	local resultData: Types.EquipCompanionResultData = {
		equippedCompanion = equippedCompanion,
	}
	return ServerUtils.Ok(resultData)
end

-- ============================================================================
-- RemoteFunction: GetSocialRoster (NetworkContract G3)
-- ============================================================================

GetSocialRosterRemote.OnServerInvoke = function(player: Player): Types.ApiResponse<Types.SocialRosterData>
	if not SecurityGuard.CheckRateLimit(player, "GetSocialRoster", 10) then
		return SecurityGuard.RateLimitedError()
	end

	if not cooldowns:CheckAndConsume(player.UserId, "GetSocialRoster", COOLDOWN_GET_SOCIAL_ROSTER) then
		return ServerUtils.Err("ERR_COOLDOWN_ACTIVE", "Merci de patienter un instant avant de rafraîchir le registre social.")
	end

	local roster: { Types.PlayerSocialState } = {}
	for _, otherPlayer in ipairs(Players:GetPlayers()) do
		local profile = DataStoreManager.GetProfile(otherPlayer)
		if profile then
			table.insert(roster, {
				userId = otherPlayer.UserId,
				displayName = getDisplayName(otherPlayer),
				auraStarId = profile.EquippedAura,
				companionStarId = profile.EquippedCompanion,
				titleId = profile.EquippedTitle,
				discoveredCount = CodexRewards.CountDiscoveredStars(profile),
				bestRarityOrder = profile.Stats.BestRarityOrder,
			})
		end
	end

	local rosterData: Types.SocialRosterData = {
		players = roster,
	}
	return ServerUtils.Ok(rosterData)
end

-- ============================================================================
-- RemoteFunction: GetPlayerInspect (V6.5 Phase 3 — Domain O2)
-- ============================================================================

local function computeRarestStar(
	profile: Types.PlayerProfile
): (Types.StarId?, string?, Types.RarityId?, Types.MutationId?)
	local bestStarId: Types.StarId? = nil
	local bestStarName: string? = nil
	local bestRarity: Types.RarityId? = nil
	local bestMutationId: Types.MutationId? = nil
	local bestRarityOrder = -1
	local bestMutationRank = -1
	local bestStardustValue = -1

	local foundInInventory = false
	for _, entry in ipairs(profile.StarInventory) do
		local starCfg = getStarConfig(entry.StarId)
		local rarityCfg = if starCfg then getRarityConfig(starCfg.Rarity) else nil
		if starCfg and rarityCfg then
			foundInInventory = true
			local rarityOrder = rarityCfg.Order
			local mutationRank = if entry.MutationId ~= nil then (MUTATION_PRIORITY[entry.MutationId] or 0) else 0
			local stardustValue = if ServerUtils.IsFiniteNumber(entry.StardustValue)
				then entry.StardustValue
				else starCfg.BaseStardust

			local isBetter = rarityOrder > bestRarityOrder
				or (rarityOrder == bestRarityOrder and mutationRank > bestMutationRank)
				or (
					rarityOrder == bestRarityOrder
					and mutationRank == bestMutationRank
					and stardustValue > bestStardustValue
				)

			if isBetter then
				bestRarityOrder = rarityOrder
				bestMutationRank = mutationRank
				bestStardustValue = stardustValue
				bestStarId = starCfg.Id
				bestStarName = starCfg.DisplayName
				bestRarity = starCfg.Rarity
				bestMutationId = entry.MutationId
			end
		end
	end

	-- Fallback to Codex discovered stars (UnlockedAuras) when StarInventory is empty
	if not foundInInventory then
		for starId, amount in pairs(profile.UnlockedAuras) do
			if type(amount) == "number" and amount > 0 then
				local starCfg = getStarConfig(starId)
				local rarityCfg = if starCfg then getRarityConfig(starCfg.Rarity) else nil
				if starCfg and rarityCfg then
					local rarityOrder = rarityCfg.Order
					local baseValue = starCfg.BaseStardust
					if
						rarityOrder > bestRarityOrder
						or (rarityOrder == bestRarityOrder and baseValue > bestStardustValue)
					then
						bestRarityOrder = rarityOrder
						bestStardustValue = baseValue
						bestStarId = starCfg.Id
						bestStarName = starCfg.DisplayName
						bestRarity = starCfg.Rarity
						bestMutationId = nil
					end
				end
			end
		end
	end

	return bestStarId, bestStarName, bestRarity, bestMutationId
end

local function resolveOfflineUsername(userId: number): string
	local cached = offlineUsernameCache[userId]
	if cached then
		return cached
	end

	if userId <= 0 then
		return "Veilleur #" .. tostring(math.abs(userId))
	end

	local ok, fetched = pcall(function(): string
		return Players:GetNameFromUserIdAsync(userId)
	end)
	if ok and type(fetched) == "string" and fetched ~= "" then
		if offlineUsernameCacheCount >= OFFLINE_NAME_CACHE_LIMIT then
			table.clear(offlineUsernameCache)
			offlineUsernameCacheCount = 0
		end
		offlineUsernameCache[userId] = fetched
		offlineUsernameCacheCount += 1
		return fetched
	end

	return "Veilleur #" .. tostring(userId)
end

GetPlayerInspectRemote.OnServerInvoke = function(
	player: Player,
	rawPayload: any
): Types.ApiResponse<Types.PlayerInspectData>
	if not SecurityGuard.CheckRateLimit(player, "GetPlayerInspect", 10) then
		return SecurityGuard.RateLimitedError()
	end

	if not cooldowns:CheckAndConsume(player.UserId, "GetPlayerInspect", COOLDOWN_GET_PLAYER_INSPECT) then
		return ServerUtils.Err("ERR_COOLDOWN_ACTIVE", "Merci de patienter un instant avant d'inspecter un autre veilleur.")
	end

	local payloadTbl = SecurityGuard.ValidateTable(rawPayload)
	if not payloadTbl then
		return ServerUtils.Err("ERR_INVALID_PAYLOAD", "Requête d'inspection de joueur invalide.")
	end

	local rawTargetUserId = payloadTbl.targetUserId
	if not ServerUtils.IsFiniteNumber(rawTargetUserId) then
		return ServerUtils.Err("ERR_INVALID_PAYLOAD", "Identifiant de joueur invalide.")
	end

	local targetUserId = rawTargetUserId :: number
	if
		math.floor(targetUserId) ~= targetUserId
		or targetUserId == 0
		or math.abs(targetUserId) > MAX_INSPECT_USER_ID
		or (targetUserId < 0 and not RunService:IsStudio())
	then
		return ServerUtils.Err("ERR_INVALID_PAYLOAD", "Identifiant de joueur invalide.")
	end

	local targetPlayer = Players:GetPlayerByUserId(targetUserId)
	if targetPlayer and targetPlayer.Parent == Players then
		local profile = DataStoreManager.GetProfile(targetPlayer)
		if not profile then
			return ServerUtils.Err("ERR_PROFILE_NOT_LOADED", "Le profil de ce veilleur est encore en cours de chargement.")
		end

		local rarestStarId, rarestStarName, rarestRarity, rarestMutationId = computeRarestStar(profile)
		local titleId = profile.EquippedTitle
		local titleCfg = if titleId ~= nil then Config.TitlesById[titleId] else nil
		local titleName = if titleCfg then titleCfg.DisplayName else nil

		local canTrade = targetPlayer ~= player
		if canTrade then
			local tradeManager: ServerTypes.TradeManagerApi? = Services.GetOptional("TradeManager")
			if tradeManager and type(tradeManager.IsPlayerInTrade) == "function" then
				if
					tradeManager.IsPlayerInTrade(player.UserId)
					or tradeManager.IsPlayerInTrade(targetPlayer.UserId)
				then
					canTrade = false
				end
			end
		end

		local inspectData: Types.PlayerInspectData = {
			userId = targetPlayer.UserId,
			displayName = getDisplayName(targetPlayer),
			username = targetPlayer.Name,
			titleId = titleId,
			titleName = titleName,
			auraStarId = profile.EquippedAura,
			companionStarId = profile.EquippedCompanion,
			rarestStarId = rarestStarId,
			rarestStarName = rarestStarName,
			rarestRarity = rarestRarity,
			rarestMutationId = rarestMutationId,
			discoveredCount = CodexRewards.CountDiscoveredStars(profile),
			totalCaught = math.max(0, math.floor(profile.Stats.TotalStarsCaught or 0)),
			totalStardustEarned = math.max(0, math.floor(profile.Stats.TotalStardustEarned or 0)),
			isOnline = true,
			canTrade = canTrade,
		}
		return ServerUtils.Ok(inspectData)
	end

	-- Offline target (e.g. Global Leaderboard / 3D Podium player)
	local leaderboardBoard: ServerTypes.LeaderboardBoardApi? = Services.GetOptional("LeaderboardBoard")
	local summary: ServerTypes.OfflineLeaderboardSummary? = nil
	if leaderboardBoard and leaderboardBoard.GetCachedPlayerSummary then
		summary = leaderboardBoard.GetCachedPlayerSummary(targetUserId)
	end

	local username = if summary and summary.username and summary.username ~= ""
		then summary.username
		else resolveOfflineUsername(targetUserId)
	local displayName = if summary and summary.displayName and summary.displayName ~= ""
		then summary.displayName
		else username

	local titleId: Types.TitleId? = if summary then summary.titleId else nil
	local titleCfg = if titleId ~= nil then Config.TitlesById[titleId] else nil
	local titleName: string? = if titleCfg then titleCfg.DisplayName else nil

	local rarestStarId: Types.StarId? = nil
	local rarestStarName: string? = nil
	local rarestRarity: Types.RarityId? = nil
	if summary and summary.rarestStarId ~= nil then
		local starCfg = getStarConfig(summary.rarestStarId)
		if starCfg then
			rarestStarId = starCfg.Id
			rarestStarName = starCfg.DisplayName
			rarestRarity = starCfg.Rarity
		end
	elseif summary and summary.bestRarityOrder > 0 then
		rarestRarity = RARITY_ID_BY_ORDER[summary.bestRarityOrder]
	end

	local offlineInspectData: Types.PlayerInspectData = {
		userId = targetUserId,
		displayName = displayName,
		username = username,
		titleId = titleId,
		titleName = titleName,
		auraStarId = nil,
		companionStarId = if summary then summary.companionStarId else nil,
		rarestStarId = rarestStarId,
		rarestStarName = rarestStarName,
		rarestRarity = rarestRarity,
		rarestMutationId = nil,
		discoveredCount = if summary then summary.discoveredCount else 0,
		totalCaught = if summary then summary.totalCaught else 0,
		totalStardustEarned = if summary then summary.totalStardustEarned else 0,
		isOnline = false,
		canTrade = false,
	}
	return ServerUtils.Ok(offlineInspectData)
end

-- ============================================================================
-- Lifecycle & Initialization
-- ============================================================================

Players.PlayerAdded:Connect(setupPlayerOverhead)

for _, existingPlayer in ipairs(Players:GetPlayers()) do
	setupPlayerOverhead(existingPlayer)
end

Players.PlayerRemoving:Connect(function(player: Player)
	local userId = player.UserId
	cooldowns:ClearPlayer(userId)

	local conn = characterConnections[userId]
	if conn then
		conn:Disconnect()
		characterConnections[userId] = nil
	end
end)

subscribeCrossServerAnnouncements()
