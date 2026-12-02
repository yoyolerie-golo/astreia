--!strict
--[[
	ASTREIA - Co-op Server Ritual HUD & VFX (Micro-Gauge)
	Top-center micro-gauge directly beneath the minimalist Compass (340x24):
	  - Strictly hidden when Progress == 0 and IsActive == false (zero clutter)
	  - Publishes `AstreiaRitualVisible` and `AstreiaTopStackBottom` so Toast.luau
	    always sits cleanly underneath with zero overlap
	  - Announces 50% / 80% milestones and Cosmic Blessing activation through Toast.luau
	  - Keeps soft activation VFX (radial burst + 4s aurora burst on character)
	  - Respects Focus mode & Modal Respiration (UIBus.ModalOpenChanged)
]]

local GuiService = game:GetService("GuiService")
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

local create = UIUtil.create
local D = Theme.DS.Colors
local DSF = Theme.DS.Fonts

local NIGHT_BG = Color3.fromHex("#0D152B")
local GOLD_BORDER = Color3.fromHex("#E6C27A")
local IVORY_TEXT = Color3.fromHex("#F5F0E6")
local AURORA_TEAL = Color3.fromRGB(84, 234, 216)
local AURORA_VIOLET = Color3.fromRGB(178, 132, 255)

local localPlayer = Players.LocalPlayer
local playerGui = localPlayer:WaitForChild("PlayerGui")

ClientState.Start()

local GetRitualStateRemote = Remotes.GetFunction("GetRitualState")
local RitualStateChangedEvent = Remotes.GetEvent("RitualStateChanged")

-- ============================================================================
-- Constants & State
-- ============================================================================

local BAR_W = 340
local BAR_H = 24
local TOP_GAP = 6
local BLESSING_DURATION = math.max(1, Config.Ritual.BlessingDurationSeconds)

type RitualLocalState = {
	Progress: number,
	Target: number,
	IsActive: boolean,
	LuckMultiplier: number,
	StartedAt: number,
	EndsAt: number,
	TopContributorName: string?,
	TopContributorCount: number?,
}

local ritualState: RitualLocalState = {
	Progress = 0,
	Target = Config.Ritual.SmallServerTargetCaptures,
	IsActive = false,
	LuckMultiplier = 1.0,
	StartedAt = 0,
	EndsAt = 0,
	TopContributorName = nil,
	TopContributorCount = nil,
}

local hasHydrated = false
local focusHidden = UIBus.IsFocused()
local modalOpen = false
local announcedHalf = false
local announcedNear = false

-- ============================================================================
-- GUI Construction
-- ============================================================================

local screenGui: ScreenGui = create("ScreenGui", {
	Name = "AstreiaRitualHUD",
	ResetOnSpawn = false,
	IgnoreGuiInset = true,
	DisplayOrder = 11,
	ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
	Parent = playerGui,
})

-- Fullscreen unscaled layer for soft activation burst
local vfxVeil: Frame = create("Frame", {
	Name = "ActivationVeil",
	BackgroundColor3 = AURORA_TEAL,
	BackgroundTransparency = 1,
	BorderSizePixel = 0,
	Size = UDim2.fromScale(1, 1),
	Visible = false,
	ZIndex = 1,
	Parent = screenGui,
}, {
	create("UIGradient", {
		Color = ColorSequence.new({
			ColorSequenceKeypoint.new(0, AURORA_TEAL),
			ColorSequenceKeypoint.new(0.5, D.GoldBright),
			ColorSequenceKeypoint.new(1, AURORA_VIOLET),
		}),
		Rotation = 45,
	}),
})

local vfxRadialGlow: ImageLabel = create("ImageLabel", {
	Name = "RadialBurst",
	BackgroundTransparency = 1,
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.fromScale(0.5, 0.42),
	Size = UDim2.fromScale(0.4, 0.4),
	Image = "rbxasset://textures/particles/sparkles_main.dds",
	ImageColor3 = D.GoldBright,
	ImageTransparency = 1,
	Visible = false,
	ZIndex = 2,
	Parent = screenGui,
})

local canvas: Frame = create("Frame", {
	Name = "Canvas",
	BackgroundTransparency = 1,
	ZIndex = 3,
	Parent = screenGui,
})
local canvasScale = UIUtil.attachAutoScale(canvas)

