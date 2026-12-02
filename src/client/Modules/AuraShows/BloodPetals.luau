--!strict
local AuraKit = require(script.Parent.Parent.AuraKit)
local AuraMeshes = require(script.Parent.Parent.AuraMeshes)
local Textures = require(script.Parent.Parent.AuraTextures)

local ID = "BloodPetals"
local V, rgb = Vector3.new, Color3.fromRGB
local UP, TAU, RAD = Vector3.yAxis, 2 * math.pi, math.pi / 180
local ramp, envelope = AuraKit.ramp, AuraKit.envelope
local CRIMSON, CARMINE, ROSE = rgb(255, 36, 74), rgb(255, 62, 104), rgb(255, 116, 158)
local GOLD, IVORY = rgb(226, 160, 66), rgb(255, 246, 221)
local LOTUS_GOLD = rgb(200, 128, 52)
local PETAL_MAP = (Textures :: any).BloodPetalsPetalMap :: string?
local MOON_MAP = (Textures :: any).BloodPetalsMoonMap :: string?

type Shape = { id: string?, size: Vector3, center: Vector3, pivot: Vector3 }
-- Native studs from metrics.json. Centres are bbox midpoints converted (X, Y, Z) -> (X, Z, -Y).
-- All petal tips point -Z, cups open +Y. Heart lies in XZ; moon's marked hemisphere faces +Z.
local SHAPES: { [string]: Shape } = {
	Outer = { id = (AuraMeshes :: any).BloodPetalsLotusOuter :: string?,
		size = V(3.011, 1.2376, 6.5226), center = V(0, .2012, -3.2387), pivot = Vector3.zero },
	OuterInlay = { id = (AuraMeshes :: any).BloodPetalsLotusOuterInlay :: string?,
		size = V(3.0752, 1.3083, 6.5672), center = V(0, .19175, -3.2409), pivot = Vector3.zero },
	Mid = { id = (AuraMeshes :: any).BloodPetalsLotusMid :: string?,
		size = V(2.407, 1.0311, 5.0223), center = V(0, .20445, -2.48885), pivot = Vector3.zero },
	MidInlay = { id = (AuraMeshes :: any).BloodPetalsLotusMidInlay :: string?,
		size = V(2.47, 1.0933, 5.0582), center = V(0, .19375, -2.49015), pivot = Vector3.zero },
	Inner = { id = (AuraMeshes :: any).BloodPetalsLotusInner :: string?,
		size = V(1.797, .865, 3.8209), center = V(0, .2075, -1.88955), pivot = Vector3.zero },
	InnerInlay = { id = (AuraMeshes :: any).BloodPetalsLotusInnerInlay :: string?,
		size = V(1.8592, .9194, 3.8526), center = V(0, .1967, -1.891), pivot = Vector3.zero },
	Heart = { id = (AuraMeshes :: any).BloodPetalsHeart :: string?,
		size = V(2.1563, .9441, 2.0492), center = V(.0222, .47205, -.0175), pivot = Vector3.zero },
	Petal = { id = (AuraMeshes :: any).BloodPetalsPetal :: string?,
		size = V(.6342, .2651, 1), center = V(.0284, .03865, 0), pivot = Vector3.zero },
	PetalInlay = { id = (AuraMeshes :: any).BloodPetalsPetalInlay :: string?,
		size = V(.674, .3006, 1.02), center = V(.0268, .036, -.00515), pivot = Vector3.zero },
	MoonShell = { id = (AuraMeshes :: any).BloodPetalsMoonShell :: string?,
		size = V(2, 2, 2.0067), center = V(0, 0, -.00155), pivot = Vector3.zero },
	MoonInlay = { id = (AuraMeshes :: any).BloodPetalsMoonInlay :: string?,
		size = V(3.1715, 3.2315, 2.6711), center = V(0, .01, .00415), pivot = Vector3.zero },
}

