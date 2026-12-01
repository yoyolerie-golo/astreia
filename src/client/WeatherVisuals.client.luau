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
	  Lune de Sang         - crimson/violet night, strong specular so grass and
	                         ruins catch red reflections, craters + corona on
	                         the giant moon

	Top-of-screen event bar (non-calm weathers): "LUNE DE SANG · CHANCE ×2,5"
	+ countdown, coloured per event.
]]

local Debris = game:GetService("Debris")
local Lighting = game:GetService("Lighting")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config")) :: any

local Modules = script.Parent:WaitForChild("Modules")
local ClientState = require(Modules:WaitForChild("ClientState"))
local Theme = require(Modules:WaitForChild("Theme"))
local UIUtil = require(Modules:WaitForChild("UIUtil"))
local UIBus = require(Modules:WaitForChild("UIBus"))
local Settings = require(Modules:WaitForChild("Settings"))
local SoundIds = require(Modules:WaitForChild("SoundIds"))

local create = UIUtil.create
local localPlayer = Players.LocalPlayer

ClientState.Start()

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
			Brightness = 2.2,
			Ambient = Color3.fromRGB(46, 40, 78),
			OutdoorAmbient = Color3.fromRGB(86, 74, 132),
			ColorShift_Top = Color3.fromRGB(255, 186, 120),
			ColorShift_Bottom = Color3.fromRGB(70, 60, 140),
			EnvironmentSpecularScale = 0.7,
			ExposureCompensation = 0.15,
		},
		atmosphere = { Density = 0.36, Offset = 0.22, Color = Color3.fromRGB(122, 98, 168), Decay = Color3.fromRGB(64, 46, 120), Glare = 0.45, Haze = 1.9 },
		grade = { Brightness = 0.02, Contrast = 0.1, Saturation = 0.14, TintColor = Color3.fromRGB(236, 230, 255) },
		bloom = { Intensity = 0.35, Size = 22, Threshold = 0.97 },
	},
	MeteorShower = {
		lighting = {
			ClockTime = 19.4,
			Brightness = 1.8,
			Ambient = Color3.fromRGB(52, 38, 80),
			OutdoorAmbient = Color3.fromRGB(100, 72, 132),
			ColorShift_Top = Color3.fromRGB(255, 150, 110),
			ColorShift_Bottom = Color3.fromRGB(90, 50, 130),
			EnvironmentSpecularScale = 0.8,
			ExposureCompensation = 0.1,
		},
		atmosphere = { Density = 0.32, Offset = 0.2, Color = Color3.fromRGB(178, 112, 162), Decay = Color3.fromRGB(92, 50, 112), Glare = 0.6, Haze = 1.6 },
		grade = { Brightness = 0.02, Contrast = 0.12, Saturation = 0.2, TintColor = Color3.fromRGB(255, 232, 240) },
		bloom = { Intensity = 0.45, Size = 24, Threshold = 0.95 },
	},
	AuroraBorealis = {
		lighting = {
			ClockTime = 21,
			Brightness = 1.4,
			-- Twilight indigo world with only a teal accent: the aurora is a sky event, not a tint.
			Ambient = Color3.fromRGB(36, 40, 86),
			OutdoorAmbient = Color3.fromRGB(76, 88, 150),
			ColorShift_Top = Color3.fromRGB(140, 210, 220),
			ColorShift_Bottom = Color3.fromRGB(70, 60, 150),
			EnvironmentSpecularScale = 0.9,
			ExposureCompensation = 0.2,
		},
		-- Clearer, deeper indigo haze than the other looks so the aurora reads against it.
		atmosphere = { Density = 0.26, Offset = 0.1, Color = Color3.fromRGB(70, 104, 160), Decay = Color3.fromRGB(36, 44, 110), Glare = 0, Haze = 0.9 },
		grade = { Brightness = 0.03, Contrast = 0.12, Saturation = 0.14, TintColor = Color3.fromRGB(232, 240, 255) },
		bloom = { Intensity = 0.45, Size = 26, Threshold = 0.95 },
	},
	BloodMoon = {
		lighting = {
			ClockTime = 23.5,
			Brightness = 1.6,
			Ambient = Color3.fromRGB(70, 22, 42),
			OutdoorAmbient = Color3.fromRGB(140, 42, 72),
			ColorShift_Top = Color3.fromRGB(255, 70, 90),
			ColorShift_Bottom = Color3.fromRGB(110, 30, 90),
			-- Strong specular: wet-looking red highlights on grass and stone.
			EnvironmentSpecularScale = 1,
			ExposureCompensation = 0.25,
		},
		atmosphere = { Density = 0.38, Offset = 0.24, Color = Color3.fromRGB(196, 74, 106), Decay = Color3.fromRGB(110, 20, 62), Glare = 0.85, Haze = 2.2 },
		grade = { Brightness = 0.01, Contrast = 0.18, Saturation = 0.25, TintColor = Color3.fromRGB(255, 214, 226) },
		bloom = { Intensity = 0.5, Size = 28, Threshold = 0.94 },
	},
}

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

