--!strict
local AuraKit = require(script.Parent.Parent.AuraKit)
local Meshes = require(script.Parent.Parent.AuraMeshes)
local Textures = require(script.Parent.Parent.AuraTextures)

local ID = "AstralClock"
local V, rgb = Vector3.new, Color3.fromRGB
local TAU = 2 * math.pi
local ramp, envelope = AuraKit.ramp, AuraKit.envelope
local GOLD = rgb(255, 214, 130)
local TEAL = rgb(120, 240, 225)
local ROSE = rgb(255, 170, 205)
local IVORY = rgb(255, 246, 221)
local INDIGO = rgb(167, 146, 255)
local NIGHT = rgb(29, 23, 55)
local PIN_SPREAD = Vector2.new(12, 12)
local FACE_FLIP = CFrame.Angles(0, math.pi, 0)
local HORIZONTAL_MESH = CFrame.Angles(-math.pi / 2, 0, 0)
-- About 15.5 studs above the feet; tilt away from the trailing camera to reduce vertical crop.
local CLOCK_POSE = CFrame.new(0, 12.5, -9) * CFrame.Angles(0, math.rad(25), 0) * CFrame.Angles(math.rad(-34), 0, 0)
local COMPACT_HALO = NumberSequence.new(0.74)
local HOUR_RADIUS = 10.65
local RAY_START, RAY_STAGGER = 1.6, 0.115
local WAVE_START, CORONA_START, STARFALL_START = 2.8, 3.06, 4

local DIALS: { AuraKit.SigilLayer } = {
	{ texture = Textures.LibCompass, diameter = 22, color = GOLD, speed = 0.044, opacity = 0.78 },
	{ texture = Textures.LibRomanDial, diameter = 15, color = TEAL, speed = -0.069, opacity = 0.66 },
	{ texture = Textures.LibInnerSeal, diameter = 9, color = IVORY, speed = 0.092, opacity = 0.51 },
}
local RINGS = {
	{ radius = 10.5, color = GOLD, inlay = rgb(116, 65, 36), size = 1.96, yaw = 0.53, tilt = 0.49, spin = 0.14, speed = 0.38, phase = 0.62 },
	{ radius = 9.2, color = TEAL, inlay = rgb(30, 94, 103), size = 1.80, yaw = -0.76, tilt = -0.78, spin = -0.20, speed = -0.48, phase = 2.71 },
	{ radius = 7.8, color = ROSE, inlay = rgb(114, 55, 96), size = 1.64, yaw = 1.33, tilt = 1.12, spin = 0.26, speed = 0.59, phase = 4.86 },
}
local HANDS = {
	{ id = Meshes.HourHand, name = "Hour", reach = 3.92, speed = TAU / 104, phase = 4.18, depth = 0.34, color = GOLD },
	{ id = Meshes.MinuteHand, name = "Minute", reach = 5.18, speed = TAU / 20, phase = 0.98, depth = 0.49, color = IVORY },
}
local VORTEX = {
	{ id = "rbxassetid://2855431753", size = V(12.8 / 13.6, 1.4 / 2.56, 12.8 / 13.96), h = 0.85, spin = -0.29, color = INDIGO, opacity = 0.55 },
	{ id = "rbxassetid://3454554153", size = V(19 / 10.09, 1.52 / 2.37, 19 / 10.04), h = 2.45, spin = 0.18, color = TEAL, opacity = 0.36 },
}

