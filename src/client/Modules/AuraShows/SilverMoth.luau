--!strict
local AuraKit = require(script.Parent.Parent.AuraKit)
local AuraMeshes = require(script.Parent.Parent.AuraMeshes)
local Textures = require(script.Parent.Parent.AuraTextures)

local ID = "SilverMoth"
local V, rgb = Vector3.new, Color3.fromRGB
local UP, TAU, RAD = Vector3.yAxis, 2 * math.pi, math.pi / 180
local ramp, envelope = AuraKit.ramp, AuraKit.envelope
local BLUE = rgb(62, 111, 254)
local VIOLET = rgb(128, 104, 243)
local ICE = rgb(186, 224, 255)
local SILVER = rgb(166, 194, 240)
-- Neon at full value burns to white on pieces this large (seen in game): the drawing keeps a deeper tone.
local GOLD = rgb(226, 160, 66)
local IVORY = rgb(168, 164, 150)
local AMBER = rgb(201, 121, 42)
local WING_MAP = (Textures :: any).SilverMothWingMap :: string?
local MOON_MAP = (Textures :: any).SilverMothCrescentMap :: string?

type Shape = { id: string?, size: Vector3, center: Vector3, pivot: Vector3 }
-- Native bounds, centres and pivots from metrics.json. Main wings are +X/+Y with relief on both Z faces.
-- Lantern wings span +X with relief on both Y faces; body points -Z. Crescent opens +X and stands +Y.
local SHAPES: { [string]: Shape } = {
	Fore = { id = (AuraMeshes :: any).SilverMothForewing :: string?, size = V(8.7015, 5.3865, .3821), center = V(4.3188, 1.9581, 0), pivot = Vector3.zero },
	ForeInlay = { id = (AuraMeshes :: any).SilverMothForewingInlay :: string?, size = V(9.2813, 5.4801, 1.064), center = V(4.4486, 1.9692, 0), pivot = Vector3.zero },
	Hind = { id = (AuraMeshes :: any).SilverMothHindwing :: string?, size = V(6.0196, 2.4554, .3231), center = V(2.9778, -.2162, 0), pivot = Vector3.zero },
	HindInlay = { id = (AuraMeshes :: any).SilverMothHindwingInlay :: string?, size = V(6.2331, 2.564, .5826), center = V(2.9093, -.2428, 0), pivot = Vector3.zero },
	Tail = { id = (AuraMeshes :: any).SilverMothTailRibbon :: string?, size = V(4.0045, 1.5243, .2239), center = V(1.9688, -.5751, 0), pivot = Vector3.zero },
	TailInlay = { id = (AuraMeshes :: any).SilverMothTailRibbonInlay :: string?, size = V(4.9686, 1.6195, .4333), center = V(2.3957, -.5725, 0), pivot = Vector3.zero },
	Body = { id = (AuraMeshes :: any).SilverMothLanternBody :: string?, size = V(.7208, .6579, 1.1969), center = V(0, .0475, .0694), pivot = Vector3.zero },
	LanternWing = { id = (AuraMeshes :: any).SilverMothLanternWing :: string?, size = V(.77, .0457, .9392), center = V(.385, 0, .0504), pivot = Vector3.zero },
	LanternWingInlay = { id = (AuraMeshes :: any).SilverMothLanternWingInlay :: string?, size = V(.7962, .0885, 1.0619), center = V(.3853, 0, .097), pivot = Vector3.zero },
	Moon = { id = (AuraMeshes :: any).SilverMothCrescent :: string?, size = V(5.531, 6.9983, 1.3846), center = V(-.7341, -.0003, 0), pivot = Vector3.zero },
	MoonInlay = { id = (AuraMeshes :: any).SilverMothCrescentInlay :: string?, size = V(7.9722, 7.2264, 7.6287), center = V(0, .0051, 0), pivot = Vector3.zero },
}

