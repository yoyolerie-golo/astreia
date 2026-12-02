--!strict
--[[
	ASTREIA - Welcome Guide (Compact Bottom-Center Strip)
	Compact strip anchored at bottom-center (#0D152B + double gold border 1.5px / 1px inset 4px):
	  - Shifts cleanly above AfkZoneHUD whenever `AfkZoneActive == true`
	  - Left: 3 step indicators (1 -> 2 -> 3) with Icons.new("Check") on completion
	  - Center: Active step title + concise hint
	  - Right: Stardust reward + discreet 2-click "Passer" action (zero green buttons)
	  - Hidden during Focus mode, while any modal is open, and forever once Completed or Skipped.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config")) :: any
local Remotes = require(Shared:WaitForChild("Remotes"))

local Modules = script.Parent:WaitForChild("Modules")
local ClientState = require(Modules:WaitForChild("ClientState"))
local Theme = require(Modules:WaitForChild("Theme"))
local UIUtil = require(Modules:WaitForChild("UIUtil"))
local UIBus = require(Modules:WaitForChild("UIBus"))
local Audio = require(Modules:WaitForChild("Audio"))
local Toast = require(Modules:WaitForChild("Toast"))
local Net = require(Modules:WaitForChild("Net"))
local Settings = require(Modules:WaitForChild("Settings"))
local Ornate = require(Modules:WaitForChild("Ornate"))
local Icons = require(Modules:WaitForChild("Icons"))

local create = UIUtil.create
local D = Theme.DS.Colors
local DSF = Theme.DS.Fonts

local NIGHT_BG = Color3.fromHex("#0D152B")
local GOLD_BORDER = Color3.fromHex("#E6C27A")
local IVORY_TEXT = Color3.fromHex("#F5F0E6")

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")
local isTouchOnly = UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled

ClientState.Start()

local COMPACT_BREAKPOINT = 900
local STRIP_W_DESKTOP = 524
local STRIP_H = 56
local BASE_BOTTOM_Y = -16
local AFK_CLEARANCE_Y_DESKTOP = -70 -- above 44px AfkZoneHUD + 10px gap
local AFK_CLEARANCE_Y_COMPACT = -66 -- above 40px AfkZoneHUD + 10px gap
local TOUCH_LEFT_SAFE_PX = 165
local TOUCH_RIGHT_SAFE_PX = 145
local CONFIRM_SECONDS = 3

local isCompact = false
local centerOffsetX = 0

local SHORT: { [string]: string } = {
	FirstCatch = "Capture ta première étoile",
	FirstGacha = "Fais un tirage à l'Observatoire",
	FirstEquipAura = "Équipe ton aura",
}

local steps: { any } = {}
for _, step in (Config.Tutorial and Config.Tutorial.Steps) or {} do
	table.insert(steps, step)
end
table.sort(steps, function(a, b)
	return (a.Order or 0) < (b.Order or 0)
end)
local rewardStardust: number = (Config.Tutorial and Config.Tutorial.CompletionRewardStardust) or 150

-- ============================================================================
-- GUI Construction (Bottom-Center, #0D152B + Double Gold Frame 1.5px / 1px inset 4px)
-- ============================================================================

local screenGui: ScreenGui = create("ScreenGui", {
	Name = "AstreiaTutorial",
	ResetOnSpawn = false,
	IgnoreGuiInset = false,
	DisplayOrder = 13,
	Enabled = false,
	ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
	Parent = playerGui,
})
local canvas: Frame = create("Frame", {
	Name = "Canvas",
	BackgroundTransparency = 1,
	Size = UDim2.fromScale(1, 1),
	Parent = screenGui,
})
local canvasScale = UIUtil.attachAutoScale(canvas)

local function targetBottomY(): number
	if player:GetAttribute("AfkZoneActive") == true then
		return if isCompact then AFK_CLEARANCE_Y_COMPACT else AFK_CLEARANCE_Y_DESKTOP
	end
	return BASE_BOTTOM_Y
end

local holder: CanvasGroup = create("CanvasGroup", {
	Name = "Guide",
	BackgroundTransparency = 1,
	AnchorPoint = Vector2.new(0.5, 1),
	Position = UDim2.new(0.5, 0, 1, targetBottomY()),
	Size = UDim2.fromOffset(STRIP_W_DESKTOP, STRIP_H),
	GroupTransparency = 1,
	ZIndex = 6,
	Parent = canvas,
})

local strip: Frame = create("Frame", {
	Name = "Strip",
	BackgroundColor3 = NIGHT_BG,
	BackgroundTransparency = 0.14,
	Size = UDim2.fromScale(1, 1),
	ZIndex = 6,
	Parent = holder,
}, {
	create("UICorner", { CornerRadius = UDim.new(0, 8) }),
	create("UIStroke", {
		Name = "OuterStroke",
		Color = GOLD_BORDER,
		Thickness = 1.5,
		Transparency = 0.12,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
	}),
})

-- Inner gold border: 1px inset 4px on all sides
create("Frame", {
	Name = "InnerBorder",
	BackgroundTransparency = 1,
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.fromScale(0.5, 0.5),
	Size = UDim2.new(1, -8, 1, -8),
	ZIndex = 7,
	Parent = strip,
}, {
	create("UICorner", { CornerRadius = UDim.new(0, 5) }),
	create("UIStroke", {
		Color = GOLD_BORDER,
		Thickness = 1,
		Transparency = 0.55,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
	}),
})

-- Left: compact 3-step indicator row
local stepsLayout: UIListLayout = create("UIListLayout", {
	FillDirection = Enum.FillDirection.Horizontal,
	VerticalAlignment = Enum.VerticalAlignment.Center,
	Padding = UDim.new(0, 4),
	SortOrder = Enum.SortOrder.LayoutOrder,
})
local stepsRow: Frame = create("Frame", {
	Name = "StepsRow",
	BackgroundTransparency = 1,
	AnchorPoint = Vector2.new(0, 0.5),
	Position = UDim2.new(0, 14, 0.5, 0),
	Size = UDim2.fromOffset(102, 28),
	ZIndex = 8,
	Parent = strip,
}, {
	stepsLayout,
})

type StepView = {
	id: string,
	badge: TextLabel,
	stroke: UIStroke,
	scale: UIScale,
	check: ImageLabel,
}
local views: { StepView } = {}
local connectors: { Frame } = {}

for i, step in ipairs(steps) do
	if i > 1 then
		local connBar: Frame = create("Frame", {
			Name = "Connector" .. i,
			BackgroundColor3 = GOLD_BORDER,
			BackgroundTransparency = 0.45,
			BorderSizePixel = 0,
			Size = UDim2.fromOffset(10, 2),
			LayoutOrder = i * 2 - 1,
			ZIndex = 8,
			Parent = stepsRow,
		})
		table.insert(connectors, connBar)
	end

	local badge: TextLabel = create("TextLabel", {
		Name = step.Id,
		BackgroundColor3 = D.CardBg,
		BackgroundTransparency = 0.15,
		Size = UDim2.fromOffset(24, 24),
		FontFace = DSF.BodyBold,
		Text = tostring(i),
		TextColor3 = GOLD_BORDER,
		TextSize = 12,
		TextXAlignment = Enum.TextXAlignment.Center,
		TextYAlignment = Enum.TextYAlignment.Center,
		LayoutOrder = i * 2,
		ZIndex = 9,
		Parent = stepsRow,
	}, {
		create("UICorner", { CornerRadius = UDim.new(1, 0) }),
	})

	local badgeStroke: UIStroke = create("UIStroke", {
		Name = "Edge",
		Color = GOLD_BORDER,
		Thickness = 1.5,
		Transparency = 0.35,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		Parent = badge,
	})
	local badgeScale: UIScale = create("UIScale", { Parent = badge })
	local check = Icons.new(badge, "Check", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(16, 16),
		Visible = false,
		ZIndex = 10,
	})

	table.insert(views, {
		id = step.Id,
		badge = badge,
		stroke = badgeStroke,
		scale = badgeScale,
		check = check,
	})
end

-- Center: active step title + 1-line hint
local centerColumn: Frame = create("Frame", {
	Name = "CenterInfo",
	BackgroundTransparency = 1,
	Position = UDim2.fromOffset(124, 9),
	Size = UDim2.new(1, -228, 1, -18),
	ZIndex = 8,
	Parent = strip,
})

local stepTitle: TextLabel = create("TextLabel", {
	Name = "StepTitle",
	BackgroundTransparency = 1,
	Position = UDim2.fromOffset(0, 0),
	Size = UDim2.new(1, 0, 0, 18),
	FontFace = DSF.BodyBold,
	Text = "",
	TextColor3 = IVORY_TEXT,
	TextSize = 13,
	TextTruncate = Enum.TextTruncate.AtEnd,
	TextXAlignment = Enum.TextXAlignment.Left,
	ZIndex = 8,
	Parent = centerColumn,
})

local stepHint: TextLabel = create("TextLabel", {
	Name = "StepHint",
	BackgroundTransparency = 1,
	Position = UDim2.fromOffset(0, 19),
	Size = UDim2.new(1, 0, 0, 16),
	FontFace = DSF.Body,
	Text = "",
	TextColor3 = D.Secondary,
	TextSize = 11,
	TextTruncate = Enum.TextTruncate.AtEnd,
	TextXAlignment = Enum.TextXAlignment.Left,
	ZIndex = 8,
	Parent = centerColumn,
})

-- Right: Stardust reward + discreet 2-click Skip
local rightColumn: Frame = create("Frame", {
	Name = "RightActions",
	BackgroundTransparency = 1,
	AnchorPoint = Vector2.new(1, 0.5),
	Position = UDim2.new(1, -14, 0.5, 0),
	Size = UDim2.fromOffset(88, 38),
	ZIndex = 8,
	Parent = strip,
})

local rewardRow: Frame = create("Frame", {
	Name = "Reward",
	BackgroundTransparency = 1,
	AnchorPoint = Vector2.new(1, 0),
	Position = UDim2.fromScale(1, 0),
	Size = UDim2.fromOffset(88, 18),
	ZIndex = 8,
	Parent = rightColumn,
}, {
	create("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal,
		HorizontalAlignment = Enum.HorizontalAlignment.Right,
		VerticalAlignment = Enum.VerticalAlignment.Center,
		Padding = UDim.new(0, 4),
		SortOrder = Enum.SortOrder.LayoutOrder,
	}),
})

local rewardIcon = Icons.new(rewardRow, "Stardust", {
	Size = UDim2.fromOffset(15, 15),
	LayoutOrder = 1,
	ZIndex = 9,
})

local rewardLabel: TextLabel = create("TextLabel", {
	BackgroundTransparency = 1,
	AutomaticSize = Enum.AutomaticSize.X,
	Size = UDim2.fromOffset(0, 18),
	FontFace = DSF.BodyBold,
	Text = "+" .. UIUtil.formatNumber(rewardStardust),
	TextColor3 = D.GoldBright,
	TextSize = 12,
	LayoutOrder = 2,
	ZIndex = 9,
	Parent = rewardRow,
})

local skipButton: TextButton = create("TextButton", {
	Name = "SkipButton",
	AutoButtonColor = false,
	BackgroundTransparency = 1,
	AnchorPoint = Vector2.new(1, 1),
	Position = UDim2.fromScale(1, 1),
	Size = UDim2.fromOffset(88, 18),
	FontFace = DSF.BodyBold,
	Text = "Passer",
	TextColor3 = D.Muted,
	TextSize = 11,
	TextXAlignment = Enum.TextXAlignment.Right,
	ZIndex = 9,
	Parent = rightColumn,
})

-- ============================================================================
-- State
-- ============================================================================

local state: any = nil
local modalOpen = false
local confirmSkipUntil = 0
local finished = false
local visible = false

local function shouldShow(): boolean
	if finished or not state or state.Completed or state.Skipped then
		return false
	end
	if UIBus.IsFocused() or modalOpen then
		return false
	end
	return true
end

local function stepInfoFor(stepId: string?): (string, string)
	for _, step in ipairs(steps) do
		if step.Id == stepId then
			local title = SHORT[step.Id] or step.Title or ""
			local desc = step.Description or ""
			return title, desc
		end
	end
	return "Guide d'Astreia", ""
end

local function layoutStrip()
	local camera = Workspace.CurrentCamera
	local viewportWidth = if camera and camera.ViewportSize.X > 0
		then camera.ViewportSize.X
		else math.max(screenGui.AbsoluteSize.X, 1280)
	local scale = math.max(canvasScale.Scale, 0.01)
	local compact = viewportWidth < COMPACT_BREAKPOINT
	isCompact = compact

	local width: number
	if compact then
		-- Dynamically capped to [260, 360] with 310 px reserved for joystick (165) + jump button (145)
		width = math.clamp(math.floor(viewportWidth - 310), 260, 360)
		local safeCenterRealX = TOUCH_LEFT_SAFE_PX + (viewportWidth - TOUCH_LEFT_SAFE_PX - TOUCH_RIGHT_SAFE_PX) * 0.5
		centerOffsetX = math.round((safeCenterRealX - viewportWidth * 0.5) / scale)

		local tight = width < 310
		local badgeSz = if tight then 18 else 20
		local checkSz = if tight then 12 else 14
		local connW = if tight then 4 else 6
		local stepGap = if tight then 2 else 3
		local stepsW = if tight then 68 else 82
		local rightW = if tight then 62 else 70
		local edgePad = if tight then 8 else 10

		stepsRow.Position = UDim2.new(0, edgePad, 0.5, 0)
		stepsRow.Size = UDim2.fromOffset(stepsW, 24)
		stepsLayout.Padding = UDim.new(0, stepGap)
		for _, v in ipairs(views) do
			v.badge.Size = UDim2.fromOffset(badgeSz, badgeSz)
			v.badge.TextSize = if tight then 10 else 11
			v.check.Size = UDim2.fromOffset(checkSz, checkSz)
		end
		for _, connBar in ipairs(connectors) do
			connBar.Size = UDim2.fromOffset(connW, 2)
		end

		rightColumn.Position = UDim2.new(1, -edgePad, 0.5, 0)
		rightColumn.Size = UDim2.fromOffset(rightW, 36)
		rewardRow.Size = UDim2.fromOffset(rightW, 16)
		skipButton.Size = UDim2.fromOffset(rightW, 18)
		rewardIcon.Size = UDim2.fromOffset(if tight then 12 else 13, if tight then 12 else 13)
		rewardLabel.TextSize = 11
		skipButton.TextSize = 10

		local centerLeft = edgePad + stepsW + 6
		local centerRight = edgePad + rightW + 6
		centerColumn.Position = UDim2.fromOffset(centerLeft, 9)
		centerColumn.Size = UDim2.new(1, -(centerLeft + centerRight), 1, -18)
		stepTitle.TextSize = if tight then 11 else 12
		stepHint.TextSize = 10
	else
		width = STRIP_W_DESKTOP
		centerOffsetX = 0

		stepsRow.Position = UDim2.new(0, 14, 0.5, 0)
		stepsRow.Size = UDim2.fromOffset(102, 28)
		stepsLayout.Padding = UDim.new(0, 4)
		for _, v in ipairs(views) do
			v.badge.Size = UDim2.fromOffset(24, 24)
			v.badge.TextSize = 12
			v.check.Size = UDim2.fromOffset(16, 16)
		end
		for _, connBar in ipairs(connectors) do
			connBar.Size = UDim2.fromOffset(10, 2)
		end

		rightColumn.Position = UDim2.new(1, -14, 0.5, 0)
		rightColumn.Size = UDim2.fromOffset(88, 38)
		rewardRow.Size = UDim2.fromOffset(88, 18)
		skipButton.Size = UDim2.fromOffset(88, 18)
		rewardIcon.Size = UDim2.fromOffset(15, 15)
		rewardLabel.TextSize = 12
		skipButton.TextSize = 11

		centerColumn.Position = UDim2.fromOffset(124, 9)
		centerColumn.Size = UDim2.new(1, -228, 1, -18)
		stepTitle.TextSize = 13
		stepHint.TextSize = 11
	end

	holder.Size = UDim2.fromOffset(width, STRIP_H)
	if visible then
		holder.Position = UDim2.new(0.5, centerOffsetX, 1, targetBottomY())
	end
end

local function syncVerticalPosition(animate: boolean)
	local pos = UDim2.new(0.5, centerOffsetX, 1, targetBottomY())
	if animate and visible and not Settings.reducedMotion() then
		UIUtil.tween(holder, Theme.Motion.Normal, { Position = pos })
	else
		holder.Position = pos
	end
end

local function render()
	if not state then
		return
	end
	for i, v in ipairs(views) do
		local done = state.Steps and state.Steps[v.id] == true
		local current = state.CurrentStepId == v.id
		v.check.Visible = done
		v.badge.Text = if done then "" else tostring(i)
		v.badge.BackgroundColor3 = if done then D.GoldDark:Lerp(NIGHT_BG, 0.55) elseif current then D.CardBg else NIGHT_BG
		v.badge.TextColor3 = if current then D.GoldBright else D.Secondary
		v.stroke.Color = if done or current then D.GoldBright else GOLD_BORDER
		v.stroke.Thickness = if current then 2 else 1.2
		v.stroke.Transparency = if done or current then 0 else 0.5
	end

	local title, desc = stepInfoFor(state.CurrentStepId)
	stepTitle.Text = title
	stepHint.Text = desc
	layoutStrip()
end

local function setVisible(show: boolean)
	if show == visible then
		return
	end
	visible = show
	local y = targetBottomY()
	if show then
		screenGui.Enabled = true
		if Settings.reducedMotion() then
			holder.Position = UDim2.new(0.5, centerOffsetX, 1, y)
			holder.GroupTransparency = 0
		else
			holder.Position = UDim2.new(0.5, centerOffsetX, 1, y + 18)
			holder.GroupTransparency = 1
			UIUtil.tween(holder, Theme.Motion.Normal, {
				Position = UDim2.new(0.5, centerOffsetX, 1, y),
				GroupTransparency = 0,
			})
		end
	else
		if Settings.reducedMotion() then
			holder.GroupTransparency = 1
			screenGui.Enabled = false
		else
			local t = UIUtil.tween(holder, Theme.Motion.Normal, {
				Position = UDim2.new(0.5, centerOffsetX, 1, y + 18),
				GroupTransparency = 1,
			})
			t.Completed:Once(function()
				if not visible then
					screenGui.Enabled = false
				end
			end)
		end
	end
end

local function refreshVisibility()
	setVisible(shouldShow())
end

player:GetAttributeChangedSignal("AfkZoneActive"):Connect(function()
	syncVerticalPosition(true)
end)
screenGui:GetPropertyChangedSignal("AbsoluteSize"):Connect(layoutStrip)
canvasScale:GetPropertyChangedSignal("Scale"):Connect(layoutStrip)

do
	local viewportConn: RBXScriptConnection? = nil
	local function bindCameraViewport()
		if viewportConn then
			viewportConn:Disconnect()
			viewportConn = nil
		end
		local camera = Workspace.CurrentCamera
		if camera then
			viewportConn = camera:GetPropertyChangedSignal("ViewportSize"):Connect(layoutStrip)
		end
		layoutStrip()
	end
	Workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(bindCameraViewport)
	bindCameraViewport()
end

local function burstOn(target: GuiObject)
	if Settings.reducedMotion() then
		return
	end
	for i = 1, 8 do
		local s = Ornate.star(target, math.random(8, 13), D.GoldBright, 0, 20)
		s.Position = UDim2.fromScale(0.5, 0.5)
		local a = (i / 8) * math.pi * 2
		UIUtil.tween(s, TweenInfo.new(0.55, Enum.EasingStyle.Quint, Enum.EasingDirection.Out), {
			Position = UDim2.new(0.5, math.cos(a) * 32, 0.5, math.sin(a) * 24),
			Size = UDim2.fromOffset(2, 2),
		})
		task.delay(0.58, function()
			if s.Parent then
				s:Destroy()
			end
		end)
	end
end

local function applyState(newState: any, newlyCompleted: string?, justCompleted: boolean?, stardust: number?)
	state = newState
	render()
	if newlyCompleted then
		for _, v in ipairs(views) do
			if v.id == newlyCompleted then
				Audio.PlayUI("Gain", 1.3)
				burstOn(v.badge)
				v.scale.Scale = 1.25
				UIUtil.tween(v.scale, Theme.Motion.Pop, { Scale = 1 })
			end
		end
	end
	if justCompleted then
		finished = true
		Audio.PlayStinger("RareDiscovery")
		Toast.show(string.format("Guide terminé ! +%s Stardust", UIUtil.formatNumber(stardust or rewardStardust)), "Rare", 4.5)
		UIBus.FlyToHud:Fire("Stardust", rewardLabel.AbsolutePosition + rewardLabel.AbsoluteSize / 2, D.GoldBright)
		task.delay(2.0, function()
			setVisible(false)
		end)
		return
	end
	refreshVisibility()
end

-- ============================================================================
-- Wiring & Modal Respiration
-- ============================================================================

UIUtil.bindButton(skipButton, function()
	if os.clock() > confirmSkipUntil then
		confirmSkipUntil = os.clock() + CONFIRM_SECONDS
		skipButton.Text = "Confirmer ?"
		skipButton.TextColor3 = D.Danger
		task.delay(CONFIRM_SECONDS + 0.05, function()
			if os.clock() > confirmSkipUntil then
				skipButton.Text = "Passer"
				skipButton.TextColor3 = D.Muted
			end
		end)
		return
	end
	confirmSkipUntil = 0
	local response = Net.invoke("RequestSkipTutorial", nil, 10)
	if response.ok and response.data then
		applyState(response.data)
		setVisible(false)
	else
		Toast.fromError(response)
	end
end, { silent = false })

Remotes.GetEvent("TutorialUpdated").OnClientEvent:Connect(function(payload: any)
	if type(payload) ~= "table" or type(payload.state) ~= "table" then
		return
	end
	applyState(payload.state, payload.newlyCompletedStepId, payload.justCompletedTutorial, payload.stardustRewarded)
end)

UIBus.FocusModeChanged:Connect(refreshVisibility)

do
	local busAny: any = UIBus
	if type(busAny.IsModalOpen) == "function" then
		modalOpen = busAny.IsModalOpen() == true
	end
	if busAny.ModalOpenChanged ~= nil then
		busAny.ModalOpenChanged:Connect(function(isOpen: boolean)
			modalOpen = isOpen == true
			refreshVisibility()
		end)
	else
		local openPanels: { [string]: boolean } = {}
		UIBus.PanelStateChanged:Connect(function(panelName: UIBus.PanelName, isOpen: boolean)
			openPanels[panelName] = if isOpen then true else nil
			modalOpen = next(openPanels) ~= nil
			refreshVisibility()
		end)
	end
end

-- Gentle pulse on active step badge
task.spawn(function()
	while screenGui.Parent do
		task.wait(1.8)
		if visible and state and not Settings.reducedMotion() then
			for _, v in ipairs(views) do
				if v.id == state.CurrentStepId then
					UIUtil.tween(v.scale, TweenInfo.new(0.24, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Scale = 1.12 })
					task.delay(0.28, function()
						UIUtil.tween(v.scale, TweenInfo.new(0.35, Enum.EasingStyle.Sine), { Scale = 1 })
					end)
				end
			end
		end
	end
end)

-- Initial state (after profile + loading screen)
task.spawn(function()
	ClientState.WaitForProfile(30)
	task.wait(4)
	for _ = 1, 3 do
		local response = Net.invoke("GetTutorialState", nil, 10)
		if response.ok and response.data then
			applyState(response.data)
			return
		end
		task.wait(2)
	end
end)
