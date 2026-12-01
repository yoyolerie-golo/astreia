--!strict
--[[
	ASTREIA - Weather visuals (V3 Phase 2)

	Owner of the LOCAL Lighting / Atmosphere / colour grading during weather
	events (Ambience.client keeps the music, SkyFX.client keeps fireflies,
	meteor streaks, aurora ribbons and the moon body). Smooth TweenService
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
			Ambient = Color3.fromRGB(30, 58, 80),
			OutdoorAmbient = Color3.fromRGB(62, 118, 140),
			ColorShift_Top = Color3.fromRGB(130, 255, 225),
			ColorShift_Bottom = Color3.fromRGB(70, 60, 150),
			EnvironmentSpecularScale = 0.9,
			ExposureCompensation = 0.2,
		},
		atmosphere = { Density = 0.3, Offset = 0.18, Color = Color3.fromRGB(88, 198, 192), Decay = Color3.fromRGB(40, 78, 128), Glare = 0.3, Haze = 1.4 },
		grade = { Brightness = 0.03, Contrast = 0.12, Saturation = 0.22, TintColor = Color3.fromRGB(220, 255, 250) },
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
-- 3. Aurora curtains (waving Beams, on top of SkyFX ribbons)
-- ============================================================================

local center = Vector3.zero
for _, island in Config.Islands do
	center += island.Center
end
center /= math.max(1, #Config.Islands)

type Curtain = { beam: Beam, base0: number, base1: number, phase: number }
local curtains: { Curtain } = {}
local auroraAnchor = fxPart({
	Name = "AuroraCurtains",
	Transparency = 1,
	Size = Vector3.one,
	CFrame = CFrame.new(center + Vector3.new(80, 330, -520)),
})
local CURTAIN_COLORS = {
	ColorSequence.new({
		ColorSequenceKeypoint.new(0, Color3.fromRGB(90, 255, 210)),
		ColorSequenceKeypoint.new(0.5, Color3.fromRGB(110, 200, 255)),
		ColorSequenceKeypoint.new(1, Color3.fromRGB(180, 120, 255)),
	}),
	ColorSequence.new(Color3.fromRGB(120, 255, 200), Color3.fromRGB(80, 160, 255)),
	ColorSequence.new(Color3.fromRGB(200, 130, 255), Color3.fromRGB(90, 230, 220)),
}
for i = 1, 3 do
	local a0 = create("Attachment", { Position = Vector3.new(-560 + i * 50, i * 30, i * 40), Parent = auroraAnchor })
	local a1 = create("Attachment", { Position = Vector3.new(560 - i * 40, -i * 20, -i * 30), Parent = auroraAnchor })
	local beam: Beam = create("Beam", {
		Name = "Curtain" .. i,
		Attachment0 = a0,
		Attachment1 = a1,
		Color = CURTAIN_COLORS[i],
		Transparency = NumberSequence.new(1),
		LightEmission = 1,
		LightInfluence = 0,
		Width0 = 120 - i * 15,
		Width1 = 140 - i * 20,
		CurveSize0 = 160,
		CurveSize1 = -140,
		Segments = 80,
		FaceCamera = false,
		Parent = auroraAnchor,
	})
	table.insert(curtains, { beam = beam, base0 = 160 + i * 25, base1 = -140 - i * 20, phase = i * 1.3 })
end

local function curtainTransparency(level: number): NumberSequence
	local core = 1 - 0.38 * level
	return NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1),
		NumberSequenceKeypoint.new(0.25, core),
		NumberSequenceKeypoint.new(0.75, math.min(1, core + 0.05)),
		NumberSequenceKeypoint.new(1, 1),
	})
end

local HIDDEN_TRANSPARENCY = NumberSequence.new(1)
local auroraLevel = 0 -- 0 hidden .. 1 visible (tweened through a NumberValue)
local auroraValue = create("NumberValue", { Value = 0 })
auroraValue.Changed:Connect(function(v: number)
	auroraLevel = v
	local transparency = if v <= 0.001 then HIDDEN_TRANSPARENCY else curtainTransparency(v)
	for _, c in curtains do
		c.beam.Transparency = transparency
	end
end)

RunService.RenderStepped:Connect(function()
	if auroraLevel <= 0.001 then
		return
	end
	local t = os.clock()
	local sway = if Settings.reducedMotion() then 0.3 else 1
	for _, c in curtains do
		c.beam.CurveSize0 = c.base0 + math.sin(t * 0.35 + c.phase) * 70 * sway
		c.beam.CurveSize1 = c.base1 + math.cos(t * 0.28 + c.phase) * 60 * sway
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
UIUtil.attachAutoScale(barCanvas)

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