local WING_SIZE, MOON_SIZE, MOTH_SIZE = 1.4, 1.0, 1.0
local MIRROR_BACK = CFrame.Angles(0, math.pi, 0)
local MIRROR_MOTH = CFrame.Angles(0, 0, math.pi)
-- Shoulder sockets stay on the wearer; only attachments on the sculpt grow with the mesh.
local FORE_ROOT = V(1, 3.64, .62) + V(.12, 0, .32)
local HIND_ROOT = V(1, 2.66, .78) + V(.10, .14, .40)
local TAIL_SOCKET = V(4.74, -1.29, 0)
local MOTH_SOCKET = V(.12, .04, -.06) * MOTH_SIZE
local MOON_HOME = V(6, 12, -7)
-- Ring and pendant are part of the crescent inlay, not independent meshes.
local RING_PLANE = CFrame.Angles(0, 0, -.42) * CFrame.Angles(1.10, 0, 0)
local OPEN, FINISH = 1.96, 5.8
local SPAN_RISE, SPAN_HOLD = .72, .8
local RIDER_SIGHTLINES = { -.9, .8, 2.0, 4.1 }
local COVER_MARGIN = V(.40, .40, .40)

type Piece = {
	layer: AuraKit.SculptLayer, offset: Vector3, half: Vector3, baseSize: Vector3,
	color: Color3, glow: number, alpha: number, stretch: number, light: number,
}
type Pair = { skin: Piece?, inlay: Piece? }
type Maker = (string, string, number, Color3, number, string?, number?) -> Piece?
type WingSide = { sign: number, fore: Pair, hind: Pair, tail: Pair, perch: CFrame? }
type Moth = { body: Piece?, right: Pair, left: Pair }

local function makePair(
	make: Maker, name: string, key: string, size: number, color: Color3, alpha: number,
	line: Color3, lineAlpha: number, map: string?, glow: number?
): Pair
	return {
		skin = if glow and (not map or map == "") then nil else make(name, key, size, color, alpha, map, glow),
		inlay = make(name .. "Inlay", key .. "Inlay", size * 1.015, line, lineAlpha, nil, nil),
	}
end

local function cover(frame: AuraKit.Frame, center: CFrame, half: Vector3): number
	-- Test sightlines to the rider and nameplate in mesh space. Feather the padded bounds instead of toggling.
	local radii = half + COVER_MARGIN
	local camera = center:PointToObjectSpace(frame.camera.Position) / radii
	local rider = center:PointToObjectSpace(frame.heading.Position) / radii
	local up = center:VectorToObjectSpace(UP) / radii
	local hit = 0
	for _, height in RIDER_SIGHTLINES do
		local ray = rider + up * height - camera
		local u = math.clamp(-camera:Dot(ray) / math.max(ray:Dot(ray), 1e-6), 0, 1)
		local nearest = camera + ray * u
		hit = math.max(hit, 1 - ramp(nearest:Dot(nearest), .7, 1.55))
	end
	return hit
end

local function lay(piece: Piece?, hinge: CFrame, stretch: number, fade: number, light: number, peakGlow: number?)
	if not piece then
		return
	end
	local layer = piece.layer
	layer.part.Transparency = math.lerp(piece.alpha, math.max(piece.alpha, .55), fade)
	layer.part.CFrame = hinge * CFrame.new(piece.offset * stretch)
	if stretch ~= piece.stretch then
		layer.part.Size = piece.baseSize * stretch
		piece.stretch = stretch
	end
	local paint = layer.paint
	if paint and light ~= piece.light then
		local tint = piece.color:Lerp(IVORY, .26 * light)
		paint.Color, paint.EmissiveTint = tint, tint
		paint.EmissiveStrength = math.lerp(piece.glow, peakGlow or math.max(piece.glow, 1.3), light)
		piece.light = light
	end
end

