--!strict
--[[
	ASTREIA - Welcome guide (V4 Phase 3)
	A small, non-intrusive strip at the top of the screen for new players,
	driven by the server's TutorialManager (NetworkContract Domain K):

	   (1) Capture ta première étoile  ->  (2) Fais un tirage à l'Observatoire
	   ->  (3) Équipe ton aura                         +150 Stardust  · Passer

	  - the current step glows and bobs; its hint (Config.Tutorial) sits
	    under the strip;
	  - done steps turn gold with a check and a little star burst;
	  - when all three are done: "Guide terminé ! +150 Stardust", Stardust fly
	    to the HUD, and the strip slides away for good;
	  - "Passer" (two clicks) -> RequestSkipTutorial.
	Hidden during catches / gacha reveals / cutscenes (UIBus focus) and while
	a panel is open. Never shown again once Completed or Skipped.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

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

local create = UIUtil.create
local O = Ornate.Colors
local F = Ornate.Fonts

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

ClientState.Start()

local STRIP_W, STRIP_H = 752, 64
local TOP_Y = 206 -- fallback only; the strip sits under the HUD top stack (AstreiaTopStackBottom)
local HINT_H = 40 -- two lines of 13 px text
local CONFIRM_SECONDS = 3
local STEP_W, DOT_W = 170, 42
-- Right edge of the HUD's left column (daily chest card, its widest card); the strip keeps 6 px clear of it.
local LEFT_COLUMN_RIGHT = Theme.EDGE_MARGIN + 240

-- Short labels for the strip (Config.Tutorial keeps the full hints).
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
-- GUI
-- ============================================================================

local screenGui: ScreenGui = create("ScreenGui", {
	Name = "AstreiaTutorial",
	ResetOnSpawn = false,
	IgnoreGuiInset = true,
	DisplayOrder = 13,
	Enabled = false,
	ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
	Parent = playerGui,
})
local canvas: Frame = create("Frame", { BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1), Parent = screenGui })
local canvasScale = UIUtil.attachAutoScale(canvas)

local function topY(): number
	local stackBottom = playerGui:GetAttribute("AstreiaTopStackBottom")
	return if type(stackBottom) == "number" then stackBottom / canvasScale.Scale + 6 else TOP_Y
end

local holder: CanvasGroup = create("CanvasGroup", {
	Name = "Guide",
	BackgroundTransparency = 1,
	AnchorPoint = Vector2.new(0.5, 0),
	Position = UDim2.new(0.5, 0, 0, TOP_Y),
	Size = UDim2.fromOffset(STRIP_W, STRIP_H + 4 + HINT_H),
	Parent = canvas,
})

local strip = Ornate.frame({
	Name = "Strip",
	BackgroundTransparency = 0.18,
	Size = UDim2.fromOffset(STRIP_W, STRIP_H),
	Parent = holder,
}, { corners = false })

local hint: TextLabel = create("TextLabel", {
	Name = "Hint",
	BackgroundColor3 = O.NightDeep,
	BackgroundTransparency = 0.35,
	AnchorPoint = Vector2.new(0.5, 0),
	Position = UDim2.new(0.5, 0, 0, STRIP_H + 4),
	Size = UDim2.fromOffset(STRIP_W - 60, HINT_H),
	TextWrapped = true,
	FontFace = F.Serif,
	Text = "",
	TextColor3 = O.InkSoft,
	TextSize = 13,
	Parent = holder,
}, { UIUtil.corner(UDim.new(1, 0)), UIUtil.padding(0, 14) })

local row: Frame = create("Frame", {
	BackgroundTransparency = 1,
	Position = UDim2.fromOffset(14, 0),
	Size = UDim2.new(1, -174, 1, 0),
	ZIndex = 4,
	Parent = strip,
}, {
	create("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal,
		VerticalAlignment = Enum.VerticalAlignment.Center,
		Padding = UDim.new(0, 6),
		SortOrder = Enum.SortOrder.LayoutOrder,
	}),
})

