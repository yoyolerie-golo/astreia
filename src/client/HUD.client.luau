--!strict
--[[
	ASTREIA - Main HUD (Phase 1)

	Layout (reference 1280x720, scaled by one UIScale):
	  ┌──────────────────────────────────────────────────────────┐
	  │ [✦ Stardust]          [ Weather card ]                   │
	  │                       [ ··N··|··E·· compass ]            │
	  │                         (toasts stack here)       [Sac  ]│
	  │                                                   [Index]│
	  │                                                   [ ♪   ]│
	  └──────────────────────────────────────────────────────────┘
	Bottom-left (thumbstick) and bottom-right (jump) stay clear for mobile.

	Reads everything from ClientState; buttons and hotkeys only fire UIBus
	intents, so Inventory/Index panels (Phase 3) can plug in later.

	Hotkeys: I = Inventaire, C = Constellations (Index), G = Vœux (Gacha), B = Atelier, F = Forge, M = musique on/off.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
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

local create = UIUtil.create
local Colors = Theme.Colors

local localPlayer = Players.LocalPlayer
local playerGui = localPlayer:WaitForChild("PlayerGui")

local isTouchOnly = UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled

-- ============================================================================
-- Root
-- ============================================================================

local screenGui = create("ScreenGui", {
	Name = "AstreiaHUD",
	ResetOnSpawn = false,
	IgnoreGuiInset = false,
	DisplayOrder = 10,
	ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
	Parent = playerGui,
})

local canvas: Frame = create("Frame", {
	Name = "Canvas",
	BackgroundTransparency = 1,
	Parent = screenGui,
})
UIUtil.attachAutoScale(canvas)

-- Small helpers for drawn (image-free) icons -------------------------------

local function dot(parent: Instance, center: Vector2, size: number, color: Color3, z: number?): Frame
	return create("Frame", {
		BackgroundColor3 = color,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromOffset(center.X, center.Y),
		Size = UDim2.fromOffset(size, size),
		ZIndex = z or 3,
		Parent = parent,
	}, { UIUtil.corner(UDim.new(1, 0)) })
end

local function line(parent: Instance, a: Vector2, b: Vector2, thickness: number, color: Color3, z: number?): Frame
	local delta = b - a
	local mid = (a + b) / 2
	return create("Frame", {
		BackgroundColor3 = color,
		BorderSizePixel = 0,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromOffset(mid.X, mid.Y),
		Size = UDim2.fromOffset(delta.Magnitude, thickness),
		Rotation = math.deg(math.atan2(delta.Y, delta.X)),
		ZIndex = z or 2,
		Parent = parent,
	}, { UIUtil.corner(UDim.new(1, 0)) })
end

-- Four-point sparkle made of two crossed slim diamonds.
local function sparkle(parent: Instance, center: Vector2, size: number, color: Color3, z: number?): Frame
	local holder = create("Frame", {
		Name = "Sparkle",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromOffset(center.X, center.Y),
		Size = UDim2.fromOffset(size, size),
		ZIndex = z or 4,
		Parent = parent,
	})
	for _, rotation in { 0, 90 } do
		create("Frame", {
			BackgroundColor3 = color,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.new(1, 0, 0, math.max(2, size * 0.16)),
			Rotation = rotation,
			ZIndex = z or 4,
			Parent = holder,
		}, { UIUtil.corner(UDim.new(1, 0)) })
	end
	return holder
end

local function keyChip(parent: Instance, key: string, position: UDim2)
	if isTouchOnly then
		return
	end
	create("TextLabel", {
		Name = "KeyChip",
		BackgroundColor3 = Colors.Panel,
		BackgroundTransparency = 0.1,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = position,
		Size = UDim2.fromOffset(20, 20),
		FontFace = Theme.Fonts.BodyBold,
		Text = key,
		TextColor3 = Colors.InkSoft,
		TextSize = 13,
		ZIndex = 8,
		Parent = parent,
	}, { UIUtil.corner(UDim.new(0, 6)), UIUtil.stroke(Colors.StrokeSoft, 0.2) })
end

-- ============================================================================
-- 1. Stardust counter (top-left)
-- ============================================================================

local STARDUST_SIZE = Vector2.new(236, 60)

local stardustWrapper, stardustFace = UIUtil.glassPanel({
	Name = "Stardust",
	Position = UDim2.fromOffset(Theme.EDGE_MARGIN, Theme.EDGE_MARGIN),
	Size = UDim2.fromOffset(STARDUST_SIZE.X, STARDUST_SIZE.Y),
	Parent = canvas,
})

local stardustOrb: Frame = create("Frame", {
	Name = "Orb",
	BackgroundColor3 = Color3.new(1, 1, 1),
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.fromOffset(32, STARDUST_SIZE.Y / 2),
	Size = UDim2.fromOffset(38, 38),
	ZIndex = 3,
	Parent = stardustFace,
}, {
	UIUtil.corner(UDim.new(1, 0)),
	create("UIGradient", {
		Color = ColorSequence.new(Colors.StardustGlow, Colors.Stardust),
		Rotation = 45,
	}),
	create("UIStroke", { Color = Colors.StardustGlow, Thickness = Theme.STROKE, Transparency = 0.3 }),
})
local stardustSparkle = sparkle(stardustOrb, Vector2.new(19, 19), 22, Color3.new(1, 1, 1), 4)
local orbScale = create("UIScale", { Parent = stardustOrb })

UIUtil.label({
	Name = "Caption",
	Text = "STARDUST",
	FontFace = Theme.Fonts.BodyBold,
	TextSize = 12,
	TextColor3 = Colors.InkMuted,
	Position = UDim2.fromOffset(60, 9),
	Size = UDim2.new(1, -72, 0, 14),
	ZIndex = 3,
	Parent = stardustFace,
})

local stardustAmount: TextLabel = UIUtil.label({
	Name = "StardustAmount",
	Text = "Chargement…",
	FontFace = Theme.Fonts.Number,
	TextSize = 26,
	TextColor3 = Colors.Stardust,
	Position = UDim2.fromOffset(60, 22),
	Size = UDim2.new(1, -72, 0, 30),
	ZIndex = 3,
	Parent = stardustFace,
})

-- Count-up animation through a NumberValue.
local displayedStardust = create("NumberValue", { Value = 0 }) :: NumberValue
local stardustKnown = false
local lastStardust = 0

displayedStardust.Changed:Connect(function(value: number)
	stardustAmount.Text = UIUtil.formatNumber(value)
end)

local function spawnStardustPopup(delta: number)
	local positive = delta > 0
	local popup = UIUtil.label({
		Name = "Popup",
		Text = (if positive then "+" else "-") .. UIUtil.formatCompact(math.abs(delta)),
		FontFace = Theme.Fonts.Number,
		TextSize = 22,
		TextColor3 = if positive then Colors.StardustGlow else Colors.InkSoft,
		TextStrokeColor3 = Colors.Shadow,
		TextStrokeTransparency = 0.4,
		TextXAlignment = Enum.TextXAlignment.Left,
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.fromOffset(Theme.EDGE_MARGIN + STARDUST_SIZE.X + 10, Theme.EDGE_MARGIN + STARDUST_SIZE.Y / 2),
		Size = UDim2.fromOffset(140, 26),
		ZIndex = 10,
		Parent = canvas,
	})
	local rise = UIUtil.tween(popup, TweenInfo.new(1.1, Enum.EasingStyle.Quint, Enum.EasingDirection.Out), {
		Position = popup.Position + UDim2.fromOffset(6, if positive then -22 else 22),
	})
	task.delay(0.55, function()
		UIUtil.tween(popup, TweenInfo.new(0.55), { TextTransparency = 1, TextStrokeTransparency = 1 })
	end)
	rise.Completed:Once(function()
		task.wait(0.1)
		popup:Destroy()
	end)
end

local function setStardust(value: number, animate: boolean)
	if not stardustKnown or not animate then
		stardustKnown = true
		lastStardust = value
		displayedStardust.Value = value
		stardustAmount.Text = UIUtil.formatNumber(value)
		return
	end

	local delta = value - lastStardust
	lastStardust = value
	if delta == 0 then
		return
	end

	-- Bigger gains count up a bit longer (capped), small ones snap quickly.
	local duration = math.clamp(0.35 + math.log10(math.abs(delta) + 1) * 0.25, 0.35, 1.4)
	UIUtil.tween(displayedStardust, TweenInfo.new(duration, Enum.EasingStyle.Quart, Enum.EasingDirection.Out), {
		Value = value,
	})
	spawnStardustPopup(delta)

	if delta > 0 then
		orbScale.Scale = 1.25
		UIUtil.tween(orbScale, Theme.Motion.Pop, { Scale = 1 })
		stardustSparkle.Rotation = 0
		UIUtil.tween(stardustSparkle, TweenInfo.new(0.6, Enum.EasingStyle.Back), { Rotation = 90 })
		Audio.PlayUI("Gain", 1 + math.clamp(math.log10(delta + 1) * 0.08, 0, 0.3))
	end
end

-- Red shake when the server refuses for lack of Stardust.
local shaking = false
UIBus.StardustDenied:Connect(function()
	if shaking then
		return
	end
	shaking = true
	Audio.PlayUI("Denied")
	local base = UDim2.fromOffset(Theme.EDGE_MARGIN, Theme.EDGE_MARGIN)
	stardustAmount.TextColor3 = Colors.Danger
	for _, offset in { 8, -7, 5, -3, 0 } do
		UIUtil.tween(stardustWrapper, TweenInfo.new(0.05), { Position = base + UDim2.fromOffset(offset, 0) }).Completed:Wait()
	end
	UIUtil.tween(stardustAmount, TweenInfo.new(0.5), { TextColor3 = Colors.Stardust })
	shaking = false
end)

-- Slow idle twinkle on the orb sparkle.
task.spawn(function()
	while stardustSparkle.Parent do
		UIUtil.tween(stardustSparkle, TweenInfo.new(1.6, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut), {
			Size = UDim2.fromOffset(16, 16),
		}).Completed:Wait()
		UIUtil.tween(stardustSparkle, TweenInfo.new(1.6, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut), {
			Size = UDim2.fromOffset(22, 22),
		}).Completed:Wait()
	end
end)

-- ============================================================================
-- 2. Weather card (top-centre)
-- ============================================================================

local WEATHER_SIZE = Vector2.new(380, 64)

local weatherWrapper, weatherFace = UIUtil.glassPanel({
	Name = "Weather",
	AnchorPoint = Vector2.new(0.5, 0),
	Position = UDim2.new(0.5, 0, 0, Theme.EDGE_MARGIN),
	Size = UDim2.fromOffset(WEATHER_SIZE.X, WEATHER_SIZE.Y),
	Parent = canvas,
})
local weatherStroke = weatherFace:FindFirstChildOfClass("UIStroke") :: UIStroke

-- Invisible button over the card: click/tap toggles the description tooltip.
local weatherButton: TextButton = create("TextButton", {
	Name = "Hit",
	BackgroundTransparency = 1,
	Text = "",
	Size = UDim2.fromScale(1, 1),
	ZIndex = 9,
	Parent = weatherWrapper,
})

local weatherOrb: Frame = create("Frame", {
	Name = "Orb",
	BackgroundColor3 = Color3.new(1, 1, 1),
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.fromOffset(34, WEATHER_SIZE.Y / 2),
	Size = UDim2.fromOffset(42, 42),
	ZIndex = 3,
	Parent = weatherFace,
}, {
	UIUtil.corner(UDim.new(1, 0)),
	create("UIStroke", { Color = Colors.Ink, Thickness = Theme.STROKE, Transparency = 0.6 }),
})
local weatherOrbGradient: UIGradient = create("UIGradient", {
	Color = ColorSequence.new(Colors.PanelTop, Colors.Panel),
	Rotation = 0,
	Parent = weatherOrb,
})
-- Crescent cut-out: a panel-coloured disc offset over the orb.
local weatherCrescent: Frame = create("Frame", {
	Name = "Crescent",
	BackgroundColor3 = Colors.PanelBottom,
	BackgroundTransparency = 0.15,
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.fromScale(0.72, 0.36),
	Size = UDim2.fromScale(0.62, 0.62),
	ZIndex = 4,
	Parent = weatherOrb,
}, { UIUtil.corner(UDim.new(1, 0)) })

local weatherCaption: TextLabel = UIUtil.label({
	Name = "Caption",
	Text = "CIEL D'ASTREIA",
	FontFace = Theme.Fonts.BodyBold,
	TextSize = 12,
	TextColor3 = Colors.InkMuted,
	Position = UDim2.fromOffset(66, 10),
	Size = UDim2.fromOffset(190, 14),
	ZIndex = 3,
	Parent = weatherFace,
})

local goldenHourStroke: UIStroke = create("UIStroke", {
	Name = "Stroke",
	Color = Theme.DS.Colors.Gold,
	Thickness = 1,
	Transparency = 0.25,
	ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
})

local goldenHourBadge: TextLabel = create("TextLabel", {
	Name = "GoldenHourBadge",
	BackgroundColor3 = Theme.DS.Colors.GoldBright,
	BackgroundTransparency = 0.80,
	Position = UDim2.fromOffset(66, 6),
	AutomaticSize = Enum.AutomaticSize.X,
	Size = UDim2.fromOffset(0, 17),
	FontFace = Theme.DS.Fonts.BodyBold,
	Text = "",
	TextColor3 = Theme.DS.Colors.GoldBright,
	TextSize = 10,
	Visible = false,
	ZIndex = 4,
	Parent = weatherFace,
}, {
	UIUtil.corner(UDim.new(1, 0)),
	UIUtil.padding(0, 7),
	goldenHourStroke,
})

local function updateGoldenHour()
	local active = Workspace:GetAttribute("GoldenHourActive") == true
	if active then
		local multAttr = Workspace:GetAttribute("GoldenHourStardustMultiplier")
		local multNum = if type(multAttr) == "number" and multAttr > 0 then multAttr else 2
		local multStr = (string.format("%.1f", multNum):gsub("%.0$", ""):gsub("%.", ","))
		goldenHourBadge.Text = string.format("HEURE DORÉE • x%s STARDUST", multStr)
		goldenHourBadge.BackgroundColor3 = Theme.DS.Colors.GoldBright
		goldenHourBadge.BackgroundTransparency = 0.80
		goldenHourBadge.TextColor3 = Theme.DS.Colors.GoldBright
		goldenHourStroke.Color = Theme.DS.Colors.Gold
		goldenHourStroke.Transparency = 0.25
		goldenHourBadge.Visible = true
		weatherCaption.Visible = false
		return
	end

	local nextAt = Workspace:GetAttribute("GoldenHourNextAt")
	if type(nextAt) == "number" then
		local nowSec = ClientState.Now()
		local remaining = nextAt - nowSec
		if remaining > 0 and remaining < 15 * 60 then
			local mins = math.max(1, math.ceil(remaining / 60))
			goldenHourBadge.Text = string.format("Heure Dorée dans %d min", mins)
			goldenHourBadge.BackgroundColor3 = Theme.DS.Colors.WindowBg
			goldenHourBadge.BackgroundTransparency = 0.45
			goldenHourBadge.TextColor3 = Theme.DS.Colors.Gold
			goldenHourStroke.Color = Theme.DS.Colors.GoldDark
			goldenHourStroke.Transparency = 0.55
			goldenHourBadge.Visible = true
			weatherCaption.Visible = false
			return
		end
	end

	goldenHourBadge.Visible = false
	weatherCaption.Visible = true
end

Workspace:GetAttributeChangedSignal("GoldenHourActive"):Connect(updateGoldenHour)
Workspace:GetAttributeChangedSignal("GoldenHourNextAt"):Connect(updateGoldenHour)
Workspace:GetAttributeChangedSignal("GoldenHourStardustMultiplier"):Connect(updateGoldenHour)
updateGoldenHour()

local weatherName: TextLabel = UIUtil.label({
	Name = "WeatherName",
	Text = "Lecture du ciel…",
	FontFace = Theme.Fonts.Title,
	TextSize = 22,
	TextColor3 = Colors.Ink,
	Position = UDim2.fromOffset(66, 24),
	Size = UDim2.fromOffset(200, 30),
	TextTruncate = Enum.TextTruncate.AtEnd,
	ZIndex = 3,
	Parent = weatherFace,
})

local weatherTimer: TextLabel = UIUtil.label({
	Name = "WeatherTimer",
	Text = "",
	FontFace = Theme.Fonts.Number,
	TextSize = 18,
	TextColor3 = Colors.InkSoft,
	TextXAlignment = Enum.TextXAlignment.Right,
	AnchorPoint = Vector2.new(1, 0),
	Position = UDim2.new(1, -14, 0, 8),
	Size = UDim2.fromOffset(90, 22),
	ZIndex = 3,
	Parent = weatherFace,
})

local luckBadge: TextLabel = create("TextLabel", {
	Name = "LuckBadge",
	BackgroundColor3 = Colors.Luck,
	BackgroundTransparency = 0.82,
	AnchorPoint = Vector2.new(1, 1),
	Position = UDim2.new(1, -12, 1, -9),
	Size = UDim2.fromOffset(100, 22),
	FontFace = Theme.Fonts.BodyBold,
	Text = "",
	TextColor3 = Colors.Luck,
	TextSize = 14,
	Visible = false,
	ZIndex = 3,
	Parent = weatherFace,
}, { UIUtil.corner(UDim.new(1, 0)), UIUtil.stroke(Colors.Luck, 0.5) })

-- Tooltip (description + multipliers)
local tooltipWrapper, tooltipFace = UIUtil.glassPanel({
	Name = "WeatherTooltip",
	AnchorPoint = Vector2.new(0.5, 0),
	Position = UDim2.new(0.5, 0, 0, Theme.EDGE_MARGIN + WEATHER_SIZE.Y + 72),
	Size = UDim2.fromOffset(WEATHER_SIZE.X, 92),
	Visible = false,
	Parent = canvas,
})
tooltipWrapper.ZIndex = 20
local tooltipText: TextLabel = UIUtil.label({
	Name = "WeatherDescription",
	Text = "",
	TextSize = 16,
	TextColor3 = Colors.InkSoft,
	TextWrapped = true,
	TextYAlignment = Enum.TextYAlignment.Top,
	Position = UDim2.fromOffset(14, 10),
	Size = UDim2.new(1, -28, 0, 44),
	ZIndex = 21,
	Parent = tooltipFace,
})
local tooltipStats: TextLabel = UIUtil.label({
	Name = "WeatherStats",
	Text = "",
	RichText = true,
	FontFace = Theme.Fonts.BodyBold,
	TextSize = 14,
	TextColor3 = Colors.Ink,
	Position = UDim2.new(0, 14, 1, -30),
	Size = UDim2.new(1, -28, 0, 20),
	ZIndex = 21,
	Parent = tooltipFace,
})

local function setTooltipVisible(visible: boolean)
	if tooltipWrapper.Visible == visible then
		return
	end
	tooltipWrapper.Visible = visible
	if visible then
		local s = tooltipWrapper:FindFirstChildOfClass("UIScale") or create("UIScale", { Parent = tooltipWrapper })
		s.Scale = 0.92
		UIUtil.tween(s, Theme.Motion.Pop, { Scale = 1 })
	end
end

weatherButton.MouseEnter:Connect(function()
	setTooltipVisible(true)
end)
weatherButton.MouseLeave:Connect(function()
	setTooltipVisible(false)
end)
weatherButton.Activated:Connect(function()
	Audio.PlayUI("Click")
	setTooltipVisible(not tooltipWrapper.Visible)
end)

local currentWeather: Types.WeatherState? = nil

local function lighten(color: Color3, amount: number): Color3
	return color:Lerp(Color3.new(1, 1, 1), amount)
end

local function fmtMult(value: number): string
	return (string.format("×%.2f", value):gsub("%.?0+$", ""):gsub("%.", ","))
end

-- Big centred banner announcing a weather transition.
local function playWeatherBanner(cfg: Types.WeatherConfig)
	local banner = create("Frame", {
		Name = "WeatherBanner",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.3),
		Size = UDim2.fromOffset(700, 110),
		ZIndex = 30,
		Parent = canvas,
	})
	local title = UIUtil.label({
		Text = cfg.DisplayName,
		FontFace = Theme.Fonts.Title,
		TextSize = 54,
		TextColor3 = lighten(cfg.AtmosphereColor, 0.55),
		TextStrokeColor3 = Colors.Shadow,
		TextStrokeTransparency = 0.5,
		TextXAlignment = Enum.TextXAlignment.Center,
		TextTransparency = 1,
		Size = UDim2.new(1, 0, 0, 64),
		ZIndex = 31,
		Parent = banner,
	})
	local subtitle = UIUtil.label({
		Text = cfg.Description,
		TextSize = 18,
		TextColor3 = Colors.InkSoft,
		TextXAlignment = Enum.TextXAlignment.Center,
		TextWrapped = true,
		TextTransparency = 1,
		Position = UDim2.fromOffset(0, 66),
		Size = UDim2.new(1, 0, 0, 44),
		ZIndex = 31,
		Parent = banner,
	})
	local s = create("UIScale", { Scale = 0.9, Parent = banner })

	UIUtil.tween(s, TweenInfo.new(4.5, Enum.EasingStyle.Sine, Enum.EasingDirection.Out), { Scale = 1.04 })
	UIUtil.tween(title, TweenInfo.new(0.9, Enum.EasingStyle.Sine), { TextTransparency = 0, TextStrokeTransparency = 0.5 })
	task.delay(0.35, function()
		UIUtil.tween(subtitle, TweenInfo.new(0.9, Enum.EasingStyle.Sine), { TextTransparency = 0.1 })
	end)
	task.delay(3.4, function()
		UIUtil.tween(title, TweenInfo.new(1.1, Enum.EasingStyle.Sine), { TextTransparency = 1, TextStrokeTransparency = 1 })
		UIUtil.tween(subtitle, TweenInfo.new(1.1, Enum.EasingStyle.Sine), { TextTransparency = 1 })
		task.wait(1.2)
		banner:Destroy()
	end)
end

local function applyWeather(state: Types.WeatherState, isInitial: boolean)
	currentWeather = state
	local cfg = Config.WeathersById[state.WeatherId]
	if not cfg then
		weatherName.Text = tostring(state.WeatherId)
		return
	end

	weatherName.Text = cfg.DisplayName
	tooltipText.Text = cfg.Description
	tooltipStats.Text = string.format(
		'<font color="#84EEC4">Chance %s</font>   ·   Apparitions %s   ·   Mutations %s',
		fmtMult(state.LuckMultiplier),
		fmtMult(state.SpawnRateMultiplier),
		fmtMult(state.MutationMultiplier)
	)

	local luckBoosted = state.LuckMultiplier > 1.001
	luckBadge.Visible = luckBoosted
	luckBadge.Text = "Chance " .. fmtMult(state.LuckMultiplier)

	local tint = cfg.AtmosphereColor
	local info = if isInitial then TweenInfo.new(0) else Theme.Motion.Slow
	weatherOrbGradient.Color = ColorSequence.new(lighten(tint, 0.45), tint)
	weatherCrescent.Visible = state.WeatherId == "TwilightCalm" or state.WeatherId == "BloodMoon"
	UIUtil.tween(weatherStroke, info, { Color = lighten(tint, 0.35) })
	UIUtil.tween(weatherCaption, info, { TextColor3 = lighten(tint, 0.3) })

	if not isInitial then
		local s = weatherWrapper:FindFirstChildOfClass("UIScale") or create("UIScale", { Parent = weatherWrapper })
		s.Scale = 1.12
		UIUtil.tween(s, Theme.Motion.Pop, { Scale = 1 })
		playWeatherBanner(cfg)
	end
end

ClientState.WeatherChanged:Connect(applyWeather)

-- Slow shimmer on the weather orb.
RunService.RenderStepped:Connect(function(dt: number)
	weatherOrbGradient.Rotation = (weatherOrbGradient.Rotation + dt * 18) % 360
end)

-- ============================================================================
-- 3. Compass strip (under the weather card)
-- ============================================================================

local COMPASS_SIZE = Vector2.new(380, 30)
local COMPASS_SPAN = 180 -- degrees visible across the strip
local CARDINALS: { [number]: string } = { [0] = "N", [45] = "NE", [90] = "E", [135] = "SE", [180] = "S", [225] = "SO", [270] = "O", [315] = "NO" }

local compassWrapper, compassFace = UIUtil.glassPanel({
	Name = "Compass",
	AnchorPoint = Vector2.new(0.5, 0),
	Position = UDim2.new(0.5, 0, 0, Theme.EDGE_MARGIN + WEATHER_SIZE.Y + 10),
	Size = UDim2.fromOffset(COMPASS_SIZE.X, COMPASS_SIZE.Y),
	Parent = canvas,
})
compassFace.ClipsDescendants = true

-- Edge fade so ticks dissolve instead of being cut.
local compassTrack: Frame = create("Frame", {
	Name = "Track",
	BackgroundTransparency = 1,
	Size = UDim2.fromScale(1, 1),
	ZIndex = 2,
	Parent = compassFace,
})

type CompassTick = { angle: number, gui: GuiObject }
local ticks: { CompassTick } = {}

for angle = 0, 345, 15 do
	local label = CARDINALS[angle]
	local gui: GuiObject
	if label then
		gui = UIUtil.label({
			Text = label,
			FontFace = Theme.Fonts.Title,
			TextSize = if #label == 1 then 18 else 13,
			TextColor3 = if angle == 0 then Colors.Stardust else Colors.Ink,
			TextXAlignment = Enum.TextXAlignment.Center,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Size = UDim2.fromOffset(30, 20),
			ZIndex = 3,
			Parent = compassTrack,
		})
	else
		gui = create("Frame", {
			BackgroundColor3 = Colors.InkMuted,
			BorderSizePixel = 0,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Size = UDim2.fromOffset(2, 8),
			ZIndex = 3,
			Parent = compassTrack,
		}, { UIUtil.corner(UDim.new(1, 0)) })
	end
	table.insert(ticks, { angle = angle, gui = gui })
end

-- Island markers (round dots, never rotated: ClipsDescendants ignores rotation).
type IslandMarker = { config: Types.IslandConfig, dot: Frame }
local islandMarkers: { IslandMarker } = {}
local ISLAND_TINTS: { [string]: Color3 } = {
	SanctuaryIsle = Color3.fromRGB(255, 204, 148),
	WhisperingAtoll = Color3.fromRGB(118, 222, 214),
	CelestialSpire = Color3.fromRGB(200, 160, 255),
}
for _, island in Config.Islands do
	local marker = create("Frame", {
		Name = island.Id,
		BackgroundColor3 = ISLAND_TINTS[island.Id] or Colors.Info,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.82),
		Size = UDim2.fromOffset(8, 8),
		ZIndex = 4,
		Parent = compassTrack,
	}, { UIUtil.corner(UDim.new(1, 0)), UIUtil.stroke(Colors.Shadow, 0.4) })
	table.insert(islandMarkers, { config = island, dot = marker })