local WISP_FADE = NumberSequence.new({
	NumberSequenceKeypoint.new(0, 1), NumberSequenceKeypoint.new(0.25, 0.8),
	NumberSequenceKeypoint.new(0.7, 0.86), NumberSequenceKeypoint.new(1, 1),
})
local STAR_FADE = NumberSequence.new({
	NumberSequenceKeypoint.new(0, 1), NumberSequenceKeypoint.new(0.26, 0.31),
	NumberSequenceKeypoint.new(0.68, 0.51), NumberSequenceKeypoint.new(1, 1),
})
local CLOUDS: { AuraKit.ParticleSpec } = {
	{
		texture = Textures.LibRisingWisp, color = ColorSequence.new(TEAL, rgb(142, 113, 250)), rate = 8, size = 4.05,
		life = NumberRange.new(3.55, 4.6), speed = NumberRange.new(4.4, 5.2), spread = PIN_SPREAD,
		brightness = 0.5, locked = true, drag = 0.10, acceleration = Vector3.zero,
		lightEmission = 0.55, fade = WISP_FADE,
		flipbook = { layout = Enum.ParticleFlipbookLayout.Grid2x2, mode = Enum.ParticleFlipbookMode.Loop, framerate = NumberRange.new(1.7, 2.5), randomStart = true },
	},
	{
		texture = Textures.LibRisingCloud, color = ColorSequence.new(rgb(145, 105, 242), TEAL), rate = 7, size = 4.7,
		life = NumberRange.new(3.8, 4.7), speed = NumberRange.new(4.2, 4.9), spread = PIN_SPREAD,
		brightness = 0.5, locked = true, fullOnly = true, drag = 0.09, acceleration = Vector3.zero,
		lightEmission = 0.55, fade = WISP_FADE,
		flipbook = { layout = Enum.ParticleFlipbookLayout.Grid2x2, mode = Enum.ParticleFlipbookMode.Loop, framerate = NumberRange.new(1.5, 2.2), randomStart = true },
	},
}
local STARS: AuraKit.ParticleSpec = {
	texture = Textures.LibFourPoint, color = ColorSequence.new(IVORY, TEAL), rate = 11, size = 0.79,
	life = NumberRange.new(2.05, 2.6), speed = NumberRange.new(2.5, 4.1), spread = Vector2.new(30, 30),
	brightness = 0.82, locked = true, drag = 0.37, acceleration = V(0, 0.32, 0), lightEmission = 1, fade = STAR_FADE,
	flipbook = {
		layout = Enum.ParticleFlipbookLayout.Grid4x4, mode = Enum.ParticleFlipbookMode.Loop,
		framerate = NumberRange.new(2.4, 3), randomStart = true,
	},
}
local GLITTER: AuraKit.ParticleSpec = {
	texture = Textures.Sparkle, color = ColorSequence.new(IVORY, GOLD), rate = 5, size = 0.39,
	life = NumberRange.new(1.55, 1.8), speed = NumberRange.new(0.15, 0.52), spread = Vector2.new(65, 65),
	brightness = 0.98, locked = true, fullOnly = true, acceleration = V(0, 0.22, 0), fade = STAR_FADE,
}
local RAIN: AuraKit.ParticleSpec = {
	texture = Textures.LibStarRain, color = ColorSequence.new(GOLD, IVORY), rate = 0, size = 1.0,
	life = NumberRange.new(3.6, 4.05), speed = NumberRange.new(4.9, 6.1), spread = Vector2.new(9, 9),
	brightness = 0.8, direction = Enum.NormalId.Bottom, drag = 0.06, acceleration = V(0, -1.05, 0),
	lightEmission = 1, fade = STAR_FADE,
	flipbook = {
		layout = Enum.ParticleFlipbookLayout.Grid4x4, mode = Enum.ParticleFlipbookMode.Loop,
		framerate = NumberRange.new(2.4, 3), randomStart = true,
	},
}

local function orbit(angle: number): Vector3
	return V(math.cos(angle), 0, -math.sin(angle))
end

type Motion = { time: number, orbitTime: number, dt: number, align: number, started: boolean, eclipse: number }

local function timeline(scene: AuraKit.Scene, event: AuraKit.Signature): Motion
	local motion: Motion = { time = 0, orbitTime = 0, dt = 0, align = 0, started = false, eclipse = 0 }
	local lastTime, lastAge = 0, -1
	table.insert(scene.layers, function(frame)
		local age = event.age
		motion.dt = if frame.calm then 0 else frame.time - lastTime
		motion.time += motion.dt
		motion.align = envelope(age, 1, 2.95, 4)
		motion.orbitTime += motion.dt * (1 - motion.align) ^ 2
		motion.eclipse = envelope(age - 2.4, 0.4, 2.98 - 2.4, 4 - 2.4)
		motion.started = age >= 0 and lastAge < 0
		lastTime, lastAge = frame.time, age
	end)
	return motion
