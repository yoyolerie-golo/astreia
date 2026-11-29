--!strict
--[[
	ASTREIA - Observatoire des Vœux / Gacha panel (Phase 3)
	Opened by the HUD "Vœux" button or the G key (UIBus "Gacha").

	- x1 (100) and x10 (900) wishes, Stardust balance, pity progress
	  (Epic+ at 50, Legendary+ at 200), the full odds table (silhouettes for
	  undiscovered stars) and the current luck bonus.
	- RequestGachaRoll is invoked with a timeout (Net.invoke): if the server
	  handler is missing or slow, the panel unlocks with a toast instead of
	  hanging. On success the panel closes and GachaReveal plays, then the
	  panel reopens for the next wish.
	All RNG, costs and pity are server-side; this only displays them.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Players = game:GetService("Players")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Types = require(Shared:WaitForChild("Types"))

local Modules = script.Parent:WaitForChild("Modules")
local ClientState = require(Modules:WaitForChild("ClientState"))
local Theme = require(Modules:WaitForChild("Theme"))
local UIUtil = require(Modules:WaitForChild("UIUtil"))
local UIBus = require(Modules:WaitForChild("UIBus"))
local Toast = require(Modules:WaitForChild("Toast"))
local Net = require(Modules:WaitForChild("Net"))
local Panel = require(Modules:WaitForChild("Panel"))
local Widgets = require(Modules:WaitForChild("Widgets"))
local GachaReveal = require(Modules:WaitForChild("GachaReveal"))

local create = UIUtil.create
local Colors = Theme.Colors
local Gacha = Config.Gacha

local localPlayer = Players.LocalPlayer

local ROLL_TIMEOUT = 15
local LEFT_WIDTH = 520
local GREEN = Color3.fromRGB(70, 158, 112)

ClientState.Start()

local panel = Panel.new({
	name = "Gacha",
	title = "Observatoire des Vœux",
	subtitle = "Offre ta poussière d'étoile au firmament et invoque une aura.",
	size = Vector2.new(920, 580),
	accent = Colors.Stardust,
})
local body = panel.body

-- ============================================================================
-- Left column: altar, wish buttons, pity
-- ============================================================================

local left: Frame = create("Frame", {
	Name = "Left",
	BackgroundTransparency = 1,
	Size = UDim2.new(0, LEFT_WIDTH, 1, 0),
	ZIndex = 4,
	Parent = body,
})

-- Altar: rotating rings around a glowing orb.
local altar: Frame = create("Frame", {
	Name = "Altar",
	BackgroundTransparency = 1,
	AnchorPoint = Vector2.new(0.5, 0),
	Position = UDim2.new(0.5, 0, 0, 4),
	Size = UDim2.fromOffset(190, 190),
	ZIndex = 4,
	Parent = left,
})
local rings: { Frame } = {}
for i, ratio in { 1, 0.78, 0.58 } do
	local ringFrame: Frame = create("Frame", {
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(ratio, ratio),
		ZIndex = 4,
		Parent = altar,
	}, {
		UIUtil.corner(UDim.new(1, 0)),
		create("UIStroke", {
			Color = if i == 2 then Colors.Stardust else Colors.Stroke,
			Thickness = Theme.STROKE,
			Transparency = 0.35 + i * 0.12,
		}),
	})
	-- A bead on each ring makes the rotation readable.
	create("Frame", {
		BackgroundColor3 = if i == 2 then Colors.StardustGlow else Colors.Ink,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0),
		Size = UDim2.fromOffset(8, 8),
		ZIndex = 5,
		Parent = ringFrame,
	}, { UIUtil.corner(UDim.new(1, 0)) })
	table.insert(rings, ringFrame)
end
local altarOrb: Frame = create("Frame", {
	BackgroundColor3 = Color3.new(1, 1, 1),
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.fromScale(0.5, 0.5),
	Size = UDim2.fromScale(0.36, 0.36),
	ZIndex = 6,
	Parent = altar,
}, {
	UIUtil.corner(UDim.new(1, 0)),
	create("UIGradient", { Color = ColorSequence.new(Colors.StardustGlow, Color3.fromRGB(196, 150, 255)), Rotation = 45 }),
})
Widgets.sparkle(altarOrb, 0.6, Color3.new(1, 1, 1), 7)
local altarScale = create("UIScale", { Parent = altarOrb })

-- Balance
local balanceRow: Frame = create("Frame", {
	Name = "Balance",
	BackgroundTransparency = 1,
	AnchorPoint = Vector2.new(0.5, 0),
	Position = UDim2.new(0.5, 0, 0, 204),
	Size = UDim2.fromOffset(LEFT_WIDTH, 26),
	ZIndex = 5,
	Parent = left,
}, {
	create("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal,
		HorizontalAlignment = Enum.HorizontalAlignment.Center,
		VerticalAlignment = Enum.VerticalAlignment.Center,
		Padding = UDim.new(0, 8),
		SortOrder = Enum.SortOrder.LayoutOrder,
	}),
})

