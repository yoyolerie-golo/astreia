--!strict
local AssetService = game:GetService("AssetService")
local AuraKit = require(script.Parent.Parent.AuraKit)
local AuraMeshes = require(script.Parent.Parent.AuraMeshes)
local Textures = require(script.Parent.Parent.AuraTextures)
local Baked = require(script.Parent.Parent.AuroraWhaleClips)

local ID = "AuroraWhale"
local V, rgb = Vector3.new, Color3.fromRGB
local UP, TAU = Vector3.yAxis, 2 * math.pi
local ramp, envelope = AuraKit.ramp, AuraKit.envelope
local TEAL = rgb(112, 239, 230)
local GREEN = rgb(109, 244, 164)
local VIOLET = rgb(162, 124, 249)
local ROSE = rgb(253, 155, 204)
local IVORY = rgb(255, 246, 221)
local MINT = rgb(208, 255, 243)
local FLAT_MESH = CFrame.Angles(-math.pi / 2, 0, 0)
local DIVE, BREACH, CREST, FALL, FINISH = 0.9, 1.8, 2.6, 3.4, 4.5
local UNDERWATER = 1.11
local SPLASH = 1.45
local BODY_LENGTH = 16
local CYCLE = TAU / 16
local STROKE = TAU / 4
local RAD = math.pi / 180
local GOLD = rgb(255, 244, 205)
local STARLIGHT = rgb(255, 240, 196)
-- The dive (show time 0 to UNDERWATER) is played over this many real seconds: time to rear, arch and salute.
local PLUNGE = 3
local GLIDE = TAU / 12
local WAKE_TEXTURE: string? = Textures.AuroraWhaleCurtain
local VEIL_TEXTURE: string? = Textures.AuroraWhaleVeil

type Shape = { id: string?, size: Vector3, center: Vector3 }
-- The whale is ONE skinned mesh (assets/blender/auras/aurora_whale.py): no cut between its parts, so it can be
-- glass. Native bounds and centres from AuroraWhaleRig_metrics.json, in body lengths, nose toward -Z.
local RIG: Shape = { id = AuraMeshes.AuroraWhaleRig, size = V(.5497, .3059, 1.0739), center = V(0, -.0463, .0378) }
local RIG_INLAY: Shape = { id = AuraMeshes.AuroraWhaleRigInlay, size = V(.5523, .3068, 1.0553), center = V(0, -.0456, .0392) }
-- Her sea (assets/blender/auras/aurora_whale_water.py): rings of radius 1 in XZ, rising along +Y from the water.
local SWELL: Shape = { id = AuraMeshes.AuroraWhaleSwell, size = V(2.211, .0878, 2.2049), center = V(.0163, .0399, .0053) }
local SWELL_FOAM: Shape = { id = AuraMeshes.AuroraWhaleSwellFoam, size = V(2.0402, .0267, 1.9264), center = V(.0319, .0765, -.063) }
local CROWN: Shape = { id = AuraMeshes.AuroraWhaleSplash, size = V(1.8404, 1.1013, 1.8574), center = V(.008, .5506, -.0095) }
local CROWN_FOAM: Shape = { id = AuraMeshes.AuroraWhaleSplashFoam, size = V(2.4412, 1.1984, 2.471), center = V(.0174, .9226, -.0095) }
local CAUSTICS: string? = Textures.AuroraWhaleCaustics

-- The skeleton, parent first. Offsets are relative to the PARENT bone (the first one to the middle of the body).
-- Every bone has the body's orientation: a pose is a plain rotation about the bone.
local ANATOMY = {
	{ name = "Chest", parent = 0, offset = V(0, -.015, -.13) },
	{ name = "Head", parent = 1, offset = V(0, .015, -.1) },
	{ name = "Jaw", parent = 2, offset = V(0, -.0266, -.03) },
	{ name = "Loin", parent = 1, offset = V(0, .015, .03) },
	{ name = "Loin2", parent = 4, offset = V(0, .003, .12) },
	{ name = "Peduncle", parent = 5, offset = V(0, .003, .12) },
	{ name = "Stock", parent = 6, offset = V(0, 0, .12) },
	{ name = "Stock2", parent = 7, offset = V(0, 0, .11) },
	{ name = "Fluke", parent = 8, offset = V(0, -.004, .085) },
	{ name = "FlukeRight", parent = 9, offset = V(.02, 0, .015) },
	{ name = "FlukeLeft", parent = 9, offset = V(-.02, 0, .015) },
	{ name = "FinRight", parent = 1, offset = V(.086, -.0705, -.07) },
	{ name = "FinRightTip", parent = 12, offset = V(.1019, -.0562, .0955) },
	{ name = "FinLeft", parent = 1, offset = V(-.086, -.0705, -.07) },
	{ name = "FinLeftTip", parent = 14, offset = V(-.1019, -.0562, .0955) },
}
type Look = { name: string, shape: Shape, material: Enum.Material, color: Color3, alpha: number, calves: boolean }
-- Glass: ForceField draws the rim of the whole animal, a breath of Neon gives it a body, the inlay its fine lines.
local LOOKS: { Look } = {
	{ name = "Glass", shape = RIG, material = Enum.Material.ForceField, color = rgb(126, 206, 255), alpha = 1, calves = true },
	{ name = "Body", shape = RIG, material = Enum.Material.Neon, color = rgb(52, 96, 235), alpha = .13, calves = false },
	{ name = "Inlay", shape = RIG_INLAY, material = Enum.Material.Neon, color = GOLD, alpha = .42, calves = true },
}
-- The stroke travels down the spine: each bone swings a little later and a little wider than the one before.
local SPINE = {
	{ joint = 4, swing = 2.2, lag = .3, share = .14 }, { joint = 5, swing = 3.2, lag = .6, share = .18 },
	{ joint = 6, swing = 4.2, lag = .9, share = .22 }, { joint = 7, swing = 5.2, lag = 1.2, share = .24 },
	{ joint = 8, swing = 6, lag = 1.5, share = .22 },
}

