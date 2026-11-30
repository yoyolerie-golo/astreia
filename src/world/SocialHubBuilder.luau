--!strict
--[[
	ASTREIA - SocialHubBuilder (V3 Phase 3)
	Builds the social hub on the Sanctuary island (called by MapBuilder.Build):

	  SanctuaryIsle.SocialHub
	    Monolith_Stardust / Monolith_Rarity / Monolith_Index
	        Mossy stone monoliths in an arc south of the plaza, each with a
	        "Screen" part (attribute LeaderboardCategory). The client
	        (HubMonoliths.client) mounts a holographic SurfaceGui on it and
	        fills it from GetLeaderboards.
	    CelestialShop
	        Glowing stall west of the plaza: striped canopy, counter with an
	        orrery, 8 floating display pedestals (one per Net / Lantern, model
	        attribute EquipmentId) and a ProximityPrompt named
	        "CelestialShopPrompt" that ShopUI.client listens to.

	Compatibility rules (same as MapBuilder):
	  - Every part is CanQuery = false, so the servers' downward raycasts
	    (stars, steles, boards, comets) never land on the hub.
	  - Areas returned by SocialHubBuilder.Reserved() are added to MapBuilder's
	    reserved list, so flora and rim rocks keep them clear.
	  - Floating decor uses AstreiaFloat / AstreiaSpin (WorldAmbience.client).

	Usage (normally automatic through MapBuilder.Build):
		require(<AstreiaWorld>.SocialHubBuilder).Build(sanctuaryIslandConfig, sanctuaryModel)
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config")) :: any

local SocialHubBuilder = {}

-- ============================================================================
-- Layout & palette
-- ============================================================================

-- Offsets from the Sanctuary centre (Y ignored). South arc behind the spawn
-- (spawn at +42 Z, wishing well at +24 Z, boards at ±22 / +28).
local MONOLITHS = {
	{ category = "Stardust", offset = Vector3.new(-24, 0, 58), height = 24, accent = Color3.fromRGB(110, 226, 255) },
	{ category = "Rarity", offset = Vector3.new(0, 0, 63), height = 28, accent = Color3.fromRGB(255, 206, 120) },
	{ category = "Index", offset = Vector3.new(24, 0, 58), height = 24, accent = Color3.fromRGB(255, 206, 120) },
}

-- West of the plaza (daily shrine at -28 / -4, Spire stele further north).
local SHOP_OFFSET = Vector3.new(-62, 0, 18)
local SHOP_RADIUS = 16

local C = {
	RockDark = Color3.fromRGB(46, 40, 72),
	RockMid = Color3.fromRGB(70, 60, 104),
	RockLight = Color3.fromRGB(104, 92, 142),
	StonePale = Color3.fromRGB(176, 168, 204),
	Moss = Color3.fromRGB(78, 122, 86),
	MossLight = Color3.fromRGB(112, 156, 104),
	Brass = Color3.fromRGB(214, 168, 96),
	Gold = Color3.fromRGB(255, 206, 120),
	Holo = Color3.fromRGB(110, 190, 255),
	ScreenGlass = Color3.fromRGB(12, 20, 46),
	Wood = Color3.fromRGB(110, 78, 66),
	Canopy = Color3.fromRGB(78, 52, 140),
	CanopyLight = Color3.fromRGB(232, 218, 252),
	Cloth = Color3.fromRGB(58, 40, 112),
}

type Props = { [string]: any }

-- ============================================================================
-- Helpers
-- ============================================================================

local function make(className: string, props: Props): any
	local instance = Instance.new(className)
	local parent = props.Parent
	for key, value in props do
		if key ~= "Parent" then
			(instance :: any)[key] = value
		end
	end
	if instance:IsA("BasePart") then
		instance.Anchored = true
		instance.CanQuery = false
		instance.CanTouch = false
		instance.TopSurface = Enum.SurfaceType.Smooth
		instance.BottomSurface = Enum.SurfaceType.Smooth
		if props.CanCollide == nil then
			instance.CanCollide = false
		end
	end
	instance.Parent = parent
	return instance
end

local function part(parent: Instance, name: string, size: Vector3, cf: CFrame, color: Color3, material: Enum.Material, extra: Props?): BasePart
	local props: Props = {
		Name = name,
		Size = size,
		CFrame = cf,
		Color = color,
		Material = material,
		Parent = parent,
	}
	if extra then
		for k, v in extra do
			props[k] = v
		end
	end
	return make("Part", props)
end

local function cylinder(parent: Instance, name: string, height: number, diameter: number, cf: CFrame, color: Color3, material: Enum.Material, extra: Props?): BasePart
	local props: Props = { Shape = Enum.PartType.Cylinder }
	if extra then
		for k, v in extra do
			props[k] = v
		end
	end
	-- Cylinder axis is X: rotate so it stands upright.
	return part(parent, name, Vector3.new(height, diameter, diameter), cf * CFrame.Angles(0, 0, math.rad(90)), color, material, props)
end

local function neon(parent: Instance, name: string, size: Vector3, cf: CFrame, color: Color3, transparency: number?): BasePart
	return part(parent, name, size, cf, color, Enum.Material.Neon, { Transparency = transparency or 0, CastShadow = false })
end

local function light(parent: Instance, color: Color3, range: number, brightness: number)
	make("PointLight", { Color = color, Range = range, Brightness = brightness, Shadows = false, Parent = parent })
end

local function model(name: string, parent: Instance): Model
	local m = Instance.new("Model")
	m.Name = name
	m:SetAttribute("AstreiaBuilt", true)
	m.Parent = parent
	return m
end

-- Ring of small neon segments lying flat (rune circle).
local function runeRing(parent: Instance, center: CFrame, radius: number, count: number, color: Color3, transparency: number)
	for i = 1, count do
		local a = (i / count) * math.pi * 2
		local len = (2 * math.pi * radius / count) * 0.62
		neon(parent, "Rune", Vector3.new(len, 0.06, 0.22), center * CFrame.Angles(0, -a, 0) * CFrame.new(0, 0, -radius) * CFrame.Angles(0, math.rad(90), 0), color, transparency)
	end
end

local function sparkles(parent: BasePart, color: Color3, rate: number, spread: Vector2)
	make("ParticleEmitter", {
		Name = "Sparkles",
		Texture = "rbxasset://textures/particles/sparkles_main.dds",
		Color = ColorSequence.new(color),
		LightEmission = 1,
		LightInfluence = 0,
		Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0), NumberSequenceKeypoint.new(0.3, 0.35), NumberSequenceKeypoint.new(1, 0) }),
		Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 1), NumberSequenceKeypoint.new(0.3, 0.2), NumberSequenceKeypoint.new(1, 1) }),
		Lifetime = NumberRange.new(2.5, 4),
		Rate = rate,
		Speed = NumberRange.new(0.6, 1.4),
		SpreadAngle = spread,
		Acceleration = Vector3.new(0, 0.4, 0),
		Parent = parent,
	})