local CROWN_SIZE, INLAY_SCALE = 1.25, 1.012
local MOON_SIZE = 5.5 / SHAPES.MoonShell.size.X
local MOON_AT = V(-7, 14, -9)
local MOON_RED, FLARE_RED = rgb(255, 40, 58), rgb(255, 76, 70)
local LIFT = CFrame.Angles(-math.pi / 2, 0, 0)
local LOTUS_LIFT = .5
local HEART_AT = CFrame.new(0, .02 * CROWN_SIZE, 0)
local RIM_SPREAD = CFrame.new(.050, .022, 0)
local BREATHE, IDLE_CYCLE = 7.8, 18
local INNER_RELEASE, MID_RELEASE, OUTER_RELEASE = 2.0, 2.4, 2.8
local BUD_HOLD = .6
local FINISH = 5.8
local THROW_TIME, PETAL_SIZE = 2.3, 2.0
local PETAL_COUNT, PETALS_IN_AIR = 15, 12
local FALL_TRAVEL, FALL_TIME = 6.4, 7.2
local FALL_SETTLE_AT = FALL_TRAVEL * 2 / 3
-- Leave room for landed petals to fade without reducing the airborne count.
local FALL_CYCLE = FALL_TIME * PETAL_COUNT / PETALS_IN_AIR

local CROWNS = {
	{ key = "Outer", count = 8, radius = .85, height = .04, azimuth = 0, open = 6, bud = 76,
		breath = 3.5, phase = 0, gather = 0, release = OUTER_RELEASE, spread = 3.5, reach = .62,
		skin = CRIMSON, alpha = .20, gold = .6, glow = 2.1 },
	{ key = "Mid", count = 8, radius = .78, height = .06, azimuth = 22.5, open = 45, bud = 81,
		breath = 5, phase = 1.25, gather = .10, release = MID_RELEASE, spread = 14, reach = .76,
		skin = CARMINE, alpha = .43, gold = .6, glow = 2.0 },
	{ key = "Inner", count = 6, radius = .70, height = .08, azimuth = 15, open = 75, bud = 86,
		breath = 5, phase = 2.5, gather = .20, release = INNER_RELEASE, spread = 24, reach = .93,
		skin = ROSE, alpha = .49, gold = .5, glow = 1.9 },
}

type Piece = { part: MeshPart, paint: SurfaceAppearance?, offset: Vector3, origin: CFrame, scale: Vector3 }
type Pair = { skin: Piece?, inlay: Piece? }
type Hinge = { base: CFrame, phase: number, lag: number, pair: Pair, edging: Piece? }
type Drifter = { pair: Pair, phase: number, angle: number, seed: number, launch: number, reduced: boolean, silk: Trail? }
type Rig = { crowns: { { Hinge } }, heart: Piece?, moon: Pair, petals: { Drifter } }

local function make(
	scene: AuraKit.Scene, name: string, shape: Shape, size: number, color: Color3, map: string?, glow: number?
): Piece?
	local id = shape.id
	if not id or id == "" or scene.body.Parent ~= scene.container then
		return nil
	end
	local layer = AuraKit.sculpt(scene, name, { id = id, size = size, color = color, map = map, glow = glow, transparency = 1 })
	if not layer or scene.body.Parent ~= scene.container then
		return nil
	end
	local offset = shape.center - shape.pivot
	return {
		part = layer.part, paint = layer.paint, offset = offset,
		origin = CFrame.new(offset * size), scale = Vector3.one * size,
	}
end

local function painted(
	scene: AuraKit.Scene, name: string, shape: Shape, size: number, color: Color3, map: string?, glow: number
): Piece?
	if not map or map == "" then
		return nil
	end
	return make(scene, name, shape, size, color, map, glow)
end

local function pair(scene: AuraKit.Scene, name: string, key: string, size: number, tint: Color3, glow: number, inlay: Color3): Pair
	return {
		skin = painted(scene, name, SHAPES[key], size, tint, PETAL_MAP, glow),
		inlay = make(scene, name .. "Inlay", SHAPES[key .. "Inlay"], size * INLAY_SCALE, inlay),
	}
end

