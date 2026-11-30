--!strict
--[[
	ASTREIA - Ornate UI kit (V4)
	The "celestial manuscript" look from the reference art: deep night-blue
	translucent glass, a double gold border, four-point stars in the corners,
	serif capitals for titles with gold flourishes on each side.
	Used by DailyAndCodesUI (and later TradeUI / RobuxShopUI).

		local frame = Ornate.frame({ Size = ..., Parent = ... })   -> Frame (content goes inside)
		Ornate.title(frame, "CONNEXION QUOTIDIENNE", 44, 20)        -> TextLabel
		Ornate.star(parent, 28, Color3, rotation?)                  -> Frame (four-point star)
		Ornate.goldButton({ text = "VALIDER", size = Vector2.new(170, 50), parent = ... })
		Ornate.closeButton(parent)                                  -> TextButton
]]

local UIUtil = require(script.Parent.UIUtil)

local create = UIUtil.create

local Ornate = {}

Ornate.Colors = table.freeze({
	Night = Color3.fromRGB(18, 22, 52),
	NightDeep = Color3.fromRGB(10, 12, 32),
	NightSoft = Color3.fromRGB(34, 38, 84),
	Gold = Color3.fromRGB(232, 196, 120),
	GoldBright = Color3.fromRGB(255, 226, 150),
	GoldDeep = Color3.fromRGB(176, 132, 64),
	Ink = Color3.fromRGB(246, 238, 220),
	InkSoft = Color3.fromRGB(196, 190, 214),
	InkMuted = Color3.fromRGB(132, 128, 160),
	Success = Color3.fromRGB(150, 230, 170),
	Danger = Color3.fromRGB(255, 120, 140),
})

-- Serif capitals like the reference ("DAILY LOGIN", "CELESTIAL TRADE").
Ornate.Fonts = table.freeze({
	Title = Font.fromEnum(Enum.Font.Antique),
	Serif = Font.fromEnum(Enum.Font.Merriweather),
	SerifBold = Font.new("rbxasset://fonts/families/Merriweather.json", Enum.FontWeight.Bold),
})

local C = Ornate.Colors

-- Four-point star: two crossed bars that taper to transparent tips, plus a soft glow.
function Ornate.star(parent: Instance, size: number, color: Color3, rotation: number?, z: number?): Frame
	local holder: Frame = create("Frame", {
		Name = "Star",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Size = UDim2.fromOffset(size, size),
		Rotation = rotation or 0,
		ZIndex = z or 1,
		Parent = parent,
	})
	create("Frame", {
		Name = "Glow",
		BackgroundColor3 = color,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(0.55, 0.55),
		ZIndex = z or 1,
		Parent = holder,
	}, {
		UIUtil.corner(UDim.new(1, 0)),
		create("UIGradient", {
			Transparency = NumberSequence.new({
				NumberSequenceKeypoint.new(0, 0.55),
				NumberSequenceKeypoint.new(1, 1),
			}),
		}),
	})
	for _, r in { 0, 90 } do
		create("Frame", {
			BackgroundColor3 = color,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.fromScale(1, 0.16),
			Rotation = r,
			ZIndex = z or 1,
			Parent = holder,
		}, {
			UIUtil.corner(UDim.new(1, 0)),
			create("UIGradient", {
				Transparency = NumberSequence.new({
					NumberSequenceKeypoint.new(0, 1),
					NumberSequenceKeypoint.new(0.3, 0.35),
					NumberSequenceKeypoint.new(0.5, 0),
					NumberSequenceKeypoint.new(0.7, 0.35),
					NumberSequenceKeypoint.new(1, 1),
				}),
			}),
		})
	end
	-- Bright core
	create("Frame", {
		BackgroundColor3 = Color3.new(1, 1, 1),
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(0.16, 0.16),
		Rotation = 45,
		ZIndex = z or 1,
		Parent = holder,
	}, { UIUtil.corner(UDim.new(0.2, 0)) })
	return holder
end

