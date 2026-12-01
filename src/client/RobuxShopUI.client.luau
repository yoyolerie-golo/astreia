--!strict
--[[
	ASTREIA - Robux shop (V4 Phase 3)
	Ornate "BOUTIQUE CÉLESTE" window opened by the gold "Boutique" (R$) side
	button of the HUD (UIBus "RobuxShop").

	  - Hero banner: "DÉCLENCHER UNE PLUIE DE MÉTÉORES" for the whole server,
	    animated falling meteors, server weather queue count, price button.
	  - PASSES PERMANENTS: four clear cards (Chance x2, VIP Gardien Doré,
	    Auto-Roll, Sac +50) with drawn icons, owned state ("Possédé").
	  - BOOSTS & STARDUST: compact cards for the other server weathers and the
	    Stardust pouches.

	Prices come from MarketplaceService:GetProductInfo when the AssetId /
	ProductId is set; while they are still 0 (before publishing) the
	Config.PriceRobux values are shown and a purchase attempt explains that the
	item opens at launch (server answers ERR_PRODUCT_NOT_CONFIGURED).
	Purchases always go through RequestPromptPurchase (server opens the
	Roblox prompt and grants rewards via ProcessReceipt).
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
local O = Ornate.Colors
local F = Ornate.Fonts

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

ClientState.Start()

local PANEL_NAME: UIBus.PanelName = "RobuxShop"
local WIN_W, WIN_H = 920, 704
local PASS_ORDER = { "DoubleLuck", "VIPGolden", "AutoRollGacha", "ExtraStorage50" }
local SMALL_ORDER = { "ServerAuroraBorealis", "ServerBloodMoon", "StardustPouchSmall", "StardustPouchLarge" }
local HERO_KEY = "ServerMeteorShower"

local SHORT: { [string]: { name: string, line: string, accent: Color3 } } = {
	DoubleLuck = { name = "Chance x2", line = "Double ta chance à chaque capture et chaque voeu.", accent = Color3.fromRGB(140, 236, 170) },
	VIPGolden = { name = "VIP Gardien Doré", line = "Titre doré, chance x1,25 et +25 places dans le sac.", accent = Color3.fromRGB(255, 210, 120) },
	AutoRollGacha = { name = "Auto-Roll", line = "Les voeux s'enchaînent tout seuls à l'Observatoire.", accent = Color3.fromRGB(170, 150, 255) },
	ExtraStorage50 = { name = "Sac +50", line = "50 places en plus pour garder tes plus belles étoiles.", accent = Color3.fromRGB(110, 226, 255) },
	ServerAuroraBorealis = { name = "Aurore Boréale", line = "Mutations + au serveur\n1 voeu offert", accent = Color3.fromRGB(110, 236, 210) },
	ServerBloodMoon = { name = "Lune de Sang", line = "Chance x2,5 au serveur\n2 voeux offerts", accent = Color3.fromRGB(255, 90, 110) },
	StardustPouchSmall = { name = "Bourse 1 500", line = "+1 500 Stardust", accent = Color3.fromRGB(255, 214, 128) },
	StardustPouchLarge = { name = "Coffre 5 000", line = "+5 000 Stardust", accent = Color3.fromRGB(255, 190, 90) },
}

-- ============================================================================
-- Catalog + prices
-- ============================================================================

local function passCfg(key: string): any
	return Config.GamepassesByKey and Config.GamepassesByKey[key]
end
local function productCfg(key: string): any
	return Config.DevProductsByKey and Config.DevProductsByKey[key]
end

local priceCache: { [string]: number } = {}

-- Returns the live Robux price, or the Config fallback while IDs are 0.
local function priceOf(kind: string, key: string, fetch: boolean?): (number, boolean)
	local cfg = if kind == "Gamepass" then passCfg(key) else productCfg(key)
	local fallback = if cfg then (cfg.PriceRobux or 0) else 0
	local id = if cfg then (if kind == "Gamepass" then cfg.AssetId else cfg.ProductId) else 0
	if not id or id <= 0 then
		return fallback, false
	end
	local cacheKey = kind .. ":" .. key
	if priceCache[cacheKey] then
		return priceCache[cacheKey], true
	end
	if not fetch then
		return fallback, false
	end
	local ok, info = pcall(function()
		return MarketplaceService:GetProductInfo(id, if kind == "Gamepass" then Enum.InfoType.GamePass else Enum.InfoType.Product)
	end)
	if ok and type(info) == "table" and type(info.PriceInRobux) == "number" then
		priceCache[cacheKey] = info.PriceInRobux
		return info.PriceInRobux, true
	end
	return fallback, false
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
local canvasScale = UIUtil.attachAutoScale(canvas)

local window = Ornate.frame({
	Name = "Window",
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.fromScale(0.5, 0.52),
	Size = UDim2.fromOffset(WIN_W, WIN_H),
	Parent = canvas,
})
local windowScale: UIScale = create("UIScale", { Parent = window })
local function fitScale(): number
	local camera = Workspace.CurrentCamera
	if not camera then
		return 1
	end
	local viewport = camera.ViewportSize
	local scale = canvasScale.Scale
	-- Include the projecting close button and keep both edges inside the viewport.
	return math.min(
		1,
		(viewport.X * 0.5 - 16) / ((WIN_W * 0.5 + 28) * scale),
		(viewport.Y * 0.52 - 16) / ((WIN_H * 0.5 + 28) * scale),
		(viewport.Y * 0.48 - 16) / (WIN_H * 0.5 * scale)
	)
end
Ornate.title(window, "BOUTIQUE CÉLESTE", 40, 16)
local closeButton = Ornate.closeButton(window)

-- ============================================================================
-- Price buttons
-- ============================================================================

type Buy = { kind: string, key: string, button: TextButton, card: GuiObject }
local buys: { Buy } = {}
local purchasing = false

local function priceButton(parent: Instance, kind: string, key: string, size: Vector2, position: UDim2, anchor: Vector2, card: GuiObject): TextButton
	local button = Ornate.goldButton({
		text = "R$ ...",
		size = size,
		position = position,
		anchor = anchor,
		parent = parent,
		textSize = math.floor(size.Y * 0.5),
		z = 8,
	})
	table.insert(buys, { kind = kind, key = key, button = button, card = card })
	return button
end

-- ============================================================================
-- Hero banner: meteor shower
-- ============================================================================

local hero: Frame = create("Frame", {
	Name = "Hero",
	BackgroundColor3 = Color3.new(1, 1, 1),
	ClipsDescendants = true,
	Position = UDim2.fromOffset(30, 92),
	Size = UDim2.new(1, -60, 0, 140),
	ZIndex = 4,
	Parent = window,
}, {
	UIUtil.corner(UDim.new(0, 16)),
	create("UIGradient", {
		Color = ColorSequence.new({
			ColorSequenceKeypoint.new(0, Color3.fromRGB(60, 24, 70)),
			ColorSequenceKeypoint.new(0.55, Color3.fromRGB(110, 40, 70)),
			ColorSequenceKeypoint.new(1, Color3.fromRGB(190, 90, 60)),
		}),
		Rotation = 0,
	}),
})
create("UIStroke", { Color = Color3.fromRGB(255, 170, 110), Thickness = 2, Parent = hero })

local meteors: { { frame: Frame, speed: number, phase: number, y: number } } = {}
for i = 1, 9 do
	local m: Frame = create("Frame", {
		BackgroundColor3 = Color3.fromRGB(255, 200, 140),
		AnchorPoint = Vector2.new(1, 0.5),
		Size = UDim2.fromOffset(math.random(60, 120), 3),
		Rotation = 28,
		ZIndex = 5,
		Parent = hero,
	}, {
		UIUtil.corner(UDim.new(1, 0)),
		create("UIGradient", {
			Transparency = NumberSequence.new({
				NumberSequenceKeypoint.new(0, 1),
				NumberSequenceKeypoint.new(0.85, 0.2),
				NumberSequenceKeypoint.new(1, 0),
			}),
		}),
	})
	table.insert(meteors, { frame = m, speed = 0.18 + math.random() * 0.22, phase = math.random(), y = math.random() * 0.4 - 0.25 })
	local _ = i
end

create("TextLabel", {
	BackgroundTransparency = 1,
	Position = UDim2.fromOffset(28, 18),
	Size = UDim2.new(0.68, 0, 0, 36),
	FontFace = F.Title,
	Text = "DÉCLENCHER UNE PLUIE DE MÉTÉORES",
	TextColor3 = Color3.fromRGB(255, 236, 200),
	TextSize = 30,
	TextXAlignment = Enum.TextXAlignment.Left,
	ZIndex = 6,
	Parent = hero,
}, { create("UIStroke", { Color = O.NightDeep, Thickness = 1.5, Transparency = 0, ApplyStrokeMode = Enum.ApplyStrokeMode.Contextual }) })
create("TextLabel", {
	BackgroundTransparency = 1,
	Position = UDim2.fromOffset(28, 58),
	Size = UDim2.new(0.62, 0, 0, 42),
	FontFace = F.Serif,
	Text = "Une pluie d'étoiles pour TOUT le serveur : plus d'apparitions, plus de chance. Et un voeu offert pour toi.",
	TextColor3 = O.Ink,
	TextSize = 15,
	TextWrapped = true,
	TextXAlignment = Enum.TextXAlignment.Left,
	TextYAlignment = Enum.TextYAlignment.Top,
	ZIndex = 6,
	Parent = hero,
})
local queueLabel: TextLabel = create("TextLabel", {
	BackgroundTransparency = 1,
	Position = UDim2.fromOffset(28, 104),
	Size = UDim2.new(0.6, 0, 0, 20),
	FontFace = F.SerifBold,
	Text = "",
	TextColor3 = Color3.fromRGB(255, 200, 150),
	TextSize = 13,
	TextXAlignment = Enum.TextXAlignment.Left,
	ZIndex = 6,
	Parent = hero,
})
priceButton(hero, "Product", HERO_KEY, Vector2.new(190, 58), UDim2.new(1, -28, 0.5, 0), Vector2.new(1, 0.5), hero)

-- ============================================================================
-- Pass cards
-- ============================================================================

Ornate.heading(window, "PASSES PERMANENTS", 22, 246)

local passRow: Frame = create("Frame", {
	BackgroundTransparency = 1,
	Position = UDim2.fromOffset(30, 282),
	Size = UDim2.new(1, -60, 0, 222),
	ZIndex = 4,
	Parent = window,
}, {
	create("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal,
		HorizontalAlignment = Enum.HorizontalAlignment.Center,
		Padding = UDim.new(0, 16),
		SortOrder = Enum.SortOrder.LayoutOrder,
	}),
})

-- Drawn icons -------------------------------------------------------------

local function luckIcon(parent: Instance, color: Color3)
	local s = Ornate.star(parent, 54, color, 0, 7)
	s.Position = UDim2.fromScale(0.36, 0.5)
	create("TextLabel", {
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.fromScale(0.52, 0.55),
		Size = UDim2.fromOffset(40, 34),
		FontFace = F.Title,
		Text = "x2",
		TextColor3 = O.Ink,
		TextSize = 30,
		ZIndex = 8,
		Parent = parent,
	})
end

local function crownIcon(parent: Instance, color: Color3)
	create("Frame", {
		BackgroundColor3 = color,
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.fromScale(0.5, 0.58),
		Size = UDim2.fromOffset(52, 12),
		ZIndex = 7,
		Parent = parent,
	}, { UIUtil.corner(UDim.new(0, 3)) })
	for i, x in { -18, 0, 18 } do
		create("Frame", {
			BackgroundColor3 = color,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.new(0.5, x, 0.5, if i == 2 then -8 else -2),
			Size = UDim2.fromOffset(16, 16),
			Rotation = 45,
			ZIndex = 7,
			Parent = parent,
		})
		create("Frame", {
			BackgroundColor3 = Color3.new(1, 1, 1),
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.new(0.5, x, 0.5, if i == 2 then -20 else -14),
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
		BackgroundColor3 = color:Lerp(O.NightDeep, 0.35),
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(0.5, 0, 0.5, 6),
		Size = UDim2.fromOffset(54, 46),
		ZIndex = 7,
		Parent = parent,
	}, { UIUtil.corner(UDim.new(0, 14)), create("UIStroke", { Color = color, Thickness = 2.5 }) })
	create("Frame", {
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 0.5, -14),
		Size = UDim2.fromOffset(24, 16),
		ZIndex = 7,
		Parent = parent,
	}, { UIUtil.corner(UDim.new(1, 0)), create("UIStroke", { Color = color, Thickness = 3 }) })
	create("TextLabel", {
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(0.5, 0, 0.5, 8),
		Size = UDim2.fromOffset(54, 30),
		FontFace = F.Title,
		Text = "+50",
		TextColor3 = O.Ink,
		TextSize = 22,
		ZIndex = 8,
		Parent = parent,
	})
