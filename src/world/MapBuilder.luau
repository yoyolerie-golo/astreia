--!strict
--[[
	ASTREIA - MapBuilder (World Phase 1)
	Builds the stylised low-poly archipelago from Config.Islands, so it lines up
	with every server system (StarSpawner, IslandTeleporters, QuestBoard,
	LeaderboardBoard, CometEvent):

	  Workspace.FloatingIslands
	    SanctuaryIsle     - central island: Observatory plaza, ruined arch,
	                        stylised telescope, glowing Gacha altar, lantern
	                        posts, glowing paths, SpawnLocation
	    WhisperingAtoll   - capture island: turquoise crystals, satellite islets
	    CelestialSpire    - capture island: violet flora, floating obelisk
	    LuminousBridges   - floating light-step stairs + Beam rails
	    (each island has a SpawnZones folder of invisible markers)
	  Workspace.AstreiaSky - static aurora veil + distant rocks

	Compatibility rules baked in:
	  - Walkable ground top sits at island.Center.Y, covering island.Radius, so
	    the servers' downward raycasts (Center.Y + 80, length 160) land on it.
	  - Every decorative part is CanQuery = false: stars, steles, boards and
	    comets never spawn on top of trees, arches or the telescope.
	  - Reserved flat areas are kept clear: boards at Sanctuary +(±22, 0, 28),
	    teleport steles at 0.52 R and arrival points at 0.36 R toward each
	    other island, the comet zone (28 studs) is free of blocking decor.

	Usage (Studio Command Bar, Edit mode, then File > Save):
		require(game.ServerStorage.World.MapBuilder).Build()
	Re-running replaces only what it built (models carry AstreiaBuilt = true,
	plus the server placeholder models of the same names).
]]

local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config")) :: any

local MapBuilder = {}

-- V3 Phase 3: social hub (leaderboard monoliths + celestial shop). Optional.
local SocialHubBuilder: any = nil
do
	local module = script.Parent and script.Parent:FindFirstChild("SocialHubBuilder")
	if module and module:IsA("ModuleScript") then
		local ok, result = pcall(require, module)
		if ok then
			SocialHubBuilder = result
		else
			warn("[ASTREIA.MapBuilder] SocialHubBuilder n'a pas pu être chargé : " .. tostring(result))
		end
	end
end

-- ============================================================================
-- Palette & constants
-- ============================================================================

local C = {
	GrassTwilight = Color3.fromRGB(58, 92, 104),
	GrassDeep = Color3.fromRGB(40, 66, 86),
	SoilViolet = Color3.fromRGB(72, 54, 96),
	RockDark = Color3.fromRGB(46, 40, 72),
	RockMid = Color3.fromRGB(70, 60, 104),
	RockLight = Color3.fromRGB(104, 92, 142),
	StonePale = Color3.fromRGB(176, 168, 204),
	StoneWarm = Color3.fromRGB(196, 182, 170),
	Brass = Color3.fromRGB(214, 168, 96),
	Wood = Color3.fromRGB(110, 78, 66),
	AuroraTeal = Color3.fromRGB(88, 232, 214),
	NebulaViolet = Color3.fromRGB(170, 120, 255),
	WarmGold = Color3.fromRGB(255, 200, 120),
	RosePink = Color3.fromRGB(255, 140, 200),
	IceBlue = Color3.fromRGB(150, 210, 255),
}

local ISLAND_THEME = {
	SanctuaryIsle = {
		grass = C.GrassTwilight,
		flowers = { C.WarmGold, C.RosePink, C.AuroraTeal },
		crystal = C.WarmGold,
		treeLeaves = { Color3.fromRGB(120, 96, 180), Color3.fromRGB(90, 150, 170) },
		trees = 5,
	},
	WhisperingAtoll = {
		grass = Color3.fromRGB(46, 100, 110),
		flowers = { C.AuroraTeal, C.IceBlue, Color3.fromRGB(180, 255, 230) },
		crystal = C.AuroraTeal,
		treeLeaves = { Color3.fromRGB(70, 160, 160), Color3.fromRGB(110, 190, 210) },
		trees = 6,
	},
	CelestialSpire = {
		grass = Color3.fromRGB(66, 62, 112),
		flowers = { C.NebulaViolet, C.RosePink, C.WarmGold },
		crystal = C.NebulaViolet,
		treeLeaves = { Color3.fromRGB(140, 100, 210), Color3.fromRGB(190, 120, 200) },
		trees = 5,
	},
}

local GROUND_THICKNESS = 6
local SEED = 18072

-- ============================================================================
-- Part helpers
-- ============================================================================

type Props = { [string]: any }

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
		instance.TopSurface = Enum.SurfaceType.Smooth
		instance.BottomSurface = Enum.SurfaceType.Smooth
	end
	instance.Parent = parent
	return instance
end

-- Walkable / solid geometry (raycasts can hit it).
local function solid(className: string, props: Props): any
	return make(className, props)
end

-- Decoration: invisible to raycasts, touch events, and shadows; never blocks spawns.
local function decor(className: string, props: Props): any
	if props.CanCollide == nil then
		props.CanCollide = false
	end
	props.CanQuery = false
	props.CanTouch = false
	if props.CastShadow == nil then
		props.CastShadow = false
	end
	return make(className, props)
end

local function setPersistent(m: Model)
	pcall(function()
		m.ModelStreamingMode = Enum.ModelStreamingMode.Persistent
	end)
end

-- Vertical disc (Cylinder axis is X): top surface at topY.
local function discCFrame(center: Vector3, topY: number, height: number): CFrame
	return CFrame.new(center.X, topY - height / 2, center.Z) * CFrame.Angles(0, 0, math.rad(90))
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

local function folder(name: string, parent: Instance): Folder
	local f = Instance.new("Folder")
	f.Name = name
	f.Parent = parent
	return f
end

local function horizontalDir(from: Vector3, to: Vector3): Vector3
	local d = Vector3.new(to.X - from.X, 0, to.Z - from.Z)
	return if d.Magnitude > 0 then d.Unit else Vector3.new(0, 0, -1)
end

-- ============================================================================
-- Reserved areas (kept flat and free of blocking decor)
-- ============================================================================

type Reserved = { position: Vector3, radius: number }

local function reservedFor(island: any): { Reserved }
	local list: { Reserved } = {}
	for _, other in Config.Islands do
		if other.Id ~= island.Id then
			local dir = horizontalDir(island.Center, other.Center)
			-- Teleport stele (0.52 R) + arrival point from that island (0.36 R)
			table.insert(list, { position = island.Center + dir * island.Radius * 0.52, radius = 9 })
			table.insert(list, { position = island.Center + dir * island.Radius * 0.36, radius = 7 })
			-- Bridge landing corridor at the edge
			table.insert(list, { position = island.Center + dir * island.Radius * 0.85, radius = 10 })
		end
	end
	if island.Id == "SanctuaryIsle" then
		table.insert(list, { position = island.Center + Vector3.new(-22, 0, 28), radius = 10 }) -- quest board
		table.insert(list, { position = island.Center + Vector3.new(22, 0, 28), radius = 10 }) -- leaderboard
		table.insert(list, { position = island.Center + Vector3.new(0, 0, 42), radius = 8 }) -- spawn
		table.insert(list, { position = island.Center + Vector3.new(0, 0, 24), radius = 8 }) -- wishing well (server)
		table.insert(list, { position = island.Center + Vector3.new(-28, 0, -4), radius = 10 }) -- daily reward shrine (server)
		table.insert(list, { position = island.Center + Vector3.new(28, 0, -4), radius = 10 }) -- sanctuary campfire (server)
		table.insert(list, { position = island.Center, radius = 26 }) -- observatory plaza
		if SocialHubBuilder then
			for _, area in SocialHubBuilder.Reserved(island) do
				table.insert(list, area) -- leaderboard monoliths + celestial shop
			end
		end
	else
		table.insert(list, { position = island.Center, radius = 30 }) -- comet zone
	end
	return list
end

local function isFree(list: { Reserved }, position: Vector3, margin: number): boolean
	for _, r in list do
		local d = Vector3.new(position.X - r.position.X, 0, position.Z - r.position.Z).Magnitude
		if d < r.radius + margin then
			return false
		end
	end
	return true
