--!strict
--[[
	ASTREIA - Mode Photo "Carte Postale" (V6 Phase 2)
	P (or Settings panel) toggles Photo Mode. While active:
	  - 100% of other ScreenGuis and ProximityPrompts are hidden (with live guards)
	    and restored to their exact original Enabled state on exit;
	  - character controls are frozen while the camera freely orbits & zooms;
	  - smooth Depth of Field slider (0% -> 100%) drives Lighting.AstreiaDepth
	    with exact state save & restoration on exit;
	  - 4 one-click soft colour presets (Normal, Crépuscule, Aurore, Rêve Doré)
	    drive Lighting.AstreiaGrade with calm saturation (-0.05..0.10) and exact
	    restoration on exit;
	  - discreet bottom-right ASTREIA watermark toggleable in 1 click, remaining
	    visible even when H hides the toolbar for clean TikTok/Discord captures.

	Hotkeys: P quit/toggle, F cycle filter, D toggle depth of field,
	         Z / X adjust FOV, H hide/show toolbar, ButtonB quit.
]]

local Lighting = game:GetService("Lighting")
local Players = game:GetService("Players")
local ProximityPromptService = game:GetService("ProximityPromptService")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local Modules = script.Parent:WaitForChild("Modules")
local Theme = require(Modules:WaitForChild("Theme"))
local UIUtil = require(Modules:WaitForChild("UIUtil"))
local UIBus = require(Modules:WaitForChild("UIBus"))
local Audio = require(Modules:WaitForChild("Audio"))
local Ornate = require(Modules:WaitForChild("Ornate"))
local Icons = require(Modules:WaitForChild("Icons"))
local Settings = require(Modules:WaitForChild("Settings"))

local create = UIUtil.create
local DS = Theme.DS
local D = DS.Colors
local DSF = DS.Fonts

local NIGHT_BG = Color3.fromHex("#0D152B")
local GOLD_BORDER = Color3.fromHex("#E6C27A")
local GOLD_DARK = Color3.fromHex("#C69D52")
local GOLD_LIGHT = Color3.fromHex("#F5E6C4")
local IVORY_TEXT = Color3.fromHex("#F5F0E6")

local COMPACT_BREAKPOINT = 900
local FOV_MIN = 20
local FOV_MAX = 100
local DOF_MAX_FAR_INTENSITY = 0.65
local DOF_MIN_RADIUS = 25
local DOF_MAX_RADIUS = 120
local DOF_MAX_NEAR_INTENSITY = 0.16
local DEFAULT_TOGGLE_DOF = 0.45

local localPlayer = Players.LocalPlayer
local playerGui = localPlayer:WaitForChild("PlayerGui")
local isTouchOnly = UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled

-- ============================================================================
-- Filters (Normal + 3 soft calm presets driving Lighting.AstreiaGrade)
-- ============================================================================

type FilterPreset = {
	id: string,
	name: string,
	isNormal: boolean,
	saturation: number,
	contrast: number,
	brightness: number,
	tint: Color3,
}

local FILTERS: { FilterPreset } = {
	{
		id = "Normal",
		name = "Normal",
		isNormal = true,
		saturation = 0.04,
		contrast = 0.08,
		brightness = 0.01,
		tint = Color3.fromRGB(238, 234, 250),
	},
	{
		id = "Twilight",
		name = "Crépuscule",
		isNormal = false,
		saturation = -0.04,
		contrast = 0.12,
		brightness = -0.02,
		tint = Color3.fromRGB(204, 212, 246),
	},
	{
		id = "Aurora",
		name = "Aurore",
		isNormal = false,
		saturation = 0.08,
		contrast = 0.09,
		brightness = 0.02,
		tint = Color3.fromRGB(214, 240, 244),
	},
	{
		id = "GoldenDream",
		name = "Rêve Doré",
		isNormal = false,
		saturation = 0.06,
		contrast = 0.10,
		brightness = 0.03,
		tint = Color3.fromRGB(248, 232, 204),
	},
}

type SavedGradeState = {
	Enabled: boolean,
	Brightness: number,
	Contrast: number,
	Saturation: number,
	TintColor: Color3,
}

type SavedDepthState = {
	Enabled: boolean,
	FarIntensity: number,
	FocusDistance: number,
	InFocusRadius: number,
	NearIntensity: number,
}

-- ============================================================================
-- Runtime State
-- ============================================================================

local active = false
local controlsHidden = false
local watermarkEnabled = true
local filterIndex = 1
local dofAmount = 0 -- 0.0 .. 1.0
local lastNonZeroDof = DEFAULT_TOGGLE_DOF
local isCompact = false

local savedFov = 70
local savedPromptsEnabled = true
local savedGuiStates: { [ScreenGui]: boolean } = {}
local hudGuardConns: { RBXScriptConnection } = {}
local focusLoopConn: RBXScriptConnection? = nil

local activeGrade: ColorCorrectionEffect? = nil
local createdTempGrade = false
local savedGrade: SavedGradeState? = nil
local activeGradeTween: Tween? = nil

