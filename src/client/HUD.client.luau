--!strict
--[[
	ASTREIA - Main HUD (3 Clean Zones)

	Layout (reference 1280x720, scaled by one UIScale):
	  - Top-Left  : Compact Stardust block (188x48) + gold '+' button -> RobuxShop
	                (+ Settings gear aligned neatly right of Stardust)
	  - Top-Center: Single sleek Weather pill (Height 34 px) + minimalist Compass (Height 20 px)
	                (Zone entry & weather transitions route through the single Toast queue)
	  - Right Edge: Single unified vertical Dock (58x460, centered Y = 0.50) with 44x44 circular
	                buttons preserving 100% of Icons.luau illustrated art.

	Hotkeys: V = Inventaire, C = Constellations (Index), G = Vœux (Gacha),
	         B = Atelier, F = Forge, K = Auras Célestes, L = Rangs, M = musique on/off.
]]

local GuiService = game:GetService("GuiService")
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
local Icons = require(Modules:WaitForChild("Icons"))
local Settings = require(Modules:WaitForChild("Settings"))
local CelestialAuraClient = require(Modules:WaitForChild("CelestialAuraClient"))

local create = UIUtil.create
local Colors = Theme.Colors
local D = Theme.DS.Colors
local DSF = Theme.DS.Fonts

local NIGHT_BG = Color3.fromHex("#0D152B")
local GOLD_BORDER = Color3.fromHex("#E6C27A")
local IVORY_TEXT = Color3.fromHex("#F5F0E6")

local localPlayer = Players.LocalPlayer
local playerGui = localPlayer:WaitForChild("PlayerGui")

local isTouchOnly = UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled

-- ============================================================================
-- Modal Respiration state (listens to UIBus.ModalOpenChanged if present)
-- ============================================================================

local modalOpen = false
local focusActive = UIBus.IsFocused()
local modalListeners: { (boolean) -> () } = {}

local function notifyModalChanged(open: boolean)
	if modalOpen == open then
		return
	end
	modalOpen = open
	for _, fn in ipairs(modalListeners) do
		fn(modalOpen)
	end
end

do
	local busAny: any = UIBus
	if type(busAny.IsModalOpen) == "function" then
		modalOpen = busAny.IsModalOpen() == true
	end
	if busAny.ModalOpenChanged ~= nil then
		busAny.ModalOpenChanged:Connect(function(isOpen: boolean)
			notifyModalChanged(isOpen == true)
		end)
	else
		local openPanels: { [string]: boolean } = {}
		UIBus.PanelStateChanged:Connect(function(panelName: UIBus.PanelName, isOpen: boolean)
			openPanels[panelName] = if isOpen then true else nil
			notifyModalChanged(next(openPanels) ~= nil)
		end)
	end
end

-- ============================================================================
-- Root
-- ============================================================================

local screenGui: ScreenGui = create("ScreenGui", {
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
local hudScale = UIUtil.attachAutoScale(canvas)

local COMPACT_BREAKPOINT = 900
local isCompact = false
local weatherMinW = 230
local weatherMaxW = 540
local centerShiftX = 0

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

-- ============================================================================
-- 1. Top-Left: Compact Stardust block (188x48) + gold '+' -> RobuxShop
-- ============================================================================

local STARDUST_W = 188
local STARDUST_H = 48

local stardustWrapper: Frame = create("Frame", {
	Name = "Stardust",
	BackgroundTransparency = 1,
	Position = UDim2.fromOffset(Theme.EDGE_MARGIN, Theme.EDGE_MARGIN),
	Size = UDim2.fromOffset(STARDUST_W, STARDUST_H),
	ZIndex = 4,
	Parent = canvas,
})

local stardustFace: Frame = create("Frame", {
	Name = "Face",
	BackgroundColor3 = NIGHT_BG,
	BackgroundTransparency = 0.16,
	Size = UDim2.fromScale(1, 1),
	ZIndex = 4,
	Parent = stardustWrapper,
}, {
	create("UICorner", { CornerRadius = UDim.new(0, 8) }),
	create("UIStroke", {
		Name = "OuterStroke",
		Color = GOLD_BORDER,
		Thickness = 1.5,
		Transparency = 0.14,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
	}),
})

create("Frame", {
	Name = "InnerBorder",
	BackgroundTransparency = 1,
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.fromScale(0.5, 0.5),
	Size = UDim2.new(1, -6, 1, -6),
	ZIndex = 5,
	Parent = stardustFace,
}, {
	create("UICorner", { CornerRadius = UDim.new(0, 6) }),
	create("UIStroke", {
		Color = GOLD_BORDER,
		Thickness = 1,
		Transparency = 0.62,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
	}),
})

local stardustOrb = Icons.new(stardustFace, "Stardust", {
	Name = "Orb",
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.fromOffset(24, STARDUST_H / 2),
	Size = UDim2.fromOffset(30, 30),
	ZIndex = 6,
})
local orbScale: UIScale = create("UIScale", { Parent = stardustOrb })

UIUtil.label({
	Name = "Caption",
	Text = "STARDUST",
	FontFace = DSF.BodyBold,
	TextSize = 10,
	TextColor3 = D.Secondary,
	Position = UDim2.fromOffset(44, 7),
	Size = UDim2.new(1, -82, 0, 12),
	ZIndex = 6,
	Parent = stardustFace,
})

local stardustAmount: TextLabel = UIUtil.label({
	Name = "StardustAmount",
	Text = "Chargement…",
	FontFace = Theme.Fonts.Number,
	TextSize = 20,
	TextColor3 = D.GoldBright,
	Position = UDim2.fromOffset(44, 19),
	Size = UDim2.new(1, -80, 0, 24),
	TextTruncate = Enum.TextTruncate.AtEnd,
	ZIndex = 6,
	Parent = stardustFace,
})

-- Circular gold '+' button opening RobuxShop
local addStardustBtn: TextButton = create("TextButton", {
	Name = "AddStardust",
	AutoButtonColor = false,
	AnchorPoint = Vector2.new(1, 0.5),
	Position = UDim2.new(1, -8, 0.5, 0),
	Size = UDim2.fromOffset(26, 26),
	BackgroundColor3 = Color3.new(1, 1, 1),
	FontFace = DSF.TitleBold,
	Text = "+",
	TextColor3 = NIGHT_BG,
	TextSize = 18,
	ZIndex = 7,
	Parent = stardustFace,
}, {
	create("UICorner", { CornerRadius = UDim.new(1, 0) }),
	create("UIGradient", {
		Color = ColorSequence.new(D.ButtonTop, D.ButtonBottom),
		Rotation = 90,
	}),
	create("UIStroke", {
		Color = D.GoldLight,
		Thickness = 1.2,
		Transparency = 0.15,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
	}),
})

UIUtil.bindButton(addStardustBtn, function()
	toggleMenuPanel("RobuxShop")
end)

-- Count-up animation through a NumberValue.
local displayedStardust: NumberValue = create("NumberValue", { Value = 0 })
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
		TextSize = 18,
		TextColor3 = if positive then D.GoldBright else D.Secondary,
		TextStrokeColor3 = Colors.Shadow,
		TextStrokeTransparency = 0.4,
		TextXAlignment = Enum.TextXAlignment.Left,
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.fromOffset(Theme.EDGE_MARGIN + STARDUST_W + 46, Theme.EDGE_MARGIN + STARDUST_H / 2),
		Size = UDim2.fromOffset(120, 22),
		ZIndex = 12,
		Parent = canvas,
	})
	local rise = UIUtil.tween(popup, TweenInfo.new(1.0, Enum.EasingStyle.Quint, Enum.EasingDirection.Out), {
		Position = popup.Position + UDim2.fromOffset(6, if positive then -20 else 20),
	})
	task.delay(0.5, function()
		if popup.Parent then
			UIUtil.tween(popup, TweenInfo.new(0.5), { TextTransparency = 1, TextStrokeTransparency = 1 })
		end
	end)
	rise.Completed:Once(function()
		task.wait(0.08)
		if popup.Parent then
			popup:Destroy()
		end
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

	local duration = math.clamp(0.35 + math.log10(math.abs(delta) + 1) * 0.25, 0.35, 1.3)
	UIUtil.tween(displayedStardust, TweenInfo.new(duration, Enum.EasingStyle.Quart, Enum.EasingDirection.Out), {
		Value = value,
	})
	spawnStardustPopup(delta)

	if delta > 0 then
		orbScale.Scale = 1.24
		UIUtil.tween(orbScale, Theme.Motion.Pop, { Scale = 1 })
		if not Settings.reducedMotion() then
			stardustOrb.Rotation = 0
			UIUtil.tween(stardustOrb, TweenInfo.new(0.55, Enum.EasingStyle.Back), { Rotation = 90 })
		end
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
	for _, offset in { 7, -6, 4, -2, 0 } do
		UIUtil.tween(stardustWrapper, TweenInfo.new(0.05), { Position = base + UDim2.fromOffset(offset, 0) }).Completed:Wait()
	end
	UIUtil.tween(stardustAmount, TweenInfo.new(0.45), { TextColor3 = D.GoldBright })
	shaking = false
end)

