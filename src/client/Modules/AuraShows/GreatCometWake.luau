--!strict
local AuraKit = require(script.Parent.Parent.AuraKit)
local AuraMeshes = require(script.Parent.Parent.AuraMeshes)
local Textures = require(script.Parent.Parent.AuraTextures)

local ID = "GreatCometWake"
local V, rgb = Vector3.new, Color3.fromRGB
local TAU, UP = 2 * math.pi, Vector3.yAxis
local ramp, envelope = AuraKit.ramp, AuraKit.envelope
local ICE = rgb(150, 215, 255)
local CORE = rgb(210, 235, 255)
local TEAL = rgb(60, 220, 255)
local LINE = rgb(200, 228, 255)
local TAIL_ICE = rgb(120, 200, 255)
local INDIGO = rgb(130, 110, 255)
local ICE_MAP = (Textures :: any).GreatCometWakeIcePaint :: string?
local FLOW_MAP = (Textures :: any).GreatCometWakeFlowPaint :: string?
local CLIMB, TURN, IMPACT, REFORM, RETURN, FINISH = 1, 1.6, 2.4, 5.2, 5.9, 7
local PERIOD, ECCENTRICITY, FIGURE_SIZE = 9.6, .28, 2.8
local ORBIT_CENTER, ORBIT_AXES = V(0, 7, -3.1), V(10.8, 2.3, 9.6)
local ORBIT_ROLL = .25
-- Turn the low rear passage onto the flank, clear of the owner's usual head sightline.
local ORBIT_BASIS = CFrame.Angles(0, math.pi / 3, 0)
local FLAT = CFrame.Angles(-math.pi / 2, 0, 0)
-- Seen from afar the head would shrink to a speck: past FAR_FROM studs it grows, up to FAR_GAIN more at FAR_TO.
local FAR_FROM, FAR_TO, FAR_GAIN = 24, 80, .9

type Shape = { id: string?, size: Vector3, center: Vector3, pivot: Vector3 }
-- metrics.json: native Roblox sizes; centres = bounds_blender midpoint converted (X,Z,-Y).
-- Every exported pivot is zero. Nucleus nose -X; Coma/Tail wake +X, up +Y.
-- Shard long axis +Y, centre pivot. Blade grows +Y from its base. Crater lies in XZ.
local SHAPES: { [string]: Shape } = {
	Nucleus = {
		id = (AuraMeshes :: any).GreatCometWakeNucleus :: string?,
		size = V(2.4, 1.8745, 1.55379), center = V(0, -.023762852, -.038404822), pivot = V(0, 0, 0),
	},
	NucleusInlay = {
		id = (AuraMeshes :: any).GreatCometWakeNucleusInlay :: string?,
		size = V(1.87287, 1.93831, 1.50396), center = V(-.024842560, -.024824023, 0), pivot = V(0, 0, 0),
	},
	Coma = {
		id = (AuraMeshes :: any).GreatCometWakeComa :: string?,
		size = V(5.68529, 4.27477, 4.27476), center = V(1.183354139, .000015378, -.000002146), pivot = V(0, 0, 0),
	},
	ComaInlay = {
		id = (AuraMeshes :: any).GreatCometWakeComaInlay :: string?,
		size = V(5.93095, 4.34041, 4.33714), center = V(.889434099, .000094295, .000185132), pivot = V(0, 0, 0),
	},
	Tail = {
		id = (AuraMeshes :: any).GreatCometWakeTail :: string?,
		size = V(1, .37595, .35129), center = V(.5, -.000484221, .005923778), pivot = V(0, 0, 0),
	},
	TailInlay = {
		id = (AuraMeshes :: any).GreatCometWakeTailInlay :: string?,
		size = V(.94402, .40028, .41366), center = V(.481244694, -.008203834, -.021211356), pivot = V(0, 0, 0),
	},
	Shard = {
		id = (AuraMeshes :: any).GreatCometWakeShard :: string?,
		size = V(.45094, 1, .2341), center = V(.013428353, 0, -.013126057), pivot = V(0, 0, 0),
	},
	ShardInlay = {
		id = (AuraMeshes :: any).GreatCometWakeShardInlay :: string?,
		size = V(.37121, .9577, .2233), center = V(.010640927, .088152304, 0), pivot = V(0, 0, 0),
	},
	Blade = {
		id = (AuraMeshes :: any).GreatCometWakeBlade :: string?,
		size = V(.65, 1, .47), center = V(.035000011, .5, .000740007), pivot = V(0, 0, 0),
	},
	BladeInlay = {
		id = (AuraMeshes :: any).GreatCometWakeBladeInlay :: string?,
		size = V(.66302, 1.07378, .21813), center = V(.034438625, .538110065, -.035699390), pivot = V(0, 0, 0),
	},
	Crater = {
		id = (AuraMeshes :: any).GreatCometWakeCrater :: string?,
		size = V(1.99798, .03, 1.99798), center = V(0, .015, 0), pivot = V(0, 0, 0),
	},
}