end

local ICONS = { DoubleLuck = luckIcon, VIPGolden = crownIcon, AutoRollGacha = loopIcon, ExtraStorage50 = bagIcon }

type PassCard = { key: string, frame: Frame, ownedTag: TextLabel, button: TextButton, stroke: UIStroke }
local passCards: { PassCard } = {}

for order, key in PASS_ORDER do
	local info = SHORT[key]
	local cfg = passCfg(key)
	if cfg and info then
		local card: Frame = create("Frame", {
			Name = key,
			BackgroundColor3 = O.NightSoft,
			BackgroundTransparency = 0.15,
			Size = UDim2.fromOffset(196, 222),
			LayoutOrder = order,
			ZIndex = 5,
			Parent = passRow,
		}, {
			UIUtil.corner(UDim.new(0, 16)),
			create("UIGradient", {
				Color = ColorSequence.new(info.accent:Lerp(O.NightSoft, 0.7), O.NightDeep),
				Rotation = 90,
			}),
		})
		local stroke: UIStroke = create("UIStroke", { Color = info.accent, Thickness = 2, Transparency = 0.2, Parent = card })
		local iconHolder: Frame = create("Frame", {
			BackgroundTransparency = 1,
			AnchorPoint = Vector2.new(0.5, 0),
			Position = UDim2.new(0.5, 0, 0, 12),
			Size = UDim2.fromOffset(90, 76),
			ZIndex = 6,
			Parent = card,
		})
		-- soft glow
		create("Frame", {
			BackgroundColor3 = info.accent,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.fromOffset(84, 84),
			ZIndex = 6,
			Parent = iconHolder,
		}, {
			UIUtil.corner(UDim.new(1, 0)),
			create("UIGradient", { Transparency = NumberSequence.new(0.55, 1) }),
		})
		ICONS[key](iconHolder, info.accent)
		create("TextLabel", {
			BackgroundTransparency = 1,
			Position = UDim2.fromOffset(8, 92),
			Size = UDim2.new(1, -16, 0, 24),
			FontFace = F.Title,
			Text = info.name,
			TextColor3 = O.Ink,
			TextSize = 20,
			ZIndex = 6,
			Parent = card,
		})
		create("TextLabel", {
			BackgroundTransparency = 1,
			Position = UDim2.fromOffset(12, 118),
			Size = UDim2.new(1, -24, 0, 44),
			FontFace = F.Serif,
			Text = info.line,
			TextColor3 = O.InkSoft,
			TextSize = 13,
			TextWrapped = true,
			ZIndex = 6,
			Parent = card,
		})
		local button = priceButton(card, "Gamepass", key, Vector2.new(150, 42), UDim2.new(0.5, 0, 1, -12), Vector2.new(0.5, 1), card)
		button.TextSize = 24
		local ownedTag: TextLabel = create("TextLabel", {
			BackgroundColor3 = O.Success,
			AnchorPoint = Vector2.new(0.5, 1),
			Position = UDim2.new(0.5, 0, 1, -16),
			Size = UDim2.fromOffset(130, 34),
			FontFace = F.Title,
			Text = "Possédé",
			TextColor3 = Color3.fromRGB(20, 60, 36),
			TextSize = 18,
			Visible = false,
			ZIndex = 8,
			Parent = card,
		}, { UIUtil.corner(UDim.new(1, 0)) })
		table.insert(passCards, { key = key, frame = card, ownedTag = ownedTag, button = button, stroke = stroke })
	end
