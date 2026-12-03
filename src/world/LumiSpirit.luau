--!strict
--[[
	ASTREIA - Lumi, sculpted companion ("Esprit Céleste & Constellations")
	Built from the meshes of assets/models/lumi (assets/blender/lumi_spirit.py) and
	returns the Companion shape of AssetModels.CreateCompanion.

		LumiSpirit.load(function(ok) ... end)  -- loads every mesh once, in the background
		LumiSpirit.ready() -> boolean
		LumiSpirit.create(main, accent, parent) -> Companion   -- only once ready()

	Layout: assets/models/lumi/metrics.json, in Blender coordinates (1 unit = 1 stud,
	+Z up, face toward -Y, origin = body centre). The FBX export maps Blender (X, Y, Z)
	to the mesh's (X, Z, -Y); a half turn then points the face to the model's -Z, the
	way the drawn companion faces (checked in game).
]]

local AssetService = game:GetService("AssetService")
local ContentProvider = game:GetService("ContentProvider")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local LumiMeshes = require(script.Parent:WaitForChild("LumiMeshes"))

local LumiSpirit = {}

export type Companion = {
	Model: Model,
	Update: (rootCFrame: CFrame, dt: number, t: number) -> (),
	React: (kind: string) -> (),
	SetColors: (main: Color3, accent: Color3) -> (),
	SetQuality: ((quality: string) -> ())?,
	Destroy: () -> (),
}

-- ============================================================================
-- Layout (Blender coordinates)
-- ============================================================================

local function V(x: number, y: number, z: number): Vector3
	return Vector3.new(x, y, z)
end

-- Centre of each mesh's bounding box, from its origin: a MeshPart sits on that centre.
local CENTRE: { [string]: Vector3 } = {
	LumiBody = V(0, -0.0308, 0.0332),
	LumiBodyInlay = V(-0.0008, -0.0256, 0.1967),
	LumiHeart = V(0.0003, 0, 0),
	LumiEyes = V(0, -0.0508, -0.0289),
	LumiEyeShade = V(0, -0.8365, 0.4827),
	LumiEyeShine = V(0.0042, -0.8334, 0.6168),
	LumiCheeks = V(0, -0.7118, 0.2942),
	LumiEar = V(0.0407, 0.0368, 0.75),
	LumiEarInlay = V(0.0308, -0.0082, 0.9254),
	LumiArm = V(0.2515, -0.1184, -0.2442),
	LumiJewels = V(-0.062, -0.4353, 1.1657),
	LumiEarRing = V(-0.0535, 0, -0.1953),
	LumiOrbit = V(0.0082, 0.0104, 0),
	LumiStarFour = V(0, 0, 0),
	LumiStarFive = V(0, 0, 0.0487),
}

local EYES_AT = V(0, -0.7768, 0.576)
local HEART_AT = V(0, 0.14, -0.58)
-- Right, left. The left ear is a mirror image in Blender; MeshParts cannot mirror, and the ear is not
-- symmetric about a plane (its front is cupped, its spine bows outward by 0.04), so the left one is the
-- same mesh turned outward: its bow points in and its inlay stars swap sides, unseen at play distance.
local EAR_AT = { V(0.2114, -0.2769, 1.457), V(-0.2114, -0.2769, 1.457) }
local EAR_TURN = { V(-0.0873, 0.2356, 0), V(-0.0873, -0.2356, 0) }
local EAR_RING_AT = V(-0.3277, -0.2334, 1.9413) -- on the left ear, a third of the way up
local ARM_AT = { V(0.9516, -0.1838, 0.0143), V(-0.9516, -0.1838, 0.0143) }
local ORBIT_AT = V(0, 0, 0.05)
local ORBIT_RADIUS = 2.1
local ORBIT_TILT = { V(0.4538, 0.5585, 0.2094), V(0.5934, -0.5236, -0.2793) } -- gold, turquoise
-- The sculpted band reads as a rope at 2.1x: the owner's rings are fine wires.
local ORBIT_THICKNESS = 0.27
local FEET_Z = -1.5

