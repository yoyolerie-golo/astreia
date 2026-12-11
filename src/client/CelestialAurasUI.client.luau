--!strict
--[[
	ASTREIA - Garde-robe "Auras Célestes" & Notifications AuraUnlocked (Phase 2)
	Interface complète des 7 Auras Célestes (Domaine Q) :
	  - Fenêtre modale Panel.new("Auras", 920x560) intégrée au système d'exclusivité,
	    au flou AstreiaModalBlur, au responsive PC + Mobile (< 900px) et à Escape/ButtonB.
	  - Colonne gauche (~56%) : grille 2 colonnes des 7 auras avec emblèmes célestes
	    uniques (AuraEmblems.build), raretés, progression indicative et 3 états visuels
	    (Verrouillée / Débloquée / Équipée).
	  - Colonne droite (~42%) : panneau de détail double cadre doré avec emblème animé,
	    description poétique, condition + barre de progression, bonus passif, aperçu
	    "Essayer en 3D" (barre flottante AstreiaAuraPreviewBar + Grand Moment) et
	    équipement server-authoritative anti-double-clic.
	  - File séquentielle dédiée de notifications élégantes "AuraUnlocked" (DisplayOrder 48),
	    respectueuse d'AstreiaRevealActive, du Mode Photo et de Settings.reducedMotion().
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Types = require(Shared:WaitForChild("Types"))

local Modules = script.Parent:WaitForChild("Modules")
local Theme = require(Modules:WaitForChild("Theme"))
local UIUtil = require(Modules:WaitForChild("UIUtil"))
local UIBus = require(Modules:WaitForChild("UIBus"))
local Ornate = require(Modules:WaitForChild("Ornate"))
local Panel = require(Modules:WaitForChild("Panel"))
local Widgets = require(Modules:WaitForChild("Widgets"))
local AuraEmblems = require(Modules:WaitForChild("AuraEmblems"))
local Audio = require(Modules:WaitForChild("Audio"))
local Toast = require(Modules:WaitForChild("Toast"))
local Settings = require(Modules:WaitForChild("Settings"))
local CelestialAuraClient = require(Modules:WaitForChild("CelestialAuraClient"))
local AuraReplicationController = require(Modules:WaitForChild("AuraReplicationController"))

local create = UIUtil.create
local DS = Theme.DS
local D = DS.Colors
local DSF = DS.Fonts

local NIGHT_BG = Color3.fromHex("#0D152B")
local NIGHT_MID = Color3.fromHex("#131E3A")
local NIGHT_SURFACE = Color3.fromHex("#162344")
local GOLD_BORDER = Color3.fromHex("#E6C27A")
local GOLD_LIGHT = Color3.fromHex("#F5E6C4")
local IVORY_TEXT = Color3.fromHex("#F5F0E6")
local MUTED_BG = Color3.fromHex("#1B2644")
local CELESTIAL_TEAL = Color3.fromRGB(132, 238, 196)

local REVEAL_ATTRIBUTE = "AstreiaRevealActive"
local PHOTO_MODE_ATTRIBUTE = "AstreiaPhotoMode"
local PREVIEW_ATTRIBUTE = "AstreiaAuraPreview"
local MOMENT_ATTRIBUTE = "AstreiaAuraMoment"
local AFK_ZONE_ATTRIBUTE = "AfkZoneActive"

local COMPACT_BREAKPOINT = 900
local TOUCH_LEFT_SAFE_PX = 165
local TOUCH_RIGHT_SAFE_PX = 145

local localPlayer = Players.LocalPlayer
local playerGui = localPlayer:WaitForChild("PlayerGui")
local isTouchOnly = UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled
local raritiesById = Config.RaritiesById :: { [string]: Types.RarityConfig }

-- ============================================================================
-- Safe bridge to AuraReplicationController preview helpers (parallel Phase 2)
-- ============================================================================

local auraCtrlAny: any = AuraReplicationController
local localMomentCounter = 0

local function setLocalPreview(auraId: string?)
	if type(auraCtrlAny.SetLocalPreview) == "function" then
		auraCtrlAny.SetLocalPreview(auraId)
	else
		localPlayer:SetAttribute(PREVIEW_ATTRIBUTE, auraId)
	end
end

local function getLocalPreview(): string?
	if type(auraCtrlAny.GetLocalPreview) == "function" then
		local value = auraCtrlAny.GetLocalPreview()
		return if type(value) == "string" and value ~= "" then value else nil
	end
	local attr = localPlayer:GetAttribute(PREVIEW_ATTRIBUTE)
	return if type(attr) == "string" and attr ~= "" then attr else nil
end

local function triggerLocalMoment()
	if type(auraCtrlAny.TriggerLocalMoment) == "function" then
		auraCtrlAny.TriggerLocalMoment()
	else
		localMomentCounter += 1
		localPlayer:SetAttribute(MOMENT_ATTRIBUTE, localMomentCounter)
	end
end

-- ============================================================================
-- Rarity Lookup Helper
-- ============================================================================

local function getRarityInfo(rarityId: string): (string, Color3)
	local cfg = raritiesById[rarityId]
	if cfg then
		return cfg.DisplayName, cfg.Color
	end
	return rarityId, GOLD_BORDER
end

-- ============================================================================
-- Main Wardrobe Panel (Panel.new("Auras", 920x560))
-- ============================================================================

CelestialAuraClient.Start()

local panel = Panel.new({
	name = "Auras",
	title = "Auras Célestes",
	subtitle = "0 / 7 auras célestes débloquées",
	size = Vector2.new(920, 560),
})
local body = panel.body

-- Layout constants (Panel body usable = 888 x 468)
local LEFT_COL_W = 496
local RIGHT_COL_W = 376
local CARD_W = 234
local CARD_H = 134

-- ============================================================================
-- Left Column: 2-column Celestial Aura Grid
-- ============================================================================

local gridScroll: ScrollingFrame = create("ScrollingFrame", {
	Name = "AuraGridScroll",
	BackgroundTransparency = 1,
	BorderSizePixel = 0,
	Position = UDim2.fromOffset(0, 0),
	Size = UDim2.new(0, LEFT_COL_W, 1, 0),
	CanvasSize = UDim2.fromOffset(0, 0),
	AutomaticCanvasSize = Enum.AutomaticSize.Y,
	ScrollBarThickness = 4,
	ScrollBarImageColor3 = GOLD_BORDER,
	ScrollBarImageTransparency = 0.42,
	ScrollingDirection = Enum.ScrollingDirection.Y,
	ZIndex = 4,
	Parent = body,
}, {
	create("UIPadding", {
		PaddingTop = UDim.new(0, 4),
		PaddingBottom = UDim.new(0, 6),
		PaddingLeft = UDim.new(0, 4),
		PaddingRight = UDim.new(0, 8),
	}),
	create("UIGridLayout", {
		CellSize = UDim2.fromOffset(CARD_W, CARD_H),
		CellPadding = UDim2.fromOffset(10, 10),
		FillDirection = Enum.FillDirection.Horizontal,
		SortOrder = Enum.SortOrder.LayoutOrder,
	}),
})

-- ============================================================================
-- Right Column: Double-Gold-Framed Detail Chamber
-- ============================================================================

local detailChamber: Frame = create("Frame", {
	Name = "DetailChamber",
	BackgroundColor3 = Color3.new(1, 1, 1),
	BackgroundTransparency = 0.08,
	AnchorPoint = Vector2.new(1, 0),
	Position = UDim2.fromScale(1, 0),
	Size = UDim2.new(0, RIGHT_COL_W, 1, 0),
	ZIndex = 4,
	Parent = body,
}, {
	create("UICorner", { CornerRadius = UDim.new(0, 10) }),
	create("UIGradient", {
		Color = ColorSequence.new(NIGHT_BG, NIGHT_MID),
		Rotation = 90,
	}),
	create("UIStroke", {
		Name = "OuterStroke",
		Color = GOLD_BORDER,
		Thickness = 1.5,
		Transparency = 0.22,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
	}),
})

-- Inner decorative hairline border
create("Frame", {
	Name = "InnerHairline",
	BackgroundTransparency = 1,
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.fromScale(0.5, 0.5),
	Size = UDim2.new(1, -8, 1, -8),
	ZIndex = 5,
	Parent = detailChamber,
}, {
	create("UICorner", { CornerRadius = UDim.new(0, 6) }),
	create("UIStroke", {
		Color = GOLD_BORDER,
		Thickness = 1,
		Transparency = 0.62,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
	}),
})

local detailContent: Frame = create("Frame", {
	Name = "Content",
	BackgroundTransparency = 1,
	Position = UDim2.fromOffset(16, 14),
	Size = UDim2.new(1, -32, 1, -28),
	ZIndex = 6,
	Parent = detailChamber,
})

-- Top emblem stage
local emblemStage: Frame = create("Frame", {
	Name = "EmblemStage",
	BackgroundColor3 = Color3.fromHex("#0A1124"),
	BackgroundTransparency = 0.22,
	Position = UDim2.fromOffset(0, 0),
	Size = UDim2.new(1, 0, 0, 118),
	ClipsDescendants = true,
	ZIndex = 6,
	Parent = detailContent,
}, {
	create("UICorner", { CornerRadius = UDim.new(0, 8) }),
	create("UIStroke", {
		Name = "StageStroke",
		Color = GOLD_BORDER,
		Thickness = 1,
		Transparency = 0.6,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
	}),
})

local stageTint: Frame = create("Frame", {
	Name = "StageTint",
	BackgroundColor3 = GOLD_BORDER,
	BackgroundTransparency = 0.88,
	Size = UDim2.fromScale(1, 1),
	ZIndex = 6,
	Parent = emblemStage,
}, {
	create("UIGradient", {
		Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0.25),
			NumberSequenceKeypoint.new(0.5, 0.72),
			NumberSequenceKeypoint.new(1, 0.25),
		}),
		Rotation = 90,
	}),
})