-- The constellation, from the sculpt's landmarks (AuroraWhaleRig_tables.luau), bone-local, in body lengths.
-- joint: index in ANATOMY. tier: 0 line end only, 1 small bead, 2 bead, 3 four-point star, 4 the heart.
local FIGURE: { { joint: number, at: Vector3, tier: number } } = {
	{ joint = 2, at = V(0, -.002, -.258), tier = 2 }, -- 1 snout
	{ joint = 2, at = V(0, .0355, -.17), tier = 1 }, -- 2 rostrum
	{ joint = 2, at = V(0, .0656, -.07), tier = 3 }, -- 3 blowhole
	{ joint = 2, at = V(0, -.012, -.02), tier = 2 }, -- 4 eye
	{ joint = 2, at = V(0, -.0266, -.03), tier = 0 }, -- 5 corner of the mouth
	{ joint = 3, at = V(0, -.0291, -.19), tier = 2 }, -- 6 chin
	{ joint = 3, at = V(0, -.0776, -.07), tier = 1 }, -- 7 throat
	{ joint = 1, at = V(0, .09, -.04), tier = 3 }, -- 8 shoulder
	{ joint = 1, at = V(0, 0, -.01), tier = 4 }, -- 9 heart
	{ joint = 1, at = V(0, -.0909, 0), tier = 3 }, -- 10 belly
	{ joint = 5, at = V(0, .0726, 0), tier = 1 }, -- 11 back
	{ joint = 5, at = V(0, -.0716, .03), tier = 1 }, -- 12 navel
	{ joint = 6, at = V(0, .0974, .0471), tier = 3 }, -- 13 dorsal fin
	{ joint = 6, at = V(0, -.0517, .06), tier = 1 }, -- 14 keel
	{ joint = 8, at = V(0, 0, 0), tier = 2 }, -- 15 tail stock
	{ joint = 9, at = V(0, 0, .0172), tier = 3 }, -- 16 notch of the flukes
	{ joint = 12, at = Vector3.zero, tier = 0 }, -- 17 right shoulder
	{ joint = 12, at = V(.0529, -.0281, .0453), tier = 1 },
	{ joint = 13, at = Vector3.zero, tier = 1 },
	{ joint = 13, at = V(.0818, -.0528, .1077), tier = 3 }, -- 20 right fin tip
	{ joint = 14, at = Vector3.zero, tier = 0 }, -- 21 left shoulder
	{ joint = 14, at = V(-.0529, -.0281, .0453), tier = 1 },
	{ joint = 15, at = Vector3.zero, tier = 1 },
	{ joint = 15, at = V(-.0818, -.0528, .1077), tier = 3 }, -- 24 left fin tip
	{ joint = 10, at = V(.0625, .003, .0441), tier = 1 },
	{ joint = 10, at = V(.1401, .0113, .0586), tier = 3 }, -- 26 right fluke tip
	{ joint = 11, at = V(-.0625, .003, .0441), tier = 1 },
	{ joint = 11, at = V(-.1401, .0113, .0586), tier = 3 }, -- 28 left fluke tip
}
local MAIN_LINES = 23
local LINES = {
	{ 1, 2 }, { 2, 3 }, { 3, 8 }, { 8, 11 }, { 11, 13 }, { 13, 15 }, { 15, 16 }, -- back
	{ 1, 6 }, { 6, 7 }, { 7, 10 }, { 10, 12 }, { 12, 14 }, { 14, 15 }, -- belly
	{ 17, 18 }, { 18, 19 }, { 19, 20 }, { 21, 22 }, { 22, 23 }, { 23, 24 }, -- fins
	{ 16, 25 }, { 25, 26 }, { 16, 27 }, { 27, 28 }, -- flukes
}
local STAR_SPAN = { .055, .075, .12, .21 }
-- Where the tiny stars of the inner sky may sit: a box inside the body, bone-local, in body lengths.
local SKY = {
	{ joint = 2, center = V(0, 0, -.12), size = V(.1, .08, .2) },
	{ joint = 1, center = V(0, -.01, 0), size = V(.12, .14, .16) },
	{ joint = 4, center = V(0, -.01, .06), size = V(.1, .12, .1) },
	{ joint = 3, center = V(0, -.05, -.1), size = V(.1, .05, .14) },
	{ joint = 5, center = V(0, 0, .06), size = V(.07, .1, .1) },
	{ joint = 6, center = V(0, .005, .06), size = V(.04, .08, .1) },
}
local SPECKS = 30
-- The shimmer of the water: two nets of light turning against each other, kept faint.
local SEAS = {
	{ name = "Shimmer", texture = CAUSTICS or Textures.LibSwirl73, size = 28, color = rgb(120, 214, 255), speed = .03, alpha = .34, light = .5 },
	{ name = "ShimmerUnder", texture = CAUSTICS or Textures.LibCircle24, size = 22, color = TEAL, speed = -.045, alpha = .26, light = .42 },
}

local function fade(a: number, b: number, c: number, d: number): NumberSequence
	return NumberSequence.new({
		NumberSequenceKeypoint.new(0, a), NumberSequenceKeypoint.new(.24, b),
		NumberSequenceKeypoint.new(.67, c), NumberSequenceKeypoint.new(1, d),
	})
end

local FLIP2 = { layout = Enum.ParticleFlipbookLayout.Grid2x2, mode = Enum.ParticleFlipbookMode.Loop, framerate = NumberRange.new(2, 2.8), randomStart = true }
local FLIP4 = { layout = Enum.ParticleFlipbookLayout.Grid4x4, mode = Enum.ParticleFlipbookMode.Loop, framerate = NumberRange.new(2.2, 2.9), randomStart = true }
local DROPS: AuraKit.ParticleSpec = {
	texture = Textures.LibOtherFlip27, color = ColorSequence.new(TEAL, GREEN), rate = 11, size = .64,
	life = NumberRange.new(2.05, 2.8), speed = NumberRange.new(1.4, 3.1), spread = Vector2.new(25, 25),
	brightness = .77, drag = .36, acceleration = UP * .34, lightEmission = 1,
	fade = fade(1, .43, .64, 1), flipbook = FLIP4,
}
local STARS: AuraKit.ParticleSpec = {
	texture = Textures.LibFourPoint, color = ColorSequence.new(IVORY, VIOLET), rate = 10, size = .84,
	life = NumberRange.new(1.7, 2.45), speed = NumberRange.new(1.0, 2.4), spread = Vector2.new(32, 32),
	brightness = .8, drag = .42, acceleration = UP * .27, lightEmission = 1,
	fade = fade(1, .28, .62, 1), flipbook = FLIP4,
}
local ARCS: AuraKit.ParticleSpec = {
	texture = Textures.LibSmokeFlip44, color = ColorSequence.new(TEAL, VIOLET), rate = 6, size = 4.45,
	life = NumberRange.new(1.12, 1.72), speed = NumberRange.new(.5, 1.23), spread = Vector2.new(38, 38),
	brightness = .5, fullOnly = true, drag = .36, acceleration = V(0, -.72, 0), lightEmission = .55,
	fade = fade(1, .8, .87, 1), flipbook = FLIP2,
}
local FOAM: AuraKit.ParticleSpec = {
	texture = Textures.LibRisingWisp, color = ColorSequence.new(MINT, VIOLET), rate = 12, size = 4.3,
	life = NumberRange.new(1.45, 1.8), speed = NumberRange.new(10.5, 13.1), spread = Vector2.new(10, 10),
	brightness = .5, fullOnly = true, drag = .16, acceleration = V(0, -2.2, 0), lightEmission = .55,
	fade = fade(1, .8, .84, 1), flipbook = FLIP2,
}
local SPRAY: AuraKit.ParticleSpec = {
	texture = Textures.LibOtherFlip27, color = ColorSequence.new(IVORY, TEAL), rate = 0, size = .77,
	life = NumberRange.new(1.06, 1.48), speed = NumberRange.new(8.7, 13.0), spread = Vector2.new(57, 57),
	brightness = .79, drag = .18, acceleration = V(0, -14.5, 0), lightEmission = 1,
	fade = fade(1, .23, .42, 1), flipbook = FLIP4,
}
local RAIN: AuraKit.ParticleSpec = {
	texture = Textures.LibOtherFlip27, color = ColorSequence.new(TEAL, ROSE), rate = 0, size = .72,
	life = NumberRange.new(1.30, 2.03), speed = NumberRange.new(5.1, 7.8), spread = Vector2.new(24, 24),
	brightness = .8, direction = Enum.NormalId.Bottom, drag = .17, acceleration = V(0, -4.5, 0), lightEmission = 1,
	fade = fade(1, .22, .45, 1), flipbook = FLIP4,
}
local RAIN_STARS: AuraKit.ParticleSpec = {
	texture = Textures.LibFourPoint, color = ColorSequence.new(IVORY, VIOLET), rate = 0, size = .95,
	life = NumberRange.new(1.5, 2.25), speed = NumberRange.new(4.5, 6.2), spread = Vector2.new(29, 29),
	brightness = .8, direction = Enum.NormalId.Bottom, drag = .21, acceleration = V(0, -3.1, 0), lightEmission = 1,
	fade = fade(1, .22, .51, 1), flipbook = FLIP4,
}

type Piece = { layer: AuraKit.MeshLayer, halfSize: Vector3, alpha: number }

local function piece(
	scene: AuraKit.Scene, name: string, shape: Shape, size: number, color: Color3, alpha: number, texture: string?, gain: number?,
	stretch: number?
): Piece?
	local id = shape.id
	if not id or id == "" then
		return nil
	end
	local scale = V(size, size, size * (stretch or 1))
	local layer = AuraKit.mesh(scene, name, { id = id, scale = scale, color = color, texture = texture, gain = gain })
	if not layer then
		return nil
	end
	-- The uploaded FileMesh is centred on its bounds; offset it back to the authored joint.
	layer.mesh.Offset = shape.center * scale
	return { layer = layer, halfSize = shape.size * scale * .5, alpha = alpha }