end

-- Centre needle
create("Frame", {
	Name = "Needle",
	BackgroundColor3 = Colors.Stardust,
	AnchorPoint = Vector2.new(0.5, 0),
	Position = UDim2.fromScale(0.5, 0),
	Size = UDim2.fromOffset(2, 7),
	ZIndex = 5,
	Parent = compassFace,
}, { UIUtil.corner(UDim.new(1, 0)) })

for _, side in { 0, 1 } do
	create("Frame", {
		Name = "Fade",
		BackgroundColor3 = Colors.PanelBottom,
		BorderSizePixel = 0,
		AnchorPoint = Vector2.new(side, 0),
		Position = UDim2.fromScale(side, 0),
		Size = UDim2.new(0, 56, 1, 0),
		ZIndex = 6,
		Parent = compassFace,
	}, {
		create("UIGradient", {
			Transparency = NumberSequence.new(0, 1),
			Rotation = if side == 0 then 0 else 180,
		}),
	})
end

-- Location line under the compass ("Vers Flèche Céleste · 182 m").
local locationLabel: TextLabel = UIUtil.label({
	Name = "LocationLabel",
	Text = "",
	TextSize = 14,
	TextColor3 = Colors.InkSoft,
	TextStrokeColor3 = Colors.Shadow,
	TextStrokeTransparency = 0.6,
	TextXAlignment = Enum.TextXAlignment.Center,
	AnchorPoint = Vector2.new(0.5, 0),
	Position = UDim2.new(0.5, 0, 0, Theme.EDGE_MARGIN + WEATHER_SIZE.Y + 10 + COMPASS_SIZE.Y + 4),
	Size = UDim2.fromOffset(COMPASS_SIZE.X, 18),
	Parent = canvas,
})