end

local function feather(beam: Beam)
	beam.Texture = Textures.BeamFeather
	beam.TextureMode = Enum.TextureMode.Stretch
	beam.TextureLength = 1
	beam.TextureSpeed = 0
end

type LightArc = { knot: Attachment, core: Beam, glow: Beam }

local function lightRing(part: Part, name: string, color: Color3, width: number, haze: number): { LightArc }
	local knots: { Attachment } = {}
	for i = 1, 4 do
		knots[i] = AuraKit.pin(part, name .. "Knot", Vector3.zero)
	end
	local arcs: { LightArc } = {}
	local hot = ColorSequence.new(IVORY)
	local soft = ColorSequence.new(color)
	local line = NumberSequence.new(0.16)
	for i, knot in knots do
		local nextKnot = knots[i % 4 + 1]
		local core = AuraKit.beam(part, knot, nextKnot, hot, width, width, line)
		local glow = AuraKit.beam(part, knot, nextKnot, soft, haze, haze, COMPACT_HALO)
		core.Name, glow.Name = name .. "Core", name .. "Glow"
		core.Segments, glow.Segments = 16, 16
		core.LightEmission, glow.LightEmission = 1, 1
		core.Enabled, glow.Enabled = false, false
		feather(glow)
		arcs[i] = { knot = knot, core = core, glow = glow }
	end
	return arcs
end

local function shapeRing(arcs: { LightArc }, pose: CFrame, radius: number)
	local handle = radius * 0.55228475
	for i, arc in arcs do
		local angle = (i - 1) * TAU / 4
		local x, y = math.cos(angle), math.sin(angle)
		local radial = V(x, y, 0)
		arc.knot.CFrame = pose * CFrame.fromMatrix(radial * radius, V(-y, x, 0), radial)
		arc.core.CurveSize0, arc.core.CurveSize1 = handle, handle
		arc.glow.CurveSize0, arc.glow.CurveSize1 = handle, handle
	end
end

local function lightRingAlpha(arcs: { LightArc }, alpha: number)
	local visible = alpha > 0
	for _, arc in arcs do
		arc.core.Enabled, arc.glow.Enabled = visible, visible
		if visible then
			arc.core.Brightness, arc.glow.Brightness = alpha, alpha
		end
	end
end

