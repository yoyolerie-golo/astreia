--!strict
--[[
	ASTREIA - 3D Global Leaderboard Board & GetLeaderboards API ("Tableau des Veilleurs")
	Creates a cozy stone-and-gold 3D stele on SanctuaryIsle (South-East) inside
	Workspace.SanctuaryBoards displaying Top 10 players across 3 global categories:
	  1. "Stardust" -> ASTREIA_TopStardust_v1 (TotalStardustEarned)
	  2. "Rarity"   -> ASTREIA_TopRarities_v1 (BestRarityOrder * 10000 + rarePlusUnlockedCount)
	  3. "Index"    -> ASTREIA_TopIndex_v1    (discoveredStars * 100 + discoveredMutations * 10)
	Backed by OrderedDataStore with automatic Studio/offline session fallback,
	plus the cached GetLeaderboards RemoteFunction (cooldown 2.0 s).
	ServerScriptService.Server.LeaderboardBoard
]]

local DataStoreService = game:GetService("DataStoreService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Types = require(Shared:WaitForChild("Types"))
local Remotes = require(Shared:WaitForChild("Remotes"))

local ServerFolder = assert(script.Parent, "[ASTREIA.LeaderboardBoard] script.Parent est introuvable.")
local Services = require(ServerFolder:WaitForChild("Services"))
local ServerUtils = require(ServerFolder:WaitForChild("ServerUtils"))
local ServerTypes = require(ServerFolder:WaitForChild("ServerTypes"))
local CodexRewards = require(ServerFolder:WaitForChild("CodexRewards"))
local SecurityGuard = require(ServerFolder:WaitForChild("SecurityGuard"))

-- Wait for core dependencies (StarSpawner ensures floating islands exist before raycasting)
local DataStoreManager: ServerTypes.DataStoreManagerApi = Services.WaitFor("DataStoreManager")
Services.WaitFor("StarSpawner")

local GetLeaderboardsRemote = Remotes.GetFunction("GetLeaderboards")
local PodiumUpdatedEvent = Remotes.GetEvent("PodiumUpdated")

-- ============================================================================
-- Constants & Types
-- ============================================================================

type LeaderboardTab = Types.LeaderboardCategory

type LeaderboardEntry = {
	UserId: number,
	DisplayName: string,
	Score: number,
}

type CachedPlayerMeta = {
	Username: string,
	DisplayName: string,
	TitleId: Types.TitleId?,
	CompanionStarId: Types.StarId?,
	RarestStarId: Types.StarId?,
	TotalCaught: number,
	TotalStardustEarned: number,
	DiscoveredCount: number,
	BestRarityOrder: number,
}

type RowRefs = {
	Frame: Frame,
	RankLabel: TextLabel,
	NameLabel: TextLabel,
	ValueLabel: TextLabel,
}

local BOARDS_FOLDER_NAME = "SanctuaryBoards"
local BOARD_MODEL_NAME = "LeaderboardBoard"

local BOARD_OFFSET_FROM_SANCTUARY = Vector3.new(22, 0, 28)
local BOARD_SIZE = Vector3.new(13, 9.5, 1.1)
local PEDESTAL_BASE_HEIGHT = 1.2
local PEDESTAL_STEP_HEIGHT = 0.5
local BORDER_THICKNESS = 0.24
local BORDER_DEPTH = 1.24

local RAYCAST_START_OFFSET_Y = 80
local RAYCAST_LENGTH = 160

local TOP_ENTRY_COUNT = 10
local PODIUM_ENTRY_COUNT = 3
local TAB_SWITCH_COOLDOWN_SECONDS = 1.0
local TAB_COOLDOWN_KEY = "LeaderboardTabSwitch"
local GET_LEADERBOARDS_COOLDOWN_SECONDS = 2.0
local GET_LEADERBOARDS_COOLDOWN_KEY = "GetLeaderboards"
local REFRESH_INTERVAL_SECONDS = if RunService:IsStudio() then 15 else 45
local PODIUM_LIVE_POLL_SECONDS = 3
local PODIUM_TRIGGER_ATTRIBUTES: { string } = {
	"CodexDiscoveredCount",
	"IntroSeen",
	"EquippedTitle",
	"EquippedCompanion",
	"EquippedAura",
	"PerfectCatchStreak",
}

local STORE_NAME_STARDUST = "ASTREIA_TopStardust_v1"
local STORE_NAME_RARITY = "ASTREIA_TopRarities_v1"
local STORE_NAME_INDEX = "ASTREIA_TopIndex_v1"
local STORE_NAME_CAPTURES = "ASTREIA_TopCaptures_v1"

local MUTATION_PRIORITY: { [Types.MutationId]: number } = {
	Lunar = 1,
	Astral = 2,
	Prismatic = 3,
	Celestial = 4,
}

local RARITY_ORDER_MULTIPLIER = 10000
local MAX_RARE_PLUS_SUBSCORE = 9999
local RARE_PLUS_MIN_ORDER = 3

local TAB_ORDER: { LeaderboardTab } = { "Stardust", "Rarity", "Index" }

local RARITY_NAME_BY_ORDER: { [number]: string } = {}
for _, rarityCfg in ipairs(Config.Rarities) do
	RARITY_NAME_BY_ORDER[rarityCfg.Order] = rarityCfg.DisplayName
end

-- Cozy Indigo & Gold Palette
local STONE_BOARD_COLOR = Color3.fromRGB(30, 25, 52)
local STONE_PEDESTAL_DARK = Color3.fromRGB(38, 32, 62)
local STONE_PEDESTAL_LIGHT = Color3.fromRGB(50, 42, 80)
local NEON_GOLD_COLOR = Color3.fromRGB(255, 212, 122)
local LIGHT_GOLD_COLOR = Color3.fromRGB(255, 224, 152)

local UI_BG_COLOR = Color3.fromRGB(18, 15, 34)
local UI_HEADER_BG = Color3.fromRGB(28, 23, 52)
local UI_ROW_EVEN = Color3.fromRGB(25, 21, 46)
local UI_ROW_ODD = Color3.fromRGB(31, 26, 56)
local UI_ROW_TOP3 = Color3.fromRGB(42, 34, 68)
local UI_TEXT_PRIMARY = Color3.fromRGB(246, 244, 255)
local UI_TEXT_MUTED = Color3.fromRGB(184, 178, 218)

local RANK_COLOR_GOLD = Color3.fromRGB(255, 214, 102)
local RANK_COLOR_SILVER = Color3.fromRGB(214, 226, 245)
local RANK_COLOR_BRONZE = Color3.fromRGB(228, 162, 108)
local RANK_COLOR_DEFAULT = Color3.fromRGB(190, 184, 226)

-- ============================================================================
-- State
-- ============================================================================

local stardustStore: OrderedDataStore? = nil
local rarityStore: OrderedDataStore? = nil
local indexStore: OrderedDataStore? = nil
local capturesStore: OrderedDataStore? = nil
local fallbackMode = false
local hasWarnedFallback = false
local isRefreshing = false

local activeTab: LeaderboardTab = "Stardust"
local lastUpdatedAt = workspace:GetServerTimeNow()

local cachedEntries: { [LeaderboardTab]: { LeaderboardEntry } } = {
	Stardust = {},
	Rarity = {},
	Index = {},
}
local cachedCapturesEntries: { LeaderboardEntry } = {}
local lastUploadedScores: { [LeaderboardTab]: { [number]: number } } = {
	Stardust = {},
	Rarity = {},
	Index = {},
}
local lastUploadedCaptures: { [number]: number } = {}
local currentPodiumEntries: { Types.PodiumEntryData } = {}
local currentPodiumCategory: string = "ServerCaptures"
local lastPodiumSignature: string = ""
local podiumRefreshQueued = false
local usernameCache: { [number]: string } = {}
local exactUsernameCache: { [number]: string } = {}
local playerMetaCache: { [number]: CachedPlayerMeta } = {}
local playerAttributeConnections: { [number]: { RBXScriptConnection } } = {}
local cooldowns = ServerUtils.CreateCooldownTracker()

-- UI references populated when the 3D board is built
local subtitleLabel: TextLabel? = nil
local modeBadgeLabel: TextLabel? = nil
local rowRefs: { RowRefs } = {}

-- ============================================================================
-- Helpers: Scoring, Formatting & Tab Cycling
-- ============================================================================

local function ensureBoardsFolder(): Folder
	local existing = workspace:FindFirstChild(BOARDS_FOLDER_NAME)
	if existing and existing:IsA("Folder") then
		return existing
	end

	local folder = Instance.new("Folder")
	folder.Name = BOARDS_FOLDER_NAME
	folder.Parent = workspace
	return folder
end

local function enableFallbackMode(reason: string)
	fallbackMode = true
	if not hasWarnedFallback then
		hasWarnedFallback = true
		warn(string.format(
			"[ASTREIA.LeaderboardBoard] OrderedDataStore indisponible, bascule en mode session locale : %s",
			reason
		))
	end
end

local function isStudioOfflineError(errStr: string): boolean
	local lower = string.lower(errStr)
	return string.find(lower, "studio access", 1, true) ~= nil
		or string.find(lower, "api services", 1, true) ~= nil
		or string.find(lower, "502", 1, true) ~= nil
		or string.find(lower, "403", 1, true) ~= nil
		or string.find(lower, "not published", 1, true) ~= nil
		or string.find(lower, "cannot be accessed", 1, true) ~= nil
end

local function formatNumber(value: number): string
	local rounded = math.max(0, math.floor(value + 0.5))
	local formatted = tostring(rounded)
	while true do
		local nextStr, replacements = string.gsub(formatted, "^(-?%d+)(%d%d%d)", "%1 %2")
		formatted = nextStr
		if replacements == 0 then
			break
		end
	end
	return formatted
end

local function formatCapturesStatLabel(value: number): string
	if not ServerUtils.IsFiniteNumber(value) then
		return "0 capture"
	end
	local count = math.max(0, math.floor(value + 0.5))
	local unit = if count <= 1 then "capture" else "captures"
	return string.format("%s %s", formatNumber(count), unit)
end

local function countDiscoveredMutations(profile: Types.PlayerProfile): number
	local count = 0
	for mutationId, amount in pairs(profile.DiscoveredMutations) do
		if amount > 0 and (Config.MutationsById :: { [string]: Types.MutationConfig })[mutationId] ~= nil then
			count += 1
		end
	end
	return count
end

local function countRarePlusUnlocked(profile: Types.PlayerProfile): number
	local total = 0
	for starId, amount in pairs(profile.UnlockedAuras) do
		if amount > 0 then
			local starCfg = (Config.StarsById :: { [string]: Types.StarConfig })[starId]
			if starCfg then
				local rarityCfg = Config.RaritiesById[starCfg.Rarity]
				if rarityCfg and rarityCfg.Order >= RARE_PLUS_MIN_ORDER then
					total += math.floor(amount)
				end
			end
		end
	end
	return math.min(MAX_RARE_PLUS_SUBSCORE, math.max(0, total))
end

local function computeProfileScore(tab: LeaderboardTab, profile: Types.PlayerProfile): number
	if tab == "Stardust" then
		return math.max(0, math.floor(profile.Stats.TotalStardustEarned))
	elseif tab == "Rarity" then
		local bestRarityOrder = math.max(0, math.floor(profile.Stats.BestRarityOrder))
		local rarePlusCount = countRarePlusUnlocked(profile)
		return bestRarityOrder * RARITY_ORDER_MULTIPLIER + rarePlusCount
	else
		local discoveredStars = CodexRewards.CountDiscoveredStars(profile)
		local discoveredMutations = countDiscoveredMutations(profile)
		return discoveredStars * 100 + discoveredMutations * 10
	end
end

local function formatScore(tab: LeaderboardTab, score: number): string
	local intScore = math.max(0, math.floor(score))
	if tab == "Stardust" then
		return formatNumber(intScore) .. " SD"
	elseif tab == "Rarity" then
		if intScore <= 0 then
			return "Aucun"
		end
		local bestOrder = math.floor(intScore / RARITY_ORDER_MULTIPLIER)
		local rareCount = intScore % RARITY_ORDER_MULTIPLIER
		local rarityName = RARITY_NAME_BY_ORDER[bestOrder]
		if not rarityName then
			if rareCount > 0 then
				return string.format("Rare+ • %s", formatNumber(rareCount))
			end
			return "Aucun"
		end
		if rareCount > 0 then
			return string.format("%s • %s", rarityName, formatNumber(rareCount))
		end
		return rarityName
	else
		local totalStars = #Config.Stars
		local totalMutations = #Config.Mutations
		local discoveredStars = math.clamp(math.floor(intScore / 100), 0, totalStars)
		local discoveredMutations = math.clamp(math.floor((intScore % 100) / 10), 0, totalMutations)
		return string.format("%d/%d • %d/%d Mut.", discoveredStars, totalStars, discoveredMutations, totalMutations)
	end
end

local function getNextTab(current: LeaderboardTab): LeaderboardTab
	if current == "Stardust" then
		return "Rarity"
	elseif current == "Rarity" then
		return "Index"
	end
	return "Stardust"
end

local function getTabSubtitle(tab: LeaderboardTab): string
	if tab == "Stardust" then
		return "Top Stardust (1/3)"
	elseif tab == "Rarity" then
		return "Top Raretés (2/3)"
	end
	return "Top Codex & Mutations (3/3)"
end

local function getRankColor(rank: number): Color3
	if rank == 1 then
		return RANK_COLOR_GOLD
	elseif rank == 2 then
		return RANK_COLOR_SILVER
	elseif rank == 3 then
		return RANK_COLOR_BRONZE
	end
	return RANK_COLOR_DEFAULT
end

local function resolvePlayerName(userId: number): string
	local onlinePlayer = Players:GetPlayerByUserId(userId)
	if onlinePlayer then
		local display = if onlinePlayer.DisplayName ~= "" then onlinePlayer.DisplayName else onlinePlayer.Name
		usernameCache[userId] = display
		exactUsernameCache[userId] = onlinePlayer.Name
		return display
	end

	local cached = usernameCache[userId]
	if cached then
		return cached
	end

	if userId <= 0 then
		local localName = "Veilleur #" .. tostring(math.abs(userId))
		usernameCache[userId] = localName
		exactUsernameCache[userId] = localName
		return localName
	end

	local ok, fetched = pcall(function(): string
		return Players:GetNameFromUserIdAsync(userId)
	end)
	if ok and type(fetched) == "string" and fetched ~= "" then
		usernameCache[userId] = fetched
		exactUsernameCache[userId] = fetched
		return fetched
	end

	return "Veilleur #" .. tostring(userId)
end

local function resolveExactUsername(userId: number): string
	local onlinePlayer = Players:GetPlayerByUserId(userId)
	if onlinePlayer then
		exactUsernameCache[userId] = onlinePlayer.Name
		return onlinePlayer.Name
	end

	local cached = exactUsernameCache[userId]
	if cached then
		return cached
	end

	local resolved = resolvePlayerName(userId)
	return exactUsernameCache[userId] or resolved
end

local function findRarestStarId(profile: Types.PlayerProfile): Types.StarId?
	local bestStarId: Types.StarId? = nil
	local bestRarityOrder = -1
	local bestMutationRank = -1
	local bestStardustValue = -1

	local foundInInventory = false
	for _, entry in ipairs(profile.StarInventory) do
		local starCfg = (Config.StarsById :: { [string]: Types.StarConfig })[entry.StarId]
		local rarityCfg = if starCfg then Config.RaritiesById[starCfg.Rarity] else nil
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
			end
		end
	end

	if not foundInInventory then
		for starId, amount in pairs(profile.UnlockedAuras) do
			if type(amount) == "number" and amount > 0 then
				local starCfg = (Config.StarsById :: { [string]: Types.StarConfig })[starId]
				local rarityCfg = if starCfg then Config.RaritiesById[starCfg.Rarity] else nil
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
					end
				end
			end
		end
	end

	return bestStarId
end

local function updatePlayerMetaCache(player: Player, profile: Types.PlayerProfile): CachedPlayerMeta
	local displayName = if player.DisplayName ~= "" then player.DisplayName else player.Name
	usernameCache[player.UserId] = displayName
	exactUsernameCache[player.UserId] = player.Name

	local meta: CachedPlayerMeta = {
		Username = player.Name,
		DisplayName = displayName,
		TitleId = profile.EquippedTitle,
		CompanionStarId = profile.EquippedCompanion,
		RarestStarId = findRarestStarId(profile),
		TotalCaught = math.max(0, math.floor(profile.Stats.TotalStarsCaught or 0)),
		TotalStardustEarned = math.max(0, math.floor(profile.Stats.TotalStardustEarned or 0)),
		DiscoveredCount = CodexRewards.CountDiscoveredStars(profile),
		BestRarityOrder = math.max(0, math.floor(profile.Stats.BestRarityOrder or 0)),
	}
	playerMetaCache[player.UserId] = meta
	return meta
end

local function findGroundY(boardsFolder: Folder, x: number, z: number, fallbackY: number): number
	local excluded: { Instance } = { boardsFolder }

	local spawnedStars = workspace:FindFirstChild("SpawnedStars")
	if spawnedStars then
		table.insert(excluded, spawnedStars)
	end

	for _, player in ipairs(Players:GetPlayers()) do
		if player.Character then
			table.insert(excluded, player.Character)
		end
	end

	local rayParams = RaycastParams.new()
	rayParams.FilterType = Enum.RaycastFilterType.Exclude
	rayParams.FilterDescendantsInstances = excluded

	local origin = Vector3.new(x, fallbackY + RAYCAST_START_OFFSET_Y, z)
	local direction = Vector3.new(0, -RAYCAST_LENGTH, 0)
	local result = workspace:Raycast(origin, direction, rayParams)
	if result then
		return result.Position.Y
	end

	return fallbackY
end

local function createStaticPart(
	parent: Instance,
	name: string,
	size: Vector3,
	cframe: CFrame,
	color: Color3,
	material: Enum.Material,
	canCollide: boolean
): Part
	local part = Instance.new("Part")
	part.Name = name
	part.Size = size
	part.CFrame = cframe
	part.Color = color
	part.Material = material
	part.Anchored = true
	part.CanCollide = canCollide
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	part.Parent = parent
	return part
end

-- ============================================================================
-- SurfaceGui Rendering
-- ============================================================================

local function renderBoard()
	if subtitleLabel then
		subtitleLabel.Text = getTabSubtitle(activeTab)
	end

	if modeBadgeLabel then
		modeBadgeLabel.Text = if fallbackMode then "Session locale" else "Classement mondial"
	end

	local entries = cachedEntries[activeTab]
	for rank = 1, TOP_ENTRY_COUNT do
		local row = rowRefs[rank]
		if row then
			local entry = entries[rank]
			local rankColor = getRankColor(rank)

			row.RankLabel.Text = "#" .. tostring(rank)
			row.RankLabel.TextColor3 = rankColor

			if entry then
				row.NameLabel.Text = entry.DisplayName
				row.NameLabel.TextColor3 = if rank <= 3 then rankColor else UI_TEXT_PRIMARY
				row.ValueLabel.Text = formatScore(activeTab, entry.Score)
				row.ValueLabel.TextColor3 = if rank <= 3 then NEON_GOLD_COLOR else UI_TEXT_PRIMARY
				row.Frame.BackgroundColor3 = if rank <= 3
					then UI_ROW_TOP3
					elseif rank % 2 == 0 then UI_ROW_EVEN
					else UI_ROW_ODD
			else
				row.NameLabel.Text = if rank == 1 then "En attente de veilleurs..." else "—"
				row.NameLabel.TextColor3 = UI_TEXT_MUTED
				row.ValueLabel.Text = "—"
				row.ValueLabel.TextColor3 = UI_TEXT_MUTED
				row.Frame.BackgroundColor3 = if rank % 2 == 0 then UI_ROW_EVEN else UI_ROW_ODD
			end
		end
	end
end

-- ============================================================================
-- 3D Stele & SurfaceGui Construction
-- ============================================================================

local function buildLeaderboardBoard(boardsFolder: Folder)
	local existing = boardsFolder:FindFirstChild(BOARD_MODEL_NAME)
	if existing then
		existing:Destroy()
	end

	local sanctuary = Config.IslandsById.SanctuaryIsle
	local targetPos = sanctuary.Center + BOARD_OFFSET_FROM_SANCTUARY
	local groundY = findGroundY(boardsFolder, targetPos.X, targetPos.Z, sanctuary.Center.Y)

	local totalPedestalHeight = PEDESTAL_BASE_HEIGHT + PEDESTAL_STEP_HEIGHT
	local boardCenterY = groundY + totalPedestalHeight + (BOARD_SIZE.Y * 0.5)

	local boardOrigin = Vector3.new(targetPos.X, boardCenterY, targetPos.Z)
	local lookTarget = Vector3.new(sanctuary.Center.X, boardCenterY, sanctuary.Center.Z)
	local boardCFrame = if (lookTarget - boardOrigin).Magnitude > 0.01
		then CFrame.lookAt(boardOrigin, lookTarget)
		else CFrame.new(boardOrigin)

	local model = Instance.new("Model")
	model.Name = BOARD_MODEL_NAME
	model.Parent = boardsFolder

	-- Main dark indigo stone board
	local boardPart = createStaticPart(
		model,
		"BoardFrame",
		BOARD_SIZE,
		boardCFrame,
		STONE_BOARD_COLOR,
		Enum.Material.SmoothPlastic,
		true
	)
	model.PrimaryPart = boardPart

	-- Grounded stepped pedestal
	local baseOffsetY = -(BOARD_SIZE.Y * 0.5) - PEDESTAL_STEP_HEIGHT - (PEDESTAL_BASE_HEIGHT * 0.5)
	createStaticPart(
		model,
		"PedestalBase",
		Vector3.new(11.8, PEDESTAL_BASE_HEIGHT, 2.4),
		boardCFrame * CFrame.new(0, baseOffsetY, 0),
		STONE_PEDESTAL_DARK,
		Enum.Material.Slate,
		true
	)

	local stepOffsetY = -(BOARD_SIZE.Y * 0.5) - (PEDESTAL_STEP_HEIGHT * 0.5)
	createStaticPart(
		model,
		"PedestalStep",
		Vector3.new(10.2, PEDESTAL_STEP_HEIGHT, 1.8),
		boardCFrame * CFrame.new(0, stepOffsetY, 0),
		STONE_PEDESTAL_LIGHT,
		Enum.Material.SmoothPlastic,
		true
	)

	-- Neon gold perimeter trim (frames the outer edge so it never overlaps the SurfaceGui)
	local halfW = BOARD_SIZE.X * 0.5
	local halfH = BOARD_SIZE.Y * 0.5
	local halfTrim = BORDER_THICKNESS * 0.5

	createStaticPart(
		model,
		"BorderTop",
		Vector3.new(BOARD_SIZE.X + BORDER_THICKNESS * 2, BORDER_THICKNESS, BORDER_DEPTH),
		boardCFrame * CFrame.new(0, halfH + halfTrim, 0),
		NEON_GOLD_COLOR,
		Enum.Material.Neon,
		false
	)
	createStaticPart(
		model,
		"BorderBottom",
		Vector3.new(BOARD_SIZE.X + BORDER_THICKNESS * 2, BORDER_THICKNESS, BORDER_DEPTH),
		boardCFrame * CFrame.new(0, -halfH - halfTrim, 0),
		NEON_GOLD_COLOR,
		Enum.Material.Neon,
		false
	)
	createStaticPart(
		model,
		"BorderLeft",
		Vector3.new(BORDER_THICKNESS, BOARD_SIZE.Y, BORDER_DEPTH),
		boardCFrame * CFrame.new(-halfW - halfTrim, 0, 0),
		NEON_GOLD_COLOR,
		Enum.Material.Neon,
		false
	)
	createStaticPart(
		model,
		"BorderRight",
		Vector3.new(BORDER_THICKNESS, BOARD_SIZE.Y, BORDER_DEPTH),
		boardCFrame * CFrame.new(halfW + halfTrim, 0, 0),
		NEON_GOLD_COLOR,
		Enum.Material.Neon,
		false
	)

	-- Soft warm PointLight in front of the board
	local lightAttachment = Instance.new("Attachment")
	lightAttachment.Name = "LightAttachment"
	lightAttachment.Position = Vector3.new(0, 0.8, -2.6)
	lightAttachment.Parent = boardPart

	local pointLight = Instance.new("PointLight")
	pointLight.Name = "BoardGlow"
	pointLight.Color = LIGHT_GOLD_COLOR
	pointLight.Brightness = 1.25
	pointLight.Range = 18
	pointLight.Shadows = false
	pointLight.Parent = lightAttachment

	-- ProximityPrompt mounted at comfortable interaction height in front of the board
	local promptAttachment = Instance.new("Attachment")
	promptAttachment.Name = "PromptAttachment"
	promptAttachment.Position = Vector3.new(0, -1.6, -0.75)
	promptAttachment.Parent = boardPart

	local prompt = Instance.new("ProximityPrompt")
	prompt.Name = "ToggleLeaderboardTabPrompt"
	prompt.ActionText = "Changer d'onglet"
	prompt.ObjectText = "Tableau des Veilleurs"
	prompt.HoldDuration = 0
	prompt.MaxActivationDistance = 16
	prompt.RequiresLineOfSight = false
	prompt.Parent = promptAttachment

	prompt.Triggered:Connect(function(player: Player)
		if not cooldowns:CheckAndConsume(player.UserId, TAB_COOLDOWN_KEY, TAB_SWITCH_COOLDOWN_SECONDS) then
			return
		end

		activeTab = getNextTab(activeTab)
		renderBoard()
	end)

	-- SurfaceGui on the front face (650 x 475 px at 50 PixelsPerStud)
	local surfaceGui = Instance.new("SurfaceGui")
	surfaceGui.Name = "LeaderboardSurfaceGui"
	surfaceGui.Face = Enum.NormalId.Front
	surfaceGui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	surfaceGui.PixelsPerStud = 50
	surfaceGui.LightInfluence = 0
	surfaceGui.ResetOnSpawn = false
	surfaceGui.Parent = boardPart

	local root = Instance.new("Frame")
	root.Name = "Root"
	root.Size = UDim2.fromScale(1, 1)
	root.BackgroundColor3 = UI_BG_COLOR
	root.BorderSizePixel = 0
	root.Parent = surfaceGui

	local rootPadding = Instance.new("UIPadding")
	rootPadding.PaddingTop = UDim.new(0, 14)
	rootPadding.PaddingBottom = UDim.new(0, 12)
	rootPadding.PaddingLeft = UDim.new(0, 18)
	rootPadding.PaddingRight = UDim.new(0, 18)
	rootPadding.Parent = root

	-- Header section
	local header = Instance.new("Frame")
	header.Name = "Header"
	header.Size = UDim2.new(1, 0, 0, 74)
	header.BackgroundColor3 = UI_HEADER_BG
	header.BorderSizePixel = 0
	header.Parent = root

	local headerCorner = Instance.new("UICorner")
	headerCorner.CornerRadius = UDim.new(0, 10)
	headerCorner.Parent = header

	local headerStroke = Instance.new("UIStroke")
	headerStroke.Color = NEON_GOLD_COLOR
	headerStroke.Thickness = 1.5
	headerStroke.Transparency = 0.35
	headerStroke.Parent = header

	local title = Instance.new("TextLabel")
	title.Name = "Title"
	title.Size = UDim2.new(1, -24, 0, 36)
	title.Position = UDim2.new(0, 12, 0, 6)
	title.BackgroundTransparency = 1
	title.Font = Enum.Font.GothamBold
	title.Text = "TABLEAU DES VEILLEURS"
	title.TextColor3 = NEON_GOLD_COLOR
	title.TextSize = 26
	title.TextXAlignment = Enum.TextXAlignment.Left
	title.Parent = header

	local subtitle = Instance.new("TextLabel")
	subtitle.Name = "Subtitle"
	subtitle.Size = UDim2.new(0.65, -12, 0, 26)
	subtitle.Position = UDim2.new(0, 12, 0, 42)
	subtitle.BackgroundTransparency = 1
	subtitle.Font = Enum.Font.GothamMedium
	subtitle.Text = getTabSubtitle(activeTab)
	subtitle.TextColor3 = UI_TEXT_PRIMARY
	subtitle.TextSize = 18
	subtitle.TextXAlignment = Enum.TextXAlignment.Left
	subtitle.Parent = header
	subtitleLabel = subtitle

	local modeBadge = Instance.new("TextLabel")
	modeBadge.Name = "ModeBadge"
	modeBadge.Size = UDim2.new(0.35, -12, 0, 24)
	modeBadge.Position = UDim2.new(0.65, 0, 0, 43)
	modeBadge.BackgroundTransparency = 1
	modeBadge.Font = Enum.Font.Gotham
	modeBadge.Text = "Classement mondial"
	modeBadge.TextColor3 = UI_TEXT_MUTED
	modeBadge.TextSize = 14
	modeBadge.TextXAlignment = Enum.TextXAlignment.Right
	modeBadge.Parent = header
	modeBadgeLabel = modeBadge

	-- Top 10 List container
	local listContainer = Instance.new("Frame")
	listContainer.Name = "TopList"
	listContainer.Size = UDim2.new(1, 0, 1, -118)
	listContainer.Position = UDim2.new(0, 0, 0, 84)
	listContainer.BackgroundTransparency = 1
	listContainer.Parent = root

	local listLayout = Instance.new("UIListLayout")
	listLayout.FillDirection = Enum.FillDirection.Vertical
	listLayout.SortOrder = Enum.SortOrder.LayoutOrder
	listLayout.Padding = UDim.new(0, 4)
	listLayout.Parent = listContainer

	table.clear(rowRefs)
	for rank = 1, TOP_ENTRY_COUNT do
		local rowFrame = Instance.new("Frame")
		rowFrame.Name = "Row_" .. tostring(rank)
		rowFrame.LayoutOrder = rank
		rowFrame.Size = UDim2.new(1, 0, 0, 29)
		rowFrame.BackgroundColor3 = if rank % 2 == 0 then UI_ROW_EVEN else UI_ROW_ODD
		rowFrame.BorderSizePixel = 0
		rowFrame.Parent = listContainer

		local rowCorner = Instance.new("UICorner")
		rowCorner.CornerRadius = UDim.new(0, 6)
		rowCorner.Parent = rowFrame

		local rankLabel = Instance.new("TextLabel")
		rankLabel.Name = "Rank"
		rankLabel.Size = UDim2.new(0, 52, 1, 0)
		rankLabel.Position = UDim2.new(0, 10, 0, 0)
		rankLabel.BackgroundTransparency = 1
		rankLabel.Font = Enum.Font.GothamBold
		rankLabel.Text = "#" .. tostring(rank)
		rankLabel.TextColor3 = getRankColor(rank)
		rankLabel.TextSize = 17
		rankLabel.TextXAlignment = Enum.TextXAlignment.Left
		rankLabel.Parent = rowFrame

		local nameLabel = Instance.new("TextLabel")
		nameLabel.Name = "PlayerName"
		nameLabel.Size = UDim2.new(1, -276, 1, 0)
		nameLabel.Position = UDim2.new(0, 64, 0, 0)
		nameLabel.BackgroundTransparency = 1
		nameLabel.Font = Enum.Font.GothamMedium
		nameLabel.Text = "—"
		nameLabel.TextColor3 = UI_TEXT_MUTED
		nameLabel.TextSize = 17
		nameLabel.TextXAlignment = Enum.TextXAlignment.Left
		nameLabel.TextTruncate = Enum.TextTruncate.AtEnd
		nameLabel.Parent = rowFrame

		local valueLabel = Instance.new("TextLabel")
		valueLabel.Name = "ScoreValue"
		valueLabel.Size = UDim2.new(0, 200, 1, 0)
		valueLabel.Position = UDim2.new(1, -210, 0, 0)
		valueLabel.BackgroundTransparency = 1
		valueLabel.Font = Enum.Font.GothamBold
		valueLabel.Text = "—"
		valueLabel.TextColor3 = UI_TEXT_MUTED
		valueLabel.TextSize = 16
		valueLabel.TextXAlignment = Enum.TextXAlignment.Right
		valueLabel.TextTruncate = Enum.TextTruncate.AtEnd
		valueLabel.Parent = rowFrame

		table.insert(rowRefs, {
			Frame = rowFrame,
			RankLabel = rankLabel,
			NameLabel = nameLabel,
			ValueLabel = valueLabel,
		})
	end

	-- Footer hint
	local footer = Instance.new("TextLabel")
	footer.Name = "FooterHint"
	footer.Size = UDim2.new(1, 0, 0, 24)
	footer.Position = UDim2.new(0, 0, 1, -24)
	footer.BackgroundTransparency = 1
	footer.Font = Enum.Font.GothamMedium
	footer.Text = "Appuie sur [E] : Stardust • Raretés • Codex"
	footer.TextColor3 = NEON_GOLD_COLOR
	footer.TextSize = 15
	footer.TextXAlignment = Enum.TextXAlignment.Center
	footer.Parent = root

	renderBoard()
end

-- ============================================================================
-- OrderedDataStore Persistence & Local Session Fallback
-- ============================================================================

local function initializeOrderedDataStores()
	local okStardust, resultStardust = pcall(function(): OrderedDataStore
		return DataStoreService:GetOrderedDataStore(STORE_NAME_STARDUST)
	end)
	local okRarity, resultRarity = pcall(function(): OrderedDataStore
		return DataStoreService:GetOrderedDataStore(STORE_NAME_RARITY)
	end)
	local okIndex, resultIndex = pcall(function(): OrderedDataStore
		return DataStoreService:GetOrderedDataStore(STORE_NAME_INDEX)
	end)
	local okCaptures, resultCaptures = pcall(function(): OrderedDataStore
		return DataStoreService:GetOrderedDataStore(STORE_NAME_CAPTURES)
	end)

	if okStardust and okRarity and okIndex and okCaptures then
		stardustStore = resultStardust
		rarityStore = resultRarity
		indexStore = resultIndex
		capturesStore = resultCaptures
	else
		local errMsg = if not okStardust
			then tostring(resultStardust)
			elseif not okRarity then tostring(resultRarity)
			elseif not okIndex then tostring(resultIndex)
			else tostring(resultCaptures)
		enableFallbackMode(errMsg)
	end
end

local function buildLocalSessionEntries(tab: LeaderboardTab): { LeaderboardEntry }
	local entries: { LeaderboardEntry } = {}

	for _, player in ipairs(Players:GetPlayers()) do
		local profile = DataStoreManager.GetProfile(player)
		if profile then
			local meta = updatePlayerMetaCache(player, profile)
			local score = computeProfileScore(tab, profile)

			table.insert(entries, {
				UserId = player.UserId,
				DisplayName = meta.DisplayName,
				Score = score,
			})
		end
	end

	table.sort(entries, function(a: LeaderboardEntry, b: LeaderboardEntry): boolean
		if a.Score ~= b.Score then
			return a.Score > b.Score
		end
		return a.DisplayName < b.DisplayName
	end)

	if #entries > TOP_ENTRY_COUNT then
		local trimmed: { LeaderboardEntry } = {}
		for i = 1, TOP_ENTRY_COUNT do
			trimmed[i] = entries[i]
		end
		return trimmed
	end

	return entries
end

local function uploadPlayerScoreToStore(
	store: OrderedDataStore,
	tab: LeaderboardTab,
	userId: number,
	score: number
): boolean
	if userId <= 0 or score <= 0 then
		return true
	end

	local intScore = math.floor(score)
	if lastUploadedScores[tab][userId] == intScore then
		return true
	end

	local ok, err = pcall(function()
		store:SetAsync(tostring(userId), intScore)
	end)

	if ok then
		lastUploadedScores[tab][userId] = intScore
		return true
	end

	local errStr = tostring(err)
	if RunService:IsStudio() or isStudioOfflineError(errStr) then
		enableFallbackMode(errStr)
	else
		warn(string.format(
			"[ASTREIA.LeaderboardBoard] Échec SetAsync (%s) pour %d : %s",
			tab,
			userId,
			errStr
		))
	end
	return false
end

local function uploadCapturesScoreToStore(
	store: OrderedDataStore,
	userId: number,
	capturesCount: number
): boolean
	if userId <= 0 or capturesCount <= 0 then
		return true
	end

	local intScore = math.floor(capturesCount)
	if lastUploadedCaptures[userId] == intScore then
		return true
	end

	local ok, err = pcall(function()
		store:SetAsync(tostring(userId), intScore)
	end)

	if ok then
		lastUploadedCaptures[userId] = intScore
		return true
	end

	local errStr = tostring(err)
	if RunService:IsStudio() or isStudioOfflineError(errStr) then
		enableFallbackMode(errStr)
	else
		warn(string.format(
			"[ASTREIA.LeaderboardBoard] Échec SetAsync (Captures) pour %d : %s",
			userId,
			errStr
		))
	end
	return false
end

local function fetchTopFromStore(store: OrderedDataStore, label: string): { LeaderboardEntry }?
	local ok, pagesOrErr = pcall(function(): DataStorePages
		return store:GetSortedAsync(false, TOP_ENTRY_COUNT)
	end)

	if not ok then
		local errStr = tostring(pagesOrErr)
		if RunService:IsStudio() or isStudioOfflineError(errStr) then
			enableFallbackMode(errStr)
		else
			warn(string.format("[ASTREIA.LeaderboardBoard] Échec GetSortedAsync (%s) : %s", label, errStr))
		end
		return nil
	end

	local pages = pagesOrErr :: DataStorePages
	local currentPageOk, rawPage = pcall(function(): { { key: string, value: any } }
		return pages:GetCurrentPage() :: { { key: string, value: any } }
	end)
	if not currentPageOk or type(rawPage) ~= "table" then
		return nil
	end

	local entries: { LeaderboardEntry } = {}
	for _, item in ipairs(rawPage) do
		local userId = tonumber(item.key)
		local score = tonumber(item.value)
		if userId and score and score > 0 then
			table.insert(entries, {
				UserId = userId,
				DisplayName = resolvePlayerName(userId),
				Score = math.floor(score),
			})
		end
	end

	return entries
end

-- ============================================================================
-- 3D Podiums Top 3 (V6.5 Phase 3 — Domain O3)
-- ============================================================================

local function computePodiumEntries(): ({ Types.PodiumEntryData }, string)
	-- Keep in-session metadata up to date for all currently connected players
	for _, player in ipairs(Players:GetPlayers()) do
		local profile = DataStoreManager.GetProfile(player)
		if profile then
			updatePlayerMetaCache(player, profile)
		end
	end

	-- 1. Try Global Top 3 from ASTREIA_TopCaptures_v1 (merged with live online captures, deduped by userId)
	if not fallbackMode and #cachedCapturesEntries >= 1 then
		type GlobalCandidate = {
			userId: number,
			username: string,
			displayName: string,
			value: number,
			titleId: Types.TitleId?,
			companionStarId: Types.StarId?,
			rarestStarId: Types.StarId?,
		}

		local seenUserIds: { [number]: boolean } = {}
		local globalCandidates: { GlobalCandidate } = {}

		for _, entry in ipairs(cachedCapturesEntries) do
			local userId = entry.UserId
			if entry.Score > 0 and userId ~= 0 and not seenUserIds[userId] then
				seenUserIds[userId] = true
				local value = math.max(0, math.floor(entry.Score))
				local username: string
				local displayName: string
				local titleId: Types.TitleId? = nil
				local companionStarId: Types.StarId? = nil
				local rarestStarId: Types.StarId? = nil

				local onlinePlayer = Players:GetPlayerByUserId(userId)
				local onlineProfile = if onlinePlayer then DataStoreManager.GetProfile(onlinePlayer) else nil
				if onlinePlayer and onlineProfile then
					local meta = updatePlayerMetaCache(onlinePlayer, onlineProfile)
					value = math.max(value, meta.TotalCaught)
					username = meta.Username
					displayName = meta.DisplayName
					titleId = meta.TitleId
					companionStarId = meta.CompanionStarId
					rarestStarId = meta.RarestStarId
				else
					local cachedMeta = playerMetaCache[userId]
					if cachedMeta then
						username = cachedMeta.Username
						displayName = cachedMeta.DisplayName
						titleId = cachedMeta.TitleId
						companionStarId = cachedMeta.CompanionStarId
						rarestStarId = cachedMeta.RarestStarId
					else
						username = resolveExactUsername(userId)
						displayName = if entry.DisplayName ~= "" then entry.DisplayName else username
					end
				end

				table.insert(globalCandidates, {
					userId = userId,
					username = username,
					displayName = displayName,
					value = value,
					titleId = titleId,
					companionStarId = companionStarId,
					rarestStarId = rarestStarId,
				})
			end
		end

		-- Merge online players who have already caught >= 1 star so first catches / overtakes appear immediately
		for _, player in ipairs(Players:GetPlayers()) do
			local userId = player.UserId
			if userId ~= 0 and not seenUserIds[userId] then
				local profile = DataStoreManager.GetProfile(player)
				if profile then
					local meta = updatePlayerMetaCache(player, profile)
					if meta.TotalCaught > 0 then
						seenUserIds[userId] = true
						table.insert(globalCandidates, {
							userId = userId,
							username = meta.Username,
							displayName = meta.DisplayName,
							value = meta.TotalCaught,
							titleId = meta.TitleId,
							companionStarId = meta.CompanionStarId,
							rarestStarId = meta.RarestStarId,
						})
					end
				end
			end
		end

		table.sort(globalCandidates, function(a: GlobalCandidate, b: GlobalCandidate): boolean
			if a.value ~= b.value then
				return a.value > b.value
			end
			if a.displayName ~= b.displayName then
				return a.displayName < b.displayName
			end
			return a.userId < b.userId
		end)

		local globalPodium: { Types.PodiumEntryData } = {}
		local globalCount = math.min(PODIUM_ENTRY_COUNT, #globalCandidates)
		for rank = 1, globalCount do
			local candidate = globalCandidates[rank]
			table.insert(globalPodium, {
				rank = rank,
				userId = candidate.userId,
				username = candidate.username,
				displayName = candidate.displayName,
				value = candidate.value,
				statLabel = formatCapturesStatLabel(candidate.value),
				titleId = candidate.titleId,
				companionStarId = candidate.companionStarId,
				rarestStarId = candidate.rarestStarId,
			})
		end

		if #globalPodium >= 1 then
			return globalPodium, "GlobalCaptures"
		end
	end

	-- 2. Fallback: Top 3 connected players sorted by TotalStarsCaught desc, then Stardust desc (deduped by userId)
	type LocalCandidate = {
		UserId: number,
		Meta: CachedPlayerMeta,
		Stardust: number,
	}

	local seenLocalUserIds: { [number]: boolean } = {}
	local candidates: { LocalCandidate } = {}
	for _, player in ipairs(Players:GetPlayers()) do
		local userId = player.UserId
		if userId ~= 0 and not seenLocalUserIds[userId] then
			local profile = DataStoreManager.GetProfile(player)
			if profile then
				seenLocalUserIds[userId] = true
				local meta = updatePlayerMetaCache(player, profile)
				table.insert(candidates, {
					UserId = userId,
					Meta = meta,
					Stardust = math.max(0, math.floor(profile.Stardust or 0)),
				})
			end
		end
	end

	table.sort(candidates, function(a: LocalCandidate, b: LocalCandidate): boolean
		if a.Meta.TotalCaught ~= b.Meta.TotalCaught then
			return a.Meta.TotalCaught > b.Meta.TotalCaught
		end
		if a.Stardust ~= b.Stardust then
			return a.Stardust > b.Stardust
		end
		if a.Meta.DisplayName ~= b.Meta.DisplayName then
			return a.Meta.DisplayName < b.Meta.DisplayName
		end
		return a.UserId < b.UserId
	end)

	local localPodium: { Types.PodiumEntryData } = {}
	local count = math.min(PODIUM_ENTRY_COUNT, #candidates)
	for rank = 1, count do
		local candidate = candidates[rank]
		local value = candidate.Meta.TotalCaught
		table.insert(localPodium, {
			rank = rank,
			userId = candidate.UserId,
			username = candidate.Meta.Username,
			displayName = candidate.Meta.DisplayName,
			value = value,
			statLabel = formatCapturesStatLabel(value),
			titleId = candidate.Meta.TitleId,
			companionStarId = candidate.Meta.CompanionStarId,
			rarestStarId = candidate.Meta.RarestStarId,
		})
	end

	return localPodium, "ServerCaptures"
end

local function computePodiumSignature(category: string, entries: { Types.PodiumEntryData }): string
	local parts: { string } = { category, tostring(#entries) }
	for _, entry in ipairs(entries) do
		table.insert(
			parts,
			string.format(
				"%d:%d:%d:%s:%s:%s:%s:%s",
				entry.rank,
				entry.userId,
				entry.value,
				entry.statLabel,
				entry.displayName,
				entry.titleId or "",
				entry.companionStarId or "",
				entry.rarestStarId or ""
			)
		)
	end
	return table.concat(parts, "|")
end

local function buildPodiumPayload(): Types.PodiumUpdatedPayload
	local entriesCopy: { Types.PodiumEntryData } = {}
	for _, entry in ipairs(currentPodiumEntries) do
		table.insert(entriesCopy, entry)
	end
	return {
		updatedAt = os.time(),
		category = currentPodiumCategory,
		entries = entriesCopy,
	}
end

local function refreshPodiums(forceBroadcast: boolean): boolean
	local entries, category = computePodiumEntries()
	currentPodiumEntries = entries
	currentPodiumCategory = category

	local signature = computePodiumSignature(category, entries)
	if forceBroadcast or signature ~= lastPodiumSignature then
		lastPodiumSignature = signature
		PodiumUpdatedEvent:FireAllClients(buildPodiumPayload())
		return true
	end
	return false
end

local function schedulePodiumRefresh()
	if podiumRefreshQueued then
		return
	end
	podiumRefreshQueued = true
	task.defer(function()
		podiumRefreshQueued = false
		refreshPodiums(false)
	end)
end

local function refreshLeaderboards(forcePodiumBroadcast: boolean?)
	isRefreshing = true

	local sStore = stardustStore
	local rStore = rarityStore
	local iStore = indexStore
	local cStore = capturesStore

	if not fallbackMode and sStore ~= nil and rStore ~= nil and iStore ~= nil and cStore ~= nil then
		-- 1. Upload connected players' scores (if > 0 and changed)
		for _, player in ipairs(Players:GetPlayers()) do
			if fallbackMode then
				break
			end

			local profile = DataStoreManager.GetProfile(player)
			if profile then
				updatePlayerMetaCache(player, profile)

				local stardustScore = computeProfileScore("Stardust", profile)
				local rarityScore = computeProfileScore("Rarity", profile)
				local indexScore = computeProfileScore("Index", profile)
				local capturesScore = math.max(0, math.floor(profile.Stats.TotalStarsCaught or 0))

				if stardustScore > 0 then
					uploadPlayerScoreToStore(sStore, "Stardust", player.UserId, stardustScore)
				end
				if not fallbackMode and rarityScore > 0 then
					uploadPlayerScoreToStore(rStore, "Rarity", player.UserId, rarityScore)
				end
				if not fallbackMode and indexScore > 0 then
					uploadPlayerScoreToStore(iStore, "Index", player.UserId, indexScore)
				end
				if not fallbackMode and capturesScore > 0 then
					uploadCapturesScoreToStore(cStore, player.UserId, capturesScore)
				end
			end
		end

		-- 2. Fetch Top 10 from all 4 OrderedDataStores
		if not fallbackMode then
			local fetchedStardust = fetchTopFromStore(sStore, "Stardust")
			if fetchedStardust then
				cachedEntries.Stardust = fetchedStardust
			end
		end

		if not fallbackMode then
			local fetchedRarity = fetchTopFromStore(rStore, "Rarity")
			if fetchedRarity then
				cachedEntries.Rarity = fetchedRarity
			end
		end

		if not fallbackMode then
			local fetchedIndex = fetchTopFromStore(iStore, "Index")
			if fetchedIndex then
				cachedEntries.Index = fetchedIndex
			end
		end

		if not fallbackMode then
			local fetchedCaptures = fetchTopFromStore(cStore, "Captures")
			if fetchedCaptures then
				cachedCapturesEntries = fetchedCaptures
			end
		end
	end

	if fallbackMode then
		for _, tab in ipairs(TAB_ORDER) do
			cachedEntries[tab] = buildLocalSessionEntries(tab)
		end
		table.clear(cachedCapturesEntries)
	end

	lastUpdatedAt = workspace:GetServerTimeNow()
	renderBoard()
	refreshPodiums(forcePodiumBroadcast == true)
	isRefreshing = false
end

-- ============================================================================
-- Offline Summary Cache Lookup (for SocialManager GetPlayerInspect)
-- ============================================================================

local function getCachedPlayerSummary(userId: number): ServerTypes.OfflineLeaderboardSummary?
	local found = false
	local displayName: string? = nil
	local username: string? = nil
	local totalCaught = 0
	local totalStardustEarned = 0
	local discoveredCount = 0
	local bestRarityOrder = 0
	local titleId: Types.TitleId? = nil
	local companionStarId: Types.StarId? = nil
	local rarestStarId: Types.StarId? = nil

	local meta = playerMetaCache[userId]
	if meta then
		found = true
		displayName = meta.DisplayName
		username = meta.Username
		totalCaught = math.max(totalCaught, meta.TotalCaught)
		totalStardustEarned = math.max(totalStardustEarned, meta.TotalStardustEarned)
		discoveredCount = math.max(discoveredCount, meta.DiscoveredCount)
		bestRarityOrder = math.max(bestRarityOrder, meta.BestRarityOrder)
		titleId = meta.TitleId
		companionStarId = meta.CompanionStarId
		rarestStarId = meta.RarestStarId
	end

	for _, entry in ipairs(cachedEntries.Stardust) do
		if entry.UserId == userId then
			found = true
			if not displayName and entry.DisplayName ~= "" then
				displayName = entry.DisplayName
			end
			totalStardustEarned = math.max(totalStardustEarned, entry.Score)
			break
		end
	end

	for _, entry in ipairs(cachedEntries.Rarity) do
		if entry.UserId == userId then
			found = true
			if not displayName and entry.DisplayName ~= "" then
				displayName = entry.DisplayName
			end
			local order = math.floor(entry.Score / RARITY_ORDER_MULTIPLIER)
			bestRarityOrder = math.max(bestRarityOrder, order)
			break
		end
	end

	for _, entry in ipairs(cachedEntries.Index) do
		if entry.UserId == userId then
			found = true
			if not displayName and entry.DisplayName ~= "" then
				displayName = entry.DisplayName
			end
			local stars = math.clamp(math.floor(entry.Score / 100), 0, #Config.Stars)
			discoveredCount = math.max(discoveredCount, stars)
			break
		end
	end

	for _, entry in ipairs(cachedCapturesEntries) do
		if entry.UserId == userId then
			found = true
			if not displayName and entry.DisplayName ~= "" then
				displayName = entry.DisplayName
			end
			totalCaught = math.max(totalCaught, entry.Score)
			break
		end
	end

	for _, entry in ipairs(currentPodiumEntries) do
		if entry.userId == userId then
			found = true
			if not displayName and entry.displayName ~= "" then
				displayName = entry.displayName
			end
			if not username and entry.username ~= "" then
				username = entry.username
			end
			totalCaught = math.max(totalCaught, entry.value)
			if titleId == nil then
				titleId = entry.titleId
			end
			if companionStarId == nil then
				companionStarId = entry.companionStarId
			end
			if rarestStarId == nil then
				rarestStarId = entry.rarestStarId
			end
			break
		end
	end

	if not found then
		return nil
	end

	if not username and exactUsernameCache[userId] then
		username = exactUsernameCache[userId]
	end
	if not displayName and usernameCache[userId] then
		displayName = usernameCache[userId]
	end

	return {
		displayName = displayName,
		username = username,
		totalCaught = totalCaught,
		totalStardustEarned = totalStardustEarned,
		discoveredCount = discoveredCount,
		bestRarityOrder = bestRarityOrder,
		titleId = titleId,
		companionStarId = companionStarId,
		rarestStarId = rarestStarId,
	}
end

-- ============================================================================
-- RemoteFunction: GetLeaderboards (NetworkContract G4 & O3 — Cache-Only)
-- ============================================================================

local function buildSnapshotCategory(tab: LeaderboardTab): { Types.LeaderboardEntryData }
	local source = cachedEntries[tab]
	local result: { Types.LeaderboardEntryData } = {}
	for rank, entry in ipairs(source) do
		table.insert(result, {
			rank = rank,
			userId = entry.UserId,
			displayName = entry.DisplayName,
			score = entry.Score,
			label = formatScore(tab, entry.Score),
		})
	end
	return result
end

GetLeaderboardsRemote.OnServerInvoke = function(player: Player): Types.ApiResponse<Types.LeaderboardsSnapshotData>
	if not SecurityGuard.CheckRateLimit(player, "GetLeaderboards", 10) then
		return SecurityGuard.RateLimitedError()
	end

	if not cooldowns:CheckAndConsume(player.UserId, GET_LEADERBOARDS_COOLDOWN_KEY, GET_LEADERBOARDS_COOLDOWN_SECONDS) then
		return ServerUtils.Err("ERR_COOLDOWN_ACTIVE", "Merci de patienter un instant avant de rafraîchir les classements.")
	end

	local podiumCopy: { Types.PodiumEntryData } = {}
	for _, entry in ipairs(currentPodiumEntries) do
		table.insert(podiumCopy, entry)
	end

	local snapshot: Types.LeaderboardsSnapshotData = {
		updatedAt = lastUpdatedAt,
		stardust = buildSnapshotCategory("Stardust"),
		rarity = buildSnapshotCategory("Rarity"),
		index = buildSnapshotCategory("Index"),
		podium = podiumCopy,
	}

	return ServerUtils.Ok(snapshot)
end

-- ============================================================================
-- Public Service API (ServerTypes.LeaderboardBoardApi)
-- ============================================================================

local leaderboardApi: ServerTypes.LeaderboardBoardApi = {
	RefreshPodiums = function()
		if not isRefreshing then
			refreshLeaderboards(true)
		else
			refreshPodiums(true)
		end
	end,
	GetCachedPlayerSummary = getCachedPlayerSummary,
}

Services.Register("LeaderboardBoard", leaderboardApi)

-- ============================================================================
-- Initialization & Background Refresh Loop
-- ============================================================================

local function hasHubMonoliths(): boolean
	local floatingIslands = workspace:FindFirstChild("FloatingIslands")
	local sanctuary = if floatingIslands then floatingIslands:FindFirstChild("SanctuaryIsle") else nil
	if sanctuary and (sanctuary:FindFirstChild("SocialHub") or sanctuary:FindFirstChild("TopPodiums", true)) then
		return true
	end

	local astreiaWorld = ReplicatedStorage:FindFirstChild("AstreiaWorld")
	if astreiaWorld and astreiaWorld:FindFirstChild("SocialHubBuilder") then
		return true
	end

	return false
end

local boardsFolder = ensureBoardsFolder()
initializeOrderedDataStores()

-- V4 Phase 10: avoid duplicating the 3D leaderboard stele when Claude Code's HubMonoliths are present.
-- OrderedDataStore syncing and GetLeaderboards remain 100% active to feed HubMonoliths and Leaderboards UI.
if hasHubMonoliths() then
	local legacyModel = boardsFolder:FindFirstChild(BOARD_MODEL_NAME)
	if legacyModel then
		legacyModel:Destroy()
	end
else
	buildLeaderboardBoard(boardsFolder)
end

local function isUserInCachedLeaderboards(userId: number): boolean
	for _, list in pairs(cachedEntries) do
		for _, entry in ipairs(list) do
			if entry.UserId == userId then
				return true
			end
		end
	end
	for _, entry in ipairs(cachedCapturesEntries) do
		if entry.UserId == userId then
			return true
		end
	end
	for _, entry in ipairs(currentPodiumEntries) do
		if entry.userId == userId then
			return true
		end
	end
	return false
end

local function clearPlayerLeaderboardCaches(userId: number)
	lastUploadedScores.Stardust[userId] = nil
	lastUploadedScores.Rarity[userId] = nil
	lastUploadedScores.Index[userId] = nil
	lastUploadedCaptures[userId] = nil
	if not isUserInCachedLeaderboards(userId) then
		usernameCache[userId] = nil
		exactUsernameCache[userId] = nil
		playerMetaCache[userId] = nil
	end
end

local function disconnectPlayerAttributeListeners(userId: number)
	local conns = playerAttributeConnections[userId]
	if conns then
		for _, conn in ipairs(conns) do
			conn:Disconnect()
		end
		playerAttributeConnections[userId] = nil
	end
end

local function onPlayerAdded(player: Player)
	local userId = player.UserId
	disconnectPlayerAttributeListeners(userId)

	local conns: { RBXScriptConnection } = {}
	for _, attrName in ipairs(PODIUM_TRIGGER_ATTRIBUTES) do
		table.insert(
			conns,
			player:GetAttributeChangedSignal(attrName):Connect(function()
				schedulePodiumRefresh()
			end)
		)
	end
	playerAttributeConnections[userId] = conns

	task.spawn(function()
		local profile = DataStoreManager.WaitForProfile(player, 15)
		if profile and player.Parent == Players then
			updatePlayerMetaCache(player, profile)
			local didBroadcastAll = refreshPodiums(false)
			if not didBroadcastAll and #currentPodiumEntries > 0 then
				PodiumUpdatedEvent:FireClient(player, buildPodiumPayload())
			end
			-- Ensure cold-start clients (especially in Studio) receive PodiumUpdated once LocalScripts finish binding
			task.delay(1.2, function()
				if player.Parent == Players and #currentPodiumEntries > 0 then
					PodiumUpdatedEvent:FireClient(player, buildPodiumPayload())
				end
			end)
		end
	end)
end

Players.PlayerAdded:Connect(onPlayerAdded)
for _, existingPlayer in ipairs(Players:GetPlayers()) do
	onPlayerAdded(existingPlayer)
end

Players.PlayerRemoving:Connect(function(player: Player)
	local userId = player.UserId
	disconnectPlayerAttributeListeners(userId)
	cooldowns:ClearPlayer(userId)

	local profile = DataStoreManager.GetProfile(player)
	if profile then
		updatePlayerMetaCache(player, profile)
	end

	local sStore = stardustStore
	local rStore = rarityStore
	local iStore = indexStore
	local cStore = capturesStore

	if not fallbackMode and sStore ~= nil and rStore ~= nil and iStore ~= nil and cStore ~= nil and userId > 0 then
		if profile then
			local stardustScore = computeProfileScore("Stardust", profile)
			local rarityScore = computeProfileScore("Rarity", profile)
			local indexScore = computeProfileScore("Index", profile)
			local capturesScore = math.max(0, math.floor(profile.Stats.TotalStarsCaught or 0))

			task.spawn(function()
				if stardustScore > 0 then
					uploadPlayerScoreToStore(sStore, "Stardust", userId, stardustScore)
				end
				if not fallbackMode and rarityScore > 0 then
					uploadPlayerScoreToStore(rStore, "Rarity", userId, rarityScore)
				end
				if not fallbackMode and indexScore > 0 then
					uploadPlayerScoreToStore(iStore, "Index", userId, indexScore)
				end
				if not fallbackMode and capturesScore > 0 then
					uploadCapturesScoreToStore(cStore, userId, capturesScore)
				end
				if Players:GetPlayerByUserId(userId) == nil then
					clearPlayerLeaderboardCaches(userId)
				end
			end)
			task.defer(function()
				refreshPodiums(false)
			end)
			return
		end
	end

	clearPlayerLeaderboardCaches(userId)
	task.defer(function()
		refreshPodiums(false)
	end)
end)

task.spawn(function()
	refreshLeaderboards(false)
	while true do
		task.wait(REFRESH_INTERVAL_SECONDS)
		refreshLeaderboards(false)
	end
end)

-- Lightweight in-memory podium check (no DataStore calls, fires PodiumUpdated only when signature changes)
task.spawn(function()
	while true do
		task.wait(PODIUM_LIVE_POLL_SECONDS)
		if #Players:GetPlayers() > 0 then
			refreshPodiums(false)
		end
	end
end)
