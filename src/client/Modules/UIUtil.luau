--!strict
--[[
	ASTREIA - UI helpers
	Small builders so every widget gets the same depth stack (soft shadow,
	top-lit gradient, one stroke weight) and the same button feel.
]]

local GuiService = game:GetService("GuiService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local Theme = require(script.Parent.Theme)
local Audio = require(script.Parent.Audio)

local UIUtil = {}

type Props = { [string]: any }

-- create("Frame", { Size = ..., Parent = ... }, { child1, child2 })
-- Parent is applied last so the instance is fully configured before it renders.
function UIUtil.create(className: string, props: Props?, children: { Instance }?): any
	local instance = Instance.new(className)
	local parent: Instance? = nil
	if props then
		for key, value in props do
			if key == "Parent" then
				parent = value
			else
				(instance :: any)[key] = value
			end
		end
	end
	if children then
		for _, child in children do
			child.Parent = instance
		end
	end
	if parent then
		instance.Parent = parent
	end
	return instance
end

local create = UIUtil.create

function UIUtil.corner(radius: UDim?): UICorner
	return create("UICorner", { CornerRadius = radius or Theme.CORNER })
end

function UIUtil.stroke(color: Color3?, transparency: number?): UIStroke
	return create("UIStroke", {
		Color = color or Theme.Colors.Stroke,
		Thickness = Theme.STROKE,
		Transparency = transparency or 0.35,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
	})
end

function UIUtil.padding(all: number, horizontal: number?): UIPadding
	local h = UDim.new(0, horizontal or all)
	local v = UDim.new(0, all)
	return create("UIPadding", { PaddingLeft = h, PaddingRight = h, PaddingTop = v, PaddingBottom = v })
end

function UIUtil.verticalGradient(top: Color3, bottom: Color3): UIGradient
	return create("UIGradient", {
		Color = ColorSequence.new(top, bottom),
		Rotation = 90,
	})
end

function UIUtil.tween(instance: Instance, info: TweenInfo, goals: Props): Tween
	local tween = TweenService:Create(instance, info, goals)
	tween:Play()
	return tween
end

--[[
	Glass panel = soft shadow wrapper + face. Returns (wrapper, face).
	Put children in `face`; position/size the wrapper.
]]
function UIUtil.glassPanel(props: Props?): (Frame, Frame)
	local wrapper: Frame = create("Frame", {
		BackgroundTransparency = 1,
		Size = UDim2.fromOffset(200, 60),
	})
	if props then
		for key, value in props do
			if key ~= "Parent" then
				(wrapper :: any)[key] = value
			end
		end
	end

	create("Frame", {
		Name = "Shadow",
		BackgroundColor3 = Theme.Colors.Shadow,
		BackgroundTransparency = 0.55,
		Position = UDim2.fromOffset(0, 4),
		Size = UDim2.fromScale(1, 1),
		ZIndex = 0,
		Parent = wrapper,
	}, { UIUtil.corner() })

	local face: Frame = create("Frame", {
		Name = "Face",
		BackgroundColor3 = Color3.new(1, 1, 1),
		BackgroundTransparency = Theme.PANEL_TRANSPARENCY,
		Size = UDim2.fromScale(1, 1),
		ZIndex = 1,
		Parent = wrapper,
	}, {
		UIUtil.corner(),
		UIUtil.stroke(),
		UIUtil.verticalGradient(Theme.Colors.PanelTop, Theme.Colors.PanelBottom),
	})

	if props and props.Parent then
		wrapper.Parent = props.Parent
	end
	return wrapper, face
end

function UIUtil.label(props: Props): TextLabel
	local base: Props = {
		BackgroundTransparency = 1,
		FontFace = Theme.Fonts.Body,
		TextColor3 = Theme.Colors.Ink,
		TextSize = 18,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Center,
		RichText = false,
	}
	for key, value in props do
		base[key] = value
	end
	return create("TextLabel", base)
end

--[[
	Hover / press feel for any GuiButton. Scales through a UIScale so it never
	fights the button's own Size/Position tweens.
]]
function UIUtil.bindButton(button: GuiButton, onActivated: () -> (), opts: { silent: boolean? }?)
	local scale: UIScale = button:FindFirstChildOfClass("UIScale") or create("UIScale", { Parent = button })
	local hovering = false

	local function settle()
		UIUtil.tween(scale, Theme.Motion.Normal, { Scale = if hovering then Theme.Motion.HoverScale else 1 })
	end

	button.MouseEnter:Connect(function()
		hovering = true
		settle()
		Audio.PlayUI("Hover")
	end)
	button.MouseLeave:Connect(function()
		hovering = false
		settle()
	end)
	button.MouseButton1Down:Connect(function()
		UIUtil.tween(scale, Theme.Motion.Fast, { Scale = Theme.Motion.PressScale })
	end)
	button.MouseButton1Up:Connect(settle)

	button.Activated:Connect(function()
		if not (opts and opts.silent) then
			Audio.PlayUI("Click")
		end
		-- Little overshoot "boop" on activation.
		scale.Scale = Theme.Motion.PressScale
		UIUtil.tween(scale, Theme.Motion.Pop, { Scale = if hovering then Theme.Motion.HoverScale else 1 })
		onActivated()
	end)
end

--[[
	Maps a layout authored at Theme.REFERENCE_SIZE onto the real viewport.
	No floor on purpose: a floor makes the UI stop fitting on small phones.
	Capped at 1.35 so 4K monitors do not get giant HUDs.
	Accounts for TopBar inset when IgnoreGuiInset == false, clamps mobile touch
	scaling so virtual height stays >= 670 px, and cleans up connections on Destroy.
]]
function UIUtil.attachAutoScale(target: GuiObject | LayerCollector): UIScale
	local uiScale: UIScale = create("UIScale", { Parent = target })

	local function resolveScreenGui(): ScreenGui?
		if target:IsA("ScreenGui") then
			return target
		end
		return target:FindFirstAncestorOfClass("ScreenGui")
	end

	local destroyed = false
	local cameraConn: RBXScriptConnection? = nil
	local currentCameraConn: RBXScriptConnection? = nil

	local function cleanup()
		if destroyed then
			return
		end
		destroyed = true
		if cameraConn then
			cameraConn:Disconnect()
			cameraConn = nil
		end
		if currentCameraConn then
			currentCameraConn:Disconnect()
			currentCameraConn = nil
		end
	end

	local function update()
		if destroyed then
			return
		end
		local camera = Workspace.CurrentCamera
		if not camera then
			return
		end
		local viewport = camera.ViewportSize
		if viewport.X <= 0 or viewport.Y <= 0 then
			return
		end

		local screenGui = resolveScreenGui()
		local usableX = viewport.X
		local usableY = viewport.Y
		if screenGui and not screenGui.IgnoreGuiInset then
			local topLeftInset = GuiService:GetGuiInset()
			local topInset = math.max(topLeftInset.Y, 58)
			usableY = math.max(1, viewport.Y - topInset)
		end

		local ref = Theme.REFERENCE_SIZE
		local factor = math.min(usableX / ref.X, usableY / ref.Y)
		-- Touch screens are viewed closer; apply a modest boost while keeping
		-- virtual height >= 670 px so modals and SideMenu never overflow on mobile.
		if UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled then
			local maxTouchFactor = usableY / 670
			factor = math.min(factor * 1.06, maxTouchFactor)
		end
		factor = math.min(factor, 1.35)
		if factor <= 0 then
			return
		end
		uiScale.Scale = factor
		-- A scaled canvas would overflow or underfill the screen: size it at
		-- 1/factor so that, once scaled, it covers exactly the whole viewport and
		-- corner-anchored widgets stay in their corners on any aspect ratio.
		if target:IsA("GuiObject") then
			local gui = target :: any
			gui.AnchorPoint = Vector2.zero
			gui.Position = UDim2.fromScale(0, 0)
			gui.Size = UDim2.fromScale(1 / factor, 1 / factor)
		end
	end

	local function bindCamera()
		if destroyed then
			return
		end
		if cameraConn then
			cameraConn:Disconnect()
			cameraConn = nil
		end
		local camera = Workspace.CurrentCamera
		if camera then
			cameraConn = camera:GetPropertyChangedSignal("ViewportSize"):Connect(update)
		end
		update()
	end

	currentCameraConn = Workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(bindCamera)
	target.Destroying:Connect(cleanup)
	uiScale.Destroying:Connect(cleanup)
	local initialScreenGui = resolveScreenGui()
	if initialScreenGui and initialScreenGui ~= target then
		initialScreenGui.Destroying:Connect(cleanup)
	end
	bindCamera()
	return uiScale
end

-- 12450 -> "12 450" (French thousands separator, non-breaking space).
function UIUtil.formatNumber(value: number): string
	local n = math.floor(value + 0.5)
	local negative = n < 0
	local s = tostring(math.abs(n))
	-- Group with an ASCII comma first: reversing a multi-byte UTF-8 space would corrupt it.
	local grouped = s:reverse():gsub("(%d%d%d)", "%1,"):reverse()
	if grouped:sub(1, 1) == "," then
		grouped = grouped:sub(2)
	end
	local out = grouped:gsub(",", "\u{00A0}")
	return (if negative then "-" else "") .. out
end

-- 12450 -> "12,4 k" ; 2300000 -> "2,3 M" (compact, for badges/popups).
function UIUtil.formatCompact(value: number): string
	local abs = math.abs(value)
	if abs >= 1e6 then
		return (string.format("%.1f\u{00A0}M", value / 1e6):gsub("%.", ","))
	elseif abs >= 1e4 then
		return (string.format("%.1f\u{00A0}k", value / 1e3):gsub("%.", ","))
	end
	return UIUtil.formatNumber(value)
end

-- 151 -> "2:31"
function UIUtil.formatClock(seconds: number): string
	local s = math.max(0, math.floor(seconds))
	return string.format("%d:%02d", s // 60, s % 60)
end

-- string.upper leaves UTF-8 accents lowercase; é (C3 A9) -> É (C3 89) is the same -32 shift; œ (C5 93) -> Œ (C5 92).
function UIUtil.upperFrench(text: string): string
	local upper = text:upper():gsub("\195([\160-\190])", function(c: string)
		return "\195" .. string.char(c:byte() - 32)
	end)
	return (upper:gsub("\197\147", "\197\146"))
end

return UIUtil