local function wrapDelta(angle: number): number
	return ((angle + 540) % 360) - 180
end

local function bearing(from: Vector3, to: Vector3): number
	local d = to - from
	return math.deg(math.atan2(d.X, -d.Z)) % 360
end

local locationAccumulator = 0
RunService.RenderStepped:Connect(function(dt: number)
	local camera = Workspace.CurrentCamera
	if not camera then
		return
	end
	local look = camera.CFrame.LookVector
	local heading = math.deg(math.atan2(look.X, -look.Z)) % 360

	for _, entry in ticks do
		local delta = wrapDelta(entry.angle - heading)
		entry.gui.Visible = math.abs(delta) <= COMPASS_SPAN / 2
		entry.gui.Position = UDim2.fromScale(0.5 + delta / COMPASS_SPAN, 0.5)
	end

	local character = localPlayer.Character
	local root = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
	local origin = if root then root.Position else camera.CFrame.Position

	for _, marker in islandMarkers do
		local delta = wrapDelta(bearing(origin, marker.config.Center) - heading)
		local flat = Vector3.new(marker.config.Center.X - origin.X, 0, marker.config.Center.Z - origin.Z)
		local inside = flat.Magnitude <= marker.config.Radius
		marker.dot.Visible = not inside and math.abs(delta) <= COMPASS_SPAN / 2
		marker.dot.Position = UDim2.fromScale(0.5 + delta / COMPASS_SPAN, 0.82)
	end

	-- Text line only needs ~4 Hz.
	locationAccumulator += dt
	if locationAccumulator < 0.25 then
		return
	end
	locationAccumulator = 0

	local nearest: Types.IslandConfig? = nil
	local nearestDistance = math.huge
	for _, island in Config.Islands do
		local flat = Vector3.new(island.Center.X - origin.X, 0, island.Center.Z - origin.Z)
		local edgeDistance = flat.Magnitude - island.Radius
		if edgeDistance < nearestDistance then
			nearestDistance = edgeDistance
			nearest = island
		end
	end
	if nearest then
		if nearestDistance <= 0 then
			locationLabel.Text = nearest.DisplayName
			locationLabel.TextColor3 = ISLAND_TINTS[nearest.Id] or Colors.InkSoft
		else
			locationLabel.Text = string.format("Vers %s · %d m", nearest.DisplayName, math.floor(nearestDistance))
			locationLabel.TextColor3 = Colors.InkSoft
		end
	end
end)