end

-- Pivot a model at its bounding-box centre, then place it there.
local function centerAt(m: Model, cf: CFrame)
	local box = m:GetBoundingBox()
	if m.PrimaryPart then
		m.PrimaryPart.PivotOffset = m.PrimaryPart.CFrame:ToObjectSpace(box)
	else
		m.WorldPivot = box
	end
	m:PivotTo(cf)
end

local function sanitize(m: Model)
	for _, d in m:GetDescendants() do
		if d:IsA("BasePart") then
			d.Anchored = true
			d.CanCollide = false
			d.CanQuery = false
			d.CanTouch = false
		elseif d:IsA("Script") or d:IsA("LocalScript") then
			d:Destroy()
		end
	end
end

local function loadAssetModels(): any
	local module = script.Parent and script.Parent:FindFirstChild("AssetModels")
	if not module or not module:IsA("ModuleScript") then
		return nil
	end
	local ok, result = pcall(require, module)
	return if ok then result else nil
end

-- ============================================================================
-- Shared shapes
-- ============================================================================

-- Ellipsoid (Block + SpecialMesh Sphere: Ball parts must be uniform).
local function blob(parent: Instance, name: string, size: Vector3, cf: CFrame, color: Color3, material: Enum.Material, extra: Props?): BasePart
	local p = part(parent, name, size, cf, color, material, extra)
	make("SpecialMesh", { MeshType = Enum.MeshType.Sphere, Parent = p })
	return p
end

local function moss(parent: Instance, cf: CFrame, size: Vector3, rng: Random)
	blob(parent, "Moss", size, cf, C.Moss:Lerp(C.MossLight, rng:NextNumber()), Enum.Material.Grass, { CastShadow = false })
end

-- Small four-point neon star (two crossed thin blocks).
local function neonStar(parent: Instance, cf: CFrame, size: number, color: Color3)
	neon(parent, "StarA", Vector3.new(size, size * 0.28, size * 0.28), cf * CFrame.Angles(0, 0, math.rad(45)), color)
	neon(parent, "StarB", Vector3.new(size * 0.28, size, size * 0.28), cf * CFrame.Angles(0, 0, math.rad(45)), color)
end

-- ============================================================================
-- Monoliths (reference art: rough mossy standing stones, floating holo
-- leaderboard with a glowing frame, trophy above, light beam from a ground
-- projector)
-- ============================================================================

local function trophy(parent: Instance, cf: CFrame, color: Color3)
	local t = model("Trophy", parent)
	t:SetAttribute("AstreiaFloat", 0.5)
	t:SetAttribute("AstreiaSpin", 35)
	cylinder(t, "Foot", 0.35, 1.5, cf * CFrame.new(0, -1.35, 0), color, Enum.Material.Neon)
	cylinder(t, "Stem", 0.9, 0.35, cf * CFrame.new(0, -0.8, 0), color, Enum.Material.Neon)
	blob(t, "Cup", Vector3.new(1.7, 1.5, 1.7), cf * CFrame.new(0, 0.15, 0), color, Enum.Material.Neon)
	cylinder(t, "Rim", 0.2, 1.9, cf * CFrame.new(0, 0.75, 0), Color3.new(1, 1, 1):Lerp(color, 0.4), Enum.Material.Neon)
	for side = -1, 1, 2 do
		part(t, "Handle", Vector3.new(0.18, 0.9, 0.18), cf * CFrame.new(side * 1.0, 0.2, 0) * CFrame.Angles(0, 0, math.rad(side * 25)), color, Enum.Material.Neon)
	end
	local core = t:FindFirstChild("Cup") :: BasePart
	light(core, color, 16, 1.4)
	return t