type StepView = { id: string, frame: Frame, badge: TextLabel, label: TextLabel, scale: UIScale, check: Frame }
local views: { StepView } = {}

local function checkMark(parent: Instance): Frame
	local c: Frame = create("Frame", { BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1), Visible = false, ZIndex = 8, Parent = parent })
	create("Frame", { BackgroundColor3 = O.NightDeep, AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.34, 0.6), Size = UDim2.fromOffset(8, 3), Rotation = 45, ZIndex = 8, Parent = c }, { UIUtil.corner(UDim.new(1, 0)) })
	create("Frame", { BackgroundColor3 = O.NightDeep, AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.6, 0.47), Size = UDim2.fromOffset(15, 3), Rotation = -55, ZIndex = 8, Parent = c }, { UIUtil.corner(UDim.new(1, 0)) })
	return c
end

for i, step in steps do
	if i > 1 then
		-- connector arrow
		local arrow: Frame = create("Frame", { BackgroundTransparency = 1, Size = UDim2.fromOffset(16, 20), LayoutOrder = i * 2 - 1, ZIndex = 5, Parent = row })
		create("Frame", { BackgroundColor3 = O.Gold, AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.4, 0.5), Size = UDim2.fromOffset(9, 9), Rotation = 45, BackgroundTransparency = 0.2, ZIndex = 5, Parent = arrow })
	end
	local frame: Frame = create("Frame", {
		Name = step.Id,
		BackgroundColor3 = O.NightSoft,
		BackgroundTransparency = 0.4,
		Size = UDim2.fromOffset(STEP_W, 44),
		LayoutOrder = i * 2,
		ZIndex = 5,
		Parent = row,
	}, {
		UIUtil.corner(UDim.new(1, 0)),
		create("UIStroke", { Name = "Edge", Color = O.GoldDeep, Thickness = 1.5, Transparency = 0.3 }),
	})
	local scale: UIScale = create("UIScale", { Parent = frame })
	local badge: TextLabel = create("TextLabel", {
		BackgroundColor3 = O.NightDeep,
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.new(0, 6, 0.5, 0),
		Size = UDim2.fromOffset(30, 30),
		FontFace = Theme.Fonts.BodyBold,
		Text = tostring(i),
		TextColor3 = O.GoldBright,
		TextSize = 22,
		TextXAlignment = Enum.TextXAlignment.Center,
		TextYAlignment = Enum.TextYAlignment.Center,
		ZIndex = 7,
		Parent = frame,
	}, { UIUtil.corner(UDim.new(1, 0)), create("UIStroke", { Color = O.Gold, Thickness = 1.5 }) })
	local check = checkMark(badge)
	local label: TextLabel = create("TextLabel", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(42, 0),
		Size = UDim2.new(1, -48, 1, 0),
		FontFace = F.SerifBold,
		Text = SHORT[step.Id] or step.Title,
		TextColor3 = O.InkSoft,
		TextSize = 12,
		TextWrapped = true,
		TextXAlignment = Enum.TextXAlignment.Left,
		ZIndex = 7,
		Parent = frame,
	})
	table.insert(views, { id = step.Id, frame = frame, badge = badge, label = label, scale = scale, check = check })
end

local reward: TextLabel = create("TextLabel", {
	BackgroundTransparency = 1,
	AnchorPoint = Vector2.new(1, 0),
	Position = UDim2.new(1, -14, 0, 8),
	Size = UDim2.fromOffset(140, 24),
	FontFace = F.SerifBold,
	Text = "+" .. UIUtil.formatNumber(rewardStardust) .. " Stardust",
	TextColor3 = O.GoldBright,
	TextSize = 17,
	TextXAlignment = Enum.TextXAlignment.Right,
	ZIndex = 6,
	Parent = strip,
})
local skipButton: TextButton = create("TextButton", {
	AutoButtonColor = false,
	BackgroundTransparency = 1,
	AnchorPoint = Vector2.new(1, 1),
	Position = UDim2.new(1, -14, 1, -8),
	Size = UDim2.fromOffset(140, 24),
	FontFace = F.SerifBold,
	Text = "Passer le guide",
	TextColor3 = O.InkSoft,
	TextSize = 14,
	TextXAlignment = Enum.TextXAlignment.Right,
	ZIndex = 6,
	Parent = strip,
})