end

-- ============================================================================
-- Small cards: other weathers + Stardust
-- ============================================================================

Ornate.heading(window, "BOOSTS DU SERVEUR & STARDUST", 20, 516)

local smallRow: Frame = create("Frame", {
	BackgroundTransparency = 1,
	Position = UDim2.fromOffset(30, 552),
	Size = UDim2.new(1, -60, 0, 128),
	ZIndex = 4,
	Parent = window,
}, {
	create("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal,
		HorizontalAlignment = Enum.HorizontalAlignment.Center,
		Padding = UDim.new(0, 12),
		SortOrder = Enum.SortOrder.LayoutOrder,
	}),
})
for order, key in SMALL_ORDER do
	local info = SHORT[key]
	if productCfg(key) and info then
		local card: Frame = create("Frame", {
			Name = key,
			BackgroundColor3 = O.NightSoft,
			BackgroundTransparency = 0.15,
			Size = UDim2.fromOffset(202, 128),
			LayoutOrder = order,
			ZIndex = 5,
			Parent = smallRow,
		}, {
			UIUtil.corner(UDim.new(0, 14)),
			create("UIStroke", { Color = info.accent, Thickness = 1.5, Transparency = 0.25 }),
		})
		create("TextLabel", {
			BackgroundTransparency = 1,
			Position = UDim2.fromOffset(10, 8),
			Size = UDim2.new(1, -20, 0, 28),
			FontFace = F.Title,
			Text = info.name,
			TextColor3 = O.GoldBright,
			TextSize = 22,
			TextXAlignment = Enum.TextXAlignment.Left,
			ZIndex = 6,
			Parent = card,
		})
		create("TextLabel", {
			BackgroundTransparency = 1,
			Position = UDim2.fromOffset(10, 40),
			Size = UDim2.new(1, -20, 0, 34),
			FontFace = F.Serif,
			Text = info.line,
			TextColor3 = O.InkSoft,
			TextSize = 14,
			TextWrapped = true,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextYAlignment = Enum.TextYAlignment.Top,
			ZIndex = 6,
			Parent = card,
		})
		priceButton(card, "Product", key, Vector2.new(126, 36), UDim2.new(0.5, 0, 1, -10), Vector2.new(0.5, 1), card)
	end