-- Decorative gold framing lines inside the stage
Ornate.line(emblemStage, {
	AnchorPoint = Vector2.new(0, 0.5),
	Position = UDim2.new(0, 14, 0.5, 0),
	Size = UDim2.fromOffset(66, 1),
	ZIndex = 7,
}, true, false)
Ornate.line(emblemStage, {
	AnchorPoint = Vector2.new(1, 0.5),
	Position = UDim2.new(1, -14, 0.5, 0),
	Size = UDim2.fromOffset(66, 1),
	ZIndex = 7,
}, false, true)

local emblemAnchor: Frame = create("Frame", {
	Name = "EmblemAnchor",
	BackgroundTransparency = 1,
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.fromScale(0.5, 0.5),
	Size = UDim2.fromOffset(92, 92),
	ZIndex = 8,
	Parent = emblemStage,
})

-- Title
local detailTitle: TextLabel = UIUtil.label({
	Name = "DetailTitle",
	Text = "",
	FontFace = DSF.TitleBold,
	TextSize = 19,
	TextColor3 = IVORY_TEXT,
	TextXAlignment = Enum.TextXAlignment.Center,
	TextTruncate = Enum.TextTruncate.AtEnd,
	Position = UDim2.fromOffset(0, 124),
	Size = UDim2.new(1, 0, 0, 26),
	ZIndex = 7,
	Parent = detailContent,
})

-- Chips row (Rarity + State)
local detailChipsRow: Frame = create("Frame", {
	Name = "ChipsRow",
	BackgroundTransparency = 1,
	Position = UDim2.fromOffset(0, 154),
	Size = UDim2.new(1, 0, 0, 24),
	ZIndex = 7,
	Parent = detailContent,
}, {
	create("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal,
		HorizontalAlignment = Enum.HorizontalAlignment.Center,
		VerticalAlignment = Enum.VerticalAlignment.Center,
		Padding = UDim.new(0, 8),
		SortOrder = Enum.SortOrder.LayoutOrder,
	}),
})

-- Subtle gold rule below chips
Ornate.line(detailContent, {
	Name = "DetailRule",
	AnchorPoint = Vector2.new(0.5, 0),
	Position = UDim2.new(0.5, 0, 0, 184),
	Size = UDim2.new(0.86, 0, 0, 1),
	ZIndex = 7,
}, true, true)

-- Poetic description
local detailDesc: TextLabel = UIUtil.label({
	Name = "DetailDescription",
	Text = "",
	FontFace = DSF.Body,
	TextSize = 12,
	TextColor3 = D.Secondary,
	TextWrapped = true,
	TextXAlignment = Enum.TextXAlignment.Center,
	TextYAlignment = Enum.TextYAlignment.Top,
	Position = UDim2.fromOffset(4, 192),
	Size = UDim2.new(1, -8, 0, 52),
	ZIndex = 7,
	Parent = detailContent,
})

-- Unlock Condition & Indicative Progress Box
local conditionBox: Frame = create("Frame", {
	Name = "ConditionBox",
	BackgroundColor3 = NIGHT_BG,
	BackgroundTransparency = 0.24,
	Position = UDim2.fromOffset(0, 249),
	Size = UDim2.new(1, 0, 0, 96),
	ZIndex = 7,
	Parent = detailContent,
}, {
	create("UICorner", { CornerRadius = UDim.new(0, 8) }),
	create("UIStroke", {
		Name = "BoxStroke",
		Color = D.CardStroke,
		Thickness = 1,
		Transparency = 0.4,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
	}),
})

local conditionCaption: TextLabel = UIUtil.label({
	Name = "Caption",
	Text = "CONDITION DE DÉBLOCAGE",
	FontFace = DSF.BodyBold,
	TextSize = 10,
	TextColor3 = GOLD_BORDER,
	Position = UDim2.fromOffset(12, 8),
	Size = UDim2.new(1, -24, 0, 13),
	ZIndex = 8,
	Parent = conditionBox,
})

local conditionHint: TextLabel = UIUtil.label({
	Name = "UnlockHint",
	Text = "",
	FontFace = DSF.Body,
	TextSize = 12,
	TextColor3 = IVORY_TEXT,
	TextWrapped = true,
	TextYAlignment = Enum.TextYAlignment.Top,
	Position = UDim2.fromOffset(12, 24),
	Size = UDim2.new(1, -24, 0, 38),
	ZIndex = 8,
	Parent = conditionBox,
})

local progressHolder: Frame = create("Frame", {
	Name = "ProgressHolder",
	BackgroundTransparency = 1,
	Position = UDim2.new(0, 12, 1, -28),
	Size = UDim2.new(1, -24, 0, 22),
	Visible = false,
	ZIndex = 8,
	Parent = conditionBox,
})

local progressLabel: TextLabel = UIUtil.label({
	Name = "ProgressLabel",
	Text = "",
	FontFace = DSF.BodyBold,
	TextSize = 10,
	TextColor3 = D.Secondary,
	Position = UDim2.fromOffset(0, 0),
	Size = UDim2.new(1, 0, 0, 12),
	ZIndex = 8,
	Parent = progressHolder,
})

local progressTrack: Frame = create("Frame", {
	Name = "Track",
	BackgroundColor3 = Color3.fromHex("#1A2748"),
	BorderSizePixel = 0,
	Position = UDim2.fromOffset(0, 15),
	Size = UDim2.new(1, 0, 0, 6),
	ClipsDescendants = true,
	ZIndex = 8,
	Parent = progressHolder,
}, {
	create("UICorner", { CornerRadius = UDim.new(1, 0) }),
})

local progressFill: Frame = create("Frame", {
	Name = "Fill",
	BackgroundColor3 = GOLD_BORDER,
	BorderSizePixel = 0,
	Size = UDim2.fromScale(0, 1),
	ZIndex = 9,
	Parent = progressTrack,
}, {
	create("UICorner", { CornerRadius = UDim.new(1, 0) }),
})

-- Passive bonus / cosmetic info line
local bonusRow: Frame = create("Frame", {
	Name = "BonusRow",
	BackgroundColor3 = NIGHT_BG,
	BackgroundTransparency = 0.45,
	Position = UDim2.fromOffset(0, 353),
	Size = UDim2.new(1, 0, 0, 32),
	ZIndex = 7,
	Parent = detailContent,
}, {
	create("UICorner", { CornerRadius = UDim.new(0, 6) }),
	create("UIStroke", {
		Name = "BonusStroke",
		Color = GOLD_BORDER,
		Thickness = 1,
		Transparency = 0.72,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
	}),
})

local bonusDiamond: Frame = create("Frame", {
	Name = "Diamond",
	BackgroundColor3 = GOLD_BORDER,
	BorderSizePixel = 0,
	AnchorPoint = Vector2.new(0, 0.5),
	Position = UDim2.new(0, 10, 0.5, 0),
	Size = UDim2.fromOffset(6, 6),
	Rotation = 45,
	ZIndex = 8,
	Parent = bonusRow,
})