local function safeTween(instance: Instance, goals: { [string]: any }, info: TweenInfo)
	local ok, err = pcall(function()
		TweenService:Create(instance, info, goals):Play()
	end)
	if not ok then
		warn("[ASTREIA.WeatherVisuals] " .. instance.Name .. ": " .. tostring(err))
	end
end

local function applyProfile(weatherId: string, instant: boolean)
	local profile = PROFILES[weatherId] or PROFILES.TwilightCalm
	local info = if instant then TweenInfo.new(0) else TRANSITION
	safeTween(Lighting, profile.lighting, info)
	safeTween(atmosphere, profile.atmosphere, info)
	safeTween(grade, profile.grade, info)
	safeTween(bloom, profile.bloom, info)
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
		Color = Color3.fromRGB(255, 200, 140),
		Size = Vector3.one * 2.4,
		CFrame = CFrame.new(start),
	})
	local a0 = create("Attachment", { Position = Vector3.new(0, 1, 0), Parent = head })
	local a1 = create("Attachment", { Position = Vector3.new(0, -1, 0), Parent = head })
	create("Trail", {
		Attachment0 = a0,
		Attachment1 = a1,
		Color = ColorSequence.new({
			ColorSequenceKeypoint.new(0, Color3.fromRGB(255, 245, 220)),
			ColorSequenceKeypoint.new(0.4, Color3.fromRGB(255, 150, 80)),
			ColorSequenceKeypoint.new(1, Color3.fromRGB(200, 60, 90)),
		}),
		LightEmission = 1,
		LightInfluence = 0,
		Lifetime = 0.8,
		Transparency = NumberSequence.new(0, 1),
		WidthScale = NumberSequence.new(1, 0),
		FaceCamera = true,
		Parent = head,
	})
	create("ParticleEmitter", {
		Name = "Fire",
		Color = ColorSequence.new(Color3.fromRGB(255, 210, 120), Color3.fromRGB(220, 70, 60)),
		LightEmission = 1,
		LightInfluence = 0,
		Size = NumberSequence.new(1.4, 0),
		Transparency = NumberSequence.new(0.2, 1),
		Lifetime = NumberRange.new(0.3, 0.6),
		Rate = 60,
		Speed = NumberRange.new(1, 3),
		SpreadAngle = Vector2.new(30, 30),
		Parent = head,
	})
	create("PointLight", { Color = Color3.fromRGB(255, 160, 90), Brightness = 4, Range = 30, Parent = head })

	local fall = TweenService:Create(head, TweenInfo.new(1.25, Enum.EasingStyle.Quad, Enum.EasingDirection.In), { CFrame = CFrame.new(target) })
	fall:Play()
	fall.Completed:Once(function()
		head.Transparency = 1
		local fire = head:FindFirstChild("Fire") :: ParticleEmitter?
		if fire then
			fire.Enabled = false
		end
		Debris:AddItem(head, 1)
		playWorldSound("StarLand", head, 0.6)

		-- Impact flash
		local flash = fxPart({ Name = "ImpactFlash", Transparency = 1, Size = Vector3.one, CFrame = CFrame.new(target + Vector3.new(0, 1, 0)) })
		local light = create("PointLight", { Color = Color3.fromRGB(255, 170, 100), Brightness = 8, Range = 45, Parent = flash })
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
			Color = Color3.fromRGB(255, 180, 110),
			Transparency = 0.2,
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
				Color = Color3.fromRGB(255, 140, 80),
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
-- Kept near 1 so the green hem and the violet crown keep their hue instead of clipping to cyan/white.
local AURORA_BRIGHTNESS = 1.15
local HEM_GREEN, HEM_TURQUOISE = Color3.fromRGB(80, 255, 170), Color3.fromRGB(60, 235, 215)
local BODY_TURQUOISE = Color3.fromRGB(70, 210, 232)
local VIOLET, MAGENTA_VIOLET = Color3.fromRGB(165, 120, 255), Color3.fromRGB(195, 112, 245)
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
		opacity = { { 0, 0 }, { 0.03, 0.3 }, { 0.08, 0.56 }, { 0.18, 0.44 }, { 0.35, 0.3 }, { 0.6, 0.3 }, { 0.8, 0.28 }, { 0.92, 0.14 }, { 1, 0 } },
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
		opacity = { { 0, 0 }, { 0.04, 0.24 }, { 0.1, 0.42 }, { 0.22, 0.34 }, { 0.4, 0.32 }, { 0.7, 0.32 }, { 0.88, 0.2 }, { 1, 0 } },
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
		Color = Color3.fromRGB(120, 30, 60),
		Size = Vector3.one * size,
		CFrame = moonFacing * CFrame.new(offset.X, offset.Y, -62 + size * 0.25),
	}, 0.35)
