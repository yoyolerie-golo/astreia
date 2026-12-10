--!strict
--[[
	ASTREIA - CatchBar (Phase 2)
	The timing-bar minigame itself: UI + game loop, no networking.

	A comet sweeps back and forth across a bar. A glowing window drifts on the
	bar; strike (Space / click / tap / A) while the comet is inside it. Each hit
	lights one star pip; fill them all to catch. Misses cost a moon (life).
	Hitting the bright core of the window counts as "Parfait".

	Difficulty (Config CatchDifficulty 0.15 .. 0.95) drives window width, comet
	speed, window drift and number of hits. effectiveCatchBonus (net + lantern)
	widens the window and slows the comet.

	The server decides everything that matters; this only reports
	success + accuracy (0..1). It also respects the server timing window:
	  - a win before minDuration plays a "sealing" beat until minDuration passes
	    (server rejects faster completions with ERR_INVALID_DURATION);
	  - the round times out shortly before maxDuration.

		local bar = CatchBar.new({...})
		local result = bar:Run()   -- yields
		bar:Cancel()               -- from outside (death, distance, close)
]]

local ContextActionService = game:GetService("ContextActionService")
local HapticService = game:GetService("HapticService")
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local localPlayer = Players.LocalPlayer

local Theme = require(script.Parent.Theme)
local UIUtil = require(script.Parent.UIUtil)
local Audio = require(script.Parent.Audio)
local Settings = require(script.Parent.Settings)
local Ornate = require(script.Parent.Ornate)
local Icons = require(script.Parent.Icons)

local create = UIUtil.create
local Colors = Theme.Colors
local O = Ornate.Colors

local NIGHT_BG = Color3.fromHex("#0D152B")
local GOLD_CHAMPAGNE = Color3.fromHex("#E6C27A")
local GOLD_LIGHT = Color3.fromHex("#F5E6C4")

local STRIKE_ACTION = "AstreiaCatchStrike"
local CANCEL_ACTION = "AstreiaCatchCancel"
local STRIKE_COOLDOWN = 0.2
local INTRO_SECONDS = 0.7
local TIMEOUT_MARGIN = 0.45 -- finish before the server's maxDuration
local SEAL_MIN_SECONDS = 0.7 -- the "sealing" beat always lasts at least this
local SEAL_SAFETY = 0.12 -- extra margin over minDuration
local MISS_ACCURACY_PENALTY = 0.12
local PERFECT_CORE_RATIO = 0.35
local COMPACT_BREAKPOINT = 900

local PANEL_SIZE_DESKTOP = Vector2.new(600, 186)
local TRACK_SIZE_DESKTOP = Vector2.new(532, 40)
local PANEL_COMPACT_MAX_W = 500 -- strictly <= 520 px on compact screens (< 900)
local PANEL_COMPACT_MIN_W = 380
local PANEL_COMPACT_H = 186
local TRACK_COMPACT_H = 42
local TRAIL_LENGTH = 5

export type Outcome = "Success" | "Fail" | "Timeout" | "Cancelled"

export type Result = {
	outcome: Outcome,
	accuracy: number,
	hits: number,
	perfects: number,
	misses: number,
}

export type Params = {
	parent: GuiObject,
	starName: string,
	rarityName: string,
	rarityColor: Color3,
	starColor: Color3,
	starSecondaryColor: Color3,
	difficulty: number,
	catchBonus: number,
	serverStartTime: number,
	minDuration: number,
	maxDuration: number,
	now: () -> number,
	-- V2 tool stats from CatchSessionData (optional for V1 servers)
	timingZoneBonus: number?,
	catchSpeedMultiplier: number?,
	toolLabel: string?,
}

local function lerp(a: number, b: number, t: number): number
	return a + (b - a) * t
end

local CatchBar = {}
CatchBar.__index = CatchBar

export type CatchBar = typeof(setmetatable(
	{} :: {
		_params: Params,
		_root: Frame,
		_done: boolean,
		_outcome: Outcome?,
		_thread: thread?,
		_connections: { RBXScriptConnection },
		_cameraConn: RBXScriptConnection?,
		_currentCameraConn: RBXScriptConnection?,
		_hapticEffect: Instance?,
		_hapticToken: number,
		_ui: { [string]: any },
		_tuning: { [string]: number },
		_state: { [string]: any },
	},
	CatchBar
))

function CatchBar.new(params: Params): CatchBar
	local d = math.clamp(params.difficulty, 0, 1)
	local bonus = math.clamp(params.catchBonus, 0, 0.8)

	-- V2: the server sends the exact tool stats. timingZoneBonus widens the
	-- target window; catchSpeedMultiplier fills the catch faster (fewer hits).
	-- V1 fallback: derive both from effectiveCatchBonus.
	local zoneBonus = if params.timingZoneBonus ~= nil then math.clamp(params.timingZoneBonus, 0, 0.6) else bonus * 0.8
	local speedMult = if params.catchSpeedMultiplier ~= nil then math.clamp(params.catchSpeedMultiplier, 0.5, 2.5) else 1
	local baseHits = 3 + math.floor(d * 3 + 0.5)

	local tuning = {
		zoneWidth = math.min(0.45, lerp(0.30, 0.10, d) * (1 + zoneBonus)),
		cursorSpeed = lerp(0.65, 1.55, d) * (1 - bonus * 0.25), -- sweeps / second
		driftAmplitude = lerp(0.02, 0.22, d),
		driftFrequency = lerp(0.25, 0.9, d),
		requiredHits = math.max(2, math.ceil(baseHits / speedMult - 0.001)),
		lives = if bonus >= 0.3 then 4 else 3,
		shrinkPerHit = 0.93,
	}

	local self = setmetatable({
		_params = params,
		_root = (nil :: any) :: Frame,
		_done = false,
		_outcome = nil,
		_thread = nil,
		_connections = {},
		_cameraConn = nil,
		_currentCameraConn = nil,
		_hapticEffect = nil,
		_hapticToken = 0,
		_ui = {},
		_tuning = tuning,
		_state = {
			phase = "Intro",
			cursor = 0,
			cursorPhase = math.random(), -- start somewhere random
			zoneCenter = 0.5,
			zoneBase = 0.5,
			zoneWidth = tuning.zoneWidth,
			driftTime = math.random() * 10,
			hits = 0,
			perfects = 0,
			misses = 0,
			lives = tuning.lives,
			precisionSum = 0,
			lastStrike = 0,
			perfectStreak = 0,
			trail = {},
		},
	}, CatchBar)

	self:_build()
	return self