local function floorLayers(scene: AuraKit.Scene, ground: AuraKit.Ground, event: AuraKit.Signature, motion: Motion)
	local plate = ground.anchor.Parent :: Part
	local galaxyPart = AuraKit.carrier(scene.container, "Galaxy")
	local galaxy = AuraKit.additiveCard(galaxyPart, "GalaxyDisc", Textures.LibGalaxy, Vector2.one * 30, INDIGO, CFrame.identity)
	galaxy.Transparency = NumberSequence.new(0.3)
	local dustPart = AuraKit.carrier(scene.container, "GalaxyDust")
	local dust = AuraKit.additiveCard(dustPart, "Counterspiral", Textures.LibGalaxy, Vector2.one * 26, TEAL, CFrame.identity)
	dust.Transparency = NumberSequence.new(0.56)
	local dials: { ImageHandleAdornment } = {}
	for i, spec in DIALS do
		dials[i] = AuraKit.image(plate, "GroundDial", spec.texture, Vector2.one * spec.diameter, spec.color)
	end
	local hours: { { shaft: Beam, core: Beam, root: Attachment, tip: Attachment, star: ImageHandleAdornment, flare: ImageHandleAdornment } } = {}
	local rayFade = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.17), NumberSequenceKeypoint.new(0.37, 0.31),
		NumberSequenceKeypoint.new(0.74, 0.67), NumberSequenceKeypoint.new(1, 1),
	})
	for i = 1, 12 do
		local a = AuraKit.pin(plate, "HourFoot", Vector3.zero)
		local b = AuraKit.pin(plate, "HourTip", Vector3.zero)
		local shaft = AuraKit.beam(plate, a, b, ColorSequence.new(GOLD, INDIGO), 0.88, 0.15, rayFade)
		local core = AuraKit.beam(plate, a, b, ColorSequence.new(IVORY, GOLD), 0.14, 0.045, rayFade)
		shaft.Name, core.Name = "MidnightRay", "MidnightRayCore"
		shaft.Segments, core.Segments = 6, 6
		shaft.LightEmission, core.LightEmission = 1, 1
		shaft.Enabled, core.Enabled = false, false
		feather(shaft)
		local accent = if i % 3 == 1 then IVORY else GOLD
		local star = AuraKit.image(plate, "HourStar", Textures.StarPoint, Vector2.one * 0.82, accent)
		local flare = AuraKit.image(plate, "HourFlare", Textures.Sparkle, Vector2.one * 1.9, GOLD)
		hours[i] = { shaft = shaft, core = core, root = a, tip = b, star = star, flare = flare }
	end
	local wave = AuraKit.mesh(scene, "MidnightShockwave", {
		id = "rbxassetid://1638897353", scale = Vector3.one, color = rgb(217, 168, 255), texture = Textures.LibEnergyWind, gain = 2,
	})
	local waveEdge = lightRing(plate, "ShockwaveEdge", INDIGO, 0.09, 0.73)
	table.insert(scene.layers, function(frame)
		local visible = ground.visible
		local t, age = motion.time, event.age
		local waveAge = age - WAVE_START
		local surge = if visible then envelope(waveAge, 0.4, 0.62, 1.52) else 0
		galaxy.Enabled = visible and frame.lod < 2
		dust.Enabled = visible and frame.lod == 0
		if galaxy.Enabled then
			galaxyPart.CFrame = plate.CFrame * CFrame.new(0, 0, -0.015) * CFrame.Angles(0, 0, t * 0.041)
			galaxy.Brightness = 1.15 + 0.62 * surge
		end
		if dust.Enabled then
			dustPart.CFrame = plate.CFrame * CFrame.new(0, 0, -0.022) * CFrame.Angles(0, 0, 1.26 - t * 0.068)
			dust.Brightness = 0.86 + 0.34 * surge
		end
		for i, image in dials do
			image.Visible = visible
			if visible then
				local spec = DIALS[i]
				image.CFrame = CFrame.new(0, 0, -0.035 * i) * CFrame.Angles(0, 0, t * spec.speed)
				image.Transparency = 1 - spec.opacity * (0.95 + 0.05 * math.cos(t * 0.78 + i))
			end
		end
		local diameter = 5 + 25 * ramp(waveAge, 0.16, 1.42)
		if wave then
			wave.part.Transparency = 1 - 0.65 * surge
			if surge > 0 then
				wave.part.CFrame = plate.CFrame * CFrame.new(0, 0, -0.28) * HORIZONTAL_MESH
				wave.mesh.Scale = V(diameter / 7.91, 1.12, diameter / 8.02)
			end
		end
		if surge > 0 then
			shapeRing(waveEdge, CFrame.new(0, 0, -0.36), diameter * 0.5)
		end
		lightRingAlpha(waveEdge, 0.91 * surge)
		local marks = visible and frame.lod < 2
		local facing = if marks then AuraKit.cameraSpace(plate, frame) else CFrame.identity
		for i, hour in hours do
			local localAge = age - RAY_START - (i - 1) * RAY_STAGGER
			local glow = if visible then envelope(localAge, 0.4, 0.60, 1.37) else 0
			local show = marks and (frame.lod == 0 or i % 3 == 1)
			hour.star.Visible = show
			hour.flare.Visible = glow > 0
			hour.shaft.Enabled, hour.core.Enabled = glow > 0, glow > 0
			if not show and glow <= 0 then
				continue
			end
			local angle = (i - 1) * TAU / 12 - t * DIALS[1].speed
			local radial = V(math.sin(angle), math.cos(angle), 0)
			local base = radial * HOUR_RADIUS - Vector3.zAxis * 0.24
			if show then
				hour.star.CFrame = CFrame.new(base - Vector3.zAxis * 0.12) * facing
				hour.star.Transparency = 0.24 + 0.16 * math.cos(t * 0.94 + i) - 0.08 * glow
			end
			if glow > 0 then
				local rise = ramp(localAge, 0, 0.54)
				hour.root.Position = base
				hour.tip.Position = base + radial * 0.82 * rise - Vector3.zAxis * 14 * rise
				hour.shaft.Brightness, hour.core.Brightness = 1.36 * glow, 1.18 * glow
				hour.flare.CFrame = CFrame.new(base - Vector3.zAxis * 0.18) * facing
				hour.flare.Transparency = 1 - 0.91 * glow
			end
		end
	end)
