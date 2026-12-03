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
	LumiBodyInlay2 = V(-0.0009, -0.1364, 0.2551), -- Blender bbox center; toMesh maps it to Roblox axes
	LumiBodyInlay3 = V(0.0088, -0.0207, -0.0051),
	LumiHeart = V(0.0003, 0, 0),
	LumiEyes = V(0, -0.0508, -0.0289),
	LumiEyeShade = V(0, -0.8365, 0.4827),
	LumiEyeShine = V(0.0042, -0.8334, 0.6168),
	-- The new layers are all exported in place, relative to the body (metrics.json).
	LumiEyes2 = V(0, -0.8386, 0.5742),
	LumiEyeRim2 = V(0, -0.7932, 0.5948),
	LumiEyeShade3 = V(0, -0.8322, 0.4724),
	LumiEyeShine2 = V(-0.0015, -0.8532, 0.6253),
	LumiCheeks = V(0, -0.7118, 0.2942),
	LumiEar = V(0.0407, 0.0368, 0.75),
	LumiEarInlay = V(0.0308, -0.0082, 0.9254),
	LumiEarLeft = V(-0.0407, 0.0368, 0.75),
	LumiEarInlayLeft = V(-0.0308, -0.0082, 0.9254),
	LumiOrbitFine = V(0, 0, 0),
	LumiArm = V(0.2515, -0.1184, -0.2442),
	LumiJewels = V(-0.062, -0.4353, 1.1657),
	LumiEarRing = V(-0.0535, 0, -0.1953),
	LumiOrbit = V(0.0082, 0.0104, 0),
	LumiStarFour = V(0, 0, 0),
	LumiStarFive = V(0, 0, 0.0487),
}

local EYES_AT = V(0, -0.7768, 0.576)
local EYES2_BLINK_PIVOT = V(0, -0.7997, 0.6051)
local BROW_STAR_AT = V(0, -0.91, 1.10) -- aligned with the sculpted star
local BROW_GLINT_NEAR = 7.5
local HEART_AT = V(-0.045, -1.14, -0.25) -- front of the belly, inside the crescent
-- Right, left. MeshParts cannot mirror and the ear is not symmetric about a plane, so the left ear has its
-- own mirrored meshes (LumiEarLeft, LumiEarInlayLeft) at the same placement; without them the right mesh is
-- turned outward instead (its bow then points in, its inlay stars swap sides).
local EAR_AT = { V(0.2114, -0.2769, 1.457), V(-0.2114, -0.2769, 1.457) }
local EAR_TURN = { V(-0.0873, 0.2356, 0), V(-0.0873, -0.2356, 0) }
-- Left ear cuff, in the ear's own frame (Blender axes, lumi_spirit.py ear_point): a small hoop pierced
-- through the ear's outer rim at about a third of its height, its star hanging outside the ear, as drawn.
-- metrics.json fits the cuff around the whole ear: through a translucent ear the full gold ellipse shows
-- and reads as a halo between the ears.
local EAR_RING_SPINE = V(0.25, 0.0, 0.55)
local EAR_RING_SCALE = Vector3.new(0.5, 0.62, 0.5)
local ARM_AT = { V(0.9516, -0.1838, 0.0143), V(-0.9516, -0.1838, 0.0143) }
local ORBIT_AT = V(0, 0, 0.05)
local ORBIT_RADIUS = 1.85
local ORBIT_TILT = { V(0.4538, 0.5585, 0.2094), V(0.5934, -0.5236, -0.2793) } -- gold, turquoise
local GOLD_ORBIT_PITCH = CFrame.Angles(math.rad(15), 0, 0) -- keep the gold line below the rear etching
-- LumiOrbitFine is a hair-thin wire; the older sculpted band reads as a rope at 2.1x, so it is flattened.
local ORBIT_THICKNESS = { fine = 1, band = 0.15 }
local FEET_Z = -1.5

