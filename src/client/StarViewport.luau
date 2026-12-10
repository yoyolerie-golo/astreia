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

-- Visual constants (Esprit Celeste crystalline lighting)
local AMBIENT_NORMAL = Color3.fromRGB(132, 148, 188)
local AMBIENT_SILHOUETTE = Color3.fromRGB(16, 14, 34)
local LIGHT_SILHOUETTE = Color3.fromRGB(54, 48, 96)
local LIGHT_WARM_TARGET = Color3.fromRGB(255, 246, 224)
local LIGHT_WARM_LERP = 0.62
local LIGHT_DIRECTION = Vector3.new(-0.42, -0.78, -0.58)

local CELESTIAL_GOLD = Color3.fromRGB(242, 207, 126)
local CELESTIAL_STAR_GOLD = Color3.fromRGB(255, 224, 132)
local CELESTIAL_GLASS_TRANSPARENCY = 0.22
local CELESTIAL_GLASS_REFLECTANCE = 0.12
local CELESTIAL_ORNAMENT_ATTR = "AstreiaCelestialOrnament"

local BUBBLE_PART_NAMES: { [string]: boolean } = {
	aura = true,
	bubble = true,
	halo = true,
	shell = true,
	outershell = true,
	coreshell = true,
	veilglass = true,
}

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

local function isUnsupportedViewportInstance(inst: Instance): boolean
	return inst:IsA("BaseScript")
		or inst:IsA("Beam")
		or inst:IsA("Trail")
		or inst:IsA("ParticleEmitter")
		or inst:IsA("PointLight")
		or inst:IsA("SpotLight")
		or inst:IsA("SurfaceLight")
		or inst:IsA("BillboardGui")
		or inst:IsA("SurfaceGui")
		or inst:IsA("Fire")
		or inst:IsA("Smoke")
		or inst:IsA("Sparkles")
		or inst:IsA("Sound")
end

local function isSphericalPart(part: BasePart): boolean
	if part:IsA("Part") then
		if part.Shape == Enum.PartType.Ball then
			return true
		end
		local mesh = part:FindFirstChildOfClass("SpecialMesh")
		if mesh and mesh.MeshType == Enum.MeshType.Sphere then
			return true
		end
		return false
	elseif part:IsA("MeshPart") then
		local s = part.Size
		local maxDim = math.max(s.X, s.Y, s.Z)
		local minDim = math.min(s.X, s.Y, s.Z)
		return maxDim > MIN_EXTENT and (minDim / maxDim) > 0.3
	end
	return false
end

local function isBubbleShellPart(part: BasePart): boolean
	if part:GetAttribute(CELESTIAL_ORNAMENT_ATTR) == true then
		return false
	end
	if part.Material == Enum.Material.ForceField then
		return true
	end
	if part.Transparency <= 0.05 then
		return false
	end
	local lower = string.lower(part.Name)
	local matchesName = BUBBLE_PART_NAMES[lower] == true
		or string.find(lower, "bubble", 1, true) ~= nil
		or string.find(lower, "outershell", 1, true) ~= nil
		or string.find(lower, "coreshell", 1, true) ~= nil
		or string.find(lower, "veilglass", 1, true) ~= nil
	if not matchesName then
		return false
	end
	return isSphericalPart(part)
end

local function isDarkEyePart(part: BasePart, modelMaxExtent: number): boolean
	local lower = string.lower(part.Name)
	if
		string.find(lower, "eye", 1, true) ~= nil
		or string.find(lower, "pupil", 1, true) ~= nil
		or string.find(lower, "iris", 1, true) ~= nil
		or string.find(lower, "oeil", 1, true) ~= nil
		or string.find(lower, "yeux", 1, true) ~= nil
	then
		return true
	end
	local _, _, v = part.Color:ToHSV()
	if v < 0.18 then
		local partExtent = math.max(part.Size.X, part.Size.Y, part.Size.Z)
		if modelMaxExtent <= 0 or partExtent <= modelMaxExtent * 0.28 then
			return true
		end
	end
	return false
end

local function hasCustomSurface(part: BasePart): boolean
	if part:FindFirstChildOfClass("SurfaceAppearance") ~= nil then
		return true
	end
	if part:IsA("MeshPart") and (part :: MeshPart).TextureID ~= "" then
		return true
	end
	return false
end