-- Match the coma's bounds to 1.4 times the nucleus on every axis, centred on its ice core.
-- Both coma pieces retain their shared authored pivot; only the common hinge is translated.
local COMA_SCALE = SHAPES.Nucleus.size / SHAPES.Coma.size * 1.4
local COMA_AT = SHAPES.Nucleus.center - SHAPES.Coma.center * COMA_SCALE
-- TailLink0's nucleus-local attachment from metrics; shorter links follow turns without kinks.
-- Native lengths scale with the head: 27.44 studs of plume at 2.8, with one-third overlap.
local TAIL_ROOT = V(.998623133, 0, .045423251) * FIGURE_SIZE
local TAIL_LENGTHS = { 2.1, 2, 1.9, 1.8, 1.7, 1.6, 1.5, 1.4 }
local TAIL_WIDTHS = { 4, 3.55, 3.1, 2.65, 2.2, 1.8, 1.4, 1.05 }
local TAIL_COUNT, HISTORY_COUNT = #TAIL_LENGTHS, 161
local TAIL_SPAN = TAIL_LENGTHS[TAIL_COUNT]
for i = 1, TAIL_COUNT - 1 do
	TAIL_SPAN += TAIL_LENGTHS[i] * (2 / 3)
end

type Piece = {
	layer: AuraKit.SculptLayer, shape: Shape, alpha: number, glow: number,
	native: Vector3, scale: Vector3,
}
type Pair = { skin: Piece?, inlay: Piece? }
type Motion = {
	time: number, start: number, age: number, side: number,
	launch: Vector3, velocity: Vector3, landing: Vector3, floor: CFrame,
	head: CFrame, headAlpha: number, wakeAlpha: number, activity: number,
}

local function make(
	scene: AuraKit.Scene, name: string, shape: Shape, color: Color3,
	transparency: number, map: string?, glow: number, painted: boolean
): Piece?
	local id = shape.id
	if not id or id == "" or (painted and (not map or map == "")) then
		return nil
	end
	local layer = AuraKit.sculpt(scene, name, {
		id = id, color = color, map = map, glow = glow, transparency = 1,
	})
	if not layer then
		return nil
	end
	return {
		layer = layer, shape = shape, alpha = 1 - transparency, glow = glow,
		native = layer.part.MeshSize, scale = Vector3.zero,
	}
end

local function pair(
	scene: AuraKit.Scene, name: string, shape: string, color: Color3, transparency: number, glow: number,
	inlayTransparency: number?
): Pair
	local map = if shape == "Coma" or shape == "Tail" then FLOW_MAP else ICE_MAP
	return {
		skin = make(scene, name .. "Paint", SHAPES[shape], color, transparency, map, glow, true),
		inlay = make(scene, name .. "Inlay", SHAPES[shape .. "Inlay"], LINE, inlayTransparency or .3, nil, 1, false),
	}
end

local function lay(piece: Piece?, hinge: CFrame, scale: Vector3, alpha: number, surge: number?, opacityCap: number?)
	if not piece then
		return
	end
	local opacity = (if opacityCap then math.min(piece.alpha, opacityCap) else piece.alpha) * math.clamp(alpha, 0, 1)
	local part = piece.layer.part
	part.Transparency = 1 - opacity
	if opacity <= .001 then
		return
	end
	if piece.scale ~= scale then
		part.Size = piece.native * scale
		piece.scale = scale
	end
	part.CFrame = hinge * CFrame.new((piece.shape.center - piece.shape.pivot) * scale)
	local paint = piece.layer.paint
	if paint then
		paint.EmissiveStrength = piece.glow * (1 + .12 * (surge or 0))
	end
end

local function dress(p: Pair, hinge: CFrame, scale: Vector3, alpha: number, surge: number?, opacityCap: number?)
	lay(p.skin, hinge, scale, alpha, surge, opacityCap)
	lay(p.inlay, hinge, scale * 1.012, alpha, nil, opacityCap)
end

-- Test the WHOLE bounds against the camera-to-torso/name corridor, not just the hinge.
-- Only actual foreground overlaps thin out; clear views retain their painted body.
local function clearance(frame: AuraKit.Frame, position: Vector3, radius: number): number
	local eye, result = frame.camera.Position, 1
	for i = 0, 4 do
		local ray = frame.heading * V(0, i * 1.9, 0) - eye
		local u = (position - eye):Dot(ray) / math.max(.001, ray:Dot(ray))
		if u > 0 and u < 1 then
			local gap = (position - eye - ray * u).Magnitude
			result = math.min(result, .08 + .92 * ramp(gap, radius + .5, radius + 1.8))
		end
	end
	return result
end

local function hermite(a: Vector3, av: Vector3, b: Vector3, bv: Vector3, u: number, seconds: number): Vector3
	return a * (2 * u ^ 3 - 3 * u ^ 2 + 1) + av * (seconds * (u ^ 3 - 2 * u ^ 2 + u))
		+ b * (-2 * u ^ 3 + 3 * u ^ 2) + bv * (seconds * (u ^ 3 - u ^ 2))
end

-- E + e sin(E) = M; the low, close rear passage is E=pi and is the fastest part.
local function anomaly(t: number): number
	local mean = (t * TAU / PERIOD + 2.35) % TAU
	local e = mean
	for _ = 1, 5 do
		e -= (e + ECCENTRICITY * math.sin(e) - mean) / (1 + ECCENTRICITY * math.cos(e))
	end
	return e
end

local function ellipse(a: number): Vector3
	return ORBIT_BASIS:VectorToWorldSpace(ORBIT_CENTER + V(ORBIT_AXES.X * math.sin(a),
		ORBIT_AXES.Y * math.cos(a) + ORBIT_ROLL * math.sin(a), -ORBIT_AXES.Z * math.cos(a)))
