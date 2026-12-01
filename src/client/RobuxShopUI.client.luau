--!strict
--[[
	ASTREIA - Robux shop "CELESTIAL SHOP" (V4, Theme.DS art direction)
	Opened by the gold "Boutique" (R$) side button of the HUD (UIBus "RobuxShop").

	Layout:
	  - 2 x 2 grid of large cards for the four Gamepasses
	    (2X LUCK, VIP, AUTO-ROLL, +50 STORAGE): title on top, big glowing
	    icon in the middle, rounded emerald/gold price button at the bottom
	    ("249 Robux") or "Owned".
	  - Featured banner at the bottom (full width, bright gold border):
	    SUMMON METEOR SHOWER (SERVER EVENT), text on the left, Robux button on
	    the right, server weather queue count, animated meteors.

	Prices come from MarketplaceService:GetProductInfo when the AssetId /
	ProductId is set (fetched in the background); while they are still 0
	(before publishing) Config.PriceRobux is shown, and a purchase attempt
	explains that the item opens at launch (ERR_PRODUCT_NOT_CONFIGURED).
	Purchases always go through RequestPromptPurchase (server prompts and
	grants via ProcessReceipt).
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
local WIN_W, WIN_H = 780, 676
local CARD_W, CARD_H = 345, 222
local CARD_GAP = 16
local GRID_Y = 86
local BANNER_Y = GRID_Y + 2 * CARD_H + CARD_GAP + 18
local BANNER_H = 104
local HERO_KEY = "ServerMeteorShower"

local PASSES = {
	{ key = "DoubleLuck", title = "2X LUCK", line = "Double your luck on every catch and wish.", accent = Color3.fromRGB(140, 236, 170) },
	{ key = "VIPGolden", title = "VIP", line = "Golden title, x1.25 luck, +25 bag slots.", accent = Color3.fromRGB(255, 210, 120) },
	{ key = "AutoRollGacha", title = "AUTO-ROLL", line = "Wishes roll on their own at the Observatory.", accent = Color3.fromRGB(176, 150, 255) },
	{ key = "ExtraStorage50", title = "+50 STORAGE", line = "50 more slots for your finest stars.", accent = Color3.fromRGB(110, 226, 255) },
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

local priceCache: { [string]: number } = {}

-- Live Robux price when the id is configured, else the Config fallback.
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
Ornate.title(window, "CELESTIAL SHOP", 34, 18)
local closeButton = Ornate.closeButton(window)

-- ============================================================================
-- Price buttons (rounded, emerald body with a gold rim)
-- ============================================================================

type Buy = { kind: string, key: string, button: TextButton, card: GuiObject }
local buys: { Buy } = {}
local purchasing = false

local function priceButton(parent: Instance, kind: string, key: string, size: Vector2, position: UDim2, anchor: Vector2, card: GuiObject, z: number): TextButton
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
		TextSize = math.floor(size.Y * 0.44),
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
	table.insert(buys, { kind = kind, key = key, button = button, card = card })
	return button
end

-- ============================================================================
-- 2 x 2 pass grid
-- ============================================================================

local grid: Frame = create("Frame", {
	Name = "Passes",
	BackgroundTransparency = 1,
	AnchorPoint = Vector2.new(0.5, 0),
	Position = UDim2.new(0.5, 0, 0, GRID_Y),
	Size = UDim2.fromOffset(2 * CARD_W + CARD_GAP, 2 * CARD_H + CARD_GAP),
	ZIndex = 4,
	Parent = window,
}, {
	create("UIGridLayout", {
		CellSize = UDim2.fromOffset(CARD_W, CARD_H),
		CellPadding = UDim2.fromOffset(CARD_GAP, CARD_GAP),
		SortOrder = Enum.SortOrder.LayoutOrder,
	}),
})

-- Big glowing icons ---------------------------------------------------------

local function luckIcon(parent: Instance, color: Color3)
	local s = Ornate.star(parent, 64, color, 0, 7)
	s.Position = UDim2.fromScale(0.34, 0.5)
	create("TextLabel", {
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.fromScale(0.5, 0.54),
		Size = UDim2.fromOffset(50, 40),
		FontFace = DSF.TitleBold,
		Text = "x2",
		TextColor3 = D.Title,
		TextSize = 34,
		TextStrokeTransparency = 0.6,
		ZIndex = 8,
		Parent = parent,
	})
end

local function crownIcon(parent: Instance, color: Color3)
	create("Frame", {
		BackgroundColor3 = color,
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.fromScale(0.5, 0.6),
		Size = UDim2.fromOffset(60, 13),
		ZIndex = 7,
		Parent = parent,
	}, { UIUtil.corner(UDim.new(0, 3)) })
	for i, x in { -21, 0, 21 } do
		create("Frame", {
			BackgroundColor3 = color,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.new(0.5, x, 0.5, if i == 2 then -9 else -2),
			Size = UDim2.fromOffset(19, 19),
			Rotation = 45,
			ZIndex = 7,
			Parent = parent,
		})
		create("Frame", {
			BackgroundColor3 = Color3.new(1, 1, 1),
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.new(0.5, x, 0.5, if i == 2 then -23 else -16),
			Size = UDim2.fromOffset(8, 8),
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
		Size = UDim2.fromOffset(58, 58),
		ZIndex = 7,
		Parent = parent,
	}, {
		UIUtil.corner(UDim.new(1, 0)),
		create("UIStroke", { Color = color, Thickness = 6 }, {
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
		Position = UDim2.new(0.5, 23, 0.5, -19),
		Size = UDim2.fromOffset(15, 15),
		Rotation = 20,
		ZIndex = 8,
		Parent = parent,
	})
	local s = Ornate.star(parent, 30, Color3.new(1, 1, 1), 0, 8)
	s.Position = UDim2.fromScale(0.5, 0.5)
end

local function bagIcon(parent: Instance, color: Color3)
	create("Frame", {
		BackgroundColor3 = color:Lerp(D.WindowBottom, 0.4),
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(0.5, 0, 0.5, 7),
		Size = UDim2.fromOffset(62, 52),
		ZIndex = 7,
		Parent = parent,
	}, { UIUtil.corner(UDim.new(0, 16)), create("UIStroke", { Color = color, Thickness = 3 }) })
	create("Frame", {
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 0.5, -16),
		Size = UDim2.fromOffset(28, 18),
		ZIndex = 7,
		Parent = parent,
	}, { UIUtil.corner(UDim.new(1, 0)), create("UIStroke", { Color = color, Thickness = 3 }) })
	create("TextLabel", {
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(0.5, 0, 0.5, 9),
		Size = UDim2.fromOffset(60, 30),
		FontFace = DSF.TitleBold,
		Text = "+50",
		TextColor3 = D.Title,
		TextSize = 24,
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
			Color = ColorSequence.new(Color3.new(1, 1, 1):Lerp(pass.accent, 0.25), Color3.new(1, 1, 1)),
			Rotation = 90,
			Parent = card,
		})
		create("TextLabel", {
			BackgroundTransparency = 1,
			Position = UDim2.fromOffset(0, 12),
			Size = UDim2.new(1, 0, 0, 28),
			FontFace = DSF.Title,
			Text = pass.title,
			TextColor3 = D.Title,
			TextSize = 22,
			TextStrokeTransparency = 0.7,
			ZIndex = 6,
			Parent = card,
		})
		-- Icon with a soft halo behind it
		local iconHolder: Frame = create("Frame", {
			BackgroundTransparency = 1,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.new(0.5, 0, 0, 92),
			Size = UDim2.fromOffset(110, 84),
			ZIndex = 6,
			Parent = card,
		})
		create("Frame", {
			BackgroundColor3 = pass.accent,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.fromOffset(104, 104),
			ZIndex = 6,
			Parent = iconHolder,
		}, {
			UIUtil.corner(UDim.new(1, 0)),
			create("UIGradient", {
				Transparency = NumberSequence.new({
					NumberSequenceKeypoint.new(0, 1),
					NumberSequenceKeypoint.new(0.5, 0.55),
					NumberSequenceKeypoint.new(1, 1),
				}),
			}),
		})
		ICONS[pass.key](iconHolder, pass.accent)
		create("TextLabel", {
			BackgroundTransparency = 1,
			Position = UDim2.fromOffset(16, 136),
			Size = UDim2.new(1, -32, 0, 20),
			FontFace = DSF.Body,
			Text = pass.line,
			TextColor3 = D.Secondary,
			TextSize = 13,
			TextWrapped = true,
			ZIndex = 6,
			Parent = card,
		})
		local button = priceButton(card, "Gamepass", pass.key, Vector2.new(170, 42), UDim2.new(0.5, 0, 1, -12), Vector2.new(0.5, 1), card, 7)
		local ownedTag: TextLabel = create("TextLabel", {
			BackgroundColor3 = D.CloseBg,
			AnchorPoint = Vector2.new(0.5, 1),
			Position = UDim2.new(0.5, 0, 1, -12),
			Size = UDim2.fromOffset(170, 42),
			FontFace = DSF.TitleBold,
			Text = "Owned",
			TextColor3 = D.Claimed,
			TextSize = 19,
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
-- Featured banner: SUMMON METEOR SHOWER (full width, bright gold border)
-- ============================================================================

local banner, bannerStroke = Ornate.card({
	Name = "MeteorBanner",
	Position = UDim2.fromOffset(28, BANNER_Y),
	Size = UDim2.new(1, -56, 0, BANNER_H),
	BackgroundColor3 = Color3.new(1, 1, 1),
	BackgroundTransparency = 0.05,
	ClipsDescendants = true,
	ZIndex = 5,
	Parent = window,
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
	Position = UDim2.fromOffset(24, 14),
	Size = UDim2.new(0.7, 0, 0, 28),
	FontFace = DSF.Title,
	Text = "SUMMON METEOR SHOWER",
	TextColor3 = D.Title,
	TextSize = 24,
	TextStrokeTransparency = 0.7,
	TextXAlignment = Enum.TextXAlignment.Left,
	ZIndex = 7,
	Parent = banner,
})
create("TextLabel", {
	BackgroundTransparency = 1,
	Position = UDim2.fromOffset(24, 42),
	Size = UDim2.new(0.7, 0, 0, 18),
	FontFace = DSF.BodyBold,
	Text = "SERVER EVENT  ·  more stars & luck for everyone  ·  +1 free wish",
	TextColor3 = D.GoldBright,
	TextSize = 13,
	TextXAlignment = Enum.TextXAlignment.Left,
	ZIndex = 7,
	Parent = banner,
})
local queueLabel: TextLabel = create("TextLabel", {
	BackgroundTransparency = 1,
	Position = UDim2.fromOffset(24, 66),
	Size = UDim2.new(0.66, 0, 0, 18),
	FontFace = DSF.Body,
	Text = "",
	TextColor3 = D.Secondary,
	TextSize = 13,
	TextXAlignment = Enum.TextXAlignment.Left,
	ZIndex = 7,
	Parent = banner,
})
priceButton(banner, "Product", HERO_KEY, Vector2.new(180, 52), UDim2.new(1, -22, 0.5, 0), Vector2.new(1, 0.5), banner, 8)

-- ============================================================================
-- Rendering
-- ============================================================================

local function render(fetchPrices: boolean?)
	for _, b in buys do
		b.button.Text = UIUtil.formatNumber(priceOf(b.kind, b.key, fetchPrices)) .. " Robux"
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
		then string.format("Server weather queue: %d/%d waiting", queued, maxQ)
		else "Starts right away when the sky is calm."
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
	UIUtil.tween(windowScale, Theme.Motion.Normal, { Scale = 0.9 })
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
	render(false)
	screenGui.Enabled = true
	setBlur(true)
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