local function lay(piece: Piece?, pose: CFrame, transparency: number, scale: Vector3)
	if not piece then
		return
	end
	local part = piece.part
	if transparency < 1 then
		if piece.scale ~= scale then
			piece.scale = scale
			piece.origin = CFrame.new(piece.offset * scale)
			part.Size = part.MeshSize * scale
		end
		part.CFrame = pose * piece.origin
	end
	if part.Transparency ~= transparency then
		part.Transparency = transparency
	end
end

local function makeCrowns(scene: AuraKit.Scene): { { Hinge } }
	local crowns: { { Hinge } } = {}
	for j, spec in CROWNS do
		local ring: { Hinge } = {}
		for i = 0, spec.count - 1 do
			local phase = TAU * i / spec.count
			-- Blender azimuth zero pointed +X. Rotate local -Z to that azimuth before pitching.
			local azimuth = math.pi / 2 + spec.azimuth * RAD + phase
			local base = CFrame.Angles(0, -azimuth, 0) * CFrame.new(0, spec.height * CROWN_SIZE, -spec.radius * CROWN_SIZE)
			local name = spec.key .. i
			ring[i + 1] = {
				base = base, phase = phase, lag = .018 * i,
				pair = pair(scene, name, spec.key, CROWN_SIZE, spec.skin, spec.glow, LOTUS_GOLD),
				-- A second close stroke broadens the outer silhouette without whitening the surfaces.
				edging = if j == 1 and scene.quality ~= "low" then
					make(scene, name .. "Edging", SHAPES.OuterInlay, CROWN_SIZE * INLAY_SCALE, LOTUS_GOLD) else nil,
			}
		end
		crowns[j] = ring
	end
	return crowns
end

local function poseFlower(
	crowns: { { Hinge } }, base: CFrame, t: number, age: number, weight: number, calm: number, lod: number
)
	local phase, beat = t * TAU / BREATHE, t % IDLE_CYCLE
	local focus = envelope(age, .65, 3.55, FINISH) * weight
	for j, ring in crowns do
		local spec = CROWNS[j]
		for _, hinge in ring do
			if not hinge.pair.skin and not hinge.pair.inlay and not hinge.edging then
				continue
			end
			local a = age - hinge.lag
			local release = spec.release
			local drawBack = envelope(a - spec.gather, .43, .43, .87) * weight
			local gather = ramp(age, .28 + spec.gather + hinge.lag, INNER_RELEASE - BUD_HOLD) * weight
			local unfold = ramp(a, release, release + .64)
			local bloom = (1 - ramp(a, release + .64, release + 1.83)) * weight
			local rebound = envelope(a - release - .92, .48, .48, 1.22) * weight
			local listen = envelope(beat - 4.1 - hinge.lag - .13 * (j - 1), .64, .89, 2.4)
				* (1 - .76 * calm) * (1 - focus)
			local ripple = math.sin(phase - spec.phase - hinge.phase)
			local idle = spec.open + spec.breath * (1 - .56 * calm) * ripple
				+ (2 + 5.8 * math.cos(hinge.phase + spec.phase * .38)) * listen
			local closed = gather * (1 - unfold)
			local pitch = math.max(3, math.lerp(idle - 3.5 * drawBack, spec.bud, closed)
				+ unfold * ((spec.spread - idle) * bloom + 4.2 * rebound))
			local roll = (1.7 * ripple * (1 - calm) + 2.3 * listen) * (1 - .85 * closed)
			local pose = base * hinge.base * CFrame.Angles(pitch * RAD, 0, roll * RAD)
			-- Widen the raised petals to overlap while shortening them to stay below the nameplate.
			local scale = V(1 + .18 * closed, 1, 1 - (1 - spec.reach) * closed * (2 - closed)) * CROWN_SIZE
			local inlayScale = scale * INLAY_SCALE
			lay(hinge.pair.skin, pose, math.lerp(spec.alpha, .5, closed), scale)
			lay(hinge.pair.inlay, pose, math.lerp(spec.gold, .5, closed), inlayScale)
			lay(hinge.edging, pose * RIM_SPREAD, if lod < 2 then .75 + .25 * closed else 1, inlayScale)
		end
	end
end