end

local function polar(angle: number, radius: number, y: number): Vector3
	return V(math.sin(angle) * radius, y, -math.cos(angle) * radius)
end

-- Where she is on her lap. Strong beats then a long glide: its speed breathes with the tail (see GLIDE in whale()).
local function lapAngle(t: number): number
	return -.34 + (t + .3 * math.sin(t * GLIDE) / GLIDE) * CYCLE
end

local function orbit(t: number, height: number, phase: number): CFrame
	local a = lapAngle(t) + phase
	local rear = math.max(0, -math.cos(a))
	local swell = t * TAU / 23
	local p = polar(a, 11, height + .6 * math.sin(2 * a + .2) - 1.8 * rear ^ 2 + 2.6 * math.sin(swell)) - Vector3.zAxis * 3.6
	local tangent = V(math.cos(a), .10 * math.cos(2 * a + .2) + .16 * math.cos(swell), math.sin(a))
	return CFrame.lookAlong(p, tangent) * CFrame.Angles(.035 * math.sin(t * STROKE), 0, -.145)
end

local function waterPoint(plate: CFrame, heading: CFrame, x: number, z: number): Vector3
	local delta = heading:VectorToWorldSpace(V(x, 0, z))
	local normal = plate.LookVector
	return plate.Position + delta - UP * (delta:Dot(normal) / normal.Y)
end

-- Her animation is authored in Blender (assets/blender/auras/aurora_whale_anim.py) and baked as poses.
-- A frame: [1] the chest pivot (body lengths), then one rotation per bone, in the order of ANATOMY.
type Clip = { { CFrame } }