-- Thin gold line fading out at one end, used for title flourishes and dividers.
function Ornate.line(parent: Instance, props: { [string]: any }, fadeLeft: boolean?, fadeRight: boolean?): Frame
	props.BackgroundColor3 = props.BackgroundColor3 or C.Gold
	props.BorderSizePixel = 0
	props.Parent = parent
	local line: Frame = create("Frame", props)
	create("UIGradient", {
		Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, if fadeLeft then 1 else 0),
			NumberSequenceKeypoint.new(0.5, 0),
			NumberSequenceKeypoint.new(1, if fadeRight then 1 else 0),
		}),
		Parent = line,
	})
	return line
end

local function diamond(parent: Instance, size: number, pos: UDim2, color: Color3, z: number)
	create("Frame", {
		BackgroundColor3 = color,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = pos,
		Size = UDim2.fromOffset(size, size),
		Rotation = 45,
		ZIndex = z,
		Parent = parent,
	})
end

--[[
	Night-blue glass with a double gold border and corner stars.
	Returns the outer frame; put content inside (it has no padding).
]]
function Ornate.frame(props: { [string]: any }, opts: { corners: boolean?, glow: boolean? }?): Frame
	props.BackgroundColor3 = props.BackgroundColor3 or C.Night
	props.BackgroundTransparency = props.BackgroundTransparency or 0.08
	local frame: Frame = create("Frame", props)
	UIUtil.corner(UDim.new(0, 18)).Parent = frame
	create("UIGradient", {
		Color = ColorSequence.new({
			ColorSequenceKeypoint.new(0, C.NightSoft),
			ColorSequenceKeypoint.new(0.55, C.Night),
			ColorSequenceKeypoint.new(1, C.NightDeep),
		}),
		Rotation = 90,
		Parent = frame,
	})
	create("UIStroke", {
		Color = C.Gold,
		Thickness = 2.5,
		Transparency = 0.05,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		Parent = frame,
	})
	-- Inner hairline border
	create("Frame", {
		Name = "InnerBorder",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.new(1, -16, 1, -16),
		ZIndex = (props.ZIndex or 1) + 1,
		Parent = frame,
	}, {
		UIUtil.corner(UDim.new(0, 12)),
		create("UIStroke", { Color = C.GoldDeep, Thickness = 1, Transparency = 0.25 }),
	})
	if not opts or opts.corners ~= false then
		local z = (props.ZIndex or 1) + 2
		for _, p in { Vector2.new(0, 0), Vector2.new(1, 0), Vector2.new(0, 1), Vector2.new(1, 1) } do
			local s = Ornate.star(frame, 22, C.GoldBright, 0, z)
			s.Position = UDim2.new(p.X, if p.X == 0 then 14 else -14, p.Y, if p.Y == 0 then 14 else -14)
			-- small satellite stars
			local s2 = Ornate.star(frame, 9, C.Gold, 45, z)
			s2.Position = UDim2.new(p.X, if p.X == 0 then 32 else -32, p.Y, if p.Y == 0 then 9 else -9)
			local s3 = Ornate.star(frame, 9, C.Gold, 45, z)
			s3.Position = UDim2.new(p.X, if p.X == 0 then 9 else -9, p.Y, if p.Y == 0 then 32 else -32)
		end
	end
	return frame
end

-- Centered serif title with gold flourishes and a diamond under it.
function Ornate.title(parent: Instance, text: string, textSize: number, y: number, z: number?): TextLabel
	local zi = z or 5
	local label: TextLabel = create("TextLabel", {
		Name = "Title",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, y),
		Size = UDim2.new(1, -120, 0, textSize + 6),
		FontFace = Ornate.Fonts.Title,
		Text = text,
		TextColor3 = C.GoldBright,
		TextSize = textSize,
		ZIndex = zi,
		Parent = parent,
	}, {
		create("UIGradient", {
			Color = ColorSequence.new({
				ColorSequenceKeypoint.new(0, Color3.fromRGB(255, 244, 210)),
				ColorSequenceKeypoint.new(1, C.Gold),
			}),
			Rotation = 90,
		}),
		create("UIStroke", { Color = C.NightDeep, Thickness = 1.5, Transparency = 0.4, ApplyStrokeMode = Enum.ApplyStrokeMode.Contextual }),
	})
	-- Underline with a centre diamond
	local underY = y + textSize + 12
	Ornate.line(parent, {
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(0.5, -10, 0, underY),
		Size = UDim2.new(0.34, 0, 0, 1),
		ZIndex = zi,
	}, true, false)
	Ornate.line(parent, {
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.new(0.5, 10, 0, underY),
		Size = UDim2.new(0.34, 0, 0, 1),
		ZIndex = zi,
	}, false, true)
	local s = Ornate.star(parent, 18, C.GoldBright, 0, zi)
	s.Position = UDim2.new(0.5, 0, 0, underY)
	return label