local bonusLabel: TextLabel = UIUtil.label({
	Name = "BonusText",
	Text = "Effet cosmétique céleste — Visible par tous les joueurs",
	FontFace = DSF.Body,
	TextSize = 11,
	TextColor3 = D.Secondary,
	TextWrapped = true,
	Position = UDim2.fromOffset(24, 2),
	Size = UDim2.new(1, -32, 1, -4),
	ZIndex = 8,
	Parent = bonusRow,
})

-- Bottom Action Buttons (Essayer en 3D + Équiper/Retirer/Verrouillée)
local actionsRow: Frame = create("Frame", {
	Name = "ActionsRow",
	BackgroundTransparency = 1,
	AnchorPoint = Vector2.new(0, 1),
	Position = UDim2.new(0, 0, 1, 0),
	Size = UDim2.new(1, 0, 0, 44),
	ZIndex = 8,
	Parent = detailContent,
})

local preview3DButton: TextButton = Widgets.button({
	text = "Essayer en 3D",
	variant = "secondary",
	size = Vector2.new(146, 42),
	position = UDim2.fromOffset(0, 2),
	textSize = 14,
	z = 9,
	parent = actionsRow,
})
preview3DButton.Name = "Preview3DButton"

local equipButton: TextButton = Widgets.button({
	text = "Équiper",
	variant = "primary",
	size = Vector2.new(186, 42),
	anchor = Vector2.new(1, 0),
	position = UDim2.new(1, 0, 0, 2),
	textSize = 15,
	z = 9,
	parent = actionsRow,
})
equipButton.Name = "EquipButton"

local unequipButton: TextButton = Widgets.button({
	text = "Retirer",
	variant = "secondary",
	size = Vector2.new(186, 42),
	anchor = Vector2.new(1, 0),
	position = UDim2.new(1, 0, 0, 2),
	textSize = 15,
	z = 9,
	parent = actionsRow,
})
unequipButton.Name = "UnequipButton"
unequipButton.Visible = false

-- ============================================================================
-- Floating 3D Preview Bar (DisplayOrder = 38, bottom-center, non-blocking)
-- ============================================================================

local previewGui: ScreenGui = create("ScreenGui", {
	Name = "AstreiaAuraPreviewBar",
	ResetOnSpawn = false,
	IgnoreGuiInset = false,
	DisplayOrder = 38,
	ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
	Enabled = false,
	Parent = playerGui,
})

local previewCanvas: Frame = create("Frame", {
	Name = "Canvas",
	BackgroundTransparency = 1,
	Parent = previewGui,
})
local previewScale = UIUtil.attachAutoScale(previewCanvas)

local PREVIEW_BAR_W = 474
local PREVIEW_BAR_H = 56
local PREVIEW_BAR_H_COMPACT = 62
local currentPreviewBarH = PREVIEW_BAR_H
local previewBottomOffset = -18
local previewCenterOffsetX = 0

local previewHolder: CanvasGroup = create("CanvasGroup", {
	Name = "BarHolder",
	BackgroundTransparency = 1,
	AnchorPoint = Vector2.new(0.5, 1),
	Position = UDim2.new(0.5, 0, 1, -18),
	Size = UDim2.fromOffset(PREVIEW_BAR_W, PREVIEW_BAR_H),
	GroupTransparency = 1,
	ZIndex = 5,
	Parent = previewCanvas,
})

local previewBar: Frame = Ornate.frame({
	Name = "PreviewBar",
	BackgroundTransparency = 0.08,
	Size = UDim2.fromScale(1, 1),
	ZIndex = 5,
	Parent = previewHolder,
}, { corners = false })

local previewStar = Ornate.star(previewBar, 18, GOLD_BORDER, 0, 8)
previewStar.Position = UDim2.new(0, 20, 0.5, 0)

local previewOverLabel: TextLabel = UIUtil.label({
	Name = "PreviewOver",
	Text = "APERÇU 3D",
	FontFace = DSF.BodyBold,
	TextSize = 9,
	TextColor3 = GOLD_BORDER,
	TextTruncate = Enum.TextTruncate.AtEnd,
	Position = UDim2.fromOffset(36, 10),
	Size = UDim2.fromOffset(164, 12),
	ZIndex = 8,
	Parent = previewBar,
})

local previewAuraNameLabel: TextLabel = UIUtil.label({
	Name = "PreviewAuraName",
	Text = "",
	FontFace = DSF.TitleBold,
	TextSize = 14,
	TextColor3 = IVORY_TEXT,
	TextTruncate = Enum.TextTruncate.AtEnd,
	Position = UDim2.fromOffset(36, 23),
	Size = UDim2.fromOffset(164, 22),
	ZIndex = 8,
	Parent = previewBar,
})

local grandMomentButton: TextButton = Widgets.button({
	text = "Grand Moment",
	variant = "secondary",
	size = Vector2.new(118, 34),
	anchor = Vector2.new(1, 0.5),
	position = UDim2.new(1, -152, 0.5, 0),
	textSize = 12,
	z = 9,
	parent = previewBar,
})
grandMomentButton.Name = "GrandMomentButton"

local returnToAurasButton: TextButton = Widgets.button({
	text = "Retour aux Auras",
	variant = "primary",
	size = Vector2.new(132, 34),
	anchor = Vector2.new(1, 0.5),
	position = UDim2.new(1, -12, 0.5, 0),
	textSize = 12,
	z = 9,
	parent = previewBar,
})
returnToAurasButton.Name = "ReturnToAurasButton"

-- ============================================================================
-- State & Card Management
-- ============================================================================

type CardRecord = {
	auraId: string,
	button: TextButton,
	outerStroke: UIStroke,
	innerHairline: Frame,
	innerStroke: UIStroke,
	topAccent: Frame,
	crestHolder: Frame,
	nameLabel: TextLabel,
	statusPill: TextLabel,
	statusStroke: UIStroke,
	bottomTrack: Frame,
	bottomFill: Frame,
	bottomText: TextLabel,
	crestLocked: boolean?,
}

local catalog: { CelestialAuraClient.AuraConfigEntry } = CelestialAuraClient.GetCatalog()
local cardsById: { [string]: CardRecord } = {}
local selectedAuraId: string? = nil
local previewAuraId: string? = nil
local suppressClosePreviewReset = false
local localActionPending = false
local momentCooldownUntil = 0
local photoModeOpen = localPlayer:GetAttribute(PHOTO_MODE_ATTRIBUTE) == true

local activeDetailRing: Frame? = nil
local detailCrestKey = ""

local function pickDefaultSelection(): string?
	local equippedId = CelestialAuraClient.GetEquippedId()
	if equippedId ~= "" and CelestialAuraClient.GetById(equippedId) ~= nil then
		return equippedId
	end
	for _, entry in ipairs(catalog) do
		if CelestialAuraClient.IsUnlocked(entry.Id) then
			return entry.Id
		end
	end
	if catalog[1] ~= nil then
		return catalog[1].Id
	end
	return nil
end

local function updateSubtitle()
	local unlocked, total = CelestialAuraClient.GetUnlockedCount()
	panel:SetSubtitle(string.format("%d / %d auras célestes débloquées", unlocked, total))
end

local function styleActionButtons(entry: CelestialAuraClient.AuraConfigEntry)
	local unlocked = CelestialAuraClient.IsUnlocked(entry.Id)
	local equipped = CelestialAuraClient.GetEquippedId() == entry.Id
	local isBusy = CelestialAuraClient.IsBusy() or localActionPending

	if isBusy then
		if equipped then
			equipButton.Visible = false
			unequipButton.Visible = true
			unequipButton.Text = "Chargement..."
			Widgets.setEnabled(unequipButton, false)
		else
			unequipButton.Visible = false
			equipButton.Visible = true
			equipButton.Text = "Chargement..."
			Widgets.setEnabled(equipButton, false)
		end
		return
	end

	if not unlocked then
		equipButton.Visible = false
		unequipButton.Visible = true
		unequipButton.Text = "Verrouillée"
		unequipButton.FontFace = DSF.Body
		unequipButton.TextColor3 = D.Muted
		local stroke = unequipButton:FindFirstChildOfClass("UIStroke")
		if stroke then
			stroke.Color = D.CardStroke
			stroke.Thickness = 1
			stroke.Transparency = 0.55
		end
		Widgets.setEnabled(unequipButton, false)
	elseif equipped then
		equipButton.Visible = false
		unequipButton.Visible = true
		unequipButton.Text = "Retirer"
		unequipButton.FontFace = DSF.BodyBold
		unequipButton.TextColor3 = GOLD_LIGHT
		local stroke = unequipButton:FindFirstChildOfClass("UIStroke")
		if stroke then
			stroke.Color = GOLD_BORDER
			stroke.Thickness = 1.5
			stroke.Transparency = 0.14
		end
		Widgets.setEnabled(unequipButton, true)
	else
		unequipButton.Visible = false
		equipButton.Visible = true
		equipButton.Text = "Équiper"
		Widgets.setEnabled(equipButton, true)
	end
