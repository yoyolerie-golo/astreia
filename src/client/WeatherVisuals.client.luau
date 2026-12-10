--!strict
--[[
	ASTREIA - Weather visuals (V3 Phase 2)

	Owner of the LOCAL Lighting / Atmosphere / colour grading during weather
	events (Ambience.client keeps the music, SkyFX.client keeps fireflies,
	meteor streaks and the moon body; the aurora curtains live here). Smooth TweenService
	transitions (6 s) between four looks, driven by ClientState.WeatherChanged
	(server WeatherChanged + GetWorldState):

	  Crépuscule Paisible  - golden dusk, lavender haze (base look)
	  Pluie de Météores    - deeper rose sky + meteors that crash onto the
	                         islands (fiery streak, flash, crater ring, embers)
	  Aurore Boréale       - night teal/violet grade + waving aurora curtains
	  Lune de Sang         - deep burgundy/crimson twilight night, subtle moon
	                         craters + deep burgundy corona around the giant moon

	Event weather announcements are routed solely through UIBus.Toast (the HUD
	weather widget owns the persistent top-of-screen display).
]]

local Debris = game:GetService("Debris")
local Lighting = game:GetService("Lighting")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config")) :: any

local Modules = script.Parent:WaitForChild("Modules")
local ClientState = require(Modules:WaitForChild("ClientState"))
local UIUtil = require(Modules:WaitForChild("UIUtil"))
local UIBus = require(Modules:WaitForChild("UIBus"))
local Settings = require(Modules:WaitForChild("Settings"))
local SoundIds = require(Modules:WaitForChild("SoundIds"))

local create = UIUtil.create
local localPlayer = Players.LocalPlayer

ClientState.Start()

-- Clear any stale top-bar offset attribute so the HUD keeps its single weather header.
do
	local playerGui = localPlayer:FindFirstChildOfClass("PlayerGui")
	if playerGui then
		playerGui:SetAttribute("AstreiaEventBarBottom", 0)
	end
end

local TRANSITION = TweenInfo.new(6, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut)

-- ============================================================================
-- 1. Lighting profiles
-- ============================================================================

type Profile = {
	lighting: { [string]: any },
	atmosphere: { [string]: any },
	grade: { [string]: any },
	bloom: { [string]: any },
}

local PROFILES: { [string]: Profile } = {
	TwilightCalm = {
		lighting = {
			ClockTime = 18.35,
			Brightness = 1.95,
			Ambient = Color3.fromRGB(46, 40, 78),
			OutdoorAmbient = Color3.fromRGB(86, 74, 132),
			ColorShift_Top = Color3.fromRGB(255, 186, 120),
			ColorShift_Bottom = Color3.fromRGB(70, 60, 140),
			EnvironmentSpecularScale = 0.7,
			ExposureCompensation = 0.05,
		},
		atmosphere = { Density = 0.36, Offset = 0.22, Color = Color3.fromRGB(122, 98, 168), Decay = Color3.fromRGB(64, 46, 120), Glare = 0.45, Haze = 1.9 },
		grade = { Brightness = 0.01, Contrast = 0.08, Saturation = 0.04, TintColor = Color3.fromRGB(236, 232, 248) },
		bloom = { Intensity = 0.24, Size = 20, Threshold = 1.44 },
	},
	MeteorShower = {
		lighting = {
			ClockTime = 19.4,
			Brightness = 1.75,
			Ambient = Color3.fromRGB(52, 38, 80),
			OutdoorAmbient = Color3.fromRGB(96, 70, 126),
			ColorShift_Top = Color3.fromRGB(238, 152, 118),
			ColorShift_Bottom = Color3.fromRGB(84, 52, 122),
			EnvironmentSpecularScale = 0.75,
			ExposureCompensation = 0.05,
		},
		atmosphere = { Density = 0.32, Offset = 0.2, Color = Color3.fromRGB(158, 108, 148), Decay = Color3.fromRGB(82, 46, 104), Glare = 0.45, Haze = 1.6 },
		grade = { Brightness = 0.01, Contrast = 0.09, Saturation = 0.08, TintColor = Color3.fromRGB(246, 232, 238) },
		bloom = { Intensity = 0.28, Size = 22, Threshold = 1.40 },
	},
	AuroraBorealis = {
		lighting = {
			ClockTime = 21,
			Brightness = 1.4,
			-- Twilight indigo world with only a soft teal accent: the aurora is a sky event, not a tint.
			Ambient = Color3.fromRGB(36, 40, 86),
			OutdoorAmbient = Color3.fromRGB(76, 88, 150),
			ColorShift_Top = Color3.fromRGB(134, 198, 212),
			ColorShift_Bottom = Color3.fromRGB(68, 60, 142),
			EnvironmentSpecularScale = 0.8,
			ExposureCompensation = 0.08,
		},
		-- Clearer, deeper indigo haze than the other looks so the aurora reads against it.
		atmosphere = { Density = 0.26, Offset = 0.1, Color = Color3.fromRGB(70, 104, 160), Decay = Color3.fromRGB(36, 44, 110), Glare = 0, Haze = 0.9 },
		grade = { Brightness = 0.02, Contrast = 0.08, Saturation = 0.06, TintColor = Color3.fromRGB(228, 240, 248) },
		bloom = { Intensity = 0.28, Size = 22, Threshold = 1.40 },
	},
	BloodMoon = {
		lighting = {
			ClockTime = 23.5,
			Brightness = 1.5,
			-- Less saturated than the sky: the rocks are blue-violet, pure red light leaves them black.
			Ambient = Color3.fromRGB(96, 62, 84),
			OutdoorAmbient = Color3.fromRGB(132, 92, 116),
			ColorShift_Top = Color3.fromRGB(168, 74, 92),
			ColorShift_Bottom = Color3.fromRGB(68, 26, 54),
			EnvironmentSpecularScale = 0.75,
			ExposureCompensation = 0.05,
		},
		atmosphere = { Density = 0.36, Offset = 0.22, Color = Color3.fromRGB(118, 48, 66), Decay = Color3.fromRGB(58, 20, 34), Glare = 0.35, Haze = 1.9 },
		grade = { Brightness = 0.02, Contrast = 0.08, Saturation = 0.04, TintColor = Color3.fromRGB(228, 186, 196) },
		bloom = { Intensity = 0.30, Size = 22, Threshold = 1.38 },
	},
}

