--!strict
--[[
	ASTREIA - Ornate UI kit (V4 Design System)
	Builders that apply Theme.DS exactly (see Theme.luau). Used by
	DailyAndCodesUI, TradeUI, RobuxShopUI and TutorialUI.

		local window = Ornate.frame({ Size = ..., Parent = ... })   -- modal window
		Ornate.title(window, "DAILY LOGIN", 40, 22)                  -- caps title + gold rule
		local card, stroke = Ornate.card({ Size = ..., Parent = ... }, highlighted)
		Ornate.hover(card)                                           -- scale 1.03 on hover
		Ornate.setHighlight(stroke, true)
		Ornate.goldButton({ text = "REDEEM", size = Vector2.new(170, 50), parent = ... })
		Ornate.closeButton(window)                                   -- round X on the corner
		Ornate.star(parent, 28, Color3)                              -- four-point star
]]

local TweenService = game:GetService("TweenService")

local Theme = require(script.Parent.Theme)
local UIUtil = require(script.Parent.UIUtil)

local create = UIUtil.create
local DS = Theme.DS
local D = DS.Colors

local Ornate = {}

-- Legacy names kept for the V4 scripts, mapped onto the design system.
Ornate.Colors = table.freeze({
	Night = D.WindowBg,
	NightDeep = D.WindowBottom,
	NightSoft = D.CardBg,
	Gold = D.Gold,
	GoldBright = D.GoldBright,
	GoldDeep = D.GoldDark,
	Ink = D.Title,
	InkSoft = D.Secondary,
	InkMuted = D.Muted,
	Success = D.Claimed,
	Danger = D.Danger,
	CardStroke = D.CardStroke,
})

Ornate.Fonts = table.freeze({
	Title = DS.Fonts.Title,
	TitleBold = DS.Fonts.TitleBold,
	Serif = DS.Fonts.Body,
	SerifBold = DS.Fonts.BodyBold,
})

-- ============================================================================
-- Small shapes
-- ============================================================================

