--!strict
--[[
	ASTREIA - Modal panel framework (Phase 3)
	Centred glass window with title, subtitle, close button, open/close motion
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
local Audio = require(script.Parent.Audio)
local Signal = require(script.Parent.Signal)

local create = UIUtil.create
local Colors = Theme.Colors

local BLUR_SIZE = 12

export type Options = {
	name: UIBus.PanelName,
	title: string,
	subtitle: string?,
	size: Vector2,
	accent: Color3?,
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

function Panel.new(options: Options): Panel
	local parent = ensureCanvas()
	local size = options.size
	local accent = options.accent or Colors.Stroke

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

	local _, face = UIUtil.glassPanel({ Size = UDim2.fromScale(1, 1), Parent = root })
	face.BackgroundTransparency = 0.06
	local stroke = face:FindFirstChildOfClass("UIStroke")
	if stroke then
		stroke.Color = accent
		stroke.Transparency = 0.2
	end

	local header: Frame = create("Frame", {
		Name = "Header",
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, 64),
		ZIndex = 3,
		Parent = face,
	})
	UIUtil.label({
		Name = "Title",
		Text = options.title,
		FontFace = Theme.Fonts.Title,
		TextSize = 30,
		TextColor3 = Colors.Ink,
		Position = UDim2.fromOffset(24, 10),
		Size = UDim2.new(0.6, 0, 0, 34),
		ZIndex = 3,
		Parent = header,
	})
	local subtitle: TextLabel = UIUtil.label({
		Name = "Subtitle",
		Text = options.subtitle or "",
		TextSize = 15,
		TextColor3 = Colors.InkSoft,
		Position = UDim2.fromOffset(24, 42),
		Size = UDim2.new(0.6, 0, 0, 18),
		ZIndex = 3,
		Parent = header,
	})
	-- Hairline under the header
	create("Frame", {
		Name = "Divider",
		BackgroundColor3 = accent,
		BackgroundTransparency = 0.7,
		BorderSizePixel = 0,
		Position = UDim2.new(0, 20, 1, 0),
		Size = UDim2.new(1, -40, 0, 1),
		ZIndex = 3,
		Parent = header,
	})

	local close: TextButton = create("TextButton", {
		Name = "Close",
		BackgroundColor3 = Colors.Panel,
		BackgroundTransparency = 0.2,
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -16, 0, 14),
		Size = UDim2.fromOffset(36, 36),
		FontFace = Theme.Fonts.BodyBold,
		Text = "X",
		TextColor3 = Colors.InkSoft,
		TextSize = 18,
		AutoButtonColor = false,
		ZIndex = 5,
		Parent = face,
	}, { UIUtil.corner(UDim.new(1, 0)), UIUtil.stroke(Colors.StrokeSoft, 0.3) })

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
			local out = UIUtil.tween(scale, TweenInfo.new(0.16, Enum.EasingStyle.Quad, Enum.EasingDirection.In), { Scale = 0.94 })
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
