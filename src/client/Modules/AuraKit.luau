--!strict
local AssetService = game:GetService("AssetService")
local ContentProvider = game:GetService("ContentProvider")
local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Settings = require(script.Parent.Settings)

local AuraKit = {}
local TAU = 2 * math.pi
local FLIP = CFrame.Angles(0, math.pi, 0)

export type Handle = { Destroy: () -> () }
export type Context = { root: BasePart, isLocal: boolean }
export type Frame = {
	time: number,
	calm: boolean,
	lod: number, -- 0 full, 1 reduced, 2 silhouette
	camera: CFrame,
	heading: CFrame, -- smoothed horizontal character heading, at the root position
}

type MountedFrame = Frame & { near: boolean? }

local function isNear(frame: Frame): boolean
	local near = (frame :: MountedFrame).near
	return if near == nil then frame.lod == 0 else near
end

-- Client effect budget. The local Player's AstreiaAuraQuality attribute can force any tier.
export type Quality = "high" | "medium" | "low"
local TIERS: { Quality } = { "high", "medium", "low" }
local RATE_SCALE: { [Quality]: number } = { high = 1, medium = 0.6, low = 0.35 }
local BEAM_SCALE: { [Quality]: number } = { high = 1, medium = 0.7, low = 0.5 }
local STRIDE: { [Quality]: number } = { high = 1, medium = 2, low = 3 }
local QUALITY_ATTRIBUTE = "AstreiaAuraQuality"
local gameSettings = UserSettings():GetService("UserGameSettings") :: UserGameSettings
local deviceTier, activeTier, recoveryFloor = 1, 1, 1
local forced: Quality? = nil
local tried: { [number]: boolean } = {}
local focused = true
local smoothed, slowFor, goodFor, warmup = 1 / 60, 0, 0, 2

local function resetSamples()
	smoothed, slowFor, goodFor, warmup = 1 / 60, 0, 0, 2
end

local function refreshDevice(reset: boolean?)
	local level = gameSettings.SavedQualityLevel.Value
	local camera = workspace.CurrentCamera
	local size = if camera then camera.ViewportSize else Vector2.zero
	local shortSide = math.min(size.X, size.Y)
	local handheld = UserInputService.TouchEnabled and not GuiService:IsTenFootInterface()
		and ((not UserInputService.KeyboardEnabled and not UserInputService.MouseEnabled)
			or (shortSide > 0 and shortSide < 600))
	local base = if level >= 1 and level <= 2 then 3
		elseif handheld or (level >= 3 and level <= 5) then 2 else 1
	if reset or base ~= deviceTier then
		deviceTier, activeTier, recoveryFloor = base, base, base
		table.clear(tried)
		resetSamples()
	end
end

local player = Players.LocalPlayer
local function readOverride()
	local value = player:GetAttribute(QUALITY_ATTRIBUTE)
	local quality: Quality? = if value == "high" or value == "medium" or value == "low" then value else nil
	if quality ~= forced then
		forced = quality
		refreshDevice(true)
	end
end

local viewportChanged: RBXScriptConnection? = nil
local function watchCamera()
	if viewportChanged then
		viewportChanged:Disconnect()
	end
	local camera = workspace.CurrentCamera
	viewportChanged = if camera then camera:GetPropertyChangedSignal("ViewportSize"):Connect(refreshDevice) else nil
	refreshDevice()
end

player:GetAttributeChangedSignal(QUALITY_ATTRIBUTE):Connect(readOverride)
-- /adminaura moment bumps this attribute: every signature in view then plays now instead of waiting its turn.
local MOMENT_ATTRIBUTE = "AstreiaAuraMoment"
local momentRequests = 0
player:GetAttributeChangedSignal(MOMENT_ATTRIBUTE):Connect(function()
	momentRequests += 1
end)
readOverride()
gameSettings:GetPropertyChangedSignal("SavedQualityLevel"):Connect(function()
	refreshDevice(true)
end)
for _, property in { "TouchEnabled", "KeyboardEnabled", "MouseEnabled" } do
	UserInputService:GetPropertyChangedSignal(property):Connect(refreshDevice)
end
workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(watchCamera)
watchCamera()
UserInputService.WindowFocusReleased:Connect(function()
	focused = false
end)
UserInputService.WindowFocused:Connect(function()
	focused = true
	resetSamples()
end)