-- Weather countdown (4 Hz is plenty) + Golden Hour micro-indicator tick (~1 Hz).
task.spawn(function()
	local ghTick = 0
	while screenGui.Parent do
		local state = currentWeather
		if state then
			local remaining = state.EndsAt - ClientState.Now()
			if remaining > 0 then
				weatherTimer.Text = UIUtil.formatClock(remaining)
				weatherTimer.TextColor3 = if remaining <= 10 then Colors.Warning else Colors.InkSoft
			else
				weatherTimer.Text = "bientôt…"
				weatherTimer.TextColor3 = Colors.InkMuted
			end
		end
		ghTick += 1
		if ghTick >= 4 then
			ghTick = 0
			updateGoldenHour()
		end
		task.wait(0.25)
	end
end)

-- ============================================================================
-- 4. Side menu buttons (right-centre, clear of the mobile jump button)
-- ============================================================================

local SIDE_BUTTON = 56
local SIDE_GAP = 6

local sideMenu: Frame = create("Frame", {
	Name = "SideMenu",
	BackgroundTransparency = 1,
	AnchorPoint = Vector2.new(1, 0.5),
	Position = UDim2.new(1, -Theme.EDGE_MARGIN, 0.5, 0),
	Size = UDim2.fromOffset(SIDE_BUTTON, SIDE_BUTTON * 8 + SIDE_GAP * 7),
	Parent = canvas,
}, {
	create("UIListLayout", {
		SortOrder = Enum.SortOrder.LayoutOrder,
		Padding = UDim.new(0, SIDE_GAP),
		HorizontalAlignment = Enum.HorizontalAlignment.Center,
	}),
})

