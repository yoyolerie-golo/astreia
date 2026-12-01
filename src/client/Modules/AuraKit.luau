--!strict
local AssetService = game:GetService("AssetService")
local RunService = game:GetService("RunService")
local Settings = require(script.Parent.Settings)

local AuraKit = {}
local TAU = 2 * math.pi

export type Handle = { Destroy: () -> () }
export type Context = { root: BasePart, isLocal: boolean }
export type Frame = {
	time: number,
	calm: boolean,
	lod: number, -- 0 full, 1 reduced, 2 silhouette
	camera: CFrame,
	heading: CFrame, -- smoothed horizontal character heading, at the root position
}

type Update = (dt: number, now: number, camera: CFrame?, calm: boolean) -> ()
local updates: { [Update]: Handle } = {}
local connection: RBXScriptConnection? = nil

local function step(dt: number)
	local now = os.clock()
	local camera = workspace.CurrentCamera
	local cameraFrame = if camera then camera.CFrame else nil
	local calm = Settings.reducedMotion()
	for update, handle in updates do
		-- A broken show must not prevent other players' effects from updating.
		local ok, err = pcall(update, dt, now, cameraFrame, calm)
		if not ok then
			warn("[ASTREIA.Auras] " .. tostring(err))
			handle.Destroy()
		end
	end
end

function AuraKit.track(update: Update, cleanup: () -> ()): Handle
	local handle: Handle = {
		Destroy = function()
			if not updates[update] then
				return
			end
			updates[update] = nil
			if connection and next(updates) == nil then
				connection:Disconnect()
				connection = nil
			end
			cleanup()
		end,
	}
	updates[update] = handle
	if not connection then
		connection = RunService.RenderStepped:Connect(step)
	end
	return handle
end

export type Scene = {
	container: Folder,
	body: Part,
	layers: { (Frame) -> () }, -- ordered: an animation layer can feed positions to later layers
}

function AuraKit.carrier(parent: Instance, name: string): Part
	local part = Instance.new("Part")
	part.Name = name
	part.Size = Vector3.one
	part.Transparency = 1
	part.Anchored = true
	part.CanCollide = false
	part.CanTouch = false
	part.CanQuery = false
	part.CastShadow = false
	part.Parent = parent
	return part
end

-- Compose layers off-world, then mount once. Destroy owns the entire hierarchy.
function AuraKit.new(id: string): Scene
	local container = Instance.new("Folder")
	container.Name = "AstreiaAura_" .. id
	return { container = container, body = AuraKit.carrier(container, "Body"), layers = {} }
end

function AuraKit.mount(scene: Scene, character: Model, ctx: Context): Handle
	local root = ctx.root
	local frame: Frame = { time = 0, calm = false, lod = 0, camera = CFrame.identity, heading = CFrame.identity }
	local heading: CFrame? = nil
	return AuraKit.track(function(dt, _, camera, calm)
		local position = root.Position
		frame.time += dt
		frame.calm = calm
		frame.camera = camera or (root.CFrame * CFrame.new(0, 4, 16))
		local delta = position - frame.camera.Position
		local distance2 = delta:Dot(delta)
		frame.lod = if ctx.isLocal or not camera or distance2 <= 60 ^ 2 then 0 elseif distance2 <= 160 ^ 2 then 1 else 2
		local look = root.CFrame.LookVector
		local flat = Vector3.new(look.X, 0, look.Z)
		local facing = heading or CFrame.identity
		if flat:Dot(flat) > 0.0001 then
			local target = CFrame.lookAlong(Vector3.zero, flat)
			facing = if heading then facing:Lerp(target, 1 - math.exp(-dt * 6)) else target
		end
		heading = facing
		frame.heading = facing + position
		scene.body.CFrame = CFrame.new(position)
		for _, layer in scene.layers do
			layer(frame)
		end
		if not scene.container.Parent then
			scene.container.Parent = character
		end
	end, function()
		scene.container:Destroy()
	end)
end

function AuraKit.pin(parent: BasePart, name: string, position: Vector3): Attachment
	local pin = Instance.new("Attachment")
	pin.Name = name
	pin.Position = position
	pin.Parent = parent
	return pin
end

function AuraKit.image(part: BasePart, name: string, texture: string, size: Vector2, color: Color3): ImageHandleAdornment
	local image = Instance.new("ImageHandleAdornment")
	image.Name = name
	image.Adornee = part
	image.Image = texture
	image.Size = size
	image.Color3 = color
	image.AlwaysOnTop = false
	image.Visible = false
	image.Parent = part
	return image
end