end

-- ============================================================================
-- UI construction
-- ============================================================================

function CatchBar._build(self: CatchBar)
	local p = self._params
	local t = self._tuning
	local ui = self._ui

	local root: Frame = create("Frame", {
		Name = "CatchMinigame",
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
		ZIndex = 40,
		Parent = p.parent,
	})
	self._root = root

	-- Soft vignette so the bar reads over any sky.
	ui.vignette = create("Frame", {
		Name = "Vignette",
		BackgroundColor3 = Colors.Shadow,
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
		ZIndex = 40,
		Parent = root,
	}, {
		create("UIGradient", {
			Rotation = 90,
			Transparency = NumberSequence.new({
				NumberSequenceKeypoint.new(0, 1),
				NumberSequenceKeypoint.new(0.55, 1),
				NumberSequenceKeypoint.new(1, 0.35),
			}),
		}),
	})

	-- Full-screen transparent tap zone behind the Cancel button so mobile/tablet
	-- players can tap anywhere comfortably without interfering with Cancel.
	local touchTapZone: TextButton = create("TextButton", {
		Name = "TouchTapZone",
		BackgroundTransparency = 1,
		Text = "",
		AutoButtonColor = false,
		Size = UDim2.fromScale(1, 1),
		ZIndex = 41,
		Parent = root,
	})
	ui.touchTapZone = touchTapZone

	-- Ornate chrome (same kit as Modules/Panel): night-blue glass, double gold border, corner stars.
	local wrapper: Frame = create("Frame", {
		Name = "Panel",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -110),
		Size = UDim2.fromOffset(PANEL_SIZE_DESKTOP.X, PANEL_SIZE_DESKTOP.Y),
		ZIndex = 42,
		Parent = root,
	})
	local face = Ornate.frame({ Name = "Face", Size = UDim2.fromScale(1, 1), ZIndex = 42, Parent = wrapper })
	ui.wrapper = wrapper
	ui.face = face
	ui.panelScale = create("UIScale", { Scale = 0.85, Parent = wrapper })
	ui.panelStroke = face:FindFirstChildOfClass("UIStroke")

	-- Header: star name (serif, rarity colour) + rarity chip
	ui.title = UIUtil.label({
		Name = "StarName",
		Text = p.starName,
		FontFace = Ornate.Fonts.Title,
		TextSize = 27,
		TextColor3 = Color3.new(1, 1, 1),
		Position = UDim2.fromOffset(36, 14),
		Size = UDim2.new(1, -220, 0, 32),
		TextTruncate = Enum.TextTruncate.AtEnd,
		ZIndex = 44,
		Parent = face,
	})
	create("UIGradient", {
		Color = ColorSequence.new(p.rarityColor:Lerp(Color3.new(1, 1, 1), 0.5), p.rarityColor),
		Rotation = 90,
		Parent = ui.title,
	})
	create("UIStroke", {
		Color = O.NightDeep,
		Thickness = 1.5,
		Transparency = 0.4,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Contextual,
		Parent = ui.title,
	})
	create("TextLabel", {
		Name = "RarityChip",
		BackgroundColor3 = p.rarityColor,
		BackgroundTransparency = 0.78,
		AutomaticSize = Enum.AutomaticSize.X,
		Position = UDim2.fromOffset(36, 48),
		Size = UDim2.fromOffset(0, 20),
		FontFace = Theme.Fonts.BodyBold,
		Text = UIUtil.upperFrench(p.rarityName),
		TextColor3 = p.rarityColor,
		TextSize = 12,
		ZIndex = 44,
		Parent = face,
	}, { UIUtil.corner(UDim.new(1, 0)), UIUtil.padding(0, 8), UIUtil.stroke(p.rarityColor, 0.4) })

	-- Lives (moons), top-right with generous clearance from the 44x44 Cancel button
	local livesRow = create("Frame", {
		Name = "Lives",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -56, 0, 16),
		Size = UDim2.fromOffset(120, 18),
		ZIndex = 44,
		Parent = face,
	}, {
		create("UIListLayout", {
			FillDirection = Enum.FillDirection.Horizontal,
			HorizontalAlignment = Enum.HorizontalAlignment.Right,
			Padding = UDim.new(0, 6),
			SortOrder = Enum.SortOrder.LayoutOrder,
		}),
	})
	ui.lives = {}
	for i = 1, t.lives do
		local moon = Icons.new(livesRow, "Life", {
			Name = "Moon" .. i,
			Size = UDim2.fromOffset(18, 18),
			LayoutOrder = i,
			ZIndex = 45,
		})
		table.insert(ui.lives, moon)
	end

	-- Close / Cancel button (also: Q / Backspace): >= 44x44 touch target clearly separated at top-right corner
	local close: TextButton = Ornate.closeButton(face, 52)
	close.Size = UDim2.fromOffset(44, 44)
	close.Position = UDim2.new(1, -8, 0, 8)
	close.TextSize = 18
	ui.close = close
	UIUtil.bindButton(close, function()
		self:Cancel()
	end)

	-- Track
	local track: Frame = create("Frame", {
		Name = "Track",
		BackgroundColor3 = O.NightDeep,
		BackgroundTransparency = 0.1,
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 76),
		Size = UDim2.fromOffset(TRACK_SIZE_DESKTOP.X, TRACK_SIZE_DESKTOP.Y),
		ClipsDescendants = true,
		ZIndex = 42,
		Parent = face,
	}, { UIUtil.corner(UDim.new(0, 12)), create("UIStroke", { Color = O.GoldDeep, Thickness = 1, Transparency = 0.3 }) })
	ui.track = track
	ui.trackBase = track.Position

	-- Faint star-dust texture: dots along the track
	for i = 1, 26 do
		create("Frame", {
			BackgroundColor3 = Colors.Ink,
			BackgroundTransparency = 0.82 + math.random() * 0.12,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(i / 27, 0.2 + math.random() * 0.6),
			Size = UDim2.fromOffset(2, 2),
			ZIndex = 42,
			Parent = track,
		}, { UIUtil.corner(UDim.new(1, 0)) })
	end

	-- Target window ("la lueur"): glows in the rarity colour with a bright rim
	local zone: Frame = create("Frame", {
		Name = "Zone",
		BackgroundColor3 = p.rarityColor,
		BackgroundTransparency = 0.15,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(t.zoneWidth, 1),
		ZIndex = 43,
		Parent = track,
	}, {
		UIUtil.corner(UDim.new(0, 10)),
		create("UIGradient", {
			Transparency = NumberSequence.new({
				NumberSequenceKeypoint.new(0, 0.55),
				NumberSequenceKeypoint.new(0.5, 0.05),
				NumberSequenceKeypoint.new(1, 0.55),
			}),
		}),
	})
	ui.zone = zone
	local zoneRimBaseColor = p.rarityColor:Lerp(Color3.new(1, 1, 1), 0.35)
	ui.zoneRimBaseColor = zoneRimBaseColor
	ui.zoneRim = create("UIStroke", {
		Color = zoneRimBaseColor,
		Thickness = Theme.STROKE,
		Transparency = 0.05,
		Parent = zone,
	})

	-- Subtle champagne-gold sheen flashed across the track on Perfect strikes
	ui.perfectGlow = create("Frame", {
		Name = "PerfectGoldGlow",
		BackgroundColor3 = GOLD_CHAMPAGNE,
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
		Active = false,
		ZIndex = 48,
		Parent = track,
	}, {
		UIUtil.corner(UDim.new(0, 12)),
		create("UIGradient", {
			Color = ColorSequence.new({
				ColorSequenceKeypoint.new(0, GOLD_CHAMPAGNE),
				ColorSequenceKeypoint.new(0.5, GOLD_LIGHT),
				ColorSequenceKeypoint.new(1, GOLD_CHAMPAGNE),
			}),
			Transparency = NumberSequence.new({
				NumberSequenceKeypoint.new(0, 0.45),
				NumberSequenceKeypoint.new(0.5, 0),
				NumberSequenceKeypoint.new(1, 0.45),
			}),
		}),
	})

	ui.core = create("Frame", {
		Name = "PerfectCore",
		BackgroundColor3 = Color3.new(1, 1, 1),
		BackgroundTransparency = 0.2,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(PERFECT_CORE_RATIO, 0.7),
		ZIndex = 44,
		Parent = zone,
	}, {
		UIUtil.corner(UDim.new(0, 8)),
		create("UIGradient", {
			Color = ColorSequence.new(Color3.new(1, 1, 1), p.rarityColor:Lerp(Color3.new(1, 1, 1), 0.45)),
			Rotation = 90,
		}),
	})

	-- Comet: stardust wake, then a soft glow + short streak that point behind the head
	ui.trail = {}
	for i = 1, TRAIL_LENGTH do
		table.insert(
			ui.trail,
			create("Frame", {
				Name = "Trail" .. i,
				BackgroundColor3 = p.starSecondaryColor,
				BackgroundTransparency = 0.3 + i * 0.12,
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = UDim2.fromScale(0, 0.5),
				Size = UDim2.fromOffset(5 - i * 0.6, 5 - i * 0.6),
				ZIndex = 45,
				Parent = track,
			}, { UIUtil.corner(UDim.new(1, 0)) })
		)
	end
	ui.cometTail = create("Frame", {
		Name = "CometTail",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0, 0.5),
		Size = UDim2.fromOffset(84, 30),
		ZIndex = 45,
		Parent = track,
	}, {
		create("Frame", {
			Name = "Glow",
			BackgroundColor3 = p.starColor,
			BackgroundTransparency = 0.6,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.fromOffset(30, 30),
			ZIndex = 45,
		}, { UIUtil.corner(UDim.new(1, 0)) }),
		create("Frame", {
			Name = "Streak",
			BackgroundColor3 = Color3.new(1, 1, 1),
			AnchorPoint = Vector2.new(1, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.fromOffset(42, 8),
			ZIndex = 45,
		}, {
			UIUtil.corner(UDim.new(1, 0)),
			create("UIGradient", {
				Color = ColorSequence.new(p.starColor, Color3.new(1, 1, 1)),
				Transparency = NumberSequence.new(1, 0.1),
			}),
		}),
	})
	ui.cursor = create("Frame", {
		Name = "Comet",
		BackgroundColor3 = Color3.new(1, 1, 1),
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0, 0.5),
		Size = UDim2.fromOffset(14, 14),
		ZIndex = 46,
		Parent = track,
	}, {
		UIUtil.corner(UDim.new(1, 0)),
		create("UIStroke", { Color = p.starColor, Thickness = Theme.STROKE, Transparency = 0.2 }),
	})

	-- Feedback text ("Parfait !", "Raté")
	ui.feedback = UIUtil.label({
		Name = "Feedback",
		Text = "",
		FontFace = Ornate.Fonts.Title,
		TextSize = 26,
		TextColor3 = Colors.Ink,
		TextStrokeColor3 = Colors.Shadow,
		TextStrokeTransparency = 0.4,
		TextTransparency = 1,
		TextXAlignment = Enum.TextXAlignment.Center,
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 0, -6),
		Size = UDim2.fromOffset(300, 34),
		ZIndex = 50,
		Parent = wrapper,
	})
	ui.feedbackScale = create("UIScale", { Parent = ui.feedback })

	-- Progress pips (stars)
	local pips = create("Frame", {
		Name = "Pips",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 130),
		Size = UDim2.fromOffset(TRACK_SIZE_DESKTOP.X, 18),
		ZIndex = 43,
		Parent = face,
	}, {
		create("UIListLayout", {
			FillDirection = Enum.FillDirection.Horizontal,
			HorizontalAlignment = Enum.HorizontalAlignment.Center,
			Padding = UDim.new(0, 10),
			SortOrder = Enum.SortOrder.LayoutOrder,
		}),
	})
	ui.pipsRow = pips
	ui.pips = {}
	for i = 1, t.requiredHits do
		local pip = create("Frame", {
			Name = "Pip" .. i,
			BackgroundColor3 = O.NightSoft,
			BackgroundTransparency = 0.1,
			Size = UDim2.fromOffset(14, 14),
			Rotation = 45,
			LayoutOrder = i,
			ZIndex = 44,
			Parent = pips,
		}, { UIUtil.corner(UDim.new(0, 3)), create("UIStroke", { Color = O.GoldDeep, Thickness = 1, Transparency = 0.2 }) })
		create("UIScale", { Parent = pip })
		table.insert(ui.pips, pip)
	end

	-- Hint ("lueur" tinted like the glowing window)
	local isTouch = UserInputService.TouchEnabled
	local touchOnly = isTouch and not UserInputService.KeyboardEnabled
	local gamepad = UserInputService.GamepadEnabled and not UserInputService.KeyboardEnabled
	local lueur = string.format('<font color="#%s">lueur</font>', p.rarityColor:Lerp(Color3.new(1, 1, 1), 0.2):ToHex())
	ui.hint = UIUtil.label({
		Name = "Hint",
		Text = if touchOnly
			then "Touche quand la comète traverse la " .. lueur
			elseif gamepad then "Appuie sur A quand la comète traverse la " .. lueur
			else "Espace ou clic quand la comète traverse la " .. lueur,
		RichText = true,
		FontFace = Theme.Fonts.Body,
		TextSize = 15,
		TextColor3 = O.Ink,
		TextXAlignment = Enum.TextXAlignment.Center,
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -14),
		Size = UDim2.new(1, -64, 0, 20),
		ZIndex = 43,
		Parent = face,
	})

	-- Active tool stats (V2), top-right under the moons (champagne gold palette)
	if p.toolLabel then
		ui.toolLabel = UIUtil.label({
			Name = "Tool",
			Text = p.toolLabel,
			FontFace = Theme.DS.Fonts.BodyBold,
			TextSize = 11,
			TextColor3 = GOLD_CHAMPAGNE,
			TextTruncate = Enum.TextTruncate.AtEnd,
			TextXAlignment = Enum.TextXAlignment.Right,
			AnchorPoint = Vector2.new(1, 0),
			Position = UDim2.new(1, -32, 0, 48),
			Size = UDim2.new(0.52, 0, 0, 16),
			ZIndex = 43,
			Parent = face,
		})
	end

	-- Time remaining: thin rail under the track (shrinks from both ends)
	local timerRail = create("Frame", {
		Name = "TimerRail",
		BackgroundColor3 = O.NightDeep,
		BackgroundTransparency = 0.2,
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 76 + TRACK_SIZE_DESKTOP.Y + 5),
		Size = UDim2.fromOffset(TRACK_SIZE_DESKTOP.X - 24, 3),
		ZIndex = 43,
		Parent = face,
	}, { UIUtil.corner(UDim.new(1, 0)) })
	ui.timerRail = timerRail
	ui.timer = create("Frame", {
		Name = "Timer",
		BackgroundColor3 = p.rarityColor,
		BackgroundTransparency = 0.1,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(1, 1),
		ZIndex = 44,
		Parent = timerRail,
	}, { UIUtil.corner(UDim.new(1, 0)) })

	-- Sealing overlay (shown after the last hit)
	ui.seal = UIUtil.label({
		Name = "Seal",
		Text = "La constellation se referme...",
		FontFace = Ornate.Fonts.Title,
		TextSize = 22,
		TextColor3 = p.starSecondaryColor,
		TextTransparency = 1,
		TextXAlignment = Enum.TextXAlignment.Center,
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 76),
		Size = UDim2.fromOffset(TRACK_SIZE_DESKTOP.X, TRACK_SIZE_DESKTOP.Y),
		ZIndex = 47,
		Parent = face,
	})

	-- Discreet champagne-gold mobile/tablet tap invitation beneath the panel (non-blocking)
	local touchPrompt: Frame = create("Frame", {
		Name = "TouchTapPrompt",
		BackgroundColor3 = NIGHT_BG,
		BackgroundTransparency = 0.28,
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 1, 14),
		AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromOffset(0, 30),
		Visible = isTouch,
		Active = false,
		ZIndex = 44,
		Parent = wrapper,
	}, {
		create("UICorner", { CornerRadius = UDim.new(1, 0) }),
		create("UIStroke", {
			Name = "PromptStroke",
			Color = GOLD_CHAMPAGNE,
			Thickness = 1.2,
			Transparency = 0.4,
			ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		}),
		create("UIPadding", {
			PaddingLeft = UDim.new(0, 16),
			PaddingRight = UDim.new(0, 16),
		}),
	})
	local touchPromptLabel: TextLabel = create("TextLabel", {
		Name = "PromptText",
		BackgroundTransparency = 1,
		AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromOffset(0, 30),
		FontFace = Theme.DS.Fonts.BodyBold,
		Text = "TOUCHER N'IMPORTE OÙ POUR CAPTURER",
		TextColor3 = GOLD_CHAMPAGNE,
		TextSize = 12,
		TextXAlignment = Enum.TextXAlignment.Center,
		Active = false,
		ZIndex = 45,
		Parent = touchPrompt,
	})
	ui.touchPrompt = touchPrompt
	ui.touchPromptLabel = touchPromptLabel
	ui.touchPromptStroke = touchPrompt:FindFirstChild("PromptStroke")

	if isTouch and not Settings.reducedMotion() then
		ui.touchPromptTween = UIUtil.tween(
			touchPromptLabel,
			TweenInfo.new(1.4, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true),
			{ TextTransparency = 0.35 }
		)
	end

	self:_applyLayout()