end

local function refreshDetailPane()
	if selectedAuraId == nil or CelestialAuraClient.GetById(selectedAuraId) == nil then
		selectedAuraId = pickDefaultSelection()
	end
	local auraId = selectedAuraId
	if not auraId then
		return
	end
	local entry = CelestialAuraClient.GetById(auraId)
	if not entry then
		return
	end

	local unlocked = CelestialAuraClient.IsUnlocked(entry.Id)
	local equipped = CelestialAuraClient.GetEquippedId() == entry.Id
	local locked = not unlocked
	local palette = AuraEmblems.getPalette(entry.Id)
	local rarityName, rarityColor = getRarityInfo(entry.Rarity)

	-- Update emblem showcase (rebuild only if aura or lock state changed)
	local crestKey = entry.Id .. ":" .. (if locked then "L" else "U")
	if detailCrestKey ~= crestKey then
		detailCrestKey = crestKey
		activeDetailRing = nil
		for _, child in ipairs(emblemAnchor:GetChildren()) do
			child:Destroy()
		end
		local _, ring = AuraEmblems.build(emblemAnchor, entry.Id, 92, locked, 8)
		activeDetailRing = ring
	end

	stageTint.BackgroundColor3 = if locked then MUTED_BG else palette.primary
	local stageStroke = emblemStage:FindFirstChild("StageStroke")
	if stageStroke and stageStroke:IsA("UIStroke") then
		stageStroke.Color = if equipped then GOLD_BORDER elseif locked then D.CardStroke else palette.primary
		stageStroke.Transparency = if equipped then 0.22 elseif locked then 0.65 else 0.45
	end

	detailTitle.Text = entry.DisplayName
	detailTitle.TextColor3 = if equipped then GOLD_LIGHT elseif locked then D.Secondary else IVORY_TEXT

	-- Rebuild rarity & state chips cleanly
	for _, child in ipairs(detailChipsRow:GetChildren()) do
		if not child:IsA("UIListLayout") then
			child:Destroy()
		end
	end
	Widgets.chip(detailChipsRow, rarityName, rarityColor, 1, 8)
	if equipped then
		Widgets.chip(detailChipsRow, "Équipée", GOLD_BORDER, 2, 8)
	elseif unlocked then
		Widgets.chip(detailChipsRow, "Débloquée", CELESTIAL_TEAL, 2, 8)
	else
		Widgets.chip(detailChipsRow, "Verrouillée", D.Muted, 2, 8)
	end

	detailDesc.Text = entry.Description

	-- Condition & indicative progress
	local boxStroke = conditionBox:FindFirstChild("BoxStroke")
	if unlocked then
		conditionCaption.Text = "AURA DÉBLOQUÉE"
		conditionCaption.TextColor3 = if equipped then GOLD_BORDER else CELESTIAL_TEAL
		if boxStroke and boxStroke:IsA("UIStroke") then
			boxStroke.Color = if equipped then GOLD_BORDER else CELESTIAL_TEAL
			boxStroke.Transparency = 0.55
		end
	else
		conditionCaption.Text = "CONDITION DE DÉBLOCAGE"
		conditionCaption.TextColor3 = GOLD_BORDER
		if boxStroke and boxStroke:IsA("UIStroke") then
			boxStroke.Color = D.CardStroke
			boxStroke.Transparency = 0.4
		end
	end
	conditionHint.Text = entry.UnlockHint

	local progress = CelestialAuraClient.GetProgress(entry.Id)
	if progress and progress.target > 0 then
		progressHolder.Visible = true
		local ratio = math.clamp(progress.current / progress.target, 0, 1)
		if unlocked then
			ratio = 1
		end
		progressLabel.Text = progress.label
		progressLabel.TextColor3 = if unlocked then CELESTIAL_TEAL else D.Secondary
		progressFill.Size = UDim2.fromScale(ratio, 1)
		progressFill.BackgroundColor3 = if unlocked then CELESTIAL_TEAL else GOLD_BORDER
	else
		progressHolder.Visible = false
	end

	-- Passive bonus or cosmetic notice
	local bonusStroke = bonusRow:FindFirstChild("BonusStroke")
	if entry.PassiveBonus and entry.PassiveBonus.CatchStardustMultiplier > 1 then
		local pct = math.round((entry.PassiveBonus.CatchStardustMultiplier - 1) * 100)
		bonusLabel.Text = string.format("Bonus passif : +%d %% Stardust à la capture", pct)
		bonusLabel.TextColor3 = GOLD_LIGHT
		bonusLabel.FontFace = DSF.BodyBold
		bonusDiamond.BackgroundColor3 = GOLD_BORDER
		if bonusStroke and bonusStroke:IsA("UIStroke") then
			bonusStroke.Color = GOLD_BORDER
			bonusStroke.Transparency = 0.35
		end
	else
		bonusLabel.Text = "Effet cosmétique céleste — Visible par tous les joueurs"
		bonusLabel.TextColor3 = D.Secondary
		bonusLabel.FontFace = DSF.Body
		bonusDiamond.BackgroundColor3 = D.Muted
		if bonusStroke and bonusStroke:IsA("UIStroke") then
			bonusStroke.Color = D.CardStroke
			bonusStroke.Transparency = 0.65
		end
	end

	styleActionButtons(entry)
end

local function refreshCardVisual(record: CardRecord)
	local entry = CelestialAuraClient.GetById(record.auraId)
	if not entry then
		return
	end

	local unlocked = CelestialAuraClient.IsUnlocked(entry.Id)
	local equipped = CelestialAuraClient.GetEquippedId() == entry.Id
	local selected = selectedAuraId == entry.Id
	local locked = not unlocked

	-- Rebuild mini crest only when lock state changes
	if record.crestLocked ~= locked then
		record.crestLocked = locked
		for _, child in ipairs(record.crestHolder:GetChildren()) do
			child:Destroy()
		end
		AuraEmblems.build(record.crestHolder, entry.Id, 54, locked, 7)
	end

	-- Card surface & double contour hierarchy (Equipped > Selected > Unlocked > Locked)
	if equipped then
		record.button.BackgroundColor3 = NIGHT_SURFACE
		record.button.BackgroundTransparency = 0.08
		record.topAccent.Visible = true
	elseif unlocked then
		record.button.BackgroundColor3 = NIGHT_MID
		record.button.BackgroundTransparency = 0.12
		record.topAccent.Visible = false
	else
		record.button.BackgroundColor3 = NIGHT_BG
		record.button.BackgroundTransparency = 0.24
		record.topAccent.Visible = false
	end

	if selected then
		record.outerStroke.Color = GOLD_LIGHT
		record.outerStroke.Thickness = 2.2
		record.outerStroke.Transparency = 0.02
		record.innerHairline.Visible = true
		record.innerStroke.Color = GOLD_BORDER
		record.innerStroke.Transparency = 0.28
	elseif equipped then
		record.outerStroke.Color = GOLD_BORDER
		record.outerStroke.Thickness = 1.8
		record.outerStroke.Transparency = 0.08
		record.innerHairline.Visible = true
		record.innerStroke.Color = GOLD_BORDER
		record.innerStroke.Transparency = 0.55
	elseif unlocked then
		record.outerStroke.Color = GOLD_BORDER
		record.outerStroke.Thickness = 1.25
		record.outerStroke.Transparency = 0.54
		record.innerHairline.Visible = false
	else
		record.outerStroke.Color = D.CardStroke
		record.outerStroke.Thickness = 1.2
		record.outerStroke.Transparency = 0.48
		record.innerHairline.Visible = false
	end

	record.nameLabel.TextColor3 = if equipped then GOLD_LIGHT elseif unlocked then IVORY_TEXT else Color3.fromRGB(166, 181, 212)

	-- Status badge pill
	if equipped then
		record.statusPill.Text = "Équipée"
		record.statusPill.BackgroundColor3 = GOLD_BORDER
		record.statusPill.BackgroundTransparency = 0.78
		record.statusPill.TextColor3 = GOLD_LIGHT
		record.statusStroke.Color = GOLD_BORDER
		record.statusStroke.Transparency = 0.18
	elseif unlocked then
		record.statusPill.Text = "Débloquée"
		record.statusPill.BackgroundColor3 = CELESTIAL_TEAL
		record.statusPill.BackgroundTransparency = 0.84
		record.statusPill.TextColor3 = CELESTIAL_TEAL
		record.statusStroke.Color = CELESTIAL_TEAL
		record.statusStroke.Transparency = 0.45
	else
		record.statusPill.Text = "Verrouillée"
		record.statusPill.BackgroundColor3 = MUTED_BG
		record.statusPill.BackgroundTransparency = 0.45
		record.statusPill.TextColor3 = D.Muted
		record.statusStroke.Color = D.CardStroke
		record.statusStroke.Transparency = 0.5
	end

	-- Bottom progress / hint strip
	if locked then
		local progress = CelestialAuraClient.GetProgress(entry.Id)
		if progress and progress.target > 0 then
			record.bottomTrack.Visible = true
			record.bottomFill.Size = UDim2.fromScale(math.clamp(progress.current / progress.target, 0, 1), 1)
			record.bottomText.Position = UDim2.new(0, 12, 1, -28)
			record.bottomText.Text = progress.label
			record.bottomText.TextColor3 = D.Secondary
		else
			record.bottomTrack.Visible = false
			record.bottomText.Position = UDim2.new(0, 12, 1, -22)
			record.bottomText.Text = entry.UnlockHint
			record.bottomText.TextColor3 = D.Muted
		end
	elseif equipped then
		record.bottomTrack.Visible = false
		record.bottomText.Position = UDim2.new(0, 12, 1, -22)
		record.bottomText.Text = "Active sur ton personnage"
		record.bottomText.TextColor3 = GOLD_BORDER
	else
		record.bottomTrack.Visible = false
		record.bottomText.Position = UDim2.new(0, 12, 1, -22)
		record.bottomText.Text = "Débloquée  •  Prête à équiper"
		record.bottomText.TextColor3 = D.Muted
	end