local function moonPose(heading: CFrame, t: number, age: number, weight: number, calm: number): (CFrame, number)
	local beat = t % IDLE_CYCLE
	local gesture = (1 - calm) * (1 - envelope(age, .65, 3.55, FINISH) * weight)
	local windup = envelope(beat - 9.65, .43, .43, 1.05) * gesture
	local nod = envelope(beat - 10.1, .95, 1.55, 3.15) * gesture
	local descent = envelope(age - .6, 1.35, 2.20, 4.40) * weight
	local flare = envelope(age - 1.05, .90, 1.75, 3.1) * weight
	local float = .34 * math.sin(t * TAU / 11)
	local turn = -14 + 31 * math.sin(t * TAU / 34) + 7 * math.sin(t * TAU / 13 + .6)
	local tilt = 5 + 6 * math.sin(t * TAU / 15 + .7) - 4 * windup + 13 * nod + 7 * descent
	local roll = 7.4 * math.sin(t * TAU / 19 + .2) - 5 * nod
	local offset = V(.32 * math.sin(t * TAU / 22) - .85 * descent,
		math.lerp(float + .24 * windup - .34 * nod, -4, descent), 0)
	-- The crater rings, rays and orbit are all baked into the inlay. Never turn it off the shell.
	return heading * CFrame.new(MOON_AT + offset) * CFrame.Angles(0, turn * RAD, 0)
		* CFrame.Angles(tilt * RAD, 0, roll * RAD), flare
end

local function onPlane(xz: Vector3, origin: Vector3, normal: Vector3): Vector3
	return V(xz.X, origin.Y - (xz - origin):Dot(normal * V(1, 0, 1)) / normal.Y, xz.Z)
end

local function fan(heading: CFrame, angle: number): (Vector3, Vector3)
	local azimuth = heading * CFrame.Angles(0, angle, 0)
	return azimuth.LookVector, -azimuth.RightVector
end

local function flutter(
	point: Vector3, tangent: Vector3, normal: Vector3, u: number, seed: number, calm: number, thrown: boolean
): CFrame
	local lean = ramp(u, .7, 1)
	local up = UP:Lerp(normal, lean).Unit
	local flutterWeight = (1 - lean) * (1 - .67 * calm)
	local pitch = (.58 * math.sin(15 * u + seed) - (if thrown then .75 else .39)) * flutterWeight
	-- Finish the roll at a whole turn instead of blending across a half-turn.
	local roll = TAU * ramp(u, if thrown then 0 else .06, if thrown then .76 else .92)
		+ .64 * math.sin(11 * u + seed * .77) * flutterWeight
	local yaw = .44 * math.sin(9 * u + seed * .53) * flutterWeight
	return CFrame.lookAlong(point, tangent - up * tangent:Dot(up), up) * CFrame.Angles(pitch, yaw, roll)
end

local function fallPose(
	petal: Drifter, clock: number, heading: CFrame, source: Vector3, water: Vector3, normal: Vector3, calm: number
): (CFrame, number)
	local settle = math.clamp((clock - FALL_SETTLE_AT) / (FALL_TIME - FALL_SETTLE_AT), 0, 1)
	local u = math.min((clock - (FALL_TIME - FALL_TRAVEL) * settle * settle) / FALL_TRAVEL, 1)
	local glide = ramp(u, 0, 1)
	local sway = math.sin(math.pi * glide)
	local direction, tangent = fan(heading, petal.angle + 1.14 * TAU * glide
		+ .27 * sway * math.sin(11 * u + petal.seed))
	local radius = math.lerp(.82, 9.55 + .72 * math.sin(petal.seed), glide)
		+ sway * (2.6 + .42 * math.sin(17 * u + petal.seed))
	local p = source:Lerp(water, glide) + direction * radius
	local floor = onPlane(p, water, normal).Y + .28 / normal.Y
	local y = math.lerp(source.Y, floor, glide) + .36 * sway * math.sin(12 * u + petal.seed)
	local opacity = ramp(clock, 0, .56) * (1 - ramp(clock, FALL_TIME + .26, FALL_CYCLE))
	return flutter(V(p.X, y, p.Z), tangent, normal, u, petal.seed, calm, false), opacity