function AuraKit.doubleCard(
	part: BasePart, name: string, texture: string, size: Vector2, color: Color3, depth: number
): { ImageHandleAdornment }
	local front = AuraKit.image(part, name, texture, size, color)
	front.CFrame = CFrame.new(0, 0, -depth)
	local back = AuraKit.image(part, name, texture, size, color)
	back.CFrame = CFrame.new(0, 0, depth) * CFrame.Angles(0, math.pi, 0)
	return { front, back }
end

export type MeshSpec = { id: string, scale: Vector3, color: Color3, texture: string?, gain: number? }
export type MeshLayer = { part: Part, mesh: SpecialMesh }

function AuraKit.mesh(scene: Scene, name: string, spec: MeshSpec): MeshLayer?
	if spec.id == "" then
		return nil
	end
	local part = AuraKit.carrier(scene.container, name)
	local mesh = Instance.new("SpecialMesh")
	mesh.MeshType = Enum.MeshType.FileMesh
	mesh.MeshId = spec.id
	mesh.Scale = spec.scale
	local texture = spec.texture
	if texture and texture ~= "" then
		part.Material = Enum.Material.ForceField
		mesh.TextureId = texture
		mesh.VertexColor = Vector3.new(spec.color.R, spec.color.G, spec.color.B) * (spec.gain or 1)
	else
		part.Material = Enum.Material.Neon
		part.Color = spec.color
	end
	mesh.Parent = part
	return { part = part, mesh = mesh }
end

-- A sculpted piece as a real MeshPart. `size` scales the native mesh (default 1). With `map` the piece is painted and
-- self-lit: a SurfaceAppearance whose emissive mask is the map, the only textured surface that glows in this dark
-- scene (measured in game: `glow` 1 reads as a lit membrane, 6 burns to white; `color` tints it). Without `map` it is
-- plain Neon, for inlays. The part sits on the centre of the mesh's bounding box: to hinge a piece, set
-- part.CFrame = hinge * CFrame.new((centre - pivot) * size). Fade with part.Transparency; paint.EmissiveStrength and
-- paint.EmissiveTint may be written every frame. The first piece of each mesh yields while the mesh loads.
export type SculptSpec = { id: string, color: Color3, size: number?, map: string?, glow: number?, transparency: number? }
export type SculptLayer = { part: MeshPart, paint: SurfaceAppearance? }

local sculpted: { [string]: MeshPart } = {}

function AuraKit.sculpt(scene: Scene, name: string, spec: SculptSpec): SculptLayer?
	if spec.id == "" then
		return nil
	end
	local template = sculpted[spec.id]
	if not template then
		local ok, made = pcall(function()
			return AssetService:CreateMeshPartAsync(Content.fromUri(spec.id))
		end)
		if not ok then
			warn("AuraKit.sculpt: mesh did not load", name, made)
			return nil
		end
		template = made :: MeshPart
		template.Anchored, template.CanCollide, template.CanTouch, template.CanQuery = true, false, false, false
		template.CastShadow, template.Massless = false, true
		sculpted[spec.id] = template
	end
	local part = template:Clone()
	part.Name = name
	part.Size = part.MeshSize * (spec.size or 1)
	part.Color = spec.color
	part.Transparency = spec.transparency or 0
	local paint: SurfaceAppearance? = nil
	local map = spec.map
	if map and map ~= "" then
		part.Material = Enum.Material.SmoothPlastic
		local surface = Instance.new("SurfaceAppearance")
		surface.ColorMap = map
		surface.Color = spec.color
		surface.AlphaMode = Enum.AlphaMode.Transparency
		surface.EmissiveMaskContent = Content.fromUri(map)
		surface.EmissiveStrength = spec.glow or 1
		surface.EmissiveTint = spec.color
		surface.Parent = part
		paint = surface
	else
		part.Material = Enum.Material.Neon
	end
	part.Parent = scene.container
	return { part = part, paint = paint }
end

function AuraKit.beam(
	parent: BasePart, a: Attachment, b: Attachment, color: ColorSequence, width0: number, width1: number,
	transparency: NumberSequence
): Beam
	local beam = Instance.new("Beam")
	beam.Attachment0 = a
	beam.Attachment1 = b
	beam.FaceCamera = true
	beam.LightEmission = 0.55
	beam.LightInfluence = 0
	beam.Color = color
	beam.Transparency = transparency
	beam.Width0 = width0
	beam.Width1 = width1
	beam.Segments = 1
	beam.Parent = parent
	return beam
end

local function feather(beam: Beam, texture: string)
	beam.Texture = texture
	beam.TextureMode = Enum.TextureMode.Stretch
	beam.TextureLength = 1
	beam.TextureSpeed = 0
end