end

local function refreshAll()
	updateSubtitle()
	if selectedAuraId == nil or CelestialAuraClient.GetById(selectedAuraId) == nil then
		selectedAuraId = pickDefaultSelection()
	end
	for _, record in pairs(cardsById) do
		refreshCardVisual(record)
	end
	refreshDetailPane()
end

-- Build the 7 aura cards once from CelestialAuraClient.GetCatalog()
local function buildCatalogCards()
	for index, entry in ipairs(catalog) do
		local rarityName, rarityColor = getRarityInfo(entry.Rarity)

		local card: TextButton = create("TextButton", {
			Name = "Card_" .. entry.Id,
			BackgroundColor3 = NIGHT_BG,
			BackgroundTransparency = 0.2,
			AutoButtonColor = false,
			Text = "",
			LayoutOrder = index,
			ZIndex = 5,
			Parent = gridScroll,
		}, {
			create("UICorner", { CornerRadius = UDim.new(0, 8) }),
		})

		local outerStroke: UIStroke = create("UIStroke", {
			Name = "OuterStroke",
			Color = D.CardStroke,
			Thickness = 1.25,
			Transparency = 0.45,
			ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
			Parent = card,
		})

		local innerHairline: Frame = create("Frame", {
			Name = "InnerHairline",
			BackgroundTransparency = 1,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.new(1, -6, 1, -6),
			Visible = false,
			ZIndex = 6,
			Parent = card,
		}, {
			create("UICorner", { CornerRadius = UDim.new(0, 6) }),
		})

		local innerStroke: UIStroke = create("UIStroke", {
			Color = GOLD_BORDER,
			Thickness = 1,
			Transparency = 0.45,
			ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
			Parent = innerHairline,
		})

		local topAccent: Frame = create("Frame", {
			Name = "EquippedTopAccent",
			BackgroundColor3 = GOLD_BORDER,
			BorderSizePixel = 0,
			AnchorPoint = Vector2.new(0.5, 0),
			Position = UDim2.new(0.5, 0, 0, 1),
			Size = UDim2.new(0.72, 0, 0, 2),
			Visible = false,
			ZIndex = 7,
			Parent = card,
		}, {
			create("UIGradient", {
				Transparency = NumberSequence.new({
					NumberSequenceKeypoint.new(0, 1),
					NumberSequenceKeypoint.new(0.25, 0.05),
					NumberSequenceKeypoint.new(0.75, 0.05),
					NumberSequenceKeypoint.new(1, 1),
				}),
			}),
		})

		-- Left crest holder
		local crestHolder: Frame = create("Frame", {
			Name = "CrestHolder",
			BackgroundTransparency = 1,
			Position = UDim2.fromOffset(12, 20),
			Size = UDim2.fromOffset(54, 54),
			ZIndex = 7,
			Parent = card,
		})

		-- Top-right status pill
		local statusStroke: UIStroke = create("UIStroke", {
			Color = D.CardStroke,
			Thickness = 1,
			Transparency = 0.4,
			ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		})
		local statusPill: TextLabel = create("TextLabel", {
			Name = "StatusPill",
			BackgroundColor3 = MUTED_BG,
			BackgroundTransparency = 0.45,
			AnchorPoint = Vector2.new(1, 0),
			Position = UDim2.new(1, -10, 0, 10),
			AutomaticSize = Enum.AutomaticSize.X,
			Size = UDim2.fromOffset(0, 18),
			FontFace = DSF.BodyBold,
			Text = "Verrouillée",
			TextColor3 = D.Muted,
			TextSize = 10,
			ZIndex = 8,
			Parent = card,
		}, {
			create("UICorner", { CornerRadius = UDim.new(0, 5) }),
			create("UIPadding", { PaddingLeft = UDim.new(0, 7), PaddingRight = UDim.new(0, 7) }),
			statusStroke,
		})

		-- Aura DisplayName (strictly from AuraConfig)
		local nameLabel: TextLabel = UIUtil.label({
			Name = "AuraName",
			Text = entry.DisplayName,
			FontFace = DSF.TitleBold,
			TextSize = 13,
			TextColor3 = IVORY_TEXT,
			TextWrapped = true,
			TextYAlignment = Enum.TextYAlignment.Top,
			Position = UDim2.fromOffset(76, 32),
			Size = UDim2.new(1, -86, 0, 34),
			ZIndex = 8,
			Parent = card,
		})

		-- Rarity dot + label
		local rarityRow: Frame = create("Frame", {
			Name = "RarityRow",
			BackgroundTransparency = 1,
			Position = UDim2.fromOffset(76, 68),
			Size = UDim2.new(1, -86, 0, 16),
			ZIndex = 8,
			Parent = card,
		})
		create("Frame", {
			Name = "RarityDiamond",
			BackgroundColor3 = rarityColor,
			BorderSizePixel = 0,
			AnchorPoint = Vector2.new(0, 0.5),
			Position = UDim2.new(0, 2, 0.5, 0),
			Size = UDim2.fromOffset(6, 6),
			Rotation = 45,
			ZIndex = 8,
			Parent = rarityRow,
		})
		UIUtil.label({
			Name = "RarityText",
			Text = rarityName,
			FontFace = DSF.BodyBold,
			TextSize = 11,
			TextColor3 = rarityColor,
			Position = UDim2.fromOffset(14, 0),
			Size = UDim2.new(1, -14, 1, 0),
			ZIndex = 8,
			Parent = rarityRow,
		})

		-- Bottom progress / hint strip
		local bottomText: TextLabel = UIUtil.label({
			Name = "BottomText",
			Text = "",
			FontFace = DSF.Body,
			TextSize = 10,
			TextColor3 = D.Muted,
			TextTruncate = Enum.TextTruncate.AtEnd,
			Position = UDim2.new(0, 12, 1, -22),
			Size = UDim2.new(1, -24, 0, 14),
			ZIndex = 8,
			Parent = card,
		})

		local bottomTrack: Frame = create("Frame", {
			Name = "MiniProgressTrack",
			BackgroundColor3 = Color3.fromHex("#1A2748"),
			BorderSizePixel = 0,
			Position = UDim2.new(0, 12, 1, -12),
			Size = UDim2.new(1, -24, 0, 4),
			ClipsDescendants = true,
			Visible = false,
			ZIndex = 8,
			Parent = card,
		}, {
			create("UICorner", { CornerRadius = UDim.new(1, 0) }),
		})

		local bottomFill: Frame = create("Frame", {
			Name = "Fill",
			BackgroundColor3 = GOLD_BORDER,
			BorderSizePixel = 0,
			Size = UDim2.fromScale(0, 1),
			ZIndex = 9,
			Parent = bottomTrack,
		}, {
			create("UICorner", { CornerRadius = UDim.new(1, 0) }),
		})

		-- Subtle desktop-only hover scale (zero gameplay/UI dependence on hover)
		local cardScale: UIScale = create("UIScale", { Scale = 1, Parent = card })
		card.MouseEnter:Connect(function()
			if not isTouchOnly and not Settings.reducedMotion() then
				UIUtil.tween(cardScale, Theme.Motion.Fast, { Scale = 1.02 })
			end
		end)
		card.MouseLeave:Connect(function()
			if not isTouchOnly then
				UIUtil.tween(cardScale, Theme.Motion.Fast, { Scale = 1 })
			end
		end)

		card.Activated:Connect(function()
			if selectedAuraId == entry.Id then
				return
			end
			Audio.PlayUI("Click")
			selectedAuraId = entry.Id
			for _, rec in pairs(cardsById) do
				refreshCardVisual(rec)
			end
			refreshDetailPane()
		end)

		cardsById[entry.Id] = {
			auraId = entry.Id,
			button = card,
			outerStroke = outerStroke,
			innerHairline = innerHairline,
			innerStroke = innerStroke,
			topAccent = topAccent,
			crestHolder = crestHolder,
			nameLabel = nameLabel,
			statusPill = statusPill,
			statusStroke = statusStroke,
			bottomTrack = bottomTrack,
			bottomFill = bottomFill,
			bottomText = bottomText,
			crestLocked = nil,
		}
	end
