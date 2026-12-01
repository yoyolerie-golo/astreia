--!strict
--[[
	ASTREIA - Boutique Céleste (RobuxShopUI, Theme.DS + Ornate)
	Ouverte via le bouton latéral doré « Boutique » (R$) du HUD (UIBus "RobuxShop").

	Mise en page (WIN_H = 564 <= 580, ScrollingFrame interne pour PC + Mobile) :
	  1. PASSES PERMANENTS : grille 2 x 2 des 4 Gamepasses
	     (DoubleLuck, VIPGolden, AutoRollGacha, ExtraStorage50).
	  2. ÉVÉNEMENTS MÉTÉO SERVEUR : bannière vedette Pluie de Météores animée +
	     cartes Aurore Boréale et Lune de Sang (3 DevProducts météo) avec état de la file.
	  3. RÉSERVES DE STARDUST : Bourse (1 500) et Coffre (5 000) (2 DevProducts Stardust).

	Les prix proviennent de MarketplaceService:GetProductInfo dès que l'AssetId /
	ProductId est configuré (> 0), sinon Config.PriceRobux est affiché.
	Tout achat passe par RequestPromptPurchase (validation autoritaire serveur).
]]

local MarketplaceService = game:GetService("MarketplaceService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config")) :: any

local Modules = script.Parent:WaitForChild("Modules")
local ClientState = require(Modules:WaitForChild("ClientState"))
local Theme = require(Modules:WaitForChild("Theme"))
local UIUtil = require(Modules:WaitForChild("UIUtil"))
local UIBus = require(Modules:WaitForChild("UIBus"))
local Audio = require(Modules:WaitForChild("Audio"))
local Toast = require(Modules:WaitForChild("Toast"))
local Net = require(Modules:WaitForChild("Net"))
local Settings = require(Modules:WaitForChild("Settings"))
local Ornate = require(Modules:WaitForChild("Ornate"))

local create = UIUtil.create
local D = Theme.DS.Colors
local DSF = Theme.DS.Fonts

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

ClientState.Start()

local PANEL_NAME: UIBus.PanelName = "RobuxShop"
local WIN_W, WIN_H = 800, 564
local INNER_W = 720
local CARD_W, CARD_H = 354, 182
local CARD_GAP = 12

local PASSES = {
	{ key = "DoubleLuck", title = "CHANCE x2", line = "Double ta chance sur chaque capture et chaque vœu.", accent = Color3.fromRGB(140, 236, 170) },
	{ key = "VIPGolden", title = "VIP • GARDIEN DORÉ", line = "Titre Gardien Doré, chance x1,25 et +25 places de sac.", accent = Color3.fromRGB(255, 210, 120) },
	{ key = "AutoRollGacha", title = "AUTO-ROLL", line = "Tirages automatiques continus à l'Observatoire.", accent = Color3.fromRGB(176, 150, 255) },
	{ key = "ExtraStorage50", title = "SAC +50", line = "Ajoute 50 emplacements permanents à ton sac d'étoiles.", accent = Color3.fromRGB(110, 226, 255) },
}

local WEATHER_CARDS = {
	{
		key = "ServerAuroraBorealis",
		title = "AURORE BORÉALE",
		subtitle = "ÉVÉNEMENT SERVEUR • Mutations x2,2 • +1 vœu offert",
		accent = Color3.fromRGB(88, 226, 214),
		gradA = Color3.fromRGB(24, 56, 78),
		gradB = Color3.fromRGB(48, 34, 88),
	},
	{
		key = "ServerBloodMoon",
		title = "LUNE DE SANG",
		subtitle = "ÉVÉNEMENT SERVEUR • Chance x2,5 • Mutations x3 • +2 vœux",
		accent = Color3.fromRGB(240, 96, 126),
		gradA = Color3.fromRGB(78, 24, 46),
		gradB = Color3.fromRGB(42, 18, 44),
	},
}

local STARDUST_PACKS = {
	{
		key = "StardustPouchSmall",
		title = "BOURSE DE STARDUST",
		amountText = "+1 500 Stardust",
		line = "Crédité aussitôt pour tes filets, lanternes et vœux.",
		accent = Color3.fromRGB(230, 206, 255),
		highlighted = false,
		starCount = 2,
	},
	{
		key = "StardustPouchLarge",
		title = "COFFRE DE STARDUST",
		amountText = "+5 000 Stardust",
		line = "Une grande réserve stellaire créditée immédiatement.",
		accent = Color3.fromRGB(255, 214, 120),
		highlighted = true,
		starCount = 4,
	},
}