end

-- ============================================================================
-- Rendering
-- ============================================================================

local function render(fetchPrices: boolean?)
	for _, b in buys do
		local price = priceOf(b.kind, b.key, fetchPrices)
		b.button.Text = "R$ " .. UIUtil.formatNumber(price)
	end
	for _, pc in passCards do
		local isOwned = owned(pc.key)
		pc.ownedTag.Visible = isOwned
		pc.button.Visible = not isOwned
		pc.stroke.Transparency = if isOwned then 0 else 0.2
		pc.stroke.Thickness = if isOwned then 3 else 2
	end
	local m = ClientState.GetMonetization()
	local queued = if m then (m.QueuedWeatherCount or 0) else 0
	local maxQ = (Config.Social and Config.Social.MaxQueuedWeatherEvents) or 5
	queueLabel.Text = if queued > 0
		then string.format("File météo du serveur : %d/%d événement(s) en attente", queued, maxQ)
		else "Démarre tout de suite si le ciel est calme."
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
	ERR_PRODUCT_NOT_CONFIGURED = "Cet article sera disponible au lancement officiel d'Astreia !",
	ERR_ALREADY_OWNED = "Tu possèdes déjà ce passe.",
	ERR_WEATHER_QUEUE_FULL = "Le ciel est déjà bien chargé : réessaie dans quelques minutes.",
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
		local copy = FRIENDLY[response.errorCode or ""]
		if copy then
			Toast.show(copy, "Info", 4)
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
	for _, key in PASS_ORDER do
		lastOwned[key] = owned(key)
	end
