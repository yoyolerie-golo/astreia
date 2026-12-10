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

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config")) :: any

local SocialHubBuilder = {}

-- ============================================================================
-- Layout & palette
-- ============================================================================

-- Offsets from the Sanctuary centre (Y ignored). South arc behind the spawn
-- (spawn at +42 Z, wishing well at +24 Z, boards at ±22 / +28).
local MONOLITHS = {
	{ category = "Stardust", offset = Vector3.new(-24, 0, 58), height = 24, accent = Color3.fromRGB(132, 198, 226) },
	{ category = "Rarity", offset = Vector3.new(0, 0, 63), height = 28, accent = Color3.fromRGB(224, 188, 132) },
	{ category = "Index", offset = Vector3.new(24, 0, 58), height = 24, accent = Color3.fromRGB(224, 188, 132) },
}

-- West of the plaza (daily shrine at -28 / -4, Spire stele further north).
local SHOP_OFFSET = Vector3.new(-62, 0, 18)
local SHOP_RADIUS = 16

-- East of the plaza (symmetric to CelestialShop; clear of Campfire at +28 / -4
-- and LeaderboardBoard at +22 / +28).
local FORGE_OFFSET = Vector3.new(60, 0, 18)
local FORGE_RADIUS = 13

-- North of the plaza behind the Observatory telescope (clear of NW Spire and
-- NE Atoll corridors and steles).
local RITUAL_OFFSET = Vector3.new(0, 0, -56)
local RITUAL_RADIUS = 14

-- South-east champions esplanade beside the Leaderboard Monoliths, well clear
-- of the Spawn <-> Wishing Well axis, StarForge, Campfire, and island rim.
local PODIUMS_OFFSET = Vector3.new(37, 0, 38)
local PODIUMS_RADIUS = 13
local PODIUMS_LOOK_OFFSET = Vector3.new(6, 0, 30)

type PodiumSpec = {
	rank: number,
	name: string,
	offset: Vector3,
	height: number,
	apothem: number,
	trimColor: Color3,
	rankTitle: string,
}

-- Noble curved arc (~8.16 studs centre-to-centre): #2 spectator-left, #1 centre, #3 spectator-right.
local TOP_PODIUM_SPECS: { PodiumSpec } = {
	{
		rank = 1,
		name = "Podium_1",
		offset = Vector3.new(38.00, 0, 38.00),
		height = 4.6,
		apothem = 2.45,
		trimColor = Color3.fromRGB(230, 194, 122), -- #E6C27A Or
		rankTitle = "1er - TOP CAPTURES",
	},
	{
		rank = 2,
		name = "Podium_2",
		offset = Vector3.new(38.40, 0, 29.85),
		height = 3.4,
		apothem = 2.15,
		trimColor = Color3.fromRGB(214, 226, 245), -- #D6E2F5 Argent
		rankTitle = "2ème",
	},
	{
		rank = 3,
		name = "Podium_3",
		offset = Vector3.new(34.50, 0, 45.37),
		height = 2.5,
		apothem = 2.10,
		trimColor = Color3.fromRGB(228, 162, 108), -- #E4A26C Bronze
		rankTitle = "3ème",
	},
}

local C = {
	RockDark = Color3.fromRGB(46, 40, 72),
	RockMid = Color3.fromRGB(70, 60, 104),
	RockLight = Color3.fromRGB(104, 92, 142),
	StonePale = Color3.fromRGB(176, 168, 204),
	Moss = Color3.fromRGB(78, 122, 86),
	MossLight = Color3.fromRGB(112, 156, 104),
	Brass = Color3.fromRGB(214, 168, 96),
	Gold = Color3.fromRGB(224, 188, 132),
	ForgeObsidian = Color3.fromRGB(13, 21, 43),
	ForgeObsidianMid = Color3.fromRGB(24, 34, 66),
	ForgeGold = Color3.fromRGB(214, 182, 126),
	PodiumStoneBase = Color3.fromRGB(25, 34, 59), -- #19223B
	PodiumStoneDeep = Color3.fromRGB(18, 26, 48), -- #121A30
	PodiumStoneCap = Color3.fromRGB(29, 39, 69), -- #1D2745
	PodiumStoneInset = Color3.fromRGB(22, 30, 54), -- #161E36
	PodiumPlaqueGold = Color3.fromRGB(217, 179, 104), -- #D9B368
	PodiumRune = Color3.fromRGB(104, 230, 245), -- #68E6F5
	AuroraTeal = Color3.fromRGB(118, 202, 196),
	NebulaViolet = Color3.fromRGB(164, 134, 214),
	Holo = Color3.fromRGB(130, 182, 224),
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
		if props.CastShadow == nil and not instance.CanCollide then
			instance.CastShadow = false
		end
	end
	instance.Parent = parent
	return instance
end

local function setPersistent(m: Model)
	pcall(function()
		m.ModelStreamingMode = Enum.ModelStreamingMode.Persistent
	end)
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
	local resolvedTransparency = if transparency ~= nil then math.max(transparency, 0.18) else 0.24
	return part(parent, name, size, cf, color, Enum.Material.Neon, { Transparency = resolvedTransparency, CastShadow = false })
end

local function light(parent: Instance, color: Color3, range: number, brightness: number)
	make("PointLight", { Color = color, Range = range, Brightness = math.min(brightness, 2.2), Shadows = false, Parent = parent })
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
			d.CastShadow = false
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
	cylinder(t, "Foot", 0.35, 1.5, cf * CFrame.new(0, -1.35, 0), color, Enum.Material.Neon, { Transparency = 0.22, CastShadow = false })
	cylinder(t, "Stem", 0.9, 0.35, cf * CFrame.new(0, -0.8, 0), color, Enum.Material.Neon, { Transparency = 0.22, CastShadow = false })
	blob(t, "Cup", Vector3.new(1.7, 1.5, 1.7), cf * CFrame.new(0, 0.15, 0), color, Enum.Material.Neon, { Transparency = 0.22, CastShadow = false })
	cylinder(t, "Rim", 0.2, 1.9, cf * CFrame.new(0, 0.75, 0), Color3.fromRGB(236, 230, 244):Lerp(color, 0.55), Enum.Material.Neon, { Transparency = 0.24, CastShadow = false })
	for side = -1, 1, 2 do
		part(t, "Handle", Vector3.new(0.18, 0.9, 0.18), cf * CFrame.new(side * 1.0, 0.2, 0) * CFrame.Angles(0, 0, math.rad(side * 25)), color, Enum.Material.Neon, { Transparency = 0.24, CastShadow = false })
	end
	local core = t:FindFirstChild("Cup") :: BasePart
	light(core, color, 10, 0.6)
	-- Spin/float around its own centre (a new Model's pivot is not its centre).
	t.WorldPivot = cf
	return t
end

local function buildMonolith(parent: Instance, spec: any, base: CFrame, rng: Random)
	local m = model("Monolith_" .. spec.category, parent)
	setPersistent(m)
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
	for _ = 1, 4 do
		local p = base * CFrame.new(rng:NextNumber(-6, 6), 0.35, rng:NextNumber(-3.5, -1.2))
		neon(m, "Firefly", Vector3.new(0.22, 0.22, 0.22), p * CFrame.Angles(0, rng:NextNumber(0, 3), 0), Color3.fromRGB(255, 240, 170), 0.35)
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
	make("SurfaceLight", { Face = Enum.NormalId.Front, Color = C.Holo, Brightness = 0.35, Range = 9, Angle = 100, Shadows = false, Parent = screen })
	-- Soft halo plate behind the screen
	neon(m, "HoloHalo", Vector3.new(screenW + 1.2, screenH + 1.2, 0.05), base * CFrame.new(0, screenY, screenZ + 0.25), C.Holo, 0.93)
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
	local projector = cylinder(m, "Projector", 0.3, 1.6, base * CFrame.new(0, 0.5, screenZ - 0.4), C.Holo, Enum.Material.Neon, { Transparency = 0.26, CastShadow = false })
	local a0 = make("Attachment", { Name = "BeamFrom", Parent = projector })
	local a1 = make("Attachment", { Name = "BeamTo", Parent = projector })
	a1.WorldPosition = (base * CFrame.new(0, screenY - screenH / 2, screenZ - 0.2)).Position
	make("Beam", {
		Name = "HoloBeam",
		Attachment0 = a0,
		Attachment1 = a1,
		Color = ColorSequence.new(C.Holo, Color3.fromRGB(190, 236, 255)),
		Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.65), NumberSequenceKeypoint.new(1, 0.96) }),
		LightEmission = 1,
		LightInfluence = 0,
		Width0 = 1.2,
		Width1 = screenW * 0.9,
		FaceCamera = true,
		Segments = 6,
		Parent = projector,
	})
	sparkles(projector, C.Holo, 1, Vector2.new(15, 15))
	runeRing(m, base * CFrame.new(0, 0.48, screenZ - 0.4), 1.6, 10, C.Holo, 0.6)

	return m