local barGroup: CanvasGroup = create("CanvasGroup", {
	Name = "RitualBarGroup",
	BackgroundTransparency = 1,
	AnchorPoint = Vector2.new(0.5, 0),
	Position = UDim2.new(0.5, 0, 0, 74),
	Size = UDim2.fromOffset(BAR_W, BAR_H),
	GroupTransparency = 0,
	Visible = false,
	ZIndex = 3,
	Parent = canvas,
})

local barScale: UIScale = create("UIScale", { Scale = 1, Parent = barGroup })

local barFrame: Frame = create("Frame", {
	Name = "RitualBar",
	BackgroundColor3 = NIGHT_BG,
	BackgroundTransparency = 0.16,
	Size = UDim2.fromScale(1, 1),
	ClipsDescendants = true,
	ZIndex = 3,
	Parent = barGroup,
}, {
	create("UICorner", { CornerRadius = UDim.new(0, 8) }),
})

local outerStroke: UIStroke = create("UIStroke", {
	Name = "OuterStroke",
	Color = GOLD_BORDER,
	Thickness = 1.5,
	Transparency = 0.15,
	ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
	Parent = barFrame,
})

local fillContainer: Frame = create("Frame", {
	Name = "FillClip",
	BackgroundTransparency = 1,
	Position = UDim2.fromOffset(2, 2),
	Size = UDim2.new(1, -4, 1, -4),
	ClipsDescendants = true,
	ZIndex = 4,
	Parent = barFrame,
}, { create("UICorner", { CornerRadius = UDim.new(0, 6) }) })

local fillBar: Frame = create("Frame", {
	Name = "Fill",
	BackgroundColor3 = Color3.new(1, 1, 1),
	BackgroundTransparency = 0.32,
	Size = UDim2.fromScale(0, 1),
	ZIndex = 4,
	Parent = fillContainer,
}, {
	create("UICorner", { CornerRadius = UDim.new(0, 6) }),
})

local fillGradient: UIGradient = create("UIGradient", {
	Color = ColorSequence.new(AURORA_TEAL, D.GoldBright),
	Rotation = 0,
	Parent = fillBar,
})

local mainText: TextLabel = create("TextLabel", {
	Name = "MainText",
	BackgroundTransparency = 1,
	Position = UDim2.fromOffset(10, 0),
	Size = UDim2.new(1, -20, 1, 0),
	FontFace = DSF.BodyBold,
	Text = "",
	TextColor3 = IVORY_TEXT,
	TextStrokeColor3 = NIGHT_BG,
	TextStrokeTransparency = 0.4,
	TextSize = 11,
	TextTruncate = Enum.TextTruncate.AtEnd,
	ZIndex = 8,
	Parent = barFrame,
})

-- ============================================================================
-- Layout & Top-Stack Coordination (publishes AstreiaTopStackBottom)
-- ============================================================================

local function shouldShowBar(): boolean
	if focusHidden or modalOpen then
		return false
	end
	return ritualState.IsActive or ritualState.Progress > 0
end

local function updateLayout(animate: boolean)
	local scale = math.max(canvasScale.Scale, 0.01)
	local compassBottom = playerGui:GetAttribute("AstreiaCompassBottom")
	local baseBottomPx = if type(compassBottom) == "number" and compassBottom > 0
		then compassBottom
		else GuiService:GetGuiInset().Y + 68 * scale

	local barTopY = math.round(baseBottomPx / scale) + TOP_GAP
	local targetPos = UDim2.new(0.5, 0, 0, barTopY)
	if animate and barGroup.Visible and not Settings.reducedMotion() then
		UIUtil.tween(barGroup, Theme.Motion.Normal, { Position = targetPos })
	else
		barGroup.Position = targetPos
	end

	local visible = shouldShowBar()
	barGroup.Visible = visible
	barGroup.GroupTransparency = if visible then 0 else 1

	playerGui:SetAttribute("AstreiaRitualVisible", visible)
	local stackBottomPx = if visible then baseBottomPx + (TOP_GAP + BAR_H) * scale else baseBottomPx
	playerGui:SetAttribute("AstreiaTopStackBottom", stackBottomPx)