-- ============================================================================
-- Catalog + prices
-- ============================================================================

local function cfgOf(kind: string, key: string): any
	if kind == "Gamepass" then
		return Config.GamepassesByKey and Config.GamepassesByKey[key]
	end
	return Config.DevProductsByKey and Config.DevProductsByKey[key]
end

local function isConfigured(kind: string, key: string): boolean
	local cfg = cfgOf(kind, key)
	if not cfg then
		return false
	end
	local id = if kind == "Gamepass" then cfg.AssetId else cfg.ProductId
	return type(id) == "number" and id > 0
end

local priceCache: { [string]: number } = {}

local function priceOf(kind: string, key: string, fetch: boolean?): number
	local cfg = cfgOf(kind, key)
	local fallback = if cfg then (cfg.PriceRobux or 0) else 0
	local id = if cfg then (if kind == "Gamepass" then cfg.AssetId else cfg.ProductId) else 0
	if not id or id <= 0 then
		return fallback
	end
	local cacheKey = kind .. ":" .. key
	if priceCache[cacheKey] then
		return priceCache[cacheKey]
	end
	if not fetch then
		return fallback
	end
	local ok, info = pcall(function()
		return MarketplaceService:GetProductInfo(id, if kind == "Gamepass" then Enum.InfoType.GamePass else Enum.InfoType.Product)
	end)
	if ok and type(info) == "table" and type(info.PriceInRobux) == "number" then
		priceCache[cacheKey] = info.PriceInRobux
		return info.PriceInRobux
	end
	return fallback
end

local function owned(key: string): boolean
	local m = ClientState.GetMonetization()
	return m ~= nil and m.OwnedGamepasses ~= nil and m.OwnedGamepasses[key] == true
end

-- ============================================================================
-- Shell
-- ============================================================================

local screenGui: ScreenGui = create("ScreenGui", {
	Name = "AstreiaRobuxShop",
	ResetOnSpawn = false,
	IgnoreGuiInset = true,
	DisplayOrder = 31,
	Enabled = false,
	ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
	Parent = playerGui,
})
local backdrop: TextButton = create("TextButton", {
	AutoButtonColor = false,
	Text = "",
	BackgroundColor3 = Color3.fromRGB(4, 4, 16),
	BackgroundTransparency = 1,
	Size = UDim2.fromScale(1, 1),
	Parent = screenGui,
})
local canvas: Frame = create("Frame", { BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1), Parent = screenGui })
UIUtil.attachAutoScale(canvas)

local window = Ornate.frame({
	Name = "Window",
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.fromScale(0.5, 0.5),
	Size = UDim2.fromOffset(WIN_W, WIN_H),
	Parent = canvas,
})
local windowScale: UIScale = create("UIScale", { Parent = window })
Ornate.title(window, "BOUTIQUE CÉLESTE", 30, 14)
local closeButton = Ornate.closeButton(window)

local scroll: ScrollingFrame = create("ScrollingFrame", {
	Name = "Content",
	BackgroundTransparency = 1,
	BorderSizePixel = 0,
	Position = UDim2.fromOffset(20, 70),
	Size = UDim2.new(1, -40, 1, -84),
	CanvasSize = UDim2.new(),
	AutomaticCanvasSize = Enum.AutomaticSize.Y,
	ScrollBarThickness = 5,
	ScrollBarImageColor3 = D.Gold,
	ZIndex = 4,
	Parent = window,
}, {
	create("UIPadding", {
		PaddingTop = UDim.new(0, 4),
		PaddingBottom = UDim.new(0, 14),
		PaddingLeft = UDim.new(0, 8),
		PaddingRight = UDim.new(0, 12),
	}),
	create("UIListLayout", {
		FillDirection = Enum.FillDirection.Vertical,
		HorizontalAlignment = Enum.HorizontalAlignment.Center,
		Padding = UDim.new(0, 14),
		SortOrder = Enum.SortOrder.LayoutOrder,
	}),
})

local function sectionHeading(text: string, order: number): Frame
	local holder: Frame = create("Frame", {
		Name = "Heading_" .. order,
		BackgroundTransparency = 1,
		Size = UDim2.fromOffset(INNER_W, 28),
		LayoutOrder = order,
		ZIndex = 5,
		Parent = scroll,
	})
	Ornate.heading(holder, text, 18, 2, 5)
	return holder
end

-- ============================================================================
-- Price buttons (rounded emerald/gold body)
-- ============================================================================

