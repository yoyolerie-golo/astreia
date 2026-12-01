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
local Workspace = game:GetService("Workspace")

local Theme = require(script.Parent.Theme)
local UIUtil = require(script.Parent.UIUtil)
local UIBus = require(script.Parent.UIBus)
local Ornate = require(script.Parent.Ornate)
local Audio = require(script.Parent.Audio)
local Signal = require(script.Parent.Signal)

local create = UIUtil.create
local O = Ornate.Colors

local BLUR_SIZE = 12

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
local canvas: Frame? = nil
local blur: BlurEffect? = nil

local function ensureCanvas(): Frame
	if canvas and canvas.Parent then
		return canvas
	end
	local gui = create("ScreenGui", {
		Name = "AstreiaPanels",
		ResetOnSpawn = false,
		IgnoreGuiInset = false,
		DisplayOrder = 30,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		Parent = Players.LocalPlayer:WaitForChild("PlayerGui"),
	})
	local frame: Frame = create("Frame", { Name = "Canvas", BackgroundTransparency = 1, Parent = gui })
	UIUtil.attachAutoScale(frame)
	canvas = frame
	return frame
end

local function setBlur(active: boolean)
	local camera = Workspace.CurrentCamera
	if not camera then
		return
	end
	if not blur or blur.Parent ~= camera then
		blur = create("BlurEffect", { Name = "AstreiaPanelBlur", Size = 0, Parent = camera })
	end
	UIUtil.tween(blur :: BlurEffect, Theme.Motion.Normal, { Size = if active then BLUR_SIZE else 0 })
end

local function anyOpen(): boolean
	for _, panel in registry do
		if panel:IsOpen() then
			return true
		end
	end
	return false
end

-- string.upper leaves UTF-8 accents lowercase; é (C3 A9) -> É (C3 89) is the same -32 shift.
local function upperFrench(text: string): string
	return (text:upper():gsub("\195([\160-\190])", function(c: string)
		return "\195" .. string.char(c:byte() - 32)
	end))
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
		Size = UDim2.new(1, 0, 0, 64),
		ZIndex = 3,
		Parent = face,
	})
	-- Left-aligned so the header's right side stays free for the callers' tabs and buttons.
	local title: TextLabel = UIUtil.label({
		Name = "Title",
		Text = upperFrench(options.title),
		FontFace = Ornate.Fonts.Title,
		TextSize = 28,
		TextTruncate = Enum.TextTruncate.AtEnd,
		TextColor3 = O.GoldBright,
		Position = UDim2.fromOffset(40, 6),
		Size = UDim2.new(0.6, -56, 0, 34),
		ZIndex = 3,
		Parent = header,
	})
	create("UIGradient", {
		Color = ColorSequence.new({
			ColorSequenceKeypoint.new(0, Color3.fromRGB(255, 244, 210)),
			ColorSequenceKeypoint.new(1, O.Gold),
		}),
		Rotation = 90,
		Parent = title,
	})
	create("UIStroke", {
		Color = O.NightDeep,
		Thickness = 1.5,
		Transparency = 0.4,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Contextual,
		Parent = title,
	})
	local subtitle: TextLabel = UIUtil.label({
		Name = "Subtitle",
		Text = options.subtitle or "",
		FontFace = Ornate.Fonts.Serif,
		TextSize = 13,
		TextColor3 = O.InkSoft,
		Position = UDim2.fromOffset(40, 41),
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

	local body: Frame = create("Frame", {
		Name = "Body",
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(20, 76),
		Size = UDim2.new(1, -40, 1, -92),
		ZIndex = 3,
		Parent = face,
	})

	local isOpen = false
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

	function self.Open(me: Panel)
		if isOpen or UIBus.IsFocused() then
			return
		end
		for _, other in registry do
			if other ~= me and other:IsOpen() then
				other:Close()
			end
		end
		isOpen = true
		root.Visible = true
		scale.Scale = 0.9
		root.Position = UDim2.fromScale(0.5, 0.55)
		UIUtil.tween(scale, Theme.Motion.Pop, { Scale = 1 })
		UIUtil.tween(root, Theme.Motion.Normal, { Position = UDim2.fromScale(0.5, 0.52) })
		setBlur(true)
		Audio.PlayUI("Open")
		UIBus.PanelStateChanged:Fire(options.name, true)
		me.Opened:Fire()
	end

	function self.Close(me: Panel)
		if not isOpen then
			return
		end
		isOpen = false
		Audio.PlayUI("Close")
		local out = UIUtil.tween(scale, TweenInfo.new(0.16, Enum.EasingStyle.Quad, Enum.EasingDirection.In), { Scale = 0.94 })
		out.Completed:Once(function()
			if not isOpen then
				root.Visible = false
			end
		end)
		if not anyOpen() then
			setBlur(false)
		end
		UIBus.PanelStateChanged:Fire(options.name, false)
		me.Closed:Fire()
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

	registry[options.name] = self :: Panel
	return self :: Panel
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

UIBus.CloseAllPanels:Connect(function()
	for _, panel in registry do
		panel:Close()
	end
end)

return Panel