-- A fixed plane for textures with black backgrounds, which need additive blending.
function AuraKit.additiveCard(
	part: Part, name: string, texture: string, size: Vector2, color: Color3, pose: CFrame
): Beam
	local edge = Vector3.xAxis * size.X * 0.5
	local a = AuraKit.pin(part, name .. "Left", Vector3.zero)
	local b = AuraKit.pin(part, name .. "Right", Vector3.zero)
	a.CFrame, b.CFrame = pose * CFrame.new(-edge), pose * CFrame.new(edge)
	local plane = AuraKit.beam(part, a, b, ColorSequence.new(color), size.Y, size.Y, NumberSequence.new(0))
	plane.Name = name
	plane.FaceCamera = false
	plane.LightEmission = 1
	plane.Enabled = false
	feather(plane, texture)
	return plane
end

-- ImageHandleAdornments are single-sided: they only draw when their LookVector points at the camera.
local function cameraSpace(part: BasePart, frame: Frame): CFrame
	return part.CFrame:ToObjectSpace(frame.camera).Rotation * CFrame.Angles(0, math.pi, 0)
end

-- Y of the card points toward the streak's head. Its texture has the head at the top.
local function streakCard(position: Vector3, direction: Vector3, facing: CFrame): CFrame
	local screen = facing:VectorToObjectSpace(direction)
	local roll = if screen.X * screen.X + screen.Y * screen.Y > 0.0001 then math.atan2(-screen.X, screen.Y) else 0
	return CFrame.new(position) * facing * CFrame.Angles(0, 0, roll)
end
AuraKit.cameraSpace = cameraSpace
AuraKit.streakCard = streakCard

local function smooth(u: number): number
	local x = math.clamp(u, 0, 1)
	return x * x * (3 - 2 * x)
end

function AuraKit.envelope(age: number, attack: number, hold: number, finish: number): number
	return smooth(age / attack) * smooth((finish - age) / (finish - hold))
end

function AuraKit.ramp(age: number, from: number, to: number): number
	return smooth((age - from) / (to - from))
end

export type Signature = { age: number }

function AuraKit.signature(scene: Scene, interval: NumberRange, duration: number): Signature
	local event: Signature = { age = -1 }
	local random = Random.new()
	local nextAt = random:NextNumber(interval.Min, interval.Max)
	local started = -math.huge
	table.insert(scene.layers, function(frame)
		local eligible = not frame.calm and frame.lod == 0
		if not eligible then
			started = -math.huge
		end
		if frame.time >= nextAt then
			if eligible then
				started = frame.time
			end
			nextAt = frame.time + random:NextNumber(interval.Min, interval.Max)
		end
		local age = frame.time - started
		event.age = if age < duration then age else -1
	end)
	return event
end

export type ParticleSpec = {
	texture: string,
	color: ColorSequence,
	rate: number,
	size: number,
	life: NumberRange,
	speed: NumberRange,
	spread: Vector2,
	brightness: number,
	fullOnly: boolean?,
	locked: boolean?,
	direction: Enum.NormalId?,
	drag: number?,
	acceleration: Vector3?,
	lightEmission: number?,
	fade: NumberSequence?,
	flipbook: { layout: Enum.ParticleFlipbookLayout, mode: Enum.ParticleFlipbookMode, framerate: NumberRange, randomStart: boolean? }?,
}

local MOTE_FADE = NumberSequence.new({
	NumberSequenceKeypoint.new(0, 1),
	NumberSequenceKeypoint.new(0.27, 0.12),
	NumberSequenceKeypoint.new(0.58, 0.30),
	NumberSequenceKeypoint.new(1, 1),
})

local function emitter(anchor: Attachment, spec: ParticleSpec): ParticleEmitter
	local particles = Instance.new("ParticleEmitter")
	particles.Name = "Sparkles"
	particles.Texture = spec.texture
	particles.Color = spec.color
	particles.Lifetime = spec.life
	particles.Speed = spec.speed
	particles.SpreadAngle = spec.spread
	particles.Brightness = spec.brightness
	particles.LockedToPart = spec.locked == true
	particles.EmissionDirection = spec.direction or Enum.NormalId.Top
	particles.Drag = spec.drag or 0.9
	particles.Acceleration = spec.acceleration or Vector3.new(0, 0.5, 0)
	particles.LightEmission = spec.lightEmission or 0.62
	particles.LightInfluence = 0
	particles.Rotation = NumberRange.new(-22, 22)
	particles.RotSpeed = NumberRange.new(-12, 12)
	particles.Transparency = spec.fade or MOTE_FADE
	local flipbook = spec.flipbook
	if flipbook then
		particles.FlipbookLayout = flipbook.layout
		particles.FlipbookMode = flipbook.mode
		particles.FlipbookFramerate = flipbook.framerate
		particles.FlipbookStartRandom = flipbook.randomStart == true
	end
	particles.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.42 * spec.size, 0.22 * spec.size),
		NumberSequenceKeypoint.new(0.34, spec.size, 0.36 * spec.size),
		NumberSequenceKeypoint.new(1, 0.3 * spec.size),
	})
	particles.Rate = 0
	particles.Enabled = false
	particles.Parent = anchor
	return particles