end

-- ============================================================================
-- Celestial shop (reference art: rustic wooden stall, mossy plank roof,
-- fairy-light garlands, shelves of glowing jars, hanging glowing nets,
-- lanterns on the counter, barrels and crates)
-- ============================================================================

local WOOD_DARK = Color3.fromRGB(86, 60, 48)
local WOOD_LIGHT = Color3.fromRGB(140, 104, 78)
local BULB = Color3.fromRGB(230, 200, 146)

-- One display = an invisible "Column" anchor (ShopUI camera/labels use its
-- top), a "Halo" ring (highlighted by ShopUI) and the floating "Item" model.
-- ViewDir (world) tells ShopUI where to put the camera.
local function buildDisplay(parent: Instance, item: any, itemCf: CFrame, viewDir: Vector3, hanging: boolean, AssetModels: any)
	local display = model("Display_" .. item.Id, parent)
	display:SetAttribute("EquipmentId", item.Id)
	display:SetAttribute("ViewDir", viewDir.Unit)

	local anchor = cylinder(display, "Column", 0.2, 0.2, itemCf * CFrame.new(0, -2.7, 0), C.Wood, Enum.Material.Wood)
	anchor.Transparency = 1

	local halo = neon(display, "Halo", Vector3.new(0.1, 2.4, 2.4), itemCf * CFrame.new(0, if hanging then -1.7 else -1.25, 0) * CFrame.Angles(0, 0, math.rad(90)), item.Color, 0.75)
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
			neon(cage, "Strand", Vector3.new(0.05, 3.6, 0.05), itemCf * CFrame.Angles(0, a, 0) * CFrame.new(0, 0, -1.5) * CFrame.Angles(math.rad(-12), 0, 0), C.Holo, 0.72)
		end
		for _, yy in { -1.4, 0, 1.4 } do
			for i = 1, 12 do
				local a = i / 12 * math.pi * 2
				local r = 1.5 - math.abs(yy) * 0.18
				neon(cage, "Knot", Vector3.new(0.1, 0.1, 0.1), itemCf * CFrame.new(math.cos(a) * r, yy, math.sin(a) * r), C.Holo, 0.6)
			end
		end
		cage.WorldPivot = itemCf
	end

	local glow = make("Part", { Name = "Glow", Size = Vector3.new(0.2, 0.2, 0.2), CFrame = itemCf, Transparency = 1, Parent = display })
	light(glow, item.Color, 6, 0.45)
	return display
end

local function garland(parent: Instance, from: Vector3, to: Vector3, sag: number, spacing: number)
	local length = (to - from).Magnitude
	local count = math.max(2, math.floor(length / spacing))
	local prev: Vector3? = nil
	for i = 0, count do
		local t = i / count
		local p = from:Lerp(to, t) - Vector3.new(0, sag * 4 * t * (1 - t), 0)
		local bulb = neon(parent, "Bulb", Vector3.new(0.26, 0.26, 0.26), CFrame.new(p - Vector3.new(0, 0.18, 0)), BULB, 0.3)
		bulb.Shape = Enum.PartType.Ball
		if i % 8 == 0 then
			light(bulb, BULB, 6, 0.35)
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
		local orb = neon(parent, "StarPile", Vector3.new(0.5, 0.5, 0.5), cf * CFrame.new(math.cos(i * 2.1) * 0.45, 2.5, math.sin(i * 2.1) * 0.45), if i == 2 then C.Holo else C.Gold, 0.22)
		orb.Shape = Enum.PartType.Ball
	end
end

local function buildShop(parent: Instance, base: CFrame, AssetModels: any, rng: Random)
	local shop = model("CelestialShop", parent)
	setPersistent(shop)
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
-- (no criss-cross garland under the roof: too busy)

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
	local jarColors = { C.Holo, Color3.fromRGB(214, 154, 192), C.Gold, Color3.fromRGB(148, 206, 182), Color3.fromRGB(176, 152, 218) }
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
				local jarGlow = cylinder(shop, "JarGlow", h * 0.7, 0.55, shelfCf * CFrame.new(x, 0.15 + h * 0.38, 0), color, Enum.Material.Neon, { Transparency = 0.26, CastShadow = false })
				cylinder(shop, "Cork", 0.2, 0.5, shelfCf * CFrame.new(x, 0.25 + h, 0), WOOD_LIGHT, Enum.Material.Wood)
				if s == 2 and rng:NextNumber() < 0.5 then
					light(jarGlow, color, 5, 0.3)
				end
			elseif kind == 3 then
				neonStar(shop, shelfCf * CFrame.new(x, 0.75, 0), 1.1, C.Gold)
			else
				local orb = neon(shop, "Orb", Vector3.new(0.7, 0.7, 0.7), shelfCf * CFrame.new(x, 0.5, 0), color, 0.24)
				orb.Shape = Enum.PartType.Ball
			end
			x += rng:NextNumber(1.1, 1.7)
		end
	end
	local shelfLight = make("Part", { Name = "ShelfLight", Size = Vector3.one, CFrame = base * CFrame.new(0, floorY + 6, 4.5), Transparency = 1, Parent = shop })
	light(shelfLight, BULB, 12, 0.45)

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
	light(glowCrate, C.Holo, 6, 0.35)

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
	ribbon:SetAttribute("AstreiaSpin", 12)
	ribbon:SetAttribute("AstreiaFloat", 0.6)
	local ribbonBase = base * CFrame.new(0, ridgeY + 4, 0.5)
	for i = 1, 22 do
		local t = i / 22
		local a = t * math.pi * 3
		local r = 2.5 + t * 3.5
		local dot = neon(ribbon, "Mote", Vector3.new(0.18, 0.18, 0.18) * (1 + t * 0.5), ribbonBase * CFrame.new(math.cos(a) * r, t * 7, math.sin(a) * r), Color3.new(1, 1, 1):Lerp(C.Holo, t * 0.6), 0.35 + t * 0.4)
		dot.Shape = Enum.PartType.Ball
	end
	ribbon.WorldPivot = ribbonBase

	return shop