local function layPair(shell: Pair, hinge: CFrame, stretch: number, fade: number, light: number)
	lay(shell.skin, hinge, stretch, fade, light)
	-- Keep the drawing hot except where it crosses the wearer or their name.
	lay(shell.inlay, hinge, stretch, fade * .65, 0)
end

local function hide(piece: Piece?)
	if piece then
		piece.layer.part.Transparency = 1
	end
end

local function hidePair(shell: Pair)
	hide(shell.skin)
	hide(shell.inlay)
end

local function wingAngles(
	t: number, quiet: number, activity: number, age: number, show: number, span: number, sign: number
): (number, number, number, number, number, number, number)
	local phase = TAU * t / 3.3 + .08 * sign
	local tuck = quiet % 10.2 - 4.1
	local shiver = (quiet + .3 * sign) % 5.7 - 1.25
	local rehearsing = activity * (1 - envelope(age, .50, 4.6, 5.55) * show)
	local tremor = math.sin(TAU * shiver / .56) * envelope(shiver, .23, .36, 1.12) * rehearsing
	local foreFold = envelope(tuck - .33, .95, 1.40, 2.65) * rehearsing
	local hindFold = envelope(tuck - .52, .97, 1.43, 2.68) * rehearsing
	local fore = math.lerp(-13 + (11.5 * math.sin(phase) - 2 * math.sin(2 * phase + .6)) * activity + 3 * tremor, 68, foreFold)
	fore -= 8 * envelope(tuck, .33, .4, .8) * rehearsing
	local hind = math.lerp(-22 + (8 * math.sin(phase - .44) - 1.5 * math.sin(2 * phase - .24)) * activity + 1.6 * tremor, 56, hindFold)
	local tail = -9 + 19 * math.sin(phase - 2.03) * activity - 14 * envelope(tuck - .82, 1.02, 1.64, 2.72) * rehearsing
	-- Keep the scaled ribbon clear of the floor without moving its socket off the hindwing.
	local lift = 11.6 + 1.4 * math.sin(phase - .44) * activity
	local droop = -2 + 5.5 * math.sin(phase - 2.40) * activity
	local rake = -1.4 + 1.4 * math.sin(phase - .26) * activity
	local fold = math.max(foreFold, hindFold)
	if show > 0 then
		local cock = envelope(age, .46, .50, 1.12)
		local cocoon = envelope(age - .43, .95, OPEN - .43, 2.48 - .43) * show
		local lower = envelope(age - .61, .94, OPEN + .16 - .61, 2.67 - .61) * show
		local trailing = envelope(age - .90, .91, 2.31 - .90, 3.10 - .90) * show
		local recoil = math.sin(TAU * (age - 2.53) / 1.6) * envelope(age - 2.53, .42, .62, 2.09) * show * (1 - span)
		fore = math.lerp(math.lerp(fore - 9 * cock * show, 1, span), 80 + 2 * sign, cocoon) - 7 * recoil
		hind = math.lerp(math.lerp(hind, -7, span), 69 + 3 * sign, lower) - 5 * recoil
		rake = math.lerp(math.lerp(rake, 5, span), -14, cocoon)
		lift = math.lerp(lift, 15, span)
		tail += -17 * trailing + 13 * recoil
		droop += 3 * trailing - 2.5 * recoil
		fold = math.max(fold, cocoon, lower)
	end
	return fore * RAD, hind * RAD, tail * RAD, lift * RAD, droop * RAD, rake * RAD, fold
end

local function wingHinges(
	feet: CFrame, sign: number, size: number, fore: number, hind: number, tail: number,
	lift: number, droop: number, rake: number
): (CFrame, CFrame, CFrame)
	local mirror = if sign < 0 then MIRROR_BACK else CFrame.identity
	local mask = V(sign, 1, 1)
	local front = feet * CFrame.new(FORE_ROOT * mask) * CFrame.Angles(0, sign * fore, 0) * mirror * CFrame.Angles(0, 0, rake)
	local rear = feet * CFrame.new(HIND_ROOT * mask) * CFrame.Angles(0, sign * hind, 0) * mirror * CFrame.Angles(0, 0, lift)
	local ribbon = rear * CFrame.new(TAIL_SOCKET * size) * CFrame.Angles(0, sign * tail, droop)
	return front, rear, ribbon