end

playerGui:GetAttributeChangedSignal("AstreiaCompassBottom"):Connect(function()
	updateLayout(true)
end)
canvasScale:GetPropertyChangedSignal("Scale"):Connect(function()
	updateLayout(false)
end)
GuiService:GetPropertyChangedSignal("TopbarInset"):Connect(function()
	updateLayout(false)
end)

-- ============================================================================
-- Activation VFX (false -> true)
-- ============================================================================

local function spawnAuroraCharacterBurst()
	local character = localPlayer.Character
	if not character then
		return
	end
	local hrp = character:FindFirstChild("HumanoidRootPart")
	if not hrp or not hrp:IsA("BasePart") then
		return
	end

	local attachment = Instance.new("Attachment")
	attachment.Name = "AstreiaRitualAuroraAttachment"
	attachment.Parent = hrp

	local emitter = Instance.new("ParticleEmitter")
	emitter.Name = "AstreiaRitualAuroraBurst"
	emitter.Texture = "rbxasset://textures/particles/sparkles_main.dds"
	emitter.Color = ColorSequence.new({
		ColorSequenceKeypoint.new(0, AURORA_TEAL),
		ColorSequenceKeypoint.new(0.5, D.GoldBright),
		ColorSequenceKeypoint.new(1, AURORA_VIOLET),
	})
	emitter.LightEmission = 1
	emitter.LightInfluence = 0
	emitter.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.1),
		NumberSequenceKeypoint.new(0.7, 0.35),
		NumberSequenceKeypoint.new(1, 1),
	})
	emitter.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.35),
		NumberSequenceKeypoint.new(0.4, 0.9),
		NumberSequenceKeypoint.new(1, 0),
	})
	emitter.Lifetime = NumberRange.new(1.0, 1.8)
	emitter.Speed = NumberRange.new(6, 14)
	emitter.SpreadAngle = Vector2.new(180, 180)
	emitter.Acceleration = Vector3.new(0, 5, 0)
	emitter.Rate = 48
	emitter.Rotation = NumberRange.new(0, 360)
	emitter.RotSpeed = NumberRange.new(-90, 90)
	emitter.Parent = attachment

	emitter:Emit(36)

	local cleaned = false
	local removingConn: RBXScriptConnection? = nil

	local function cleanup()
		if cleaned then
			return
		end
		cleaned = true
		if removingConn then
			removingConn:Disconnect()
			removingConn = nil
		end
		if attachment.Parent then
			attachment:Destroy()
		end
	end

	removingConn = localPlayer.CharacterRemoving:Connect(cleanup)

	task.delay(4.0, function()
		if cleaned then
			return
		end
		if emitter.Parent then
			emitter.Enabled = false
		end
		task.delay(2.0, cleanup)
	end)
end