type SideButton = {
	button: TextButton,
	face: Frame,
	stroke: UIStroke,
	badge: TextLabel,
	icon: Frame,
	defaultStrokeColor: Color3?,
}

local function makeSideButton(name: string, caption: string, order: number, key: string?): SideButton
	local button: TextButton = create("TextButton", {
		Name = name,
		BackgroundTransparency = 1,
		Text = "",
		AutoButtonColor = false,
		Size = UDim2.fromOffset(SIDE_BUTTON, SIDE_BUTTON),
		LayoutOrder = order,
		Parent = sideMenu,
	})

	local _, face = UIUtil.glassPanel({
		Size = UDim2.fromScale(1, 1),
		Parent = button,
	})
	local stroke = face:FindFirstChildOfClass("UIStroke") :: UIStroke

	local icon: Frame = create("Frame", {
		Name = "Icon",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 3),
		Size = UDim2.fromOffset(40, 36),
		ZIndex = 3,
		Parent = face,
	}, {
		create("UIScale", { Scale = 0.76 }),
	})

	UIUtil.label({
		Name = "Caption",
		Text = caption,
		FontFace = Theme.Fonts.BodyBold,
		TextSize = 10,
		TextColor3 = Colors.InkSoft,
		TextXAlignment = Enum.TextXAlignment.Center,
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -3),
		Size = UDim2.new(1, -4, 0, 13),
		ZIndex = 3,
		Parent = face,
	})

	local badge: TextLabel = create("TextLabel", {
		Name = "Badge",
		BackgroundColor3 = Colors.Panel,
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, 6, 0, -6),
		AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromOffset(0, 20),
		FontFace = Theme.Fonts.BodyBold,
		Text = "",
		TextColor3 = Colors.Ink,
		TextSize = 12,
		Visible = false,
		ZIndex = 8,
		Parent = button,
	}, { UIUtil.corner(UDim.new(1, 0)), UIUtil.stroke(Colors.Stroke, 0.2), UIUtil.padding(0, 6) })

	if key then
		keyChip(button, key, UDim2.new(0, 2, 0, 2))
	end

	return { button = button, face = face, stroke = stroke, badge = badge, icon = icon }