end

local function idle(t: number): Vector3
	local beat = t % 30
	local sail = envelope(beat - 4, .85, 1.7, 3.6)
	local nod = envelope(beat - 17, .7, 1.15, 2.8)
	return ellipse(anomaly(t)) + UP * (1.15 * sail - .55 * nod)
end

local function idleVelocity(t: number): Vector3
	return (idle(t + .01) - idle(t - .01)) / .02
end

-- One story for the head AND the path history. Return position and velocity meet the live orbit.
local function flight(m: Motion, at: number): Vector3
	local age = at - m.start
	if age < 0 or age >= FINISH then
		return idle(at)
	end
	local crest, turn = V(m.side * 8, 12.8, -10), V(m.side * 7, 11.6, -12)
	local crestVelocity, diveVelocity = V(-m.side * 2, 0, -2), V((4 - m.side * 7) * .8, -7, 1)
	if age < CLIMB then
		return hermite(m.launch, m.velocity, crest, crestVelocity, age / CLIMB, CLIMB)
	elseif age < TURN then
		return hermite(crest, crestVelocity, turn, diveVelocity, (age - CLIMB) / (TURN - CLIMB), TURN - CLIMB)
	elseif age < IMPACT then
		return hermite(turn, diveVelocity, m.landing, V(-1, -14, 1), (age - TURN) / (IMPACT - TURN), IMPACT - TURN)
	elseif age < REFORM then
		return m.landing
	elseif age < RETURN then
		return hermite(m.landing, Vector3.zero, m.landing + UP * 1.8, UP * 4,
			(age - REFORM) / (RETURN - REFORM), RETURN - REFORM)
	end
	local finish = m.start + FINISH
	return hermite(m.landing + UP * 1.8, UP * 4, idle(finish), idleVelocity(finish),
		(age - RETURN) / (FINISH - RETURN), FINISH - RETURN)
end

local function velocity(m: Motion, at: number): Vector3
	local v = (flight(m, at + .01) - flight(m, at - .01)) / .02
	return if v.Magnitude > .001 then v else V(0, -1, 0)
end

local function aim(p: Vector3, back: Vector3, bank: number, previousUp: Vector3?, blend: number): (CFrame, Vector3)
	local x = back.Unit
	local normal = ORBIT_BASIS:VectorToWorldSpace(V(-ORBIT_ROLL / ORBIT_AXES.X, 1, ORBIT_AXES.Y / ORBIT_AXES.Z)).Unit
	local desiredUp = normal - x * normal:Dot(x)
	local transported = if previousUp then previousUp - x * previousUp:Dot(x) else desiredUp
	if transported.Magnitude < .001 then
		transported = UP - x * x.Y
	end
	if transported.Magnitude < .001 then
		transported = Vector3.zAxis - x * x.Z
	end
	local base = CFrame.fromMatrix(p, x, transported.Unit, x:Cross(transported).Unit)
	if desiredUp.Magnitude > .05 then
		base = base:Lerp(CFrame.fromMatrix(p, x, desiredUp.Unit, x:Cross(desiredUp).Unit), blend)
	end
	-- Bank about local X (the flight axis); keep the unbanked up for parallel transport.
	return base * CFrame.Angles(bank, 0, 0), base.UpVector
end

local function timeline(scene: AuraKit.Scene, ground: AuraKit.Ground, event: AuraKit.Signature): Motion
	local m: Motion = {
		time = 0, start = -math.huge, age = -1, side = 1,
		launch = Vector3.zero, velocity = Vector3.zero, landing = Vector3.zero, floor = CFrame.identity,
		head = CFrame.identity, headAlpha = 1, wakeAlpha = 1, activity = 1,
	}
	local lastTime, lastAge = 0, -1
	local plate = ground.anchor.Parent :: Part
	table.insert(scene.layers, function(frame)
		local dt = frame.time - lastTime
		lastTime = frame.time
		-- Reduced motion freezes this clock, including an ongoing signature, without a phase jump.
		if not frame.calm then
			m.time += dt
		end
		m.activity += ((if frame.calm then 0 else 1) - m.activity) * (1 - math.exp(-dt * 6))
		if event.age >= 0 and lastAge < 0 and m.age < 0 and ground.visible then
			m.start = m.time
			m.launch, m.velocity = idle(m.time), idleVelocity(m.time)
			m.side = if m.launch.X < 0 then -1 else 1
			-- The aura's measured floor plane extends to the staged impact: exactly right 4, ahead 9.
			-- Keep it world-locked for the whole story, even while the wearer walks or turns.
			local normal = plate.CFrame.LookVector
			local target = frame.heading * V(4, 0, -9)
			local p = target - UP * ((target - plate.Position):Dot(normal) / normal.Y)
			local right = (frame.heading.RightVector - normal * frame.heading.RightVector:Dot(normal)).Unit
			m.floor = CFrame.fromMatrix(p + normal * .08, right, normal, right:Cross(normal))
		end
		lastAge = event.age
		local age = m.time - m.start
		m.age = if age < FINISH then age else -1
		m.landing = frame.heading:PointToObjectSpace(m.floor.Position + m.floor.UpVector * .55)
		m.headAlpha, m.wakeAlpha = 1, 1
		if m.age >= 0 then
			m.headAlpha = 1 - ramp(age, IMPACT, IMPACT + .4)
			m.wakeAlpha = 1 - ramp(age, IMPACT, IMPACT + .65)
			if age >= REFORM then
				m.headAlpha = ramp(age, REFORM, RETURN)
				m.wakeAlpha = ramp(age, RETURN, FINISH)
			end
		end
	end)
	return m
