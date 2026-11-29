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

return table.freeze(Theme)