end

function AuraKit.sparkles(scene: Scene, anchor: Attachment, spec: ParticleSpec, active: (() -> boolean)?)
	if spec.texture == "" then
		return
	end
	local particles = emitter(anchor, spec)
	table.insert(scene.layers, function(frame)
		local rate = 0
		if not frame.calm and frame.lod < 2 and (frame.lod == 0 or not spec.fullOnly) and (not active or active()) then
			rate = if frame.lod == 0 then spec.rate else spec.rate * 0.5
		end
		if rate ~= particles.Rate then
			particles.Rate = rate
			particles.Enabled = rate > 0
			if rate == 0 then
				particles:Clear()
			end
		end
	end)
end

function AuraKit.burst(
	scene: Scene, anchor: Attachment, spec: ParticleSpec, event: Signature, at: number, count: number
)
	if spec.texture == "" then
		return
	end
	local particles = emitter(anchor, spec)
	local lastAge = -1
	local wasFull = false
	table.insert(scene.layers, function(frame)
		local full = frame.lod == 0 and not frame.calm
		if full and event.age >= at and lastAge < at then
			particles:Emit(count)
		elseif wasFull and not full then
			particles:Clear()
		end
		wasFull = full
		lastAge = event.age
	end)
end

function AuraKit.strideSparks(
	scene: Scene, anchor: Attachment, spec: ParticleSpec, period: number, phase: number, count: number
)
	if spec.texture == "" then
		return
	end
	local particles = emitter(anchor, spec)
	local last = math.floor(phase)
	local wasFull = false
	table.insert(scene.layers, function(frame)
		local stride = math.floor(frame.time / period + phase)
		local full = frame.lod == 0 and not frame.calm
		if full and wasFull and stride > last then
			particles:Emit(count)
		elseif wasFull and not full then
			particles:Clear()
		end
		last = stride
		wasFull = full
	end)
end

export type SigilLayer = { texture: string, diameter: number, color: Color3, speed: number, opacity: number }
export type SigilFX = {
	glow: string, glowColor: Color3, curtain: string, radius: number, color: Color3, echo: SigilLayer, event: Signature,
}
export type Ground = { anchor: Attachment, visible: boolean }

function AuraKit.ground(scene: Scene, character: Model, reach: number): Ground
	local plate = AuraKit.carrier(scene.container, "Sigil")
	local ground: Ground = { anchor = AuraKit.pin(plate, "LightwellFoot", Vector3.zero), visible = false }
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { character }
	params.IgnoreWater = true
	params.RespectCanCollide = true
	local hit: RaycastResult? = nil
	local sampledFrom: Vector3? = nil
	local nextCast = 0
	local downward = Vector3.new(0, -reach, 0)
	table.insert(scene.layers, function(frame)
		local origin = frame.heading.Position + Vector3.new(0, 0.5, 0)
		local previous = sampledFrom
		if frame.time >= nextCast or not previous or (origin - previous).Magnitude >= 1.5 then
			hit = workspace:Raycast(origin, downward, params)
			sampledFrom = origin
			nextCast = frame.time + (if frame.lod == 2 then 0.15 else 0.055)
		end
		local floor = hit
		local visible = false
		if floor and floor.Normal.Y >= 0.4 then
			local normal = floor.Normal
			-- Follow horizontal motion between samples using the last measured floor plane.
			local distance = (origin - floor.Position):Dot(normal) / normal.Y
			visible = distance >= 0 and distance <= reach
			if visible then
				plate.CFrame = CFrame.lookAlong(origin - Vector3.yAxis * distance + normal * 0.085, normal, Vector3.zAxis)
			end
		end
		ground.visible = visible
	end)
	return ground
end