end

local function comet(scene: AuraKit.Scene, m: Motion): (Attachment, Attachment, Attachment)
	local nucleus: Pair = {}
	local coma: Pair = {}
	local tails: { Pair } = table.create(TAIL_COUNT)
	local blades: { Pair } = table.create(3)
	-- Never yield build()/mount(): publish each complete pair into the running scene as it loads.
	task.spawn(function()
		nucleus = pair(scene, "Nucleus", "Nucleus", rgb(175, 228, 255), 0, 3.4, .35)
		coma = pair(scene, "Coma", "Coma", rgb(90, 215, 255), .5, 2.3, .75)
		for i = 1, TAIL_COUNT do
			local u = (i - 1) / (TAIL_COUNT - 1)
			tails[i] = pair(scene, "Tail" .. i, "Tail", TAIL_ICE:Lerp(INDIGO, u), .05 + .45 * u, 2.3, .6)
		end
		for i = 1, 3 do
			blades[i] = pair(scene, "StreamingBlade" .. i, "Blade", ICE, .5, 1.8, .5)
		end
	end)
	local poses: { CFrame } = table.create(TAIL_COUNT, CFrame.identity)
	local scales: { Vector3 } = table.create(TAIL_COUNT, Vector3.one)
	local tailUps: { Vector3 } = table.create(TAIL_COUNT, UP)
	local points: { Vector3 } = table.create(HISTORY_COUNT, Vector3.zero)
	local distances: { number } = table.create(HISTORY_COUNT, 0)
	local glows: { { first: Attachment, last: Attachment, beam: Beam } } = {}
	for i = 1, TAIL_COUNT do
		local first = AuraKit.pin(scene.body, "PlumeRoot" .. i, Vector3.zero)
		local last = AuraKit.pin(scene.body, "PlumeTip" .. i, Vector3.zero)
		local beam = AuraKit.beam(scene.body, first, last,
			ColorSequence.new(TAIL_ICE:Lerp(INDIGO, (i - 1) / (TAIL_COUNT - 1))), 1, 0, NumberSequence.new(.5, .9))
		beam.Name, beam.Texture = "SoftIcePlume", Textures.BeamFeather
		beam.TextureMode, beam.TextureLength, beam.TextureSpeed = Enum.TextureMode.Stretch, 1, 0
		beam.LightEmission, beam.Brightness, beam.Enabled = .6, 1.2, false
		glows[i] = { first = first, last = last, beam = beam }
	end
	local count = 1
	local function history(distance: number): Vector3
		for i = 2, count do
			if distances[i] >= distance then
				local span = distances[i] - distances[i - 1]
				return points[i - 1]:Lerp(points[i], (distance - distances[i - 1]) / math.max(.0001, span))
			end
		end
		return points[count]
	end
	local head, headUp = CFrame.identity, UP
	local nextPose, lastPose, lastLod = 0, 0, -1
	local source = AuraKit.pin(scene.body, "NoseSnow", Vector3.zero)
	local snow = AuraKit.pin(scene.body, "WakeSnow", Vector3.zero)
	local mist = AuraKit.pin(scene.body, "WakeMist", Vector3.zero)
	local flare = AuraKit.image(scene.body, "PerihelionHeart", Textures.LibStar11, Vector2.one, LINE)
	-- The one layer that still reads when the ice is a few pixels wide: a star on the nucleus, at every quality level.
	local star = AuraKit.image(scene.body, "CometStar", Textures.StarPoint, Vector2.one, CORE)
	table.insert(scene.layers, function(frame)
		local t, age, lod = m.time, m.age, frame.lod
		local gesture = envelope(t % 30 - 4, .85, 1.7, 3.6)
		local nod = envelope(t % 30 - 17, .7, 1.15, 2.8)
		-- Stretch over 0.4 s before the dive, hold twice the idle length, then soften after contact.
		local stretch = 1 + ramp(age, TURN - .4, TURN) * (1 - ramp(age, IMPACT, IMPACT + .65)) * m.activity
		if frame.time >= nextPose or lod ~= lastLod then
			nextPose = frame.time + (if lod == 2 then 1 / 12 elseif lod == 1 then 1 / 24 else 0)
			local blend = if lastLod < 0 then 1 else 1 - math.exp(-(frame.time - lastPose) * 8)
			lastPose = frame.time
			local p, v = flight(m, t), velocity(m, t)
			local coil = envelope(age, .6, 1.25, IMPACT)
			head, headUp = aim(p, -v, -.16 - .1 * math.cos(anomaly(t))
				+ .07 * math.sin(t * TAU / 6.8) - .22 * gesture + .16 * nod - .24 * coil, headUp, blend)
			points[1], distances[1], count = p, 0, 1
			-- Shared arc-length lookup: no per-link Newton solvers, no per-frame table allocation.
			local reach = TAIL_ROOT.X + TAIL_SPAN * FIGURE_SIZE * stretch
			for i = 2, HISTORY_COUNT do
				points[i] = flight(m, t - (i - 1) * .075)
				distances[i] = distances[i - 1] + (points[i] - points[i - 1]).Magnitude
				count = i
				if distances[i] >= reach then
					break
				end
			end
			local distance = TAIL_ROOT.X
			for i = 1, TAIL_COUNT do
				local length = TAIL_LENGTHS[i] * FIGURE_SIZE * stretch
				local a, b = history(distance), history(distance + length)
				local outward = V(a.X, 0, a.Z)
				if outward.Magnitude > .01 then
					outward = outward.Unit
				end
				local pressure = .025 + .04 * ramp(a.Magnitude, 8, 16)
				a += outward * (distance * pressure)
				b += outward * ((distance + length) * pressure)
				-- The small lateral attachment and roll travel late, root to tip.
				a += head.ZVector * TAIL_ROOT.Z
				b += head.ZVector * TAIL_ROOT.Z
				local back = b - a
				if back.Magnitude < .01 then
					back = head.RightVector * length
				end
				poses[i], tailUps[i] = aim(a, back, .09 * math.sin(t * TAU / 6.8 - i * .38)
					+ .12 * envelope(t % 30 - 4 - .13 * i, .85, 1.7, 3.6), tailUps[i], blend)
				scales[i] = V(back.Magnitude, TAIL_WIDTHS[i] * FIGURE_SIZE * 1.15, TAIL_WIDTHS[i] * FIGURE_SIZE * 1.15)
				distance += length * (2 / 3)
			end
		end
		lastLod = lod
		local root = frame.heading * head
		m.head = root
		local far = ramp((frame.camera.Position - root.Position).Magnitude, FAR_FROM, FAR_TO)
		local grown = FIGURE_SIZE * (1 + FAR_GAIN * far)
		local scale = Vector3.one * grown
		local alpha = m.headAlpha * clearance(frame, root * (SHAPES.Nucleus.center * scale),
			(SHAPES.Nucleus.size * scale).Magnitude * .5)
		local shine = envelope(age - .6, .4, .9, 1.8) * m.activity
		dress(nucleus, root, scale, alpha, shine)
		local comaPose, comaScale = root * CFrame.new(COMA_AT * grown), COMA_SCALE * grown
		dress(coma, comaPose, comaScale, m.headAlpha * clearance(frame,
			comaPose * (SHAPES.Coma.center * comaScale), (SHAPES.Coma.size * comaScale).Magnitude * .5), shine)
		for i = 1, TAIL_COUNT do
			local pose = frame.heading * poses[i]
			local centre = pose * (SHAPES.Tail.center * scales[i])
			local radius = (SHAPES.Tail.size * scales[i]).Magnitude * .5
			local opacity = m.wakeAlpha * clearance(frame, centre, radius)
			local tail = tails[i]
			if tail then
				dress(tail, pose, scales[i], opacity)
			end
			local glow = glows[i]
			glow.beam.Enabled = lod < 2 and opacity > .001
			if glow.beam.Enabled then
				glow.first.WorldPosition = pose.Position
				glow.last.WorldPosition = pose * V(scales[i].X, 0, 0)
				glow.beam.Width0 = SHAPES.Tail.size.Y * scales[i].Y * 1.6
				glow.beam.Width1 = if i < TAIL_COUNT then SHAPES.Tail.size.Y * scales[i + 1].Y * 1.6 else .1
				glow.beam.Brightness = (1.2 + .4 * (stretch - 1)) * opacity
			end
		end
		for i, blade in blades do
			local joint, side = 1 + (i - 1) * 2, if i % 2 == 0 then -1 else 1
			local spread = envelope(t % 30 - 4 - .15 * i, .7, 1.4, 3.2)
			local recoil = envelope(t % 30 - 17 - .12 * i, .65, .95, 2.4)
			local pose = frame.heading * poses[joint] * CFrame.new(.5, side * .45, side * .65)
				* CFrame.Angles(.09 * math.sin(t * .81 - i * .55), side * (.14 + .22 * spread - .12 * recoil),
					-math.pi / 2 + .12 * math.sin(t * .93 - i * .4))
			local a = if lod < 2 then m.wakeAlpha * clearance(frame, pose.Position, 1.5) else 0
			dress(blade, pose, Vector3.one * (2 + .18 * i), a)
		end
		source.WorldCFrame = root
		snow.WorldCFrame = frame.heading * poses[1]
		mist.WorldCFrame = frame.heading * poses[3]
		star.Visible = alpha > .001
		if star.Visible then
			-- In front of the coma from this camera: faint up close so the ice shows through, strong from afar.
			local front = root.Position + (frame.camera.Position - root.Position).Unit * (grown * 1.7)
			star.CFrame = CFrame.new(scene.body.CFrame:PointToObjectSpace(front)) * AuraKit.cameraSpace(scene.body, frame)
			star.Size = Vector2.one * grown * (4.6 + .5 * math.sin(t * 1.7) + 1.4 * far + 1.5 * shine)
			star.Transparency = 1 - (.34 + .5 * far + .2 * shine) * alpha
		end
		flare.Visible = lod == 0 and shine > .001
		if flare.Visible then
			flare.CFrame = CFrame.new(scene.body.CFrame:PointToObjectSpace(root.Position)) * AuraKit.cameraSpace(scene.body, frame)
			flare.Size = Vector2.one * (1.6 + 2.5 * shine) * grown / 2.2
			flare.Transparency = 1 - .7 * shine * alpha
		end
	end)
	return source, snow, mist
