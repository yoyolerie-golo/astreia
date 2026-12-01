--!strict
--[[
	ASTREIA - Client UI Theme
	One place for every colour, font and size used by the client UI.
	Never hardcode a text colour in a widget: use Theme.Colors.Ink*.

	Layout is authored at REFERENCE_SIZE in offset pixels and mapped to the
	player's screen by one UIScale per ScreenGui (see UIUtil.attachAutoScale).
]]

local Theme = {}

Theme.REFERENCE_SIZE = Vector2.new(1280, 720)

Theme.Colors = table.freeze({
	-- Surfaces: deep twilight indigo glass
	Panel = Color3.fromRGB(28, 22, 52),
	PanelTop = Color3.fromRGB(52, 40, 92),
	PanelBottom = Color3.fromRGB(24, 18, 44),
	PanelHover = Color3.fromRGB(64, 50, 112),

	-- Lines
	Stroke = Color3.fromRGB(176, 156, 236),
	StrokeSoft = Color3.fromRGB(110, 94, 170),

	-- Text
	Ink = Color3.fromRGB(248, 242, 255),
	InkSoft = Color3.fromRGB(196, 186, 228),
	InkMuted = Color3.fromRGB(140, 128, 182),
	InkOnLight = Color3.fromRGB(40, 28, 70),

	-- Accents
	Stardust = Color3.fromRGB(255, 214, 128),
	StardustGlow = Color3.fromRGB(255, 240, 196),
	Luck = Color3.fromRGB(132, 238, 196),
	Danger = Color3.fromRGB(255, 120, 140),
	Warning = Color3.fromRGB(255, 190, 110),
	Success = Color3.fromRGB(140, 230, 170),
	Info = Color3.fromRGB(150, 196, 255),

	Shadow = Color3.fromRGB(8, 4, 22),
})

Theme.Fonts = table.freeze({
	Title = Font.new("rbxasset://fonts/families/FredokaOne.json", Enum.FontWeight.Regular),
	Body = Font.new("rbxasset://fonts/families/BuilderSans.json", Enum.FontWeight.Medium),
	BodyBold = Font.new("rbxasset://fonts/families/BuilderSans.json", Enum.FontWeight.Bold),
	Number = Font.new("rbxasset://fonts/families/FredokaOne.json", Enum.FontWeight.Regular),
})

-- One stroke weight for the whole screen (mixed weights look amateur).
Theme.STROKE = 2
Theme.CORNER = UDim.new(0, 14)
Theme.CORNER_PILL = UDim.new(1, 0)
Theme.PANEL_TRANSPARENCY = 0.18
Theme.EDGE_MARGIN = 16
-- 44pt touch target at 1280x720 reference on a 640x360 phone.
Theme.TOUCH = 64

Theme.Motion = table.freeze({
	Fast = TweenInfo.new(0.12, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
	Normal = TweenInfo.new(0.25, Enum.EasingStyle.Quint, Enum.EasingDirection.Out),
	Slow = TweenInfo.new(0.6, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut),
	Pop = TweenInfo.new(0.35, Enum.EasingStyle.Back, Enum.EasingDirection.Out),
	HoverScale = 1.06,
	PressScale = 0.94,
})

--[[
	ASTREIA Design System (V4 art direction, strict values).
	Every modal window: night-blue glass + vertical gradient, double gold
	frame (outer gold-gradient stroke + inner hairline), Merriweather caps
	titles with a gold rule under them, GothamMedium secondary text, round
	gold-rimmed close button on the top-right corner, inner cards with a
	1.5 px blue stroke that turns gold when highlighted and scale to 1.03 on
	hover. Builders live in Modules/Ornate.luau.
]]
Theme.DS = table.freeze({
	Colors = table.freeze({
		WindowBg = Color3.fromHex("#0D152B"),
		WindowTop = Color3.fromHex("#131E3D"),
		WindowBottom = Color3.fromHex("#080D1C"),
		Gold = Color3.fromHex("#E6C27A"),
		GoldLight = Color3.fromHex("#FFF0C2"),
		GoldDark = Color3.fromHex("#C89B4B"),
		GoldBright = Color3.fromHex("#FFD77A"),
		Title = Color3.fromHex("#F7E7C4"),
		Secondary = Color3.fromHex("#B8C7E8"),
		Muted = Color3.fromHex("#7D8DB3"),
		CloseBg = Color3.fromHex("#1A2442"),
		CardBg = Color3.fromHex("#14203F"),
		CardStroke = Color3.fromHex("#4A6599"),
		CardStrokeHot = Color3.fromHex("#FFD77A"),
		ButtonTop = Color3.fromHex("#F7D782"),
		ButtonBottom = Color3.fromHex("#C9953B"),
		ButtonText = Color3.fromHex("#0D152B"),
		Claimed = Color3.fromHex("#7FD8A0"),
		Emerald = Color3.fromHex("#3FBF8A"),
		Danger = Color3.fromRGB(255, 120, 140),
	}),
	Fonts = table.freeze({
		Title = Font.fromEnum(Enum.Font.Merriweather),
		TitleBold = Font.new("rbxasset://fonts/families/Merriweather.json", Enum.FontWeight.Bold),
		Body = Font.fromEnum(Enum.Font.GothamMedium),
		BodyBold = Font.fromEnum(Enum.Font.GothamBold),
	}),
	WindowTransparency = 0.12,
	WindowCorner = UDim.new(0, 14),
	OuterStroke = 2,
	OuterStrokeTransparency = 0.15,
	InnerInset = 10,
	InnerStroke = 1,
	InnerStrokeTransparency = 0.6,
	CardTransparency = 0.25,
	CardCorner = UDim.new(0, 10),
	CardStroke = 1.5,
	CardStrokeHot = 2.5,
	HoverScale = 1.03,
	TitleStrokeTransparency = 0.7,
})

return table.freeze(Theme)
