--!strict
--[[
	ASTREIA - 3D Cosmic Wishes Board & Session Quest Manager ("Tableau des Vœux")
	Registers the internal "QuestManager" service (ServerTypes.QuestManagerApi),
	tracks 4 cozy session quests per player with automatic Stardust rewards via
	DataStoreManager.MutateProfile, soft 15-minute auto-renewal for completed sets,
	and builds a glowing stone-and-turquoise 3D stele on SanctuaryIsle (South-West)
	inside Workspace.SanctuaryBoards.
	ServerScriptService.Server.QuestBoard
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Types = require(Shared:WaitForChild("Types"))

local ServerFolder = assert(script.Parent, "[ASTREIA.QuestBoard] script.Parent est introuvable.")
local Services = require(ServerFolder:WaitForChild("Services"))
local ServerUtils = require(ServerFolder:WaitForChild("ServerUtils"))
local ServerTypes = require(ServerFolder:WaitForChild("ServerTypes"))

local DataStoreManager: ServerTypes.DataStoreManagerApi = Services.WaitFor("DataStoreManager")

-- ============================================================================
-- Constants & Types
-- ============================================================================

type QuestDefinition = {
	Id: string,
	Title: string,
	Description: string,
	EventType: ServerTypes.QuestEventType,
	Target: number,
	RewardStardust: number,
}

type PlayerQuestState = {
	Progress: { [string]: number },
	Completed: { [string]: boolean },
	CycleStartedAt: number,
	CompletedAllAt: number?,
}

type QuestCardRefs = {
	Frame: Frame,
	TitleLabel: TextLabel,
	DescLabel: TextLabel,
	RewardLabel: TextLabel,
	StatusLabel: TextLabel,
	BarFill: Frame,
	Stroke: UIStroke,
}

local QUESTS: { QuestDefinition } = table.freeze({
	table.freeze({
		Id = "CatchStars",
		Title = "Chasseur d'Étoiles",
		Description = "Capture 3 étoiles dans l'archipel",
		EventType = "Catch" :: ServerTypes.QuestEventType,
		Target = 3,
		RewardStardust = 200,
	}),
	table.freeze({
		Id = "PerfectCatches",
		Title = "Main de Maître",
		Description = "Réussis 2 captures parfaites",
		EventType = "PerfectCatch" :: ServerTypes.QuestEventType,
		Target = 2,
		RewardStardust = 350,
	}),
	table.freeze({
		Id = "HarvestComet",
		Title = "Écho des Comètes",
		Description = "Récolte 1 comète céleste",
		EventType = "CometHarvest" :: ServerTypes.QuestEventType,
		Target = 1,
		RewardStardust = 400,
	}),
	table.freeze({
		Id = "GachaRolls",
		Title = "Voix du Firmament",
		Description = "Effectue 3 tirages au firmament",
		EventType = "GachaRoll" :: ServerTypes.QuestEventType,
		Target = 3,
		RewardStardust = 250,
	}),
})

local TOTAL_QUEST_COUNT = #QUESTS
local AUTO_RENEW_INTERVAL_SECONDS = 900 -- 15 minutes
local AUTO_RENEW_CHECK_INTERVAL_SECONDS = 30
local FOCUS_DURATION_SECONDS = 25
local PROMPT_COOLDOWN_SECONDS = 0.75
local PROMPT_COOLDOWN_KEY = "QuestBoardInteract"

local BOARDS_FOLDER_NAME = "SanctuaryBoards"
local BOARD_MODEL_NAME = "QuestBoard"
local BOARD_OFFSET_FROM_SANCTUARY = Vector3.new(-22, 0, 28)
local BOARD_SIZE = Vector3.new(13, 9.5, 1.1)
local PEDESTAL_BASE_HEIGHT = 1.2
local PEDESTAL_STEP_HEIGHT = 0.5
local BORDER_THICKNESS = 0.24
local BORDER_DEPTH = 1.24

local RAYCAST_START_OFFSET_Y = 80
local RAYCAST_LENGTH = 160

-- Cozy Indigo, Turquoise & Gold Palette
local STONE_BOARD_COLOR = Color3.fromRGB(30, 25, 52)
local STONE_PEDESTAL_DARK = Color3.fromRGB(38, 32, 62)
local STONE_PEDESTAL_LIGHT = Color3.fromRGB(50, 42, 80)
local NEON_TURQUOISE_COLOR = Color3.fromRGB(130, 236, 224)
local LIGHT_TURQUOISE_COLOR = Color3.fromRGB(152, 240, 232)
local ACCENT_GOLD_COLOR = Color3.fromRGB(255, 212, 122)

local UI_BG_COLOR = Color3.fromRGB(18, 15, 34)
local UI_HEADER_BG = Color3.fromRGB(28, 23, 52)
local UI_CARD_BG = Color3.fromRGB(28, 24, 52)
local UI_CARD_DONE_BG = Color3.fromRGB(34, 42, 64)
local UI_BAR_TRACK_BG = Color3.fromRGB(18, 16, 36)
local UI_TEXT_PRIMARY = Color3.fromRGB(246, 244, 255)
local UI_TEXT_MUTED = Color3.fromRGB(184, 178, 218)

-- ============================================================================
-- State
-- ============================================================================

local playerStates: { [number]: PlayerQuestState } = {}
local cooldowns = ServerUtils.CreateCooldownTracker()

local serverTotalQuestsCompleted = 0
local focusedUserId: number? = nil
local focusCustomSubtitle: string? = nil
local focusGeneration = 0

-- UI references populated once the 3D board is built
local subtitleLabel: TextLabel? = nil
local serverTotalLabel: TextLabel? = nil
local footerHintLabel: TextLabel? = nil
local cardRefs: { [string]: QuestCardRefs } = {}

-- ============================================================================
-- Quest State Helpers
-- ============================================================================

local function createFreshQuestState(): PlayerQuestState
	local progress: { [string]: number } = {}
	local completed: { [string]: boolean } = {}

	for _, quest in ipairs(QUESTS) do
		progress[quest.Id] = 0
		completed[quest.Id] = false
	end

	return {
		Progress = progress,
		Completed = completed,
		CycleStartedAt = os.clock(),
		CompletedAllAt = nil,
	}
end

local function countCompleted(state: PlayerQuestState): number
	local count = 0
	for _, quest in ipairs(QUESTS) do
		if state.Completed[quest.Id] then
			count += 1
		end
	end
	return count
end

local function syncPlayerQuestAttributes(player: Player, state: PlayerQuestState)
	if player.Parent ~= Players then
		return
	end
	player:SetAttribute("QuestsCompletedCount", countCompleted(state))
	player:SetAttribute("QuestsTotalCount", TOTAL_QUEST_COUNT)
end

local function ensurePlayerState(player: Player): PlayerQuestState
	local existing = playerStates[player.UserId]
	if existing then
		return existing
	end

	local fresh = createFreshQuestState()
	playerStates[player.UserId] = fresh
	syncPlayerQuestAttributes(player, fresh)
	return fresh
end

local function getDisplayName(player: Player): string
	return if player.DisplayName ~= "" then player.DisplayName else player.Name
end

-- ============================================================================
-- SurfaceGui Refresh
-- ============================================================================

local function refreshBoardDisplay()
	local subLabel = subtitleLabel
	if subLabel == nil then
		return
	end

	local focusedPlayer: Player? = nil
	local focusedState: PlayerQuestState? = nil

	if focusedUserId ~= nil then
		local candidate = Players:GetPlayerByUserId(focusedUserId)
		if candidate then
			focusedPlayer = candidate
			focusedState = playerStates[candidate.UserId]
		else
			focusedUserId = nil
			focusCustomSubtitle = nil
		end
	end

	local focusedDoneCount = if focusedState then countCompleted(focusedState) else 0
	local customSub = focusCustomSubtitle

	if focusedPlayer and focusedState then
		if customSub ~= nil then
			subLabel.Text = customSub
		else
			subLabel.Text = string.format(
				"Vœux de %s (%d/%d accomplis)",
				getDisplayName(focusedPlayer),
				focusedDoneCount,
				TOTAL_QUEST_COUNT
			)
		end
	else
		subLabel.Text = "Vœux du Sanctuaire • Récompenses automatiques en Stardust"
	end

	for index, quest in ipairs(QUESTS) do
		local card = cardRefs[quest.Id]
		if card then
			card.TitleLabel.Text = string.format("%d. %s", index, quest.Title)
			card.DescLabel.Text = quest.Description
			card.RewardLabel.Text = string.format("+%d Stardust", quest.RewardStardust)

			if focusedState then
				local current = focusedState.Progress[quest.Id] or 0
				local isDone = focusedState.Completed[quest.Id] == true
				local ratio = math.clamp(current / math.max(1, quest.Target), 0, 1)

				card.BarFill.Size = UDim2.fromScale(ratio, 1)

				if isDone then
					card.StatusLabel.Text = "✓ Accompli"
					card.StatusLabel.TextColor3 = ACCENT_GOLD_COLOR
					card.BarFill.BackgroundColor3 = ACCENT_GOLD_COLOR
					card.Frame.BackgroundColor3 = UI_CARD_DONE_BG
					card.Stroke.Color = ACCENT_GOLD_COLOR
					card.Stroke.Transparency = 0.25
				else
					card.StatusLabel.Text = string.format("%d / %d", current, quest.Target)
					card.StatusLabel.TextColor3 = NEON_TURQUOISE_COLOR
					card.BarFill.BackgroundColor3 = NEON_TURQUOISE_COLOR
					card.Frame.BackgroundColor3 = UI_CARD_BG
					card.Stroke.Color = NEON_TURQUOISE_COLOR
					card.Stroke.Transparency = 0.55
				end
			else
				card.StatusLabel.Text = string.format("Objectif : %d", quest.Target)
				card.StatusLabel.TextColor3 = UI_TEXT_MUTED
				card.BarFill.Size = UDim2.fromScale(0, 1)
				card.BarFill.BackgroundColor3 = NEON_TURQUOISE_COLOR
				card.Frame.BackgroundColor3 = UI_CARD_BG
				card.Stroke.Color = NEON_TURQUOISE_COLOR
				card.Stroke.Transparency = 0.65
			end
		end
	end

	if serverTotalLabel then
		serverTotalLabel.Text = string.format(
			"Vœux accomplis sur le serveur : %d",
			serverTotalQuestsCompleted
		)
	end

	if footerHintLabel then
		if focusedPlayer and focusedDoneCount >= TOTAL_QUEST_COUNT then
			footerHintLabel.Text = "Série terminée (4/4) ! Appuie sur [E] pour renouveler tes vœux"
			footerHintLabel.TextColor3 = ACCENT_GOLD_COLOR
		else
			footerHintLabel.Text = "Appuie sur [E] pour voir ta progression ou renouveler (4/4)"
			footerHintLabel.TextColor3 = NEON_TURQUOISE_COLOR
		end
	end
end

-- ============================================================================
-- QuestManager Service API
-- ============================================================================

local function resetPlayerQuests(player: Player)
	if player.Parent ~= Players then
		return
	end

	local fresh = createFreshQuestState()
	playerStates[player.UserId] = fresh
	syncPlayerQuestAttributes(player, fresh)
	refreshBoardDisplay()
end

local function recordProgress(player: Player, eventType: ServerTypes.QuestEventType, amount: number?)
	if player.Parent ~= Players then
		return
	end

	local rawDelta = if amount ~= nil then amount else 1
	if not ServerUtils.IsFiniteNumber(rawDelta) then
		return
	end

	local delta = math.floor(rawDelta)
	if delta <= 0 then
		return
	end

	local state = ensurePlayerState(player)
	local changed = false
	local totalRewardStardust = 0

	for _, quest in ipairs(QUESTS) do
		if quest.EventType == eventType and not state.Completed[quest.Id] then
			local prev = state.Progress[quest.Id] or 0
			local nextVal = math.min(quest.Target, prev + delta)
			if nextVal ~= prev then
				state.Progress[quest.Id] = nextVal
				changed = true
			end

			if nextVal >= quest.Target then
				state.Completed[quest.Id] = true
				totalRewardStardust += quest.RewardStardust
				serverTotalQuestsCompleted += 1
				changed = true
			end
		end
	end

	if not changed then
		return
	end

	if countCompleted(state) >= TOTAL_QUEST_COUNT and state.CompletedAllAt == nil then
		state.CompletedAllAt = os.clock()
	end

	syncPlayerQuestAttributes(player, state)

	if totalRewardStardust > 0 then
		local ok, errCode, errMessage = DataStoreManager.MutateProfile(
			player,
			"QuestReward",
			function(profile: Types.PlayerProfile): (boolean, Types.ErrorCode?, string?)
				profile.Stardust += totalRewardStardust
				profile.Stats.TotalStardustEarned += totalRewardStardust
				return true, nil, nil
			end
		)

		if not ok then
			warn(string.format(
				"[ASTREIA.QuestBoard] Échec crédit +%d Stardust pour %s (%s : %s)",
				totalRewardStardust,
				player.Name,
				tostring(errCode),
				tostring(errMessage)
			))
		end
	end

	if focusedUserId == player.UserId then
		focusCustomSubtitle = nil
	end
	refreshBoardDisplay()
end

local questManagerApi: ServerTypes.QuestManagerApi = {
	RecordProgress = recordProgress,
	ResetPlayerQuests = resetPlayerQuests,
}

Services.Register("QuestManager", questManagerApi)

-- ============================================================================
-- Player Lifecycle & Soft Auto-Renewal Loop
-- ============================================================================

local function onPlayerAdded(player: Player)
	ensurePlayerState(player)
end

for _, existingPlayer in ipairs(Players:GetPlayers()) do
	onPlayerAdded(existingPlayer)
end

Players.PlayerAdded:Connect(onPlayerAdded)

Players.PlayerRemoving:Connect(function(player: Player)
	local userId = player.UserId
	playerStates[userId] = nil
	cooldowns:ClearPlayer(userId)

	if focusedUserId == userId then
		focusedUserId = nil
		focusCustomSubtitle = nil
		refreshBoardDisplay()
	end
end)

task.spawn(function()
	while true do
		task.wait(AUTO_RENEW_CHECK_INTERVAL_SECONDS)
		local now = os.clock()
		for _, player in ipairs(Players:GetPlayers()) do
			local state = playerStates[player.UserId]
			if state then
				local completedAt = state.CompletedAllAt
				if completedAt ~= nil and (now - completedAt) >= AUTO_RENEW_INTERVAL_SECONDS then
					resetPlayerQuests(player)
				end
			end
		end
	end
end)

-- ============================================================================
-- 3D Stele & SurfaceGui Construction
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

local function focusPlayerOnBoard(player: Player, customSubtitle: string?)
	focusedUserId = player.UserId
	focusCustomSubtitle = customSubtitle
	focusGeneration += 1
	local myGeneration = focusGeneration

	refreshBoardDisplay()

	task.delay(FOCUS_DURATION_SECONDS, function()
		if focusGeneration == myGeneration then
			focusedUserId = nil
			focusCustomSubtitle = nil
			refreshBoardDisplay()
		end
	end)
end

local function buildQuestBoard(boardsFolder: Folder)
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

	-- Neon turquoise perimeter trim
	local halfW = BOARD_SIZE.X * 0.5
	local halfH = BOARD_SIZE.Y * 0.5
	local halfTrim = BORDER_THICKNESS * 0.5

	createStaticPart(
		model,
		"BorderTop",
		Vector3.new(BOARD_SIZE.X + BORDER_THICKNESS * 2, BORDER_THICKNESS, BORDER_DEPTH),
		boardCFrame * CFrame.new(0, halfH + halfTrim, 0),
		NEON_TURQUOISE_COLOR,
		Enum.Material.Neon,
		false
	)
	createStaticPart(
		model,
		"BorderBottom",
		Vector3.new(BOARD_SIZE.X + BORDER_THICKNESS * 2, BORDER_THICKNESS, BORDER_DEPTH),
		boardCFrame * CFrame.new(0, -halfH - halfTrim, 0),
		NEON_TURQUOISE_COLOR,
		Enum.Material.Neon,
		false
	)
	createStaticPart(
		model,
		"BorderLeft",
		Vector3.new(BORDER_THICKNESS, BOARD_SIZE.Y, BORDER_DEPTH),
		boardCFrame * CFrame.new(-halfW - halfTrim, 0, 0),
		NEON_TURQUOISE_COLOR,
		Enum.Material.Neon,
		false
	)
	createStaticPart(
		model,
		"BorderRight",
		Vector3.new(BORDER_THICKNESS, BOARD_SIZE.Y, BORDER_DEPTH),
		boardCFrame * CFrame.new(halfW + halfTrim, 0, 0),
		NEON_TURQUOISE_COLOR,
		Enum.Material.Neon,
		false
	)

	-- Soft turquoise PointLight in front of the board
	local lightAttachment = Instance.new("Attachment")
	lightAttachment.Name = "LightAttachment"
	lightAttachment.Position = Vector3.new(0, 0.8, -2.6)
	lightAttachment.Parent = boardPart

	local pointLight = Instance.new("PointLight")
	pointLight.Name = "BoardGlow"
	pointLight.Color = LIGHT_TURQUOISE_COLOR
	pointLight.Brightness = 1.25
	pointLight.Range = 18
	pointLight.Shadows = false
	pointLight.Parent = lightAttachment

	-- ProximityPrompt mounted at comfortable chest height in front of the board
	local promptAttachment = Instance.new("Attachment")
	promptAttachment.Name = "PromptAttachment"
	promptAttachment.Position = Vector3.new(0, -1.6, -0.75)
	promptAttachment.Parent = boardPart

	local prompt = Instance.new("ProximityPrompt")
	prompt.Name = "InspectOrRenewQuestsPrompt"
	prompt.ActionText = "Voir / Renouveler mes Vœux"
	prompt.ObjectText = "Tableau des Vœux"
	prompt.HoldDuration = 0
	prompt.MaxActivationDistance = 16
	prompt.RequiresLineOfSight = false
	prompt.Parent = promptAttachment

	prompt.Triggered:Connect(function(player: Player)
		if not cooldowns:CheckAndConsume(player.UserId, PROMPT_COOLDOWN_KEY, PROMPT_COOLDOWN_SECONDS) then
			return
		end

		local state = ensurePlayerState(player)
		if countCompleted(state) >= TOTAL_QUEST_COUNT then
			resetPlayerQuests(player)
			focusPlayerOnBoard(
				player,
				string.format("Nouvelle série de vœux activée pour %s !", getDisplayName(player))
			)
		else
			focusPlayerOnBoard(player, nil)
		end
	end)

	-- SurfaceGui on the front face (650 x 475 px at 50 PixelsPerStud)
	local surfaceGui = Instance.new("SurfaceGui")
	surfaceGui.Name = "QuestBoardSurfaceGui"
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

	-- Header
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
	headerStroke.Color = NEON_TURQUOISE_COLOR
	headerStroke.Thickness = 1.5
	headerStroke.Transparency = 0.35
	headerStroke.Parent = header

	local title = Instance.new("TextLabel")
	title.Name = "Title"
	title.Size = UDim2.new(1, -24, 0, 36)
	title.Position = UDim2.new(0, 12, 0, 6)
	title.BackgroundTransparency = 1
	title.Font = Enum.Font.GothamBold
	title.Text = "TABLEAU DES VŒUX COSMIQUES"
	title.TextColor3 = NEON_TURQUOISE_COLOR
	title.TextSize = 24
	title.TextXAlignment = Enum.TextXAlignment.Left
	title.Parent = header

	local subtitle = Instance.new("TextLabel")
	subtitle.Name = "Subtitle"
	subtitle.Size = UDim2.new(1, -24, 0, 26)
	subtitle.Position = UDim2.new(0, 12, 0, 42)
	subtitle.BackgroundTransparency = 1
	subtitle.Font = Enum.Font.GothamMedium
	subtitle.Text = "Vœux du Sanctuaire • Récompenses automatiques en Stardust"
	subtitle.TextColor3 = UI_TEXT_PRIMARY
	subtitle.TextSize = 16
	subtitle.TextXAlignment = Enum.TextXAlignment.Left
	subtitle.TextTruncate = Enum.TextTruncate.AtEnd
	subtitle.Parent = header
	subtitleLabel = subtitle

	-- Quests list container
	local cardsContainer = Instance.new("Frame")
	cardsContainer.Name = "QuestCards"
	cardsContainer.Size = UDim2.new(1, 0, 1, -138)
	cardsContainer.Position = UDim2.new(0, 0, 0, 84)
	cardsContainer.BackgroundTransparency = 1
	cardsContainer.Parent = root

	local cardsLayout = Instance.new("UIListLayout")
	cardsLayout.FillDirection = Enum.FillDirection.Vertical
	cardsLayout.SortOrder = Enum.SortOrder.LayoutOrder
	cardsLayout.Padding = UDim.new(0, 8)
	cardsLayout.Parent = cardsContainer

	table.clear(cardRefs)
	for index, quest in ipairs(QUESTS) do
		local cardFrame = Instance.new("Frame")
		cardFrame.Name = "Quest_" .. quest.Id
		cardFrame.LayoutOrder = index
		cardFrame.Size = UDim2.new(1, 0, 0, 71)
		cardFrame.BackgroundColor3 = UI_CARD_BG
		cardFrame.BorderSizePixel = 0
		cardFrame.Parent = cardsContainer

		local cardCorner = Instance.new("UICorner")
		cardCorner.CornerRadius = UDim.new(0, 8)
		cardCorner.Parent = cardFrame

		local cardStroke = Instance.new("UIStroke")
		cardStroke.Color = NEON_TURQUOISE_COLOR
		cardStroke.Thickness = 1.2
		cardStroke.Transparency = 0.65
		cardStroke.Parent = cardFrame

		local titleLabel = Instance.new("TextLabel")
		titleLabel.Name = "QuestTitle"
		titleLabel.Size = UDim2.new(1, -184, 0, 24)
		titleLabel.Position = UDim2.new(0, 14, 0, 6)
		titleLabel.BackgroundTransparency = 1
		titleLabel.Font = Enum.Font.GothamBold
		titleLabel.Text = string.format("%d. %s", index, quest.Title)
		titleLabel.TextColor3 = UI_TEXT_PRIMARY
		titleLabel.TextSize = 18
		titleLabel.TextXAlignment = Enum.TextXAlignment.Left
		titleLabel.TextTruncate = Enum.TextTruncate.AtEnd
		titleLabel.Parent = cardFrame

		local descLabel = Instance.new("TextLabel")
		descLabel.Name = "QuestDesc"
		descLabel.Size = UDim2.new(1, -184, 0, 18)
		descLabel.Position = UDim2.new(0, 14, 0, 29)
		descLabel.BackgroundTransparency = 1
		descLabel.Font = Enum.Font.Gotham
		descLabel.Text = quest.Description
		descLabel.TextColor3 = UI_TEXT_MUTED
		descLabel.TextSize = 14
		descLabel.TextXAlignment = Enum.TextXAlignment.Left
		descLabel.TextTruncate = Enum.TextTruncate.AtEnd
		descLabel.Parent = cardFrame

		local rewardLabel = Instance.new("TextLabel")
		rewardLabel.Name = "Reward"
		rewardLabel.Size = UDim2.new(0, 150, 0, 24)
		rewardLabel.Position = UDim2.new(1, -164, 0, 6)
		rewardLabel.BackgroundTransparency = 1
		rewardLabel.Font = Enum.Font.GothamBold
		rewardLabel.Text = string.format("+%d Stardust", quest.RewardStardust)
		rewardLabel.TextColor3 = ACCENT_GOLD_COLOR
		rewardLabel.TextSize = 17
		rewardLabel.TextXAlignment = Enum.TextXAlignment.Right
		rewardLabel.Parent = cardFrame

		local statusLabel = Instance.new("TextLabel")
		statusLabel.Name = "Status"
		statusLabel.Size = UDim2.new(0, 150, 0, 18)
		statusLabel.Position = UDim2.new(1, -164, 0, 29)
		statusLabel.BackgroundTransparency = 1
		statusLabel.Font = Enum.Font.GothamBold
		statusLabel.Text = string.format("Objectif : %d", quest.Target)
		statusLabel.TextColor3 = UI_TEXT_MUTED
		statusLabel.TextSize = 14
		statusLabel.TextXAlignment = Enum.TextXAlignment.Right
		statusLabel.Parent = cardFrame

		local barTrack = Instance.new("Frame")
		barTrack.Name = "ProgressTrack"
		barTrack.Size = UDim2.new(1, -28, 0, 10)
		barTrack.Position = UDim2.new(0, 14, 0, 52)
		barTrack.BackgroundColor3 = UI_BAR_TRACK_BG
		barTrack.BorderSizePixel = 0
		barTrack.ClipsDescendants = true
		barTrack.Parent = cardFrame

		local trackCorner = Instance.new("UICorner")
		trackCorner.CornerRadius = UDim.new(1, 0)
		trackCorner.Parent = barTrack

		local barFill = Instance.new("Frame")
		barFill.Name = "ProgressFill"
		barFill.Size = UDim2.fromScale(0, 1)
		barFill.BackgroundColor3 = NEON_TURQUOISE_COLOR
		barFill.BorderSizePixel = 0
		barFill.Parent = barTrack

		local fillCorner = Instance.new("UICorner")
		fillCorner.CornerRadius = UDim.new(1, 0)
		fillCorner.Parent = barFill

		cardRefs[quest.Id] = {
			Frame = cardFrame,
			TitleLabel = titleLabel,
			DescLabel = descLabel,
			RewardLabel = rewardLabel,
			StatusLabel = statusLabel,
			BarFill = barFill,
			Stroke = cardStroke,
		}
	end

	-- Footer
	local footer = Instance.new("Frame")
	footer.Name = "Footer"
	footer.Size = UDim2.new(1, 0, 0, 46)
	footer.Position = UDim2.new(0, 0, 1, -46)
	footer.BackgroundTransparency = 1
	footer.Parent = root

	local totalLabel = Instance.new("TextLabel")
	totalLabel.Name = "ServerTotal"
	totalLabel.Size = UDim2.new(1, 0, 0, 20)
	totalLabel.Position = UDim2.new(0, 0, 0, 0)
	totalLabel.BackgroundTransparency = 1
	totalLabel.Font = Enum.Font.GothamMedium
	totalLabel.Text = "Vœux accomplis sur le serveur : 0"
	totalLabel.TextColor3 = UI_TEXT_MUTED
	totalLabel.TextSize = 15
	totalLabel.TextXAlignment = Enum.TextXAlignment.Center
	totalLabel.Parent = footer
	serverTotalLabel = totalLabel

	local hintLabel = Instance.new("TextLabel")
	hintLabel.Name = "Hint"
	hintLabel.Size = UDim2.new(1, 0, 0, 24)
	hintLabel.Position = UDim2.new(0, 0, 0, 22)
	hintLabel.BackgroundTransparency = 1
	hintLabel.Font = Enum.Font.GothamBold
	hintLabel.Text = "Appuie sur [E] pour voir ta progression ou renouveler (4/4)"
	hintLabel.TextColor3 = NEON_TURQUOISE_COLOR
	hintLabel.TextSize = 15
	hintLabel.TextXAlignment = Enum.TextXAlignment.Center
	hintLabel.Parent = footer
	footerHintLabel = hintLabel

	refreshBoardDisplay()
end

-- Build 3D board asynchronously once StarSpawner has initialized floating islands
task.spawn(function()
	Services.WaitFor("StarSpawner")
	local boardsFolder = ensureBoardsFolder()
	buildQuestBoard(boardsFolder)
end)