end

local function planetTrail(planet: Part, color: Color3, size: number): Trail
	local trail = Instance.new("Trail")
	trail.Name = "PlanetEphemeris"
	trail.Attachment0 = AuraKit.pin(planet, "WakeTop", V(0, size * 0.24, 0))
	trail.Attachment1 = AuraKit.pin(planet, "WakeBottom", V(0, -size * 0.24, 0))
	trail.FaceCamera = true
	trail.Color = ColorSequence.new(color, INDIGO)
	trail.LightEmission = 1
	trail.LightInfluence = 0
	trail.Brightness = 1.24
	trail.Texture = Textures.BeamFeather
	trail.TextureMode = Enum.TextureMode.Stretch
	trail.Transparency = NumberSequence.new(0.20, 1)
	trail.WidthScale = NumberSequence.new(1, 0.09)
	trail.Lifetime = 1.22
	trail.MinLength = 0.07
	trail.Enabled = false
	trail.Parent = planet
	return trail
end

local function armillary(scene: AuraKit.Scene, motion: Motion)
	for i, spec in RINGS do
		local scale = Vector3.one * spec.radius
		local ring = AuraKit.mesh(scene, "ArmillaryRingFine", { id = Meshes.ArmillaryRingFine, scale = scale, color = spec.color })
		local inlay = if ring then AuraKit.mesh(scene, "ArmillaryInlay", { id = Meshes.ArmillaryRingFineInlay, scale = scale, color = spec.inlay }) else nil
		local edge = if ring then lightRing(ring.part, "ArmillaryEdge", spec.color, 0.062, 0.66) else nil
		if ring and edge then
			ring.part.Transparency = 0
			shapeRing(edge, HORIZONTAL_MESH:Inverse(), spec.radius * 1.004)
			for j = 1, 2 do
				local pin = AuraKit.pin(ring.part, "EngravingGlitter", orbit(j * math.pi + spec.phase) * spec.radius)
				AuraKit.sparkles(scene, pin, GLITTER)
			end
		end
		local planet = AuraKit.mesh(scene, "RingedPlanet", { id = Meshes.RingedPlanet, scale = Vector3.one * spec.size, color = spec.color })
		local trail = if planet then planetTrail(planet.part, spec.color, spec.size) else nil
		local glow = if planet then AuraKit.image(planet.part, "PlanetGlow", Textures.NebulaCloud, Vector2.one * (spec.size * 2.15), spec.color) else nil
		if glow then
			glow.Transparency = 0.53
		end
		local target = 0
		local wasDetailed = false
		table.insert(scene.layers, function(frame)
			local t, align = motion.orbitTime, motion.align
			local yaw = spec.yaw + 0.22 * math.sin(t * 0.17 + spec.phase)
			local level = frame.heading * CFrame.new(0, 2.75, 0)
			local plane = level * CFrame.Angles(0, yaw, 0) * CFrame.Angles(spec.tilt * (1 - align), 0, 0)
			local detailed = frame.lod < 2
			if ring then
				local pose = plane * CFrame.Angles(0, t * spec.spin, 0)
				ring.part.CFrame = pose
				if inlay then
					if detailed ~= wasDetailed then
						inlay.part.Transparency = if detailed then 0 else 1
					end
					if detailed then
						inlay.part.CFrame = pose
					end
				end
				if edge and detailed ~= wasDetailed then
					lightRingAlpha(edge, if detailed then 0.74 else 0)
				end
			end
			wasDetailed = detailed
			if planet and trail and glow then
				planet.part.Transparency = if detailed then 0 else 1
				glow.Visible = detailed
				local enabled = frame.lod == 0 and not frame.calm
				if trail.Enabled and not enabled then
					trail:Clear()
				end
				trail.Enabled = enabled
				local phase = spec.phase + t * spec.speed
				if motion.started then
					target = TAU * math.round((phase + yaw) / TAU)
				end
				if detailed then
					local angle = phase + (target - yaw - phase) * align
					local p = orbit(angle) * (spec.radius * 0.968) + V(0, 0.51, 0)
					planet.part.CFrame = plane * CFrame.new(p) * CFrame.Angles(0.44 + i * 0.23, t * 0.33, 0.22)
					local facing = AuraKit.cameraSpace(planet.part, frame)
					glow.CFrame = CFrame.new(-facing.ZVector * (spec.size * 0.23)) * facing
				end
			end
		end)
	end