-- ============================================================================
-- State
-- ============================================================================

local state: any = nil -- Types.TutorialStateData
local panelsOpen: { [string]: boolean } = {}
local confirmSkipUntil = 0
local finished = false

local function shouldShow(): boolean
	if finished or not state or state.Completed or state.Skipped then
		return false
	end
	if UIBus.IsFocused() or next(panelsOpen) ~= nil then
		return false
	end
	return true
end

local function hintFor(stepId: string?): string
	for _, step in steps do
		if step.Id == stepId then
			return step.Description or ""
		end
	end
	return ""
end

-- Narrow screens (phones): the full strip would cover the HUD's left column, so only the
-- current step keeps its label and the others shrink to numbered dots. Desktop never qualifies.
local function layoutStrip()
	local compact = screenGui.AbsoluteSize.X / canvasScale.Scale < STRIP_W + 2 * (LEFT_COLUMN_RIGHT + 6)
	local stripW = STRIP_W
	for _, v in views do
		local dot = compact and not (state and state.CurrentStepId == v.id)
		v.frame.Size = if dot then UDim2.fromOffset(DOT_W, DOT_W) else UDim2.fromOffset(STEP_W, 44)
		v.label.Visible = not dot
		if dot then
			stripW -= STEP_W - DOT_W
		end
	end
	holder.Size = UDim2.fromOffset(stripW, STRIP_H + 4 + HINT_H)
	strip.Size = UDim2.fromOffset(stripW, STRIP_H)
	hint.Size = UDim2.fromOffset(stripW - 60, HINT_H)
end

local function render()
	if not state then
		return
	end
	for _, v in views do
		local done = state.Steps and state.Steps[v.id] == true
		local current = state.CurrentStepId == v.id
		local edge = v.frame:FindFirstChild("Edge") :: UIStroke?
		v.check.Visible = done
		v.badge.Text = if done then "" else tostring(table.find(views, v) or "")
		v.badge.BackgroundColor3 = if done then O.GoldBright else O.NightDeep
		v.badge.TextColor3 = if current then O.GoldBright else O.Gold
		v.badge.TextTransparency = if done or current then 0 else 0.2
		v.label.TextColor3 = if done then O.GoldBright elseif current then O.Ink else O.InkMuted
		v.frame.BackgroundColor3 = if current then O.NightSoft:Lerp(O.Gold, 0.18) else O.NightSoft
		if edge then
			edge.Color = if current or done then O.GoldBright else O.GoldDeep
			edge.Thickness = if current then 2.5 else 1.5
		end
	end
	hint.Text = hintFor(state.CurrentStepId)
	hint.Visible = hint.Text ~= ""
	layoutStrip()
end

local visible = false
local function setVisible(show: boolean)
	if show == visible then
		return
	end
	visible = show
	if show then
		screenGui.Enabled = true
		holder.Position = UDim2.new(0.5, 0, 0, topY() - 30)
		holder.GroupTransparency = 1
		UIUtil.tween(holder, Theme.Motion.Normal, { Position = UDim2.new(0.5, 0, 0, topY()), GroupTransparency = 0 })
	else
		local t = UIUtil.tween(holder, Theme.Motion.Normal, { Position = UDim2.new(0.5, 0, 0, topY() - 30), GroupTransparency = 1 })
		t.Completed:Once(function()
			if not visible then
				screenGui.Enabled = false
			end
		end)
	end
