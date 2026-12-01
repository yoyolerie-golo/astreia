--!strict
--[[
	ASTREIA - AFK Zone HUD ("Sanctuaire du Repos" - V5 Phase 12)
	Bottom-left widget for the Twilight Campfire AFK Zone:
	  - Inactive: compact Ornate pill (144x34) "Feu du Crepuscule" -> teleports via RequestAfkTeleport("Enter")
	  - Active: expands smoothly into compact Ornate card (248x116) showing seated/nearby status,
	    VIP +25 % badge, live next-tick countdown, time multiplier, session progress bar, and "Quitter" button
	  - Listens to AfkRewardTick for floating "+X Stardust" popup + subtle Gain chime
	  - Respects UIBus.FocusModeChanged & mobile thumbstick clearance (Y = -126 on touch)
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Types = require(Shared:WaitForChild("Types"))
local Remotes = require(Shared:WaitForChild("Remotes"))

local Modules = script.Parent:WaitForChild("Modules")
local ClientState = require(Modules:WaitForChild("ClientState"))
local Theme = require(Modules:WaitForChild("Theme"))
local UIUtil = require(Modules:WaitForChild("UIUtil"))
local UIBus = require(Modules:WaitForChild("UIBus"))
local Audio = require(Modules:WaitForChild("Audio"))
local Toast = require(Modules:WaitForChild("Toast"))
local Settings = require(Modules:WaitForChild("Settings"))
local Ornate = require(Modules:WaitForChild("Ornate"))

local create = UIUtil.create
local D = Theme.DS.Colors
local DSF = Theme.DS.Fonts

local localPlayer = Players.LocalPlayer
local playerGui = localPlayer:WaitForChild("PlayerGui")

ClientState.Start()

local RequestAfkTeleportRemote = Remotes.GetFunction("RequestAfkTeleport")
local AfkRewardTickEvent = Remotes.GetEvent("AfkRewardTick")

-- ============================================================================
-- Constants & State
-- ============================================================================

local isTouchOnly = UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled
local BOTTOM_OFFSET = if isTouchOnly then -126 else -18

local PILL_SIZE = UDim2.fromOffset(144, 34)
local CARD_SIZE = UDim2.fromOffset(248, 116)

local AURORA_TEAL = Color3.fromRGB(88, 232, 214)
local DEFAULT_SESSION_CAP = Config.AfkZone.MaxSessionStardustCap

local afkActive = false
local afkSeated = false
local afkMultiplier = 1.0
local afkNextTickAt = 0
local afkSessionEarned = 0
local afkSessionCap = DEFAULT_SESSION_CAP
local afkCapReached = false
local afkVipBonus = false
local teleportBusy = false
local focusHidden = false

-- ============================================================================
-- GUI Construction
-- ============================================================================

local screenGui: ScreenGui = create("ScreenGui", {
	Name = "AstreiaAfkZoneHUD",
	ResetOnSpawn = false,
	IgnoreGuiInset = false,
	DisplayOrder = 12,
	ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
	Parent = playerGui,
})

local canvas: Frame = create("Frame", {
	Name = "Canvas",
	BackgroundTransparency = 1,
	Parent = screenGui,
})
UIUtil.attachAutoScale(canvas)

local rootGroup: CanvasGroup = create("CanvasGroup", {
	Name = "AfkRoot",
	BackgroundTransparency = 1,
	AnchorPoint = Vector2.new(0, 1),
	Position = UDim2.new(0, 16, 1, BOTTOM_OFFSET),
	Size = PILL_SIZE,
	GroupTransparency = 0,
	ZIndex = 2,
	Parent = canvas,
})

-- Outer ornate shell (animates smoothly between PILL_SIZE and CARD_SIZE)
local shell: Frame = Ornate.frame({
	Name = "Shell",
	BackgroundTransparency = 0.14,
	Size = UDim2.fromScale(1, 1),
	ClipsDescendants = true,
	ZIndex = 2,
	Parent = rootGroup,
}, { corners = false })

-- ----------------------------------------------------------------------------
-- Inactive Pill View (144x34)
-- ----------------------------------------------------------------------------

local pillButton: TextButton = create("TextButton", {
	Name = "EnterPill",
	AutoButtonColor = false,
	BackgroundTransparency = 1,
	Text = "",
	Size = UDim2.fromScale(1, 1),
	ZIndex = 6,
	Parent = shell,
})

local pillStar = Ornate.star(pillButton, 16, D.GoldBright, 0, 7)
pillStar.Position = UDim2.new(0, 15, 0.5, 0)

local pillLabel: TextLabel = create("TextLabel", {
	Name = "PillLabel",
	BackgroundTransparency = 1,
	Position = UDim2.fromOffset(27, 0),
	Size = UDim2.new(1, -33, 1, 0),
	FontFace = DSF.BodyBold,
	Text = "Feu du Crépuscule",
	TextColor3 = D.Title,
	TextSize = 11,
	TextTruncate = Enum.TextTruncate.AtEnd,
	TextXAlignment = Enum.TextXAlignment.Left,
	ZIndex = 7,
	Parent = pillButton,
})

-- ----------------------------------------------------------------------------
-- Active Expanded Card View (248x116)
-- ----------------------------------------------------------------------------

local activeView: Frame = create("Frame", {
	Name = "ActiveCard",
	BackgroundTransparency = 1,
	Size = UDim2.fromScale(1, 1),
	Visible = false,
	ZIndex = 6,
	Parent = shell,
})

local cardTitle: TextLabel = create("TextLabel", {
	Name = "CardTitle",
	BackgroundTransparency = 1,
	Position = UDim2.fromOffset(12, 9),
	Size = UDim2.new(1, -92, 0, 16),
	FontFace = DSF.TitleBold,
	Text = "SANCTUAIRE DU REPOS",
	TextColor3 = D.Title,
	TextSize = 11,
	TextXAlignment = Enum.TextXAlignment.Left,
	ZIndex = 7,
	Parent = activeView,
})

local vipBadge: TextLabel = create("TextLabel", {
	Name = "VipBadge",
	BackgroundColor3 = D.GoldBright,
	BackgroundTransparency = 0.12,
	AnchorPoint = Vector2.new(1, 0),
	Position = UDim2.new(1, -10, 0, 8),
	Size = UDim2.fromOffset(66, 17),
	FontFace = DSF.BodyBold,
	Text = "VIP +25 %",
	TextColor3 = D.ButtonText,
	TextSize = 10,
	Visible = false,
	ZIndex = 8,
	Parent = activeView,
}, {
	create("UICorner", { CornerRadius = UDim.new(1, 0) }),
	create("UIStroke", { Color = D.GoldLight, Thickness = 1 }),
})

-- Status row: seated/nearby + multiplier chip
local statusLabel: TextLabel = create("TextLabel", {
	Name = "Status",
	BackgroundTransparency = 1,
	Position = UDim2.fromOffset(12, 29),
	Size = UDim2.fromOffset(150, 18),
	FontFace = DSF.BodyBold,
	Text = "Près du feu",
	TextColor3 = AURORA_TEAL,
	TextSize = 12,
	TextXAlignment = Enum.TextXAlignment.Left,
	ZIndex = 7,
	Parent = activeView,
})

local multChip: TextLabel = create("TextLabel", {
	Name = "Multiplier",
	BackgroundColor3 = D.CardBg,
	BackgroundTransparency = 0.18,
	AnchorPoint = Vector2.new(1, 0),
	Position = UDim2.new(1, -10, 0, 29),
	Size = UDim2.fromOffset(54, 18),
	FontFace = DSF.BodyBold,
	Text = "x1.00",
	TextColor3 = D.GoldBright,
	TextSize = 11,
	ZIndex = 7,
	Parent = activeView,
}, {
	create("UICorner", { CornerRadius = UDim.new(1, 0) }),
	create("UIStroke", { Color = D.Gold, Thickness = 1, Transparency = 0.3 }),
})

-- Live countdown row
local timerLabel: TextLabel = create("TextLabel", {
	Name = "NextTick",
	BackgroundTransparency = 1,
	Position = UDim2.fromOffset(12, 51),
	Size = UDim2.new(1, -24, 0, 18),
	FontFace = DSF.Body,
	Text = "Prochain gain : 1:00",
	TextColor3 = D.Secondary,
	TextSize = 12,
	TextXAlignment = Enum.TextXAlignment.Left,
	ZIndex = 7,
	Parent = activeView,
})

-- Session progress bar + compact Leave button at bottom
local sessionLabel: TextLabel = create("TextLabel", {
	Name = "SessionText",
	BackgroundTransparency = 1,
	Position = UDim2.fromOffset(12, 74),
	Size = UDim2.fromOffset(146, 15),
	FontFace = DSF.BodyBold,
	Text = "0 / 2 500",
	TextColor3 = D.Title,
	TextSize = 11,
	TextXAlignment = Enum.TextXAlignment.Left,
	ZIndex = 7,
	Parent = activeView,
})

local sessionTrack: Frame = create("Frame", {
	Name = "SessionTrack",
	BackgroundColor3 = Color3.fromRGB(16, 26, 52),
	Position = UDim2.fromOffset(12, 93),
	Size = UDim2.fromOffset(148, 10),
	ClipsDescendants = true,
	ZIndex = 7,
	Parent = activeView,
}, {
	create("UICorner", { CornerRadius = UDim.new(1, 0) }),
	create("UIStroke", { Color = D.CardStroke, Thickness = 1, Transparency = 0.3 }),
})

local sessionFill: Frame = create("Frame", {
	Name = "SessionFill",
	BackgroundColor3 = Color3.new(1, 1, 1),
	Size = UDim2.fromScale(0, 1),
	ZIndex = 8,
	Parent = sessionTrack,
}, {
	create("UICorner", { CornerRadius = UDim.new(1, 0) }),
	create("UIGradient", {
		Color = ColorSequence.new(AURORA_TEAL, D.GoldBright),
		Rotation = 0,
	}),
})

local leaveObj, leaveStroke = Ornate.card({
	ClassName = "TextButton",
	Name = "LeaveButton",
	AutoButtonColor = false,
	AnchorPoint = Vector2.new(1, 1),
	Position = UDim2.new(1, -10, 1, -10),
	Size = UDim2.fromOffset(70, 28),
	BackgroundColor3 = Color3.fromRGB(34, 24, 56),
	FontFace = DSF.BodyBold,
	Text = "Quitter",
	TextColor3 = D.Title,
	TextSize = 12,
	ZIndex = 8,
	Parent = activeView,
}, false)
local leaveButton = (leaveObj :: any) :: TextButton
leaveStroke.Color = D.Gold
leaveStroke.Transparency = 0.25
Ornate.hover(leaveButton)

-- ============================================================================
-- Floating Reward Popup
-- ============================================================================

local function spawnRewardPopup(amount: number)
	if focusHidden then
		return
	end
	local baseY = BOTTOM_OFFSET - (if afkActive then 122 else 40)
	local popup: TextLabel = create("TextLabel", {
		Name = "AfkRewardPopup",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, 26, 1, baseY),
		Size = UDim2.fromOffset(200, 26),
		FontFace = DSF.TitleBold,
		Text = string.format("+%s Stardust", UIUtil.formatNumber(amount)),
		TextColor3 = D.GoldBright,
		TextStrokeColor3 = D.WindowBottom,
		TextStrokeTransparency = 0.3,
		TextSize = 16,
		TextXAlignment = Enum.TextXAlignment.Left,
		ZIndex = 20,
		Parent = canvas,
	})

	local riseDist = if Settings.reducedMotion() then -10 else -28
	local rise = UIUtil.tween(popup, TweenInfo.new(1.35, Enum.EasingStyle.Quint, Enum.EasingDirection.Out), {
		Position = UDim2.new(0, 26, 1, baseY + riseDist),
	})
	task.delay(0.75, function()
		if popup.Parent then
			UIUtil.tween(popup, TweenInfo.new(0.6), {
				TextTransparency = 1,
				TextStrokeTransparency = 1,
			})
		end
	end)
	rise.Completed:Once(function()
		task.wait(0.1)
		if popup.Parent then
			popup:Destroy()
		end
	end)
end

-- ============================================================================
-- Rendering & Attribute Sync
-- ============================================================================

local function refreshTimerAndSession()
	if not afkActive then
		return
	end

	statusLabel.Text = if afkSeated then "Assis au feu" else "Près du feu"
	statusLabel.TextColor3 = if afkSeated then D.Claimed else AURORA_TEAL
	multChip.Text = string.format("x%.2f", afkMultiplier)
	vipBadge.Visible = afkVipBonus

	if afkCapReached then
		timerLabel.Text = "Plafond atteint • Capture une étoile"
		timerLabel.TextColor3 = Theme.Colors.Warning
	else
		local remaining = math.max(0, afkNextTickAt - ClientState.Now())
		timerLabel.Text = "Prochain gain : " .. UIUtil.formatClock(remaining)
		timerLabel.TextColor3 = D.Secondary
	end

	local cap = math.max(1, afkSessionCap)
	local ratio = math.clamp(afkSessionEarned / cap, 0, 1)
	sessionLabel.Text = string.format(
		"%s / %s",
		UIUtil.formatNumber(afkSessionEarned),
		UIUtil.formatNumber(cap)
	)
	UIUtil.tween(sessionFill, Theme.Motion.Normal, { Size = UDim2.fromScale(ratio, 1) })
end

local lastRenderedActive: boolean? = nil

local function renderMode(animate: boolean)
	local targetSize = if afkActive then CARD_SIZE else PILL_SIZE
	if lastRenderedActive ~= afkActive then
		lastRenderedActive = afkActive
		pillButton.Visible = not afkActive
		activeView.Visible = afkActive
		if animate and not Settings.reducedMotion() then
			UIUtil.tween(rootGroup, Theme.Motion.Normal, { Size = targetSize })
		else
			rootGroup.Size = targetSize
		end
	end
	refreshTimerAndSession()
end

local function readPlayerAttributes(animate: boolean)
	afkActive = localPlayer:GetAttribute("AfkZoneActive") == true
	afkSeated = localPlayer:GetAttribute("AfkZoneSeated") == true

	local multAttr = localPlayer:GetAttribute("AfkZoneMultiplier")
	if type(multAttr) == "number" and multAttr > 0 then
		afkMultiplier = multAttr
	else
		afkMultiplier = 1.0
	end

	local nextTickAttr = localPlayer:GetAttribute("AfkZoneNextTickAt")
	if type(nextTickAttr) == "number" then
		afkNextTickAt = nextTickAttr
	end

	local earnedAttr = localPlayer:GetAttribute("AfkZoneSessionEarned")
	if type(earnedAttr) == "number" then
		afkSessionEarned = earnedAttr
	end

	afkCapReached = localPlayer:GetAttribute("AfkZoneCapReached") == true
	afkVipBonus = localPlayer:GetAttribute("AfkZoneVipBonus") == true

	renderMode(animate)
end

-- ============================================================================
-- Teleport Actions
-- ============================================================================

local function invokeAfkTeleport(action: Types.AfkTeleportAction)
	if teleportBusy then
		return
	end
	teleportBusy = true
	if action == "Enter" then
		pillLabel.Text = "Téléportation..."
	else
		leaveButton.Text = "..."
	end

	task.spawn(function()
		local payload: Types.AfkTeleportPayload = { action = action }
		local okCall, rawResult = pcall(function()
			return RequestAfkTeleportRemote:InvokeServer(payload)
		end)

		teleportBusy = false
		pillLabel.Text = "Feu du Crépuscule"
		leaveButton.Text = "Quitter"

		if not okCall or type(rawResult) ~= "table" then
			Audio.PlayUI("Denied")
			Toast.show("Impossible de rejoindre le Feu du Crépuscule pour le moment.", "Warning")
			return
		end

		local response = rawResult :: Types.ApiResponse<Types.AfkTeleportResultData>
		if response.ok and response.data and response.data.teleported then
			Audio.PlayUI("Open")
		else
			Audio.PlayUI("Denied")
			Toast.fromError({
				ok = false,
				errorCode = response.errorCode,
				message = response.message,
			})
		end
	end)
end

-- ============================================================================
-- Wiring
-- ============================================================================

UIUtil.bindButton(pillButton, function()
	invokeAfkTeleport("Enter")
end)

UIUtil.bindButton(leaveButton, function()
	invokeAfkTeleport("Leave")
end)

local AFK_ATTRIBUTES = {
	"AfkZoneActive",
	"AfkZoneSeated",
	"AfkZoneMinutes",
	"AfkZoneMultiplier",
	"AfkZoneNextTickAt",
	"AfkZoneSessionEarned",
	"AfkZoneCapReached",
	"AfkZoneVipBonus",
}

for _, attrName in ipairs(AFK_ATTRIBUTES) do
	localPlayer:GetAttributeChangedSignal(attrName):Connect(function()
		readPlayerAttributes(true)
	end)
end

AfkRewardTickEvent.OnClientEvent:Connect(function(payload: Types.AfkRewardTickPayload)
	if type(payload) ~= "table" then
		return
	end
	afkActive = true
	afkSeated = payload.isSeated == true
	if type(payload.multiplier) == "number" then
		afkMultiplier = payload.multiplier
	end
	if type(payload.nextTickAt) == "number" then
		afkNextTickAt = payload.nextTickAt
	end
	if type(payload.sessionStardustEarned) == "number" then
		afkSessionEarned = payload.sessionStardustEarned
	end
	if type(payload.sessionStardustCap) == "number" and payload.sessionStardustCap > 0 then
		afkSessionCap = payload.sessionStardustCap
	end
	afkCapReached = payload.sessionCapReached == true
	if payload.vipBonusApplied ~= nil then
		afkVipBonus = payload.vipBonusApplied == true
	end

	renderMode(true)
	if type(payload.stardustEarned) == "number" and payload.stardustEarned > 0 then
		Audio.PlayUI("Gain", 1.08)
		spawnRewardPopup(payload.stardustEarned)
	end
end)

UIBus.FocusModeChanged:Connect(function(focused: boolean)
	focusHidden = focused
	if focused then
		local t = UIUtil.tween(rootGroup, Theme.Motion.Normal, { GroupTransparency = 1 })
		t.Completed:Once(function()
			if focusHidden then
				rootGroup.Visible = false
			end
		end)
	else
		rootGroup.Visible = true
		UIUtil.tween(rootGroup, Theme.Motion.Normal, { GroupTransparency = 0 })
	end
end)

-- Initial sync & 1-second live timer loop
readPlayerAttributes(false)

task.spawn(function()
	while screenGui.Parent do
		task.wait(1)
		if afkActive and not focusHidden then
			refreshTimerAndSession()
		end
	end
end)