end

local function circuit(angle: number, high: boolean, sign: number): Vector3
	local x, s, weave = math.cos(angle), math.sin(angle), math.sin(2 * angle)
	if high then
		return V(sign * 4.8 * x, .5 + 2.2 * weave, 2.4 + 1.8 * s)
	end
	return V(sign * 8.5 * x, 1.15 + 1.25 * s + .62 * weave, -5.0 + 5.8 * weave - 1.2 * s)
end

local function mothFlight(
	heading: CFrame, moon: CFrame, wingPerch: CFrame?, t: number, flight: number, activity: number,
	i: number, high: boolean, moonReady: boolean, hasRing: boolean, age: number, show: number
): (CFrame, number)
	local sign = if i % 2 == 1 then 1 else -1
	local phase = .21 + (i - 1) / 4
	local period = 10.4 + (i % 3) * .8
	local cycle = (flight / period + phase) % 1
	local angle = TAU * (cycle - .26)
	local here = circuit(angle, high, sign)
	local tangent = circuit(angle + .025, high, sign) - here
	local host = if high then moon else heading
	local pose = host * CFrame.lookAlong(here, tangent) * CFrame.Angles(.08, 0, -.21 * math.sin(angle) * sign)
	local localAge = age - .06 * (i - 1)
	local spiral = if moonReady then envelope(localAge - 2.06, .78, 1.90, 3.36) * show else 0
	local perch = wingPerch
	if high then
		perch = nil
		if hasRing then
			local a = if sign == 1 then -2.35 else -.73
			local orbit = V(math.cos(a), math.sin(a), 0)
			perch = moon * RING_PLANE * CFrame.lookAlong(orbit * (4.02 * MOON_SIZE * 1.015) + V(0, 0, -.55),
				V(-orbit.Y, orbit.X, 0), -Vector3.zAxis)
		end
	end
	local land = 0
	if perch then
		land = envelope(cycle * period - period * .11, period * .11, period * .18, period * .30) * (1 - spiral)
		pose = pose:Lerp(perch, land)
	end
	if spiral > 0 then
		local climb = ramp(localAge, 2.20, 3.94)
		local a = phase * TAU + TAU * (1.13 * climb)
		local spread = 8.0 - 4.45 * climb
		local origin = if high then moon.Position - UP * 3.8 else heading * V(0, 1.85, -2.6)
		local center = origin:Lerp(moon.Position, climb)
		local p = center + heading:VectorToWorldSpace(V(spread * math.cos(a), .7 * math.sin(2 * a), spread * math.sin(a)))
		local nose = heading:VectorToWorldSpace(V(-math.sin(a), .65 * (1 - climb), math.cos(a)))
		pose = pose:Lerp(CFrame.lookAlong(p, nose) * CFrame.Angles(0, 0, -.39), spiral)
	end
	local beat = TAU * (2 * t + phase)
	local flying = math.lerp(17, 7 + 34 * math.cos(beat), activity)
	return pose, math.lerp(flying, 37, land) * RAD
end