-- Returns the current client tier; AuraKit.new snapshots it for the scene's lifetime.
function AuraKit.quality(): Quality
	return forced or TIERS[activeTier]
end

local function monitor(dt: number)
	if forced or not focused then
		return
	end
	-- A load spike can't count as seconds of slow frames.
	dt = math.min(dt, 0.25)
	if warmup > 0 then
		warmup -= dt
		return
	end
	smoothed += (dt - smoothed) * math.min(1, dt * 2)
	if smoothed > 1 / 27 and activeTier < 3 then
		goodFor = 0
		slowFor += dt
		if slowFor >= 4 then
			-- A tier that failed after promotion is not retried until settings change.
			if tried[activeTier] then
				recoveryFloor = activeTier + 1
			end
			activeTier += 1
			resetSamples()
		end
	elseif smoothed < 1 / 50 and activeTier > recoveryFloor then
		slowFor = 0
		goodFor += dt
		if goodFor >= 45 then
			activeTier -= 1
			tried[activeTier] = true
			resetSamples()
		end
	else
		slowFor, goodFor = 0, 0
	end
end

type Update = (dt: number, now: number, camera: CFrame?, calm: boolean) -> ()
type Tracked = { handle: Handle, stride: number, phase: number, elapsed: number, first: boolean }
local updates: { [Update]: Tracked } = {}
local connection: RBXScriptConnection? = nil
local frameNumber, remotePhase = 0, 0
local lastCalm: boolean? = nil
local updating = false
local cachedCamera: CFrame? = nil
local cachedTransforms: { [BasePart]: CFrame } = {}
local cachedFacings: { [BasePart]: CFrame } = {}

local function step(dt: number)
	frameNumber += 1
	monitor(dt)
	local now = os.clock()
	local camera = workspace.CurrentCamera
	local cameraFrame = if camera then camera.CFrame else nil
	local calm = Settings.reducedMotion()
	local calmChanged = calm ~= lastCalm
	lastCalm = calm
	updating = true
	for update, entry in updates do
		local elapsed = dt
		if entry.stride > 1 then
			entry.elapsed += dt
			if not entry.first and not calmChanged and frameNumber % entry.stride ~= entry.phase then
				continue
			end
			elapsed = entry.elapsed
			entry.elapsed, entry.first = 0, false
		end
		-- A broken show must not prevent other players' effects from updating.
		local ok, err = pcall(update, elapsed, now, cameraFrame, calm)
		if not ok then
			warn("[ASTREIA.Auras] " .. tostring(err))
			entry.handle.Destroy()
		end
	end
	updating = false
	table.clear(cachedTransforms)
	table.clear(cachedFacings)
end

local function track(update: Update, cleanup: () -> (), stride: number): Handle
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
	local phase = 0
	if stride > 1 then
		phase = remotePhase % stride
		remotePhase = (remotePhase + 1) % 6
	end
	updates[update] = { handle = handle, stride = stride, phase = phase, elapsed = 0, first = true }
	if not connection then
		resetSamples()
		connection = RunService.RenderStepped:Connect(step)
	end
	return handle
end

-- Pass isLocal to opt into device cadence; omitted keeps the original every-frame update.
function AuraKit.track(update: Update, cleanup: () -> (), isLocal: boolean?): Handle
	return track(update, cleanup, if isLocal == false then STRIDE[AuraKit.quality()] else 1)
end

export type Scene = {
	container: Folder,
	body: Part,
	layers: { (Frame) -> () }, -- ordered: an animation layer can feed positions to later layers
	quality: Quality?, -- Build-time tier assigned by AuraKit.new; omitted means high.
}

local phoneSignatures: { [Scene]: { (Frame) -> boolean } } = setmetatable({}, { __mode = "k" })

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
	return { container = container, body = AuraKit.carrier(container, "Body"), layers = {}, quality = AuraKit.quality() }
end

type BeamBudget = { beam: Beam, authored: number?, minimum: number? }