end

local function refreshVisibility()
	setVisible(shouldShow())
end

-- Follow the HUD stack (event bar appearing, viewport resize).
local function followStack()
	if visible then
		UIUtil.tween(holder, Theme.Motion.Normal, { Position = UDim2.new(0.5, 0, 0, topY()) })
	end
end
playerGui:GetAttributeChangedSignal("AstreiaTopStackBottom"):Connect(followStack)
canvasScale:GetPropertyChangedSignal("Scale"):Connect(followStack)
screenGui:GetPropertyChangedSignal("AbsoluteSize"):Connect(layoutStrip)
canvasScale:GetPropertyChangedSignal("Scale"):Connect(layoutStrip)

local function burstOn(target: GuiObject)
	if Settings.reducedMotion() then
		return
	end
	for i = 1, 10 do
		local s = Ornate.star(target, math.random(10, 16), O.GoldBright, 0, 20)
		s.Position = UDim2.fromScale(0.15, 0.5)
		local a = (i / 10) * math.pi * 2
		UIUtil.tween(s, TweenInfo.new(0.6, Enum.EasingStyle.Quint, Enum.EasingDirection.Out), {
			Position = UDim2.new(0.15, math.cos(a) * 46, 0.5, math.sin(a) * 30),
			Size = UDim2.fromOffset(2, 2),
		})
		task.delay(0.62, function()
			s:Destroy()
		end)
	end
end

local function applyState(newState: any, newlyCompleted: string?, justCompleted: boolean?, stardust: number?)
	state = newState
	render()
	if newlyCompleted then
		for _, v in views do
			if v.id == newlyCompleted then
				Audio.PlayUI("Gain", 1.3)
				burstOn(v.frame)
				v.scale.Scale = 1.15
				UIUtil.tween(v.scale, Theme.Motion.Pop, { Scale = 1 })
			end
		end
	end
	if justCompleted then
		finished = true
		Audio.PlayStinger("RareDiscovery")
		Toast.show(string.format("Guide terminé ! +%s Stardust", UIUtil.formatNumber(stardust or rewardStardust)), "Rare", 5)
		UIBus.FlyToHud:Fire("Stardust", reward.AbsolutePosition + reward.AbsoluteSize / 2, O.GoldBright)
		task.delay(2.2, function()
			setVisible(false)
		end)
		return
	end
	refreshVisibility()
end

-- ============================================================================
-- Wiring
-- ============================================================================

UIUtil.bindButton(skipButton, function()
	if os.clock() > confirmSkipUntil then
		confirmSkipUntil = os.clock() + CONFIRM_SECONDS
		skipButton.Text = "Sûr ? Clique encore"
		skipButton.TextColor3 = O.Danger
		task.delay(CONFIRM_SECONDS + 0.05, function()
			if os.clock() > confirmSkipUntil then
				skipButton.Text = "Passer le guide"
				skipButton.TextColor3 = O.InkSoft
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
	applyState(payload.state, payload.newlyCompletedStepId, payload.justCompletedTutorial, payload.stardustRewarded)
end)

UIBus.FocusModeChanged:Connect(refreshVisibility)
UIBus.PanelStateChanged:Connect(function(name, isOpen)
	panelsOpen[name] = if isOpen then true else nil
	refreshVisibility()
end)

-- Gentle bob on the current step
task.spawn(function()
	while true do
		task.wait(1.6)
		if visible and state and not Settings.reducedMotion() then
			for _, v in views do
				if v.id == state.CurrentStepId then
					UIUtil.tween(v.scale, TweenInfo.new(0.25, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Scale = 1.06 })
					task.delay(0.3, function()
						UIUtil.tween(v.scale, TweenInfo.new(0.4, Enum.EasingStyle.Sine), { Scale = 1 })
					end)
				end
			end
		end
	end
end)

-- Initial state (after the profile and the loading screen)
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