end

local function buildMonolith(parent: Instance, spec: any, base: CFrame, rng: Random)
	local m = model("Monolith_" .. spec.category, parent)
	m:SetAttribute("AstreiaRole", "LeaderboardMonolith")
	m:SetAttribute("LeaderboardCategory", spec.category)

	local H, T = spec.height, 4.2
	local accent: Color3 = spec.accent

	-- Flagstones around the foot (walkable)
	for i = 1, 7 do
		local a = (i / 7) * math.pi * 2 + rng:NextNumber(-0.25, 0.25)
		local r = rng:NextNumber(4.5, 7.5)
		local s = rng:NextNumber(2.6, 4.2)
		part(m, "Flagstone", Vector3.new(s, 0.5, s * rng:NextNumber(0.6, 0.9)), base * CFrame.new(math.cos(a) * r, 0.2, math.sin(a) * r + 0.8) * CFrame.Angles(0, rng:NextNumber(0, 6), 0),
			C.StonePale:Lerp(C.RockLight, rng:NextNumber(0.3, 0.8)), Enum.Material.Slate, { CanCollide = true })
	end

	-- Rough standing stone: 4 stacked, slightly twisted blocks, narrowing up
	local y = 0
	local segments = 4
	for i = 1, segments do
		local h = H / segments + rng:NextNumber(-0.4, 0.4)
		local w = 10.4 - i * 0.7 + rng:NextNumber(-0.4, 0.4)
		local cf = base * CFrame.new(rng:NextNumber(-0.35, 0.35), y + h / 2, 1.2)
			* CFrame.Angles(rng:NextNumber(-0.03, 0.03), rng:NextNumber(-0.06, 0.06), rng:NextNumber(-0.04, 0.04))
		part(m, "Stone", Vector3.new(w, h + 0.4, T + rng:NextNumber(-0.3, 0.3)), cf, C.RockMid:Lerp(C.RockLight, rng:NextNumber(0.05, 0.35)), Enum.Material.Slate, { CanCollide = true })
		-- chipped corner chunks
		if rng:NextNumber() < 0.7 then
			local side = if rng:NextNumber() < 0.5 then -1 else 1
			part(m, "Chunk", Vector3.new(1.6, h * 0.6, T * 0.8), cf * CFrame.new(side * (w / 2 + 0.2), rng:NextNumber(-1, 1), 0) * CFrame.Angles(0, 0, side * 0.12),
				C.RockMid:Lerp(C.RockDark, 0.3), Enum.Material.Slate)
		end
		y += h
	end
	local topW = 10.4 - segments * 0.7
	-- Rounded top + heavy moss cap dripping down
	blob(m, "Crown", Vector3.new(topW + 0.4, 3.2, T + 0.2), base * CFrame.new(0, y, 1.2), C.RockMid:Lerp(C.RockLight, 0.2), Enum.Material.Slate)
	moss(m, base * CFrame.new(0, y + 0.6, 1.2), Vector3.new(topW + 1.4, 2.4, T + 1.2), rng)
	moss(m, base * CFrame.new(rng:NextNumber(-1.5, 1.5), y + 1.2, 1.0), Vector3.new(topW * 0.7, 1.8, T * 0.9), rng)
	for i = 1, 6 do
		local x = rng:NextNumber(-topW / 2, topW / 2)
		local len = rng:NextNumber(2, 6)
		local face = if i % 2 == 0 then -1 else 1
		moss(m, base * CFrame.new(x, y - len / 2 + 0.6, 1.2 + face * (T / 2 + 0.05)), Vector3.new(rng:NextNumber(0.9, 1.8), len, 0.45), rng)
	end
	-- Side moss and a few glowing flowers at the foot
	for i = 1, 4 do
		local side = if i % 2 == 0 then 1 else -1
		moss(m, base * CFrame.new(side * (5 - i * 0.2), rng:NextNumber(2, H * 0.7), 1.2), Vector3.new(0.5, rng:NextNumber(2, 4), rng:NextNumber(2, 3.4)), rng)
	end
	for _ = 1, 8 do
		local p = base * CFrame.new(rng:NextNumber(-6, 6), 0.35, rng:NextNumber(-3.5, -1.2))
		neon(m, "Firefly", Vector3.new(0.3, 0.3, 0.3), p * CFrame.Angles(0, rng:NextNumber(0, 3), 0), Color3.fromRGB(255, 240, 170), 0.1)
	end

	-- Floating holo screen in front of the stone
	local screenW, screenH = 8.6, 11
	local frontZ = 1.2 - T / 2
	local screenY = 5.2 + screenH / 2
	local screenZ = frontZ - 1.1
	local screen = part(m, "Screen", Vector3.new(screenW, screenH, 0.15), base * CFrame.new(0, screenY, screenZ), C.ScreenGlass, Enum.Material.Glass, {
		Transparency = 0.15,
		CastShadow = false,
	})
	screen:SetAttribute("LeaderboardCategory", spec.category)
	screen:SetAttribute("AccentColor", accent)
	make("SurfaceLight", { Face = Enum.NormalId.Front, Color = C.Holo, Brightness = 1, Range = 16, Angle = 120, Shadows = false, Parent = screen })
	-- Soft halo plate behind the screen
	neon(m, "HoloHalo", Vector3.new(screenW + 1.6, screenH + 1.6, 0.05), base * CFrame.new(0, screenY, screenZ + 0.25), C.Holo, 0.82)
	-- Glowing frame (cyan, with gold corners)
	local t, fz = 0.28, screenZ - 0.1
	neon(m, "FrameTop", Vector3.new(screenW + t * 2, t, 0.18), base * CFrame.new(0, screenY + screenH / 2 + t / 2, fz), C.Holo)
	neon(m, "FrameBottom", Vector3.new(screenW + t * 2, t, 0.18), base * CFrame.new(0, screenY - screenH / 2 - t / 2, fz), C.Holo)
	neon(m, "FrameLeft", Vector3.new(t, screenH, 0.18), base * CFrame.new(-screenW / 2 - t / 2, screenY, fz), C.Holo)
	neon(m, "FrameRight", Vector3.new(t, screenH, 0.18), base * CFrame.new(screenW / 2 + t / 2, screenY, fz), C.Holo)
	for _, corner in { Vector2.new(-1, -1), Vector2.new(1, -1), Vector2.new(-1, 1), Vector2.new(1, 1) } do
		neon(m, "Gem", Vector3.new(0.6, 0.6, 0.25), base * CFrame.new(corner.X * (screenW / 2 + t / 2), screenY + corner.Y * (screenH / 2 + t / 2), fz - 0.05) * CFrame.Angles(0, 0, math.rad(45)), accent)
	end

	-- Trophy floating above the screen
	trophy(m, base * CFrame.new(0, screenY + screenH / 2 + 2.6, screenZ), accent)

	-- Ground projector + light beam fanning up to the screen
	local projector = cylinder(m, "Projector", 0.3, 1.6, base * CFrame.new(0, 0.5, screenZ - 0.4), C.Holo, Enum.Material.Neon)
	local a0 = make("Attachment", { Name = "BeamFrom", Parent = projector })
	local a1 = make("Attachment", { Name = "BeamTo", Parent = projector })
	a1.WorldPosition = (base * CFrame.new(0, screenY - screenH / 2, screenZ - 0.2)).Position
	make("Beam", {
		Name = "HoloBeam",
		Attachment0 = a0,
		Attachment1 = a1,
		Color = ColorSequence.new(C.Holo, Color3.fromRGB(190, 236, 255)),
		Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.35), NumberSequenceKeypoint.new(1, 0.88) }),
		LightEmission = 1,
		LightInfluence = 0,
		Width0 = 1.2,
		Width1 = screenW * 0.9,
		FaceCamera = true,
		Segments = 6,
		Parent = projector,
	})
	sparkles(projector, C.Holo, 3, Vector2.new(15, 15))
	runeRing(m, base * CFrame.new(0, 0.48, screenZ - 0.4), 1.6, 10, C.Holo, 0.3)

	return m
