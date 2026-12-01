--!strict
--[[
	ASTREIA - Co-op Server Ritual HUD & VFX (V5 Phase 13)
	Top-center bar under the Compass (356x38, Position (0.5, 0, 0, 184)):
	  - Charge mode: night-blue / gold ornate bar, turquoise -> gold gradient fill,
	    "Rituel Cooperatif • X / Y", gentle pulse on each catch
	  - Cosmic Blessing mode (IsActive == true): bright gold border, live countdown
	    "BENEDICTION COSMIQUE • x4 CHANCE • M:SS" + discrete sub-line "Top : <Name>"
	  - Activation VFX (false -> true): soft fullscreen radial turquoise/gold burst (1.4s)
	    + 4s aurora ParticleEmitter burst on HumanoidRootPart + Audio (respects ReducedMotion)
	  - Hydrates via GetRitualState (pcall), listens to RitualStateChanged & Workspace attributes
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
local Settings = require(Modules:WaitForChild("Settings"))
local Ornate = require(Modules:WaitForChild("Ornate"))

local create = UIUtil.create
local D = Theme.DS.Colors
local DSF = Theme.DS.Fonts

local localPlayer = Players.LocalPlayer
local playerGui = localPlayer:WaitForChild("PlayerGui")

ClientState.Start()

local GetRitualStateRemote = Remotes.GetFunction("GetRitualState")
local RitualStateChangedEvent = Remotes.GetEvent("RitualStateChanged")

-- ============================================================================
-- Constants & State
-- ============================================================================

local BAR_W = 356
local BAR_H = 38
local BAR_Y = 184

local AURORA_TEAL = Color3.fromRGB(84, 234, 216)
local AURORA_VIOLET = Color3.fromRGB(178, 132, 255)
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
local focusHidden = false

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

-- Fullscreen unscaled layer for the soft radial activation burst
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
UIUtil.attachAutoScale(canvas)

local barGroup: CanvasGroup = create("CanvasGroup", {
	Name = "RitualBarGroup",
	BackgroundTransparency = 1,
	AnchorPoint = Vector2.new(0.5, 0),
	Position = UDim2.new(0.5, 0, 0, BAR_Y),
	Size = UDim2.fromOffset(BAR_W, BAR_H),
	GroupTransparency = 0,
	ZIndex = 3,
	Parent = canvas,
})

local barScale: UIScale = create("UIScale", { Scale = 1, Parent = barGroup })

local barFrame: Frame = Ornate.frame({
	Name = "RitualBar",
	BackgroundTransparency = 0.14,
	Size = UDim2.fromScale(1, 1),
	ClipsDescendants = true,
	ZIndex = 3,
	Parent = barGroup,
}, { corners = false })

local outerStroke = barFrame:FindFirstChild("OuterStroke") :: UIStroke?

-- Progress fill inside bar
local fillContainer: Frame = create("Frame", {
	Name = "FillClip",
	BackgroundTransparency = 1,
	Position = UDim2.fromOffset(3, 3),
	Size = UDim2.new(1, -6, 1, -6),
	ClipsDescendants = true,
	ZIndex = 4,
	Parent = barFrame,
}, { create("UICorner", { CornerRadius = UDim.new(0, 11) }) })

local fillBar: Frame = create("Frame", {
	Name = "Fill",
	BackgroundColor3 = Color3.new(1, 1, 1),
	BackgroundTransparency = 0.25,
	Size = UDim2.fromScale(0, 1),
	ZIndex = 4,
	Parent = fillContainer,
}, {
	create("UICorner", { CornerRadius = UDim.new(0, 11) }),
})

local fillGradient: UIGradient = create("UIGradient", {
	Color = ColorSequence.new(AURORA_TEAL, D.GoldBright),
	Rotation = 0,
	Parent = fillBar,
})

local leftStar = Ornate.star(barFrame, 16, D.GoldBright, 0, 7)
leftStar.Position = UDim2.new(0, 16, 0.5, 0)

local rightStar = Ornate.star(barFrame, 16, AURORA_TEAL, 0, 7)
rightStar.Position = UDim2.new(1, -16, 0.5, 0)

local mainText: TextLabel = create("TextLabel", {
	Name = "MainText",
	BackgroundTransparency = 1,
	Position = UDim2.fromOffset(28, 0),
	Size = UDim2.new(1, -56, 1, 0),
	FontFace = DSF.BodyBold,
	Text = "Rituel Coopératif • 0 / 60",
	TextColor3 = D.Title,
	TextStrokeColor3 = D.WindowBottom,
	TextStrokeTransparency = 0.35,
	TextSize = 13,
	TextTruncate = Enum.TextTruncate.AtEnd,
	ZIndex = 8,
	Parent = barFrame,
})

local subText: TextLabel = create("TextLabel", {
	Name = "TopContributor",
	BackgroundTransparency = 1,
	AnchorPoint = Vector2.new(0.5, 1),
	Position = UDim2.new(0.5, 0, 1, -2),
	Size = UDim2.new(1, -56, 0, 13),
	FontFace = DSF.Body,
	Text = "",
	TextColor3 = D.GoldLight,
	TextStrokeColor3 = D.WindowBottom,
	TextStrokeTransparency = 0.45,
	TextSize = 10,
	TextTruncate = Enum.TextTruncate.AtEnd,
	Visible = false,
	ZIndex = 8,
	Parent = barFrame,
})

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

	-- Keep active for 4 seconds, then stop emitting and destroy cleanly after particle lifetime.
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

	-- Soft fullscreen radial turquoise/gold burst fading over 1.4 s
	vfxVeil.Visible = true
	vfxVeil.BackgroundTransparency = 0.62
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
	barScale.Scale = 1.055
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
			BackgroundTransparency = 0.12,
		})
		fillGradient.Color = ColorSequence.new({
			ColorSequenceKeypoint.new(0, D.GoldDark),
			ColorSequenceKeypoint.new(0.5, D.GoldBright),
			ColorSequenceKeypoint.new(1, AURORA_TEAL),
		})

		if outerStroke then
			outerStroke.Thickness = 2.6
			outerStroke.Transparency = 0
		end

		local multNum = math.max(1, math.floor(ritualState.LuckMultiplier + 0.5))
		mainText.Text = string.format(
			"BÉNÉDICTION COSMIQUE • x%d CHANCE • %s",
			multNum,
			UIUtil.formatClock(remaining)
		)
		mainText.TextColor3 = D.GoldLight

		local topName = ritualState.TopContributorName
		if type(topName) == "string" and topName ~= "" then
			mainText.Position = UDim2.fromOffset(28, 3)
			mainText.Size = UDim2.new(1, -56, 0, 19)
			mainText.TextSize = 12
			subText.Visible = true
			if type(ritualState.TopContributorCount) == "number" and ritualState.TopContributorCount > 0 then
				subText.Text = string.format("Top : %s (%d)", topName, ritualState.TopContributorCount)
			else
				subText.Text = "Top : " .. topName
			end
		else
			mainText.Position = UDim2.fromOffset(28, 0)
			mainText.Size = UDim2.new(1, -56, 1, 0)
			mainText.TextSize = 12
			subText.Visible = false
		end
	else
		local target = math.max(1, ritualState.Target)
		local progress = math.clamp(ritualState.Progress, 0, target)
		local ratio = math.clamp(progress / target, 0, 1)

		UIUtil.tween(fillBar, Theme.Motion.Normal, {
			Size = UDim2.fromScale(ratio, 1),
			BackgroundTransparency = 0.28,
		})
		fillGradient.Color = ColorSequence.new(AURORA_TEAL, D.GoldBright)

		if outerStroke then
			outerStroke.Thickness = Theme.DS.OuterStroke
			outerStroke.Transparency = Theme.DS.OuterStrokeTransparency
		end

		mainText.Position = UDim2.fromOffset(28, 0)
		mainText.Size = UDim2.new(1, -56, 1, 0)
		mainText.TextSize = 13
		mainText.TextColor3 = D.Title
		mainText.Text = string.format("Rituel Coopératif • %d / %d", progress, target)
		subText.Visible = false
	end
end

local function applyStateSnapshot(nextState: RitualLocalState, allowEffects: boolean)
	local wasActive = ritualState.IsActive
	local prevProgress = ritualState.Progress

	ritualState = nextState
	renderBar()

	if allowEffects then
		if (not wasActive) and nextState.IsActive then
			playBlessingActivationVfx()
			pulseBar()
		elseif (not nextState.IsActive) and nextState.Progress > prevProgress then
			pulseBar()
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
-- Wiring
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
	if focused then
		local t = UIUtil.tween(barGroup, Theme.Motion.Normal, { GroupTransparency = 1 })
		t.Completed:Once(function()
			if focusHidden then
				barGroup.Visible = false
			end
		end)
	else
		barGroup.Visible = true
		UIUtil.tween(barGroup, Theme.Motion.Normal, { GroupTransparency = 0 })
	end
end)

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
		if ritualState.IsActive and not focusHidden then
			renderBar()
		end
	end
end)
