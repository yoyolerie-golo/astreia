--!strict
local AuraKit = require(script.Parent.Parent.AuraKit)
local AuraMeshes = require(script.Parent.Parent.AuraMeshes)
local Textures = require(script.Parent.Parent.AuraTextures)

local ID = "MidnightMantle"
local V, rgb = Vector3.new, Color3.fromRGB
local TAU, RAD = math.pi * 2, math.pi / 180
local ramp, envelope = AuraKit.ramp, AuraKit.envelope
-- These are COLOUR star maps: a near-white tint preserves their Milky Way and blue/violet sky.
local SKY_TINT = rgb(205, 210, 255)
local INDIGO = rgb(103, 91, 214)
local BLUE = rgb(146, 166, 255)
local GOLD = rgb(226, 160, 66)
local IVORY = rgb(206, 196, 168)
local CLOTH = (Textures :: any).MidnightMantleCloth :: string?
local WING_CLOTH = (Textures :: any).MidnightMantleWingCloth :: string?
local FINISH = 5.8

type Shape = { id: string?, size: Vector3, center: Vector3, pivot: Vector3 }
-- metrics.json: native Roblox studs, centres already LOCAL to the exported origin.
-- Every exported pivot is (0,0,0), not the ground-space joint position.
-- Yoke: +Y up, +Z back. Fall: -Y/+Z drape. Train: +Z length, +X width.
-- Wings: -Y length; Left is reflected through X=0, including its embroidered face, NOT RotY(pi).
-- Clasp/Crown: -Z front, +Y up. Star: XY plane, thickness along Z.
local SHAPES: { [string]: Shape } = {
	Yoke = { id = (AuraMeshes :: any).MidnightMantleYoke :: string?,
		size = V(3.4391, 3.6846, 2.0366), center = V(0, -0.4123, 0.4466), pivot = V(0, 0, 0) },
	YokeInlay = { id = (AuraMeshes :: any).MidnightMantleYokeInlay :: string?,
		size = V(3.4506, 3.6756, 2.11), center = V(0.0003, -0.4052, 0.4706), pivot = V(0, 0, 0) },
	Fall = { id = (AuraMeshes :: any).MidnightMantleFall :: string?,
		size = V(6.3952, 2.6503, 3.2672), center = V(0, -0.9104, 1.251), pivot = V(0, 0, 0) },
	FallInlay = { id = (AuraMeshes :: any).MidnightMantleFallInlay :: string?,
		size = V(6.3692, 2.0506, 2.8877), center = V(0, -1.0982, 1.4486), pivot = V(0, 0, 0) },
	Train = { id = (AuraMeshes :: any).MidnightMantleTrain :: string?,
		size = V(8.0338, 0.6874, 9.5725), center = V(0, -0.0004, 4.2537), pivot = V(0, 0, 0) },
	TrainInlay = { id = (AuraMeshes :: any).MidnightMantleTrainInlay :: string?,
		size = V(8.058, 0.5989, 8.5836), center = V(0, 0.0005, 4.777), pivot = V(0, 0, 0) },
	Wing = { id = (AuraMeshes :: any).MidnightMantleWing :: string?,
		size = V(4.1924, 9.1473, 0.2407), center = V(0.4098, -4.2211, 0), pivot = V(0, 0, 0) },
	WingInlay = { id = (AuraMeshes :: any).MidnightMantleWingInlay :: string?,
		size = V(4.2493, 9.582, 0.9839), center = V(0.4108, -4.399, 0), pivot = V(0, 0, 0) },
	WingLeft = { id = (AuraMeshes :: any).MidnightMantleWingLeft :: string?,
		size = V(4.1924, 9.1473, 0.2407), center = V(-0.4098, -4.2211, 0), pivot = V(0, 0, 0) },
	WingLeftInlay = { id = (AuraMeshes :: any).MidnightMantleWingLeftInlay :: string?,
		size = V(4.2493, 9.582, 0.9839), center = V(-0.4108, -4.399, 0), pivot = V(0, 0, 0) },
	Clasp = { id = (AuraMeshes :: any).MidnightMantleClasp :: string?,
		size = V(1.224, 0.871, 0.1955), center = V(0, -0.0305, -0.0083), pivot = V(0, 0, 0) },
	Crown = { id = (AuraMeshes :: any).MidnightMantleCrown :: string?,
		size = V(2.9472, 1.6857, 2.9694), center = V(0.001, 0.4562, 0.0014), pivot = V(0, 0, 0) },
	Star = { id = (AuraMeshes :: any).MidnightMantleStar :: string?,
		size = V(1, 1, 0.27), center = V(0, 0, 0), pivot = V(0, 0, 0) },
}

-- Parent-first hinges from metrics.json, relative to their parent's exported origin.
-- At 1.25 the crown is 2.107 studs tall: it cannot fit between head top 5.05 and name bottom 6.5.
-- Its hinge stays at 8.80 (not 9.4); the level lower rim is 8.317, clear of the 8-stud name top.
local CROWN_CLEARANCE = 2.85
local WORN_SIZE, TRAIN_SIZE, CROWN_SIZE = 1.3, 1.6, 1.25
local ANATOMY = {
	{ name = "Yoke", parent = 0, hinge = V(0, 4.3, 0) },
	{ name = "Fall", parent = 1, hinge = V(0, -1.72, 0.92) },
	{ name = "Train", parent = 2, hinge = V(0, -2.16, 2.13) },
	{ name = "WingRight", parent = 1, hinge = V(1.12, -0.06, 0.16) },
	{ name = "WingLeft", parent = 1, hinge = V(-1.12, -0.06, 0.16) },
	{ name = "Clasp", parent = 1, hinge = V(0, -0.26, -0.54) },
	{ name = "Crown", parent = 0, hinge = V(0, 5.95, 0) },
}