end

-- Smaller section heading "— PROMO CODES —" with diamonds at the line ends.
function Ornate.heading(parent: Instance, text: string, textSize: number, y: number, z: number?): TextLabel
	local zi = z or 5
	local label: TextLabel = create("TextLabel", {
		Name = "Heading",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, y),
		Size = UDim2.fromOffset(10, textSize + 4),
		AutomaticSize = Enum.AutomaticSize.X,
		FontFace = Ornate.Fonts.Title,
		Text = text,
		TextColor3 = C.GoldBright,
		TextSize = textSize,
		ZIndex = zi,
		Parent = parent,
	})
	local midY = y + (textSize + 4) / 2
	for side = -1, 1, 2 do
		Ornate.line(parent, {
			AnchorPoint = Vector2.new(if side < 0 then 1 else 0, 0.5),
			Position = UDim2.new(0.5, side * 150, 0, midY),
			Size = UDim2.new(0.22, 0, 0, 1),
			ZIndex = zi,
		}, side < 0, side > 0)
		diamond(parent, 7, UDim2.new(0.5, side * 150, 0, midY), C.GoldBright, zi)
	end
	return label
end

export type GoldButtonOptions = {
	text: string,
	size: Vector2,
	parent: Instance?,
	position: UDim2?,
	anchor: Vector2?,
	textSize: number?,
	z: number?,
}

-- Gold gradient pill with dark serif text and a shimmer gradient you can animate.
function Ornate.goldButton(o: GoldButtonOptions): TextButton
	local button: TextButton = create("TextButton", {
		Name = "GoldButton",
		AutoButtonColor = false,
		AnchorPoint = o.anchor or Vector2.zero,
		Position = o.position or UDim2.new(),
		Size = UDim2.fromOffset(o.size.X, o.size.Y),
		BackgroundColor3 = Color3.new(1, 1, 1),
		FontFace = Ornate.Fonts.Title,
		Text = o.text,
		TextColor3 = Color3.fromRGB(58, 36, 18),
		TextSize = o.textSize or 24,
		ZIndex = o.z or 5,
	}, {
		UIUtil.corner(UDim.new(0, 12)),
		create("UIGradient", {
			Name = "Fill",
			Color = ColorSequence.new({
				ColorSequenceKeypoint.new(0, Color3.fromRGB(255, 236, 170)),
				ColorSequenceKeypoint.new(0.5, Color3.fromRGB(240, 200, 110)),
				ColorSequenceKeypoint.new(1, Color3.fromRGB(200, 150, 70)),
			}),
			Rotation = 90,
		}),
		create("UIStroke", {
			Color = Color3.fromRGB(255, 240, 190),
			Thickness = 1.5,
			Transparency = 0.2,
			ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		}),
	})
	if o.parent then
		button.Parent = o.parent
	end
	return button
end

-- Round gold "X" that sits on a frame's top-right corner.
function Ornate.closeButton(parent: Instance, z: number?): TextButton
	local button: TextButton = create("TextButton", {
		Name = "Close",
		AutoButtonColor = false,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(1, -4, 0, 4),
		Size = UDim2.fromOffset(48, 48),
		BackgroundColor3 = C.NightDeep,
		FontFace = Ornate.Fonts.Title,
		Text = "X",
		TextColor3 = C.GoldBright,
		TextSize = 24,
		ZIndex = z or 10,
		Parent = parent,
	}, {
		UIUtil.corner(UDim.new(1, 0)),
		create("UIStroke", { Color = C.Gold, Thickness = 2.5, ApplyStrokeMode = Enum.ApplyStrokeMode.Border }),
	})
	return button
end

return Ornate