type Buy = {
	kind: string,
	key: string,
	button: TextButton,
	card: GuiObject,
	prefix: string?,
	soonTag: TextLabel?,
}
local buys: { Buy } = {}
local purchasing = false

local function priceButton(
	parent: Instance,
	kind: string,
	key: string,
	size: Vector2,
	position: UDim2,
	anchor: Vector2,
	card: GuiObject,
	z: number,
	prefix: string?
): (TextButton, TextLabel)
	local button: TextButton = create("TextButton", {
		Name = "Price",
		AutoButtonColor = false,
		AnchorPoint = anchor,
		Position = position,
		Size = UDim2.fromOffset(size.X, size.Y),
		BackgroundColor3 = Color3.new(1, 1, 1),
		FontFace = DSF.TitleBold,
		Text = "...",
		TextColor3 = Color3.new(1, 1, 1),
		TextSize = math.clamp(math.floor(size.Y * 0.42), 14, 19),
		TextStrokeColor3 = Color3.fromRGB(12, 50, 36),
		TextStrokeTransparency = 0.6,
		ZIndex = z,
		Parent = parent,
	}, {
		create("UICorner", { CornerRadius = UDim.new(1, 0) }),
		create("UIGradient", {
			Color = ColorSequence.new(Color3.fromRGB(86, 214, 156), Color3.fromRGB(36, 140, 98)),
			Rotation = 90,
		}),
		create("UIStroke", { Color = D.Gold, Thickness = 2, ApplyStrokeMode = Enum.ApplyStrokeMode.Border }),
	})
	Ornate.hover(button)

	local soonTag: TextLabel = create("TextLabel", {
		Name = "SoonTag",
		BackgroundColor3 = D.WindowBottom,
		BackgroundTransparency = 0.15,
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -10, 0, 8),
		AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromOffset(0, 18),
		FontFace = DSF.BodyBold,
		Text = "Bientôt disponible",
		TextColor3 = D.Gold,
		TextSize = 10,
		Visible = false,
		ZIndex = z + 1,
		Parent = card,
	}, {
		create("UICorner", { CornerRadius = UDim.new(1, 0) }),
		UIUtil.padding(0, 8),
		create("UIStroke", { Color = D.GoldDark, Thickness = 1 }),
	})

	table.insert(buys, { kind = kind, key = key, button = button, card = card, prefix = prefix, soonTag = soonTag })
	return button, soonTag
end

-- ============================================================================
-- Section 1: 4 Gamepasses (2 x 2 grid)
-- ============================================================================

sectionHeading("PASSES PERMANENTS", 1)

local grid: Frame = create("Frame", {
	Name = "Passes",
	BackgroundTransparency = 1,
	Size = UDim2.fromOffset(INNER_W, 2 * CARD_H + CARD_GAP),
	LayoutOrder = 2,
	ZIndex = 4,
	Parent = scroll,
}, {
	create("UIGridLayout", {
		CellSize = UDim2.fromOffset(CARD_W, CARD_H),
		CellPadding = UDim2.fromOffset(CARD_GAP, CARD_GAP),
		SortOrder = Enum.SortOrder.LayoutOrder,
	}),
})

-- Icons ----------------------------------------------------------------------

local function luckIcon(parent: Instance, color: Color3)
	local s = Ornate.star(parent, 52, color, 0, 7)
	s.Position = UDim2.fromScale(0.34, 0.5)
	create("TextLabel", {
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.fromScale(0.5, 0.54),
		Size = UDim2.fromOffset(48, 36),
		FontFace = DSF.TitleBold,
		Text = "x2",
		TextColor3 = D.Title,
		TextSize = 30,
		TextStrokeTransparency = 0.6,
		ZIndex = 8,
		Parent = parent,
	})
end

local function crownIcon(parent: Instance, color: Color3)
	create("Frame", {
		BackgroundColor3 = color,
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.fromScale(0.5, 0.62),
		Size = UDim2.fromOffset(52, 11),
		ZIndex = 7,
		Parent = parent,
	}, { UIUtil.corner(UDim.new(0, 3)) })
	for i, x in { -18, 0, 18 } do
		create("Frame", {
			BackgroundColor3 = color,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.new(0.5, x, 0.5, if i == 2 then -7 else -1),
			Size = UDim2.fromOffset(16, 16),
			Rotation = 45,
			ZIndex = 7,
			Parent = parent,
		})
		create("Frame", {
			BackgroundColor3 = Color3.new(1, 1, 1),
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.new(0.5, x, 0.5, if i == 2 then -19 else -13),
			Size = UDim2.fromOffset(7, 7),
			ZIndex = 8,
			Parent = parent,
		}, { UIUtil.corner(UDim.new(1, 0)) })
	end