end

local function groundLayers(scene: AuraKit.Scene, ground: AuraKit.Ground, m: Motion)
	local plate = ground.anchor.Parent :: Part
	local track: Piece? = nil
	local inner: Piece? = nil
	local impact: Piece? = nil
	local shock: Piece? = nil
	local crown: { Pair } = table.create(12)
	task.spawn(function()
		track = make(scene, "FrozenEphemeris", SHAPES.Crater, ICE, 1 - .17 * 2 / 3, nil, 1, false)
		inner = make(scene, "InnerEphemeris", SHAPES.Crater, ICE, 1 - .09 * 2 / 3, nil, 1, false)
		impact = make(scene, "ImpactCrater", SHAPES.Crater, ICE, 1 - .72 * 2 / 3, nil, 1, false)
		shock = make(scene, "ShockRing", SHAPES.Crater, ICE, 1 - .40 * 2 / 3, nil, 1, false)
		for i = 1, 12 do
			crown[i] = pair(scene, "ImpactBlade" .. i, "Blade", ICE, .12, 1.8)
		end
	end)
	local windPart = AuraKit.carrier(scene.container, "StellarWind")
	local wind = AuraKit.additiveCard(windPart, "StellarWind", Textures.LibSwirl17, Vector2.one * 16, INDIGO, CFrame.identity)
	wind.Transparency = NumberSequence.new(.87)
	table.insert(scene.layers, function(frame)
		local t, age, lod = m.time, m.age, frame.lod
		local floor = plate.CFrame * FLAT
		local visible = if ground.visible then 1 else 0
		lay(track, floor * CFrame.Angles(0, .18 + .035 * math.sin(t * .24), 0), V(10, 1, 10), visible)
		lay(inner, floor * CFrame.new(0, .025, 0) * CFrame.Angles(0, -.32 + .07 * math.sin(t * .19), 0), V(6.5, 1, 6.5), visible)
		wind.Enabled = ground.visible and lod < 2
		if wind.Enabled then
			windPart.CFrame = plate.CFrame * CFrame.new(0, 0, -.06)
				* CFrame.Angles(0, 0, -.08 * t + .12 * math.sin(t * .3))
			wind.Brightness = (.36 + .08 * math.sin(t * .6)) * 2 / 3
		end
		local hitAge = age - IMPACT
		local active = if lod == 0 then m.activity else 0
		local open = envelope(hitAge, .5, 2.9, 4.3) * active
		local wave = envelope(hitAge, .4, .6, 1.6) * active
		local radius = 3 + 7 * ramp(hitAge, 0, .6)
		lay(impact, m.floor, V(radius, 1, radius), open)
		local spread = 3 + 12 * ramp(hitAge, 0, 1.6)
		lay(shock, m.floor * CFrame.new(0, .10, 0), V(spread, 1, spread), wave)
		for i, blade in crown do
			local cue = age - (IMPACT + .1) - ((i - 1) % 4) * .035
			-- Full height by 3.105 s, hold through 5.3 (one second longer), sink through 6.3.
			local rise = ramp(cue, 0, .5)
			local sink = ramp(age, 5.3, 6.3)
			local a = (i - 1) * TAU / 12
			local yaw = a + (if i % 2 == 0 then math.pi else 0)
			local lean = .08 * envelope(cue, .5, 2.25, 3.7)
			local size = 6.3 + .3 * math.sin(i * 2.1)
			local pose = m.floor * CFrame.new(7.2 * math.cos(a), -size * sink, 7.2 * math.sin(a))
				* CFrame.Angles(0, yaw, 0) * CFrame.Angles(lean, 0, .035 * math.sin(cue * 1.4 + i) * rise)
			local alpha = ramp(rise, 0, .6) * (1 - sink) * active
			local centre = pose * V(0, size * rise * .5, 0)
			local view = clearance(frame, centre, size * .6)
			alpha *= view
			local foreground = (centre - frame.heading.Position):Dot(frame.heading.LookVector) > 0 or view < 1
			dress(blade, pose, V(size, math.max(.001, size * rise), size), alpha, nil, if foreground then .5 else nil)
		end
	end)