end

-- ============================================================================
-- POI 1: Star Forge Anvil (Obsidian & Gold runic forge, east of the plaza)
-- ============================================================================

local function tryClonePOI(AssetModels: any, assetName: string): Model?
	if AssetModels and AssetModels.TryCloneImported then
		local ok, cloned = pcall(AssetModels.TryCloneImported, assetName)
		if ok and cloned and typeof(cloned) == "Instance" and cloned:IsA("Model") then
			return cloned
		end
	end
	return nil
end

-- Regular octagon slab constructed from 4 rotated overlapping rectangles.
local function octagonSlab(
	parent: Instance,
	name: string,
	apothem: number,
	height: number,
	cf: CFrame,
	color: Color3,
	material: Enum.Material,
	extra: Props?
)
	local width = apothem * 2
	local depth = width * math.tan(math.pi / 8)
	for i = 0, 3 do
		part(parent, name, Vector3.new(width, height, depth), cf * CFrame.Angles(0, i * math.pi / 4, 0), color, material, extra)
	end
end

local function buildForgeBillboard(parent: Instance, anchorCf: CFrame)
	local anchor = make("Part", {
		Name = "ForgeLabelAnchor",
		Size = Vector3.one * 0.2,
		CFrame = anchorCf,
		Transparency = 1,
		CastShadow = false,
		Parent = parent,
	})
	local billboard = make("BillboardGui", {
		Name = "ForgeBillboard",
		Adornee = anchor,
		Size = UDim2.fromOffset(220, 50),
		StudsOffset = Vector3.new(0, 0.4, 0),
		MaxDistance = 85,
		AlwaysOnTop = false,
		LightInfluence = 0,
		Parent = anchor,
	})
	local pill = make("Frame", {
		Name = "Backdrop",
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = C.ForgeObsidian,
		BackgroundTransparency = 0.16,
		BorderSizePixel = 0,
		Parent = billboard,
	})
	make("UICorner", { CornerRadius = UDim.new(0, 12), Parent = pill })
	make("UIStroke", {
		Color = C.ForgeGold,
		Thickness = 1.6,
		Transparency = 0.2,
		Parent = pill,
	})
	make("TextLabel", {
		Name = "TitleLabel",
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
		FontFace = Font.fromEnum(Enum.Font.GothamBold),
		Text = "Forge Stellaire",
		TextSize = 18,
		TextColor3 = Color3.fromRGB(246, 232, 198),
		TextStrokeColor3 = Color3.fromRGB(10, 14, 28),
		TextStrokeTransparency = 0.3,
		Parent = pill,
	})
end

local function buildForgePrism(parent: Instance, prismCf: CFrame): BasePart
	local holder = model("ForgePrismGroup", parent)
	holder:SetAttribute("AstreiaFloat", 0.42)
	holder:SetAttribute("AstreiaSpin", 34)

	local prism = neon(holder, "ForgePrism", Vector3.new(1.35, 1.35, 1.35), prismCf * CFrame.Angles(math.rad(45), 0, math.rad(45)), C.AuroraTeal, 0.20)
	-- Translucent golden faceted shell & orbiting star fins
	part(holder, "ForgePrismShell", Vector3.new(1.75, 1.75, 1.75), prismCf * CFrame.Angles(math.rad(45), math.rad(45), math.rad(45)), C.ForgeGold, Enum.Material.Glass, {
		Transparency = 0.62,
		CastShadow = false,
	})
	for i = 0, 3 do
		local a = i * math.pi / 2
		neon(holder, "PrismFin", Vector3.new(0.18, 0.72, 0.18), prismCf * CFrame.Angles(0, a, 0) * CFrame.new(1.25, 0, 0) * CFrame.Angles(0, 0, math.rad(45)), C.ForgeGold, 0.24)
	end

	light(prism, C.AuroraTeal, 18, 1.45)
	make("ParticleEmitter", {
		Name = "ForgeSparks",
		Texture = "rbxasset://textures/particles/sparkles_main.dds",
		Color = ColorSequence.new(C.AuroraTeal, C.ForgeGold),
		LightEmission = 1,
		LightInfluence = 0,
		Size = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0),
			NumberSequenceKeypoint.new(0.25, 0.34),
			NumberSequenceKeypoint.new(1, 0),
		}),
		Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 1),
			NumberSequenceKeypoint.new(0.25, 0.12),
			NumberSequenceKeypoint.new(1, 1),
		}),
		Lifetime = NumberRange.new(1.8, 3.2),
		Rate = 12,
		Speed = NumberRange.new(1.2, 2.6),
		EmissionDirection = Enum.NormalId.Top,
		SpreadAngle = Vector2.new(38, 38),
		Acceleration = Vector3.new(0, 1.8, 0),
		Parent = prism,
	})

	holder.WorldPivot = prismCf
	return prism
end

local function attachForgePrompt(host: BasePart, offset: Vector3)
	local promptAnchor = make("Attachment", {
		Name = "PromptAnchor",
		Position = offset,
		Parent = host,
	})
	local prompt = make("ProximityPrompt", {
		Name = "StarForgePrompt",
		ActionText = "Ouvrir la Forge",
		ObjectText = "Forge Stellaire",
		KeyboardKeyCode = Enum.KeyCode.E,
		GamepadKeyCode = Enum.KeyCode.ButtonX,
		HoldDuration = 0,
		MaxActivationDistance = 12,
		RequiresLineOfSight = false,
		Parent = promptAnchor,
	})
	CollectionService:AddTag(prompt, "AstreiaForgePrompt")
end