local activeDepth: DepthOfFieldEffect? = nil
local createdTempDepth = false
local savedDepth: SavedDepthState? = nil
local activeDepthTween: Tween? = nil

local draggingSlider = false
local lastTapTime = 0
local lastTapPos = Vector2.zero
local tapStartPos = Vector2.zero

-- ============================================================================
-- GUI Construction (Ornate Twilight Gold Postcard Toolbar + Watermark)
-- ============================================================================

local photoGui: ScreenGui = create("ScreenGui", {
	Name = "AstreiaPhotoMode",
	ResetOnSpawn = false,
	IgnoreGuiInset = true,
	DisplayOrder = 300,
	Enabled = false,
	ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
	Parent = playerGui,
})

local canvas: Frame = create("Frame", {
	Name = "Canvas",
	BackgroundTransparency = 1,
	Parent = photoGui,
})
UIUtil.attachAutoScale(canvas)

-- 1. Discreet ASTREIA Watermark (independent from ControlsBar, stays visible when H hides UI)
local watermarkFrame: Frame = create("Frame", {
	Name = "Watermark",
	BackgroundTransparency = 1,
	AnchorPoint = Vector2.new(1, 1),
	Position = UDim2.new(1, -28, 1, -22),
	Size = UDim2.fromOffset(146, 36),
	Visible = watermarkEnabled,
	ZIndex = 10,
	Parent = canvas,
})

local watermarkLabel: TextLabel = create("TextLabel", {
	Name = "Brand",
	BackgroundTransparency = 1,
	AnchorPoint = Vector2.new(1, 0),
	Position = UDim2.new(1, 0, 0, 0),
	Size = UDim2.new(1, 0, 0, 28),
	FontFace = DSF.Title,
	Text = "ASTREIA",
	TextColor3 = GOLD_BORDER,
	TextTransparency = 0.25,
	TextSize = 24,
	TextXAlignment = Enum.TextXAlignment.Right,
	TextStrokeColor3 = NIGHT_BG,
	TextStrokeTransparency = 0.65,
	ZIndex = 11,
	Parent = watermarkFrame,
})

local watermarkRule: Frame = Ornate.line(watermarkFrame, {
	Name = "Rule",
	AnchorPoint = Vector2.new(1, 1),
	Position = UDim2.new(1, 0, 1, -2),
	Size = UDim2.new(0.86, 0, 0, 1),
	BackgroundTransparency = 0.25,
	ZIndex = 11,
}, true, false)
local _ = watermarkRule

-- Brief fade hint shown when controls are hidden via H / Masquer
local hiddenHintLabel: TextLabel = create("TextLabel", {
	Name = "HiddenHint",
	BackgroundColor3 = NIGHT_BG,
	BackgroundTransparency = 1,
	AnchorPoint = Vector2.new(0.5, 0),
	Position = UDim2.new(0.5, 0, 0, 22),
	AutomaticSize = Enum.AutomaticSize.X,
	Size = UDim2.fromOffset(0, 28),
	FontFace = DSF.Body,
	Text = "",
	TextColor3 = IVORY_TEXT,
	TextTransparency = 1,
	TextSize = 12,
	Visible = false,
	ZIndex = 12,
	Parent = canvas,
}, {
	create("UICorner", { CornerRadius = UDim.new(1, 0) }),
	create("UIPadding", { PaddingLeft = UDim.new(0, 14), PaddingRight = UDim.new(0, 14) }),
})