local function renderBalance(amount: number)
	for _, child in balanceRow:GetChildren() do
		if child:IsA("GuiObject") then
			child:Destroy()
		end
	end
	create("TextLabel", {
		BackgroundTransparency = 1,
		AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromOffset(0, 24),
		FontFace = Theme.Fonts.Body,
		Text = "Ton Stardust :",
		TextColor3 = Colors.InkSoft,
		TextSize = 16,
		LayoutOrder = 1,
		ZIndex = 5,
		Parent = balanceRow,
	})
	local tag = Widgets.stardustTag(balanceRow, amount, 20, 5)
	tag.LayoutOrder = 2
end

-- Wish buttons (green price buttons with the currency on them)
local function wishButton(text: string, cost: number, position: UDim2, extra: string?): TextButton
	local button = Widgets.button({
		text = "",
		color = GREEN,
		size = Vector2.new(236, 74),
		anchor = Vector2.new(0.5, 0),
		position = position,
		parent = left,
		z = 5,
	})
	UIUtil.label({
		Text = text,
		FontFace = Theme.Fonts.Title,
		TextSize = 22,
		TextColor3 = Colors.Ink,
		TextStrokeColor3 = Colors.Shadow,
		TextStrokeTransparency = 0.7,
		TextXAlignment = Enum.TextXAlignment.Center,
		Position = UDim2.fromOffset(0, 8),
		Size = UDim2.new(1, 0, 0, 28),
		ZIndex = 6,
		Parent = button,
	})
	local priceRow: Frame = create("Frame", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(0, 40),
		Size = UDim2.new(1, 0, 0, 24),
		ZIndex = 6,
		Parent = button,
	}, {
		create("UIListLayout", {
			FillDirection = Enum.FillDirection.Horizontal,
			HorizontalAlignment = Enum.HorizontalAlignment.Center,
			VerticalAlignment = Enum.VerticalAlignment.Center,
			Padding = UDim.new(0, 6),
			SortOrder = Enum.SortOrder.LayoutOrder,
		}),
	})
	Widgets.stardustTag(priceRow, cost, 18, 6)
	if extra then
		local bonus = Widgets.chip(button, extra, Colors.StardustGlow, 0, 8)
		bonus.AnchorPoint = Vector2.new(1, 0)
		bonus.Position = UDim2.new(1, 8, 0, -10)
		bonus.BackgroundColor3 = Color3.fromRGB(120, 70, 30)
		bonus.BackgroundTransparency = 0
	end
	return button
end

local singleCost = Gacha.SingleRollCost
local multiCost = Gacha.MultiRollCost
local multiCount = Gacha.MultiRollCount
local discount = math.floor((1 - multiCost / (singleCost * multiCount)) * 100 + 0.5)

local singleButton = wishButton("Vœu ×1", singleCost, UDim2.new(0.5, -124, 0, 244), nil)
local multiButton = wishButton(
	"Vœux ×" .. multiCount,
	multiCost,
	UDim2.new(0.5, 124, 0, 244),
	if discount > 0 then ("-" .. discount .. " %") else nil
)

-- Pity bars
local function pityBar(order: number, y: number, color: Color3): (TextLabel, Frame)
	local label = UIUtil.label({
		Name = "PityLabel" .. order,
		Text = "",
		TextSize = 14,
		TextColor3 = Colors.InkSoft,
		Position = UDim2.fromOffset(30, y),
		Size = UDim2.fromOffset(LEFT_WIDTH - 60, 18),
		ZIndex = 5,
		Parent = left,
	})
	local track: Frame = create("Frame", {
		BackgroundColor3 = Colors.Shadow,
		BackgroundTransparency = 0.3,
		Position = UDim2.fromOffset(30, y + 22),
		Size = UDim2.fromOffset(LEFT_WIDTH - 60, 10),
		ZIndex = 5,
		Parent = left,
	}, { UIUtil.corner(UDim.new(1, 0)) })
	local fill: Frame = create("Frame", {
		BackgroundColor3 = color,
		Size = UDim2.fromScale(0, 1),
		ZIndex = 6,
		Parent = track,
	}, { UIUtil.corner(UDim.new(1, 0)) })
	return label, fill