local function buildStarForgeAnvil(parent: Instance, base: CFrame, AssetModels: any): Model
	local forge = model("StarForgeAnvil", parent)
	forge:SetAttribute("AstreiaRole", "StarForgeAnvil")
	setPersistent(forge)
	CollectionService:AddTag(forge, "AstreiaForgeAnvil")

	local imported = tryClonePOI(AssetModels, "AstreiaForgeAnvil")
	if imported then
		imported.Name = "ImportedForgeAnvil"
		imported.Parent = forge
		local boxCf, boxSize = imported:GetBoundingBox()
		local bottomY = boxCf.Position.Y - boxSize.Y * 0.5
		local currentPivot = imported:GetPivot()
		local yLift = currentPivot.Position.Y - bottomY
		imported:PivotTo(base * CFrame.new(0, yLift, 0))
		local host = imported.PrimaryPart or imported:FindFirstChildWhichIsA("BasePart", true)
		if host and host:IsA("BasePart") then
			forge.PrimaryPart = host
			attachForgePrompt(host, Vector3.new(0, math.min(boxSize.Y * 0.4, 2.2), 0))
		end
		if not forge:FindFirstChild("ForgePrism", true) then
			buildForgePrism(forge, base * CFrame.new(0, boxSize.Y + 2.4, 0))
		end
		buildForgeBillboard(forge, base * CFrame.new(0, boxSize.Y + 5.2, 0))
		return forge
	end

	-- Octagonal runic plinth (two stepped obsidian tiers + golden rim)
	local lowerH = 0.7
	local upperH = 0.65
	local plinthTop = lowerH + upperH
	octagonSlab(forge, "PlinthLower", 5.2, lowerH, base * CFrame.new(0, lowerH / 2, 0), C.ForgeObsidianMid, Enum.Material.Slate, { CanCollide = true })
	octagonSlab(forge, "PlinthUpper", 3.6, upperH, base * CFrame.new(0, lowerH + upperH / 2, 0), C.ForgeObsidian, Enum.Material.Slate, { CanCollide = true })
	octagonSlab(forge, "PlinthGoldTrim", 3.72, 0.14, base * CFrame.new(0, plinthTop - 0.08, 0), C.ForgeGold, Enum.Material.Metal, { CastShadow = false })
	runeRing(forge, base * CFrame.new(0, lowerH + 0.04, 0), 4.45, 16, C.AuroraTeal, 0.24)
	runeRing(forge, base * CFrame.new(0, plinthTop + 0.04, 0), 2.95, 12, C.ForgeGold, 0.28)

	-- Four corner rune bollards framing the anvil
	for i = 0, 3 do
		local a = math.pi / 4 + i * math.pi / 2
		local pCf = base * CFrame.new(math.cos(a) * 4.55, lowerH, math.sin(a) * 4.55) * CFrame.Angles(0, -a, 0)
		part(forge, "CornerPillar", Vector3.new(0.85, 2.5, 0.85), pCf * CFrame.new(0, 1.25, 0), C.ForgeObsidian, Enum.Material.Slate, { CanCollide = true })
		part(forge, "CornerCap", Vector3.new(1.05, 0.22, 1.05), pCf * CFrame.new(0, 2.55, 0), C.ForgeGold, Enum.Material.Metal, { CastShadow = false })
		neon(forge, "CornerRune", Vector3.new(0.14, 1.5, 0.14), pCf * CFrame.new(-0.44, 1.3, 0), C.AuroraTeal, 0.24)
		local tip = neon(forge, "CornerCrystal", Vector3.new(0.42, 0.7, 0.42), pCf * CFrame.new(0, 3.0, 0) * CFrame.Angles(0, math.rad(45), 0), if i % 2 == 0 then C.AuroraTeal else C.ForgeGold, 0.22)
		if i % 2 == 0 then
			light(tip, C.AuroraTeal, 8, 0.5)
		end
	end

	-- Obsidian & gold anvil
	local anvilBaseY = plinthTop
	part(forge, "AnvilFoot", Vector3.new(3.6, 0.75, 2.3), base * CFrame.new(0, anvilBaseY + 0.375, 0), C.ForgeObsidian, Enum.Material.Basalt, { CanCollide = true })
	part(forge, "AnvilFootTrim", Vector3.new(3.75, 0.16, 2.45), base * CFrame.new(0, anvilBaseY + 0.72, 0), C.ForgeGold, Enum.Material.Metal, { CastShadow = false })
	part(forge, "AnvilWaist", Vector3.new(2.1, 1.1, 1.45), base * CFrame.new(0, anvilBaseY + 1.3, 0), C.ForgeObsidianMid, Enum.Material.Slate, { CanCollide = true })
	part(forge, "AnvilWaistBand", Vector3.new(2.26, 0.2, 1.6), base * CFrame.new(0, anvilBaseY + 1.3, 0), C.ForgeGold, Enum.Material.Metal, { CastShadow = false })
	local anvilBody = part(forge, "AnvilBody", Vector3.new(4.4, 1.35, 2.2), base * CFrame.new(0, anvilBaseY + 2.5, 0), C.ForgeObsidian, Enum.Material.Metal, { CanCollide = true })
	part(forge, "AnvilFaceTrim", Vector3.new(4.56, 0.16, 2.34), base * CFrame.new(0, anvilBaseY + 3.12, 0), C.ForgeGold, Enum.Material.Metal, { CastShadow = false })
	-- Tapered horn (-X) and stepped heel (+X)
	make("WedgePart", {
		Name = "AnvilHorn",
		Size = Vector3.new(1.5, 1.25, 2.2),
		CFrame = base * CFrame.new(-3.25, anvilBaseY + 2.52, 0) * CFrame.Angles(0, math.rad(90), math.rad(180)),
		Color = C.ForgeObsidian,
		Material = Enum.Material.Metal,
		CanCollide = true,
		Parent = forge,
	})
	part(forge, "AnvilHeel", Vector3.new(1.2, 0.9, 1.9), base * CFrame.new(2.7, anvilBaseY + 2.72, 0), C.ForgeObsidianMid, Enum.Material.Metal, { CanCollide = true })
	-- Bioluminescent rune inlay along the front and back flanks of the anvil
	for side = -1, 1, 2 do
		neon(forge, "AnvilRune", Vector3.new(3.2, 0.16, 0.12), base * CFrame.new(0, anvilBaseY + 2.5, side * 1.12), C.AuroraTeal, 0.22)
		neon(forge, "AnvilRuneAccent", Vector3.new(0.45, 0.45, 0.14), base * CFrame.new(0, anvilBaseY + 2.5, side * 1.13) * CFrame.Angles(0, 0, math.rad(45)), C.ForgeGold, 0.20)
	end

	forge.PrimaryPart = anvilBody
	attachForgePrompt(anvilBody, Vector3.new(0, 1.2, -1.6))

	-- Floating bioluminescent star prism + ascending sparks + billboard
	buildForgePrism(forge, base * CFrame.new(0, anvilBaseY + 5.6, 0))
	buildForgeBillboard(forge, base * CFrame.new(0, anvilBaseY + 8.5, 0))

	return forge
end

-- ============================================================================
-- POI 2: Cooperative Ritual Altar (Moonstone podium, crystal, dual rings, beam)
-- ============================================================================

local function buildRitualRing(
	parent: Instance,
	ringName: string,
	centerCf: CFrame,
	radius: number,
	tiltCf: CFrame,
	primaryColor: Color3,
	secondaryColor: Color3,
	spinSpeed: number
): Model
	local ringModel = model(ringName, parent)
	ringModel:SetAttribute("AstreiaSpin", spinSpeed)

	local hubCore = make("Part", {
		Name = "RingPivot",
		Size = Vector3.one * 0.2,
		CFrame = centerCf,
		Transparency = 1,
		CanCollide = false,
		CanQuery = false,
		CanTouch = false,
		CastShadow = false,
		Parent = ringModel,
	})
	ringModel.PrimaryPart = hubCore

	local tilted = centerCf * tiltCf
	local segments = 18
	local segLen = (2 * math.pi * radius / segments) * 0.72
	for i = 1, segments do
		local a = (i / segments) * math.pi * 2
		local color = if i % 3 == 0 then secondaryColor else primaryColor
		neon(
			ringModel,
			"RingSegment",
			Vector3.new(segLen, 0.16, 0.26),
			tilted * CFrame.Angles(0, a, 0) * CFrame.new(0, 0, -radius),
			color,
			0.24
		)
	end

	ringModel.WorldPivot = centerCf
	return ringModel