function AuraKit.sigil(scene: Scene, character: Model, reach: number, layers: { SigilLayer }, fx: SigilFX): Ground
	local ground = AuraKit.ground(scene, character, reach)
	local plate = ground.anchor.Parent :: Part
	local marks: { { image: ImageHandleAdornment, layer: SigilLayer } } = {}
	for _, layer in layers do
		if layer.texture ~= "" then
			table.insert(marks, {
				image = AuraKit.image(plate, "Seal", layer.texture, Vector2.one * layer.diameter, layer.color),
				layer = layer,
			})
		end
	end
	local glow = AuraKit.image(plate, "Underglow", fx.glow, Vector2.one * (fx.radius * 2.45), fx.glowColor)
	local wave = AuraKit.image(plate, "HowlEcho", fx.echo.texture, Vector2.one, fx.echo.color)
	wave.CFrame = CFrame.new(0, 0, -0.08)
	local knots: { Attachment } = {}
	local curtain: { Beam } = {}
	for i = 1, 4 do
		local angle = (i - 1) * TAU / 4
		local x, y = math.cos(angle), math.sin(angle)
		local knot = AuraKit.pin(plate, "CurtainKnot", Vector3.zero)
		knot.CFrame = CFrame.fromMatrix(Vector3.new(x * fx.radius, y * fx.radius, -0.74), Vector3.new(-y, x, 0), -Vector3.zAxis)
		knots[i] = knot
	end
	for i, knot in knots do
		local beam = AuraKit.beam(plate, knot, knots[i % 4 + 1], ColorSequence.new(fx.color), 1.5, 1.5, NumberSequence.new(0.82))
		beam.Name = "SigilCurtain"
		beam.FaceCamera = false
		beam.LightEmission = 0.25
		beam.CurveSize0 = fx.radius * 0.552285
		beam.CurveSize1 = beam.CurveSize0
		beam.Segments = 12
		feather(beam, fx.curtain)
		curtain[i] = beam
	end

	table.insert(scene.layers, function(frame)
		local visible = ground.visible
		local t = if frame.calm then 0 else frame.time
		local breath = 0.5 + 0.5 * math.cos(t * 1.32)
		for i, mark in marks do
			mark.image.Visible = visible
			if visible then
				local layer = mark.layer
				mark.image.CFrame = CFrame.new(0, 0, -0.023 * i) * CFrame.Angles(0, 0, t * layer.speed)
				mark.image.Transparency = 1 - layer.opacity * (0.68 + 0.32 * breath)
			end
		end
		local detailed = visible and frame.lod < 2
		glow.Visible = detailed
		if detailed then
			glow.Transparency = 0.79 - 0.19 * breath
		end
		for _, beam in curtain do
			beam.Enabled = visible and frame.lod == 0
			if beam.Enabled then
				beam.Brightness = 0.60 + 0.28 * breath
			end
		end
		local age = fx.event.age - 0.64
		wave.Visible = visible and age > 0 and age < 1.7
		if wave.Visible then
			wave.Size = Vector2.one * (4 + 18 * smooth(age / 1.7))
			wave.Transparency = 1 - 0.83 * AuraKit.envelope(age, 0.44, 0.72, 1.7)
		end
	end)
	return ground
end

export type HelixSpec = {
	texture: string, color: Color3, core: Color3, phase: number, radius: number, startY: number, endY: number,
	width: number, glitter: ParticleSpec,
}

local SPANS = 3
local SWEEP = TAU * 1.14
local HANDLE_SCALE = (4 / 3) * math.tan(SWEEP / (4 * SPANS)) / SWEEP
local WIDTH = { 0, 1, 0.95, 0 }
local OPACITY = { 0, 0.76, 0.72, 0 }

function AuraKit.helix(scene: Scene, spec: HelixSpec)
	local part = scene.body
	local pins: { Attachment } = {}
	local bodies: { Beam } = {}
	local cores: { Beam } = {}
	local rise = spec.endY - spec.startY
	local taper = -0.54
	local function sample(u: number, radius: number, angle: number): (Vector3, Vector3)
		local theta = angle + u * SWEEP
		local x, z = math.cos(theta), math.sin(theta)
		local r = radius + u * taper
		return Vector3.new(x * r, spec.startY + u * rise, z * r),
			Vector3.new(x * taper - z * r * SWEEP, rise, z * taper + x * r * SWEEP)
	end
	for i = 1, SPANS + 1 do
		pins[i] = AuraKit.pin(part, "SilkKnot", Vector3.zero)
	end
	local glitter = AuraKit.pin(part, "SilkGlitter", Vector3.zero)
	local color = ColorSequence.new(spec.color)
	local hot = ColorSequence.new(spec.core)
	for i = 1, SPANS do
		local w0, w1 = WIDTH[i] * spec.width, WIDTH[i + 1] * spec.width
		-- Ribbons cross in front of the body: keep them translucent so the character stays readable.
		local body = AuraKit.beam(part, pins[i], pins[i + 1], color, w0, w1, NumberSequence.new(1 - OPACITY[i] * 0.55, 1 - OPACITY[i + 1] * 0.55))
		body.Name = "Silk"
		body.LightEmission = 0.21
		body.Brightness = 0.74
		feather(body, spec.texture)
		bodies[i] = body
		local core = AuraKit.beam(part, pins[i], pins[i + 1], hot, w0 * 0.13, w1 * 0.13,
			NumberSequence.new(1 - OPACITY[i] * 0.86, 1 - OPACITY[i + 1] * 0.86))
		core.Name = "SilkCore"
		core.LightEmission = 0.26
		core.Brightness = 0.95
		core.ZOffset = 0.025
		cores[i] = core
	end
	local lastLOD = -1
	local controls: { number } = table.create(SPANS + 1)
	table.insert(scene.layers, function(frame)
		if lastLOD ~= frame.lod then
			lastLOD = frame.lod
			for i, body in bodies do
				body.Enabled = lastLOD < 2
				body.Segments = if lastLOD == 0 then 14 else 8
				cores[i].Enabled = lastLOD == 0
				cores[i].Segments = 14
			end
		end
		if frame.lod == 2 then
			return
		end
		local t = if frame.calm then 0 else frame.time
		local angle = spec.phase + t * 0.38
		local radius = spec.radius + 0.58 * math.sin(t * 1.08 + spec.phase)
		for i, pin in pins do
			local position, derivative = sample((i - 1) / SPANS, radius, angle)
			local tangent = derivative.Unit
			pin.CFrame = CFrame.fromMatrix(position, tangent, (Vector3.yAxis - tangent.Y * tangent).Unit)
			controls[i] = derivative.Magnitude * HANDLE_SCALE
		end
		for i, body in bodies do
			body.CurveSize0, body.CurveSize1 = controls[i], controls[i + 1]
			if frame.lod == 0 then
				cores[i].CurveSize0, cores[i].CurveSize1 = controls[i], controls[i + 1]
			end
		end
		if frame.lod == 0 and not frame.calm then
			glitter.Position = sample(0.5 + 0.39 * math.sin(t * 1.58 + spec.phase), radius, angle)
		end
	end)
	AuraKit.sparkles(scene, glitter, spec.glitter)
