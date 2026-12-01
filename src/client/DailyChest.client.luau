--!strict
--[[
	ASTREIA - Daily Offering Chest HUD (client)
	The server's DailyRewardShrine (Workspace.SanctuaryProps.DailyRewardShrine,
	claimed through its ProximityPrompt) publishes Player attributes:
	  DailyStreakDay (1..7), DailyRewardReady (boolean), DailyNextClaimAt (os.time)
	This script shows them:
	  - a HUD card under the settings gear: "Coffre prêt ! Jour 3/7" (glowing)
	    or a countdown to the next offering, with 7 streak pips;
	  - a gold chest marker on the compass (pulses while the chest is ready);
	  - a celebration toast + sparkles when the offering is collected
	    (ProfileUpdated reason "DailyReward").
	Clicking the card tells the player where the shrine is.
]]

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

local create = UIUtil.create
local Colors = Theme.Colors

local localPlayer = Players.LocalPlayer
local playerGui = localPlayer:WaitForChild("PlayerGui")
local hud = playerGui:WaitForChild("AstreiaHUD")
local canvas = hud:WaitForChild("Canvas") :: Frame
local compassTrack = canvas:WaitForChild("Compass"):WaitForChild("Face"):WaitForChild("Track") :: Frame

ClientState.Start()

local STREAK_DAYS = 7
local GOLD = Color3.fromRGB(255, 204, 110)
local CARD_Y = Theme.EDGE_MARGIN + 60 + 10 + 44 + 10 -- row under gear + quests tracker

-- ============================================================================
-- HUD card
-- ============================================================================

local card: TextButton = create("TextButton", {
	Name = "DailyChest",
	BackgroundTransparency = 1,
	Text = "",
	AutoButtonColor = false,
	Position = UDim2.fromOffset(Theme.EDGE_MARGIN, CARD_Y),
	Size = UDim2.fromOffset(240, 40),
	Visible = false,
	Parent = canvas,
})
local _, face = UIUtil.glassPanel({ Size = UDim2.fromScale(1, 1), Parent = card })
local stroke = face:FindFirstChildOfClass("UIStroke")

-- Drawn chest icon
local icon: Frame = create("Frame", {
	BackgroundTransparency = 1,
	AnchorPoint = Vector2.new(0, 0.5),
	Position = UDim2.new(0, 10, 0.5, 0),
	Size = UDim2.fromOffset(26, 22),
	ZIndex = 3,
	Parent = face,
})
local lid: Frame = create("Frame", {
	Name = "Lid",
	BackgroundColor3 = GOLD,
	Position = UDim2.fromOffset(0, 0),
	Size = UDim2.fromOffset(26, 9),
	ZIndex = 4,
	Parent = icon,
}, { UIUtil.corner(UDim.new(0, 4)) })
create("Frame", {
	Name = "Body",
	BackgroundColor3 = Color3.fromRGB(70, 56, 120),
	Position = UDim2.fromOffset(1, 9),
	Size = UDim2.fromOffset(24, 13),
	ZIndex = 3,
	Parent = icon,
}, { UIUtil.corner(UDim.new(0, 3)), create("UIStroke", { Color = GOLD, Thickness = 1.5 }) })
create("Frame", {
	Name = "Lock",
	BackgroundColor3 = GOLD,
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.fromOffset(13, 12),
	Size = UDim2.fromOffset(5, 6),
	ZIndex = 5,
	Parent = icon,
}, { UIUtil.corner(UDim.new(0, 1)) })

local label: TextLabel = UIUtil.label({
	Name = "ChestText",
	Text = "",
	FontFace = Theme.Fonts.BodyBold,
	TextSize = 14,
	TextColor3 = Colors.InkSoft,
	Position = UDim2.fromOffset(44, 3),
	Size = UDim2.new(1, -52, 0, 18),
	ZIndex = 3,
	Parent = face,
})
local pipRow: Frame = create("Frame", {
	BackgroundTransparency = 1,
	Position = UDim2.fromOffset(44, 24),
	Size = UDim2.new(1, -56, 0, 8),
	ZIndex = 3,
	Parent = face,
}, {
	create("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal,
		Padding = UDim.new(0, 4),
		SortOrder = Enum.SortOrder.LayoutOrder,
	}),
})
local pips: { Frame } = {}
for i = 1, STREAK_DAYS do
	table.insert(
		pips,
		create("Frame", {
			Name = "Day" .. i,
			BackgroundColor3 = Colors.InkMuted,
			BackgroundTransparency = 0.6,
			Size = UDim2.fromOffset(22, 6),
			LayoutOrder = i,
			ZIndex = 4,
			Parent = pipRow,
		}, { UIUtil.corner(UDim.new(1, 0)) })
	)
end

local cardScale: UIScale = create("UIScale", { Parent = card })

-- V4 polish: "!" badge on the card's corner while a reward is waiting.
local badge: TextLabel = create("TextLabel", {
	Name = "ReadyBadge",
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.new(1, -4, 0, 4),
	Size = UDim2.fromOffset(24, 24),
	BackgroundColor3 = Color3.fromRGB(255, 96, 120),
	FontFace = Theme.Fonts.Title,
	Text = "!",
	TextColor3 = Color3.new(1, 1, 1),
	TextSize = 17,
	Visible = false,
	ZIndex = 8,
	Parent = card,
}, {
	UIUtil.corner(UDim.new(1, 0)),
	create("UIStroke", { Color = Color3.new(1, 1, 1), Thickness = 2 }),
})
local badgeScale: UIScale = create("UIScale", { Parent = badge })
task.spawn(function()
	while true do
		if badge.Visible and not Settings.reducedMotion() then
			UIUtil.tween(badgeScale, TweenInfo.new(0.22, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Scale = 1.25 })
			task.wait(0.25)
			UIUtil.tween(badgeScale, TweenInfo.new(0.3, Enum.EasingStyle.Sine), { Scale = 1 })
			task.wait(1.6)
		else
			badgeScale.Scale = 1
			task.wait(0.5)
		end
	end
end)

