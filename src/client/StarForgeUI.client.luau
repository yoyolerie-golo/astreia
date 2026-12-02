--!strict
--[[
	ASTREIA - Star Forge UI (V5 Phase 12)
	Modal interface for the Star Forge ("Forge Stellaire"):
	  - 2 tabs: Ascension d'Etoiles & Elixirs Stellaires
	  - Left column: scrollable list of recipes with availability & Stardust badges
	  - Right column: recipe details, Mutation Pity bar (X / 5), output preview,
	    interactive unlocked star selector + "Auto-selection" mode, golden FORGER CTA
	  - Flash VFX (gold/turquoise) + Audio + Toast on ForgeCompleted
	Respects Theme.DS + Ornate.luau, Luau --!strict, responsive PC & Mobile.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Types = require(Shared:WaitForChild("Types"))
local Remotes = require(Shared:WaitForChild("Remotes"))

local Modules = script.Parent:WaitForChild("Modules")
local ClientState = require(Modules:WaitForChild("ClientState"))
local Theme = require(Modules:WaitForChild("Theme"))
local UIUtil = require(Modules:WaitForChild("UIUtil"))
local UIBus = require(Modules:WaitForChild("UIBus"))
local Audio = require(Modules:WaitForChild("Audio"))
local Toast = require(Modules:WaitForChild("Toast"))
local Settings = require(Modules:WaitForChild("Settings"))
local Ornate = require(Modules:WaitForChild("Ornate"))
local StarViewport = require(script.Parent:WaitForChild("StarViewport"))

local create = UIUtil.create
local D = Theme.DS.Colors
local DSF = Theme.DS.Fonts

local localPlayer = Players.LocalPlayer
local playerGui = localPlayer:WaitForChild("PlayerGui")

ClientState.Start()

local GetForgeCatalogRemote = Remotes.GetFunction("GetForgeCatalog")
local RequestForgeCraftRemote = Remotes.GetFunction("RequestForgeCraft")
local ForgeCompletedEvent = Remotes.GetEvent("ForgeCompleted")

-- ============================================================================
-- Constants & Palette
-- ============================================================================

local PANEL_NAME: UIBus.PanelName = "Forge"
local WIN_W = 840
local WIN_H = 536

local AURORA_TEAL = Color3.fromRGB(88, 232, 214)
local AURORA_VIOLET = Color3.fromRGB(186, 134, 255)
local DEFAULT_PITY_THRESHOLD = 5

-- Precompute possible stars per rarity for Ascension output previews.
local starsByRarity: { [Types.RarityId]: { Types.StarConfig } } = {}
for _, starCfg in ipairs(Config.Stars) do
	local bucket = starsByRarity[starCfg.Rarity]
	if not bucket then
		bucket = {}
		starsByRarity[starCfg.Rarity] = bucket
	end
	table.insert(bucket, starCfg)
end

-- ============================================================================
-- Local State
-- ============================================================================

local isOpen = false
local isCrafting = false
local isFetchingCatalog = false
local lastCatalogFetchAt = 0

local activeCategory: Types.ForgeRecipeCategory = "Ascension"
local selectedRecipeId: Types.ForgeRecipeId = "AscendUncommon"
local autoSelectMode = true
local manualSelectedIds: { [string]: boolean } = {}

local catalogRecipes: { Types.ForgeRecipeConfig } = Config.ForgeRecipes
local totalForges = 0
local pityThreshold = DEFAULT_PITY_THRESHOLD
local forgesUntilGuaranteedMutation: number? = nil
local lastForgedEntry: Types.CaughtStarEntry? = nil
local lastForgedRecipeId: Types.ForgeRecipeId? = nil
local currentPreviewKey: string? = nil

-- ============================================================================
-- Helpers
-- ============================================================================

local function getRecipeById(recipeId: Types.ForgeRecipeId): Types.ForgeRecipeConfig?
	for _, r in ipairs(catalogRecipes) do
		if r.Id == recipeId then
			return r
		end
	end
	return Config.ForgeRecipesById[recipeId]
end

local function getRecipesForCategory(category: Types.ForgeRecipeCategory): { Types.ForgeRecipeConfig }
	local list: { Types.ForgeRecipeConfig } = {}
	for _, r in ipairs(catalogRecipes) do
		if r.Category == category then
			table.insert(list, r)
		end
	end
	return list
end

local function getEligibleStars(requiredRarity: Types.RarityId?): { Types.CaughtStarEntry }
	if not requiredRarity then
		return {}
	end
	local profile = ClientState.GetProfile()
	if not profile or not profile.StarInventory then
		return {}
	end

	local list: { Types.CaughtStarEntry } = {}
	for _, entry in ipairs(profile.StarInventory) do
		if not entry.Locked then
			local starCfg = Config.StarsById[entry.StarId]
			if starCfg and starCfg.Rarity == requiredRarity then
				table.insert(list, entry)
			end
		end
	end

	-- Match server deterministic auto-selection order: non-mutated, lowest value, oldest first.
	table.sort(list, function(a: Types.CaughtStarEntry, b: Types.CaughtStarEntry): boolean
		local aMut = if a.MutationId ~= nil then 1 else 0
		local bMut = if b.MutationId ~= nil then 1 else 0
		if aMut ~= bMut then
			return aMut < bMut
		end
		if a.StardustValue ~= b.StardustValue then
			return a.StardustValue < b.StardustValue
		end
		return a.CaughtAt < b.CaughtAt
	end)

	return list
end

local function countManualSelected(eligible: { Types.CaughtStarEntry }): number
	local validIds: { [string]: boolean } = {}
	for _, entry in ipairs(eligible) do
		validIds[entry.EntryId] = true
	end
	local count = 0
	for id in pairs(manualSelectedIds) do
		if validIds[id] then
			count += 1
		else
			manualSelectedIds[id] = nil
		end
	end
	return count
end

local function getManualSelectedArray(eligible: { Types.CaughtStarEntry }): { string }
	local out: { string } = {}
	for _, entry in ipairs(eligible) do
		if manualSelectedIds[entry.EntryId] then
			table.insert(out, entry.EntryId)
		end
	end
	return out
end

local function formatDurationFr(seconds: number): string
	local s = math.max(0, math.floor(seconds))
	local m = math.floor(s / 60)
	local rem = s % 60
	if m > 0 and rem > 0 then
		return string.format("%d min %02d s", m, rem)
	elseif m > 0 then
		return string.format("%d min", m)
	end
	return string.format("%d s", s)
end

local function formatMultiplierFr(value: number): string
	local s = string.format("%.2f", value):gsub("0+$", ""):gsub("%.$", "")
	return "x" .. (s:gsub("%.", ","))
end

local function computePityProgress(): (number, number, boolean)
	local threshold = math.max(1, pityThreshold)
	if forgesUntilGuaranteedMutation ~= nil then
		local untilMut = math.max(0, math.floor(forgesUntilGuaranteedMutation))
		local guaranteedNext = untilMut <= 1
		local progress = math.clamp(threshold - untilMut, 0, threshold)
		return progress, threshold, guaranteedNext
	end
	local fallbackProgress = totalForges % threshold
	local guaranteedNext = fallbackProgress >= (threshold - 1)
	return fallbackProgress, threshold, guaranteedNext
end

local function getActiveBoostRemaining(boostId: string?): number?
	if not boostId then
		return nil
	end
	local boostsState = ClientState.GetActiveBoosts()
	local now = ClientState.Now()
	for _, entry in ipairs(boostsState.ActiveBoosts) do
		if entry.Id == boostId and entry.ExpiresAt > now then
			return entry.ExpiresAt - now
		end
	end
	return nil
end

local function setBlur(enabled: boolean)
	UIBus.SetModalBlur("StarForge", enabled, 10)
end

-- ============================================================================
-- GUI Construction
-- ============================================================================

local screenGui: ScreenGui = create("ScreenGui", {
	Name = "AstreiaStarForge",
	ResetOnSpawn = false,
	IgnoreGuiInset = true,
	DisplayOrder = 36,
	Enabled = false,
	ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
	Parent = playerGui,
})

local backdrop: TextButton = create("TextButton", {
	Name = "Backdrop",
	AutoButtonColor = false,
	Text = "",
	BackgroundColor3 = Color3.fromRGB(4, 6, 18),
	BackgroundTransparency = 1,
	Size = UDim2.fromScale(1, 1),
	ZIndex = 1,
	Parent = screenGui,
})

local canvas: Frame = create("Frame", {
	Name = "Canvas",
	BackgroundTransparency = 1,
	Size = UDim2.fromScale(1, 1),
	ZIndex = 2,
	Parent = screenGui,
})
UIUtil.attachAutoScale(canvas)

local modal: Frame = Ornate.frame({
	Name = "ForgeWindow",
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.fromScale(0.5, 0.5),
	Size = UDim2.fromOffset(WIN_W, WIN_H),
	ZIndex = 3,
	Parent = canvas,
})
local modalScale: UIScale = create("UIScale", { Scale = 1, Parent = modal })

Ornate.title(modal, "FORGE STELLAIRE", 28, 14, 6)
local closeButton = Ornate.closeButton(modal, 15)

-- Top-left Stardust indicator inside modal
local stardustChip: Frame = create("Frame", {
	Name = "StardustChip",
	BackgroundColor3 = D.CardBg,
	BackgroundTransparency = 0.25,
	Position = UDim2.fromOffset(26, 18),
	Size = UDim2.fromOffset(176, 30),
	ZIndex = 6,
	Parent = modal,
}, {
	create("UICorner", { CornerRadius = UDim.new(1, 0) }),
	create("UIStroke", { Color = D.Gold, Thickness = 1.2, Transparency = 0.35 }),
})
local sdStar = Ornate.star(stardustChip, 18, D.GoldBright, 0, 7)
sdStar.Position = UDim2.new(0, 16, 0.5, 0)
local stardustValueLabel: TextLabel = create("TextLabel", {
	Name = "Amount",
	BackgroundTransparency = 1,
	Position = UDim2.fromOffset(30, 0),
	Size = UDim2.new(1, -38, 1, 0),
	FontFace = DSF.BodyBold,
	Text = "0 Stardust",
	TextColor3 = D.GoldBright,
	TextSize = 13,
	TextXAlignment = Enum.TextXAlignment.Left,
	ZIndex = 7,
	Parent = stardustChip,
})

-- Top-right total forges badge
local forgesCountLabel: TextLabel = create("TextLabel", {
	Name = "TotalForges",
	BackgroundColor3 = D.CardBg,
	BackgroundTransparency = 0.25,
	AnchorPoint = Vector2.new(1, 0),
	Position = UDim2.new(1, -48, 0, 18),
	Size = UDim2.fromOffset(148, 30),
	FontFace = DSF.BodyBold,
	Text = "Forges : 0",
	TextColor3 = D.Secondary,
	TextSize = 13,
	ZIndex = 6,
	Parent = modal,
}, {
	create("UICorner", { CornerRadius = UDim.new(1, 0) }),
	create("UIStroke", { Color = D.CardStroke, Thickness = 1.2, Transparency = 0.25 }),
})

-- Flash overlay for ForgeCompleted celebration
local flashLayer: Frame = create("Frame", {
	Name = "FlashLayer",
	BackgroundColor3 = D.GoldBright,
	BackgroundTransparency = 1,
	ClipsDescendants = true,
	Size = UDim2.fromScale(1, 1),
	ZIndex = 30,
	Parent = modal,
}, {
	create("UICorner", { CornerRadius = Theme.DS.WindowCorner }),
	create("UIGradient", {
		Color = ColorSequence.new({
			ColorSequenceKeypoint.new(0, AURORA_TEAL),
			ColorSequenceKeypoint.new(0.5, D.GoldBright),
			ColorSequenceKeypoint.new(1, AURORA_VIOLET),
		}),
		Rotation = 35,
	}),
})

-- ============================================================================
-- Tabs Row
-- ============================================================================

local tabsRow: Frame = create("Frame", {
	Name = "Tabs",
	BackgroundTransparency = 1,
	AnchorPoint = Vector2.new(0.5, 0),
	Position = UDim2.new(0.5, 0, 0, 68),
	Size = UDim2.fromOffset(486, 34),
	ZIndex = 6,
	Parent = modal,
}, {
	create("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal,
		HorizontalAlignment = Enum.HorizontalAlignment.Center,
		Padding = UDim.new(0, 14),
		SortOrder = Enum.SortOrder.LayoutOrder,
	}),
})

type TabEntry = {
	category: Types.ForgeRecipeCategory,
	button: TextButton,
	stroke: UIStroke,
}

local tabEntries: { TabEntry } = {}

local function createTab(category: Types.ForgeRecipeCategory, label: string, order: number): TabEntry
	local button = Ornate.secondaryButton({
		text = label,
		size = Vector2.new(232, 34),
		textSize = 14,
		layoutOrder = order,
		z = 6,
		parent = tabsRow,
	})
	button.Name = "Tab_" .. category
	local stroke = button:FindFirstChildOfClass("UIStroke") :: UIStroke
	Ornate.hover(button)
	return { category = category, button = button, stroke = stroke }
end

local ascensionTab = createTab("Ascension", "Ascension d'Étoiles", 1)
local elixirTab = createTab("Elixir", "Élixirs Stellaires", 2)
table.insert(tabEntries, ascensionTab)
table.insert(tabEntries, elixirTab)

-- ============================================================================
-- Left Column: Recipe List
-- ============================================================================

local leftPanel = Ornate.card({
	Name = "RecipeColumn",
	Position = UDim2.fromOffset(22, 112),
	Size = UDim2.fromOffset(278, 404),
	BackgroundTransparency = 0.3,
	ZIndex = 5,
	Parent = modal,
}, false)

local recipeScroll: ScrollingFrame = create("ScrollingFrame", {
	Name = "RecipeList",
	BackgroundTransparency = 1,
	BorderSizePixel = 0,
	Position = UDim2.fromOffset(8, 8),
	Size = UDim2.new(1, -16, 1, -16),
	CanvasSize = UDim2.new(0, 0, 0, 0),
	AutomaticCanvasSize = Enum.AutomaticSize.Y,
	ScrollBarThickness = 4,
	ScrollBarImageColor3 = D.Gold,
	ScrollBarImageTransparency = 0.2,
	ZIndex = 6,
	Parent = leftPanel,
}, {
	create("UIListLayout", {
		Padding = UDim.new(0, 8),
		SortOrder = Enum.SortOrder.LayoutOrder,
	}),
	create("UIPadding", {
		PaddingTop = UDim.new(0, 2),
		PaddingBottom = UDim.new(0, 6),
		PaddingLeft = UDim.new(0, 2),
		PaddingRight = UDim.new(0, 6),
	}),
})

-- ============================================================================
-- Right Column: Recipe Detail & Star Selector
-- ============================================================================

local rightPanel = Ornate.card({
	Name = "DetailColumn",
	Position = UDim2.fromOffset(312, 112),
	Size = UDim2.fromOffset(506, 404),
	BackgroundTransparency = 0.24,
	ZIndex = 5,
	Parent = modal,
}, false)

-- 1. Header
local detailTitle: TextLabel = create("TextLabel", {
	Name = "RecipeTitle",
	BackgroundTransparency = 1,
	Position = UDim2.fromOffset(16, 12),
	Size = UDim2.new(1, -172, 0, 26),
	FontFace = DSF.TitleBold,
	Text = "Fusion Peu Commune",
	TextColor3 = D.Title,
	TextSize = 20,
	TextTruncate = Enum.TextTruncate.AtEnd,
	TextXAlignment = Enum.TextXAlignment.Left,
	ZIndex = 6,
	Parent = rightPanel,
})

local outputBadge: TextLabel = create("TextLabel", {
	Name = "OutputBadge",
	BackgroundColor3 = D.WindowBottom,
	BackgroundTransparency = 0.15,
	AnchorPoint = Vector2.new(1, 0),
	Position = UDim2.new(1, -16, 0, 12),
	Size = UDim2.fromOffset(146, 24),
	FontFace = DSF.BodyBold,
	Text = "INHABITUEL",
	TextColor3 = AURORA_TEAL,
	TextSize = 12,
	ZIndex = 6,
	Parent = rightPanel,
}, {
	create("UICorner", { CornerRadius = UDim.new(1, 0) }),
	create("UIStroke", { Name = "BadgeStroke", Color = AURORA_TEAL, Thickness = 1.2, Transparency = 0.25 }),
})
local outputBadgeStroke = outputBadge:FindFirstChild("BadgeStroke") :: UIStroke

local detailDesc: TextLabel = create("TextLabel", {
	Name = "RecipeDesc",
	BackgroundTransparency = 1,
	Position = UDim2.fromOffset(16, 40),
	Size = UDim2.new(1, -32, 0, 34),
	FontFace = DSF.Body,
	Text = "",
	TextColor3 = D.Secondary,
	TextSize = 12,
	TextWrapped = true,
	TextXAlignment = Enum.TextXAlignment.Left,
	TextYAlignment = Enum.TextYAlignment.Top,
	ZIndex = 6,
	Parent = rightPanel,
})

-- 2. Stats & Preview Box
local infoBox = Ornate.card({
	Name = "InfoBox",
	Position = UDim2.fromOffset(14, 78),
	Size = UDim2.new(1, -28, 0, 94),
	BackgroundColor3 = D.WindowBottom,
	BackgroundTransparency = 0.18,
	ZIndex = 6,
	Parent = rightPanel,
}, false)

local previewFrame: Frame = create("Frame", {
	Name = "StarPreviewHost",
	BackgroundColor3 = D.CardBg,
	BackgroundTransparency = 0.3,
	AnchorPoint = Vector2.new(0, 0.5),
	Position = UDim2.new(0, 10, 0.5, 0),
	Size = UDim2.fromOffset(78, 78),
	ZIndex = 7,
	Parent = infoBox,
}, {
	create("UICorner", { CornerRadius = UDim.new(0, 12) }),
	create("UIStroke", {
		Name = "PreviewStroke",
		Color = D.Gold,
		Thickness = 1.4,
		Transparency = 0.25,
	}),
})
local previewFrameStroke = previewFrame:FindFirstChild("PreviewStroke") :: UIStroke

local costLine: TextLabel = create("TextLabel", {
	Name = "CostLine",
	BackgroundTransparency = 1,
	Position = UDim2.fromOffset(98, 8),
	Size = UDim2.new(0.45, -48, 0, 20),
	FontFace = DSF.BodyBold,
	Text = "Coût : 50 Stardust",
	TextColor3 = D.GoldBright,
	TextSize = 13,
	TextTruncate = Enum.TextTruncate.AtEnd,
	TextXAlignment = Enum.TextXAlignment.Left,
	ZIndex = 7,
	Parent = infoBox,
})

local reqStarsLine: TextLabel = create("TextLabel", {
	Name = "ReqStarsLine",
	BackgroundTransparency = 1,
	AnchorPoint = Vector2.new(1, 0),
	Position = UDim2.new(1, -12, 0, 8),
	Size = UDim2.new(0.55, -62, 0, 20),
	FontFace = DSF.BodyBold,
	Text = "Étoiles : 0 / 5 (Commun)",
	TextColor3 = D.Secondary,
	TextSize = 13,
	TextTruncate = Enum.TextTruncate.AtEnd,
	TextXAlignment = Enum.TextXAlignment.Right,
	ZIndex = 7,
	Parent = infoBox,
})

local previewLine: TextLabel = create("TextLabel", {
	Name = "PreviewLine",
	BackgroundTransparency = 1,
	Position = UDim2.fromOffset(98, 31),
	Size = UDim2.new(1, -110, 0, 20),
	FontFace = DSF.Body,
	Text = "",
	TextColor3 = AURORA_TEAL,
	TextSize = 12,
	TextTruncate = Enum.TextTruncate.AtEnd,
	TextXAlignment = Enum.TextXAlignment.Left,
	ZIndex = 7,
	Parent = infoBox,
})

-- Pity Mutation Bar (shown for Ascension recipes; hidden for Elixirs where elixirActiveLine shows instead)
local pityContainer: Frame = create("Frame", {
	Name = "PityContainer",
	BackgroundTransparency = 1,
	Position = UDim2.fromOffset(98, 54),
	Size = UDim2.new(1, -110, 0, 34),
	ZIndex = 7,
	Parent = infoBox,
})

local pityLeftLabel: TextLabel = create("TextLabel", {
	Name = "PityLeft",
	BackgroundTransparency = 1,
	Position = UDim2.fromOffset(0, 0),
	Size = UDim2.new(0, 96, 0, 16),
	FontFace = DSF.BodyBold,
	Text = "Pity Mutation",
	TextColor3 = D.Title,
	TextSize = 12,
	TextXAlignment = Enum.TextXAlignment.Left,
	ZIndex = 8,
	Parent = pityContainer,
})

local pityRightLabel: TextLabel = create("TextLabel", {
	Name = "PityRight",
	BackgroundTransparency = 1,
	AnchorPoint = Vector2.new(1, 0),
	Position = UDim2.new(1, 0, 0, 0),
	Size = UDim2.new(1, -100, 0, 16),
	FontFace = DSF.BodyBold,
	Text = "0 / 5 avant mutation garantie",
	TextColor3 = D.GoldBright,
	TextStrokeColor3 = Color3.fromRGB(120, 76, 12),
	TextStrokeTransparency = 1,
	TextSize = 11,
	TextXAlignment = Enum.TextXAlignment.Right,
	ZIndex = 8,
	Parent = pityContainer,
})

local pityTrackStroke: UIStroke = create("UIStroke", {
	Color = D.CardStroke,
	Thickness = 1,
	Transparency = 0.25,
})

local pityTrack: Frame = create("Frame", {
	Name = "PityTrack",
	BackgroundColor3 = Color3.fromRGB(16, 26, 52),
	Position = UDim2.fromOffset(0, 20),
	Size = UDim2.new(1, 0, 0, 10),
	ClipsDescendants = true,
	ZIndex = 8,
	Parent = pityContainer,
}, {
	create("UICorner", { CornerRadius = UDim.new(1, 0) }),
	pityTrackStroke,
})

local pityFillGradient: UIGradient = create("UIGradient", {
	Color = ColorSequence.new(AURORA_TEAL, D.GoldBright),
	Rotation = 0,
})

local pityFill: Frame = create("Frame", {
	Name = "PityFill",
	BackgroundColor3 = Color3.new(1, 1, 1),
	Size = UDim2.fromScale(0, 1),
	ZIndex = 9,
	Parent = pityTrack,
}, {
	create("UICorner", { CornerRadius = UDim.new(1, 0) }),
	pityFillGradient,
})

-- Elixir status line (shown in place of Pity bar for Elixir recipes)
local elixirMetaLabel: TextLabel = create("TextLabel", {
	Name = "ElixirMeta",
	BackgroundTransparency = 1,
	Position = UDim2.fromOffset(98, 56),
	Size = UDim2.new(1, -110, 0, 30),
	FontFace = DSF.BodyBold,
	Text = "",
	TextColor3 = D.Claimed,
	TextSize = 12,
	TextWrapped = true,
	TextXAlignment = Enum.TextXAlignment.Left,
	Visible = false,
	ZIndex = 7,
	Parent = infoBox,
})

-- 3. Star Selector Area
local selectorHeader: Frame = create("Frame", {
	Name = "SelectorHeader",
	BackgroundTransparency = 1,
	Position = UDim2.fromOffset(14, 178),
	Size = UDim2.new(1, -28, 0, 28),
	ZIndex = 6,
	Parent = rightPanel,
})

local selectorTitleLabel: TextLabel = create("TextLabel", {
	Name = "SelectorTitle",
	BackgroundTransparency = 1,
	Position = UDim2.fromOffset(2, 0),
	Size = UDim2.new(1, -158, 1, 0),
	FontFace = DSF.BodyBold,
	Text = "Étoiles à sacrifier",
	TextColor3 = D.Title,
	TextSize = 13,
	TextXAlignment = Enum.TextXAlignment.Left,
	ZIndex = 7,
	Parent = selectorHeader,
})

local autoSelectButton = Ornate.secondaryButton({
	text = "Auto-sélection : OUI",
	size = Vector2.new(152, 26),
	anchor = Vector2.new(1, 0.5),
	position = UDim2.new(1, 0, 0.5, 0),
	textSize = 12,
	z = 7,
	parent = selectorHeader,
})
autoSelectButton.Name = "AutoSelectButton"
local autoSelectStroke = autoSelectButton:FindFirstChildOfClass("UIStroke") :: UIStroke
Ornate.hover(autoSelectButton)

local selectorBox = Ornate.card({
	Name = "SelectorBox",
	Position = UDim2.fromOffset(14, 210),
	Size = UDim2.new(1, -28, 0, 128),
	BackgroundColor3 = D.WindowBottom,
	BackgroundTransparency = 0.22,
	ZIndex = 6,
	Parent = rightPanel,
}, false)

local starGridScroll: ScrollingFrame = create("ScrollingFrame", {
	Name = "StarGrid",
	BackgroundTransparency = 1,
	BorderSizePixel = 0,
	Position = UDim2.fromOffset(6, 6),
	Size = UDim2.new(1, -12, 1, -12),
	CanvasSize = UDim2.new(0, 0, 0, 0),
	AutomaticCanvasSize = Enum.AutomaticSize.Y,
	ScrollBarThickness = 4,
	ScrollBarImageColor3 = D.Gold,
	ScrollBarImageTransparency = 0.25,
	ZIndex = 7,
	Parent = selectorBox,
}, {
	create("UIGridLayout", {
		CellSize = UDim2.fromOffset(146, 54),
		CellPadding = UDim2.fromOffset(6, 6),
		SortOrder = Enum.SortOrder.LayoutOrder,
	}),
	create("UIPadding", {
		PaddingTop = UDim.new(0, 2),
		PaddingBottom = UDim.new(0, 4),
		PaddingLeft = UDim.new(0, 2),
		PaddingRight = UDim.new(0, 6),
	}),
})

local selectorEmptyLabel: TextLabel = create("TextLabel", {
	Name = "EmptyMessage",
	BackgroundTransparency = 1,
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.fromScale(0.5, 0.5),
	Size = UDim2.new(1, -36, 0, 60),
	FontFace = DSF.Body,
	Text = "",
	TextColor3 = D.Muted,
	TextSize = 13,
	TextWrapped = true,
	Visible = false,
	ZIndex = 8,
	Parent = selectorBox,
})

-- 4. Bottom Action Footer
local actionStatusLabel: TextLabel = create("TextLabel", {
	Name = "ActionStatus",
	BackgroundTransparency = 1,
	Position = UDim2.fromOffset(16, 346),
	Size = UDim2.new(1, -234, 0, 48),
	FontFace = DSF.Body,
	Text = "",
	TextColor3 = D.Secondary,
	TextSize = 12,
	TextWrapped = true,
	TextXAlignment = Enum.TextXAlignment.Left,
	ZIndex = 6,
	Parent = rightPanel,
})

local forgeButton: TextButton = Ornate.goldButton({
	text = "FORGER",
	size = Vector2.new(198, 46),
	position = UDim2.new(1, -16, 1, -12),
	anchor = Vector2.new(1, 1),
	parent = rightPanel,
	textSize = 20,
	z = 7,
})
local forgeButtonFill = forgeButton:FindFirstChild("Fill") :: UIGradient?
local forgeButtonScale: UIScale = Ornate.hover(forgeButton)

-- ============================================================================
-- Rendering
-- ============================================================================

local renderAll: () -> ()

local function clearDynamicChildren(parent: Instance)
	for _, child in ipairs(parent:GetChildren()) do
		if child:IsA("GuiObject") then
			child:Destroy()
		end
	end
end

local function updateTabsVisual()
	for _, entry in ipairs(tabEntries) do
		local active = entry.category == activeCategory
		entry.button.BackgroundColor3 = if active then Color3.fromHex("#1F3058") else D.SecondaryBg
		entry.button.BackgroundTransparency = if active then 0.08 else Theme.DS.SecondaryTransparency
		entry.button.TextColor3 = if active then D.Gold else D.SecondaryText
		entry.button.FontFace = if active then DSF.BodyBold else DSF.Body
		entry.stroke.Color = D.SecondaryStroke
		entry.stroke.Thickness = if active then 1.5 else 1
		entry.stroke.Transparency = if active then 0.08 else Theme.DS.SecondaryStrokeTransparency
	end
end

local function renderRecipeList()
	clearDynamicChildren(recipeScroll)

	local profile = ClientState.GetProfile()
	local stardust = if profile then profile.Stardust else 0
	local list = getRecipesForCategory(activeCategory)

	-- Ensure selectedRecipeId belongs to activeCategory
	local foundSelected = false
	for _, r in ipairs(list) do
		if r.Id == selectedRecipeId then
			foundSelected = true
			break
		end
	end
	if not foundSelected and #list > 0 then
		selectedRecipeId = list[1].Id
		table.clear(manualSelectedIds)
	end

	for index, recipe in ipairs(list) do
		local isSelected = recipe.Id == selectedRecipeId
		local eligibleCount = #getEligibleStars(recipe.RequiredRarity)
		local hasStars = recipe.RequiredStarCount <= 0 or eligibleCount >= recipe.RequiredStarCount
		local hasDust = stardust >= recipe.StardustCost
		local canCraft = hasStars and hasDust

		local accentColor = AURORA_TEAL
		if recipe.Category == "Ascension" and recipe.OutputRarity then
			local outCfg = Config.RaritiesById[recipe.OutputRarity]
			if outCfg then
				accentColor = outCfg.Color
			end
		elseif recipe.Id == "ElixirMutation" then
			accentColor = AURORA_VIOLET
		elseif recipe.Id == "ElixirTwilight" then
			accentColor = D.GoldBright
		end

		local cardObj, cardStroke = Ornate.card({
			ClassName = "TextButton",
			Name = "Recipe_" .. recipe.Id,
			AutoButtonColor = false,
			Text = "",
			Size = UDim2.new(1, -2, 0, 66),
			LayoutOrder = index,
			BackgroundColor3 = if isSelected then Color3.fromRGB(26, 40, 78) else D.CardBg,
			ZIndex = 7,
			Parent = recipeScroll,
		}, isSelected)
		local rawCardBtn: any = cardObj
		local cardBtn: TextButton = rawCardBtn
		Ornate.hover(cardBtn)

		create("Frame", {
			Name = "AccentBar",
			BackgroundColor3 = accentColor,
			Position = UDim2.fromOffset(0, 6),
			Size = UDim2.new(0, 4, 1, -12),
			ZIndex = 8,
			Parent = cardBtn,
		}, { create("UICorner", { CornerRadius = UDim.new(1, 0) }) })

		create("TextLabel", {
			Name = "Title",
			BackgroundTransparency = 1,
			Position = UDim2.fromOffset(12, 8),
			Size = UDim2.new(1, -20, 0, 22),
			FontFace = DSF.BodyBold,
			Text = recipe.DisplayName,
			TextColor3 = if isSelected then D.GoldBright else D.Title,
			TextSize = 13,
			TextTruncate = Enum.TextTruncate.AtEnd,
			TextXAlignment = Enum.TextXAlignment.Left,
			ZIndex = 8,
			Parent = cardBtn,
		})

		create("TextLabel", {
			Name = "Cost",
			BackgroundTransparency = 1,
			Position = UDim2.fromOffset(12, 36),
			Size = UDim2.new(0.55, -12, 0, 20),
			FontFace = DSF.Body,
			Text = UIUtil.formatNumber(recipe.StardustCost) .. " Stardust",
			TextColor3 = if hasDust then D.Gold else D.Danger,
			TextSize = 11,
			TextXAlignment = Enum.TextXAlignment.Left,
			ZIndex = 8,
			Parent = cardBtn,
		})

		local badgeText = if recipe.RequiredStarCount <= 0
			then "Sans étoile"
			else string.format("%d/%d", math.min(eligibleCount, recipe.RequiredStarCount), recipe.RequiredStarCount)
		local badgeColor = if canCraft then D.Claimed elseif hasStars then AURORA_TEAL else D.Danger

		create("TextLabel", {
			Name = "Availability",
			BackgroundColor3 = D.WindowBottom,
			BackgroundTransparency = 0.2,
			AnchorPoint = Vector2.new(1, 0),
			Position = UDim2.new(1, -10, 0, 35),
			Size = UDim2.fromOffset(78, 22),
			FontFace = DSF.BodyBold,
			Text = badgeText,
			TextColor3 = badgeColor,
			TextSize = 11,
			ZIndex = 8,
			Parent = cardBtn,
		}, {
			create("UICorner", { CornerRadius = UDim.new(1, 0) }),
			create("UIStroke", { Color = badgeColor, Thickness = 1, Transparency = 0.4 }),
		})

		cardBtn.Activated:Connect(function()
			if selectedRecipeId ~= recipe.Id then
				Audio.PlayUI("Click")
				selectedRecipeId = recipe.Id
				lastForgedEntry = nil
				lastForgedRecipeId = nil
				table.clear(manualSelectedIds)
				renderAll()
			end
		end)

		local _ = cardStroke
	end
end

local function updateElixirMeta(recipe: Types.ForgeRecipeConfig)
	local durationSec = recipe.BoostDurationSeconds or 600
	local activeRem = getActiveBoostRemaining(recipe.BoostId)
	if activeRem and activeRem > 0 then
		elixirMetaLabel.Text = string.format(
			"Déjà actif (%s restant) • Forger prolongera sa durée de %s.",
			UIUtil.formatClock(activeRem),
			formatDurationFr(durationSec)
		)
		elixirMetaLabel.TextColor3 = D.Claimed
	else
		elixirMetaLabel.Text = string.format(
			"Durée : %s • Cumulable avec la météo, l'équipement et la Bénédiction Cosmique.",
			formatDurationFr(durationSec)
		)
		elixirMetaLabel.TextColor3 = D.Secondary
	end
end

local function updateRecipePreview3D(
	recipe: Types.ForgeRecipeConfig,
	eligible: { Types.CaughtStarEntry },
	accentColor: Color3
)
	local previewStar: Types.StarConfig? = nil
	local previewMutationId: string? = nil

	if lastForgedEntry and lastForgedRecipeId == recipe.Id then
		previewStar = Config.StarsById[lastForgedEntry.StarId]
		previewMutationId = lastForgedEntry.MutationId
	elseif recipe.Category == "Ascension" then
		local outList = if recipe.OutputRarity then starsByRarity[recipe.OutputRarity] else nil
		if outList and #outList > 0 then
			previewStar = outList[1]
		end
	else
		-- Elixir: show the first picked star (manual or auto), else a representative star of the recipe's rarity.
		if not autoSelectMode then
			for _, entry in ipairs(eligible) do
				if manualSelectedIds[entry.EntryId] then
					previewStar = Config.StarsById[entry.StarId]
					previewMutationId = entry.MutationId
					break
				end
			end
		elseif #eligible > 0 then
			previewStar = Config.StarsById[eligible[1].StarId]
			previewMutationId = eligible[1].MutationId
		end
		if not previewStar and recipe.RequiredRarity then
			local reqList = starsByRarity[recipe.RequiredRarity]
			if reqList and #reqList > 0 then
				previewStar = reqList[1]
			end
		end
		if not previewStar then
			previewStar = Config.Stars[#Config.Stars] or Config.Stars[1]
		end
	end

	local mutCfg = if previewMutationId then Config.MutationsById[previewMutationId] else nil
	previewFrameStroke.Color = if mutCfg then mutCfg.Color else accentColor

	local nextKey = if previewStar then (previewStar.Id .. ":" .. tostring(previewMutationId or "")) else ""
	if nextKey == currentPreviewKey then
		return
	end
	currentPreviewKey = nextKey
	clearDynamicChildren(previewFrame)

	if previewStar then
		local vp = StarViewport.create(previewFrame, previewStar, 76, {
			z = 8,
			anchor = Vector2.new(0.5, 0.5),
			position = UDim2.fromScale(0.5, 0.5),
			mutationId = previewMutationId,
			showHalo = true,
			showSparkle = true,
		})
		vp.AnchorPoint = Vector2.new(0.5, 0.5)
		vp.Position = UDim2.fromScale(0.5, 0.5)
	end
end

local function renderDetailAndSelector()
	local recipe = getRecipeById(selectedRecipeId)
	if not recipe then
		return
	end

	local profile = ClientState.GetProfile()
	local stardust = if profile then profile.Stardust else 0
	local hasDust = stardust >= recipe.StardustCost
	local eligible = getEligibleStars(recipe.RequiredRarity)
	local reqCount = recipe.RequiredStarCount
	local hasEnoughStars = reqCount <= 0 or #eligible >= reqCount

	detailTitle.Text = recipe.DisplayName
	detailDesc.Text = recipe.Description

	-- Output badge & preview
	local previewAccent = AURORA_TEAL
	if recipe.Category == "Ascension" then
		local outRarity = if recipe.OutputRarity then Config.RaritiesById[recipe.OutputRarity] else nil
		local outColor = if outRarity then outRarity.Color else D.GoldBright
		previewAccent = outColor
		outputBadge.Text = if outRarity then string.upper(outRarity.DisplayName) else "ASCENSION"
		outputBadge.TextColor3 = outColor
		outputBadgeStroke.Color = outColor

		local possibleNames: { string } = {}
		if recipe.OutputRarity and starsByRarity[recipe.OutputRarity] then
			for _, st in ipairs(starsByRarity[recipe.OutputRarity]) do
				table.insert(possibleNames, st.DisplayName)
			end
		end
		local mutPct = math.floor((recipe.MutationRollBonus or 0) * 100 + 0.5)
		previewLine.Text = string.format(
			"Sortie : %s  •  Bonus mutation +%d %%",
			if #possibleNames > 0 then table.concat(possibleNames, ", ") else "Étoile supérieure",
			mutPct
		)
		previewLine.TextColor3 = outColor

		pityContainer.Visible = true
		elixirMetaLabel.Visible = false

		local progress, threshold, guaranteedNext = computePityProgress()
		local fillRatio = math.clamp(progress / math.max(1, threshold), 0, 1)
		UIUtil.tween(pityFill, Theme.Motion.Normal, { Size = UDim2.fromScale(fillRatio, 1) })
		if guaranteedNext then
			pityLeftLabel.TextColor3 = D.GoldBright
			pityRightLabel.Text = "PROCHAINE ASCENSION : MUTATION GARANTIE !"
			pityRightLabel.TextColor3 = D.GoldBright
			pityRightLabel.TextStrokeTransparency = 0.55
			pityTrackStroke.Color = D.GoldBright
			pityTrackStroke.Thickness = 1.8
			pityTrackStroke.Transparency = 0.05
			pityFillGradient.Color = ColorSequence.new(D.GoldLight, D.GoldBright)
		else
			pityLeftLabel.TextColor3 = D.Title
			pityRightLabel.Text = string.format("%d / %d avant mutation garantie", progress, threshold)
			pityRightLabel.TextColor3 = AURORA_TEAL
			pityRightLabel.TextStrokeTransparency = 1
			pityTrackStroke.Color = D.CardStroke
			pityTrackStroke.Thickness = 1
			pityTrackStroke.Transparency = 0.25
			pityFillGradient.Color = ColorSequence.new(AURORA_TEAL, D.GoldBright)
		end
	else
		local durationSec = recipe.BoostDurationSeconds or 600
		if recipe.Id == "ElixirMutation" then
			previewAccent = AURORA_VIOLET
		elseif recipe.Id == "ElixirTwilight" then
			previewAccent = D.GoldBright
		end
		outputBadge.Text = "ÉLIXIR • " .. formatDurationFr(durationSec)
		outputBadge.TextColor3 = AURORA_TEAL
		outputBadgeStroke.Color = AURORA_TEAL

		local parts: { string } = {}
		if recipe.BoostLuckMultiplier and recipe.BoostLuckMultiplier > 1 then
			table.insert(parts, "Chance " .. formatMultiplierFr(recipe.BoostLuckMultiplier))
		end
		if recipe.BoostMutationBonus and recipe.BoostMutationBonus > 0 then
			table.insert(parts, string.format("Mutation +%d %%", math.floor(recipe.BoostMutationBonus * 100 + 0.5)))
		end
		if recipe.BoostSpeedMultiplier and recipe.BoostSpeedMultiplier > 1 then
			table.insert(parts, "Vitesse " .. formatMultiplierFr(recipe.BoostSpeedMultiplier))
		end
		previewLine.Text = "Effets : " .. (if #parts > 0 then table.concat(parts, "  •  ") else "Boost stellaire")
		previewLine.TextColor3 = AURORA_TEAL

		pityContainer.Visible = false
		elixirMetaLabel.Visible = true
		updateElixirMeta(recipe)
	end

	updateRecipePreview3D(recipe, eligible, previewAccent)

	-- Cost & required stars
	costLine.Text = "Coût : " .. UIUtil.formatNumber(recipe.StardustCost) .. " Stardust"
	costLine.TextColor3 = if hasDust then D.GoldBright else D.Danger

	if reqCount <= 0 then
		reqStarsLine.Text = "0 étoile requise"
		reqStarsLine.TextColor3 = AURORA_TEAL
	else
		local reqRarityCfg = if recipe.RequiredRarity then Config.RaritiesById[recipe.RequiredRarity] else nil
		local reqRarityName = if reqRarityCfg then reqRarityCfg.DisplayName else tostring(recipe.RequiredRarity)
		reqStarsLine.Text = string.format("Étoiles : %d / %d (%s)", #eligible, reqCount, reqRarityName)
		reqStarsLine.TextColor3 = if hasEnoughStars then D.Claimed else D.Danger
	end

	-- Auto-select toggle button state
	autoSelectButton.Visible = reqCount > 0
	if reqCount > 0 then
		autoSelectButton.Text = if autoSelectMode then "Auto-sélection : OUI" else "Auto-sélection : NON"
		autoSelectButton.BackgroundColor3 = if autoSelectMode then Color3.fromHex("#1F3058") else D.SecondaryBg
		autoSelectButton.BackgroundTransparency = if autoSelectMode then 0.08 else Theme.DS.SecondaryTransparency
		autoSelectButton.TextColor3 = if autoSelectMode then D.Gold else D.SecondaryText
		autoSelectButton.FontFace = if autoSelectMode then DSF.BodyBold else DSF.Body
		autoSelectStroke.Color = D.SecondaryStroke
		autoSelectStroke.Thickness = if autoSelectMode then 1.5 else 1
		autoSelectStroke.Transparency = if autoSelectMode then 0.08 else Theme.DS.SecondaryStrokeTransparency
	end

	-- Render interactive star grid
	clearDynamicChildren(starGridScroll)

	local manualCount = countManualSelected(eligible)

	if reqCount <= 0 then
		selectorTitleLabel.Text = "Catalyse de Stardust pure"
		selectorEmptyLabel.Visible = true
		selectorEmptyLabel.Text = "Cet élixir se distille uniquement avec de la Stardust — aucune étoile ne sera sacrifiée."
		selectorEmptyLabel.TextColor3 = AURORA_TEAL
	elseif #eligible == 0 then
		local reqRarityCfg = if recipe.RequiredRarity then Config.RaritiesById[recipe.RequiredRarity] else nil
		local reqRarityName = if reqRarityCfg then reqRarityCfg.DisplayName else tostring(recipe.RequiredRarity)
		selectorTitleLabel.Text = string.format("Étoiles à sacrifier (0 / %d)", reqCount)
		selectorEmptyLabel.Visible = true
		selectorEmptyLabel.Text = string.format(
			"Aucune étoile %s déverrouillée dans ton sac. Capture des étoiles ou déverrouille-les dans ton Sac.",
			reqRarityName
		)
		selectorEmptyLabel.TextColor3 = D.Muted
	else
		selectorEmptyLabel.Visible = false
		if autoSelectMode then
			selectorTitleLabel.Text = string.format(
				"Auto-sélection (%d / %d — clique une étoile pour choisir)",
				math.min(#eligible, reqCount),
				reqCount
			)
		else
			selectorTitleLabel.Text = string.format("Sélection manuelle (%d / %d)", manualCount, reqCount)
		end

		for i, entry in ipairs(eligible) do
			local starCfg = Config.StarsById[entry.StarId]
			local rarityCfg = if starCfg then Config.RaritiesById[starCfg.Rarity] else nil
			local mutCfg = if entry.MutationId then Config.MutationsById[entry.MutationId] else nil

			local isAutoPicked = autoSelectMode and i <= reqCount
			local isManualPicked = (not autoSelectMode) and (manualSelectedIds[entry.EntryId] == true)
			local highlighted = isAutoPicked or isManualPicked

			local tileObj, tileStroke = Ornate.card({
				ClassName = "TextButton",
				Name = "Star_" .. entry.EntryId,
				AutoButtonColor = false,
				Text = "",
				LayoutOrder = i,
				BackgroundColor3 = if highlighted then Color3.fromRGB(32, 48, 92) else D.CardBg,
				ZIndex = 8,
				Parent = starGridScroll,
			}, highlighted)
			local rawTileBtn: any = tileObj
			local tileBtn: TextButton = rawTileBtn
			if isAutoPicked then
				tileStroke.Color = AURORA_TEAL
				tileStroke.Thickness = 2
			end

			if starCfg then
				local miniVp = StarViewport.create(tileBtn, starCfg, 44, {
					z = 9,
					anchor = Vector2.new(0, 0.5),
					position = UDim2.new(0, 4, 0.5, 0),
					mutationId = entry.MutationId,
					showHalo = false,
					showSparkle = false,
				})
				miniVp.AnchorPoint = Vector2.new(0, 0.5)
				miniVp.Position = UDim2.new(0, 4, 0.5, 0)
			end

			create("TextLabel", {
				Name = "StarName",
				BackgroundTransparency = 1,
				Position = UDim2.fromOffset(50, 7),
				Size = UDim2.new(1, -66, 0, 18),
				FontFace = DSF.BodyBold,
				Text = if starCfg then starCfg.DisplayName else tostring(entry.StarId),
				TextColor3 = if rarityCfg then rarityCfg.Color else D.Title,
				TextSize = 11,
				TextTruncate = Enum.TextTruncate.AtEnd,
				TextXAlignment = Enum.TextXAlignment.Left,
				ZIndex = 9,
				Parent = tileBtn,
			})

			local subText = if mutCfg
				then string.format("%s • %s", mutCfg.DisplayName, UIUtil.formatCompact(entry.StardustValue))
				else UIUtil.formatCompact(entry.StardustValue) .. " SD"
			create("TextLabel", {
				Name = "Sub",
				BackgroundTransparency = 1,
				Position = UDim2.fromOffset(50, 28),
				Size = UDim2.new(1, -56, 0, 18),
				FontFace = DSF.Body,
				Text = subText,
				TextColor3 = if mutCfg then mutCfg.Color else D.Secondary,
				TextSize = 10,
				TextTruncate = Enum.TextTruncate.AtEnd,
				TextXAlignment = Enum.TextXAlignment.Left,
				ZIndex = 9,
				Parent = tileBtn,
			})

			if highlighted then
				create("Frame", {
					Name = "PickedDot",
					BackgroundColor3 = if isAutoPicked then AURORA_TEAL else D.GoldBright,
					AnchorPoint = Vector2.new(1, 0),
					Position = UDim2.new(1, -6, 0, 6),
					Size = UDim2.fromOffset(10, 10),
					ZIndex = 10,
					Parent = tileBtn,
				}, { create("UICorner", { CornerRadius = UDim.new(1, 0) }) })
			end

			tileBtn.Activated:Connect(function()
				Audio.PlayUI("Click")
				if autoSelectMode then
					-- Switch seamlessly into manual selection starting with this clicked star
					autoSelectMode = false
					table.clear(manualSelectedIds)
					manualSelectedIds[entry.EntryId] = true
				else
					if manualSelectedIds[entry.EntryId] then
						manualSelectedIds[entry.EntryId] = nil
					else
						if countManualSelected(eligible) >= reqCount then
							Toast.show(string.format("Tu as déjà sélectionné %d étoiles.", reqCount), "Warning", 2.2)
							return
						end
						manualSelectedIds[entry.EntryId] = true
					end
				end
				renderDetailAndSelector()
			end)
		end
	end

	-- Ready check & footer status
	local starsReady = reqCount <= 0
		or (autoSelectMode and #eligible >= reqCount)
		or ((not autoSelectMode) and manualCount == reqCount)
	local canSubmit = (not isCrafting) and hasDust and starsReady

	if isCrafting then
		actionStatusLabel.Text = "La Forge Stellaire canalise ton offrande..."
		actionStatusLabel.TextColor3 = D.GoldBright
		forgeButton.Text = "FORGE..."
	elseif not hasDust then
		actionStatusLabel.Text = string.format(
			"Il manque %s Stardust pour cette recette.",
			UIUtil.formatNumber(recipe.StardustCost - stardust)
		)
		actionStatusLabel.TextColor3 = D.Danger
		forgeButton.Text = "FORGER"
	elseif not hasEnoughStars then
		actionStatusLabel.Text = string.format(
			"Il manque %d étoile(s) déverrouillée(s) de la rareté requise.",
			reqCount - #eligible
		)
		actionStatusLabel.TextColor3 = D.Danger
		forgeButton.Text = "FORGER"
	elseif not starsReady then
		actionStatusLabel.Text = string.format(
			"Sélectionne encore %d étoile(s) ou active Auto-sélection.",
			reqCount - manualCount
		)
		actionStatusLabel.TextColor3 = D.Secondary
		forgeButton.Text = "FORGER"
	else
		actionStatusLabel.Text = if recipe.Category == "Ascension"
			then "Prêt ! Les étoiles sélectionnées fusionneront en une étoile supérieure."
			else "Prêt ! L'élixir sera activé immédiatement dans tes boosts."
		actionStatusLabel.TextColor3 = D.Claimed
		forgeButton.Text = "FORGER"
	end

	forgeButton.BackgroundTransparency = if canSubmit then 0 else 0.35
	if forgeButtonFill then
		forgeButtonFill.Color = if canSubmit
			then ColorSequence.new(D.ButtonTop, D.ButtonBottom)
			else ColorSequence.new(Color3.fromRGB(110, 118, 142), Color3.fromRGB(74, 82, 104))
	end
	forgeButton.TextColor3 = if canSubmit then D.ButtonText else D.Secondary
end

renderAll = function()
	local profile = ClientState.GetProfile()
	if profile then
		stardustValueLabel.Text = UIUtil.formatNumber(profile.Stardust) .. " Stardust"
		if profile.Stats and type(profile.Stats.TotalForges) == "number" and profile.Stats.TotalForges > totalForges then
			totalForges = profile.Stats.TotalForges
		end
	end
	forgesCountLabel.Text = "Forges : " .. UIUtil.formatNumber(totalForges)
	updateTabsVisual()
	renderRecipeList()
	renderDetailAndSelector()
end

-- ============================================================================
-- Effects
-- ============================================================================

local function playForgeFlash()
	local reduced = Settings.reducedMotion()
	flashLayer.BackgroundTransparency = if reduced then 0.72 else 0.32
	UIUtil.tween(flashLayer, TweenInfo.new(if reduced then 0.45 else 0.85, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
		BackgroundTransparency = 1,
	})

	if reduced then
		return
	end

	for i = 1, 14 do
		local tint = if i % 2 == 0 then D.GoldBright else AURORA_TEAL
		local s = Ornate.star(modal, math.random(12, 22), tint, math.random(0, 45), 32)
		s.Position = UDim2.fromScale(0.68, 0.5)
		local angle = (i / 14) * math.pi * 2 + math.random() * 0.25
		local dist = math.random(70, 170)
		UIUtil.tween(s, TweenInfo.new(0.75, Enum.EasingStyle.Quint, Enum.EasingDirection.Out), {
			Position = UDim2.new(0.68, math.cos(angle) * dist, 0.5, math.sin(angle) * dist),
			Size = UDim2.fromOffset(3, 3),
			Rotation = math.random(-120, 120),
		})
		task.delay(0.78, function()
			if s.Parent then
				s:Destroy()
			end
		end)
	end
end

-- ============================================================================
-- Networking
-- ============================================================================

local function fetchForgeCatalog(force: boolean?)
	if isFetchingCatalog then
		return
	end
	local nowClock = os.clock()
	if not force and (nowClock - lastCatalogFetchAt) < 1.2 then
		return
	end
	isFetchingCatalog = true
	lastCatalogFetchAt = nowClock

	task.spawn(function()
		local okCall, rawResult = pcall(function()
			return GetForgeCatalogRemote:InvokeServer()
		end)
		isFetchingCatalog = false

		if okCall and type(rawResult) == "table" then
			local response = rawResult :: Types.ApiResponse<Types.ForgeCatalogData>
			if response.ok and response.data then
				local data = response.data
				if type(data.Recipes) == "table" and #data.Recipes > 0 then
					catalogRecipes = data.Recipes
				end
				if type(data.TotalForges) == "number" then
					totalForges = data.TotalForges
				end
				if type(data.PityThreshold) == "number" and data.PityThreshold > 0 then
					pityThreshold = data.PityThreshold
				end
				if type(data.ForgesUntilGuaranteedMutation) == "number" then
					forgesUntilGuaranteedMutation = data.ForgesUntilGuaranteedMutation
				end
				if isOpen then
					renderAll()
				end
			end
		end
	end)
end

local function submitForgeCraft()
	if isCrafting then
		return
	end
	local recipe = getRecipeById(selectedRecipeId)
	if not recipe then
		return
	end

	local profile = ClientState.GetProfile()
	local stardust = if profile then profile.Stardust else 0
	if stardust < recipe.StardustCost then
		UIBus.StardustDenied:Fire()
		Toast.show("Pas assez de Stardust pour cette recette.", "Warning")
		return
	end

	local eligible = getEligibleStars(recipe.RequiredRarity)
	local reqCount = recipe.RequiredStarCount
	if reqCount > 0 and #eligible < reqCount then
		Audio.PlayUI("Denied")
		Toast.show(string.format("Il te faut %d étoiles déverrouillées de cette rareté.", reqCount), "Warning")
		return
	end

	local payload: Types.ForgeCraftPayload
	if reqCount <= 0 then
		payload = {
			recipeId = recipe.Id,
			autoSelect = false,
		}
	elseif autoSelectMode then
		payload = {
			recipeId = recipe.Id,
			autoSelect = true,
		}
	else
		local picked = getManualSelectedArray(eligible)
		if #picked ~= reqCount then
			Audio.PlayUI("Denied")
			Toast.show(string.format("Sélectionne exactement %d étoiles ou active Auto-sélection.", reqCount), "Warning")
			return
		end
		payload = {
			recipeId = recipe.Id,
			sacrificedEntryIds = picked,
			autoSelect = false,
		}
	end

	isCrafting = true
	renderDetailAndSelector()

	task.spawn(function()
		local okCall, rawResult = pcall(function()
			return RequestForgeCraftRemote:InvokeServer(payload)
		end)
		isCrafting = false

		if not okCall or type(rawResult) ~= "table" then
			Audio.PlayUI("Denied")
			Toast.show("La Forge Stellaire ne répond pas. Réessaie dans un instant.", "Error")
			if isOpen then
				renderAll()
			end
			return
		end

		local response = rawResult :: Types.ApiResponse<Types.ForgeCraftResultData>
		if not response.ok or not response.data then
			Audio.PlayUI("Denied")
			Toast.fromError({
				ok = false,
				errorCode = response.errorCode,
				message = response.message,
			})
			if isOpen then
				renderAll()
			end
			return
		end

		local data = response.data
		totalForges = data.totalForges
		forgesUntilGuaranteedMutation = pityThreshold - (totalForges % math.max(1, pityThreshold))
		table.clear(manualSelectedIds)

		-- Refresh catalog softly after 1.1s to sync server mutation pity counters cleanly
		task.delay(1.1, function()
			if isOpen then
				fetchForgeCatalog(true)
			end
		end)

		if isOpen then
			renderAll()
		end
	end)
end

-- ============================================================================
-- Open / Close
-- ============================================================================

local function close(instant: boolean?)
	if not isOpen then
		if instant and screenGui.Enabled then
			screenGui.Enabled = false
			setBlur(false)
		end
		return
	end
	isOpen = false
	lastForgedEntry = nil
	lastForgedRecipeId = nil
	currentPreviewKey = nil
	clearDynamicChildren(previewFrame)
	if instant then
		setBlur(false)
		backdrop.BackgroundTransparency = 1
		screenGui.Enabled = false
	else
		Audio.PlayUI("Close")
		setBlur(false)
		UIUtil.tween(backdrop, Theme.Motion.Normal, { BackgroundTransparency = 1 })
		UIUtil.tween(modalScale, Theme.Motion.Normal, { Scale = 0.92 })
		task.delay(0.22, function()
			if not isOpen then
				screenGui.Enabled = false
			end
		end)
	end
	UIBus.PanelStateChanged:Fire(PANEL_NAME, false)
end

local function open()
	if isOpen or UIBus.IsFocused() then
		return
	end
	UIBus.CloseAllPanels:Fire()
	isOpen = true
	UIBus.PanelStateChanged:Fire(PANEL_NAME, true)
	screenGui.Enabled = true
	Audio.PlayUI("Open")
	setBlur(true)
	renderAll()
	fetchForgeCatalog(false)

	backdrop.BackgroundTransparency = 1
	UIUtil.tween(backdrop, Theme.Motion.Normal, { BackgroundTransparency = 0.42 })
	if Settings.reducedMotion() then
		modalScale.Scale = 1
	else
		modalScale.Scale = 0.92
		UIUtil.tween(modalScale, Theme.Motion.Pop, { Scale = 1 })
	end
end

-- ============================================================================
-- Wiring
-- ============================================================================

UIUtil.bindButton(closeButton, function()
	close(false)
end)
backdrop.Activated:Connect(function()
	close(false)
end)

for _, entry in ipairs(tabEntries) do
	entry.button.Activated:Connect(function()
		if activeCategory ~= entry.category then
			Audio.PlayUI("Click")
			activeCategory = entry.category
			lastForgedEntry = nil
			lastForgedRecipeId = nil
			table.clear(manualSelectedIds)
			renderAll()
		end
	end)
end

autoSelectButton.Activated:Connect(function()
	Audio.PlayUI("Click")
	autoSelectMode = not autoSelectMode
	if autoSelectMode then
		table.clear(manualSelectedIds)
	end
	renderDetailAndSelector()
end)

UIUtil.bindButton(forgeButton, submitForgeCraft)

UIBus.OpenPanel:Connect(function(name: UIBus.PanelName)
	if name == PANEL_NAME then
		open()
	end
end)

UIBus.TogglePanel:Connect(function(name: UIBus.PanelName)
	if name == PANEL_NAME then
		if isOpen then
			close(false)
		else
			open()
		end
	elseif isOpen and not UIBus.IsFocused() then
		close(true)
	end
end)

UIBus.PanelStateChanged:Connect(function(name: UIBus.PanelName, panelOpen: boolean)
	if panelOpen and name ~= PANEL_NAME and isOpen then
		close(true)
	end
end)

UIBus.CloseAllPanels:Connect(function()
	close(true)
end)

UserInputService.InputBegan:Connect(function(input: InputObject, gameProcessed: boolean)
	if gameProcessed or not isOpen then
		return
	end
	if input.KeyCode == Enum.KeyCode.Escape or input.KeyCode == Enum.KeyCode.ButtonB then
		close(false)
	end
end)

ClientState.ProfileChanged:Connect(function()
	if isOpen then
		renderAll()
	end
end)

ClientState.BoostsChanged:Connect(function()
	if isOpen and activeCategory == "Elixir" then
		renderDetailAndSelector()
	end
end)

ForgeCompletedEvent.OnClientEvent:Connect(function(payload: Types.ForgeCompletedPayload)
	if type(payload) ~= "table" then
		return
	end

	if type(payload.totalForges) == "number" then
		totalForges = payload.totalForges
		forgesUntilGuaranteedMutation = pityThreshold - (totalForges % math.max(1, pityThreshold))
	end

	if isOpen then
		playForgeFlash()
		if not Settings.reducedMotion() then
			forgeButtonScale.Scale = 1.14
			UIUtil.tween(forgeButtonScale, Theme.Motion.Pop, { Scale = 1 })
		end
	end

	if payload.category == "Ascension" and payload.forgedEntry then
		local entry = payload.forgedEntry
		lastForgedEntry = entry
		lastForgedRecipeId = payload.recipeId or selectedRecipeId
		currentPreviewKey = nil
		local starCfg = Config.StarsById[entry.StarId]
		local rarityCfg = if starCfg then Config.RaritiesById[starCfg.Rarity] else nil
		local mutCfg = if entry.MutationId then Config.MutationsById[entry.MutationId] else nil

		local starColor = if starCfg
			then starCfg.AuraColor
			elseif rarityCfg then rarityCfg.Color
			else D.GoldBright
		local screenCenter: Vector2
		if isOpen and modal.AbsoluteSize.X > 0 and modal.AbsoluteSize.Y > 0 then
			screenCenter = modal.AbsolutePosition + modal.AbsoluteSize / 2
		else
			local camera = Workspace.CurrentCamera
			screenCenter = if camera then camera.ViewportSize / 2 else Vector2.new(640, 360)
		end
		UIBus.FlyToHud:Fire("Index", screenCenter, starColor)

		local starName = if starCfg then starCfg.DisplayName else tostring(entry.StarId)
		local rarityName = if rarityCfg then rarityCfg.DisplayName else ""
		local mutSuffix = if mutCfg then (" " .. mutCfg.DisplayName) else ""

		local tags: { string } = {}
		if payload.isNewDiscovery then
			table.insert(tags, "Nouvelle découverte")
		end
		if payload.triggeredMutationPity == true then
			table.insert(tags, "Pity Mutation !")
		end
		local tagStr = if #tags > 0 then (" • " .. table.concat(tags, " • ")) else ""

		local isHigh = rarityCfg ~= nil and rarityCfg.Order >= 4
		Audio.PlayUI("GachaReveal", if isHigh then 1.2 else 1.05)
		Toast.show(
			string.format("Forgé : %s%s (%s)%s", starName, mutSuffix, rarityName, tagStr),
			"Success",
			4.6
		)
	elseif payload.category == "Elixir" and payload.grantedBoost then
		local boost = payload.grantedBoost
		Audio.PlayUI("Gain", 1.15)
		Toast.show(
			string.format("Élixir distillé : %s activé !", boost.Label),
			"Success",
			4.2
		)
	else
		Audio.PlayUI("Gain", 1.1)
		Toast.show(string.format("Forge réussie : %s !", tostring(payload.displayName or "")), "Success", 3.6)
	end

	if isOpen then
		renderAll()
	end
end)

-- Live 1-second refresh while Elixir tab is open so active elixir remaining timers tick cleanly
-- without recreating the 3D StarViewport tiles every second.
task.spawn(function()
	while screenGui.Parent do
		task.wait(1)
		if isOpen and activeCategory == "Elixir" then
			local recipe = getRecipeById(selectedRecipeId)
			if recipe and recipe.Category == "Elixir" then
				updateElixirMeta(recipe)
			end
		end
	end
end)