end

local function loopIcon(parent: Instance, color: Color3)
	create("Frame", {
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(50, 50),
		ZIndex = 7,
		Parent = parent,
	}, {
		UIUtil.corner(UDim.new(1, 0)),
		create("UIStroke", { Color = color, Thickness = 5 }, {
			create("UIGradient", {
				Transparency = NumberSequence.new({
					NumberSequenceKeypoint.new(0, 0),
					NumberSequenceKeypoint.new(0.8, 0),
					NumberSequenceKeypoint.new(0.85, 1),
					NumberSequenceKeypoint.new(1, 1),
				}),
				Rotation = 45,
			}),
		}),
	})
	create("Frame", {
		BackgroundColor3 = color,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(0.5, 20, 0.5, -16),
		Size = UDim2.fromOffset(13, 13),
		Rotation = 20,
		ZIndex = 8,
		Parent = parent,
	})
	local s = Ornate.star(parent, 26, Color3.new(1, 1, 1), 0, 8)
	s.Position = UDim2.fromScale(0.5, 0.5)
end

local function bagIcon(parent: Instance, color: Color3)
	create("Frame", {
		BackgroundColor3 = color:Lerp(D.WindowBottom, 0.4),
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(0.5, 0, 0.5, 6),
		Size = UDim2.fromOffset(54, 44),
		ZIndex = 7,
		Parent = parent,
	}, { UIUtil.corner(UDim.new(0, 14)), create("UIStroke", { Color = color, Thickness = 3 }) })
	create("Frame", {
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 0.5, -13),
		Size = UDim2.fromOffset(24, 15),
		ZIndex = 7,
		Parent = parent,
	}, { UIUtil.corner(UDim.new(1, 0)), create("UIStroke", { Color = color, Thickness = 3 }) })
	create("TextLabel", {
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(0.5, 0, 0.5, 7),
		Size = UDim2.fromOffset(52, 26),
		FontFace = DSF.TitleBold,
		Text = "+50",
		TextColor3 = D.Title,
		TextSize = 21,
		ZIndex = 8,
		Parent = parent,
	})
end

local ICONS = { DoubleLuck = luckIcon, VIPGolden = crownIcon, AutoRollGacha = loopIcon, ExtraStorage50 = bagIcon }

type PassCard = { key: string, frame: Frame, stroke: UIStroke, ownedTag: TextLabel, button: TextButton, accent: Color3 }
local passCards: { PassCard } = {}

for order, pass in PASSES do
	if cfgOf("Gamepass", pass.key) then
		local card, stroke = Ornate.card({ Name = pass.key, LayoutOrder = order, ZIndex = 5, Parent = grid }, false)
		Ornate.hover(card)
		create("UIGradient", {
			Color = ColorSequence.new(Color3.new(1, 1, 1):Lerp(pass.accent, 0.22), Color3.new(1, 1, 1)),
			Rotation = 90,
			Parent = card,
		})
		create("TextLabel", {
			BackgroundTransparency = 1,
			Position = UDim2.fromOffset(12, 10),
			Size = UDim2.new(1, -24, 0, 24),
			FontFace = DSF.Title,
			Text = pass.title,
			TextColor3 = D.Title,
			TextSize = 18,
			TextStrokeTransparency = 0.7,
			ZIndex = 6,
			Parent = card,
		})
		local iconHolder: Frame = create("Frame", {
			BackgroundTransparency = 1,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.new(0.5, 0, 0, 72),
			Size = UDim2.fromOffset(96, 66),
			ZIndex = 6,
			Parent = card,
		})
		create("Frame", {
			BackgroundColor3 = pass.accent,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.fromOffset(82, 82),
			ZIndex = 6,
			Parent = iconHolder,
		}, {
			UIUtil.corner(UDim.new(1, 0)),
			create("UIGradient", {
				Transparency = NumberSequence.new({
					NumberSequenceKeypoint.new(0, 1),
					NumberSequenceKeypoint.new(0.5, 0.58),
					NumberSequenceKeypoint.new(1, 1),
				}),
			}),
		})
		ICONS[pass.key](iconHolder, pass.accent)
		create("TextLabel", {
			BackgroundTransparency = 1,
			Position = UDim2.fromOffset(14, 106),
			Size = UDim2.new(1, -28, 0, 26),
			FontFace = DSF.Body,
			Text = pass.line,
			TextColor3 = D.Secondary,
			TextSize = 12,
			TextWrapped = true,
			ZIndex = 6,
			Parent = card,
		})
		local button = priceButton(card, "Gamepass", pass.key, Vector2.new(168, 36), UDim2.new(0.5, 0, 1, -10), Vector2.new(0.5, 1), card, 7, nil)
		local ownedTag: TextLabel = create("TextLabel", {
			BackgroundColor3 = D.CloseBg,
			AnchorPoint = Vector2.new(0.5, 1),
			Position = UDim2.new(0.5, 0, 1, -10),
			Size = UDim2.fromOffset(168, 36),
			FontFace = DSF.TitleBold,
			Text = "Possédé",
			TextColor3 = D.Claimed,
			TextSize = 17,
			Visible = false,
			ZIndex = 7,
			Parent = card,
		}, {
			create("UICorner", { CornerRadius = UDim.new(1, 0) }),
			create("UIStroke", { Color = D.Claimed, Thickness = 1.5 }),
		})
		table.insert(passCards, { key = pass.key, frame = card, stroke = stroke, ownedTag = ownedTag, button = button, accent = pass.accent })
	end
