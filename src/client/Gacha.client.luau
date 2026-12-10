--!strict
--[[
	ASTREIA - Observatoire des Vœux / Gacha panel
	Opened by the HUD "Vœux" button or the G key (UIBus "Gacha").

	- Live 3D featured star altar (StarViewport, default AstreiaHeart) that
	  responds to hovering/clicking discovered stars in the odds table or
	  clicking the altar directly.
	- x1 (100) and x10 (900) wishes, Stardust balance, pity progress
	  (Epic+ at 50, Legendary+ at 200), the full odds table with live 3D
	  mini-viewports (3D silhouettes for undiscovered stars) and luck bonus.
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

local StarViewport = require(script.Parent:WaitForChild("StarViewport"))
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
local Audio = require(Modules:WaitForChild("Audio"))
local Settings = require(Modules:WaitForChild("Settings"))

local create = UIUtil.create
local Colors = Theme.Colors
local DS = Theme.DS
local D = DS.Colors
local Gacha = Config.Gacha

local localPlayer = Players.LocalPlayer

local ROLL_TIMEOUT = 15
local LEFT_WIDTH = 520
local DEFAULT_FEATURED_STAR_ID: Types.StarId = "AstreiaHeart"

-- Secret Stars (Lieu & Météo) are never summonable in the Gacha Observatory.
local function isGachaStar(star: Types.StarConfig): boolean
	return star.SecretCondition == nil
end

local GACHA_STARS: { Types.StarConfig } = {}
for _, star in Config.Stars do
	if isGachaStar(star) then
		table.insert(GACHA_STARS, star)
	end
end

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
-- Left column: live 3D star altar, wish buttons, pity
-- ============================================================================

local left: Frame = create("Frame", {
	Name = "Left",
	BackgroundTransparency = 1,
	Size = UDim2.new(0, LEFT_WIDTH, 1, 0),
	ZIndex = 4,
	Parent = body,
})

-- Altar container with rotating gold astrolabe ring + live 186x186 3D StarViewport
local altarHolder: Frame = create("Frame", {
	Name = "Altar",
	BackgroundTransparency = 1,
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.new(0.5, 0, 0, 92),
	Size = UDim2.fromOffset(186, 186),
	ZIndex = 6,
	Parent = left,
})
local altarScale: UIScale = create("UIScale", { Parent = altarHolder })

-- Soft rarity-tinted backdrop glow behind the 3D star
local altarGlow: Frame = create("Frame", {
	Name = "AltarGlow",
	BackgroundColor3 = D.Gold,
	BackgroundTransparency = 0.84,
	BorderSizePixel = 0,
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.fromScale(0.5, 0.5),
	Size = UDim2.fromOffset(152, 152),
	ZIndex = 5,
	Parent = altarHolder,
}, {
	UIUtil.corner(UDim.new(1, 0)),
})

-- Slowly rotating gold astrolabe ring behind the 3D viewport
local altarRing: Frame = create("Frame", {
	Name = "AltarRing",
	BackgroundTransparency = 1,
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.fromScale(0.5, 0.5),
	Size = UDim2.fromOffset(172, 172),
	ZIndex = 6,
	Parent = altarHolder,
}, {
	UIUtil.corner(UDim.new(1, 0)),
	create("UIStroke", {
		Color = D.Gold,
		Thickness = 1.5,
		Transparency = 0.42,
	}),
})
create("Frame", {
	Name = "AltarInnerRing",
	BackgroundTransparency = 1,
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.fromScale(0.5, 0.5),
	Size = UDim2.fromOffset(138, 138),
	ZIndex = 6,
	Parent = altarRing,
}, {
	UIUtil.corner(UDim.new(1, 0)),
	create("UIStroke", {
		Color = D.Gold,
		Thickness = 1,
		Transparency = 0.68,
	}),
})
for _, offset in {
	UDim2.new(0.5, 0, 0, 0),
	UDim2.new(1, 0, 0.5, 0),
	UDim2.new(0.5, 0, 1, 0),
	UDim2.new(0, 0, 0.5, 0),
} do
	create("Frame", {
		Name = "RingDiamond",
		BackgroundColor3 = D.GoldLight,
		BackgroundTransparency = 0.12,
		BorderSizePixel = 0,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = offset,
		Size = UDim2.fromOffset(6, 6),
		Rotation = 45,
		ZIndex = 6,
		Parent = altarRing,
	})
end

-- Dedicated slot holding the active 3D StarViewport
local altarViewportSlot: Frame = create("Frame", {
	Name = "ViewportSlot",
	BackgroundTransparency = 1,
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.fromScale(0.5, 0.5),
	Size = UDim2.fromScale(1, 1),
	ZIndex = 7,
	Parent = altarHolder,
})

-- Transparent button over the altar so clicking cycles through featured/discovered stars
local altarButton: TextButton = create("TextButton", {
	Name = "AltarHit",
	BackgroundTransparency = 1,
	Text = "",
	AutoButtonColor = false,
	Size = UDim2.fromScale(1, 1),
	ZIndex = 9,
	Parent = altarHolder,
})

-- Preview caption under the 3D altar (star name + rarity)
local altarCaption = UIUtil.label({
	Name = "AltarCaption",
	RichText = true,
	Text = "",
	FontFace = DS.Fonts.BodyBold,
	TextSize = 13,
	TextColor3 = D.Title,
	TextXAlignment = Enum.TextXAlignment.Center,
	AnchorPoint = Vector2.new(0.5, 0),
	Position = UDim2.new(0.5, 0, 0, 184),
	Size = UDim2.fromOffset(LEFT_WIDTH - 40, 18),
	ZIndex = 6,
	Parent = left,
})

local currentAltarStarId: Types.StarId? = nil
local currentAltarViewport: ViewportFrame? = nil
local pinnedStarId: Types.StarId? = nil
local hoveredStarId: Types.StarId? = nil

local function colorToHex(c: Color3): string
	return string.format("#%02X%02X%02X", math.floor(c.R * 255 + 0.5), math.floor(c.G * 255 + 0.5), math.floor(c.B * 255 + 0.5))
end

local function resolveFeaturedStar(starId: Types.StarId?): Types.StarConfig
	if starId then
		local found = Config.StarsById[starId]
		if found and isGachaStar(found) then
			return found
		end
	end
	local defaultStar = Config.StarsById[DEFAULT_FEATURED_STAR_ID]
	if defaultStar and isGachaStar(defaultStar) then
		return defaultStar
	end
	return GACHA_STARS[#GACHA_STARS] or Config.Stars[#Config.Stars]
end

local function setAltarStar(starId: Types.StarId?, animatePop: boolean?)
	local star = resolveFeaturedStar(starId)
	if currentAltarStarId == star.Id and currentAltarViewport and currentAltarViewport.Parent then
		return
	end
	currentAltarStarId = star.Id

	if currentAltarViewport then
		currentAltarViewport:Destroy()
		currentAltarViewport = nil
	end

	local rarity = Config.RaritiesById[star.Rarity]
	local accentColor = if rarity then rarity.Color else D.Gold
	local glowColor = if rarity then rarity.GlowColor else D.GoldLight

	currentAltarViewport = StarViewport.create(altarViewportSlot, star, 186, {
		z = 7,
		anchor = Vector2.new(0.5, 0.5),
		position = UDim2.fromScale(0.5, 0.5),
		showHalo = true,
		showSparkle = true,
		spinSpeed = 0.72,
	})

	UIUtil.tween(altarGlow, Theme.Motion.Normal, { BackgroundColor3 = accentColor })
	altarCaption.Text = string.format(
		'%s  •  <font color="%s">%s</font>',
		star.DisplayName,
		colorToHex(glowColor),
		if rarity then rarity.DisplayName else star.Rarity
	)

	if animatePop then
		altarScale.Scale = 1.06
		UIUtil.tween(altarScale, Theme.Motion.Pop, { Scale = 1 })
	end
end

local function refreshAltarPreview(animatePop: boolean?)
	setAltarStar(hoveredStarId or pinnedStarId or DEFAULT_FEATURED_STAR_ID, animatePop)
end

-- Initialize with the default featured Mythic star (Cœur d'Astreia)
refreshAltarPreview(false)

-- Balance
local balanceRow: Frame = create("Frame", {
	Name = "Balance",
	BackgroundTransparency = 1,
	AnchorPoint = Vector2.new(0.5, 0),
	Position = UDim2.new(0.5, 0, 0, 208),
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

-- Wish buttons (Or Champagne primary CTA with Stardust cost)
local function wishButton(text: string, cost: number, position: UDim2, extra: string?): TextButton
	local button = Widgets.button({
		text = "",
		variant = "primary",
		size = Vector2.new(236, 74),
		anchor = Vector2.new(0.5, 0),
		position = position,
		parent = left,
		z = 5,
	})
	UIUtil.label({
		Text = text,
		FontFace = DS.Fonts.BodyBold,
		TextSize = 21,
		TextColor3 = D.ButtonText,
		TextXAlignment = Enum.TextXAlignment.Center,
		Position = UDim2.fromOffset(0, 9),
		Size = UDim2.new(1, 0, 0, 26),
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
	Widgets.stardustTag(priceRow, cost, 18, 6, D.ButtonText)
	if extra then
		local bonus = Widgets.chip(button, extra, D.Gold, 0, 8)
		bonus.AnchorPoint = Vector2.new(1, 0)
		bonus.Position = UDim2.new(1, 8, 0, -10)
		bonus.BackgroundColor3 = D.SecondaryBg
		bonus.BackgroundTransparency = 0.05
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
	variant = "secondary",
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
		Widgets.setTabActive(autoButton, false)
		autoButton.TextColor3 = D.Gold
		return
	end
	autoButton.Text = if autoMode
		then "Vœux en boucle : ACTIVÉS (s'arrête sur Légendaire+)"
		else "Vœux en boucle ×" .. Gacha.MultiRollCount .. " : désactivés"
	Widgets.setTabActive(autoButton, autoMode)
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
	Position = UDim2.fromOffset(0, 450),
	Size = UDim2.fromOffset(LEFT_WIDTH, 34),
	ZIndex = 5,
	Parent = left,
})

-- ============================================================================
-- Right column: odds table with live 3D mini-viewports & altar preview
-- ============================================================================

local odds: ScrollingFrame = create("ScrollingFrame", {
	Name = "Odds",
	BackgroundColor3 = D.CardBg,
	BackgroundTransparency = 0.35,
	BorderSizePixel = 0,
	AnchorPoint = Vector2.new(1, 0),
	Position = UDim2.fromScale(1, 0),
	Size = UDim2.new(1, -(LEFT_WIDTH + 20), 1, 0),
	CanvasSize = UDim2.fromOffset(0, 0),
	AutomaticCanvasSize = Enum.AutomaticSize.Y,
	ScrollBarThickness = 5,
	ScrollBarImageColor3 = D.Gold,
	ZIndex = 4,
	Parent = body,
}, {
	create("UICorner", { CornerRadius = DS.CardCorner }),
	create("UIStroke", { Color = D.CardStroke, Thickness = 1, Transparency = 0.45 }),
	UIUtil.padding(12),
	create("UIListLayout", { Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder }),
})

type OddsRowRef = {
	starId: Types.StarId,
	button: TextButton,
	stroke: UIStroke,
	discovered: boolean,
}

local oddsRows: { OddsRowRef } = {}
local lastOddsSignature: string? = nil

local function refreshOddsRowHighlights()
	for _, ref in oddsRows do
		local isPinned = ref.discovered and pinnedStarId == ref.starId
		local isHovered = ref.discovered and hoveredStarId == ref.starId
		if isPinned then
			ref.stroke.Color = D.Gold
			ref.stroke.Thickness = 1.5
			ref.stroke.Transparency = 0.08
			ref.button.BackgroundTransparency = 0.22
		elseif isHovered then
			ref.stroke.Color = D.Gold
			ref.stroke.Thickness = 1
			ref.stroke.Transparency = 0.35
			ref.button.BackgroundTransparency = 0.3
		else
			ref.stroke.Color = D.CardStroke
			ref.stroke.Thickness = 1
			ref.stroke.Transparency = 0.72
			ref.button.BackgroundTransparency = 0.45
		end
	end
end

local function computeOddsSignature(profile: Types.PlayerProfile?): string
	local parts: { string } = {}
	for i = 1, #GACHA_STARS do
		local star = GACHA_STARS[i]
		local discovered = profile ~= nil and profile.UnlockedAuras[star.Id] ~= nil
		parts[i] = if discovered then "1" else "0"
	end
	return table.concat(parts)
end

local function renderOdds(profile: Types.PlayerProfile?)
	local signature = computeOddsSignature(profile)
	if signature == lastOddsSignature and #oddsRows > 0 then
		refreshOddsRowHighlights()
		return
	end
	lastOddsSignature = signature
	table.clear(oddsRows)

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
	-- Rarest first (summonable Gacha stars only; Secret Stars excluded).
	for i = #GACHA_STARS, 1, -1 do
		local star = GACHA_STARS[i]
		local rarity = Config.RaritiesById[star.Rarity]
		local discovered = profile ~= nil and profile.UnlockedAuras[star.Id] ~= nil

		local row: TextButton = create("TextButton", {
			Name = star.Id,
			AutoButtonColor = false,
			Text = "",
			BackgroundColor3 = D.SecondaryBg,
			BackgroundTransparency = 0.45,
			Size = UDim2.new(1, 0, 0, 44),
			LayoutOrder = #GACHA_STARS - i + 1,
			ZIndex = 5,
			Parent = odds,
		}, {
			create("UICorner", { CornerRadius = DS.CardCorner }),
		})
		local rowStroke: UIStroke = create("UIStroke", {
			Color = D.CardStroke,
			Thickness = 1,
			Transparency = 0.72,
			ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
			Parent = row,
		})

		-- Live 3D mini star viewport (or 3D silhouette if undiscovered)
		StarViewport.create(row, star, 34, {
			silhouette = not discovered,
			z = 6,
			showHalo = false,
			showSparkle = false,
			anchor = Vector2.new(0.5, 0.5),
			position = UDim2.fromOffset(23, 22),
		})

		UIUtil.label({
			Text = if discovered then star.DisplayName else "???",
			FontFace = Theme.Fonts.BodyBold,
			TextSize = 14,
			TextColor3 = if discovered then Colors.Ink else Colors.InkMuted,
			TextTruncate = Enum.TextTruncate.AtEnd,
			Position = UDim2.fromOffset(48, 5),
			Size = UDim2.new(1, -144, 0, 18),
			ZIndex = 6,
			Parent = row,
		})
		UIUtil.label({
			Text = if rarity then rarity.DisplayName else star.Rarity,
			TextSize = 12,
			TextColor3 = if rarity then rarity.Color else Colors.InkMuted,
			Position = UDim2.fromOffset(48, 22),
			Size = UDim2.new(1, -144, 0, 16),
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

		table.insert(oddsRows, {
			starId = star.Id,
			button = row,
			stroke = rowStroke,
			discovered = discovered,
		})

		if discovered then
			row.MouseEnter:Connect(function()
				hoveredStarId = star.Id
				refreshAltarPreview(false)
				refreshOddsRowHighlights()
			end)
			row.MouseLeave:Connect(function()
				if hoveredStarId == star.Id then
					hoveredStarId = nil
					refreshAltarPreview(false)
					refreshOddsRowHighlights()
				end
			end)
			row.Activated:Connect(function()
				Audio.PlayUI("Click")
				pinnedStarId = if pinnedStarId == star.Id then nil else star.Id
				refreshAltarPreview(true)
				refreshOddsRowHighlights()
			end)
		end
	end

	refreshOddsRowHighlights()
end

-- Clicking the 3D altar cycles through the default star + discovered summonable stars
altarButton.Activated:Connect(function()
	local profile = ClientState.GetProfile()
	local cycleList: { Types.StarId } = { DEFAULT_FEATURED_STAR_ID }
	if profile then
		for i = #GACHA_STARS, 1, -1 do
			local star = GACHA_STARS[i]
			if star.Id ~= DEFAULT_FEATURED_STAR_ID and profile.UnlockedAuras[star.Id] ~= nil then
				table.insert(cycleList, star.Id)
			end
		end
	end
	if #cycleList <= 1 then
		Audio.PlayUI("Click")
		altarScale.Scale = 1.07
		UIUtil.tween(altarScale, Theme.Motion.Pop, { Scale = 1 })
		return
	end
	local currentId = pinnedStarId or currentAltarStarId or DEFAULT_FEATURED_STAR_ID
	local nextIdx = 1
	for idx, id in cycleList do
		if id == currentId then
			nextIdx = (idx % #cycleList) + 1
			break
		end
	end
	local nextId = cycleList[nextIdx]
	pinnedStarId = if nextId == DEFAULT_FEATURED_STAR_ID then nil else nextId
	hoveredStarId = nil
	Audio.PlayUI("Click")
	refreshAltarPreview(true)
	refreshOddsRowHighlights()
end)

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

-- Closing the panel yourself (X, G key) stops the auto-wish loop and clears hover preview.
panel.Closed:Connect(function()
	hoveredStarId = nil
	if not closingForReveal then
		pinnedStarId = nil
		refreshAltarPreview(false)
		if autoMode then
			autoMode = false
			refreshAutoButton()
			Toast.show("Vœux en boucle arrêtés.", "Info", 1.8)
		end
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
	altarScale.Scale = 1.08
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
panel.Opened:Connect(function()
	refreshAltarPreview(false)
	render()
end)

-- Slow astrolabe ring rotation behind the 3D altar while open.
task.spawn(function()
	while true do
		local dt = task.wait()
		if panel:IsOpen() and not Settings.reducedMotion() then
			altarRing.Rotation = (altarRing.Rotation + dt * 10) % 360
		end
	end
end)