-- Readability lift, the same for every weather so each keeps its own hue. The sun is set in all four looks, so
-- the world is lit by the ambient terms alone: at the values above, rocks and ground were black silhouettes.
local AMBIENT_LIFT, OUTDOOR_LIFT, EXPOSURE_LIFT = 1.85, 1.57, 0.35
local function lift(color: Color3, gain: number): Color3
	return Color3.new(math.min(color.R * gain, 1), math.min(color.G * gain, 1), math.min(color.B * gain, 1))
end
for _, profile in PROFILES do
	local lighting = profile.lighting
	lighting.Ambient = lift(lighting.Ambient, AMBIENT_LIFT)
	lighting.OutdoorAmbient = lift(lighting.OutdoorAmbient, OUTDOOR_LIFT)
	lighting.FogColor = profile.atmosphere.Color
	lighting.ExposureCompensation += EXPOSURE_LIFT
	lighting.EnvironmentDiffuseScale = 1
	profile.bloom.Intensity = math.clamp(profile.bloom.Intensity, 0.20, 0.35)
end

local function findOrCreate(className: string, name: string): Instance
	local existing = Lighting:FindFirstChild(name)
	if existing and existing.ClassName == className then
		return existing
	end
	local instance = Instance.new(className)
	instance.Name = name
	instance.Parent = Lighting
	return instance
end

local atmosphere = Lighting:FindFirstChildOfClass("Atmosphere") or findOrCreate("Atmosphere", "AstreiaAtmosphere")
local grade = findOrCreate("ColorCorrectionEffect", "AstreiaGrade")
local bloom = findOrCreate("BloomEffect", "AstreiaBloom")

local activeInstanceTweens: { [Instance]: Tween } = {}

local function safeTween(instance: Instance, goals: { [string]: any }, info: TweenInfo)
	local prev = activeInstanceTweens[instance]
	if prev then
		prev:Cancel()
		activeInstanceTweens[instance] = nil
	end
	local ok, result = pcall(function(): Tween
		local tween = TweenService:Create(instance, info, goals)
		activeInstanceTweens[instance] = tween
		tween.Completed:Once(function()
			if activeInstanceTweens[instance] == tween then
				activeInstanceTweens[instance] = nil
			end
		end)
		tween:Play()
		return tween
	end)
	if not ok then
		warn("[ASTREIA.WeatherVisuals] " .. instance.Name .. ": " .. tostring(result))
	end
end

local function applyProfileWithInfo(weatherId: string, info: TweenInfo)
	local profile = PROFILES[weatherId] or PROFILES.TwilightCalm
	safeTween(Lighting, profile.lighting, info)
	if atmosphere and atmosphere.Parent then
		safeTween(atmosphere, profile.atmosphere, info)
	end
	if grade and grade.Parent then
		safeTween(grade, profile.grade, info)
	end
	if bloom and bloom.Parent then
		safeTween(bloom, profile.bloom, info)
	end
end