end

-- ============================================================================
-- Section 2: 3 Server Weather DevProducts
-- ============================================================================

sectionHeading("ÉVÉNEMENTS MÉTÉO SERVEUR", 3)

local banner, bannerStroke = Ornate.card({
	Name = "MeteorBanner",
	Size = UDim2.fromOffset(INNER_W, 96),
	BackgroundColor3 = Color3.new(1, 1, 1),
	BackgroundTransparency = 0.05,
	ClipsDescendants = true,
	LayoutOrder = 4,
	ZIndex = 5,
	Parent = scroll,
}, true)
bannerStroke.Thickness = 2.5
create("UIGradient", {
	Color = ColorSequence.new({
		ColorSequenceKeypoint.new(0, D.WindowTop),
		ColorSequenceKeypoint.new(0.6, Color3.fromRGB(58, 30, 70)),
		ColorSequenceKeypoint.new(1, Color3.fromRGB(120, 60, 50)),
	}),
	Parent = banner,
})

local meteors: { { frame: Frame, speed: number, phase: number, y: number } } = {}
for _ = 1, 7 do
	local m: Frame = create("Frame", {
		BackgroundColor3 = Color3.fromRGB(255, 210, 150),
		AnchorPoint = Vector2.new(1, 0.5),
		Size = UDim2.fromOffset(math.random(50, 100), 2),
		Rotation = 28,
		ZIndex = 6,
		Parent = banner,
	}, {
		UIUtil.corner(UDim.new(1, 0)),
		create("UIGradient", {
			Transparency = NumberSequence.new({
				NumberSequenceKeypoint.new(0, 1),
				NumberSequenceKeypoint.new(0.85, 0.3),
				NumberSequenceKeypoint.new(1, 0),
			}),
		}),
	})
	table.insert(meteors, { frame = m, speed = 0.15 + math.random() * 0.2, phase = math.random(), y = math.random() * 0.4 - 0.3 })
end

create("TextLabel", {
	BackgroundTransparency = 1,
	Position = UDim2.fromOffset(22, 12),
	Size = UDim2.new(0.68, 0, 0, 26),
	FontFace = DSF.Title,
	Text = "INVOQUER UNE PLUIE DE MÉTÉORES",
	TextColor3 = D.Title,
	TextSize = 20,
	TextStrokeTransparency = 0.7,
	TextXAlignment = Enum.TextXAlignment.Left,
	ZIndex = 7,
	Parent = banner,
})
create("TextLabel", {
	BackgroundTransparency = 1,
	Position = UDim2.fromOffset(22, 40),
	Size = UDim2.new(0.66, 0, 0, 18),
	FontFace = DSF.BodyBold,
	Text = "ÉVÉNEMENT SERVEUR • Apparitions x2 et chance pour tous • +1 vœu offert",
	TextColor3 = D.GoldBright,
	TextSize = 12,
	TextXAlignment = Enum.TextXAlignment.Left,
	ZIndex = 7,
	Parent = banner,
})
local queueLabel: TextLabel = create("TextLabel", {
	BackgroundTransparency = 1,
	Position = UDim2.fromOffset(22, 64),
	Size = UDim2.new(0.64, 0, 0, 18),
	FontFace = DSF.Body,
	Text = "",
	TextColor3 = D.Secondary,
	TextSize = 12,
	TextXAlignment = Enum.TextXAlignment.Left,
	ZIndex = 7,
	Parent = banner,
})
if cfgOf("Product", "ServerMeteorShower") then
	priceButton(banner, "Product", "ServerMeteorShower", Vector2.new(196, 44), UDim2.new(1, -20, 0.5, 4), Vector2.new(1, 0.5), banner, 8, "INVOQUER")