end

local function throwPose(
	petal: Drifter, age: number, bloom: CFrame, water: Vector3, normal: Vector3
): (CFrame, number)
	local u = math.clamp(age / THROW_TIME, 0, 1)
	local travel = ramp(u, 0, 1)
	local unwind = ramp(u, 0, .9)
	local direction, tangent = fan(bloom, petal.angle + 2.78 * unwind + .16 * math.sin(TAU * u))
	local p = bloom.Position + direction * math.lerp(2.85, 12.1 + 1.1 * math.sin(petal.seed), travel)
	local landing = onPlane(p, water, normal).Y + .28 / normal.Y
	local apex = ramp(u, 0, .38) * (1 - ramp(u, .38, 1))
	local y = math.lerp(bloom.Y + .48, landing, travel) + apex * (5.25 + 1.15 * math.sin(petal.seed))
	return flutter(V(p.X, y, p.Z), tangent, normal, u, petal.seed, 0, true), envelope(age, .43, 1.79, THROW_TIME)
end

-- Dim loose petals only when their line of sight crosses the wearer's torso or nameplate.
local function clearAvatar(camera: Vector3, root: Vector3, point: Vector3): number
	local ray, toRoot = point - camera, root - camera
	local horizontal = V(ray.X, 0, ray.Z)
	local length2 = horizontal:Dot(horizontal)
	if length2 < .0001 then
		return 1
	end
	local closest = ray * math.clamp(toRoot:Dot(horizontal) / length2, 0, 1) - toRoot
	local across = V(closest.X, 0, closest.Z)
	local block = (1 - ramp(across.Magnitude, 1.35, 2.75))
		* ramp(closest.Y, -1.6, -.2) * (1 - ramp(closest.Y, 4.9, 6.2))
	return 1 - block
end

local function makeSilk(pieces: Pair, size: number): Trail?
	local piece = pieces.inlay or pieces.skin
	if not piece then
		return nil
	end
	local part = piece.part
	local trail = Instance.new("Trail")
	trail.Name = "LooseSilk"
	local centre = piece.origin.Position
	trail.Attachment0 = AuraKit.pin(part, "SilkEdge", V(-.17, .04, .15) * size - centre)
	trail.Attachment1 = AuraKit.pin(part, "SilkEdge", V(.17, .04, .15) * size - centre)
	trail.Color = ColorSequence.new(ROSE, CRIMSON)
	trail.Transparency = NumberSequence.new(.69, 1)
	trail.WidthScale = NumberSequence.new(1, 0)
	trail.LightEmission, trail.LightInfluence, trail.Brightness = .48, 0, .66
	trail.Texture, trail.TextureMode = Textures.BeamFeather, Enum.TextureMode.Stretch
	trail.FaceCamera, trail.Lifetime, trail.MinLength, trail.Enabled = true, .39, .06, false
	trail.Parent = part
	return trail
end

local function drifters(scene: AuraKit.Scene): { Drifter }
	local result: { Drifter } = {}
	local full = not scene.quality or scene.quality == "high"
	for i = 0, PETAL_COUNT - 1 do
		local branch, slot = i % 2, i // 2
		local reduced = branch == slot % 2
		if not full and not reduced then
			continue
		end
		local seed = i * 2.17
		local tint = if i % 3 == 0 then CRIMSON elseif i % 3 == 1 then CARMINE else ROSE
		local pieces = pair(scene, "DriftingPetal" .. i, "Petal", PETAL_SIZE, tint, 2.0, GOLD)
		if pieces.skin or pieces.inlay then
			result[#result + 1] = {
				pair = pieces, seed = seed, reduced = reduced,
				angle = .27 + TAU * i / PETAL_COUNT,
				phase = FALL_CYCLE * i / PETAL_COUNT,
				launch = INNER_RELEASE + .18 + .34 * (i % 3) + .012 * slot,
				silk = if full and i % 4 == 1 then makeSilk(pieces, PETAL_SIZE) else nil,
			}
		end
	end
	return result