local function load(rows: { { number } }): Clip
	local clip: Clip = table.create(#rows)
	for i, row in rows do
		local frame: { CFrame } = table.create(#ANATOMY)
		frame[1] = CFrame.new(row[1], row[2], row[3], row[4], row[5], row[6], row[7])
		for j = 2, #ANATOMY do
			local k = 4 * j
			frame[j] = CFrame.new(0, 0, 0, row[k], row[k + 1], row[k + 2], row[k + 3])
		end
		clip[i] = frame
	end
	return clip
end

local SWIM, DIVING, LEAPING = load(Baked.Swim), load(Baked.Dive), load(Baked.Leap)
local CHEST_AT = ANATOMY[1].offset * BODY_LENGTH

-- Writes the bones' rotations at `time` into `into` and returns the chest pivot.
local function play(clip: Clip, time: number, loop: boolean, into: { CFrame }): CFrame
	local at = math.max(time, 0) * Baked.rate
	local i = math.floor(at)
	local u = at - i
	local count = #clip
	local a = clip[if loop then i % count + 1 else math.min(i + 1, count)]
	local b = clip[if loop then (i + 1) % count + 1 else math.min(i + 2, count)]
	for j = 2, #a do
		into[j] = a[j]:Lerp(b[j], u)
	end
	return a[1]:Lerp(b[1], u)
end

-- A chest pivot of a clip, placed in the world frame it was authored in; gives the pose of the middle of the body.
local function staged(frame: CFrame, chest: CFrame): CFrame
	return frame * (chest.Rotation + chest.Position * BODY_LENGTH) * CFrame.new(-CHEST_AT)
end

type Motion = {
	time: number, pose: CFrame, floor: CFrame?, event: AuraKit.Signature, flare: number,
	dive: CFrame, breach: CFrame, opacity: number, swimming: boolean,
	real: number, -- seconds into the Grand Saut, -1 outside it
	angles: { CFrame }, -- her bones during the Grand Saut
}

local function grandSaut(scene: AuraKit.Scene, ground: AuraKit.Ground, clock: AuraKit.Signature): Motion
	local event: AuraKit.Signature = { age = -1 }
	local motion: Motion = {
		time = 0, pose = CFrame.identity, floor = nil, event = event, flare = 0,
		dive = CFrame.identity, breach = CFrame.identity, opacity = 1, swimming = true,
		real = -1, angles = table.create(#ANATOMY, CFrame.identity),
	}
	local plate = ground.anchor.Parent :: Part
	local lastTime, lastAge, side = 0, -1, 1
	local start = CFrame.identity
	local entry, aim, rejoin = Vector3.zero, CFrame.identity, 0
	local eligible = false
	local recoverAt = -math.huge
	table.insert(scene.layers, function(frame)
		if not frame.calm then
			motion.time += frame.time - lastTime
		end
		lastTime = frame.time
		local heading, floor = frame.heading, plate.CFrame
		local lap = orbit(motion.time, 10, 0)
		local age = clock.age
		if age >= 0 then
			age = if age < PLUNGE then UNDERWATER * age / PLUNGE else UNDERWATER + age - PLUNGE
		end
		if age >= 0 and lastAge < 0 then
			eligible = ground.visible and RIG.id ~= nil and RIG.id ~= ""
			start = lap
			side = if lap.Position.X < 0 then -1 else 1
			-- She dives across the circle, in front of the player: the clip starts where she is and ends in the sea.
			local chest = (lap * CFrame.new(CHEST_AT)).Position
			local toward = V(-side * 3 - chest.X, 0, -9 - chest.Z).Unit
			entry = V(chest.X, 0, chest.Z) + toward * (DIVING[1][1].Position.Z * BODY_LENGTH)
			aim = CFrame.lookAlong(Vector3.zero, toward)
			-- The angle of her lap at the moment the leap ends: the leap is turned to end exactly there.
			rejoin = lapAngle(motion.time + PLUNGE + FINISH - UNDERWATER)
		end
		eligible = eligible and ground.visible
		if event.age >= 0 and (not eligible or (age < 0 and event.age < 4.40)) then
			recoverAt = frame.time
		end
		lastAge = age
		age = if eligible then age else -1
		event.age = age
		motion.real = if age >= 0 then clock.age else -1
		motion.floor = if age >= 0 then floor else nil
		motion.flare = if frame.calm then .26 * envelope(frame.time % 16 - 12, .9, 1.75, 4)
			else envelope(age - 2.05, .55, .91, 2.45)
		motion.swimming = age < 0 or age >= 1.67
		motion.opacity = ramp(frame.time - recoverAt, 0, .42)
		if age < 0 then
			motion.pose = heading * lap
			return
		end

		local dive = waterPoint(floor, heading, entry.X, entry.Z)
		-- The leap is drawn around the centre of her lap, which sits 3.6 studs ahead of the player.
		local turn = CFrame.Angles(0, -rejoin, 0)
		local exit = V(0, 0, -3.6) + turn * V(Baked.leapExit[1] * BODY_LENGTH, 0, Baked.leapExit[2] * BODY_LENGTH)
		local breach = waterPoint(floor, heading, exit.X, exit.Z)
		motion.dive = floor.Rotation + dive
		motion.breach = floor.Rotation + breach
		local real = clock.age
		if real < PLUNGE then
			local pose = staged(aim + heading:PointToObjectSpace(dive), play(DIVING, real, false, motion.angles))
			motion.pose = heading * start:Lerp(pose, ramp(real, 0, .8))
		else
			local leap = real - PLUNGE
			local centre = heading:PointToObjectSpace(waterPoint(floor, heading, 0, -3.6))
			local pose = staged(turn + centre, play(LEAPING, leap, false, motion.angles))
			-- Only her height and her tilt are left to settle.
			motion.pose = heading * pose:Lerp(lap, ramp(leap, 2.3, FINISH - UNDERWATER))
		end
	end)
	return motion
end

type Joint = { part: Part, parent: number, offset: Vector3, pose: CFrame, alpha: number }
type Skin = {
	part: MeshPart,
	bones: { Bone },
	restCFrames: { CFrame },
	rootOffset: CFrame,
	alpha: number,
	lastTransparency: number,
}

-- The imported mesh looks toward +Z, the game's poses toward -Z.
local TURN = CFrame.Angles(0, math.pi, 0)

-- Shared skinned MeshPart template cache (deduplicates concurrent CreateMeshPartAsync calls across
-- Mother, Calves, respawns, quality switches, podiums and remote players).
local meshTemplates: { [string]: MeshPart } = {}
local pendingTemplates: { [string]: { thread } } = {}

local function fetchMeshTemplate(id: string): MeshPart?
	local cached = meshTemplates[id]
	if cached then
		return cached
	end

	local waiters = pendingTemplates[id]
	if waiters then
		table.insert(waiters, coroutine.running())
		return coroutine.yield() :: MeshPart?
	end

	local queue: { thread } = {}
	pendingTemplates[id] = queue

	local ok, made = pcall(function()
		return AssetService:CreateMeshPartAsync(Content.fromUri(id))
	end)

	local template: MeshPart? = nil
	if ok and made then
		local meshPart = made :: MeshPart
		meshPart.Archivable = true
		meshPart.Anchored = true
		meshPart.CanCollide = false
		meshPart.CanTouch = false
		meshPart.CanQuery = false
		meshPart.CastShadow = false
		meshPart.Massless = true
		meshTemplates[id] = meshPart
		template = meshPart
	else
		warn("AuroraWhale: no skinned mesh", made)
	end

	pendingTemplates[id] = nil
	for _, thread in queue do
		if coroutine.status(thread) == "suspended" then
			task.spawn(thread, template)
		end
	end

	return template
end

local function skin(scene: AuraKit.Scene, name: string, look: Look, size: number): Skin?
	local id = look.shape.id
	if not id or id == "" then
		return nil
	end

	local expectedContainer = scene.container
	local template = fetchMeshTemplate(id)
	if not template or scene.container ~= expectedContainer then
		return nil
	end

	local part: MeshPart? = nil
	local okClone, cloned = pcall(function()
		return template:Clone()
	end)
	if okClone and cloned and cloned:IsA("MeshPart") then
		part = cloned
	end

	-- Safe fallback if Clone() fails on an atypical engine runtime.
	if not part then
		local okFallback, made = pcall(function()
			return AssetService:CreateMeshPartAsync(Content.fromUri(id))
		end)
		if not okFallback or not made then
			warn("AuroraWhale: no skinned mesh", made)
			return nil
		end
		local fallbackPart = made :: MeshPart
		if scene.container ~= expectedContainer then
			fallbackPart:Destroy()
			return nil
		end
		part = fallbackPart
	end

	local meshPart = part :: MeshPart
	meshPart.Name = name
	meshPart.Anchored, meshPart.CanCollide, meshPart.CanTouch, meshPart.CanQuery = true, false, false, false
	meshPart.CastShadow, meshPart.Massless = false, true
	meshPart.Size = meshPart.MeshSize * size
	meshPart.Material, meshPart.Color, meshPart.Transparency = look.material, look.color, 1

	-- The mesh is bound to bones by name; they only have to exist, at their place in the rest pose.
	local bones: { Bone } = table.create(#ANATOMY)
	local restCFrames: { CFrame } = table.create(#ANATOMY)
	local rootRest = Vector3.zero
	for i, spec in ANATOMY do
		local offset = if i == 1 then spec.offset - look.shape.center else spec.offset
		local restVec = V(-offset.X, offset.Y, -offset.Z)
		if i == 1 then
			rootRest = restVec
		end
		local restCF = CFrame.new(restVec * size)
		restCFrames[i] = restCF
		local bone = Instance.new("Bone")
		bone.Name = spec.name
		bone.CFrame = restCF
		bone.Parent = if i == 1 then meshPart else bones[spec.parent]
		bones[i] = bone
	end
	meshPart.Parent = scene.container
	return {
		part = meshPart,
		bones = bones,
		restCFrames = restCFrames,
		rootOffset = CFrame.new(-rootRest * size),
		alpha = look.alpha,
		lastTransparency = 1,
	}
end

local function poseWhale(
	joints: { Joint },
	skins: { Skin },
	root: CFrame,
	size: number,
	angles: { CFrame },
	skinAngles: { CFrame },
	opacity: number,
	floor: CFrame?
)
	for i, joint in joints do
		local parent = if joint.parent == 0 then root else joints[joint.parent].pose
		joint.pose = parent * CFrame.new(joint.offset * size) * angles[i]
		local alpha = opacity
		if alpha > 0 and floor then
			alpha *= ramp((joint.pose.Position - floor.Position):Dot(floor.LookVector) + .08 * size, 0, 1.16)
		end
		joint.alpha = alpha
		if alpha > 0 then
			joint.part.CFrame = joint.pose
		end
	end
	-- One skin cannot sink piece by piece: it stays while any of head, chest or flukes is above the water.
	local alpha = math.max(joints[1].alpha, joints[2].alpha, joints[9].alpha)
	local hasSkins = #skins > 0
	if alpha > 0 and hasSkins then
		for i = 2, #joints do
			skinAngles[i] = TURN * angles[i] * TURN
		end
	end
	local chestTurn = if alpha > 0 and hasSkins then joints[1].pose * TURN else CFrame.identity
	for _, layer in skins do
		local transparency = 1 - alpha * layer.alpha
		if transparency ~= layer.lastTransparency then
			layer.lastTransparency = transparency
			layer.part.Transparency = transparency
		end
		if alpha > 0 then
			layer.part.CFrame = chestTurn * layer.rootOffset
			local bones = layer.bones
			local restCFrames = layer.restCFrames
			for i = 2, #joints do
				bones[i].CFrame = restCFrames[i] * skinAngles[i]
			end
		end
	end
end

local function ease(u: number): number
	local x = math.clamp(u, 0, 1)
	return x * x * (3 - 2 * x)
end

local BLOW: AuraKit.ParticleSpec = {
	texture = Textures.LibFourPoint, color = ColorSequence.new(IVORY, TEAL), rate = 0, size = .72,
	life = NumberRange.new(1.2, 1.8), speed = NumberRange.new(6.2, 9.4), spread = Vector2.new(15, 15),
	brightness = .8, drag = .32, acceleration = V(0, -3.2, 0), lightEmission = 1,
	fade = fade(1, .25, .5, 1), flipbook = FLIP4,
}
local BLOW_MIST: AuraKit.ParticleSpec = {
	texture = Textures.LibRisingWisp, color = ColorSequence.new(MINT, VIOLET), rate = 0, size = 2.3,
	life = NumberRange.new(1.1, 1.5), speed = NumberRange.new(4.6, 6.6), spread = Vector2.new(11, 11),
	brightness = .5, drag = .3, acceleration = V(0, -1.4, 0), lightEmission = .55,
	fade = fade(1, .8, .86, 1), flipbook = FLIP2,
}

type Light = { image: ImageHandleAdornment, joint: number, at: Vector3, span: number, tier: number, phase: number }

local function whale(scene: AuraKit.Scene, motion: Motion, calf: number, isRemoteLow: boolean): Part?
	local quality = scene.quality or "high"
	local isLow = quality == "low"
	local mother = calf == 0
	local size = BODY_LENGTH * (if mother then 1 else .35)
	local name = if mother then "Mother" else "Calf" .. calf
	local joints: { Joint } = {}
	local skins: { Skin } = {}
	local angles: { CFrame } = table.create(#ANATOMY, CFrame.identity)
	local skinAngles: { CFrame } = table.create(#ANATOMY, CFrame.identity)
	local facings: { CFrame } = table.create(#ANATOMY, CFrame.identity)
	for _, spec in ANATOMY do
		table.insert(joints, {
			part = AuraKit.carrier(scene.container, name .. spec.name), parent = spec.parent, offset = spec.offset,
			pose = CFrame.identity, alpha = 0,
		})
	end
	-- Creating a skinned part waits for its mesh on first load; cached templates clone synchronously.
	local expectedContainer = scene.container
	task.spawn(function()
		for _, look in LOOKS do
			if scene.container ~= expectedContainer then
				return
			end
			if mother or look.calves then
				local made = skin(scene, name .. look.name, look, size)
				if made then
					if scene.container ~= expectedContainer then
						made.part:Destroy()
						return
					end
					table.insert(skins, made)
				end
			end
		end
	end)

	-- The constellation in light, inside the glass.
	local lights: { Light } = {}
	local pins: { [number]: Attachment } = {}
	for i, star in FIGURE do
		local part = joints[star.joint].part
		local at = star.at * size
		if mother then
			pins[i] = AuraKit.pin(part, "Star", at)
		end
		local includeStar = star.tier > 0
			and (if isRemoteLow then star.tier >= 3 else (mother or star.tier >= 3))
		if includeStar then
			local color = if star.tier == 4 then IVORY
				else if star.joint <= 3 then STARLIGHT
				else if star.joint <= 9 then MINT
				else TEAL:Lerp(IVORY, .45)
			local span = size * STAR_SPAN[star.tier]
			table.insert(lights, {
				image = AuraKit.image(part, "StarLight", Textures.StarPoint, Vector2.one * span, color),
				joint = star.joint, at = at, span = span, tier = star.tier, phase = i * 1.7,
			})
		end
	end
	local strokes: { { beam: Beam, a: number, b: number, minor: boolean } } = {}
	for i, line in LINES do
		local a, b = pins[line[1]], pins[line[2]]
		if a and b then
			local minor = i > MAIN_LINES
			local width = if minor then .09 else .12
			local beam = AuraKit.beam(a.Parent :: BasePart, a, b, ColorSequence.new(if minor then TEAL:Lerp(IVORY, .6) else IVORY),
				width, width, NumberSequence.new(if minor then .55 else .32))
			beam.Name = "StarLine"
			beam.LightEmission = 1
			beam.Enabled = false
			table.insert(strokes, { beam = beam, a = FIGURE[line[1]].joint, b = FIGURE[line[2]].joint, minor = minor })
		end
	end
	local specks: { { image: ImageHandleAdornment, joint: number, at: Vector3, phase: number } } = {}
	local songs: { ImageHandleAdornment } = {}
	local blow: AuraKit.Signature = { age = -1 }
	local slap: AuraKit.Signature = { age = -1 }
	if mother then
		-- A sky inside the glass (non-essential micro-specks skipped on low-end mobile to save 30 adornments).
		if not isLow then
			local random = Random.new(7)
			local tints = { IVORY, IVORY, MINT, TEAL, ROSE }
			for i = 1, SPECKS do
				local box = SKY[1 + i % #SKY]
				local spot = box.center + V((random:NextNumber() - .5) * box.size.X, (random:NextNumber() - .5) * box.size.Y,
					(random:NextNumber() - .5) * box.size.Z)
				local span = .2 + .3 * random:NextNumber()
				table.insert(specks, {
					image = AuraKit.image(joints[box.joint].part, "SkySpeck", Textures.Sparkle, Vector2.one * span, tints[1 + i % #tints]),
					joint = box.joint, at = spot * size, phase = i * 2.4,
				})
			end
		end
		-- On remote low (lod == 2 forever, no signature), songs, blow/slap and stardust never render.
		if not isRemoteLow then
			local head = joints[2].part
			for i = 1, 3 do
				songs[i] = AuraKit.image(head, "Song", Textures.LibHalo, Vector2.one, MINT)
			end
			local spout = AuraKit.pin(head, "Blowhole", V(0, .08, -.07) * size)
			for i = 0, 3 do
				AuraKit.burst(scene, spout, BLOW, blow, .05 + i * .12, 5)
			end
			AuraKit.burst(scene, spout, BLOW_MIST, blow, .08, 4)
			AuraKit.burst(scene, AuraKit.pin(joints[9].part, "Slap", V(0, 0, .05) * size), SPRAY, slap, .08, 16)
			-- Through the dive and the leap she sheds stars from her flukes and her fin tips.
			for joint, star in { [9] = 16, [13] = 20, [15] = 24 } do
				AuraKit.sparkles(scene, AuraKit.pin(joints[joint].part, "Stardust", FIGURE[star].at * size), STARS, function()
					return motion.event.age >= 0 and motion.event.age < FALL
				end)
			end
		end
	end

	local lastLOD = -1
	local lastClock, free = 0, 1
	local specksVisible = false
	table.insert(scene.layers, function(frame)
		local lod = frame.lod
		if lod == 2 and lastLOD == 2 and not mother then
			return
		end
		lastLOD = lod
		local t = motion.time
		local wave = t * STROKE + calf * 1.37
		local age = if mother then motion.event.age else -1
		local opacity = if mother then motion.opacity else if lod < 2 then 1 else 0
		local plane = if mother then motion.floor else nil

		-- Free swimming fades out while the signature owns the body.
		local dt = math.clamp(frame.time - lastClock, 0, .1)
		lastClock = frame.time
		free += ((if age >= 0 or frame.calm then 0 else 1) - free) * math.min(1, dt * 2.2)
		-- One 36 s round of moves: barrel roll, pass on the side, spy-hop with the song, fluke slap.
		local beat = t % 36
		local barrel = math.clamp((beat - 3) / 6, 0, 1)
		local spin = if mother and barrel < 1 then TAU * ease(barrel) * free else 0
		local spread = if mother then math.sin(math.pi * barrel) * free else 0
		local side = if mother then envelope(beat - 13, 1.3, 5.6, 7) * free else 0
		local hop = if mother then envelope(beat - 23, 1.6, 5.2, 7) * free else 0
		local song = if mother then envelope(beat - 25, .5, 3, 3.6) * free else 0
		local lift = if mother then envelope(beat - 31.6, .9, 1.5, 1.75) * free else 0
		local strike = if mother then envelope(beat - 33.2, .12, .30, 1.0) * free else 0
		-- Beats, then a glide with the flukes almost still (same clock as orbit()).
		local drive = .5 + .5 * math.cos(t * GLIDE - calf * .8)
		local amp = .4 + .6 * drive

		local lap = frame.heading * orbit(t, 10, 0)
		local pose: CFrame
		if mother then
			pose = motion.pose * CFrame.new(0, 2.6 * hop, 0) * CFrame.Angles(0, -.45 * hop, 0)
				* CFrame.Angles(.70 * hop, 0, 0) * CFrame.Angles(0, 0, spin + 1.35 * side)
			if plane then
				local p = frame.heading:PointToObjectSpace(pose.Position)
				-- Only when she would pass through the player does she thin out.
				local clear = math.max(ramp(V(p.X, 0, p.Z).Magnitude, 1.5, 4.5), ramp(p.Y, 4.1, 7.7))
				opacity *= .45 + .55 * clear
			end
			if not isRemoteLow then
				local blowAge = t % 11
				blow.age = if free > .5 and blowAge < 2 then blowAge else -1
				slap.age = if free > .5 and beat >= 33.2 and beat < 34.7 then beat - 33.2 else -1
			end
		elseif calf == 1 then
			-- Weaves under and behind the mother, sometimes tucking under a fin.
			local w = t * TAU / 9
			pose = lap * CFrame.new(4.6 * math.cos(w), -3.2 + 1.1 * math.sin(2 * w + .6), 4.5 + 2.2 * math.sin(w * .5))
				* CFrame.Angles(.15 * math.cos(2 * w + .6), .28 * math.sin(w), -.3 * math.sin(w))
		else
			-- Corkscrews around her, belly toward her.
			local w = t * TAU / 7
			pose = lap * CFrame.new(3.8 * math.cos(w), -.8 + 3.2 * math.sin(w), 6.5 + 1.5 * math.sin(w * .37))
				* CFrame.Angles(0, 0, w + math.pi * .5)
		end

		-- The swimming loop; its beat fades into a glide, and the calves beat faster.
		local signature = mother and motion.real >= 0
		local chest = play(SWIM, t * (if mother then 1 else 1.5) + calf * 1.37, true, angles)
		for joint = 4, 11 do
			angles[joint] = CFrame.identity:Lerp(angles[joint], amp)
		end
		if not signature then
			local pivot = CFrame.new(ANATOMY[1].offset * size)
			pose *= pivot * (chest.Rotation + chest.Position * size) * pivot:Inverse()
		end
		-- Her moves, layered on the loop. Positive X pitches the nose up, positive Y turns it left.
		angles[2] *= CFrame.Angles(0, -9 * hop * RAD, 0) * CFrame.Angles(-6 * hop * RAD, 0, 0)
		angles[3] *= CFrame.Angles(-9 * song * RAD, 0, 0)
		local bend = (14 * lift - 28 * strike) * RAD
		if bend ~= 0 then
			for _, link in SPINE do
				angles[link.joint] *= CFrame.Angles(bend * link.share, 0, 0)
			end
			angles[9] *= CFrame.Angles(bend * .5, 0, 0)
		end
		-- Fins spread wide through the barrel roll; on the side pass the upper fin stands up and waves.
		angles[12] *= CFrame.Angles(0, 0, (22 * spread + (36 - 8 * math.sin(t * 1.6)) * side) * RAD)
		angles[14] *= CFrame.Angles(0, 0, -22 * spread * RAD)
		if signature then
			-- The Grand Saut takes the whole body, and gives it back as she swims off.
			local weight = ramp(motion.real, 0, .5) * (1 - ramp(motion.real - PLUNGE, 2.2, FINISH - UNDERWATER))
			for joint = 2, #angles do
				angles[joint] = angles[joint]:Lerp(motion.angles[joint], weight)
			end
		end
		poseWhale(joints, skins, pose, size, angles, skinAngles, opacity, plane)

		for i, joint in joints do
			if joint.alpha > .05 then
				facings[i] = AuraKit.cameraSpace(joint.part, frame)
			end
		end
		local flare = if mother then motion.flare else 0
		local pulse = .5 + .5 * math.sin(wave - .55)
		local breath = .5 + .5 * math.sin(t * TAU / 5.6 + calf)
		for _, stroke in strokes do
			local alpha = math.min(joints[stroke.a].alpha, joints[stroke.b].alpha)
			local on = alpha > .05 and (lod < 2 or not stroke.minor)
			if stroke.beam.Enabled ~= on then
				stroke.beam.Enabled = on
			end
			if on then
				stroke.beam.Brightness = alpha * (1.05 + .3 * pulse * drive + .8 * flare)
			end
		end
		for _, light in lights do
			local alpha = joints[light.joint].alpha
			local visible = alpha > .05 and (lod == 0 or light.tier >= 3 or (lod == 1 and light.tier >= 2))
			if light.image.Visible ~= visible then
				light.image.Visible = visible
			end
			if visible then
				local facing = facings[light.joint]
				local twinkle = .5 + .5 * math.cos(t * 2.05 + light.phase)
				local heart = light.tier == 4
				local gain = if heart then 1 + .08 * breath + .16 * pulse * drive + .45 * flare else .9 + .1 * twinkle + .2 * flare
				light.image.CFrame = CFrame.new(light.at) * facing
				light.image.Size = Vector2.one * (light.span * gain)
				light.image.Transparency = 1 - alpha * (if heart then .96 else .72 + .2 * twinkle)
			end
		end
		if #specks > 0 then
			if lod == 0 then
				specksVisible = true
				for _, speck in specks do
					local alpha = joints[speck.joint].alpha
					local visible = alpha > .05
					if speck.image.Visible ~= visible then
						speck.image.Visible = visible
					end
					if visible then
						speck.image.CFrame = CFrame.new(speck.at) * facings[speck.joint]
						speck.image.Transparency = 1 - alpha * (.3 + .5 * (.5 + .5 * math.sin(t * 1.3 + speck.phase)))
					end
				end
			elseif specksVisible then
				specksVisible = false
				for _, speck in specks do
					if speck.image.Visible then
						speck.image.Visible = false
					end
				end
			end
		end
		-- The song: three rings of light leave the mouth one after another during the spy-hop.
		for i, ring in songs do
			local u = (beat - 25.4 - (i - 1) * .7) / 2.2
			local visible = u > 0 and u < 1 and free > .5 and lod < 2 and joints[2].alpha > .05
			if ring.Visible ~= visible then
				ring.Visible = visible
			end
			if visible then
				local facing = facings[2]
				ring.CFrame = CFrame.new(V(0, -.01, -.27 - .30 * u) * size) * facing
				ring.Size = Vector2.one * (size * (.07 + .34 * u))
				ring.Transparency = 1 - .62 * math.sin(math.pi * u) * joints[2].alpha
			end
		end
	end)
	return joints[9].part
end

local function wake(scene: AuraKit.Scene, tail: Part, motion: Motion)
	local quality = scene.quality or "high"
	-- On low-tier mobile, ARCS (fullOnly) and high-fill-rate Trail ribbons are skipped.
	if quality == "low" then
		return
	end
	local texture = WAKE_TEXTURE
	local isHigh = quality == "high"
	for i = -1, 1 do
		local x = i * 4.35
		local sourcePos = V(x, 0, 2.91)
		if isHigh then
			local source = AuraKit.pin(tail, "WakeArc", sourcePos)
			AuraKit.sparkles(scene, source, ARCS, function()
				return motion.swimming and motion.opacity > .9
			end)
		end
		if not texture or texture == "" then
			continue
		end
		local h = if i == 0 then 2.05 else 1.22
		local trail = Instance.new("Trail")
		trail.Name = "AuroraWake"
		trail.Attachment0 = AuraKit.pin(tail, "WakeCrest", sourcePos + UP * h * .37)
		trail.Attachment1 = AuraKit.pin(tail, "WakeHem", sourcePos - UP * h * .63)
		trail.FaceCamera = true
		trail.Color = ColorSequence.new(if i == 0 then TEAL else if i < 0 then GREEN else ROSE, VIOLET)
		trail.Texture, trail.TextureMode = texture, Enum.TextureMode.Stretch
		trail.LightEmission, trail.LightInfluence = 1, 0
		trail.Brightness = if i == 0 then 1.21 else .93
		trail.Transparency = fade(.99, .39, .63, 1)
		trail.WidthScale = NumberSequence.new(.86, .15)
		trail.Lifetime = if i == 0 then 2.28 else 1.56
		trail.MinLength = .16
		trail.Enabled = false
		trail.Parent = tail
		table.insert(scene.layers, function(frame)
			local enabled = frame.lod == 0 and not frame.calm and motion.swimming and motion.opacity > .9
			if trail.Enabled ~= enabled then
				trail.Enabled = enabled
				if not enabled then
					trail:Clear()
				end
			end
		end)
	end
end

type Water = { water: Piece?, foam: Piece? }

local function water(scene: AuraKit.Scene, name: string, shape: Shape, white: Shape, color: Color3, strength: number, texture: string?): Water
	return {
		water = piece(scene, name, shape, 1, color, strength, texture, 1.6),
		foam = piece(scene, name .. "Foam", white, 1, rgb(226, 244, 255), math.min(1, strength + .2)), -- foam is cold white, not the ivory of her stars
	}
end

local function lay(part: Piece?, shape: Shape, pose: CFrame, scale: Vector3, alpha: number)
	if part then
		part.layer.part.Transparency = 1 - part.alpha * alpha
		if alpha > 0 then
			part.layer.part.CFrame = pose
			part.layer.mesh.Scale = scale
			part.layer.mesh.Offset = shape.center * scale
		end
	end
end

-- A swell on the water: `radius` and `tall` in studs.
local function roll(ring: Water, plane: CFrame, turn: number, radius: number, tall: number, alpha: number)
	local pose = plane * CFrame.new(0, 0, -.1) * FLAT_MESH * CFrame.Angles(0, turn, 0)
	local scale = V(radius, tall / SWELL.size.Y, radius)
	lay(ring.water, SWELL, pose, scale, alpha)
	lay(ring.foam, SWELL_FOAM, pose, scale, alpha)
end

local function sea(scene: AuraKit.Scene, ground: AuraKit.Ground, motion: Motion, isRemoteLow: boolean)
	local plate = ground.anchor.Parent :: Part
	local cards: { { part: Part, beam: Beam } } = {}
	for _, spec in SEAS do
		local part = AuraKit.carrier(scene.container, spec.name)
		local beam = AuraKit.additiveCard(part, spec.name, spec.texture, Vector2.one * spec.size, spec.color, CFrame.identity)
		beam.Transparency = NumberSequence.new(1 - spec.alpha)
		table.insert(cards, { part = part, beam = beam })
	end
	local swells: { Water } = {}
	local returnWave: Water? = nil
	local whirlPart: Part? = nil
	local whirl: Beam? = nil
	if not isRemoteLow then
		for i = 1, 3 do
			swells[i] = water(scene, "Swell" .. i, SWELL, SWELL_FOAM, rgb(126, 206, 255), .42, CAUSTICS)
		end
		returnWave = water(scene, "FallingTide", SWELL, SWELL_FOAM, rgb(167, 229, 255), .6, CAUSTICS)
		local wp = AuraKit.carrier(scene.container, "DiveWater")
		local wb = AuraKit.additiveCard(wp, "DiveWater", Textures.LibEnergyWind, Vector2.one * 10.1, TEAL, CFrame.identity)
		wb.Transparency = NumberSequence.new(.46)
		whirlPart = wp
		whirl = wb
	end
	local wasWet = false
	table.insert(scene.layers, function(frame)
		local t, age = motion.time, motion.event.age
		local swell = envelope(age, .48, .98, 1.68)
		local impact = age - FALL + .18
		local fall = envelope(impact, .43, .61, 1.27)
		for i, card in cards do
			if card.beam.Enabled ~= ground.visible then
				card.beam.Enabled = ground.visible
			end
			if ground.visible then
				local spec = SEAS[i]
				card.part.CFrame = plate.CFrame * CFrame.new(0, 0, -.019 * i) * CFrame.Angles(0, 0, t * spec.speed + .71 * i)
				card.beam.Brightness = spec.light + .34 * swell + .19 * fall + .14 * motion.flare
			end
		end
		if isRemoteLow then
			return
		end
		local wet = ground.visible and frame.lod < 2 and not frame.calm
		if wet or wasWet then
			wasWet = wet
			-- Low swells are born near the middle and roll out to the shore; a stronger one leaves when she falls back.
			for i, ring in swells do
				local cycle = (t / 6 + (i - 1) / #swells) % 1
				local crest = math.sin(math.pi * cycle)
				roll(ring, plate.CFrame, i * 2.1, 2.5 + 11 * cycle, .3 + .85 * crest, if wet then crest ^ .8 else 0)
			end
			if returnWave then
				roll(returnWave, plate.CFrame, 1, 3 + 12 * ramp(impact, 0, 1.4), .4 + 1.3 * fall, if wet then fall else 0)
			end
		end
		if whirl and whirlPart then
			local whirlOn = wet and swell > 0
			if whirl.Enabled ~= whirlOn then
				whirl.Enabled = whirlOn
			end
			if whirlOn then
				whirlPart.CFrame = motion.dive * CFrame.new(0, 0, -.14) * CFrame.Angles(0, 0, -t * .62)
				whirl.Brightness = 1.36 * swell
			end
		end
	end)
end

local SKY_COLOR = {
	ColorSequenceKeypoint.new(0, GREEN), ColorSequenceKeypoint.new(.39, TEAL),
	ColorSequenceKeypoint.new(.76, rgb(171, 183, 255)), ColorSequenceKeypoint.new(1, ROSE),
}
local VEILS = {
	{ angle = 1.69, radius = 11.6, height = 18.9, sweep = .55 },
	{ angle = 2.43, radius = 13.0, height = 20.0, sweep = .51 },
	{ angle = -2.14, radius = 12.6, height = 19.3, sweep = .70 },
}

local function veil(scene: AuraKit.Scene, ground: AuraKit.Ground, motion: Motion, isRemoteLow: boolean)
	if isRemoteLow then
		return
	end
	local texture = VEIL_TEXTURE
	if not texture or texture == "" then
		return
	end
	local isLow = (scene.quality or "high") == "low"
	local bands: { { root: Attachment, tip: Attachment, beam: Beam, row: number, col: number } } = {}
	local fadeAlong = fade(.995, .74, .82, .995)
	local color = ColorSequence.new(SKY_COLOR)
	local part = AuraKit.carrier(scene.container, "VeilFrame")
	for row = 1, #VEILS do
		for col = 1, 7 do
			if isLow and col % 2 ~= 0 then
				continue
			end
			local root = AuraKit.pin(part, "VeilFoot", Vector3.zero)
			local tip = AuraKit.pin(part, "VeilCrown", Vector3.zero)
			local cloth = AuraKit.beam(part, root, tip, color, 3.12, 4.15, fadeAlong)
			cloth.Name = "AuroraVeil"
			cloth.Enabled = false
			cloth.LightEmission = 1
			cloth.Texture = texture
			cloth.TextureMode, cloth.TextureLength, cloth.TextureSpeed = Enum.TextureMode.Stretch, 1, 0
			cloth.CurveSize0, cloth.CurveSize1 = 6.6, 6.1
			table.insert(bands, { root = root, tip = tip, beam = cloth, row = row, col = col })
		end
	end
	local plate = ground.anchor.Parent :: Part
	local lastLOD = -1
	table.insert(scene.layers, function(frame)
		local lod, t, flare = frame.lod, motion.time, motion.flare
		if lod ~= lastLOD then
			for _, strand in bands do
				strand.beam.Enabled = lod == 0 or (lod == 1 and strand.col % 2 == 0)
				strand.beam.Segments = if lod == 0 and not isLow then 12 else 7
			end
			lastLOD = lod
		end
		if lod == 2 then
			return
		end
		local baseY = if ground.visible then math.max(frame.heading.Y - 3.5, plate.Position.Y) else frame.heading.Y - 3
		part.CFrame = frame.heading + UP * (baseY - frame.heading.Y)
		for _, strand in bands do
			if not strand.beam.Enabled then
				continue
			end
			local spec = VEILS[strand.row]
			local u = (strand.col - 4) / 3
			local a = spec.angle + spec.sweep * u + .068 * math.sin(t * .53 + strand.row * 2.1 + u * 1.96)
			local fold = math.sin(t * .71 - 3.0 * u + strand.row * 1.3)
			local p0 = polar(a, spec.radius + .9 * fold + 1.5 * flare, .46 + .15 * fold)
			local p1 = polar(a - .31 * math.sign(a) + .09 * fold, spec.radius + 1.55 + 1.6 * flare,
				spec.height + .68 * fold - 1.39 * math.abs(u) + 2.2 * flare)
			local radial = polar(a, 1, 0)
			local lean = polar(a + math.pi * .5, 1, 0) * math.sign(a)
			strand.root.CFrame = CFrame.fromMatrix(p0, (UP + lean * .3).Unit, radial)
			strand.tip.CFrame = CFrame.fromMatrix(p1, (UP - lean * .68).Unit, radial)
			local width = (if lod == 0 and not isLow then 1 else 1.64) * (1 + .26 * flare)
			strand.beam.Width0, strand.beam.Width1 = 3.12 * width, 4.15 * width
			strand.beam.Brightness = (.84 - .26 * math.abs(u) + .11 * fold) * (.6 + 1.0 * flare)
		end
	end)
end

local function splash(scene: AuraKit.Scene, motion: Motion)
	local event = motion.event
	local crowns = {
		-- The net of reflections is mostly holes: a thrown sheet of water needs the streaked texture to read.
		water(scene, "DiveCrown", CROWN, CROWN_FOAM, rgb(150, 226, 255), .85, Textures.LibEnergyWind),
		water(scene, "BreachCrown", CROWN, CROWN_FOAM, rgb(170, 240, 255), .95, Textures.LibEnergyWind),
	}
	local bases = { AuraKit.carrier(scene.container, "DiveSpray"), AuraKit.carrier(scene.container, "BreachFoam") }
	local shafts: { Beam } = {}
	for i = -1, 1 do
		local part = bases[2]
		local foot = AuraKit.pin(part, "FoamFoot", V(i * .83, 0, -.15))
		local top = AuraKit.pin(part, "FoamCrest", V(i * 2.01, -.79, -16.3 + math.abs(i) * 2.1))
		local shaft = AuraKit.beam(part, foot, top, ColorSequence.new(MINT, VIOLET), 2.33, .54, fade(.94, .60, .82, 1))
		shaft.Name, shaft.Enabled = "BreachSpout", false
		shaft.Texture, shaft.TextureMode, shaft.TextureSpeed = Textures.BeamFeather, Enum.TextureMode.Stretch, 0
		shaft.LightEmission, shaft.Segments = 1, 9
		shafts[#shafts + 1] = shaft
	end
	local foamRise = 0
	local wasActive = false
	table.insert(scene.layers, function()
		local age = event.age
		local active = age >= 0
		if not active and not wasActive then
			return
		end
		wasActive = active
		local dive, breach = age - DIVE + .37, age - SPLASH + .29
		local alpha0, alpha1 = envelope(dive, .42, .61, 1.02), envelope(breach, .43, .62, 1.23)
		local spout = envelope(age - SPLASH + .19, .45, .70, 1.28)
		foamRise = spout
		if active then
			bases[1].CFrame, bases[2].CFrame = motion.dive * FLAT_MESH, motion.breach
		end
		local spoutOn = spout > 0
		for _, shaft in shafts do
			if shaft.Enabled ~= spoutOn then
				shaft.Enabled = spoutOn
			end
			if spoutOn then
				shaft.Brightness = 1.32 * spout
			end
		end
		for i, crown in crowns do
			local alpha = if i == 1 then alpha0 else alpha1
			local a = if i == 1 then dive else breach
			local spread = ramp(a, 0, if i == 1 then .99 else 1.19)
			local rise = envelope(a, .43, .53, if i == 1 then 1.02 else 1.23)
			local r = if i == 1 then 2.13 + 3.25 * spread else 2.27 + 4.09 * spread
			local scale = V(r, .49 + (if i == 1 then 3.42 else 5.2) * rise, r)
			local plane = if i == 1 then motion.dive else motion.breach
			local pose = plane * CFrame.new(0, 0, -.09) * FLAT_MESH * CFrame.Angles(0, .29 * i + a * .29, 0)
			lay(crown.water, CROWN, pose, scale, alpha)
			lay(crown.foam, CROWN_FOAM, pose, scale, alpha)
		end
	end)
	AuraKit.burst(scene, AuraKit.pin(bases[1], "DiveDrops", V(0, .3, 0)), SPRAY, event, DIVE, 18)
	-- The water plane points along its normal; rotate emitter +Y into that normal.
	local function foamPin(name: string, x: number, h: number): Attachment
		local pin = AuraKit.pin(bases[2], name, V(x, 0, -h))
		pin.CFrame *= FLAT_MESH
		return pin
	end
	AuraKit.burst(scene, foamPin("BreachDrops", 0, .24), SPRAY, event, SPLASH + .15, 22)
	if (scene.quality or "high") == "high" then
		for i = -1, 1 do
			AuraKit.sparkles(scene, foamPin("RisingFoam", i * 1.25, .48 + math.abs(i) * 1.4), FOAM, function()
				return foamRise > .16
			end)
		end
	end
	local cloud = AuraKit.carrier(scene.container, "SeaRain")
	table.insert(scene.layers, function(frame)
		if event.age >= 0 then
			cloud.CFrame = frame.heading * CFrame.new(0, 0, -5.7)
		end
	end)
	for i = 1, 7 do
		local p = polar(i * TAU / 7 + .25, 5.9 + (i % 3) * .93, 10.8 + (i % 3) * 1.31)
		local source = AuraKit.pin(cloud, "FallRain", p)
		AuraKit.burst(scene, source, if i % 2 == 0 then RAIN_STARS else RAIN, event, FALL + (i % 4) * .135, 8)
	end
end

local function plankton(scene: AuraKit.Scene, motion: Motion, isRemoteLow: boolean)
	if isRemoteLow then
		return
	end
	local isLow = (scene.quality or "high") == "low"
	local part = scene.body
	local anchors: { Attachment } = {}
	local pearls: { { image: ImageHandleAdornment, slot: number } } = {}
	local anchorCount = if isLow then 4 else 8
	for i = 1, anchorCount do
		anchors[i] = AuraKit.pin(part, "Plankton", Vector3.zero)
		AuraKit.sparkles(scene, anchors[i], if i % 2 == 0 then DROPS else STARS)
	end
	for i = 1, 12 do
		if isLow and i % 3 ~= 1 then
			continue
		end
		local color = if i % 3 == 0 then MINT else if i % 3 == 1 then TEAL else VIOLET
		table.insert(pearls, {
			image = AuraKit.image(part, "TideGlint", Textures.LibStar11, Vector2.one * (.43 + (i % 4) * .16), color),
			slot = i,
		})
	end
	table.insert(scene.layers, function(frame)
		local t = motion.time
		if frame.lod < 2 and not frame.calm then
			for i, pin in anchors do
				local a = i * TAU / #anchors - t * .17
				pin.Position = polar(a, 6.3 + (i % 3) * 1.62, -2.1 + (i % 4) * 1.05 + .49 * math.sin(a * 2))
			end
		end
		local facing = if frame.lod < 2 then AuraKit.cameraSpace(part, frame) else CFrame.identity
		for _, pearl in pearls do
			local i = pearl.slot
			local show = frame.lod == 0 or (frame.lod == 1 and i % 3 == 1)
			if pearl.image.Visible ~= show then
				pearl.image.Visible = show
			end
			if show then
				local a = i * TAU / 12 + t * .25
				local p = polar(a, 8.72 + .68 * math.sin(2 * a), -1.9 + .66 * math.cos(2 * a + i * .36))
				pearl.image.CFrame = CFrame.new(p) * facing
				pearl.image.Transparency = .20 + .29 * (1 + math.sin(t * 1.01 + i * .83))
			end
		end
	end)
end

local function build(character: Model, ctx: AuraKit.Context): AuraKit.Handle
	local scene = AuraKit.new(ID)
	local isRemoteLow = (scene.quality or "high") == "low" and not ctx.isLocal
	local ground = AuraKit.ground(scene, character, 15)
	local clock = AuraKit.signature(scene, NumberRange.new(13, 16), FINISH + PLUNGE - UNDERWATER)
	local motion = grandSaut(scene, ground, clock)
	sea(scene, ground, motion, isRemoteLow)
	local tail = whale(scene, motion, 0, isRemoteLow)
	if not isRemoteLow then
		whale(scene, motion, 1, false)
		whale(scene, motion, 2, false)
	end
	if tail then
		wake(scene, tail, motion)
	end
	veil(scene, ground, motion, isRemoteLow)
	if not isRemoteLow then
		splash(scene, motion)
	end
	plankton(scene, motion, isRemoteLow)
	return AuraKit.mount(scene, character, ctx)
end

return { Id = ID, Name = "Baleine des Aurores", Tier = 6, build = build }