end

-- Aurora Borealis + Blood Moon row
local weatherRow: Frame = create("Frame", {
	Name = "WeatherRow",
	BackgroundTransparency = 1,
	Size = UDim2.fromOffset(INNER_W, 122),
	LayoutOrder = 5,
	ZIndex = 4,
	Parent = scroll,
}, {
	create("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal,
		Padding = UDim.new(0, CARD_GAP),
		SortOrder = Enum.SortOrder.LayoutOrder,
	}),
})

for order, item in WEATHER_CARDS do
	if cfgOf("Product", item.key) then
		local card = Ornate.card({
			Name = item.key,
			Size = UDim2.fromOffset(CARD_W, 122),
			BackgroundColor3 = Color3.new(1, 1, 1),
			BackgroundTransparency = 0.08,
			LayoutOrder = order,
			ZIndex = 5,
			Parent = weatherRow,
		}, item.key == "ServerBloodMoon")
		Ornate.hover(card)
		create("UIGradient", {
			Color = ColorSequence.new(item.gradA, item.gradB),
			Rotation = 35,
			Parent = card,
		})
		local starIcon = Ornate.star(card, 38, item.accent, 0, 6)
		starIcon.Position = UDim2.fromOffset(30, 36)
		create("TextLabel", {
			BackgroundTransparency = 1,
			Position = UDim2.fromOffset(56, 14),
			Size = UDim2.new(1, -70, 0, 22),
			FontFace = DSF.Title,
			Text = item.title,
			TextColor3 = D.Title,
			TextSize = 17,
			TextStrokeTransparency = 0.7,
			TextXAlignment = Enum.TextXAlignment.Left,
			ZIndex = 6,
			Parent = card,
		})
		create("TextLabel", {
			BackgroundTransparency = 1,
			Position = UDim2.fromOffset(56, 38),
			Size = UDim2.new(1, -68, 0, 30),
			FontFace = DSF.Body,
			Text = item.subtitle,
			TextColor3 = item.accent:Lerp(Color3.new(1, 1, 1), 0.35),
			TextSize = 11,
			TextWrapped = true,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextYAlignment = Enum.TextYAlignment.Top,
			ZIndex = 6,
			Parent = card,
		})
		priceButton(card, "Product", item.key, Vector2.new(196, 36), UDim2.new(0.5, 0, 1, -10), Vector2.new(0.5, 1), card, 7, "INVOQUER")
	end
end

-- ============================================================================
-- Section 3: 2 Stardust DevProducts
-- ============================================================================

sectionHeading("RÉSERVES DE STARDUST", 6)

local dustRow: Frame = create("Frame", {
	Name = "StardustRow",
	BackgroundTransparency = 1,
	Size = UDim2.fromOffset(INNER_W, 130),
	LayoutOrder = 7,
	ZIndex = 4,
	Parent = scroll,
}, {
	create("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal,
		Padding = UDim.new(0, CARD_GAP),
		SortOrder = Enum.SortOrder.LayoutOrder,
	}),
})