-- 2. Main Postcard Toolbar (#0D152B 0.14 + double gold frame #E6C27A)
local TOOLBAR_W_DESKTOP = 768
local TOOLBAR_H_DESKTOP = 104
local TOOLBAR_W_COMPACT = 690
local TOOLBAR_H_COMPACT = 102

local toolbar: Frame = create("Frame", {
	Name = "ControlsBar",
	BackgroundColor3 = Color3.new(1, 1, 1),
	BackgroundTransparency = 0.14,
	AnchorPoint = Vector2.new(0.5, 1),
	Position = UDim2.new(0.5, 0, 1, -20),
	Size = UDim2.fromOffset(TOOLBAR_W_DESKTOP, TOOLBAR_H_DESKTOP),
	ZIndex = 20,
	Parent = canvas,
}, {
	create("UICorner", { CornerRadius = DS.WindowCorner }),
	create("UIGradient", {
		Color = ColorSequence.new(D.WindowTop, D.WindowBottom),
		Rotation = 90,
	}),
	create("UIStroke", {
		Name = "OuterStroke",
		Color = GOLD_BORDER,
		Thickness = DS.OuterStroke,
		Transparency = 0.22,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
	}),
})

-- Inner gold decorative hairline inset 4 px
create("Frame", {
	Name = "InnerBorder",
	BackgroundTransparency = 1,
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.fromScale(0.5, 0.5),
	Size = UDim2.new(1, -8, 1, -8),
	ZIndex = 21,
	Parent = toolbar,
}, {
	create("UICorner", { CornerRadius = UDim.new(0, 6) }),
	create("UIStroke", {
		Color = GOLD_BORDER,
		Thickness = DS.InnerStroke,
		Transparency = 0.62,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
	}),
})

-- Helper: toggleable pill button (Secondary #162240 gold-rimmed vs Active Champagne Gold #E6C27A -> #C69D52)
type PillButton = {
	button: TextButton,
	gradient: UIGradient,
	stroke: UIStroke,
}

local function makePillButton(parent: Instance, text: string, width: number, height: number, order: number): PillButton
	local btn: TextButton = create("TextButton", {
		Name = "Btn_" .. text,
		AutoButtonColor = false,
		BackgroundColor3 = D.SecondaryBg,
		BackgroundTransparency = DS.SecondaryTransparency,
		Size = UDim2.fromOffset(width, height),
		FontFace = DSF.Body,
		Text = text,
		TextColor3 = D.SecondaryText,
		TextSize = 12,
		LayoutOrder = order,
		ZIndex = 24,
		Parent = parent,
	}, {
		create("UICorner", { CornerRadius = DS.ButtonCorner }),
	})

	local grad: UIGradient = create("UIGradient", {
		Name = "GoldFill",
		Color = ColorSequence.new(D.ButtonTop, D.ButtonBottom),
		Rotation = 90,
		Enabled = false,
		Parent = btn,
	})

	local stroke: UIStroke = create("UIStroke", {
		Color = GOLD_BORDER,
		Thickness = 1,
		Transparency = DS.SecondaryStrokeTransparency,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		Parent = btn,
	})

	return {
		button = btn,
		gradient = grad,
		stroke = stroke,
	}
end

local function setPillActive(pill: PillButton, isActive: boolean)
	if isActive then
		pill.button.BackgroundColor3 = Color3.new(1, 1, 1)
		pill.button.BackgroundTransparency = 0
		pill.button.FontFace = DSF.BodyBold
		pill.button.TextColor3 = D.ButtonText
		pill.gradient.Enabled = true
		pill.stroke.Color = GOLD_LIGHT
		pill.stroke.Transparency = 0.3
	else
		pill.button.BackgroundColor3 = D.SecondaryBg
		pill.button.BackgroundTransparency = DS.SecondaryTransparency
		pill.button.FontFace = DSF.Body
		pill.button.TextColor3 = D.SecondaryText
		pill.gradient.Enabled = false
		pill.stroke.Color = GOLD_BORDER
		pill.stroke.Transparency = DS.SecondaryStrokeTransparency
	end
end

-- Row 1: Filters + FOV + Filigrane + Masquer + Quitter
local topRow: Frame = create("Frame", {
	Name = "TopRow",
	BackgroundTransparency = 1,
	Position = UDim2.fromOffset(14, 12),
	Size = UDim2.new(1, -28, 0, 34),
	ZIndex = 23,
	Parent = toolbar,
})

local filterLayout: UIListLayout = create("UIListLayout", {
	FillDirection = Enum.FillDirection.Horizontal,
	VerticalAlignment = Enum.VerticalAlignment.Center,
	Padding = UDim.new(0, 6),
	SortOrder = Enum.SortOrder.LayoutOrder,
})

local filterRow: Frame = create("Frame", {
	Name = "Filters",
	BackgroundTransparency = 1,
	Position = UDim2.fromOffset(0, 0),
	Size = UDim2.fromOffset(336, 34),
	ZIndex = 23,
	Parent = topRow,
}, { filterLayout })

local cameraIcon = Icons.new(filterRow, "Camera", {
	Name = "CameraIcon",
	Size = UDim2.fromOffset(20, 20),
	LayoutOrder = 0,
	ZIndex = 24,
})

local filterButtons: { PillButton } = {}
local FILTER_WIDTHS = { 62, 80, 62, 78 }
for idx, preset in ipairs(FILTERS) do
	local pill = makePillButton(filterRow, preset.name, FILTER_WIDTHS[idx] or 72, 30, idx)
	table.insert(filterButtons, pill)
end

-- Right utility controls in Row 1 (FOV, Filigrane, Masquer, Quitter)
local actionsLayout: UIListLayout = create("UIListLayout", {
	FillDirection = Enum.FillDirection.Horizontal,
	HorizontalAlignment = Enum.HorizontalAlignment.Right,
	VerticalAlignment = Enum.VerticalAlignment.Center,
	Padding = UDim.new(0, 6),
	SortOrder = Enum.SortOrder.LayoutOrder,
})

local actionsRow: Frame = create("Frame", {
	Name = "Actions",
	BackgroundTransparency = 1,
	AnchorPoint = Vector2.new(1, 0),
	Position = UDim2.fromScale(1, 0),
	Size = UDim2.fromOffset(330, 34),
	ZIndex = 23,
	Parent = topRow,
}, { actionsLayout })

local fovMinusPill = makePillButton(actionsRow, "-", 26, 30, 1)
local fovReadout: TextLabel = create("TextLabel", {
	Name = "FovReadout",
	BackgroundTransparency = 1,
	Size = UDim2.fromOffset(38, 30),
	FontFace = DSF.BodyBold,
	Text = "70°",
	TextColor3 = GOLD_LIGHT,
	TextSize = 12,
	TextXAlignment = Enum.TextXAlignment.Center,
	LayoutOrder = 2,
	ZIndex = 24,
	Parent = actionsRow,
})
local fovPlusPill = makePillButton(actionsRow, "+", 26, 30, 3)

local watermarkPill = makePillButton(actionsRow, "Filigrane", 70, 30, 4)
local hidePill = makePillButton(actionsRow, "Masquer", 66, 30, 5)
local quitPill = makePillButton(actionsRow, "Quitter", 64, 30, 6)
-- Quitter stands out subtly with champagne gold text on midnight secondary
quitPill.stroke.Color = GOLD_BORDER
quitPill.stroke.Transparency = 0.25
quitPill.button.TextColor3 = GOLD_LIGHT
quitPill.button.FontFace = DSF.BodyBold

-- Hairline separator between Row 1 and Row 2
Ornate.line(toolbar, {
	AnchorPoint = Vector2.new(0.5, 0),
	Position = UDim2.new(0.5, 0, 0, 52),
	Size = UDim2.new(1, -36, 0, 1),
	BackgroundTransparency = 0.5,
	ZIndex = 22,
}, true, true)

-- Row 2: Smooth Depth of Field Slider + Shortcut Legend
local bottomRow: Frame = create("Frame", {
	Name = "BottomRow",
	BackgroundTransparency = 1,
	Position = UDim2.fromOffset(16, 58),
	Size = UDim2.new(1, -32, 0, 36),
	ZIndex = 23,
	Parent = toolbar,
})

local dofCaption: TextLabel = create("TextLabel", {
	Name = "DofCaption",
	BackgroundTransparency = 1,
	Position = UDim2.fromOffset(0, 0),
	Size = UDim2.fromOffset(138, 32),
	FontFace = DSF.BodyBold,
	Text = "Flou d'arrière-plan",
	TextColor3 = IVORY_TEXT,
	TextSize = 12,
	TextXAlignment = Enum.TextXAlignment.Left,
	ZIndex = 24,
	Parent = bottomRow,
})
local _ = dofCaption

local sliderTrackHit: TextButton = create("TextButton", {
	Name = "DofSliderHit",
	BackgroundTransparency = 1,
	AutoButtonColor = false,
	Text = "",
	AnchorPoint = Vector2.new(0, 0.5),
	Position = UDim2.new(0, 144, 0, 16),
	Size = UDim2.fromOffset(220, 26),
	ZIndex = 25,
	Parent = bottomRow,
})

local sliderTrack: Frame = create("Frame", {
	Name = "Track",
	BackgroundColor3 = Color3.fromHex("#162240"),
	BackgroundTransparency = 0.15,
	AnchorPoint = Vector2.new(0, 0.5),
	Position = UDim2.fromScale(0, 0.5),
	Size = UDim2.new(1, 0, 0, 8),
	ZIndex = 25,
	Parent = sliderTrackHit,
}, {
	create("UICorner", { CornerRadius = UDim.new(1, 0) }),
	create("UIStroke", {
		Color = GOLD_BORDER,
		Thickness = 1,
		Transparency = 0.55,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
	}),
})

local sliderFill: Frame = create("Frame", {
	Name = "Fill",
	BackgroundColor3 = Color3.new(1, 1, 1),
	Size = UDim2.fromScale(0, 1),
	ZIndex = 26,
	Parent = sliderTrack,
}, {
	create("UICorner", { CornerRadius = UDim.new(1, 0) }),
	create("UIGradient", {
		Color = ColorSequence.new(GOLD_BORDER, GOLD_DARK),
		Rotation = 0,
	}),
})

local sliderKnob: Frame = create("Frame", {
	Name = "Knob",
	BackgroundColor3 = GOLD_LIGHT,
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.fromScale(0, 0.5),
	Size = UDim2.fromOffset(18, 18),
	ZIndex = 27,
	Parent = sliderTrack,
}, {
	create("UICorner", { CornerRadius = UDim.new(1, 0) }),
	create("UIStroke", {
		Color = NIGHT_BG,
		Thickness = 2,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
	}),
})

local dofValueLabel: TextLabel = create("TextLabel", {
	Name = "DofValue",
	BackgroundTransparency = 1,
	Position = UDim2.fromOffset(374, 0),
	Size = UDim2.fromOffset(48, 32),
	FontFace = DSF.BodyBold,
	Text = "0 %",
	TextColor3 = GOLD_BORDER,
	TextSize = 12,
	TextXAlignment = Enum.TextXAlignment.Left,
	ZIndex = 24,
	Parent = bottomRow,
})

local shortcutLegend: TextLabel = create("TextLabel", {
	Name = "Shortcuts",
	BackgroundTransparency = 1,
	AnchorPoint = Vector2.new(1, 0),
	Position = UDim2.new(1, 0, 0, 0),
	Size = UDim2.fromOffset(308, 32),
	FontFace = DSF.Body,
	Text = "F filtre  •  D flou  •  Z/X champ  •  H masquer  •  P quitter",
	TextColor3 = D.Muted,
	TextSize = 11,
	TextXAlignment = Enum.TextXAlignment.Right,
	TextTruncate = Enum.TextTruncate.AtEnd,
	Visible = not isTouchOnly,
	ZIndex = 24,
	Parent = bottomRow,
})

-- ============================================================================
-- Lighting Helpers (AstreiaGrade & AstreiaDepth Save / Apply / Restore)
-- ============================================================================

local function computeSubjectFocusDistance(): number
	local camera = Workspace.CurrentCamera
	if not camera then
		return 20
	end
	local character = localPlayer.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if root and root:IsA("BasePart") then
		return math.clamp((camera.CFrame.Position - root.Position).Magnitude, 8, 65)
	end
	return math.clamp((camera.CFrame.Position - camera.Focus.Position).Magnitude, 8, 65)
end

local function refreshFovReadout()
	local camera = Workspace.CurrentCamera
	local fov = if camera then math.round(camera.FieldOfView) else 70
	fovReadout.Text = string.format("%d°", fov)
end

local function refreshWatermarkVisual()
	watermarkFrame.Visible = watermarkEnabled
	setPillActive(watermarkPill, watermarkEnabled)
end

local function refreshFilterButtons()
	for idx, pill in ipairs(filterButtons) do
		setPillActive(pill, idx == filterIndex)
	end
end

local function applyFilter(instant: boolean?)
	refreshFilterButtons()
	local grade = activeGrade
	if not grade or not grade.Parent then
		return
	end

	if activeGradeTween then
		activeGradeTween:Cancel()
		activeGradeTween = nil
	end

	local preset = FILTERS[filterIndex] or FILTERS[1]
	local goals: { [string]: any }
	if preset.isNormal and savedGrade then
		grade.Enabled = savedGrade.Enabled
		goals = {
			Brightness = savedGrade.Brightness,
			Contrast = savedGrade.Contrast,
			Saturation = savedGrade.Saturation,
			TintColor = savedGrade.TintColor,
		}
	else
		grade.Enabled = true
		goals = {
			Brightness = preset.brightness,
			Contrast = preset.contrast,
			Saturation = preset.saturation,
			TintColor = preset.tint,
		}
	end

	if instant or Settings.reducedMotion() then
		grade.Brightness = goals.Brightness
		grade.Contrast = goals.Contrast
		grade.Saturation = goals.Saturation
		grade.TintColor = goals.TintColor
	else
		local tween = TweenService:Create(grade, Theme.Motion.Normal, goals)
		activeGradeTween = tween
		tween.Completed:Once(function()
			if activeGradeTween == tween then
				activeGradeTween = nil
			end
		end)
		tween:Play()
	end
end

local function updateDofSliderUI()
	sliderFill.Size = UDim2.fromScale(dofAmount, 1)
	sliderKnob.Position = UDim2.fromScale(dofAmount, 0.5)
	dofValueLabel.Text = string.format("%d %%", math.floor(dofAmount * 100 + 0.5))
end

local function applyDepthOfField(value: number)
	dofAmount = math.clamp(value, 0, 1)
	if dofAmount > 0.02 then
		lastNonZeroDof = dofAmount
	end
	updateDofSliderUI()

	local depth = activeDepth
	if not depth or not depth.Parent then
		return
	end

	if activeDepthTween then
		activeDepthTween:Cancel()
		activeDepthTween = nil
	end

	if dofAmount <= 0.005 then
		depth.Enabled = false
		depth.FarIntensity = 0
		depth.NearIntensity = 0
	else
		depth.Enabled = true
		depth.FarIntensity = dofAmount * DOF_MAX_FAR_INTENSITY
		depth.InFocusRadius = DOF_MAX_RADIUS - dofAmount * (DOF_MAX_RADIUS - DOF_MIN_RADIUS)
		depth.FocusDistance = computeSubjectFocusDistance()
		depth.NearIntensity = dofAmount * DOF_MAX_NEAR_INTENSITY
	end
end

local function setFov(delta: number)
	local camera = Workspace.CurrentCamera
	if camera then
		camera.FieldOfView = math.clamp(camera.FieldOfView + delta, FOV_MIN, FOV_MAX)
		refreshFovReadout()
	end
end

local function cycleFilter()
	filterIndex = filterIndex % #FILTERS + 1
	applyFilter(false)
end

local function toggleDof()
	if dofAmount > 0.01 then
		applyDepthOfField(0)
	else
		applyDepthOfField(math.max(0.15, lastNonZeroDof))
	end
end

-- ============================================================================
-- Hidden Controls Hint (clean screenshot mode with H or Masquer)
-- ============================================================================

local hintToken = 0

local function showHiddenHint(text: string)
	hintToken += 1
	local token = hintToken
	hiddenHintLabel.Text = text
	hiddenHintLabel.Visible = true
	hiddenHintLabel.BackgroundTransparency = 0.28
	hiddenHintLabel.TextTransparency = 0.08
	task.delay(2.0, function()
		if hintToken ~= token then
			return
		end
		local tween = TweenService:Create(hiddenHintLabel, TweenInfo.new(0.45, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
			BackgroundTransparency = 1,
			TextTransparency = 1,
		})
		tween.Completed:Once(function()
			if hintToken == token then
				hiddenHintLabel.Visible = false
			end
		end)
		tween:Play()
	end)
end

local function setControlsHidden(hidden: boolean)
	controlsHidden = hidden
	toolbar.Visible = not hidden
	if hidden then
		if isTouchOnly then
			showHiddenHint("Double-tape pour réafficher les contrôles")
		else
			showHiddenHint("H pour réafficher les contrôles  •  P pour quitter")
		end
	else
		hintToken += 1
		hiddenHintLabel.Visible = false
	end
end

-- ============================================================================
-- 100% HUD Hiding & Exact Restoration
-- ============================================================================

local function clearHudGuards()
	for _, conn in ipairs(hudGuardConns) do
		conn:Disconnect()
	end
	table.clear(hudGuardConns)
end

local function trackAndHideScreenGui(gui: ScreenGui)
	if gui == photoGui or savedGuiStates[gui] ~= nil then
		return
	end
	savedGuiStates[gui] = gui.Enabled
	if gui.Enabled then
		gui.Enabled = false
	end
	table.insert(
		hudGuardConns,
		gui:GetPropertyChangedSignal("Enabled"):Connect(function()
			if active and gui.Enabled then
				savedGuiStates[gui] = true
				gui.Enabled = false
			end
		end)
	)
end

local function hideAllOtherHud()
	clearHudGuards()
	table.clear(savedGuiStates)
	for _, child in ipairs(playerGui:GetChildren()) do
		if child:IsA("ScreenGui") and child ~= photoGui then
			trackAndHideScreenGui(child)
		end
	end
	table.insert(
		hudGuardConns,
		playerGui.ChildAdded:Connect(function(child: Instance)
			if active and child:IsA("ScreenGui") and child ~= photoGui then
				trackAndHideScreenGui(child)
			end
		end)
	)
end

local function restoreAllOtherHud()
	clearHudGuards()
	for gui, wasEnabled in savedGuiStates do
		if gui.Parent then
			gui.Enabled = wasEnabled
		end
	end
	table.clear(savedGuiStates)
end

-- ============================================================================
-- Enter / Exit Photo Mode
-- ============================================================================

local function enter()
	if active or UIBus.IsFocused() then
		return
	end
	UIBus.CloseAllPanels:Fire()
	active = true
	controlsHidden = false
	draggingSlider = false
	UIBus.PanelStateChanged:Fire("Photo", true)
	UIBus.SetFocus("Photo", true)
	Audio.PlayUI("Open")

	-- 1. Hide 100% of other ScreenGuis and ProximityPrompts
	hideAllOtherHud()
	savedPromptsEnabled = ProximityPromptService.Enabled
	ProximityPromptService.Enabled = false

	-- 2. Save Camera FOV
	local camera = Workspace.CurrentCamera
	if camera then
		savedFov = camera.FieldOfView
	end

	-- 3. Capture & save Lighting.AstreiaGrade (exact restoration on exit)
	local existingGrade = Lighting:FindFirstChild("AstreiaGrade")
	if existingGrade and existingGrade:IsA("ColorCorrectionEffect") then
		activeGrade = existingGrade
		createdTempGrade = false
	else
		local created: ColorCorrectionEffect = create("ColorCorrectionEffect", {
			Name = "AstreiaGrade",
			Enabled = true,
			Parent = Lighting,
		})
		activeGrade = created
		createdTempGrade = true
	end
	if activeGrade then
		savedGrade = {
			Enabled = activeGrade.Enabled,
			Brightness = activeGrade.Brightness,
			Contrast = activeGrade.Contrast,
			Saturation = activeGrade.Saturation,
			TintColor = activeGrade.TintColor,
		}
	end

	-- 4. Capture & save Lighting.AstreiaDepth (exact restoration on exit)
	local existingDepth = Lighting:FindFirstChild("AstreiaDepth")
	if existingDepth and existingDepth:IsA("DepthOfFieldEffect") then
		activeDepth = existingDepth
		createdTempDepth = false
	else
		local created: DepthOfFieldEffect = create("DepthOfFieldEffect", {
			Name = "AstreiaDepth",
			Enabled = false,
			FarIntensity = 0,
			FocusDistance = 20,
			InFocusRadius = 120,
			NearIntensity = 0,
			Parent = Lighting,
		})
		activeDepth = created
		createdTempDepth = true
	end
	if activeDepth then
		savedDepth = {
			Enabled = activeDepth.Enabled,
			FarIntensity = activeDepth.FarIntensity,
			FocusDistance = activeDepth.FocusDistance,
			InFocusRadius = activeDepth.InFocusRadius,
			NearIntensity = activeDepth.NearIntensity,
		}
	end

	-- 5. Keep focus distance synced smoothly to subject while orbiting/zooming
	if focusLoopConn then
		focusLoopConn:Disconnect()
		focusLoopConn = nil
	end
	focusLoopConn = RunService.RenderStepped:Connect(function()
		if not active then
			return
		end
		local depth = activeDepth
		if depth and depth.Parent and dofAmount > 0.005 then
			depth.FocusDistance = computeSubjectFocusDistance()
		end
	end)

	-- 6. Freeze character movement so WASD/joystick does not walk out of frame
	pcall(function()
		local playerModule = localPlayer:WaitForChild("PlayerScripts"):FindFirstChild("PlayerModule")
		if playerModule then
			(require(playerModule :: ModuleScript) :: any):GetControls():Disable()
		end
	end)

	filterIndex = 1
	dofAmount = 0
	photoGui.Enabled = true
	toolbar.Visible = true
	hiddenHintLabel.Visible = false
	refreshWatermarkVisual()
	refreshFovReadout()
	applyFilter(true)
	applyDepthOfField(0)
end

local function exit()
	if not active then
		return
	end
	active = false
	controlsHidden = false
	draggingSlider = false
	hintToken += 1
	hiddenHintLabel.Visible = false
	Audio.PlayUI("Close")

	if focusLoopConn then
		focusLoopConn:Disconnect()
		focusLoopConn = nil
	end

	-- 1. Restore Lighting.AstreiaGrade exactly
	if activeGradeTween then
		activeGradeTween:Cancel()
		activeGradeTween = nil
	end
	if activeGrade then
		if createdTempGrade then
			if activeGrade.Parent then
				activeGrade:Destroy()
			end
		elseif savedGrade and activeGrade.Parent then
			activeGrade.Enabled = savedGrade.Enabled
			activeGrade.Brightness = savedGrade.Brightness
			activeGrade.Contrast = savedGrade.Contrast
			activeGrade.Saturation = savedGrade.Saturation
			activeGrade.TintColor = savedGrade.TintColor
		end
		activeGrade = nil
	end
	savedGrade = nil
	createdTempGrade = false

	-- 2. Restore Lighting.AstreiaDepth exactly
	if activeDepthTween then
		activeDepthTween:Cancel()
		activeDepthTween = nil
	end
	if activeDepth then
		if createdTempDepth then
			if activeDepth.Parent then
				activeDepth:Destroy()
			end
		elseif savedDepth and activeDepth.Parent then
			activeDepth.Enabled = savedDepth.Enabled
			activeDepth.FarIntensity = savedDepth.FarIntensity
			activeDepth.FocusDistance = savedDepth.FocusDistance
			activeDepth.InFocusRadius = savedDepth.InFocusRadius
			activeDepth.NearIntensity = savedDepth.NearIntensity
		end
		activeDepth = nil
	end
	savedDepth = nil
	createdTempDepth = false

	-- 3. Restore Camera FOV
	local camera = Workspace.CurrentCamera
	if camera then
		camera.FieldOfView = savedFov
	end

	-- 4. Restore 100% of other ScreenGuis and ProximityPrompts
	restoreAllOtherHud()
	ProximityPromptService.Enabled = savedPromptsEnabled

	-- 5. Re-enable character movement controls
	pcall(function()
		local playerModule = localPlayer:WaitForChild("PlayerScripts"):FindFirstChild("PlayerModule")
		if playerModule then
			(require(playerModule :: ModuleScript) :: any):GetControls():Enable()
		end
	end)

	photoGui.Enabled = false
	UIBus.SetFocus("Photo", false)
	UIBus.PanelStateChanged:Fire("Photo", false)
end

local function toggle()
	if active then
		exit()
	else
		enter()
	end
end

-- ============================================================================
-- Slider & Button Interactions
-- ============================================================================

local function setSliderFromScreenX(screenX: number)
	local width = sliderTrack.AbsoluteSize.X
	if width <= 0 then
		return
	end
	local t = math.clamp((screenX - sliderTrack.AbsolutePosition.X) / width, 0, 1)
	applyDepthOfField(t)
end

sliderTrackHit.InputBegan:Connect(function(input: InputObject)
	if not active then
		return
	end
	if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
		draggingSlider = true
		setSliderFromScreenX(input.Position.X)
	end
end)

UserInputService.InputChanged:Connect(function(input: InputObject)
	if not draggingSlider or not active then
		return
	end
	if input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch then
		setSliderFromScreenX(input.Position.X)
	end
end)

UserInputService.InputEnded:Connect(function(input: InputObject)
	if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
		if draggingSlider then
			draggingSlider = false
		elseif active and controlsHidden and input.UserInputType == Enum.UserInputType.Touch then
			local endPos = Vector2.new(input.Position.X, input.Position.Y)
			if (endPos - tapStartPos).Magnitude <= 20 then
				local now = os.clock()
				if now - lastTapTime <= 0.38 and (endPos - lastTapPos).Magnitude <= 60 then
					lastTapTime = 0
					Audio.PlayUI("Click")
					setControlsHidden(false)
				else
					lastTapTime = now
					lastTapPos = endPos
				end
			end
		end
	end
end)

for idx, pill in ipairs(filterButtons) do
	UIUtil.bindButton(pill.button, function()
		if filterIndex ~= idx then
			filterIndex = idx
			applyFilter(false)
		end
	end)
end

UIUtil.bindButton(fovMinusPill.button, function()
	setFov(-5)
end)

UIUtil.bindButton(fovPlusPill.button, function()
	setFov(5)
end)

UIUtil.bindButton(watermarkPill.button, function()
	watermarkEnabled = not watermarkEnabled
	refreshWatermarkVisual()
end)

UIUtil.bindButton(hidePill.button, function()
	setControlsHidden(not controlsHidden)
end)

UIUtil.bindButton(quitPill.button, function()
	exit()
end, { silent = true })

-- ============================================================================
-- Keyboard / Gamepad Shortcuts (Preserving P, F, D, Z, X, H, ButtonB)
-- ============================================================================

UserInputService.InputBegan:Connect(function(input: InputObject, processed: boolean)
	if active and controlsHidden and input.UserInputType == Enum.UserInputType.Touch then
		tapStartPos = Vector2.new(input.Position.X, input.Position.Y)
	end

	if processed or UserInputService:GetFocusedTextBox() then
		return
	end

	local key = input.KeyCode
	if key == Enum.KeyCode.P then
		toggle()
	elseif not active then
		return
	elseif key == Enum.KeyCode.F then
		Audio.PlayUI("Click")
		cycleFilter()
	elseif key == Enum.KeyCode.D then
		Audio.PlayUI("Click")
		toggleDof()
	elseif key == Enum.KeyCode.Z then
		setFov(-5)
	elseif key == Enum.KeyCode.X then
		setFov(5)
	elseif key == Enum.KeyCode.H then
		Audio.PlayUI("Click")
		setControlsHidden(not controlsHidden)
	elseif key == Enum.KeyCode.ButtonB then
		exit()
	end
end)

-- ============================================================================
-- Responsive Layout (PC + Mobile < 900px)
-- ============================================================================

local function applyResponsiveLayout()
	local camera = Workspace.CurrentCamera
	local viewport = if camera then camera.ViewportSize else Vector2.new(1280, 720)
	local compact = viewport.X < COMPACT_BREAKPOINT
	isCompact = compact

	if compact then
		toolbar.Size = UDim2.fromOffset(TOOLBAR_W_COMPACT, TOOLBAR_H_COMPACT)
		toolbar.Position = UDim2.new(0.5, 0, 1, -14)
		cameraIcon.Visible = false
		filterLayout.Padding = UDim.new(0, 4)
		actionsLayout.Padding = UDim.new(0, 4)
		sliderTrackHit.Size = UDim2.fromOffset(420, 26)
		dofValueLabel.Position = UDim2.fromOffset(576, 0)
		shortcutLegend.Visible = false
		watermarkFrame.Position = UDim2.new(1, -18, 1, -16)
		watermarkFrame.Size = UDim2.fromOffset(118, 30)
		watermarkLabel.TextSize = 19
		watermarkLabel.Size = UDim2.new(1, 0, 0, 22)
	else
		toolbar.Size = UDim2.fromOffset(TOOLBAR_W_DESKTOP, TOOLBAR_H_DESKTOP)
		toolbar.Position = UDim2.new(0.5, 0, 1, -20)
		cameraIcon.Visible = true
		filterLayout.Padding = UDim.new(0, 6)
		actionsLayout.Padding = UDim.new(0, 6)
		if isTouchOnly then
			sliderTrackHit.Size = UDim2.fromOffset(470, 26)
			dofValueLabel.Position = UDim2.fromOffset(626, 0)
			shortcutLegend.Visible = false
		else
			sliderTrackHit.Size = UDim2.fromOffset(220, 26)
			dofValueLabel.Position = UDim2.fromOffset(374, 0)
			shortcutLegend.Visible = true
		end
		watermarkFrame.Position = UDim2.new(1, -28, 1, -22)
		watermarkFrame.Size = UDim2.fromOffset(146, 36)
		watermarkLabel.TextSize = 24
		watermarkLabel.Size = UDim2.new(1, 0, 0, 28)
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
	bindCameraViewport()
end

-- ============================================================================
-- UIBus & Respawn Safety
-- ============================================================================

UIBus.TogglePanel:Connect(function(name: UIBus.PanelName)
	if name == "Photo" then
		toggle()
	end
end)

UIBus.OpenPanel:Connect(function(name: UIBus.PanelName)
	if name == "Photo" then
		enter()
	end
end)

UIBus.PanelStateChanged:Connect(function(otherName: UIBus.PanelName, isOpen: boolean)
	if isOpen and otherName ~= "Photo" and active then
		exit()
	end
end)

UIBus.CloseAllPanels:Connect(function()
	if active then
		exit()
	end
end)

localPlayer.CharacterAdded:Connect(function()
	if active then
		exit()
	end
end)

refreshWatermarkVisual()
refreshFilterButtons()
updateDofSliderUI()