end

-- Inventory: star bag
local inventoryButton = makeSideButton("InventoryButton", "Sac", 1, "I")
do
	local icon = inventoryButton.icon
	create("Frame", {
		Name = "Handle",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.fromOffset(20, 1),
		Size = UDim2.fromOffset(16, 14),
		ZIndex = 3,
		Parent = icon,
	}, { UIUtil.corner(UDim.new(0.5, 0)), create("UIStroke", { Color = Colors.Stardust, Thickness = 3 }) })
	create("Frame", {
		Name = "Body",
		BackgroundColor3 = Colors.Stardust,
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.fromOffset(20, 36),
		Size = UDim2.fromOffset(32, 26),
		ZIndex = 4,
		Parent = icon,
	}, {
		UIUtil.corner(UDim.new(0, 9)),
		create("UIGradient", { Color = ColorSequence.new(Colors.StardustGlow, Colors.Stardust), Rotation = 90 }),
	})
	sparkle(icon, Vector2.new(20, 23), 12, Colors.PanelBottom, 5)
end

-- Index: little constellation
local indexButton = makeSideButton("IndexButton", "Index", 2, "C")
do
	local icon = indexButton.icon
	local points = { Vector2.new(5, 28), Vector2.new(15, 10), Vector2.new(28, 18), Vector2.new(36, 4) }
	for i = 1, #points - 1 do
		line(icon, points[i], points[i + 1], 2, Colors.InkSoft, 3)
	end
	for i, p in points do
		dot(icon, p, if i == 3 then 9 else 7, if i == 3 then Colors.Stardust else Colors.Ink, 4)
	end
end

-- Gacha (Observatoire des Vœux): a shooting star
local gachaButton = makeSideButton("GachaButton", "Vœux", 3, "G")
do
	local icon = gachaButton.icon
	line(icon, Vector2.new(4, 32), Vector2.new(24, 14), 3, Colors.InkSoft, 3)
	line(icon, Vector2.new(10, 34), Vector2.new(25, 20), 2, Colors.InkMuted, 3)
	sparkle(icon, Vector2.new(27, 11), 22, Colors.Stardust, 5)
	dot(icon, Vector2.new(27, 11), 7, Colors.StardustGlow, 6)
end

-- Atelier (shop): a little net
local shopButton = makeSideButton("ShopButton", "Atelier", 4, "B")
do
	local icon = shopButton.icon
	create("Frame", {
		Name = "Hoop",
		BackgroundColor3 = Colors.Luck,
		BackgroundTransparency = 0.75,
		Position = UDim2.fromOffset(6, 2),
		Size = UDim2.fromOffset(22, 22),
		ZIndex = 4,
		Parent = icon,
	}, { UIUtil.corner(UDim.new(1, 0)), create("UIStroke", { Color = Colors.Luck, Thickness = 3 }) })
	line(icon, Vector2.new(25, 23), Vector2.new(36, 34), 4, Color3.fromRGB(196, 150, 110), 4)
	sparkle(icon, Vector2.new(17, 13), 10, Colors.StardustGlow, 5)
end