end

local function buildRitualBillboard(parent: Instance, anchorCf: CFrame)
	local anchor = make("Part", {
		Name = "RitualLabelAnchor",
		Size = Vector3.one * 0.2,
		CFrame = anchorCf,
		Transparency = 1,
		CastShadow = false,
		Parent = parent,
	})
	local billboard = make("BillboardGui", {
		Name = "RitualBillboard",
		Adornee = anchor,
		Size = UDim2.fromOffset(300, 56),
		StudsOffset = Vector3.new(0, 0.4, 0),
		MaxDistance = 95,
		AlwaysOnTop = false,
		LightInfluence = 0,
		Parent = anchor,
	})
	local pill = make("Frame", {
		Name = "Backdrop",
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = C.ForgeObsidian,
		BackgroundTransparency = 0.16,
		BorderSizePixel = 0,
		Parent = billboard,
	})
	make("UICorner", { CornerRadius = UDim.new(0, 12), Parent = pill })
	make("UIStroke", {
		Color = C.AuroraTeal,
		Thickness = 1.6,
		Transparency = 0.22,
		Parent = pill,
	})
	make("TextLabel", {
		Name = "StatusLabel",
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
		FontFace = Font.fromEnum(Enum.Font.GothamBold),
		Text = "Rituel Coopératif • 0 / 60",
		TextSize = 18,
		TextColor3 = Color3.fromRGB(224, 245, 255),
		TextStrokeColor3 = Color3.fromRGB(10, 14, 28),
		TextStrokeTransparency = 0.3,
		Parent = pill,
	})
end

local function attachRitualBeam(crystal: BasePart)
	if crystal:FindFirstChild("RitualBeam") then
		return
	end
	local a0 = make("Attachment", {
		Name = "BeamStart",
		Position = Vector3.zero,
		Parent = crystal,
	})
	local a1 = make("Attachment", {
		Name = "BeamEnd",
		Position = Vector3.new(0, 90, 0),
		Parent = crystal,
	})
	make("Beam", {
		Name = "RitualBeam",
		Attachment0 = a0,
		Attachment1 = a1,
		Color = ColorSequence.new(C.AuroraTeal, C.NebulaViolet),
		Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0.72),
			NumberSequenceKeypoint.new(0.55, 0.88),
			NumberSequenceKeypoint.new(1, 1),
		}),
		LightEmission = 1,
		LightInfluence = 0,
		Width0 = 1.6,
		Width1 = 3.2,
		FaceCamera = true,
		Segments = 12,
		Parent = crystal,
	})
end

local function buildRitualCrystal(parent: Instance, crystalCf: CFrame): BasePart
	local holder = model("RitualCrystalGroup", parent)
	holder:SetAttribute("AstreiaFloat", 0.55)
	holder:SetAttribute("AstreiaSpin", 18)

	local crystal = neon(
		holder,
		"RitualCrystal",
		Vector3.new(1.85, 3.8, 1.85),
		crystalCf * CFrame.Angles(0, math.rad(45), 0),
		C.AuroraTeal,
		0.20
	)
	-- Faceted top & bottom crystal tips + translucent violet glass aura shell
	for i = 0, 3 do
		local yaw = i * math.pi / 2 + math.rad(45)
		make("CornerWedgePart", {
			Name = "CrystalTipTop",
			Material = Enum.Material.Neon,
			Color = C.NebulaViolet:Lerp(C.AuroraTeal, 0.45),
			Transparency = 0.22,
			Size = Vector3.new(0.92, 1.6, 0.92),
			CFrame = crystalCf * CFrame.new(0, 2.7, 0) * CFrame.Angles(0, yaw, 0) * CFrame.new(-0.46, 0, 0.46),
			CastShadow = false,
			Parent = holder,
		})
		make("CornerWedgePart", {
			Name = "CrystalTipBottom",
			Material = Enum.Material.Neon,
			Color = C.NebulaViolet,
			Transparency = 0.22,
			Size = Vector3.new(0.92, 1.6, 0.92),
			CFrame = crystalCf * CFrame.new(0, -2.7, 0) * CFrame.Angles(math.rad(180), yaw, 0) * CFrame.new(-0.46, 0, 0.46),
			CastShadow = false,
			Parent = holder,
		})
	end
	part(holder, "CrystalAuraShell", Vector3.new(2.55, 4.5, 2.55), crystalCf * CFrame.Angles(0, math.rad(45), 0), C.NebulaViolet, Enum.Material.Glass, {
		Transparency = 0.64,
		CastShadow = false,
	})

	make("PointLight", {
		Name = "RitualLight",
		Color = C.AuroraTeal,
		Range = 26,
		Brightness = 1.6,
		Shadows = false,
		Parent = crystal,
	})
	make("ParticleEmitter", {
		Name = "RitualMotes",
		Texture = "rbxasset://textures/particles/sparkles_main.dds",
		Color = ColorSequence.new(C.AuroraTeal, C.NebulaViolet),
		LightEmission = 1,
		LightInfluence = 0,
		Size = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0),
			NumberSequenceKeypoint.new(0.3, 0.36),
			NumberSequenceKeypoint.new(1, 0),
		}),
		Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 1),
			NumberSequenceKeypoint.new(0.3, 0.15),
			NumberSequenceKeypoint.new(1, 1),
		}),
		Lifetime = NumberRange.new(2.2, 3.8),
		Rate = 10,
		Speed = NumberRange.new(0.8, 1.8),
		SpreadAngle = Vector2.new(180, 180),
		Acceleration = Vector3.new(0, 1.2, 0),
		Parent = crystal,
	})
	attachRitualBeam(crystal)

	holder.WorldPivot = crystalCf
	return crystal
end