end

local function midnightMarker(scene: AuraKit.Scene): (Part, { TextLabel })
	local marker = AuraKit.carrier(scene.container, "MidnightMarker")
	marker.Size = V(1.94, 0.88, 1.17)
	local labels: { TextLabel } = {}
	for i, side in { Enum.NormalId.Front, Enum.NormalId.Back } do
		local surface = Instance.new("SurfaceGui")
		surface.Face = side
		surface.LightInfluence = 0
		surface.SizingMode = Enum.SurfaceGuiSizingMode.FixedSize
		surface.CanvasSize = Vector2.new(194, 88)
		local label = Instance.new("TextLabel")
		label.Size = UDim2.fromScale(1, 1)
		label.BackgroundTransparency = 1
		label.Text = "XII"
		label.Font = Enum.Font.Garamond
		label.TextScaled = true
		label.TextColor3 = IVORY
		label.TextStrokeColor3 = NIGHT
		label.TextStrokeTransparency = 0.11
		label.Parent = surface
		surface.Parent = marker
		labels[i] = label
	end
	return marker, labels
end

local function greatClock(scene: AuraKit.Scene, event: AuraKit.Signature, motion: Motion)
	local face = AuraKit.carrier(scene.container, "GreatClock")
	local backplate = AuraKit.carrier(scene.container, "MidnightEnamel")
	backplate.Shape = Enum.PartType.Cylinder
	backplate.Size = V(0.24, 10.45, 10.45)
	backplate.Color = NIGHT
	backplate.Transparency = 0
	local bezel = AuraKit.mesh(scene, "ClockBezel", { id = Meshes.ArmillaryRingFine, scale = V(6.08, 3.8, 6.08), color = GOLD })
	local rim = AuraKit.doubleCard(face, "OrnateRim", Textures.LibClockDial, Vector2.one * 12.2, IVORY, 0.155)
	local numbers = AuraKit.doubleCard(face, "ClockNumerals", Textures.LibRomanDial, Vector2.one * 10.1, GOLD, 0.21)
	local halo = AuraKit.doubleCard(face, "EtchedHalo", Textures.LibHalo, Vector2.one * 14.5, INDIGO, 0.18)
	local pivot = AuraKit.doubleCard(face, "IvoryPivot", Textures.StarPoint, Vector2.one * 1.29, IVORY, 0.68)
	local marker, labels = midnightMarker(scene)
	local hub = AuraKit.carrier(scene.container, "ClockHub")
	hub.Shape = Enum.PartType.Ball
	hub.Size = V(0.37, 0.37, 1.22)
	hub.Color = IVORY
	hub.Material = Enum.Material.Neon
	local bell = lightRing(face, "BellCorona", rgb(208, 171, 255), 0.115, 1.12)
	local aura = AuraKit.additiveCard(face, "DialAura", Textures.NebulaCloud, Vector2.one * 18.1, INDIGO, CFrame.identity)
	aura.Transparency = NumberSequence.new(0.48)
	local heart: { Beam } = {}
	local corona: { Beam } = {}
	for side, base in { CFrame.identity, FACE_FLIP } do
		heart[side] = AuraKit.additiveCard(face, "StellarHeart", Textures.LibStellarHeart, Vector2.one * 5.2,
			rgb(147, 153, 235), base * CFrame.new(0, 0, -0.26) * CFrame.Angles(0, 0, 0.16 * side))
		corona[side] = AuraKit.additiveCard(face, "EclipseCorona", Textures.LibCorona, Vector2.one * 13.7,
			rgb(152, 165, 250), base * CFrame.new(0, 0, -0.29))
	end
	table.insert(scene.layers, function(frame)
		local dim = motion.eclipse
		local pose = frame.heading * CLOCK_POSE
		face.CFrame = pose
		backplate.CFrame = pose * CFrame.Angles(0, math.pi / 2, 0)
		backplate.Color = NIGHT:Lerp(rgb(7, 6, 19), dim)
		marker.CFrame = pose * CFrame.new(0, 5.34, 0)
		hub.CFrame = pose
		hub.Transparency = 0.06 + 0.86 * dim
		for _, label in labels do
			label.TextTransparency = 0.85 * dim
			label.TextStrokeTransparency = 0.11 + 0.89 * dim
		end
		if bezel then
			bezel.part.CFrame = pose * HORIZONTAL_MESH
			bezel.part.Transparency = 0
			bezel.part.Color = GOLD:Lerp(rgb(76, 44, 58), dim)
		end
		local details = frame.lod < 2
		aura.Enabled = details
		aura.Brightness = 1.0 * (1 - 0.82 * dim)
		local bellAge = event.age - CORONA_START
		local release = envelope(bellAge, 0.4, 0.52, 1.54)
		if release > 0 then
			shapeRing(bell, CFrame.identity, 6.1 + 6.65 * ramp(bellAge, 0.1, 1.51))
		end
		lightRingAlpha(bell, 1.72 * release)
		local side = if face.CFrame.LookVector:Dot(frame.camera.Position - face.Position) >= 0 then 1 else 2
		for i, image in rim do
			image.Visible = true
			image.Transparency = 0.10 + 0.75 * dim
			numbers[i].Visible = true
			numbers[i].Transparency = 0.25 + 0.68 * dim
			halo[i].Visible = details
			halo[i].Transparency = 0.70 + 0.26 * dim
			pivot[i].Visible = details
			pivot[i].Transparency = 0.12 + 0.82 * dim
			heart[i].Enabled = details and i == side
			heart[i].Brightness = (0.50 + 0.1 * math.sin(motion.time * 0.74)) * (1 - 0.94 * dim)
			corona[i].Enabled = dim > 0 and i == side
			corona[i].Brightness = 0.92 * dim
		end
	end)
	for _, spec in HANDS do
		local handSpec = { id = spec.id, scale = V(spec.reach * 0.87, spec.reach, spec.reach * 0.75), color = spec.color }
		local front = AuraKit.mesh(scene, spec.name .. "Front", handSpec)
		local back = AuraKit.mesh(scene, spec.name .. "Back", handSpec)
		if not front or not back then
			continue
		end
		local angle, start, aim = spec.phase, spec.phase, 0
		local frontShift = CFrame.new(0, 0, -spec.depth)
		local backShift = FACE_FLIP * frontShift
		table.insert(scene.layers, function()
			local age = event.age
			if motion.started then
				start = angle % TAU
				aim = TAU
			end
			if age >= 0 and age < 3.1 then
				angle = start + (aim - start) * ramp(age, 0, 0.98)
			else
				local restart = if age < 0 then 1 else ramp(age, 3.1, 4)
				angle += spec.speed * motion.dt * restart
			end
			local rotation = CFrame.Angles(0, 0, angle)
			local color = spec.color:Lerp(rgb(88, 59, 84), motion.eclipse)
			front.part.CFrame = face.CFrame * frontShift * rotation
			back.part.CFrame = face.CFrame * backShift * rotation
			front.part.Color, back.part.Color = color, color
			front.part.Transparency, back.part.Transparency = 0, 0
		end)
	end