UIUtil.tween(stardustOrb, TweenInfo.new(1.8, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true), {
	ImageTransparency = 0.18,
})

-- Harmonize SettingsButton created by HUDEffects.client.luau so it aligns cleanly beside Stardust
-- and never overlaps Row 2 (Quests + Chest).
local trackedSettingsButton: GuiObject? = nil

local function styleSettingsButton(btn: GuiObject)
	if trackedSettingsButton == btn then
		return
	end
	trackedSettingsButton = btn
	btn.Position = UDim2.fromOffset(Theme.EDGE_MARGIN + STARDUST_W + 6, Theme.EDGE_MARGIN + math.floor((STARDUST_H - 34) / 2))
	btn.Size = UDim2.fromOffset(34, 34)
	btn.Visible = (not focusActive) and (not modalOpen)

	for _, desc in ipairs(btn:GetDescendants()) do
		if desc.Name == "Shadow" and desc:IsA("Frame") then
			desc.Visible = false
		elseif desc.Name == "Face" and desc:IsA("Frame") then
			desc.BackgroundColor3 = NIGHT_BG
			desc.BackgroundTransparency = 0.16
			local grad = desc:FindFirstChildOfClass("UIGradient")
			if grad then
				grad:Destroy()
			end
			local corner = desc:FindFirstChildOfClass("UICorner")
			if corner then
				corner.CornerRadius = UDim.new(0, 8)
			end
			local stroke = desc:FindFirstChildOfClass("UIStroke")
			if stroke then
				stroke.Color = GOLD_BORDER
				stroke.Thickness = 1.5
				stroke.Transparency = 0.18
			end
		elseif desc.Name == "Icon" and desc:IsA("ImageLabel") then
			desc.Size = UDim2.fromOffset(22, 22)
		end
	end
end

local existingSettings = canvas:FindFirstChild("SettingsButton")
if existingSettings and existingSettings:IsA("GuiObject") then
	styleSettingsButton(existingSettings)
end
canvas.ChildAdded:Connect(function(child: Instance)
	if child.Name == "SettingsButton" and child:IsA("GuiObject") then
		task.defer(function()
			if child.Parent == canvas then
				styleSettingsButton(child)
			end
		end)
	end
end)

-- ============================================================================
-- 2. Top-Center: Single sleek Weather pill (Height = 34 px)
-- ============================================================================

local WEATHER_H = 34
local WEATHER_TOP_MARGIN = 10

local weatherWrapper: Frame = create("Frame", {
	Name = "Weather",
	BackgroundTransparency = 1,
	AnchorPoint = Vector2.new(0.5, 0),
	Position = UDim2.new(0.5, 0, 0, WEATHER_TOP_MARGIN),
	Size = UDim2.fromOffset(340, WEATHER_H),
	ZIndex = 6,
	Parent = canvas,
})

local weatherSizeConstraint: UISizeConstraint = create("UISizeConstraint", {
	MinSize = Vector2.new(230, WEATHER_H),
	MaxSize = Vector2.new(540, WEATHER_H),
})
local weatherPadding: UIPadding = create("UIPadding", {
	PaddingLeft = UDim.new(0, 14),
	PaddingRight = UDim.new(0, 14),
})

local weatherFace: Frame = create("Frame", {
	Name = "Face",
	BackgroundColor3 = NIGHT_BG,
	BackgroundTransparency = 0.16,
	AnchorPoint = Vector2.new(0.5, 0),
	Position = UDim2.new(0.5, 0, 0, 0),
	Size = UDim2.fromOffset(0, WEATHER_H),
	AutomaticSize = Enum.AutomaticSize.X,
	ClipsDescendants = true,
	ZIndex = 6,
	Parent = weatherWrapper,
}, {
	weatherSizeConstraint,
	create("UICorner", { CornerRadius = UDim.new(0, 8) }),
	create("UIStroke", {
		Name = "OuterStroke",
		Color = GOLD_BORDER,
		Thickness = 1.5,
		Transparency = 0.12,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
	}),
	weatherPadding,
	create("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal,
		VerticalAlignment = Enum.VerticalAlignment.Center,
		HorizontalAlignment = Enum.HorizontalAlignment.Center,
		Padding = UDim.new(0, 8),
		SortOrder = Enum.SortOrder.LayoutOrder,
	}),
})
local weatherStroke = weatherFace:FindFirstChildOfClass("UIStroke") :: UIStroke

-- Sibling decor frame: inner 1px gold hairline + end diamonds (outside AutomaticSize to prevent jitter)
local weatherDecor: Frame = create("Frame", {
	Name = "Decor",
	BackgroundTransparency = 1,
	Size = UDim2.fromScale(1, 1),
	ZIndex = 7,
	Parent = weatherWrapper,
})

create("Frame", {
	Name = "InnerBorder",
	BackgroundTransparency = 1,
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.fromScale(0.5, 0.5),
	Size = UDim2.new(1, -6, 1, -6),
	ZIndex = 7,
	Parent = weatherDecor,
}, {
	create("UICorner", { CornerRadius = UDim.new(0, 6) }),
	create("UIStroke", {
		Color = GOLD_BORDER,
		Thickness = 1,
		Transparency = 0.58,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
	}),
})

local weatherDiamonds: { Frame } = {}
for _, xScale in { 0, 1 } do
	local dFrame: Frame = create("Frame", {
		Name = if xScale == 0 then "LeftDiamond" else "RightDiamond",
		BackgroundColor3 = GOLD_BORDER,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(xScale, 0, 0.5, 0),
		Size = UDim2.fromOffset(8, 8),
		Rotation = 45,
		ZIndex = 8,
		Parent = weatherDecor,
	}, {
		create("UIStroke", {
			Color = NIGHT_BG,
			Thickness = 1.5,
			ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		}),
	})
	table.insert(weatherDiamonds, dFrame)
end

local WEATHER_ICONS: { [Types.WeatherId]: string } = {
	TwilightCalm = "Twilight",
	MeteorShower = "MeteorShower",
	AuroraBorealis = "Aurora",
	BloodMoon = "BloodMoon",
}

local weatherOrb = Icons.new(weatherFace, WEATHER_ICONS.TwilightCalm, {
	Name = "Orb",
	Size = UDim2.fromOffset(22, 22),
	LayoutOrder = 1,
	ZIndex = 8,
})