local FLIP4 = {
	layout = Enum.ParticleFlipbookLayout.Grid4x4, mode = Enum.ParticleFlipbookMode.Loop,
	framerate = NumberRange.new(2.2, 2.9), randomStart = true,
}
local DUST: AuraKit.ParticleSpec = {
	texture = Textures.LibStar15, color = ColorSequence.new(SILVER, VIOLET), rate = 7, size = .56,
	life = NumberRange.new(1.3, 1.9), speed = NumberRange.new(.40, 1), spread = Vector2.new(31, 31),
	direction = Enum.NormalId.Bottom, brightness = .74, lightEmission = .86, drag = .48,
	acceleration = V(0, -1.1, 0), flipbook = FLIP4,
}
local SCALES: AuraKit.ParticleSpec = {
	texture = Textures.LibStar15, color = ColorSequence.new(IVORY, SILVER), rate = 0, size = 1.04,
	life = NumberRange.new(1.18, 1.77), speed = NumberRange.new(7.8, 12.5), spread = Vector2.new(35, 29),
	direction = Enum.NormalId.Front, brightness = .83, lightEmission = .95, drag = .57,
	acceleration = V(0, -6.9, 0), flipbook = FLIP4,
}
local RAIN: AuraKit.ParticleSpec = {
	texture = Textures.LibOtherFlip24, color = ColorSequence.new(SILVER, VIOLET), rate = 0, size = .92,
	life = NumberRange.new(1.24, 1.62), speed = NumberRange.new(2.7, 4.4), spread = Vector2.new(26, 26),
	direction = Enum.NormalId.Bottom, brightness = .76, lightEmission = .88, drag = .2,
	acceleration = V(0, -2.0, 0), flipbook = FLIP4,
}
local MIST: AuraKit.ParticleSpec = {
	texture = Textures.LibRisingCloud, color = ColorSequence.new(SILVER, BLUE), rate = 5, size = 3.0,
	life = NumberRange.new(1.6, 2.5), speed = NumberRange.new(.45, .90), spread = Vector2.new(48, 48),
	brightness = .5, lightEmission = .55, drag = .36, fullOnly = true, acceleration = V(0, .28, 0),
	fade = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1), NumberSequenceKeypoint.new(.32, .82),
		NumberSequenceKeypoint.new(.68, .90), NumberSequenceKeypoint.new(1, 1),
	}),
	flipbook = {
		layout = Enum.ParticleFlipbookLayout.Grid2x2, mode = Enum.ParticleFlipbookMode.Loop,
		framerate = NumberRange.new(1.7, 2.4), randomStart = true,
	},
}
local SCALE_CUES = {
	{ at = V(8.52, 4.32, 0), time = 2.41, count = 18, dust = true },
	{ at = V(5.14, -.92, 0), time = 2.60, count = 14, dust = false },
	{ at = V(4.18, -.95, 0), time = 2.78, count = 10, dust = true },
}