end

local epicRarity = Config.RaritiesById.Epic
local legendaryRarity = Config.RaritiesById.Legendary
local pityLabel, pityFill = pityBar(1, 372, epicRarity.Color)
local hardPityLabel, hardPityFill = pityBar(2, 414, legendaryRarity.Color)

-- Auto-wish toggle: keeps doing x10 until Legendary+ or not enough Stardust.
local autoMode = false
local autoButton = Widgets.button({
	text = "",
	size = Vector2.new(LEFT_WIDTH - 60, 32),
	anchor = Vector2.new(0.5, 0),
	position = UDim2.new(0.5, 0, 0, 330),
	textSize = 14,
	parent = left,
	z = 5,
})
-- V2: auto-wish is a Gamepass perk (AutoRollGacha).
local function hasAutoRoll(): boolean
	local state = ClientState.GetMonetization()
	if state and state.HasAutoRoll ~= nil then
		return state.HasAutoRoll == true
	end
	local attr = localPlayer:GetAttribute("HasAutoRoll")
	if attr ~= nil then
		return attr == true
	end
	-- V1 server (no monetization at all): keep the feature available.
	return not ReplicatedStorage:WaitForChild("Remotes"):FindFirstChild("GetMonetizationState")
end

local function refreshAutoButton()
	if not hasAutoRoll() then
		autoMode = false
		autoButton.Text = "Vœux en boucle · Gamepass Auto-Roll requis"
		autoButton.BackgroundColor3 = Color3.fromRGB(0, 140, 90)
		return
	end
	autoButton.Text = if autoMode
		then "Vœux en boucle : ACTIVÉS (s'arrête sur Légendaire+)"
		else "Vœux en boucle ×" .. Gacha.MultiRollCount .. " : désactivés"
	autoButton.BackgroundColor3 = if autoMode then Color3.fromRGB(150, 110, 40) else Colors.PanelHover
end
refreshAutoButton()

local luckLabel = UIUtil.label({
	Name = "Luck",
	RichText = true,
	Text = "",
	TextSize = 13,
	TextColor3 = Colors.InkMuted,
	TextXAlignment = Enum.TextXAlignment.Center,
	TextWrapped = true,
	Position = UDim2.fromOffset(0, 452),
	Size = UDim2.fromOffset(LEFT_WIDTH, 34),
	ZIndex = 5,
	Parent = left,
})

-- ============================================================================
-- Right column: odds table
-- ============================================================================

local odds: ScrollingFrame = create("ScrollingFrame", {
	Name = "Odds",
	BackgroundColor3 = Colors.Shadow,
	BackgroundTransparency = 0.6,
	BorderSizePixel = 0,
	AnchorPoint = Vector2.new(1, 0),
	Position = UDim2.fromScale(1, 0),
	Size = UDim2.new(1, -(LEFT_WIDTH + 20), 1, 0),
	CanvasSize = UDim2.fromOffset(0, 0),
	AutomaticCanvasSize = Enum.AutomaticSize.Y,
	ScrollBarThickness = 5,
	ScrollBarImageColor3 = Colors.Stroke,
	ZIndex = 4,
	Parent = body,
}, {
	UIUtil.corner(UDim.new(0, 12)),
	UIUtil.padding(12),
	create("UIListLayout", { Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder }),
})