local weatherLineConstraint: UISizeConstraint = create("UISizeConstraint", {
	MinSize = Vector2.new(0, WEATHER_H),
	MaxSize = Vector2.new(480, WEATHER_H),
})
local weatherLine: TextLabel = create("TextLabel", {
	Name = "WeatherLine",
	BackgroundTransparency = 1,
	AutomaticSize = Enum.AutomaticSize.X,
	Size = UDim2.fromOffset(0, WEATHER_H),
	FontFace = DSF.BodyBold,
	RichText = true,
	Text = "LECTURE DU CIEL…",
	TextColor3 = IVORY_TEXT,
	TextSize = 12,
	TextTruncate = Enum.TextTruncate.AtEnd,
	TextXAlignment = Enum.TextXAlignment.Left,
	LayoutOrder = 2,
	ZIndex = 8,
	Parent = weatherFace,
}, { weatherLineConstraint })

local weatherButton: TextButton = create("TextButton", {
	Name = "Hit",
	BackgroundTransparency = 1,
	Text = "",
	AutoButtonColor = false,
	Size = UDim2.fromScale(1, 1),
	ZIndex = 9,
	Parent = weatherWrapper,
})

local function syncWeatherWrapperWidth()
	local scale = math.max(hudScale.Scale, 0.01)
	local width = math.clamp(math.round(weatherFace.AbsoluteSize.X / scale), weatherMinW, weatherMaxW)
	weatherWrapper.Size = UDim2.fromOffset(width, WEATHER_H)
end

weatherFace:GetPropertyChangedSignal("AbsoluteSize"):Connect(syncWeatherWrapperWidth)
hudScale:GetPropertyChangedSignal("Scale"):Connect(syncWeatherWrapperWidth)

-- Hover / tap tooltip for detailed weather stats + Golden Hour ETA
local tooltipWrapper: Frame = create("Frame", {
	Name = "WeatherTooltip",
	BackgroundColor3 = NIGHT_BG,
	BackgroundTransparency = 0.1,
	AnchorPoint = Vector2.new(0.5, 0),
	Position = UDim2.new(0.5, 0, 0, WEATHER_TOP_MARGIN + WEATHER_H + 34),
	Size = UDim2.fromOffset(340, 88),
	Visible = false,
	ZIndex = 25,
	Parent = canvas,
}, {
	create("UICorner", { CornerRadius = UDim.new(0, 8) }),
	create("UIStroke", {
		Color = GOLD_BORDER,
		Thickness = 1.5,
		Transparency = 0.18,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
	}),
})

local tooltipText: TextLabel = UIUtil.label({
	Name = "WeatherDescription",
	Text = "",
	FontFace = DSF.Body,
	TextSize = 13,
	TextColor3 = IVORY_TEXT,
	TextWrapped = true,
	TextYAlignment = Enum.TextYAlignment.Top,
	Position = UDim2.fromOffset(12, 8),
	Size = UDim2.new(1, -24, 0, 36),
	ZIndex = 26,
	Parent = tooltipWrapper,
})

local tooltipStats: TextLabel = UIUtil.label({
	Name = "WeatherStats",
	Text = "",
	RichText = true,
	FontFace = DSF.BodyBold,
	TextSize = 12,
	TextColor3 = D.Secondary,
	Position = UDim2.new(0, 12, 1, -40),
	Size = UDim2.new(1, -24, 0, 18),
	ZIndex = 26,
	Parent = tooltipWrapper,
})

local tooltipGolden: TextLabel = UIUtil.label({
	Name = "GoldenHourLine",
	Text = "",
	FontFace = DSF.BodyBold,
	TextSize = 11,
	TextColor3 = D.GoldBright,
	Position = UDim2.new(0, 12, 1, -22),
	Size = UDim2.new(1, -24, 0, 16),
	ZIndex = 26,
	Parent = tooltipWrapper,
})

local function setTooltipVisible(visible: boolean)
	local allow = visible and (not focusActive) and (not modalOpen)
	if tooltipWrapper.Visible == allow then
		return
	end
	tooltipWrapper.Visible = allow
	if allow then
		local s = tooltipWrapper:FindFirstChildOfClass("UIScale") or create("UIScale", { Parent = tooltipWrapper })
		s.Scale = 0.94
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
local currentWeatherCfg: Types.WeatherConfig? = nil

local function fmtMultCompact(value: number): string
	return (string.format("x%.2f", value):gsub("%.?0+$", ""):gsub("%.", ","))
end

local function fmtMultDisplay(value: number): string
	return (string.format("%.1f", value):gsub("%.0$", ""):gsub("%.", ","))
end

local function formatWeatherPillText()
	local state = currentWeather
	local cfg = currentWeatherCfg
	if not state or not cfg then
		return
	end

	local parts: { string } = {}
	table.insert(parts, string.format('<font color="#F5F0E6">%s</font>', UIUtil.upperFrench(cfg.DisplayName)))

	if state.LuckMultiplier > 1.001 then
		local luckTag = if isCompact then fmtMultCompact(state.LuckMultiplier) else ("CHANCE " .. fmtMultCompact(state.LuckMultiplier))
		table.insert(parts, string.format('<font color="#84EEC4">%s</font>', luckTag))
	end

	local remaining = state.EndsAt - ClientState.Now()
	if remaining > 0 then
		local timerHex = if remaining <= 10 then "#FFBE6E" else "#E6C27A"
		table.insert(parts, string.format('<font color="%s">%s</font>', timerHex, UIUtil.formatClock(remaining)))
	else
		table.insert(parts, '<font color="#B8C7E8">bientôt…</font>')
	end

	local goldenActive = Workspace:GetAttribute("GoldenHourActive") == true
	if goldenActive then
		local multAttr = Workspace:GetAttribute("GoldenHourStardustMultiplier")
		local multNum = if type(multAttr) == "number" and multAttr > 0 then multAttr else 2
		table.insert(parts, string.format('<font color="#FFD77A">x%s SD</font>', fmtMultDisplay(multNum)))
		tooltipGolden.Text = string.format("Heure Dorée active : x%s Stardust !", fmtMultDisplay(multNum))
		tooltipGolden.TextColor3 = D.GoldBright
	else
		local nextAt = Workspace:GetAttribute("GoldenHourNextAt")
		if type(nextAt) == "number" then
			local left = nextAt - ClientState.Now()
			if left > 0 and left < 15 * 60 then
				tooltipGolden.Text = string.format("Heure Dorée dans %d min", math.max(1, math.ceil(left / 60)))
				tooltipGolden.TextColor3 = GOLD_BORDER
			else
				tooltipGolden.Text = ""
			end
		else
			tooltipGolden.Text = ""
		end
	end

	weatherLine.Text = table.concat(parts, ' <font color="#7D8DB3">•</font> ')
	local tooltipW = if isCompact then math.min(290, weatherMaxW) else 340
	tooltipWrapper.Size = UDim2.fromOffset(tooltipW, if tooltipGolden.Text ~= "" then 92 else 74)
end

local function applyWeather(state: Types.WeatherState, isInitial: boolean)
	currentWeather = state
	local cfg = Config.WeathersById[state.WeatherId]
	currentWeatherCfg = cfg
	if not cfg then
		weatherLine.Text = UIUtil.upperFrench(tostring(state.WeatherId))
		return
	end

	tooltipText.Text = cfg.Description
	tooltipStats.Text = string.format(
		'<font color="#84EEC4">Chance %s</font>   •   Apparitions %s   •   Mutations %s',
		fmtMultCompact(state.LuckMultiplier),
		fmtMultCompact(state.SpawnRateMultiplier),
		fmtMultCompact(state.MutationMultiplier)
	)

	local iconKey = WEATHER_ICONS[state.WeatherId] or WEATHER_ICONS.TwilightCalm
	weatherOrb.Image = Icons.Ids[iconKey] or ""
	weatherStroke.Color = if state.WeatherId == "TwilightCalm" then GOLD_BORDER else cfg.AtmosphereColor:Lerp(GOLD_BORDER, 0.5)
	for _, diamondFrame in ipairs(weatherDiamonds) do
		diamondFrame.BackgroundColor3 = weatherStroke.Color
	end

	formatWeatherPillText()
	task.defer(syncWeatherWrapperWidth)

	if not isInitial then
		local s = weatherWrapper:FindFirstChildOfClass("UIScale") or create("UIScale", { Parent = weatherWrapper })
		s.Scale = 1.08
		UIUtil.tween(s, Theme.Motion.Pop, { Scale = 1 })
		Toast.show(string.format("%s — %s", cfg.DisplayName, cfg.Description), "Rare", 4.2)
	end