end

export type Star = { position: Vector3, size: number?, color: Color3? }
export type Edge = { a: string, b: string, color: Color3, minor: boolean? }
export type Rig = { part: Part, positions: { [string]: Vector3 }, pins: { [string]: Attachment } }
export type ConstellationSpec = {
	star: string,
	feather: string,
	nodes: { [string]: Star },
	edges: { Edge },
	place: (Frame) -> CFrame,
	pose: (Frame, { [string]: Vector3 }) -> (),
	flare: () -> number,
}

local ICE = Color3.fromRGB(221, 248, 255)

function AuraKit.constellation(scene: Scene, spec: ConstellationSpec): Rig
	local figure = AuraKit.carrier(scene.container, "Constellation")
	local positions: { [string]: Vector3 } = {}
	local pins: { [string]: Attachment } = {}
	local stars: { { id: string, image: ImageHandleAdornment, size: number, phase: number } } = {}
	for id, node in spec.nodes do
		positions[id] = node.position
		local size = node.size
		if spec.star ~= "" and size then
			local image = AuraKit.image(figure, id .. "Light", spec.star, Vector2.one * size, node.color or ICE)
			table.insert(stars, { id = id, image = image, size = size, phase = node.position.X * 1.4 + node.position.Z })
		end
	end
	local function pin(id: string): Attachment
		local existing = pins[id]
		if existing then
			return existing
		end
		local anchor = AuraKit.pin(figure, id, positions[id])
		pins[id] = anchor
		return anchor
	end
	local strokes: { { core: Beam, halo: Beam, minor: boolean? } } = {}
	for _, edge in spec.edges do
		local a, b = pin(edge.a), pin(edge.b)
		local width = if edge.minor then 0.18 else 0.24
		local halo = AuraKit.beam(figure, a, b, ColorSequence.new(edge.color), width * 2.65, width * 2.65,
			NumberSequence.new(if edge.minor then 0.77 else 0.64))
		halo.Name = "ConstellationHalo"
		halo.LightEmission = 0.48
		feather(halo, spec.feather)
		local core = AuraKit.beam(figure, a, b, ColorSequence.new(edge.color:Lerp(ICE, 0.25)), width, width,
			NumberSequence.new(if edge.minor then 0.38 else 0.24))
		core.Name = "ConstellationCore"
		core.LightEmission = 0.52
		core.ZOffset = 0.065
		table.insert(strokes, { core = core, halo = halo, minor = edge.minor })
	end
	local nextPose = 0
	local lastLOD, lastFlare = -1, -1
	table.insert(scene.layers, function(frame)
		figure.CFrame = spec.place(frame)
		local lod = frame.lod
		local changedLOD = lod ~= lastLOD
		if lod == 2 and frame.time < nextPose and not changedLOD then
			return
		end
		nextPose = frame.time + 1 / 16
		spec.pose(frame, positions)
		for id, anchor in pins do
			anchor.Position = positions[id]
		end
		local flare = spec.flare()
		if changedLOD or flare ~= lastFlare then
			for _, stroke in strokes do
				if changedLOD then
					stroke.core.Enabled = lod < 2 or not stroke.minor
					stroke.halo.Enabled = lod == 0 or (lod == 1 and not stroke.minor)
				end
				stroke.core.Brightness = 1.04 + 0.84 * flare
				stroke.halo.Brightness = 0.69 + 0.75 * flare
			end
			lastLOD, lastFlare = lod, flare
		end
		local facing = cameraSpace(figure, frame)
		for _, star in stars do
			local visible = lod == 0 or (lod == 1 and star.size >= 1) or (lod == 2 and star.size >= 2)
			star.image.Visible = visible
			if visible then
				local t = if frame.calm then 0 else frame.time
				local pulse = 0.5 + 0.5 * math.cos(t * 2.05 + star.phase)
				star.image.CFrame = CFrame.new(positions[star.id] - facing.ZVector * 0.36) * facing
				star.image.Size = Vector2.one * (star.size * (0.88 + 0.12 * pulse + 0.26 * flare))
				star.image.Transparency = math.max(0, 0.11 + 0.24 * (1 - pulse) - 0.23 * flare)
			end
		end
	end)
	return { part = figure, positions = positions, pins = pins }