local function renderOdds(profile: Types.PlayerProfile?)
	for _, child in odds:GetChildren() do
		if child:IsA("GuiObject") then
			child:Destroy()
		end
	end
	UIUtil.label({
		Text = "Chances de base",
		FontFace = Theme.Fonts.BodyBold,
		TextSize = 14,
		TextColor3 = Colors.InkMuted,
		Size = UDim2.new(1, 0, 0, 20),
		LayoutOrder = 0,
		ZIndex = 5,
		Parent = odds,
	})
	-- Rarest first: that is what people scroll for.
	for i = #Config.Stars, 1, -1 do
		local star = Config.Stars[i]
		local rarity = Config.RaritiesById[star.Rarity]
		local discovered = profile ~= nil and profile.UnlockedAuras[star.Id] ~= nil

		local row: Frame = create("Frame", {
			Name = star.Id,
			BackgroundColor3 = Colors.PanelTop,
			BackgroundTransparency = 0.6,
			Size = UDim2.new(1, 0, 0, 40),
			LayoutOrder = #Config.Stars - i + 1,
			ZIndex = 5,
			Parent = odds,
		}, { UIUtil.corner(UDim.new(0, 10)) })
		local orb = Widgets.starOrb(row, star, 28, { silhouette = not discovered, z = 6 })
		orb.Position = UDim2.fromOffset(22, 20)
		UIUtil.label({
			Text = if discovered then star.DisplayName else "???",
			FontFace = Theme.Fonts.BodyBold,
			TextSize = 14,
			TextColor3 = if discovered then Colors.Ink else Colors.InkMuted,
			TextTruncate = Enum.TextTruncate.AtEnd,
			Position = UDim2.fromOffset(44, 3),
			Size = UDim2.new(1, -140, 0, 18),
			ZIndex = 6,
			Parent = row,
		})
		UIUtil.label({
			Text = if rarity then rarity.DisplayName else star.Rarity,
			TextSize = 12,
			TextColor3 = if rarity then rarity.Color else Colors.InkMuted,
			Position = UDim2.fromOffset(44, 20),
			Size = UDim2.new(1, -140, 0, 16),
			ZIndex = 6,
			Parent = row,
		})
		UIUtil.label({
			Text = star.DisplayOdds,
			FontFace = Theme.Fonts.Number,
			TextSize = 14,
			TextColor3 = if rarity then rarity.GlowColor else Colors.Ink,
			TextXAlignment = Enum.TextXAlignment.Right,
			AnchorPoint = Vector2.new(1, 0.5),
			Position = UDim2.new(1, -10, 0.5, 0),
			Size = UDim2.fromOffset(90, 18),
			ZIndex = 6,
			Parent = row,
		})
	end
end

-- ============================================================================
-- Render
-- ============================================================================

local rolling = false

local function fmtMult(value: number): string
	return (string.format("×%.2f", value):gsub("%.?0+$", ""):gsub("%.", ","))
end

local function render()
	local profile = ClientState.GetProfile()
	local stardust = if profile then profile.Stardust else 0
	renderBalance(stardust)

	local pity = if profile then profile.PityCounter else 0
	local hard = if profile then profile.HardPityCounter else 0
	pityLabel.Text = string.format("%s ou mieux garanti dans %d vœu%s", epicRarity.DisplayName, math.max(0, Gacha.PityThreshold - pity), if Gacha.PityThreshold - pity > 1 then "x" else "")
	hardPityLabel.Text = string.format("%s ou mieux garanti dans %d vœu%s", legendaryRarity.DisplayName, math.max(0, Gacha.HardPityThreshold - hard), if Gacha.HardPityThreshold - hard > 1 then "x" else "")
	UIUtil.tween(pityFill, Theme.Motion.Normal, { Size = UDim2.fromScale(math.clamp(pity / Gacha.PityThreshold, 0, 1), 1) })
	UIUtil.tween(hardPityFill, Theme.Motion.Normal, { Size = UDim2.fromScale(math.clamp(hard / Gacha.HardPityThreshold, 0, 1), 1) })

	-- Luck display: weather x equipment (server applies its own exact formula).
	local weather = ClientState.GetWeather()
	local net = localPlayer:GetAttribute("EquippedNet")
	local lantern = localPlayer:GetAttribute("EquippedLantern")
	local equip = Config.GetCombinedEquipmentStats(
		(if type(net) == "string" then net else "StarterNet") :: any,
		(if type(lantern) == "string" then lantern else "StarterLantern") :: any
	)
	local weatherLuck = if weather then weather.LuckMultiplier else 1
	local codexAttr = localPlayer:GetAttribute("CodexLuckMultiplier")
	local codexLuck = if type(codexAttr) == "number" then codexAttr else 1
	local toolAttr = localPlayer:GetAttribute("ToolLuckMultiplier")
	local toolLuck = if type(toolAttr) == "number" then toolAttr else equip.LuckMultiplier
	local money = ClientState.GetMonetization() or {}
	local passLuck = money.GamepassLuckMultiplier or 1
	local friendLuck = money.FriendLuckMultiplier or localPlayer:GetAttribute("FriendLuckMultiplier") or 1
	local extras = ""
	if passLuck > 1.001 then
		extras ..= string.format(' · pass <font color="#FFD680">%s</font>', fmtMult(passLuck))
	end
	if type(friendLuck) == "number" and friendLuck > 1.001 then
		extras ..= string.format(' · amis <font color="#8CC4FF">%s</font>', fmtMult(friendLuck))
	end
	luckLabel.Text = string.format(
		'Chance : météo <font color="#84EEC4">%s</font> · outils <font color="#84EEC4">%s</font> · codex <font color="#84EEC4">%s</font>%s',
		fmtMult(weatherLuck),
		fmtMult(toolLuck),
		fmtMult(codexLuck),
		extras
	)

	Widgets.setEnabled(singleButton, not rolling and stardust >= singleCost)
	Widgets.setEnabled(multiButton, not rolling and stardust >= multiCost)
	renderOdds(profile)