end

ClientState.WeatherChanged:Connect(applyWeather)
Workspace:GetAttributeChangedSignal("GoldenHourActive"):Connect(formatWeatherPillText)
Workspace:GetAttributeChangedSignal("GoldenHourNextAt"):Connect(formatWeatherPillText)
Workspace:GetAttributeChangedSignal("GoldenHourStardustMultiplier"):Connect(formatWeatherPillText)

UIUtil.tween(weatherOrb, TweenInfo.new(2.2, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true), {
	ImageTransparency = 0.14,
})

-- ============================================================================
-- 3. Top-Center: Minimalist Compass (Height = 20 px, translucent 0.82)
-- ============================================================================

local COMPASS_W = 340
local COMPASS_H = 20
local COMPASS_GAP = 4
local COMPASS_SPAN = 180
local CARDINALS: { [number]: string } = {
	[0] = "N",
	[45] = "NE",
	[90] = "E",
	[135] = "SE",
	[180] = "S",
	[225] = "SO",
	[270] = "O",
	[315] = "NO",
}

local compassWrapper: Frame = create("Frame", {
	Name = "Compass",
	BackgroundTransparency = 1,
	AnchorPoint = Vector2.new(0.5, 0),
	Position = UDim2.new(0.5, 0, 0, WEATHER_TOP_MARGIN + WEATHER_H + COMPASS_GAP),
	Size = UDim2.fromOffset(COMPASS_W, COMPASS_H),
	ZIndex = 5,
	Parent = canvas,
})

local compassFace: Frame = create("Frame", {
	Name = "Face",
	BackgroundColor3 = NIGHT_BG,
	BackgroundTransparency = 0.82,
	Size = UDim2.fromScale(1, 1),
	ClipsDescendants = true,
	ZIndex = 5,
	Parent = compassWrapper,
}, {
	create("UICorner", { CornerRadius = UDim.new(0, 6) }),
	create("UIStroke", {
		Color = GOLD_BORDER,
		Thickness = 1,
		Transparency = 0.78,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
	}),
})

local compassTrack: Frame = create("Frame", {
	Name = "Track",
	BackgroundTransparency = 1,
	Size = UDim2.fromScale(1, 1),
	ZIndex = 6,
	Parent = compassFace,
})

type CompassTick = { angle: number, gui: GuiObject, isText: boolean, baseAlpha: number }
local ticks: { CompassTick } = {}

for angle = 0, 345, 15 do
	local label = CARDINALS[angle]
	if label then
		local isMajor = #label == 1
		local baseAlpha = if isMajor then 0.08 else 0.36
		local lbl: TextLabel = UIUtil.label({
			Text = label,
			FontFace = if isMajor then DSF.TitleBold else DSF.BodyBold,
			TextSize = if isMajor then 12 else 10,
			TextColor3 = if angle == 0 then D.GoldBright else IVORY_TEXT,
			TextTransparency = baseAlpha,
			TextXAlignment = Enum.TextXAlignment.Center,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Size = UDim2.fromOffset(24, 16),
			ZIndex = 7,
			Parent = compassTrack,
		})
		table.insert(ticks, { angle = angle, gui = lbl, isText = true, baseAlpha = baseAlpha })
	else
		local bar: Frame = create("Frame", {
			BackgroundColor3 = GOLD_BORDER,
			BackgroundTransparency = 0.55,
			BorderSizePixel = 0,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Size = UDim2.fromOffset(1, 5),
			ZIndex = 6,
			Parent = compassTrack,
		})
		table.insert(ticks, { angle = angle, gui = bar, isText = false, baseAlpha = 0.55 })
	end
end

type IslandMarker = { config: Types.IslandConfig, dot: Frame }
local islandMarkers: { IslandMarker } = {}
local ISLAND_TINTS: { [string]: Color3 } = {
	SanctuaryIsle = Color3.fromRGB(255, 204, 148),
	WhisperingAtoll = Color3.fromRGB(118, 222, 214),
	CelestialSpire = Color3.fromRGB(200, 160, 255),
}
for _, island in Config.Islands do
	local marker: Frame = create("Frame", {
		Name = island.Id,
		BackgroundColor3 = ISLAND_TINTS[island.Id] or Colors.Info,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.8),
		Size = UDim2.fromOffset(5, 5),
		ZIndex = 7,
		Parent = compassTrack,
	}, { UIUtil.corner(UDim.new(1, 0)) })
	table.insert(islandMarkers, { config = island, dot = marker })
end

-- Subtle gold center needle
create("Frame", {
	Name = "Needle",
	BackgroundColor3 = D.GoldBright,
	AnchorPoint = Vector2.new(0.5, 0),
	Position = UDim2.fromScale(0.5, 0),
	Size = UDim2.fromOffset(2, 5),
	ZIndex = 8,
	Parent = compassFace,
}, { UIUtil.corner(UDim.new(1, 0)) })

-- ============================================================================
-- 3b. Top-Center: Discreet rare-weather teasing pill (< 3 min before event)
-- ============================================================================

local TEASE_H = 26
local TEASE_GAP = 4
local TEASE_WINDOW_SECONDS = 180
local TEASE_ACCENT_SECONDS = 60

local TEASE_DOT_COLORS: { [string]: Color3 } = {
	MeteorShower = Color3.fromRGB(238, 152, 118),
	AuroraBorealis = Color3.fromRGB(88, 214, 200),
	BloodMoon = Color3.fromRGB(214, 78, 106),
}

local teaseSizeConstraint: UISizeConstraint = create("UISizeConstraint", {
	MinSize = Vector2.new(136, TEASE_H),
	MaxSize = Vector2.new(340, TEASE_H),
})
local teasePadding: UIPadding = create("UIPadding", {
	PaddingLeft = UDim.new(0, 12),
	PaddingRight = UDim.new(0, 12),
})
local teaseStroke: UIStroke = create("UIStroke", {
	Name = "GoldBorder",
	Color = GOLD_BORDER,
	Thickness = 1,
	Transparency = 0.28,
	ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
})

local teasePill: Frame = create("Frame", {
	Name = "WeatherTease",
	BackgroundColor3 = NIGHT_BG,
	BackgroundTransparency = 0.18,
	AnchorPoint = Vector2.new(0.5, 0),
	Position = UDim2.new(0.5, 0, 0, WEATHER_TOP_MARGIN + WEATHER_H + COMPASS_GAP + COMPASS_H + TEASE_GAP),
	Size = UDim2.fromOffset(0, TEASE_H),
	AutomaticSize = Enum.AutomaticSize.X,
	ClipsDescendants = true,
	Visible = false,
	ZIndex = 6,
	Parent = canvas,
}, {
	teaseSizeConstraint,
	create("UICorner", { CornerRadius = UDim.new(1, 0) }),
	teaseStroke,
	teasePadding,
	create("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal,
		VerticalAlignment = Enum.VerticalAlignment.Center,
		HorizontalAlignment = Enum.HorizontalAlignment.Center,
		Padding = UDim.new(0, 7),
		SortOrder = Enum.SortOrder.LayoutOrder,
	}),
})
local teaseScale: UIScale = create("UIScale", { Scale = 1, Parent = teasePill })

local teaseDotHolder: Frame = create("Frame", {
	Name = "DotHolder",
	BackgroundTransparency = 1,
	Size = UDim2.fromOffset(10, 10),
	LayoutOrder = 1,
	ZIndex = 7,
	Parent = teasePill,
})
local teaseDot: Frame = create("Frame", {
	Name = "Diamond",
	BackgroundColor3 = GOLD_BORDER,
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.fromScale(0.5, 0.5),
	Size = UDim2.fromOffset(7, 7),
	Rotation = 45,
	ZIndex = 7,
	Parent = teaseDotHolder,
})