-- Stars riding the rings: ring (1 gold, 2 turquoise), angle on the ring, mesh, colour role, size.
local RING_STARS = {
	{ ring = 1, angle = -0.22, mesh = "LumiStarFive", role = "gold", size = 0.25 },
	{ ring = 1, angle = math.pi - 0.18, mesh = "LumiStarFive", role = "gold", size = 0.22 },
	{ ring = 2, angle = math.pi + 0.25, mesh = "LumiStarFour", role = "turquoise", size = 0.26 },
	{ ring = 2, angle = 0.32, mesh = "LumiStarFour", role = "ivory", size = 0.23 },
}
-- Loose stars floating around the body (the first ones are kept at lower quality).
local LOOSE_STARS = {
	{ at = V(-1.85, -0.35, 1.55), mesh = "LumiStarFour", role = "ivory", size = 0.35 },
	{ at = V(1.88, -0.2, 1.15), mesh = "LumiStarFive", role = "gold", size = 0.24 },
	{ at = V(-2.05, 0.1, 0.25), mesh = "LumiStarFive", role = "gold", size = 0.22 },
	{ at = V(1.92, -0.3, -0.45), mesh = "LumiStarFour", role = "turquoise", size = 0.3 },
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
-- Warm ivory: on the pale chest a cold white line disappears, a warm one reads.
local IVORY = Color3.fromRGB(255, 231, 183)
local INLAY_IVORY = Color3.fromRGB(252, 238, 210)
local SKIN = Color3.fromRGB(86, 145, 137)
local PAW = Color3.fromRGB(155, 206, 194)
local PALE_PAW = Color3.fromRGB(166, 217, 201)
local WHITE = Color3.new(1, 1, 1)
local BODY_PAINT_TINT = Color3.fromRGB(220, 243, 224)
local BODY_EMISSIVE_TINT = Color3.fromRGB(158, 239, 209)
local PALE_BODY_TINT = Color3.fromRGB(187, 230, 215)
local PALE_BODY_EMISSIVE = Color3.fromRGB(151, 226, 194)
local EAR_EMISSIVE_TINT = Color3.fromRGB(110, 184, 158)
local CORE_OUTER = Color3.fromRGB(227, 247, 232)
-- A soft round blob built into the client (no upload).
local AURA_GLOW = "rbxasset://textures/particles/explosion01_implosion_main.dds"
local EAR_SKY = Color3.fromRGB(83, 164, 159)
local EAR_RIM = Color3.fromRGB(145, 197, 174)
local RIM = Color3.fromRGB(154, 207, 194)
local ROSE = Color3.fromRGB(228, 131, 151)
local EYE_SHADE = Color3.fromRGB(106, 170, 155)

-- The colour maps carry the shading and glitter. Use only a soft emissive lift at night,
-- not a second body shell or a bright ear core that would flatten the painted gradients.
local LOOK = {
	bodyTransparency = 0,
	bodyGlow = 0.50,
	paleBodyGlow = 0.31,
	armGlow = 0.81,
	inlayScale = 1.033,
	-- Exported ~1 % proud of the body: at the clean inlay's 1.033 its side lines stood off the silhouette.
	richInlayScale = 1,
	inlayTransparency = 0,
	jewelScale = 1.069,
	rimTransparency = 0.51,
	eyeTransparency = 0.43,
	earTransparency = 0,
	earGlow = 0.75,
	armTransparency = 0.015,
	ringTransparency = 0.28,
	lightBrightness = 0.42,
	lightRange = 8,
}

type Palette = {
	skin: Color3,
	core: Color3,
	gold: Color3,
	jewel: Color3,
	star: Color3,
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
		skin = main:Lerp(SKIN, 0.8),
		core = CORE_OUTER:Lerp(main, 0.1),
		earSkin = main:Lerp(EAR_SKY, 0.8),
		turquoise = Color3.fromHSV(h, 0.50, 0.72),
		-- Neon pushes gold toward lemon. Reserve the brighter gold for the small stars.
		gold = Color3.fromHSV((ah - 0.025) % 1, 0.80, 0.73),
		jewel = Color3.fromHSV((ah - 0.043) % 1, 0.73, 0.70),
		star = Color3.fromHSV((ah - 0.03) % 1, 0.63, 0.95),
		ivory = IVORY:Lerp(accent, 0.15),
		eyes = main:Lerp(Color3.fromRGB(137, 216, 191), 0.94),
	}
end

-- ============================================================================
-- Mesh loading (once per session, never blocks the caller)
-- ============================================================================

local templates: { [string]: MeshPart } = {}
local EYE_SET: { [string]: boolean } = {
	LumiEyes2 = true, LumiEyeRim2 = true, LumiEyeShade3 = true, LumiEyeShine2 = true,
}
local OPTIONAL: { [string]: boolean } = {
	LumiBodyInlay3 = true, LumiBodyInlay2 = true, LumiOrbitFine = true, LumiEarLeft = true, LumiEarInlayLeft = true,
}
local state: "idle" | "loading" | "ready" | "failed" = "idle"
local retryAt = 0
local waiting: { (boolean) -> () } = {}
local RETRY_DELAY = 60
local LOAD_TIMEOUT = 25

local function paintTemplate(id: string): SurfaceAppearance?
	local folder = ReplicatedStorage:FindFirstChild("AstreiaAuraPaints")
	if id == "" or not folder then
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
		local eyesRegistered = true
		for key in EYE_SET do
			if not LumiMeshes.Meshes[key] or LumiMeshes.Meshes[key] == "" then
				eyesRegistered = false
				break
			end
		end
		for key, id in LumiMeshes.Meshes do
			if id ~= "" and not templates[key] and (not EYE_SET[key] or eyesRegistered) then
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
						-- An optional piece that fails only falls back to the older one.
						failed = failed or not (OPTIONAL[key] or EYE_SET[key])
						-- A new inlay that is not available yet uses the original without noise.
					if key ~= "LumiBodyInlay2" and key ~= "LumiBodyInlay3" and not EYE_SET[key] then
						warn("[ASTREIA.Lumi] mesh did not load", key, made)
					end
					end
					pending -= 1
				end)
			end
		end
		local deadline = os.clock() + LOAD_TIMEOUT
		while pending > 0 and os.clock() < deadline do
			task.wait(0.1)
		end
		local missing = 0
		for key in LumiMeshes.Meshes do
			if not templates[key] and not (OPTIONAL[key] or EYE_SET[key]) then
				missing += 1
			end
		end
		local ok = missing == 0 and not failed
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

	-- An invisible box around the figure: the twinkling specks are born on its surface.
	local halo: Part = plain("Part", {
		Name = "Halo",
		Size = Vector3.new(4.4, 4.6, 4.4),
		Transparency = 1,
		Parent = model,
	})

	local parts: { BasePart } = { core, feet, halo }
	local cframes: { CFrame } = { CFrame.identity, CFrame.new(0, FEET_Z, 0), CFrame.new(0, 0.3, 0) }
	local FEET_REST = CFrame.new(0, FEET_Z, 0)
	local HALO_REST = CFrame.new(0, 0.3, 0)

	local function piece(name: string, key: string, rest: CFrame, scale: Vector3?, turnMesh: CFrame?): Piece
		local part = templates[key]:Clone()
		local k = scale or Vector3.one
		part.Name = name
		part.Size = part.MeshSize * k
		part.Parent = model
		local centre = toMesh(CENTRE[key]) * k
		local pose = rest * CFrame.new(centre) * (turnMesh or CFrame.identity)
		table.insert(parts, part)
		table.insert(cframes, pose)
		local p: Piece = { part = part, index = #parts, rest = pose, size = part.Size, centre = centre }
		return p
	end

	-- The painted front and the new etchings face the camera after a mesh-local half turn.
	-- Turn around each MeshPart's bbox centre, not the sculpt's origin, so the inlay seats on both sides.
	local body = piece("Body", "LumiBody", at(Vector3.zero), nil, FACE)
	-- Richest inlay first (constellations all around), then the clean one, then the first sculpt.
	local inlayKey = if templates.LumiBodyInlay3 then "LumiBodyInlay3"
		elseif templates.LumiBodyInlay2 then "LumiBodyInlay2"
		else "LumiBodyInlay"
	local sculptedInlay = inlayKey ~= "LumiBodyInlay"
	local inlayScale = if inlayKey == "LumiBodyInlay3" then LOOK.richInlayScale else LOOK.inlayScale
	local inlay = piece("BodyInlay", inlayKey, at(Vector3.zero), Vector3.one * inlayScale, if sculptedInlay then FACE else nil)
	-- Reverse the tiara about its mesh center to put the crescent on the viewer's left.
	-- Seat the reversed band close to the forehead without carrying its old depth curve forward.
	local jewelSize = V(0.93, 1, 0.34) * LOOK.jewelScale
	local blenderJewelScale = V(jewelSize.X, jewelSize.Z, jewelSize.Y)
	local jewelOffset = V(0.05, 0.002, -0.04) + CENTRE.LumiJewels * (Vector3.one * LOOK.jewelScale - blenderJewelScale)
	local jewels = piece("Jewels", "LumiJewels", at(jewelOffset), jewelSize, FACE)
	local cheeks = piece("Cheeks", "LumiCheeks", at(Vector3.zero), Vector3.one * 1.045)
	local useNewEyes = templates.LumiEyes2 ~= nil and templates.LumiEyeRim2 ~= nil
		and templates.LumiEyeShade3 ~= nil and templates.LumiEyeShine2 ~= nil
	local eyes: Piece
	local eyeShade: Piece
	local eyeShine: Piece
	local eyeRim: Piece? = nil
	if useNewEyes then
		-- As with the newer body sculpt, the imported geometry needs a half turn
		-- around each mesh center. Keep the four layers at their measured offsets.
		local face = at(Vector3.zero)
		eyes = piece("Eyes", "LumiEyes2", face, nil, FACE)
		eyeRim = piece("EyeRim", "LumiEyeRim2", face, nil, FACE)
		eyeShade = piece("EyeShade", "LumiEyeShade3", face, nil, FACE)
		eyeShine = piece("EyeShine", "LumiEyeShine2", face, nil, FACE)
	else
		eyes = piece("Eyes", "LumiEyes", at(EYES_AT), Vector3.new(1, 1.10, 1))
		-- Keep the shade below the eye center. Flatten it about its own center, deliberately
		-- preserving the mesh's front-facing orientation and the normal blink transform.
		local shadeHeight = 0.63
		local shadeOffset = CENTRE.LumiEyeShade.Z * (1 - shadeHeight) - 0.011
		eyeShade = piece("EyeShade", "LumiEyeShade", at(V(0, 0.024, shadeOffset)), V(1, shadeHeight, 1.10))
		local shineScale = V(0.97, 0.84, 1.085 * 0.97)
		local shineOffset = CENTRE.LumiEyeShine * V(0.03, 1.085 * 0.03, 0.16)
		eyeShine = piece("EyeShine", "LumiEyeShine", at(shineOffset), shineScale)
	end
	local heart = piece("Heart", "LumiHeart", at(HEART_AT), Vector3.one * 0.45)
	local onBody = { body, inlay, jewels, cheeks }
	local eyePieces = { eyes, eyeShade, eyeShine }
	if eyeRim then
		table.insert(eyePieces, eyeRim)
	end
	local eyeOrigin = at(if useNewEyes then EYES2_BLINK_PIVOT else EYES_AT).Position

	-- Ears and arms swing around their base joints.
	type Limb = { pieces: { Piece }, hinge: CFrame, side: number }
	local ears: { Limb } = {}
	local mirroredEars = templates.LumiEarLeft ~= nil and templates.LumiEarInlayLeft ~= nil
	for i = 1, 2 do
		local hinge = at(EAR_AT[i], EAR_TURN[i])
		local left = i == 2 and mirroredEars
		local earKey = if left then "LumiEarLeft" else "LumiEar"
		-- The half turn puts the painted gold on the front. Swap the mirrored shells so the bows
		-- and their bbox centres still meet the original rim inlays and the cuff.
		local shellKey = if i == 1 and mirroredEars then "LumiEarLeft" else "LumiEar"
		local shellHinge = hinge * CFrame.new(toMesh(CENTRE[earKey] - CENTRE[shellKey]))
		local ear = piece(if i == 1 then "EarRight" else "EarLeft", shellKey, shellHinge, nil, FACE)
		local earInlay = piece(if i == 1 then "EarInlayRight" else "EarInlayLeft", if left then "LumiEarInlayLeft" else "LumiEarInlay", hinge)
		table.insert(ears, { pieces = { ear, earInlay }, hinge = hinge, side = if i == 1 then 1 else -1 })
	end
	-- The true left ear is mirrored: its outer rim is on its own -X (the turned right ear keeps +X).
	local bow = if mirroredEars then -1 else 1
	local earRingFromEar = CFrame.new(toMesh(Vector3.new(EAR_RING_SPINE.X * bow, EAR_RING_SPINE.Y, EAR_RING_SPINE.Z)))
	local earRing = piece("EarRing", "LumiEarRing", ears[2].hinge * earRingFromEar, EAR_RING_SCALE)
	local arms: { Limb } = {}
	for i = 1, 2 do
		local side = if i == 1 then 1 else -1
		local hinge = at(ARM_AT[i] + V(-0.06 * side, -0.015, -0.025))
		if i == 2 then
			hinge *= ARM_MIRROR
		end
		local arm = piece(if i == 1 then "ArmRight" else "ArmLeft", "LumiArm", hinge, V(0.86, 0.88, 1.06))
		table.insert(arms, { pieces = { arm }, hinge = hinge, side = side })
	end

	-- Two thin orbit rings, each carrying two stars.
	local fine = templates.LumiOrbitFine ~= nil
	local ringKey = if fine then "LumiOrbitFine" else "LumiOrbit"
	local ringScale = Vector3.new(ORBIT_RADIUS, ORBIT_RADIUS * (if fine then ORBIT_THICKNESS.fine else ORBIT_THICKNESS.band), ORBIT_RADIUS)
	type Ring = { piece: Piece, base: CFrame, speed: number }
	local rings: { Ring } = {}
	for i = 1, 2 do
		local base = at(ORBIT_AT, ORBIT_TILT[i])
		if i == 1 then
			base = CFrame.new(base.Position) * GOLD_ORBIT_PITCH * base.Rotation
		end
		local ring = piece(if i == 1 then "OrbitGold" else "OrbitTurquoise", ringKey, base, ringScale)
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
	local function skin(p: Piece, map: string, transparency: number, fallback: string?)
		p.part.Material = Enum.Material.SmoothPlastic
		p.part.Transparency = transparency
		local template = paintTemplate(map) or (if fallback then paintTemplate(fallback) else nil)
		if template then
			template:Clone().Parent = p.part
		end
	end
	skin(body, LumiMeshes.Paints.LumiBodyColor2, LOOK.bodyTransparency, LumiMeshes.Paints.LumiBodyColor)
	inlay.part.Transparency = LOOK.inlayTransparency
	for _, ear in ears do
		skin(ear.pieces[1], LumiMeshes.Paints.LumiEarColor, LOOK.earTransparency)
		ear.pieces[2].part.Transparency = 0.52
	end
	for _, arm in arms do
		-- The old emissive map gives them specks. Their UVs don't fit the painted body.
		skin(arm.pieces[1], LumiMeshes.Paints.LumiBodyPaint, LOOK.armTransparency)
	end
	local glowing = { inlay, jewels, cheeks, eyeShine, heart, earRing }
	for _, limb in ears do
		table.insert(glowing, limb.pieces[2])
	end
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
	-- Half-clear Neon reads as soft light rather than a dark marble or a white disc.
	eyes.part.Material = Enum.Material.Neon
	eyes.part.Transparency = if useNewEyes then 0.27 else LOOK.eyeTransparency
	-- Keep the teal outline and pool satin; Neon turned them into bright cyan tubes.
	eyeShade.part.Material = Enum.Material.SmoothPlastic
	eyeShade.part.Color = if useNewEyes then Color3.fromRGB(124, 207, 217) else EYE_SHADE
	if eyeRim then
		eyeRim.part.Material = Enum.Material.SmoothPlastic
		eyeRim.part.Color = Color3.fromRGB(47, 143, 163)
	end
	local rim: Highlight = plain("Highlight", {
		Name = "Rim",
		Adornee = body.part,
		DepthMode = Enum.HighlightDepthMode.Occluded,
		FillTransparency = 1,
		OutlineTransparency = LOOK.rimTransparency,
		Parent = model,
	})
	-- Roblox draws at most 31 Highlights per client: one per companion, given up when far or on low quality.
	local function outlines(on: boolean)
		rim.Enabled = on
	end
	cheeks.part.Color = ROSE
	eyeShine.part.Color = if useNewEyes then WHITE else Color3.fromRGB(255, 255, 247)

	-- More, smaller gold points rising from the feet, not gold fog over the body.
	local dust: ParticleEmitter = plain("ParticleEmitter", {
		Name = "GoldDust",
		Texture = LumiMeshes.Specks.Dust,
		LightEmission = 1,
		LightInfluence = 0,
		Lifetime = NumberRange.new(1.5, 2.15),
		Rate = 0,
		Speed = NumberRange.new(0.11, 0.39),
		EmissionDirection = Enum.NormalId.Top,
		SpreadAngle = Vector2.new(46, 46),
		Acceleration = Vector3.new(0, 0.14, 0),
		Size = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0.095, 0.025),
			NumberSequenceKeypoint.new(0.6, 0.079, 0.021),
			NumberSequenceKeypoint.new(1, 0),
		}),
		Brightness = 2.55,
		Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.05), NumberSequenceKeypoint.new(0.7, 0.35), NumberSequenceKeypoint.new(1, 1) }),
		Shape = Enum.ParticleEmitterShape.Box,
		ShapeStyle = Enum.ParticleEmitterShapeStyle.Volume,
		Parent = feet,
	})
	local twinkle = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0),
		NumberSequenceKeypoint.new(0.2, 0.2),
		NumberSequenceKeypoint.new(0.35, 0.06),
		NumberSequenceKeypoint.new(0.55, 0.22),
		NumberSequenceKeypoint.new(0.75, 0.08),
		NumberSequenceKeypoint.new(1, 0),
	})
	local drift: ParticleEmitter = plain("ParticleEmitter", {
		Name = "Drift",
		Texture = LumiMeshes.Specks.Glint,
		LightEmission = 1,
		LightInfluence = 0,
		Lifetime = NumberRange.new(2.5, 3.5),
		Rate = 5,
		Speed = NumberRange.new(0, 0.08),
		SpreadAngle = Vector2.new(180, 180),
		Acceleration = Vector3.new(0, 0.12, 0),
		Size = twinkle,
		Brightness = 2,
		Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.2), NumberSequenceKeypoint.new(0.8, 0.3), NumberSequenceKeypoint.new(1, 1) }),
		Shape = Enum.ParticleEmitterShape.Box,
		ShapeStyle = Enum.ParticleEmitterShapeStyle.Surface,
		Parent = halo,
	})
	-- The eyes are a light source in the reference: a small aqua light just in front of them.
	local eyeLightAt = plain("Attachment", { Name = "EyeGlow", Position = eyeOrigin + Vector3.new(0, 0, -0.35), Parent = core })
	local eyeLight: PointLight = plain("PointLight", {
		Name = "EyeLight",
		Range = 1.6,
		Brightness = 1.2,
		Shadows = false,
		Parent = eyeLightAt,
	})
	local glowAt = plain("Attachment", { Name = "SpiritGlow", Position = Vector3.new(0, -0.9, -1.3), Parent = core })
	local light: PointLight = plain("PointLight", {
		Name = "SpiritLight",
		Range = LOOK.lightRange,
		Brightness = LOOK.lightBrightness,
		Shadows = false,
		Parent = glowAt,
	})
	-- A faint cloud of fine gold dust under the feet (one sprite holds hundreds of specks).
	local cloud: ParticleEmitter = plain("ParticleEmitter", {
		Name = "DustCloud",
		Texture = LumiMeshes.Specks.Cloud,
		LightEmission = 1,
		LightInfluence = 0,
		Lifetime = NumberRange.new(3.0, 3.8),
		Speed = NumberRange.new(0, 0.05),
		Rotation = NumberRange.new(0, 360),
		RotSpeed = NumberRange.new(-8, 8),
		Size = NumberSequence.new(2.6),
		Brightness = 0.70,
		ZOffset = -0.55,
		Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 1),
			NumberSequenceKeypoint.new(0.30, 0.51),
			NumberSequenceKeypoint.new(0.67, 0.51),
			NumberSequenceKeypoint.new(1, 1),
		}),
		Parent = feet,
	})
	-- The soft sprite follows the body, but is drawn behind it from every camera angle.
	-- The opaque mesh blocks the hot center, leaving just the pale light around the silhouette.
	local haloAt = plain("Attachment", { Name = "AuraGlow", Position = V(0, 0.48, 0), Parent = core })
	local auraGlow: ParticleEmitter = plain("ParticleEmitter", {
		Name = "AuraGlow",
		Texture = AURA_GLOW,
		LightEmission = 1,
		LightInfluence = 0,
		Brightness = 0.87,
		LockedToPart = true,
		Lifetime = NumberRange.new(4),
		Speed = NumberRange.new(0),
		Size = NumberSequence.new(5.35),
		Squash = NumberSequence.new(0.32),
		Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0.92),
			NumberSequenceKeypoint.new(0.25, 0.67),
			NumberSequenceKeypoint.new(0.75, 0.67),
			NumberSequenceKeypoint.new(1, 0.92),
		}),
		ZOffset = -2.05,
		Parent = haloAt,
	})
	-- Glitter inside the jelly: tiny twinkles born in the body's volume, drawn over its translucent skin.
	local glitter: ParticleEmitter = plain("ParticleEmitter", {
		Name = "Glitter",
		Texture = LumiMeshes.Specks.Glint,
		LightEmission = 1,
		LightInfluence = 0,
		LockedToPart = true,
		Lifetime = NumberRange.new(1.8, 2.8),
		Speed = NumberRange.new(0, 0),
		Rotation = NumberRange.new(0, 90),
		Size = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0),
			NumberSequenceKeypoint.new(0.3, 0.1),
			NumberSequenceKeypoint.new(0.5, 0.04),
			NumberSequenceKeypoint.new(0.7, 0.11),
			NumberSequenceKeypoint.new(1, 0),
		}),
		Brightness = 2,
		ZOffset = 1,
		Shape = Enum.ParticleEmitterShape.Box,
		ShapeStyle = Enum.ParticleEmitterShapeStyle.Volume,
		Parent = body.part,
	})
	-- A camera-facing glint on the forehead star: the sculpted star is too small to bloom on its own,
	-- and this one sprite still reads when the figure is a few pixels wide.
	local browAt = plain("Attachment", { Name = "BrowStar", Position = FACE * toMesh(BROW_STAR_AT), Parent = core })
	local brow: ParticleEmitter = plain("ParticleEmitter", {
		Name = "BrowGlint",
		Texture = LumiMeshes.Specks.Glint,
		LightEmission = 1,
		LightInfluence = 0,
		LockedToPart = true,
		Lifetime = NumberRange.new(1.6, 1.6),
		Speed = NumberRange.new(0, 0),
		Rotation = NumberRange.new(0, 0),
		Size = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0.28),
			NumberSequenceKeypoint.new(0.5, 0.53),
			NumberSequenceKeypoint.new(1, 0.28),
		}),
		Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0.60),
			NumberSequenceKeypoint.new(0.50, 0.18),
			NumberSequenceKeypoint.new(1, 0.60),
		}),
		Brightness = 1.15,
		ZOffset = 0.17,
		Parent = browAt,
	})
	-- Roblox thins out Rate-driven particles on lower graphics settings (in Studio almost none show), so the
	-- emitters stay at Rate 0 and Update emits by hand, at the rates of Lumi's own quality tier.
	type Emission = { emitter: ParticleEmitter, rates: { number }, carry: number }
	local emissions: { Emission } = {
		-- High: about 37 rising specks and 3 cloud sprites at steady state.
		{ emitter = dust, rates = { 17, 10, 5 }, carry = 0 },
		{ emitter = drift, rates = { 5, 3, 0 }, carry = 0 },
		{ emitter = glitter, rates = { 7, 4, 0 }, carry = 0 },
		{ emitter = auraGlow, rates = { 0.5, 0.5, 0.5 }, carry = 1 },
		{ emitter = cloud, rates = { 0.67, 0.5, 0.30 }, carry = 1 },
		{ emitter = brow, rates = { 1 / 1.6, 1 / 1.6, 1 / 1.6 }, carry = 1 },
	}
	for _, e in emissions do
		e.emitter.Rate = 0
	end
	-- One short, ear-locked sparkle over each painted dust cloud.
	local earDusts: { ParticleEmitter } = {}
	local function earDust(parent: BasePart, position: Vector3, texture: string, size: number, brightness: number, clear: number)
		local mount = plain("Attachment", { Name = "EarDust", Position = position, Parent = parent })
		local emitter: ParticleEmitter = plain("ParticleEmitter", {
			Name = "EarGoldDust",
			Texture = texture,
			Rate = 0,
			LockedToPart = true,
			Speed = NumberRange.new(0),
			Lifetime = NumberRange.new(3),
			LightEmission = 1,
			LightInfluence = 0,
			Brightness = brightness,
			ZOffset = 0.06,
			Size = NumberSequence.new(size),
			Transparency = NumberSequence.new({
				NumberSequenceKeypoint.new(0, 1),
				NumberSequenceKeypoint.new(0.25, clear),
				NumberSequenceKeypoint.new(0.75, clear),
				NumberSequenceKeypoint.new(1, 1),
			}),
			Parent = mount,
		})
		table.insert(earDusts, emitter)
		table.insert(emissions, { emitter = emitter, rates = { 0.5, 0.5, 0.5 }, carry = 1 })
	end
	for _, ear in ears do
		local parent = ear.pieces[1].part
		local side = if parent.MeshId == LumiMeshes.Meshes.LumiEarLeft then -1 else 1
		earDust(parent, V(0.071 * side, 0.36, 0.115), LumiMeshes.Specks.Dust, 0.044, 1.65, 0.12)
	end
	local tier = 1

	local function applyColors(newMain: Color3, newAccent: Color3)
		local pal = paletteFor(newMain, newAccent)
		local function roleColor(role: string): Color3
			return if role == "gold" then pal.star elseif role == "turquoise" then pal.turquoise else pal.ivory
		end
		body.part.Color = pal.skin
		rim.OutlineColor = RIM:Lerp(newMain, 0.2)
		-- Keep the baked hues for the default spirit. Equipped star colours only tint the paint lightly.
		local paintTint = if newMain == DEFAULT_MAIN then WHITE else WHITE:Lerp(newMain, 0.2)
		local bodyPaint = body.part:FindFirstChildOfClass("SurfaceAppearance")
		local pale = bodyPaint ~= nil and bodyPaint.Name == "LumiBodyColor2"
		if bodyPaint then
			local baseTint = if pale then PALE_BODY_TINT else BODY_PAINT_TINT
			local glowTint = if pale then PALE_BODY_EMISSIVE else BODY_EMISSIVE_TINT
			bodyPaint.Color = if newMain == DEFAULT_MAIN then baseTint else baseTint:Lerp(newMain, 0.12)
			bodyPaint.EmissiveTint = if newMain == DEFAULT_MAIN then glowTint else glowTint:Lerp(newMain, 0.10)
			bodyPaint.EmissiveStrength = if pale then LOOK.paleBodyGlow else LOOK.bodyGlow
		end
		for _, ear in ears do
			local part = ear.pieces[1].part
			part.Color = pal.earSkin
			local paint = part:FindFirstChildOfClass("SurfaceAppearance")
			if paint then
				paint.Color = paintTint
				paint.EmissiveTint = if newMain == DEFAULT_MAIN then EAR_EMISSIVE_TINT else EAR_EMISSIVE_TINT:Lerp(newMain, 0.12)
				paint.EmissiveStrength = LOOK.earGlow
			end
			ear.pieces[2].part.Color = EAR_RIM
		end
		local pawColor = if pale then PALE_PAW else PAW
		if newMain ~= DEFAULT_MAIN then
			pawColor = pawColor:Lerp(newMain, 0.12)
		end
		for _, arm in arms do
			local part = arm.pieces[1].part
			part.Color = pawColor
			local paint = part:FindFirstChildOfClass("SurfaceAppearance")
			if paint then
				paint.Color = pawColor
				paint.EmissiveTint = pawColor
				paint.EmissiveStrength = LOOK.armGlow
			end
		end
		-- Keep enough ivory in the Neon to stand out without an extra outline over the paint.
		inlay.part.Color = INLAY_IVORY:Lerp(newAccent, 0.025)
		local eyeGlow = Color3.fromRGB(154, 222, 213)
		eyes.part.Color = if useNewEyes then eyeGlow:Lerp(newMain, if newMain == DEFAULT_MAIN then 0 else 0.08) else pal.eyes
		jewels.part.Color = pal.jewel
		earRing.part.Color = pal.jewel
		heart.part.Color = pal.jewel:Lerp(pal.star, 0.28)
		rings[1].piece.part.Color = pal.gold
		rings[2].piece.part.Color = pal.turquoise
		for _, s in stars do
			s.piece.part.Color = roleColor(s.role)
		end
		for _, s in loose do
			s.piece.part.Color = roleColor(s.role)
		end
		dust.Color = ColorSequence.new(Color3.fromRGB(255, 158, 53):Lerp(pal.star, 0.2), pal.ivory)
		cloud.Color = ColorSequence.new(Color3.fromRGB(245, 157, 58):Lerp(pal.star, 0.18))
		for _, emitter in earDusts do
			emitter.Color = ColorSequence.new(Color3.fromRGB(255, 153, 43):Lerp(pal.star, 0.25))
		end
		brow.Color = ColorSequence.new(Color3.fromRGB(255, 230, 182):Lerp(pal.ivory, 0.18))
		glitter.Color = ColorSequence.new(pal.ivory, pal.star)
		auraGlow.Color = ColorSequence.new(Color3.fromRGB(166, 223, 226):Lerp(pal.core, 0.18))
		drift.Color = ColorSequence.new(pal.ivory, pal.gold)
		light.Color = pal.skin
		eyeLight.Color = pal.eyes:Lerp(Color3.new(1, 1, 1), 0.5)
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
		tier = if quality == "high" then 1 elseif quality == "medium" then 2 else 3
		outlines(sized and quality ~= "low")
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
			cframes[3] = cf * HALO_REST

			local camera = Workspace.CurrentCamera
			local camPos = if camera then camera.CFrame.Position else nil
			local far = camPos == nil or (camPos - newPos).Magnitude > FAR
			if far then
				-- Too far to see the small motions: the whole figure moves rigidly.
				if sized then
					sized = false
					resetSizes()
					outlines(false)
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
					for _, p in limb.pieces do
						cframes[p.index] = cf * p.rest
					end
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
				outlines(quality ~= "low")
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

			-- Heart: pulses and slowly spins over the painted belly.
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
					cframes[p.index] = cf * hinge * limb.hinge:ToObjectSpace(p.rest)
					end
					if limb.side < 0 then
					cframes[earRing.index] = cf * hinge * earRingFromEar * CFrame.new(earRing.centre)
				end
			end

			-- Arms sway slightly (and lift on a cheer).
			for _, limb in arms do
				local wave = math.sin(safeT * 1.9 + limb.side) * 0.08 + armLift
				local hinge = CFrame.new(limb.hinge.Position * k) * CFrame.Angles(0, 0, -wave * limb.side) * limb.hinge.Rotation
				for _, p in limb.pieces do
					cframes[p.index] = cf * hinge * CFrame.new(p.centre)
				end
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

			-- Up close the sculpted forehead star reads on its own: the glint only helps from afar.
			local camDist = if camPos then (camPos - newPos).Magnitude else math.huge
			for _, e in emissions do
				if e.emitter == brow and camDist < BROW_GLINT_NEAR then
					continue
				end
				e.carry += e.rates[tier] * safeDt
				if e.carry >= 1 then
					local n = math.floor(e.carry)
					e.carry -= n
					e.emitter:Emit(n)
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
				dust:Emit(5)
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
	for i = 4, #parts do
		parts[i].CFrame = cframes[i]
	end
	return companion
end

return LumiSpirit