end
-- Corona rings
moonPart({
	Name = "MoonCorona",
	Shape = Enum.PartType.Ball,
	Color = Color3.fromRGB(255, 90, 120),
	Size = Vector3.one * 300,
	CFrame = CFrame.new(moonCenter),
}, 0.94)
moonPart({
	Name = "MoonCoronaWide",
	Shape = Enum.PartType.Ball,
	Color = Color3.fromRGB(180, 60, 160),
	Size = Vector3.one * 420,
	CFrame = CFrame.new(moonCenter),
}, 0.97)

local function setMoonDetails(visible: boolean)
	for _, entry in moonParts do
		TweenService:Create(entry.part, TweenInfo.new(5, Enum.EasingStyle.Sine), {
			Transparency = if visible then entry.visible else 1,
		}):Play()
	end
end

-- ============================================================================
-- 5. Event bar (top of screen)
-- ============================================================================

local EVENT_STYLE: { [string]: { label: string, color: Color3, glow: Color3 } } = {
	MeteorShower = { label = "PLUIE DE MÉTÉORES", color = Color3.fromRGB(255, 170, 110), glow = Color3.fromRGB(255, 120, 90) },
	AuroraBorealis = { label = "AURORE BORÉALE", color = Color3.fromRGB(120, 255, 220), glow = Color3.fromRGB(110, 140, 255) },
	BloodMoon = { label = "LUNE DE SANG", color = Color3.fromRGB(255, 110, 120), glow = Color3.fromRGB(200, 40, 80) },
}

local barGui = create("ScreenGui", {
	Name = "AstreiaEventBar",
	ResetOnSpawn = false,
	IgnoreGuiInset = true,
	DisplayOrder = 14,
	ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
	Parent = localPlayer:WaitForChild("PlayerGui"),
})
local barCanvas = create("Frame", { BackgroundTransparency = 1, Parent = barGui })
local barCanvasScale = UIUtil.attachAutoScale(barCanvas)

local isTouchOnly = UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled
local barWidth = if isTouchOnly then 330 else 376
local barHeight = if isTouchOnly then 32 else 36

local bar: Frame = create("Frame", {
	Name = "EventBar",
	BackgroundColor3 = Color3.fromRGB(20, 12, 30),
	AnchorPoint = Vector2.new(0.5, 0),
	-- Sits in the top bar strip, centred between Roblox's corner buttons.
	Position = UDim2.new(0.5, 0, 0, 10),
	Size = UDim2.fromOffset(barWidth, barHeight),
	Visible = false,
	Parent = barCanvas,
}, { UIUtil.corner(UDim.new(1, 0)) })
local barStroke: UIStroke = create("UIStroke", { Thickness = 2, Color = Color3.new(1, 1, 1), Transparency = 0.1, Parent = bar })
local barGradient: UIGradient = create("UIGradient", {
	Color = ColorSequence.new(Color3.fromRGB(60, 20, 40), Color3.fromRGB(20, 12, 30)),
	Rotation = 90,
	Parent = bar,
})
local barLabel: TextLabel = create("TextLabel", {
	BackgroundTransparency = 1,
	Size = UDim2.new(1, if isTouchOnly then -82 else -92, 1, 0),
	Position = UDim2.fromOffset(if isTouchOnly then 16 else 18, 0),
	FontFace = Theme.Fonts.Title,
	Text = "",
	RichText = true,
	TextColor3 = Color3.new(1, 1, 1),
	TextSize = if isTouchOnly then 14 else 16,
	TextTruncate = Enum.TextTruncate.AtEnd,
	TextXAlignment = Enum.TextXAlignment.Left,
	TextStrokeTransparency = 0.5,
	Parent = bar,
})
local barTimer: TextLabel = create("TextLabel", {
	BackgroundTransparency = 1,
	AnchorPoint = Vector2.new(1, 0),
	Position = UDim2.new(1, if isTouchOnly then -14 else -16, 0, 0),
	Size = UDim2.new(0, if isTouchOnly then 60 else 68, 1, 0),
	FontFace = Theme.Fonts.Number,
	Text = "",
	TextColor3 = Color3.new(1, 1, 1),
	TextSize = if isTouchOnly then 14 else 16,
	TextXAlignment = Enum.TextXAlignment.Right,
	Parent = bar,
})
-- Little diamond ornaments on both ends (echo of the reference look)
local diamonds = {}
for _, x in { 0, 1 } do
	table.insert(
		diamonds,
		create("Frame", {
			BackgroundColor3 = Color3.new(1, 1, 1),
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.new(x, 0, 0.5, 0),
			Size = UDim2.fromOffset(12, 12),
			Rotation = 45,
			Parent = bar,
		}, { create("UIStroke", { Color = Color3.fromRGB(20, 12, 30), Thickness = 2 }) })
	)
