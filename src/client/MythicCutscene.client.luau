--!strict
--[[
	ASTREIA - Mythic cutscene (V3 Phase 1)

	Trigger: GlobalAnnouncement kind "MythicDrop" (NetworkContract G5).
	  - If the drop is YOURS: a full cinematic (~8 s), played once any gacha
	    reveal / catch screen is closed:
	      1. The sky opens: a golden/turquoise light column descends onto the
	         Observatory's Gacha altar while the camera sweeps around it.
	      2. The camera glides to you: a constellation lights up star by star
	         above your head, a ribbon of light spirals around you.
	      3. "MYTHIQUE ÉVEILLÉE" golden banner + star name, camera pulls back,
	         control returns.
	  - If it is SOMEONE ELSE's: no camera takeover, just the light column and
	    the constellation above that player (visible to everyone nearby).
	"Réduire les animations": no camera moves, shorter, no shake.

	Studio test: type /announce in chat (StudioDevCommands sends a Mythic
	announcement for you), or press Ctrl+Shift+M in Studio.
]]

local Debris = game:GetService("Debris")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config")) :: any
local Remotes = require(Shared:WaitForChild("Remotes"))

local Modules = script.Parent:WaitForChild("Modules")
local Theme = require(Modules:WaitForChild("Theme"))
local UIUtil = require(Modules:WaitForChild("UIUtil"))
local UIBus = require(Modules:WaitForChild("UIBus"))
local Audio = require(Modules:WaitForChild("Audio"))
local Settings = require(Modules:WaitForChild("Settings"))

local create = UIUtil.create
local localPlayer = Players.LocalPlayer
local playerGui = localPlayer:WaitForChild("PlayerGui")

local GOLD = Color3.fromRGB(255, 214, 130)
local GOLD_DEEP = Color3.fromRGB(230, 170, 70)
local TEAL = Color3.fromRGB(110, 240, 225)
local VIOLET = Color3.fromRGB(190, 150, 255)
local SERIF = Font.fromEnum(Enum.Font.Garamond)
local SERIF_BOLD = Font.new(SERIF.Family, Enum.FontWeight.Bold)

-- Celestial wolf constellation (unit coordinates, x right, y up) + its lines.
local CONSTELLATION: { Vector2 } = {
	Vector2.new(-1.05, 0.55), -- 1 snout
	Vector2.new(-0.72, 0.78), -- 2 brow
	Vector2.new(-0.55, 1.05), -- 3 ear
	Vector2.new(-0.38, 0.62), -- 4 neck
	Vector2.new(0.05, 0.5), -- 5 back
	Vector2.new(0.5, 0.55), -- 6 hip
	Vector2.new(0.95, 0.85), -- 7 tail tip
	Vector2.new(0.75, 0.62), -- 8 tail
	Vector2.new(0.55, 0.05), -- 9 hind knee
	Vector2.new(0.7, -0.45), -- 10 hind paw
	Vector2.new(-0.3, 0.1), -- 11 chest
	Vector2.new(-0.45, -0.45), -- 12 fore paw
}
local LINES: { { number } } = {
	{ 1, 2 }, { 2, 3 }, { 2, 4 }, { 4, 5 }, { 5, 6 }, { 6, 8 }, { 8, 7 },
	{ 6, 9 }, { 9, 10 }, { 4, 11 }, { 11, 12 }, { 1, 11 },
}

local fxFolder = create("Folder", { Name = "AstreiaMythicFX", Parent = Workspace })

-- ============================================================================
-- Helpers
-- ============================================================================

local function part(props: { [string]: any }): Part
	local base: { [string]: any } = {
		Anchored = true,
		CanCollide = false,
		CanQuery = false,
		CanTouch = false,
		CastShadow = false,
		Material = Enum.Material.Neon,
		Parent = fxFolder,
	}
	for k, v in props do
		base[k] = v
	end
	return create("Part", base)