local function isImportedCompanionModel(model: Model): boolean
	if model:GetAttribute("AstreiaImportedCompanion") == true then
		return true
	end
	return string.sub(model.Name, 1, 17) == "AstreiaCompanion_"
end

local function stripUnsupportedAndBubbles(model: Model)
	local toDestroy: { Instance } = {}
	for _, desc in model:GetDescendants() do
		if isUnsupportedViewportInstance(desc) then
			table.insert(toDestroy, desc)
		elseif desc:IsA("BasePart") and isBubbleShellPart(desc) then
			table.insert(toDestroy, desc)
		end
	end
	for _, inst in toDestroy do
		if not inst.Parent then
			continue
		end
		if inst:IsA("BasePart") then
			if model.PrimaryPart == inst then
				model.PrimaryPart = nil
			end
			for _, child in inst:GetChildren() do
				if child:IsA("BasePart") or child:IsA("Model") or child:IsA("Folder") then
					if not (child:IsA("BasePart") and isBubbleShellPart(child)) then
						child.Parent = model
					end
				end
			end
		end
		inst:Destroy()
	end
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
		model:SetAttribute("AstreiaImportedCompanion", true)

		-- Strip scripts, non-viewport effects, and any soap-bubble / ForceField shells.
		stripUnsupportedAndBubbles(model)

		local partCount = 0
		for _, desc in model:GetDescendants() do
			if desc:IsA("BasePart") then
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

		-- Normalize atypical FBX/Meshy import scales before mutation/ornament attachment
		-- so halos, rings, and viewport framing stay proportional.
		local maxDim = math.max(bbSize.X, bbSize.Y, bbSize.Z)
		if maxDim < 1.2 or maxDim > 3.6 then
			local currentScale = model:GetScale()
			if isFinite(currentScale) and currentScale > 0 then
				local targetScale = currentScale * (2.4 / maxDim)
				if isFinite(targetScale) and targetScale > 0 then
					pcall(model.ScaleTo, model, targetScale)
					bbCf, bbSize = model:GetBoundingBox()
					if not isValidCFrame(bbCf) or not isValidSize(bbSize) then
						error("invalid scaled bounding box")
					end
					maxDim = math.max(bbSize.X, bbSize.Y, bbSize.Z)
				end
			end
		end

		-- Ensure a centered Core PrimaryPart (also corrects off-center FBX pivots before ApplyMutation).
		local yawAttr = model:GetAttribute("YawDegrees")
		local yawRad = if type(yawAttr) == "number" and isFinite(yawAttr) then math.rad(yawAttr) else 0
		local needsCenteredCore = (not model.PrimaryPart)
			or ((model:GetPivot().Position - bbCf.Position).Magnitude > maxDim * 0.2)
			or yawRad ~= 0
		if needsCenteredCore then
			local core = Instance.new("Part")
			core.Name = "Core"
			core.Transparency = 1
			core.Size = Vector3.new(0.2, 0.2, 0.2)
			core.CFrame = CFrame.new(bbCf.Position) * CFrame.Angles(0, -yawRad, 0)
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

local function makeGoldFilament(
	parent: Instance,
	center: CFrame,
	radius: number,
	segments: number,
	thickness: number,
	color: Color3?,
	name: string?
)
	local count = math.max(segments, 12)
	local arcLen = ((math.pi * 2 * radius) / count) * 1.12
	local segSize = Vector3.new(thickness, thickness, arcLen)
	local ringColor = color or CELESTIAL_GOLD
	local segName = name or "CelestialFilament"
	for i = 1, count do
		local a = (i / count) * math.pi * 2
		local seg = makePart(
			parent,
			"Part",
			segName,
			segSize,
			ringColor,
			center * CFrame.new(math.cos(a) * radius, 0, math.sin(a) * radius) * CFrame.Angles(0, -a, 0),
			Enum.Material.Metal,
			0
		)
		seg.Reflectance = 0.28
		seg:SetAttribute(CELESTIAL_ORNAMENT_ATTR, true)
	end
end

local function makeStar3D(parent: Instance, name: string, cf: CFrame, size: number, color: Color3)
	local rays = {
		Vector3.new(size * 0.24, size * 1.38, size * 0.24),
		Vector3.new(size * 1.16, size * 0.24, size * 0.24),
		Vector3.new(size * 0.22, size * 0.22, size * 0.68),
	}
	for i, raySize in rays do
		local ray = makePart(parent, "Part", name .. "_R" .. tostring(i), raySize, color, cf, Enum.Material.Neon, 0)
		local mesh = Instance.new("SpecialMesh")
		mesh.MeshType = Enum.MeshType.Sphere
		mesh.Parent = ray
		ray:SetAttribute(CELESTIAL_ORNAMENT_ATTR, true)
	end