-- Stars riding the rings: ring (1 gold, 2 turquoise), angle on the ring, mesh, colour role, size.
local RING_STARS = {
	{ ring = 1, angle = -0.22, mesh = "LumiStarFive", role = "gold", size = 0.38 },
	{ ring = 1, angle = math.pi - 0.18, mesh = "LumiStarFive", role = "gold", size = 0.34 },
	{ ring = 2, angle = math.pi + 0.25, mesh = "LumiStarFour", role = "turquoise", size = 0.38 },
	{ ring = 2, angle = 0.32, mesh = "LumiStarFour", role = "ivory", size = 0.34 },
}
-- Loose stars floating around the body (the first ones are kept at lower quality).
local LOOSE_STARS = {
	{ at = V(-1.85, -0.35, 1.55), mesh = "LumiStarFour", role = "ivory", size = 0.44 },
	{ at = V(1.88, -0.2, 1.15), mesh = "LumiStarFive", role = "gold", size = 0.36 },
	{ at = V(-2.05, 0.1, 0.25), mesh = "LumiStarFive", role = "gold", size = 0.34 },
	{ at = V(1.92, -0.3, -0.45), mesh = "LumiStarFour", role = "turquoise", size = 0.38 },
}

-- Blender -> mesh axes (FBX export), then the half turn that faces the model's -Z.
local function toMesh(v: Vector3): Vector3
	return Vector3.new(v.X, v.Z, -v.Y)
end
local FACE = CFrame.Angles(0, math.pi, 0)

-- Blender XYZ Euler (X first), expressed on the mesh axes.
local function turn(r: Vector3): CFrame
	return CFrame.fromAxisAngle(Vector3.yAxis, r.Z) * CFrame.fromAxisAngle(-Vector3.zAxis, r.Y)
		* CFrame.fromAxisAngle(Vector3.xAxis, r.X)
end

local function at(position: Vector3, rotation: Vector3?): CFrame
	local cf = FACE * CFrame.new(toMesh(position))
	return if rotation then cf * turn(rotation) else cf
end

-- The arm is symmetric about the plane holding its axis and its short radius, so the
-- left one (a mirror image in Blender) is the right one turned: reflect, then flip X.
local ARM_SIDE = toMesh(V(0.68, -0.32, -0.66).Unit:Cross(Vector3.zAxis).Unit)
local function mirrorArm(v: Vector3): Vector3
	local w = v - 2 * ARM_SIDE * ARM_SIDE:Dot(v)
	return Vector3.new(-w.X, w.Y, w.Z)
end
local ARM_MIRROR = CFrame.fromMatrix(Vector3.zero, mirrorArm(Vector3.xAxis), mirrorArm(Vector3.yAxis), mirrorArm(Vector3.zAxis))