local teaseLabelConstraint: UISizeConstraint = create("UISizeConstraint", {
	MinSize = Vector2.new(0, TEASE_H),
	MaxSize = Vector2.new(300, TEASE_H),
})
local teaseLabel: TextLabel = create("TextLabel", {
	Name = "TeaseText",
	BackgroundTransparency = 1,
	AutomaticSize = Enum.AutomaticSize.X,
	Size = UDim2.fromOffset(0, TEASE_H),
	FontFace = DSF.Body,
	RichText = true,
	Text = "",
	TextColor3 = IVORY_TEXT,
	TextSize = 12,
	TextTruncate = Enum.TextTruncate.AtEnd,
	TextXAlignment = Enum.TextXAlignment.Left,
	LayoutOrder = 2,
	ZIndex = 7,
	Parent = teasePill,
}, { teaseLabelConstraint })

local teaseDesiredVisible = false
local teaseAccentHot = false
local lastTeaseWeatherId: Types.WeatherId? = nil

-- Top-center stack layout: publishes AstreiaCompassBottom (and AstreiaTopStackBottom when RitualHUD is hidden)
local function layoutTopStack(animate: boolean)
	local scale = math.max(hudScale.Scale, 0.01)
	local inset = GuiService:GetGuiInset().Y
	local eventBottom = playerGui:GetAttribute("AstreiaEventBarBottom")
	local top = WEATHER_TOP_MARGIN
	if type(eventBottom) == "number" and eventBottom > 0 then
		top = math.max(top, (eventBottom - inset) / scale + 6)
	end
	local compassY = top + WEATHER_H + COMPASS_GAP
	local teaseY = compassY + COMPASS_H + TEASE_GAP
	local stackEndY = if teasePill.Visible then (teaseY + TEASE_H) else (compassY + COMPASS_H)
	local compassBottomPx = inset + stackEndY * scale

	local entries: { { GuiObject | number } } = {
		{ weatherWrapper, top },
		{ compassWrapper, compassY },
		{ teasePill, teaseY },
	}
	for _, entry in ipairs(entries) do
		local gui = entry[1] :: GuiObject
		local posY = entry[2] :: number
		local target = UDim2.new(0.5, centerShiftX, 0, posY)
		if animate and not Settings.reducedMotion() then
			UIUtil.tween(gui, Theme.Motion.Normal, { Position = target })
		else
			gui.Position = target
		end
	end

	playerGui:SetAttribute("AstreiaCompassBottom", compassBottomPx)
	if playerGui:GetAttribute("AstreiaRitualVisible") ~= true then
		playerGui:SetAttribute("AstreiaTopStackBottom", compassBottomPx)
	end

	local stackBottom = playerGui:GetAttribute("AstreiaTopStackBottom")
	local tooltipY = if type(stackBottom) == "number" and stackBottom > 0
		then math.round((stackBottom - inset) / scale) + 8
		else stackEndY + 8
	tooltipWrapper.Position = UDim2.new(0.5, centerShiftX, 0, tooltipY)
end

local function applyTeaseVisibility(animateLayout: boolean)
	local shouldShow = teaseDesiredVisible and (not focusActive) and (not modalOpen)
	if teasePill.Visible ~= shouldShow then
		teasePill.Visible = shouldShow
		if shouldShow and not Settings.reducedMotion() then
			teaseScale.Scale = 0.94
			UIUtil.tween(teaseScale, Theme.Motion.Normal, { Scale = 1 })
		else
			teaseScale.Scale = 1
		end
		layoutTopStack(animateLayout)
	end
end

local function setTeaseBorderAccent(hot: boolean)
	if teaseAccentHot == hot then
		return
	end
	teaseAccentHot = hot
	local targetColor = if hot then GOLD_BORDER:Lerp(D.GoldLight, 0.35) else GOLD_BORDER
	local targetThickness = if hot then 1.35 else 1
	local targetTrans = if hot then 0.08 else 0.28
	if Settings.reducedMotion() then
		teaseStroke.Color = targetColor
		teaseStroke.Thickness = targetThickness
		teaseStroke.Transparency = targetTrans
	else
		UIUtil.tween(teaseStroke, Theme.Motion.Slow, {
			Color = targetColor,
			Thickness = targetThickness,
			Transparency = targetTrans,
		})
	end
end

local function updateWeatherTeasePill()
	local nextId, nextStart = ClientState.GetNextWeather()
	local nextCfg = if nextId then Config.WeathersById[nextId] else nil
	local remaining = if type(nextStart) == "number" then (nextStart - ClientState.Now()) else -1

	local isRareForecast = nextId ~= nil
		and nextId ~= "TwilightCalm"
		and nextCfg ~= nil
		and remaining > 0
		and remaining <= TEASE_WINDOW_SECONDS

	if isRareForecast and nextId ~= nil and nextCfg ~= nil then
		if lastTeaseWeatherId ~= nextId then
			lastTeaseWeatherId = nextId
			teaseDot.BackgroundColor3 = TEASE_DOT_COLORS[nextId] or nextCfg.AtmosphereColor
		end
		local isHot = remaining <= TEASE_ACCENT_SECONDS
		setTeaseBorderAccent(isHot)
		local timeHex = if isHot then "#F5E6C4" else "#E6C27A"
		teaseLabel.Text = string.format(
			'%s dans <font color="%s">%s</font>',
			nextCfg.DisplayName,
			timeHex,
			UIUtil.formatClock(remaining)
		)
		teaseDesiredVisible = true
		applyTeaseVisibility(true)
	else
		teaseDesiredVisible = false
		lastTeaseWeatherId = nil
		setTeaseBorderAccent(false)
		applyTeaseVisibility(true)
	end
end

ClientState.WeatherChanged:Connect(function()
	updateWeatherTeasePill()
end)
ClientState.WeatherForecastChanged:Connect(function()
	updateWeatherTeasePill()
end)
Workspace:GetAttributeChangedSignal("NextWeather"):Connect(updateWeatherTeasePill)
Workspace:GetAttributeChangedSignal("NextWeatherStartTime"):Connect(updateWeatherTeasePill)

layoutTopStack(false)
playerGui:GetAttributeChangedSignal("AstreiaEventBarBottom"):Connect(function()
	layoutTopStack(true)
end)
playerGui:GetAttributeChangedSignal("AstreiaTopStackBottom"):Connect(function()
	local scale = math.max(hudScale.Scale, 0.01)
	local inset = GuiService:GetGuiInset().Y
	local stackBottom = playerGui:GetAttribute("AstreiaTopStackBottom")
	if type(stackBottom) == "number" and stackBottom > 0 then
		tooltipWrapper.Position = UDim2.new(0.5, centerShiftX, 0, math.round((stackBottom - inset) / scale) + 8)
	end
end)
hudScale:GetPropertyChangedSignal("Scale"):Connect(function()
	layoutTopStack(false)
end)
GuiService:GetPropertyChangedSignal("TopbarInset"):Connect(function()
	layoutTopStack(false)
end)

local function wrapDelta(angle: number): number
	return ((angle + 540) % 360) - 180
end

local function bearing(from: Vector3, to: Vector3): number
	local d = to - from
	return math.deg(math.atan2(d.X, -d.Z)) % 360
end

-- Zone entry tracker -> routes zone changes into the single Toast queue (zero permanent LocationLabel).
local zoneAccumulator = 0
local currentZoneId: string? = nil
local zoneInitialized = false
local lastZoneToastAt = 0