end

local function poseDrifters(
	petals: { Drifter }, frame: AuraKit.Frame, t: number, age: number, weight: number, dt: number, calm: number,
	lunar: CFrame, moonSize: number, bloom: CFrame, water: Vector3, normal: Vector3
)
	local lod, heading = frame.lod, frame.heading
	local source = lunar.Position - UP * (.86 * moonSize)
	for _, petal in petals do
		local draw = lod == 0 or (lod == 1 and petal.reduced)
		local pose, opacity, silkOn = CFrame.identity, 0, false
		local size = PETAL_SIZE
		if draw then
			local flight = age - petal.launch
			if flight >= 0 and flight < THROW_TIME then
				if weight > 0 then
					pose, opacity = throwPose(petal, flight, bloom, water, normal)
					opacity *= weight
					size *= 1.29
				end
			else
				-- One pool for both paths. Change paths only while the petal is fully transparent.
				local rain = if flight < 0 then 1 - ramp(flight, -.82, 0) else ramp(flight, THROW_TIME, THROW_TIME + .55)
				local clock = (t + petal.phase) % FALL_CYCLE
				if rain > 0 then
					pose, opacity = fallPose(petal, clock, heading, source, water, normal, calm)
					opacity *= rain
				end
				silkOn = lod == 0 and not frame.calm and dt <= .25 and clock > .64 and clock < FALL_TIME - .34
			end
			if opacity > 0 then
				opacity *= clearAvatar(frame.camera.Position, heading.Position, pose.Position)
			end
		end
		local silk = petal.silk
		silkOn = silkOn and opacity > .46
		if silk and silk.Enabled ~= silkOn then
			silk.Enabled = silkOn
			if not silkOn then
				silk:Clear()
			end
		end
		local scale = Vector3.one * size
		lay(petal.pair.skin, pose, 1 - .81 * opacity, scale)
		lay(petal.pair.inlay, pose, 1 - .5 * opacity, scale * INLAY_SCALE)
	end
end

local POND = {
	{ texture = Textures.LibCircle24, size = 22, color = rgb(203, 72, 107), speed = .031, opacity = .47 },
	{ texture = Textures.LibSwirl14, size = 16, color = rgb(134, 43, 82), speed = -.047, opacity = .29 },
	{ texture = Textures.LibCircle2, size = 12, color = GOLD, speed = -.026, opacity = .36 },
}

local function pond(scene: AuraKit.Scene, ground: AuraKit.Ground): (AuraKit.Frame, number, number, number) -> ()
	local plate = ground.anchor.Parent :: Part
	local cards: { { part: Part, beam: Beam } } = {}
	for i, spec in POND do
		local part = AuraKit.carrier(scene.container, "Pond" .. i)
		local beam = AuraKit.additiveCard(part, "Reflection", spec.texture, Vector2.one * spec.size, spec.color, CFrame.identity)
		beam.Transparency = NumberSequence.new(1 - spec.opacity)
		cards[i] = { part = part, beam = beam }
	end
	-- Reference library ripple: flat XZ mesh, 7.91 x .23 x 8.02 native.
	local wave = AuraKit.mesh(scene, "PondRipple", { id = "rbxassetid://1638897353", scale = Vector3.one, color = ROSE })
	return function(frame, t, age, weight)
		local glow = envelope(age - OUTER_RELEASE, .45, .72, 1.88) * weight
		for i, card in cards do
			local visible = ground.visible and (frame.lod < 2 or i ~= 2)
			card.beam.Enabled = visible
			if visible then
				card.part.CFrame = plate.CFrame * CFrame.new(0, 0, -.017 * i) * CFrame.Angles(0, 0, POND[i].speed * t + .28 * i)
				card.beam.Brightness = (.81 + .19 * math.sin(t * TAU / BREATHE + i) + .23 * glow) * (2 / 3)
			end
		end
		if wave then
			local show = ground.visible and frame.lod == 0 and glow > 0
			wave.part.Transparency = if show then 1 - .34 * glow else 1
			if show then
				local diameter = 8 + 19 * ramp(age, OUTER_RELEASE, OUTER_RELEASE + 1.8)
				wave.part.CFrame = plate.CFrame * CFrame.new(0, 0, -.16) * LIFT
				wave.mesh.Scale = V(diameter / 7.91, .62, diameter / 8.02)
			end
		end
	end