-- ============================================================================
-- State
-- ============================================================================

local function attrs(): (number?, boolean, number?)
	local day = localPlayer:GetAttribute("DailyStreakDay")
	local ready = localPlayer:GetAttribute("DailyRewardReady")
	local nextAt = localPlayer:GetAttribute("DailyNextClaimAt")
	return if type(day) == "number" then day else nil, ready == true, if type(nextAt) == "number" then nextAt else nil
end

local function countdown(seconds: number): string
	local s = math.max(0, math.floor(seconds))
	return string.format("%02d:%02d:%02d", s // 3600, (s % 3600) // 60, s % 60)
end

local lastReady: boolean? = nil
local lastStreakDay: number? = nil

local function refresh()
	local day, ready, nextAt = attrs()
	if day == nil then
		card.Visible = false
		return
	end
	card.Visible = not UIBus.IsFocused()

	-- Pips: days already collected in the current streak are gold, today's is
	-- highlighted while ready.
	for i, pip in pips do
		local collected = i < day
		local today = i == day and ready
		pip.BackgroundColor3 = if collected then GOLD elseif today then Colors.StardustGlow else Colors.InkMuted
		pip.BackgroundTransparency = if collected or today then 0 else 0.6
	end

	badge.Visible = ready
	if ready then
		label.Text = string.format("Coffre prêt ! Jour %d/%d", day, STREAK_DAYS)
		label.TextColor3 = GOLD
		if stroke then
			stroke.Color = GOLD
			stroke.Transparency = 0
		end
	else
		local left = if nextAt then nextAt - ClientState.Now() else 0
		label.Text = if left > 0 then ("Coffre · " .. countdown(left)) else "Coffre · bientôt"
		label.TextColor3 = Colors.InkSoft
		if stroke then
			stroke.Color = Colors.Stroke
			stroke.Transparency = 0.35
		end
	end

	if lastReady == false and ready then
		Toast.show("Ta récompense du jour est prête ! Clique sur la carte Coffre.", "Rare", 4)
		-- Two-note chime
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
UIBus.FocusModeChanged:Connect(function(focused)
	if focused then
		card.Visible = false
	else
		refresh()
	end
end)
refresh()

-- Countdown + "ready" breathing.
task.spawn(function()
	while card.Parent do
		task.wait(1)
		local _, ready = attrs()
		if ready then
			if Settings.reducedMotion() then
				cardScale.Scale = 1
				lid.Rotation = 0
			else
				UIUtil.tween(cardScale, TweenInfo.new(0.45, Enum.EasingStyle.Sine), { Scale = 1.04 })
				lid.Rotation = -8
				task.wait(0.45)
				UIUtil.tween(cardScale, TweenInfo.new(0.45, Enum.EasingStyle.Sine), { Scale = 1 })
				lid.Rotation = 0
			end
		else
			refresh()
		end
	end
end)

-- Collected: celebrate (Stardust delta from ProfileUpdated reason "DailyReward").
-- Skipped if DailyAndCodesUI already celebrated the same claim.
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
					if claimedDay then string.format(" · série jour %d/%d", claimedDay, STREAK_DAYS) else ""
				),
				"Rare",
				4
			)
			local center = card.AbsolutePosition + card.AbsoluteSize / 2 + game:GetService("GuiService"):GetGuiInset()
			UIBus.FlyToHud:Fire("Stardust", center, GOLD)
		end
	end
	lastStardust = profile.Stardust
end)

-- ============================================================================
-- Compass marker for the shrine + click hint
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

local marker: Frame = create("Frame", {
	Name = "ChestMarker",
	BackgroundColor3 = GOLD,
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.fromScale(0.5, 0.82),
	Size = UDim2.fromOffset(9, 7),
	Visible = false,
	ZIndex = 5,
	Parent = compassTrack,
}, { UIUtil.corner(UDim.new(0, 2)), UIUtil.stroke(Colors.Shadow, 0.3) })

local highlightUntil = 0
RunService.RenderStepped:Connect(function()
	local position = shrinePosition
	local camera = Workspace.CurrentCamera
	if not position or not camera then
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
	marker.Visible = (ready or os.clock() < highlightUntil) and distance > 10 and math.abs(delta) <= 90
	marker.Position = UDim2.fromScale(0.5 + delta / 180, 0.82)
	local pulse = if Settings.reducedMotion() then 1 else 1 + (math.sin(os.clock() * 5) + 1) * 0.2
	marker.Size = UDim2.fromOffset(9 * pulse, 7 * pulse)
end)

-- V4: the card opens the Daily Login & Codes window (DailyAndCodesUI.client);
-- the compass marker still points at the 3D chest, which claims the same reward.
UIUtil.bindButton(card, function()
	highlightUntil = os.clock() + 8
	UIBus.OpenPanel:Fire("DailyLogin")
end)