local function buildRitualAltar(parent: Instance, base: CFrame, AssetModels: any): Model
	local altar = model("RitualAltar", parent)
	altar:SetAttribute("AstreiaRole", "RitualAltar")
	setPersistent(altar)
	CollectionService:AddTag(altar, "AstreiaRitualAltar")

	local imported = tryClonePOI(AssetModels, "AstreiaRitualAltar")
	if imported then
		imported.Name = "ImportedRitualAltar"
		imported.Parent = altar
		local boxCf, boxSize = imported:GetBoundingBox()
		local bottomY = boxCf.Position.Y - boxSize.Y * 0.5
		local currentPivot = imported:GetPivot()
		local yLift = currentPivot.Position.Y - bottomY
		imported:PivotTo(base * CFrame.new(0, yLift, 0))
		if imported.PrimaryPart then
			altar.PrimaryPart = imported.PrimaryPart
		end
		local crystalCf = base * CFrame.new(0, math.max(boxSize.Y + 2.0, 7.0), 0)
		local existingCrystal = altar:FindFirstChild("RitualCrystal", true)
		if existingCrystal and existingCrystal:IsA("BasePart") then
			attachRitualBeam(existingCrystal)
		else
			buildRitualCrystal(altar, crystalCf)
		end
		if not altar:FindFirstChild("RitualRing1", true) then
			buildRitualRing(altar, "RitualRing1", crystalCf, 3.8, CFrame.Angles(math.rad(22), 0, math.rad(14)), C.AuroraTeal, C.ForgeGold, 22)
		end
		if not altar:FindFirstChild("RitualRing2", true) then
			buildRitualRing(altar, "RitualRing2", crystalCf, 5.2, CFrame.Angles(math.rad(-25), 0, math.rad(-18)), C.NebulaViolet, C.AuroraTeal, -15)
		end
		if not altar:FindFirstChild("StatusLabel", true) then
			buildRitualBillboard(altar, crystalCf * CFrame.new(0, 5.4, 0))
		end
		return altar
	end

	-- Three-tier stepped moonstone podium (walkable)
	local t1H, t2H, t3H = 0.6, 0.6, 0.7
	local podiumTop = t1H + t2H + t3H
	local step1 = cylinder(altar, "PodiumStep1", t1H, 17.5, base * CFrame.new(0, t1H / 2, 0), C.StonePale:Lerp(C.RockLight, 0.35), Enum.Material.Marble, { CanCollide = true })
	cylinder(altar, "PodiumStep2", t2H, 13.0, base * CFrame.new(0, t1H + t2H / 2, 0), C.StonePale:Lerp(C.RockLight, 0.18), Enum.Material.Marble, { CanCollide = true })
	cylinder(altar, "PodiumStep3", t3H, 8.4, base * CFrame.new(0, t1H + t2H + t3H / 2, 0), C.StonePale, Enum.Material.Marble, { CanCollide = true })
	cylinder(altar, "AltarCradle", 0.55, 4.4, base * CFrame.new(0, podiumTop + 0.275, 0), C.ForgeObsidian, Enum.Material.Slate, { CanCollide = true })
	cylinder(altar, "CradleTrim", 0.14, 4.65, base * CFrame.new(0, podiumTop + 0.52, 0), C.ForgeGold, Enum.Material.Metal, { CastShadow = false })
	altar.PrimaryPart = step1

	-- Inlaid glowing ritual rune circles on the moonstone tiers
	runeRing(altar, base * CFrame.new(0, t1H + 0.04, 0), 7.6, 22, C.NebulaViolet, 0.28)
	runeRing(altar, base * CFrame.new(0, t1H + t2H + 0.04, 0), 5.4, 18, C.AuroraTeal, 0.24)
	runeRing(altar, base * CFrame.new(0, podiumTop + 0.04, 0), 3.3, 14, C.ForgeGold, 0.26)

	-- Four twilight crystal obelisks framing the ritual podium
	for i = 0, 3 do
		local a = math.pi / 4 + i * math.pi / 2
		local obCf = base * CFrame.new(math.cos(a) * 6.9, t1H, math.sin(a) * 6.9) * CFrame.Angles(0, -a, 0)
		part(altar, "ObeliskBase", Vector3.new(1.5, 0.7, 1.5), obCf * CFrame.new(0, 0.35, 0), C.RockMid, Enum.Material.Slate, { CanCollide = true })
		part(altar, "ObeliskShaft", Vector3.new(0.95, 5.4, 0.95), obCf * CFrame.new(-0.25, 3.2, 0) * CFrame.Angles(0, 0, math.rad(7)), C.ForgeObsidianMid, Enum.Material.Slate, { CanCollide = true })
		neon(altar, "ObeliskRune", Vector3.new(0.14, 3.4, 0.2), obCf * CFrame.new(-0.74, 3.2, 0) * CFrame.Angles(0, 0, math.rad(7)), if i % 2 == 0 then C.AuroraTeal else C.NebulaViolet, 0.24)
		local orb = neon(altar, "ObeliskTip", Vector3.new(0.65, 0.65, 0.65), obCf * CFrame.new(-0.62, 6.25, 0) * CFrame.Angles(math.rad(45), 0, math.rad(45)), if i % 2 == 0 then C.AuroraTeal else C.NebulaViolet, 0.22)
		if i % 2 == 0 then
			light(orb, C.NebulaViolet, 10, 0.55)
		end
	end

	-- Floating central crystal + dual concentric runic rings + sky beam + status billboard
	local crystalCf = base * CFrame.new(0, podiumTop + 5.6, 0)
	buildRitualCrystal(altar, crystalCf)
	buildRitualRing(altar, "RitualRing1", crystalCf, 3.8, CFrame.Angles(math.rad(22), 0, math.rad(14)), C.AuroraTeal, C.ForgeGold, 22)
	buildRitualRing(altar, "RitualRing2", crystalCf, 5.2, CFrame.Angles(math.rad(-25), 0, math.rad(-18)), C.NebulaViolet, C.AuroraTeal, -15)
	buildRitualBillboard(altar, crystalCf * CFrame.new(0, 5.5, 0))

	return altar
end

-- ============================================================================
-- POI 3: Top 3 Twilight Podiums (V6.5 Phase 3 — AstreiaTopPodiums)
-- ============================================================================

local function isNonGroundHit(inst: Instance): boolean
	if inst:IsA("Terrain") then
		return false
	end
	if not inst:IsA("BasePart") then
		return true
	end
	if not inst.CanCollide or inst.Transparency >= 0.9 then
		return true
	end
	local cur: Instance? = inst
	while cur do
		local name = cur.Name
		if name == "Flora" or name == "StarTree" or name == "TopPodiums" or name == "AstreiaPodiumDisplays" then
			return true
		end
		if cur:FindFirstChildOfClass("Humanoid") ~= nil then
			return true
		end
		cur = cur.Parent
	end
	return false
end

local function findGroundY(worldX: number, worldZ: number, fallbackY: number, ignoreInstances: { Instance }): number
	local filter: { Instance } = {}
	for _, inst in ipairs(ignoreInstances) do
		table.insert(filter, inst)
	end
	local displays = Workspace:FindFirstChild("AstreiaPodiumDisplays")
	if displays then
		table.insert(filter, displays)
	end
	for _, plr in ipairs(Players:GetPlayers()) do
		if plr.Character then
			table.insert(filter, plr.Character)
		end
	end

	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.IgnoreWater = true
	params.FilterDescendantsInstances = filter

	local startY = fallbackY + 40
	local minY = fallbackY - 60

	for _ = 1, 8 do
		local remaining = startY - minY
		if remaining <= 0.1 then
			break
		end
		local result = Workspace:Raycast(Vector3.new(worldX, startY, worldZ), Vector3.new(0, -remaining, 0), params)
		if not result then
			break
		end
		if not isNonGroundHit(result.Instance) then
			return result.Position.Y
		end
		table.insert(filter, result.Instance)
		params.FilterDescendantsInstances = filter
		startY = result.Position.Y - 0.05
	end

	return fallbackY
end

