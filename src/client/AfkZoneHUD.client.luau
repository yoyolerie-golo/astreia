--!strict
--[[
	ASTREIA - AFK Zone HUD ("Sanctuaire du Repos")
	100% hidden outside the AFK zone (zero idle pill on screen).
	Appears ONLY when `AfkZoneActive == true` as a minimalist translucent bar at
	bottom-center (320x44, #0D152B at 0.22 + #E6C27A border):
	  - Next-tick countdown + thin session progress bar
	  - Active multiplier (+ VIP tag when active)
	  - Compact "Quitter" button -> RequestAfkTeleport({ action = "Leave" })
	  - Floating "+X Stardust" popup on AfkRewardTick
	  - Respects Focus mode & Modal Respiration (UIBus.ModalOpenChanged)
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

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
local Icons = require(Modules:WaitForChild("Icons"))

local create = UIUtil.create
local D = Theme.DS.Colors
local DSF = Theme.DS.Fonts

local NIGHT_BG = Color3.fromHex("#0D152B")
local GOLD_BORDER = Color3.fromHex("#E6C27A")
local IVORY_TEXT = Color3.fromHex("#F5F0E6")
local AURORA_TEAL = Color3.fromRGB(88, 232, 214)

local localPlayer = Players.LocalPlayer
local playerGui = localPlayer:WaitForChild("PlayerGui")

ClientState.Start()

local RequestAfkTeleportRemote = Remotes.GetFunction("RequestAfkTeleport")
local AfkRewardTickEvent = Remotes.GetEvent("AfkRewardTick")

-- ============================================================================
-- Constants & State
-- ============================================================================

local COMPACT_BREAKPOINT = 900
local BAR_W_DESKTOP = 320
local BAR_H_DESKTOP = 44
local BAR_W_COMPACT = 264
local BAR_H_COMPACT = 40
local TOUCH_LEFT_SAFE_PX = 165
local TOUCH_RIGHT_SAFE_PX = 145
local BOTTOM_OFFSET = -16
local DEFAULT_SESSION_CAP = Config.AfkZone.MaxSessionStardustCap

local currentBarW = BAR_W_DESKTOP
local currentBarH = BAR_H_DESKTOP
local centerOffsetX = 0
local isCompact = false

local afkActive = false
local afkSeated = false
local afkMultiplier = 1.0
local afkNextTickAt = 0
local afkSessionEarned = 0
local afkSessionCap = DEFAULT_SESSION_CAP
local afkCapReached = false
local afkVipBonus = false
local teleportBusy = false
local focusHidden = UIBus.IsFocused()
local modalOpen = false

-- ============================================================================
-- GUI Construction (100% hidden until AfkZoneActive == true)
-- ============================================================================

local screenGui: ScreenGui = create("ScreenGui", {
	Name = "AstreiaAfkZoneHUD",
	ResetOnSpawn = false,
	IgnoreGuiInset = false,
	DisplayOrder = 12,
	Enabled = false,
	ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
	Parent = playerGui,
})

local canvas: Frame = create("Frame", {
	Name = "Canvas",
	BackgroundTransparency = 1,
	Parent = screenGui,
})
local afkScale = UIUtil.attachAutoScale(canvas)

local rootGroup: CanvasGroup = create("CanvasGroup", {
	Name = "AfkRoot",
	BackgroundTransparency = 1,
	AnchorPoint = Vector2.new(0.5, 1),
	Position = UDim2.new(0.5, 0, 1, BOTTOM_OFFSET),
	Size = UDim2.fromOffset(BAR_W_DESKTOP, BAR_H_DESKTOP),
	GroupTransparency = 1,
	Visible = false,
	ZIndex = 4,
	Parent = canvas,
})

local shell: Frame = create("Frame", {
	Name = "Shell",
	BackgroundColor3 = NIGHT_BG,
	BackgroundTransparency = 0.22,
	Size = UDim2.fromScale(1, 1),
	ClipsDescendants = true,
	ZIndex = 4,
	Parent = rootGroup,
}, {
	create("UICorner", { CornerRadius = UDim.new(0, 8) }),
	create("UIStroke", {
		Color = GOLD_BORDER,
		Thickness = 1.5,
		Transparency = 0.15,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
	}),
})

create("Frame", {
	Name = "InnerBorder",
	BackgroundTransparency = 1,
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.fromScale(0.5, 0.5),
	Size = UDim2.new(1, -6, 1, -6),
	ZIndex = 5,
	Parent = shell,
}, {
	create("UICorner", { CornerRadius = UDim.new(0, 6) }),
	create("UIStroke", {
		Color = GOLD_BORDER,
		Thickness = 1,
		Transparency = 0.62,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
	}),
})

local afkIcon = Icons.new(shell, "Stardust", {
	Name = "Icon",
	AnchorPoint = Vector2.new(0, 0.5),
	Position = UDim2.new(0, 10, 0.5, -1),
	Size = UDim2.fromOffset(20, 20),
	ZIndex = 6,
})

local timerLabel: TextLabel = create("TextLabel", {
	Name = "NextTick",
	BackgroundTransparency = 1,
	Position = UDim2.fromOffset(36, 7),
	Size = UDim2.fromOffset(148, 17),
	FontFace = DSF.BodyBold,
	Text = "Prochain : 1:00",
	TextColor3 = IVORY_TEXT,
	TextSize = 12,
	TextTruncate = Enum.TextTruncate.AtEnd,
	TextXAlignment = Enum.TextXAlignment.Left,
	ZIndex = 6,
	Parent = shell,
})

local sessionTrack: Frame = create("Frame", {
	Name = "SessionTrack",
	BackgroundColor3 = Color3.fromRGB(20, 30, 58),
	BackgroundTransparency = 0.2,
	Position = UDim2.fromOffset(36, 28),
	Size = UDim2.fromOffset(144, 4),
	ClipsDescendants = true,
	ZIndex = 6,
	Parent = shell,
}, { create("UICorner", { CornerRadius = UDim.new(1, 0) }) })

local sessionFill: Frame = create("Frame", {
	Name = "SessionFill",
	BackgroundColor3 = Color3.new(1, 1, 1),
	Size = UDim2.fromScale(0, 1),
	ZIndex = 7,
	Parent = sessionTrack,
}, {
	create("UICorner", { CornerRadius = UDim.new(1, 0) }),
	create("UIGradient", {
		Color = ColorSequence.new(AURORA_TEAL, D.GoldBright),
		Rotation = 0,
	}),
})

local multChipPadding: UIPadding = create("UIPadding", { PaddingLeft = UDim.new(0, 7), PaddingRight = UDim.new(0, 7) })
local multChip: TextLabel = create("TextLabel", {
	Name = "Multiplier",
	BackgroundColor3 = D.CardBg,
	BackgroundTransparency = 0.25,
	AnchorPoint = Vector2.new(1, 0.5),
	Position = UDim2.new(1, -80, 0.5, 0),
	AutomaticSize = Enum.AutomaticSize.X,
	Size = UDim2.fromOffset(0, 22),
	FontFace = DSF.BodyBold,
	Text = "x1,0",
	TextColor3 = D.GoldBright,
	TextSize = 11,
	ZIndex = 6,
	Parent = shell,
}, {
	create("UICorner", { CornerRadius = UDim.new(0, 6) }),
	create("UIStroke", { Color = GOLD_BORDER, Thickness = 1, Transparency = 0.35 }),
	multChipPadding,
})

local leaveButton: TextButton = create("TextButton", {
	Name = "LeaveButton",
	AutoButtonColor = false,
	AnchorPoint = Vector2.new(1, 0.5),
	Position = UDim2.new(1, -9, 0.5, 0),
	Size = UDim2.fromOffset(64, 26),
	BackgroundColor3 = D.CardBg,
	BackgroundTransparency = 0.15,
	FontFace = DSF.BodyBold,
	Text = "Quitter",
	TextColor3 = IVORY_TEXT,
	TextSize = 11,
	ZIndex = 7,
	Parent = shell,
}, {
	create("UICorner", { CornerRadius = UDim.new(0, 6) }),
	create("UIStroke", {
		Color = GOLD_BORDER,
		Thickness = 1.2,
		Transparency = 0.25,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
	}),
})

-- ============================================================================
-- Floating Reward Popup (bottom-center above AFK bar)
-- ============================================================================

local function spawnRewardPopup(amount: number)
	if focusHidden or modalOpen or not afkActive then
		return
	end
	local baseY = BOTTOM_OFFSET - currentBarH - 8
	local popup: TextLabel = create("TextLabel", {
		Name = "AfkRewardPopup",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, centerOffsetX, 1, baseY),
		Size = UDim2.fromOffset(200, 24),
		FontFace = DSF.TitleBold,
		Text = string.format("+%s Stardust", UIUtil.formatNumber(amount)),
		TextColor3 = D.GoldBright,
		TextStrokeColor3 = NIGHT_BG,
		TextStrokeTransparency = 0.3,
		TextSize = 15,
		TextXAlignment = Enum.TextXAlignment.Center,
		ZIndex = 20,
		Parent = canvas,
	})

	local riseDist = if Settings.reducedMotion() then -8 else -24
	local rise = UIUtil.tween(popup, TweenInfo.new(1.25, Enum.EasingStyle.Quint, Enum.EasingDirection.Out), {
		Position = UDim2.new(0.5, centerOffsetX, 1, baseY + riseDist),
	})
	task.delay(0.7, function()
		if popup.Parent then
			UIUtil.tween(popup, TweenInfo.new(0.55), {
				TextTransparency = 1,
				TextStrokeTransparency = 1,
			})
		end
	end)
	rise.Completed:Once(function()
		task.wait(0.08)
		if popup.Parent then
			popup:Destroy()
		end
	end)
end

-- ============================================================================
-- Visibility & Rendering
-- ============================================================================

local function fmtMult(value: number): string
	return (string.format("x%.2f", value):gsub("%.?0+$", ""):gsub("%.", ","))
end

local function refreshTimerAndSession()
	if not afkActive then
		return
	end

	local multStr = fmtMult(afkMultiplier)
	multChip.Text = if afkVipBonus then (multStr .. " VIP") else multStr

	if afkCapReached then
		timerLabel.Text = "Plafond atteint"
		timerLabel.TextColor3 = Theme.Colors.Warning
	else
		local remaining = math.max(0, afkNextTickAt - ClientState.Now())
		local prefix = if afkSeated then "Assis • " else "Repos • "
		timerLabel.Text = prefix .. UIUtil.formatClock(remaining)
		timerLabel.TextColor3 = IVORY_TEXT
	end

	local cap = math.max(1, afkSessionCap)
	local ratio = math.clamp(afkSessionEarned / cap, 0, 1)
	UIUtil.tween(sessionFill, Theme.Motion.Normal, { Size = UDim2.fromScale(ratio, 1) })
end

local shown = false
local function applyResponsiveLayout()
	local camera = Workspace.CurrentCamera
	local viewport = if camera then camera.ViewportSize else Vector2.new(1280, 720)
	local compact = viewport.X < COMPACT_BREAKPOINT
	isCompact = compact

	local scale = math.max(afkScale.Scale, 0.01)
	if compact then
		local maxSafeRealW = math.max(120, viewport.X - TOUCH_LEFT_SAFE_PX - TOUCH_RIGHT_SAFE_PX)
		local maxSafeVirtualW = math.floor(maxSafeRealW / scale)
		currentBarW = math.clamp(BAR_W_COMPACT, 210, math.max(210, math.min(BAR_W_COMPACT, maxSafeVirtualW)))
		currentBarH = BAR_H_COMPACT

		-- Center strictly inside the safe zone between bottom-left joystick (~165 px)
		-- and bottom-right jump button (~145 px).
		local safeCenterRealX = TOUCH_LEFT_SAFE_PX + (viewport.X - TOUCH_LEFT_SAFE_PX - TOUCH_RIGHT_SAFE_PX) * 0.5
		centerOffsetX = math.round((safeCenterRealX - viewport.X * 0.5) / scale)

		afkIcon.Position = UDim2.new(0, 8, 0.5, 0)
		afkIcon.Size = UDim2.fromOffset(18, 18)
		leaveButton.Position = UDim2.new(1, -7, 0.5, 0)
		leaveButton.Size = UDim2.fromOffset(56, 26)
		leaveButton.TextSize = 11
		multChip.Position = UDim2.new(1, -67, 0.5, 0)
		multChip.Size = UDim2.fromOffset(0, 20)
		multChip.TextSize = 10
		multChipPadding.PaddingLeft = UDim.new(0, 5)
		multChipPadding.PaddingRight = UDim.new(0, 5)
		local textW = math.max(80, currentBarW - 156)
		timerLabel.Position = UDim2.fromOffset(30, 5)
		timerLabel.Size = UDim2.fromOffset(textW, 16)
		timerLabel.TextSize = 11
		sessionTrack.Position = UDim2.fromOffset(30, 26)
		sessionTrack.Size = UDim2.fromOffset(math.max(76, textW - 2), 4)
	else
		currentBarW = BAR_W_DESKTOP
		currentBarH = BAR_H_DESKTOP
		centerOffsetX = 0

		afkIcon.Position = UDim2.new(0, 10, 0.5, -1)
		afkIcon.Size = UDim2.fromOffset(20, 20)
		leaveButton.Position = UDim2.new(1, -9, 0.5, 0)
		leaveButton.Size = UDim2.fromOffset(64, 26)
		leaveButton.TextSize = 11
		multChip.Position = UDim2.new(1, -80, 0.5, 0)
		multChip.Size = UDim2.fromOffset(0, 22)
		multChip.TextSize = 11
		multChipPadding.PaddingLeft = UDim.new(0, 7)
		multChipPadding.PaddingRight = UDim.new(0, 7)
		timerLabel.Position = UDim2.fromOffset(36, 7)
		timerLabel.Size = UDim2.fromOffset(148, 17)
		timerLabel.TextSize = 12
		sessionTrack.Position = UDim2.fromOffset(36, 28)
		sessionTrack.Size = UDim2.fromOffset(144, 4)
	end

	rootGroup.Size = UDim2.fromOffset(currentBarW, currentBarH)
	if shown then
		rootGroup.Position = UDim2.new(0.5, centerOffsetX, 1, BOTTOM_OFFSET)
	end
end

local function updateVisibility(animate: boolean)
	local shouldShow = afkActive and (not focusHidden) and (not modalOpen)
	if shouldShow == shown then
		if shouldShow then
			refreshTimerAndSession()
		end
		return
	end
	shown = shouldShow
	if shouldShow then
		screenGui.Enabled = true
		rootGroup.Visible = true
		refreshTimerAndSession()
		if animate and not Settings.reducedMotion() then
			rootGroup.Position = UDim2.new(0.5, centerOffsetX, 1, BOTTOM_OFFSET + 14)
			rootGroup.GroupTransparency = 1
			UIUtil.tween(rootGroup, Theme.Motion.Normal, {
				Position = UDim2.new(0.5, centerOffsetX, 1, BOTTOM_OFFSET),
				GroupTransparency = 0,
			})
		else
			rootGroup.Position = UDim2.new(0.5, centerOffsetX, 1, BOTTOM_OFFSET)
			rootGroup.GroupTransparency = 0
		end
	else
		if animate and not Settings.reducedMotion() then
			local outTween = UIUtil.tween(rootGroup, Theme.Motion.Normal, {
				Position = UDim2.new(0.5, centerOffsetX, 1, BOTTOM_OFFSET + 12),
				GroupTransparency = 1,
			})
			outTween.Completed:Once(function()
				if not shown then
					rootGroup.Visible = false
					screenGui.Enabled = false
				end
			end)
		else
			rootGroup.GroupTransparency = 1
			rootGroup.Visible = false
			screenGui.Enabled = false
		end
	end
end

local function readPlayerAttributes(animate: boolean)
	afkActive = localPlayer:GetAttribute("AfkZoneActive") == true
	afkSeated = localPlayer:GetAttribute("AfkZoneSeated") == true

	local multAttr = localPlayer:GetAttribute("AfkZoneMultiplier")
	afkMultiplier = if type(multAttr) == "number" and multAttr > 0 then multAttr else 1.0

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

	updateVisibility(animate)
end

-- ============================================================================
-- Leave Action
-- ============================================================================

local function leaveAfkZone()
	if teleportBusy then
		return
	end
	teleportBusy = true
	leaveButton.Text = "..."

	task.spawn(function()
		local payload: Types.AfkTeleportPayload = { action = "Leave" }
		local okCall, rawResult = pcall(function()
			return RequestAfkTeleportRemote:InvokeServer(payload)
		end)

		teleportBusy = false
		leaveButton.Text = "Quitter"

		if not okCall or type(rawResult) ~= "table" then
			Audio.PlayUI("Denied")
			Toast.show("Impossible de quitter le Feu du Crépuscule pour le moment.", "Warning")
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
-- Wiring & Modal Respiration
-- ============================================================================

UIUtil.bindButton(leaveButton, leaveAfkZone)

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

	updateVisibility(true)
	if type(payload.stardustEarned) == "number" and payload.stardustEarned > 0 then
		Audio.PlayUI("Gain", 1.08)
		spawnRewardPopup(payload.stardustEarned)
	end
end)

UIBus.FocusModeChanged:Connect(function(focused: boolean)
	focusHidden = focused
	updateVisibility(true)
end)

do
	local busAny: any = UIBus
	if type(busAny.IsModalOpen) == "function" then
		modalOpen = busAny.IsModalOpen() == true
	end
	if busAny.ModalOpenChanged ~= nil then
		busAny.ModalOpenChanged:Connect(function(isOpen: boolean)
			modalOpen = isOpen == true
			updateVisibility(true)
		end)
	else
		local openPanels: { [string]: boolean } = {}
		UIBus.PanelStateChanged:Connect(function(panelName: UIBus.PanelName, isOpen: boolean)
			openPanels[panelName] = if isOpen then true else nil
			modalOpen = next(openPanels) ~= nil
			updateVisibility(true)
		end)
	end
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
	afkScale:GetPropertyChangedSignal("Scale"):Connect(applyResponsiveLayout)
	bindCameraViewport()
end

readPlayerAttributes(false)

task.spawn(function()
	while screenGui.Parent do
		task.wait(1)
		if shown then
			refreshTimerAndSession()
		end
	end
end)