local function trimBeams(budget: { BeamBudget }, scale: number)
	for _, entry in budget do
		local beam = entry.beam
		local segments = beam.Segments
		if segments > 4 and (beam.CurveSize0 ~= 0 or beam.CurveSize1 ~= 0) then
			-- Enough segments to preserve every color and transparency keypoint.
			local minimum = entry.minimum or math.max(4, #beam.Color.Keypoints - 1, #beam.Transparency.Keypoints - 1)
			entry.minimum = minimum
			local target = math.max(minimum, math.floor(segments * scale + 0.5))
			if target < segments then
				entry.authored = segments
				beam.Segments = target
			end
		end
	end
end

-- Yielding builders may still finish a child after Destroy. Drain late results off-world.
local discarded: Folder? = nil
local function destroyScene(scene: Scene)
	local sink = discarded
	if not sink then
		sink = Instance.new("Folder")
		sink.ChildAdded:Connect(function(child)
			task.defer(child.Destroy, child)
		end)
		discarded = sink
	end
	local container = scene.container
	scene.container = sink
	container:Destroy()
end

function AuraKit.mount(scene: Scene, character: Model, ctx: Context): Handle
	local root = ctx.root
	local container = scene.container
	local frame: MountedFrame = { time = 0, calm = false, lod = 0, camera = CFrame.identity, heading = CFrame.identity, near = true }
	local signatures = if ctx.isLocal then phoneSignatures[scene] else nil
	local heading: CFrame? = nil
	local quality = scene.quality or "high"
	local beamScale = BEAM_SCALE[quality]
	local budget: { BeamBudget }? = nil
	if beamScale < 1 then
		local beams: { BeamBudget } = {}
		for _, descendant in container:GetDescendants() do
			if descendant:IsA("Beam") then
				table.insert(beams, { beam = descendant })
			end
		end
		budget = beams
	end
	local lastLOD = -1
	local bodyAt: Vector3? = nil
	return track(function(dt, _, camera, calm)
		local position = root.Position
		frame.time += dt
		frame.calm = calm
		frame.camera = camera or (root.CFrame * CFrame.new(0, 4, 16))
		local delta = position - frame.camera.Position
		local distance2 = delta:Dot(delta)
		frame.lod = if ctx.isLocal or not camera or distance2 <= 60 ^ 2 then 0 elseif distance2 <= 160 ^ 2 then 1 else 2
		frame.near = frame.lod == 0
		if quality == "medium" then
			frame.lod = math.max(1, frame.lod)
		elseif quality == "low" then
			frame.lod = if ctx.isLocal then 1 else 2
		end
		local look = root.CFrame.LookVector
		local flat = Vector3.new(look.X, 0, look.Z)
		local facing = heading or CFrame.identity
		if flat:Dot(flat) > 0.0001 then
			local target = CFrame.lookAlong(Vector3.zero, flat)
			facing = if heading then facing:Lerp(target, 1 - math.exp(-dt * 6)) else target
		end
		heading = facing
		frame.heading = facing + position
		if signatures then
			for _, advance in signatures do
				if advance(frame) then
					-- Show layers use LOD 0 to draw the signature; tier budgets still apply.
					frame.lod = 0
				end
			end
		end
		if bodyAt ~= position then
			bodyAt = position
			scene.body.CFrame = CFrame.new(position)
		end
		local beams = budget
		local changedLOD = frame.lod ~= lastLOD
		if beams and changedLOD then
			-- Restore the authored count before a layer can choose a different count for the new LOD.
			for _, entry in beams do
				if entry.authored then
					entry.beam.Segments = entry.authored
					entry.authored = nil
				end
			end
		end
		for _, layer in scene.layers do
			layer(frame)
		end
		if scene.container ~= container then
			return
		end
		if beams and changedLOD then
			trimBeams(beams, beamScale)
		end
		lastLOD = frame.lod
		if not container.Parent then
			container.Parent = character
		end
	end, function()
		destroyScene(scene)
	end, if ctx.isLocal then 1 else STRIDE[quality])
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

-- A sculpted piece as a real MeshPart. `size` scales the native mesh (default 1). With `map` (a texture of
-- AuraTextures) the piece is painted and self-lit: a SurfaceAppearance whose emissive mask is the map, the only
-- textured surface that glows in this dark scene (measured in game: `glow` 1 reads as a lit membrane, 6 burns to
-- white; `color` tints it). Without `map` it is plain Neon, for inlays. The part sits on the centre of the mesh's
-- bounding box: to hinge a piece, set part.CFrame = hinge * CFrame.new((centre - pivot) * size). Fade with
-- part.Transparency; paint.EmissiveStrength, paint.EmissiveTint and paint.Color may be written every frame. The
-- first piece of each mesh yields while the mesh loads.
--
-- A live script may not give a SurfaceAppearance its textures: the paints are cloned from templates kept in the
-- place, in ReplicatedStorage.AstreiaAuraPaints (made by scripts/aura-paints.luau). A map without its template falls
-- back to a plain translucent glow.
export type SculptSpec = { id: string, color: Color3, size: number?, map: string?, glow: number?, transparency: number? }
export type SculptLayer = { part: MeshPart, paint: SurfaceAppearance? }

local sculpted: { [string]: MeshPart } = {}
local paints: { [string]: SurfaceAppearance }? = nil
local fetched: { [string]: boolean } = {}

local function paintOf(map: string): SurfaceAppearance?
	local known = paints
	if not known then
		known = {}
		local folder = ReplicatedStorage:FindFirstChild("AstreiaAuraPaints")
		for _, child in if folder then folder:GetChildren() else {} do
			local id = child:GetAttribute("Map")
			if child:IsA("SurfaceAppearance") and typeof(id) == "string" then
				known[id] = child
			end
		end
		paints = known
	end
	local paint = known[map]
	if paint and not fetched[map] then
		-- A surface whose texture is not in the cache yet may fail its one fetch and stay unlit (seen in game).
		fetched[map] = true
		pcall(function()
			ContentProvider:PreloadAsync({ paint })
		end)
	end
	return paint
end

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
	local blueprint = if map and map ~= "" then paintOf(map) else nil
	if blueprint then
		part.Material = Enum.Material.SmoothPlastic
		local surface = blueprint:Clone()
		surface.Color = spec.color
		surface.EmissiveStrength = spec.glow or 1
		surface.EmissiveTint = spec.color
		surface.Parent = part
		paint = surface
	else
		part.Material = Enum.Material.Neon
		if map and map ~= "" then
			part.Transparency = math.max(part.Transparency, 0.55)
		end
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
-- Reuse the transform only while both the part and camera have the same pose.
local function cameraSpace(part: BasePart, frame: Frame): CFrame
	local base = part.CFrame
	if not updating then
		return base:ToObjectSpace(frame.camera).Rotation * FLIP
	end
	if cachedCamera ~= frame.camera then
		cachedCamera = frame.camera
		table.clear(cachedTransforms)
		table.clear(cachedFacings)
	end
	if cachedTransforms[part] == base then
		return cachedFacings[part]
	end
	local facing = base:ToObjectSpace(frame.camera).Rotation * FLIP
	cachedTransforms[part], cachedFacings[part] = base, facing
	return facing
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
	local answered = momentRequests
	local function advance(frame: Frame): boolean
		local eligible = not frame.calm and isNear(frame)
		if not eligible then
			started = -math.huge
		end
		if answered ~= momentRequests then
			answered = momentRequests
			if eligible and frame.time - started >= duration then
				started = frame.time
				nextAt = frame.time + duration + random:NextNumber(interval.Min, interval.Max)
			end
		end
		if frame.time >= nextAt then
			if eligible then
				started = frame.time
			end
			nextAt = frame.time + random:NextNumber(interval.Min, interval.Max)
		end
		local age = frame.time - started
		event.age = if age < duration then age else -1
		return event.age >= 0
	end
	if not scene.quality or scene.quality == "high" then
		table.insert(scene.layers, function(frame)
			advance(frame)
		end)
	else
		local signatures = phoneSignatures[scene]
		if not signatures then
			signatures = {}
			phoneSignatures[scene] = signatures
		end
		table.insert(signatures, advance)
	end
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
	local quality = scene.quality or "high"
	if spec.texture == "" or (spec.fullOnly and quality ~= "high") then
		return
	end
	local particles = emitter(anchor, spec)
	local fullRate = spec.rate * RATE_SCALE[quality]
	local reducedRate = fullRate * 0.5
	local currentRate = 0
	table.insert(scene.layers, function(frame)
		local rate = 0
		if not frame.calm and frame.lod < 2 and (frame.lod == 0 or not spec.fullOnly) and (not active or active()) then
			rate = if isNear(frame) then fullRate else reducedRate
		end
		if rate ~= currentRate then
			particles.Rate = rate
			if (rate > 0) ~= (currentRate > 0) then
				particles.Enabled = rate > 0
				if rate == 0 then
					particles:Clear()
				end
			end
			currentRate = rate
		end
	end)
end

local function burstCount(scene: Scene, spec: ParticleSpec, count: number): number
	local quality = scene.quality or "high"
	if spec.texture == "" or count <= 0 or (spec.fullOnly and quality ~= "high") then
		return 0
	end
	return if quality == "high" then count else math.max(1, math.round(count * RATE_SCALE[quality]))
end

function AuraKit.burst(
	scene: Scene, anchor: Attachment, spec: ParticleSpec, event: Signature, at: number, count: number
)
	local amount = burstCount(scene, spec, count)
	if amount == 0 then
		return
	end
	local particles = emitter(anchor, spec)
	local lastAge = -1
	local wasFull = false
	table.insert(scene.layers, function(frame)
		local full = not frame.calm and frame.lod < 2 and isNear(frame)
		if full and event.age >= at and lastAge < at then
			particles:Emit(amount)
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
	local amount = burstCount(scene, spec, count)
	if amount == 0 then
		return
	end
	local particles = emitter(anchor, spec)
	local last = math.floor(phase)
	local wasFull = false
	table.insert(scene.layers, function(frame)
		local stride = math.floor(frame.time / period + phase)
		local full = not frame.calm and frame.lod < 2 and isNear(frame)
		if full and wasFull and stride > last then
			particles:Emit(amount)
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
	local lastPose: CFrame? = nil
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
				local pose = CFrame.lookAlong(origin - Vector3.yAxis * distance + normal * 0.085, normal, Vector3.zAxis)
				if pose ~= lastPose then
					plate.CFrame = pose
					lastPose = pose
				end
			end
		end
		ground.visible = visible
	end)
	return ground
end

local function imageVisible(image: ImageHandleAdornment, visible: boolean)
	if image.Visible ~= visible then
		image.Visible = visible
	end
end

local function imageSize(image: ImageHandleAdornment, size: Vector2)
	if image.Size ~= size then
		image.Size = size
	end
end

local function beamEnabled(beam: Beam, enabled: boolean)
	if beam.Enabled ~= enabled then
		beam.Enabled = enabled
	end
end

function AuraKit.sigil(scene: Scene, character: Model, reach: number, layers: { SigilLayer }, fx: SigilFX): Ground
	local ground = AuraKit.ground(scene, character, reach)
	local plate = ground.anchor.Parent :: Part
	local low = scene.quality == "low"
	local marks: { { image: ImageHandleAdornment, layer: SigilLayer } } = {}
	for _, layer in layers do
		if layer.texture ~= "" then
			table.insert(marks, {
				image = AuraKit.image(plate, "Seal", layer.texture, Vector2.one * layer.diameter, layer.color),
				layer = layer,
			})
			if low then
				break
			end
		end
	end
	local glow = if low then nil else AuraKit.image(plate, "Underglow", fx.glow, Vector2.one * (fx.radius * 2.45), fx.glowColor)
	local wave = if low then nil else AuraKit.image(plate, "HowlEcho", fx.echo.texture, Vector2.one, fx.echo.color)
	local curtain: { Beam } = {}
	if wave then
		wave.CFrame = CFrame.new(0, 0, -0.08)
	end
	if not scene.quality or scene.quality == "high" then
		local knots: { Attachment } = {}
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
	end

	local lastLOD = -2
	table.insert(scene.layers, function(frame)
		local visible = ground.visible
		local lod = if visible then frame.lod else -1
		local changed = lod ~= lastLOD
		lastLOD = lod
		if not visible and not changed then
			return
		end
		local t = if frame.calm then 0 else frame.time
		local breath = if visible then 0.5 + 0.5 * math.cos(t * 1.32) else 0
		for i, mark in marks do
			if changed then
				imageVisible(mark.image, visible)
			end
			if visible then
				local layer = mark.layer
				mark.image.CFrame = CFrame.new(0, 0, -0.023 * i) * CFrame.Angles(0, 0, t * layer.speed)
				mark.image.Transparency = 1 - layer.opacity * (0.68 + 0.32 * breath)
			end
		end
		if glow then
			local detailed = visible and frame.lod < 2
			if changed then
				imageVisible(glow, detailed)
			end
			if detailed then
				glow.Transparency = 0.79 - 0.19 * breath
			end
		end
		local drawCurtain = visible and frame.lod == 0
		for _, beam in curtain do
			if changed then
				beamEnabled(beam, drawCurtain)
			end
			if drawCurtain then
				beam.Brightness = 0.60 + 0.28 * breath
			end
		end
		if wave then
			local age = fx.event.age - 0.64
			local drawWave = visible and age > 0 and age < 1.7
			imageVisible(wave, drawWave)
			if drawWave then
				imageSize(wave, Vector2.one * (4 + 18 * smooth(age / 1.7)))
				wave.Transparency = 1 - 0.83 * AuraKit.envelope(age, 0.44, 0.72, 1.7)
			end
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
	local high = not scene.quality or scene.quality == "high"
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
	local glitter = if high then AuraKit.pin(part, "SilkGlitter", Vector3.zero) else nil
	local color = ColorSequence.new(spec.color)
	local hot = if high then ColorSequence.new(spec.core) else nil
	for i = 1, SPANS do
		local w0, w1 = WIDTH[i] * spec.width, WIDTH[i + 1] * spec.width
		-- Ribbons cross in front of the body: keep them translucent so the character stays readable.
		local body = AuraKit.beam(part, pins[i], pins[i + 1], color, w0, w1, NumberSequence.new(1 - OPACITY[i] * 0.55, 1 - OPACITY[i + 1] * 0.55))
		body.Name = "Silk"
		body.LightEmission = 0.21
		body.Brightness = 0.74
		feather(body, spec.texture)
		bodies[i] = body
		if hot then
			local core = AuraKit.beam(part, pins[i], pins[i + 1], hot, w0 * 0.13, w1 * 0.13,
				NumberSequence.new(1 - OPACITY[i] * 0.86, 1 - OPACITY[i + 1] * 0.86))
			core.Name = "SilkCore"
			core.LightEmission = 0.26
			core.Brightness = 0.95
			core.ZOffset = 0.025
			core.Segments = 14
			cores[i] = core
		end
	end
	local lastLOD = -1
	local controls: { number } = table.create(SPANS + 1)
	table.insert(scene.layers, function(frame)
		if lastLOD ~= frame.lod then
			lastLOD = frame.lod
			for i, body in bodies do
				beamEnabled(body, lastLOD < 2)
				body.Segments = if lastLOD == 0 then 14 else 8
				if high then
					beamEnabled(cores[i], lastLOD == 0)
				end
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
			if high and frame.lod == 0 then
				cores[i].CurveSize0, cores[i].CurveSize1 = controls[i], controls[i + 1]
			end
		end
		if glitter and frame.lod == 0 and not frame.calm then
			glitter.Position = sample(0.5 + 0.39 * math.sin(t * 1.58 + spec.phase), radius, angle)
		end
	end)
	if glitter then
		AuraKit.sparkles(scene, glitter, spec.glitter)
	end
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
	local low = scene.quality == "low"
	local strokes: { { core: Beam, halo: Beam?, minor: boolean? } } = {}
	for _, edge in spec.edges do
		local a, b = pin(edge.a), pin(edge.b)
		local width = if edge.minor then 0.18 else 0.24
		local halo: Beam? = nil
		if not low and (not edge.minor or scene.quality ~= "medium") then
			halo = AuraKit.beam(figure, a, b, ColorSequence.new(edge.color), width * 2.65, width * 2.65,
				NumberSequence.new(if edge.minor then 0.77 else 0.64))
			halo.Name = "ConstellationHalo"
			halo.LightEmission = 0.48
			feather(halo, spec.feather)
		end
		local core = AuraKit.beam(figure, a, b, ColorSequence.new(edge.color:Lerp(ICE, 0.25)), width, width,
			NumberSequence.new(if edge.minor then 0.38 else 0.24))
		core.Name = "ConstellationCore"
		core.LightEmission = 0.52
		core.ZOffset = 0.065
		table.insert(strokes, { core = core, halo = halo, minor = edge.minor })
	end
	local nextPose = 0
	local lastLOD, lastFlare = -1, -1
	local lastPlacement: CFrame? = nil
	table.insert(scene.layers, function(frame)
		local placement = spec.place(frame)
		if placement ~= lastPlacement then
			lastPlacement = placement
			figure.CFrame = placement
		end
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
				local coreOn = lod < 2 or not stroke.minor
				local haloOn = lod == 0 or (lod == 1 and not stroke.minor)
				if changedLOD then
					beamEnabled(stroke.core, coreOn)
					if stroke.halo then
						beamEnabled(stroke.halo, haloOn)
					end
				end
				if coreOn then
					stroke.core.Brightness = 1.04 + 0.84 * flare
				end
				if stroke.halo and haloOn then
					stroke.halo.Brightness = 0.69 + 0.75 * flare
				end
			end
			lastLOD, lastFlare = lod, flare
		end
		local facing = cameraSpace(figure, frame)
		local t = if frame.calm then 0 else frame.time
		for _, star in stars do
			local visible = lod == 0 or (lod == 1 and star.size >= 1) or (lod == 2 and star.size >= 2)
			if changedLOD then
				imageVisible(star.image, visible)
			end
			if visible then
				local pulse = 0.5 + 0.5 * math.cos(t * 2.05 + star.phase)
				star.image.CFrame = CFrame.new(positions[star.id] - facing.ZVector * 0.36) * facing
				imageSize(star.image, Vector2.one * (star.size * (0.88 + 0.12 * pulse + 0.26 * flare)))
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
	local high = not scene.quality or scene.quality == "high"
	local images: { [number]: ImageHandleAdornment } = {}
	for i, spec in specs do
		if high or not spec.detail then
			images[i] = AuraKit.image(rig.part, "Nebula", texture, spec.size, spec.color)
		end
	end
	local lastLOD = 2
	table.insert(scene.layers, function(frame)
		if frame.lod == 2 then
			if lastLOD ~= 2 then
				for _, image in images do
					imageVisible(image, false)
				end
				lastLOD = 2
			end
			return
		end
		local facing = cameraSpace(rig.part, frame)
		local t = if frame.calm then 0 else frame.time
		for i, image in images do
			local spec = specs[i]
			local visible = frame.lod == 0 or not spec.detail
			if lastLOD ~= frame.lod then
				imageVisible(image, visible)
			end
			if visible then
				local a = rig.positions[spec.a]
				local b = if spec.b then rig.positions[spec.b] else a
				local projected = facing:VectorToObjectSpace(b - a)
				local length = math.sqrt(projected.X ^ 2 + projected.Y ^ 2)
				local angle = if length > 0.03 then math.atan2(projected.Y, projected.X) else 0
				local curl = math.sin(t * 1.22 + i * 2.03)
				local center = (a + b) / 2 + (spec.offset or Vector3.zero) + facing.ZVector * 0.64
				image.CFrame = CFrame.new(center) * facing * CFrame.Angles(0, 0, angle + (spec.roll or 0) + 0.11 * curl)
				imageSize(image, Vector2.new(spec.size.X + length, spec.size.Y) * (1 + 0.055 * curl))
				image.Transparency = 1 - spec.opacity * (0.92 + 0.08 * curl)
			end
		end
		lastLOD = frame.lod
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
	local glints = if scene.quality == "low" then nil else AuraKit.pin(scene.body, "RisingGlints", Vector3.zero)
	table.insert(scene.layers, function(frame)
		local visible = ground.visible and frame.lod < 2
		beamEnabled(shaft, visible)
		if visible and not frame.calm then
			local origin = ground.anchor.WorldPosition + Vector3.yAxis * 0.16
			local direction = (crown.WorldPosition - origin).Unit
			local reference = if math.abs(direction.Y) < 0.98 then Vector3.yAxis else Vector3.xAxis
			local side = direction:Cross(reference).Unit
			local spin = frame.time * 0.74
			local spread = side * math.sin(spin) + direction:Cross(side) * math.cos(spin)
			local rotation = CFrame.fromMatrix(Vector3.zero, side, direction)
			local body = scene.body.CFrame
			motes.CFrame = body:ToObjectSpace(rotation + origin + spread * 2.05)
			if glints then
				glints.CFrame = body:ToObjectSpace(rotation + origin - spread * 2.45)
			end
		end
	end)
	local function aboveGround(): boolean
		return ground.visible
	end
	AuraKit.sparkles(scene, motes, spec.motes, aboveGround)
	if glints then
		AuraKit.sparkles(scene, glints, spec.glints, aboveGround)
	end
end

export type OrbitSpec = {
	radius: number, tilt: CFrame, speed: number, phase: number, colors: { Color3 },
}

function AuraKit.orbiters(scene: Scene, texture: string, specs: { OrbitSpec })
	if texture == "" or (scene.quality and scene.quality ~= "high") then
		return
	end
	local orbiters: { { image: ImageHandleAdornment, spec: OrbitSpec, phase: number, lag: number } } = {}
	local part = scene.body
	for _, spec in specs do
		for i, color in spec.colors do
			local size = Vector2.new(0.62 + i * 0.07, 1.75 + i * 0.12)
			table.insert(orbiters, {
				spec = spec,
				phase = spec.phase + (i - 1) * TAU / #spec.colors,
				lag = size.Y * 0.395,
				image = AuraKit.image(part, "OrbitStar", texture, size, color:Lerp(ICE, 0.15)),
			})
		end
	end
	local wasVisible = false
	table.insert(scene.layers, function(frame)
		local visible = frame.lod == 0
		if visible ~= wasVisible then
			for _, orbiter in orbiters do
				imageVisible(orbiter.image, visible)
			end
			wasVisible = visible
		end
		if not visible then
			return
		end
		local t = if frame.calm then 0 else frame.time
		local facing = cameraSpace(part, frame)
		for _, orbiter in orbiters do
			local image, spec = orbiter.image, orbiter.spec
			local angle = t * spec.speed + orbiter.phase
			local x, z = math.cos(angle), math.sin(angle)
			local p = spec.tilt * Vector3.new(x * spec.radius, 0.72, z * spec.radius)
			local dir = math.sign(spec.speed) * spec.tilt:VectorToWorldSpace(Vector3.new(-z, 0, x))
			image.CFrame = streakCard(p - dir * orbiter.lag, dir, facing)
			image.Transparency = 0.30 + 0.18 * (0.5 + 0.5 * math.sin(t * 1.86 + orbiter.phase))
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
		images[i] = AuraKit.image(part, "HowlStar", spec.texture, Vector2.one * (if i % 3 == 1 then 1.55 else 0.95), color)
	end
	local launch: CFrame? = nil
	local rootAtLaunch = Vector3.zero
	table.insert(scene.layers, function(frame)
		local age = event.age - spec.delay
		local visible = age >= 0 and age < 1.62
		if not visible then
			if launch then
				launch = nil
				for _, image in images do
					imageVisible(image, false)
				end
			end
			return
		end
		local start = launch
		local partFrame = part.CFrame
		if not start then
			start = CFrame.lookAlong(partFrame * rig.positions[muzzle], partFrame:VectorToWorldSpace(spec.axis))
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
			image.CFrame = CFrame.new(partFrame:PointToObjectSpace(world)) * facing
			image.Transparency = 1 - alpha
			imageVisible(image, true)
		end
	end)
end

export type MeteorSpec = { delay: number, start: Vector3, flight: Vector3, size: Vector2, color: Color3 }

function AuraKit.starfall(scene: Scene, part: BasePart, event: Signature, texture: string, specs: { MeteorSpec })
	local images: { ImageHandleAdornment } = {}
	for i, spec in specs do
		images[i] = AuraKit.image(part, "FallingStar", texture, spec.size, spec.color)
	end
	local firstAge, lastStart = math.huge, -math.huge
	for _, spec in specs do
		firstAge = math.min(firstAge, spec.delay)
		lastStart = math.max(lastStart, spec.delay)
	end
	local wasActive = false
	table.insert(scene.layers, function(frame)
		local age = event.age
		local active = age >= firstAge and age - lastStart < 1.44
		if not active and not wasActive then
			return
		end
		wasActive = active
		local facing: CFrame? = nil
		for i, spec in specs do
			local image = images[i]
			local localAge = age - spec.delay
			local visible = localAge >= 0 and localAge < 1.44
			imageVisible(image, visible)
			if visible then
				local rotation = facing or cameraSpace(part, frame)
				facing = rotation
				image.CFrame = streakCard(spec.start + spec.flight * (localAge / 1.44), spec.flight, rotation)
				image.Transparency = 1 - AuraKit.envelope(localAge, 0.42, 0.94, 1.44)
			end
		end
	end)
end

return AuraKit