end

local function companions(scene: AuraKit.Scene, m: Motion)
	local shards: { Pair } = table.create(6)
	local shed: { Pair } = table.create(6)
	local little: Pair = {}
	local littleComa: Pair = {}
	local littleTail: Pair = {}
	task.spawn(function()
		for i = 1, 6 do
			shards[i] = pair(scene, "MoonShard" .. i, "Shard", ICE, .16, 2.0)
		end
		for i = 1, 6 do
			shed[i] = pair(scene, "ShedIce" .. i, "Shard", ICE, .2, 1.8)
		end
		little = pair(scene, "LittleComet", "Nucleus", CORE, .16, 2.2)
		littleComa = pair(scene, "LittleComa", "Coma", TEAL, .45, 1.7)
		littleTail = pair(scene, "LittleTail", "Tail", TAIL_ICE, .55, 1.8)
	end)
	local glints: { ImageHandleAdornment } = {}
	for i = 1, 6 do
		glints[i] = AuraKit.image(scene.body, "ShardGlint", Textures.LibStar11, Vector2.one * .55, LINE)
	end
	local lastLod = -1
	table.insert(scene.layers, function(frame)
		local t, age, lod = m.time, m.age, frame.lod
		if lod == 2 and lastLod == 2 then
			return
		end
		lastLod = lod
		local facing = AuraKit.cameraSpace(scene.body, frame)
		for i = 1, 6 do
			local a = i * TAU / 6 - t * .16 + .09 * math.sin(t * .41 + i)
			local r = 6.7 + 1.3 * math.sin(i * 2.1) + .25 * math.sin(t * .6 + i)
			local p = V(r * math.cos(a), -.9 + (i % 4) * 1.65 + .45 * math.sin(t * .63 - i), r * math.sin(a) - 1.2)
			local pose = frame.heading * CFrame.new(p)
				* CFrame.Angles(.32 * math.sin(t * .19 + i), .6 * math.sin(t * .155 + i * .7), a + .45 * math.sin(t * .24 + i))
			local show = lod == 0 or (lod == 1 and i % 2 == 0)
			local alpha = if show then clearance(frame, pose.Position, (SHAPES.Shard.size * 2.4).Magnitude * .5) else 0
			local shard = shards[i]
			if shard then
				dress(shard, pose, Vector3.one * 2.4, alpha)
			end
			glints[i].Visible = show
			if show then
				local tip = pose * V(0, 1.2, 0)
				glints[i].CFrame = CFrame.new(scene.body.CFrame:PointToObjectSpace(tip)) * facing
				glints[i].Transparency = 1 - alpha * (.22 + .36 * (.5 + .5 * math.sin(t * .92 + i * 1.7)))
			end
		end
		for i, shard in shed do
			local life = (t + i * .65) % 3.9
			local birth = t - life
			local p = flight(m, birth - .85 - .08 * (i % 3))
			local outward = V(p.X, .5, p.Z).Unit
			p += outward * (life * .95) + V(.25 * math.sin(i * 2.1) * life, -.22 * life ^ 2, 0)
			local alpha = envelope(life, .45, 1.7, 3.9)
			if age >= 0 then
				alpha *= 1 - ramp(age, 1.9, IMPACT)
				if age >= IMPACT and age < RETURN then
					local a = i * TAU / 6
					local spread = 1 + 5.8 * ramp(age, IMPACT, IMPACT + .65)
					local thrown = m.landing + V(math.cos(a) * spread,
						.5 + 3.8 * math.sin(math.pi * ramp(age, IMPACT, REFORM)), math.sin(a) * spread)
					p = thrown:Lerp(frame.heading:PointToObjectSpace(m.head.Position), ramp(age, REFORM, RETURN))
					alpha = envelope(age - IMPACT, .45, REFORM - IMPACT, RETURN - IMPACT)
				elseif age >= RETURN then
					alpha = envelope(life, .45, 1.7, 3.9) * ramp(age, RETURN, FINISH)
				end
			end
			local pose = frame.heading * CFrame.new(p) * CFrame.Angles(
				.24 * t + .12 * math.sin(t * .7 + i) + i,
				.31 * t + .4 * math.sin(t * .4 + i), .20 * t + .16 * math.sin(t * .51 + i) + i * .8)
			local show = lod == 0 or (lod == 1 and i % 2 == 0)
			dress(shard, pose, Vector3.one * 1.8, if show then alpha * clearance(frame, pose.Position, 1) else 0)
		end
		local a = 1.3 - t * .39 - .12 * math.sin(t * .46)
		local p = V(6 * math.sin(a), -.3 + .7 * math.cos(a), -1.7 - 6 * math.cos(a))
		-- +X is aft: the little comet also flies nose-first, counter to the mother.
		local back = V(math.cos(a), -.7 / 6 * math.sin(a), math.sin(a))
		local pose = frame.heading * aim(p, back, .15 * math.sin(t * .71), nil, 1)
		local alpha = if lod < 2 then clearance(frame, pose.Position, 1.5) else 0
		dress(little, pose, Vector3.one * .42, alpha)
		dress(littleComa, pose * CFrame.new(COMA_AT * .42), COMA_SCALE * .42, alpha)
		dress(littleTail, pose * CFrame.new(.5, 0, 0), V(3, 1.6, 1.6), alpha)
	end)
