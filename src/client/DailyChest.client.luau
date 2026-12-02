--!strict
--[[
	ASTREIA - Daily Offering Chest HUD (Top-Left Compact Button)
	Row 2 button aligned right beside the Quests pill (100x34, #0D152B + #E6C27A):
	  - Shows Daily chest icon (Icons.new("Daily")), ready state or compact countdown,
	    and a fine 7-day gold streak progress bar
	  - Hover tooltip displays exact streak day & HH:MM:SS countdown
	  - Opens DailyLogin panel on click; keeps gold chest marker on minimalist compass
	  - Respects Focus mode & Modal Respiration (UIBus.ModalOpenChanged)
]]

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Modules = script.Parent:WaitForChild("Modules")
local ClientState = require(Modules:WaitForChild("ClientState"))
local Theme = require(Modules:WaitForChild("Theme"))
local UIUtil = require(Modules:WaitForChild("UIUtil"))
local UIBus = require(Modules:WaitForChild("UIBus"))
local Audio = require(Modules:WaitForChild("Audio"))
local Toast = require(Modules:WaitForChild("Toast"))
local Settings = require(Modules:WaitForChild("Settings"))
local Icons = require(Modules:WaitForChild("Icons"))

local create = UIUtil.create
local D = Theme.DS.Colors
local DSF = Theme.DS.Fonts

local NIGHT_BG = Color3.fromHex("#0D152B")
local GOLD_BORDER = Color3.fromHex("#E6C27A")
local IVORY_TEXT = Color3.fromHex("#F5F0E6")

local localPlayer = Players.LocalPlayer
local playerGui = localPlayer:WaitForChild("PlayerGui")
local hud = playerGui:WaitForChild("AstreiaHUD")
local canvas = hud:WaitForChild("Canvas") :: Frame
local compassTrack = canvas:WaitForChild("Compass"):WaitForChild("Face"):WaitForChild("Track") :: Frame

ClientState.Start()

local STREAK_DAYS = 7
local COMPACT_BREAKPOINT = 900
local ROW2_Y_DESKTOP = Theme.EDGE_MARGIN + 48 + 8 -- 72 (aligned with Quests pill)
local ROW2_Y_COMPACT = Theme.EDGE_MARGIN + 48 + 6 -- 70 (tighter top-left quadrant on compact)
local QUEST_OFFSET_X_DESKTOP = Theme.EDGE_MARGIN + 122 + 6 -- 144 (right edge 244 matches Row 1)
local QUEST_OFFSET_X_COMPACT = Theme.EDGE_MARGIN + 116 + 6 -- 138 (right edge 234 fits under Row 1)
local CARD_W_DESKTOP = 100
local CARD_W_COMPACT = 96
local CARD_H_DESKTOP = 34
local CARD_H_COMPACT = 32

local isCompact = false
local currentRow2Y = ROW2_Y_DESKTOP
local currentQuestOffsetX = QUEST_OFFSET_X_DESKTOP
local currentCardW = CARD_W_DESKTOP
local currentCardH = CARD_H_DESKTOP

local focusActive = UIBus.IsFocused()
local modalOpen = false

-- ============================================================================
-- Compact Chest Button (100x34 desktop / 96x32 compact)
-- ============================================================================

local function resolvedCardX(): number
	return if playerGui:GetAttribute("AstreiaQuestPillVisible") == true then currentQuestOffsetX else Theme.EDGE_MARGIN
end

local card: TextButton = create("TextButton", {
	Name = "DailyChest",
	BackgroundColor3 = NIGHT_BG,
	BackgroundTransparency = 0.16,
	Text = "",
	AutoButtonColor = false,
	Position = UDim2.fromOffset(resolvedCardX(), currentRow2Y),
	Size = UDim2.fromOffset(currentCardW, currentCardH),
	Visible = false,
	ZIndex = 6,
	Parent = canvas,
}, {
	create("UICorner", { CornerRadius = UDim.new(0, 8) }),
})

local stroke: UIStroke = create("UIStroke", {
	Name = "OuterStroke",
	Color = GOLD_BORDER,
	Thickness = 1.5,
	Transparency = 0.16,
	ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
	Parent = card,
})

local icon = Icons.new(card, "Daily", {
	Name = "Chest",
	AnchorPoint = Vector2.new(0, 0.5),
	Position = UDim2.new(0, 7, 0.5, -1),
	Size = UDim2.fromOffset(20, 20),
	ZIndex = 7,
})

local label: TextLabel = UIUtil.label({
	Name = "ChestText",
	Text = "Coffre",
	FontFace = DSF.BodyBold,
	TextSize = 11,
	TextColor3 = IVORY_TEXT,
	Position = UDim2.fromOffset(31, 4),
	Size = UDim2.new(1, -37, 0, 18),
	TextTruncate = Enum.TextTruncate.AtEnd,
	ZIndex = 7,
	Parent = card,
})

local streakTrack: Frame = create("Frame", {
	Name = "StreakTrack",
	BackgroundColor3 = Color3.fromRGB(22, 32, 62),
	BackgroundTransparency = 0.25,
	AnchorPoint = Vector2.new(0.5, 1),
	Position = UDim2.new(0.5, 0, 1, -4),
	Size = UDim2.new(1, -14, 0, 3),
	ClipsDescendants = true,
	ZIndex = 7,
	Parent = card,
}, { create("UICorner", { CornerRadius = UDim.new(1, 0) }) })

local streakFill: Frame = create("Frame", {
	Name = "StreakFill",
	BackgroundColor3 = Color3.new(1, 1, 1),
	Size = UDim2.fromScale(0, 1),
	ZIndex = 8,
	Parent = streakTrack,
}, {
	create("UICorner", { CornerRadius = UDim.new(1, 0) }),
	create("UIGradient", {
		Color = ColorSequence.new(GOLD_BORDER, D.GoldBright),
		Rotation = 0,
	}),
})

local badge: TextLabel = create("TextLabel", {
	Name = "ReadyBadge",
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.new(1, -2, 0, 2),
	Size = UDim2.fromOffset(16, 16),
	BackgroundColor3 = D.GoldBright,
	FontFace = DSF.TitleBold,
	Text = "!",
	TextColor3 = NIGHT_BG,
	TextSize = 11,
	Visible = false,
	ZIndex = 10,
	Parent = card,
}, {
	create("UICorner", { CornerRadius = UDim.new(1, 0) }),
	create("UIStroke", { Color = NIGHT_BG, Thickness = 1.5 }),
})
local badgeScale: UIScale = create("UIScale", { Parent = badge })

-- Hover tooltip
local tooltip: Frame = create("Frame", {
	Name = "DailyChestTooltip",
	BackgroundColor3 = NIGHT_BG,
	BackgroundTransparency = 0.08,
	Position = UDim2.fromOffset(resolvedCardX(), currentRow2Y + currentCardH + 6),
	Size = UDim2.fromOffset(196, 0),
	AutomaticSize = Enum.AutomaticSize.Y,
	Visible = false,
	ZIndex = 28,
	Parent = canvas,
}, {
	create("UICorner", { CornerRadius = UDim.new(0, 8) }),
	create("UIStroke", { Color = GOLD_BORDER, Thickness = 1.5, Transparency = 0.18 }),
	create("UIPadding", {
		PaddingLeft = UDim.new(0, 10),
		PaddingRight = UDim.new(0, 10),
		PaddingTop = UDim.new(0, 6),
		PaddingBottom = UDim.new(0, 6),
	}),
	create("UIListLayout", {
		FillDirection = Enum.FillDirection.Vertical,
		Padding = UDim.new(0, 2),
		SortOrder = Enum.SortOrder.LayoutOrder,
	}),
})

local tipTitle: TextLabel = create("TextLabel", {
	BackgroundTransparency = 1,
	Size = UDim2.new(1, 0, 0, 14),
	FontFace = DSF.BodyBold,
	Text = "Coffre Quotidien",
	TextColor3 = D.GoldBright,
	TextSize = 11,
	TextXAlignment = Enum.TextXAlignment.Left,
	LayoutOrder = 1,
	ZIndex = 29,
	Parent = tooltip,
})

local tipBody: TextLabel = create("TextLabel", {
	BackgroundTransparency = 1,
	Size = UDim2.new(1, 0, 0, 0),
	AutomaticSize = Enum.AutomaticSize.Y,
	FontFace = DSF.Body,
	Text = "",
	TextColor3 = IVORY_TEXT,
	TextSize = 11,
	TextWrapped = true,
	TextXAlignment = Enum.TextXAlignment.Left,
	LayoutOrder = 2,
	ZIndex = 29,
	Parent = tooltip,
})

local function syncCardPosition()
	local x = resolvedCardX()
	card.Position = UDim2.fromOffset(x, currentRow2Y)
	card.Size = UDim2.fromOffset(currentCardW, currentCardH)
	tooltip.Position = UDim2.fromOffset(x, currentRow2Y + currentCardH + 5)
	tooltip.Size = UDim2.fromOffset(if isCompact then 184 else 196, 0)
end

local function applyResponsiveLayout()
	local camera = Workspace.CurrentCamera
	local viewport = if camera then camera.ViewportSize else Vector2.new(1280, 720)
	local compact = viewport.X < COMPACT_BREAKPOINT
	isCompact = compact

	if compact then
		currentRow2Y = ROW2_Y_COMPACT
		currentQuestOffsetX = QUEST_OFFSET_X_COMPACT
		currentCardW = CARD_W_COMPACT
		currentCardH = CARD_H_COMPACT
		icon.Position = UDim2.new(0, 6, 0.5, -1)
		icon.Size = UDim2.fromOffset(18, 18)
		label.Position = UDim2.fromOffset(28, 3)
		label.Size = UDim2.new(1, -34, 0, 18)
	else
		currentRow2Y = ROW2_Y_DESKTOP
		currentQuestOffsetX = QUEST_OFFSET_X_DESKTOP
		currentCardW = CARD_W_DESKTOP
		currentCardH = CARD_H_DESKTOP
		icon.Position = UDim2.new(0, 7, 0.5, -1)
		icon.Size = UDim2.fromOffset(20, 20)
		label.Position = UDim2.fromOffset(31, 4)
		label.Size = UDim2.new(1, -37, 0, 18)
	end
	syncCardPosition()
end

do
	local viewportConn: RBXScriptConnection? = nil
	local function bindCameraViewport()
		if viewportConn then
			viewportConn:Disconnect()
			viewportConn = nil
		end
		local camera = Workspace.CurrentCamera
		if camera then
			viewportConn = camera:GetPropertyChangedSignal("ViewportSize"):Connect(applyResponsiveLayout)
		end
		applyResponsiveLayout()
	end
	Workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(bindCameraViewport)
	bindCameraViewport()
end

playerGui:GetAttributeChangedSignal("AstreiaQuestPillVisible"):Connect(syncCardPosition)

local hovering = false
card.MouseEnter:Connect(function()
	hovering = true
	if card.Visible then
		tooltip.Visible = true
	end
end)
card.MouseLeave:Connect(function()
	hovering = false
	tooltip.Visible = false
end)

task.spawn(function()
	while card.Parent do
		if badge.Visible and card.Visible and not Settings.reducedMotion() then
			UIUtil.tween(badgeScale, TweenInfo.new(0.22, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Scale = 1.2 })
			task.wait(0.25)
			UIUtil.tween(badgeScale, TweenInfo.new(0.3, Enum.EasingStyle.Sine), { Scale = 1 })
			task.wait(1.8)
		else
			badgeScale.Scale = 1
			task.wait(0.6)
		end
	end
end)

-- ============================================================================
-- State & Refresh
-- ============================================================================

local function attrs(): (number?, boolean, number?)
	local day = localPlayer:GetAttribute("DailyStreakDay")
	local ready = localPlayer:GetAttribute("DailyRewardReady")
	local nextAt = localPlayer:GetAttribute("DailyNextClaimAt")
	return if type(day) == "number" then day else nil, ready == true, if type(nextAt) == "number" then nextAt else nil
end

local function fullCountdown(seconds: number): string
	local s = math.max(0, math.floor(seconds))
	return string.format("%02d:%02d:%02d", s // 3600, (s % 3600) // 60, s % 60)
end

local function shortCountdown(seconds: number): string
	local s = math.max(0, math.floor(seconds))
	local h = s // 3600
	local m = (s % 3600) // 60
	if h > 0 then
		return string.format("%dh%02d", h, m)
	end
	return string.format("%02d:%02d", m, s % 60)
end

local lastReady: boolean? = nil
local lastStreakDay: number? = nil

local function refresh()
	syncCardPosition()
	local day, ready, nextAt = attrs()
	local allow = (not focusActive) and (not modalOpen)
	if day == nil or not allow then
		card.Visible = false
		tooltip.Visible = false
		return
	end
	card.Visible = true
	tooltip.Visible = hovering

	local ratio = math.clamp((if ready then day else math.max(0, day - 1)) / STREAK_DAYS, 0, 1)
	streakFill.Size = UDim2.fromScale(ratio, 1)

	badge.Visible = ready
	tipTitle.Text = string.format("Coffre • Jour %d/%d", day, STREAK_DAYS)
	if ready then
		label.Text = "Coffre !"
		label.TextColor3 = D.GoldBright
		stroke.Color = D.GoldBright
		stroke.Transparency = 0
		tipBody.Text = "Offrande prête ! Clique pour réclamer ou visiter les Codes."
	else
		local left = if nextAt then nextAt - ClientState.Now() else 0
		label.Text = if left > 0 then shortCountdown(left) else "Bientôt"
		label.TextColor3 = D.Secondary
		stroke.Color = GOLD_BORDER
		stroke.Transparency = 0.2
		tipBody.Text = if left > 0
			then ("Prochaine offrande dans " .. fullCountdown(left) .. " • Clique pour les Codes.")
			else "Offrande disponible très bientôt."
	end

	if lastReady == false and ready then
		Toast.show("Ta récompense du jour est prête ! Clique sur Coffre.", "Rare", 4)
		Audio.PlayUI("Gain", 1.2)
		task.delay(0.16, function()
			Audio.PlayUI("Gain", 1.6)
		end)
	end
	lastReady = ready
	if ready then
		lastStreakDay = day
	end
end

for _, name in { "DailyStreakDay", "DailyRewardReady", "DailyNextClaimAt" } do
	localPlayer:GetAttributeChangedSignal(name):Connect(refresh)
end

UIBus.FocusModeChanged:Connect(function(focused: boolean)
	focusActive = focused
	refresh()
end)

do
	local busAny: any = UIBus
	if type(busAny.IsModalOpen) == "function" then
		modalOpen = busAny.IsModalOpen() == true
	end
	if busAny.ModalOpenChanged ~= nil then
		busAny.ModalOpenChanged:Connect(function(isOpen: boolean)
			modalOpen = isOpen == true
			refresh()
		end)
	else
		local openPanels: { [string]: boolean } = {}
		UIBus.PanelStateChanged:Connect(function(panelName: UIBus.PanelName, isOpen: boolean)
			openPanels[panelName] = if isOpen then true else nil
			modalOpen = next(openPanels) ~= nil
			refresh()
		end)
	end
end

refresh()

-- Countdown & gentle ready wobble
task.spawn(function()
	while card.Parent do
		task.wait(1)
		local _, ready = attrs()
		if ready and card.Visible then
			if Settings.reducedMotion() then
				icon.Rotation = 0
			else
				icon.Rotation = -7
				task.wait(0.25)
				icon.Rotation = 0
			end
		elseif card.Visible then
			refresh()
		end
	end
end)

-- Celebration when collected in world (skipped if DailyAndCodesUI already celebrated)
local lastStardust: number? = nil
ClientState.ProfileChanged:Connect(function(profile, reason)
	if reason == "DailyReward" and lastStardust ~= nil then
		local uiClaimAt = playerGui:GetAttribute("AstreiaDailyUIClaimAt")
		local claimedFromUI = type(uiClaimAt) == "number" and (os.clock() - uiClaimAt) < 5
		if not claimedFromUI then
			local gained = profile.Stardust - lastStardust
			local dayAttr = localPlayer:GetAttribute("DailyStreakDay")
			local claimedDay: number? = nil
			if profile.DailyLogin and type(profile.DailyLogin.StreakDay) == "number" and profile.DailyLogin.StreakDay >= 1 then
				claimedDay = profile.DailyLogin.StreakDay
			elseif type(dayAttr) == "number" then
				claimedDay = if dayAttr <= 1 and lastStreakDay == STREAK_DAYS then STREAK_DAYS else math.max(1, dayAttr - 1)
			end
			Audio.PlayStinger("RareDiscovery")
			Toast.show(
				string.format(
					"Offrande reçue : +%s Stardust%s",
					UIUtil.formatNumber(math.max(0, gained)),
					if claimedDay then string.format(" • série jour %d/%d", claimedDay, STREAK_DAYS) else ""
				),
				"Rare",
				4
			)
			local center = card.AbsolutePosition + card.AbsoluteSize / 2 + GuiService:GetGuiInset()
			UIBus.FlyToHud:Fire("Stardust", center, D.GoldBright)
		end
	end
	lastStardust = profile.Stardust
end)

-- ============================================================================
-- Compass marker for the shrine + click
-- ============================================================================

local shrinePosition: Vector3? = nil
task.spawn(function()
	local props = Workspace:WaitForChild("SanctuaryProps", 60)
	local shrine = props and props:WaitForChild("DailyRewardShrine", 60)
	if shrine and shrine:IsA("Model") then
		shrinePosition = shrine:GetPivot().Position
	elseif shrine and shrine:IsA("BasePart") then
		shrinePosition = shrine.Position
	end
end)

local marker = Icons.new(compassTrack, "Chest", {
	Name = "ChestMarker",
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.fromScale(0.5, 0.5),
	Size = UDim2.fromOffset(11, 11),
	Visible = false,
	ZIndex = 7,
})

local highlightUntil = 0
RunService.RenderStepped:Connect(function()
	local position = shrinePosition
	local camera = Workspace.CurrentCamera
	if not position or not camera or not compassTrack.Parent then
		marker.Visible = false
		return
	end
	local _, ready = attrs()
	local look = camera.CFrame.LookVector
	local heading = math.deg(math.atan2(look.X, -look.Z)) % 360
	local character = localPlayer.Character
	local root = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
	local origin = if root then root.Position else camera.CFrame.Position
	local d = position - origin
	local distance = Vector3.new(d.X, 0, d.Z).Magnitude
	local bearing = math.deg(math.atan2(d.X, -d.Z)) % 360
	local delta = ((bearing - heading + 540) % 360) - 180
	local absDelta = math.abs(delta)
	local show = (ready or os.clock() < highlightUntil) and distance > 10 and absDelta <= 90
	marker.Visible = show
	if show then
		marker.Position = UDim2.fromScale(0.5 + delta / 180, 0.5)
		marker.ImageTransparency = math.clamp((absDelta - 60) / 30, 0, 1)
		local pulse = if Settings.reducedMotion() then 1 else 1 + (math.sin(os.clock() * 5) + 1) * 0.16
		marker.Size = UDim2.fromOffset(11 * pulse, 11 * pulse)
	end
end)

UIUtil.bindButton(card, function()
	highlightUntil = os.clock() + 8
	UIBus.OpenPanel:Fire("DailyLogin")
end)