local function applyProfile(weatherId: string, instant: boolean)
	local info = if instant then TweenInfo.new(0) else TRANSITION
	applyProfileWithInfo(weatherId, info)
end

-- ============================================================================
-- 2. Meteor Shower: meteors crashing onto the islands
-- ============================================================================

local fxFolder = create("Folder", { Name = "AstreiaWeatherFX", Parent = Workspace })

local function fxPart(props: { [string]: any }): Part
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

local raycastParams = RaycastParams.new()
raycastParams.FilterType = Enum.RaycastFilterType.Exclude

local function groundPointNear(origin: Vector3): Vector3?
	local character = localPlayer.Character
	raycastParams.FilterDescendantsInstances = { fxFolder, character or fxFolder }
	for _ = 1, 6 do
		local angle = math.random() * math.pi * 2
		local radius = 25 + math.random() * 110
		local from = origin + Vector3.new(math.cos(angle) * radius, 120, math.sin(angle) * radius)
		local hit = Workspace:Raycast(from, Vector3.new(0, -260, 0), raycastParams)
		if hit then
			return hit.Position
		end
	end
	return nil
end

local function playWorldSound(key: string, parent: Instance, pitch: number)
	local id = (SoundIds.World :: any)[key]
	if type(id) ~= "string" or id == "" then
		return
	end
	local sound = create("Sound", { SoundId = id, PlaybackSpeed = pitch, RollOffMaxDistance = 300, Volume = 0.9, Parent = parent })
	sound:Play()
	Debris:AddItem(sound, 6)
end