end

-- ============================================================================
-- Roll
-- ============================================================================

local roll: (count: number, cost: number) -> ()
local closingForReveal = false

-- Closing the panel yourself (X, G key) stops the auto-wish loop.
panel.Closed:Connect(function()
	if not closingForReveal and autoMode then
		autoMode = false
		refreshAutoButton()
		Toast.show("Vœux en boucle arrêtés.", "Info", 1.8)
	end
end)

local function bestOrderOf(data: Types.GachaRollData): number
	local best = 0
	for _, outcome in data.results do
		local rarity = Config.RaritiesById[outcome.rarity]
		if rarity then
			best = math.max(best, rarity.Order)
		end
	end
	return best
end

roll = function(count: number, cost: number)
	if rolling then
		return
	end
	local profile = ClientState.GetProfile()
	if profile and profile.Stardust < cost then
		autoMode = false
		refreshAutoButton()
		UIBus.StardustDenied:Fire()
		Toast.show(
			string.format("Il te manque %s Stardust.", UIUtil.formatNumber(cost - profile.Stardust)),
			"Warning"
		)
		return
	end

	rolling = true
	render()
	-- Anticipation while waiting for the server.
	altarScale.Scale = 1.25
	UIUtil.tween(altarScale, Theme.Motion.Pop, { Scale = 1 })

	local response = Net.invoke("RequestGachaRoll", { count = count }, ROLL_TIMEOUT)
	if response.ok and response.data then
		local data = response.data :: Types.GachaRollData
		closingForReveal = true
		panel:Close()
		closingForReveal = false
		GachaReveal.play(data, if autoMode then { autoContinue = 2.6 } else nil)
		rolling = false
		UIBus.OpenPanel:Fire("Gacha")

		if autoMode then
			local profileNow = ClientState.GetProfile()
			local balance = if profileNow then profileNow.Stardust else data.newStardustTotal
			if bestOrderOf(data) >= 5 then
				autoMode = false
				Toast.show("Vœux en boucle arrêtés : Légendaire obtenu !", "Rare")
			elseif balance < multiCost then
				autoMode = false
				Toast.show("Vœux en boucle arrêtés : plus assez de Stardust.", "Info")
			else
				Toast.show("Prochain vœu… ferme l'Observatoire pour arrêter.", "Info", 1.4)
				task.delay(1.5, function()
					if autoMode then
						roll(multiCount, multiCost)
					end
				end)
			end
			refreshAutoButton()
		end
	else
		rolling = false
		autoMode = false
		refreshAutoButton()
		if response.errorCode == "ERR_AUTO_ROLL_LOCKED" then
			Net.invoke("RequestPromptPurchase", { kind = "Gamepass", key = "AutoRollGacha" })
		end
		Toast.fromError(response)
	end
	render()
end

UIUtil.bindButton(singleButton, function()
	roll(1, singleCost)
end)
UIUtil.bindButton(multiButton, function()
	roll(multiCount, multiCost)
end)
UIUtil.bindButton(autoButton, function()
	if not hasAutoRoll() then
		local response = Net.invoke("RequestPromptPurchase", { kind = "Gamepass", key = "AutoRollGacha" })
		if not response.ok then
			Toast.fromError(response)
		end
		return
	end
	autoMode = not autoMode
	refreshAutoButton()
	if autoMode and not rolling then
		roll(multiCount, multiCost)
	end
end)

-- ============================================================================
-- Wiring
-- ============================================================================

ClientState.ProfileChanged:Connect(function()
	if panel:IsOpen() then
		render()
	end
end)
ClientState.WeatherChanged:Connect(function()
	if panel:IsOpen() then
		render()
	end
end)
ClientState.MonetizationChanged:Connect(function()
	refreshAutoButton()
	if panel:IsOpen() then
		render()
	end
end)
panel.Opened:Connect(render)

-- Slow altar rotation while open.
task.spawn(function()
	local speeds = { 12, -20, 32 }
	while true do
		local dt = task.wait()
		if panel:IsOpen() then
			for i, ringFrame in rings do
				ringFrame.Rotation = (ringFrame.Rotation + dt * speeds[i]) % 360
			end
		end
	end
end)