type Key = { at: number, value: Vector3 }
type Clip = { Key }
-- Degrees, additive to idle. Smoothstep between authored keys gives held weight, not a flapping motor.
local UNFURL: Clip = {
	{ at = 0, value = V(0, 0, 0) }, { at = 0.55, value = V(-3, 4, -1) },
	{ at = 1.85, value = V(59, -28, 82) }, { at = 3.15, value = V(57, -26, 79) },
	{ at = 4.15, value = V(28, -12, 39) }, { at = 5.05, value = V(-1.5, 1, -0.7) },
	{ at = 5.6, value = V(0, 0, 0) },
}
local BILLOW: Clip = {
	{ at = 0, value = V(0, 0, 0) }, { at = 0.55, value = V(2, 0, 0) },
	{ at = 1.95, value = V(-12, 0, 0) }, { at = 3.05, value = V(-11, 0, 0) },
	{ at = 4.55, value = V(2, 0, 0) }, { at = 5.55, value = V(0, 0, 0) },
}
local TRAIN_WIND: Clip = {
	{ at = 0, value = V(0, 0, 0) }, { at = 0.9, value = V(0, 0, 0) },
	{ at = 2.4, value = V(-12, 0, 0) }, { at = 3.4, value = V(-10, 0, 0) },
	{ at = 4.95, value = V(0.8, 0, 0) }, { at = FINISH, value = V(0, 0, 0) },
}
local CATCH: Clip = {
	{ at = 0, value = V(0, 0, 0) }, { at = 0.55, value = V(-2, 2, -1) },
	{ at = 1.45, value = V(14, -8, 18) }, { at = 2.65, value = V(-1, 1, -0.6) },
	{ at = 3.8, value = V(0, 0, 0) },
}
local SHRUG: Clip = {
	{ at = 0, value = V(0, 0, 0) }, { at = 0.7, value = V(-2, 3, -1) },
	{ at = 1.7, value = V(18, -9, 25) }, { at = 3.15, value = V(5, -2, 7) },
	{ at = 3.8, value = V(-1, 1, -0.5) }, { at = 4.4, value = V(0, 0, 0) },
}

