--!strict
--[[
	ASTREIA - First-Join Cinematic Intro (V6 Phase 1)
	Short 3.8 s panoramic twilight camera glide over SanctuaryIsle descending smoothly
	behind the player's character, paired with a refined champagne-gold title overlay.
	  - Runs once per player (guarded by profile.IntroSeen / LocalPlayer IntroSeen attribute).
	  - Instant 1-click / tap / Space / Escape skip (after 0.25 s anti-accidental guard).
	  - Reduced motion mode: no camera movement, gentle 1.3 s golden title fade.
	  - Bulletproof xpcall + cleanup() guarantees CameraType.Custom, UIBus focus release,
	    GUI/connection teardown, and RequestMarkIntroSeen notification.
	  - Studio replay: listens to IntroSeen attribute resets (e.g. /testv3 tutorial).
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Types = require(Shared:WaitForChild("Types"))
local Remotes = require(Shared:WaitForChild("Remotes"))

local Modules = script.Parent:WaitForChild("Modules")
local ClientState = require(Modules:WaitForChild("ClientState"))
local UIBus = require(Modules:WaitForChild("UIBus"))
local Theme = require(Modules:WaitForChild("Theme"))
local Ornate = require(Modules:WaitForChild("Ornate"))
local Settings = require(Modules:WaitForChild("Settings"))
local Audio = require(Modules:WaitForChild("Audio"))
local UIUtil = require(Modules:WaitForChild("UIUtil"))

local create = UIUtil.create
local localPlayer = Players.LocalPlayer
local playerGui = localPlayer:WaitForChild("PlayerGui")

-- ============================================================================
-- Constants & Palette
-- ============================================================================

local PROFILE_TIMEOUT_SECONDS = 12
local LOADING_TIMEOUT_SECONDS = 8
local CHARACTER_TIMEOUT_SECONDS = 10

local CAMERA_DURATION_SECONDS = 3.8
local REDUCED_DURATION_SECONDS = 1.3
local SKIP_GUARD_SECONDS = 0.25
local FADE_OUT_LEAD_SECONDS = 0.7

local START_CAMERA_OFFSET = Vector3.new(42, 34, 54)
local END_CAMERA_LOCAL_OFFSET = Vector3.new(0, 5.5, 13)
local END_LOOK_OFFSET = Vector3.new(0, 2, 0)
local CAMERA_ARC_LIFT = 2.5

local FALLBACK_SANCTUARY_CENTER = Vector3.new(0, 60, 0)

local TITLE_GOLD = Color3.fromHex("#E6C27A")
local SUBTITLE_IVORY = Color3.fromHex("#F5F0E6")
local NIGHT_SCRIM = Theme.DS.Colors.WindowBg
local STROKE_SHADOW = Theme.DS.Colors.WindowBottom
local HINT_COLOR = Theme.DS.Colors.Secondary

-- ============================================================================
-- Helpers
-- ============================================================================

local function getSanctuaryCenter(): Vector3
	local islandsById = Config.IslandsById
	if islandsById and islandsById.SanctuaryIsle then
		return islandsById.SanctuaryIsle.Center
	end
	return FALLBACK_SANCTUARY_CENTER
end

local function isIntroAlreadySeen(profile: Types.PlayerProfile?): boolean
	if localPlayer:GetAttribute("IntroSeen") == true then
		return true
	end
	if profile ~= nil and profile.IntroSeen == true then
		return true
	end
	return false
end

local function waitForLoadingGone(timeoutSeconds: number)
	local deadline = os.clock() + timeoutSeconds
	while playerGui:FindFirstChild("AstreiaLoading") ~= nil and os.clock() < deadline do
		task.wait(0.08)
	end
end

local function waitForCharacterRoot(timeoutSeconds: number): BasePart?
	local deadline = os.clock() + timeoutSeconds
	local character = localPlayer.Character
	while character == nil and os.clock() < deadline do
		task.wait(0.1)
		character = localPlayer.Character
	end
	if not character then
		return nil
	end

	local remaining = math.max(0.2, deadline - os.clock())
	local root = character:FindFirstChild("HumanoidRootPart") or character:WaitForChild("HumanoidRootPart", remaining)
	if root and root:IsA("BasePart") then
		return root
	end
	return nil
end

local function markIntroSeenOnServer()
	task.spawn(function()
		local ok, err = pcall(function()
			local remote = Remotes.GetEvent("RequestMarkIntroSeen", 5)
			remote:FireServer()
		end)
		if not ok then
			warn("[ASTREIA.FirstJoinIntro] Impossible d'envoyer RequestMarkIntroSeen:", tostring(err))
		end
	end)
end

-- ============================================================================
-- Cinematic Intro Playback
-- ============================================================================

local isPlaying = false

local function playIntro()
	if isPlaying then
		return
	end
	isPlaying = true

	local cleanedUp = false
	local focusTaken = false
	local cameraTaken = false
	local takenCamera: Camera? = nil
	local screenGui: ScreenGui? = nil
	local connections: { RBXScriptConnection } = {}
	local activeTweens: { Tween } = {}

	local function trackConn(conn: RBXScriptConnection)
		table.insert(connections, conn)
	end

	local function playTween(instance: Instance, info: TweenInfo, goals: { [string]: any }): Tween
		local tween = TweenService:Create(instance, info, goals)
		table.insert(activeTweens, tween)
		tween:Play()
		return tween
	end

	local function cleanup()
		if cleanedUp then
			return
		end
		cleanedUp = true

		for _, conn in connections do
			conn:Disconnect()
		end
		table.clear(connections)

		for _, tween in activeTweens do
			tween:Cancel()
		end
		table.clear(activeTweens)

		if cameraTaken then
			if takenCamera and takenCamera.Parent then
				takenCamera.CameraType = Enum.CameraType.Custom
			end
			local currentCam = Workspace.CurrentCamera
			if currentCam and currentCam.CameraType == Enum.CameraType.Scriptable then
				currentCam.CameraType = Enum.CameraType.Custom
			end
			cameraTaken = false
			takenCamera = nil
		end

		if focusTaken then
			UIBus.SetFocus("Intro", false)
			focusTaken = false
		end

		if screenGui then
			screenGui:Destroy()
			screenGui = nil
		end

		markIntroSeenOnServer()
		isPlaying = false
	end

	local ok, err = xpcall(function()
		local hrp = waitForCharacterRoot(CHARACTER_TIMEOUT_SECONDS)
		if not hrp then
			return
		end

		local camera = Workspace.CurrentCamera
		if not camera then
			local camDeadline = os.clock() + 3
			while not camera and os.clock() < camDeadline do
				task.wait(0.05)
				camera = Workspace.CurrentCamera
			end
		end
		if not camera then
			return
		end

		local reducedMotion = Settings.reducedMotion()

		UIBus.SetFocus("Intro", true)
		focusTaken = true

		-- Build sober champagne-gold overlay
		local gui: ScreenGui = create("ScreenGui", {
			Name = "AstreiaFirstJoinIntro",
			ResetOnSpawn = false,
			IgnoreGuiInset = true,
			DisplayOrder = 40,
			ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		})
		screenGui = gui

		-- Subtle central atmospheric band (transparent top/bottom to showcase SanctuaryIsle)
		local scrim: Frame = create("Frame", {
			Name = "Scrim",
			BackgroundColor3 = if reducedMotion then TITLE_GOLD else NIGHT_SCRIM,
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
			Size = UDim2.fromScale(1, 1),
			ZIndex = 1,
			Parent = gui,
		}, {
			create("UIGradient", {
				Rotation = 90,
				Transparency = NumberSequence.new({
					NumberSequenceKeypoint.new(0, 1),
					NumberSequenceKeypoint.new(0.32, 0.35),
					NumberSequenceKeypoint.new(0.5, 0.15),
					NumberSequenceKeypoint.new(0.68, 0.35),
					NumberSequenceKeypoint.new(1, 1),
				}),
			}),
		})

		local canvas: Frame = create("Frame", {
			Name = "Canvas",
			BackgroundTransparency = 1,
			Size = UDim2.fromScale(1, 1),
			ZIndex = 2,
			Parent = gui,
		})
		UIUtil.attachAutoScale(canvas)

		local titleGroup: CanvasGroup = create("CanvasGroup", {
			Name = "TitleGroup",
			BackgroundTransparency = 1,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.48),
			Size = UDim2.fromOffset(760, 160),
			GroupTransparency = 1,
			ZIndex = 4,
			Parent = canvas,
		})
		local titleScale: UIScale = create("UIScale", {
			Scale = if reducedMotion then 1 else 1.04,
			Parent = titleGroup,
		})

		create("TextLabel", {
			Name = "Title",
			BackgroundTransparency = 1,
			AnchorPoint = Vector2.new(0.5, 0),
			Position = UDim2.new(0.5, 0, 0, 10),
			Size = UDim2.new(1, 0, 0, 74),
			FontFace = Theme.DS.Fonts.Title,
			Text = "ASTREIA",
			TextColor3 = TITLE_GOLD,
			TextSize = 62,
			TextStrokeColor3 = STROKE_SHADOW,
			TextStrokeTransparency = 0.5,
			TextXAlignment = Enum.TextXAlignment.Center,
			TextYAlignment = Enum.TextYAlignment.Center,
			ZIndex = 5,
			Parent = titleGroup,
		})

		local goldRule = Ornate.line(titleGroup, {
			Name = "GoldRule",
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.new(0.5, 0, 0, 92),
			Size = UDim2.fromOffset(if reducedMotion then 220 else 24, 2),
			BackgroundColor3 = TITLE_GOLD,
			BackgroundTransparency = 0.15,
			ZIndex = 5,
		}, true, true)

		create("TextLabel", {
			Name = "Subtitle",
			BackgroundTransparency = 1,
			AnchorPoint = Vector2.new(0.5, 0),
			Position = UDim2.new(0.5, 0, 0, 106),
			Size = UDim2.new(1, 0, 0, 32),
			FontFace = Theme.DS.Fonts.Body,
			Text = "L'Archipel des Étoiles Filantes",
			TextColor3 = SUBTITLE_IVORY,
			TextSize = 20,
			TextStrokeColor3 = STROKE_SHADOW,
			TextStrokeTransparency = 0.55,
			TextXAlignment = Enum.TextXAlignment.Center,
			TextYAlignment = Enum.TextYAlignment.Center,
			ZIndex = 5,
			Parent = titleGroup,
		})

		local skipHint: TextLabel = create("TextLabel", {
			Name = "SkipHint",
			BackgroundTransparency = 1,
			AnchorPoint = Vector2.new(1, 1),
			Position = UDim2.new(1, -28, 1, -22),
			Size = UDim2.fromOffset(320, 24),
			FontFace = Theme.DS.Fonts.Body,
			Text = "Cliquer ou toucher pour passer",
			TextColor3 = HINT_COLOR,
			TextSize = 14,
			TextTransparency = 1,
			TextStrokeColor3 = STROKE_SHADOW,
			TextStrokeTransparency = 1,
			TextXAlignment = Enum.TextXAlignment.Right,
			TextYAlignment = Enum.TextYAlignment.Center,
			ZIndex = 6,
			Parent = canvas,
		})

		local skipButton: TextButton = create("TextButton", {
			Name = "SkipOverlayButton",
			AutoButtonColor = false,
			BackgroundTransparency = 1,
			Text = "",
			Size = UDim2.fromScale(1, 1),
			ZIndex = 20,
			Parent = gui,
		})

		gui.Parent = playerGui

		local startedAt = os.clock()
		local skipRequested = false

		local function requestSkip()
			if skipRequested then
				return
			end
			if os.clock() - startedAt < SKIP_GUARD_SECONDS then
				return
			end
			skipRequested = true
			pcall(Audio.PlayUI, "Click")
		end

		trackConn(skipButton.Activated:Connect(requestSkip))
		trackConn(UserInputService.InputBegan:Connect(function(input: InputObject, _gameProcessed: boolean)
			local keyCode = input.KeyCode
			local inputType = input.UserInputType
			if
				keyCode == Enum.KeyCode.Space
				or keyCode == Enum.KeyCode.Escape
				or inputType == Enum.UserInputType.MouseButton1
				or inputType == Enum.UserInputType.Touch
			then
				requestSkip()
			end
		end))

		if reducedMotion then
			-- Reduced motion: keep camera untouched, show a soft 1.3 s golden title fade
			playTween(scrim, TweenInfo.new(0.35, Enum.EasingStyle.Sine, Enum.EasingDirection.Out), {
				BackgroundTransparency = 0.86,
			})
			playTween(titleGroup, TweenInfo.new(0.35, Enum.EasingStyle.Sine, Enum.EasingDirection.Out), {
				GroupTransparency = 0,
			})
			playTween(skipHint, TweenInfo.new(0.35, Enum.EasingStyle.Sine, Enum.EasingDirection.Out), {
				TextTransparency = 0.35,
				TextStrokeTransparency = 0.7,
			})

			local fadeOutStarted = false
			while not skipRequested do
				local elapsed = os.clock() - startedAt
				if elapsed >= REDUCED_DURATION_SECONDS then
					break
				end
				if not fadeOutStarted and elapsed >= REDUCED_DURATION_SECONDS - 0.38 then
					fadeOutStarted = true
					local fadeInfo = TweenInfo.new(0.35, Enum.EasingStyle.Sine, Enum.EasingDirection.In)
					playTween(titleGroup, fadeInfo, { GroupTransparency = 1 })
					playTween(scrim, fadeInfo, { BackgroundTransparency = 1 })
					playTween(skipHint, fadeInfo, { TextTransparency = 1, TextStrokeTransparency = 1 })
				end
				RunService.Heartbeat:Wait()
			end
			return
		end

		-- Full cinematic 3.8 s camera swoop over SanctuaryIsle
		takenCamera = camera
		cameraTaken = true
		camera.CameraType = Enum.CameraType.Scriptable

		local sanctuaryCenter = getSanctuaryCenter()
		local startPos = sanctuaryCenter + START_CAMERA_OFFSET
		local lastHrpCFrame = hrp.CFrame
		local startLook = sanctuaryCenter:Lerp(lastHrpCFrame.Position, 0.3) + Vector3.new(0, 3.5, 0)

		-- Place camera on the opening frame immediately
		camera.CFrame = CFrame.lookAt(startPos, startLook)

		-- Reveal overlay smoothly
		playTween(scrim, TweenInfo.new(0.65, Enum.EasingStyle.Sine, Enum.EasingDirection.Out), {
			BackgroundTransparency = 0.62,
		})
		playTween(titleGroup, TweenInfo.new(0.6, Enum.EasingStyle.Quint, Enum.EasingDirection.Out), {
			GroupTransparency = 0,
		})
		playTween(titleScale, TweenInfo.new(1.1, Enum.EasingStyle.Quint, Enum.EasingDirection.Out), {
			Scale = 1,
		})
		playTween(goldRule, TweenInfo.new(0.85, Enum.EasingStyle.Quint, Enum.EasingDirection.Out), {
			Size = UDim2.fromOffset(220, 2),
		})
		playTween(skipHint, TweenInfo.new(0.55, Enum.EasingStyle.Sine, Enum.EasingDirection.Out, 0, false, 0.3), {
			TextTransparency = 0.3,
			TextStrokeTransparency = 0.65,
		})

		local finished = false
		local fadeOutStarted = false
		local renderConn: RBXScriptConnection? = nil

		renderConn = RunService.RenderStepped:Connect(function()
			if finished or cleanedUp then
				return
			end

			local elapsed = os.clock() - startedAt
			if skipRequested or elapsed >= CAMERA_DURATION_SECONDS then
				finished = true
				if renderConn then
					renderConn:Disconnect()
					renderConn = nil
				end
				return
			end

			if hrp.Parent ~= nil then
				lastHrpCFrame = hrp.CFrame
			end

			local alpha = math.clamp(elapsed / CAMERA_DURATION_SECONDS, 0, 1)
			local ease = TweenService:GetValue(alpha, Enum.EasingStyle.Quint, Enum.EasingDirection.Out)

			local endPos = (lastHrpCFrame * CFrame.new(END_CAMERA_LOCAL_OFFSET)).Position
			local endLook = lastHrpCFrame.Position + END_LOOK_OFFSET

			local arcLift = Vector3.new(0, math.sin(ease * math.pi) * CAMERA_ARC_LIFT, 0)
			local camPos = startPos:Lerp(endPos, ease) + arcLift
			local camLook = startLook:Lerp(endLook, ease)

			if Workspace.CurrentCamera == camera and (camPos - camLook).Magnitude > 0.01 then
				camera.CFrame = CFrame.lookAt(camPos, camLook)
			end

			if not fadeOutStarted and elapsed >= CAMERA_DURATION_SECONDS - FADE_OUT_LEAD_SECONDS then
				fadeOutStarted = true
				local fadeInfo = TweenInfo.new(FADE_OUT_LEAD_SECONDS - 0.08, Enum.EasingStyle.Sine, Enum.EasingDirection.In)
				playTween(titleGroup, fadeInfo, { GroupTransparency = 1 })
				playTween(scrim, fadeInfo, { BackgroundTransparency = 1 })
				playTween(skipHint, fadeInfo, { TextTransparency = 1, TextStrokeTransparency = 1 })
			end
		end)

		if renderConn then
			trackConn(renderConn)
		end

		while not finished and not skipRequested and not cleanedUp do
			RunService.Heartbeat:Wait()
		end
	end, debug.traceback)

	cleanup()

	if not ok then
		warn("[ASTREIA.FirstJoinIntro] Erreur pendant l'intro cinématique:", err)
	end
end

-- ============================================================================
-- Bootstrap & Studio Replay Hook
-- ============================================================================

ClientState.Start()

task.spawn(function()
	local profile = ClientState.WaitForProfile(PROFILE_TIMEOUT_SECONDS)
	waitForLoadingGone(LOADING_TIMEOUT_SECONDS)

	if not isIntroAlreadySeen(profile) then
		playIntro()
	end

	-- Studio-only replay when /testv3 tutorial resets IntroSeen to false
	if RunService:IsStudio() then
		localPlayer:GetAttributeChangedSignal("IntroSeen"):Connect(function()
			if localPlayer:GetAttribute("IntroSeen") == false and not isPlaying then
				task.spawn(function()
					waitForLoadingGone(LOADING_TIMEOUT_SECONDS)
					if localPlayer:GetAttribute("IntroSeen") == false and not isPlaying then
						playIntro()
					end
				end)
			end
		end)
	end
end)
