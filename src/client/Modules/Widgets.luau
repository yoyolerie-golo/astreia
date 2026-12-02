--!strict
--[[
	ASTREIA - Shared widgets (Phase 3)
		Widgets.starOrb(parent, star, size, { silhouette = true })
		Widgets.button({ text, color, size, ... })  -> TextButton (call UIUtil.bindButton)
		Widgets.chip(parent, text, color)
		Widgets.stardustTag(parent, amount)      -- Stardust icon + number, for prices
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config"))
local Theme = require(script.Parent.Theme)
local UIUtil = require(script.Parent.UIUtil)
local Icons = require(script.Parent.Icons)

local create = UIUtil.create
local Colors = Theme.Colors

local Widgets = {}

local SILHOUETTE = Color3.fromRGB(10, 7, 22)

-- Small four-point sparkle (two crossed bars).
function Widgets.sparkle(parent: Instance, sizeScale: number, color: Color3, z: number): Frame
	local holder: Frame = create("Frame", {
		Name = "Sparkle",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(sizeScale, sizeScale),
		ZIndex = z,
		Parent = parent,
	})
	for _, rotation in { 0, 90 } do
		create("Frame", {
			BackgroundColor3 = color,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.fromScale(1, 0.14),
			Rotation = rotation,
			ZIndex = z,
			Parent = holder,
		}, { UIUtil.corner(UDim.new(1, 0)) })
	end
	return holder
end

--[[
	A star "portrait": glowing orb in AuraColor -> SecondaryColor with a sparkle,
	ringed by its rarity colour. silhouette = black shape with a faint rim,
	used for undiscovered entries in the Constellation Index.
]]
function Widgets.starOrb(parent: Instance, star: any, size: number, opts: { silhouette: boolean?, z: number? }?): Frame
	local silhouette = opts ~= nil and opts.silhouette == true
	local z = (opts and opts.z) or 5
	local rarity = Config.RaritiesById[star.Rarity]
	local rarityColor = if rarity then rarity.Color else Colors.Stroke

	local holder: Frame = create("Frame", {
		Name = "StarOrb",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Size = UDim2.fromOffset(size, size),
		ZIndex = z,
		Parent = parent,
	})

	-- Halo
	create("Frame", {
		Name = "Halo",
		BackgroundColor3 = if silhouette then SILHOUETTE else star.AuraColor,
		BackgroundTransparency = if silhouette then 0.6 else 0.75,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(1.25, 1.25),
		ZIndex = z,
		Parent = holder,
	}, {
		UIUtil.corner(UDim.new(1, 0)),
		create("UIGradient", {
			Transparency = NumberSequence.new({
				NumberSequenceKeypoint.new(0, 0.2),
				NumberSequenceKeypoint.new(1, 1),
			}),
			Rotation = 90,
		}),
	})

	local core: Frame = create("Frame", {
		Name = "Core",
		BackgroundColor3 = if silhouette then SILHOUETTE else Color3.new(1, 1, 1),
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(0.82, 0.82),
		ZIndex = z + 1,
		Parent = holder,
	}, {
		UIUtil.corner(UDim.new(1, 0)),
		create("UIStroke", {
			Color = if silhouette then Colors.StrokeSoft else rarityColor,
			Thickness = Theme.STROKE,
			Transparency = if silhouette then 0.55 else 0.05,
		}),
	})
	if not silhouette then
		create("UIGradient", {
			Color = ColorSequence.new(star.SecondaryColor, star.AuraColor),
			Rotation = 45,
			Parent = core,
		})
	end

	Widgets.sparkle(core, 0.55, if silhouette then Color3.fromRGB(28, 22, 48) else Color3.new(1, 1, 1), z + 2)

	if silhouette then
		create("TextLabel", {
			Name = "Unknown",
			BackgroundTransparency = 1,
			Size = UDim2.fromScale(1, 1),
			FontFace = Theme.Fonts.Title,
			Text = "?",
			TextColor3 = Colors.InkMuted,
			TextTransparency = 0.3,
			TextSize = math.floor(size * 0.38),
			ZIndex = z + 3,
			Parent = core,
		})
	end

	return holder
end

--[[
	3D star portrait: delegates to StarViewport.create so every portrait shares
	the single centralized RenderStepped loop, bounding-box framing, 3D obsidian
	silhouettes and procedural 3D fallbacks.
]]
local StarViewport = require(script.Parent.Parent:WaitForChild("StarViewport"))

function Widgets.starPortrait(parent: Instance, star: any, size: number, opts: { silhouette: boolean?, z: number?, mutationId: string? }?): GuiObject
	local portraitSize = math.max(16, math.floor(size * 1.35 + 0.5))
	local viewport = StarViewport.create(parent, star, portraitSize, {
		silhouette = opts and opts.silhouette,
		mutationId = opts and opts.mutationId,
		z = (opts and opts.z) or 5,
		anchor = Vector2.new(0.5, 0.5),
		position = UDim2.fromScale(0.5, 0.5),
	})
	viewport.Name = "StarPortrait"
	return viewport
end

export type ButtonVariant = "primary" | "secondary" | "danger"

export type ButtonOptions = {
	text: string,
	variant: ButtonVariant?,
	color: Color3?,
	textColor: Color3?,
	size: Vector2?,
	position: UDim2?,
	anchor: Vector2?,
	parent: Instance?,
	z: number?,
	layoutOrder: number?,
	textSize: number?,
}

local DS = Theme.DS
local D = DS.Colors

local function isLegacyPrimaryColor(c: Color3): boolean
	-- Catches any legacy green (#4C9A6A, #2ECC71, #3FBF8A, etc.) or warm gold CTA colour.
	if c.G > c.R + 0.08 and c.G > c.B + 0.04 then
		return true
	end
	if c.R > 0.55 and c.G > 0.35 and c.B < 0.35 then
		return true
	end
	return false
end

local function resolveVariant(o: ButtonOptions): ButtonVariant
	if o.variant then
		return o.variant
	end
	if o.color and isLegacyPrimaryColor(o.color) then
		return "primary"
	end
	return "secondary"
end

-- Sober Design System button:
--   primary   = Or Champagne gradient (#E6C27A -> #C69D52), #0D152B GothamBold, corner 8
--   secondary = #162240 at 0.2, #E6C27A 1 px stroke at 0.5, #F5F0E6 GothamMedium, corner 8
--   danger    = muted crimson surface, danger stroke, #F5F0E6 GothamBold, corner 8
function Widgets.button(o: ButtonOptions): TextButton
	local size = o.size or Vector2.new(160, 44)
	local z = o.z or 5
	local variant = resolveVariant(o)

	if variant == "primary" then
		local button: TextButton = create("TextButton", {
			Name = "Button",
			BackgroundColor3 = Color3.new(1, 1, 1),
			BackgroundTransparency = 0,
			AutoButtonColor = false,
			AnchorPoint = o.anchor or Vector2.zero,
			Position = o.position or UDim2.fromOffset(0, 0),
			Size = UDim2.fromOffset(size.X, size.Y),
			FontFace = DS.Fonts.BodyBold,
			Text = o.text,
			TextColor3 = o.textColor or D.ButtonText,
			TextSize = o.textSize or 17,
			LayoutOrder = o.layoutOrder or 0,
			ZIndex = z,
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
		button:SetAttribute("Variant", "primary")
		if o.parent then
			button.Parent = o.parent
		end
		return button
	elseif variant == "danger" then
		local button: TextButton = create("TextButton", {
			Name = "Button",
			BackgroundColor3 = Color3.fromHex("#3A1624"),
			BackgroundTransparency = 0.15,
			AutoButtonColor = false,
			AnchorPoint = o.anchor or Vector2.zero,
			Position = o.position or UDim2.fromOffset(0, 0),
			Size = UDim2.fromOffset(size.X, size.Y),
			FontFace = DS.Fonts.BodyBold,
			Text = o.text,
			TextColor3 = o.textColor or D.SecondaryText,
			TextSize = o.textSize or 17,
			LayoutOrder = o.layoutOrder or 0,
			ZIndex = z,
		}, {
			create("UICorner", { CornerRadius = DS.ButtonCorner }),
			create("UIStroke", {
				Color = D.Danger,
				Thickness = 1,
				Transparency = 0.3,
				ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
			}),
		})
		button:SetAttribute("BaseBgTransparency", 0.15)
		button:SetAttribute("Variant", "danger")
		if o.parent then
			button.Parent = o.parent
		end
		return button
	end

	local button: TextButton = create("TextButton", {
		Name = "Button",
		BackgroundColor3 = D.SecondaryBg,
		BackgroundTransparency = DS.SecondaryTransparency,
		AutoButtonColor = false,
		AnchorPoint = o.anchor or Vector2.zero,
		Position = o.position or UDim2.fromOffset(0, 0),
		Size = UDim2.fromOffset(size.X, size.Y),
		FontFace = DS.Fonts.Body,
		Text = o.text,
		TextColor3 = o.textColor or D.SecondaryText,
		TextSize = o.textSize or 17,
		LayoutOrder = o.layoutOrder or 0,
		ZIndex = z,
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
	button:SetAttribute("Variant", "secondary")
	if o.parent then
		button.Parent = o.parent
	end
	return button
end

-- Highlights a secondary button as an active tab/toggle without muddy flat colours.
function Widgets.setTabActive(button: TextButton, active: boolean)
	button.BackgroundColor3 = if active then Color3.fromHex("#1F3058") else D.SecondaryBg
	local baseTrans = if active then 0.08 else DS.SecondaryTransparency
	button.BackgroundTransparency = baseTrans
	button:SetAttribute("BaseBgTransparency", baseTrans)
	button.TextColor3 = if active then D.Gold else D.SecondaryText
	button.FontFace = if active then DS.Fonts.BodyBold else DS.Fonts.Body
	local stroke = button:FindFirstChildOfClass("UIStroke")
	if stroke then
		stroke.Color = D.SecondaryStroke
		stroke.Thickness = if active then 1.5 else 1
		stroke.Transparency = if active then 0.08 else DS.SecondaryStrokeTransparency
	end
end

-- Greys a button out (or back) without destroying its colour.
function Widgets.setEnabled(button: GuiButton, enabled: boolean)
	button.Active = enabled
	button.AutoButtonColor = false
	local baseBg = button:GetAttribute("BaseBgTransparency")
	local enabledBg = if type(baseBg) == "number" then baseBg else 0
	button.BackgroundTransparency = if enabled then enabledBg else 0.55
	if button:IsA("TextButton") then
		button.TextTransparency = if enabled then 0 else 0.45
	end
	button:SetAttribute("Disabled", not enabled)
end

function Widgets.chip(parent: Instance, text: string, color: Color3, order: number?, z: number?): TextLabel
	return create("TextLabel", {
		Name = "Chip",
		BackgroundColor3 = color,
		BackgroundTransparency = 0.78,
		AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromOffset(0, 22),
		FontFace = DS.Fonts.BodyBold,
		Text = text,
		TextColor3 = color,
		TextSize = 13,
		LayoutOrder = order or 0,
		ZIndex = z or 6,
		Parent = parent,
	}, { UIUtil.corner(UDim.new(0, 6)), UIUtil.padding(0, 9), UIUtil.stroke(color, 0.4) })
end

-- Gold orb + amount, laid out horizontally (AutomaticSize X).
function Widgets.stardustTag(parent: Instance, amount: number, textSize: number?, z: number?, textColor: Color3?): Frame
	local zi = z or 6
	local row: Frame = create("Frame", {
		Name = "StardustTag",
		BackgroundTransparency = 1,
		AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromOffset(0, (textSize or 16) + 4),
		ZIndex = zi,
		Parent = parent,
	}, {
		create("UIListLayout", {
			FillDirection = Enum.FillDirection.Horizontal,
			VerticalAlignment = Enum.VerticalAlignment.Center,
			Padding = UDim.new(0, 5),
			SortOrder = Enum.SortOrder.LayoutOrder,
		}),
	})
	local iconSize = textSize or 16
	Icons.new(row, "Stardust", {
		Name = "Orb",
		Size = UDim2.fromOffset(iconSize, iconSize),
		LayoutOrder = 1,
		ZIndex = zi,
	})
	create("TextLabel", {
		Name = "Amount",
		BackgroundTransparency = 1,
		AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromOffset(0, (textSize or 16) + 4),
		FontFace = if textColor == D.ButtonText then DS.Fonts.BodyBold else Theme.Fonts.Number,
		Text = UIUtil.formatNumber(amount),
		TextColor3 = textColor or Colors.Stardust,
		TextSize = textSize or 16,
		LayoutOrder = 2,
		ZIndex = zi,
		Parent = row,
	})
	return row
end

return Widgets
