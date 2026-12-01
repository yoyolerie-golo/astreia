--!strict
--[[
	ASTREIA - Settings panel (Phase 4)
	Gear button under the Stardust counter, or the O key (UIBus "Settings").
	Volume sliders (music / ambience / interface) and toggles (reduced motion,
	star markers on the compass). Values live in Modules/Settings (per session).
]]

local UserInputService = game:GetService("UserInputService")

local Modules = script.Parent:WaitForChild("Modules")
local Theme = require(Modules:WaitForChild("Theme"))
local UIUtil = require(Modules:WaitForChild("UIUtil"))
local Audio = require(Modules:WaitForChild("Audio"))
local Panel = require(Modules:WaitForChild("Panel"))
local Settings = require(Modules:WaitForChild("Settings"))

local create = UIUtil.create
local Colors = Theme.Colors

local panel = Panel.new({
	name = "Settings",
	title = "Réglages",
	subtitle = "Valables pour cette session.",
	size = Vector2.new(540, 500),
})
local body = panel.body

create("UIListLayout", {
	Padding = UDim.new(0, 14),
	SortOrder = Enum.SortOrder.LayoutOrder,
	Parent = body,
})

local ROW_HEIGHT = 54

local function rowFrame(order: number): Frame
	return create("Frame", {
		BackgroundColor3 = Colors.Shadow,
		BackgroundTransparency = 0.6,
		Size = UDim2.new(1, 0, 0, ROW_HEIGHT),
		LayoutOrder = order,
		ZIndex = 4,
		Parent = body,
	}, { UIUtil.corner(UDim.new(0, 12)) })
end

local function slider(order: number, label: string, key: Settings.Key)
	local row = rowFrame(order)
	UIUtil.label({
		Text = label,
		FontFace = Theme.Fonts.BodyBold,
		TextSize = 16,
		Position = UDim2.fromOffset(16, 0),
		Size = UDim2.new(0, 150, 1, 0),
		ZIndex = 5,
		Parent = row,
	})
	local valueLabel: TextLabel = UIUtil.label({
		Name = "Value",
		Text = "",
		FontFace = Theme.Fonts.Number,
		TextSize = 16,
		TextColor3 = Colors.InkSoft,
		TextXAlignment = Enum.TextXAlignment.Right,
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -16, 0, 0),
		Size = UDim2.new(0, 54, 1, 0),
		ZIndex = 5,
		Parent = row,
	})
	-- Track spans between the label and the value; the TextButton catches input.
	local track: TextButton = create("TextButton", {
		Name = "Track",
		BackgroundColor3 = Colors.Panel,
		AutoButtonColor = false,
		Text = "",
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.new(0, 176, 0.5, 0),
		Size = UDim2.new(1, -176 - 86, 0, 10),
		ZIndex = 5,
		Parent = row,
	}, { UIUtil.corner(UDim.new(1, 0)), UIUtil.stroke(Colors.StrokeSoft, 0.5) })
	local fill: Frame = create("Frame", {
		BackgroundColor3 = Colors.Stardust,
		Size = UDim2.fromScale(0, 1),
		ZIndex = 6,
		Parent = track,
	}, { UIUtil.corner(UDim.new(1, 0)) })
	local knob: Frame = create("Frame", {
		BackgroundColor3 = Colors.StardustGlow,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0, 0.5),
		Size = UDim2.fromOffset(22, 22),
		ZIndex = 7,
		Parent = track,
	}, { UIUtil.corner(UDim.new(1, 0)), UIUtil.stroke(Colors.Shadow, 0.3) })

	local function show(value: number)
		fill.Size = UDim2.fromScale(value, 1)
		knob.Position = UDim2.fromScale(value, 0.5)
		valueLabel.Text = string.format("%d %%", math.floor(value * 100 + 0.5))
	end
	show(Settings.get(key) :: number)

	local dragging = false
	local function setFromX(x: number)
		local width = track.AbsoluteSize.X
		if width <= 0 then
			return
		end
		local value = math.clamp((x - track.AbsolutePosition.X) / width, 0, 1)
		-- Snap to 5 % steps so it feels deliberate.
		value = math.floor(value * 20 + 0.5) / 20
		show(value)
		Settings.set(key, value)
	end

	track.InputBegan:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			dragging = true
			setFromX(input.Position.X)
		end
	end)
	UserInputService.InputChanged:Connect(function(input)
		if dragging and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
			setFromX(input.Position.X)
		end
	end)
	UserInputService.InputEnded:Connect(function(input)
		if dragging and (input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch) then
			dragging = false
			if key == "UIVolume" then
				Audio.PlayUI("Click")
			end
		end
	end)
	panel.Closed:Connect(function()
		dragging = false
	end)