end

local function fade(lit: number, after: number): NumberSequence
	return NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1), NumberSequenceKeypoint.new(.24, lit),
		NumberSequenceKeypoint.new(.64, after), NumberSequenceKeypoint.new(1, 1),
	})
end

local REFLECTIONS: AuraKit.ParticleSpec = {
	texture = Textures.LibStar47, color = ColorSequence.new(IVORY, GOLD), rate = 6, size = .56,
	life = NumberRange.new(1.0, 1.6), speed = NumberRange.new(.2, .67), spread = Vector2.new(31, 31),
	brightness = .78, drag = .48, acceleration = V(0, .14, 0), locked = true, fade = fade(.34, .57),
	flipbook = { layout = Enum.ParticleFlipbookLayout.Grid2x2, mode = Enum.ParticleFlipbookMode.Loop,
		framerate = NumberRange.new(2, 2.7), randomStart = true },
}
local MIST: AuraKit.ParticleSpec = {
	texture = Textures.LibSmokeFlip8, color = ColorSequence.new(rgb(191, 111, 108), rgb(125, 62, 96)),
	rate = 6, size = 2.1, life = NumberRange.new(1.32, 1.75), speed = NumberRange.new(.62, 1.16),
	spread = Vector2.new(23, 23), brightness = .5, lightEmission = .55, fullOnly = true, locked = true,
	acceleration = V(0, .12, 0), fade = fade(.82, .91), drag = .42, flipbook = REFLECTIONS.flipbook,
}
local EMBERS: AuraKit.ParticleSpec = {
	texture = Textures.LibOtherFlip27, color = ColorSequence.new(IVORY, ROSE), rate = 0, size = .65,
	life = NumberRange.new(1.1, 1.85), speed = NumberRange.new(3.9, 6.0), spread = Vector2.new(38, 38),
	brightness = .76, acceleration = V(0, -3.8, 0), drag = .66, fade = fade(.29, .56),
	flipbook = { layout = Enum.ParticleFlipbookLayout.Grid4x4, mode = Enum.ParticleFlipbookMode.Loop,
		framerate = NumberRange.new(2, 2.8), randomStart = true },
}

local function pondParticles(scene: AuraKit.Scene, ground: AuraKit.Ground, flower: Part, event: AuraKit.Signature)
	local plate = ground.anchor.Parent :: Part
	local function wet(): boolean
		return ground.visible
	end
	AuraKit.sparkles(scene, AuraKit.pin(flower, "PetalMist", V(-3.2, .09, -2.2)), MIST, wet)
	for i = 0, 3 do
		local angle = i * TAU / 4 + .31
		local glint = AuraKit.pin(plate, "ReflectionGlint", V(8.9 * math.cos(angle), 8.9 * math.sin(angle), -.19))
		glint.CFrame *= LIFT
		AuraKit.sparkles(scene, glint, REFLECTIONS, wet)
		local radial = V(math.cos(angle), 0, math.sin(angle))
		local spark = AuraKit.pin(flower, "BloomEmbers", radial * 4.7 + UP * .32)
		spark.CFrame = CFrame.fromMatrix(spark.Position, UP:Cross(radial), (UP * .9 + radial * .56).Unit)
		AuraKit.burst(scene, spark, EMBERS, event, OUTER_RELEASE + .18 + .07 * i, 10)
	end
end