local function build(character: Model, ctx: AuraKit.Context): AuraKit.Handle
	local scene = AuraKit.new(ID)
	local container = scene.container
	local body = scene.body
	local ground = AuraKit.ground(scene, character, 15)
	local plate = ground.anchor.Parent :: Part
	local clock = AuraKit.signature(scene, NumberRange.new(13, 16), FINISH)
	local footToRoot = ctx.root.Size.Y * .5 + 2
	local dial = AuraKit.carrier(container, "MoonCompass")
	local seal = AuraKit.carrier(container, "MoonSeal")
	local compass = AuraKit.additiveCard(dial, "Compass", Textures.LibCompass, Vector2.one * 22, SILVER, CFrame.identity)
	local halo = AuraKit.additiveCard(seal, "InnerRing", Textures.LibHalo, Vector2.one * 13, ICE, CFrame.identity)
	compass.Transparency, halo.Transparency = NumberSequence.new(.35), NumberSequence.new(.49)
	compass.Brightness, halo.Brightness = .61, .55

	local t, quiet, flight, age, show = 0, 0, 0, -1, 0
	local activity, lastTime, lastAge = 1, 0, -1
	table.insert(scene.layers, function(frame)
		local dt = frame.time - lastTime
		local rawAge = clock.age
		lastTime = frame.time
		activity = math.clamp(activity + (if frame.calm then -dt else dt) / .55, 0, 1)
		local running = dt * ramp(activity, 0, 1)
		t += running
		if rawAge >= 0 then
			age, show = rawAge, 1
			quiet = 0
		elseif lastAge >= FINISH - .1 then
			age, show = -1, 0
		else
			show = math.max(0, show - dt / .55)
		end
		if show == 0 then
			age = -1
			quiet += running
		end
		lastAge = rawAge
		flight += running * (1 - .62 * envelope(age - .37, .88, OPEN - .37, 2.57 - .37) * show)
		compass.Enabled, halo.Enabled = ground.visible, ground.visible
		if ground.visible then
			dial.CFrame = plate.CFrame * CFrame.new(0, 0, -.02) * CFrame.Angles(0, 0, .043 * t)
			seal.CFrame = plate.CFrame * CFrame.new(0, 0, -.035) * CFrame.Angles(0, 0, -.081 * t)
		end
	end)

	local function make(name: string, key: string, size: number, tint: Color3, alpha: number, map: string?, glow: number?): Piece?
		local shape = SHAPES[key]
		local id = shape.id
		if scene.container ~= container or not id or id == "" then
			return nil
		end
		local layer = AuraKit.sculpt(scene, name, { id = id, size = size, map = map, color = tint, glow = glow, transparency = 1 })
		if not layer or scene.container ~= container then
			return nil
		end
		return {
			layer = layer, offset = (shape.center - shape.pivot) * size, half = shape.size * (size * .5),
			baseSize = layer.part.Size, color = tint, glow = glow or 1, alpha = alpha, stretch = 1, light = 0,
		}
	end

	-- First loads yield. Mount ground and clock immediately; publish the rig in one non-yielding step.
	task.defer(function()
		if scene.container ~= container then
			return
		end
		local sides: { WingSide } = {}
		for _, sign in { 1, -1 } do
			local name = if sign > 0 then "Right" else "Left"
			table.insert(sides, {
				sign = sign, perch = nil,
				fore = makePair(make, name .. "Forewing", "Fore", WING_SIZE, BLUE, .12, GOLD, .34, WING_MAP, 1.04),
				hind = makePair(make, name .. "Hindwing", "Hind", WING_SIZE, VIOLET, .16, GOLD, .34, WING_MAP, 1.09),
				tail = makePair(make, name .. "Ribbon", "Tail", WING_SIZE, SILVER, .55, IVORY, .50, nil, nil),
			})
		end
		local moon = makePair(make, "Crescent", "Moon", MOON_SIZE, ICE, .07, rgb(214, 176, 110), .60, MOON_MAP, 1.60)
		local hasMoon = moon.skin ~= nil or moon.inlay ~= nil
		local moths: { Moth } = {}
		local count = if scene.quality == "high" or not scene.quality then 4
			elseif scene.quality == "low" and not ctx.isLocal then 0 else 3
		for i = 1, count do
			local core = make("LanternBody" .. i, "Body", MOTH_SIZE, AMBER, .15, nil, nil)
			local right = makePair(make, "LanternRight" .. i, "LanternWing", MOTH_SIZE, ICE, .60, SILVER, .50, nil, nil)
			if not core and not right.skin and not right.inlay then
				break
			end
			local left = makePair(make, "LanternLeft" .. i, "LanternWing", MOTH_SIZE, ICE, .60, SILVER, .50, nil, nil)
			moths[i] = { body = core, right = right, left = left }
		end
		if scene.container ~= container then
			return
		end

		local corona = if hasMoon then AuraKit.mesh(scene, "MoonCorona", {
			id = "rbxassetid://6063634156", scale = Vector3.one, color = ICE,
		}) else nil
		local moonGlow = if hasMoon then AuraKit.image(body, "LanternHalo", Textures.NebulaCloud, Vector2.one * 9.6, ICE) else nil
		local foot = if hasMoon then AuraKit.pin(body, "MoonbeamFoot", Vector3.zero) else nil
		local top = if foot then AuraKit.pin(body, "MoonbeamTop", Vector3.zero) else nil
		local ray = if foot and top then AuraKit.beam(body, foot, top, ColorSequence.new(ICE, VIOLET), 4, .72,
			NumberSequence.new({
				NumberSequenceKeypoint.new(0, 1), NumberSequenceKeypoint.new(.3, .92),
				NumberSequenceKeypoint.new(.7, .87), NumberSequenceKeypoint.new(1, 1),
			})) else nil
		if ray then
			ray.Name, ray.Enabled = "Moonbeam", false
			ray.Texture, ray.TextureMode, ray.TextureSpeed = Textures.BeamFeather, Enum.TextureMode.Stretch, 0
			ray.LightEmission, ray.Segments = .55, 4
		end
		local spray: { { [number]: Attachment } } = { {}, {} }
		local rain: { Attachment } = {}
		local lastLOD, nextPose = -1, 0
		table.insert(scene.layers, function(frame)
			local lod = frame.lod
			local changed = lod ~= lastLOD
			lastLOD = lod
			if lod == 2 and not changed and frame.time < nextPose then
				return
			end
			nextPose = frame.time + 1 / 18
			local heading = frame.heading
			local feet = heading * CFrame.new(0, -footToRoot, 0)
			local span = envelope(age - OPEN, SPAN_RISE, SPAN_RISE + SPAN_HOLD, 2.70) * show
			local stretch = 1 + .10 * span
			local size = WING_SIZE * stretch
			local light = envelope(age - 2.06, .54, 1.12, 2.52) * show
			for i, side in sides do
				local fore, hind, tail, lift, droop, rake, folded = wingAngles(t, quiet, activity, age, show, span, side.sign)
				local front, rear, ribbon = wingHinges(feet, side.sign, size, fore, hind, tail, lift, droop, rake)
				for j = 1, 3 do
					local shell = if j == 1 then side.fore elseif j == 2 then side.hind else side.tail
					local hinge = if j == 1 then front elseif j == 2 then rear else ribbon
					local shape = shell.skin or shell.inlay
					if shape then
						local centered = hinge * CFrame.new(shape.offset * stretch)
						local overlap = cover(frame, centered, shape.half * stretch)
						local fade = math.max(.74 * folded, overlap)
						if j == 2 then
							lay(shell.skin, hinge, stretch, fade, span, 2.6)
						else
							lay(shell.skin, hinge, stretch, fade, light)
						end
						lay(shell.inlay, hinge, stretch, .65 * overlap, 0)
					end
					local pin = spray[i][j]
					if pin and lod < 2 and not frame.calm then
						local p = hinge * (SCALE_CUES[j].at * size)
						pin.CFrame = body.CFrame:ToObjectSpace(CFrame.lookAlong(p, heading:VectorToWorldSpace(V(side.sign, -.15, -.62))))
					end
				end
				if lod < 2 and (side.fore.skin or side.fore.inlay) then
					side.perch = front * CFrame.lookAlong(V(5.95, 4.19, .48) * size, V(.92, .32, 0))
				end
			end
			if lod == 2 then
				if changed then
					hidePair(moon)
					if corona then
						corona.part.Transparency = 1
					end
					if moonGlow then
						moonGlow.Visible = false
					end
					if ray then
						ray.Enabled = false
					end
					for _, moth in moths do
						hide(moth.body)
						hidePair(moth.right)
						hidePair(moth.left)
					end
				end
				return
			end

			local charge = envelope(age - .45, .95, 3.67 - .45, 5.43 - .45) * show
			local moonPose = feet * CFrame.new(MOON_HOME + V(.30 * math.sin(t * .41), .43 * math.sin(t * .76) + .29 * charge, 0))
				* CFrame.Angles(.29 + .065 * math.sin(t * .48), .44 + .15 * math.sin(t * .54), -.07 - .08 * charge)
			local moonShape = moon.skin or moon.inlay
			if moonShape then
				layPair(moon, moonPose, 1, cover(frame, moonPose * CFrame.new(moonShape.offset), moonShape.half), charge)
			end
			if moonGlow then
				moonGlow.Visible = lod == 0
				if lod == 0 then
					local facing = AuraKit.cameraSpace(body, frame)
					local at = body.CFrame:PointToObjectSpace(moonPose * V(-.7, .20, 0))
					moonGlow.CFrame = CFrame.new(at + facing.ZVector * 2.8) * facing
					moonGlow.Transparency = .94 - .08 * charge
				end
			end
			if corona then
				local pulse = age - 3.39
				local echo = if lod == 0 then envelope(pulse, .47, .62, 1.57) * show else 0
				corona.part.Transparency = 1 - .57 * echo
				if echo > 0 then
					local diameter = 9.7 + 4.3 * ramp(pulse, 0, 1.57)
					corona.part.CFrame = moonPose * CFrame.Angles(math.pi / 2, 0, 0)
					corona.mesh.Scale = V(diameter / 2.18, .64, diameter / 2.18)
				end
			end
			if ray and foot and top then
				ray.Enabled = ground.visible
				if ray.Enabled then
					local base = plate.Position + heading:VectorToWorldSpace(V(6.6, 0, -7))
					local normal = plate.CFrame.LookVector
					base -= UP * ((base - plate.Position):Dot(normal) / normal.Y)
					foot.Position = base - body.Position + normal * .32
					top.Position = moonPose * V(-.75, -2.7, 0) - body.Position
					ray.Brightness = .47 + .22 * charge
				end
			end
			if clock.age >= 0 then
				for i, pin in rain do
					pin.Position = moonPose.Position - body.Position + heading:VectorToWorldSpace(V((i - 2) * 3.7, -1.6, (i - 2) * 1.7))
				end
			end

			for i, moth in moths do
				if lod == 1 and i > 3 then
					if changed then
						hide(moth.body)
						hidePair(moth.right)
						hidePair(moth.left)
					end
					continue
				end
				local side = sides[if i % 2 == 1 then 1 else 2]
				local high = hasMoon and (i == 1 or i == 4)
				local pose, flap = mothFlight(heading, moonPose, side.perch, t, flight, activity, i, high, hasMoon, moon.inlay ~= nil, age, show)
				local core = moth.body
				local fade = if core then cover(frame, pose * CFrame.new(core.offset), core.half + V(1.20, .45, 0)) else 0
				lay(core, pose, 1, fade, 0)
				local right = pose * CFrame.new(MOTH_SOCKET) * CFrame.Angles(0, 0, flap)
				local left = pose * CFrame.new(MOTH_SOCKET * V(-1, 1, 1)) * CFrame.Angles(0, 0, -flap) * MIRROR_MOTH
				layPair(moth.right, right, 1, fade, 0)
				layPair(moth.left, left, 1, fade, 0)
			end
		end)

		-- Register after the pose layer so each burst samples its current wingtip.
		if scene.quality ~= "low" or ctx.isLocal then
			for i, side in sides do
				for j, cue in SCALE_CUES do
					local shell = if j == 1 then side.fore elseif j == 2 then side.hind else side.tail
					if shell.skin or shell.inlay then
						local pin = AuraKit.pin(body, "ScaleSocket", Vector3.zero)
						spray[i][j] = pin
						if cue.dust then
							AuraKit.sparkles(scene, pin, DUST)
						end
						AuraKit.burst(scene, pin, SCALES, clock, cue.time, cue.count)
					end
				end
			end
			if foot then
				AuraKit.sparkles(scene, foot, MIST, function()
					return ground.visible
				end)
				for i = 1, 3 do
					local pin = AuraKit.pin(body, "Moonfall", Vector3.zero)
					rain[i] = pin
					AuraKit.burst(scene, pin, RAIN, clock, 3.79 + .18 * (i - 1), 9)
				end
			end
		end
	end)
	return AuraKit.mount(scene, character, ctx)
end

return { Id = ID, Name = "Phalène d’Argent", Tier = 6, build = build }