local function clip(keys: Clip, age: number): Vector3
	if age <= 0 or age >= keys[#keys].at then
		return Vector3.zero
	end
	for i = 2, #keys do
		local b, a = keys[i], keys[i - 1]
		if age <= b.at then
			return a.value:Lerp(b.value, ramp(age, a.at, b.at))
		end
	end
	return Vector3.zero
end

local function rotation(v: Vector3): CFrame
	-- sculpt.py rbx_rot_matrix: Ry @ Rx @ Rz, NOT CFrame.Angles(x,y,z).
	return CFrame.Angles(0, v.Y * RAD, 0) * CFrame.Angles(v.X * RAD, 0, 0) * CFrame.Angles(0, 0, v.Z * RAD)
end

local function wing(v: Vector3, side: number): CFrame
	-- 117 degrees at the crest lifts the sculpt's -8.77Y tip to about 10 studs, rather than a flat span.
	return rotation(V(math.clamp(v.X, -70, 5), side * math.clamp(v.Y, -25, 30), side * math.clamp(v.Z, 12, 125)))
end

type Spring = { value: Vector3, velocity: Vector3 }
local function spring(): Spring
	return { value = Vector3.zero, velocity = Vector3.zero }
end

local function follow(state: Spring, target: Vector3, dt: number, omega: number)
	-- Exact underdamped solution: bounded through hitches, with a soft stop overshoot.
	local damping = 0.72 * omega
	local frequency = omega * math.sqrt(1 - 0.72 ^ 2)
	local decay = math.exp(-damping * dt)
	local c, s = math.cos(frequency * dt), math.sin(frequency * dt)
	local offset = state.value - target
	local tangent = (state.velocity + offset * damping) / frequency
	state.value = target + (offset * c + tangent * s) * decay
	state.velocity = (state.velocity * c - (tangent * damping + offset * frequency) * s) * decay
end

type Piece = { layer: AuraKit.SculptLayer, offset: CFrame }
type Visual = { piece: Piece, transparency: number, inlay: boolean }
type Joint = { part: Part, pose: CFrame, visuals: { Visual } }
type Loading = { remaining: number, started: number? }
type Motion = { time: number, orbit: number, age: number, strength: number, flare: number, reveal: number, base: CFrame }

local function sculpt(
	scene: AuraKit.Scene, name: string, shape: Shape, size: number, color: Color3, map: string?
): Piece?
	local id = shape.id
	if not id or id == "" then
		return nil
	end
	local layer = AuraKit.sculpt(scene, name, {
		id = id, size = size, color = color, map = map, glow = 1.8, transparency = 1,
	})
	if not layer then
		return nil
	end
	-- MeshPart CFrame is the BOUNDS CENTRE; the offset turns with the authored hinge.
	return { layer = layer, offset = CFrame.new((shape.center - shape.pivot) * size) }
end

local function lay(piece: Piece, hinge: CFrame, transparency: number, reveal: number)
	piece.layer.part.Transparency = 1 - (1 - transparency) * reveal
	if reveal > 0 and transparency < 1 then
		piece.layer.part.CFrame = hinge * piece.offset
	end
end

local function wardrobe(scene: AuraKit.Scene, loading: Loading): { Joint }
	local joints: { Joint } = {}
	for _, spec in ANATOMY do
		table.insert(joints, {
			part = AuraKit.carrier(scene.container, spec.name .. "Hinge"), pose = CFrame.identity, visuals = {},
		})
	end
	-- First loads yield; all four sculpt builders share one reveal barrier.
	task.spawn(function()
		local function add(i: number, shape: Shape, name: string, transparency: number, color: Color3,
			map: string?, size: number, inlay: boolean)
			local piece = sculpt(scene, name, shape, size, color, map)
			if piece then
				table.insert(joints[i].visuals, { piece = piece, transparency = transparency, inlay = inlay })
			end
		end
		for i = 1, 5 do
			local key = if i == 4 then "Wing" else ANATOMY[i].name
			local map = if i >= 4 then WING_CLOTH else CLOTH
			local size = if i == 3 then TRAIN_SIZE else WORN_SIZE
			if map and map ~= "" then
				add(i, SHAPES[key], ANATOMY[i].name .. "Sky", if i >= 4 then 0.35 else 0.1, SKY_TINT, map, size, false)
			end
			-- Deeper Neon gold keeps the drawing coloured under bloom; lift it 1.2% off the cloth.
			add(i, SHAPES[key .. "Inlay"], ANATOMY[i].name .. "Gold", if i == 3 then 0.45 else 0.28, GOLD, nil, size * 1.012, true)
		end
		add(6, SHAPES.Clasp, "IvoryMoonClasp", 0.28, IVORY, nil, WORN_SIZE, true)
		add(7, SHAPES.Crown, "SevenPointCrown", 0.1, GOLD, nil, CROWN_SIZE, true)
		loading.remaining -= 1
	end)
	return joints
end

local function floorRotation(base: CFrame, normal: Vector3): CFrame
	local look = base.LookVector
	local tangent = (look - normal * look:Dot(normal)).Unit
	return CFrame.lookAlong(Vector3.zero, tangent, normal)
end

local function pose(joints: { Joint }, angles: { CFrame }, base: CFrame, ground: AuraKit.Ground, flare: number, sky: number, reveal: number)
	local plate = ground.anchor.Parent :: Part
	for i, joint in joints do
		local spec = ANATOMY[i]
		local parent = if spec.parent == 0 then base else joints[spec.parent].pose
		-- Scale CHILD offsets about the fitted shoulder line; never scale its height above the feet.
		local hinge = if spec.parent == 0 then spec.hinge else spec.hinge * WORN_SIZE
		local at = parent * CFrame.new(hinge) * angles[i]
		if i == 3 then
			-- Train inherits the Fall's HINGE POSITION, not its pitch twice.
			local level = if ground.visible then floorRotation(base, plate.CFrame.LookVector) else base.Rotation
			at = (level * angles[i]).Rotation + at.Position
			if ground.visible then
				local normal = plate.CFrame.LookVector
				local shape = SHAPES.Train
				local scale = TRAIN_SIZE * 1.012
				local extent = shape.size * (0.5 * scale)
				local radius = math.abs(at.RightVector:Dot(normal)) * extent.X
					+ math.abs(at.UpVector:Dot(normal)) * extent.Y
					+ math.abs(at.ZVector:Dot(normal)) * extent.Z
				local bottom = (at * ((shape.center - shape.pivot) * scale) - plate.Position):Dot(normal) - radius
				at += normal * math.max(0, 0.045 - bottom)
			end
		end
		joint.pose, joint.part.CFrame = at, at
		for _, visual in joint.visuals do
			-- Do not whiten the broad embroidery by making it opaque during the signature.
			lay(visual.piece, at, visual.transparency, reveal)
			local layer = visual.piece.layer
			if visual.inlay then
				layer.part.Color = if i == 6 then IVORY else GOLD:Lerp(IVORY, 0.22 * flare)
			elseif layer.paint then
				-- The sky holds at 2.6 for one second; embroidery keeps its authored opacity.
				local glow = if i == 3 then 2.0 else 1.8
				layer.paint.EmissiveStrength = glow + (2.6 - glow) * sky
			end
		end
	end
end

local function animate(
	scene: AuraKit.Scene, character: Model, root: BasePart, joints: { Joint }, ground: AuraKit.Ground, event: AuraKit.Signature, loading: Loading
): Motion
	local torsoInstance = character:FindFirstChild("UpperTorso") or character:FindFirstChild("Torso")
	local torso = if torsoInstance and torsoInstance:IsA("BasePart") then torsoInstance else root
	local shoulderAt = V(0, torso.Size.Y * 0.5 - 0.12, 0)
	local motion: Motion = { time = 0, orbit = 0, age = -1, strength = 1, flare = 0, reveal = 0, base = CFrame.identity }
	local fall, train, crown = spring(), spring(), spring()
	local angles: { CFrame } = table.create(#ANATOMY, CFrame.identity)
	local previousLook: Vector3? = nil
	local lastTime, nextPose, lastLOD, rate = 0, 0, -1, 1
	table.insert(scene.layers, function(frame)
		local dt = frame.time - lastTime
		lastTime = frame.time
		if loading.remaining == 0 and motion.reveal < 1 then
			local started = loading.started or frame.time
			loading.started = started
			motion.reveal = ramp(frame.time, started, started + 0.6)
		end
		local look = root.CFrame.LookVector
		local flat = V(look.X, 0, look.Z)
		local heading = if flat.Magnitude > 0.001 then CFrame.lookAlong(Vector3.zero, flat) else frame.heading.Rotation
		local shoulder = torso.CFrame:PointToWorldSpace(shoulderAt)
		local base = heading + shoulder - Vector3.yAxis * ANATOMY[1].hinge.Y
		motion.base = base
		local turn = 0
		local previous = previousLook
		if previous and dt > 0 then
			local relative = heading:VectorToObjectSpace(previous)
			turn = math.clamp(math.atan2(relative.X, -relative.Z) / dt, -2.5, 2.5)
		end
		previousLook = heading.LookVector
		local response = 1 - math.exp(-dt * 4)
		rate += ((if frame.calm then 0 else 1) - rate) * response
		motion.time += dt * rate
		motion.strength += ((if frame.calm or frame.lod > 0 then 0 else 1) - motion.strength) * response
		if event.age >= 0 then
			motion.age = event.age
		elseif motion.age >= 0 then
			-- If quality/reduced motion cancels the kit event, ease out the current story rather than pop.
			motion.age += dt
			if motion.age >= FINISH then
				motion.age = -1
			end
		end
		local t, age = motion.time, motion.age
		local story = motion.strength
		local open = envelope(age - 0.55, 1.3, 2.7, 4.9) * story
		motion.flare = envelope(age - 1.3, 1.05, 2.4, 4.2) * story
		motion.orbit += dt * rate * (1 - 0.85 * open)
		local velocity = heading:VectorToObjectSpace(root.AssemblyLinearVelocity)
		local speed = math.min(1, V(velocity.X, 0, velocity.Z).Magnitude / 18) * rate
		local sideways = math.clamp(-velocity.X * 0.10, -2, 2) * rate
		follow(fall, V(-9 * speed, -3 * turn * rate, sideways), dt, 5.2)
		follow(train, V(-0.65 * speed, fall.value.Y * 0.72, fall.value.Z * 0.24), dt, 2.7)
		follow(crown, V(-1.7 * speed, -3 * turn * rate, sideways * 0.6), dt, 2.2)
		if frame.time >= nextPose or lastLOD ~= frame.lod then
			nextPose = frame.time + (if frame.lod == 2 then 1 / 12 elseif frame.lod == 1 then 1 / 30 else 0)
			lastLOD = frame.lod
			local breath = t * TAU / 8.8
			local free = (1 - envelope(age, 0.65, 4.5, FINISH) * story) * rate
			local catchAge, shrugAge = t % 32 - 5, t % 32 - 18
			local catch = clip(CATCH, catchAge) * free
			local shrug = clip(SHRUG, shrugAge) * free
			angles[1] = rotation(V(0.45 * math.sin(breath), 0.55 * math.sin(breath * 0.5), 0.45 * math.sin(breath - 0.4)))
			local billow = clip(BILLOW, age) * story
			-- The 1.3x Fall would bury its hem if left vertical: a rearward drape clears the floor,
			-- then the original run/billow curves lift it further without moving its waist hinge.
			local f = fall.value + billow + V(-18 + 0.7 * math.sin(breath - 0.7) - 0.06 * shrug.X, 0.5 * math.sin(breath - 0.3), 0)
			angles[2] = rotation(V(math.clamp(f.X, -34, -14), math.clamp(f.Y, -10, 10), math.clamp(f.Z, -8, 8)))
			angles[3] = rotation(train.value + clip(TRAIN_WIND, age) * story + V(0.18 * math.sin(breath - 1.8), 0.3 * math.sin(breath - 1.2), 0))
			-- Face-on cloak panels: low tips, swept forward 25 degrees. Keep the existing signature crest.
			local resting = V(-6, 25, 78):Lerp(V(-69, 16, 35), open)
			local right = resting + clip(UNFURL, age) * story + shrug + catch * 0.18
				+ V(0.9 * math.sin(t * TAU / 11.4), 0.6 * math.sin(breath - 0.3), 0.65 * math.sin(breath - 0.6) + speed * 5)
			local left = resting + clip(UNFURL, age - 0.16) * story + clip(SHRUG, shrugAge - 0.2) * free + catch
				+ V(0.8 * math.sin(t * TAU / 12.8 - 0.35), 0.6 * math.sin(breath - 0.8), 0.6 * math.sin(breath - 1.1) + speed * 4)
			angles[4] = wing(right, 1)
			-- Reflection changes yaw/roll signs only. Both local +Z embroidered faces still point back.
			angles[5] = wing(left, -1)
			angles[6] = rotation(V(0.6 * math.sin(breath - 0.25), 0, 0.7 * math.sin(breath - 0.9)))
			local coronation = envelope(age - 1.65, 0.8, 1.9, 3.85) * story
			angles[7] = CFrame.new(0, CROWN_CLEARANCE + 0.055 * math.sin(breath - 1.5) + 0.22 * coronation, 0)
				* rotation(crown.value + V(1.2 * math.sin(breath - 0.8), t * 3.2 + 3 * math.sin(breath * 0.5), 1.8 * math.sin(breath - 1.4)))
		end
		-- Root translation and the worn shoulder anchor remain full-rate, including far silhouette LOD.
		local sky = envelope(age - 1.6, 0.6, 1.6, 2.4) * story
		pose(joints, angles, base, ground, motion.flare, sky, motion.reveal)
	end)
	return motion
end

type Stitch = { joint: number, at: Vector3 }
-- sculpt.py back_surface + its raised normal: the actual two Fall and two Train constellations.
-- These thicker, lit traces supplement (not replace) the very fine sculpted embroidery.
local STITCHES: { Stitch } = {
	{ joint = 2, at = V(-1.5294, -0.5307, 0.2643) }, { joint = 2, at = V(-1.5870, -1.0709, 0.8460) },
	{ joint = 2, at = V(-1.9520, -1.5830, 1.3001) }, { joint = 2, at = V(-1.6159, -1.7765, 2.1621) },
	{ joint = 2, at = V(-2.1398, -1.9975, 2.3622) }, { joint = 2, at = V(-1.0702, -1.9861, 2.5539) },
	{ joint = 2, at = V(1.5294, -0.5307, 0.2643) }, { joint = 2, at = V(1.5870, -1.0709, 0.8460) },
	{ joint = 2, at = V(1.9520, -1.5830, 1.3001) }, { joint = 2, at = V(1.6159, -1.7765, 2.1621) },
	{ joint = 2, at = V(2.1398, -1.9975, 2.3622) }, { joint = 2, at = V(1.0702, -1.9861, 2.5539) },
	{ joint = 3, at = V(-2.8638, -0.0942, 3.2978) }, { joint = 3, at = V(-2.4690, -0.0412, 4.3510) },
	{ joint = 3, at = V(-2.9206, -0.1225, 5.3946) }, { joint = 3, at = V(-2.3101, -0.0188, 6.3723) },
	{ joint = 3, at = V(-1.6237, -0.0284, 6.3235) }, { joint = 3, at = V(2.8638, -0.0942, 3.2978) },
	{ joint = 3, at = V(2.4690, -0.0412, 4.3510) }, { joint = 3, at = V(2.9206, -0.1225, 5.3946) },
	{ joint = 3, at = V(2.3101, -0.0188, 6.3723) }, { joint = 3, at = V(1.6237, -0.0284, 6.3235) },
}

local function embroidery(scene: AuraKit.Scene, joints: { Joint }, motion: Motion, loading: Loading)
	local stars: { [number]: Piece } = {}
	local pins: { Attachment } = {}
	local lines: { { beam: Beam, index: number } } = {}
	local ends = { [6] = true, [12] = true, [17] = true, [22] = true }
	for i, spec in STITCHES do
		local part = joints[spec.joint].part
		local size = if spec.joint == 3 then TRAIN_SIZE else WORN_SIZE
		pins[i] = AuraKit.pin(part, "EmbroideredKnot", spec.at * size)
		if i > 1 and not ends[i - 1] then
			local beam = AuraKit.beam(part, pins[i - 1], pins[i], ColorSequence.new(GOLD), 0.20, 0.20, NumberSequence.new(0.28))
			beam.Name, beam.LightEmission, beam.Brightness = "LivingEmbroidery", 1, 0.9
			beam.Texture, beam.TextureMode, beam.TextureSpeed = Textures.BeamFeather, Enum.TextureMode.Stretch, 0
			beam.Enabled = false
			table.insert(lines, { beam = beam, index = i })
		end
	end
	task.spawn(function()
		for i in STITCHES do
			local size = if STITCHES[i].joint == 3 then TRAIN_SIZE else WORN_SIZE
			local star = sculpt(scene, "SewnStar", SHAPES.Star, (if i % 3 == 1 then 0.36 else 0.27) * size, IVORY, nil)
			if star then
				stars[i] = star
			end
		end
		loading.remaining -= 1
	end)
	local function illumination(age: number, i: number): number
		-- Four connected patches awaken in order; every illumination takes at least half a second.
		local patch = if i <= 6 then 0 elseif i <= 12 then 1 elseif i <= 17 then 2 else 3
		local start = 1.0 + patch * 0.45
		return ramp(age, start, start + 0.65) * (1 - ramp(age, 4.05, 5.5)) * motion.strength
	end
	table.insert(scene.layers, function(frame)
		local age, t = motion.age, motion.time
		for i, star in stars do
			local spec = STITCHES[i]
			local flare = illumination(age, i)
			local visible = frame.lod == 0 or (frame.lod == 1 and i % 2 == 1)
			if visible then
				local size = if spec.joint == 3 then TRAIN_SIZE else WORN_SIZE
				local tilt = if spec.joint == 3 then -math.pi / 2 else -0.62
				-- Sewn to the raised surface, not a billboard over the embroidered picture.
				local at = joints[spec.joint].pose * CFrame.new(spec.at * size) * CFrame.Angles(tilt, 0, 0)
				lay(star, at, 0.31 - 0.03 * flare + 0.02 * math.sin(t * 0.7 - i), motion.reveal)
			else
				star.layer.part.Transparency = 1
			end
		end
		for _, line in lines do
			line.beam.Enabled = frame.lod < 2 and motion.reveal > 0
			if line.beam.Enabled then
				line.beam.Brightness = (0.9 + 0.48 * illumination(age, line.index)) * motion.reveal
			end
		end
	end)
end

local function companions(scene: AuraKit.Scene, joints: { Joint }, motion: Motion, loading: Loading)
	local stars: { [number]: Piece } = {}
	local satellites: { [number]: Piece } = {}
	local pins: { Attachment } = {}
	local threads: { Beam } = {}
	local foot = AuraKit.pin(joints[1].part, "CrownLinkFoot", V(0, 0.8, 0.55))
	local top = AuraKit.pin(joints[7].part, "CrownLinkTop", V(0, -0.38, 0))
	local shaft = AuraKit.beam(joints[1].part, foot, top, ColorSequence.new(BLUE), 0.18, 0.08,
		NumberSequence.new({
			NumberSequenceKeypoint.new(0, 1), NumberSequenceKeypoint.new(0.15, 0.94),
			NumberSequenceKeypoint.new(0.85, 0.94), NumberSequenceKeypoint.new(1, 1),
		}))
	shaft.Name, shaft.Enabled = "CrownStarlightLink", false
	shaft.Texture, shaft.TextureMode, shaft.TextureSpeed = Textures.BeamFeather, Enum.TextureMode.Stretch, 0
	shaft.LightEmission = 1
	for i = 1, 12 do
		pins[i] = AuraKit.pin(scene.body, "CourtKnot", Vector3.zero)
	end
	for i = 1, 12 do
		local thread = AuraKit.beam(scene.body, pins[i], pins[i % 12 + 1], ColorSequence.new(GOLD), 0.16, 0.16, NumberSequence.new(0.8))
		thread.Name, thread.LightEmission, thread.Brightness = "CourtThread", 1, 0.55
		thread.Enabled = false
		threads[i] = thread
	end
	task.spawn(function()
		for i = 1, 12 do
			local star = sculpt(scene, "TwelveStarCourt", SHAPES.Star, if i % 3 == 1 then 0.85 else 0.62, IVORY, nil)
			if star then
				stars[i] = star
			end
		end
		for i = 1, 7 do
			local star = sculpt(scene, "CrownSatellite", SHAPES.Star, if i == 4 then 0.40 else 0.28, GOLD, nil)
			if star then
				satellites[i] = star
			end
		end
		loading.remaining -= 1
	end)
	table.insert(scene.layers, function(frame)
		local t, age = motion.time, motion.age
		local widening = envelope(age - 0.7, 1.5, 2.65, 4.85) * motion.strength
		local center = motion.base.Rotation + joints[7].pose.Position
		shaft.Enabled = frame.lod < 2 and motion.reveal > 0
		shaft.Brightness = (0.35 + 0.1 * motion.flare) * motion.reveal
		for i, pin in pins do
			local show = frame.lod == 0 or (frame.lod == 1 and i % 2 == 1)
			local star = stars[i]
			if star and not show then
				star.layer.part.Transparency = 1
			end
			if show then
				local a = motion.orbit * 0.085 + 0.10 * math.sin(t * TAU / 14) + (i - 0.5) * TAU / 12
				local radius = 3.6 + 2.0 * widening + 0.12 * math.sin(t * 0.5 + i)
				local at = center * CFrame.new(math.sin(a) * radius, 0.55 + 0.12 * math.cos(a * 2) + 0.2 * widening, math.cos(a) * radius)
					* CFrame.Angles(0, a + 0.12 * math.sin(t * 0.7 + i), 0.1 * math.sin(t * 0.6 + i))
				pin.WorldPosition = at.Position
				if star then
					lay(star, at, 0.1 - 0.06 * widening, motion.reveal)
				end
			end
			threads[i].Enabled = frame.lod == 0 and motion.reveal > 0
			threads[i].Brightness = (0.55 + 0.42 * widening) * motion.reveal
		end
		for i, star in satellites do
			local show = frame.lod == 0 or (frame.lod == 1 and i % 2 == 1)
			if not show then
				star.layer.part.Transparency = 1
			end
			if show then
				local a = t * 0.16 + i * TAU / 7 + 0.08 * math.sin(t * 0.8 + i)
				local at = joints[7].pose * CFrame.new(V(math.sin(a) * 1.85, 0.25 + 0.08 * math.sin(a * 2), math.cos(a) * 1.85) * CROWN_SIZE)
					* CFrame.Angles(0, a, 0.10 * math.sin(t * 0.5 + i))
				lay(star, at, 0.08, motion.reveal)
			end
		end
	end)
end

local function fallingStars(scene: AuraKit.Scene, joints: { Joint }, motion: Motion, loading: Loading)
	local stars: { { piece: Piece, trail: Trail, index: number, shooting: boolean, phase: number } } = {}
	task.spawn(function()
		for i = 1, 8 do
			local star = sculpt(scene, "UnstitchedShootingStar", SHAPES.Star, 0.36 + 0.06 * (i % 3), IVORY, nil)
			if not star then
				continue
			end
			local trail = Instance.new("Trail")
			trail.Name = "ShootingStarSilk"
			trail.Attachment0 = AuraKit.pin(star.layer.part, "WakeLeft", V(-0.09, 0, 0))
			trail.Attachment1 = AuraKit.pin(star.layer.part, "WakeRight", V(0.09, 0, 0))
			trail.Texture, trail.TextureMode = Textures.BeamFeather, Enum.TextureMode.Stretch
			trail.LightEmission, trail.LightInfluence, trail.Brightness = 1, 0, 0.8
			trail.Color = ColorSequence.new(IVORY, INDIGO)
			trail.Transparency = NumberSequence.new(0.4, 1)
			trail.WidthScale = NumberSequence.new(1, 0)
			trail.Lifetime, trail.MinLength, trail.FaceCamera = 0.6, 0.09, true
			trail.Enabled, trail.Parent = false, star.layer.part
			table.insert(stars, { piece = star, trail = trail, index = i, shooting = false, phase = 0 })
		end
		loading.remaining -= 1
	end)
	table.insert(scene.layers, function(frame)
		local full = frame.lod == 0 and not frame.calm
		local shooting = motion.age >= 0
		for _, star in stars do
			local i, t = star.index, motion.time
			local localAge = motion.age - 2.3 - (i - 1) * 0.45
			local flight = full and i <= 4 and localAge > 0 and localAge < 1.6
			local u = (t / 6.8 + (i - 1) / 8) % 1
			local idle = envelope(u, 0.20, 0.60, 1)
			local quiet = if shooting then 1 - envelope(motion.age, 0.6, 4.95, FINISH) else 1
			local alpha = if flight then envelope(localAge, 0.45, 0.95, 1.6) * motion.strength else idle * quiet * 0.55
			local visible = full and alpha > 0.001 and motion.reveal > 0
			local trailOn = visible and (flight or u < 0.96)
			if star.trail.Enabled ~= trailOn or star.shooting ~= flight or u < star.phase then
				star.trail:Clear()
			end
			star.piece.layer.part.Transparency = 1
			star.trail.Brightness = 0.8 * motion.reveal
			if visible then
				local at: CFrame
				if flight then
					local v = ramp(localAge, 0, 1.6)
					local side = if i % 2 == 0 then 1 else -1
					local point = V(side * (12 - 23 * v), 10.8 - 1.7 * v + 0.3 * math.sin(v * math.pi), -5.5 - (i % 3) * 1.3)
					at = motion.base * CFrame.lookAlong(point, V(-side * 23, -1.7, 0)) * CFrame.Angles(math.pi / 2, 0, 0)
				else
					local side = if i % 2 == 0 then 1 else -1
					local start = V(side * (2.1 + (i % 3) * 0.65), 0.17, 6.6 + (i % 3) * 0.35)
					at = joints[3].pose * CFrame.new((start + V(side * 1.7 * u, 0.55 * math.sin(math.pi * u) - 0.10 * u, 2.3 * u)) * TRAIN_SIZE)
						* CFrame.Angles(-0.6 + 0.25 * math.sin(math.pi * u), 0.3 * math.sin(t * 0.7 + i), side * u * 0.7)
				end
				lay(star.piece, at, 1 - alpha, motion.reveal)
			end
			star.trail.Enabled = trailOn
			star.shooting, star.phase = flight, u
		end
	end)
end

local function nightFloor(scene: AuraKit.Scene, ground: AuraKit.Ground, motion: Motion)
	local plate = ground.anchor.Parent :: Part
	local cards: { { part: Part, beam: Beam, speed: number } } = {}
	for i, spec in {
		{ texture = Textures.LibSwirl70, size = 24, color = INDIGO, speed = 0.026, alpha = 0.29 },
		{ texture = Textures.LibGalaxy, size = 18, color = BLUE, speed = -0.037, alpha = 0.15 },
	} do
		local part = AuraKit.carrier(scene.container, "PoolOfNight")
		local beam = AuraKit.additiveCard(part, "NightGalaxy", spec.texture, Vector2.one * spec.size, spec.color, CFrame.identity)
		beam.Transparency = NumberSequence.new(1 - spec.alpha)
		table.insert(cards, { part = part, beam = beam, speed = spec.speed })
	end
	local hem = AuraKit.image(plate, "PoolHem", Textures.LibCircle24, Vector2.one * 14, GOLD)
	local dome = AuraKit.mesh(scene, "PrivateNight", {
		id = "rbxassetid://13643722795", scale = V(26 / 2.48, 13 / 1.26, 26 / 2.48),
		color = INDIGO, texture = Textures.LibCorona, gain = 1,
	})
	table.insert(scene.layers, function(frame)
		local t, flare = motion.time, motion.flare
		for i, card in cards do
			card.beam.Enabled = ground.visible and motion.reveal > 0
			if ground.visible then
				card.part.CFrame = plate.CFrame * CFrame.new(0, 0, -0.018 * i)
					* CFrame.Angles(0, 0, t * card.speed + 0.025 * math.sin(t * 0.4 + i))
				card.beam.Brightness = ((if i == 1 then 0.86 else 0.7) + 0.2 * flare) * motion.reveal
			end
		end
		hem.Visible = ground.visible
		hem.Transparency = 1 - (0.19 + 0.06 * flare) * motion.reveal
		hem.CFrame = CFrame.new(0, 0, -0.065)
		if dome then
			local show = frame.lod == 0
			dome.part.Transparency = if show then 1 - (0.02 + 0.015 * flare) * motion.reveal else 1
			if show then
				dome.part.CFrame = motion.base * CFrame.new(0, 6.5, 0)
					* CFrame.Angles(0, t * 0.018 + 0.025 * math.sin(t * 0.3), 0)
			end
		end
	end)
end

local STAR_DUST: AuraKit.ParticleSpec = {
	texture = Textures.LibStarRain, color = ColorSequence.new(GOLD, BLUE), rate = 6, size = 0.56,
	life = NumberRange.new(1.4, 2.1), speed = NumberRange.new(0.25, 0.65), spread = Vector2.new(24, 24),
	brightness = 0.8, direction = Enum.NormalId.Bottom, acceleration = V(0, -0.32, 0), lightEmission = 1,
	fade = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1), NumberSequenceKeypoint.new(0.28, 0.42),
		NumberSequenceKeypoint.new(0.65, 0.64), NumberSequenceKeypoint.new(1, 1),
	}),
	flipbook = { layout = Enum.ParticleFlipbookLayout.Grid4x4, mode = Enum.ParticleFlipbookMode.Loop,
		framerate = NumberRange.new(2, 2.7), randomStart = true },
}
local MIST: AuraKit.ParticleSpec = {
	texture = Textures.LibSmokeFlip34, color = ColorSequence.new(INDIGO, BLUE), rate = 4, size = 2.7,
	life = NumberRange.new(1.9, 2.5), speed = NumberRange.new(0.16, 0.36), spread = Vector2.new(36, 36),
	brightness = 0.5, lightEmission = 0.55, acceleration = V(0, 0.12, 0), fullOnly = true,
	fade = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1), NumberSequenceKeypoint.new(0.3, 0.86),
		NumberSequenceKeypoint.new(0.7, 0.92), NumberSequenceKeypoint.new(1, 1),
	}),
	flipbook = { layout = Enum.ParticleFlipbookLayout.Grid4x4, mode = Enum.ParticleFlipbookMode.Loop,
		framerate = NumberRange.new(1.7, 2.4), randomStart = true },
}