end
snapshotOwned()
ClientState.MonetizationChanged:Connect(function()
	for _, pc in passCards do
		if owned(pc.key) and not lastOwned[pc.key] then
			Audio.PlayStinger("RareDiscovery")
			Toast.show("Merci ! " .. (SHORT[pc.key] and SHORT[pc.key].name or pc.key) .. " est activé.", "Rare", 5)
			burst(pc.frame, SHORT[pc.key].accent)
		end
	end
	snapshotOwned()
	render(false)
end)

-- Stardust pouches: the server answers with a ProfileUpdated; sparkle the HUD.
ClientState.ProfileChanged:Connect(function(_, reason)
	if screenGui.Enabled and (reason == "DevProduct" or reason == "PurchaseStardust" or reason == "ProcessReceipt") then
		UIBus.FlyToHud:Fire("Stardust", window.AbsolutePosition + window.AbsoluteSize / 2, O.GoldBright)
	end
end)

-- ============================================================================
-- Open / close
-- ============================================================================

local isOpen = false
local blur: BlurEffect? = nil
local function resizeWindow()
	if isOpen then
		windowScale.Scale = fitScale()
	end
end
canvasScale:GetPropertyChangedSignal("Scale"):Connect(resizeWindow)
canvas:GetPropertyChangedSignal("AbsoluteSize"):Connect(resizeWindow)
local function setBlur(on: boolean)
	local camera = Workspace.CurrentCamera
	if not camera then
		return
	end
	if not blur or blur.Parent ~= camera then
		blur = create("BlurEffect", { Name = "AstreiaRobuxBlur", Size = 0, Parent = camera })
	end
	UIUtil.tween(blur :: BlurEffect, Theme.Motion.Normal, { Size = if on then 10 else 0 })