RunService.RenderStepped:Connect(function(dt: number)
	local camera = Workspace.CurrentCamera
	if not camera then
		return
	end
	local look = camera.CFrame.LookVector
	local heading = math.deg(math.atan2(look.X, -look.Z)) % 360

	if compassWrapper.Visible then
		for _, entry in ipairs(ticks) do
			local delta = wrapDelta(entry.angle - heading)
			local absDelta = math.abs(delta)
			local onStrip = absDelta <= COMPASS_SPAN / 2
			entry.gui.Visible = onStrip
			if onStrip then
				entry.gui.Position = UDim2.fromScale(0.5 + delta / COMPASS_SPAN, 0.5)
				local edgeFade = math.clamp((absDelta - 60) / 30, 0, 1)
				local alpha = entry.baseAlpha + (1 - entry.baseAlpha) * edgeFade
				if entry.isText then
					(entry.gui :: TextLabel).TextTransparency = alpha
				else
					entry.gui.BackgroundTransparency = alpha
				end
			end
		end
	end

	local character = localPlayer.Character
	local root = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
	local origin = if root then root.Position else camera.CFrame.Position

	if compassWrapper.Visible then
		for _, marker in ipairs(islandMarkers) do
			local delta = wrapDelta(bearing(origin, marker.config.Center) - heading)
			local absDelta = math.abs(delta)
			local flat = Vector3.new(marker.config.Center.X - origin.X, 0, marker.config.Center.Z - origin.Z)
			local inside = flat.Magnitude <= marker.config.Radius
			local visible = (not inside) and absDelta <= COMPASS_SPAN / 2
			marker.dot.Visible = visible
			if visible then
				marker.dot.Position = UDim2.fromScale(0.5 + delta / COMPASS_SPAN, 0.8)
				marker.dot.BackgroundTransparency = math.clamp((absDelta - 60) / 30, 0, 1)
			end
		end
	end

	-- Zone detection at 2 Hz with hysteresis so edge-walking never spams toasts.
	zoneAccumulator += dt
	if zoneAccumulator < 0.5 then
		return
	end
	zoneAccumulator = 0

	local insideIsland: Types.IslandConfig? = nil
	for _, island in Config.Islands do
		local flat = Vector3.new(island.Center.X - origin.X, 0, island.Center.Z - origin.Z)
		if flat.Magnitude <= island.Radius then
			insideIsland = island
			break
		end
	end

	if not zoneInitialized then
		zoneInitialized = true
		currentZoneId = if insideIsland then insideIsland.Id else nil
		return
	end

	if insideIsland then
		if currentZoneId ~= insideIsland.Id then
			currentZoneId = insideIsland.Id
			local nowClock = os.clock()
			if nowClock - lastZoneToastAt >= 3.0 and (not focusActive) and (not modalOpen) then
				lastZoneToastAt = nowClock
				Toast.show("Zone : " .. insideIsland.DisplayName, "Info", 2.6)
			end
		end
	elseif currentZoneId ~= nil then
		-- Hysteresis: only clear current zone once 10 studs outside its radius.
		local activeIsland = Config.IslandsById[currentZoneId :: any]
		if activeIsland then
			local flat = Vector3.new(activeIsland.Center.X - origin.X, 0, activeIsland.Center.Z - origin.Z)
			if flat.Magnitude > activeIsland.Radius + 10 then
				currentZoneId = nil
			end
		else
			currentZoneId = nil
		end
	end
end)

-- Weather countdown tick (2 Hz)
task.spawn(function()
	while screenGui.Parent do
		if currentWeather then
			formatWeatherPillText()
		end
		updateWeatherTeasePill()
		task.wait(0.5)
	end
end)

-- ============================================================================
-- 4. Right Edge: Single unified vertical Dock (58x460, centered Y = 0.50)
-- ============================================================================

local DOCK_BTN_SIZE = 44
local DOCK_GAP = 6
local DOCK_PAD_Y = 8
local DOCK_PAD_X = 7
local DOCK_COUNT = 9
local DOCK_W = DOCK_BTN_SIZE + DOCK_PAD_X * 2 -- 58
local DOCK_H = DOCK_BTN_SIZE * DOCK_COUNT + DOCK_GAP * (DOCK_COUNT - 1) + DOCK_PAD_Y * 2 -- 460

local DOCK_COMPACT_BTN_SIZE = 36
local DOCK_COMPACT_GAP = 4
local DOCK_COMPACT_PAD_Y = 6
local DOCK_COMPACT_PAD_X = 6
local DOCK_COMPACT_W = DOCK_COMPACT_BTN_SIZE + DOCK_COMPACT_PAD_X * 2 -- 48
local DOCK_COMPACT_H = DOCK_COMPACT_BTN_SIZE * DOCK_COUNT + DOCK_COMPACT_GAP * (DOCK_COUNT - 1) + DOCK_COMPACT_PAD_Y * 2 -- 368

local sideMenuPadding: UIPadding = create("UIPadding", {
	PaddingTop = UDim.new(0, DOCK_PAD_Y),
	PaddingBottom = UDim.new(0, DOCK_PAD_Y),
	PaddingLeft = UDim.new(0, DOCK_PAD_X),
	PaddingRight = UDim.new(0, DOCK_PAD_X),
})
local sideMenuLayout: UIListLayout = create("UIListLayout", {
	SortOrder = Enum.SortOrder.LayoutOrder,
	Padding = UDim.new(0, DOCK_GAP),
	HorizontalAlignment = Enum.HorizontalAlignment.Center,
	VerticalAlignment = Enum.VerticalAlignment.Center,
})

local sideMenu: Frame = create("Frame", {
	Name = "SideMenu",
	BackgroundColor3 = NIGHT_BG,
	BackgroundTransparency = 0.35,
	AnchorPoint = Vector2.new(1, 0.5),
	Position = UDim2.new(1, -12, 0.5, 0),
	Size = UDim2.fromOffset(DOCK_W, DOCK_H),
	ZIndex = 12,
	Parent = canvas,
}, {
	create("UICorner", { CornerRadius = UDim.new(0, 12) }),
	create("UIStroke", {
		Color = GOLD_BORDER,
		Thickness = 1.5,
		Transparency = 0.22,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
	}),
	sideMenuPadding,
	sideMenuLayout,
})

type SideButton = {
	button: TextButton,
	tooltipText: TextLabel,
	stroke: UIStroke,
	badge: TextLabel,
	icon: ImageLabel,
	defaultStrokeColor: Color3?,
	defaultStrokeTrans: number,
}
local dockButtons: { SideButton } = {}