end

-- ============================================================================
-- Celestial shop (reference art: rustic wooden stall, mossy plank roof,
-- fairy-light garlands, shelves of glowing jars, hanging glowing nets,
-- lanterns on the counter, barrels and crates)
-- ============================================================================

local WOOD_DARK = Color3.fromRGB(86, 60, 48)
local WOOD_LIGHT = Color3.fromRGB(140, 104, 78)
local BULB = Color3.fromRGB(255, 222, 150)

-- One display = an invisible "Column" anchor (ShopUI camera/labels use its
-- top), a "Halo" ring (highlighted by ShopUI) and the floating "Item" model.
-- ViewDir (world) tells ShopUI where to put the camera.
local function buildDisplay(parent: Instance, item: any, itemCf: CFrame, viewDir: Vector3, hanging: boolean, AssetModels: any)
	local display = model("Display_" .. item.Id, parent)
	display:SetAttribute("EquipmentId", item.Id)
	display:SetAttribute("ViewDir", viewDir.Unit)

	local anchor = cylinder(display, "Column", 0.2, 0.2, itemCf * CFrame.new(0, -2.7, 0), C.Wood, Enum.Material.Wood)
	anchor.Transparency = 1

	local halo = neon(display, "Halo", Vector3.new(0.1, 2.4, 2.4), itemCf * CFrame.new(0, if hanging then -1.7 else -1.25, 0) * CFrame.Angles(0, 0, math.rad(90)), item.Color, 0.55)
	halo.Shape = Enum.PartType.Cylinder

	local floater: Model? = nil
	if AssetModels then
		local ok, built = pcall(function()
			return if item.Category == "Net" then AssetModels.BuildNet(item.Id) else AssetModels.BuildLantern(item.Id)
		end)
		if ok and built then
			floater = built
		end
	end
	if floater then
		sanitize(floater)
		local _, size = floater:GetBoundingBox()
		local target = if item.Category == "Net" then 3.4 else 2.3
		local biggest = math.max(size.X, size.Y, size.Z)
		if biggest > 0 then
			floater:ScaleTo(floater:GetScale() * target / biggest)
		end
		centerAt(floater, itemCf)
	else
		local fallback = model("Item", display)
		local orb = neon(fallback, "Core", Vector3.new(1.4, 1.4, 1.4), itemCf, item.Color)
		orb.Shape = Enum.PartType.Ball
		fallback.PrimaryPart = orb
		floater = fallback
	end
	local itemModel = floater :: Model
	itemModel.Name = "Item"
	itemModel:SetAttribute("AstreiaFloat", if hanging then 0.25 else 0.15)
	itemModel:SetAttribute("AstreiaSpin", if hanging then 18 else 22)
	itemModel.Parent = display

	if hanging then
		-- Glowing net "wireframe" cage around hanging nets, like the reference
		local cage = model("Cage", display)
		cage:SetAttribute("AstreiaSpin", -10)
		for i = 1, 8 do
			local a = i / 8 * math.pi * 2
			neon(cage, "Strand", Vector3.new(0.06, 3.6, 0.06), itemCf * CFrame.Angles(0, a, 0) * CFrame.new(0, 0, -1.5) * CFrame.Angles(math.rad(-12), 0, 0), C.Holo, 0.45)
		end
		for _, yy in { -1.4, 0, 1.4 } do
			for i = 1, 16 do
				local a = i / 16 * math.pi * 2
				local r = 1.5 - math.abs(yy) * 0.18
				neon(cage, "Knot", Vector3.new(0.12, 0.12, 0.12), itemCf * CFrame.new(math.cos(a) * r, yy, math.sin(a) * r), C.Holo, 0.3)
			end
		end
	end

	local glow = make("Part", { Name = "Glow", Size = Vector3.new(0.2, 0.2, 0.2), CFrame = itemCf, Transparency = 1, Parent = display })
	light(glow, item.Color, 9, 1.1)
	return display
