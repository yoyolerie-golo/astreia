--!strict
local AuraKit = require(script.Parent.Parent.AuraKit)
local AuraTextures = require(script.Parent.Parent.AuraTextures)

local ID = "FirmamentWolf"
local V = Vector3.new
local rgb = Color3.fromRGB
local BLUE = rgb(100, 145, 245)
local VIOLET = rgb(148, 127, 232)
local TURQUOISE = rgb(103, 226, 234)
local GOLD = rgb(255, 202, 121)
local ROSE = rgb(231, 141, 197)
local ICE = rgb(215, 249, 255)
local IVORY = rgb(255, 239, 211)
local NEBULA = if AuraTextures.NebulaCloud ~= "" then AuraTextures.NebulaCloud else "rbxasset://textures/particles/smoke_main.dds"
local FEATHER = AuraTextures.BeamFeather
local TAU = 2 * math.pi
local SCALE = 1.48
local STRIDE = 1.68
local SMALL, MEDIUM, MAJOR = 0.88, 1.45, 2.55

local function star(x: number, y: number, z: number, size: number?, color: Color3?): AuraKit.Star
	return { position = V(x, y, z) * SCALE, size = size, color = color }
end

-- The wolf runs toward -X. The near and far limbs sit on opposite sides of its chest and hips.
local Rest: { [string]: AuraKit.Star } = {
	Nose = star(-7.74, 1.14, 0.18, MAJOR, ICE),
	Bridge = star(-6.60, 1.49, 0.35, SMALL),
	Brow = star(-6.00, 2.32, 0.43),
	NearEar = star(-5.83, 3.78, 0.64, MEDIUM, ICE),
	Skull = star(-4.84, 2.44, 0.29),
	FarEar = star(-4.34, 3.52, -0.62, SMALL, VIOLET),
	Eye = star(-5.92, 1.96, 0.89, MAJOR, IVORY),
	JawTip = star(-7.30, 0.66, 0.34),
	Jaw = star(-6.22, 0.62, 0.56),
	Cheek = star(-5.02, 1.12, 0.78, MEDIUM, TURQUOISE),
	Mane = star(-3.76, 2.42, 0.17, MEDIUM, ICE),
	Throat = star(-4.18, 0.39, 0.24),
	Chest = star(-3.52, -0.61, 0.23, MAJOR, TURQUOISE),
	Shoulder = star(-2.68, 1.04, 0.99, MAJOR, ICE),
	Withers = star(-2.51, 2.18, 0.02, SMALL),
	Saddle = star(-0.49, 1.68, -0.07, MEDIUM, VIOLET),
	Loin = star(1.68, 1.91, -0.05, SMALL),
	Rump = star(3.47, 1.75, -0.06, MEDIUM, ROSE),
	Hip = star(3.05, 0.76, 0.94, MAJOR, IVORY),
	Waist = star(1.40, 0.08, 0.34, SMALL),
	Rib = star(-1.66, -0.32, 0.69, MEDIUM, BLUE),
	FarShoulder = star(-2.99, 0.73, -0.96),
	FarHip = star(3.22, 0.70, -0.89),
	TailBend = star(4.81, 0.94, -0.12, SMALL, VIOLET),
	TailPlume = star(6.26, 0.06, -0.34, MEDIUM, ROSE),
	TailTip = star(8.43, 0.76, -0.39, MAJOR, IVORY),
	FrontElbow = star(-3.45, -0.19, 1.14),
	FrontWrist = star(-4.79, -1.34, 1.13),
	FrontPaw = star(-5.62, -1.50, 1.18, MAJOR, ICE),
	FarFrontElbow = star(-2.52, -0.61, -1.08),
	FarFrontWrist = star(-1.65, -1.29, -1.03),
	FarFrontPaw = star(-2.21, -1.96, -1.06, MAJOR, VIOLET),
	RearKnee = star(2.31, -0.70, 1.07, SMALL, BLUE),
	RearHock = star(3.96, -1.60, 1.13),
	RearPaw = star(4.79, -2.29, 1.15, MAJOR, ICE),
	FarRearKnee = star(1.46, -0.34, -1.01),
	FarRearHock = star(1.97, -1.76, -1.10),
	FarRearPaw = star(1.38, -2.47, -1.13, MAJOR, VIOLET),
}