for order, pack in STARDUST_PACKS do
	if cfgOf("Product", pack.key) then
		local card = Ornate.card({
			Name = pack.key,
			Size = UDim2.fromOffset(CARD_W, 130),
			LayoutOrder = order,
			ZIndex = 5,
			Parent = dustRow,
		}, pack.highlighted)
		Ornate.hover(card)
		create("UIGradient", {
			Color = ColorSequence.new(Color3.new(1, 1, 1):Lerp(pack.accent, 0.2), Color3.new(1, 1, 1)),
			Rotation = 90,
			Parent = card,
		})

		local cluster: Frame = create("Frame", {
			BackgroundTransparency = 1,
			Position = UDim2.fromOffset(14, 18),
			Size = UDim2.fromOffset(64, 60),
			ZIndex = 6,
			Parent = card,
		})
		local mainStar = Ornate.star(cluster, 44, pack.accent, 0, 7)
		mainStar.Position = UDim2.fromScale(0.5, 0.5)
		local offsets = { Vector2.new(-18, -14), Vector2.new(18, -12), Vector2.new(16, 14), Vector2.new(-16, 14) }
		for i = 1, pack.starCount do
			local mini = Ornate.star(cluster, 15, D.GoldBright, 15, 7)
			mini.Position = UDim2.new(0.5, offsets[i].X, 0.5, offsets[i].Y)
		end

		create("TextLabel", {
			BackgroundTransparency = 1,
			Position = UDim2.fromOffset(84, 14),
			Size = UDim2.new(1, -96, 0, 20),
			FontFace = DSF.Title,
			Text = pack.title,
			TextColor3 = D.Title,
			TextSize = 15,
			TextStrokeTransparency = 0.7,
			TextXAlignment = Enum.TextXAlignment.Left,
			ZIndex = 6,
			Parent = card,
		})
		create("TextLabel", {
			BackgroundTransparency = 1,
			Position = UDim2.fromOffset(84, 34),
			Size = UDim2.new(1, -96, 0, 22),
			FontFace = DSF.TitleBold,
			Text = pack.amountText,
			TextColor3 = D.GoldBright,
			TextSize = 18,
			TextXAlignment = Enum.TextXAlignment.Left,
			ZIndex = 6,
			Parent = card,
		})
		create("TextLabel", {
			BackgroundTransparency = 1,
			Position = UDim2.fromOffset(84, 56),
			Size = UDim2.new(1, -96, 0, 26),
			FontFace = DSF.Body,
			Text = pack.line,
			TextColor3 = D.Secondary,
			TextSize = 11,
			TextWrapped = true,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextYAlignment = Enum.TextYAlignment.Top,
			ZIndex = 6,
			Parent = card,
		})
		priceButton(card, "Product", pack.key, Vector2.new(176, 36), UDim2.new(0.5, 0, 1, -10), Vector2.new(0.5, 1), card, 7, nil)
	end
end

-- ============================================================================
-- Rendering
-- ============================================================================

local function render(fetchPrices: boolean?)
	for _, b in buys do
		local priceStr = UIUtil.formatNumber(priceOf(b.kind, b.key, fetchPrices))
		if b.prefix then
			b.button.Text = string.format("%s • %s R$", b.prefix, priceStr)
		else
			b.button.Text = priceStr .. " Robux"
		end
		if b.soonTag then
			local ready = isConfigured(b.kind, b.key)
			local isOwnedPass = b.kind == "Gamepass" and owned(b.key)
			b.soonTag.Visible = (not ready) and (not isOwnedPass)
		end
	end
	for _, pc in passCards do
		local isOwned = owned(pc.key)
		pc.ownedTag.Visible = isOwned
		pc.button.Visible = not isOwned
		Ornate.setHighlight(pc.stroke, isOwned)
	end
	local m = ClientState.GetMonetization()
	local queued = if m then (m.QueuedWeatherCount or 0) else 0
	local maxQ = (Config.Social and Config.Social.MaxQueuedWeatherEvents) or 5
	queueLabel.Text = if queued > 0
		then string.format("File météo serveur : %d/%d en attente", queued, maxQ)
		else "Démarre aussitôt lorsque le ciel est calme."
end

-- ============================================================================
-- Effects + purchase
-- ============================================================================

local function burst(target: GuiObject, color: Color3)
	if Settings.reducedMotion() then
		return
	end
	for i = 1, 18 do
		local s = Ornate.star(target, math.random(12, 20), color, math.random(0, 45), 20)
		s.Position = UDim2.fromScale(0.5, 0.5)
		local a = (i / 18) * math.pi * 2
		local d = math.random(70, 150)
		UIUtil.tween(s, TweenInfo.new(0.8, Enum.EasingStyle.Quint, Enum.EasingDirection.Out), {
			Position = UDim2.new(0.5, math.cos(a) * d, 0.5, math.sin(a) * d),
			Size = UDim2.fromOffset(3, 3),
		})
		task.delay(0.82, function()
			s:Destroy()
		end)
	end
end

local FRIENDLY: { [string]: string } = {
	ERR_PRODUCT_NOT_CONFIGURED = "Bientôt disponible ! Cet article ouvrira au lancement officiel d'Astreia.",
	ERR_ALREADY_OWNED = "Tu possèdes déjà ce passe.",
	ERR_COOLDOWN_ACTIVE = "Patiente un instant avant d'effectuer un autre achat.",
	ERR_RATE_LIMITED = "Doucement, veilleur ! Réessaie dans quelques secondes.",
	ERR_INVALID_PRODUCT = "Cet article n'est pas disponible pour le moment.",
}