end

local function addOrbitalStarTriad(
	parent: Instance,
	centerPos: Vector3,
	orbitRadius: number,
	starSize: number,
	colorA: Color3,
	colorB: Color3,
	colorC: Color3
)
	local placements = {
		{ angle = 0.62, radius = orbitRadius * 1.02, y = orbitRadius * 0.36, tilt = math.rad(14), color = colorA },
		{ angle = 2.74, radius = orbitRadius * 1.06, y = -orbitRadius * 0.28, tilt = math.rad(-18), color = colorB },
		{ angle = 4.68, radius = orbitRadius * 0.96, y = orbitRadius * 0.18, tilt = math.rad(22), color = colorC },
	}
	for i, p in placements do
		local pos = centerPos + Vector3.new(math.cos(p.angle) * p.radius, p.y, math.sin(p.angle) * p.radius)
		local cf = CFrame.new(pos) * CFrame.Angles(p.tilt, -p.angle, p.tilt * 0.5)
		makeStar3D(parent, "CelestialStar3D_" .. tostring(i), cf, starSize, p.color)
	end
end

local function addCelestialCompanionOrnaments(model: Model, star: ResolvedStar, rarityColor: Color3)
	if model:FindFirstChild("CelestialOrnaments") then
		return
	end
	local bbCf, bbSize = model:GetBoundingBox()
	local centerPos = if isValidCFrame(bbCf) then bbCf.Position else Vector3.zero
	local maxExtent = if isValidSize(bbSize) then math.max(bbSize.X, bbSize.Y, bbSize.Z) else 2.2
	local baseRadius = math.max(maxExtent * 0.5, 0.6)

	local folder = Instance.new("Folder")
	folder.Name = "CelestialOrnaments"
	folder.Parent = model

	-- 1 fine tilted golden orbital filament
	local filamentRadius = baseRadius * 1.18
	local filamentThickness = math.max(baseRadius * 0.032, 0.025)
	local filamentCf = CFrame.new(centerPos) * CFrame.Angles(math.rad(25), math.rad(16), math.rad(-15))
	makeGoldFilament(folder, filamentCf, filamentRadius, 28, filamentThickness, CELESTIAL_GOLD, "CelestialFilament")

	-- 3 tiny 3D 4-point Neon stars (gold / rarity / secondary-gold)
	local starSize = math.max(baseRadius * 0.24, 0.16)
	local rarityAccent = rarityColor:Lerp(CELESTIAL_STAR_GOLD, 0.38)
	local secondaryAccent = star.SecondaryColor:Lerp(CELESTIAL_STAR_GOLD, 0.45)
	addOrbitalStarTriad(folder, centerPos, baseRadius * 1.2, starSize, CELESTIAL_STAR_GOLD, rarityAccent, secondaryAccent)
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
				child.Name = "PrismFacet"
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
		makeRing(model, CFrame.Angles(math.rad(16), 0, math.rad(-10)), 1.56, 18, Vector3.new(0.07, 0.07, 0.32), aura, "Ripple")
		makeGoldFilament(model, CFrame.Angles(math.rad(-26), math.rad(18), math.rad(14)), 1.48, 24, 0.045, CELESTIAL_GOLD, "GoldOrbit")
		addOrbitalStarTriad(model, Vector3.zero, 1.55, 0.3, CELESTIAL_STAR_GOLD, sec, aura:Lerp(CELESTIAL_STAR_GOLD, 0.45))
	elseif id == "EclipseCrown" then
		makeBall(model, "Eclipse", 1.5, Color3.fromRGB(24, 14, 38), CFrame.identity, Enum.Material.SmoothPlastic)
		makeRing(model, CFrame.Angles(math.rad(76), 0, math.rad(12)), 1.12, 22, Vector3.new(0.08, 0.08, 0.32), aura, "CoronaRing")
		makeRing(model, CFrame.new(0, 0.25, 0) * CFrame.Angles(math.rad(10), 0, 0), 1.15, 16, Vector3.new(0.14, 0.14, 0.4), sec, "CrownBand")
		for i = 1, 8 do
			local a = (i / 8) * math.pi * 2
			makePart(model, "WedgePart", "Spike", Vector3.new(0.24, 0.72, 0.4), sec, CFrame.new(math.cos(a) * 1.15, 0.58, math.sin(a) * 1.15) * CFrame.Angles(0, -a + math.pi / 2, 0))
		end
		makeGoldFilament(model, CFrame.Angles(math.rad(-20), math.rad(16), math.rad(-14)), 1.55, 24, 0.045, CELESTIAL_GOLD, "GoldOrbit")
		addOrbitalStarTriad(model, Vector3.zero, 1.62, 0.28, CELESTIAL_STAR_GOLD, sec, aura:Lerp(CELESTIAL_STAR_GOLD, 0.4))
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
		makeRing(model, CFrame.Angles(math.rad(30), 0, math.rad(-14)), 1.85, 22, Vector3.new(0.08, 0.08, 0.36), sec, "NebulaRing")
		makeGoldFilament(model, CFrame.Angles(math.rad(-32), math.rad(24), math.rad(16)), 1.62, 26, 0.045, CELESTIAL_GOLD, "GoldOrbit")
		makeGoldFilament(model, CFrame.Angles(math.rad(54), math.rad(-18), math.rad(8)), 1.92, 26, 0.038, CELESTIAL_GOLD, "GoldOrbitOuter")
		addOrbitalStarTriad(model, Vector3.zero, 1.88, 0.32, CELESTIAL_STAR_GOLD, sec, aura:Lerp(CELESTIAL_STAR_GOLD, 0.45))
	elseif id == "SanctuaryVeil" then
		local paleGold = sec:Lerp(CELESTIAL_STAR_GOLD, 0.4)
		local warmGold = Color3.fromRGB(255, 212, 114)
		-- Faceted twilight crystal-lantern + delicate golden ribs
		makeGem(model, CFrame.identity, 0.9, 1.82, paleGold, aura)
		for i = 0, 3 do
			local a = i * math.pi / 2
			local ribCf = CFrame.Angles(0, a, 0) * CFrame.new(0.54, 0, 0)
			makePart(model, "Part", "LanternRib", Vector3.new(0.05, 0.92, 0.05), CELESTIAL_GOLD, ribCf * CFrame.new(-0.13, 0.44, 0) * CFrame.Angles(0, 0, math.rad(22)), Enum.Material.Metal)
			makePart(model, "Part", "LanternRib", Vector3.new(0.05, 0.92, 0.05), CELESTIAL_GOLD, ribCf * CFrame.new(-0.13, -0.44, 0) * CFrame.Angles(0, 0, math.rad(-22)), Enum.Material.Metal)
		end
		-- Tilted golden crescent moon
		local crescentCf = CFrame.new(-0.12, 0.06, 0) * CFrame.Angles(math.rad(14), math.rad(-22), math.rad(24))
		local outerR = 1.54
		for i = 0, 10 do
			local frac = i / 10
			local a = math.rad(72 + frac * 216)
			local belly = math.sin(frac * math.pi)
			local radialThick = 0.055 + 0.22 * belly
			local segR = outerR - radialThick * 0.5
			makePart(
				model,
				"Part",
				"CrescentSeg",
				Vector3.new(radialThick, 0.52, 0.06 + 0.09 * belly),
				warmGold:Lerp(paleGold, 0.35 + 0.45 * (1 - belly)),
				crescentCf * CFrame.new(math.cos(a) * segR, math.sin(a) * segR, 0) * CFrame.Angles(0, 0, a)
			)
		end
		-- Two golden filigree rings + 3 tiny satellite fireflies
		makeGoldFilament(model, CFrame.Angles(math.rad(34), math.rad(16), math.rad(-14)), 1.66, 22, 0.045, CELESTIAL_GOLD, "FiligreeRingA")
		makeGoldFilament(model, CFrame.Angles(math.rad(-42), math.rad(-28), math.rad(22)), 1.9, 24, 0.04, CELESTIAL_GOLD, "FiligreeRingB")
		for _, pos in { Vector3.new(1.4, 0.66, 0.46), Vector3.new(-1.34, -0.56, 0.74), Vector3.new(0.36, 0.84, -1.46) } do
			makeBall(model, "FireflyGlow", 0.16, warmGold, CFrame.new(pos))
			for side = -1, 1, 2 do
				makeBall(model, "FireflyWing", Vector3.new(0.2, 0.04, 0.1), aura, CFrame.new(pos) * CFrame.new(side * 0.1, 0.06, 0) * CFrame.Angles(0, 0, side * math.rad(26)), Enum.Material.Glass, 0.36)
			end
		end
	elseif id == "AtollPrism" then
		local deepEmerald = aura:Lerp(Color3.fromRGB(26, 146, 148), 0.45)
		local auroraMint = aura:Lerp(Color3.fromRGB(168, 255, 230), 0.35)
		-- Double elongated tilted octagonal/diamond aurora prism
		local prismA = CFrame.new(-0.18, 0.06, 0.08) * CFrame.Angles(math.rad(10), math.rad(18), math.rad(16))
		makePart(model, "Part", "PrismCoreA1", Vector3.new(0.68, 1.66, 0.68), aura, prismA)
		makePart(model, "Part", "PrismCoreA2", Vector3.new(0.68, 1.66, 0.68), sec, prismA * CFrame.Angles(0, math.rad(45), 0))
		makeGem(model, prismA * CFrame.new(0, 1.26, 0), 0.68, 1.0, auroraMint, aura)
		makeGem(model, prismA * CFrame.new(0, -1.26, 0), 0.68, 1.0, sec, deepEmerald)

		local prismB = CFrame.new(0.66, -0.18, -0.3) * CFrame.Angles(math.rad(-14), math.rad(-24), math.rad(-22))
		makePart(model, "Part", "PrismCoreB1", Vector3.new(0.46, 1.2, 0.46), sec, prismB)
		makePart(model, "Part", "PrismCoreB2", Vector3.new(0.46, 1.2, 0.46), aura, prismB * CFrame.Angles(0, math.rad(45), 0))
		makeGem(model, prismB * CFrame.new(0, 0.9, 0), 0.46, 0.72, auroraMint, sec)
		makeGem(model, prismB * CFrame.new(0, -0.9, 0), 0.46, 0.72, aura, deepEmerald)

		-- Three floating spiral crystalline shards + 2 fine tilted aurora ribbon rings
		for i = 1, 3 do
			local a = (i - 1) * (math.pi * 2 / 3) + 0.55
			local r = 1.26 + (i - 1) * 0.24
			local y = -0.66 + (i - 1) * 0.7
			local shardCf = CFrame.new(math.cos(a) * r, y, math.sin(a) * r) * CFrame.Angles(math.rad(16), -a, math.rad(24 - i * 8))
			makeGem(model, shardCf, 0.3 + i * 0.03, 0.76 + i * 0.1, if i == 2 then auroraMint else sec, aura)
		end
		makeRing(model, CFrame.Angles(math.rad(28), math.rad(14), math.rad(-22)), 1.76, 20, Vector3.new(0.055, 0.16, 0.46), aura, "AuroraRibbonA")
		makeRing(model, CFrame.Angles(math.rad(-36), math.rad(-22), math.rad(26)), 2.04, 22, Vector3.new(0.05, 0.14, 0.48), sec, "AuroraRibbonB")
	elseif id == "SpireMeteorCore" then
		local deepMagma = aura:Lerp(Color3.fromRGB(218, 66, 28), 0.45)
		local obsidianDark = Color3.fromRGB(30, 24, 42)
		local obsidianMid = Color3.fromRGB(48, 38, 64)
		-- Faceted incandescent golden-amber meteor core
		makeBall(model, "MagmaHeart", 0.84, sec, CFrame.identity)
		makeGem(model, CFrame.Angles(math.rad(14), 0, math.rad(10)), 1.24, 1.48, sec, aura)
		makeGem(model, CFrame.Angles(math.rad(-18), math.rad(45), math.rad(-12)), 1.16, 1.36, aura, deepMagma)
		-- Four orbiting dark obsidian shards (SmoothPlastic) with glowing golden edges
		local shardOrbit = CFrame.Angles(math.rad(18), math.rad(10), math.rad(-16))
		for i = 0, 3 do
			local a = i * math.pi / 2 + 0.35
			local r = if i % 2 == 0 then 1.62 else 1.76
			local y = if i % 2 == 0 then 0.26 else -0.24
			local shardCf = shardOrbit
				* CFrame.new(math.cos(a) * r, y, math.sin(a) * r)
				* CFrame.Angles(math.rad(18 + i * 14), -a + math.rad(25), math.rad(-16 + i * 9))
			makeGem(model, shardCf, 0.52, 0.86, obsidianMid, obsidianDark, Enum.Material.SmoothPlastic)
			makePart(model, "Part", "GoldEdgeBand", Vector3.new(0.55, 0.05, 0.55), sec, shardCf)
			makePart(model, "Part", "GoldEdgeRidge", Vector3.new(0.05, 0.64, 0.05), aura, shardCf * CFrame.new(0.18, 0.04, 0.18) * CFrame.Angles(math.rad(-16), 0, math.rad(16)))
		end
		-- One tilted fiery orbital ring
		makeRing(model, CFrame.Angles(math.rad(-32), math.rad(18), math.rad(24)), 2.0, 22, Vector3.new(0.085, 0.085, 0.44), aura, "MeteorOrbit")
	elseif id == "CrimsonZenith" then
		local rubyDark = aura:Lerp(Color3.fromRGB(130, 14, 46), 0.45)
		local royalGold = sec:Lerp(CELESTIAL_STAR_GOLD, 0.5)
		-- Central faceted ruby/crystal heart
		makeGem(model, CFrame.identity, 1.08, 1.78, aura, rubyDark)
		makeGem(model, CFrame.Angles(0, math.rad(45), 0), 0.78, 1.3, sec, aura)
		-- Royal crown of 8 golden points
		local crownTilt = CFrame.Angles(math.rad(12), 0, math.rad(-8))
		makeRing(model, crownTilt * CFrame.new(0, 0.34, 0), 1.14, 22, Vector3.new(0.11, 0.14, 0.34), royalGold, "ZenithCrownBand")
		for i = 1, 8 do
			local a = (i / 8) * math.pi * 2
			local isCardinal = (i % 2 == 0)
			local spikeH = if isCardinal then 0.92 else 0.6
			local spikeW = if isCardinal then 0.24 else 0.18
			local spikeBase = crownTilt
				* CFrame.Angles(0, -a, 0)
				* CFrame.new(1.14, 0.36, 0)
				* CFrame.Angles(0, 0, math.rad(if isCardinal then -14 else -10))
			for side = 0, 1 do
				makePart(model, "WedgePart", "ZenithSpike", Vector3.new(spikeW, spikeH, 0.15), if isCardinal then royalGold else sec,
					spikeBase * CFrame.Angles(0, side * math.pi, 0) * CFrame.new(0, spikeH * 0.5, -0.075))
			end
			if isCardinal then
				makeGem(model, spikeBase * CFrame.new(0, spikeH + 0.1, 0), 0.16, 0.24, aura, sec)
			end
		end
		-- Two crossed celestial rings (gold + crimson) + 4 satellite stars
		makeGoldFilament(model, CFrame.Angles(math.rad(34), math.rad(14), math.rad(-18)), 2.1, 26, 0.065, royalGold, "ZenithGoldRing")
		makeRing(model, CFrame.Angles(math.rad(-40), math.rad(-26), math.rad(22)), 2.32, 26, Vector3.new(0.08, 0.08, 0.42), aura, "ZenithCrimsonRing")
		for i = 1, 4 do
			local a = (i / 4) * math.pi * 2 + math.pi / 4
			local r = if i % 2 == 0 then 2.3 else 2.06
			local y = if i % 2 == 0 then 0.66 else -0.6
			local satCf = CFrame.new(math.cos(a) * r, y, math.sin(a) * r)
			makeStar3D(model, "ZenithSat_" .. tostring(i), satCf, 0.34, if i % 2 == 0 then royalGold else aura:Lerp(sec, 0.45))
		end
	else
		-- DawnSpark and any future star id: solar orb + golden orbital filament + 3D orbital stars + 4 diamond rays
		local warm = aura:Lerp(Color3.fromRGB(255, 186, 98), 0.35)
		makeBall(model, "CoreOrb", 1.02, warm, CFrame.identity)
		for i = 0, 3 do
			local a = i * math.pi / 2 + math.pi / 4
			makeGem(model, CFrame.Angles(0, a, 0) * CFrame.new(0, 0, 1.38) * CFrame.Angles(math.rad(90), 0, 0), 0.34, 0.72, sec, warm)
		end
		makeGoldFilament(model, CFrame.Angles(math.rad(32), math.rad(16), 0), 1.62, 26, 0.045, CELESTIAL_GOLD, "GoldOrbitRing")
		makeRing(model, CFrame.Angles(math.rad(-36), math.rad(-28), math.rad(16)), 1.8, 20, Vector3.new(0.06, 0.06, 0.32), aura, "OrbitRing")
		addOrbitalStarTriad(model, Vector3.zero, 1.72, 0.3, CELESTIAL_STAR_GOLD, warm, sec:Lerp(CELESTIAL_STAR_GOLD, 0.45))
	end

	applyFallbackMutation(model, mutationId)
	return model