local function edge(a: string, b: string, color: Color3, minor: boolean?): AuraKit.Edge
	return { a = a, b = b, color = color, minor = minor }
end

local EDGES = {
	edge("Nose", "Bridge", TURQUOISE),
	edge("Bridge", "Brow", BLUE, true),
	edge("Brow", "NearEar", TURQUOISE),
	edge("NearEar", "Skull", BLUE),
	edge("Skull", "FarEar", VIOLET, true),
	edge("FarEar", "Mane", BLUE, true),
	edge("Skull", "Mane", TURQUOISE),
	edge("Nose", "JawTip", BLUE),
	edge("JawTip", "Jaw", TURQUOISE),
	edge("Jaw", "Cheek", BLUE),
	edge("Cheek", "Throat", TURQUOISE),
	edge("Throat", "Chest", TURQUOISE),
	edge("Mane", "Withers", TURQUOISE),
	edge("Withers", "Saddle", TURQUOISE),
	edge("Saddle", "Loin", BLUE),
	edge("Loin", "Rump", VIOLET),
	edge("Rump", "Hip", GOLD),
	edge("Chest", "Rib", BLUE),
	edge("Shoulder", "Rib", ICE),
	edge("Rib", "Waist", BLUE),
	edge("Waist", "Hip", VIOLET),
	edge("Chest", "FarShoulder", VIOLET, true),
	edge("Waist", "FarHip", VIOLET, true),
	edge("Rump", "TailBend", VIOLET),
	edge("TailBend", "TailPlume", ROSE),
	edge("TailPlume", "TailTip", GOLD),
	edge("Shoulder", "FrontElbow", BLUE),
	edge("FrontElbow", "FrontWrist", TURQUOISE),
	edge("FrontWrist", "FrontPaw", ICE),
	edge("FarShoulder", "FarFrontElbow", VIOLET, true),
	edge("FarFrontElbow", "FarFrontWrist", BLUE, true),
	edge("FarFrontWrist", "FarFrontPaw", VIOLET, true),
	edge("Hip", "RearKnee", ICE),
	edge("RearKnee", "RearHock", TURQUOISE),
	edge("RearHock", "RearPaw", ICE),
	edge("FarHip", "FarRearKnee", VIOLET, true),
	edge("FarRearKnee", "FarRearHock", BLUE, true),
	edge("FarRearHock", "FarRearPaw", VIOLET, true),
}

local HEAD = { "Nose", "Bridge", "Brow", "NearEar", "Skull", "FarEar", "Eye", "JawTip", "Jaw", "Cheek", "Throat" }
local BODY = { "Mane", "Chest", "Shoulder", "Withers", "Saddle", "Loin", "Rump", "Hip", "Waist", "Rib", "FarShoulder", "FarHip" }
local TAIL = { "TailBend", "TailPlume", "TailTip" }
local LEGS = {
	{ chain = { "Shoulder", "FrontElbow", "FrontWrist", "FrontPaw" }, phase = 0.14, swing = 0.66, tuck = 0.86 },
	{ chain = { "FarShoulder", "FarFrontElbow", "FarFrontWrist", "FarFrontPaw" }, phase = 1.35, swing = 0.65, tuck = 0.77 },
	{ chain = { "Hip", "RearKnee", "RearHock", "RearPaw" }, phase = 2.90, swing = 0.79, tuck = -1.04 },
	{ chain = { "FarHip", "FarRearKnee", "FarRearHock", "FarRearPaw" }, phase = 4.12, swing = 0.69, tuck = -0.9 },
}
local NECK = V(-3.96, 1.31, 0.16) * SCALE