end
local barScale: UIScale = create("UIScale", { Parent = bar })

local currentState: any = nil
local activeBarTween: Tween? = nil

-- Bottom edge of the bar in screen pixels (0 when hidden): the HUD stacks the
-- weather card, compass and tutorial strip under it (see HUD layoutTopStack).
local function publishBarBottom()
	barGui.Parent:SetAttribute(
		"AstreiaEventBarBottom",
		if bar.Visible then (bar.Position.Y.Offset + bar.Size.Y.Offset) * barCanvasScale.Scale else 0
	)
end
barCanvasScale:GetPropertyChangedSignal("Scale"):Connect(publishBarBottom)

local function multText(value: number): string
	return (string.format("%.2f", value):gsub("%.?0+$", ""):gsub("%.", ","))
end

local function showBar(state: any)
	local style = EVENT_STYLE[state.WeatherId]
	if activeBarTween then
		activeBarTween:Cancel()
		activeBarTween = nil
	end
	if not style then
		if bar.Visible then
			local out = TweenService:Create(barScale, TweenInfo.new(0.25, Enum.EasingStyle.Back, Enum.EasingDirection.In), { Scale = 0 })
			activeBarTween = out
			out:Play()
			out.Completed:Once(function()
				if activeBarTween == out then
					activeBarTween = nil
				end
				local latest = currentState
				if not latest or not EVENT_STYLE[latest.WeatherId] then
					bar.Visible = false
					publishBarBottom()
				end
			end)
		end
		return
	end
	barLabel.Text = string.format(
		'%s  <font color="#FFFFFF">·</font>  <font color="#FFE6A0">CHANCE ×%s</font>',
		style.label,
		multText(state.LuckMultiplier or 1)
	)
	barLabel.TextColor3 = style.color
	barTimer.TextColor3 = style.color
	barStroke.Color = style.color
	barGradient.Color = ColorSequence.new(style.glow:Lerp(Color3.new(0, 0, 0), 0.55), Color3.fromRGB(20, 12, 30))
	for _, d in diamonds do
		d.BackgroundColor3 = style.color
	end
	bar.Visible = true
	publishBarBottom()
	barScale.Scale = 0.6
	local popIn = TweenService:Create(barScale, TweenInfo.new(0.5, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Scale = 1 })
	activeBarTween = popIn
	popIn:Play()
end

task.spawn(function()
	while barGui.Parent do
		task.wait(0.25)
		local state = currentState
		if state and bar.Visible then
			local left = (state.EndsAt or 0) - ClientState.Now()
			barTimer.Text = if left > 0 then UIUtil.formatClock(left) else "…"
			-- Breathing glow on the stroke
			barStroke.Transparency = 0.1 + (math.sin(os.clock() * 3) + 1) * 0.15
		end
	end
end)
UIBus.FocusModeChanged:Connect(function(focused)
	barGui.Enabled = not focused
end)

-- ============================================================================
-- Wiring
-- ============================================================================

local meteorLoopToken = 0

local function onWeather(state: any, isInitial: boolean)
	if type(state) ~= "table" or not state.WeatherId then
		return
	end
	currentState = state
	applyProfile(state.WeatherId, isInitial)
	showBar(state)

	TweenService:Create(auroraValue, TweenInfo.new(if isInitial then 0 else 5, Enum.EasingStyle.Sine), {
		Value = if state.WeatherId == "AuroraBorealis" then 1 else 0,
	}):Play()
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
end

ClientState.WeatherChanged:Connect(onWeather)
local initial = ClientState.GetWeather()
if initial then
	onWeather(initial, true)
end