end

local function randomPointInRing(rng: Random, center: Vector3, minR: number, maxR: number): Vector3
	local r = math.sqrt(rng:NextNumber(minR * minR, maxR * maxR))
	local a = rng:NextNumber(0, math.pi * 2)
	return Vector3.new(center.X + math.cos(a) * r, center.Y, center.Z + math.sin(a) * r)
end

-- ============================================================================
-- Island base: grass top, faceted rim, layered rock underside, crystals
-- ============================================================================

local function buildIslandBase(island: any, theme: any, parent: Model, rng: Random)
	local R = island.Radius
	local top = island.Center.Y
	local center = island.Center

	-- Walkable grass disc (raycast target)
	solid("Part", {
		Name = "Ground",
		Shape = Enum.PartType.Cylinder,
		Material = Enum.Material.Grass,
		Color = theme.grass,
		Size = Vector3.new(GROUND_THICKNESS, R * 2, R * 2),
		CFrame = discCFrame(center, top, GROUND_THICKNESS),
		Parent = parent,
	})
	-- Soil band just under the grass (shows at the edge)
	decor("Part", {
		Name = "SoilBand",
		Shape = Enum.PartType.Cylinder,
		Material = Enum.Material.Ground,
		Color = C.SoilViolet,
		Size = Vector3.new(5, R * 2 - 2, R * 2 - 2),
		CFrame = discCFrame(center, top - GROUND_THICKNESS + 0.5, 5),
		CanCollide = true,
		Parent = parent,
	})

	-- Faceted rim rocks (low walls, gaps for bridges/steles)
	local reserved = reservedFor(island)
	local rimCount = math.floor(R / 4)
	for i = 1, rimCount do
		local a = (i / rimCount) * math.pi * 2 + rng:NextNumber(-0.05, 0.05)
		local pos = Vector3.new(center.X + math.cos(a) * (R - 1.5), top, center.Z + math.sin(a) * (R - 1.5))
		if isFree(reserved, pos, 2) and rng:NextNumber() < 0.75 then
			local h = rng:NextNumber(2.5, 6)
			decor("Part", {
				Name = "RimRock",
				Material = Enum.Material.Slate,
				Color = C.RockMid:Lerp(C.RockLight, rng:NextNumber()),
				Size = Vector3.new(rng:NextNumber(4, 7), h, rng:NextNumber(4, 8)),
				CFrame = CFrame.new(pos + Vector3.new(0, h / 2 - 1.2, 0))
					* CFrame.Angles(rng:NextNumber(-0.25, 0.25), a + rng:NextNumber(-0.4, 0.4), rng:NextNumber(-0.25, 0.25)),
				CanCollide = true,
				Parent = parent,
			})
		end
	end

	-- Underside: tapering rock layers + outward wedge facets
	local underside = model("Underside", parent)
	local layers = 6
	for layer = 1, layers do
		local t = layer / layers
		local radius = R * (1 - t * 0.82)
		local thickness = 9
		local layerTop = top - GROUND_THICKNESS - (layer - 1) * 8
		local color = C.RockMid:Lerp(C.RockDark, t)
		decor("Part", {
			Name = "Layer" .. layer,
			Shape = Enum.PartType.Cylinder,
			Material = Enum.Material.Rock,
			Color = color,
			Size = Vector3.new(thickness, radius * 2, radius * 2),
			CFrame = discCFrame(center, layerTop, thickness) * CFrame.Angles(rng:NextNumber(0, math.pi), 0, 0),
			Parent = underside,
		})
		local facets = math.floor(radius / 5) + 5
		for f = 1, facets do
			local a = (f / facets) * math.pi * 2 + rng:NextNumber(-0.1, 0.1)
			local pos = Vector3.new(center.X + math.cos(a) * radius * 0.92, layerTop - thickness * 0.6, center.Z + math.sin(a) * radius * 0.92)
			local look = CFrame.lookAt(pos, Vector3.new(center.X, pos.Y, center.Z))
			decor("WedgePart", {
				Name = "Facet",
				Material = Enum.Material.Slate,
				Color = color:Lerp(C.RockLight, rng:NextNumber(0, 0.3)),
				Size = Vector3.new(rng:NextNumber(6, 11), rng:NextNumber(8, 13), rng:NextNumber(5, 9)),
				-- Upside-down wedge, slope facing outward/down: faceted cone look.
				CFrame = look * CFrame.Angles(math.rad(180), 0, 0) * CFrame.Angles(0, 0, rng:NextNumber(-0.2, 0.2)),
				Parent = underside,
			})
		end
	end

	-- Stalactite tip
	local tipTop = top - GROUND_THICKNESS - layers * 8
	for i = 1, 3 do
		local offset = Vector3.new(rng:NextNumber(-4, 4), 0, rng:NextNumber(-4, 4))
		decor("CornerWedgePart", {
			Name = "Tip",
			Material = Enum.Material.Slate,
			Color = C.RockDark,
			Size = Vector3.new(rng:NextNumber(5, 8), rng:NextNumber(10, 18), rng:NextNumber(5, 8)),
			CFrame = CFrame.new(center + offset + Vector3.new(0, tipTop - center.Y - 6, 0))
				* CFrame.Angles(math.rad(180), i * 2.1, 0),
			Parent = underside,
		})
	end

	-- Bioluminescent hanging crystals under the island
	for i = 1, math.floor(R / 6) do
		local p = randomPointInRing(rng, center, R * 0.15, R * 0.7)
		local depth = top - GROUND_THICKNESS - rng:NextNumber(4, 30)
		local len = rng:NextNumber(3, 9)
		local crystal = decor("Part", {
			Name = "HangingCrystal",
			Material = Enum.Material.Neon,
			Color = theme.crystal,
			Size = Vector3.new(0.9, len, 0.9),
			CFrame = CFrame.new(p.X, depth - len / 2, p.Z) * CFrame.Angles(rng:NextNumber(-0.3, 0.3), rng:NextNumber(0, 3), rng:NextNumber(-0.3, 0.3)),
			Parent = underside,
		})
		if i % 3 == 0 then
			light(crystal, theme.crystal, 12, 0.7)
		end
	end
end

-- ============================================================================
-- Flora: glowing flowers, mushrooms, biolum grass, star trees
-- ============================================================================

local function flower(parent: Instance, pos: Vector3, color: Color3, rng: Random, withLight: boolean)
	local h = rng:NextNumber(0.8, 1.8)
	decor("Part", {
		Name = "Stem",
		Material = Enum.Material.SmoothPlastic,
		Color = Color3.fromRGB(60, 110, 100),
		Size = Vector3.new(0.14, h, 0.14),
		CFrame = CFrame.new(pos + Vector3.new(0, h / 2, 0)) * CFrame.Angles(rng:NextNumber(-0.2, 0.2), 0, rng:NextNumber(-0.2, 0.2)),
		Parent = parent,
	})
	-- Matte petals: glowing ground decor read like catchable stars, so only a
	-- small, half-transparent heart glows on the flowers that carry a light.
	local bloom = decor("Part", {
		Name = "Bloom",
		Shape = Enum.PartType.Ball,
		Material = Enum.Material.SmoothPlastic,
		Color = color:Lerp(Color3.fromRGB(40, 34, 70), 0.35),
		Size = Vector3.one * rng:NextNumber(0.35, 0.55),
		CFrame = CFrame.new(pos + Vector3.new(0, h, 0)),
		Parent = parent,
	})
	if withLight then
		decor("Part", {
			Name = "BloomHeart",
			Shape = Enum.PartType.Ball,
			Material = Enum.Material.Neon,
			Color = color,
			Transparency = 0.45,
			Size = Vector3.one * 0.16,
			CFrame = bloom.CFrame * CFrame.new(0, 0.18, 0),
			Parent = parent,
		})
		light(bloom, color, 5, 0.35)
	end
end