end

-- ============================================================================
-- Material, Esprit Celeste & Silhouette Processing (clone-only)
-- ============================================================================

local function processModelForViewport(
	model: Model,
	star: ResolvedStar,
	rarityColor: Color3,
	silhouette: boolean,
	isImportedCompanion: boolean
)
	stripUnsupportedAndBubbles(model)

	local _, bbSize = model:GetBoundingBox()
	local modelMaxExtent = if isValidSize(bbSize) then math.max(bbSize.X, bbSize.Y, bbSize.Z) else 0

	for _, desc in model:GetDescendants() do
		if desc:IsA("BasePart") then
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
				if desc:GetAttribute(CELESTIAL_ORNAMENT_ATTR) == true then
					continue
				end

				if
					isImportedCompanion
					and (desc.Material == Enum.Material.SmoothPlastic or desc.Material == Enum.Material.Plastic)
					and desc.Transparency < 0.15
					and not hasCustomSurface(desc)
					and not isDarkEyePart(desc, modelMaxExtent)
				then
					desc.Material = Enum.Material.Glass
					desc.Transparency = CELESTIAL_GLASS_TRANSPARENCY
					desc.Reflectance = CELESTIAL_GLASS_REFLECTANCE
				elseif desc.Material == Enum.Material.Neon then
					local h, s, v = desc.Color:ToHSV()
					if s < 0.48 then
						desc.Material = Enum.Material.SmoothPlastic
						desc.Color = Color3.fromHSV(h, math.clamp(math.max(s * 1.25, 0.42), 0, 1), math.clamp(v * 0.92, 0, 1))
					end
				end
			end
		end
	end

	if isImportedCompanion and not silhouette then
		addCelestialCompanionOrnaments(model, star, rarityColor)
	end
