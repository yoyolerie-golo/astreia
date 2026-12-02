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
	-- Surfaces: deep twilight night-blue glass (synchronized with Theme.DS)
	Panel = Color3.fromHex("#0D152B"),
	PanelTop = Color3.fromHex("#131E3A"),
	PanelBottom = Color3.fromHex("#0D152B"),
	PanelHover = Color3.fromHex("#162240"),

	-- Lines
	Stroke = Color3.fromHex("#E6C27A"),
	StrokeSoft = Color3.fromHex("#3D5380"),

	-- Text
	Ink = Color3.fromHex("#F5F0E6"),
	InkSoft = Color3.fromHex("#C8D3E8"),
	InkMuted = Color3.fromHex("#8494B5"),
	InkOnLight = Color3.fromHex("#0D152B"),

	-- Accents
	Stardust = Color3.fromHex("#E6C27A"),
	StardustGlow = Color3.fromHex("#F5E6C4"),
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
Theme.CORNER = UDim.new(0, 8)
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
	ASTREIA Design System (strict numeric charter).
	Every modal window: night-blue glass (#0D152B at 0.08 -> #131E3A vertical gradient),
	double gold frame (#E6C27A outer 1.5 px at 0.25 + inner 1 px at 0.65 inset 4 px),
	Merriweather caps titles with a gold rule under them, GothamMedium secondary text,
	Or Champagne primary buttons (#E6C27A -> #C69D52, #0D152B GothamBold),
	and midnight-blue gold-rimmed secondary buttons (#162240 at 0.2, #E6C27A at 0.5).
	Builders live in Modules/Ornate.luau and Modules/Widgets.luau.
]]
Theme.DS = table.freeze({
	Colors = table.freeze({
		WindowBg = Color3.fromHex("#0D152B"),
		WindowTop = Color3.fromHex("#0D152B"),
		WindowBottom = Color3.fromHex("#131E3A"),
		Gold = Color3.fromHex("#E6C27A"),
		GoldDark = Color3.fromHex("#C69D52"),
		GoldLight = Color3.fromHex("#F5E6C4"),
		GoldBright = Color3.fromHex("#E6C27A"),
		Title = Color3.fromHex("#F5F0E6"),
		Secondary = Color3.fromHex("#C8D3E8"),
		Muted = Color3.fromHex("#8494B5"),
		CloseBg = Color3.fromHex("#162240"),
		CardBg = Color3.fromHex("#121C36"),
		CardStroke = Color3.fromHex("#3D5380"),
		CardStrokeHot = Color3.fromHex("#E6C27A"),
		ButtonTop = Color3.fromHex("#E6C27A"),
		ButtonBottom = Color3.fromHex("#C69D52"),
		ButtonText = Color3.fromHex("#0D152B"),
		SecondaryBg = Color3.fromHex("#162240"),
		SecondaryStroke = Color3.fromHex("#E6C27A"),
		SecondaryText = Color3.fromHex("#F5F0E6"),
		Claimed = Color3.fromHex("#C69D52"),
		Emerald = Color3.fromHex("#E6C27A"),
		Danger = Color3.fromRGB(255, 120, 140),
	}),
	Fonts = table.freeze({
		Title = Font.fromEnum(Enum.Font.Merriweather),
		TitleBold = Font.new("rbxasset://fonts/families/Merriweather.json", Enum.FontWeight.Bold),
		Body = Font.fromEnum(Enum.Font.GothamMedium),
		BodyBold = Font.fromEnum(Enum.Font.GothamBold),
	}),
	WindowTransparency = 0.08,
	WindowCorner = UDim.new(0, 10),
	OuterStroke = 1.5,
	OuterStrokeTransparency = 0.25,
	InnerInset = 4,
	InnerStroke = 1,
	InnerStrokeTransparency = 0.65,
	CardTransparency = 0.16,
	CardCorner = UDim.new(0, 8),
	CardStroke = 1.5,
	CardStrokeHot = 2.5,
	ButtonCorner = UDim.new(0, 8),
	ModalPadding = 16,
	SecondaryTransparency = 0.2,
	SecondaryStrokeTransparency = 0.5,
	HoverScale = 1.03,
	TitleStrokeTransparency = 0.7,
})

return table.freeze(Theme)
