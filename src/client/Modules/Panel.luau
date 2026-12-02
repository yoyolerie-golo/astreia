--!strict
--[[
	ASTREIA - Modal panel framework (Phase 3)
	Centred ornate window (Modules/Ornate: night-blue glass, double gold border,
	corner stars, serif gold title over a gold rule, round gold close button),
	and a soft camera blur. Panels register by UIBus.PanelName and answer
	UIBus.TogglePanel / OpenPanel / CloseAllPanels. Only one panel is open at a
	time, and none open while a focus moment (catch, gacha reveal) is running.

		local panel = Panel.new({ name = "Inventory", title = "Sac d'étoiles", size = Vector2.new(900, 540) })
		panel.body          -- Frame to fill
		panel.Opened:Connect(function() ... end)
]]

local Players = game:GetService("Players")

local Theme = require(script.Parent.Theme)
local UIUtil = require(script.Parent.UIUtil)
local UIBus = require(script.Parent.UIBus)
local Ornate = require(script.Parent.Ornate)
local Audio = require(script.Parent.Audio)
local Signal = require(script.Parent.Signal)

local create = UIUtil.create
local DS = Theme.DS
local D = DS.Colors
local O = Ornate.Colors

local BLUR_SIZE = 10
-- Small screens: shrink the panel so it fits the safe area with this margin, and keep
-- it clear of the HUD side menu on both sides (16 edge + 76 button + 8 gap), centred.
local FIT_MARGIN = 10
local SIDE_MENU_RESERVE = 100

export type Options = {
	name: UIBus.PanelName,
	title: string,
	subtitle: string?,
	size: Vector2,
	accent: Color3?, -- no longer drawn: every panel shares the gold Ornate chrome
}

export type Panel = {
	name: UIBus.PanelName,
	root: Frame,
	body: Frame,
	header: Frame,
	Opened: Signal.Signal<()>,
	Closed: Signal.Signal<()>,
	IsOpen: (self: Panel) -> boolean,
	Open: (self: Panel) -> (),
	Close: (self: Panel) -> (),
	Toggle: (self: Panel) -> (),
	SetSubtitle: (self: Panel, text: string) -> (),
}

local Panel = {}

local registry: { [string]: Panel } = {}
local closeInstantRegistry: { [string]: () -> () } = {}
local canvas: Frame? = nil
local canvasScale: UIScale? = nil

local function ensureCanvas(): Frame
	if canvas and canvas.Parent then
		return canvas
	end
	local gui = create("ScreenGui", {
		Name = "AstreiaPanels",
		ResetOnSpawn = false,
		IgnoreGuiInset = false,
		DisplayOrder = 35,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		Parent = Players.LocalPlayer:WaitForChild("PlayerGui"),
	})
	local frame: Frame = create("Frame", { Name = "Canvas", BackgroundTransparency = 1, Parent = gui })
	canvasScale = UIUtil.attachAutoScale(frame)
	canvas = frame
	return frame
end

local function setBlur(active: boolean)
	UIBus.SetModalBlur("Panel", active, BLUR_SIZE)
end

local function anyOpen(): boolean
	for _, panel in registry do
		if panel:IsOpen() then
			return true
		end
	end
	return false
end

-- Scale and vertical centre that fit `size` in the safe area: (1, 0.52) whenever it
-- already fits, so desktop panels keep their exact size and place.
local function fitLayout(size: Vector2): (number, number)
	local gui = canvas and canvas.Parent
	if not (gui and gui:IsA("ScreenGui") and canvasScale) then
		return 1, 0.52
	end
	-- The ScreenGui already excludes the top bar and the device safe area.
	local available = gui.AbsoluteSize / canvasScale.Scale
	local fitX = (available.X - 2 * SIDE_MENU_RESERVE) / size.X
	if fitX >= 1 and available.Y * 0.48 - FIT_MARGIN >= size.Y / 2 then
		return 1, 0.52
	end
	return math.min(1, fitX, (available.Y - 2 * FIT_MARGIN) / size.Y), 0.5
end