end

export type CloudSpec = {
	a: string, b: string?, offset: Vector3?, size: Vector2, color: Color3, opacity: number, roll: number?, detail: boolean?,
}

function AuraKit.clouds(scene: Scene, rig: Rig, texture: string, specs: { CloudSpec })
	if texture == "" then
		return
	end
	local images: { ImageHandleAdornment } = {}
	for i, spec in specs do
		images[i] = AuraKit.image(rig.part, "Nebula", texture, spec.size, spec.color)
	end
	table.insert(scene.layers, function(frame)
		local facing = cameraSpace(rig.part, frame)
		local t = if frame.calm then 0 else frame.time
		for i, spec in specs do
			local image = images[i]
			local visible = frame.lod == 0 or (frame.lod == 1 and not spec.detail)
			image.Visible = visible
			if visible then
				local a = rig.positions[spec.a]
				local b = if spec.b then rig.positions[spec.b] else a
				local projected = facing:VectorToObjectSpace(b - a)
				local length = math.sqrt(projected.X ^ 2 + projected.Y ^ 2)
				local angle = if length > 0.03 then math.atan2(projected.Y, projected.X) else 0
				local curl = math.sin(t * 1.22 + i * 2.03)
				local center = (a + b) / 2 + (spec.offset or Vector3.zero) + facing.ZVector * 0.64
				image.CFrame = CFrame.new(center) * facing * CFrame.Angles(0, 0, angle + (spec.roll or 0) + 0.11 * curl)
				image.Size = Vector2.new(spec.size.X + length, spec.size.Y) * (1 + 0.055 * curl)
				image.Transparency = 1 - spec.opacity * (0.92 + 0.08 * curl)
			end
		end
	end)
end

export type LightwellSpec = {
	texture: string, color: ColorSequence, motes: ParticleSpec, glints: ParticleSpec,
}

function AuraKit.lightwell(scene: Scene, ground: Ground, crown: Attachment, spec: LightwellSpec)
	local shaft = AuraKit.beam(scene.body, ground.anchor, crown, spec.color, 5.4, 1.55, NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.92),
		NumberSequenceKeypoint.new(0.20, 0.66),
		NumberSequenceKeypoint.new(0.58, 0.61),
		NumberSequenceKeypoint.new(1, 1),
	}))
	shaft.Name = "Lightwell"
	shaft.LightEmission = 0.36
	shaft.Brightness = 0.85
	shaft.Segments = 10
	feather(shaft, spec.texture)
	local motes = AuraKit.pin(scene.body, "RisingMotes", Vector3.zero)
	local glints = AuraKit.pin(scene.body, "RisingGlints", Vector3.zero)
	table.insert(scene.layers, function(frame)
		shaft.Enabled = ground.visible and frame.lod < 2
		if shaft.Enabled and not frame.calm then
			local origin = ground.anchor.WorldPosition + Vector3.yAxis * 0.16
			local direction = (crown.WorldPosition - origin).Unit
			local reference = if math.abs(direction.Y) < 0.98 then Vector3.yAxis else Vector3.xAxis
			local side = direction:Cross(reference).Unit
			local spin = frame.time * 0.74
			local spread = side * math.sin(spin) + direction:Cross(side) * math.cos(spin)
			local rotation = CFrame.fromMatrix(Vector3.zero, side, direction)
			local motesOrigin = rotation + origin + spread * 2.05
			local glintsOrigin = rotation + origin - spread * 2.45
			motes.CFrame = scene.body.CFrame:ToObjectSpace(motesOrigin)
			glints.CFrame = scene.body.CFrame:ToObjectSpace(glintsOrigin)
		end
	end)
	local function aboveGround(): boolean
		return ground.visible
	end
	AuraKit.sparkles(scene, motes, spec.motes, aboveGround)
	AuraKit.sparkles(scene, glints, spec.glints, aboveGround)