local function dust(scene: AuraKit.Scene, joints: { Joint }, ground: AuraKit.Ground, motion: Motion)
	local rain = table.clone(STAR_DUST)
	rain.rate, rain.size, rain.fullOnly = 12, 0.34, true
	rain.life, rain.speed = NumberRange.new(2, 2.8), NumberRange.new(0.2, 0.45)
	rain.acceleration = V(0, -0.45, 0)
	local function revealed(): boolean
		return motion.reveal == 1
	end
	for _, side in { -1, 1 } do
		for i = 1, 2 do
			local at = V(side * (1.7 + i * 0.95), 0.1, 6.5 + i * 0.65) * TRAIN_SIZE
			AuraKit.sparkles(scene, AuraKit.pin(joints[3].part, "TrainStardust", at), STAR_DUST, revealed)
		end
		local wing = joints[if side == 1 then 4 else 5]
		local tip = V(side * 0.2, -8.45, 0) * WORN_SIZE
		AuraKit.sparkles(scene, AuraKit.pin(wing.part, "WingStardust", tip), STAR_DUST, revealed)
		local fall = AuraKit.pin(wing.part, "WingtipStarfall", tip)
		table.insert(scene.layers, function()
			-- Emit down in world space, regardless of the raised panel's pitch.
			fall.WorldCFrame = CFrame.new(wing.pose * tip)
		end)
		AuraKit.sparkles(scene, fall, rain, function()
			return revealed() and motion.strength > 0.5 and motion.age >= 2.2 and motion.age < 3.2
		end)
		local pin = AuraKit.pin(ground.anchor.Parent :: Part, "NightMist", V(side * 5.5, -3.2, -0.2))
		AuraKit.sparkles(scene, pin, MIST, function()
			return ground.visible and revealed()
		end)
	end
end

local function build(character: Model, ctx: AuraKit.Context): AuraKit.Handle
	local scene = AuraKit.new(ID)
	local ground = AuraKit.ground(scene, character, 15)
	local event = AuraKit.signature(scene, NumberRange.new(13, 16), FINISH)
	local loading: Loading = { remaining = 4, started = nil }
	local joints = wardrobe(scene, loading)
	local motion = animate(scene, character, ctx.root, joints, ground, event, loading)
	embroidery(scene, joints, motion, loading)
	companions(scene, joints, motion, loading)
	fallingStars(scene, joints, motion, loading)
	nightFloor(scene, ground, motion)
	dust(scene, joints, ground, motion)
	return AuraKit.mount(scene, character, ctx)
end

return { Id = ID, Name = "Manteau de Minuit", Tier = 6, build = build }