local function mushroom(parent: Instance, pos: Vector3, color: Color3, rng: Random)
	local h = rng:NextNumber(0.8, 2)
	decor("Part", {
		Name = "MushroomStem",
		Material = Enum.Material.SmoothPlastic,
		Color = C.StonePale,
		Size = Vector3.new(0.35, h, 0.35),
		CFrame = CFrame.new(pos + Vector3.new(0, h / 2, 0)),
		Parent = parent,
	})
	local w = rng:NextNumber(1.2, 2.2)
	-- Flattened dome: Block + Sphere mesh (Ball parts cannot be non-uniform).
	local glowing = rng:NextNumber() < 0.33
	local cap = decor("Part", {
		Name = "MushroomCap",
		Material = if glowing then Enum.Material.Neon else Enum.Material.SmoothPlastic,
		Color = if glowing then color:Lerp(Color3.fromRGB(40, 34, 70), 0.3) else color:Lerp(Color3.fromRGB(40, 34, 70), 0.45),
		Transparency = if glowing then 0.3 else 0,
		Size = Vector3.new(w, w * 0.45, w),
		CFrame = CFrame.new(pos + Vector3.new(0, h, 0)),
		Parent = parent,
	})
	make("SpecialMesh", { MeshType = Enum.MeshType.Sphere, Parent = cap })
end

local function grassTuft(parent: Instance, pos: Vector3, color: Color3, rng: Random)
	for i = 1, 3 do
		local h = rng:NextNumber(0.6, 1.4)
		decor("WedgePart", {
			Name = "GlowBlade",
			Material = Enum.Material.SmoothPlastic,
			Color = color:Lerp(Color3.fromRGB(50, 90, 96), 0.55),
			Transparency = 0,
			Size = Vector3.new(0.12, h, 0.5),
			CFrame = CFrame.new(pos + Vector3.new(rng:NextNumber(-0.4, 0.4), h / 2, rng:NextNumber(-0.4, 0.4)))
				* CFrame.Angles(0, i * 2.1, rng:NextNumber(-0.25, 0.25)),
			Parent = parent,
		})
	end
end

local function starTree(parent: Instance, pos: Vector3, theme: any, rng: Random)
	local tree = model("StarTree", parent)
	local trunkH = rng:NextNumber(7, 11)
	local lean = rng:NextNumber(-0.12, 0.12)
	decor("Part", {
		Name = "Trunk",
		Material = Enum.Material.Wood,
		Color = C.Wood,
		Size = Vector3.new(1.4, trunkH, 1.4),
		CFrame = CFrame.new(pos + Vector3.new(0, trunkH / 2, 0)) * CFrame.Angles(lean, rng:NextNumber(0, 3), -lean),
		CanCollide = true,
		Parent = tree,
	})
	local crown = pos + Vector3.new(0, trunkH, 0)
	for i = 1, 4 do
		local s = rng:NextNumber(4, 7)
		decor(if i % 2 == 0 then "WedgePart" else "Part", {
			Name = "Canopy",
			Material = Enum.Material.Grass,
			Color = theme.treeLeaves[(i % #theme.treeLeaves) + 1],
			Size = Vector3.new(s, s * 0.7, s),
			CFrame = CFrame.new(crown + Vector3.new(rng:NextNumber(-2, 2), rng:NextNumber(-0.5, 2.5), rng:NextNumber(-2, 2)))
				* CFrame.Angles(rng:NextNumber(-0.5, 0.5), rng:NextNumber(0, 3), rng:NextNumber(-0.5, 0.5)),
			Parent = tree,
		})
	end
	-- Firefly swarm around the crown
	local swarm = decor("Part", {
		Name = "FireflySwarm",
		Transparency = 1,
		Size = Vector3.new(8, 5, 8),
		CFrame = CFrame.new(crown + Vector3.new(0, -1, 0)),
		Parent = tree,
	})
	make("ParticleEmitter", {
		Name = "Fireflies",
		Color = ColorSequence.new(Color3.fromRGB(255, 240, 150), Color3.fromRGB(190, 255, 170)),
		LightEmission = 1,
		LightInfluence = 0,
		Size = NumberSequence.new(0.18),
		Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 1),
			NumberSequenceKeypoint.new(0.25, 0),
			NumberSequenceKeypoint.new(0.5, 0.7),
			NumberSequenceKeypoint.new(0.75, 0),
			NumberSequenceKeypoint.new(1, 1),
		}),
		Lifetime = NumberRange.new(4, 6),
		Rate = 4,
		Speed = NumberRange.new(0.3, 0.8),
		SpreadAngle = Vector2.new(180, 180),
		Drag = 0.6,
		Parent = swarm,
	})

	-- Hanging glow fruits
	for i = 1, 3 do
		local fruitPos = crown + Vector3.new(rng:NextNumber(-3, 3), rng:NextNumber(-2.5, -1), rng:NextNumber(-3, 3))
		local fruit = decor("Part", {
			Name = "GlowFruit",
			Shape = Enum.PartType.Ball,
			Material = Enum.Material.Neon,
			Color = theme.crystal,
			Size = Vector3.one * 0.7,
			CFrame = CFrame.new(fruitPos),
			Parent = tree,
		})
		if i == 1 then
			light(fruit, theme.crystal, 10, 0.8)
		end
	end
end