end

-- ============================================================================
-- Model Construction & Framing
-- ============================================================================

local function acquireModel(star: ResolvedStar, mutationId: string?): (Model, boolean, boolean)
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
		return imported, false, true
	end

	-- Priority 2: Procedural AssetModels.BuildStar
	local assetModels = getAssetModelsImmediate()
	if assetModels and assetModels.BuildStar then
		local ok, built = pcall(assetModels.BuildStar, star.Id, {
			anchored = true,
			mutationId = mutationId,
		})
		if ok and built and typeof(built) == "Instance" and built:IsA("Model") then
			return built, false, isImportedCompanionModel(built)
		end
	end

	-- Priority 3: Immediate stylized 3D procedural fallback (never 2D)
	return buildFallback3DModel(star, mutationId), true, false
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
	viewport.LightColor = if silhouette then LIGHT_SILHOUETTE else rarityColor:Lerp(LIGHT_WARM_TARGET, LIGHT_WARM_LERP)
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

	local model, usedFallback, isImported = acquireModel(star, mutationId)
	processModelForViewport(model, star, rarityColor, silhouette, isImported)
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
			-- Re-check Priority 1 imported companion in case AstreiaAssets replicated after frame 1.
			local upgraded: Model? = tryCloneImportedCompanion(star.Id)
			local upgradedIsImported = upgraded ~= nil
			if upgraded then
				if mutationId then
					if loaded.ApplyMutation then
						pcall(loaded.ApplyMutation, upgraded, mutationId)
					else
						applyFallbackMutation(upgraded, mutationId)
					end
				end
			else
				local ok, built = pcall(loaded.BuildStar, star.Id, {
					anchored = true,
					mutationId = mutationId,
				})
				if not ok or not built or typeof(built) ~= "Instance" or not built:IsA("Model") then
					return
				end
				upgraded = built
				upgradedIsImported = isImportedCompanionModel(built)
			end
			if not upgraded then
				return
			end
			if entry.destroyed or not viewport.Parent or not worldModel.Parent then
				upgraded:Destroy()
				return
			end

			processModelForViewport(upgraded, star, rarityColor, silhouette, upgradedIsImported)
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