local function build(character: Model, ctx: AuraKit.Context): AuraKit.Handle
	local scene = AuraKit.new(ID)
	local ground = AuraKit.ground(scene, character, 15)
	local event = AuraKit.signature(scene, NumberRange.new(13, 16), FINISH)
	local flower = AuraKit.carrier(scene.container, "LotusRoot")
	local drawPond = pond(scene, ground)
	local rig: Rig? = nil
	-- Sculpt loads can yield. Mount ground and the update layer before the first load.
	local container = scene.container
	task.defer(function()
		if scene.container ~= container then
			return
		end
		local crowns = makeCrowns(scene)
		if scene.container == container then
			rig = {
				crowns = crowns,
				heart = make(scene, "Heart", SHAPES.Heart, CROWN_SIZE, IVORY),
				moon = {
					skin = painted(scene, "MoonShell", SHAPES.MoonShell, MOON_SIZE, MOON_RED, MOON_MAP, 2.4),
					inlay = make(scene, "MoonInlay", SHAPES.MoonInlay, MOON_SIZE * INLAY_SCALE, GOLD),
				},
				petals = drifters(scene),
			}
		end
	end)
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	local leg = character:FindFirstChild("Left Leg")
	local footDrop = ctx.root.Size.Y * .5 + (if humanoid and humanoid.RigType == Enum.HumanoidRigType.R15
		then humanoid.HipHeight else if leg and leg:IsA("BasePart") then leg.Size.Y else 2)
	local plate = ground.anchor.Parent :: Part
	local t, last, calm, age, weight, nextPose, lastLod = 0, 0, 0, -1, 0, 0, -1
	local lastFlare = 0
	table.insert(scene.layers, function(frame)
		local dt = frame.time - last
		last = frame.time
		calm = math.clamp(calm + dt * (if frame.calm then 2 else -2), 0, 1)
		t += dt * (1 - .72 * calm)
		if event.age >= 0 then
			age, weight = event.age, 1
		elseif age >= 0 then
			age += dt
			weight = math.max(0, weight - dt / .55)
			if age >= FINISH then
				age, weight = -1, 0
			end
		end
		local lod = frame.lod
		local changedLOD = lod ~= lastLod
		lastLod = lod
		if lod == 2 and not changedLOD and frame.time < nextPose then
			return
		end
		nextPose = frame.time + 1 / 18
		drawPond(frame, t, age, weight)
		local heading = frame.heading
		local feet = heading.Y - footDrop
		local flowerY = if ground.visible then math.max(feet + .44, plate.Position.Y + .42) else feet + .44
		local bloom = heading + UP * (flowerY - heading.Y + LOTUS_LIFT)
		flower.CFrame = bloom
		local figure = rig
		if not figure then
			return
		end
		poseFlower(figure.crowns, bloom, t, age, weight, calm, lod)
		local pulse = envelope(age - INNER_RELEASE, .48, .9, 2.2) * weight
		local heartPose = bloom * HEART_AT * CFrame.Angles(0, (6 * t + 11 * math.sin(t * TAU / BREATHE) + 13 * pulse) * RAD, 0)
		lay(figure.heart, heartPose, .30 - .05 * pulse, Vector3.one * (CROWN_SIZE * (1 + .095 * pulse)))

		local lunar, flare = moonPose(heading, t, age, weight, calm)
		local moonSize = MOON_SIZE + .75 * flare
		lay(figure.moon.skin, lunar, 0, Vector3.one * moonSize)
		lay(figure.moon.inlay, lunar, .35, Vector3.one * (moonSize * INLAY_SCALE))
		if flare ~= lastFlare then
			lastFlare = flare
			local paint = figure.moon.skin and figure.moon.skin.paint
			if paint then
				local tint = MOON_RED:Lerp(FLARE_RED, flare)
				paint.Color, paint.EmissiveTint = tint, tint
				paint.EmissiveStrength = math.lerp(2.4, 3.0, flare)
			end
		end

		if lod < 2 or changedLOD then
			local water = if ground.visible then plate.Position else bloom.Position - UP * (LOTUS_LIFT + .38)
			local normal = if ground.visible then plate.CFrame.LookVector else UP
			poseDrifters(figure.petals, frame, t, age, weight, dt, calm, lunar, moonSize, bloom, water, normal)
		end
	end)
	pondParticles(scene, ground, flower, event)
	return AuraKit.mount(scene, character, ctx)
end

return { Id = ID, Name = "Pétales de la Lune de Sang", Tier = 6, build = build }
