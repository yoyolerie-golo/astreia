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
	3D star portrait: the real AssetModels star model spinning inside a
	ViewportFrame. Falls back to the 2D starOrb when AssetModels is not
	replicated (or for silhouettes). Particles/lights do not render in
	ViewportFrames, so the part colours carry the look, with a 2D twinkle on top.
]]
local RunService = game:GetService("RunService")
local WorldAssets = require(script.Parent.WorldAssets)
local Ornate = require(script.Parent.Ornate)
WorldAssets.peek() -- start resolving AssetModels early

local function isEffectivelyVisible(gui: GuiObject): boolean
	if not gui.Visible then
		return false
	end
	local current: Instance? = gui.Parent
	while current do
		if current:IsA("GuiObject") then
			if not current.Visible then
				return false
			end
		elseif current:IsA("LayerCollector") then
			return current.Enabled
		end
		current = current.Parent
	end
	return false
end

function Widgets.starPortrait(parent: Instance, star: any, size: number, opts: { silhouette: boolean?, z: number?, mutationId: string? }?): GuiObject
	local silhouette = opts ~= nil and opts.silhouette == true
	local assetModels = if silhouette then nil else WorldAssets.peek()
	if not assetModels or not assetModels.BuildStar then
		return Widgets.starOrb(parent, star, size, opts)
	end
	local ok, model = pcall(assetModels.BuildStar, star.Id, { anchored = true, mutationId = opts and opts.mutationId })
	if not ok or not model then
		return Widgets.starOrb(parent, star, size, opts)
	end

	-- Neon ignores the ViewportFrame lighting and its pale colours clip to flat white
	-- discs (the commons are almost all pastel Neon): on this clone only, turn pale Neon
	-- into lit plastic with a slightly deeper tint so it keeps shading and its colour.
	for _, part in model:GetDescendants() do
		if part:IsA("BasePart") and part.Material == Enum.Material.Neon then
			local h, s, v = part.Color:ToHSV()
			if s < 0.5 then
				part.Material = Enum.Material.SmoothPlastic
				part.Color = Color3.fromHSV(h, math.max(s, 0.38), v * 0.92)
			end
		end
	end

	local z = (opts and opts.z) or 5
	local viewport: ViewportFrame = create("ViewportFrame", {
		Name = "StarPortrait",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Size = UDim2.fromOffset(size * 1.35, size * 1.35),
		-- Dim violet fill + warm key light: lit sides stay below white, shaded sides keep the hue.
		Ambient = Color3.fromRGB(138, 128, 168),
		LightColor = Color3.fromRGB(236, 226, 214),
		LightDirection = Vector3.new(-0.5, -0.8, -0.7),
		ZIndex = z,
		Parent = parent,
	})
	-- Soft halo behind the model (ViewportFrames have no bloom).
	create("Frame", {
		Name = "Halo",
		BackgroundColor3 = star.AuraColor,
		BackgroundTransparency = 0.72,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(0.62, 0.62),
		ZIndex = z - 1,
		Parent = viewport,
	}, {
		UIUtil.corner(UDim.new(1, 0)),
		create("UIGradient", { Transparency = NumberSequence.new(0.1, 1), Rotation = 90 }),
	})
	-- Small twinkle accent (the model's own sparkle particles cannot render here).
	local sparkleSize = math.floor(size * 0.3)
	local sparkle = Ornate.star(viewport, sparkleSize, star.SecondaryColor:Lerp(Color3.new(1, 1, 1), 0.55), 0, z + 1)
	sparkle.Position = UDim2.fromScale(0.71, 0.27)

	local worldModel = create("WorldModel", { Parent = viewport })
	model:PivotTo(CFrame.identity)
	model.Parent = worldModel
	local _, extents = model:GetBoundingBox()
	local radius = math.max(extents.X, extents.Y, extents.Z) * 0.6
	local camera = create("Camera", { FieldOfView = 35, Parent = viewport })
	local distance = radius / math.tan(math.rad(35 / 2)) * 1.05
	camera.CFrame = CFrame.lookAt(Vector3.new(0, radius * 0.25, distance), Vector3.zero)
	viewport.CurrentCamera = camera

	local conn: RBXScriptConnection? = nil
	local function disconnect()
		if conn then
			conn:Disconnect()
			conn = nil
		end
	end
	viewport.Destroying:Connect(disconnect)
	conn = RunService.RenderStepped:Connect(function()
		if not viewport:IsDescendantOf(game) then
			disconnect()
			return
		end
		if not isEffectivelyVisible(viewport) then
			return
		end
		local t = os.clock()
		model:PivotTo(CFrame.Angles(math.sin(t * 0.8) * 0.15, t * 0.9, 0) * CFrame.new(0, math.sin(t * 1.6) * radius * 0.05, 0))
		local twinkle = sparkleSize * (0.85 + 0.2 * math.sin(t * 2.6))
		sparkle.Size = UDim2.fromOffset(twinkle, twinkle)
		sparkle.Rotation = math.sin(t * 0.7) * 25
	end)
	return viewport
end

export type ButtonOptions = {
	text: string,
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

-- Solid pill button with the same depth stack as panels.
function Widgets.button(o: ButtonOptions): TextButton
	local size = o.size or Vector2.new(160, 44)
	local color = o.color or Colors.PanelHover
	local z = o.z or 5
	local button: TextButton = create("TextButton", {
		Name = "Button",
		BackgroundColor3 = color,
		AutoButtonColor = false,
		AnchorPoint = o.anchor or Vector2.zero,
		Position = o.position or UDim2.fromOffset(0, 0),
		Size = UDim2.fromOffset(size.X, size.Y),
		FontFace = Theme.Fonts.BodyBold,
		Text = o.text,
		TextColor3 = o.textColor or Colors.Ink,
		TextSize = o.textSize or 17,
		LayoutOrder = o.layoutOrder or 0,
		ZIndex = z,
	}, {
		UIUtil.corner(UDim.new(0, 12)),
		UIUtil.stroke(color:Lerp(Color3.new(1, 1, 1), 0.35), 0.2),
		create("UIGradient", {
			Color = ColorSequence.new(Color3.new(1, 1, 1), Color3.fromRGB(200, 200, 210)),
			Rotation = 90,
		}),
	})
	if o.parent then
		button.Parent = o.parent
	end
	return button
end

-- Greys a button out (or back) without destroying its colour.
function Widgets.setEnabled(button: GuiButton, enabled: boolean)
	button.Active = enabled
	button.AutoButtonColor = false
	button.BackgroundTransparency = if enabled then 0 else 0.55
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
		FontFace = Theme.Fonts.BodyBold,
		Text = text,
		TextColor3 = color,
		TextSize = 13,
		LayoutOrder = order or 0,
		ZIndex = z or 6,
		Parent = parent,
	}, { UIUtil.corner(UDim.new(1, 0)), UIUtil.padding(0, 9), UIUtil.stroke(color, 0.4) })
end

-- Gold orb + amount, laid out horizontally (AutomaticSize X).
function Widgets.stardustTag(parent: Instance, amount: number, textSize: number?, z: number?): Frame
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
		FontFace = Theme.Fonts.Number,
		Text = UIUtil.formatNumber(amount),
		TextColor3 = Colors.Stardust,
		TextSize = textSize or 16,
		LayoutOrder = 2,
		ZIndex = zi,
		Parent = row,
	})
	return row
end

return Widgets