end

local STAR_FADE = NumberSequence.new({
	NumberSequenceKeypoint.new(0, 1), NumberSequenceKeypoint.new(.26, .32),
	NumberSequenceKeypoint.new(.65, .65), NumberSequenceKeypoint.new(1, 1),
})
local SNOW: AuraKit.ParticleSpec = {
	texture = Textures.LibOtherFlip88, color = ColorSequence.new(LINE, ICE), rate = 12, size = .78,
	life = NumberRange.new(1.4, 2.1), speed = NumberRange.new(.6, 1.8), spread = Vector2.new(45, 45),
	brightness = .8, drag = .45, acceleration = V(0, -.7, 0), lightEmission = 1, fade = STAR_FADE,
	flipbook = { layout = Enum.ParticleFlipbookLayout.Grid4x4, mode = Enum.ParticleFlipbookMode.Loop, framerate = NumberRange.new(2, 2.8), randomStart = true },
}
local DUST: AuraKit.ParticleSpec = {
	texture = Textures.LibStar22, color = ColorSequence.new(LINE, INDIGO), rate = 7, size = .48,
	life = NumberRange.new(1.5, 2), speed = NumberRange.new(.3, 1), spread = Vector2.new(30, 30),
	brightness = .8, drag = .5, acceleration = V(0, .25, 0), lightEmission = 1, fade = STAR_FADE,
	flipbook = { layout = Enum.ParticleFlipbookLayout.Grid8x8, mode = Enum.ParticleFlipbookMode.Loop, framerate = NumberRange.new(2, 3), randomStart = true },
}
local MIST: AuraKit.ParticleSpec = {
	texture = Textures.LibSmokeFlip9, color = ColorSequence.new(ICE, INDIGO), rate = 5, size = 2.8,
	life = NumberRange.new(1.2, 1.8), speed = NumberRange.new(.4, 1.2), spread = Vector2.new(20, 20),
	brightness = .5, fullOnly = true, drag = .4, acceleration = V(0, -.35, 0), lightEmission = .55,
	fade = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1), NumberSequenceKeypoint.new(.3, .84),
		NumberSequenceKeypoint.new(.65, .91), NumberSequenceKeypoint.new(1, 1),
	}),
	flipbook = { layout = Enum.ParticleFlipbookLayout.Grid4x4, mode = Enum.ParticleFlipbookMode.Loop, framerate = NumberRange.new(2, 2.6), randomStart = true },
}
local IMPACT_SNOW: AuraKit.ParticleSpec = {
	texture = Textures.LibOtherFlip88, color = ColorSequence.new(LINE, TEAL), rate = 0, size = .95,
	life = NumberRange.new(1.35, 2), speed = NumberRange.new(8, 13), spread = Vector2.new(65, 65),
	brightness = .8, drag = .35, acceleration = V(0, -8, 0), lightEmission = 1, fade = STAR_FADE,
	flipbook = { layout = Enum.ParticleFlipbookLayout.Grid4x4, mode = Enum.ParticleFlipbookMode.Loop, framerate = NumberRange.new(2, 2.8), randomStart = true },
}