-- ============================================================================
-- Look (tuned in game against the owner's reference, night lighting)
-- ============================================================================

local DEFAULT_MAIN = Color3.fromRGB(150, 240, 230)
local DEFAULT_ACCENT = Color3.fromRGB(255, 220, 160)
local IVORY = Color3.fromRGB(255, 246, 224)
local PALE = Color3.fromRGB(226, 250, 255)
local ROSE = Color3.fromRGB(255, 150, 182)
local EYE_SHADE = Color3.fromRGB(10, 50, 64)
local CORE_TINT = Color3.fromRGB(70, 185, 220)

-- Roblox has no glass with bloom: the jelly is three layers, tried side by side in game.
--   skin: the light map as emissive only (as a colour map it reads as dark plastic), translucent;
--   core: a smaller Neon copy of the body inside it, the light "from inside";
--   rim: a faint outline (Highlight) for the bright edge of the reference's jelly.
local LOOK = {
	bodyTransparency = 0.45,
	bodyGlow = 2.2,
	coreTransparency = 0.35,
	coreScale = 0.82,
	rimTransparency = 0.45,
	eyeTransparency = 0.35,
	earTransparency = 0.3,
	earGlow = 3,
	armTransparency = 0.4,
	ringTransparency = 0.2,
	lightBrightness = 0.7,
	lightRange = 8,
}

type Palette = {
	skin: Color3,
	core: Color3,
	gold: Color3,
	turquoise: Color3,
	ivory: Color3,
	eyes: Color3,
	earSkin: Color3,
}

-- The default (no star) is the reference look; a star's colours shift the hues.
local function paletteFor(main: Color3, accent: Color3): Palette
	local h = main:ToHSV()
	local ah = accent:ToHSV()
	return {
		skin = main:Lerp(PALE, 0.25),
		core = main:Lerp(CORE_TINT, 0.65),
		earSkin = main:Lerp(Color3.fromRGB(60, 190, 205), 0.7),
		-- Neon adds its own light: these read as turquoise and gold, paler values as white and lemon.
		turquoise = Color3.fromHSV((h + 0.03) % 1, 0.62, 0.92),
		gold = Color3.fromHSV((ah - 0.03) % 1, 0.8, 0.86),
		ivory = IVORY:Lerp(accent, 0.45),
		eyes = main:Lerp(Color3.fromRGB(50, 150, 190), 0.8),
	}
end

-- ============================================================================
-- Mesh loading (once per session, never blocks the caller)
-- ============================================================================

local templates: { [string]: MeshPart } = {}
local state: "idle" | "loading" | "ready" | "failed" = "idle"
local retryAt = 0
local waiting: { (boolean) -> () } = {}
local RETRY_DELAY = 60
local LOAD_TIMEOUT = 25

local function paintTemplate(id: string): SurfaceAppearance?
	local folder = ReplicatedStorage:FindFirstChild("AstreiaAuraPaints")
	if not folder then
		return nil
	end
	for _, child in folder:GetChildren() do
		if child:IsA("SurfaceAppearance") and child:GetAttribute("Map") == id then
			return child
		end
	end
	return nil
end

function LumiSpirit.ready(): boolean
	return state == "ready"
end

-- False after a failed load, until a retry is due.
function LumiSpirit.available(): boolean
	return state ~= "failed" or os.clock() >= retryAt
end

function LumiSpirit.load(callback: (boolean) -> ())
	if state == "ready" then
		task.spawn(callback, true)
		return
	end
	if state == "failed" and os.clock() < retryAt then
		task.spawn(callback, false)
		return
	end
	table.insert(waiting, callback)
	if state == "loading" then
		return
	end
	state = "loading"
	task.spawn(function()
		local pending, failed = 0, false
		for key, id in LumiMeshes.Meshes do
			if not templates[key] then
				pending += 1
				task.spawn(function()
					local ok, made = pcall(function()
						return AssetService:CreateMeshPartAsync(Content.fromUri(id))
					end)
					if ok and typeof(made) == "Instance" and made:IsA("MeshPart") then
						made.Anchored, made.CanCollide, made.CanTouch, made.CanQuery = true, false, false, false
						made.CastShadow, made.Massless = false, true
						templates[key] = made
					else
						failed = true
						warn("[ASTREIA.Lumi] mesh did not load", key, made)
					end
					pending -= 1
				end)
			end
		end
		local deadline = os.clock() + LOAD_TIMEOUT
		while pending > 0 and os.clock() < deadline do
			task.wait(0.1)
		end
		local ok = pending == 0 and not failed
		if ok then
			-- A surface whose texture is not cached yet may miss its one fetch and stay unlit.
			local paints = {}
			for _, id in LumiMeshes.Paints do
				local paint = paintTemplate(id)
				if paint then
					table.insert(paints, paint)
				end
			end
			pcall(function()
				ContentProvider:PreloadAsync(paints)
			end)
		end
		state = if ok then "ready" else "failed"
		retryAt = os.clock() + RETRY_DELAY
		local callbacks = waiting
		waiting = {}
		for _, cb in callbacks do
			task.spawn(cb, ok)
		end
	end)
end

-- ============================================================================
-- Building
-- ============================================================================

type Piece = {
	part: MeshPart,
	index: number,
	rest: CFrame, -- model space, at rest
	size: Vector3, -- size at rest
	centre: Vector3, -- bounding-box centre from the piece's own origin, mesh axes, scaled
}

local function finite(n: number): boolean
	return n == n and n > -math.huge and n < math.huge
end

local function validCFrame(cf: CFrame): boolean
	local p = cf.Position
	return finite(p.X) and finite(p.Y) and finite(p.Z) and p.Magnitude < 1e6
end

local function plain(className: string, props: { [string]: any }): any
	local inst = Instance.new(className)
	for key, value in props do
		if key ~= "Parent" then
			(inst :: any)[key] = value
		end
	end
	if inst:IsA("BasePart") then
		inst.Anchored, inst.CanCollide, inst.CanQuery, inst.CanTouch = true, false, false, false
		inst.CastShadow, inst.Massless = false, true
	end
	inst.Parent = props.Parent
	return inst
end

function LumiSpirit.create(main: Color3?, accent: Color3?, parent: Instance?): Companion
	assert(state == "ready", "Lumi meshes are not loaded")
	local mainColor = main or DEFAULT_MAIN
	local accentColor = accent or DEFAULT_ACCENT

	local model = Instance.new("Model")
	model.Name = "CompanionSpirit"
	local core: Part = plain("Part", {
		Name = "Core",
		Shape = Enum.PartType.Block,
		Size = Vector3.new(2.6, 3.4, 2.6),
		Transparency = 1,
		Parent = model,
	})
	model.PrimaryPart = core
	local feet: Part = plain("Part", {
		Name = "Feet",
		Size = Vector3.new(3, 0.3, 3),
		Transparency = 1,
		Parent = model,
	})

	local parts: { BasePart } = { core, feet }
	local cframes: { CFrame } = { CFrame.identity, CFrame.new(0, FEET_Z, 0) }
	local FEET_REST = CFrame.new(0, FEET_Z, 0)

	local function piece(name: string, key: string, rest: CFrame, scale: Vector3?): Piece
		local part = templates[key]:Clone()
		local k = scale or Vector3.one
		part.Name = name
		part.Size = part.MeshSize * k
		part.Parent = model
		local centre = toMesh(CENTRE[key]) * k
		table.insert(parts, part)
		table.insert(cframes, rest * CFrame.new(centre))
		local p: Piece = { part = part, index = #parts, rest = rest * CFrame.new(centre), size = part.Size, centre = centre }
		return p
	end

	-- Body and what lies on it (breathes with it).
	local body = piece("Body", "LumiBody", at(Vector3.zero))
	local glowCore = piece("GlowCore", "LumiBody", at(V(0, 0, -0.1)), Vector3.one * LOOK.coreScale)
	local inlay = piece("BodyInlay", "LumiBodyInlay", at(Vector3.zero))
	local jewels = piece("Jewels", "LumiJewels", at(Vector3.zero))
	local cheeks = piece("Cheeks", "LumiCheeks", at(Vector3.zero))
	local eyes = piece("Eyes", "LumiEyes", at(EYES_AT))
	local eyeShade = piece("EyeShade", "LumiEyeShade", at(Vector3.zero))
	local eyeShine = piece("EyeShine", "LumiEyeShine", at(Vector3.zero))
	local heart = piece("Heart", "LumiHeart", at(HEART_AT))
	local onBody = { body, glowCore, inlay, jewels, cheeks }
	local eyePieces = { eyes, eyeShade, eyeShine }
	local eyeOrigin = at(EYES_AT).Position

	-- Ears and arms swing around their base joints.
	type Limb = { pieces: { Piece }, hinge: CFrame, side: number }
	local ears: { Limb } = {}
	for i = 1, 2 do
		local hinge = at(EAR_AT[i], EAR_TURN[i])
		local ear = piece(if i == 1 then "EarRight" else "EarLeft", "LumiEar", hinge)
		local earInlay = piece(if i == 1 then "EarInlayRight" else "EarInlayLeft", "LumiEarInlay", hinge)
		table.insert(ears, { pieces = { ear, earInlay }, hinge = hinge, side = if i == 1 then 1 else -1 })
	end
	local earRing = piece("EarRing", "LumiEarRing", at(EAR_RING_AT, EAR_TURN[2]))
	local earRingFromEar = ears[2].hinge:Inverse() * at(EAR_RING_AT, EAR_TURN[2])
	local arms: { Limb } = {}
	for i = 1, 2 do
		local hinge = if i == 1 then at(ARM_AT[1]) else at(ARM_AT[2]) * ARM_MIRROR
		local arm = piece(if i == 1 then "ArmRight" else "ArmLeft", "LumiArm", hinge)
		table.insert(arms, { pieces = { arm }, hinge = hinge, side = if i == 1 then 1 else -1 })
	end

	-- Two thin orbit rings, each carrying two stars.
	local ringScale = Vector3.new(ORBIT_RADIUS, ORBIT_RADIUS * ORBIT_THICKNESS, ORBIT_RADIUS)
	type Ring = { piece: Piece, base: CFrame, speed: number }
	local rings: { Ring } = {}
	for i = 1, 2 do
		local base = at(ORBIT_AT, ORBIT_TILT[i])
		local ring = piece(if i == 1 then "OrbitGold" else "OrbitTurquoise", "LumiOrbit", base, ringScale)
		table.insert(rings, { piece = ring, base = base, speed = if i == 1 then 0.21 else -0.14 })
	end
	type Star = { piece: Piece, role: string, ring: number?, angle: number, home: Vector3, phase: number, rate: number }
	local stars: { Star } = {}
	for i, spec in RING_STARS do
		local p = piece("OrbitStar", spec.mesh, CFrame.identity, Vector3.one * spec.size)
		table.insert(stars, { piece = p, role = spec.role, ring = spec.ring, angle = spec.angle, home = Vector3.zero, phase = i * 1.7, rate = 2.1 })
	end
	local loose: { Star } = {}
	for i, spec in LOOSE_STARS do
		local home = FACE * toMesh(spec.at)
		local p = piece("LooseStar", spec.mesh, CFrame.new(home), Vector3.one * spec.size)
		table.insert(loose, { piece = p, role = spec.role, ring = nil, angle = 0, home = home, phase = i * 2.3, rate = 1.6 + i * 0.37 })
	end
	local function ringStarRest(star: Star, spin: number): CFrame
		local ring = rings[star.ring :: number]
		local a = star.angle + spin
		return ring.base * CFrame.new(math.cos(a) * ORBIT_RADIUS, 0, -math.sin(a) * ORBIT_RADIUS)
	end
	for _, star in stars do
		star.piece.rest = ringStarRest(star, 0)
		cframes[star.piece.index] = star.piece.rest
	end

	-- Materials.
	local function skin(p: Piece, map: string?, transparency: number)
		p.part.Material = Enum.Material.SmoothPlastic
		p.part.Transparency = transparency
		local template = if map then paintTemplate(map) else nil
		if template then
			template:Clone().Parent = p.part
		else
			p.part.Material = Enum.Material.Glass
		end
	end
	skin(body, LumiMeshes.Paints.LumiBodyPaint, LOOK.bodyTransparency)
	for _, ear in ears do
		skin(ear.pieces[1], LumiMeshes.Paints.LumiEarPaint, LOOK.earTransparency)
	end
	for _, arm in arms do
		-- The arms wear the body's skin (their UVs only scatter its specks).
		skin(arm.pieces[1], LumiMeshes.Paints.LumiBodyPaint, LOOK.armTransparency)
	end
	local glowing = { inlay, jewels, cheeks, eyeShine, heart, earRing, ears[1].pieces[2], ears[2].pieces[2] }
	for _, p in glowing do
		p.part.Material = Enum.Material.Neon
	end
	for _, r in rings do
		r.piece.part.Material = Enum.Material.Neon
		r.piece.part.Transparency = LOOK.ringTransparency
	end
	for _, s in stars do
		s.piece.part.Material = Enum.Material.Neon
	end
	for _, s in loose do
		s.piece.part.Material = Enum.Material.Neon
	end
	glowCore.part.Material = Enum.Material.Neon
	glowCore.part.Transparency = LOOK.coreTransparency
	-- The shade and the shine dots lie just under the eye domes' surface: half-clear domes let
	-- them show (Glass hides them, an opaque dome covers them).
	eyes.part.Material = Enum.Material.SmoothPlastic
	eyes.part.Transparency = LOOK.eyeTransparency
	eyeShade.part.Material = Enum.Material.SmoothPlastic
	eyeShade.part.Color = EYE_SHADE
	local rim: Highlight = plain("Highlight", {
		Name = "Rim",
		Adornee = body.part,
		DepthMode = Enum.HighlightDepthMode.Occluded,
		FillTransparency = 1,
		OutlineTransparency = LOOK.rimTransparency,
		Parent = model,
	})
	cheeks.part.Color = ROSE
	eyeShine.part.Color = Color3.new(1, 1, 1)

	-- Gold dust at the feet, a few specks drifting up around the body, a soft light.
	local dust: ParticleEmitter = plain("ParticleEmitter", {
		Name = "GoldDust",
		LightEmission = 1,
		LightInfluence = 0,
		Lifetime = NumberRange.new(1.5, 3),
		Rate = 60,
		Texture = LumiMeshes.Specks.Dust,
		Speed = NumberRange.new(0.05, 0.25),
		SpreadAngle = Vector2.new(180, 180),
		Acceleration = Vector3.new(0, -0.35, 0),
		Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.2), NumberSequenceKeypoint.new(0.6, 0.14), NumberSequenceKeypoint.new(1, 0) }),
		Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.1), NumberSequenceKeypoint.new(0.7, 0.4), NumberSequenceKeypoint.new(1, 1) }),
		Shape = Enum.ParticleEmitterShape.Box,
		ShapeStyle = Enum.ParticleEmitterShapeStyle.Volume,
		Parent = feet,
	})
	local drift: ParticleEmitter = plain("ParticleEmitter", {
		Name = "Drift",
		LightEmission = 1,
		LightInfluence = 0,
		Lifetime = NumberRange.new(2, 3.2),
		Rate = 12,
		Texture = LumiMeshes.Specks.Glint,
		Speed = NumberRange.new(0, 0.1),
		SpreadAngle = Vector2.new(180, 180),
		Acceleration = Vector3.new(0, 0.22, 0),
		Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0), NumberSequenceKeypoint.new(0.3, 0.22), NumberSequenceKeypoint.new(1, 0) }),
		Transparency = NumberSequence.new(0.2, 1),
		Shape = Enum.ParticleEmitterShape.Box,
		ShapeStyle = Enum.ParticleEmitterShapeStyle.Volume,
		Parent = core,
	})
	local glowAt = plain("Attachment", { Name = "SpiritGlow", Position = Vector3.new(0, -0.9, -1.3), Parent = core })
	local light: PointLight = plain("PointLight", {
		Name = "SpiritLight",
		Range = LOOK.lightRange,
		Brightness = LOOK.lightBrightness,
		Shadows = false,
		Parent = glowAt,
	})
	local dustRate, driftRate = dust.Rate, drift.Rate

	local function applyColors(newMain: Color3, newAccent: Color3)
		local pal = paletteFor(newMain, newAccent)
		local function roleColor(role: string): Color3
			return if role == "gold" then pal.gold elseif role == "turquoise" then pal.turquoise else pal.ivory
		end
		body.part.Color = pal.skin
		glowCore.part.Color = pal.core
		rim.OutlineColor = pal.skin:Lerp(Color3.new(1, 1, 1), 0.3)
		local bodyPaint = body.part:FindFirstChildOfClass("SurfaceAppearance")
		if bodyPaint then
			bodyPaint.Color = pal.skin
			bodyPaint.EmissiveTint = pal.skin
			bodyPaint.EmissiveStrength = LOOK.bodyGlow
		end
		for _, ear in ears do
			local part = ear.pieces[1].part
			part.Color = pal.earSkin
			local paint = part:FindFirstChildOfClass("SurfaceAppearance")
			if paint then
				paint.Color = pal.earSkin
				paint.EmissiveTint = pal.earSkin
				paint.EmissiveStrength = LOOK.earGlow
			end
			ear.pieces[2].part.Color = pal.ivory:Lerp(pal.turquoise, 0.25)
		end
		for _, arm in arms do
			local part = arm.pieces[1].part
			part.Color = pal.skin
			local paint = part:FindFirstChildOfClass("SurfaceAppearance")
			if paint then
				paint.Color = pal.skin
				paint.EmissiveTint = pal.skin
				paint.EmissiveStrength = LOOK.bodyGlow
			end
		end
		inlay.part.Color = pal.ivory
		eyes.part.Color = pal.eyes
		jewels.part.Color = pal.gold
		earRing.part.Color = pal.gold
		heart.part.Color = pal.gold
		rings[1].piece.part.Color = pal.gold
		rings[2].piece.part.Color = pal.turquoise
		for _, s in stars do
			s.piece.part.Color = roleColor(s.role)
		end
		for _, s in loose do
			s.piece.part.Color = roleColor(s.role)
		end
		dust.Color = ColorSequence.new(pal.gold, pal.ivory)
		drift.Color = ColorSequence.new(pal.ivory, pal.gold)
		light.Color = pal.skin
	end
	applyColors(mainColor, accentColor)

	-- Quality: high = everything; medium = two loose stars, lighter dust, no breathing;
	-- low = no loose stars, light dust, no size animation at all.
	local quality = "high"
	local sized = true -- near the camera: sizes animate (reset once when going far)
	local function applyQuality(q: string)
		quality = if q == "medium" or q == "low" then q else "high"
		local keep = if quality == "high" then #loose elseif quality == "medium" then 2 else 0
		for i, s in loose do
			s.piece.part.Transparency = if i <= keep then 0 else 1
		end
		local scale = if quality == "high" then 1 elseif quality == "medium" then 0.6 else 0.35
		dust.Rate = dustRate * scale
		drift.Rate = if quality == "low" then 0 else driftRate * scale
		rim.Enabled = sized and quality ~= "low"
	end

	model.Parent = parent or Workspace

	local destroyed = false
	local current: CFrame? = nil
	local reaction: { kind: string, start: number }? = nil
	local nextBlink = os.clock() + 2 + math.random() * 3
	local blinkUntil = 0
	local lastEyeScale = 1
	local FAR = 60

	local function resetSizes()
		for _, p in onBody do
			p.part.Size = p.size
		end
		for _, p in eyePieces do
			p.part.Size = p.size
		end
		heart.part.Size = heart.size
		for _, s in loose do
			s.piece.part.Size = s.piece.size
		end
		eyeShine.part.Transparency = 0
		lastEyeScale = 1
	end

	local companion: Companion
	companion = {
		Model = model,
		Update = function(rootCFrame: CFrame, dt: number, t: number)
			if destroyed or not model.Parent or not validCFrame(rootCFrame) then
				return
			end
			local safeDt = if finite(dt) and dt >= 0 then dt else 0
			local safeT = if finite(t) then t else os.clock()
			local now = os.clock()
			-- Float beside the player near the ground, bobbing, lagging softly behind.
			local target = rootCFrame * CFrame.new(3.4, -0.7 + math.sin(safeT * 2.4) * 0.22, 1.4)
			if current == nil then
				current = target
			end
			local alpha = 1 - math.exp(-safeDt * 4.5)
			local newPos = (current :: CFrame).Position:Lerp(target.Position, alpha)
			current = CFrame.new(newPos)

			-- Reactions: happy = two hops + a spin, sad = droop + little shiver.
			local extraY, spin, droop, shiver, flick, earDroop, armLift = 0, 0, 0, 0, 0, 0, 0
			if reaction then
				local p = (now - reaction.start) / (if reaction.kind == "Happy" then 1.0 else 1.3)
				if p >= 1 then
					reaction = nil
				elseif reaction.kind == "Happy" then
					extraY = math.abs(math.sin(p * math.pi * 2)) * 1.1
					spin = p * math.pi * 2
					flick = math.sin(p * math.pi * 7) * 0.35 * (1 - p)
					armLift = math.sin(p * math.pi) * 0.7
				else
					droop = math.sin(p * math.pi) * 0.45
					shiver = math.sin(now * 40) * 0.07 * (1 - p)
					earDroop = math.sin(p * math.pi) * 0.45
				end
			end

			local rawLook = rootCFrame.LookVector
			local look = if rawLook.Magnitude > 0.01 and math.abs(rawLook.Unit.Y) < 0.999 then rawLook.Unit else Vector3.new(0, 0, -1)
			local tilt = CFrame.Angles(math.sin(safeT * 1.7) * 0.1 - droop, spin, math.sin(safeT * 2.1) * 0.08)
			local cf = CFrame.lookAt(newPos, newPos + look) * CFrame.new(shiver, extraY - droop * 0.4, 0) * tilt
			cframes[1] = cf
			cframes[2] = cf * FEET_REST

			local camera = Workspace.CurrentCamera
			local camPos = if camera then camera.CFrame.Position else nil
			local far = camPos == nil or (camPos - newPos).Magnitude > FAR
			if far then
				-- Too far to see the small motions: the whole figure moves rigidly.
				if sized then
					sized = false
					resetSizes()
					-- Roblox draws at most 31 Highlights: far companions give theirs up.
					rim.Enabled = false
				end
				for _, list in { onBody, eyePieces } do
					for _, p in list do
						cframes[p.index] = cf * p.rest
					end
				end
				for _, p in { heart, earRing } do
					cframes[p.index] = cf * p.rest
				end
				for _, limb in ears do
					for _, p in limb.pieces do
						cframes[p.index] = cf * p.rest
					end
				end
				for _, limb in arms do
					cframes[limb.pieces[1].index] = cf * limb.pieces[1].rest
				end
				for _, r in rings do
					cframes[r.piece.index] = cf * r.piece.rest
				end
				for _, s in stars do
					cframes[s.piece.index] = cf * s.piece.rest
				end
				for _, s in loose do
					cframes[s.piece.index] = cf * s.piece.rest
				end
				Workspace:BulkMoveTo(parts, cframes, Enum.BulkMoveMode.FireCFrameChanged)
				return
			end
			if not sized then
				sized = true
				rim.Enabled = quality ~= "low"
			end
			local sizes = quality ~= "low"

			-- Breathing: a very small squash and stretch of the body and what lies on it.
			local breathing = quality == "high"
			local b = if breathing then math.sin(safeT * 2) * 0.018 else 0
			local k = Vector3.new(1 - b * 0.5, 1 + b, 1 - b * 0.5)
			for _, p in onBody do
				cframes[p.index] = cf * CFrame.new(p.rest.Position * k) * p.rest.Rotation
				if breathing then
					p.part.Size = p.size * k
				end
			end

			-- Blink: squash the eyes vertically around the eyes' origin.
			if now >= nextBlink then
				blinkUntil = now + 0.14
				nextBlink = now + 2.5 + math.random() * 3.5
			end
			local eyeScale = if now < blinkUntil then 0.12 elseif reaction and reaction.kind == "Happy" then 0.55 else 1
			local resize = breathing or eyeScale ~= lastEyeScale
			lastEyeScale = eyeScale
			for _, p in eyePieces do
				local c = p.rest.Position
				local squashed = Vector3.new(c.X, eyeOrigin.Y + (c.Y - eyeOrigin.Y) * eyeScale, c.Z) * k
				cframes[p.index] = cf * CFrame.new(squashed) * p.rest.Rotation
				if resize then
					p.part.Size = Vector3.new(p.size.X * k.X, p.size.Y * k.Y * eyeScale, p.size.Z * k.Z)
					eyeShine.part.Transparency = if eyeScale < 0.5 then 1 else 0
				end
			end

			-- Heart: pulses and slowly spins inside the belly.
			local beat = math.max(0, math.sin(safeT * 2.6)) ^ 4
			local heartRest = heart.rest
			cframes[heart.index] = cf * CFrame.new(heartRest.Position * k) * CFrame.Angles(0, safeT * 0.7, 0) * heartRest.Rotation
			if sizes then
				heart.part.Size = heart.size * (1 + beat * 0.12)
			end

			-- Ears sway around their base, the left one a little later; they flick on a cheer.
			for _, limb in ears do
				local lag = if limb.side > 0 then 0 else 0.45
				local sway = math.sin((safeT - lag) * 1.5) * 0.07 + flick * limb.side
				local nod = math.sin((safeT - lag) * 1.1 + 0.6) * 0.05 + earDroop * 0.5
				local hinge = CFrame.new(limb.hinge.Position * k) * limb.hinge.Rotation
					* CFrame.Angles(nod, 0, -(sway + earDroop) * limb.side)
				for _, p in limb.pieces do
					cframes[p.index] = cf * hinge * CFrame.new(p.centre)
				end
				if limb.side < 0 then
					cframes[earRing.index] = cf * hinge * earRingFromEar * CFrame.new(earRing.centre)
				end
			end

			-- Arms sway slightly (and lift on a cheer).
			for _, limb in arms do
				local wave = math.sin(safeT * 1.9 + limb.side) * 0.08 + armLift
				local hinge = CFrame.new(limb.hinge.Position * k) * CFrame.Angles(0, 0, -wave * limb.side) * limb.hinge.Rotation
				cframes[limb.pieces[1].index] = cf * hinge * CFrame.new(limb.pieces[1].centre)
			end

			-- Orbit rings turn around their own tilted axes, their stars ride them.
			local spins = { 0, 0 }
			for i, r in rings do
				local a = safeT * r.speed
				spins[i] = a
				cframes[r.piece.index] = cf * r.base * CFrame.Angles(0, a, 0) * CFrame.new(r.piece.centre)
			end
			for _, s in stars do
				local pos = (cf * ringStarRest(s, spins[s.ring :: number])).Position
				local face = if camPos then CFrame.lookAt(pos, camPos) * FACE else CFrame.new(pos) * cf.Rotation
				cframes[s.piece.index] = face * CFrame.Angles(0, 0, math.sin(safeT * 0.8 + s.phase) * 0.3)
			end

			-- Loose stars float and twinkle.
			for _, s in loose do
				local bob = Vector3.new(0, math.sin(safeT * 0.9 + s.phase) * 0.18, 0)
				local pos = (cf * CFrame.new(s.home + bob)).Position
				local face = if camPos then CFrame.lookAt(pos, camPos) * FACE else CFrame.new(pos) * cf.Rotation
				cframes[s.piece.index] = face * CFrame.Angles(0, 0, math.sin(safeT * 0.5 + s.phase) * 0.25)
				if sizes then
					local tw = 0.5 + 0.5 * math.sin(safeT * s.rate + s.phase)
					s.piece.part.Size = s.piece.size * (0.78 + 0.34 * tw)
				end
			end

			Workspace:BulkMoveTo(parts, cframes, Enum.BulkMoveMode.FireCFrameChanged)
		end,
		React = function(kind: string)
			if destroyed or not model.Parent then
				return
			end
			reaction = { kind = kind, start = os.clock() }
			if kind == "Happy" then
				dust:Emit(24)
				drift:Emit(10)
			end
		end,
		SetColors = function(newMain: Color3, newAccent: Color3)
			if destroyed or not model.Parent then
				return
			end
			applyColors(newMain, newAccent)
		end,
		SetQuality = function(q: string)
			if destroyed or not model.Parent then
				return
			end
			applyQuality(q)
			resetSizes()
		end,
		Destroy = function()
			destroyed = true
			pcall(function()
				model:Destroy()
			end)
		end,
	}
	-- Place every piece at rest before the first frame.
	for i = 3, #parts do
		parts[i].CFrame = cframes[i]
	end
	return companion
end

return LumiSpirit