end

local function tween(instance: Instance, seconds: number, goals: { [string]: any }, style: Enum.EasingStyle?, direction: Enum.EasingDirection?): Tween
	local t = TweenService:Create(instance, TweenInfo.new(seconds, style or Enum.EasingStyle.Sine, direction or Enum.EasingDirection.InOut), goals)
	t:Play()
	return t
end

local function playSound(id: string, volume: number, pitch: number)
	local sound = create("Sound", { SoundId = id, Volume = volume, PlaybackSpeed = pitch, Parent = Workspace })
	sound:Play()
	Debris:AddItem(sound, 8)
end

-- Crystalline "awakening" chime: the configured stinger, or a rising arpeggio
-- built from the UI ping if no stinger asset is set yet.
local function chime()
	local ok, SoundIds = pcall(require, Modules:WaitForChild("SoundIds"))
	local stinger = ok and (SoundIds :: any).Stingers and (SoundIds :: any).Stingers.MythicAwaken
	if type(stinger) == "string" and stinger ~= "" then
		playSound(stinger, 1, 1)
		return
	end
	task.spawn(function()
		for i, pitch in { 1.0, 1.26, 1.5, 2.0, 2.52 } do
			playSound("rbxasset://sounds/electronicpingshort.wav", 0.35 + i * 0.08, pitch)
			task.wait(0.11)
		end
	end)
end

local function findAltarPosition(): Vector3?
	local islands = Workspace:FindFirstChild("FloatingIslands")
	if not islands then
		return nil
	end
	for _, d in islands:GetDescendants() do
		if d:IsA("Model") and d:GetAttribute("AstreiaRole") == "GachaAltar" then
			return d:GetPivot().Position
		end
	end
	local sanctuary = Config.IslandsById and Config.IslandsById.SanctuaryIsle
	return if sanctuary then sanctuary.Center + Vector3.new(0, 4, 0) else nil
end

-- ============================================================================
-- World FX: light column from the sky
-- ============================================================================