end

buildCatalogCards()

-- ============================================================================
-- 3D Preview Flow, Responsive Mobile Placement & Guaranteed Cleanup
-- ============================================================================

local function applyPreviewResponsiveLayout()
	local camera = Workspace.CurrentCamera
	local viewport = if camera then camera.ViewportSize else Vector2.new(1280, 720)
	local scale = math.max(previewScale.Scale, 0.01)
	local virtualW = viewport.X / scale
	local compact = viewport.X < COMPACT_BREAKPOINT or isTouchOnly
	local afkActive = localPlayer:GetAttribute(AFK_ZONE_ATTRIBUTE) == true

	local barH = if compact then PREVIEW_BAR_H_COMPACT else PREVIEW_BAR_H
	local btnH = if compact then 40 else 34
	local momentW = if compact then 112 else 118
	local returnW = 132
	local maxViewportW = math.max(296, math.floor(virtualW - 24))
	local targetW = math.min(PREVIEW_BAR_W, maxViewportW)

	local centerOffsetX = 0
	local bottomOffset = if afkActive then -70 else -18

	if compact then
		local safeRealW = viewport.X - TOUCH_LEFT_SAFE_PX - TOUCH_RIGHT_SAFE_PX
		local safeVirtualW = safeRealW / scale
		if safeVirtualW >= 420 then
			targetW = math.clamp(targetW, 380, math.max(380, math.floor(safeVirtualW - 8)))
			local safeCenterRealX = TOUCH_LEFT_SAFE_PX + safeRealW * 0.5
			centerOffsetX = math.round((safeCenterRealX - viewport.X * 0.5) / scale)
			bottomOffset = if afkActive then -66 else -18
		else
			-- Very narrow / portrait mobile: lift cleanly above bottom joystick & Jump controls.
			centerOffsetX = 0
			bottomOffset = -118
		end
	end

	currentPreviewBarH = barH
	previewCenterOffsetX = centerOffsetX
	previewBottomOffset = bottomOffset

	previewHolder.Size = UDim2.fromOffset(targetW, barH)
	returnToAurasButton.Size = UDim2.fromOffset(returnW, btnH)
	returnToAurasButton.Position = UDim2.new(1, -10, 0.5, 0)
	grandMomentButton.Size = UDim2.fromOffset(momentW, btnH)
	grandMomentButton.Position = UDim2.new(1, -(10 + returnW + 8), 0.5, 0)

	local textW = math.max(72, targetW - 36 - (10 + returnW + 8 + momentW + 10))
	previewOverLabel.Position = UDim2.fromOffset(36, if compact then 12 else 10)
	previewOverLabel.Size = UDim2.fromOffset(textW, 12)
	previewAuraNameLabel.Position = UDim2.fromOffset(36, if compact then 26 else 23)
	previewAuraNameLabel.Size = UDim2.fromOffset(textW, 22)

	if previewAuraId ~= nil then
		previewHolder.Position = UDim2.new(0.5, previewCenterOffsetX, 1, previewBottomOffset)
	end
end

local function stopPreview(reopenPanel: boolean)
	if previewAuraId == nil and getLocalPreview() == nil then
		if reopenPanel and not panel:IsOpen() then
			panel:Open()
		end
		return
	end

	previewAuraId = nil
	setLocalPreview(nil)

	if Settings.reducedMotion() then
		previewHolder.GroupTransparency = 1
		previewGui.Enabled = false
	else
		local outTween = UIUtil.tween(
			previewHolder,
			TweenInfo.new(0.18, Enum.EasingStyle.Quad, Enum.EasingDirection.In),
			{
				GroupTransparency = 1,
				Position = UDim2.new(0.5, previewCenterOffsetX, 1, previewBottomOffset + 26),
			}
		)
		outTween.Completed:Once(function()
			if previewAuraId == nil then
				previewGui.Enabled = false
			end
		end)
	end

	if reopenPanel and not UIBus.IsFocused() then
		panel:Open()
	end
end

local function startPreview(auraId: string)
	local entry = CelestialAuraClient.GetById(auraId)
	if not entry then
		return
	end
	if UIBus.IsFocused() then
		return
	end

	selectedAuraId = entry.Id
	previewAuraId = entry.Id
	previewAuraNameLabel.Text = entry.DisplayName
	applyPreviewResponsiveLayout()

	-- Close modal temporarily while preserving selectedAuraId
	suppressClosePreviewReset = true
	if panel:IsOpen() then
		panel:Close()
	end
	suppressClosePreviewReset = false

	setLocalPreview(entry.Id)

	previewGui.Enabled = true
	if Settings.reducedMotion() then
		previewHolder.Position = UDim2.new(0.5, previewCenterOffsetX, 1, previewBottomOffset)
		previewHolder.GroupTransparency = 0
	else
		previewHolder.Position = UDim2.new(0.5, previewCenterOffsetX, 1, previewBottomOffset + 32)
		previewHolder.GroupTransparency = 1
		UIUtil.tween(previewHolder, Theme.Motion.Pop, {
			Position = UDim2.new(0.5, previewCenterOffsetX, 1, previewBottomOffset),
			GroupTransparency = 0,
		})
	end
end

UIUtil.bindButton(preview3DButton, function()
	if selectedAuraId then
		startPreview(selectedAuraId)
	end
end)

UIUtil.bindButton(grandMomentButton, function()
	if previewAuraId == nil then
		return
	end
	local now = os.clock()
	if now < momentCooldownUntil then
		return
	end
	momentCooldownUntil = now + 0.5
	triggerLocalMoment()
end)

UIUtil.bindButton(returnToAurasButton, function()
	stopPreview(true)
end)

-- ============================================================================
-- Equip / Unequip Action Flow (Server-Authoritative, Zero Fake Success)
-- ============================================================================

local function executeEquipToggle(unequip: boolean)
	if localActionPending or CelestialAuraClient.IsBusy() then
		return
	end
	local targetId = selectedAuraId
	if not targetId then
		return
	end
	local entry = CelestialAuraClient.GetById(targetId)
	if not entry then
		return
	end
	if unequip then
		if CelestialAuraClient.GetEquippedId() ~= entry.Id then
			return
		end
	else
		if not CelestialAuraClient.IsUnlocked(entry.Id) then
			Audio.PlayUI("Denied")
			return
		end
	end

	localActionPending = true
	styleActionButtons(entry)

	task.spawn(function()
		local ok: boolean
		local errMsg: string?
		if unequip then
			ok, _, errMsg = CelestialAuraClient.Unequip()
		else
			ok, _, errMsg = CelestialAuraClient.Equip(entry.Id)
		end

		localActionPending = false

		if ok then
			Audio.PlayUI("Gain", 1.05)
			if unequip then
				Toast.show("Aura retirée.", "Success", 2.4)
			else
				Toast.show(string.format("%s équipée !", entry.DisplayName), "Success", 2.6)
			end
		else
			Audio.PlayUI("Denied")
			Toast.show(errMsg or "Impossible de modifier l'aura pour le moment.", "Error", 3.4)
		end

		refreshAll()
	end)