local function crashMeteor()
	local character = localPlayer.Character
	local root = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
	local camera = Workspace.CurrentCamera
	local origin = if root then root.Position elseif camera then camera.Focus.Position else Vector3.zero
	local target = groundPointNear(origin)
	if not target then
		return
	end
	local dir = Vector3.new(math.random() - 0.5, 0, math.random() - 0.5)
	dir = if dir.Magnitude > 0.01 then dir.Unit else Vector3.new(1, 0, 0)
	local start = target + dir * 160 + Vector3.new(0, 220, 0)

	local head = fxPart({
		Name = "CrashMeteor",
		Shape = Enum.PartType.Ball,
		Color = Color3.fromRGB(232, 184, 134),
		Transparency = 0.2,
		Size = Vector3.one * 2.4,
		CFrame = CFrame.new(start),
	})
	local a0 = create("Attachment", { Position = Vector3.new(0, 1, 0), Parent = head })
	local a1 = create("Attachment", { Position = Vector3.new(0, -1, 0), Parent = head })
	create("Trail", {
		Attachment0 = a0,
		Attachment1 = a1,
		Color = ColorSequence.new({
			ColorSequenceKeypoint.new(0, Color3.fromRGB(242, 228, 202)),
			ColorSequenceKeypoint.new(0.4, Color3.fromRGB(224, 146, 94)),
			ColorSequenceKeypoint.new(1, Color3.fromRGB(168, 70, 92)),
		}),
		LightEmission = 0.85,
		LightInfluence = 0,
		Lifetime = 0.8,
		Transparency = NumberSequence.new(0.15, 1),
		WidthScale = NumberSequence.new(1, 0),
		FaceCamera = true,
		Parent = head,
	})
	create("ParticleEmitter", {
		Name = "Fire",
		Color = ColorSequence.new(Color3.fromRGB(236, 192, 128), Color3.fromRGB(192, 82, 72)),
		LightEmission = 0.85,
		LightInfluence = 0,
		Size = NumberSequence.new(1.4, 0),
		Transparency = NumberSequence.new(0.25, 1),
		Lifetime = NumberRange.new(0.3, 0.6),
		Rate = 60,
		Speed = NumberRange.new(1, 3),
		SpreadAngle = Vector2.new(30, 30),
		Parent = head,
	})
	create("PointLight", { Color = Color3.fromRGB(230, 158, 102), Brightness = 2.0, Range = 28, Parent = head })

	local fall = TweenService:Create(head, TweenInfo.new(1.25, Enum.EasingStyle.Quad, Enum.EasingDirection.In), { CFrame = CFrame.new(target) })
	fall:Play()
	fall.Completed:Once(function()
		if not head.Parent then
			return
		end
		head.Transparency = 1
		local fire = head:FindFirstChild("Fire") :: ParticleEmitter?
		if fire then
			fire.Enabled = false
		end
		Debris:AddItem(head, 1)
		playWorldSound("StarLand", head, 0.6)

		-- Impact flash
		local flash = fxPart({ Name = "ImpactFlash", Transparency = 1, Size = Vector3.one, CFrame = CFrame.new(target + Vector3.new(0, 1, 0)) })
		local light = create("PointLight", { Color = Color3.fromRGB(234, 166, 112), Brightness = 2.4, Range = 40, Parent = flash })
		TweenService:Create(light, TweenInfo.new(1.5, Enum.EasingStyle.Quad), { Brightness = 0 }):Play()
		local sparks = create("ParticleEmitter", {
			Color = ColorSequence.new(Color3.fromRGB(255, 230, 160), Color3.fromRGB(255, 110, 70)),
			LightEmission = 1,
			LightInfluence = 0,
			Size = NumberSequence.new(0.45, 0),
			Transparency = NumberSequence.new(0, 1),
			Lifetime = NumberRange.new(0.6, 1.4),
			Speed = NumberRange.new(12, 26),
			SpreadAngle = Vector2.new(70, 70),
			EmissionDirection = Enum.NormalId.Top,
			Acceleration = Vector3.new(0, -30, 0),
			Drag = 2,
			Rate = 0,
			Parent = flash,
		})
		sparks:Emit(45)
		local smoke = create("ParticleEmitter", {
			Color = ColorSequence.new(Color3.fromRGB(120, 90, 130)),
			LightInfluence = 0.3,
			Size = NumberSequence.new(2, 6),
			Transparency = NumberSequence.new(0.6, 1),
			Lifetime = NumberRange.new(1.5, 2.5),
			Speed = NumberRange.new(1, 3),
			SpreadAngle = Vector2.new(40, 40),
			EmissionDirection = Enum.NormalId.Top,
			Rate = 0,
			Parent = flash,
		})
		smoke:Emit(8)
		Debris:AddItem(flash, 3)

		-- Shockwave ring on the ground
		local ring = fxPart({
			Name = "ImpactRing",
			Shape = Enum.PartType.Cylinder,
			Color = Color3.fromRGB(224, 166, 118),
			Transparency = 0.28,
			Size = Vector3.new(0.2, 2, 2),
			CFrame = CFrame.new(target + Vector3.new(0, 0.2, 0)) * CFrame.Angles(0, 0, math.rad(90)),
		})
		TweenService:Create(ring, TweenInfo.new(0.9, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { Size = Vector3.new(0.2, 26, 26), Transparency = 1 }):Play()
		Debris:AddItem(ring, 1)

		-- Glowing embers left in the crater, fading out
		for _ = 1, 5 do
			local offset = Vector3.new(math.random() * 4 - 2, 0.2, math.random() * 4 - 2)
			local ember = fxPart({
				Name = "Ember",
				Color = Color3.fromRGB(218, 134, 86),
				Transparency = 0.25,
				Size = Vector3.new(0.5, 0.5, 0.5) * (0.6 + math.random()),
				CFrame = CFrame.new(target + offset) * CFrame.Angles(math.random() * 3, math.random() * 3, math.random() * 3),
			})
			TweenService:Create(ember, TweenInfo.new(4, Enum.EasingStyle.Sine), { Transparency = 1, Color = Color3.fromRGB(90, 30, 40) }):Play()
			Debris:AddItem(ember, 4.2)
		end
	end)
end

-- ============================================================================
-- 3. Aurora: two folded curtain ribbons in a full ring around the player.
-- Each strip is ONE camera-facing Beam with a soft-sided texture (alpha bell
-- across its width). The strips' feet follow slow sine waves around the ring
-- (the hem snakes in/out and up/down); strips lean and bow, vary in height and
-- brightness, and stop ~45-55 deg up so the zenith stays dark and starry.
-- Ribbon A: low, bright green-turquoise hem, violet crown.
-- Ribbon B: higher and fainter, turquoise hem line then mostly violet.
-- 1 anchor + 36 x (2 attachments + 1 beam) + 1 NumberValue = 110 instances.
-- ============================================================================

local center = Vector3.zero
for _, island in Config.Islands do
	center += island.Center
end
center /= math.max(1, #Config.Islands)

type Curtain = { beam: Beam, a0: Attachment, a1: Attachment, base0: Vector3, base1: Vector3, out: Vector3, phase: number }
local curtains: { Curtain } = {}
-- Follows the player while visible: the aurora behaves like sky, never parallax.
local auroraAnchor = fxPart({
	Name = "AuroraCurtains",
	Transparency = 1,
	Size = Vector3.one,
	CFrame = CFrame.new(center),
})

local AURORA_TEXTURE = "rbxassetid://110621375704212" -- AuroraSoftStrip.png: soft alpha bell across the width
-- Soft vaporous brightness (<= 1.2) and pastel sky tints so the aurora stays airy and delicate.
local AURORA_BRIGHTNESS = 0.92
local HEM_GREEN, HEM_TURQUOISE = Color3.fromRGB(124, 216, 182), Color3.fromRGB(118, 206, 204)
local BODY_TURQUOISE = Color3.fromRGB(122, 184, 212)
local VIOLET, MAGENTA_VIOLET = Color3.fromRGB(164, 144, 214), Color3.fromRGB(180, 140, 204)
local WHITE = Color3.new(1, 1, 1)
local UP = Vector3.yAxis

-- opacity = { t along the strip (0 hem .. 1 top), opacity at the texture's core }
-- colorAt = where the hem colour ends, the body is turquoise, the blend sits, full violet starts.
local RIBBONS = {
	{
		strips = 20,
		spin = 0,
		radius = 420,
		radiusAmp = 50,
		radiusFreq = 3,
		height = 80,
		heightAmp = 24,
		heightFreq = 2,
		phase = 0.7,
		length = { 220, 300 },
		width = { 190, 250 },
		opacity = { { 0, 0 }, { 0.03, 0.24 }, { 0.08, 0.44 }, { 0.18, 0.35 }, { 0.35, 0.24 }, { 0.6, 0.24 }, { 0.8, 0.22 }, { 0.92, 0.11 }, { 1, 0 } },
		colorAt = { 0.12, 0.38, 0.55, 0.66 },
	},
	{
		strips = 16,
		spin = 0.5,
		radius = 370,
		radiusAmp = 40,
		radiusFreq = 2,
		height = 125,
		heightAmp = 25,
		heightFreq = 3,
		phase = 2.1,
		length = { 160, 230 },
		width = { 150, 200 },
		opacity = { { 0, 0 }, { 0.04, 0.19 }, { 0.1, 0.34 }, { 0.22, 0.27 }, { 0.4, 0.25 }, { 0.7, 0.25 }, { 0.88, 0.16 }, { 1, 0 } },
		colorAt = { 0.07, 0.14, 0.22, 0.32 },
	},
}

local rng = Random.new(1201) -- fixed seed: same folds every session
for r, ribbon in RIBBONS do
	for k = 1, ribbon.strips do
		local a = (k - 1 + ribbon.spin) / ribbon.strips * math.pi * 2
		local ph = ribbon.phase
		local out = Vector3.new(math.cos(a), 0, math.sin(a))
		local tangent = Vector3.new(-out.Z, 0, out.X)
		-- Hem snakes in/out and up/down along the ring.
		local hemRadius = ribbon.radius + ribbon.radiusAmp * math.sin(a * ribbon.radiusFreq + ph)
		local hemHeight = ribbon.height + ribbon.heightAmp * math.sin(a * ribbon.heightFreq + ph * 2) + 8 * math.sin(a * 5 + ph)
		local len = rng:NextNumber(ribbon.length[1], ribbon.length[2])
		local base0 = out * hemRadius + UP * hemHeight
		-- Top leans inward a little and sideways (direction drifts around the ring): no common vanishing point.
		local base1 = base0 - out * (0.35 * len) + UP * len + tangent * (0.2 * len * math.sin(a * 2 + ph))
		-- Attachment0's axis tilts sideways so CurveSize0 bows the strip gently (axis is orthogonal to out).
		local bow = 0.4 * math.sin(a * 3 + ph + 1)
		local a0 = create("Attachment", { CFrame = CFrame.fromMatrix(base0, (UP + tangent * bow).Unit, out), Parent = auroraAnchor })
		local a1 = create("Attachment", { Position = base1, Parent = auroraAnchor })
		local drift = 0.5 + 0.5 * math.sin(a * 2 - 0.6 + ph)
		local hemColor = HEM_GREEN:Lerp(HEM_TURQUOISE, drift)
		local crownColor = VIOLET:Lerp(MAGENTA_VIOLET, 1 - drift)
		-- Brighter and fainter folds side by side, never empty.
		local intensity = 0.78 + 0.12 * (0.5 + 0.5 * math.sin(a * 2 + ph)) + 0.1 * rng:NextNumber()
		local keys: { NumberSequenceKeypoint } = {}
		for _, o in ribbon.opacity do
			table.insert(keys, NumberSequenceKeypoint.new(o[1], 1 - o[2] * intensity))
		end
		local at = ribbon.colorAt
		local width = rng:NextNumber(ribbon.width[1], ribbon.width[2])
		local beam: Beam = create("Beam", {
			Name = "Curtain" .. r .. "_" .. k,
			Attachment0 = a0,
			Attachment1 = a1,
			Texture = AURORA_TEXTURE,
			TextureMode = Enum.TextureMode.Stretch,
			TextureLength = 1,
			TextureSpeed = 0,
			Color = ColorSequence.new({
				ColorSequenceKeypoint.new(0, hemColor:Lerp(WHITE, 0.2)),
				ColorSequenceKeypoint.new(at[1], hemColor),
				ColorSequenceKeypoint.new(at[2], BODY_TURQUOISE),
				ColorSequenceKeypoint.new(at[3], BODY_TURQUOISE:Lerp(crownColor, 0.55)),
				ColorSequenceKeypoint.new(at[4], crownColor),
				ColorSequenceKeypoint.new(1, crownColor),
			}),
			Transparency = NumberSequence.new(keys),
			LightEmission = 1,
			LightInfluence = 0,
			Brightness = 0,
			Enabled = false,
			Width0 = width,
			Width1 = width * 0.9,
			CurveSize0 = 0.3 * len,
			CurveSize1 = 0,
			Segments = 12,
			FaceCamera = true,
			Parent = auroraAnchor,
		})
		table.insert(curtains, { beam = beam, a0 = a0, a1 = a1, base0 = base0, base1 = base1, out = out, phase = a * 3 + r })
	end
end

local auroraLevel = 0 -- 0 hidden .. 1 visible (tweened through a NumberValue)
local auroraValue = create("NumberValue", { Value = 0 })

local function stepAurora()
	local character = localPlayer.Character
	local root = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
	if root then
		auroraAnchor.Position = root.Position
	end
	local t = os.clock()
	local calm = Settings.reducedMotion()
	local sway = if calm then 0.3 else 1
	local shimmer = if calm then 0.04 else 0.14
	local bright = auroraLevel * AURORA_BRIGHTNESS
	for _, c in curtains do
		-- Slow travelling ripple along each ribbon: the hem waves, the top lags behind.
		local wave0 = math.sin(t * 0.3 + c.phase)
		local wave1 = math.sin(t * 0.22 + c.phase - 0.9)
		c.a0.Position = c.base0 + c.out * (wave0 * 26 * sway) + Vector3.new(0, math.cos(t * 0.19 + c.phase) * 10 * sway, 0)
		c.a1.Position = c.base1 + c.out * (wave1 * 22 * sway)
		c.beam.Brightness = bright * (1 - shimmer + shimmer * math.sin(t * 0.4 + c.phase * 1.7))
	end
end

-- Visibility & RenderStepped lifecycle driven by auroraValue.Changed (zero
-- per-frame NumberSequence allocations; RenderStepped disconnects when hidden).
local auroraConnection: RBXScriptConnection? = nil
auroraValue.Changed:Connect(function(v: number)
	auroraLevel = v
	local on = v > 0.001
	if on == (auroraConnection ~= nil) then
		return
	end
	for _, c in curtains do
		c.beam.Enabled = on
		if not on then
			c.beam.Brightness = 0
		end
	end
	if on then
		stepAurora()
		auroraConnection = RunService.RenderStepped:Connect(stepAurora)
	elseif auroraConnection then
		auroraConnection:Disconnect()
		auroraConnection = nil
	end
end)

-- ============================================================================
-- 4. Blood Moon details: craters + corona around SkyFX's moon
-- ============================================================================

local moonCenter = center + Vector3.new(-650, 420, -900) -- matches SkyFX
local moonFacing = CFrame.lookAt(moonCenter, center)
local moonParts: { { part: BasePart, visible: number } } = {}
local function moonPart(props: { [string]: any }, visible: number)
	props.Transparency = 1
	local p = fxPart(props)
	table.insert(moonParts, { part = p, visible = visible })
end
-- Darker crater patches on the side facing the archipelago
for i, spec in {
	{ Vector2.new(-22, 18), 34 },
	{ Vector2.new(28, -8), 26 },
	{ Vector2.new(-6, -32), 20 },
	{ Vector2.new(30, 30), 14 },
	{ Vector2.new(-38, -14), 12 },
} do
	local offset = spec[1] :: Vector2
	local size = spec[2] :: number
	moonPart({
		Name = "MoonCrater" .. i,
		Shape = Enum.PartType.Ball,
		Material = Enum.Material.SmoothPlastic,
		Color = Color3.fromRGB(92, 26, 44),
		Size = Vector3.one * size,
		CFrame = moonFacing * CFrame.new(offset.X, offset.Y, -62 + size * 0.25),
	}, 0.38)
end
-- Corona rings (deep burgundy / twilight crimson, zero neon pink)
moonPart({
	Name = "MoonCorona",
	Shape = Enum.PartType.Ball,
	Color = Color3.fromRGB(164, 58, 76),
	Size = Vector3.one * 300,
	CFrame = CFrame.new(moonCenter),
}, 0.95)
moonPart({
	Name = "MoonCoronaWide",
	Shape = Enum.PartType.Ball,
	Color = Color3.fromRGB(108, 38, 66),
	Size = Vector3.one * 420,
	CFrame = CFrame.new(moonCenter),
}, 0.97)

local function setMoonDetails(visible: boolean)
	local info = TweenInfo.new(5, Enum.EasingStyle.Sine)
	for _, entry in moonParts do
		safeTween(entry.part, {
			Transparency = if visible then entry.visible else 1,
		}, info)
	end
end

-- ============================================================================
-- 5. Event weather toast announcements (no duplicate top bar ScreenGui)
-- ============================================================================

type EventAnnouncement = {
	label: string,
	kind: UIBus.ToastKind,
}

local EVENT_ANNOUNCE: { [string]: EventAnnouncement } = {
	MeteorShower = { label = "Pluie de Météores", kind = "Rare" },
	AuroraBorealis = { label = "Aurore Boréale", kind = "Rare" },
	BloodMoon = { label = "Lune de Sang", kind = "Warning" },
}

local function multText(value: number): string
	return (string.format("%.2f", value):gsub("%.?0+$", ""):gsub("%.", ","))
end

local lastWeatherId: string? = nil

local function announceWeatherEvent(state: any, isInitial: boolean)
	local weatherId = state.WeatherId :: string
	local changed = weatherId ~= lastWeatherId
	lastWeatherId = weatherId
	if isInitial or not changed then
		return
	end
	local announcement = EVENT_ANNOUNCE[weatherId]
	if not announcement then
		return
	end
	local mult = state.LuckMultiplier
	if type(mult) == "number" and mult > 1 then
		UIBus.Toast:Fire(string.format("%s - Chance x%s", announcement.label, multText(mult)), announcement.kind)
	else
		UIBus.Toast:Fire(announcement.label, announcement.kind)
	end
end

-- ============================================================================
-- 6. V6.5 Phase 4: Progressive atmospheric teasing at T - 60s before rare weather
-- ============================================================================

local TEASE_WINDOW_SECONDS = 60
local TEASE_MAX_ALPHA = 0.45
local TEASE_GRACE_SECONDS = 4
local TEASE_TICK_SECONDS = 0.5
local BLOOM_MIN_INTENSITY = 0.20
local BLOOM_MAX_INTENSITY = 0.35

local TEASE_TWEEN = TweenInfo.new(0.6, Enum.EasingStyle.Sine, Enum.EasingDirection.Out)
local TEASE_RECOVER_TWEEN = TweenInfo.new(2.0, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut)

local RARE_WEATHERS: { [string]: boolean } = {
	MeteorShower = true,
	AuroraBorealis = true,
	BloodMoon = true,
}

local currentWeatherId: string = "TwilightCalm"
local teasingActive = false
local activeTeaseTarget: string? = nil
local activeTeaseStartTime: number? = nil
local lastTeaseToastKey: string? = nil

local function lerpNumber(a: number, b: number, t: number): number
	return a + (b - a) * t
end

local function applyTeaseBlend(fromId: string, toId: string, alpha: number)
	local fromProfile = PROFILES[fromId] or PROFILES.TwilightCalm
	local toProfile = PROFILES[toId]
	if not toProfile then
		return
	end

	safeTween(Lighting, {
		Ambient = (fromProfile.lighting.Ambient :: Color3):Lerp(toProfile.lighting.Ambient :: Color3, alpha),
		OutdoorAmbient = (fromProfile.lighting.OutdoorAmbient :: Color3):Lerp(toProfile.lighting.OutdoorAmbient :: Color3, alpha),
		FogColor = (fromProfile.atmosphere.Color :: Color3):Lerp(toProfile.atmosphere.Color :: Color3, alpha),
	}, TEASE_TWEEN)

	if atmosphere and atmosphere.Parent then
		safeTween(atmosphere, {
			Color = (fromProfile.atmosphere.Color :: Color3):Lerp(toProfile.atmosphere.Color :: Color3, alpha),
			Decay = (fromProfile.atmosphere.Decay :: Color3):Lerp(toProfile.atmosphere.Decay :: Color3, alpha),
			Glare = lerpNumber(fromProfile.atmosphere.Glare :: number, toProfile.atmosphere.Glare :: number, alpha),
			Haze = lerpNumber(fromProfile.atmosphere.Haze :: number, toProfile.atmosphere.Haze :: number, alpha),
		}, TEASE_TWEEN)
	end

	if grade and grade.Parent then
		safeTween(grade, {
			TintColor = (fromProfile.grade.TintColor :: Color3):Lerp(toProfile.grade.TintColor :: Color3, alpha),
		}, TEASE_TWEEN)
	end

	if bloom and bloom.Parent then
		local bloomIntensity = math.clamp(
			lerpNumber(fromProfile.bloom.Intensity :: number, toProfile.bloom.Intensity :: number, alpha),
			BLOOM_MIN_INTENSITY,
			BLOOM_MAX_INTENSITY
		)
		safeTween(bloom, {
			Intensity = bloomIntensity,
		}, TEASE_TWEEN)
	end
end

local function clearTeaseState(restoreCurrentProfile: boolean)
	local wasTeasing = teasingActive
	teasingActive = false
	activeTeaseTarget = nil
	activeTeaseStartTime = nil
	if restoreCurrentProfile and wasTeasing then
		applyProfileWithInfo(currentWeatherId, TEASE_RECOVER_TWEEN)
	end
end

local function readForecast(): (string?, number?)
	local nextId, nextStart = ClientState.GetNextWeather()
	if nextId ~= nil and nextStart ~= nil then
		return nextId, nextStart
	end
	local attrId = Workspace:GetAttribute("NextWeather")
	local attrStart = Workspace:GetAttribute("NextWeatherStartTime")
	if type(attrId) == "string" and type(attrStart) == "number" and attrStart > 0 then
		return attrId, attrStart
	end
	return nil, nil
end

local function stepWeatherTease()
	local nextId, nextStart = readForecast()
	if nextId ~= nil and RARE_WEATHERS[nextId] == true and nextId ~= currentWeatherId and nextStart ~= nil then
		local remaining = nextStart - ClientState.Now()
		if remaining > 0 and remaining <= TEASE_WINDOW_SECONDS then
			local teaseAlpha = math.clamp((TEASE_WINDOW_SECONDS - remaining) / TEASE_WINDOW_SECONDS, 0, 1) * TEASE_MAX_ALPHA
			teasingActive = true
			activeTeaseTarget = nextId
			activeTeaseStartTime = nextStart
			applyTeaseBlend(currentWeatherId, nextId, teaseAlpha)

			local toastKey = string.format("%s:%d", nextId, math.floor(nextStart))
			if lastTeaseToastKey ~= toastKey then
				lastTeaseToastKey = toastKey
				local weatherCfg = Config.WeathersById[nextId]
				local weatherName = if weatherCfg and type(weatherCfg.DisplayName) == "string"
					then weatherCfg.DisplayName
					else nextId
				local etaLabel = if remaining >= 45
					then "1 min"
					else string.format("%d s", math.max(1, math.ceil(remaining)))
				UIBus.Toast:Fire(string.format("%s approche dans %s...", weatherName, etaLabel), "Info")
			end
			return
		elseif
			teasingActive
			and activeTeaseTarget == nextId
			and activeTeaseStartTime == nextStart
			and remaining <= 0
			and remaining > -TEASE_GRACE_SECONDS
		then
			-- Hold the progressive blend briefly while awaiting the server WeatherChanged broadcast.
			return
		end
	end

	if teasingActive then
		clearTeaseState(true)
	end
end

-- ============================================================================
-- Wiring
-- ============================================================================

local meteorLoopToken = 0

local function onWeather(state: any, isInitial: boolean)
	if type(state) ~= "table" or not state.WeatherId then
		return
	end
	currentWeatherId = state.WeatherId
	clearTeaseState(false)
	applyProfile(state.WeatherId, isInitial)
	announceWeatherEvent(state, isInitial)

	safeTween(auroraValue, {
		Value = if state.WeatherId == "AuroraBorealis" then 1 else 0,
	}, TweenInfo.new(if isInitial then 0 else 5, Enum.EasingStyle.Sine))
	setMoonDetails(state.WeatherId == "BloodMoon")

	meteorLoopToken += 1
	if state.WeatherId == "MeteorShower" then
		local token = meteorLoopToken
		task.spawn(function()
			while token == meteorLoopToken do
				local wait = if Settings.reducedMotion() then 9 else 2.5 + math.random() * 3.5
				task.wait(wait)
				if token ~= meteorLoopToken then
					break
				end
				task.spawn(crashMeteor)
			end
		end)
	end

	stepWeatherTease()
end

ClientState.WeatherChanged:Connect(onWeather)
ClientState.WeatherForecastChanged:Connect(function()
	stepWeatherTease()
end)
Workspace:GetAttributeChangedSignal("NextWeather"):Connect(stepWeatherTease)
Workspace:GetAttributeChangedSignal("NextWeatherStartTime"):Connect(stepWeatherTease)

local initial = ClientState.GetWeather()
if initial then
	onWeather(initial, true)
else
	stepWeatherTease()
end

task.spawn(function()
	while fxFolder.Parent do
		stepWeatherTease()
		task.wait(TEASE_TICK_SECONDS)
	end
end)