local function particles(
	scene: AuraKit.Scene, ground: AuraKit.Ground, m: Motion, source: Attachment, snow: Attachment, mist: Attachment
)
	local function flying(): boolean
		return m.headAlpha > .7 and (m.age < 0 or m.age < IMPACT or m.age >= RETURN)
	end
	AuraKit.sparkles(scene, source, DUST, flying)
	AuraKit.sparkles(scene, snow, SNOW, flying)
	AuraKit.sparkles(scene, mist, MIST, flying)
	local foot = AuraKit.pin(ground.anchor.Parent :: Part, "StellarDust", Vector3.zero)
	foot.CFrame = FLAT
	AuraKit.sparkles(scene, foot, DUST, function()
		return ground.visible
	end)
	local impactPart = AuraKit.carrier(scene.container, "ImpactSnow")
	local impact = AuraKit.pin(impactPart, "IceEruption", Vector3.zero)
	local cue: AuraKit.Signature = { age = -1 }
	table.insert(scene.layers, function()
		cue.age = m.age
		if m.age >= 0 then
			impactPart.CFrame = m.floor
		end
	end)
	AuraKit.burst(scene, impact, IMPACT_SNOW, cue, IMPACT, 32)
	AuraKit.burst(scene, impact, IMPACT_SNOW, cue, IMPACT + .5, 16)
end

local function orbitTrack(scene: AuraKit.Scene)
	local pins: { Attachment } = {}
	local arcs: { Beam } = {}
	local handles: { number } = {}
	local poses: { CFrame } = {}
	for i = 1, 4 do
		local a = (i - 1) * TAU / 4
		local tangent = ORBIT_BASIS:VectorToWorldSpace(V(ORBIT_AXES.X * math.cos(a),
			-ORBIT_AXES.Y * math.sin(a) + ORBIT_ROLL * math.cos(a), ORBIT_AXES.Z * math.sin(a)))
		local x = tangent.Unit
		poses[i] = CFrame.fromMatrix(ellipse(a), x, (UP - x * x.Y).Unit)
		handles[i] = tangent.Magnitude * .55228475
		pins[i] = AuraKit.pin(scene.body, "OrbitKnot", Vector3.zero)
	end
	for i = 1, 4 do
		local beam = AuraKit.beam(scene.body, pins[i], pins[i % 4 + 1], ColorSequence.new(TEAL), .14, .14, NumberSequence.new(.94))
		beam.Name, beam.Segments, beam.LightEmission = "CometEphemeris", 24, 1
		beam.CurveSize0, beam.CurveSize1 = handles[i], handles[i % 4 + 1]
		arcs[i] = beam
	end
	table.insert(scene.layers, function(frame)
		local basis = scene.body.CFrame:ToObjectSpace(frame.heading)
		for i, pin in pins do
			arcs[i].Enabled = frame.lod < 2
			if arcs[i].Enabled then
				pin.CFrame = basis * poses[i]
			end
		end
	end)
end

local function build(character: Model, ctx: AuraKit.Context): AuraKit.Handle
	local scene = AuraKit.new(ID)
	local ground = AuraKit.ground(scene, character, 15)
	local event = AuraKit.signature(scene, NumberRange.new(13, 16), FINISH)
	local motion = timeline(scene, ground, event)
	local source, snow, mist = comet(scene, motion)
	groundLayers(scene, ground, motion)
	orbitTrack(scene)
	companions(scene, motion)
	particles(scene, ground, motion, source, snow, mist)
	return AuraKit.mount(scene, character, ctx)
end

return { Id = ID, Name = "Sillage de la Grande Comète", Tier = 6, build = build }