end

UIUtil.bindButton(equipButton, function()
	if equipButton:GetAttribute("Disabled") == true then
		return
	end
	executeEquipToggle(false)
end, { silent = true })

UIUtil.bindButton(unequipButton, function()
	if unequipButton:GetAttribute("Disabled") == true then
		return
	end
	executeEquipToggle(true)
end, { silent = true })

-- ============================================================================
-- Panel, Input, Lifecycle & On-Demand Ring Rotation Connections
-- ============================================================================

type Disconnectable = {
	Disconnect: (self: any) -> (),
}

local connections: { RBXScriptConnection } = {}
local signalConnections: { Disconnectable } = {}
local detailRingConn: RBXScriptConnection? = nil
local previewViewportConn: RBXScriptConnection? = nil

local function syncDetailRingLoop()
	local shouldSpin = panel:IsOpen() and not Settings.reducedMotion()
	if shouldSpin then
		if detailRingConn == nil then
			detailRingConn = RunService.RenderStepped:Connect(function(dt: number)
				if not panel:IsOpen() or Settings.reducedMotion() then
					if detailRingConn then
						detailRingConn:Disconnect()
						detailRingConn = nil
					end
					return
				end
				local ring = activeDetailRing
				if ring and ring.Parent then
					ring.Rotation = (ring.Rotation + dt * 11) % 360
				end
			end)
		end
	elseif detailRingConn ~= nil then
		detailRingConn:Disconnect()
		detailRingConn = nil
	end
end

local function bindPreviewViewport()
	if previewViewportConn then
		previewViewportConn:Disconnect()
		previewViewportConn = nil
	end
	local camera = Workspace.CurrentCamera
	if camera then
		previewViewportConn = camera:GetPropertyChangedSignal("ViewportSize"):Connect(applyPreviewResponsiveLayout)
	end
	applyPreviewResponsiveLayout()
end

table.insert(connections, Workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(bindPreviewViewport))
table.insert(connections, previewScale:GetPropertyChangedSignal("Scale"):Connect(applyPreviewResponsiveLayout))
table.insert(connections, localPlayer:GetAttributeChangedSignal(AFK_ZONE_ATTRIBUTE):Connect(applyPreviewResponsiveLayout))
bindPreviewViewport()

table.insert(
	signalConnections,
	panel.Opened:Connect(function()
		if previewAuraId ~= nil or getLocalPreview() ~= nil then
			stopPreview(false)
		end
		refreshAll()
		syncDetailRingLoop()
	end)
)

table.insert(
	signalConnections,
	panel.Closed:Connect(function()
		syncDetailRingLoop()
		if not suppressClosePreviewReset and previewAuraId ~= nil then
			stopPreview(false)
		end
	end)
)

table.insert(
	signalConnections,
	Settings.Changed:Connect(function(key)
		if key == "ReducedMotion" then
			syncDetailRingLoop()
		end
	end)
)

table.insert(
	signalConnections,
	CelestialAuraClient.StateChanged:Connect(function()
		if panel:IsOpen() then
			refreshAll()
		end
	end)
)

table.insert(
	signalConnections,
	CelestialAuraClient.BusyChanged:Connect(function()
		if panel:IsOpen() and selectedAuraId then
			local entry = CelestialAuraClient.GetById(selectedAuraId)
			if entry then
				styleActionButtons(entry)
			end
		end
	end)
)

table.insert(
	signalConnections,
	UIBus.PanelStateChanged:Connect(function(panelName: UIBus.PanelName, isOpen: boolean)
		if panelName == "Photo" then
			photoModeOpen = isOpen
		end
		if isOpen and panelName ~= "Auras" and previewAuraId ~= nil then
			stopPreview(false)
		end
	end)
)

table.insert(
	signalConnections,
	UIBus.FocusModeChanged:Connect(function(focused: boolean)
		if focused and previewAuraId ~= nil then
			stopPreview(false)
		end
	end)
)

table.insert(
	connections,
	localPlayer.CharacterAdded:Connect(function()
		if previewAuraId ~= nil then
			stopPreview(false)
		end
	end)
)

table.insert(
	connections,
	localPlayer.CharacterRemoving:Connect(function()
		if previewAuraId ~= nil then
			stopPreview(false)
		end
	end)
)

table.insert(
	connections,
	localPlayer:GetAttributeChangedSignal(PHOTO_MODE_ATTRIBUTE):Connect(function()
		photoModeOpen = localPlayer:GetAttribute(PHOTO_MODE_ATTRIBUTE) == true
	end)
)

-- Escape / ButtonB support for both the Wardrobe modal and 3D preview mode
table.insert(
	connections,
	UserInputService.InputBegan:Connect(function(input: InputObject, gameProcessed: boolean)
		if gameProcessed or UserInputService:GetFocusedTextBox() ~= nil then
			return
		end
		if input.KeyCode == Enum.KeyCode.Escape or input.KeyCode == Enum.KeyCode.ButtonB then
			if panel:IsOpen() then
				panel:Close()
			elseif previewAuraId ~= nil then
				stopPreview(true)
			end
		end
	end)
)

-- ============================================================================
-- Elegant Sequential Notification Queue for AuraUnlocked (DisplayOrder = 48)
-- ============================================================================

local BANNER_W = 376
local BANNER_H = 78
local BANNER_HOLD_SECONDS = 4.6
local MAX_UNLOCK_QUEUE = 10

local unlockGui: ScreenGui = create("ScreenGui", {
	Name = "AstreiaAuraUnlockBanner",
	ResetOnSpawn = false,
	IgnoreGuiInset = false,
	DisplayOrder = 48,
	ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
	Parent = playerGui,
})

local unlockCanvas: Frame = create("Frame", {
	Name = "Canvas",
	BackgroundTransparency = 1,
	Parent = unlockGui,
})
local unlockScale = UIUtil.attachAutoScale(unlockCanvas)

local unlockQueue: { CelestialAuraClient.AuraUnlockPayload } = {}
local displayingUnlock = false

local function isBannerBlocked(): boolean
	if playerGui:GetAttribute(REVEAL_ATTRIBUTE) == true then
		return true
	end
	if photoModeOpen or localPlayer:GetAttribute(PHOTO_MODE_ATTRIBUTE) == true then
		return true
	end
	return false
end

local function computeBannerLayout(): (number, number, number)
	local camera = Workspace.CurrentCamera
	local viewport = if camera then camera.ViewportSize else Vector2.new(1280, 720)
	local scale = math.max(unlockScale.Scale, 0.01)
	local virtualW = viewport.X / scale
	local bannerW = math.clamp(math.floor(virtualW - 24), 268, BANNER_W)
	local compact = viewport.X < COMPACT_BREAKPOINT or isTouchOnly
	local afkActive = localPlayer:GetAttribute(AFK_ZONE_ATTRIBUTE) == true

	local centerOffsetX = 0
	local bottomOffset = if afkActive then -72 else -24

	if previewAuraId ~= nil then
		applyPreviewResponsiveLayout()
		bottomOffset = math.min(bottomOffset, previewBottomOffset - currentPreviewBarH - 14)
		centerOffsetX = previewCenterOffsetX
	elseif compact then
		local safeRealW = viewport.X - TOUCH_LEFT_SAFE_PX - TOUCH_RIGHT_SAFE_PX
		local safeVirtualW = safeRealW / scale
		if safeVirtualW >= bannerW + 12 then
			local safeCenterRealX = TOUCH_LEFT_SAFE_PX + safeRealW * 0.5
			centerOffsetX = math.round((safeCenterRealX - viewport.X * 0.5) / scale)
		else
			-- Very narrow / portrait mobile: lift cleanly above bottom touch controls.
			bottomOffset = math.min(bottomOffset, -118)
		end
	end

	return bannerW, centerOffsetX, bottomOffset
end

local function playUnlockSound(rarity: string)
	if rarity == "Mythic" or rarity == "Legendary" then
		Audio.PlayUI("GachaLegendary", 1.0)
	else
		Audio.PlayUI("GachaRare", 1.05)
	end
end