local function purchase(b: Buy)
	if purchasing then
		return
	end
	purchasing = true
	local original = b.button.Text
	b.button.Text = "..."
	local response = Net.invoke("RequestPromptPurchase", { kind = b.kind, key = b.key }, 10)
	b.button.Text = original
	purchasing = false
	if not response.ok then
		local code = response.errorCode or ""
		local copy = FRIENDLY[code]
		if copy then
			local kind: UIBus.ToastKind = if code == "ERR_COOLDOWN_ACTIVE" or code == "ERR_RATE_LIMITED" then "Warning" else "Info"
			Toast.show(copy, kind, 4)
		elseif type(response.message) == "string" and response.message ~= "" then
			Toast.show(response.message, "Warning", 4)
		else
			Toast.fromError(response)
		end
	end
end

for _, b in buys do
	UIUtil.bindButton(b.button, function()
		purchase(b)
	end)
end

-- Thank-you burst when a pass becomes owned.
local lastOwned: { [string]: boolean } = {}
local function snapshotOwned()
	for _, pass in PASSES do
		lastOwned[pass.key] = owned(pass.key)
	end
end
snapshotOwned()
ClientState.MonetizationChanged:Connect(function()
	for _, pc in passCards do
		if owned(pc.key) and not lastOwned[pc.key] then
			Audio.PlayStinger("RareDiscovery")
			Toast.show("Merci ! Ton passe est activé.", "Rare", 5)
			burst(pc.frame, pc.accent)
		end
	end
	snapshotOwned()
	render(false)
end)

-- ============================================================================
-- Open / close
-- ============================================================================

local isOpen = false
local blur: BlurEffect? = nil
local function setBlur(on: boolean, instant: boolean?)
	local camera = Workspace.CurrentCamera
	if not camera then
		return
	end
	if not blur or blur.Parent ~= camera then
		blur = create("BlurEffect", { Name = "AstreiaRobuxBlur", Size = 0, Parent = camera })
	end
	local b = blur :: BlurEffect
	if instant then
		b.Size = if on then 10 else 0
	else
		UIUtil.tween(b, Theme.Motion.Normal, { Size = if on then 10 else 0 })
	end
end

local function close(instant: boolean?)
	if not isOpen then
		if instant and screenGui.Enabled then
			screenGui.Enabled = false
			setBlur(false, true)
		end
		return
	end
	isOpen = false
	if instant then
		setBlur(false, true)
		backdrop.BackgroundTransparency = 1
		screenGui.Enabled = false
	else
		Audio.PlayUI("Close")
		setBlur(false)
		UIUtil.tween(backdrop, Theme.Motion.Normal, { BackgroundTransparency = 1 })
		UIUtil.tween(windowScale, Theme.Motion.Normal, { Scale = 0.9 })
		task.delay(0.2, function()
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
	Audio.PlayUI("Open", 1.05)
	render(false)
	screenGui.Enabled = true
	setBlur(true)
	backdrop.BackgroundTransparency = 1
	UIUtil.tween(backdrop, Theme.Motion.Normal, { BackgroundTransparency = 0.45 })
	if Settings.reducedMotion() then
		windowScale.Scale = 1
	else
		windowScale.Scale = 0.88
		UIUtil.tween(windowScale, Theme.Motion.Pop, { Scale = 1 })
	end
	-- Live prices need GetProductInfo: fetch them in the background.
	task.spawn(render, true)
end

UIUtil.bindButton(closeButton, function()
	close(false)
end)
backdrop.Activated:Connect(function()
	close(false)
end)

UIBus.TogglePanel:Connect(function(name)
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
UIBus.OpenPanel:Connect(function(name)
	if name == PANEL_NAME then
		open()
	end
end)
UIBus.PanelStateChanged:Connect(function(name, panelOpen)
	if panelOpen and name ~= PANEL_NAME and isOpen then
		close(true)
	end
end)
UIBus.CloseAllPanels:Connect(function()
	close(true)
end)
UserInputService.InputBegan:Connect(function(input, processed)
	if not processed and isOpen and (input.KeyCode == Enum.KeyCode.Escape or input.KeyCode == Enum.KeyCode.ButtonB) then
		close(false)
	end
end)

-- Meteors across the banner (only while open)
RunService.RenderStepped:Connect(function()
	if not isOpen or Settings.reducedMotion() then
		return
	end
	local t = os.clock()
	for _, m in meteors do
		local p = (t * m.speed + m.phase) % 1
		m.frame.Position = UDim2.fromScale(0.05 + p * 0.75, m.y + p * 1.2)
		m.frame.BackgroundTransparency = if p > 0.8 then (p - 0.8) / 0.2 else 0.2
	end
end)