-- Star Forge (V5): glowing crucible / anvil + ascending star
local forgeButton = makeSideButton("ForgeButton", "Forge", 5, "F")
do
	local icon = forgeButton.icon
	-- Anvil base & pedestal
	create("Frame", {
		Name = "Base",
		BackgroundColor3 = Color3.fromRGB(162, 184, 224),
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.fromOffset(20, 34),
		Size = UDim2.fromOffset(24, 5),
		ZIndex = 4,
		Parent = icon,
	}, { UIUtil.corner(UDim.new(0, 2)) })
	create("Frame", {
		Name = "Stem",
		BackgroundColor3 = Color3.fromRGB(132, 154, 198),
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.fromOffset(20, 29),
		Size = UDim2.fromOffset(12, 6),
		ZIndex = 3,
		Parent = icon,
	})
	create("Frame", {
		Name = "AnvilTop",
		BackgroundColor3 = Colors.Stardust,
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.fromOffset(20, 24),
		Size = UDim2.fromOffset(30, 8),
		ZIndex = 4,
		Parent = icon,
	}, {
		UIUtil.corner(UDim.new(0, 4)),
		create("UIGradient", { Color = ColorSequence.new(Colors.StardustGlow, Colors.Stardust), Rotation = 90 }),
	})
	-- Forged star rising from the anvil
	sparkle(icon, Vector2.new(20, 10), 18, Colors.Luck, 5)
	dot(icon, Vector2.new(20, 10), 5, Color3.new(1, 1, 1), 6)
end

-- Leaderboards: a little trophy
local rankButton = makeSideButton("RankButton", "Rangs", 6, "L")
do
	local icon = rankButton.icon
	create("Frame", {
		Name = "Cup",
		BackgroundColor3 = Colors.Stardust,
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.fromOffset(20, 2),
		Size = UDim2.fromOffset(20, 16),
		ZIndex = 4,
		Parent = icon,
	}, { UIUtil.corner(UDim.new(0, 6)) })
	for side = -1, 1, 2 do
		create("Frame", {
			Name = "Handle",
			BackgroundTransparency = 1,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromOffset(20 + side * 11, 9),
			Size = UDim2.fromOffset(8, 10),
			ZIndex = 4,
			Parent = icon,
		}, { UIUtil.corner(UDim.new(1, 0)), create("UIStroke", { Color = Colors.Stardust, Thickness = 2 }) })
	end
	line(icon, Vector2.new(20, 18), Vector2.new(20, 25), 4, Colors.StardustGlow, 4)
	create("Frame", {
		Name = "Base",
		BackgroundColor3 = Colors.StardustGlow,
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.fromOffset(20, 25),
		Size = UDim2.fromOffset(16, 5),
		ZIndex = 4,
		Parent = icon,
	}, { UIUtil.corner(UDim.new(0, 2)) })
end

-- Music toggle: an eighth note
local musicButton = makeSideButton("MusicButton", "Musique", 7, "M")
local musicSlash: Frame
do
	local icon = musicButton.icon
	dot(icon, Vector2.new(14, 28), 13, Colors.Ink, 4)
	line(icon, Vector2.new(19.5, 27), Vector2.new(19.5, 5), 3, Colors.Ink, 4)
	line(icon, Vector2.new(19.5, 6), Vector2.new(29, 13), 3, Colors.Ink, 4)
	musicSlash = line(icon, Vector2.new(4, 34), Vector2.new(36, 2), 3, Colors.Danger, 6)
	musicSlash.Visible = false
end

-- V4: Robux shop (RobuxShopUI.client), gold "R$" coin on top of the menu
local robuxButton = makeSideButton("RobuxButton", "Boutique", 0, nil)
do
	local coin: TextLabel = create("TextLabel", {
		BackgroundColor3 = Colors.Stardust,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(34, 34),
		FontFace = Theme.Fonts.Title,
		Text = "R$",
		TextColor3 = Colors.InkOnLight,
		TextSize = 15,
		ZIndex = 4,
		Parent = robuxButton.icon,
	}, { UIUtil.corner(UDim.new(1, 0)), create("UIStroke", { Color = Colors.StardustGlow, Thickness = 2 }) })
	local _ = coin
	robuxButton.defaultStrokeColor = Colors.Stardust
	robuxButton.stroke.Color = Colors.Stardust
	robuxButton.stroke.Transparency = 0.15
end

local function setButtonActive(entry: SideButton, active: boolean)
	local idleColor = entry.defaultStrokeColor or Colors.Stroke
	local idleTrans = if entry.defaultStrokeColor then 0.15 else 0.35
	UIUtil.tween(entry.stroke, Theme.Motion.Normal, {
		Color = if active then Colors.Stardust else idleColor,
		Transparency = if active then 0 else idleTrans,
	})
end

local activePanel: UIBus.PanelName? = nil

local function toggleMenuPanel(target: UIBus.PanelName)
	if UIBus.IsFocused() then
		return
	end
	if activePanel ~= nil and activePanel ~= target then
		UIBus.CloseAllPanels:Fire()
	end
	UIBus.TogglePanel:Fire(target)
end

UIUtil.bindButton(inventoryButton.button, function()
	toggleMenuPanel("Inventory")
end)
UIUtil.bindButton(indexButton.button, function()
	toggleMenuPanel("Index")
end)
UIUtil.bindButton(gachaButton.button, function()
	toggleMenuPanel("Gacha")
end)
UIUtil.bindButton(shopButton.button, function()
	toggleMenuPanel("Shop")
end)
UIUtil.bindButton(forgeButton.button, function()
	toggleMenuPanel("Forge")
end)
UIUtil.bindButton(rankButton.button, function()
	toggleMenuPanel("Leaderboards")
end)
UIUtil.bindButton(robuxButton.button, function()
	toggleMenuPanel("RobuxShop")
end)
UIUtil.bindButton(musicButton.button, function()
	Audio.ToggleMusicMuted()
end)

Audio.MusicMutedChanged:Connect(function(muted: boolean)
	musicSlash.Visible = muted
	Toast.show(if muted then "Musique coupée" else "Musique activée", "Info", 1.6)
end)

UIBus.PanelStateChanged:Connect(function(panel: UIBus.PanelName, isOpen: boolean)
	if isOpen then
		activePanel = panel
	elseif activePanel == panel then
		activePanel = nil
	end

	if panel == "Inventory" then
		setButtonActive(inventoryButton, isOpen)
	elseif panel == "Index" then
		setButtonActive(indexButton, isOpen)
	elseif panel == "Gacha" then
		setButtonActive(gachaButton, isOpen)
	elseif panel == "Shop" then
		setButtonActive(shopButton, isOpen)
	elseif panel == "Forge" then
		setButtonActive(forgeButton, isOpen)
	elseif panel == "Leaderboards" then
		setButtonActive(rankButton, isOpen)
	elseif panel == "RobuxShop" then
		setButtonActive(robuxButton, isOpen)
	end
end)