function Panel.new(options: Options): Panel
	local parent = ensureCanvas()
	local size = options.size

	local root: Frame = create("Frame", {
		Name = options.name .. "Panel",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.52),
		Size = UDim2.fromOffset(size.X, size.Y),
		Visible = false,
		Parent = parent,
	})
	local scale = create("UIScale", { Scale = 0.9, Parent = root })

	-- Unnamed wrapper keeps the "<Name>Panel.Frame.Face" path other code looks up.
	local wrapper: Frame = create("Frame", { BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1), Parent = root })
	local face = Ornate.frame({ Name = "Face", Size = UDim2.fromScale(1, 1), ZIndex = 1, Parent = wrapper })

	local header: Frame = create("Frame", {
		Name = "Header",
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, 60),
		ZIndex = 3,
		Parent = face,
	})
	-- Left-aligned so the header's right side stays free for the callers' tabs and buttons.
	local title: TextLabel = UIUtil.label({
		Name = "Title",
		Text = UIUtil.upperFrench(options.title),
		FontFace = DS.Fonts.Title,
		TextSize = 27,
		TextTruncate = Enum.TextTruncate.AtEnd,
		TextColor3 = D.Title,
		Position = UDim2.fromOffset(40, 6),
		Size = UDim2.new(0.6, -56, 0, 32),
		ZIndex = 3,
		Parent = header,
	})
	create("UIGradient", {
		Color = ColorSequence.new({
			ColorSequenceKeypoint.new(0, D.Title),
			ColorSequenceKeypoint.new(1, D.Gold),
		}),
		Rotation = 90,
		Parent = title,
	})
	create("UIStroke", {
		Color = D.WindowBg,
		Thickness = 1.5,
		Transparency = 0.45,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Contextual,
		Parent = title,
	})
	local subtitle: TextLabel = UIUtil.label({
		Name = "Subtitle",
		Text = options.subtitle or "",
		FontFace = DS.Fonts.Body,
		TextSize = 13,
		TextColor3 = D.Secondary,
		Position = UDim2.fromOffset(40, 39),
		Size = UDim2.new(0.6, -40, 0, 16),
		ZIndex = 3,
		Parent = header,
	})
	-- Gold rule under the header: short fade-in, a small star under the title, long fade-out.
	Ornate.line(header, {
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(0, 36, 1, 0),
		Size = UDim2.fromOffset(16, 1),
		ZIndex = 3,
	}, true, false)
	Ornate.star(header, 16, O.GoldBright, 0, 4).Position = UDim2.new(0, 46, 1, 0)
	Ornate.line(header, {
		Name = "Divider",
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.new(0, 56, 1, 0),
		Size = UDim2.new(1, -76, 0, 1),
		ZIndex = 3,
	}, false, true)

	local close: TextButton = Ornate.closeButton(face)
	-- Sits on the top-right corner like the Ornate windows, but barely projects so small screens keep it reachable.
	close.Position = UDim2.new(1, -22, 0, 22)

	local pad = DS.ModalPadding
	local body: Frame = create("Frame", {
		Name = "Body",
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(0, 60),
		Size = UDim2.new(1, 0, 1, -60),
		ZIndex = 3,
		Parent = face,
	}, {
		create("UIPadding", {
			PaddingTop = UDim.new(0, pad),
			PaddingBottom = UDim.new(0, pad),
			PaddingLeft = UDim.new(0, pad),
			PaddingRight = UDim.new(0, pad),
		}),
	})

	local isOpen = false
	local openFit = 1
	local self = {
		name = options.name,
		root = root,
		body = body,
		header = header,
		Opened = Signal.new() :: Signal.Signal<()>,
		Closed = Signal.new() :: Signal.Signal<()>,
	} :: any

	function self.IsOpen(_): boolean
		return isOpen
	end

	local function closeInternal(me: Panel, instant: boolean)
		if not isOpen then
			if instant and root.Visible then
				root.Visible = false
			end
			return
		end
		isOpen = false
		if instant then
			root.Visible = false
		else
			Audio.PlayUI("Close")
			local out = UIUtil.tween(scale, TweenInfo.new(0.16, Enum.EasingStyle.Quad, Enum.EasingDirection.In), { Scale = 0.94 * openFit })
			out.Completed:Once(function()
				if not isOpen then
					root.Visible = false
				end
			end)
		end
		if not anyOpen() then
			setBlur(false)
		end
		UIBus.PanelStateChanged:Fire(options.name, false)
		me.Closed:Fire()
	end

	function self.Open(me: Panel)
		if isOpen or UIBus.IsFocused() then
			return
		end
		for otherName, closeOther in closeInstantRegistry do
			if otherName ~= options.name then
				closeOther()
			end
		end
		isOpen = true
		root.Visible = true
		local fit, centerY = fitLayout(size)
		openFit = fit
		scale.Scale = 0.9 * fit
		root.Position = UDim2.fromScale(0.5, centerY + 0.03)
		UIUtil.tween(scale, Theme.Motion.Pop, { Scale = fit })
		UIUtil.tween(root, Theme.Motion.Normal, { Position = UDim2.fromScale(0.5, centerY) })
		setBlur(true)
		Audio.PlayUI("Open")
		UIBus.PanelStateChanged:Fire(options.name, true)
		me.Opened:Fire()
	end

	function self.Close(me: Panel)
		closeInternal(me, false)
	end

	function self.Toggle(me: Panel)
		if isOpen then
			me:Close()
		else
			me:Open()
		end
	end

	function self.SetSubtitle(_, text: string)
		subtitle.Text = text
	end

	UIUtil.bindButton(close, function()
		self:Close()
	end, { silent = true })

	-- Viewport or safe-area change while open (rotation, window resize): refit at once.
	local function refit()
		if isOpen then
			local fit, centerY = fitLayout(size)
			openFit = fit
			scale.Scale = fit
			root.Position = UDim2.fromScale(0.5, centerY)
		end
	end
	local gui = parent.Parent :: ScreenGui
	gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(refit)
	local autoScale = canvasScale :: UIScale
	autoScale:GetPropertyChangedSignal("Scale"):Connect(refit)

	local panelObj = self :: Panel
	registry[options.name] = panelObj
	closeInstantRegistry[options.name] = function()
		closeInternal(panelObj, true)
	end
	return panelObj
end

UIBus.TogglePanel:Connect(function(name: UIBus.PanelName)
	local panel = registry[name]
	if panel then
		panel:Toggle()
	end
end)

UIBus.OpenPanel:Connect(function(name: UIBus.PanelName)
	local panel = registry[name]
	if panel then
		panel:Open()
	end
end)

UIBus.PanelStateChanged:Connect(function(otherName: UIBus.PanelName, isOpen: boolean)
	if not isOpen then
		return
	end
	for name, closeInstant in closeInstantRegistry do
		if name ~= otherName then
			closeInstant()
		end
	end
end)

UIBus.CloseAllPanels:Connect(function()
	for _, closeInstant in closeInstantRegistry do
		closeInstant()
	end
end)

return Panel