local function makeSideButton(name: string, caption: string, order: number, key: string?, iconKey: string): SideButton
	local button: TextButton = create("TextButton", {
		Name = name,
		BackgroundColor3 = NIGHT_BG,
		BackgroundTransparency = 0.32,
		Text = "",
		AutoButtonColor = false,
		Size = UDim2.fromOffset(DOCK_BTN_SIZE, DOCK_BTN_SIZE),
		LayoutOrder = order,
		ZIndex = 13,
		Parent = sideMenu,
	}, {
		create("UICorner", { CornerRadius = UDim.new(1, 0) }),
	})

	local stroke: UIStroke = create("UIStroke", {
		Name = "Ring",
		Color = GOLD_BORDER,
		Thickness = 1.25,
		Transparency = 0.45,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		Parent = button,
	})

	local icon = Icons.new(button, iconKey, {
		Name = "Icon",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(26, 26),
		ZIndex = 14,
	})

	-- Compact badge (used for Inventory count & Index count)
	local badge: TextLabel = create("TextLabel", {
		Name = "Badge",
		BackgroundColor3 = NIGHT_BG,
		BackgroundTransparency = 0.1,
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, 3),
		AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromOffset(0, 15),
		FontFace = DSF.BodyBold,
		Text = "",
		TextColor3 = IVORY_TEXT,
		TextSize = 9,
		Visible = false,
		ZIndex = 16,
		Parent = button,
	}, {
		create("UICorner", { CornerRadius = UDim.new(1, 0) }),
		create("UIStroke", { Color = GOLD_BORDER, Thickness = 1, Transparency = 0.35 }),
		create("UIPadding", { PaddingLeft = UDim.new(0, 4), PaddingRight = UDim.new(0, 4) }),
	})

	-- Discreet key chip on desktop only
	if key and not isTouchOnly then
		create("TextLabel", {
			Name = "KeyChip",
			BackgroundColor3 = NIGHT_BG,
			BackgroundTransparency = 0.12,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.new(0, 3, 0, 3),
			Size = UDim2.fromOffset(15, 15),
			FontFace = DSF.BodyBold,
			Text = key,
			TextColor3 = D.Secondary,
			TextSize = 9,
			ZIndex = 16,
			Parent = button,
		}, {
			create("UICorner", { CornerRadius = UDim.new(0, 4) }),
			create("UIStroke", { Color = GOLD_BORDER, Thickness = 1, Transparency = 0.5 }),
		})
	end

	-- Hover label sliding out neatly to the left of the circular button
	local tooltipLabelText = if key and not isTouchOnly then string.format("%s (%s)", caption, key) else caption
	local tipPill: TextLabel = create("TextLabel", {
		Name = "DockTip",
		BackgroundColor3 = NIGHT_BG,
		BackgroundTransparency = 0.1,
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(0, -10, 0.5, 0),
		AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromOffset(0, 24),
		FontFace = DSF.BodyBold,
		Text = tooltipLabelText,
		TextColor3 = IVORY_TEXT,
		TextSize = 11,
		Visible = false,
		ZIndex = 20,
		Parent = button,
	}, {
		create("UICorner", { CornerRadius = UDim.new(0, 6) }),
		create("UIStroke", { Color = GOLD_BORDER, Thickness = 1.2, Transparency = 0.2 }),
		create("UIPadding", { PaddingLeft = UDim.new(0, 8), PaddingRight = UDim.new(0, 8) }),
	})

	button.MouseEnter:Connect(function()
		if not isTouchOnly then
			tipPill.Visible = true
		end
	end)
	button.MouseLeave:Connect(function()
		tipPill.Visible = false
	end)

	local entry: SideButton = {
		button = button,
		tooltipText = tipPill,
		stroke = stroke,
		badge = badge,
		icon = icon,
		defaultStrokeColor = nil,
		defaultStrokeTrans = 0.45,
	}
	table.insert(dockButtons, entry)
	return entry
end

local robuxButton = makeSideButton("RobuxButton", "Boutique", 0, nil, "Shop")
robuxButton.defaultStrokeColor = D.GoldBright
robuxButton.defaultStrokeTrans = 0.1
robuxButton.stroke.Color = D.GoldBright
robuxButton.stroke.Transparency = 0.1

local inventoryButton = makeSideButton("InventoryButton", "Sac", 1, "V", "Bag")
local indexButton = makeSideButton("IndexButton", "Index", 2, "C", "Codex")
local gachaButton = makeSideButton("GachaButton", "Vœux", 3, "G", "Wish")
local shopButton = makeSideButton("ShopButton", "Atelier", 4, "B", "Workshop")
local forgeButton = makeSideButton("ForgeButton", "Forge", 5, "F", "WishOrb")
local aurasButton = makeSideButton("AurasButton", "Auras Célestes", 6, "K", "Aurora")
local rankButton = makeSideButton("RankButton", "Rangs", 7, "L", "Ranks")
local musicButton = makeSideButton("MusicButton", "Musique", 8, "M", "Music")