end

local function skyLayers(scene: AuraKit.Scene, ground: AuraKit.Ground, event: AuraKit.Signature, motion: Motion)
	local well = AuraKit.carrier(scene.container, "Lightwell")
	local foot = AuraKit.pin(well, "WellFoot", V(0, 0.18, 0))
	local top = AuraKit.pin(well, "WellTop", V(0, 22.4, -3.45))
	local shaft = AuraKit.beam(well, foot, top, ColorSequence.new(TEAL, INDIGO), 5.6, 1.25, NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.92), NumberSequenceKeypoint.new(0.21, 0.49),
		NumberSequenceKeypoint.new(0.72, 0.63), NumberSequenceKeypoint.new(1, 1),
	}))
	shaft.Name = "WellLight"
	feather(shaft)
	shaft.Segments = 9
	shaft.LightEmission = 1
	shaft.Brightness = 1.28
	shaft.Enabled = false
	local helix = AuraKit.carrier(scene.container, "SmokeHelix")
	local whirl: { AuraKit.MeshLayer? } = {}
	for i, spec in VORTEX do
		whirl[i] = AuraKit.mesh(scene, "EnergyVortex", {
			id = spec.id, scale = spec.size, color = spec.color, texture = Textures.LibEnergyWind, gain = 1.82,
		})
	end
	table.insert(scene.layers, function(frame)
		local visible = ground.visible and frame.lod < 2
		shaft.Enabled = visible
		if visible then
			local floor = ground.anchor.WorldPosition + frame.heading.LookVector * 5.55
			well.CFrame = frame.heading.Rotation + floor
			helix.CFrame = well.CFrame * CFrame.Angles(0.156, 0, 0) * CFrame.Angles(0, motion.time * 0.48, 0)
		end
		for i, layer in whirl do
			local spec = VORTEX[i]
			if layer then
				local show = visible and (frame.lod == 0 or i == 1)
				layer.part.Transparency = if show then 1 - spec.opacity * (1 - 0.18 * motion.align) else 1
				if show then
					local t = motion.orbitTime
					local base = if i == 1
						then (ground.anchor.Parent :: Part).CFrame * HORIZONTAL_MESH
						else frame.heading * CFrame.new(0, 0, -0.56)
					layer.part.CFrame = base * CFrame.new(0, spec.h, 0) * CFrame.Angles(0, t * spec.spin, 0)
					layer.mesh.Scale = spec.size * (1 + 0.035 * math.sin(t * 0.82 + i))
				end
			end
		end
	end)
	local function onFloor(): boolean
		return ground.visible
	end
	for i, spec in CLOUDS do
		local angle = (i - 1) * math.pi + 0.46
		local smoke = AuraKit.pin(helix, "RisingSmoke", orbit(angle) * (1.72 + i * 0.18) + V(0, i * 1.25, 0))
		smoke.CFrame *= CFrame.Angles(0, angle, 0) * CFrame.Angles(0, 0, 0.29)
		AuraKit.sparkles(scene, smoke, spec, onFloor)
	end
	for i = 1, 3 do
		local star = AuraKit.pin(helix, "VortexStars", orbit(i * TAU / 3) * (2.65 + 0.21 * i) + V(0, i * 2.4, 0))
		AuraKit.sparkles(scene, star, STARS, onFloor)
	end
	for i = 1, 8 do
		local p = orbit(i * TAU / 8 + 0.21) * (7.2 + (i % 3) * 2.05) + V(0, 17.6 + (i % 2) * 2.0, -2.2)
		AuraKit.burst(scene, AuraKit.pin(scene.body, "MidnightStarfall", p), RAIN, event, STARFALL_START + (i % 4) * 0.22, 14)
	end
end

local function build(character: Model, ctx: AuraKit.Context): AuraKit.Handle
	local scene = AuraKit.new(ID)
	-- The geometry resumes at four seconds; keep the event alive long enough to cross the starfall cue.
	local event = AuraKit.signature(scene, NumberRange.new(12, 15), 6)
	local motion = timeline(scene, event)
	local ground = AuraKit.ground(scene, character, 15)
	floorLayers(scene, ground, event, motion)
	armillary(scene, motion)
	greatClock(scene, event, motion)
	skyLayers(scene, ground, event, motion)
	return AuraKit.mount(scene, character, ctx)
end

return { Id = ID, Name = "Horloge des Astres", Tier = 6, build = build }