local function displayUnlockBanner(payload: CelestialAuraClient.AuraUnlockPayload)
	local entry = CelestialAuraClient.GetById(payload.auraId)
	if not entry then
		return
	end

	local reduced = Settings.reducedMotion()
	local rarityName, rarityColor = getRarityInfo(entry.Rarity)
	local bannerW, centerOffsetX, targetBottom = computeBannerLayout()
	local hiddenBottom = targetBottom + 30

	local holder: CanvasGroup = create("CanvasGroup", {
		Name = "AuraUnlockCard",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, centerOffsetX, 1, if reduced then targetBottom else hiddenBottom),
		Size = UDim2.fromOffset(bannerW, BANNER_H),
		GroupTransparency = 1,
		ZIndex = 6,
		Parent = unlockCanvas,
	})

	local banner: Frame = Ornate.frame({
		Name = "Face",
		BackgroundTransparency = 0.06,
		Size = UDim2.fromScale(1, 1),
		ZIndex = 6,
		Parent = holder,
	}, { corners = false })

	local outerStroke = banner:FindFirstChild("OuterStroke")
	if outerStroke and outerStroke:IsA("UIStroke") then
		outerStroke.Color = GOLD_BORDER:Lerp(rarityColor, 0.28)
		outerStroke.Thickness = 2
		outerStroke.Transparency = 0.05
	end

	-- Clipped golden shimmer sweep
	local sheenClip: Frame = create("Frame", {
		Name = "SheenClip",
		BackgroundTransparency = 1,
		ClipsDescendants = true,
		Size = UDim2.fromScale(1, 1),
		ZIndex = 7,
		Parent = banner,
	}, { create("UICorner", { CornerRadius = DS.WindowCorner }) })

	local sheenBar: Frame = create("Frame", {
		Name = "Sheen",
		BackgroundColor3 = GOLD_LIGHT,
		BackgroundTransparency = 0.72,
		BorderSizePixel = 0,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(-0.28, 0, 0.5, 0),
		Size = UDim2.fromOffset(78, BANNER_H * 2),
		Rotation = 22,
		Visible = not reduced,
		ZIndex = 7,
		Parent = sheenClip,
	}, {
		create("UIGradient", {
			Transparency = NumberSequence.new({
				NumberSequenceKeypoint.new(0, 1),
				NumberSequenceKeypoint.new(0.5, 0.24),
				NumberSequenceKeypoint.new(1, 1),
			}),
		}),
	})

	-- Mini aura crest on the left
	local crestAnchor: Frame = create("Frame", {
		Name = "MiniCrest",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.new(0, 14, 0.5, 0),
		Size = UDim2.fromOffset(52, 52),
		ZIndex = 8,
		Parent = banner,
	})
	AuraEmblems.build(crestAnchor, entry.Id, 52, false, 8)

	-- Right text stack
	UIUtil.label({
		Name = "OverTitle",
		Text = "AURA CÉLESTE DÉBLOQUÉE",
		FontFace = DSF.TitleBold,
		TextSize = 10,
		TextColor3 = GOLD_BORDER,
		Position = UDim2.fromOffset(78, 10),
		Size = UDim2.new(1, -92, 0, 14),
		ZIndex = 9,
		Parent = banner,
	})

	UIUtil.label({
		Name = "AuraDisplayName",
		Text = entry.DisplayName,
		FontFace = DSF.TitleBold,
		TextSize = 16,
		TextColor3 = IVORY_TEXT,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Position = UDim2.fromOffset(78, 25),
		Size = UDim2.new(1, -92, 0, 22),
		ZIndex = 9,
		Parent = banner,
	})

	local actionHint = if isTouchOnly then "Toucher pour voir" else "Cliquer pour voir"
	UIUtil.label({
		Name = "SubLine",
		Text = string.format("%s  •  %s", rarityName, actionHint),
		FontFace = DSF.BodyBold,
		TextSize = 11,
		TextColor3 = rarityColor:Lerp(IVORY_TEXT, 0.2),
		TextTruncate = Enum.TextTruncate.AtEnd,
		Position = UDim2.fromOffset(78, 49),
		Size = UDim2.new(1, -92, 0, 16),
		ZIndex = 9,
		Parent = banner,
	})

	-- Direct tap/click button to jump right into the Wardrobe on this aura
	local dismissedEarly = false
	local hitBtn: TextButton = create("TextButton", {
		Name = "Hit",
		BackgroundTransparency = 1,
		AutoButtonColor = false,
		Text = "",
		Size = UDim2.fromScale(1, 1),
		ZIndex = 12,
		Parent = banner,
	})

	hitBtn.Activated:Connect(function()
		if dismissedEarly then
			return
		end
		dismissedEarly = true
		Audio.PlayUI("Click")
		selectedAuraId = entry.Id
		if previewAuraId ~= nil then
			stopPreview(false)
		end
		if not UIBus.IsFocused() then
			if panel:IsOpen() then
				refreshAll()
			else
				UIBus.OpenPanel:Fire("Auras")
			end
		end
	end)

	playUnlockSound(entry.Rarity)

	-- Enter animation
	if reduced then
		holder.Position = UDim2.new(0.5, centerOffsetX, 1, targetBottom)
		holder.GroupTransparency = 0
	else
		local enterTween = UIUtil.tween(
			holder,
			TweenInfo.new(0.42, Enum.EasingStyle.Back, Enum.EasingDirection.Out),
			{
				Position = UDim2.new(0.5, centerOffsetX, 1, targetBottom),
				GroupTransparency = 0,
			}
		)
		enterTween.Completed:Wait()
		if sheenBar.Parent and not dismissedEarly then
			UIUtil.tween(
				sheenBar,
				TweenInfo.new(0.95, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut),
				{ Position = UDim2.new(1.32, 0, 0.5, 0) }
			)
		end
	end

	-- Hold while watching for click or reveal/photo interruption
	local holdStart = os.clock()
	while not dismissedEarly and (os.clock() - holdStart) < BANNER_HOLD_SECONDS do
		if not holder.Parent then
			return
		end
		if isBannerBlocked() then
			break
		end
		task.wait(0.08)
	end

	-- Smooth exit (0.35s)
	if holder.Parent then
		if reduced then
			holder.GroupTransparency = 1
		else
			local exitTween = UIUtil.tween(
				holder,
				TweenInfo.new(0.35, Enum.EasingStyle.Quint, Enum.EasingDirection.In),
				{
					Position = UDim2.new(0.5, centerOffsetX, 1, hiddenBottom),
					GroupTransparency = 1,
				}
			)
			exitTween.Completed:Wait()
		end
		if holder.Parent then
			holder:Destroy()
		end
	end
end

local function pumpUnlockQueue()
	if displayingUnlock then
		return
	end
	displayingUnlock = true

	task.spawn(function()
		while #unlockQueue > 0 and unlockGui.Parent do
			-- Wait cleanly while a Gacha reveal or Photo Mode owns the screen
			while isBannerBlocked() and unlockGui.Parent do
				task.wait(0.25)
			end
			if not unlockGui.Parent then
				break
			end
			task.wait(0.12)
			if isBannerBlocked() then
				continue
			end

			local nextPayload = table.remove(unlockQueue, 1)
			if nextPayload then
				displayUnlockBanner(nextPayload)
				if #unlockQueue > 0 then
					task.wait(0.22)
				end
			end
		end
		displayingUnlock = false
	end)
end

table.insert(
	signalConnections,
	CelestialAuraClient.AuraUnlocked:Connect(function(payload: CelestialAuraClient.AuraUnlockPayload)
		if type(payload) ~= "table" or type(payload.auraId) ~= "string" then
			return
		end
		if CelestialAuraClient.GetById(payload.auraId) == nil then
			return
		end
		if #unlockQueue >= MAX_UNLOCK_QUEUE then
			table.remove(unlockQueue, 1)
		end
		table.insert(unlockQueue, payload)
		pumpUnlockQueue()
	end)
)

-- Initial sync & cleanup on script destroy
refreshAll()

script.Destroying:Connect(function()
	if detailRingConn then
		detailRingConn:Disconnect()
		detailRingConn = nil
	end
	if previewViewportConn then
		previewViewportConn:Disconnect()
		previewViewportConn = nil
	end
	for _, conn in ipairs(connections) do
		conn:Disconnect()
	end
	table.clear(connections)
	for _, conn in ipairs(signalConnections) do
		conn:Disconnect()
	end
	table.clear(signalConnections)
	if previewAuraId ~= nil or getLocalPreview() ~= nil then
		previewAuraId = nil
		setLocalPreview(nil)
	end
end)
