--!strict
--[[
	ASTREIA - StarViewport
	Reusable 3D ViewportFrame renderer for stars (Inventory, ConstellationIndex,
	GachaReveal, TradeUI, CatchMinigame, HUD, etc.) driven by ONE centralized
	RunService.RenderStepped loop.

		local StarViewport = require(script.Parent:WaitForChild("StarViewport"))
		local vp = StarViewport.create(parent, "BorealShard", 96, { mutationId = "Lunar" })
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config")) :: any

local Modules = script.Parent:WaitForChild("Modules")
local WorldAssets = require(Modules:WaitForChild("WorldAssets")) :: any
local Settings = require(Modules:WaitForChild("Settings")) :: any
local Theme = require(Modules:WaitForChild("Theme")) :: any
local Ornate = require(Modules:WaitForChild("Ornate")) :: any

-- Start resolving AssetModels early in the background.
WorldAssets.peek()

export type ViewportOptions = {
	silhouette: boolean?,      -- modele 3D sombre mysterieux pour etoiles non decouvertes
	mutationId: string?,       -- applique la mutation 3D (Lunar, Astral, Prismatic, Celestial)
	z: number?,                -- ZIndex du ViewportFrame (defaut 5)
	anchor: Vector2?,          -- AnchorPoint (defaut 0.5, 0.5)
	position: UDim2?,          -- Position (defaut 0.5, 0.5)
	showHalo: boolean?,        -- halo radial doux derriere le modele (defaut true)
	showSparkle: boolean?,     -- petite etoile lumineuse 2D discrete (defaut true)
	spinSpeed: number?,        -- vitesse rotation Y en rad/s (defaut 0.85)
	bobAmplitude: number?,     -- amplitude flottement vertical relatif (defaut 0.15)
	cameraFov: number?,        -- FOV camera (defaut 36)
	scale: number?,            -- multiplicateur distance/taille du modele dans le cadre (defaut 1.0)
}

type ResolvedStar = {
	Id: string,
	Rarity: string,
	AuraColor: Color3,
	SecondaryColor: Color3,
}

type ViewportEntry = {
	viewport: ViewportFrame,
	worldModel: WorldModel,
	camera: Camera,
	model: Model,
	centerOffset: CFrame,
	radius: number,
	cameraFov: number,
	scale: number,
	spinSpeed: number,
	bobAmplitude: number,
	phase: number,
	sparkle: Frame?,
	sparkleScale: UIScale?,
	destroyed: boolean,
	wasMounted: boolean,
	createdAt: number,
	staticApplied: boolean,
}

local StarViewport = {}

-- Visual constants
local AMBIENT_NORMAL = Color3.fromRGB(122, 118, 162)
local AMBIENT_SILHOUETTE = Color3.fromRGB(16, 14, 34)
local LIGHT_SILHOUETTE = Color3.fromRGB(54, 48, 96)
local LIGHT_WARM_TARGET = Color3.fromRGB(255, 248, 236)
local LIGHT_DIRECTION = Vector3.new(-0.45, -0.75, -0.65)

local OBSIDIAN_CORE = Color3.fromRGB(14, 18, 38)
local OBSIDIAN_SHELL = Color3.fromRGB(28, 34, 68)
local SILHOUETTE_HALO = Color3.fromRGB(40, 44, 84)
local SILHOUETTE_RIM = Color3.fromRGB(92, 106, 168)
local SILHOUETTE_QUESTION = Color3.fromRGB(164, 176, 224)

local DEFAULT_AURA = Color3.fromRGB(178, 196, 245)
local DEFAULT_SECONDARY = Color3.fromRGB(224, 232, 255)
local DEFAULT_RARITY_COLOR = Color3.fromRGB(205, 214, 232)

local MIN_EXTENT = 0.001
local MOUNT_GRACE_SECONDS = 5.0

-- Centralized RenderStepped registry
local activeEntries: { ViewportEntry } = {}
local renderConn: RBXScriptConnection? = nil
local phaseCounter = 0

-- Direct non-yielding cache for ReplicatedStorage.AstreiaWorld.AssetModels
local directAssetModels: any = nil
local directAttempted = false

-- ============================================================================
-- Utilities
-- ============================================================================

local function isFinite(n: number): boolean
	return n == n and n ~= math.huge and n ~= -math.huge
end

local function isValidSize(v: Vector3): boolean
	return isFinite(v.X)
		and isFinite(v.Y)
		and isFinite(v.Z)
		and v.X >= 0
		and v.Y >= 0
		and v.Z >= 0
		and math.max(v.X, v.Y, v.Z) > MIN_EXTENT
end

local function isValidCFrame(cf: CFrame): boolean
	local p = cf.Position
	local l = cf.LookVector
	return isFinite(p.X)
		and isFinite(p.Y)
		and isFinite(p.Z)
		and isFinite(l.X)
		and isFinite(l.Y)
		and isFinite(l.Z)
end

local function resolveStar(starOrId: any): ResolvedStar
	local starId = "DawnSpark"
	local configStar: any = nil

	if type(starOrId) == "string" then
		starId = starOrId
		configStar = Config.StarsById[starId]
	elseif type(starOrId) == "table" then
		if type(starOrId.Id) == "string" then
			starId = starOrId.Id
		end
		configStar = Config.StarsById[starId] or starOrId
	end

	local auraColor = if configStar and typeof(configStar.AuraColor) == "Color3"
		then configStar.AuraColor :: Color3
		elseif type(starOrId) == "table" and typeof(starOrId.AuraColor) == "Color3" then starOrId.AuraColor :: Color3
		else DEFAULT_AURA

	local secondaryColor = if configStar and typeof(configStar.SecondaryColor) == "Color3"
		then configStar.SecondaryColor :: Color3
		elseif type(starOrId) == "table" and typeof(starOrId.SecondaryColor) == "Color3" then starOrId.SecondaryColor :: Color3
		else DEFAULT_SECONDARY

	local rarityId = if configStar and type(configStar.Rarity) == "string"
		then configStar.Rarity :: string
		elseif type(starOrId) == "table" and type(starOrId.Rarity) == "string" then starOrId.Rarity :: string
		else "Common"

	return {
		Id = starId,
		Rarity = rarityId,
		AuraColor = auraColor,
		SecondaryColor = secondaryColor,
	}
end

local function getRarityColor(rarityId: string): Color3
	local rarity = Config.RaritiesById[rarityId]
	if rarity and typeof(rarity.Color) == "Color3" then
		return rarity.Color
	end
	return DEFAULT_RARITY_COLOR
end

local function getAssetModelsImmediate(): any
	local peeked = WorldAssets.peek()
	if peeked then
		directAssetModels = peeked
		return peeked
	end
	if directAssetModels then
		return directAssetModels
	end
	if not directAttempted then
		for _, containerName in { "AstreiaWorld", "World" } do
			local container = ReplicatedStorage:FindFirstChild(containerName)
			local module = container and container:FindFirstChild("AssetModels")
			if module and module:IsA("ModuleScript") then
				directAttempted = true
				local ok, result = pcall(require, module)
				if ok and result then
					directAssetModels = result
					return result
				end
			end
		end
	end
	return nil
end

local function isEffectivelyVisible(gui: GuiObject): boolean
	if not gui.Visible then
		return false
	end
	local current: Instance? = gui.Parent
	while current do
		if current:IsA("GuiObject") then
			if not current.Visible then
				return false
			end
		elseif current:IsA("LayerCollector") then
			return current.Enabled
		end
		current = current.Parent
	end
	return false
end

local function sanitizePart(part: BasePart)
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	part.Massless = true
end

-- ============================================================================
-- Priority 1: Imported companion asset in ReplicatedStorage.AstreiaAssets
-- ============================================================================

local function tryCloneImportedCompanion(starId: string): Model?
	local assets = ReplicatedStorage:FindFirstChild("AstreiaAssets")
	if not assets then
		return nil
	end
	local assetName = "AstreiaCompanion_" .. starId
	local source = assets:FindFirstChild(assetName) or assets:FindFirstChild(assetName, true)
	if not source or not (source:IsA("Model") or source:IsA("BasePart")) then
		return nil
	end

	local built: Model? = nil
	local ok = pcall(function()
		local model: Model
		if source:IsA("Model") then
			local cloned = source:Clone()
			if not cloned or not cloned:IsA("Model") then
				if cloned then
					cloned:Destroy()
				end
				error("clone failed")
			end
			model = cloned
		else
			local partClone = source:Clone()
			if not partClone or not partClone:IsA("BasePart") then
				if partClone then
					partClone:Destroy()
				end
				error("part clone failed")
			end
			model = Instance.new("Model")
			model.Name = assetName
			partClone.Parent = model
			model.WorldPivot = partClone.CFrame
		end
		built = model

		-- Strip any embedded scripts and optimize physics flags.
		local partCount = 0
		for _, desc in model:GetDescendants() do
			if desc:IsA("BaseScript") then
				desc:Destroy()
			elseif desc:IsA("BasePart") then
				partCount += 1
				sanitizePart(desc)
			end
		end
		if partCount == 0 then
			error("empty imported companion")
		end

		local pivot = model:GetPivot()
		if not isValidCFrame(pivot) then
			error("invalid imported pivot")
		end
		local bbCf, bbSize = model:GetBoundingBox()
		if not isValidCFrame(bbCf) or not isValidSize(bbSize) then
			error("invalid imported bounding box")
		end

		if not model.PrimaryPart then
			local core = Instance.new("Part")
			core.Name = "Core"
			core.Transparency = 1
			core.Size = Vector3.new(0.2, 0.2, 0.2)
			core.CFrame = CFrame.new(bbCf.Position)
			sanitizePart(core)
			core.Parent = model
			model.PrimaryPart = core
		end
		model:PivotTo(CFrame.identity)
	end)

	if not ok or not built then
		if built then
			pcall(function()
				built:Destroy()
			end)
		end
		return nil
	end
	return built
end

-- ============================================================================
-- Priority 3: Built-in stylized 3D procedural fallback (ZERO 2D fallback)
-- ============================================================================

local function makePart(
	parent: Instance,
	className: string,
	name: string,
	size: Vector3,
	color: Color3,
	cf: CFrame,
	material: Enum.Material?,
	transparency: number?
): BasePart
	local inst = Instance.new(className) :: BasePart
	inst.Name = name
	inst.Size = size
	inst.Color = color
	inst.CFrame = cf
	inst.Material = material or Enum.Material.Neon
	inst.Transparency = transparency or 0
	inst.TopSurface = Enum.SurfaceType.Smooth
	inst.BottomSurface = Enum.SurfaceType.Smooth
	sanitizePart(inst)
	inst.Parent = parent
	return inst
end

local function makeBall(
	parent: Instance,
	name: string,
	size: number | Vector3,
	color: Color3,
	cf: CFrame,
	material: Enum.Material?,
	transparency: number?
): Part
	local vec = if typeof(size) == "Vector3" then size :: Vector3 else Vector3.one * (size :: number)
	local uniform = math.abs(vec.X - vec.Y) < 1e-3 and math.abs(vec.Y - vec.Z) < 1e-3
	local part = makePart(parent, "Part", name, vec, color, cf, material, transparency) :: Part
	part.Shape = if uniform then Enum.PartType.Ball else Enum.PartType.Block
	if not uniform then
		local mesh = Instance.new("SpecialMesh")
		mesh.MeshType = Enum.MeshType.Sphere
		mesh.Parent = part
	end
	return part
end

local function makeGem(parent: Instance, center: CFrame, width: number, height: number, topColor: Color3, bottomColor: Color3, material: Enum.Material?)
	for i = 0, 3 do
		local yaw = i * math.pi / 2
		makePart(
			parent,
			"CornerWedgePart",
			"GemTop",
			Vector3.new(width / 2, height / 2, width / 2),
			topColor,
			center * CFrame.new(0, height / 4, 0) * CFrame.Angles(0, yaw, 0) * CFrame.new(-width / 4, 0, width / 4),
			material
		)
		makePart(
			parent,
			"CornerWedgePart",
			"GemBottom",
			Vector3.new(width / 2, height / 2, width / 2),
			bottomColor,
			center * CFrame.new(0, -height / 4, 0) * CFrame.Angles(math.rad(180), yaw, 0) * CFrame.new(-width / 4, 0, width / 4),
			material
		)
	end
end

local function makeRing(parent: Instance, center: CFrame, radius: number, count: number, segSize: Vector3, color: Color3, name: string)
	for i = 1, count do
		local a = (i / count) * math.pi * 2
		makePart(
			parent,
			"Part",
			name,
			segSize,
			color,
			center * CFrame.new(math.cos(a) * radius, 0, math.sin(a) * radius) * CFrame.Angles(0, -a, 0)
		)
	end
end

local function applyFallbackMutation(model: Model, mutationId: string?)
	if not mutationId then
		return
	end
	local mutation = Config.MutationsById[mutationId]
	local col = if mutation and typeof(mutation.Color) == "Color3" then mutation.Color :: Color3 else Color3.fromRGB(196, 218, 255)
	if mutationId == "Lunar" then
		makeRing(model, CFrame.Angles(math.rad(68), 0, math.rad(15)), 1.95, 20, Vector3.new(0.09, 0.09, 0.38), col, "LunarHalo")
	elseif mutationId == "Astral" then
		makeRing(model, CFrame.Angles(math.rad(90), 0, 0), 2.1, 8, Vector3.new(0.36, 0.06, 0.36), col, "AstralRune")
		makeRing(model, CFrame.Angles(0, 0, math.rad(90)), 1.9, 8, Vector3.new(0.32, 0.06, 0.32), col, "AstralRune")
	elseif mutationId == "Prismatic" then
		makeGem(model, CFrame.identity, 2.7, 3.2, col, Color3.fromRGB(255, 180, 240), Enum.Material.Glass)
		for _, child in model:GetChildren() do
			if child:IsA("BasePart") and child.Material == Enum.Material.Glass and (child.Name == "GemTop" or child.Name == "GemBottom") then
				child.Transparency = 0.72
				child.Reflectance = 0.25
				child.Name = "PrismShell"
			end
		end
	elseif mutationId == "Celestial" then
		for i = 0, 5 do
			local a = i * math.pi / 3
			makeGem(
				model,
				CFrame.Angles(0, a, 0) * CFrame.new(0, 0, 1.95) * CFrame.Angles(math.rad(90), 0, 0),
				0.26,
				0.92,
				Color3.new(1, 1, 1),
				col
			)
		end
		makeRing(model, CFrame.Angles(math.rad(25), 0, 0), 2.15, 24, Vector3.new(0.09, 0.09, 0.4), col, "CelestialHalo")
	end
end

local function buildFallback3DModel(star: ResolvedStar, mutationId: string?): Model
	local model = Instance.new("Model")
	model.Name = "FallbackStar_" .. star.Id

	local core = makeBall(model, "Core", 0.4, star.AuraColor, CFrame.identity, Enum.Material.SmoothPlastic, 1)
	model.PrimaryPart = core

	local id = star.Id
	local aura = star.AuraColor
	local sec = star.SecondaryColor

	if id == "TwilightMote" then
		makeBall(model, "Body", Vector3.new(0.54, 0.46, 0.68), Color3.fromRGB(62, 72, 122), CFrame.new(0, 0.1, -0.18), Enum.Material.SmoothPlastic)
		makeBall(model, "Lantern", Vector3.new(0.72, 0.64, 0.92), Color3.fromRGB(255, 206, 108), CFrame.new(0, -0.06, 0.54))
		for side = -1, 1, 2 do
			makeBall(model, "WingUpper", Vector3.new(1.16, 0.08, 0.52), aura, CFrame.new(side * 0.72, 0.36, 0.08) * CFrame.Angles(math.rad(-14), side * math.rad(-22), side * math.rad(26)), Enum.Material.Glass, 0.38)
			makeBall(model, "WingLower", Vector3.new(0.78, 0.07, 0.38), sec, CFrame.new(side * 0.54, 0.14, 0.34) * CFrame.Angles(0, side * math.rad(-32), side * math.rad(10)), Enum.Material.Glass, 0.46)
		end
	elseif id == "BorealShard" then
		local tilt = CFrame.Angles(0, math.rad(45), math.rad(12))
		makePart(model, "Part", "Shard", Vector3.new(0.76, 2.1, 0.76), aura, tilt)
		makePart(model, "Part", "ShardGlass", Vector3.new(1.02, 2.3, 1.02), sec, tilt, Enum.Material.Glass, 0.5)
		makeGem(model, tilt * CFrame.new(0, 1.5, 0), 0.76, 1.1, sec, aura)
		makeGem(model, tilt * CFrame.new(0, -1.5, 0), 0.76, 1.1, aura, sec)
		makeRing(model, CFrame.Angles(math.rad(28), 0, math.rad(-22)), 1.5, 16, Vector3.new(0.08, 0.28, 0.44), sec, "AuroraRibbon")
	elseif id == "SolsticeFlame" then
		makeBall(model, "Ember", 1.04, aura, CFrame.new(0, -0.22, 0))
		makeGem(model, CFrame.new(0, 0.68, 0), 0.72, 1.9, sec, aura)
		for i = 1, 5 do
			local a = (i / 5) * math.pi * 2
			makeGem(model, CFrame.Angles(0, a, 0) * CFrame.new(0.72, 0.25, 0) * CFrame.Angles(math.rad(14), 0, math.rad(-18)), 0.42, 1.25, sec, aura)
		end
		makeRing(model, CFrame.Angles(math.rad(20), 0, math.rad(-14)), 1.6, 18, Vector3.new(0.08, 0.08, 0.36), sec, "SolarRing")
	elseif id == "NimbusWhisper" then
		makeBall(model, "SkyCore", 0.9, Color3.fromRGB(112, 192, 255), CFrame.identity)
		makeBall(model, "PuffTop", 1.08, Color3.fromRGB(220, 238, 255), CFrame.new(0, 0.5, 0), Enum.Material.SmoothPlastic, 0.16)
		makeBall(model, "PuffL", 0.94, Color3.fromRGB(196, 226, 255), CFrame.new(-0.74, 0.08, 0.1), Enum.Material.SmoothPlastic, 0.18)
		makeBall(model, "PuffR", 0.98, Color3.fromRGB(196, 226, 255), CFrame.new(0.76, 0.12, -0.1), Enum.Material.SmoothPlastic, 0.18)
		makeBall(model, "PuffBot", Vector3.new(1.5, 0.66, 1.12), Color3.fromRGB(196, 226, 255), CFrame.new(0, -0.32, 0), Enum.Material.SmoothPlastic, 0.16)
		makeRing(model, CFrame.Angles(math.rad(28), 0, math.rad(-14)), 1.62, 16, Vector3.new(0.1, 0.1, 0.42), aura, "WindArc")
	elseif id == "VesperaTear" then
		makeBall(model, "Drop", Vector3.new(1.12, 1.32, 1.12), aura, CFrame.new(0, -0.22, 0))
		makeGem(model, CFrame.new(0, 0.42, 0), 0.92, 1.6, sec, aura)
		makeBall(model, "Shell", Vector3.new(1.48, 1.72, 1.48), sec, CFrame.new(0, -0.18, 0), Enum.Material.Glass, 0.52)
		makeRing(model, CFrame.Angles(math.rad(16), 0, math.rad(-10)), 1.56, 16, Vector3.new(0.08, 0.08, 0.34), aura, "Ripple")
	elseif id == "EclipseCrown" then
		makeBall(model, "Corona", 2.1, aura, CFrame.identity, Enum.Material.Neon, 0.52)
		makeBall(model, "Eclipse", 1.5, Color3.fromRGB(24, 14, 38), CFrame.identity, Enum.Material.SmoothPlastic)
		makeRing(model, CFrame.new(0, 0.25, 0) * CFrame.Angles(math.rad(10), 0, 0), 1.15, 16, Vector3.new(0.14, 0.14, 0.4), sec, "CrownBand")
		for i = 1, 8 do
			local a = (i / 8) * math.pi * 2
			makePart(model, "WedgePart", "Spike", Vector3.new(0.24, 0.72, 0.4), sec, CFrame.new(math.cos(a) * 1.15, 0.58, math.sin(a) * 1.15) * CFrame.Angles(0, -a + math.pi / 2, 0))
		end
	elseif id == "AstralSovereign" then
		for i = 0, 4 do
			local a = i * math.pi * 2 / 5
			makeGem(model, CFrame.Angles(0, 0, a) * CFrame.new(0, 0.95, 0), 0.52, 1.5, aura, sec)
		end
		makeBall(model, "Heart", 1.05, aura, CFrame.identity)
		makeRing(model, CFrame.Angles(math.rad(90), 0, 0), 2.0, 20, Vector3.new(0.11, 0.11, 0.38), sec, "Halo")
	elseif id == "AstreiaHeart" then
		makeBall(model, "LobeL", 1.2, aura, CFrame.new(-0.46, 0.28, 0))
		makeBall(model, "LobeR", 1.2, aura, CFrame.new(0.46, 0.28, 0))
		makePart(model, "Part", "Point", Vector3.new(1.2, 1.2, 0.98), aura, CFrame.new(0, -0.3, 0) * CFrame.Angles(0, 0, math.rad(45)))
		makeRing(model, CFrame.Angles(math.rad(72), 0, 0), 1.98, 20, Vector3.new(0.1, 0.1, 0.42), sec, "Orbit")
		makeRing(model, CFrame.Angles(math.rad(-58), math.rad(38), 0), 2.2, 20, Vector3.new(0.09, 0.09, 0.38), aura, "Orbit")
	elseif id == "NebulaVeil" then
		makeBall(model, "Orb", 1.1, aura, CFrame.identity)
		makeBall(model, "VeilGlass", Vector3.new(2.25, 1.65, 2.25), sec, CFrame.Angles(0.3, 0.2, 0.18), Enum.Material.Glass, 0.55)
		makeRing(model, CFrame.Angles(math.rad(30), 0, math.rad(-14)), 1.9, 20, Vector3.new(0.09, 0.08, 0.4), sec, "NebulaRing")
	else
		-- DawnSpark and any future star id: solar orb + crossed orbital rings + 4 diamond rays
		local warm = aura:Lerp(Color3.fromRGB(255, 186, 98), 0.35)
		makeBall(model, "CoreOrb", 1.02, warm, CFrame.identity)
		makeBall(model, "CoreShell", 1.28, sec, CFrame.identity, Enum.Material.Glass, 0.55)
		for i = 0, 3 do
			local a = i * math.pi / 2 + math.pi / 4
			makeGem(model, CFrame.Angles(0, a, 0) * CFrame.new(0, 0, 1.42) * CFrame.Angles(math.rad(90), 0, 0), 0.34, 0.72, sec, warm)
		end
		makeRing(model, CFrame.Angles(math.rad(32), math.rad(16), 0), 1.65, 18, Vector3.new(0.08, 0.08, 0.34), warm, "OrbitRing")
		makeRing(model, CFrame.Angles(math.rad(-36), math.rad(-28), math.rad(16)), 1.82, 18, Vector3.new(0.07, 0.07, 0.34), aura, "OrbitRing")
	end

	applyFallbackMutation(model, mutationId)
	return model
end

-- ============================================================================
-- Material & Silhouette Processing (clone-only)
-- ============================================================================

local function processModelForViewport(model: Model, silhouette: boolean)
	for _, desc in model:GetDescendants() do
		if desc:IsA("BaseScript") then
			desc:Destroy()
		elseif desc:IsA("BasePart") then
			sanitizePart(desc)
			if desc.Transparency >= 0.99 then
				continue
			end

			if silhouette then
				if desc:IsA("MeshPart") then
					(desc :: MeshPart).TextureID = ""
				end
				local appearance = desc:FindFirstChildOfClass("SurfaceAppearance")
				if appearance then
					appearance:Destroy()
				end
				if desc.Material == Enum.Material.ForceField or desc.Transparency > 0.35 then
					desc.Material = Enum.Material.SmoothPlastic
					desc.Color = OBSIDIAN_SHELL
					desc.Reflectance = 0.04
					desc.Transparency = 0.68
				else
					desc.Material = Enum.Material.SmoothPlastic
					desc.Color = OBSIDIAN_CORE
					desc.Reflectance = 0.08
					desc.Transparency = 0
				end
			else
				if desc.Material == Enum.Material.Neon then
					local h, s, v = desc.Color:ToHSV()
					if s < 0.48 then
						desc.Material = Enum.Material.SmoothPlastic
						desc.Color = Color3.fromHSV(h, math.clamp(math.max(s * 1.25, 0.42), 0, 1), math.clamp(v * 0.92, 0, 1))
					end
				end
			end
		end
	end
end

-- ============================================================================
-- Model Construction & Framing
-- ============================================================================

local function acquireModel(star: ResolvedStar, mutationId: string?): (Model, boolean)
	-- Priority 1: Per-star imported companion model in ReplicatedStorage.AstreiaAssets
	local imported = tryCloneImportedCompanion(star.Id)
	if imported then
		if mutationId then
			local assetModels = getAssetModelsImmediate()
			if assetModels and assetModels.ApplyMutation then
				pcall(assetModels.ApplyMutation, imported, mutationId)
			else
				applyFallbackMutation(imported, mutationId)
			end
		end
		return imported, false
	end

	-- Priority 2: Procedural AssetModels.BuildStar
	local assetModels = getAssetModelsImmediate()
	if assetModels and assetModels.BuildStar then
		local ok, built = pcall(assetModels.BuildStar, star.Id, {
			anchored = true,
			mutationId = mutationId,
		})
		if ok and built and typeof(built) == "Instance" and built:IsA("Model") then
			return built, false
		end
	end

	-- Priority 3: Immediate stylized 3D procedural fallback (never 2D)
	return buildFallback3DModel(star, mutationId), true
end

local function frameModelInViewport(
	model: Model,
	worldModel: WorldModel,
	camera: Camera,
	fov: number,
	scale: number
): (CFrame, number)
	model:PivotTo(CFrame.identity)
	model.Parent = worldModel

	local bbCf, bbSize = model:GetBoundingBox()
	local localCenter = if isValidCFrame(bbCf) then bbCf.Position else Vector3.zero
	local centerOffset = CFrame.new(-localCenter)

	local maxExtent = if isValidSize(bbSize) then math.max(bbSize.X, bbSize.Y, bbSize.Z) else 2.2
	local radius = math.max(maxExtent * 0.6, 0.35)
	local safeScale = math.max(scale, 0.1)
	local halfFovRad = math.rad(math.clamp(fov, 15, 90) * 0.5)
	local distance = (radius / math.tan(halfFovRad)) * (1.12 / safeScale)

	camera.FieldOfView = math.clamp(fov, 15, 90)
	camera.CFrame = CFrame.lookAt(Vector3.new(0, radius * 0.22, distance), Vector3.zero)

	return centerOffset, radius
end

-- ============================================================================
-- Single Centralized RenderStepped Loop
-- ============================================================================

local function stopLoopIfEmpty()
	if renderConn and #activeEntries == 0 then
		renderConn:Disconnect()
		renderConn = nil
	end
end

local function removeEntryAt(index: number)
	local last = #activeEntries
	local entry = activeEntries[index]
	if entry then
		entry.destroyed = true
	end
	if index ~= last then
		activeEntries[index] = activeEntries[last]
	end
	table.remove(activeEntries)
end

local function removeEntry(target: ViewportEntry)
	if target.destroyed then
		return
	end
	target.destroyed = true
	for i = #activeEntries, 1, -1 do
		if activeEntries[i] == target then
			removeEntryAt(i)
			break
		end
	end
	stopLoopIfEmpty()
end

local function applyPose(entry: ViewportEntry, now: number, reduced: boolean)
	if reduced then
		if not entry.staticApplied then
			entry.model:PivotTo(CFrame.Angles(0.08, 0.55 + entry.phase * 0.2, 0) * entry.centerOffset)
			if entry.sparkle and entry.sparkleScale then
				entry.sparkleScale.Scale = 1
				entry.sparkle.Rotation = 0
			end
			entry.staticApplied = true
		end
		return
	end

	entry.staticApplied = false
	local angleY = now * entry.spinSpeed + entry.phase
	local tiltX = math.sin(now * 0.85 + entry.phase) * 0.12
	local bobScale = entry.radius * 0.5
	local bobY = math.sin(now * 2.0 + entry.phase) * entry.bobAmplitude * bobScale

	entry.model:PivotTo(CFrame.new(0, bobY, 0) * CFrame.Angles(tiltX, angleY, 0) * entry.centerOffset)

	if entry.sparkle and entry.sparkleScale then
		entry.sparkleScale.Scale = 0.86 + 0.18 * math.sin(now * 2.5 + entry.phase)
		entry.sparkle.Rotation = math.sin(now * 0.75 + entry.phase) * 24
	end
end

local function onRenderStepped()
	local now = os.clock()
	local reduced = Settings.reducedMotion()

	for i = #activeEntries, 1, -1 do
		local entry = activeEntries[i]
		if entry.destroyed or not entry.model.Parent then
			removeEntryAt(i)
			continue
		end

		local inTree = entry.viewport:IsDescendantOf(game)
		if inTree then
			entry.wasMounted = true
		else
			if entry.wasMounted or (now - entry.createdAt) > MOUNT_GRACE_SECONDS then
				removeEntryAt(i)
			end
			continue
		end

		if not isEffectivelyVisible(entry.viewport) then
			continue
		end

		applyPose(entry, now, reduced)
	end

	stopLoopIfEmpty()
end

local function ensureLoopRunning()
	if not renderConn and #activeEntries > 0 then
		renderConn = RunService.RenderStepped:Connect(onRenderStepped)
	end
end

-- ============================================================================
-- Public API
-- ============================================================================

function StarViewport.create(
	parent: Instance,
	starOrId: any,
	size: number | UDim2,
	opts: ViewportOptions?
): ViewportFrame
	local o: ViewportOptions = opts or {}
	local star = resolveStar(starOrId)
	local silhouette = o.silhouette == true
	local mutationId = if silhouette then nil else o.mutationId
	local z = o.z or 5
	local showHalo = o.showHalo ~= false
	local showSparkle = o.showSparkle ~= false
	local spinSpeed = if o.spinSpeed ~= nil then o.spinSpeed else 0.85
	local bobAmplitude = if o.bobAmplitude ~= nil then o.bobAmplitude else 0.15
	local cameraFov = if o.cameraFov ~= nil then o.cameraFov else 36
	local scale = if o.scale ~= nil then o.scale else 1.0

	local rarityColor = getRarityColor(star.Rarity)
	local viewportSize = if typeof(size) == "UDim2"
		then size :: UDim2
		else UDim2.fromOffset(size :: number, size :: number)

	local viewport = Instance.new("ViewportFrame")
	viewport.Name = "StarViewport"
	viewport.BackgroundTransparency = 1
	viewport.BorderSizePixel = 0
	viewport.AnchorPoint = o.anchor or Vector2.new(0.5, 0.5)
	viewport.Position = o.position or UDim2.fromScale(0.5, 0.5)
	viewport.Size = viewportSize
	viewport.ZIndex = z
	viewport.Ambient = if silhouette then AMBIENT_SILHOUETTE else AMBIENT_NORMAL
	viewport.LightColor = if silhouette then LIGHT_SILHOUETTE else rarityColor:Lerp(LIGHT_WARM_TARGET, 0.55)
	viewport.LightDirection = LIGHT_DIRECTION
	viewport:SetAttribute("StarId", star.Id)
	if silhouette then
		viewport:SetAttribute("Silhouette", true)
	end

	-- Soft radial halo behind/around the star
	if showHalo then
		local halo = Instance.new("Frame")
		halo.Name = "Halo"
		halo.BackgroundColor3 = if silhouette then SILHOUETTE_HALO else star.AuraColor:Lerp(rarityColor, 0.35)
		halo.BackgroundTransparency = if silhouette then 0.84 else 0.78
		halo.BorderSizePixel = 0
		halo.AnchorPoint = Vector2.new(0.5, 0.5)
		halo.Position = UDim2.fromScale(0.5, 0.5)
		halo.Size = UDim2.fromScale(0.74, 0.74)
		halo.ZIndex = math.max(1, z - 1)
		halo.Parent = viewport

		local aspect = Instance.new("UIAspectRatioConstraint")
		aspect.AspectRatio = 1
		aspect.Parent = halo

		local corner = Instance.new("UICorner")
		corner.CornerRadius = UDim.new(1, 0)
		corner.Parent = halo

		local grad = Instance.new("UIGradient")
		grad.Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0.15),
			NumberSequenceKeypoint.new(0.65, 0.55),
			NumberSequenceKeypoint.new(1, 1),
		})
		grad.Rotation = 90
		grad.Parent = halo

		if silhouette then
			local rim = Instance.new("UIStroke")
			rim.Color = SILHOUETTE_RIM
			rim.Thickness = 1.25
			rim.Transparency = 0.6
			rim.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
			rim.Parent = halo
		end
	end

	-- Discreet 2D sparkle accent (non-silhouette)
	local sparkle: Frame? = nil
	local sparkleScale: UIScale? = nil
	if showSparkle and not silhouette then
		local sp = Ornate.star(viewport, 18, star.SecondaryColor:Lerp(Color3.new(1, 1, 1), 0.5), 0, z + 2)
		sp.Name = "Sparkle"
		sp.Size = UDim2.fromScale(0.24, 0.24)
		sp.Position = UDim2.fromScale(0.75, 0.24)

		local spAspect = Instance.new("UIAspectRatioConstraint")
		spAspect.AspectRatio = 1
		spAspect.Parent = sp

		local spScale = Instance.new("UIScale")
		spScale.Scale = 1
		spScale.Parent = sp

		sparkle = sp
		sparkleScale = spScale
	end

	-- Discreet '?' emblem over undiscovered 3D silhouettes
	if silhouette then
		local mark = Instance.new("TextLabel")
		mark.Name = "UnknownMark"
		mark.BackgroundTransparency = 1
		mark.AnchorPoint = Vector2.new(0.5, 0.5)
		mark.Position = UDim2.fromScale(0.5, 0.5)
		mark.Size = UDim2.fromScale(0.42, 0.42)
		mark.FontFace = Theme.Fonts.Title
		mark.Text = "?"
		mark.TextScaled = true
		mark.TextColor3 = SILHOUETTE_QUESTION
		mark.TextTransparency = 0.26
		mark.TextStrokeColor3 = OBSIDIAN_CORE
		mark.TextStrokeTransparency = 0.4
		mark.ZIndex = z + 3
		mark.Parent = viewport

		local constraint = Instance.new("UITextSizeConstraint")
		constraint.MinTextSize = 12
		constraint.MaxTextSize = 48
		constraint.Parent = mark
	end

	local worldModel = Instance.new("WorldModel")
	worldModel.Name = "WorldModel"
	worldModel.Parent = viewport

	local camera = Instance.new("Camera")
	camera.Name = "ViewportCamera"
	camera.Parent = viewport
	viewport.CurrentCamera = camera

	local model, usedFallback = acquireModel(star, mutationId)
	processModelForViewport(model, silhouette)
	local centerOffset, radius = frameModelInViewport(model, worldModel, camera, cameraFov, scale)

	phaseCounter += 1.37
	local entry: ViewportEntry = {
		viewport = viewport,
		worldModel = worldModel,
		camera = camera,
		model = model,
		centerOffset = centerOffset,
		radius = radius,
		cameraFov = cameraFov,
		scale = scale,
		spinSpeed = spinSpeed,
		bobAmplitude = bobAmplitude,
		phase = phaseCounter,
		sparkle = sparkle,
		sparkleScale = sparkleScale,
		destroyed = false,
		wasMounted = false,
		createdAt = os.clock(),
		staticApplied = false,
	}

	-- Apply initial centered pose before parenting so frame 1 is framed cleanly.
	applyPose(entry, entry.createdAt, Settings.reducedMotion())

	table.insert(activeEntries, entry)
	viewport.Destroying:Connect(function()
		removeEntry(entry)
	end)
	ensureLoopRunning()

	viewport.Parent = parent
	if viewport:IsDescendantOf(game) then
		entry.wasMounted = true
	end

	-- If Priority 3 fallback was used because AssetModels had not replicated yet,
	-- silently swap in the full AssetModels 3D build as soon as it resolves.
	if usedFallback then
		task.spawn(function()
			local loaded = WorldAssets.get()
			if entry.destroyed or not viewport.Parent or not worldModel.Parent then
				return
			end
			if not loaded or not loaded.BuildStar then
				return
			end
			local ok, upgraded = pcall(loaded.BuildStar, star.Id, {
				anchored = true,
				mutationId = mutationId,
			})
			if not ok or not upgraded or typeof(upgraded) ~= "Instance" or not upgraded:IsA("Model") then
				return
			end
			if entry.destroyed or not viewport.Parent or not worldModel.Parent then
				upgraded:Destroy()
				return
			end

			processModelForViewport(upgraded, silhouette)
			local oldModel = entry.model
			local newOffset, newRadius = frameModelInViewport(upgraded, worldModel, camera, entry.cameraFov, entry.scale)
			entry.model = upgraded
			entry.centerOffset = newOffset
			entry.radius = newRadius
			entry.staticApplied = false
			applyPose(entry, os.clock(), Settings.reducedMotion())
			if oldModel and oldModel ~= upgraded then
				oldModel:Destroy()
			end
		end)
	end

	return viewport
end

function StarViewport.getActiveCount(): number
	return #activeEntries
end

return StarViewport