-- Four-point star: two crossed bars tapering to transparent tips + soft glow.
function Ornate.star(parent: Instance, size: number, color: Color3, rotation: number?, z: number?): Frame
	local zi = z or 1
	local holder: Frame = create("Frame", {
		Name = "Star",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Size = UDim2.fromOffset(size, size),
		Rotation = rotation or 0,
		ZIndex = zi,
		Parent = parent,
	})
	create("Frame", {
		Name = "Glow",
		BackgroundColor3 = color,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(0.55, 0.55),
		ZIndex = zi,
		Parent = holder,
	}, {
		UIUtil.corner(UDim.new(1, 0)),
		create("UIGradient", { Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 1), NumberSequenceKeypoint.new(0.5, 0.55), NumberSequenceKeypoint.new(1, 1) }) }),
	})
	for _, r in { 0, 90 } do
		create("Frame", {
			BackgroundColor3 = color,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.fromScale(1, 0.16),
			Rotation = r,
			ZIndex = zi,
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
	create("Frame", {
		BackgroundColor3 = Color3.new(1, 1, 1),
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(0.16, 0.16),
		Rotation = 45,
		ZIndex = zi,
		Parent = holder,
	}, { UIUtil.corner(UDim.new(0.2, 0)) })
	return holder
end

-- Thin gold line, optionally fading out at either end.
function Ornate.line(parent: Instance, props: { [string]: any }, fadeLeft: boolean?, fadeRight: boolean?): Frame
	props.BackgroundColor3 = props.BackgroundColor3 or D.Gold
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

local function goldStroke(parent: Instance, thickness: number, transparency: number): UIStroke
	return create("UIStroke", {
		Color = D.Gold,
		Thickness = thickness,
		Transparency = transparency,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		Parent = parent,
	})
end

-- ============================================================================
-- Window
-- ============================================================================

--[[
	Modal window: #0D152B at 0.08 + vertical gradient #0D152B -> #131E3A (Rotation 90),
	corner 10, outer #E6C27A stroke (1.5 px, 0.25), inner decorative border inset 4 px
	(1 px #E6C27A stroke at 0.65), and small gold stars in the corners.
]]
function Ornate.frame(props: { [string]: any }, opts: { corners: boolean?, glow: boolean? }?): Frame
	props.BackgroundColor3 = props.BackgroundColor3 or Color3.new(1, 1, 1)
	props.BackgroundTransparency = props.BackgroundTransparency or DS.WindowTransparency
	local frame: Frame = create("Frame", props)
	create("UICorner", { CornerRadius = DS.WindowCorner, Parent = frame })
	create("UIGradient", {
		-- Base colour is white so the gradient paints the exact #0D152B -> #131E3A colours.
		Color = ColorSequence.new(D.WindowTop, D.WindowBottom),
		Rotation = 90,
		Parent = frame,
	})
	local stroke = goldStroke(frame, DS.OuterStroke, DS.OuterStrokeTransparency)
	stroke.Name = "OuterStroke"
	local z = (props.ZIndex or 1) + 1
	local insetTotal = DS.InnerInset * 2
	create("Frame", {
		Name = "InnerBorder",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.new(1, -insetTotal, 1, -insetTotal),
		ZIndex = z,
		Parent = frame,
	}, {
		create("UICorner", { CornerRadius = UDim.new(0, math.max(2, DS.WindowCorner.Offset - DS.InnerInset)) }),
		create("UIStroke", {
			Color = D.Gold,
			Thickness = DS.InnerStroke,
			Transparency = DS.InnerStrokeTransparency,
			ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		}),
	})
	if not opts or opts.corners ~= false then
		for _, p in { Vector2.new(0, 0), Vector2.new(1, 0), Vector2.new(0, 1), Vector2.new(1, 1) } do
			local s = Ornate.star(frame, 20, D.GoldBright, 0, z + 1)
			s.Position = UDim2.new(p.X, if p.X == 0 then 12 else -12, p.Y, if p.Y == 0 then 12 else -12)
			local s2 = Ornate.star(frame, 8, D.Gold, 45, z + 1)
			s2.Position = UDim2.new(p.X, if p.X == 0 then 28 else -28, p.Y, if p.Y == 0 then 8 else -8)
			local s3 = Ornate.star(frame, 8, D.Gold, 45, z + 1)
			s3.Position = UDim2.new(p.X, if p.X == 0 then 8 else -8, p.Y, if p.Y == 0 then 28 else -28)
		end
	end
	return frame
end

--[[
	Window title: Merriweather CAPS #F7E7C4, TextStrokeTransparency 0.7,
	centred at the top, gold horizontal rule (with a star) under it.
]]
function Ornate.title(parent: Instance, text: string, textSize: number, y: number, z: number?): TextLabel
	local zi = z or 5
	local label: TextLabel = create("TextLabel", {
		Name = "Title",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, y),
		Size = UDim2.new(1, -120, 0, textSize + 6),
		FontFace = DS.Fonts.Title,
		Text = string.upper(text),
		TextColor3 = D.Title,
		TextSize = textSize,
		TextStrokeColor3 = D.WindowBottom,
		TextStrokeTransparency = DS.TitleStrokeTransparency,
		ZIndex = zi,
		Parent = parent,
	})
	local ruleY = y + textSize + 14
	Ornate.line(parent, {
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(0.5, -12, 0, ruleY),
		Size = UDim2.new(0.36, 0, 0, 1),
		ZIndex = zi,
	}, true, false)
	Ornate.line(parent, {
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.new(0.5, 12, 0, ruleY),
		Size = UDim2.new(0.36, 0, 0, 1),
		ZIndex = zi,
	}, false, true)
	local s = Ornate.star(parent, 18, D.GoldBright, 0, zi)
	s.Position = UDim2.new(0.5, 0, 0, ruleY)
	return label
end

-- Section heading "— PROMO CODES —" with diamonds at the line ends.
function Ornate.heading(parent: Instance, text: string, textSize: number, y: number, z: number?): TextLabel
	local zi = z or 5
	local label: TextLabel = create("TextLabel", {
		Name = "Heading",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, y),
		Size = UDim2.fromOffset(10, textSize + 4),
		AutomaticSize = Enum.AutomaticSize.X,
		FontFace = DS.Fonts.Title,
		Text = string.upper(text),
		TextColor3 = D.Title,
		TextSize = textSize,
		TextStrokeColor3 = D.WindowBottom,
		TextStrokeTransparency = DS.TitleStrokeTransparency,
		ZIndex = zi,
		Parent = parent,
	})
	local midY = y + (textSize + 4) / 2
	local gap = math.floor(#text * textSize * 0.36) + 24
	for side = -1, 1, 2 do
		Ornate.line(parent, {
			AnchorPoint = Vector2.new(if side < 0 then 1 else 0, 0.5),
			Position = UDim2.new(0.5, side * gap, 0, midY),
			Size = UDim2.new(0.2, 0, 0, 1),
			ZIndex = zi,
		}, side < 0, side > 0)
		diamond(parent, 7, UDim2.new(0.5, side * gap, 0, midY), D.GoldBright, zi)
	end
	return label
end

-- ============================================================================
-- Cards
-- ============================================================================

--[[
	Inner card (items, days, gamepasses): #14203F at 0.25, corner 10,
	1.5 px #4A6599 stroke, #FFD77A when highlighted.
]]
function Ornate.card(props: { [string]: any }, highlighted: boolean?): (Frame, UIStroke)
	props.BackgroundColor3 = props.BackgroundColor3 or D.CardBg
	props.BackgroundTransparency = props.BackgroundTransparency or DS.CardTransparency
	local className = props.ClassName or "Frame"
	props.ClassName = nil
	local frame = create(className, props)
	create("UICorner", { CornerRadius = DS.CardCorner, Parent = frame })
	local stroke: UIStroke = create("UIStroke", {
		Name = "CardStroke",
		Color = if highlighted then D.CardStrokeHot else D.CardStroke,
		Thickness = if highlighted then DS.CardStrokeHot else DS.CardStroke,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		Parent = frame,
	})
	return frame, stroke
end

function Ornate.setHighlight(stroke: UIStroke, highlighted: boolean)
	stroke.Color = if highlighted then D.CardStrokeHot else D.CardStroke
	stroke.Thickness = if highlighted then DS.CardStrokeHot else DS.CardStroke
end

-- Scale to DS.HoverScale (1.03) while the mouse is over the object.
function Ornate.hover(target: GuiObject): UIScale
	local scale = target:FindFirstChildOfClass("UIScale") or create("UIScale", { Parent = target })
	local info = TweenInfo.new(0.15, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
	target.MouseEnter:Connect(function()
		TweenService:Create(scale, info, { Scale = DS.HoverScale }):Play()
	end)
	target.MouseLeave:Connect(function()
		TweenService:Create(scale, info, { Scale = 1 }):Play()
	end)
	return scale
end

-- ============================================================================
-- Buttons
-- ============================================================================

export type GoldButtonOptions = {
	text: string,
	size: Vector2,
	parent: Instance?,
	position: UDim2?,
	anchor: Vector2?,
	textSize: number?,
	z: number?,
	layoutOrder: number?,
}

export type SecondaryButtonOptions = GoldButtonOptions

-- Primary CTA button (Or Champagne): gradient #E6C27A -> #C69D52, #0D152B GothamBold, corner 8.
-- (A glow must be a sibling placed behind it: children always draw on top.)
function Ornate.goldButton(o: GoldButtonOptions): TextButton
	local button: TextButton = create("TextButton", {
		Name = "GoldButton",
		AutoButtonColor = false,
		AnchorPoint = o.anchor or Vector2.zero,
		Position = o.position or UDim2.new(),
		Size = UDim2.fromOffset(o.size.X, o.size.Y),
		BackgroundColor3 = Color3.new(1, 1, 1),
		BackgroundTransparency = 0,
		FontFace = DS.Fonts.BodyBold,
		Text = o.text,
		TextColor3 = D.ButtonText,
		TextSize = o.textSize or 20,
		LayoutOrder = o.layoutOrder or 0,
		ZIndex = o.z or 5,
	}, {
		create("UICorner", { CornerRadius = DS.ButtonCorner }),
		create("UIGradient", {
			Name = "Fill",
			Color = ColorSequence.new(D.ButtonTop, D.ButtonBottom),
			Rotation = 90,
		}),
		create("UIStroke", {
			Color = D.GoldLight,
			Thickness = 1,
			Transparency = 0.35,
			ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		}),
	})
	button:SetAttribute("BaseBgTransparency", 0)
	if o.parent then
		button.Parent = o.parent
	end
	return button
end

-- Secondary button: #162240 at 0.2, #E6C27A 1 px border at 0.5, #F5F0E6 GothamMedium, corner 8.
function Ornate.secondaryButton(o: SecondaryButtonOptions): TextButton
	local button: TextButton = create("TextButton", {
		Name = "SecondaryButton",
		AutoButtonColor = false,
		AnchorPoint = o.anchor or Vector2.zero,
		Position = o.position or UDim2.new(),
		Size = UDim2.fromOffset(o.size.X, o.size.Y),
		BackgroundColor3 = D.SecondaryBg,
		BackgroundTransparency = DS.SecondaryTransparency,
		FontFace = DS.Fonts.Body,
		Text = o.text,
		TextColor3 = D.SecondaryText,
		TextSize = o.textSize or 16,
		LayoutOrder = o.layoutOrder or 0,
		ZIndex = o.z or 5,
	}, {
		create("UICorner", { CornerRadius = DS.ButtonCorner }),
		create("UIStroke", {
			Color = D.SecondaryStroke,
			Thickness = 1,
			Transparency = DS.SecondaryStrokeTransparency,
			ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		}),
	})
	button:SetAttribute("BaseBgTransparency", DS.SecondaryTransparency)
	if o.parent then
		button.Parent = o.parent
	end
	return button
end

-- Round close button sitting on the window's top-right corner:
-- #162240 fill at 0.2, 1.5 px #E6C27A rim, gold X.
function Ornate.closeButton(parent: Instance, z: number?): TextButton
	local button: TextButton = create("TextButton", {
		Name = "Close",
		AutoButtonColor = false,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(1, 0),
		Size = UDim2.fromOffset(44, 44),
		BackgroundColor3 = D.SecondaryBg,
		BackgroundTransparency = DS.SecondaryTransparency,
		FontFace = DS.Fonts.BodyBold,
		Text = "X",
		TextColor3 = D.Gold,
		TextSize = 18,
		ZIndex = z or 10,
		Parent = parent,
	}, {
		create("UICorner", { CornerRadius = UDim.new(1, 0) }),
		create("UIStroke", {
			Color = D.Gold,
			Thickness = DS.OuterStroke,
			Transparency = DS.OuterStrokeTransparency,
			ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		}),
	})
	return button
end

return Ornate