end

local function garland(parent: Instance, from: Vector3, to: Vector3, sag: number, spacing: number)
	local length = (to - from).Magnitude
	local count = math.max(2, math.floor(length / spacing))
	local prev: Vector3? = nil
	for i = 0, count do
		local t = i / count
		local p = from:Lerp(to, t) - Vector3.new(0, sag * 4 * t * (1 - t), 0)
		local bulb = neon(parent, "Bulb", Vector3.new(0.32, 0.32, 0.32), CFrame.new(p - Vector3.new(0, 0.18, 0)), BULB, 0.05)
		bulb.Shape = Enum.PartType.Ball
		if i % 4 == 0 then
			light(bulb, BULB, 7, 0.7)
		end
		if prev then
			local mid = (prev + p) / 2
			local d = (p - prev).Magnitude
			part(parent, "Wire", Vector3.new(0.05, 0.05, d), CFrame.lookAt(mid, p), Color3.fromRGB(40, 34, 30), Enum.Material.SmoothPlastic, { CastShadow = false })
		end
		prev = p
	end
end

local function barrel(parent: Instance, cf: CFrame, rng: Random)
	cylinder(parent, "Barrel", 2.4, 1.9, cf * CFrame.new(0, 1.2, 0), WOOD_LIGHT:Lerp(WOOD_DARK, rng:NextNumber()), Enum.Material.WoodPlanks, { CanCollide = true })
	for _, yy in { 0.45, 1.95 } do
		cylinder(parent, "Hoop", 0.18, 2.0, cf * CFrame.new(0, yy, 0), Color3.fromRGB(70, 64, 70), Enum.Material.Metal)
	end
	-- Glowing stars piled on top
	for i = 1, 3 do
		local orb = neon(parent, "StarPile", Vector3.new(0.5, 0.5, 0.5), cf * CFrame.new(math.cos(i * 2.1) * 0.45, 2.5, math.sin(i * 2.1) * 0.45), if i == 2 then C.Holo else C.Gold, 0.05)
		orb.Shape = Enum.PartType.Ball
	end
end