end

function CatchBar._applyLayout(self: CatchBar)
	local ui = self._ui
	local wrapper = ui.wrapper :: Frame?
	if not wrapper or not wrapper.Parent then
		return
	end

	local camera = Workspace.CurrentCamera
	local viewport = if camera then camera.ViewportSize else Vector2.new(1280, 720)
	local isTouch = UserInputService.TouchEnabled
	local isCompact = viewport.X < COMPACT_BREAKPOINT

	local scaleObj = self._params.parent:FindFirstChildOfClass("UIScale")
	local scale = if scaleObj and scaleObj.Scale > 0.01 then scaleObj.Scale else 1
	local virtualW = viewport.X / scale

	local panelW: number
	local panelH: number
	local trackW: number
	local trackH: number
	if isCompact then
		panelW = math.clamp(math.floor(virtualW - 44), PANEL_COMPACT_MIN_W, PANEL_COMPACT_MAX_W)
		panelH = PANEL_COMPACT_H
		trackW = panelW - 56
		trackH = TRACK_COMPACT_H
	else
		panelW = PANEL_SIZE_DESKTOP.X
		panelH = PANEL_SIZE_DESKTOP.Y
		trackW = TRACK_SIZE_DESKTOP.X
		trackH = TRACK_SIZE_DESKTOP.Y
	end

	wrapper.Size = UDim2.fromOffset(panelW, panelH)
	if isTouch or isCompact then
		-- Elevated comfortably above bottom-left joystick & bottom-right jump button,
		-- leaving a wide unobstructed thumb tap zone below the panel.
		wrapper.AnchorPoint = Vector2.new(0.5, 1)
		wrapper.Position = UDim2.new(0.5, 0, 0.64, 0)
	else
		wrapper.AnchorPoint = Vector2.new(0.5, 1)
		wrapper.Position = UDim2.new(0.5, 0, 1, -110)
	end

	local track = ui.track :: Frame
	track.Size = UDim2.fromOffset(trackW, trackH)
	ui.trackBase = track.Position

	local timerRail = ui.timerRail :: Frame
	timerRail.Position = UDim2.new(0.5, 0, 0, 76 + trackH + 5)
	timerRail.Size = UDim2.fromOffset(trackW - 24, 3)

	local pipsRow = ui.pipsRow :: Frame
	pipsRow.Position = UDim2.new(0.5, 0, 0, 76 + trackH + 14)
	pipsRow.Size = UDim2.fromOffset(trackW, 18)

	local seal = ui.seal :: TextLabel
	seal.Size = UDim2.fromOffset(trackW, trackH)

	local title = ui.title :: TextLabel
	title.TextSize = if isCompact then 23 else 27
	title.Size = UDim2.new(1, if isCompact then -190 else -220, 0, 32)

	local hint = ui.hint :: TextLabel
	hint.TextSize = if isCompact then 14 else 15

	if ui.touchPrompt then
		(ui.touchPrompt :: Frame).Visible = isTouch and self._state.phase ~= "Sealing" and not self._done
	end