end

local function close()
	if not isOpen then
		return
	end
	isOpen = false
	Audio.PlayUI("Close")
	setBlur(false)
	UIUtil.tween(backdrop, Theme.Motion.Normal, { BackgroundTransparency = 1 })
	UIUtil.tween(windowScale, Theme.Motion.Normal, { Scale = fitScale() * 0.9 })
	task.delay(0.2, function()
		if not isOpen then
			screenGui.Enabled = false
		end
	end)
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
	render()
	screenGui.Enabled = true
	setBlur(true)
	UIUtil.tween(backdrop, Theme.Motion.Normal, { BackgroundTransparency = 0.45 })
	local scale = fitScale()
	if Settings.reducedMotion() then
		windowScale.Scale = scale
	else
		windowScale.Scale = scale * 0.86
		UIUtil.tween(windowScale, Theme.Motion.Pop, { Scale = scale })
		for i, pc in passCards do
			local s = pc.frame:FindFirstChildOfClass("UIScale") or create("UIScale", { Parent = pc.frame })
			s.Scale = 0.7
			task.delay(0.08 * i, function()
				UIUtil.tween(s, Theme.Motion.Pop, { Scale = 1 })
			end)
		end
	end
	-- Live prices need a network call (GetProductInfo): fetch them in the background.
	task.spawn(render, true)
end

UIUtil.bindButton(closeButton, close)
backdrop.Activated:Connect(close)

UIBus.TogglePanel:Connect(function(name)
	if name == PANEL_NAME then
		if isOpen then
			close()
		else
			open()
		end
	elseif isOpen then
		close()
	end
end)
UIBus.OpenPanel:Connect(function(name)
	if name == PANEL_NAME then
		open()
	end
end)
UIBus.PanelStateChanged:Connect(function(name, panelOpen)
	if panelOpen and name ~= PANEL_NAME and isOpen then
		close()
	end
end)
UIBus.CloseAllPanels:Connect(close)
UserInputService.InputBegan:Connect(function(input, processed)
	if not processed and isOpen and (input.KeyCode == Enum.KeyCode.Escape or input.KeyCode == Enum.KeyCode.ButtonB) then
		close()
	end
end)

-- Meteor animation (only while visible)
RunService.RenderStepped:Connect(function()
	if not isOpen or Settings.reducedMotion() then
		return
	end
	local t = os.clock()
	for _, m in meteors do
		local p = (t * m.speed + m.phase) % 1
		m.frame.Position = UDim2.fromScale(0.15 + p * 1.0, m.y + p * 0.9)
		m.frame.BackgroundTransparency = if p > 0.85 then (p - 0.85) / 0.15 else 0
	end
end)