end

local function toggle(order: number, label: string, hint: string, key: Settings.Key)
	local row = rowFrame(order)
	UIUtil.label({
		Text = label,
		FontFace = Theme.Fonts.BodyBold,
		TextSize = 16,
		Position = UDim2.fromOffset(16, 7),
		Size = UDim2.new(1, -110, 0, 20),
		ZIndex = 5,
		Parent = row,
	})
	UIUtil.label({
		Text = hint,
		TextSize = 13,
		TextColor3 = Colors.InkMuted,
		Position = UDim2.fromOffset(16, 27),
		Size = UDim2.new(1, -110, 0, 18),
		ZIndex = 5,
		Parent = row,
	})
	local switch: TextButton = create("TextButton", {
		Name = "Switch",
		BackgroundColor3 = Colors.Panel,
		AutoButtonColor = false,
		Text = "",
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -16, 0.5, 0),
		Size = UDim2.fromOffset(58, 30),
		ZIndex = 5,
		Parent = row,
	}, { UIUtil.corner(UDim.new(1, 0)), UIUtil.stroke(Colors.StrokeSoft, 0.4) })
	local knob: Frame = create("Frame", {
		BackgroundColor3 = Colors.InkSoft,
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.new(0, 4, 0.5, 0),
		Size = UDim2.fromOffset(22, 22),
		ZIndex = 6,
		Parent = switch,
	}, { UIUtil.corner(UDim.new(1, 0)) })

	local function show(on: boolean, animate: boolean)
		local info = if animate then Theme.Motion.Normal else TweenInfo.new(0)
		UIUtil.tween(knob, info, {
			Position = if on then UDim2.new(1, -26, 0.5, 0) else UDim2.new(0, 4, 0.5, 0),
			BackgroundColor3 = if on then Colors.StardustGlow else Colors.InkSoft,
		})
		UIUtil.tween(switch, info, { BackgroundColor3 = if on then Color3.fromRGB(70, 158, 112) else Colors.Panel })
	end
	show(Settings.get(key) == true, false)

	UIUtil.bindButton(switch, function()
		local value = not (Settings.get(key) == true)
		Settings.set(key, value)
		show(value, true)
	end)
end

slider(1, "Musique", "MusicVolume")
slider(2, "Ambiance", "AmbienceVolume")
slider(3, "Interface", "UIVolume")
toggle(4, "Réduire les animations", "Moins de flashs, secousses et mouvements de caméra.", "ReducedMotion")
toggle(5, "Étoiles sur la boussole", "Affiche les étoiles proches en haut de la boussole.", "ShowStarMarkers")

-- Photo mode shortcut (also the P key).
local photoRow = rowFrame(6)
local Widgets = require(Modules:WaitForChild("Widgets"))
local UIBus = require(Modules:WaitForChild("UIBus"))
UIUtil.label({
	Text = "Mode photo",
	FontFace = Theme.Fonts.BodyBold,
	TextSize = 16,
	Position = UDim2.fromOffset(16, 0),
	Size = UDim2.new(1, -180, 1, 0),
	ZIndex = 5,
	Parent = photoRow,
})
local photoButton = Widgets.button({
	text = "Ouvrir (P)",
	size = Vector2.new(140, 36),
	anchor = Vector2.new(1, 0.5),
	position = UDim2.new(1, -16, 0.5, 0),
	textSize = 15,
	parent = photoRow,
	z = 5,
})
UIUtil.bindButton(photoButton, function()
	panel:Close()
	task.defer(function()
		UIBus.TogglePanel:Fire("Photo")
	end)
end)