local function setButtonActive(entry: SideButton, active: boolean)
	local idleColor = entry.defaultStrokeColor or GOLD_BORDER
	local idleTrans = entry.defaultStrokeTrans
	UIUtil.tween(entry.stroke, Theme.Motion.Normal, {
		Color = if active then D.GoldBright else idleColor,
		Transparency = if active then 0 else idleTrans,
		Thickness = if active then 2 else 1.25,
	})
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
UIUtil.bindButton(aurasButton.button, function()
	toggleMenuPanel("Auras")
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

local function setMusicMuted(muted: boolean)
	local suffix = if isTouchOnly then "" else " (M)"
	musicButton.tooltipText.Text = (if muted then "Son coupé" else "Musique") .. suffix
	if not focusActive then
		musicButton.icon.ImageTransparency = if muted then 0.5 else 0
	end
end
setMusicMuted(Audio.IsMusicMuted())
Audio.MusicMutedChanged:Connect(function(muted: boolean)
	setMusicMuted(muted)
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
	elseif panel == "Auras" then
		setButtonActive(aurasButton, isOpen)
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
	if input.KeyCode == Enum.KeyCode.V then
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
	elseif input.KeyCode == Enum.KeyCode.K then
		Audio.PlayUI("Click")
		toggleMenuPanel("Auras")
	elseif input.KeyCode == Enum.KeyCode.L then
		Audio.PlayUI("Click")
		toggleMenuPanel("Leaderboards")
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
	s.Scale = 1.3
	UIUtil.tween(s, Theme.Motion.Pop, { Scale = 1 })
end

local function applyProfile(profile: Types.PlayerProfile, reason: string)
	setStardust(profile.Stardust, reason ~= "Initial")

	local count = #(profile.StarInventory or {})
	local max = ClientState.GetMaxInventory()
	local badge = inventoryButton.badge
	local previousText = badge.Text
	badge.Visible = true
	badge.Text = string.format("%d/%d", count, max)
	local ratio = count / math.max(1, max)
	badge.TextColor3 = if ratio >= 1 then Colors.Danger elseif ratio >= 0.9 then Colors.Warning else IVORY_TEXT
	if previousText ~= "" and previousText ~= badge.Text and reason ~= "Initial" then
		bumpBadge(badge)
	end

	local discovered = countKeys(profile.UnlockedAuras)
	indexButton.badge.Visible = true
	indexButton.badge.Text = string.format("%d/%d", discovered, TOTAL_STARS)
	indexButton.badge.TextColor3 = if discovered >= TOTAL_STARS then D.GoldBright else IVORY_TEXT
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

local lastUnlockedAuras: number? = nil

local function pulseAurasButton()
	bumpBadge(aurasButton.badge)
	setButtonActive(aurasButton, true)
	task.delay(1.4, function()
		if activePanel ~= "Auras" then
			setButtonActive(aurasButton, false)
		end
	end)
end

local function refreshAurasBadge(animate: boolean, forcePulse: boolean?)
	local unlocked, total = CelestialAuraClient.GetUnlockedCount()
	local badge = aurasButton.badge
	badge.Visible = true
	badge.Text = string.format("%d/%d", unlocked, total)
	badge.TextColor3 = if total > 0 and unlocked >= total then D.GoldBright else IVORY_TEXT

	local profileLoaded = ClientState.GetProfile() ~= nil
	if animate and (forcePulse == true or (profileLoaded and lastUnlockedAuras ~= nil and unlocked > lastUnlockedAuras)) then
		pulseAurasButton()
	end
	if profileLoaded then
		lastUnlockedAuras = unlocked
	end
end

CelestialAuraClient.StateChanged:Connect(function()
	refreshAurasBadge(true, false)
end)

CelestialAuraClient.AuraUnlocked:Connect(function()
	refreshAurasBadge(true, true)
end)

ClientState.HydrationFailed:Connect(function(what: string, errorCode: string)
	if what == "Profile" then
		stardustAmount.Text = "Hors ligne"
		stardustAmount.TextColor3 = D.Muted
	else
		weatherLine.Text = "CIEL VOILÉ"
	end
	Toast.fromError({ ok = false, errorCode = errorCode })
end)

-- ============================================================================
-- 6. Global rare discoveries (fallback for V1 servers without GlobalAnnouncement)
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

	local remotesFolder = ReplicatedStorage:FindFirstChild("Remotes")
	if not (remotesFolder and remotesFolder:FindFirstChild("GlobalAnnouncement")) then
		Audio.PlayStinger("RareDiscovery")
		Toast.show(string.format("%s %s %s (%s) !", who, verb, name, rarityName), "Rare", 4.5)
	end
end)

-- ============================================================================
-- 7. Focus mode & Modal Respiration
-- ============================================================================

local function refreshVisibility()
	local showSecondary = (not focusActive) and (not modalOpen)
	weatherWrapper.Visible = showSecondary
	compassWrapper.Visible = showSecondary
	applyTeaseVisibility(false)
	if trackedSettingsButton and trackedSettingsButton.Parent then
		trackedSettingsButton.Visible = showSecondary
	end
	if not showSecondary then
		setTooltipVisible(false)
	end
	-- Keep Right Dock visible & clickable during modals, hidden only in full Focus mode.
	sideMenu.Visible = not focusActive
	stardustWrapper.Visible = not focusActive
end

table.insert(modalListeners, function()
	refreshVisibility()
end)

UIBus.FocusModeChanged:Connect(function(focused: boolean)
	focusActive = focused
	refreshVisibility()
end)

refreshVisibility()

-- ============================================================================
-- 8. Responsive Layout (Mobile / Tablet: ViewportSize.X < 900)
-- ============================================================================

local function applyResponsiveLayout()
	local camera = Workspace.CurrentCamera
	local viewport = if camera then camera.ViewportSize else Vector2.new(1280, 720)
	local compact = viewport.X < COMPACT_BREAKPOINT
	isCompact = compact

	local scale = math.max(hudScale.Scale, 0.01)
	local virtualW = viewport.X / scale

	-- Right Dock: lift anchor to Y = 0.42 and tighten to 48x368 (36x36 buttons, gap 4)
	-- so bottom stays strictly above the tactile Jump button and top stays clear of TopBar.
	local btnSize = if compact then DOCK_COMPACT_BTN_SIZE else DOCK_BTN_SIZE
	local iconSize = if compact then 22 else 26
	local gap = if compact then DOCK_COMPACT_GAP else DOCK_GAP
	local padX = if compact then DOCK_COMPACT_PAD_X else DOCK_PAD_X
	local padY = if compact then DOCK_COMPACT_PAD_Y else DOCK_PAD_Y
	local dockW = if compact then DOCK_COMPACT_W else DOCK_W
	local dockH = if compact then DOCK_COMPACT_H else DOCK_H
	local dockMarginRight = if compact then 8 else 12

	sideMenu.Size = UDim2.fromOffset(dockW, dockH)
	sideMenu.Position = UDim2.new(1, -dockMarginRight, if compact then 0.42 else 0.5, 0)
	sideMenuPadding.PaddingTop = UDim.new(0, padY)
	sideMenuPadding.PaddingBottom = UDim.new(0, padY)
	sideMenuPadding.PaddingLeft = UDim.new(0, padX)
	sideMenuPadding.PaddingRight = UDim.new(0, padX)
	sideMenuLayout.Padding = UDim.new(0, gap)

	for _, entry in ipairs(dockButtons) do
		entry.button.Size = UDim2.fromOffset(btnSize, btnSize)
		entry.icon.Size = UDim2.fromOffset(iconSize, iconSize)
	end

	-- Top-Center Weather pill + Compass: never touch top-left Stardust (+ Settings) or right Dock.
	local leftSafeEdge = Theme.EDGE_MARGIN + STARDUST_W + 6 + 34 + 12 -- 256 px
	local rightSafeEdge = dockW + dockMarginRight + 12
	local availSpan = math.max(180, math.floor(virtualW - leftSafeEdge - rightSafeEdge))
	local centeredSafeW = math.floor(math.min(virtualW - 2 * leftSafeEdge, virtualW - 2 * rightSafeEdge))

	if compact then
		local maxCap = math.min(300, availSpan)
		weatherMaxW = math.clamp(if centeredSafeW >= 180 then centeredSafeW else maxCap, 170, 300)
		weatherMinW = math.min(170, weatherMaxW)
		local compassW = math.clamp(if centeredSafeW >= 180 then centeredSafeW else maxCap, 170, 280)
		compassWrapper.Size = UDim2.fromOffset(compassW, COMPASS_H)
		weatherPadding.PaddingLeft = UDim.new(0, 10)
		weatherPadding.PaddingRight = UDim.new(0, 10)
		weatherLine.TextSize = 11
		weatherOrb.Size = UDim2.fromOffset(18, 18)
	else
		weatherMaxW = math.clamp(if centeredSafeW >= 230 then centeredSafeW else availSpan, 230, 540)
		weatherMinW = 230
		local compassW = math.clamp(if centeredSafeW >= 240 then centeredSafeW else availSpan, 240, COMPASS_W)
		compassWrapper.Size = UDim2.fromOffset(compassW, COMPASS_H)
		weatherPadding.PaddingLeft = UDim.new(0, 14)
		weatherPadding.PaddingRight = UDim.new(0, 14)
		weatherLine.TextSize = 12
		weatherOrb.Size = UDim2.fromOffset(22, 22)
	end

	-- Shift center slightly into the safe corridor only if the centered pill would ever touch Stardust.
	if centeredSafeW < weatherMaxW then
		local safeMidX = leftSafeEdge + (virtualW - leftSafeEdge - rightSafeEdge) * 0.5
		centerShiftX = math.round(safeMidX - virtualW * 0.5)
	else
		centerShiftX = 0
	end

	weatherSizeConstraint.MinSize = Vector2.new(weatherMinW, WEATHER_H)
	weatherSizeConstraint.MaxSize = Vector2.new(weatherMaxW, WEATHER_H)
	weatherLineConstraint.MaxSize = Vector2.new(math.max(110, weatherMaxW - 44), WEATHER_H)

	teaseSizeConstraint.MaxSize = Vector2.new(weatherMaxW, TEASE_H)
	teaseLabelConstraint.MaxSize = Vector2.new(math.max(110, weatherMaxW - 40), TEASE_H)
	teaseLabel.TextSize = if compact then 11 else 12
	teasePadding.PaddingLeft = UDim.new(0, if compact then 10 else 12)
	teasePadding.PaddingRight = UDim.new(0, if compact then 10 else 12)

	formatWeatherPillText()
	updateWeatherTeasePill()
	layoutTopStack(false)
	task.defer(syncWeatherWrapperWidth)
end

do
	local viewportConn: RBXScriptConnection? = nil
	local function bindCameraViewport()
		if viewportConn then
			viewportConn:Disconnect()
			viewportConn = nil
		end
		local camera = Workspace.CurrentCamera
		if camera then
			viewportConn = camera:GetPropertyChangedSignal("ViewportSize"):Connect(applyResponsiveLayout)
		end
		applyResponsiveLayout()
	end
	Workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(bindCameraViewport)
	hudScale:GetPropertyChangedSignal("Scale"):Connect(applyResponsiveLayout)
	bindCameraViewport()
end

-- ============================================================================
-- Boot
-- ============================================================================

do
	local intro: { { GuiObject | UDim2 } } = {
		{ stardustWrapper, UDim2.fromOffset(-10, 0) },
		{ weatherWrapper, UDim2.fromOffset(0, -10) },
		{ compassWrapper, UDim2.fromOffset(0, -10) },
		{ sideMenu, UDim2.fromOffset(10, 0) },
	}
	if not Settings.reducedMotion() then
		for i, entry in ipairs(intro) do
			local gui = entry[1] :: GuiObject
			local target = gui.Position
			gui.Position = target + (entry[2] :: UDim2)
			task.delay(0.06 * i, function()
				UIUtil.tween(gui, TweenInfo.new(0.55, Enum.EasingStyle.Quint, Enum.EasingDirection.Out), { Position = target })
			end)
		end
		task.delay(0.06 * #intro + 0.6, layoutTopStack, true)
	end
end

local existingProfile = ClientState.GetProfile()
if existingProfile then
	applyProfile(existingProfile, "Initial")
end
local existingWeather = ClientState.GetWeather()
if existingWeather then
	applyWeather(existingWeather, true)
end
updateWeatherTeasePill()
ClientState.Start()
CelestialAuraClient.Start()
refreshAurasBadge(false, false)