local function buildPodiumFaceRune(parent: Instance, faceCf: CFrame, bodyHeight: number)
	local spineH = math.max(0.46, math.min(bodyHeight * 0.64, 2.2))
	local barOffset = spineH * 0.45
	local barWidth = 0.48

	-- Central vertical luminous stem (calmed Bloom)
	neon(parent, "RuneSpine", Vector3.new(0.055, spineH, 0.04), faceCf, C.PodiumRune, 0.34)
	-- Upper & lower horizontal rune serifs
	neon(parent, "RuneBarTop", Vector3.new(barWidth, 0.05, 0.04), faceCf * CFrame.new(0, barOffset, 0), C.PodiumRune, 0.34)
	neon(parent, "RuneBarBottom", Vector3.new(barWidth, 0.05, 0.04), faceCf * CFrame.new(0, -barOffset, 0), C.PodiumRune, 0.34)
	-- Central geometric diamond sigil
	neon(parent, "RuneDiamond", Vector3.new(0.18, 0.18, 0.045), faceCf * CFrame.Angles(0, 0, math.rad(45)), C.PodiumRune, 0.32)

	if bodyHeight >= 1.2 then
		local sideH = spineH * 0.54
		for side = -1, 1, 2 do
			neon(parent, "RuneWing", Vector3.new(0.045, sideH, 0.04), faceCf * CFrame.new(side * 0.36, 0, 0), C.PodiumRune, 0.36)
		end
	end
end

local function buildPodiumPlaque(parent: Instance, baseCf: CFrame, spec: PodiumSpec, bodyA: number)
	local isFirst = spec.rank == 1
	local plaqueW = if isFirst then 3.65 else 3.20
	local plaqueH = if isFirst then 1.12 else 1.00
	local plaqueY = math.clamp(spec.height * 0.44, 1.18, 1.98)
	local plaqueZ = -(spec.apothem + 0.08)
	local plaqueCf = baseCf * CFrame.new(0, plaqueY, plaqueZ) * CFrame.Angles(math.rad(10), 0, 0)

	-- Dark twilight stone brackets anchoring the plaque cleanly to the column shaft
	local bracketDepth = math.max(0.42, (spec.apothem + 0.08) - bodyA + 0.16)
	local bracketZ = -(bodyA + (spec.apothem - bodyA) * 0.5)
	for side = -1, 1, 2 do
		part(
			parent,
			"PlaqueBracket",
			Vector3.new(0.24, 0.52, bracketDepth),
			baseCf * CFrame.new(side * (plaqueW * 0.30), plaqueY - 0.04, bracketZ),
			C.PodiumStoneDeep,
			Enum.Material.Slate,
			{ CastShadow = false }
		)
	end

	-- Golden frontal plaque plate
	local plaque = part(
		parent,
		"Plaque",
		Vector3.new(plaqueW, plaqueH, 0.14),
		plaqueCf,
		C.PodiumPlaqueGold,
		Enum.Material.Metal,
		{ CastShadow = false }
	)

	-- Fine outer top & bottom bevel accents
	part(
		parent,
		"PlaqueRimTop",
		Vector3.new(plaqueW + 0.12, 0.07, 0.18),
		plaqueCf * CFrame.new(0, plaqueH * 0.5 + 0.02, 0),
		spec.trimColor,
		Enum.Material.Metal,
		{ CastShadow = false }
	)
	part(
		parent,
		"PlaqueRimBottom",
		Vector3.new(plaqueW + 0.12, 0.07, 0.18),
		plaqueCf * CFrame.new(0, -(plaqueH * 0.5 + 0.02), 0),
		spec.trimColor,
		Enum.Material.Metal,
		{ CastShadow = false }
	)

	local gui = make("SurfaceGui", {
		Name = "PlaqueGui",
		Adornee = plaque,
		Face = Enum.NormalId.Front,
		SizingMode = Enum.SurfaceGuiSizingMode.FixedSize,
		CanvasSize = Vector2.new(360, 110),
		LightInfluence = 0.2,
		Brightness = 1.0,
		MaxDistance = 130,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		Parent = plaque,
	})

	local backdrop = make("Frame", {
		Name = "Backdrop",
		Position = UDim2.fromOffset(6, 6),
		Size = UDim2.new(1, -12, 1, -12),
		BackgroundColor3 = C.PodiumStoneInset,
		BackgroundTransparency = 0.06,
		BorderSizePixel = 0,
		ZIndex = 1,
		Parent = gui,
	})
	make("UICorner", { CornerRadius = UDim.new(0, 8), Parent = backdrop })
	make("UIStroke", {
		Color = spec.trimColor,
		Thickness = 2.4,
		Transparency = 0.12,
		Parent = backdrop,
	})

	make("TextLabel", {
		Name = "RankLabel",
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(16, 10),
		Size = UDim2.new(1, -32, 0, 22),
		FontFace = Font.fromEnum(Enum.Font.GothamBold),
		Text = spec.rankTitle,
		TextColor3 = spec.trimColor,
		TextSize = 17,
		TextXAlignment = Enum.TextXAlignment.Center,
		TextTruncate = Enum.TextTruncate.AtEnd,
		TextStrokeColor3 = Color3.fromRGB(10, 14, 28),
		TextStrokeTransparency = 0.35,
		ZIndex = 2,
		Parent = gui,
	})

	make("TextLabel", {
		Name = "NameLabel",
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(16, 34),
		Size = UDim2.new(1, -32, 0, 38),
		FontFace = Font.fromEnum(Enum.Font.GothamBold),
		Text = "En attente...",
		TextColor3 = Color3.fromRGB(246, 242, 255),
		TextSize = 27,
		TextXAlignment = Enum.TextXAlignment.Center,
		TextTruncate = Enum.TextTruncate.AtEnd,
		TextStrokeColor3 = Color3.fromRGB(10, 14, 28),
		TextStrokeTransparency = 0.25,
		ZIndex = 2,
		Parent = gui,
	})

	make("TextLabel", {
		Name = "StatLabel",
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(16, 74),
		Size = UDim2.new(1, -32, 0, 22),
		FontFace = Font.fromEnum(Enum.Font.GothamMedium),
		Text = "0 capture",
		TextColor3 = Color3.fromRGB(168, 230, 245),
		TextSize = 17,
		TextXAlignment = Enum.TextXAlignment.Center,
		TextTruncate = Enum.TextTruncate.AtEnd,
		TextStrokeColor3 = Color3.fromRGB(10, 14, 28),
		TextStrokeTransparency = 0.4,
		ZIndex = 2,
		Parent = gui,
	})
end