local function buildShop(parent: Instance, base: CFrame, AssetModels: any, rng: Random)
	local shop = model("CelestialShop", parent)
	shop:SetAttribute("AstreiaRole", "CelestialShop")

	-- Wooden deck (ShopUI uses "Platform" as the stall centre)
	local floorY = 0.8
	part(shop, "Platform", Vector3.new(22, floorY, 15), base * CFrame.new(0, floorY / 2, 1), WOOD_DARK, Enum.Material.WoodPlanks, { CanCollide = true })
	for i = -3, 3 do
		part(shop, "PlankEdge", Vector3.new(22, 0.06, 0.12), base * CFrame.new(0, floorY + 0.01, 1 + i * 2.1), Color3.fromRGB(50, 36, 30), Enum.Material.Wood)
	end
	-- Stone step in front
	part(shop, "Step", Vector3.new(10, 0.4, 2.4), base * CFrame.new(0, 0.2, -7.6), C.StonePale:Lerp(C.RockLight, 0.5), Enum.Material.Slate, { CanCollide = true })

	-- Posts + top beams
	local postH = 10
	for _, p in { Vector2.new(-9.5, -5.5), Vector2.new(9.5, -5.5), Vector2.new(-9.5, 6.5), Vector2.new(9.5, 6.5) } do
		part(shop, "Post", Vector3.new(1.1, postH, 1.1), base * CFrame.new(p.X, floorY + postH / 2, p.Y) * CFrame.Angles(0, rng:NextNumber(-0.05, 0.05), 0), WOOD_LIGHT, Enum.Material.Wood, { CanCollide = true })
	end
	for _, z in { -5.5, 6.5 } do
		part(shop, "Beam", Vector3.new(21, 0.9, 0.9), base * CFrame.new(0, floorY + postH - 0.2, z), WOOD_DARK, Enum.Material.Wood)
	end
	for side = -1, 1, 2 do
		part(shop, "Brace", Vector3.new(0.5, 3, 0.5), base * CFrame.new(side * 8.4, floorY + postH - 1.4, -5.5) * CFrame.Angles(0, 0, math.rad(side * 45)), WOOD_DARK, Enum.Material.Wood)
	end

	-- Plank roof: two slopes from a ridge along X, overhanging the posts
	local ridgeY = floorY + postH + 3.6
	local ridgeZ = 0.5
	local slope = math.rad(28)
	local slopeLen = 8.6
	local roofW = 25
	local eaveY = ridgeY - math.sin(slope) * slopeLen
	for side = -1, 1, 2 do
		local tilt = CFrame.Angles(side * slope, 0, 0)
		local planks = 6
		for i = 1, planks do
			local d = (i - 0.5) * slopeLen / planks
			local cf = base * CFrame.new(rng:NextNumber(-0.3, 0.3), ridgeY, ridgeZ) * tilt * CFrame.new(0, -0.15, side * d)
			part(shop, "RoofPlank", Vector3.new(roofW + rng:NextNumber(-0.6, 0.6), 0.35, slopeLen / planks + 0.15), cf, WOOD_LIGHT:Lerp(WOOD_DARK, rng:NextNumber(0.2, 0.9)), Enum.Material.WoodPlanks, { CastShadow = true })
		end
		-- moss clumps on the roof
		for _ = 1, 4 do
			local d = rng:NextNumber(1, slopeLen - 1)
			moss(shop, base * CFrame.new(rng:NextNumber(-11, 11), ridgeY, ridgeZ) * tilt * CFrame.new(0, 0.2, side * d), Vector3.new(rng:NextNumber(2, 4), 0.7, rng:NextNumber(1.5, 2.5)), rng)
		end
	end
	part(shop, "Ridge", Vector3.new(roofW + 0.6, 0.6, 0.6), base * CFrame.new(0, ridgeY + 0.05, ridgeZ), WOOD_DARK, Enum.Material.Wood)
	local frontEaveZ = ridgeZ - math.cos(slope) * slopeLen
	local backEaveZ = ridgeZ + math.cos(slope) * slopeLen

	-- Fairy-light garlands: front eave, sides, and a criss-cross under the roof
	local lights = model("FairyLights", shop)
	local half = roofW / 2 - 0.4
	local fe = function(x: number, z: number): Vector3
		return (base * CFrame.new(x, eaveY - 0.3, z)).Position
	end
	garland(lights, fe(-half, frontEaveZ + 0.3), fe(0, frontEaveZ + 0.3), 0.9, 0.9)
	garland(lights, fe(0, frontEaveZ + 0.3), fe(half, frontEaveZ + 0.3), 0.9, 0.9)
	garland(lights, fe(-half, frontEaveZ + 0.3), fe(-half, backEaveZ - 0.3), 1.0, 1.0)
	garland(lights, fe(half, frontEaveZ + 0.3), fe(half, backEaveZ - 0.3), 1.0, 1.0)
	garland(lights, fe(-8, -5), fe(8, 6), 1.4, 1.2)

	-- Hanging sign under the front eave
	local sign = part(shop, "Sign", Vector3.new(9, 1.8, 0.35), base * CFrame.new(0, eaveY - 2.6, -5.9), WOOD_LIGHT, Enum.Material.Wood, { CastShadow = false })
	for side = -1, 1, 2 do
		part(shop, "SignRope", Vector3.new(0.08, 1.6, 0.08), base * CFrame.new(side * 3.8, eaveY - 1.0, -5.9), Color3.fromRGB(200, 180, 140), Enum.Material.Fabric)
	end
	local gui = make("SurfaceGui", {
		Name = "SignGui",
		Face = Enum.NormalId.Front,
		SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud,
		PixelsPerStud = 40,
		LightInfluence = 0,
		Brightness = 1.4,
		MaxDistance = 220,
		Parent = sign,
	})
	make("TextLabel", {
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
		FontFace = Font.fromEnum(Enum.Font.Antique),
		Text = "ÉCHOPPE CÉLESTE",
		TextScaled = true,
		TextColor3 = Color3.fromRGB(255, 230, 160),
		TextStrokeColor3 = Color3.fromRGB(50, 30, 20),
		TextStrokeTransparency = 0.2,
		Parent = gui,
	})

	-- Back wall with three shelves of glowing jars and star plushies
	part(shop, "BackWall", Vector3.new(19, postH - 0.5, 0.5), base * CFrame.new(0, floorY + (postH - 0.5) / 2, 6.6), WOOD_DARK, Enum.Material.WoodPlanks, { CanCollide = true })
	local jarColors = { C.Holo, Color3.fromRGB(255, 150, 210), C.Gold, Color3.fromRGB(150, 255, 200), Color3.fromRGB(190, 150, 255) }
	for s, shelfY in { 3.2, 5.6, 8.0 } do
		local shelfCf = base * CFrame.new(0, floorY + shelfY, 5.6)
		part(shop, "Shelf", Vector3.new(17.5, 0.3, 1.6), shelfCf, WOOD_LIGHT, Enum.Material.Wood)
		local x = -8
		while x < 8 do
			local kind = rng:NextInteger(1, 4)
			local color = jarColors[rng:NextInteger(1, #jarColors)]
			if kind <= 2 then
				local h = rng:NextNumber(0.8, 1.4)
				cylinder(shop, "Jar", h, 0.8, shelfCf * CFrame.new(x, 0.15 + h / 2, 0), Color3.fromRGB(220, 230, 255), Enum.Material.Glass, { Transparency = 0.55 })
				local jarGlow = cylinder(shop, "JarGlow", h * 0.7, 0.55, shelfCf * CFrame.new(x, 0.15 + h * 0.38, 0), color, Enum.Material.Neon)
				cylinder(shop, "Cork", 0.2, 0.5, shelfCf * CFrame.new(x, 0.25 + h, 0), WOOD_LIGHT, Enum.Material.Wood)
				if s == 2 and rng:NextNumber() < 0.5 then
					light(jarGlow, color, 6, 0.6)
				end
			elseif kind == 3 then
				neonStar(shop, shelfCf * CFrame.new(x, 0.75, 0), 1.1, C.Gold)
			else
				local orb = neon(shop, "Orb", Vector3.new(0.7, 0.7, 0.7), shelfCf * CFrame.new(x, 0.5, 0), color, 0.05)
				orb.Shape = Enum.PartType.Ball
			end
			x += rng:NextNumber(1.1, 1.7)
		end
	end
	local shelfLight = make("Part", { Name = "ShelfLight", Size = Vector3.one, CFrame = base * CFrame.new(0, floorY + 6, 4.5), Transparency = 1, Parent = shop })
	light(shelfLight, BULB, 14, 0.9)

	-- Counter (lanterns stand on it) + proximity prompt
	local counterCf = base * CFrame.new(0, floorY, 1.5)
	part(shop, "Counter", Vector3.new(14, 3.1, 2.4), counterCf * CFrame.new(0, 1.55, 0), WOOD_LIGHT, Enum.Material.WoodPlanks, { CanCollide = true })
	local top = part(shop, "CounterTop", Vector3.new(14.8, 0.4, 3), counterCf * CFrame.new(0, 3.3, 0), WOOD_DARK, Enum.Material.Wood, { CanCollide = true })
	part(shop, "CounterCloth", Vector3.new(12, 2, 0.12), counterCf * CFrame.new(0, 2, -1.26), C.Cloth, Enum.Material.Fabric)
	neonStar(shop, counterCf * CFrame.new(0, 2, -1.36), 0.9, C.Gold)
	local promptAnchor = make("Attachment", { Name = "PromptAnchor", Position = Vector3.new(0, 1.2, -1.8), Parent = top })
	make("ProximityPrompt", {
		Name = "CelestialShopPrompt",
		ActionText = "Parcourir",
		ObjectText = "Échoppe Céleste",
		KeyboardKeyCode = Enum.KeyCode.E,
		GamepadKeyCode = Enum.KeyCode.ButtonX,
		HoldDuration = 0,
		MaxActivationDistance = 16,
		RequiresLineOfSight = false,
		Parent = promptAnchor,
	})

	-- Barrels + crates at the front corners
	barrel(shop, base * CFrame.new(-11.5, 0, -6.5), rng)
	barrel(shop, base * CFrame.new(11.8, 0, -4.2), rng)
	part(shop, "Crate", Vector3.new(2.2, 1.8, 2.2), base * CFrame.new(-12.6, 0.9, -3.6) * CFrame.Angles(0, 0.3, 0), WOOD_LIGHT, Enum.Material.WoodPlanks, { CanCollide = true })
	local glowCrate = neon(shop, "CrateGlow", Vector3.new(1.6, 0.3, 1.6), base * CFrame.new(-12.6, 1.85, -3.6) * CFrame.Angles(0, 0.3, 0), C.Holo, 0.2)
	light(glowCrate, C.Holo, 8, 0.8)

	-- Displays: lanterns on the counter, nets hanging under the side eaves
	local displays = model("Displays", shop)
	local front = base:VectorToWorldSpace(Vector3.new(0, 0, -1))
	for i, item in Config.Lanterns do
		local x = -5.4 + (i - 1) * 3.6
		buildDisplay(displays, item, counterCf * CFrame.new(x, 3.5 + 1.3, -0.2), front, false, AssetModels)
	end
	local netSpots = {
		{ x = -11.6, z = -3.2, side = -1 },
		{ x = -11.6, z = 2.6, side = -1 },
		{ x = 11.6, z = 2.6, side = 1 },
		{ x = 11.6, z = -3.2, side = 1 },
	}
	for i, item in Config.Nets do
		local spot = netSpots[i]
		if spot then
			local itemCf = base * CFrame.new(spot.x, floorY + 6.6, spot.z)
			local chainTop = (base * CFrame.new(spot.x, eaveY - 0.2, spot.z)).Position
			local chainBottom = itemCf.Position + Vector3.new(0, 1.9, 0)
			part(shop, "Chain", Vector3.new(0.08, (chainTop - chainBottom).Magnitude, 0.08), CFrame.new((chainTop + chainBottom) / 2), Color3.fromRGB(200, 180, 140), Enum.Material.Fabric)
			local view = base:VectorToWorldSpace(Vector3.new(spot.side * 0.8, 0, -1))
			buildDisplay(displays, item, itemCf, view, true, AssetModels)
		end
	end

	-- Swirling star ribbon above the stall (reference art)
	local ribbon = model("StarRibbon", shop)
	ribbon:SetAttribute("AstreiaSpin", 30)
	ribbon:SetAttribute("AstreiaFloat", 1)
	local ribbonBase = base * CFrame.new(0, ridgeY + 4, 0.5)
	for i = 1, 40 do
		local t = i / 40
		local a = t * math.pi * 4
		local r = 3 + t * 5
		local dot = neon(ribbon, "Mote", Vector3.new(0.22, 0.22, 0.22) * (1 + t), ribbonBase * CFrame.new(math.cos(a) * r, t * 9, math.sin(a) * r), Color3.new(1, 1, 1):Lerp(C.Holo, t * 0.6), t * 0.5)
		dot.Shape = Enum.PartType.Ball
	end
	local ribbonSource = make("Part", { Name = "RibbonSparkles", Size = Vector3.new(6, 0.2, 6), CFrame = ribbonBase * CFrame.new(0, 4, 0), Transparency = 1, Parent = ribbon })
	sparkles(ribbonSource, Color3.fromRGB(220, 240, 255), 6, Vector2.new(180, 180))

	return shop
end

-- ============================================================================
-- Public API
-- ============================================================================

-- Areas MapBuilder must keep clear of flora / rim rocks.
function SocialHubBuilder.Reserved(island: any): { { position: Vector3, radius: number } }
	local list = {}
	if island.Id ~= "SanctuaryIsle" then
		return list
	end
	for _, spec in MONOLITHS do
		table.insert(list, { position = island.Center + spec.offset, radius = 11 })
	end
	table.insert(list, { position = island.Center + SHOP_OFFSET, radius = SHOP_RADIUS + 2 })
	return list
end

function SocialHubBuilder.Build(island: any?, parent: Instance?): Model?
	local sanctuary = island or Config.IslandsById.SanctuaryIsle
	if not sanctuary then
		warn("[ASTREIA.SocialHubBuilder] SanctuaryIsle introuvable dans Config.")
		return nil
	end
	local root = parent
	if not root then
		local islands = workspace:FindFirstChild("FloatingIslands")
		root = islands and islands:FindFirstChild("SanctuaryIsle")
	end
	if not root then
		warn("[ASTREIA.SocialHubBuilder] Workspace.FloatingIslands.SanctuaryIsle introuvable : lance MapBuilder.Build().")
		return nil
	end
	local existing = root:FindFirstChild("SocialHub")
	if existing then
		existing:Destroy()
	end

	local hub = model("SocialHub", root)
	local c: Vector3 = sanctuary.Center
	local flatCenter = Vector3.new(c.X, c.Y, c.Z)
	local rng = Random.new(31337)

	for _, spec in MONOLITHS do
		local pos = c + spec.offset
		buildMonolith(hub, spec, CFrame.lookAt(pos, flatCenter), rng)
	end

	local shopPos = c + SHOP_OFFSET
	buildShop(hub, CFrame.lookAt(shopPos, flatCenter), loadAssetModels(), rng)

	return hub
end

return SocialHubBuilder