-- Hotkeys
UserInputService.InputBegan:Connect(function(input: InputObject, gameProcessed: boolean)
	if gameProcessed or UserInputService:GetFocusedTextBox() then
		return
	end
	if input.KeyCode == Enum.KeyCode.M then
		Audio.ToggleMusicMuted()
		return
	end
	if UIBus.IsFocused() then
		return
	end
	if input.KeyCode == Enum.KeyCode.I then
		Audio.PlayUI("Click")
		toggleMenuPanel("Inventory")
	elseif input.KeyCode == Enum.KeyCode.C then
		Audio.PlayUI("Click")
		toggleMenuPanel("Index")
	elseif input.KeyCode == Enum.KeyCode.G then
		Audio.PlayUI("Click")
		toggleMenuPanel("Gacha")
	elseif input.KeyCode == Enum.KeyCode.B then
		Audio.PlayUI("Click")
		toggleMenuPanel("Shop")
	elseif input.KeyCode == Enum.KeyCode.F then
		Audio.PlayUI("Click")
		toggleMenuPanel("Forge")
	end
end)

-- ============================================================================
-- 5. Profile binding
-- ============================================================================

local TOTAL_STARS = #Config.Stars
local lastDiscovered: number? = nil

local function countKeys(t: { [any]: any }?): number
	local n = 0
	if t then
		for _ in t do
			n += 1
		end
	end
	return n
end

local function bumpBadge(badge: TextLabel)
	local s = badge:FindFirstChildOfClass("UIScale") or create("UIScale", { Parent = badge })
	s.Scale = 1.35
	UIUtil.tween(s, Theme.Motion.Pop, { Scale = 1 })
end

local function applyProfile(profile: Types.PlayerProfile, reason: string)
	setStardust(profile.Stardust, reason ~= "Initial")

	-- Inventory fill: x/200, turns warm when nearly full.
	local count = #(profile.StarInventory or {})
	local max = ClientState.GetMaxInventory()
	local badge = inventoryButton.badge
	local previousText = badge.Text
	badge.Visible = true
	badge.Text = string.format("%d/%d", count, max)
	local ratio = count / max
	badge.TextColor3 = if ratio >= 1 then Colors.Danger elseif ratio >= 0.9 then Colors.Warning else Colors.Ink
	if previousText ~= "" and previousText ~= badge.Text and reason ~= "Initial" then
		bumpBadge(badge)
	end

	-- Constellation index: discovered auras / total.
	local discovered = countKeys(profile.UnlockedAuras)
	indexButton.badge.Visible = true
	indexButton.badge.Text = string.format("%d/%d", discovered, TOTAL_STARS)
	indexButton.badge.TextColor3 = if discovered >= TOTAL_STARS then Colors.Stardust else Colors.Ink
	if lastDiscovered and discovered > lastDiscovered then
		bumpBadge(indexButton.badge)
		setButtonActive(indexButton, true)
		task.delay(1.2, function()
			if activePanel ~= "Index" then
				setButtonActive(indexButton, false)
			end
		end)
	end
	lastDiscovered = discovered
end

ClientState.ProfileChanged:Connect(applyProfile)

ClientState.HydrationFailed:Connect(function(what: string, errorCode: string)
	if what == "Profile" then
		stardustAmount.Text = "Hors ligne"
		stardustAmount.TextColor3 = Colors.InkMuted
	else
		weatherName.Text = "Ciel voilé"
	end
	Toast.fromError({ ok = false, errorCode = errorCode })
end)

-- ============================================================================
-- 6. Global rare discoveries (contract C4): toast + chime
-- ============================================================================

Remotes.GetEvent("RareDiscoveryAnnounced").OnClientEvent:Connect(function(payload: Types.RareDiscoveryPayload)
	if type(payload) ~= "table" then
		return
	end
	local star = Config.StarsById[payload.starId]
	local rarity = Config.RaritiesById[payload.rarity]
	local mutation = payload.mutationId and Config.MutationsById[payload.mutationId]
	if not star then
		return
	end

	local who = if payload.userId == localPlayer.UserId then "Tu as" else (payload.displayName .. " a")
	local verb = if payload.source == "Gacha" then "invoqué" else "capturé"
	local name = star.DisplayName .. (if mutation then " " .. mutation.DisplayName else "")
	local rarityName = if rarity then rarity.DisplayName else payload.rarity

	-- V2 servers announce these through GlobalAnnouncement (HUDEffects banner);
	-- only toast if that remote does not exist (V1 server).
	if not ReplicatedStorage:WaitForChild("Remotes"):FindFirstChild("GlobalAnnouncement") then
		Audio.PlayStinger("RareDiscovery")
		Toast.show(string.format("%s %s %s (%s) !", who, verb, name, rarityName), "Rare", 5)
	end
end)

-- ============================================================================
-- 7. Focus mode: dim secondary widgets during minigame / gacha reveal
-- ============================================================================

local function setGroupVisible(root: Instance, visible: boolean)
	local target = if visible then 0 else 1
	for _, d in root:GetDescendants() do
		if d:IsA("TextLabel") or d:IsA("TextButton") then
			UIUtil.tween(d, Theme.Motion.Normal, { TextTransparency = target })
		end
	end
	if root:IsA("GuiObject") then
		task.delay(if visible then 0 else 0.25, function()
			(root :: GuiObject).Visible = visible or not UIBus.IsFocused()
		end)
		if visible then
			root.Visible = true
		end
	end
end

UIBus.FocusModeChanged:Connect(function(focused: boolean)
	setGroupVisible(sideMenu, not focused)
	setGroupVisible(compassWrapper, not focused)
	setGroupVisible(locationLabel, not focused)
	setTooltipVisible(false)
end)

-- ============================================================================
-- Boot
-- ============================================================================

-- Intro: widgets drift in from their edges.
do
	local intro = {
		{ stardustWrapper, UDim2.fromOffset(-12, 0) },
		{ weatherWrapper, UDim2.fromOffset(0, -12) },
		{ compassWrapper, UDim2.fromOffset(0, -12) },
		{ sideMenu, UDim2.fromOffset(12, 0) },
	}
	for i, entry in intro do
		local gui = entry[1] :: GuiObject
		local target = gui.Position
		gui.Position = target + (entry[2] :: UDim2)
		task.delay(0.08 * i, function()
			UIUtil.tween(gui, TweenInfo.new(0.7, Enum.EasingStyle.Quint, Enum.EasingDirection.Out), { Position = target })
		end)
	end
end

-- Hydrate from whatever ClientState already knows, then start it (idempotent).
local existingProfile = ClientState.GetProfile()
if existingProfile then
	applyProfile(existingProfile, "Initial")
end
local existingWeather = ClientState.GetWeather()
if existingWeather then
	applyWeather(existingWeather, true)
end
ClientState.Start()