local function scatterFlora(island: any, theme: any, parent: Model, rng: Random)
	local flora = model("Flora", parent)
	local reserved = reservedFor(island)
	local R = island.Radius
	local center = island.Center

	local function spot(minR: number, maxR: number, margin: number): Vector3?
		for _ = 1, 12 do
			local p = randomPointInRing(rng, center, minR, maxR)
			if isFree(reserved, p, margin) then
				return p
			end
		end
		return nil
	end

	for i = 1, math.floor(R * 1.1) do
		local p = spot(4, R - 4, 0)
		if p then
			local color = theme.flowers[(i % #theme.flowers) + 1]
			flower(flora, p, color, rng, i % 10 == 0)
		end
	end
	for _ = 1, math.floor(R * 0.5) do
		local p = spot(4, R - 3, 0)
		if p then
			grassTuft(flora, p, theme.crystal:Lerp(C.AuroraTeal, 0.5), rng)
		end
	end
	for i = 1, math.floor(R / 6) do
		local p = spot(8, R - 6, 2)
		if p then
			for k = 1, rng:NextInteger(2, 4) do
				local offset = Vector3.new(rng:NextNumber(-1.5, 1.5), 0, rng:NextNumber(-1.5, 1.5))
				mushroom(flora, p + offset, theme.flowers[((i + k) % #theme.flowers) + 1], rng)
			end
		end
	end
	for _ = 1, theme.trees do
		local p = spot(R * 0.45, R - 8, 6)
		if p then
			starTree(flora, p, theme, rng)
		end
	end
end

-- ============================================================================
-- Star cascades: luminous falls pouring off the island edge into the void
-- ============================================================================

local function buildStarCascades(island: any, theme: any, parent: Model, rng: Random)
	local cascades = model("StarCascades", parent)
	local reserved = reservedFor(island)
	local placed = 0
	for attempt = 1, 40 do
		if placed >= 3 then
			break
		end
		local a = rng:NextNumber(0, math.pi * 2)
		local edge = island.Center + Vector3.new(math.cos(a) * (island.Radius + 0.5), 0, math.sin(a) * (island.Radius + 0.5))
		local ok = isFree(reserved, edge, 8)
		-- Keep cascades apart from each other.
		for _, existing in cascades:GetChildren() do
			if existing:IsA("BasePart") and (existing.Position - edge).Magnitude < island.Radius * 0.8 then
				ok = false
			end
		end
		if ok then
			placed += 1
			local outward = Vector3.new(math.cos(a), 0, math.sin(a))
			local source = decor("Part", {
				Name = "CascadeSource",
				Transparency = 1,
				Size = Vector3.new(1, 1, 7),
				CFrame = CFrame.lookAt(edge - Vector3.new(0, 1.5, 0), edge - Vector3.new(0, 1.5, 0) + outward)
					* CFrame.Angles(0, math.rad(90), 0),
				Parent = cascades,
			})
			make("ParticleEmitter", {
				Name = "Stardrops",
				Color = ColorSequence.new(theme.crystal:Lerp(Color3.new(1, 1, 1), 0.35), theme.crystal),
				LightEmission = 1,
				LightInfluence = 0,
				Size = NumberSequence.new({
					NumberSequenceKeypoint.new(0, 0.22),
					NumberSequenceKeypoint.new(1, 0.05),
				}),
				Transparency = NumberSequence.new(0.3, 1),
				Lifetime = NumberRange.new(5, 8),
				Rate = 12,
				Speed = NumberRange.new(1, 3),
				EmissionDirection = Enum.NormalId.Bottom,
				SpreadAngle = Vector2.new(10, 10),
				Acceleration = Vector3.new(0, -5, 0) + outward * 0.6,
				Parent = source,
			})
			local top = make("Attachment", { Name = "FallTop", Parent = source })
			local bottom = make("Attachment", { Name = "FallBottom", Position = Vector3.new(0, -80, 0), Parent = source })
			make("Beam", {
				Name = "LightFall",
				Attachment0 = top,
				Attachment1 = bottom,
				Color = ColorSequence.new(theme.crystal, C.NebulaViolet),
				-- Faint, thin veil: a wide opaque beam read as a white plank.
				Transparency = NumberSequence.new({
					NumberSequenceKeypoint.new(0, 0.8),
					NumberSequenceKeypoint.new(0.6, 0.92),
					NumberSequenceKeypoint.new(1, 1),
				}),
				LightEmission = 0.6,
				LightInfluence = 0,
				Width0 = 1.4,
				Width1 = 2.6,
				FaceCamera = true,
				TextureSpeed = 1,
				Parent = source,
			})
			light(source, theme.crystal, 12, 0.5)
		end
	end
	local _ = rng:NextNumber() -- keep the stream stable whatever was placed
end

-- ============================================================================
-- Spawn zones (markers, compatible with StarSpawner's disc of 0.85 R)
-- ============================================================================

local function runeCircle(parent: Instance, pos: Vector3, radius: number, color: Color3)
	local count = math.max(8, math.floor(radius * 3))
	for i = 1, count do
		local a = (i / count) * math.pi * 2
		decor("Part", {
			Name = "Rune",
			Material = Enum.Material.Neon,
			Color = color,
			Transparency = 0.5,
			Size = Vector3.new(0.5, 0.08, radius * 2 * math.pi / count * 0.6),
			CFrame = CFrame.new(pos + Vector3.new(math.cos(a) * radius, 0.06, math.sin(a) * radius)) * CFrame.Angles(0, -a, 0),
			Parent = parent,
		})
	end
end

local function buildSpawnZones(island: any, theme: any, parent: Model, rng: Random)
	local zones = folder("SpawnZones", parent)
	-- One authoritative marker matching StarSpawner (center, 0.85 R).
	local marker = decor("Part", {
		Name = "Zone_Main",
		Shape = Enum.PartType.Cylinder,
		Transparency = 1,
		Size = Vector3.new(1, island.Radius * 1.7, island.Radius * 1.7),
		CFrame = discCFrame(island.Center, island.Center.Y + 0.5, 1),
		Parent = zones,
	})
	marker:SetAttribute("IslandId", island.Id)
	marker:SetAttribute("Radius", island.Radius * 0.85)
	marker:SetAttribute("SpawnWeight", island.SpawnWeight)

	-- Visible glowing rune circles (decor) on capture islands.
	if island.Id ~= "SanctuaryIsle" then
		local reserved = reservedFor(island)
		for i = 1, 3 do
			for _ = 1, 10 do
				local p = randomPointInRing(rng, island.Center, island.Radius * 0.35, island.Radius * 0.75)
				if isFree(reserved, p, 4) then
					local circleModel = model("RuneCircle_" .. i, zones)
					runeCircle(circleModel, p, rng:NextNumber(3, 5), theme.crystal)
					local sub = decor("Part", {
						Name = "Zone_" .. i,
						Transparency = 1,
						Size = Vector3.new(8, 1, 8),
						CFrame = CFrame.new(p + Vector3.new(0, 0.5, 0)),
						Parent = zones,
					})
					sub:SetAttribute("IslandId", island.Id)
					sub:SetAttribute("Radius", 4)
					break
				end
			end
		end
	end
end

-- ============================================================================
-- Sanctuary: Observatory
-- ============================================================================

local function lanternPost(parent: Instance, pos: Vector3, color: Color3)
	decor("Part", {
		Name = "Post",
		Material = Enum.Material.Wood,
		Color = C.Wood,
		Size = Vector3.new(0.5, 5, 0.5),
		CFrame = CFrame.new(pos + Vector3.new(0, 2.5, 0)),
		CanCollide = true,
		Parent = parent,
	})
	decor("Part", {
		Name = "Arm",
		Material = Enum.Material.Wood,
		Color = C.Wood,
		Size = Vector3.new(1.6, 0.3, 0.3),
		CFrame = CFrame.new(pos + Vector3.new(0.6, 4.9, 0)),
		Parent = parent,
	})
	local orb = decor("Part", {
		Name = "LanternOrb",
		Shape = Enum.PartType.Ball,
		Material = Enum.Material.Neon,
		Color = color,
		Size = Vector3.one * 0.9,
		CFrame = CFrame.new(pos + Vector3.new(1.2, 4.3, 0)),
		Parent = parent,
	})
	decor("Part", {
		Name = "LanternGlass",
		Shape = Enum.PartType.Ball,
		Material = Enum.Material.Glass,
		Color = color,
		Transparency = 0.6,
		Size = Vector3.one * 1.4,
		CFrame = orb.CFrame,
		Parent = parent,
	})
	light(orb, color, 14, 0.8)
end

local function buildObservatory(island: any, parent: Model, rng: Random)
	local obs = model("Observatory", parent)
	setPersistent(obs)
	local c = island.Center
	local top = c.Y

	-- Two-tier stone plaza (walkable)
	solid("Part", {
		Name = "PlazaStep",
		Shape = Enum.PartType.Cylinder,
		Material = Enum.Material.Slate,
		Color = C.StonePale:Lerp(C.RockLight, 0.4),
		Size = Vector3.new(0.7, 46, 46),
		CFrame = discCFrame(c, top + 0.7, 0.7),
		Parent = obs,
	})
	solid("Part", {
		Name = "Plaza",
		Shape = Enum.PartType.Cylinder,
		Material = Enum.Material.Slate,
		Color = C.StonePale:Lerp(C.RockLight, 0.35),
		Size = Vector3.new(0.7, 40, 40),
		CFrame = discCFrame(c, top + 1.4, 0.7),
		Parent = obs,
	})
	-- Inlaid glowing rings (decor)
	runeCircle(obs, Vector3.new(c.X, top + 1.4, c.Z), 17, C.AuroraTeal)
	runeCircle(obs, Vector3.new(c.X, top + 1.4, c.Z), 9, C.WarmGold)
	-- Radial gold lines
	for i = 0, 7 do
		local a = i * math.pi / 4
		decor("Part", {
			Name = "Ray",
			Material = Enum.Material.Neon,
			Color = C.WarmGold,
			Transparency = 0.35,
			Size = Vector3.new(7, 0.06, 0.25),
			CFrame = CFrame.new(c + Vector3.new(math.cos(a) * 13, 1.44, math.sin(a) * 13)) * CFrame.Angles(0, -a, 0),
			Parent = obs,
		})
	end

	-- ---------------- Gacha altar (centre) ----------------
	local altar = model("GachaAltar", obs)
	setPersistent(altar)
	altar:SetAttribute("AstreiaRole", "GachaAltar")
	solid("Part", {
		Name = "AltarBase",
		Shape = Enum.PartType.Cylinder,
		Material = Enum.Material.Marble,
		Color = C.StonePale,
		Size = Vector3.new(1.6, 9, 9),
		CFrame = discCFrame(c, top + 3, 1.6),
		Parent = altar,
	})
	solid("Part", {
		Name = "AltarTop",
		Shape = Enum.PartType.Cylinder,
		Material = Enum.Material.Marble,
		Color = C.StoneWarm,
		Size = Vector3.new(1, 6.5, 6.5),
		CFrame = discCFrame(c, top + 4, 1),
		Parent = altar,
	})
	local crystalCenter = c + Vector3.new(0, 9, 0)
	-- Diamond crystal from two mirrored corner wedges per side
	for i = 0, 3 do
		local yaw = i * math.pi / 2
		decor("CornerWedgePart", {
			Name = "CrystalTop",
			Material = Enum.Material.Neon,
			Color = C.WarmGold,
			Size = Vector3.new(1.6, 3.2, 1.6),
			CFrame = CFrame.new(crystalCenter + Vector3.new(0, 1.6, 0)) * CFrame.Angles(0, yaw, 0) * CFrame.new(-0.8, 0, 0.8),
			Parent = altar,
		})
		decor("CornerWedgePart", {
			Name = "CrystalBottom",
			Material = Enum.Material.Neon,
			Color = C.RosePink:Lerp(C.WarmGold, 0.5),
			Size = Vector3.new(1.6, 3.2, 1.6),
			CFrame = CFrame.new(crystalCenter - Vector3.new(0, 1.6, 0))
				* CFrame.Angles(math.rad(180), yaw, 0)
				* CFrame.new(-0.8, 0, 0.8),
			Parent = altar,
		})
	end
	local core = decor("Part", {
		Name = "CrystalCore",
		Shape = Enum.PartType.Ball,
		Material = Enum.Material.Neon,
		Color = C.WarmGold,
		Size = Vector3.one * 2.2,
		CFrame = CFrame.new(crystalCenter),
		Parent = altar,
	})
	light(core, C.WarmGold, 24, 1.3)
	make("ParticleEmitter", {
		Name = "Wishes",
		Color = ColorSequence.new(C.WarmGold, C.RosePink),
		LightEmission = 1,
		LightInfluence = 0,
		Size = NumberSequence.new(0.35, 0),
		Transparency = NumberSequence.new(0, 1),
		Lifetime = NumberRange.new(1.5, 3),
		Rate = 14,
		Speed = NumberRange.new(1, 3),
		SpreadAngle = Vector2.new(180, 180),
		Acceleration = Vector3.new(0, 1.5, 0),
		Parent = core,
	})
	-- Orbit ring of small neon stones
	for i = 1, 14 do
		local a = (i / 14) * math.pi * 2
		decor("Part", {
			Name = "OrbitStone",
			Material = Enum.Material.Neon,
			Color = if i % 2 == 0 then C.AuroraTeal else C.WarmGold,
			Size = Vector3.new(0.5, 0.5, 0.9),
			CFrame = CFrame.new(crystalCenter + Vector3.new(math.cos(a) * 4.5, math.sin(a * 2) * 0.4, math.sin(a) * 4.5))
				* CFrame.Angles(0, -a, 0),
			Parent = altar,
		})
	end
	-- Light column (Beam) rising to the sky
	local beamFrom = make("Attachment", { Name = "ColumnBottom", Position = Vector3.new(0, 0, 0), Parent = core })
	local beamTo = make("Attachment", { Name = "ColumnTop", Position = Vector3.new(0, 60, 0), Parent = core })
	make("Beam", {
		Name = "WishColumn",
		Attachment0 = beamFrom,
		Attachment1 = beamTo,
		Color = ColorSequence.new(C.WarmGold, C.NebulaViolet),
		Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0.55),
			NumberSequenceKeypoint.new(1, 1),
		}),
		LightEmission = 1,
		LightInfluence = 0,
		Width0 = 2.6,
		Width1 = 0.6,
		FaceCamera = true,
		Segments = 10,
		Parent = core,
	})

	-- ---------------- Ruined arch (south entrance) ----------------
	local arch = model("RuinedArch", obs)
	local archZ = c.Z + 19
	for side = -1, 1, 2 do
		local pillarPos = Vector3.new(c.X + side * 7, top + 1.4, archZ)
		local height = if side == -1 then 15 else 11
		decor("Part", {
			Name = "Pillar",
			Material = Enum.Material.Limestone,
			Color = C.StonePale,
			Size = Vector3.new(3, height, 3),
			CFrame = CFrame.new(pillarPos + Vector3.new(0, height / 2, 0)),
			CanCollide = true,
			Parent = arch,
		})
		decor("Part", {
			Name = "PillarBase",
			Material = Enum.Material.Limestone,
			Color = C.StoneWarm,
			Size = Vector3.new(4, 1.2, 4),
			CFrame = CFrame.new(pillarPos + Vector3.new(0, 0.6, 0)),
			CanCollide = true,
			Parent = arch,
		})
		-- Glowing rune strip
		decor("Part", {
			Name = "RuneStrip",
			Material = Enum.Material.Neon,
			Color = C.AuroraTeal,
			Size = Vector3.new(0.2, height * 0.6, 0.5),
			CFrame = CFrame.new(pillarPos + Vector3.new(side * -1.55, height * 0.5, 0)),
			Parent = arch,
		})
	end
	-- Broken lintel: one intact half + a wedge chunk
	decor("Part", {
		Name = "Lintel",
		Material = Enum.Material.Limestone,
		Color = C.StonePale,
		Size = Vector3.new(9, 2, 3.4),
		CFrame = CFrame.new(c.X - 3.5, top + 1.4 + 16, archZ) * CFrame.Angles(0, 0, math.rad(-4)),
		Parent = arch,
	})
	decor("WedgePart", {
		Name = "LintelBreak",
		Material = Enum.Material.Limestone,
		Color = C.StonePale,
		Size = Vector3.new(3.4, 2, 3),
		CFrame = CFrame.new(c.X + 2, top + 1.4 + 16, archZ) * CFrame.Angles(0, math.rad(90), 0),
		Parent = arch,
	})
	-- Glowing petals drifting down from the broken lintel
	local petalSource = decor("Part", {
		Name = "PetalSource",
		Transparency = 1,
		Size = Vector3.new(14, 1, 4),
		CFrame = CFrame.new(c.X, top + 1.4 + 15, archZ),
		Parent = arch,
	})
	make("ParticleEmitter", {
		Name = "Petals",
		Color = ColorSequence.new(C.RosePink, C.WarmGold),
		LightEmission = 0.6,
		LightInfluence = 0.2,
		Size = NumberSequence.new(0.28),
		Transparency = NumberSequence.new(0.1, 1),
		Lifetime = NumberRange.new(6, 9),
		Rate = 6,
		Speed = NumberRange.new(0.3, 0.8),
		SpreadAngle = Vector2.new(60, 60),
		Acceleration = Vector3.new(0.6, -0.9, 0.3),
		Rotation = NumberRange.new(0, 360),
		RotSpeed = NumberRange.new(-90, 90),
		Drag = 0.4,
		Parent = petalSource,
	})

	-- Fallen block beside the right pillar
	decor("Part", {
		Name = "FallenBlock",
		Material = Enum.Material.Limestone,
		Color = C.StoneWarm,
		Size = Vector3.new(4, 2, 3),
		CFrame = CFrame.new(c.X + 11, top + 2.2, archZ + 3) * CFrame.Angles(math.rad(12), math.rad(30), math.rad(-18)),
		CanCollide = true,
		Parent = arch,
	})

	-- ---------------- Stylised telescope (north) ----------------
	local base = Vector3.new(c.X, top + 1.4, c.Z - 12)
	-- Imported Blender hero mesh (assets/blender/export/AstreiaTelescope.fbx),
	-- via AssetModels.TryCloneImported (AstreiaAssets / AstreiaMeshes / AstreiaWorld).
	local importedScope: Model? = nil
	local assetModelsMod = script.Parent and script.Parent:FindFirstChild("AssetModels")
	if assetModelsMod and assetModelsMod:IsA("ModuleScript") then
		local ok, assetModels = pcall(require, assetModelsMod)
		if ok and assetModels and assetModels.TryCloneImported then
			local cloneOk, cloned = pcall(assetModels.TryCloneImported, "AstreiaTelescope")
			if cloneOk and cloned and typeof(cloned) == "Instance" and cloned:IsA("Model") then
				importedScope = cloned
			end
		end
	end
	if importedScope then
		local clone = importedScope
		clone.Name = "Telescope"
		clone:SetAttribute("AstreiaBuilt", true)
		clone:SetAttribute("AstreiaRole", "Telescope")
		setPersistent(clone)
		CollectionService:AddTag(clone, "AstreiaTelescope")
		for _, d in clone:GetDescendants() do
			if d:IsA("BasePart") then
				d.Anchored = true
				d.CanQuery = false
				d.CanTouch = false
				d.CastShadow = false
			end
		end
		-- Model pivot = between the tripod feet; optional "YawDegrees" attribute
		-- on the source model lets you turn it toward the north sky.
		local yaw = clone:GetAttribute("YawDegrees")
		clone:PivotTo(CFrame.new(base) * CFrame.Angles(0, math.rad(if type(yaw) == "number" then yaw else 0), 0))
		clone.Parent = obs
		-- Lens glow (FBX has no lights)
		local lens: BasePart? = nil
		for _, d in clone:GetDescendants() do
			if d:IsA("BasePart") and string.find(d.Name, "^Lens") then
				lens = d
				break
			end
		end
		if lens then
			light(lens, C.AuroraTeal, 12, 1.1)
		end
	else
		local scope = model("Telescope", obs)
		scope:SetAttribute("AstreiaRole", "Telescope")
		setPersistent(scope)
		CollectionService:AddTag(scope, "AstreiaTelescope")
		-- Tripod
		for i = 0, 2 do
			local a = i * math.pi * 2 / 3
			local foot = base + Vector3.new(math.cos(a) * 3.2, 0, math.sin(a) * 3.2)
			local head = base + Vector3.new(0, 6, 0)
			local mid = (foot + head) / 2
			decor("Part", {
				Name = "Leg",
				Material = Enum.Material.Wood,
				Color = C.Wood,
				Size = Vector3.new(0.45, (head - foot).Magnitude, 0.45),
				CFrame = CFrame.lookAt(mid, head) * CFrame.Angles(math.rad(90), 0, 0),
				CanCollide = true,
				Parent = scope,
			})
		end
		local mount = decor("Part", {
			Name = "Mount",
			Shape = Enum.PartType.Ball,
			Material = Enum.Material.Metal,
			Color = C.Brass,
			Size = Vector3.one * 1.4,
			CFrame = CFrame.new(base + Vector3.new(0, 6.2, 0)),
			Parent = scope,
		})
		-- Tube pointing up toward the north sky (local +X = objective end)
		local tubeCF = CFrame.new(mount.Position) * CFrame.Angles(math.rad(38), 0, 0) * CFrame.Angles(0, math.rad(90), 0)
		local tubeLength = 11
		decor("Part", {
			Name = "Tube",
			Shape = Enum.PartType.Cylinder,
			Material = Enum.Material.Metal,
			Color = C.Brass,
			Size = Vector3.new(tubeLength, 2, 2),
			CFrame = tubeCF * CFrame.new(tubeLength * 0.25, 0, 0),
			Parent = scope,
		})
		decor("Part", {
			Name = "TubeBand",
			Shape = Enum.PartType.Cylinder,
			Material = Enum.Material.Metal,
			Color = Color3.fromRGB(90, 70, 120),
			Size = Vector3.new(0.6, 2.3, 2.3),
			CFrame = tubeCF * CFrame.new(tubeLength * 0.6, 0, 0),
			Parent = scope,
		})
		decor("Part", {
			Name = "Eyepiece",
			Shape = Enum.PartType.Cylinder,
			Material = Enum.Material.Metal,
			Color = C.Brass,
			Size = Vector3.new(2, 0.9, 0.9),
			CFrame = tubeCF * CFrame.new(-tubeLength * 0.3, 0, 0),
			Parent = scope,
		})
		local lens = decor("Part", {
			Name = "Lens",
			Shape = Enum.PartType.Cylinder,
			Material = Enum.Material.Neon,
			Color = C.AuroraTeal,
			Size = Vector3.new(0.3, 2.1, 2.1),
			CFrame = tubeCF * CFrame.new(tubeLength * 0.75 + 0.1, 0, 0),
			Parent = scope,
		})
		light(lens, C.AuroraTeal, 12, 1.2)
	end

	-- ---------------- Lantern posts around the plaza ----------------
	for i = 0, 7 do
		local a = i * math.pi / 4 + math.pi / 8
		local p = Vector3.new(c.X + math.cos(a) * 21.5, top + 0.7, c.Z + math.sin(a) * 21.5)
		lanternPost(obs, p, if i % 2 == 0 then C.WarmGold else C.AuroraTeal)
	end

	-- ---------------- Glowing stone paths toward each bridge ----------------
	local paths = model("Paths", obs)
	for _, other in Config.Islands do
		if other.Id ~= island.Id then
			local dir = horizontalDir(c, other.Center)
			for d = 25, island.Radius - 4, 4.5 do
				local p = c + dir * d + Vector3.new(rng:NextNumber(-0.6, 0.6), 0, rng:NextNumber(-0.6, 0.6))
				solid("Part", {
					Name = "PathStone",
					Shape = Enum.PartType.Cylinder,
					Material = Enum.Material.Slate,
					Color = C.StonePale:Lerp(C.RockLight, rng:NextNumber(0.2, 0.5)),
					Size = Vector3.new(0.4, rng:NextNumber(2.6, 3.4), rng:NextNumber(2.6, 3.4)),
					CFrame = discCFrame(p, top + 0.25, 0.4),
					Parent = paths,
				})
				decor("Part", {
					Name = "PathGlow",
					Shape = Enum.PartType.Ball,
					Material = Enum.Material.Neon,
					Color = C.AuroraTeal,
					Transparency = 0.55,
					Size = Vector3.one * 0.22,
					CFrame = CFrame.new(p + Vector3.new(1.8, 0.3, 0)),
					Parent = paths,
				})
			end
		end
	end

	-- ---------------- Spawn point ----------------
	local spawnPos = c + Vector3.new(0, 0, 42)
	local spawn = make("SpawnLocation", {
		Name = "AstreiaSpawn",
		Material = Enum.Material.Slate,
		Color = C.StonePale,
		Size = Vector3.new(8, 0.6, 8),
		CFrame = CFrame.new(spawnPos + Vector3.new(0, 0.3, 0)),
		Neutral = true,
		Enabled = true,
		Duration = 0,
		Parent = obs,
	})
	runeCircle(obs, spawnPos + Vector3.new(0, 0.6, 0), 3.2, C.WarmGold)
	return spawn
end

-- ============================================================================
-- Capture islands: signature pieces
-- ============================================================================

local function crystalCluster(parent: Instance, pos: Vector3, color: Color3, rng: Random, scale: number)
	local cluster = model("CrystalCluster", parent)
	for i = 1, rng:NextInteger(3, 6) do
		local h = rng:NextNumber(2, 6) * scale
		local w = rng:NextNumber(0.8, 1.6) * scale
		-- Tinted glass shards (neon everywhere was blinding); one small neon
		-- core per cluster below gives the bioluminescent hint.
		decor("Part", {
			Name = "Crystal",
			Material = Enum.Material.Glass,
			Color = color:Lerp(Color3.fromRGB(40, 50, 90), rng:NextNumber(0.25, 0.45)),
			Transparency = 0.25,
			Reflectance = 0.15,
			Size = Vector3.new(w, h, w),
			CFrame = CFrame.new(pos + Vector3.new(rng:NextNumber(-1.5, 1.5) * scale, h / 2 - 0.4, rng:NextNumber(-1.5, 1.5) * scale))
				* CFrame.Angles(rng:NextNumber(-0.45, 0.45), rng:NextNumber(0, 3), rng:NextNumber(-0.45, 0.45)),
			CanCollide = false,
			Parent = cluster,
		})
	end
	local core = decor("Part", {
		Name = "CrystalCore",
		Material = Enum.Material.Neon,
		Color = color,
		Transparency = 0.35,
		Size = Vector3.new(0.35, 1.2, 0.35) * scale,
		CFrame = CFrame.new(pos + Vector3.new(0, 0.5 * scale, 0)) * CFrame.Angles(0, rng:NextNumber(0, 3), 0.2),
		Parent = cluster,
	})
	light(core, color, 9 * scale, 0.55)
end

local function buildAtollFeatures(island: any, theme: any, parent: Model, rng: Random)
	local feats = model("AtollFeatures", parent)
	local reserved = reservedFor(island)
	-- Crystal formations on the island
	for _ = 1, 9 do
		for _ = 1, 10 do
			local p = randomPointInRing(rng, island.Center, island.Radius * 0.4, island.Radius - 6)
			if isFree(reserved, p, 4) then
				crystalCluster(feats, p, theme.crystal, rng, rng:NextNumber(0.8, 1.4))
				break
			end
		end
	end
	-- Ring of small satellite islets (pure decor, outside the island radius)
	for i = 1, 7 do
		local a = (i / 7) * math.pi * 2 + 0.3
		local r = island.Radius + rng:NextNumber(14, 26)
		local p = island.Center + Vector3.new(math.cos(a) * r, rng:NextNumber(-10, 8), math.sin(a) * r)
		local size = rng:NextNumber(8, 14)
		local islet = model("Islet", feats)
		islet:SetAttribute("AstreiaFloat", rng:NextNumber(0.8, 1.8))
		decor("Part", {
			Name = "IsletTop",
			Shape = Enum.PartType.Cylinder,
			Material = Enum.Material.Grass,
			Color = theme.grass,
			Size = Vector3.new(2, size, size),
			CFrame = discCFrame(p, p.Y, 2),
			Parent = islet,
		})
		decor("CornerWedgePart", {
			Name = "IsletRock",
			Material = Enum.Material.Slate,
			Color = C.RockMid,
			Size = Vector3.new(size * 0.7, size * 0.9, size * 0.7),
			CFrame = CFrame.new(p - Vector3.new(0, size * 0.5, 0)) * CFrame.Angles(math.rad(180), a, 0),
			Parent = islet,
		})
		crystalCluster(islet, p, theme.crystal, rng, 0.7)
	end
end

local function buildSpireFeatures(island: any, theme: any, parent: Model, rng: Random)
	local root = model("SpireFeatures", parent)
	local c = island.Center
	-- Floating obelisk high above the centre (no footprint: comets/stars stay reachable)
	local feats = model("Obelisk", root)
	feats:SetAttribute("AstreiaFloat", 1.4)
	local obeliskCenter = c + Vector3.new(0, 34, 0)
	decor("Part", {
		Name = "Obelisk",
		Material = Enum.Material.Slate,
		Color = C.RockDark,
		Size = Vector3.new(5, 22, 5),
		CFrame = CFrame.new(obeliskCenter) * CFrame.Angles(0, math.rad(45), 0),
		Parent = feats,
	})
	for side = -1, 1, 2 do
		decor("WedgePart", {
			Name = "ObeliskTip",
			Material = Enum.Material.Slate,
			Color = C.RockDark,
			Size = Vector3.new(5, 5, 2.5),
			CFrame = CFrame.new(obeliskCenter + Vector3.new(0, 13.5, 0))
				* CFrame.Angles(0, math.rad(45) + (if side == 1 then 0 else math.pi), 0)
				* CFrame.new(0, 0, 1.25),
			Parent = feats,
		})
	end
	for i = 0, 3 do
		decor("Part", {
			Name = "ObeliskRune",
			Material = Enum.Material.Neon,
			Color = theme.crystal,
			Size = Vector3.new(0.3, 16, 0.6),
			CFrame = CFrame.new(obeliskCenter) * CFrame.Angles(0, math.rad(45) + i * math.pi / 2, 0) * CFrame.new(0, 0, 2.55),
			Parent = feats,
		})
	end
	local heart = decor("Part", {
		Name = "ObeliskHeart",
		Shape = Enum.PartType.Ball,
		Material = Enum.Material.Neon,
		Color = theme.crystal,
		Size = Vector3.one * 3,
		CFrame = CFrame.new(obeliskCenter - Vector3.new(0, 13, 0)),
		Parent = feats,
	})
	light(heart, theme.crystal, 40, 2)
	-- Light beam from the obelisk heart down to the ground
	local a0 = make("Attachment", { Parent = heart })
	local a1 = make("Attachment", { Position = Vector3.new(0, -(obeliskCenter.Y - 13 - c.Y), 0), Parent = heart })
	make("Beam", {
		Name = "SpireBeam",
		Attachment0 = a0,
		Attachment1 = a1,
		Color = ColorSequence.new(theme.crystal, C.RosePink),
		Transparency = NumberSequence.new(0.5, 0.9),
		LightEmission = 1,
		LightInfluence = 0,
		Width0 = 1.5,
		Width1 = 6,
		FaceCamera = true,
		Parent = heart,
	})
	-- Orbiting rock shards around the obelisk (client spins this model)
	local shardRing = model("ShardRing", root)
	shardRing:SetAttribute("AstreiaSpin", 8)
	for i = 1, 8 do
		local a = (i / 8) * math.pi * 2
		decor("CornerWedgePart", {
			Name = "Shard",
			Material = Enum.Material.Slate,
			Color = C.RockMid,
			Size = Vector3.new(2, 3, 2),
			CFrame = CFrame.new(obeliskCenter + Vector3.new(math.cos(a) * 10, rng:NextNumber(-6, 6), math.sin(a) * 10))
				* CFrame.Angles(rng:NextNumber(0, 3), rng:NextNumber(0, 3), rng:NextNumber(0, 3)),
			Parent = shardRing,
		})
	end
	-- Violet crystal clusters on the ground
	local reserved = reservedFor(island)
	for _ = 1, 6 do
		for _ = 1, 10 do
			local p = randomPointInRing(rng, c, island.Radius * 0.45, island.Radius - 6)
			if isFree(reserved, p, 4) then
				crystalCluster(root, p, theme.crystal, rng, rng:NextNumber(0.9, 1.5))
				break
			end
		end
	end
end

-- ============================================================================
-- Light bridges
-- ============================================================================

local function buildBridge(parent: Instance, from: any, to: any)
	local bridge = model(string.format("Bridge_%s_%s", from.Id, to.Id), parent)
	local dir = horizontalDir(from.Center, to.Center)
	local startPos = Vector3.new(from.Center.X, from.Center.Y, from.Center.Z) + dir * (from.Radius - 3)
	local endPos = Vector3.new(to.Center.X, to.Center.Y, to.Center.Z) - dir * (to.Radius - 3)
	local flat = Vector3.new(endPos.X - startPos.X, 0, endPos.Z - startPos.Z)
	local length = flat.Magnitude
	local rise = endPos.Y - startPos.Y

	-- Steps sized so each rise stays under ~1.2 studs (walkable without jumping).
	local steps = math.max(math.ceil(length / 3), math.ceil(math.abs(rise) / 1.1))
	local stepLength = length / steps
	local yaw = math.atan2(-dir.X, -dir.Z)

	local rails: { Attachment } = {}
	local railsRight: { Attachment } = {}
	for i = 0, steps - 1 do
		local t = (i + 0.5) / steps
		local pos = startPos + flat * t
		local y = startPos.Y + rise * ((i + 1) / steps)
		-- A gentle side-to-side sway makes the walkway feel floating.
		local sway = math.sin(t * math.pi * 3) * 1.2
		local right = Vector3.new(-dir.Z, 0, dir.X)
		local center = Vector3.new(pos.X, y - 0.5, pos.Z) + right * sway
		local stepCF = CFrame.new(center) * CFrame.Angles(0, yaw, 0)
		solid("Part", {
			Name = "Step",
			Material = Enum.Material.Glass,
			Color = C.IceBlue:Lerp(C.NebulaViolet, t),
			Transparency = 0.25,
			Size = Vector3.new(6, 1, stepLength + 0.35),
			CFrame = stepCF,
			Parent = bridge,
		})
		decor("Part", {
			Name = "StepGlow",
			Material = Enum.Material.Neon,
			Color = C.AuroraTeal:Lerp(C.NebulaViolet, t),
			Size = Vector3.new(6.2, 0.15, 0.3),
			CFrame = stepCF * CFrame.new(0, -0.45, -stepLength / 2),
			Parent = bridge,
		})
		-- Rail posts every 6 steps
		if i % 6 == 0 or i == steps - 1 then
			for side = -1, 1, 2 do
				local postCF = stepCF * CFrame.new(side * 3.1, 1.6, 0)
				local post = decor("Part", {
					Name = "RailPost",
					Material = Enum.Material.Neon,
					Color = C.AuroraTeal,
					Size = Vector3.new(0.3, 2.6, 0.3),
					CFrame = postCF,
					Parent = bridge,
				})
				local att = make("Attachment", { Position = Vector3.new(0, 1.3, 0), Parent = post })
				if side == -1 then
					table.insert(rails, att)
				else
					table.insert(railsRight, att)
				end
				if i % 12 == 0 then
					light(post, C.AuroraTeal, 10, 0.8)
				end
			end
		end
	end

	-- Beam rails between consecutive posts
	for _, list in { rails, railsRight } do
		for i = 1, #list - 1 do
			make("Beam", {
				Name = "LightRail",
				Attachment0 = list[i],
				Attachment1 = list[i + 1],
				Color = ColorSequence.new(C.AuroraTeal, C.NebulaViolet),
				Transparency = NumberSequence.new(0.2, 0.35),
				LightEmission = 1,
				LightInfluence = 0,
				Width0 = 0.35,
				Width1 = 0.35,
				CurveSize0 = -1.2,
				CurveSize1 = 1.2,
				FaceCamera = true,
				Segments = 12,
				Parent = list[i].Parent,
			})
		end
	end
end

-- ============================================================================
-- Sky dressing: aurora veil + distant rocks
-- ============================================================================

local function buildSky(rng: Random)
	local existing = Workspace:FindFirstChild("AstreiaSky")
	if existing then
		existing:Destroy()
	end
	local sky = model("AstreiaSky", Workspace)
	setPersistent(sky)

	local center = Vector3.zero
	for _, island in Config.Islands do
		center += island.Center
	end
	center /= #Config.Islands

	-- Aurora veil: wide curved beams high in the north sky.
	local anchor = decor("Part", {
		Name = "AuroraAnchor",
		Transparency = 1,
		Size = Vector3.one,
		CFrame = CFrame.new(center + Vector3.new(0, 380, -700)),
		Parent = sky,
	})
	local colors = {
		ColorSequence.new(C.AuroraTeal, C.IceBlue),
		ColorSequence.new(C.IceBlue, C.NebulaViolet),
		ColorSequence.new(C.AuroraTeal, C.NebulaViolet),
	}
	for i = 1, 3 do
		local a0 = make("Attachment", { Position = Vector3.new(-520 + i * 40, i * 25, i * 30), Parent = anchor })
		local a1 = make("Attachment", { Position = Vector3.new(520 - i * 30, -i * 15, -i * 20), Parent = anchor })
		make("Beam", {
			Name = "AuroraVeil",
			Attachment0 = a0,
			Attachment1 = a1,
			Color = colors[i],
			Transparency = NumberSequence.new({
				NumberSequenceKeypoint.new(0, 1),
				NumberSequenceKeypoint.new(0.3, 0.8),
				NumberSequenceKeypoint.new(0.7, 0.78),
				NumberSequenceKeypoint.new(1, 1),
			}),
			LightEmission = 1,
			LightInfluence = 0,
			Width0 = 90 - i * 10,
			Width1 = 110 - i * 15,
			CurveSize0 = 140 + i * 30,
			CurveSize1 = -120 - i * 20,
			Segments = 60,
			FaceCamera = false,
			Parent = anchor,
		})
	end

	-- Distant floating rocks around the archipelago
	for i = 1, 14 do
		local a = (i / 14) * math.pi * 2 + rng:NextNumber(-0.2, 0.2)
		local r = rng:NextNumber(380, 560)
		local p = center + Vector3.new(math.cos(a) * r, rng:NextNumber(-60, 120), math.sin(a) * r)
		local s = rng:NextNumber(10, 30)
		local rock = model("FarRock", sky)
		rock:SetAttribute("AstreiaFloat", rng:NextNumber(2, 5))
		decor("Part", {
			Name = "FarRockTop",
			Shape = Enum.PartType.Cylinder,
			Material = Enum.Material.Grass,
			Color = C.GrassDeep,
			Size = Vector3.new(3, s, s),
			CFrame = discCFrame(p, p.Y, 3),
			Parent = rock,
		})
		decor("CornerWedgePart", {
			Name = "FarRock",
			Material = Enum.Material.Slate,
			Color = C.RockMid,
			Size = Vector3.new(s * 0.8, s * 1.2, s * 0.8),
			CFrame = CFrame.new(p - Vector3.new(0, s * 0.65, 0)) * CFrame.Angles(math.rad(180), a, 0),
			Parent = rock,
		})
		if i % 3 == 0 then
			local glow = decor("Part", {
				Name = "FarCrystal",
				Material = Enum.Material.Neon,
				Color = if i % 2 == 0 then C.AuroraTeal else C.NebulaViolet,
				Size = Vector3.new(1.5, s * 0.4, 1.5),
				CFrame = CFrame.new(p - Vector3.new(0, s * 1.3, 0)),
				Parent = rock,
			})
			light(glow, glow.Color, 30, 1)
		end
	end
end

-- ============================================================================
-- Public API
-- ============================================================================

local MANAGED_NAMES = { "SanctuaryIsle", "WhisperingAtoll", "CelestialSpire", "LuminousBridges" }

function MapBuilder.Clear()
	local islandsFolder = Workspace:FindFirstChild("FloatingIslands")
	if islandsFolder then
		for _, name in MANAGED_NAMES do
			local existing = islandsFolder:FindFirstChild(name)
			if existing then
				existing:Destroy()
			end
		end
	end
	local sky = Workspace:FindFirstChild("AstreiaSky")
	if sky then
		sky:Destroy()
	end
end

function MapBuilder.Build()
	local started = os.clock()
	MapBuilder.Clear()

	local islandsFolder = Workspace:FindFirstChild("FloatingIslands")
	if not islandsFolder then
		islandsFolder = folder("FloatingIslands", Workspace)
	end
	local root = islandsFolder :: Instance

	local spawn: SpawnLocation? = nil
	for index, island in Config.Islands do
		local rng = Random.new(SEED + index * 101)
		local theme = (ISLAND_THEME :: any)[island.Id] or ISLAND_THEME.SanctuaryIsle
		local islandModel = model(island.Id, root)
		setPersistent(islandModel)
		islandModel:SetAttribute("IslandId", island.Id)

		buildIslandBase(island, theme, islandModel, rng)
		buildSpawnZones(island, theme, islandModel, rng)
		buildStarCascades(island, theme, islandModel, rng)
		if island.Id == "SanctuaryIsle" then
			spawn = buildObservatory(island, islandModel, rng)
			if SocialHubBuilder then
				local ok, err = pcall(SocialHubBuilder.Build, island, islandModel)
				if not ok then
					warn("[ASTREIA.MapBuilder] Échec SocialHubBuilder.Build() : " .. tostring(err))
				end
			end
		elseif island.Id == "WhisperingAtoll" then
			buildAtollFeatures(island, theme, islandModel, rng)
		elseif island.Id == "CelestialSpire" then
			buildSpireFeatures(island, theme, islandModel, rng)
		end
		scatterFlora(island, theme, islandModel, rng)

		local ground = islandModel:FindFirstChild("Ground") :: BasePart?
		if ground then
			islandModel.PrimaryPart = ground
		end
	end

	-- Bridges: Sanctuary <-> each capture island
	local bridges = model("LuminousBridges", root)
	setPersistent(bridges)
	local sanctuary = Config.IslandsById.SanctuaryIsle
	for _, island in Config.Islands do
		if island.Id ~= "SanctuaryIsle" then
			buildBridge(bridges, sanctuary, island)
		end
	end

	buildSky(Random.new(SEED))

	-- Only our spawn should be active (old baseplate spawns below the islands are disabled).
	if spawn then
		for _, child in Workspace:GetDescendants() do
			if child:IsA("SpawnLocation") and child ~= spawn and child.Position.Y < 20 then
				child.Enabled = false
			end
		end
	end

	local count = 0
	for _, d in root:GetDescendants() do
		if d:IsA("BasePart") then
			count += 1
		end
	end
	print(string.format("[ASTREIA.MapBuilder] Archipel construit : %d parts en %.2f s.", count, os.clock() - started))
end

return MapBuilder