local function lightColumn(ground: Vector3, duration: number, calm: boolean)
	local height = 420
	local width = 2.8
	local outer = part({
		Name = "MythicColumn",
		Shape = Enum.PartType.Cylinder,
		Color = GOLD,
		Transparency = 0.72,
		Size = Vector3.new(1, width, width),
		CFrame = CFrame.new(ground + Vector3.new(0, height, 0)) * CFrame.Angles(0, 0, math.rad(90)),
	})
	local inner = part({
		Name = "MythicCore",
		Shape = Enum.PartType.Cylinder,
		Color = GOLD_DEEP,
		Transparency = 0.55,
		Size = Vector3.new(1, 0.85, 0.85),
		CFrame = outer.CFrame,
	})
	create("PointLight", { Color = GOLD, Brightness = 1.5, Range = 16, Parent = inner })

	-- Descend: the column grows from the sky down to the ground.
	local descend = if calm then 0.4 else 1.1
	for _, p in { outer, inner } do
		tween(p, descend, {
			Size = Vector3.new(height, p.Size.Y, p.Size.Z),
			CFrame = CFrame.new(ground + Vector3.new(0, height / 2, 0)) * CFrame.Angles(0, 0, math.rad(90)),
		}, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
	end

	-- Impact: ground ring + rising sparks
	task.delay(descend, function()
		local base = part({
			Name = "MythicImpact",
			Transparency = 1,
			Size = Vector3.new(8, 1, 8),
			CFrame = CFrame.new(ground),
		})
		local sparks = create("ParticleEmitter", {
			Color = ColorSequence.new(GOLD, TEAL),
			LightEmission = 1,
			LightInfluence = 0,
			Size = NumberSequence.new(0.5, 0),
			Transparency = NumberSequence.new(0, 1),
			Lifetime = NumberRange.new(1.5, 3),
			Rate = 60,
			Speed = NumberRange.new(4, 10),
			SpreadAngle = Vector2.new(25, 25),
			EmissionDirection = Enum.NormalId.Top,
			Acceleration = Vector3.new(0, 4, 0),
			Parent = base,
		})
		sparks:Emit(80)
		local ring = part({
			Name = "MythicRing",
			Shape = Enum.PartType.Cylinder,
			Color = GOLD,
			Transparency = 0.2,
			Size = Vector3.new(0.2, 4, 4),
			CFrame = CFrame.new(ground + Vector3.new(0, 0.3, 0)) * CFrame.Angles(0, 0, math.rad(90)),
		})
		tween(ring, 1.4, { Size = Vector3.new(0.2, 60, 60), Transparency = 1 }, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
		Debris:AddItem(ring, 1.5)
		task.delay(duration - descend, function()
			sparks.Enabled = false
		end)
		Debris:AddItem(base, duration + 3)
	end)

	-- Breathing, then fade out
	task.spawn(function()
		local stop = os.clock() + duration
		while os.clock() < stop and outer.Parent do
			local s = 1 + math.sin(os.clock() * 4) * 0.08
			outer.Size = Vector3.new(outer.Size.X, width * s, width * s)
			RunService.Heartbeat:Wait()
		end
		tween(outer, 1.2, { Transparency = 1 })
		tween(inner, 1.2, { Transparency = 1 })
		Debris:AddItem(outer, 1.3)
		Debris:AddItem(inner, 1.3)
	end)
end

-- ============================================================================
-- World FX: constellation above a player + spiral ribbon
-- ============================================================================

local function constellation(center: Vector3, facing: Vector3, scale: number, linger: number)
	-- Plane faces `facing` (toward the camera), stars light up one by one.
	local flat = Vector3.new(facing.X, 0, facing.Z)
	local frame = CFrame.lookAt(center, center + (if flat.Magnitude > 0.01 then flat.Unit else Vector3.new(0, 0, 1)))
	local points: { Part } = {}
	for i, uv in CONSTELLATION do
		local pos = (frame * CFrame.new(uv.X * scale, uv.Y * scale, 0)).Position
		local star = part({
			Name = "ConstellationStar",
			Shape = Enum.PartType.Ball,
			Color = if i % 4 == 0 then VIOLET elseif i % 2 == 0 then TEAL else GOLD,
			Transparency = 1,
			Size = Vector3.one * 0.2,
			CFrame = CFrame.new(pos),
		})
		points[i] = star
		task.delay(0.12 * i, function()
			star.Transparency = 0
			tween(star, 0.35, { Size = Vector3.one * (if i == 1 then 1.6 else 1.05) }, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
			if i % 3 == 1 then
				create("PointLight", { Color = star.Color, Brightness = 2, Range = 10, Parent = star })
			end
		end)
	end
	-- Lines appear once both ends are lit
	for k, pair in LINES do
		local a, b = points[pair[1]], points[pair[2]]
		local delay = 0.12 * math.max(pair[1], pair[2]) + 0.1
		task.delay(delay, function()
			local mid = (a.Position + b.Position) / 2
			local length = (a.Position - b.Position).Magnitude
			local line = part({
				Name = "ConstellationLine",
				Color = if k % 2 == 0 then TEAL else GOLD,
				Transparency = 1,
				Size = Vector3.new(0.12, 0.12, length),
				CFrame = CFrame.lookAt(mid, b.Position),
			})
			tween(line, 0.4, { Transparency = 0.35 })
			Debris:AddItem(line, linger + 1.5)
			task.delay(linger, function()
				tween(line, 1.2, { Transparency = 1 })
			end)
		end)
	end
	-- Sparkle dust drifting from the constellation
	local dust = part({ Name = "ConstellationDust", Transparency = 1, Size = Vector3.new(scale * 2.2, scale * 1.6, 1), CFrame = frame })
	local emitter = create("ParticleEmitter", {
		Color = ColorSequence.new(GOLD, TEAL),
		LightEmission = 1,
		LightInfluence = 0,
		Size = NumberSequence.new(0.25, 0),
		Transparency = NumberSequence.new(0.1, 1),
		Lifetime = NumberRange.new(1.5, 3),
		Rate = 35,
		Speed = NumberRange.new(0.3, 1.2),
		SpreadAngle = Vector2.new(180, 180),
		Parent = dust,
	})
	task.delay(linger, function()
		emitter.Enabled = false
		for _, star in points do
			tween(star, 1.2, { Transparency = 1, Size = Vector3.one * 0.2 })
		end
	end)
	for _, star in points do
		Debris:AddItem(star, linger + 1.5)
	end
	Debris:AddItem(dust, linger + 3.5)
end

local function spiral(root: BasePart, duration: number)
	local anchor = part({ Name = "SpiralAnchor", Transparency = 1, Size = Vector3.one * 0.2, CFrame = root.CFrame })
	type Ribbon = { a0: Attachment, a1: Attachment, phase: number, color: Color3 }
	local ribbons: { Ribbon } = {}
	for i, color in { GOLD, TEAL, VIOLET } do
		local a0 = create("Attachment", { Parent = anchor })
		local a1 = create("Attachment", { Parent = anchor })
		create("Trail", {
			Attachment0 = a0,
			Attachment1 = a1,
			Color = ColorSequence.new(color, Color3.new(1, 1, 1)),
			LightEmission = 1,
			LightInfluence = 0,
			Lifetime = 0.7,
			Transparency = NumberSequence.new(0.1, 1),
			WidthScale = NumberSequence.new(1, 0),
			FaceCamera = true,
			Parent = anchor,
		})
		create("ParticleEmitter", {
			Color = ColorSequence.new(color),
			LightEmission = 1,
			LightInfluence = 0,
			Size = NumberSequence.new(0.2, 0),
			Lifetime = NumberRange.new(0.5, 0.9),
			Rate = 25,
			Speed = NumberRange.new(0),
			Parent = a0,
		})
		table.insert(ribbons, { a0 = a0, a1 = a1, phase = (i - 1) * math.pi * 2 / 3, color = color })
	end
	local start = os.clock()
	local conn: RBXScriptConnection
	conn = RunService.RenderStepped:Connect(function()
		local t = os.clock() - start
		if t > duration or not root.Parent then
			conn:Disconnect()
			Debris:AddItem(anchor, 1)
			return
		end
		anchor.CFrame = CFrame.new(root.Position)
		for _, r in ribbons do
			-- Rising helix that widens, then tightens
			local p = (t / duration)
			local height = -2.5 + ((t * 1.6) % 6)
			local radius = 2.2 + math.sin(p * math.pi) * 1.4
			local angle = t * 5 + r.phase
			local pos = Vector3.new(math.cos(angle) * radius, height, math.sin(angle) * radius)
			r.a0.Position = pos
			r.a1.Position = pos + Vector3.new(0, 0.35, 0)
		end
	end)
end

-- ============================================================================
-- UI: "MYTHIQUE ÉVEILLÉE" banner
-- ============================================================================

local function banner(gui: ScreenGui, title: string, subtitle: string, accent: Color3, holdSeconds: number)
	-- Cinematic letterbox bars
	local bars = {}
	for _, top in { true, false } do
		local bar = create("Frame", {
			BackgroundColor3 = Color3.new(0, 0, 0),
			BackgroundTransparency = 0.05,
			BorderSizePixel = 0,
			AnchorPoint = Vector2.new(0, if top then 1 else 0),
			Position = UDim2.fromScale(0, if top then 0 else 1),
			Size = UDim2.fromScale(1, 0.1),
			ZIndex = 1,
			Parent = gui,
		})
		table.insert(bars, bar)
		tween(bar, 0.6, { Position = UDim2.fromScale(0, if top then 0.1 else 0.9) }, Enum.EasingStyle.Quint, Enum.EasingDirection.Out)
	end

	local canvas = create("Frame", { BackgroundTransparency = 1, ZIndex = 2, Parent = gui })
	UIUtil.attachAutoScale(canvas)

	local holder = create("Frame", {
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 96),
		Size = UDim2.fromOffset(900, 150),
		ZIndex = 3,
		Parent = canvas,
	})
	-- Dark ribbon with gold rules
	local ribbon = create("Frame", {
		BackgroundColor3 = Color3.fromRGB(16, 12, 34),
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 14),
		Size = UDim2.new(0.86, 0, 0, 124),
		ZIndex = 3,
		Parent = holder,
	}, {
		create("UIGradient", {
			Transparency = NumberSequence.new({
				NumberSequenceKeypoint.new(0, 1),
				NumberSequenceKeypoint.new(0.15, 0.08),
				NumberSequenceKeypoint.new(0.85, 0.08),
				NumberSequenceKeypoint.new(1, 1),
			}),
		}),
	})
	local rules = {}
	for _, y in { 0, 1 } do
		table.insert(
			rules,
			create("Frame", {
				BackgroundColor3 = GOLD,
				BorderSizePixel = 0,
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = UDim2.new(0.5, 0, y, 0),
				Size = UDim2.new(0, 0, 0, 2),
				ZIndex = 4,
				Parent = ribbon,
			}, {
				create("UIGradient", {
					Transparency = NumberSequence.new({
						NumberSequenceKeypoint.new(0, 1),
						NumberSequenceKeypoint.new(0.5, 0),
						NumberSequenceKeypoint.new(1, 1),
					}),
				}),
			})
		)
	end
	-- Ornament stars at both ends of the rules
	local ornaments = {}
	for _, x in { 0.1, 0.5, 0.9 } do
		local star = create("Frame", {
			BackgroundColor3 = GOLD,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.new(x, 0, 0, 14),
			Size = UDim2.fromOffset(0, 0),
			Rotation = 45,
			ZIndex = 5,
			Parent = holder,
		})
		table.insert(ornaments, star)
	end

	local titleLabel = create("TextLabel", {
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 22),
		Size = UDim2.new(1, 0, 0, 72),
		FontFace = SERIF_BOLD,
		Text = title,
		TextColor3 = Color3.new(1, 1, 1),
		TextSize = 64,
		TextTransparency = 1,
		TextStrokeColor3 = Color3.fromRGB(70, 40, 10),
		TextStrokeTransparency = 1,
		ZIndex = 6,
		Parent = holder,
	}, {
		create("UIGradient", {
			Color = ColorSequence.new({
				ColorSequenceKeypoint.new(0, Color3.fromRGB(255, 240, 200)),
				ColorSequenceKeypoint.new(0.5, GOLD),
				ColorSequenceKeypoint.new(1, GOLD_DEEP),
			}),
			Rotation = 90,
		}),
	})
	local subtitleLabel = create("TextLabel", {
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 91),
		Size = UDim2.new(0.8, 0, 0, 40),
		FontFace = Theme.Fonts.BodyBold,
		Text = subtitle,
		TextColor3 = accent:Lerp(Color3.new(1, 1, 1), 0.8),
		TextSize = 34,
		TextTransparency = 1,
		TextStrokeColor3 = Theme.Colors.Shadow,
		TextStrokeTransparency = 1,
		ZIndex = 6,
		Parent = holder,
	})
	local s = create("UIScale", { Scale = 1.25, Parent = holder })

	-- Reveal
	tween(ribbon, 0.5, { BackgroundTransparency = 0 })
	for _, rule in rules do
		tween(rule, 0.8, { Size = UDim2.new(1, 0, 0, 2) }, Enum.EasingStyle.Quint, Enum.EasingDirection.Out)
	end
	for i, star in ornaments do
		task.delay(0.15 * i, function()
			if not gui.Parent then
				return
			end
			tween(star, 0.4, { Size = UDim2.fromOffset(if i == 2 then 16 else 10, if i == 2 then 16 else 10) }, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
		end)
	end
	tween(s, 0.9, { Scale = 1 }, Enum.EasingStyle.Quint, Enum.EasingDirection.Out)
	tween(titleLabel, 0.7, { TextTransparency = 0, TextStrokeTransparency = 0.4 })
	task.delay(0.4, function()
		if not gui.Parent then
			return
		end
		tween(subtitleLabel, 0.7, { TextTransparency = 0, TextStrokeTransparency = 0.25 })
	end)
	-- Gentle shimmer on the title
	local shimmer = titleLabel:FindFirstChildOfClass("UIGradient") :: UIGradient
	task.spawn(function()
		local t0 = os.clock()
		while gui.Parent do
			shimmer.Offset = Vector2.new(0, math.sin((os.clock() - t0) * 2) * 0.15)
			RunService.RenderStepped:Wait()
		end
	end)

	task.delay(holdSeconds, function()
		if not gui.Parent then
			return
		end
		tween(titleLabel, 0.8, { TextTransparency = 1, TextStrokeTransparency = 1 })
		tween(subtitleLabel, 0.8, { TextTransparency = 1, TextStrokeTransparency = 1 })
		tween(ribbon, 0.8, { BackgroundTransparency = 1 })
		for _, rule in rules do
			tween(rule, 0.8, { BackgroundTransparency = 1 })
		end
		for _, star in ornaments do
			tween(star, 0.6, { BackgroundTransparency = 1 })
		end
		for i, bar in bars do
			tween(bar, 0.7, { Position = UDim2.fromScale(0, if i == 1 then 0 else 1) }, Enum.EasingStyle.Quint, Enum.EasingDirection.In)
		end
	end)
end

-- ============================================================================
-- Camera helpers
-- ============================================================================

local function setControls(enabled: boolean)
	pcall(function()
		local playerModule = localPlayer:WaitForChild("PlayerScripts"):FindFirstChild("PlayerModule")
		if playerModule then
			local controls = (require(playerModule :: ModuleScript) :: any):GetControls()
			if enabled then
				controls:Enable()
			else
				controls:Disable()
			end
		end
	end)
end

local function cameraTo(camera: Camera, cf: CFrame, seconds: number, fov: number?)
	local goals: { [string]: any } = { CFrame = cf }
	if fov then
		goals.FieldOfView = fov
	end
	local t = TweenService:Create(camera, TweenInfo.new(seconds, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut), goals)
	t:Play()
	return t
end

-- ============================================================================
-- Cutscenes
-- ============================================================================

local playing = false

local function starText(payload: any): string
	local star = payload.starId and Config.StarsById[payload.starId]
	local mutation = payload.mutationId and Config.MutationsById[payload.mutationId]
	local name = if star then star.DisplayName else "Étoile mythique"
	if mutation then
		name ..= " • " .. mutation.DisplayName
	end
	return name
end

-- Someone else's mythic: world spectacle only.
local function playForOther(payload: any)
	local player = payload.userId and Players:GetPlayerByUserId(payload.userId)
	local character = player and player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not root then
		return
	end
	local calm = Settings.reducedMotion()
	lightColumn(root.Position - Vector3.new(0, 3, 0), if calm then 3 else 6, calm)
	local camera = Workspace.CurrentCamera
	local facing = if camera then (camera.CFrame.Position - root.Position) else Vector3.new(0, 0, 1)
	task.delay(if calm then 0.4 else 1.1, function()
		constellation(root.Position + Vector3.new(0, 16, 0), facing, 7, 6)
	end)
end

-- Your own mythic: full cinematic.
local function playForMe(payload: any)
	if playing then
		return
	end
	playing = true

	-- Let the gacha reveal / catch screen finish first.
	local waitUntil = os.clock() + 30
	while UIBus.IsFocused() and os.clock() < waitUntil do
		task.wait(0.2)
	end

	local character = localPlayer.Character
	local root = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
	local camera = Workspace.CurrentCamera
	if not root or not camera then
		playing = false
		return
	end
	local savedType = camera.CameraType
	local savedCFrame = camera.CFrame
	local savedFov = camera.FieldOfView
	local savedEnabled: { [ScreenGui]: boolean } = {}
	local enabledConnections: { RBXScriptConnection } = {}
	local guiAdded: RBXScriptConnection?
	local bannerGui: ScreenGui?
	local cameraTween: Tween?
	local controlsDisabled = false
	local cameraTaken = false

	local function hideHud(child: Instance)
		if
			not child:IsA("ScreenGui")
			or child == bannerGui
			or (child.Name:sub(1, 7) ~= "Astreia" and child.Name ~= "CelestialShopUI")
			or savedEnabled[child] ~= nil
		then
			return
		end
		savedEnabled[child] = child.Enabled
		table.insert(enabledConnections, child:GetPropertyChangedSignal("Enabled"):Connect(function()
			if child.Enabled then
				child.Enabled = false
			end
		end))
		child.Enabled = false
	end

	local function shotStillValid(): boolean
		return localPlayer.Character == character and root.Parent == character and Workspace.CurrentCamera == camera
	end

	local ok, err = xpcall(function()
		local calm = Settings.reducedMotion()
		playerGui:SetAttribute("AstreiaWorldLabelsHidden", true)
		guiAdded = playerGui.ChildAdded:Connect(hideHud)
		for _, child in playerGui:GetChildren() do
			hideHud(child)
		end

		UIBus.CloseAllPanels:Fire()
		UIBus.SetFocus("Mythic", true)
		controlsDisabled = true
		setControls(false)
		Audio.Duck(9, 0.75)
		chime()

		local altar = findAltarPosition() or root.Position
		local playerPos = root.Position
		if not calm then
			cameraTaken = true
			camera.CameraType = Enum.CameraType.Scriptable
		end

		-- Shot 1: the sky opens over the altar, camera sweeps around it.
		lightColumn(altar - Vector3.new(0, 4, 0), 7.5, calm)
		if not calm then
			local sweepStart = CFrame.lookAt(altar + Vector3.new(-38, 26, 34), altar + Vector3.new(0, 14, 0))
			camera.CFrame = sweepStart
			cameraTween = cameraTo(camera, CFrame.lookAt(altar + Vector3.new(30, 12, 30), altar + Vector3.new(0, 18, 0)), 2.6, savedFov - 8)
		end
		task.wait(if calm then 0.6 else 2.4)
		if not shotStillValid() then
			return
		end

		-- Shot 2: glide to the player; constellation + spiral.
		local back = root.CFrame.LookVector
		local flatBack = Vector3.new(back.X, 0, back.Z)
		local backDir = if flatBack.Magnitude > 0.01 then flatBack.Unit else Vector3.new(0, 0, 1)
		local shotPos = playerPos - backDir * 13 + Vector3.new(0, 3.5, 0)
		local constellationCenter = playerPos + Vector3.new(0, 15, 0) + backDir * 6
		if not calm then
			cameraTween = cameraTo(camera, CFrame.lookAt(shotPos, constellationCenter - Vector3.new(0, 5, 0)), 1.8, savedFov - 4)
		end
		spiral(root, if calm then 3 else 5.5)
		constellation(constellationCenter, shotPos - constellationCenter, 7, if calm then 4 else 7)
		lightColumn(playerPos - Vector3.new(0, 3, 0), if calm then 2.5 else 5, calm)
		task.wait(if calm then 0.4 else 1.4)
		if not shotStillValid() then
			return
		end

		-- Banner
		local rarity = Config.RaritiesById and Config.RaritiesById.Mythic
		local gui: ScreenGui = create("ScreenGui", {
			Name = "AstreiaMythicBanner",
			ResetOnSpawn = false,
			IgnoreGuiInset = true,
			DisplayOrder = 60,
			ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		})
		bannerGui = gui
		gui.Parent = playerGui
		local holdSeconds = if calm then 3 else 4.2
		local subtitle = starText(payload) .. " • " .. (if rarity then rarity.DisplayName else "Mythique")
		banner(gui, "MYTHIQUE ÉVEILLÉE", subtitle, if rarity then rarity.Color else GOLD, holdSeconds)
		local bannerEndsAt = os.clock() + holdSeconds + 0.9
		if not calm then
			-- Tiny heartbeat shake as the banner lands
			task.spawn(function()
				for i = 1, 8 do
					if not gui.Parent or not shotStillValid() then
						return
					end
					local k = (1 - i / 8) * 0.25
					camera.CFrame *= CFrame.new((math.random() - 0.5) * k, (math.random() - 0.5) * k, 0)
					RunService.RenderStepped:Wait()
				end
			end)
			task.wait(2.6)

			-- Shot 3: pull back to reveal the whole scene, then hand back control.
			if not shotStillValid() then
				return
			end
			cameraTween = cameraTo(camera, CFrame.lookAt(shotPos + Vector3.new(0, 10, 0) - backDir * 10, playerPos + Vector3.new(0, 8, 0)), 1.6, savedFov)
			task.wait(1.7)
			if not shotStillValid() then
				return
			end
			local returnTween = cameraTo(camera, savedCFrame, 0.9, savedFov)
			cameraTween = returnTween
			if returnTween.Completed:Wait() ~= Enum.PlaybackState.Completed then
				return
			end
		end
		local remaining = bannerEndsAt - os.clock()
		if remaining > 0 then
			task.wait(remaining)
		end
	end, debug.traceback)

	if guiAdded then
		guiAdded:Disconnect()
	end
	for _, connection in enabledConnections do
		connection:Disconnect()
	end
	if bannerGui then
		bannerGui:Destroy()
	end
	-- Focus listeners can change Enabled. Restore the snapshot after they run.
	UIBus.SetFocus("Mythic", false)
	for gui, enabled in savedEnabled do
		gui.Enabled = enabled
	end
	playerGui:SetAttribute("AstreiaWorldLabelsHidden", nil)
	if cameraTaken then
		if cameraTween then
			cameraTween:Cancel()
		end
		if Workspace.CurrentCamera == camera then
			camera.CFrame = savedCFrame
			camera.FieldOfView = savedFov
			camera.CameraType = if savedType == Enum.CameraType.Scriptable then Enum.CameraType.Custom else savedType
		end
	end
	if controlsDisabled then
		setControls(true)
	end
	playing = false
	if not ok then
		warn(err)
	end
end

Remotes.GetEvent("GlobalAnnouncement").OnClientEvent:Connect(function(payload: any)
	if type(payload) ~= "table" or payload.kind ~= "MythicDrop" then
		return
	end
	if payload.userId == localPlayer.UserId then
		task.spawn(playForMe, payload)
	elseif payload.crossServer ~= true then
		task.spawn(playForOther, payload)
	end
end)

-- Studio shortcut: Ctrl+Shift+M plays your cutscene with a fake payload.
if RunService:IsStudio() then
	UserInputService.InputBegan:Connect(function(input, processed)
		if processed then
			return
		end
		if
			input.KeyCode == Enum.KeyCode.M
			and UserInputService:IsKeyDown(Enum.KeyCode.LeftControl)
			and UserInputService:IsKeyDown(Enum.KeyCode.LeftShift)
		then
			task.spawn(playForMe, { kind = "MythicDrop", userId = localPlayer.UserId, starId = "AstreiaHeart", mutationId = "Celestial" })
		end
	end)
end