local function pose(frame: AuraKit.Frame, positions: { [string]: Vector3 }, howl: number)
	local cycle = if frame.calm then -0.46 else frame.time * TAU / STRIDE - 0.46
	local stride = math.sin(cycle)
	for _, id in BODY do
		local p = Rest[id].position
		local weight = math.clamp((p.X / SCALE + 3.8) / 7.3, 0, 1)
		positions[id] = p + V(0.57 * (2 * weight - 1) * stride, 0.31 * math.cos(cycle - 2.2 * weight), 0)
	end
	local head = CFrame.new(NECK + positions.Mane - Rest.Mane.position)
		* CFrame.Angles(0, 0.045 * math.sin(cycle - 0.24), 0.125 * math.sin(cycle - 0.57) * (1 - howl) - 0.71 * howl)
	for _, id in HEAD do
		local jaw = if id == "JawTip" then -0.52 * howl elseif id == "Jaw" then -0.28 * howl else 0
		positions[id] = head * (Rest[id].position - NECK + Vector3.yAxis * jaw)
	end
	local tailRoot = Rest.Rump.position
	for _, id in TAIL do
		local offset = Rest[id].position - tailRoot
		local bend = math.sin(cycle - 0.48 * offset.X)
		positions[id] = positions.Rump + offset + V(0, 0.21 * offset.X * bend, 0.17 * offset.X * math.cos(cycle - 0.48 * offset.X))
	end
	for _, leg in LEGS do
		local phase = cycle + leg.phase
		local reach = leg.swing * math.sin(phase)
		local fold = leg.tuck * (0.50 + 0.50 * math.sin(phase + 0.93) - 0.43)
		local chain = leg.chain
		for joint = 2, #chain do
			local a, b = chain[joint - 1], chain[joint]
			local angle = if joint == 2 then reach elseif joint == 3 then reach + fold else reach + fold + 0.44 * math.cos(phase - 0.3)
			positions[b] = positions[a] + CFrame.Angles(0, 0, angle):VectorToWorldSpace(Rest[b].position - Rest[a].position)
		end
	end
end