local function playBlessingActivationVfx()
	Audio.PlayStinger("RareDiscovery")
	Audio.PlayUI("GachaReveal", 1.18)
	Audio.Duck(2.5, 0.35)

	if Settings.reducedMotion() then
		return
	end

	vfxVeil.Visible = true
	vfxVeil.BackgroundTransparency = 0.65
	local veilTween = UIUtil.tween(
		vfxVeil,
		TweenInfo.new(1.4, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
		{ BackgroundTransparency = 1 }
	)
	veilTween.Completed:Once(function()
		vfxVeil.Visible = false
	end)

	vfxRadialGlow.Visible = true
	vfxRadialGlow.ImageTransparency = 0.25
	vfxRadialGlow.Size = UDim2.fromScale(0.35, 0.35)
	vfxRadialGlow.Rotation = 0
	local radialTween = UIUtil.tween(
		vfxRadialGlow,
		TweenInfo.new(1.4, Enum.EasingStyle.Quint, Enum.EasingDirection.Out),
		{
			ImageTransparency = 1,
			Size = UDim2.fromScale(1.45, 1.45),
			Rotation = 65,
		}
	)
	radialTween.Completed:Once(function()
		vfxRadialGlow.Visible = false
	end)

	spawnAuroraCharacterBurst()
end

-- ============================================================================
-- Rendering
-- ============================================================================

local function pulseBar()
	if Settings.reducedMotion() then
		return
	end
	barScale.Scale = 1.05
	UIUtil.tween(barScale, Theme.Motion.Pop, { Scale = 1 })
end

local function renderBar()
	if ritualState.IsActive then
		local now = ClientState.Now()
		local remaining = math.max(0, ritualState.EndsAt - now)
		local totalDur = if ritualState.StartedAt > 0 and ritualState.EndsAt > ritualState.StartedAt
			then (ritualState.EndsAt - ritualState.StartedAt)
			else BLESSING_DURATION
		local ratio = math.clamp(remaining / math.max(1, totalDur), 0, 1)

		UIUtil.tween(fillBar, Theme.Motion.Normal, {
			Size = UDim2.fromScale(ratio, 1),
			BackgroundTransparency = 0.2,
		})
		fillGradient.Color = ColorSequence.new({
			ColorSequenceKeypoint.new(0, D.GoldDark),
			ColorSequenceKeypoint.new(0.5, D.GoldBright),
			ColorSequenceKeypoint.new(1, AURORA_TEAL),
		})

		outerStroke.Color = D.GoldBright
		outerStroke.Thickness = 2
		outerStroke.Transparency = 0

		local multNum = math.max(1, math.floor(ritualState.LuckMultiplier + 0.5))
		mainText.Text = string.format(
			"BÉNÉDICTION COSMIQUE • x%d CHANCE • %s",
			multNum,
			UIUtil.formatClock(remaining)
		)
		mainText.TextColor3 = D.GoldLight
	else
		local target = math.max(1, ritualState.Target)
		local progress = math.clamp(ritualState.Progress, 0, target)
		local ratio = math.clamp(progress / target, 0, 1)

		UIUtil.tween(fillBar, Theme.Motion.Normal, {
			Size = UDim2.fromScale(ratio, 1),
			BackgroundTransparency = 0.34,
		})
		fillGradient.Color = ColorSequence.new(AURORA_TEAL, D.GoldBright)

		outerStroke.Color = GOLD_BORDER
		outerStroke.Thickness = 1.5
		outerStroke.Transparency = 0.15

		mainText.TextColor3 = IVORY_TEXT
		mainText.Text = string.format("Rituel Coopératif • %d / %d", progress, target)
	end

	updateLayout(false)
end

local function applyStateSnapshot(nextState: RitualLocalState, allowEffects: boolean)
	local wasActive = ritualState.IsActive
	local prevProgress = ritualState.Progress
	local target = math.max(1, nextState.Target)
	local prevRatio = prevProgress / math.max(1, ritualState.Target)
	local nextRatio = nextState.Progress / target

	if nextState.Progress == 0 and not nextState.IsActive then
		announcedHalf = false
		announcedNear = false
	end

	ritualState = nextState
	renderBar()

	if allowEffects then
		if (not wasActive) and nextState.IsActive then
			playBlessingActivationVfx()
			pulseBar()
			local multNum = math.max(1, math.floor(nextState.LuckMultiplier + 0.5))
			local topSuffix = if type(nextState.TopContributorName) == "string" and nextState.TopContributorName ~= ""
				then (" • Top : " .. nextState.TopContributorName)
				else ""
			Toast.show(string.format("Bénédiction Cosmique activée ! Chance x%d%s", multNum, topSuffix), "Rare", 4.5)
		elseif (not nextState.IsActive) and nextState.Progress > prevProgress then
			pulseBar()
			if not announcedNear and prevRatio < 0.8 and nextRatio >= 0.8 then
				announcedNear = true
				announcedHalf = true
				Toast.show(string.format("Rituel Coopératif à 80%% (%d/%d) !", nextState.Progress, target), "Rare", 3.2)
			elseif not announcedHalf and prevRatio < 0.5 and nextRatio >= 0.5 then
				announcedHalf = true
				Toast.show(string.format("Rituel Coopératif à mi-chemin (%d/%d)", nextState.Progress, target), "Info", 2.8)
			end
		end
	end
end

local function applyRemotePayload(data: Types.RitualStateData, allowEffects: boolean)
	applyStateSnapshot({
		Progress = if type(data.Progress) == "number" then data.Progress else 0,
		Target = if type(data.Target) == "number" and data.Target > 0 then data.Target else Config.Ritual.SmallServerTargetCaptures,
		IsActive = data.IsActive == true,
		LuckMultiplier = if type(data.LuckMultiplier) == "number" then data.LuckMultiplier else 1.0,
		StartedAt = if type(data.StartedAt) == "number" then data.StartedAt else 0,
		EndsAt = if type(data.EndsAt) == "number" then data.EndsAt else 0,
		TopContributorName = data.TopContributorName,
		TopContributorCount = data.TopContributorCount,
	}, allowEffects)
end

local function syncFromWorkspaceAttributes(allowEffects: boolean)
	local progressAttr = Workspace:GetAttribute("RitualProgress")
	local targetAttr = Workspace:GetAttribute("RitualTarget")
	local activeAttr = Workspace:GetAttribute("RitualActive")
	local endsAtAttr = Workspace:GetAttribute("RitualEndsAt")
	local multAttr = Workspace:GetAttribute("RitualLuckMultiplier")

	local nextActive = if type(activeAttr) == "boolean" then activeAttr else ritualState.IsActive
	local nextMult = if type(multAttr) == "number" and multAttr > 0
		then multAttr
		elseif nextActive then Config.Ritual.BlessingLuckMultiplier
		else 1.0

	applyStateSnapshot({
		Progress = if type(progressAttr) == "number" then progressAttr else ritualState.Progress,
		Target = if type(targetAttr) == "number" and targetAttr > 0 then targetAttr else ritualState.Target,
		IsActive = nextActive,
		LuckMultiplier = nextMult,
		StartedAt = ritualState.StartedAt,
		EndsAt = if type(endsAtAttr) == "number" then endsAtAttr else ritualState.EndsAt,
		TopContributorName = ritualState.TopContributorName,
		TopContributorCount = ritualState.TopContributorCount,
	}, allowEffects)
end

-- ============================================================================
-- Wiring & Modal Respiration
-- ============================================================================

RitualStateChangedEvent.OnClientEvent:Connect(function(payload: Types.RitualStateData)
	if type(payload) ~= "table" then
		return
	end
	hasHydrated = true
	applyRemotePayload(payload, true)
end)

local WORKSPACE_RITUAL_ATTRS = {
	"RitualProgress",
	"RitualTarget",
	"RitualActive",
	"RitualEndsAt",
}

for _, attrName in ipairs(WORKSPACE_RITUAL_ATTRS) do
	Workspace:GetAttributeChangedSignal(attrName):Connect(function()
		syncFromWorkspaceAttributes(hasHydrated)
	end)
end

UIBus.FocusModeChanged:Connect(function(focused: boolean)
	focusHidden = focused
	updateLayout(false)
end)

do
	local busAny: any = UIBus
	if type(busAny.IsModalOpen) == "function" then
		modalOpen = busAny.IsModalOpen() == true
	end
	if busAny.ModalOpenChanged ~= nil then
		busAny.ModalOpenChanged:Connect(function(isOpen: boolean)
			modalOpen = isOpen == true
			updateLayout(false)
		end)
	else
		local openPanels: { [string]: boolean } = {}
		UIBus.PanelStateChanged:Connect(function(panelName: UIBus.PanelName, isOpen: boolean)
			openPanels[panelName] = if isOpen then true else nil
			modalOpen = next(openPanels) ~= nil
			updateLayout(false)
		end)
	end
end

-- Initial sync from Workspace attributes (instant), then authoritative hydration via GetRitualState (pcall)
syncFromWorkspaceAttributes(false)

task.spawn(function()
	local okCall, rawResult = pcall(function()
		return GetRitualStateRemote:InvokeServer()
	end)
	if okCall and type(rawResult) == "table" then
		local response = rawResult :: Types.ApiResponse<Types.RitualStateData>
		if response.ok and response.data then
			applyRemotePayload(response.data, false)
		end
	end
	hasHydrated = true
end)

-- Live 1-second timer tick during Cosmic Blessing
task.spawn(function()
	while screenGui.Parent do
		task.wait(1)
		if ritualState.IsActive and shouldShowBar() then
			renderBar()
		end
	end
end)