end

export type OrbitSpec = {
	radius: number, tilt: CFrame, speed: number, phase: number, colors: { Color3 },
}

function AuraKit.orbiters(scene: Scene, texture: string, specs: { OrbitSpec })
	if texture == "" then
		return
	end
	local orbiters: { { image: ImageHandleAdornment, spec: OrbitSpec, phase: number } } = {}
	local part = scene.body
	for _, spec in specs do
		for i, color in spec.colors do
			local size = Vector2.new(0.62 + i * 0.07, 1.75 + i * 0.12)
			table.insert(orbiters, {
				spec = spec,
				phase = spec.phase + (i - 1) * TAU / #spec.colors,
				image = AuraKit.image(part, "OrbitStar", texture, size, color:Lerp(ICE, 0.15)),
			})
		end
	end
	table.insert(scene.layers, function(frame)
		local visible = frame.lod == 0
		local t = if frame.calm then 0 else frame.time
		local facing = cameraSpace(part, frame)
		for _, orbiter in orbiters do
			orbiter.image.Visible = visible
			local image = orbiter.image
			if visible then
				local spec = orbiter.spec
				local angle = t * spec.speed + orbiter.phase
				local x, z = math.cos(angle), math.sin(angle)
				local p = spec.tilt * Vector3.new(x * spec.radius, 0.72, z * spec.radius)
				local dir = math.sign(spec.speed) * spec.tilt:VectorToWorldSpace(Vector3.new(-z, 0, x))
				image.CFrame = streakCard(p - dir * (image.Size.Y * 0.395), dir, facing)
				image.Transparency = 0.30 + 0.18 * (0.5 + 0.5 * math.sin(t * 1.86 + orbiter.phase))
			end
		end
	end)
end

export type StarWaveSpec = {
	delay: number, axis: Vector3, radius: number, travel: number, colors: { Color3 }, texture: string,
}

function AuraKit.starWave(scene: Scene, rig: Rig, muzzle: string, event: Signature, spec: StarWaveSpec)
	local part = rig.part
	local points: { Vector3 } = {}
	local images: { ImageHandleAdornment } = {}
	for i, color in spec.colors do
		local angle = (i - 1) * TAU / #spec.colors
		points[i] = Vector3.new(math.cos(angle), math.sin(angle), 0)
		images[i] = AuraKit.image(part, "HowlStar", spec.texture, Vector2.one, color)
	end
	local launch: CFrame? = nil
	local rootAtLaunch = Vector3.zero
	table.insert(scene.layers, function(frame)
		local age = event.age - spec.delay
		local visible = age >= 0 and age < 1.62
		if not visible then
			launch = nil
			for _, image in images do
				image.Visible = false
			end
			return
		end
		local start = launch
		if not start then
			start = CFrame.lookAlong(part.CFrame * rig.positions[muzzle], part.CFrame:VectorToWorldSpace(spec.axis))
			rootAtLaunch = frame.heading.Position
			launch = start
		end
		local u = age / 1.62
		local radius = 0.56 + spec.radius * u
		local offset = frame.heading.Position - rootAtLaunch
		local facing = cameraSpace(part, frame)
		local alpha = AuraKit.envelope(age, 0.42, 0.84, 1.62)
		for i, image in images do
			local world = start * (points[i] * radius - Vector3.zAxis * (spec.travel * u)) + offset
			image.CFrame = CFrame.new(part.CFrame:PointToObjectSpace(world)) * facing
			image.Size = Vector2.one * (if i % 3 == 1 then 1.55 else 0.95)
			image.Transparency = 1 - alpha
			image.Visible = true
		end
	end)
end

export type MeteorSpec = { delay: number, start: Vector3, flight: Vector3, size: Vector2, color: Color3 }

function AuraKit.starfall(scene: Scene, part: BasePart, event: Signature, texture: string, specs: { MeteorSpec })
	local images: { ImageHandleAdornment } = {}
	for i, spec in specs do
		images[i] = AuraKit.image(part, "FallingStar", texture, spec.size, spec.color)
	end
	table.insert(scene.layers, function(frame)
		local facing = cameraSpace(part, frame)
		for i, spec in specs do
			local image = images[i]
			local age = event.age - spec.delay
			image.Visible = age >= 0 and age < 1.44
			if image.Visible then
				image.CFrame = streakCard(spec.start + spec.flight * (age / 1.44), spec.flight, facing)
				image.Transparency = 1 - AuraKit.envelope(age, 0.42, 0.94, 1.44)
			end
		end
	end)
end

return AuraKit