end

-- ============================================================================
-- Feedback helpers
-- ============================================================================

local function spawnTapRipple(root: Frame, screenPos: Vector2)
	if not root.Parent then
		return
	end
	local rootSize = root.AbsoluteSize
	if rootSize.X <= 0 or rootSize.Y <= 0 then
		return
	end
	local relX = (screenPos.X - root.AbsolutePosition.X) / rootSize.X
	local relY = (screenPos.Y - root.AbsolutePosition.Y) / rootSize.Y

	local reduced = Settings.reducedMotion()
	local startSize = if reduced then 48 else 22
	local ring: Frame = create("Frame", {
		Name = "TapRipple",
		BackgroundColor3 = GOLD_LIGHT,
		BackgroundTransparency = if reduced then 0.82 else 0.78,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(relX, relY),
		Size = UDim2.fromOffset(startSize, startSize),
		Active = false,
		ZIndex = 49,
		Parent = root,
	}, {
		create("UICorner", { CornerRadius = UDim.new(1, 0) }),
	})
	local ringStroke: UIStroke = create("UIStroke", {
		Color = GOLD_CHAMPAGNE,
		Thickness = if reduced then 2 else 2.5,
		Transparency = 0.08,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		Parent = ring,
	})

	local duration = if reduced then 0.18 else 0.24
	local tweenInfo = TweenInfo.new(duration, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
	local expandGoal: { [string]: any } = if reduced
		then { BackgroundTransparency = 1 }
		else { Size = UDim2.fromOffset(124, 124), BackgroundTransparency = 1 }
	local expandTween = UIUtil.tween(ring, tweenInfo, expandGoal)
	UIUtil.tween(ringStroke, tweenInfo, {
		Transparency = 1,
		Thickness = 0.8,
	})
	expandTween.Completed:Once(function()
		if ring.Parent then
			ring:Destroy()
		end
	end)
	task.delay(duration + 0.08, function()
		if ring.Parent then
			ring:Destroy()
		end
	end)
end

function CatchBar._flashFeedback(self: CatchBar, text: string, color: Color3, strokeColor: Color3?)
	local ui = self._ui
	ui.feedback.Text = text
	ui.feedback.TextColor3 = color
	ui.feedback.TextStrokeColor3 = strokeColor or Colors.Shadow
	ui.feedback.TextTransparency = 0
	ui.feedback.TextStrokeTransparency = 0.4
	ui.feedbackScale.Scale = 1.35
	UIUtil.tween(ui.feedbackScale, Theme.Motion.Pop, { Scale = 1 })
	local token = {}
	ui.feedbackToken = token
	task.delay(0.55, function()
		if ui.feedbackToken == token and ui.feedback.Parent then
			UIUtil.tween(ui.feedback, TweenInfo.new(0.35), { TextTransparency = 1, TextStrokeTransparency = 1 })
		end
	end)
end

function CatchBar._shakeTrack(self: CatchBar)
	local ui = self._ui
	task.spawn(function()
		for _, x in { 7, -6, 4, -2, 0 } do
			if not ui.track.Parent then
				return
			end
			UIUtil.tween(ui.track, TweenInfo.new(0.04), { Position = ui.trackBase + UDim2.fromOffset(x, 0) }).Completed:Wait()
		end
	end)
end

function CatchBar._relocateZone(self: CatchBar)
	local s = self._state
	local half = s.zoneWidth / 2
	-- Jump far enough that the player has to re-read the bar.
	local newBase: number
	local attempts = 0
	repeat
		attempts += 1
		newBase = half + math.random() * (1 - 2 * half)
	until math.abs(newBase - s.zoneBase) > 0.18 or attempts >= 8
	s.zoneBase = newBase
end

function CatchBar._stopHaptics(self: CatchBar)
	self._hapticToken += 1
	pcall(function()
		local pad = Enum.UserInputType.Gamepad1
		local motor = Enum.VibrationMotor.Small
		if HapticService:IsVibrationSupported(pad) and HapticService:IsMotorSupported(pad, motor) then
			HapticService:SetMotor(pad, motor, 0)
		end
	end)
	local effect = self._hapticEffect
	self._hapticEffect = nil
	if effect then
		pcall(function()
			(effect :: any):Stop()
		end)
		pcall(function()
			effect:Destroy()
		end)
	end
end

-- Safe haptic pulse via HapticEffect (Roblox mobile) + HapticService (gamepad/motor).
function CatchBar._triggerHaptic(self: CatchBar, kind: "Hit" | "Perfect" | "Miss")
	if self._done or Settings.reducedMotion() then
		return
	end

	local strength = if kind == "Perfect" then 0.65 elseif kind == "Miss" then 0.85 else 0.35
	local duration = if kind == "Perfect" then 0.07 elseif kind == "Miss" then 0.11 else 0.04

	-- 1. Mobile-native HapticEffect when available in the current Roblox runtime.
	pcall(function()
		local effect: any = self._hapticEffect
		if not effect or not effect.Parent then
			if self._root and self._root.Parent then
				effect = Instance.new("HapticEffect")
				effect.Parent = self._root
				self._hapticEffect = effect
			end
		end
		if effect then
			effect.Looped = false
			local hapticTypes: any = (Enum :: any).HapticEffectType
			if hapticTypes then
				if kind == "Perfect" and hapticTypes.GameplayCollision then
					effect.Type = hapticTypes.GameplayCollision
				elseif kind == "Miss" and hapticTypes.UINotification then
					effect.Type = hapticTypes.UINotification
				elseif hapticTypes.UIClick then
					effect.Type = hapticTypes.UIClick
				end
			end
			effect:Play()
		end
	end)

	-- 2. HapticService motor impulse (checked with IsVibrationSupported + IsMotorSupported).
	self._hapticToken += 1
	local token = self._hapticToken
	task.spawn(function()
		local pad = Enum.UserInputType.Gamepad1
		local motor = Enum.VibrationMotor.Small
		local started = false
		pcall(function()
			if HapticService:IsVibrationSupported(pad) and HapticService:IsMotorSupported(pad, motor) then
				HapticService:SetMotor(pad, motor, strength)
				started = true
			end
		end)
		if not started then
			return
		end
		task.wait(duration)
		if self._hapticToken == token and not self._done then
			pcall(function()
				if HapticService:IsVibrationSupported(pad) and HapticService:IsMotorSupported(pad, motor) then
					HapticService:SetMotor(pad, motor, 0)
				end
			end)
		end
	end)
end

-- ============================================================================
-- Strike logic
-- ============================================================================

function CatchBar._strike(self: CatchBar)
	local s = self._state
	if s.phase ~= "Play" then
		return
	end
	local now = os.clock()
	if now - s.lastStrike < STRIKE_COOLDOWN then
		return
	end
	s.lastStrike = now

	local ui = self._ui
	local t = self._tuning
	local half = s.zoneWidth / 2
	local distance = math.abs(s.cursor - s.zoneCenter)

	if distance <= half then
		local normalized = distance / half
		local precision = 1 - normalized * normalized
		local perfect = normalized <= PERFECT_CORE_RATIO
		s.hits += 1
		s.precisionSum += if perfect then 1 else precision
		if perfect then
			s.perfects += 1
			s.perfectStreak += 1
		else
			s.perfectStreak = 0
		end

		local pip = ui.pips[s.hits]
		if pip then
			pip.BackgroundColor3 = if perfect then Colors.StardustGlow else self._params.starColor
			pip.BackgroundTransparency = 0
			local pipScale = pip:FindFirstChildOfClass("UIScale")
			if pipScale then
				pipScale.Scale = 1.8
				UIUtil.tween(pipScale, Theme.Motion.Pop, { Scale = 1 })
			end
		end

		ui.zone.BackgroundTransparency = 0
		UIUtil.tween(ui.zone, TweenInfo.new(0.3), { BackgroundTransparency = 0.15 })
		ui.panelScale.Scale = 1.03
		UIUtil.tween(ui.panelScale, Theme.Motion.Pop, { Scale = 1 })

		-- Comet turns gold while a perfect streak is running.
		local cometStroke = ui.cursor:FindFirstChildOfClass("UIStroke")
		if cometStroke then
			cometStroke.Color = if s.perfectStreak >= 2 then Colors.Stardust else self._params.starColor
			cometStroke.Thickness = if s.perfectStreak >= 2 then Theme.STROKE + 1 else Theme.STROKE
		end
		self:_triggerHaptic(if perfect then "Perfect" else "Hit")

		if perfect then
			local streakAttr = if localPlayer then localPlayer:GetAttribute("PerfectCatchStreak") else nil
			local globalStreak = if type(streakAttr) == "number" and streakAttr > 0 then math.floor(streakAttr) else 0
			local reduced = Settings.reducedMotion()

			self:_flashFeedback(
				if s.perfectStreak >= 2 then string.format("Parfait x%d !", s.perfectStreak) else "Parfait !",
				if globalStreak > 0 then GOLD_LIGHT else Colors.StardustGlow,
				if globalStreak > 0 then GOLD_CHAMPAGNE else Colors.Shadow
			)

			-- Subtle champagne-gold (#E6C27A) glow pulse on Perfect strikes
			if ui.perfectGlow then
				ui.perfectGlow.BackgroundTransparency = if reduced
					then 0.84
					elseif globalStreak > 0 then 0.62
					else 0.72
				UIUtil.tween(
					ui.perfectGlow,
					TweenInfo.new(0.34, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
					{ BackgroundTransparency = 1 }
				)
			end
			if ui.zoneRim then
				ui.zoneRim.Color = GOLD_CHAMPAGNE
				UIUtil.tween(
					ui.zoneRim,
					TweenInfo.new(0.35, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
					{ Color = ui.zoneRimBaseColor }
				)
			end
			if ui.panelStroke then
				ui.panelStroke.Color = if globalStreak > 0 then GOLD_LIGHT else GOLD_CHAMPAGNE
				UIUtil.tween(
					ui.panelStroke,
					TweenInfo.new(0.4, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
					{ Color = O.Gold }
				)
			end

			local perfectPitch = if globalStreak > 0
				then math.clamp(1.0 + math.min(globalStreak, 10) * 0.035 + math.min(s.perfectStreak - 1, 3) * 0.02, 1.0, 1.35)
				else math.clamp(1.0 + (s.hits - 1) * 0.04 + math.min(s.perfectStreak - 1, 3) * 0.03, 1.0, 1.25)
			Audio.PlayUI("CatchPerfect", perfectPitch)
		else
			self:_flashFeedback(if precision > 0.6 then "Joli !" else "Touché", self._params.starSecondaryColor)
			Audio.PlayUI("CatchHit", 1 + s.hits * 0.06)
		end

		if s.hits >= t.requiredHits then
			self:_beginSeal()
			return
		end

		s.zoneWidth = math.max(0.06, s.zoneWidth * t.shrinkPerHit)
		self:_relocateZone()
	else
		s.misses += 1
		s.perfectStreak = 0
		self:_triggerHaptic("Miss")
		local missStroke = ui.cursor:FindFirstChildOfClass("UIStroke")
		if missStroke then
			missStroke.Color = self._params.starColor
			missStroke.Thickness = Theme.STROKE
		end
		s.lives -= 1
		local moon = ui.lives[#ui.lives - (t.lives - s.lives) + 1]
		if moon then
			UIUtil.tween(moon, TweenInfo.new(0.3), { ImageTransparency = 0.85 })
		end
		self:_flashFeedback("Raté", Colors.Danger)
		self:_shakeTrack()
		Audio.PlayUI("CatchMiss")
		if ui.panelStroke then
			ui.panelStroke.Color = Colors.Danger
			UIUtil.tween(ui.panelStroke, TweenInfo.new(0.5), { Color = O.Gold })
		end

		if s.lives <= 0 then
			self:_finish("Fail")
		end
	end
end

function CatchBar._beginSeal(self: CatchBar)
	local s = self._state
	local ui = self._ui
	local p = self._params
	s.phase = "Sealing"

	local elapsed = p.now() - p.serverStartTime
	local wait = math.max(SEAL_MIN_SECONDS, p.minDuration + SEAL_SAFETY - elapsed)
	s.sealEndsAt = os.clock() + wait

	Audio.PlayUI("CatchSeal")
	UIUtil.tween(ui.zone, TweenInfo.new(0.4), { BackgroundTransparency = 1 })
	UIUtil.tween(ui.zoneRim, TweenInfo.new(0.4), { Transparency = 1 })
	UIUtil.tween(ui.core, TweenInfo.new(0.4), { BackgroundTransparency = 1 })
	UIUtil.tween(ui.cursor, TweenInfo.new(0.3), { BackgroundTransparency = 1 })
	local headStroke = ui.cursor:FindFirstChildOfClass("UIStroke")
	if headStroke then
		UIUtil.tween(headStroke, TweenInfo.new(0.3), { Transparency = 1 })
	end
	ui.cometTail.Visible = false
	for _, ghost in ui.trail do
		ghost.Visible = false
	end
	UIUtil.tween(ui.seal, TweenInfo.new(0.4), { TextTransparency = 0 })
	UIUtil.tween(ui.hint, TweenInfo.new(0.3), { TextTransparency = 1 })
	if ui.touchPromptTween then
		(ui.touchPromptTween :: Tween):Cancel()
		ui.touchPromptTween = nil
	end
	if ui.touchPrompt and (ui.touchPrompt :: Frame).Visible then
		UIUtil.tween(ui.touchPrompt, TweenInfo.new(0.25), { BackgroundTransparency = 1 })
		if ui.touchPromptLabel then
			UIUtil.tween(ui.touchPromptLabel, TweenInfo.new(0.25), { TextTransparency = 1 })
		end
		if ui.touchPromptStroke then
			UIUtil.tween(ui.touchPromptStroke, TweenInfo.new(0.25), { Transparency = 1 })
		end
	end

	-- Pips pulse in sequence while sealing.
	task.spawn(function()
		while s.phase == "Sealing" and ui.track.Parent do
			for _, pip in ui.pips do
				if s.phase ~= "Sealing" then
					break
				end
				local pipScale = pip:FindFirstChildOfClass("UIScale")
				if pipScale then
					pipScale.Scale = 1.4
					UIUtil.tween(pipScale, Theme.Motion.Normal, { Scale = 1 })
				end
				task.wait(0.09)
			end
		end
	end)
end

-- ============================================================================
-- Lifecycle
-- ============================================================================

function CatchBar._accuracy(self: CatchBar): number
	local s = self._state
	if s.hits <= 0 then
		return 0
	end
	local value = (s.precisionSum / s.hits) * math.max(0, 1 - MISS_ACCURACY_PENALTY * s.misses)
	if value ~= value then -- NaN guard
		return 0
	end
	return math.clamp(value, 0, 1)
end

function CatchBar._finish(self: CatchBar, outcome: Outcome)
	if self._done then
		return
	end
	self._done = true
	self._outcome = outcome
	self._state.phase = "Done"

	self:_stopHaptics()
	if self._ui.touchPromptTween then
		(self._ui.touchPromptTween :: Tween):Cancel()
		self._ui.touchPromptTween = nil
	end
	if self._ui.touchTapZone then
		local tapZone = self._ui.touchTapZone :: TextButton
		tapZone.Active = false
		tapZone.Visible = false
	end

	if self._cameraConn then
		self._cameraConn:Disconnect()
		self._cameraConn = nil
	end
	if self._currentCameraConn then
		self._currentCameraConn:Disconnect()
		self._currentCameraConn = nil
	end

	for _, conn in self._connections do
		conn:Disconnect()
	end
	table.clear(self._connections)
	ContextActionService:UnbindAction(STRIKE_ACTION)
	ContextActionService:UnbindAction(CANCEL_ACTION)

	if self._thread then
		local thread = self._thread
		self._thread = nil
		task.spawn(thread)
	end
end

function CatchBar._step(self: CatchBar, dt: number)
	local s = self._state
	local t = self._tuning
	local ui = self._ui
	local p = self._params

	if s.phase == "Done" then
		return
	end

	-- Comet: triangle wave 0 -> 1 -> 0, eased slightly at the edges.
	if s.phase == "Play" or s.phase == "Intro" then
		local speed = if s.phase == "Intro" then t.cursorSpeed * 0.5 else t.cursorSpeed
		s.cursorPhase = (s.cursorPhase + dt * speed) % 2
		local tri = 1 - math.abs(s.cursorPhase - 1)
		s.cursor = tri * 0.94 + 0.03

		-- Zone: base position + gentle two-sine drift, kept inside the track.
		s.driftTime += dt
		local half = s.zoneWidth / 2
		local drift = math.sin(s.driftTime * t.driftFrequency * math.pi * 2) * t.driftAmplitude
			+ math.sin(s.driftTime * t.driftFrequency * 3.7) * t.driftAmplitude * 0.35
		local target = math.clamp(s.zoneBase + drift, half, 1 - half)
		-- Smooth follow (also animates relocations).
		s.zoneCenter += (target - s.zoneCenter) * math.min(1, dt * 9)

		ui.zone.Position = UDim2.fromScale(s.zoneCenter, 0.5)
		ui.zone.Size = UDim2.fromScale(s.zoneWidth, 1)
		ui.cursor.Position = UDim2.fromScale(s.cursor, 0.5)
		-- Tail streak points away from the direction of travel.
		ui.cometTail.Position = ui.cursor.Position
		ui.cometTail.Rotation = if s.cursorPhase < 1 then 0 else 180

		-- Trail follows previous comet positions.
		table.insert(s.trail, 1, s.cursor)
		if #s.trail > TRAIL_LENGTH * 2 then
			table.remove(s.trail)
		end
		for i, ghost in ui.trail do
			local pos = s.trail[i * 2]
			if pos then
				ghost.Position = UDim2.fromScale(pos, 0.5)
			end
		end

		-- The comet glows when inside the window.
		local inside = math.abs(s.cursor - s.zoneCenter) <= half
		local headSize = if inside then 18 else 14
		ui.cursor.Size = UDim2.fromOffset(headSize, headSize)
	end

	-- Time limit, measured on the server clock.
	local deadline = p.serverStartTime + p.maxDuration - TIMEOUT_MARGIN
	local remaining = deadline - p.now()
	local total = math.max(0.1, p.maxDuration - TIMEOUT_MARGIN)
	ui.timer.Size = UDim2.fromScale(math.clamp(remaining / total, 0, 1), 1)
	if remaining <= 3 then
		ui.timer.BackgroundColor3 = Colors.Danger
	end

	if s.phase == "Play" and remaining <= 0 then
		self:_finish("Timeout")
	elseif s.phase == "Sealing" and os.clock() >= (s.sealEndsAt :: number) then
		self:_finish("Success")
	end
end

function CatchBar.Run(self: CatchBar): Result
	local ui = self._ui
	local s = self._state

	-- Cancelled before it even opened (death, star gone): bind nothing.
	if self._done then
		return {
			outcome = self._outcome or "Cancelled",
			accuracy = 0,
			hits = 0,
			perfects = 0,
			misses = 0,
		}
	end

	-- Open animation
	Audio.PlayUI("CatchOpen")
	UIUtil.tween(ui.panelScale, Theme.Motion.Pop, { Scale = 1 })
	UIUtil.tween(ui.vignette, Theme.Motion.Normal, { BackgroundTransparency = 0 })

	-- Dynamic responsive re-layout on screen resize / rotation
	local function bindCameraViewport()
		if self._cameraConn then
			self._cameraConn:Disconnect()
			self._cameraConn = nil
		end
		local cam = Workspace.CurrentCamera
		if cam then
			self._cameraConn = cam:GetPropertyChangedSignal("ViewportSize"):Connect(function()
				self:_applyLayout()
			end)
		end
		self:_applyLayout()
	end
	self._currentCameraConn = Workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(bindCameraViewport)
	bindCameraViewport()

	-- Full-screen / lower TouchTapZone: triggers strike + immediate golden tap ripple
	-- while strictly respecting the Cancel button's hit area.
	local touchTapZone = ui.touchTapZone :: TextButton
	local closeBtn = ui.close :: TextButton
	table.insert(
		self._connections,
		touchTapZone.InputBegan:Connect(function(input: InputObject)
			if self._done then
				return
			end
			if input.UserInputType ~= Enum.UserInputType.Touch and input.UserInputType ~= Enum.UserInputType.MouseButton1 then
				return
			end
			local pos = Vector2.new(input.Position.X, input.Position.Y)
			-- Extra hit-rect guard around Cancel button so rapid taps never interfere with Cancel.
			if closeBtn and closeBtn.Parent then
				local cPos = closeBtn.AbsolutePosition
				local cSize = closeBtn.AbsoluteSize
				local pad = 4
				if
					pos.X >= cPos.X - pad
					and pos.X <= cPos.X + cSize.X + pad
					and pos.Y >= cPos.Y - pad
					and pos.Y <= cPos.Y + cSize.Y + pad
				then
					return
				end
			end
			if s.phase == "Play" then
				spawnTapRipple(self._root, pos)
				self:_strike()
			end
		end)
	)

	-- Keyboard & gamepad strike (pointer/touch handled cleanly by TouchTapZone above)
	ContextActionService:BindActionAtPriority(STRIKE_ACTION, function(_, inputState)
		if inputState == Enum.UserInputState.Begin then
			self:_strike()
			return Enum.ContextActionResult.Sink
		end
		return Enum.ContextActionResult.Pass
	end, false, Enum.ContextActionPriority.High.Value + 50, Enum.KeyCode.Space, Enum.KeyCode.ButtonA, Enum.KeyCode.ButtonR2)

	ContextActionService:BindActionAtPriority(CANCEL_ACTION, function(_, inputState)
		if inputState == Enum.UserInputState.Begin then
			self:Cancel()
			return Enum.ContextActionResult.Sink
		end
		return Enum.ContextActionResult.Pass
	end, false, Enum.ContextActionPriority.High.Value + 50, Enum.KeyCode.Q, Enum.KeyCode.Backspace, Enum.KeyCode.ButtonB)

	table.insert(
		self._connections,
		RunService.RenderStepped:Connect(function(dt)
			self:_step(dt)
		end)
	)

	task.delay(INTRO_SECONDS, function()
		if s.phase == "Intro" then
			s.phase = "Play"
		end
	end)

	if not self._done then
		self._thread = coroutine.running()
		coroutine.yield()
	end

	return {
		outcome = self._outcome or "Cancelled",
		accuracy = self:_accuracy(),
		hits = s.hits,
		perfects = s.perfects,
		misses = s.misses,
	}
end

function CatchBar.Cancel(self: CatchBar)
	self:_finish("Cancelled")
end

-- Fades the panel out and destroys it. `celebrate` = small upward lift.
function CatchBar.Destroy(self: CatchBar, celebrate: boolean?)
	self:_finish("Cancelled")
	self:_stopHaptics()
	if self._ui.touchPromptTween then
		(self._ui.touchPromptTween :: Tween):Cancel()
		self._ui.touchPromptTween = nil
	end
	if self._ui.touchTapZone then
		local tapZone = self._ui.touchTapZone :: TextButton
		tapZone.Active = false
		tapZone.Visible = false
	end
	local ui = self._ui
	local root = self._root
	if not root or not root.Parent then
		return
	end
	UIUtil.tween(ui.vignette, Theme.Motion.Normal, { BackgroundTransparency = 1 })
	UIUtil.tween(ui.panelScale, TweenInfo.new(0.25, Enum.EasingStyle.Back, Enum.EasingDirection.In), { Scale = 0.7 })
	if celebrate then
		UIUtil.tween(ui.wrapper, TweenInfo.new(0.25), { Position = ui.wrapper.Position - UDim2.fromOffset(0, 30) })
	end
	task.delay(0.28, function()
		root:Destroy()
	end)
end

return CatchBar