local function placement(frame: AuraKit.Frame): CFrame
	local t = if frame.calm then 0 else frame.time
	local center = frame.heading * V(1.15, 9.6 + 0.31 * math.sin(t * TAU / STRIDE), -14)
	local eye = frame.camera.Position - center
	local flatEye = V(eye.X, 0, eye.Z)
	local forward = frame.heading.LookVector
	local endOn = if flatEye.Magnitude > 0.01 then math.abs(flatEye.Unit:Dot(forward)) else 0
	-- Turn to a near-profile view when seen nose- or tail-on (the player's own camera); travel stays on the character's heading.
	local bank = math.rad(78) * math.clamp((endOn - 0.50) / 0.50, 0, 1) ^ 2
	return (frame.heading.Rotation + center) * CFrame.Angles(0, -math.pi / 2 + bank, 0.025 * math.sin(t * TAU / STRIDE))
end

local TEAL_BODY = rgb(42, 184, 197)
local BLUE_BODY = rgb(81, 110, 228)
local VIOLET_BODY = rgb(146, 104, 224)
local ROSE_BODY = rgb(227, 107, 180)

local function cloud(
	a: string, b: string?, w: number, h: number, color: Color3, opacity: number,
	offset: Vector3?, roll: number?, detail: boolean?
): AuraKit.CloudSpec
	return { a = a, b = b, size = Vector2.new(w, h), color = color, opacity = opacity, offset = offset, roll = roll, detail = detail }
end

local CLOUDS = {
	cloud("Skull", "FarEar", 0.58, 1.23, VIOLET_BODY, 0.82),
	cloud("Brow", "NearEar", 0.50, 1.32, TURQUOISE, 0.85),
	cloud("Brow", "Cheek", 2.92, 3.58, TEAL_BODY, 0.99, V(0.10, -0.06, -0.55)),
	cloud("Nose", "Cheek", 1.16, 2.02, TURQUOISE, 0.93, V(0.19, -0.25, -0.28)),
	cloud("Mane", "Throat", 2.86, 3.50, TEAL_BODY, 0.94),
	cloud("Withers", "Chest", 2.20, 3.91, TEAL_BODY, 0.91, V(0.36, 0.15, -0.39)),
	cloud("Shoulder", "FarShoulder", 3.03, 3.78, TURQUOISE, 0.72, V(0.00, -0.23, 0.02), 0.4, true),
	cloud("Withers", "Loin", 2.60, 3.41, BLUE_BODY, 0.96, V(0.02, -0.53, -0.18), 0.13),
	cloud("Rib", "Waist", 3.52, 4.12, VIOLET_BODY, 0.97, V(0.04, 0.93, 0.03), -0.10),
	cloud("Shoulder", "FrontElbow", 1.54, 2.02, BLUE, 0.86),
	cloud("FarShoulder", "FarFrontElbow", 1.37, 1.54, VIOLET_BODY, 0.80, nil, nil, true),
	cloud("Loin", "Rump", 2.38, 3.95, VIOLET_BODY, 0.88, V(0.15, -0.71, -0.29)),
	cloud("Rump", "Hip", 2.38, 3.45, ROSE_BODY, 0.84, V(-0.13, -0.14, -0.21)),
	cloud("Hip", "RearKnee", 1.78, 2.62, VIOLET_BODY, 0.94),
	cloud("FarHip", "FarRearKnee", 1.18, 1.92, BLUE_BODY, 0.78, nil, nil, true),
	cloud("Rump", "TailBend", 1.54, 2.33, VIOLET_BODY, 0.88),
	cloud("TailBend", "TailPlume", 1.40, 2.05, ROSE_BODY, 0.91),
	cloud("TailPlume", "TailTip", 1.02, 1.6, GOLD, 0.88),
}

local PAW_SPARKS: AuraKit.ParticleSpec = {
	texture = AuraTextures.Sparkle, color = ColorSequence.new(ICE, VIOLET), rate = 0, size = 0.46,
	life = NumberRange.new(0.55, 1.02), speed = NumberRange.new(1.8, 3.7), spread = Vector2.new(44, 39),
	brightness = 1.24, direction = Enum.NormalId.Right, acceleration = V(0, -2.4, 0),
}

local function stream(main: Color3, endColor: Color3, rate: number): AuraKit.ParticleSpec
	return {
		texture = AuraTextures.Sparkle, color = ColorSequence.new(main, endColor), rate = rate, size = 0.47,
		life = NumberRange.new(0.72, 1.3), speed = NumberRange.new(5.1, 8.6), spread = Vector2.new(16, 27),
		brightness = 1.25, direction = Enum.NormalId.Right, fullOnly = true, drag = 0.7,
	}
end

local LIGHTWELL: AuraKit.LightwellSpec = {
	texture = FEATHER, color = ColorSequence.new(rgb(173, 130, 241), rgb(74, 222, 229)),
	motes = {
		texture = AuraTextures.Sparkle, color = ColorSequence.new(TURQUOISE, ICE), size = 0.48,
		rate = 30, life = NumberRange.new(3.55, 4.42), speed = NumberRange.new(3.45, 4.55), spread = Vector2.new(12, 12),
		brightness = 1.20, locked = true, drag = 0.10, acceleration = Vector3.zero,
	},
	glints = {
		texture = AuraTextures.Sparkle, color = ColorSequence.new(IVORY, ROSE), size = 1.02,
		rate = 5, life = NumberRange.new(3.4, 4.2), speed = NumberRange.new(3.65, 4.65), spread = Vector2.new(10, 10),
		brightness = 1.32, locked = true, drag = 0.10, acceleration = Vector3.zero,
	},
}

local SEALS: { AuraKit.SigilLayer } = {
	{ texture = AuraTextures.SigilRing, diameter = 17.2, color = GOLD, speed = 0.058, opacity = 0.91 },
	{ texture = AuraTextures.SigilStar, diameter = 13.35, color = TURQUOISE, speed = -0.071, opacity = 0.83 },
}

local function ribbon(
	color: Color3, core: Color3, phase: number, radius: number, width: number, rate: number
): AuraKit.HelixSpec
	return {
		texture = FEATHER, color = color, core = core, phase = phase, radius = radius,
		startY = -2.84, endY = 6.31, width = width,
		glitter = {
			texture = AuraTextures.Sparkle, color = ColorSequence.new(core, color), rate = rate, size = 0.43,
			life = NumberRange.new(0.81, 1.43), speed = NumberRange.new(0.34, 1.06), spread = Vector2.new(146, 146),
			brightness = 1.19, fullOnly = true,
		},
	}
end

local RIBBONS = {
	ribbon(rgb(214, 138, 50), rgb(255, 219, 142), 0.2, 4.31, 1.28, 28),
	ribbon(rgb(39, 184, 177), rgb(145, 246, 232), 0.2 + TAU / 3, 4.08, 1.36, 31),
	ribbon(rgb(210, 78, 141), rgb(255, 179, 216), 0.2 + 2 * TAU / 3, 4.51, 1.20, 24),
}

local ORBITS: { AuraKit.OrbitSpec } = {
	{ radius = 5.4, tilt = CFrame.Angles(0.36, 0, 0.17), speed = 0.78, phase = 0.1, colors = { GOLD, ICE, ROSE } },
	{ radius = 6.65, tilt = CFrame.Angles(-0.36, 0, -0.30), speed = -0.62, phase = 0.68, colors = { VIOLET, GOLD, TURQUOISE } },
}

local HOWL: AuraKit.StarWaveSpec = {
	delay = 0.52, axis = V(-0.79, 0.61, 0), radius = 6.4, travel = 5.4, texture = AuraTextures.Sparkle,
	colors = { IVORY, TURQUOISE, VIOLET, ICE, ROSE, GOLD, IVORY, TURQUOISE, VIOLET, GOLD },
}

local METEORS: { AuraKit.MeteorSpec } = {
	{ delay = 0.63, start = V(5.9, 8.5, -4.4), flight = V(-6.8, -9.3, -1.8), size = Vector2.new(1.42, 6.2), color = IVORY },
	{ delay = 0.76, start = V(12.1, 6.9, -3.2), flight = V(-4.9, -10.0, -2.5), size = Vector2.new(1.10, 5.2), color = TURQUOISE },
	{ delay = 0.88, start = V(2.6, 8.3, -7.0), flight = V(-5.7, -11.2, 0.44), size = Vector2.new(1.08, 5.6), color = ROSE },
	{ delay = 1.00, start = V(14.5, 6.1, -6.9), flight = V(-5.6, -9.0, 0.28), size = Vector2.new(1.48, 6.0), color = GOLD },
	{ delay = 1.11, start = V(9.4, 7.2, -8.0), flight = V(-7.1, -10.6, 0.96), size = Vector2.new(0.96, 4.8), color = ICE },
}

local function build(character: Model, ctx: AuraKit.Context): AuraKit.Handle
	local scene = AuraKit.new(ID)
	local event = AuraKit.signature(scene, NumberRange.new(9, 12), 2.56)
	local rig = AuraKit.constellation(scene, {
		nodes = Rest, edges = EDGES, star = AuraTextures.Sparkle, feather = FEATHER, place = placement,
		pose = function(frame, positions)
			pose(frame, positions, AuraKit.envelope(event.age, 0.55, 0.94, 1.72))
		end,
		flare = function()
			return AuraKit.envelope(event.age - 0.24, 0.50, 0.84, 1.92)
		end,
	})
	AuraKit.clouds(scene, rig, NEBULA, CLOUDS)
	AuraKit.sparkles(scene, rig.pins.Mane, stream(TURQUOISE, BLUE, 24))
	AuraKit.sparkles(scene, rig.pins.TailPlume, stream(IVORY, ROSE, 20))
	for _, leg in LEGS do
		AuraKit.strideSparks(scene, rig.pins[leg.chain[4]], PAW_SPARKS, STRIDE, (leg.phase - 0.46 + math.pi / 2) / TAU, 3)
	end
	local ground = AuraKit.sigil(scene, character, 15, SEALS, {
		glow = NEBULA, glowColor = TURQUOISE, curtain = FEATHER, radius = 7.61, color = GOLD, echo = SEALS[1], event = event,
	})
	for _, spec in RIBBONS do
		AuraKit.helix(scene, spec)
	end
	AuraKit.lightwell(scene, ground, rig.pins.Rib, LIGHTWELL)
	AuraKit.orbiters(scene, AuraTextures.CometStreak, ORBITS)
	AuraKit.starWave(scene, rig, "Nose", event, HOWL)
	AuraKit.starfall(scene, rig.part, event, AuraTextures.CometStreak, METEORS)
	return AuraKit.mount(scene, character, ctx)
end

return { Id = ID, Name = "Loup du Firmament", Tier = 6, build = build }