local function buildSinglePodium(
	parent: Instance,
	center: Vector3,
	lookTarget: Vector3,
	spec: PodiumSpec,
	ignoreInstances: { Instance }
): Model
	local podium = model(spec.name, parent)
	podium:SetAttribute("Rank", spec.rank)
	podium:SetAttribute("AstreiaRole", "TopPodiumSlot")

	local rawPos = center + spec.offset
	local groundY = findGroundY(rawPos.X, rawPos.Z, center.Y, ignoreInstances)
	local pos = Vector3.new(rawPos.X, groundY, rawPos.Z)
	local targetFlat = Vector3.new(lookTarget.X, groundY, lookTarget.Z)
	local baseCf = CFrame.lookAt(pos, targetFlat)

	local h = spec.height
	local baseA = spec.apothem
	local tierA = baseA - 0.22
	local bodyA = baseA - 0.46
	local neckA = baseA - 0.30
	local capA = baseA - 0.14

	-- Buried stone foundation skirt (groundY -> groundY - 2.5) so no corner ever floats on slopes
	local skirtH = 2.5
	octagonSlab(
		podium,
		"FoundationSkirt",
		baseA + 0.06,
		skirtH,
		baseCf * CFrame.new(0, -skirtH * 0.5, 0),
		C.PodiumStoneDeep,
		Enum.Material.Slate,
		{ CanCollide = true }
	)

	-- Stepped octagonal twilight stone plinth seated flush on groundY
	local footH = 0.34
	local tierH = 0.28
	local baseTop = footH + tierH
	local neckH = 0.20
	local capH = 0.30
	local bodyTop = h - neckH - capH
	local bodyH = math.max(0.6, bodyTop - baseTop)
	local bodyCenterY = baseTop + bodyH * 0.5

	octagonSlab(podium, "PlinthBase", baseA, footH, baseCf * CFrame.new(0, footH * 0.5, 0), C.PodiumStoneBase, Enum.Material.Slate, { CanCollide = true })
	octagonSlab(podium, "PlinthTier", tierA, tierH, baseCf * CFrame.new(0, footH + tierH * 0.5, 0), C.PodiumStoneInset, Enum.Material.SmoothPlastic, { CanCollide = true })

	-- Double metallic fillet framing the base (gold #E6C27A + rank trim)
	octagonSlab(podium, "TrimBottomA", tierA + 0.06, 0.06, baseCf * CFrame.new(0, footH + 0.03, 0), Color3.fromRGB(230, 194, 122), Enum.Material.Metal, { CastShadow = false })
	octagonSlab(podium, "TrimBottomB", tierA + 0.04, 0.06, baseCf * CFrame.new(0, baseTop - 0.03, 0), spec.trimColor, Enum.Material.Metal, { CastShadow = false })

	-- Tall twilight stone octagonal column shaft
	octagonSlab(podium, "Body", bodyA, bodyH, baseCf * CFrame.new(0, bodyCenterY, 0), C.PodiumStoneDeep, Enum.Material.Slate, { CanCollide = true })

	-- Stylized bioluminescent turquoise runes on lateral & rear column faces (front face showcases plaque cleanly)
	for _, deg in { -45, 45, -90, 90, 180 } do
		local faceCf = baseCf * CFrame.Angles(0, math.rad(deg), 0) * CFrame.new(0, bodyCenterY, -(bodyA + 0.02))
		buildPodiumFaceRune(podium, faceCf, bodyH)
	end

	-- Molded capital & double metallic top fillet
	octagonSlab(podium, "CapitalNeck", neckA, neckH, baseCf * CFrame.new(0, bodyTop + neckH * 0.5, 0), C.PodiumStoneBase, Enum.Material.SmoothPlastic, { CastShadow = false })
	octagonSlab(podium, "CapitalTop", capA, capH, baseCf * CFrame.new(0, h - capH * 0.5, 0), C.PodiumStoneCap, Enum.Material.SmoothPlastic, { CanCollide = true })
	octagonSlab(podium, "TrimTopA", capA + 0.05, 0.06, baseCf * CFrame.new(0, h - capH + 0.03, 0), Color3.fromRGB(230, 194, 122), Enum.Material.Metal, { CastShadow = false })
	octagonSlab(podium, "TrimTopB", capA + 0.07, 0.06, baseCf * CFrame.new(0, h - 0.04, 0), spec.trimColor, Enum.Material.Metal, { CastShadow = false })

	-- Subtle inlaid turquoise rune ring flush on the top deck (calmed Bloom)
	runeRing(podium, baseCf * CFrame.new(0, h - 0.01, 0), capA - 0.44, 8, C.PodiumRune, 0.36)

	-- Inclined front golden plaque with PlaqueGui, clearly raised above the ground
	buildPodiumPlaque(podium, baseCf, spec, bodyA)

	-- Exact StandAnchor flush on top surface of CapitalTop, facing the observer
	local topY = groundY + h
	local topPos = Vector3.new(pos.X, topY, pos.Z)
	local standAnchor = make("Part", {
		Name = "StandAnchor",
		Size = Vector3.new(0.4, 0.05, 0.4),
		CFrame = CFrame.lookAt(topPos, Vector3.new(lookTarget.X, topY, lookTarget.Z)),
		Transparency = 1,
		CanCollide = false,
		CanQuery = false,
		CanTouch = false,
		CastShadow = false,
		Parent = podium,
	})
	standAnchor:SetAttribute("TopSurfaceY", topY)
	podium.PrimaryPart = standAnchor

	-- Soft warm gold-turquoise accent light above the #1 pedestal
	if spec.rank == 1 then
		local lightAnchor = make("Part", {
			Name = "PodiumLightAnchor",
			Size = Vector3.one * 0.2,
			CFrame = baseCf * CFrame.new(0, h + 5.6, -0.6),
			Transparency = 1,
			CanCollide = false,
			CanQuery = false,
			CanTouch = false,
			CastShadow = false,
			Parent = podium,
		})
		make("PointLight", {
			Name = "PodiumGlow",
			Color = Color3.fromRGB(198, 218, 184),
			Brightness = 1.1,
			Range = 14,
			Shadows = false,
			Parent = lightAnchor,
		})
	end

	return podium
end

local function buildTopPodiums(hub: Instance, center: Vector3): Model
	local podiums = model("TopPodiums", hub)
	setPersistent(podiums)
	podiums:SetAttribute("AstreiaRole", "TopPodiums")
	CollectionService:AddTag(podiums, "AstreiaTopPodiums")

	local lookTarget = center + PODIUMS_LOOK_OFFSET
	local ignoreInstances: { Instance } = { podiums }
	local firstPodium: Model? = nil

	for _, spec in ipairs(TOP_PODIUM_SPECS) do
		local p = buildSinglePodium(podiums, center, lookTarget, spec, ignoreInstances)
		if spec.rank == 1 then
			firstPodium = p
		end
	end

	if firstPodium and firstPodium.PrimaryPart then
		podiums.PrimaryPart = firstPodium.PrimaryPart
	end

	return podiums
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
	table.insert(list, { position = island.Center + FORGE_OFFSET, radius = FORGE_RADIUS })
	table.insert(list, { position = island.Center + RITUAL_OFFSET, radius = RITUAL_RADIUS })
	table.insert(list, { position = island.Center + PODIUMS_OFFSET, radius = PODIUMS_RADIUS })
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
	-- Remove any stray standalone TopPodiums directly under SanctuaryIsle to avoid duplicates
	local strayPodiums = root:FindFirstChild("TopPodiums")
	if strayPodiums then
		strayPodiums:Destroy()
	end

	local hub = model("SocialHub", root)
	setPersistent(hub)
	local c: Vector3 = sanctuary.Center
	local flatCenter = Vector3.new(c.X, c.Y, c.Z)
	local rng = Random.new(31337)
	local assetModels = loadAssetModels()

	for _, spec in MONOLITHS do
		local pos = c + spec.offset
		buildMonolith(hub, spec, CFrame.lookAt(pos, flatCenter), rng)
	end

	local shopPos = c + SHOP_OFFSET
	buildShop(hub, CFrame.lookAt(shopPos, flatCenter), assetModels, rng)

	local forgePos = c + FORGE_OFFSET
	buildStarForgeAnvil(hub, CFrame.lookAt(forgePos, flatCenter), assetModels)

	local ritualPos = c + RITUAL_OFFSET
	buildRitualAltar(hub, CFrame.lookAt(ritualPos, flatCenter), assetModels)

	buildTopPodiums(hub, c)

	return hub
end

return SocialHubBuilder
