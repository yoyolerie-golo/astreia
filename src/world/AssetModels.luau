--!strict
--[[
	ASTREIA - AssetModels (World Phase 2)
	Procedural low-poly models + VFX for the 10 stars of Config.Stars, the
	4 mutations of Config.Mutations, character auras and the companion spirit.
	Usable from the server, the client and the Studio Command Bar.

		local AssetModels = require(<AstreiaWorld>.AssetModels)

		AssetModels.BuildStar("BorealShard", { anchored = true, mutationId = "Prismatic" }) -> Model
		AssetModels.ApplyMutation(model, "Celestial")
		local aura = AssetModels.AttachAura(character, "AstralSovereign")
		aura.Update(os.clock())          -- each frame (orbiting wisps)
		aura.Destroy()
		local spirit = AssetModels.CreateCompanion(Color3, Color3) -> Companion
		spirit.Update(rootCFrame, dt, os.clock())   -- each frame (client)
		AssetModels.BuildShowcase(Vector3)          -- Studio preview row

	Every part is non-colliding and CanQuery = false (never blocks raycasts).
	Models built relative to the origin, then pivoted; PrimaryPart = "Core".
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local ServerStorage: ServerStorage? = if RunService:IsServer() then game:GetService("ServerStorage") else nil

local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config")) :: any

local AssetModels = {}

-- Approved Roblox texture IDs (kept local so src/world stays independent of src/client).
local TEX_FOUR_POINT = "rbxassetid://102648375149008"
local TEX_SPARKLE = "rbxassetid://117030931093084"
local TEX_STAR_POINT = "rbxassetid://106874164796409"
local TEX_CRESCENT = "rbxassetid://83405020581040"
local TEX_SIGIL_STAR = "rbxassetid://115158914291198"
local TEX_GALAXY = "rbxassetid://126203834853784"
local TEX_STARRY_CLOTH = "rbxassetid://135027074036558"
local TEX_RIBBON = "rbxassetid://104224046703361"

-- Celestial Spirit aesthetic palette
local SPIRIT_TEAL = Color3.fromRGB(160, 232, 250)
local SPIRIT_DEEP_TEAL = Color3.fromRGB(36, 138, 162)
local SPIRIT_TURQUOISE = Color3.fromRGB(140, 244, 255)
local SPIRIT_INNER_WHITE = Color3.fromRGB(220, 248, 255)
local SPIRIT_HEAD_WHITE = Color3.fromRGB(232, 250, 255)
local SPIRIT_HIGHLIGHT_FILL = Color3.fromRGB(185, 242, 255)
local SPIRIT_HIGHLIGHT_OUTLINE = Color3.fromRGB(225, 250, 255)
local SPIRIT_GOLD = Color3.fromRGB(242, 207, 126)
local SPIRIT_GOLD_BRIGHT = Color3.fromRGB(255, 228, 150)
local SPIRIT_STAR_WHITE = Color3.fromRGB(255, 247, 220)
local SPIRIT_EYE_GLOW = Color3.fromRGB(232, 252, 255)
local SPIRIT_CHEEK_GLOW = Color3.fromRGB(235, 250, 255)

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
		instance.CanCollide = false
		instance.CanQuery = false
		instance.CanTouch = false
		instance.CastShadow = false
		instance.Massless = true
		instance.TopSurface = Enum.SurfaceType.Smooth
		instance.BottomSurface = Enum.SurfaceType.Smooth
	end
	instance.Parent = parent
	return instance
end

-- Spheres: uniform -> Ball part; non-uniform (ellipsoid) -> Block + SpecialMesh
-- Sphere, because Roblox forces Ball parts to equal X/Y/Z.
local function ball(parent: Instance, name: string, size: number | Vector3, color: Color3, cf: CFrame, material: Enum.Material?, transparency: number?): Part
	local vec = if typeof(size) == "Vector3" then size :: Vector3 else Vector3.one * (size :: number)
	local uniform = math.abs(vec.X - vec.Y) < 1e-3 and math.abs(vec.Y - vec.Z) < 1e-3
	local part = make("Part", {
		Name = name,
		Shape = if uniform then Enum.PartType.Ball else Enum.PartType.Block,
		Material = material or Enum.Material.Neon,
		Color = color,
		Transparency = transparency or 0,
		Size = vec,
		CFrame = cf,
		Parent = parent,
	})
	if not uniform then
		make("SpecialMesh", { MeshType = Enum.MeshType.Sphere, Parent = part })
	end
	return part
end

local function block(parent: Instance, className: string, name: string, size: Vector3, color: Color3, cf: CFrame, material: Enum.Material?, transparency: number?): BasePart
	return make(className, {
		Name = name,
		Material = material or Enum.Material.Neon,
		Color = color,
		Transparency = transparency or 0,
		Size = size,
		CFrame = cf,
		Parent = parent,
	})
end

local function light(parent: Instance, color: Color3, range: number, brightness: number)
	make("PointLight", { Color = color, Range = range, Brightness = brightness, Shadows = false, Parent = parent })
end

local function emitter(parent: Instance, props: Props): ParticleEmitter
	local base: Props = {
		LightEmission = 1,
		LightInfluence = 0,
		Lifetime = NumberRange.new(1, 2),
		Rate = 8,
		Speed = NumberRange.new(0.5, 1.5),
		SpreadAngle = Vector2.new(180, 180),
		Size = NumberSequence.new(0.25, 0),
		Transparency = NumberSequence.new(0.1, 1),
		Parent = parent,
	}
	for k, v in props do
		base[k] = v
	end
	return make("ParticleEmitter", base)
end

-- Gem: diamond of 4 corner wedges up + 4 down (low-poly octahedron-ish).
local function gem(parent: Instance, center: CFrame, width: number, height: number, topColor: Color3, bottomColor: Color3, material: Enum.Material?)
	for i = 0, 3 do
		local yaw = i * math.pi / 2
		block(parent, "CornerWedgePart", "GemTop", Vector3.new(width / 2, height / 2, width / 2), topColor,
			center * CFrame.new(0, height / 4, 0) * CFrame.Angles(0, yaw, 0) * CFrame.new(-width / 4, 0, width / 4), material)
		block(parent, "CornerWedgePart", "GemBottom", Vector3.new(width / 2, height / 2, width / 2), bottomColor,
			center * CFrame.new(0, -height / 4, 0) * CFrame.Angles(math.rad(180), yaw, 0) * CFrame.new(-width / 4, 0, width / 4), material)
	end
end

-- Ring of small blocks in the XZ plane of `center`.
local function ring(parent: Instance, center: CFrame, radius: number, count: number, size: Vector3, color: Color3, name: string?)
	for i = 1, count do
		local a = (i / count) * math.pi * 2
		block(parent, "Part", name or "RingBit", size, color,
			center * CFrame.new(math.cos(a) * radius, 0, math.sin(a) * radius) * CFrame.Angles(0, -a, 0))
	end
end

local function newModel(name: string): (Model, Part)
	local model = Instance.new("Model")
	model.Name = name
	local core = make("Part", {
		Name = "Core",
		Shape = Enum.PartType.Ball,
		Transparency = 1,
		Size = Vector3.one * 0.5,
		CFrame = CFrame.identity,
		Parent = model,
	})
	model.PrimaryPart = core
	return model, core
end

-- Unanchors everything and welds it to the Core (for attaching to characters).
local function weldToCore(model: Model)
	local core = model.PrimaryPart
	if not core then
		return
	end
	for _, d in model:GetDescendants() do
		if d:IsA("BasePart") then
			d.Anchored = false
			if d ~= core then
				make("WeldConstraint", { Part0 = core, Part1 = d, Parent = d })
			end
		end
	end
end

-- ============================================================================
-- Performance & imported 3D asset auto-mount (ReplicatedStorage/ServerStorage)
-- ============================================================================

local function applyPerfToPart(part: BasePart, keepCollide: boolean?)
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	if not keepCollide and part:GetAttribute("AstreiaSolid") ~= true then
		part.CanCollide = false
	end
end

-- Disables raycast queries, touch events, shadows (and collisions on
-- non-solid decor) for all BaseParts under `root` to preserve 60 FPS.
function AssetModels.ApplyDecorPerf(root: Instance, keepCollide: boolean?)
	if root:IsA("BasePart") then
		applyPerfToPart(root, keepCollide)
	end
	for _, d in root:GetDescendants() do
		if d:IsA("BasePart") then
			applyPerfToPart(d, keepCollide)
		end
	end
end

-- FBX imports lose their Blender colours: every mesh is named
-- "<Part>_<RobloxMaterial>" by assets/blender, so material and colour are
-- restored from the name (and the model name for the net tiers).
local IMPORT_MATERIALS: { [string]: Enum.Material } = {
	Metal = Enum.Material.Metal,
	Wood = Enum.Material.Wood,
	Neon = Enum.Material.Neon,
	Glass = Enum.Material.Glass,
	Fabric = Enum.Material.Fabric,
	SmoothPlastic = Enum.Material.SmoothPlastic,
}
local BRASS = Color3.fromRGB(214, 168, 96)
local IMPORT_COLORS: { [string]: Color3 } = {
	-- Telescope
	Tube = BRASS,
	Mount = BRASS,
	Bands = Color3.fromRGB(120, 90, 180),
	Dial = Color3.fromRGB(36, 28, 64),
	Tripod = Color3.fromRGB(122, 86, 66),
	Lens = Color3.fromRGB(88, 232, 214),
	Stars = Color3.fromRGB(255, 204, 122),
	-- Lantern
	Base = Color3.fromRGB(84, 58, 48),
	Frame = BRASS,
	Cap = BRASS,
	Star = Color3.fromRGB(255, 204, 122),
	Trim = Color3.fromRGB(88, 232, 214),
	Glass = Color3.fromRGB(255, 226, 170),
	-- Nets (tier overrides below)
	Handle = Color3.fromRGB(122, 86, 66),
	Hoop = BRASS,
	Grip = Color3.fromRGB(120, 90, 180),
	Charm = Color3.fromRGB(255, 204, 122),
	Crescent = Color3.fromRGB(150, 210, 255),
	Crystals = Color3.fromRGB(88, 232, 214),
	Net = Color3.fromRGB(230, 214, 186),
	-- Companion
	Body = Color3.fromRGB(108, 238, 212),
	Belly = Color3.fromRGB(255, 242, 224),
	Eyes = Color3.fromRGB(30, 20, 50),
	Shine = Color3.new(1, 1, 1),
	Blush = Color3.fromRGB(255, 140, 200),
	Ears = Color3.fromRGB(108, 238, 212),
	Antenna = Color3.fromRGB(108, 238, 212),
	Bud = Color3.fromRGB(255, 204, 122),
	Tail = Color3.fromRGB(108, 238, 212),
}
local NET_TIER_COLORS: { [string]: { [string]: Color3 } } = {
	T1 = { Hoop = Color3.fromRGB(84, 58, 48), Net = Color3.fromRGB(230, 214, 186) },
	T2 = { Hoop = Color3.fromRGB(196, 206, 228), Net = Color3.fromRGB(168, 212, 255), Handle = Color3.fromRGB(84, 58, 48) },
	T3 = { Hoop = BRASS, Net = Color3.fromRGB(108, 238, 212), Handle = Color3.fromRGB(36, 28, 64) },
}

function AssetModels.StyleImported(model: Instance)
	local tier = string.match(model.Name, "_(T%d)_")
	local overrides = if tier then NET_TIER_COLORS[tier] else nil
	for _, d in model:GetDescendants() do
		if d:IsA("BasePart") then
			local prefix, suffix = string.match(d.Name, "^([%a]+)_([%a]+)")
			if prefix and suffix then
				local material = IMPORT_MATERIALS[suffix]
				if material then
					d.Material = material
					local color = (overrides and overrides[prefix]) or IMPORT_COLORS[prefix]
					if color then
						d.Color = color
					end
					if suffix == "Glass" then
						d.Transparency = 0.5
					end
					if d:IsA("MeshPart") then
						-- Imported Blender FBX texture maps would override the restored colour.
						(d :: MeshPart).TextureID = ""
					end
					local appearance = d:FindFirstChildOfClass("SurfaceAppearance")
					if appearance then
						appearance:Destroy()
					end
				end
			end
		end
	end
end

local function appendIfPresent(list: { Instance }, inst: Instance?)
	if inst then
		table.insert(list, inst)
	end
end

local function findImportedSource(assetName: string): Instance?
	if assetName == "" then
		return nil
	end
	local recursiveContainers: { Instance } = {}
	appendIfPresent(recursiveContainers, ReplicatedStorage:FindFirstChild("AstreiaAssets"))
	if ServerStorage then
		appendIfPresent(recursiveContainers, ServerStorage:FindFirstChild("AstreiaAssets"))
	end
	appendIfPresent(recursiveContainers, ReplicatedStorage:FindFirstChild("AstreiaMeshes"))
	if ServerStorage then
		appendIfPresent(recursiveContainers, ServerStorage:FindFirstChild("AstreiaMeshes"))
	end
	for _, container in recursiveContainers do
		local found = container:FindFirstChild(assetName, true)
		if found and (found:IsA("Model") or found:IsA("BasePart")) then
			return found
		end
	end

	local directContainers: { Instance } = {}
	appendIfPresent(directContainers, ReplicatedStorage:FindFirstChild("AstreiaWorld"))
	table.insert(directContainers, ReplicatedStorage)
	for _, container in directContainers do
		local found = container:FindFirstChild(assetName)
		if found and (found:IsA("Model") or found:IsA("BasePart")) then
			return found
		end
	end
	return nil
end

local MIN_IMPORTED_EXTENT = 0.001

local function isFiniteNumber(n: number): boolean
	return n == n and n ~= math.huge and n ~= -math.huge
end

local function isValidExtentsSize(size: Vector3): boolean
	if not (isFiniteNumber(size.X) and isFiniteNumber(size.Y) and isFiniteNumber(size.Z)) then
		return false
	end
	if size.X < 0 or size.Y < 0 or size.Z < 0 then
		return false
	end
	return math.max(size.X, size.Y, size.Z) > MIN_IMPORTED_EXTENT
end

local function isValidCFrame(cf: CFrame): boolean
	local pos = cf.Position
	local look = cf.LookVector
	return isFiniteNumber(pos.X)
		and isFiniteNumber(pos.Y)
		and isFiniteNumber(pos.Z)
		and isFiniteNumber(look.X)
		and isFiniteNumber(look.Y)
		and isFiniteNumber(look.Z)
end

local function destroySafe(instance: Instance?)
	if instance then
		pcall(function()
			instance:Destroy()
		end)
	end
end

-- Universal auto-mount: searches ReplicatedStorage.AstreiaAssets (and
-- ServerStorage.AstreiaAssets on the server, plus legacy AstreiaMeshes/World),
-- validates geometry/extents, applies StyleImported + decor performance
-- optimisation, and ensures a Core pivot. Always returns nil (and destroys any
-- partial clone) if the asset is missing, empty, degenerate, or errors.
function AssetModels.TryCloneImported(assetName: string): Model?
	if type(assetName) ~= "string" or assetName == "" then
		return nil
	end

	local findOk, source = pcall(findImportedSource, assetName)
	if not findOk or not source then
		return nil
	end

	local clone: Model? = nil
	local ok = pcall(function()
		local built: Model
		if source:IsA("Model") then
			local clonedSource = source:Clone()
			if not clonedSource or not clonedSource:IsA("Model") then
				destroySafe(clonedSource)
				error("clone returned nil")
			end
			built = clonedSource
		elseif source:IsA("BasePart") then
			local partClone = source:Clone()
			if not partClone or not partClone:IsA("BasePart") then
				destroySafe(partClone)
				error("part clone returned nil")
			end
			built = Instance.new("Model")
			built.Name = source.Name
			for attrName, attrVal in source:GetAttributes() do
				built:SetAttribute(attrName, attrVal)
			end
			partClone.Parent = built
			built.WorldPivot = partClone.CFrame
		else
			error("unsupported source class")
		end
		clone = built

		-- Remove any embedded scripts for safety before inspection.
		for _, d in built:GetDescendants() do
			if d:IsA("BaseScript") then
				d:Destroy()
			end
		end

		-- Reject empty models (0 BaseParts) or degenerate/non-finite extents
		-- BEFORE attaching the synthetic Core part.
		local basePartCount = 0
		for _, d in built:GetDescendants() do
			if d:IsA("BasePart") then
				basePartCount += 1
			end
		end
		if basePartCount == 0 then
			error("empty imported model")
		end

		local extents = built:GetExtentsSize()
		if not isValidExtentsSize(extents) then
			error("invalid imported extents")
		end

		AssetModels.StyleImported(built)
		AssetModels.ApplyDecorPerf(built)
		for _, d in built:GetDescendants() do
			if d:IsA("BasePart") then
				d.Anchored = true
				d.Massless = true
			end
		end

		-- Give it a Core at the model pivot so it welds/pivots like procedural models.
		local pivot = built:GetPivot()
		if not isValidCFrame(pivot) then
			error("invalid imported pivot")
		end
		local core = make("Part", {
			Name = "Core",
			Transparency = 1,
			Size = Vector3.one * 0.2,
			CFrame = pivot,
			Parent = built,
		})
		built.PrimaryPart = core
		built:PivotTo(CFrame.identity)
	end)

	if not ok or not clone then
		destroySafe(clone)
		return nil
	end
	return clone
end

-- ============================================================================
-- 1. Star designs (one function per Config star id)
-- ============================================================================

type StarBuilder = (model: Model, core: Part, star: any) -> ()
local O = CFrame.identity

local STAR_BUILDERS: { [string]: StarBuilder } = {
	-- Common: golden solar orb with crossed orbital rings, filigree & four diamond rays
	DawnSpark = function(model, core, star)
		local warmGold = star.AuraColor:Lerp(Color3.fromRGB(255, 186, 98), 0.45)
		local brightDawn = star.SecondaryColor
		ball(model, "SolarOrb", 1.02, warmGold, O)
		gem(model, O, 0.78, 1.44, brightDawn, star.AuraColor)

		-- Four golden diamond rays + four orbiting star pips arranged around the solar core
		for i = 0, 3 do
			local a = i * math.pi / 2 + math.pi / 4
			local rayCf = CFrame.Angles(0, a, 0)
				* CFrame.new(0, 0, 1.48)
				* CFrame.Angles(math.rad(90), 0, 0)
			gem(model, rayCf, 0.36, 0.78, brightDawn, warmGold)

			local pipAngle = i * math.pi / 2
			local pipCf = CFrame.new(math.cos(pipAngle) * 1.42, (if i % 2 == 0 then 0.34 else -0.34), math.sin(pipAngle) * 1.42)
			gem(model, pipCf, 0.18, 0.3, SPIRIT_GOLD_BRIGHT, warmGold)
		end

		-- Three thin crossed orbital & filigree rings
		ring(model, CFrame.Angles(math.rad(32), math.rad(18), 0), 1.68, 20, Vector3.new(0.08, 0.08, 0.34), warmGold, "OrbitRing")
		ring(model, CFrame.Angles(math.rad(-38), math.rad(-32), math.rad(16)), 1.88, 22, Vector3.new(0.07, 0.07, 0.34), star.AuraColor, "OrbitRing")
		ring(model, CFrame.Angles(math.rad(68), math.rad(-14), math.rad(25)), 1.36, 16, Vector3.new(0.055, 0.055, 0.28), SPIRIT_GOLD, "FiligreeRing")

		emitter(core, { Texture = TEX_SPARKLE, Color = ColorSequence.new(star.SecondaryColor), Rate = 6, Size = NumberSequence.new(0.18, 0) })
		light(core, star.AuraColor, 8, 1)
	end,

	-- Common: stylized 3D twilight firefly with glowing amber lantern abdomen & 2 pairs of wings
	TwilightMote = function(model, core, star)
		local bodyDark = Color3.fromRGB(58, 66, 114)
		local bodyHead = Color3.fromRGB(72, 82, 138)
		local amberCore = Color3.fromRGB(255, 206, 108)
		local amberGlow = Color3.fromRGB(255, 228, 148)
		local wingUpper = star.AuraColor:Lerp(Color3.fromRGB(214, 194, 255), 0.35)
		local wingLower = star.SecondaryColor:Lerp(Color3.fromRGB(255, 218, 162), 0.3)

		-- Head + Thorax
		ball(model, "Head", 0.44, bodyHead, CFrame.new(0, 0.24, -0.58), Enum.Material.SmoothPlastic)
		ball(model, "Thorax", Vector3.new(0.56, 0.48, 0.72), bodyDark, CFrame.new(0, 0.08, -0.12), Enum.Material.SmoothPlastic)

		-- Glowing eyes & two delicate antennae with luminous tips
		for side = -1, 1, 2 do
			ball(model, "Eye", 0.11, amberGlow, CFrame.new(side * 0.15, 0.29, -0.76))
			local antBase = CFrame.new(side * 0.14, 0.44, -0.72)
				* CFrame.Angles(math.rad(-28), side * math.rad(-18), side * math.rad(-22))
			block(model, "Part", "Antenna", Vector3.new(0.05, 0.42, 0.05), bodyHead, antBase * CFrame.new(0, 0.18, 0), Enum.Material.SmoothPlastic)
			ball(model, "AntennaTip", 0.11, amberCore, antBase * CFrame.new(0, 0.42, 0))
		end

		-- Luminous golden-amber lantern abdomen with delicate filigree band (no outer glass bubble)
		ball(model, "LanternCore", Vector3.new(0.74, 0.66, 0.96), amberCore, CFrame.new(0, -0.06, 0.56))
		ring(model, CFrame.new(0, -0.06, 0.56) * CFrame.Angles(math.rad(90), 0, 0), 0.54, 14, Vector3.new(0.045, 0.045, 0.18), SPIRIT_GOLD, "LanternBand")
		ball(model, "LanternTip", 0.34, Color3.fromRGB(255, 178, 82), CFrame.new(0, -0.12, 1.04))

		-- Two pairs of angled translucent wings (upper lavender-gold + lower warm mist)
		for side = -1, 1, 2 do
			local upperCf = CFrame.new(side * 0.78, 0.42, 0.08)
				* CFrame.Angles(math.rad(-16), side * math.rad(-24), side * math.rad(28))
			ball(model, "UpperWing", Vector3.new(1.22, 0.08, 0.56), wingUpper, upperCf, Enum.Material.Glass, 0.36)
			block(model, "Part", "WingVein", Vector3.new(1.02, 0.05, 0.07), amberGlow, upperCf * CFrame.new(0, 0.01, -0.14))

			local lowerCf = CFrame.new(side * 0.58, 0.16, 0.36)
				* CFrame.Angles(math.rad(-8), side * math.rad(-34), side * math.rad(10))
			ball(model, "LowerWing", Vector3.new(0.84, 0.07, 0.4), wingLower, lowerCf, Enum.Material.Glass, 0.44)
		end

		-- Orbiting stardust motes & tiny crystal spark
		ball(model, "DustMote", 0.2, star.AuraColor, CFrame.new(0.98, -0.36, 0.72))
		ball(model, "DustMote", 0.16, amberGlow, CFrame.new(-0.92, 0.52, -0.36))
		gem(model, CFrame.new(0.22, 0.72, 0.62), 0.16, 0.26, amberGlow, star.AuraColor)

		emitter(core, {
			Texture = TEX_SPARKLE,
			Color = ColorSequence.new(star.SecondaryColor),
			Rate = 5,
			Acceleration = Vector3.new(0, 0.8, 0),
			Speed = NumberRange.new(0.2, 0.5),
			Size = NumberSequence.new(0.15, 0),
			Lifetime = NumberRange.new(2, 3),
		})
		light(core, amberCore, 8, 0.95)
	end,

	-- Uncommon: faceted lunar teardrop with twin filigree ripple rings & orbiting crystal droplets
	VesperaTear = function(model, core, star)
		local deepTeal = star.AuraColor:Lerp(Color3.fromRGB(64, 184, 178), 0.35)
		ball(model, "DropCore", Vector3.new(1.08, 1.28, 1.08), star.AuraColor, CFrame.new(0, -0.24, 0))
		gem(model, CFrame.new(0, -0.22, 0), 1.08, 1.82, star.SecondaryColor, deepTeal)

		-- Faceted crystal apex forming the tapered teardrop point
		for i = 0, 3 do
			local yaw = i * math.pi / 2
			block(model, "CornerWedgePart", "DropApex", Vector3.new(0.54, 1.18, 0.54), star.SecondaryColor,
				CFrame.new(0, 0.72, 0) * CFrame.Angles(0, yaw, 0) * CFrame.new(-0.27, 0, 0.27))
			block(model, "CornerWedgePart", "DropApexGlass", Vector3.new(0.68, 1.38, 0.68), star.SecondaryColor,
				CFrame.new(0, 0.78, 0) * CFrame.Angles(0, yaw, 0) * CFrame.new(-0.34, 0, 0.34), Enum.Material.Glass, 0.45)
		end

		-- Delicate lunar ripple rings + orbiting satellite droplets & crystal glints
		ring(model, CFrame.new(0, -0.18, 0) * CFrame.Angles(math.rad(16), 0, math.rad(-10)), 1.58, 18, Vector3.new(0.075, 0.075, 0.32), star.AuraColor, "Ripple")
		ring(model, CFrame.new(0, 0.16, 0) * CFrame.Angles(math.rad(-26), math.rad(28), math.rad(18)), 1.36, 16, Vector3.new(0.055, 0.055, 0.28), SPIRIT_GOLD_BRIGHT, "LunarFiligree")
		for i = 1, 5 do
			local a = (i / 5) * math.pi * 2
			local r = 1.72 + (i % 2) * 0.2
			local y = -0.35 + ((i % 3) - 1) * 0.38
			local dPos = CFrame.new(math.cos(a) * r, y, math.sin(a) * r)
			if i % 2 == 0 then
				gem(model, dPos, 0.24, 0.42, star.SecondaryColor, deepTeal)
			else
				ball(model, "MiniDrop", Vector3.new(0.22, 0.32, 0.22), star.AuraColor, dPos)
			end
		end

		emitter(core, {
			Texture = TEX_SPARKLE,
			Color = ColorSequence.new(star.SecondaryColor),
			Rate = 5,
			EmissionDirection = Enum.NormalId.Bottom,
			SpreadAngle = Vector2.new(14, 14),
			Acceleration = Vector3.new(0, -3.2, 0),
			Size = NumberSequence.new(0.18, 0.04),
		})
		light(core, star.AuraColor, 10, 1.1)
	end,

	-- Uncommon: luminous multi-sphere pearlescent cloud around a celestial core + 2 tilted wind arcs
	NimbusWhisper = function(model, core, star)
		local skyCore = Color3.fromRGB(112, 192, 255)
		local pearlSoft = Color3.fromRGB(196, 226, 255)
		local pearlBright = Color3.fromRGB(224, 240, 255)

		-- Luminous celestial heart inside the cloud
		ball(model, "CelestialCore", 0.94, skyCore, CFrame.new(0, 0.06, 0))

		-- Six pearlescent cloud spheres clustered softly around the heart
		ball(model, "CloudCrown", 1.12, pearlBright, CFrame.new(0, 0.54, -0.06), Enum.Material.SmoothPlastic, 0.14)
		ball(model, "CloudLeft", 0.96, pearlSoft, CFrame.new(-0.78, 0.1, 0.14), Enum.Material.SmoothPlastic, 0.16)
		ball(model, "CloudRight", 1.02, pearlSoft, CFrame.new(0.82, 0.16, -0.12), Enum.Material.SmoothPlastic, 0.16)
		ball(model, "CloudFront", 0.84, pearlBright, CFrame.new(-0.36, -0.2, 0.52), Enum.Material.SmoothPlastic, 0.18)
		ball(model, "CloudBack", 0.88, pearlSoft, CFrame.new(0.42, -0.16, -0.48), Enum.Material.SmoothPlastic, 0.18)
		ball(model, "CloudBase", Vector3.new(1.62, 0.68, 1.18), pearlSoft, CFrame.new(0, -0.34, 0.02), Enum.Material.SmoothPlastic, 0.12)

		-- Two graceful tilted wind arcs sweeping around the cloud
		for k = 0, 1 do
			local tilt = CFrame.Angles(math.rad(24 + k * 34), k * 2.5, math.rad(if k == 0 then -14 else 18))
			local arcRadius = 1.56 + k * 0.24
			local arcColor = if k == 0 then star.AuraColor else skyCore:Lerp(star.SecondaryColor, 0.45)
			for i = 1, 9 do
				local a = (i / 13) * math.pi * 2
				local taper = 0.1 + 0.07 * math.sin((i / 9) * math.pi)
				block(model, "Part", "WindArc", Vector3.new(taper, taper, 0.46), arcColor,
					tilt * CFrame.new(math.cos(a) * arcRadius, 0, math.sin(a) * arcRadius) * CFrame.Angles(0, -a, 0))
			end
			local tipAngle = (9.5 / 13) * math.pi * 2
			gem(model, tilt * CFrame.new(math.cos(tipAngle) * arcRadius, 0, math.sin(tipAngle) * arcRadius), 0.22, 0.34, star.SecondaryColor, arcColor)
		end

		emitter(core, {
			Texture = TEX_SPARKLE,
			Color = ColorSequence.new(star.SecondaryColor),
			Rate = 5,
			Size = NumberSequence.new(0.22, 0),
			Transparency = NumberSequence.new(0.35, 1),
			Speed = NumberRange.new(0.2, 0.6),
			Lifetime = NumberRange.new(1.8, 2.8),
		})
		light(core, star.AuraColor, 10, 1)
	end,

	-- Rare: faceted boreal aurora crystal + glass facets + 2 satellite crystals + tilted aurora ribbon
	BorealShard = function(model, core, star)
		local tilt = CFrame.Angles(0, math.rad(45), math.rad(12))
		local auroraViolet = Color3.fromRGB(168, 132, 255)

		-- Main faceted crystal + translucent glass prism facets
		block(model, "Part", "Shard", Vector3.new(0.78, 2.15, 0.78), star.AuraColor, tilt)
		block(model, "Part", "ShardGlass", Vector3.new(1.06, 2.38, 1.06), star.SecondaryColor, tilt, Enum.Material.Glass, 0.48)
		gem(model, tilt * CFrame.new(0, 1.58, 0), 0.78, 1.18, star.SecondaryColor, star.AuraColor)
		gem(model, tilt * CFrame.new(0, -1.58, 0), 0.78, 1.18, star.AuraColor, star.SecondaryColor)
		gem(model, tilt * CFrame.new(0, 1.65, 0), 1.02, 1.38, star.SecondaryColor, star.AuraColor, Enum.Material.Glass)
		for _, child in model:GetChildren() do
			if child:IsA("BasePart") and child.Material == Enum.Material.Glass and (child.Name == "GemTop" or child.Name == "GemBottom") then
				child.Transparency = 0.52
				child.Name = "ShardTipGlass"
			end
		end

		-- Two asymmetric satellite crystals
		local sat1 = CFrame.new(0.92, -0.42, 0.28) * CFrame.Angles(math.rad(8), 0.4, math.rad(-32))
		block(model, "Part", "SideShardA", Vector3.new(0.38, 1.12, 0.38), star.SecondaryColor, sat1)
		gem(model, sat1 * CFrame.new(0, 0.78, 0), 0.38, 0.56, star.AuraColor, star.SecondaryColor)

		local sat2 = CFrame.new(-0.88, 0.46, -0.34) * CFrame.Angles(math.rad(-10), -0.5, math.rad(28))
		block(model, "Part", "SideShardB", Vector3.new(0.32, 0.92, 0.32), star.AuraColor, sat2)
		gem(model, sat2 * CFrame.new(0, 0.64, 0), 0.32, 0.48, auroraViolet, star.AuraColor)

		-- Tilted undulating aurora ribbon wrapping the shard
		local ribbonTilt = CFrame.Angles(math.rad(26), math.rad(15), math.rad(-22))
		for i = 1, 14 do
			local frac = (i - 1) / 14
			local a = frac * math.pi * 2
			local waveY = math.sin(a * 2) * 0.28
			local segColor = if frac < 0.5
				then star.AuraColor:Lerp(star.SecondaryColor, frac * 2)
				else star.SecondaryColor:Lerp(auroraViolet, (frac - 0.5) * 2)
			block(model, "Part", "AuroraRibbon", Vector3.new(0.08, 0.34, 0.48), segColor,
				ribbonTilt * CFrame.new(math.cos(a) * 1.56, waveY, math.sin(a) * 1.56) * CFrame.Angles(0, -a, math.rad(14)),
				Enum.Material.Neon, 0.24)
		end

		emitter(core, { Texture = TEX_SPARKLE, Color = ColorSequence.new(star.AuraColor, star.SecondaryColor), Rate = 9, Size = NumberSequence.new(0.2, 0) })
		light(core, star.AuraColor, 12, 1.3)
	end,

	-- Rare: sculpted 3D solar flame with ember core, spiral crown of 6 flame tongues & crossed solar rings
	SolsticeFlame = function(model, core, star)
		local deepEmber = Color3.fromRGB(238, 92, 62)
		local hotGold = star.SecondaryColor

		-- Ember core + bright solar heart (no outer glass bubble)
		ball(model, "Ember", 1.02, star.AuraColor, CFrame.new(0, -0.26, 0))
		ball(model, "Heart", 0.72, hotGold, CFrame.new(0, -0.16, 0))

		-- Central rising flame spire
		gem(model, CFrame.new(0, 0.74, 0), 0.74, 2.05, hotGold, star.AuraColor)

		-- Crown of 6 sculpted 3D flame tongues rising in a spiral
		for i = 1, 6 do
			local a = (i / 6) * math.pi * 2
			local heightBoost = (i % 2) * 0.34
			local tongueRadius = 0.76 + (i % 2) * 0.14
			local tongueHeight = 1.25 + heightBoost
			local baseCf = CFrame.Angles(0, a, 0)
				* CFrame.new(tongueRadius, 0.18 + heightBoost * 0.5, 0)
				* CFrame.Angles(math.rad(16), math.rad(22), math.rad(-18))
			local topCol = if i % 2 == 0 then hotGold else star.AuraColor
			local botCol = if i % 2 == 0 then star.AuraColor else deepEmber
			gem(model, baseCf, 0.44, tongueHeight, topCol, botCol)
		end

		-- Twin crossed golden solar rings + floating crystalline ember diamonds
		ring(model, CFrame.new(0, -0.12, 0) * CFrame.Angles(math.rad(22), 0, math.rad(-14)), 1.68, 22, Vector3.new(0.075, 0.075, 0.34), hotGold, "SolarRing")
		ring(model, CFrame.new(0, 0.24, 0) * CFrame.Angles(math.rad(-28), math.rad(20), math.rad(18)), 1.44, 18, Vector3.new(0.055, 0.055, 0.28), SPIRIT_GOLD, "EmberFiligree")
		for i = 1, 4 do
			local a = (i / 4) * math.pi * 2 + 0.4
			gem(model, CFrame.new(math.cos(a) * 1.38, 0.72 + (i % 2) * 0.36, math.sin(a) * 1.38), 0.2, 0.36, hotGold, deepEmber)
		end

		emitter(core, {
			Name = "Flame",
			Texture = TEX_SPARKLE,
			Color = ColorSequence.new({
				ColorSequenceKeypoint.new(0, star.SecondaryColor),
				ColorSequenceKeypoint.new(0.5, star.AuraColor),
				ColorSequenceKeypoint.new(1, Color3.fromRGB(200, 70, 60)),
			}),
			Rate = 18,
			EmissionDirection = Enum.NormalId.Top,
			SpreadAngle = Vector2.new(20, 20),
			Speed = NumberRange.new(1.2, 2.4),
			Lifetime = NumberRange.new(0.5, 0.9),
			Size = NumberSequence.new({
				NumberSequenceKeypoint.new(0, 0.35),
				NumberSequenceKeypoint.new(0.4, 0.52),
				NumberSequenceKeypoint.new(1, 0),
			}),
			Transparency = NumberSequence.new(0.2, 1),
		})
		emitter(core, { Name = "Embers", Texture = TEX_STAR_POINT, Color = ColorSequence.new(star.SecondaryColor), Rate = 6, Acceleration = Vector3.new(0, 1.8, 0), Size = NumberSequence.new(0.16, 0) })
		light(core, star.AuraColor, 14, 1.5)
	end,

	-- Epic: cosmic astrolabe orb with triple celestial rings, swirling dust arcs & orbiting crystal starlets (zero bubble veils)
	NebulaVeil = function(model, core, star)
		local starCyan = Color3.fromRGB(162, 218, 255)

		ball(model, "Orb", 1.06, star.AuraColor, O)
		gem(model, O, 0.92, 1.62, star.SecondaryColor, star.AuraColor)

		-- Triple fine crossed celestial rings
		ring(model, CFrame.Angles(math.rad(28), math.rad(15), math.rad(-12)), 1.88, 22, Vector3.new(0.085, 0.075, 0.38), star.SecondaryColor, "NebulaRing")
		ring(model, CFrame.Angles(math.rad(-34), math.rad(-25), math.rad(22)), 2.18, 24, Vector3.new(0.075, 0.075, 0.36), starCyan, "NebulaRing")
		ring(model, CFrame.Angles(math.rad(64), math.rad(40), math.rad(-18)), 1.56, 20, Vector3.new(0.055, 0.055, 0.30), SPIRIT_GOLD, "NebulaFiligree")

		-- Two graceful sweeping nebula stardust arcs
		for k = 0, 1 do
			local arcTilt = CFrame.Angles(math.rad(16 + k * 42), k * 2.2, math.rad(if k == 0 then -22 else 28))
			local arcR = 1.72 + k * 0.32
			for i = 1, 10 do
				local a = (i / 14) * math.pi * 2
				local taper = 0.07 + 0.06 * math.sin((i / 10) * math.pi)
				local segCol = if k == 0 then star.SecondaryColor:Lerp(starCyan, i / 10) else star.AuraColor:Lerp(SPIRIT_GOLD_BRIGHT, i / 10)
				block(model, "Part", "NebulaArc", Vector3.new(taper, taper, 0.38), segCol,
					arcTilt * CFrame.new(math.cos(a) * arcR, math.sin(a * 2) * 0.16, math.sin(a) * arcR) * CFrame.Angles(0, -a, 0),
					Enum.Material.Neon, 0.22)
			end
		end

		-- Eight orbiting crystalline starlets nestled in the nebula rings
		for i = 1, 8 do
			local a = (i / 8) * math.pi * 2
			local r = 1.58 + (i % 2) * 0.52
			local y = ((i % 3) - 1) * 0.52
			local col = if i % 3 == 0 then starCyan elseif i % 2 == 0 then star.SecondaryColor else SPIRIT_GOLD_BRIGHT
			gem(model, CFrame.new(math.cos(a) * r, y, math.sin(a) * r), 0.24, 0.38, col, star.AuraColor)
		end

		emitter(core, {
			Texture = TEX_GALAXY,
			Color = ColorSequence.new(star.AuraColor, star.SecondaryColor),
			Rate = 5,
			Size = NumberSequence.new(0.7, 1.35),
			Transparency = NumberSequence.new(0.65, 1),
			Speed = NumberRange.new(0.1, 0.35),
			Lifetime = NumberRange.new(2.0, 3.2),
			RotSpeed = NumberRange.new(-22, 22),
		})
		emitter(core, { Texture = TEX_SPARKLE, Color = ColorSequence.new(SPIRIT_GOLD_BRIGHT, starCyan), Rate = 8, Size = NumberSequence.new(0.14, 0) })
		light(core, star.AuraColor, 14, 1.5)
	end,

	-- Epic: dark eclipse sun with crisp radial crimson-gold corona spikes & golden spiked crown (zero corona bubble)
	EclipseCrown = function(model, core, star)
		ball(model, "Eclipse", 1.54, Color3.fromRGB(24, 14, 38), O, Enum.Material.SmoothPlastic)

		-- Crisp radial corona halo ring + 12 radiant flare diamonds around the dark sun
		ring(model, CFrame.Angles(math.rad(10), 0, 0), 1.72, 24, Vector3.new(0.08, 0.08, 0.34), star.AuraColor, "CoronaHalo")
		for i = 1, 12 do
			local a = (i / 12) * math.pi * 2
			local flareLen = if i % 2 == 0 then 0.68 else 0.44
			local flareCf = CFrame.Angles(math.rad(10), a, 0)
				* CFrame.new(0, 0, 1.82)
				* CFrame.Angles(math.rad(90), 0, 0)
			gem(model, flareCf, 0.22, flareLen, if i % 2 == 0 then star.SecondaryColor else star.AuraColor, star.AuraColor)
		end

		local crown = CFrame.Angles(math.rad(10), 0, 0)
		for i = 1, 10 do
			local a = (i / 10) * math.pi * 2
			local spikeHeight = if i % 2 == 0 then 0.82 else 0.58
			block(model, "WedgePart", "Spike", Vector3.new(0.24, spikeHeight, 0.42), star.SecondaryColor,
				crown * CFrame.new(math.cos(a) * 1.15, 0.56, math.sin(a) * 1.15) * CFrame.Angles(0, -a + math.pi / 2, 0))
			if i % 2 == 0 then
				ball(model, "CrownJewel", 0.16, star.AuraColor,
					crown * CFrame.new(math.cos(a) * 1.18, 1.02, math.sin(a) * 1.18))
			end
		end
		ring(model, crown * CFrame.new(0, 0.2, 0), 1.15, 20, Vector3.new(0.14, 0.14, 0.42), star.SecondaryColor, "CrownBand")
		ring(model, CFrame.Angles(math.rad(-24), 0, math.rad(12)), 1.98, 24, Vector3.new(0.085, 0.085, 0.4), star.AuraColor, "EclipseRim")

		emitter(core, { Texture = TEX_SPARKLE, Color = ColorSequence.new(star.AuraColor, star.SecondaryColor), Rate = 10, Speed = NumberRange.new(0.8, 1.8), Size = NumberSequence.new(0.2, 0) })
		light(core, star.AuraColor, 15, 1.6)
	end,

	-- Legendary: royal five-point 3D star with inner crystal prism, triple golden halos & attendant gems
	AstralSovereign = function(model, core, star)
		local richGold = star.AuraColor:Lerp(Color3.fromRGB(255, 184, 68), 0.35)
		for i = 0, 4 do
			local a = i * math.pi * 2 / 5
			-- Each point: two wedges back to back, crisp in 3D from both sides.
			for side = 0, 1 do
				block(model, "WedgePart", "Point", Vector3.new(0.42, 1.48, 0.58), richGold,
					CFrame.Angles(0, 0, a) * CFrame.new(0, 1.02, 0) * CFrame.Angles(0, math.pi / 2 + side * math.pi, 0) * CFrame.new(0, 0, 0.29))
			end
		end
		ball(model, "Heart", 1.02, star.AuraColor, O)
		gem(model, O, 0.82, 1.38, star.SecondaryColor, richGold)
		ring(model, CFrame.Angles(math.rad(90), 0, 0) * CFrame.new(0, 0.25, 0), 2.08, 24, Vector3.new(0.11, 0.11, 0.4), star.SecondaryColor, "Halo")
		ring(model, CFrame.Angles(math.rad(28), math.rad(12), math.rad(-16)), 2.28, 24, Vector3.new(0.085, 0.085, 0.38), richGold, "RoyalOrbit")
		ring(model, CFrame.Angles(math.rad(-42), math.rad(24), math.rad(18)), 1.72, 20, Vector3.new(0.065, 0.065, 0.32), SPIRIT_GOLD_BRIGHT, "CrownFiligree")
		for i = 1, 5 do
			local a = i * math.pi * 2 / 5
			local r = if i % 2 == 0 then 2.48 else 2.15
			local pos = CFrame.new(math.cos(a) * r, math.sin(a * 2) * 0.42, math.sin(a) * r)
			gem(model, pos, if i % 2 == 0 then 0.42 else 0.28, if i % 2 == 0 then 0.62 else 0.42, star.SecondaryColor, richGold)
		end
		emitter(core, { Texture = TEX_FOUR_POINT, Color = ColorSequence.new(star.AuraColor, star.SecondaryColor), Rate = 12, Speed = NumberRange.new(0.8, 2.0), Size = NumberSequence.new(0.22, 0) })
		light(core, star.AuraColor, 18, 1.8)
	end,

	-- Mythic: crystal heart with inner cyan prism, golden filigree halo, crossed celestial orbits & satellites
	AstreiaHeart = function(model, core, star)
		ball(model, "LobeL", 1.24, star.AuraColor, CFrame.new(-0.48, 0.3, 0))
		ball(model, "LobeR", 1.24, star.AuraColor, CFrame.new(0.48, 0.3, 0))
		block(model, "Part", "Point", Vector3.new(1.24, 1.24, 1.02), star.AuraColor, CFrame.new(0, -0.32, 0) * CFrame.Angles(0, 0, math.rad(45)))
		gem(model, CFrame.new(0, 0.04, 0), 0.78, 1.22, star.SecondaryColor, star.AuraColor)
		ring(model, CFrame.Angles(math.rad(14), math.rad(-20), math.rad(8)), 1.78, 22, Vector3.new(0.065, 0.065, 0.32), SPIRIT_GOLD_BRIGHT, "HeartFiligree")
		ring(model, CFrame.Angles(math.rad(72), 0, 0), 2.02, 22, Vector3.new(0.1, 0.1, 0.42), star.SecondaryColor, "Orbit")
		ring(model, CFrame.Angles(math.rad(-58), math.rad(40), 0), 2.3, 22, Vector3.new(0.095, 0.095, 0.4), star.AuraColor, "Orbit")
		for i = 1, 6 do
			local a = (i / 6) * math.pi * 2 + math.pi / 6
			local ringTilt = if i % 2 == 0 then CFrame.Angles(math.rad(72), 0, 0) else CFrame.Angles(math.rad(-58), math.rad(40), 0)
			local r = if i % 2 == 0 then 2.02 else 2.3
			local satCf = ringTilt * CFrame.new(math.cos(a) * r, 0, math.sin(a) * r)
			gem(model, satCf, 0.28, 0.44, if i % 2 == 0 then star.SecondaryColor else SPIRIT_GOLD_BRIGHT, star.AuraColor)
		end
		emitter(core, {
			Name = "Pulse",
			Texture = TEX_SIGIL_STAR,
			Color = ColorSequence.new(star.AuraColor, SPIRIT_GOLD_BRIGHT),
			Rate = 1.4,
			Speed = NumberRange.new(0),
			Size = NumberSequence.new(1.4, 4.8),
			Transparency = NumberSequence.new(0.55, 1),
			Lifetime = NumberRange.new(1.2),
			LockedToPart = true,
		})
		emitter(core, { Texture = TEX_SPARKLE, Color = ColorSequence.new(star.AuraColor, star.SecondaryColor), Rate = 14, Speed = NumberRange.new(1.0, 2.2), Size = NumberSequence.new(0.22, 0) })
		light(core, star.AuraColor, 20, 2.0)
	end,

	-- Secret (Rare): twilight faceted lantern crystal cradled by a tilted golden crescent, 2 filigree rings & 3 satellite fireflies
	SanctuaryVeil = function(model, core, star)
		local moonBlue = star.AuraColor or Color3.fromRGB(132, 182, 255)
		local deepMoon = moonBlue:Lerp(Color3.fromRGB(64, 96, 184), 0.42)
		local paleGold = (star.SecondaryColor or Color3.fromRGB(255, 224, 148)):Lerp(SPIRIT_GOLD_BRIGHT, 0.35)
		local warmGold = Color3.fromRGB(255, 212, 114)
		local lanternFrame = SPIRIT_GOLD

		-- Central faceted twilight crystal-lantern (zero spherical bubble)
		gem(model, O, 0.9, 1.84, paleGold, moonBlue)
		gem(model, CFrame.Angles(0, math.rad(45), 0), 0.64, 1.42, moonBlue, deepMoon)
		gem(model, O, 1.08, 2.02, paleGold, moonBlue, Enum.Material.Glass)
		for _, child in model:GetChildren() do
			if child:IsA("BasePart") and child.Material == Enum.Material.Glass and (child.Name == "GemTop" or child.Name == "GemBottom") then
				child.Transparency = 0.52
				child.Name = "LanternGlass"
			end
		end

		-- Delicate golden lantern cage ribs + top/bottom finials
		for i = 0, 3 do
			local a = i * math.pi / 2
			local ribCf = CFrame.Angles(0, a, 0) * CFrame.new(0.56, 0, 0)
			local upperRib = ribCf * CFrame.new(-0.14, 0.46, 0) * CFrame.Angles(0, 0, math.rad(22))
			local lowerRib = ribCf * CFrame.new(-0.14, -0.46, 0) * CFrame.Angles(0, 0, math.rad(-22))
			block(model, "Part", "LanternRib", Vector3.new(0.05, 0.96, 0.05), lanternFrame, upperRib, Enum.Material.Metal)
			block(model, "Part", "LanternRib", Vector3.new(0.05, 0.96, 0.05), lanternFrame, lowerRib, Enum.Material.Metal)
		end
		gem(model, CFrame.new(0, 1.08, 0), 0.24, 0.34, warmGold, lanternFrame)
		gem(model, CFrame.new(0, -1.08, 0), 0.22, 0.3, warmGold, lanternFrame)

		-- Fine tilted golden crescent moon cradling the lantern
		local crescentCf = CFrame.new(-0.12, 0.06, 0) * CFrame.Angles(math.rad(14), math.rad(-22), math.rad(24))
		local outerR = 1.56
		for i = 0, 12 do
			local frac = i / 12
			local a = math.rad(72 + frac * 216)
			local belly = math.sin(frac * math.pi)
			local radialThick = 0.055 + 0.23 * belly
			local depthThick = 0.055 + 0.095 * belly
			local segR = outerR - radialThick * 0.5
			local segCol = warmGold:Lerp(paleGold, 0.35 + 0.45 * (1 - belly))
			local segCf = crescentCf
				* CFrame.new(math.cos(a) * segR, math.sin(a) * segR, 0)
				* CFrame.Angles(0, 0, a)
			block(model, "Part", "CrescentSeg", Vector3.new(radialThick, 0.48, depthThick), segCol, segCf)
		end
		-- Pointed crescent horn tips
		for _, hornAngle in { math.rad(68), math.rad(292) } do
			local tipCf = crescentCf
				* CFrame.new(math.cos(hornAngle) * (outerR - 0.03), math.sin(hornAngle) * (outerR - 0.03), 0)
				* CFrame.Angles(0, 0, hornAngle)
			gem(model, tipCf, 0.1, 0.28, paleGold, warmGold)
		end

		-- Two fine golden filigree rings
		ring(model, CFrame.Angles(math.rad(34), math.rad(16), math.rad(-14)), 1.68, 22, Vector3.new(0.05, 0.05, 0.3), lanternFrame, "FiligreeRingA")
		ring(model, CFrame.Angles(math.rad(-42), math.rad(-28), math.rad(22)), 1.92, 24, Vector3.new(0.045, 0.045, 0.32), paleGold, "FiligreeRingB")

		-- Three tiny satellite fireflies (glowing abdomen + delicate glass wings)
		local fireflyOffsets = {
			{ pos = Vector3.new(1.42, 0.66, 0.48), yaw = math.rad(-35) },
			{ pos = Vector3.new(-1.36, -0.58, 0.76), yaw = math.rad(125) },
			{ pos = Vector3.new(0.38, 0.86, -1.48), yaw = math.rad(-145) },
		}
		for _, ff in fireflyOffsets do
			local ffCf = CFrame.new(ff.pos) * CFrame.Angles(0, ff.yaw, 0)
			ball(model, "FireflyGlow", 0.16, warmGold, ffCf)
			for side = -1, 1, 2 do
				local wingCf = ffCf
					* CFrame.new(side * 0.11, 0.07, 0)
					* CFrame.Angles(math.rad(-12), side * math.rad(-18), side * math.rad(28))
				ball(model, "FireflyWing", Vector3.new(0.22, 0.04, 0.11), moonBlue, wingCf, Enum.Material.Glass, 0.36)
			end
		end

		emitter(core, {
			Texture = TEX_SPARKLE,
			Color = ColorSequence.new(moonBlue, paleGold),
			Rate = 7,
			Acceleration = Vector3.new(0, 0.45, 0),
			Speed = NumberRange.new(0.25, 0.7),
			Size = NumberSequence.new(0.18, 0),
			Lifetime = NumberRange.new(1.6, 2.4),
		})
		light(core, moonBlue, 12, 1.3)
	end,

	-- Secret (Epic): double elongated tilted octagonal aurora prism, 3 spiral crystal shards & 2 fine tilted aurora ribbons
	AtollPrism = function(model, core, star)
		local emeraldTeal = star.AuraColor or Color3.fromRGB(68, 232, 198)
		local skyBlue = star.SecondaryColor or Color3.fromRGB(118, 206, 255)
		local deepEmerald = emeraldTeal:Lerp(Color3.fromRGB(26, 146, 148), 0.45)
		local auroraMint = emeraldTeal:Lerp(Color3.fromRGB(168, 255, 230), 0.35)

		-- Primary elongated tilted octagonal/diamond aurora prism
		local prismA = CFrame.new(-0.18, 0.06, 0.08) * CFrame.Angles(math.rad(10), math.rad(18), math.rad(16))
		block(model, "Part", "PrismCoreA1", Vector3.new(0.68, 1.68, 0.68), emeraldTeal, prismA)
		block(model, "Part", "PrismCoreA2", Vector3.new(0.68, 1.68, 0.68), skyBlue, prismA * CFrame.Angles(0, math.rad(45), 0))
		block(model, "Part", "PrismGlassA", Vector3.new(0.88, 1.88, 0.88), skyBlue, prismA * CFrame.Angles(0, math.rad(22.5), 0), Enum.Material.Glass, 0.48)
		for _, yawDeg in { 0, 45 } do
			local tipRot = CFrame.Angles(0, math.rad(yawDeg), 0)
			gem(model, prismA * CFrame.new(0, 1.28, 0) * tipRot, 0.68, 1.02, auroraMint, emeraldTeal)
			gem(model, prismA * CFrame.new(0, -1.28, 0) * tipRot, 0.68, 1.02, skyBlue, deepEmerald)
		end

		-- Secondary companion octagonal/diamond prism tilted in counterpoint
		local prismB = CFrame.new(0.66, -0.18, -0.3) * CFrame.Angles(math.rad(-14), math.rad(-24), math.rad(-22))
		block(model, "Part", "PrismCoreB1", Vector3.new(0.46, 1.22, 0.46), skyBlue, prismB)
		block(model, "Part", "PrismCoreB2", Vector3.new(0.46, 1.22, 0.46), emeraldTeal, prismB * CFrame.Angles(0, math.rad(45), 0))
		gem(model, prismB * CFrame.new(0, 0.92, 0), 0.46, 0.74, auroraMint, skyBlue)
		gem(model, prismB * CFrame.new(0, -0.92, 0), 0.46, 0.74, emeraldTeal, deepEmerald)

		-- Three floating crystalline shards ascending in a spiral
		for i = 1, 3 do
			local a = (i - 1) * (math.pi * 2 / 3) + 0.55
			local r = 1.26 + (i - 1) * 0.24
			local y = -0.68 + (i - 1) * 0.72
			local shardCf = CFrame.new(math.cos(a) * r, y, math.sin(a) * r)
				* CFrame.Angles(math.rad(16), -a, math.rad(24 - i * 8))
			local topCol = if i == 2 then auroraMint else skyBlue
			local botCol = if i == 3 then deepEmerald else emeraldTeal
			gem(model, shardCf, 0.3 + i * 0.03, 0.76 + i * 0.1, topCol, botCol)
		end

		-- Two fine tilted aurora ribbon rings
		local ribbonTiltA = CFrame.Angles(math.rad(28), math.rad(14), math.rad(-22))
		for i = 1, 22 do
			local frac = (i - 1) / 22
			local a = frac * math.pi * 2
			local waveY = math.sin(a * 2) * 0.14
			local segCol = emeraldTeal:Lerp(skyBlue, 0.5 + 0.5 * math.sin(a))
			block(model, "Part", "AuroraRibbonA", Vector3.new(0.055, 0.18, 0.48), segCol,
				ribbonTiltA * CFrame.new(math.cos(a) * 1.76, waveY, math.sin(a) * 1.76) * CFrame.Angles(0, -a, math.rad(10)),
				Enum.Material.Neon, 0.16)
		end

		local ribbonTiltB = CFrame.Angles(math.rad(-36), math.rad(-22), math.rad(26))
		for i = 1, 24 do
			local frac = (i - 1) / 24
			local a = frac * math.pi * 2
			local waveY = math.cos(a * 2) * 0.12
			local segCol = skyBlue:Lerp(auroraMint, 0.5 + 0.5 * math.cos(a))
			block(model, "Part", "AuroraRibbonB", Vector3.new(0.05, 0.15, 0.5), segCol,
				ribbonTiltB * CFrame.new(math.cos(a) * 2.04, waveY, math.sin(a) * 2.04) * CFrame.Angles(0, -a, math.rad(-12)),
				Enum.Material.Neon, 0.22)
		end

		emitter(core, {
			Texture = TEX_SPARKLE,
			Color = ColorSequence.new(emeraldTeal, skyBlue),
			Rate = 10,
			Speed = NumberRange.new(0.5, 1.3),
			Size = NumberSequence.new(0.2, 0),
			Lifetime = NumberRange.new(1.4, 2.2),
		})
		light(core, emeraldTeal, 14, 1.5)
	end,

	-- Secret (Epic): faceted incandescent meteor core, 4 orbiting obsidian rock shards with golden edges & 1 tilted fiery ring
	SpireMeteorCore = function(model, core, star)
		local fieryAmber = star.AuraColor or Color3.fromRGB(255, 142, 62)
		local solarGold = star.SecondaryColor or Color3.fromRGB(255, 218, 108)
		local deepMagma = fieryAmber:Lerp(Color3.fromRGB(218, 66, 28), 0.45)
		local obsidianDark = Color3.fromRGB(30, 24, 42)
		local obsidianMid = Color3.fromRGB(48, 38, 64)

		-- Faceted incandescent golden-amber meteor core (double interlocked octahedron)
		ball(model, "MagmaHeart", 0.84, solarGold, O)
		gem(model, CFrame.Angles(math.rad(14), 0, math.rad(10)), 1.24, 1.48, solarGold, fieryAmber)
		gem(model, CFrame.Angles(math.rad(-18), math.rad(45), math.rad(-12)), 1.16, 1.36, fieryAmber, deepMagma)

		-- Four orbiting dark obsidian rock shards (SmoothPlastic) traced with glowing golden edges
		local shardOrbit = CFrame.Angles(math.rad(18), math.rad(10), math.rad(-16))
		for i = 0, 3 do
			local a = i * math.pi / 2 + 0.35
			local r = if i % 2 == 0 then 1.62 else 1.76
			local y = if i % 2 == 0 then 0.26 else -0.24
			local shardCf = shardOrbit
				* CFrame.new(math.cos(a) * r, y, math.sin(a) * r)
				* CFrame.Angles(math.rad(18 + i * 14), -a + math.rad(25), math.rad(-16 + i * 9))

			gem(model, shardCf, 0.52, 0.86, obsidianMid, obsidianDark, Enum.Material.SmoothPlastic)
			block(model, "WedgePart", "ObsidianSpur", Vector3.new(0.28, 0.42, 0.32), obsidianDark,
				shardCf * CFrame.new(0.14, -0.1, 0.06) * CFrame.Angles(math.rad(16), math.rad(35), math.rad(-20)),
				Enum.Material.SmoothPlastic)

			-- Glowing golden bevel & ridge edges along the obsidian shard
			block(model, "Part", "GoldEdgeBand", Vector3.new(0.55, 0.05, 0.55), solarGold, shardCf)
			block(model, "Part", "GoldEdgeRidge", Vector3.new(0.05, 0.68, 0.05), fieryAmber,
				shardCf * CFrame.new(0.18, 0.04, 0.18) * CFrame.Angles(math.rad(-16), 0, math.rad(16)))
			block(model, "Part", "GoldEdgeRidge", Vector3.new(0.05, 0.62, 0.05), solarGold,
				shardCf * CFrame.new(-0.18, -0.04, -0.18) * CFrame.Angles(math.rad(16), 0, math.rad(-16)))
		end

		-- One tilted fiery orbital ring with warm ember-to-gold modulation
		local fieryTilt = CFrame.Angles(math.rad(-32), math.rad(18), math.rad(24))
		for i = 1, 24 do
			local a = (i / 24) * math.pi * 2
			local col = if i % 2 == 0 then solarGold else fieryAmber
			block(model, "Part", "MeteorOrbit", Vector3.new(0.085, 0.085, 0.46), col,
				fieryTilt * CFrame.new(math.cos(a) * 2.02, 0, math.sin(a) * 2.02) * CFrame.Angles(0, -a, 0))
		end

		emitter(core, {
			Texture = TEX_STAR_POINT,
			Color = ColorSequence.new(solarGold, fieryAmber),
			Rate = 12,
			Speed = NumberRange.new(0.8, 1.9),
			Size = NumberSequence.new(0.2, 0),
			Lifetime = NumberRange.new(0.9, 1.5),
		})
		light(core, fieryAmber, 15, 1.6)
	end,

	-- Secret (Legendary): crimson faceted ruby heart, royal crown of 8 golden points, 2 crossed celestial rings & 4 satellite stars
	CrimsonZenith = function(model, core, star)
		local deepCrimson = star.AuraColor or Color3.fromRGB(220, 38, 82)
		local rubyDark = deepCrimson:Lerp(Color3.fromRGB(130, 14, 46), 0.45)
		local roseGold = star.SecondaryColor or Color3.fromRGB(255, 194, 162)
		local royalGold = roseGold:Lerp(SPIRIT_GOLD_BRIGHT, 0.5)

		-- Central faceted ruby/crystal heart
		gem(model, O, 1.08, 1.8, deepCrimson, rubyDark)
		gem(model, CFrame.Angles(0, math.rad(45), 0), 0.78, 1.32, roseGold, deepCrimson)
		gem(model, O, 1.24, 1.96, deepCrimson, roseGold, Enum.Material.Glass)
		for _, child in model:GetChildren() do
			if child:IsA("BasePart") and child.Material == Enum.Material.Glass and (child.Name == "GemTop" or child.Name == "GemBottom") then
				child.Transparency = 0.48
				child.Name = "RubyFacetGlass"
			end
		end

		-- Royal crown of 8 sculpted golden points around the upper zenith
		local crownTilt = CFrame.Angles(math.rad(12), 0, math.rad(-8))
		ring(model, crownTilt * CFrame.new(0, 0.34, 0), 1.14, 24, Vector3.new(0.11, 0.14, 0.34), royalGold, "ZenithCrownBand")
		for i = 1, 8 do
			local a = (i / 8) * math.pi * 2
			local isCardinal = (i % 2 == 0)
			local spikeH = if isCardinal then 0.94 else 0.62
			local spikeW = if isCardinal then 0.24 else 0.18
			local spikeBase = crownTilt
				* CFrame.Angles(0, -a, 0)
				* CFrame.new(1.14, 0.36, 0)
				* CFrame.Angles(0, 0, math.rad(if isCardinal then -14 else -10))

			-- Symmetric double-wedge spire so every point is razor-sharp from all 360 degrees
			for side = 0, 1 do
				block(model, "WedgePart", "ZenithSpike", Vector3.new(spikeW, spikeH, 0.15), if isCardinal then royalGold else roseGold,
					spikeBase * CFrame.Angles(0, side * math.pi, 0) * CFrame.new(0, spikeH * 0.5, -0.075))
			end
			if isCardinal then
				gem(model, spikeBase * CFrame.new(0, spikeH + 0.1, 0), 0.16, 0.24, deepCrimson, roseGold)
			end
		end

		-- Two crossed celestial rings (royal gold + deep crimson)
		ring(model, CFrame.Angles(math.rad(34), math.rad(14), math.rad(-18)), 2.1, 26, Vector3.new(0.085, 0.085, 0.42), royalGold, "ZenithGoldRing")
		ring(model, CFrame.Angles(math.rad(-40), math.rad(-26), math.rad(22)), 2.34, 28, Vector3.new(0.08, 0.08, 0.42), deepCrimson, "ZenithCrimsonRing")

		-- Four satellite stars orbiting the zenith
		for i = 1, 4 do
			local a = (i / 4) * math.pi * 2 + math.pi / 4
			local r = if i % 2 == 0 then 2.32 else 2.08
			local y = if i % 2 == 0 then 0.68 else -0.62
			local satCf = CFrame.new(math.cos(a) * r, y, math.sin(a) * r)
			local satTop = if i % 2 == 0 then royalGold else roseGold
			local satBot = if i % 2 == 0 then deepCrimson else royalGold
			gem(model, satCf, 0.24, 0.46, satTop, satBot)
			gem(model, satCf * CFrame.Angles(0, 0, math.rad(90)), 0.18, 0.38, satTop, satBot)
		end

		emitter(core, {
			Texture = TEX_FOUR_POINT,
			Color = ColorSequence.new(deepCrimson, roseGold),
			Rate = 12,
			Speed = NumberRange.new(0.7, 1.8),
			Size = NumberSequence.new(0.22, 0),
			Lifetime = NumberRange.new(1.1, 1.8),
		})
		light(core, deepCrimson, 18, 1.8)
	end,
}

-- Generic fallback for unknown ids.
local function genericStar(model: Model, core: Part, star: any)
	ball(model, "Orb", 1.2, star.AuraColor, O)
	emitter(core, { Color = ColorSequence.new(star.SecondaryColor or star.AuraColor) })
	light(core, star.AuraColor, 10, 1)
end

-- ============================================================================
-- 2. Mutations
-- ============================================================================

local MUTATION_BUILDERS: { [string]: (model: Model, core: Part, mutation: any) -> () } = {
	-- Silver halo + falling moon dust
	Lunar = function(model, core, mutation)
		ring(model, CFrame.Angles(math.rad(70), 0, math.rad(15)), 2.0, 22, Vector3.new(0.1, 0.1, 0.42), mutation.Color, "LunarHalo")
		emitter(core, {
			Name = "MoonDust",
			Color = ColorSequence.new(mutation.Color, Color3.new(1, 1, 1)),
			Rate = 8,
			Acceleration = Vector3.new(0, -0.8, 0),
			Size = NumberSequence.new(0.14, 0),
			Lifetime = NumberRange.new(1.5, 2.5),
		})
	end,

	-- Two crossed rune rings with floating glyph tiles
	Astral = function(model, core, mutation)
		ring(model, CFrame.Angles(math.rad(90), 0, 0), 2.3, 8, Vector3.new(0.45, 0.05, 0.45), mutation.Color, "Rune")
		ring(model, CFrame.Angles(0, 0, math.rad(90)), 2.0, 8, Vector3.new(0.4, 0.05, 0.4), mutation.Color, "Rune")
		ring(model, CFrame.identity, 2.6, 30, Vector3.new(0.06, 0.06, 0.4), mutation.Color, "RuneTrack")
		emitter(core, {
			Name = "Glyphs",
			Color = ColorSequence.new(mutation.Color),
			Rate = 6,
			Size = NumberSequence.new(0.3, 0),
			Rotation = NumberRange.new(0, 360),
			RotSpeed = NumberRange.new(-120, 120),
		})
	end,

	-- Rainbow sparkles inside a reflective prism shell
	Prismatic = function(model, core, mutation)
		gem(model, CFrame.identity, 3.0, 3.6, mutation.Color, Color3.fromRGB(255, 180, 240), Enum.Material.Glass)
		for _, d in model:GetChildren() do
			if d:IsA("BasePart") and (d.Name == "GemTop" or d.Name == "GemBottom") and d.Material == Enum.Material.Glass then
				d.Transparency = 0.75
				d.Reflectance = 0.3
				d.Name = "Prism"
			end
		end
		emitter(core, {
			Name = "Rainbow",
			Color = ColorSequence.new({
				ColorSequenceKeypoint.new(0, Color3.fromRGB(255, 120, 140)),
				ColorSequenceKeypoint.new(0.25, Color3.fromRGB(255, 220, 120)),
				ColorSequenceKeypoint.new(0.5, Color3.fromRGB(130, 255, 170)),
				ColorSequenceKeypoint.new(0.75, Color3.fromRGB(120, 190, 255)),
				ColorSequenceKeypoint.new(1, Color3.fromRGB(200, 140, 255)),
			}),
			Rate = 14,
			Size = NumberSequence.new(0.22, 0),
			Speed = NumberRange.new(1, 2.5),
		})
	end,

	-- Bigger, crowned with golden light rays
	Celestial = function(model, core, mutation)
		for i = 0, 5 do
			local a = i * math.pi / 3
			local a0 = make("Attachment", { Name = "RayStart", Parent = core })
			local a1 = make("Attachment", {
				Name = "RayEnd",
				Position = Vector3.new(math.cos(a) * 4.5, math.sin(a) * 4.5, 0),
				Parent = core,
			})
			make("Beam", {
				Name = "CelestialRay",
				Attachment0 = a0,
				Attachment1 = a1,
				Color = ColorSequence.new(mutation.Color, Color3.new(1, 1, 1)),
				Transparency = NumberSequence.new(0.3, 1),
				LightEmission = 1,
				LightInfluence = 0,
				Width0 = 0.7,
				Width1 = 0.05,
				FaceCamera = true,
				Parent = core,
			})
		end
		emitter(core, {
			Name = "Blessing",
			Color = ColorSequence.new(mutation.Color, Color3.new(1, 1, 1)),
			Rate = 18,
			Size = NumberSequence.new(0.3, 0),
			Speed = NumberRange.new(2, 4),
		})
		light(core, mutation.Color, 18, 1.5)
		model:SetAttribute("ScaleBoost", 1.25)
	end,
}

function AssetModels.ApplyMutation(model: Model, mutationId: string)
	local mutation = Config.MutationsById[mutationId]
	local builder = MUTATION_BUILDERS[mutationId]
	local core = model.PrimaryPart
	if not mutation or not builder or not core then
		return
	end
	-- Build at the model's current pivot.
	local pivot = model:GetPivot()
	model:PivotTo(CFrame.identity)
	builder(model, core :: Part, mutation)
	model:SetAttribute("MutationId", mutationId)
	local boost = model:GetAttribute("ScaleBoost")
	if type(boost) == "number" then
		model:ScaleTo(model:GetScale() * boost)
	end
	model:PivotTo(pivot)
end

-- ============================================================================
-- Public: stars
-- ============================================================================

export type StarOptions = {
	anchored: boolean?, -- default true
	scale: number?,
	mutationId: string?,
	cframe: CFrame?,
	parent: Instance?,
}

function AssetModels.BuildStar(starId: string, options: StarOptions?): Model
	local opts = options or {}
	local star = Config.StarsById[starId]
	local model, core = newModel("Star_" .. starId)
	model:SetAttribute("StarId", starId)
	if star then
		local builder = STAR_BUILDERS[starId] or genericStar
		builder(model, core, star)
		local rarity = Config.RaritiesById[star.Rarity]
		if rarity then
			model:SetAttribute("Rarity", rarity.Id)
		end
	end
	if opts.mutationId then
		AssetModels.ApplyMutation(model, opts.mutationId)
	end
	if opts.scale and opts.scale ~= 1 then
		model:ScaleTo(model:GetScale() * opts.scale)
	end
	if opts.anchored == false then
		weldToCore(model)
	end
	if opts.cframe then
		model:PivotTo(opts.cframe)
	end
	if opts.parent then
		model.Parent = opts.parent
	end
	return model
end

-- ============================================================================
-- 3. Character aura
-- ============================================================================

export type AuraHandle = {
	Update: (t: number) -> (),
	Destroy: () -> (),
}

local AURA_TAG = "AstreiaAuraFX"

-- Star-specific signature effect at the feet / around the body.
local function signature(starId: string, root: BasePart, star: any, tier: number, list: { Instance })
	local feet = make("Attachment", { Name = "AuraFeet", Position = Vector3.new(0, -2.9, 0), Parent = root })
	feet:SetAttribute(AURA_TAG, true)
	table.insert(list, feet)
	local colors = ColorSequence.new(star.AuraColor, star.SecondaryColor)

	if starId == "SolsticeFlame" then
		emitter(feet, {
			Name = "FlameRing",
			Color = ColorSequence.new(star.SecondaryColor, star.AuraColor),
			Rate = 30,
			EmissionDirection = Enum.NormalId.Top,
			SpreadAngle = Vector2.new(60, 60),
			Speed = NumberRange.new(1, 2.5),
			Lifetime = NumberRange.new(0.4, 0.8),
			Size = NumberSequence.new(0.5, 0),
		})
	elseif starId == "VesperaTear" or starId == "TwilightMote" then
		emitter(feet, {
			Name = "Dew",
			Color = colors,
			Rate = 10,
			EmissionDirection = Enum.NormalId.Top,
			Speed = NumberRange.new(2, 3),
			Acceleration = Vector3.new(0, -5, 0),
			Size = NumberSequence.new(0.18, 0),
			SpreadAngle = Vector2.new(35, 35),
		})
	elseif starId == "NebulaVeil" or starId == "NimbusWhisper" then
		emitter(feet, {
			Name = "Mist",
			Color = colors,
			Rate = 6,
			Size = NumberSequence.new(1.5, 3),
			Transparency = NumberSequence.new(0.8, 1),
			Speed = NumberRange.new(0.3, 0.8),
			Lifetime = NumberRange.new(2, 3),
		})
	elseif starId == "EclipseCrown" or starId == "AstralSovereign" then
		local head = make("Attachment", { Name = "AuraCrown", Position = Vector3.new(0, 3.1, 0), Parent = root })
		head:SetAttribute(AURA_TAG, true)
		table.insert(list, head)
		emitter(head, {
			Name = "Crown",
			Color = ColorSequence.new(star.SecondaryColor),
			Rate = 14,
			Speed = NumberRange.new(0.2, 0.6),
			SpreadAngle = Vector2.new(5, 180),
			Size = NumberSequence.new(0.22, 0),
			Lifetime = NumberRange.new(0.6, 1),
		})
	elseif starId == "AstreiaHeart" then
		emitter(feet, {
			Name = "Bloom",
			Color = colors,
			Rate = 2,
			Speed = NumberRange.new(0),
			Size = NumberSequence.new(1, 8),
			Transparency = NumberSequence.new(0.6, 1),
			Lifetime = NumberRange.new(1.2),
			LockedToPart = true,
			Orientation = Enum.ParticleOrientation.VelocityPerpendicular,
		})
	elseif starId == "BorealShard" then
		emitter(feet, {
			Name = "AuroraSteps",
			Color = colors,
			Rate = 12,
			EmissionDirection = Enum.NormalId.Top,
			Speed = NumberRange.new(3, 5),
			SpreadAngle = Vector2.new(8, 8),
			Size = NumberSequence.new(0.35, 0),
			Lifetime = NumberRange.new(0.6, 1),
		})
	else
		emitter(feet, { Name = "Sparks", Color = colors, Rate = 4 + tier * 2, Size = NumberSequence.new(0.2, 0) })
	end
end

function AssetModels.AttachAura(character: Model, starId: string): AuraHandle?
	local star = Config.StarsById[starId]
	local root = character:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not star or not root then
		return nil
	end
	AssetModels.DetachAura(character)
	local rarity = Config.RaritiesById[star.Rarity]
	local tier = if rarity then rarity.AuraTier else 1
	local created: { Instance } = {}
	local colors = ColorSequence.new(star.AuraColor, star.SecondaryColor)

	local body = make("Attachment", { Name = "AuraBody", Parent = root })
	body:SetAttribute(AURA_TAG, true)
	table.insert(created, body)
	emitter(body, {
		Name = "Motes",
		Color = colors,
		Rate = 5 + tier * 5,
		Lifetime = NumberRange.new(1.2, 2.2),
		Speed = NumberRange.new(0.4, 1.2),
		Acceleration = Vector3.new(0, 1.6, 0),
		Drag = 1.5,
		Size = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0),
			NumberSequenceKeypoint.new(0.25, 0.18 + tier * 0.03),
			NumberSequenceKeypoint.new(1, 0),
		}),
	})
	make("PointLight", {
		Name = "AuraLight",
		Color = star.AuraColor,
		Brightness = 0.5 + tier * 0.3,
		Range = 6 + tier * 2,
		Shadows = false,
		Parent = body,
	})
	signature(starId, root, star, tier, created)

	-- Orbiting wisps with trails (tier 3+)
	type Orbiter = { a0: Attachment, a1: Attachment, phase: number }
	local orbiters: { Orbiter } = {}
	if tier >= 3 then
		local count = if tier >= 5 then 3 else 2
		for i = 1, count do
			local a0 = make("Attachment", { Name = "Wisp" .. i, Parent = root })
			local a1 = make("Attachment", { Name = "WispTail" .. i, Parent = root })
			a0:SetAttribute(AURA_TAG, true)
			a1:SetAttribute(AURA_TAG, true)
			table.insert(created, a0)
			table.insert(created, a1)
			emitter(a0, { Name = "Wisp", Color = colors, Rate = 30, Speed = NumberRange.new(0), Lifetime = NumberRange.new(0.3, 0.5), Size = NumberSequence.new(0.35, 0) })
			if tier >= 4 then
				make("Trail", {
					Attachment0 = a0,
					Attachment1 = a1,
					Color = colors,
					LightEmission = 1,
					LightInfluence = 0,
					Lifetime = 0.35,
					Transparency = NumberSequence.new(0.2, 1),
					WidthScale = NumberSequence.new(1, 0),
					FaceCamera = true,
					Parent = a0,
				})
			end
			table.insert(orbiters, { a0 = a0, a1 = a1, phase = (i - 1) / count * math.pi * 2 })
		end
	end

	local radius = 2.4 + tier * 0.1
	local speed = 1.6 + tier * 0.15
	local handle: AuraHandle = {
		Update = function(t: number)
			for i, o in orbiters do
				local angle = t * speed + o.phase
				local pos = Vector3.new(math.cos(angle) * radius, math.sin(t * 2 + i) * 0.6, math.sin(angle) * radius)
				o.a0.Position = pos
				o.a1.Position = pos + Vector3.new(0, 0.25, 0)
			end
		end,
		Destroy = function()
			for _, instance in created do
				instance:Destroy()
			end
			table.clear(created)
		end,
	}
	return handle
end

function AssetModels.DetachAura(character: Model)
	local root = character:FindFirstChild("HumanoidRootPart")
	if not root then
		return
	end
	for _, child in root:GetChildren() do
		if child:GetAttribute(AURA_TAG) then
			child:Destroy()
		end
	end
end

-- ============================================================================
-- 4. Companion spirit ("Esprit Celeste & Constellations")
-- ============================================================================

export type Companion = {
	Model: Model,
	Update: (rootCFrame: CFrame, dt: number, t: number, lowDetail: boolean?) -> (),
	React: (kind: string) -> (),
	SetColors: (main: Color3, accent: Color3) -> (),
	-- Only the sculpted Lumi has quality tiers ("high", "medium", "low").
	SetQuality: ((quality: string) -> ())?,
	Destroy: () -> (),
}

export type CelestialSpiritFX = {
	Update: (t: number, lowDetail: boolean?) -> (),
	SetColors: (main: Color3, accent: Color3) -> (),
	Burst: (count: number?) -> (),
	SetEffectsEnabled: (enabled: boolean) -> (),
}

-- Sculpted Lumi (src/world/LumiSpirit.luau), resolved lazily: nil if the module is missing.
local lumiSpirit: any = nil
local lumiResolved = false
local function sculptedLumi(): any
	if not lumiResolved then
		lumiResolved = true
		local module = script.Parent and script.Parent:FindFirstChild("LumiSpirit")
		if module and module:IsA("ModuleScript") then
			local ok, result = pcall(require, module)
			if ok then
				lumiSpirit = result
			else
				warn("[ASTREIA.AssetModels] LumiSpirit n'a pas pu être chargé : " .. tostring(result))
			end
		end
	end
	return lumiSpirit
end

-- Blender "Lumi" (assets/blender/companion_spirit.py), ~1.7 studs tall, face
-- toward -Z like the procedural one; scaled to the procedural on-screen size.
local COMPANION_MESH = "AstreiaCompanion"
local COMPANION_MESH_SCALE = 2.4

-- Celestial spirit & cosmic gradient color helpers
local function crystalTint(c: Color3): Color3
	return c:Lerp(SPIRIT_TEAL, 0.55)
end

local function innerGlowTint(c: Color3): Color3
	return c:Lerp(SPIRIT_INNER_WHITE, 0.72)
end

local function headGlowTint(c: Color3): Color3
	return c:Lerp(SPIRIT_HEAD_WHITE, 0.80)
end

local function earBaseTint(c: Color3): Color3
	return c:Lerp(SPIRIT_DEEP_TEAL, 0.55)
end

local function earMidTint(c: Color3): Color3
	return c:Lerp(SPIRIT_TURQUOISE, 0.55)
end

local function earTipTint(accent: Color3): Color3
	return accent:Lerp(Color3.fromRGB(255, 240, 194), 0.65)
end

local function bellyTint(c: Color3): Color3
	return c:Lerp(Color3.fromRGB(28, 72, 108), 0.68)
end

local function goldTint(accent: Color3): Color3
	return SPIRIT_GOLD:Lerp(accent, 0.22)
end

local function spiritLight(main: Color3, accent: Color3): Color3
	return main:Lerp(SPIRIT_TURQUOISE, 0.4):Lerp(accent, 0.22)
end

local function isBubblePart(part: BasePart): boolean
	if part.Material == Enum.Material.ForceField then
		return true
	end
	local lower = string.lower(part.Name)
	local matchesName = string.find(lower, "aura", 1, true) ~= nil
		or string.find(lower, "bubble", 1, true) ~= nil
		or string.find(lower, "shell", 1, true) ~= nil
	if matchesName and part.Transparency >= 0.4 then
		return true
	end
	return false
end

local function tagPart(part: BasePart, role: string, earSide: number?): BasePart
	part:SetAttribute("CelestialRole", role)
	if earSide ~= nil then
		part:SetAttribute("EarSide", earSide)
	end
	return part
end

-- Sculpted 3D 4-point star (crossed tapered blades + bright core pip).
local function buildFourPointStar3D(
	parent: Instance,
	name: string,
	centerCf: CFrame,
	scale: number,
	bladeColor: Color3,
	material: Enum.Material,
	role: string,
	earSide: number?
)
	local vBlade = ball(parent, name, Vector3.new(scale * 0.2, scale * 1.0, scale * 0.12), bladeColor, centerCf, material, 0.04)
	local hBlade = ball(parent, name, Vector3.new(scale * 0.88, scale * 0.2, scale * 0.12), bladeColor, centerCf, material, 0.04)
	local pip = ball(parent, name, scale * 0.22, SPIRIT_STAR_WHITE, centerCf * CFrame.new(0, 0, -scale * 0.03), Enum.Material.Neon, 0)
	if material == Enum.Material.Metal then
		vBlade.Reflectance = 0.28
		hBlade.Reflectance = 0.28
	end
	tagPart(vBlade, role, earSide)
	tagPart(hBlade, role, earSide)
	tagPart(pip, "ConstellationAccent", earSide)
end

-- Sculpted 3D golden crescent moon (5 tapered arc segments + tiny inner star pip).
local function buildCrescent3D(
	parent: Instance,
	name: string,
	centerCf: CFrame,
	radius: number,
	thickness: number,
	goldColor: Color3,
	role: string,
	earSide: number?
)
	local segments = 5
	for i = 1, segments do
		local u = (i - 1) / (segments - 1) -- 0..1
		local angle = math.rad(-102 + u * 204)
		local taper = 0.34 + 0.66 * math.sin(u * math.pi)
		local segThick = thickness * taper
		local segLen = radius * 0.62 * (0.55 + 0.45 * taper)
		local segCf = centerCf
			* CFrame.new(math.cos(angle) * radius, math.sin(angle) * radius, 0)
			* CFrame.Angles(0, 0, angle)
		local seg = ball(parent, name, Vector3.new(segThick, segLen, segThick * 0.85), goldColor, segCf, Enum.Material.Metal, 0)
		seg.Reflectance = 0.28
		tagPart(seg, role, earSide)
	end
	local starPip = ball(parent, name .. "Pip", thickness * 0.65, SPIRIT_STAR_WHITE, centerCf * CFrame.new(-radius * 0.22, 0, -thickness * 0.2), Enum.Material.Neon, 0)
	tagPart(starPip, "ConstellationAccent", earSide)
end

-- Delicate 3D golden metal ring around an ear or crown (supports elliptical ear cross-sections).
local function buildGoldRing3D(
	parent: Instance,
	name: string,
	centerCf: CFrame,
	radiusX: number,
	tubeThickness: number,
	goldColor: Color3,
	role: string,
	earSide: number?,
	radiusZ: number?
)
	local rz = radiusZ or radiusX
	local count = 10
	for i = 1, count do
		local a0 = ((i - 1) / count) * math.pi * 2
		local a1 = (i / count) * math.pi * 2
		local p0 = Vector3.new(math.cos(a0) * radiusX, 0, math.sin(a0) * rz)
		local p1 = Vector3.new(math.cos(a1) * radiusX, 0, math.sin(a1) * rz)
		local mid = (p0 + p1) * 0.5
		local segLen = (p1 - p0).Magnitude + tubeThickness * 0.45
		local cf = centerCf * CFrame.lookAt(mid, p1)
		local seg = block(parent, "Part", name, Vector3.new(tubeThickness, tubeThickness, segLen), goldColor, cf, Enum.Material.Metal, 0)
		seg.Reflectance = 0.28
		tagPart(seg, role, earSide)
	end
end

-- Crisp luminous surface constellation node (Attachment + BillboardGui star icon).
local function makeSurfaceStarNode(
	parent: Instance,
	name: string,
	pos: Vector3,
	sizeScale: number,
	texture: string,
	color: Color3
): Attachment
	local att = make("Attachment", {
		Name = name,
		Position = pos,
		Parent = parent,
	}) :: Attachment
	att:SetAttribute("BodyConstellationFX", true)

	local bb = make("BillboardGui", {
		Name = name .. "Icon",
		Adornee = att,
		Size = UDim2.fromScale(sizeScale, sizeScale),
		LightInfluence = 0,
		AlwaysOnTop = false,
		MaxDistance = 120,
		Parent = att,
	}) :: BillboardGui
	bb:SetAttribute("BodyConstellationFX", true)

	make("ImageLabel", {
		Name = "Star",
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
		Image = texture,
		ImageColor3 = color,
		Parent = bb,
	})
	return att
end

-- Ultra-thin glowing Beam connecting two surface constellation attachments.
local function makeSurfaceConstellationBeam(
	parent: Instance,
	name: string,
	att0: Attachment,
	att1: Attachment,
	width: number,
	transparency: number,
	colorSeq: ColorSequence,
	curve0: number?,
	curve1: number?
): Beam
	local beam = make("Beam", {
		Name = name,
		Attachment0 = att0,
		Attachment1 = att1,
		Width0 = width,
		Width1 = width,
		CurveSize0 = curve0 or 0,
		CurveSize1 = curve1 or 0,
		Segments = if curve0 or curve1 then 12 else 4,
		Transparency = NumberSequence.new(transparency),
		Color = colorSeq,
		LightEmission = 1,
		LightInfluence = 0,
		FaceCamera = true,
		Parent = parent,
	}) :: Beam
	beam:SetAttribute("BodyConstellationFX", true)
	return beam
end

-- Measures non-Core BasePart bounds in the Core's local space.
local function computeLocalBodyBounds(model: Model, core: BasePart): (Vector3, Vector3)
	local minV = Vector3.new(math.huge, math.huge, math.huge)
	local maxV = Vector3.new(-math.huge, -math.huge, -math.huge)
	local count = 0
	local coreInv = core.CFrame:Inverse()
	for _, d in model:GetDescendants() do
		if d:IsA("BasePart") and d ~= core and d.Transparency < 0.98 then
			local localPos = coreInv:PointToObjectSpace(d.Position)
			local half = d.Size * 0.5
			minV = Vector3.new(
				math.min(minV.X, localPos.X - half.X),
				math.min(minV.Y, localPos.Y - half.Y),
				math.min(minV.Z, localPos.Z - half.Z)
			)
			maxV = Vector3.new(
				math.max(maxV.X, localPos.X + half.X),
				math.max(maxV.Y, localPos.Y + half.Y),
				math.max(maxV.Z, localPos.Z + half.Z)
			)
			count += 1
		end
	end
	if count == 0 then
		return Vector3.new(0, 0.25, 0), Vector3.new(2.4, 4.6, 2.1)
	end
	local size = maxV - minV
	if not isValidExtentsSize(size) then
		return Vector3.new(0, 0.25, 0), Vector3.new(2.4, 4.6, 2.1)
	end
	return (minV + maxV) * 0.5, size
end

-- Applies the full "Esprit Celeste & Constellations" aesthetic:
-- translucent SmoothPlastic silhouette (never Glass, so inner Neon cores,
-- constellations, particles & beams stay 100% visible), Fresnel Highlight rim,
-- 3 closed elliptical orbital Beam rings, 10 living orbiting luminous stars,
-- 3 layered stardust ParticleEmitters (foot swirl, body star aura & in-ear
-- sparkles), ribbon motion trail & soft internal PointLight.
function AssetModels.ApplyCelestialSpirit(
	model: Model,
	core: BasePart,
	mainColor: Color3,
	accentColor: Color3,
	isImported: boolean
): CelestialSpiritFX
	-- 1. Purge any soap-bubble spheres, ForceField shells, or legacy FX/lights.
	for _, d in model:GetDescendants() do
		if d:IsA("BasePart") and d ~= core and isBubblePart(d) then
			d:Destroy()
		elseif d:IsA("PointLight") then
			d:Destroy()
		elseif d:IsA("Highlight") and d.Name == "CelestialHighlight" then
			d:Destroy()
		elseif d:IsA("Trail") and (d.Name == "Tail" or d.Name == "CelestialTrail") then
			d:Destroy()
		elseif d:IsA("ParticleEmitter") and (d.Name == "Sparkle" or d.Name == "EarTipSparkle") then
			d:Destroy()
		elseif d:GetAttribute("CelestialSpiritFX") == true then
			d:Destroy()
		end
	end

	local localCenter, boxSize = computeLocalBodyBounds(model, core)
	local bodyCenter = if isImported then localCenter else Vector3.new(0, 0.25, 0)
	local feetPos = if isImported
		then Vector3.new(localCenter.X, localCenter.Y - boxSize.Y * 0.46, localCenter.Z)
		else Vector3.new(0, -1.35, 0)
	local orbitRadius = math.clamp(math.max(boxSize.X, boxSize.Z) * 0.80, 1.75, 2.45)

	local crystalParts: { BasePart } = {}
	local innerGlowParts: { BasePart } = {}
	local headGlowParts: { BasePart } = {}
	local earBaseParts: { BasePart } = {}
	local earMidParts: { BasePart } = {}
	local earTipParts: { BasePart } = {}
	local bellyParts: { BasePart } = {}
	local goldMetalParts: { BasePart } = {}
	local starEmitters: { ParticleEmitter } = {}
	local constellationBeams: { Beam } = {}
	local bodyConstellationBeams: { Beam } = {}
	local starBillboards: { BillboardGui } = {}
	local ringBeams: { { beam: Beam, isGold: boolean } } = {}
	local orbitLabels: { { label: ImageLabel, palette: string } } = {}

	-- 2. Classify & restyle existing parts into luminous translucent SmoothPlastic.
	local largestCrystalPart: BasePart? = nil
	local largestCrystalVol = 0

	for _, d in model:GetDescendants() do
		if d:IsA("Beam") and d:GetAttribute("BodyConstellationFX") == true then
			table.insert(bodyConstellationBeams, d)
		elseif d:IsA("BillboardGui") and d:GetAttribute("BodyConstellationFX") == true then
			table.insert(starBillboards, d)
		elseif d:IsA("ParticleEmitter") and d.Name == "EarSparkle" then
			table.insert(starEmitters, d)
		elseif d:IsA("BasePart") and d ~= core then
			local roleAttr = d:GetAttribute("CelestialRole")
			if type(roleAttr) == "string" then
				if roleAttr == "Crystal" then
					table.insert(crystalParts, d)
				elseif roleAttr == "InnerGlow" then
					table.insert(innerGlowParts, d)
				elseif roleAttr == "HeadGlow" then
					table.insert(headGlowParts, d)
				elseif roleAttr == "EarBase" then
					table.insert(earBaseParts, d)
				elseif roleAttr == "EarMid" then
					table.insert(earMidParts, d)
				elseif roleAttr == "EarTip" then
					table.insert(earTipParts, d)
				elseif roleAttr == "Belly" then
					table.insert(bellyParts, d)
				elseif roleAttr == "GoldOrnament" then
					table.insert(goldMetalParts, d)
				end
			else
				local prefix = string.match(d.Name, "^(%a+)_") or d.Name
				if prefix == "Eyes" or prefix == "Eye" then
					d.Material = Enum.Material.Neon
					d.Color = SPIRIT_EYE_GLOW
					d.Transparency = 0.04
					tagPart(d, "Eye")
				elseif prefix == "Shine" or prefix == "EyeShine" or prefix == "Nose" then
					d.Material = Enum.Material.Neon
					d.Color = Color3.fromRGB(240, 252, 255)
					d.Transparency = 0
					tagPart(d, "ConstellationAccent")
				elseif prefix == "Blush" or prefix == "Cheek" then
					d.Material = Enum.Material.Neon
					d.Color = SPIRIT_CHEEK_GLOW
					d.Transparency = 0.25
					tagPart(d, "Cheek")
				elseif prefix == "Bud" then
					d.Material = Enum.Material.Neon
					d.Transparency = 0.32
					tagPart(d, "EarTip")
					table.insert(earTipParts, d)
				elseif prefix == "Ears" or prefix == "Ear" then
					d.Material = Enum.Material.SmoothPlastic
					d.Transparency = 0.28
					d.Reflectance = 0
					tagPart(d, "EarBase")
					table.insert(earBaseParts, d)
				elseif prefix == "Belly" then
					d.Material = Enum.Material.SmoothPlastic
					d.Transparency = 0.45
					d.Reflectance = 0
					tagPart(d, "Belly")
					table.insert(bellyParts, d)
				else
					d.Material = Enum.Material.SmoothPlastic
					d.Transparency = 0.26
					d.Reflectance = 0
					tagPart(d, "Crystal")
					table.insert(crystalParts, d)
				end
			end

			if d:GetAttribute("CelestialRole") == "Crystal" then
				local vol = d.Size.X * d.Size.Y * d.Size.Z
				if vol > largestCrystalVol then
					largestCrystalVol = vol
					largestCrystalPart = d
				end
			end
		end
	end

	-- 2b. Luminous Fresnel Highlight rim around the whole silhouette (zero bubble!)
	local celestialHighlight = make("Highlight", {
		Name = "CelestialHighlight",
		Adornee = model,
		DepthMode = Enum.HighlightDepthMode.Occluded,
		FillColor = mainColor:Lerp(SPIRIT_HIGHLIGHT_FILL, 0.55),
		FillTransparency = 0.66,
		OutlineColor = SPIRIT_HIGHLIGHT_OUTLINE,
		OutlineTransparency = 0.16,
		Enabled = true,
		Parent = model,
	}) :: Highlight
	celestialHighlight:SetAttribute("CelestialSpiritFX", true)

	-- 3. Internal ethereal luminous core fallback for imported meshes.
	if #innerGlowParts == 0 then
		local glowSize = Vector3.new(
			math.clamp(boxSize.X * 0.52, 0.65, 1.55),
			math.clamp(boxSize.Y * 0.45, 0.75, 1.85),
			math.clamp(boxSize.Z * 0.52, 0.65, 1.38)
		)
		local bodyGlow = ball(
			model,
			"BodyGlow",
			glowSize,
			innerGlowTint(mainColor),
			core.CFrame * CFrame.new(bodyCenter),
			Enum.Material.Neon,
			0.62
		)
		tagPart(bodyGlow, "InnerGlow")
		table.insert(innerGlowParts, bodyGlow)
	end

	-- 4. Imported-mesh constellation accents, in-ear sparkles & 3D gold ornaments.
	local currentGold = goldTint(accentColor)
	if isImported then
		if largestCrystalPart then
			local frontSigil = make("Decal", {
				Name = "BellyConstellationFront",
				Texture = TEX_SIGIL_STAR,
				Face = Enum.NormalId.Front,
				Color3 = SPIRIT_STAR_WHITE,
				Transparency = 0.22,
				Parent = largestCrystalPart,
			})
			frontSigil:SetAttribute("CelestialSpiritFX", true)

			local backSigil = make("Decal", {
				Name = "BellyConstellationBack",
				Texture = TEX_SIGIL_STAR,
				Face = Enum.NormalId.Back,
				Color3 = SPIRIT_STAR_WHITE,
				Transparency = 0.4,
				Parent = largestCrystalPart,
			})
			backSigil:SetAttribute("CelestialSpiritFX", true)
		end

		-- Sparkle stardust inside imported ears (or summit attachments if none)
		if #earBaseParts > 0 then
			for _, earPart in earBaseParts do
				local earEmit = emitter(earPart, {
					Name = "EarSparkle",
					Texture = TEX_SPARKLE,
					Color = ColorSequence.new(SPIRIT_GOLD_BRIGHT, SPIRIT_STAR_WHITE),
					LockedToPart = true,
					Rate = 18,
					Size = NumberSequence.new({
						NumberSequenceKeypoint.new(0, 0),
						NumberSequenceKeypoint.new(0.45, 0.09),
						NumberSequenceKeypoint.new(1, 0),
					}),
					Lifetime = NumberRange.new(0.7, 1.3),
					Speed = NumberRange.new(0.05, 0.15),
					SpreadAngle = Vector2.new(180, 180),
					LightEmission = 1,
					LightInfluence = 0,
					Transparency = NumberSequence.new({
						NumberSequenceKeypoint.new(0, 0.2),
						NumberSequenceKeypoint.new(0.5, 0.05),
						NumberSequenceKeypoint.new(1, 1),
					}),
				})
				earEmit:SetAttribute("CelestialSpiritFX", true)
				table.insert(starEmitters, earEmit)
			end
		else
			for side = -1, 1, 2 do
				local tipAtt = make("Attachment", {
					Name = if side > 0 then "SummitSparkleR" else "SummitSparkleL",
					Position = localCenter + Vector3.new(side * boxSize.X * 0.22, boxSize.Y * 0.36, 0),
					Parent = core,
				})
				tipAtt:SetAttribute("CelestialSpiritFX", true)
				local tipEmit = emitter(tipAtt, {
					Name = "EarSparkle",
					Texture = TEX_SPARKLE,
					Color = ColorSequence.new(SPIRIT_GOLD_BRIGHT, SPIRIT_STAR_WHITE),
					LockedToPart = true,
					Rate = 16,
					Size = NumberSequence.new({
						NumberSequenceKeypoint.new(0, 0),
						NumberSequenceKeypoint.new(0.45, 0.09),
						NumberSequenceKeypoint.new(1, 0),
					}),
					Lifetime = NumberRange.new(0.7, 1.3),
					Speed = NumberRange.new(0.05, 0.15),
					LightEmission = 1,
					LightInfluence = 0,
				})
				table.insert(starEmitters, tipEmit)
			end
		end

		local ornamentScale = math.clamp(boxSize.Y / 3.8, 0.65, 1.3)
		local crownCrescentCf = core.CFrame
			* CFrame.new(localCenter + Vector3.new(-boxSize.X * 0.30, boxSize.Y * 0.22, -boxSize.Z * 0.30))
			* CFrame.Angles(math.rad(-10), math.rad(-26), math.rad(20))
		buildCrescent3D(model, "TempleCrescent", crownCrescentCf, 0.2 * ornamentScale, 0.062 * ornamentScale, currentGold, "GoldOrnament")

		local crownStarCf = core.CFrame
			* CFrame.new(localCenter + Vector3.new(boxSize.X * 0.26, boxSize.Y * 0.28, -boxSize.Z * 0.24))
			* CFrame.Angles(math.rad(-12), math.rad(22), math.rad(-16))
		buildFourPointStar3D(model, "CrownStar", crownStarCf, 0.32 * ornamentScale, currentGold, Enum.Material.Metal, "GoldOrnament")

		local foreheadStarCf = core.CFrame
			* CFrame.new(localCenter + Vector3.new(0, boxSize.Y * 0.20, -boxSize.Z * 0.44))
		buildFourPointStar3D(model, "ForeheadStar", foreheadStarCf, 0.22 * ornamentScale, SPIRIT_STAR_WHITE, Enum.Material.Neon, "ConstellationAccent")

		for _, d in model:GetDescendants() do
			if d:IsA("BasePart") and d:GetAttribute("CelestialRole") == "GoldOrnament" then
				table.insert(goldMetalParts, d)
			end
		end
	end

	-- Ensure every part in the companion stays non-colliding, non-queryable and shadowless.
	AssetModels.ApplyDecorPerf(model)

	-- 5. Three Closed Elliptical Orbital Rings in Beam (2 gold + 1 turquoise)
	-- Each closed ellipse uses 4 Attachments at 0/90/180/270 deg with exact cubic
	-- Bezier control lengths (KAPPA = 0.55228475) for buttery-smooth unbroken rings.
	local KAPPA = 0.55228475
	type OrbitalRing = {
		atts: { Attachment },
		rx: number,
		rz: number,
		center: Vector3,
		tilt: CFrame,
		spinSpeed: number,
		phase: number,
	}
	local ringSpecs = {
		{
			rx = orbitRadius * 1.12,
			rz = orbitRadius * 0.92,
			yOff = 0.18,
			tilt = CFrame.Angles(math.rad(28), math.rad(14), math.rad(-22)),
			spinSpeed = 0.26,
			phase = 0.0,
			width = 0.026,
			transparency = 0.28,
			isGold = true,
		},
		{
			rx = orbitRadius * 1.02,
			rz = orbitRadius * 1.18,
			yOff = 0.02,
			tilt = CFrame.Angles(math.rad(-32), math.rad(-20), math.rad(26)),
			spinSpeed = -0.22,
			phase = 1.1,
			width = 0.026,
			transparency = 0.28,
			isGold = true,
		},
		{
			rx = orbitRadius * 0.96,
			rz = orbitRadius * 1.08,
			yOff = 0.36,
			tilt = CFrame.Angles(math.rad(42), math.rad(34), math.rad(18)),
			spinSpeed = 0.31,
			phase = 2.3,
			width = 0.024,
			transparency = 0.32,
			isGold = false,
		},
	}

	local orbitalRings: { OrbitalRing } = {}
	local goldRingSeq = ColorSequence.new(SPIRIT_GOLD_BRIGHT, SPIRIT_GOLD)
	local cyanRingSeq = ColorSequence.new(SPIRIT_TURQUOISE, mainColor)

	for rIdx, spec in ringSpecs do
		local ringAtts: { Attachment } = {}
		for q = 1, 4 do
			local att = make("Attachment", {
				Name = "OrbitRing" .. rIdx .. "_Q" .. q,
				Position = bodyCenter,
				Parent = core,
			}) :: Attachment
			att:SetAttribute("CelestialSpiritFX", true)
			table.insert(ringAtts, att)
		end

		local ringCenter = bodyCenter + Vector3.new(0, spec.yOff, 0)
		for q = 1, 4 do
			local nextQ = (q % 4) + 1
			local c0 = if (q % 2 == 1) then (KAPPA * spec.rz) else (KAPPA * spec.rx)
			local c1 = if (q % 2 == 1) then (KAPPA * spec.rx) else (KAPPA * spec.rz)
			local beam = make("Beam", {
				Name = "OrbitalRingBeam" .. rIdx .. "_" .. q,
				Attachment0 = ringAtts[q],
				Attachment1 = ringAtts[nextQ],
				CurveSize0 = c0,
				CurveSize1 = c1,
				Segments = 16,
				Width0 = spec.width,
				Width1 = spec.width,
				Transparency = NumberSequence.new(spec.transparency),
				Color = if spec.isGold then goldRingSeq else cyanRingSeq,
				LightEmission = 1,
				LightInfluence = 0,
				FaceCamera = true,
				Parent = core,
			}) :: Beam
			beam:SetAttribute("CelestialSpiritFX", true)
			table.insert(ringBeams, { beam = beam, isGold = spec.isGold })
		end

		table.insert(orbitalRings, {
			atts = ringAtts,
			rx = spec.rx,
			rz = spec.rz,
			center = ringCenter,
			tilt = spec.tilt,
			spinSpeed = spec.spinSpeed,
			phase = spec.phase,
		})
	end

	-- 6. Ten Living Orbiting Luminous Stars (gold, white-gold & celestial cyan):
	-- 2 dancing near the long ears, 5 around the body/rings, 3 near the cute feet.
	type OrbitSpec = {
		att: Attachment,
		radiusX: number,
		radiusZ: number,
		yAmp: number,
		yBase: number,
		speed: number,
		phase: number,
		tiltZ: number,
	}
	local earHighOffset = if isImported then boxSize.Y * 0.34 else 1.75
	local earTopOffset = if isImported then boxSize.Y * 0.44 else 2.25
	local footLowOffset = if isImported then -boxSize.Y * 0.36 else -1.20

	local rawSpecs = {
		-- 5 body/ring orbiting stars (indices 1..4 linked by fine constellation beams)
		{ rx = 1.12, rz = 0.94, yAmp = 0.42, yOff = 0.42, speed = 0.56, phase = 0.00, tiltZ = 0.24, size = 0.42, palette = "gold", fourPt = true },
		{ rx = 0.96, rz = 1.14, yAmp = 0.38, yOff = -0.18, speed = 0.48, phase = 1.62, tiltZ = -0.22, size = 0.30, palette = "cyan", fourPt = false },
		{ rx = 1.16, rz = 0.92, yAmp = 0.46, yOff = 0.20, speed = 0.52, phase = 3.18, tiltZ = 0.20, size = 0.36, palette = "white", fourPt = true },
		{ rx = 0.94, rz = 1.06, yAmp = 0.36, yOff = -0.34, speed = 0.60, phase = 4.76, tiltZ = -0.26, size = 0.28, palette = "gold", fourPt = false },
		{ rx = 1.06, rz = 1.04, yAmp = 0.32, yOff = 0.78, speed = -0.44, phase = 2.40, tiltZ = 0.16, size = 0.24, palette = "cyan", fourPt = true },
		-- 2 stars dancing gracefully near the two very long ears
		{ rx = 0.78, rz = 0.72, yAmp = 0.22, yOff = earHighOffset, speed = 0.68, phase = 0.85, tiltZ = 0.14, size = 0.34, palette = "gold", fourPt = true },
		{ rx = 0.68, rz = 0.76, yAmp = 0.20, yOff = earTopOffset, speed = -0.62, phase = 3.95, tiltZ = -0.14, size = 0.22, palette = "white", fourPt = false },
		-- 3 delicate stars twinkling low near the cute little feet
		{ rx = 0.88, rz = 0.82, yAmp = 0.16, yOff = footLowOffset, speed = 0.72, phase = 0.55, tiltZ = 0.10, size = 0.24, palette = "gold", fourPt = true },
		{ rx = 0.76, rz = 0.92, yAmp = 0.14, yOff = footLowOffset - 0.12, speed = -0.66, phase = 2.65, tiltZ = -0.08, size = 0.18, palette = "cyan", fourPt = false },
		{ rx = 0.98, rz = 0.78, yAmp = 0.18, yOff = footLowOffset + 0.16, speed = 0.58, phase = 4.45, tiltZ = 0.12, size = 0.16, palette = "white", fourPt = false },
	}
	local orbitNodes: { OrbitSpec } = {}

	for i, s in rawSpecs do
		local att = make("Attachment", {
			Name = "OrbitStar" .. i,
			Position = bodyCenter,
			Parent = core,
		}) :: Attachment
		att:SetAttribute("CelestialSpiritFX", true)

		local bb = make("BillboardGui", {
			Name = "OrbitStarIcon",
			Adornee = att,
			Size = UDim2.fromScale(s.size, s.size),
			LightInfluence = 0,
			AlwaysOnTop = false,
			MaxDistance = 120,
			Parent = att,
		}) :: BillboardGui
		local initCol = if s.palette == "gold"
			then SPIRIT_GOLD_BRIGHT
			elseif s.palette == "white" then SPIRIT_STAR_WHITE
			else mainColor:Lerp(SPIRIT_TURQUOISE, 0.55)
		local img = make("ImageLabel", {
			Name = "Star",
			BackgroundTransparency = 1,
			Size = UDim2.fromScale(1, 1),
			Image = if s.fourPt then TEX_FOUR_POINT else TEX_STAR_POINT,
			ImageColor3 = initCol,
			Parent = bb,
		}) :: ImageLabel

		table.insert(starBillboards, bb)
		table.insert(orbitLabels, { label = img, palette = s.palette })
		table.insert(orbitNodes, {
			att = att,
			radiusX = orbitRadius * s.rx,
			radiusZ = orbitRadius * s.rz,
			yAmp = s.yAmp,
			yBase = bodyCenter.Y + s.yOff,
			speed = s.speed,
			phase = s.phase,
			tiltZ = s.tiltZ,
		})
	end

	-- Connect 4 main orbiting stars with ultra-thin constellation Beam segments
	local beamEdges = { { 1, 2 }, { 2, 3 }, { 3, 4 }, { 4, 1 } }
	local beamTransparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.42),
		NumberSequenceKeypoint.new(0.5, 0.35),
		NumberSequenceKeypoint.new(1, 0.42),
	})
	for idx, edge in beamEdges do
		local beam = make("Beam", {
			Name = "ConstellationEdge" .. idx,
			Attachment0 = orbitNodes[edge[1]].att,
			Attachment1 = orbitNodes[edge[2]].att,
			Width0 = 0.025,
			Width1 = 0.025,
			Transparency = beamTransparency,
			Color = ColorSequence.new(SPIRIT_GOLD_BRIGHT, SPIRIT_TURQUOISE),
			LightEmission = 1,
			LightInfluence = 0,
			FaceCamera = true,
			Parent = core,
		}) :: Beam
		beam:SetAttribute("CelestialSpiritFX", true)
		table.insert(constellationBeams, beam)
	end

	-- 7. Rich Multi-Layer Stardust Cloud:
	-- Layer 1: Golden stardust swirl carpet beneath the cute little feet
	local footDustAtt = make("Attachment", {
		Name = "FootStardust",
		Position = feetPos,
		Parent = core,
	}) :: Attachment
	footDustAtt:SetAttribute("CelestialSpiritFX", true)
	local footStardust = emitter(footDustAtt, {
		Name = "FootStardustEmitter",
		Texture = TEX_SPARKLE,
		Color = ColorSequence.new(SPIRIT_GOLD_BRIGHT, SPIRIT_STAR_WHITE),
		Rate = 26,
		Size = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0),
			NumberSequenceKeypoint.new(0.32, 0.11),
			NumberSequenceKeypoint.new(1, 0),
		}),
		Lifetime = NumberRange.new(1.0, 1.8),
		Speed = NumberRange.new(0.35, 0.9),
		SpreadAngle = Vector2.new(75, 75),
		Acceleration = Vector3.new(0, 0.35, 0),
		LightEmission = 1,
		LightInfluence = 0,
		Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0.18),
			NumberSequenceKeypoint.new(0.45, 0.06),
			NumberSequenceKeypoint.new(1, 1),
		}),
	})
	table.insert(starEmitters, footStardust)

	-- Layer 2: Floating 4-point micro-star halo around the body
	local auraDustAtt = make("Attachment", {
		Name = "StarAuraOrigin",
		Position = bodyCenter,
		Parent = core,
	}) :: Attachment
	auraDustAtt:SetAttribute("CelestialSpiritFX", true)
	local starAuraEmitter = emitter(auraDustAtt, {
		Name = "StarAuraEmitter",
		Texture = TEX_FOUR_POINT,
		Color = ColorSequence.new(SPIRIT_GOLD_BRIGHT, SPIRIT_TURQUOISE),
		Rate = 12,
		Size = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0),
			NumberSequenceKeypoint.new(0.35, 0.22),
			NumberSequenceKeypoint.new(1, 0),
		}),
		Lifetime = NumberRange.new(0.9, 1.6),
		Speed = NumberRange.new(0.2, 0.55),
		SpreadAngle = Vector2.new(180, 180),
		Drag = 2,
		RotSpeed = NumberRange.new(-25, 25),
		LightEmission = 1,
		LightInfluence = 0,
		Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0.15),
			NumberSequenceKeypoint.new(0.5, 0.05),
			NumberSequenceKeypoint.new(1, 1),
		}),
	})
	table.insert(starEmitters, starAuraEmitter)

	-- 8. Fine poetic motion Trail (gold -> turquoise)
	local trailTop = make("Attachment", {
		Name = "TailTop",
		Position = bodyCenter + Vector3.new(0, 0.16, 0.55),
		Parent = core,
	}) :: Attachment
	local trailBottom = make("Attachment", {
		Name = "TailBottom",
		Position = bodyCenter + Vector3.new(0, -0.16, 0.55),
		Parent = core,
	}) :: Attachment
	trailTop:SetAttribute("CelestialSpiritFX", true)
	trailBottom:SetAttribute("CelestialSpiritFX", true)
	local celestialTrail = make("Trail", {
		Name = "CelestialTrail",
		Attachment0 = trailTop,
		Attachment1 = trailBottom,
		Lifetime = 0.65,
		MinLength = 0.06,
		WidthScale = NumberSequence.new(1, 0),
		Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0.42),
			NumberSequenceKeypoint.new(0.5, 0.72),
			NumberSequenceKeypoint.new(1, 1),
		}),
		Color = ColorSequence.new(SPIRIT_GOLD_BRIGHT, SPIRIT_TURQUOISE),
		LightEmission = 1,
		LightInfluence = 0,
		Texture = TEX_RIBBON,
		FaceCamera = true,
		Parent = core,
	}) :: Trail
	celestialTrail:SetAttribute("CelestialSpiritFX", true)

	-- 9. Single soft internal PointLight (cozy range 5.5, brightness 0.8, no shadows)
	local glowPoint = make("Attachment", {
		Name = "SpiritGlow",
		Position = bodyCenter + Vector3.new(0, 0.2, -0.2),
		Parent = core,
	}) :: Attachment
	glowPoint:SetAttribute("CelestialSpiritFX", true)
	local spiritPointLight = make("PointLight", {
		Name = "SpiritLight",
		Color = spiritLight(mainColor, accentColor),
		Range = 5.5,
		Brightness = 0.8,
		Shadows = false,
		Parent = glowPoint,
	}) :: PointLight

	local function updateOrbits(t: number)
		for _, node in orbitNodes do
			if node.att.Parent then
				local a = t * node.speed + node.phase
				local x = math.cos(a) * node.radiusX
				local z = math.sin(a) * node.radiusZ
				local y = node.yBase + math.sin(a * 1.15) * node.yAmp + x * node.tiltZ
				node.att.Position = Vector3.new(bodyCenter.X + x, y, bodyCenter.Z + z)
			end
		end

		for _, ringData in orbitalRings do
			local ringCf = CFrame.new(ringData.center)
				* ringData.tilt
				* CFrame.Angles(0, t * ringData.spinSpeed + ringData.phase, 0)
			for q = 1, 4 do
				local att = ringData.atts[q]
				if att.Parent then
					local angle = (q - 1) * (math.pi * 0.5)
					local cosA = math.cos(angle)
					local sinA = math.sin(angle)
					local localPos = Vector3.new(cosA * ringData.rx, 0, sinA * ringData.rz)
					local localTan = Vector3.new(-sinA, 0, cosA)
					att.CFrame = ringCf * CFrame.fromMatrix(localPos, localTan, Vector3.yAxis)
				end
			end
		end
	end

	local function applyColors(newMain: Color3, newAccent: Color3)
		local cTint = crystalTint(newMain)
		local gTint = innerGlowTint(newMain)
		local hTint = headGlowTint(newMain)
		local eBase = earBaseTint(newMain)
		local eMid = earMidTint(newMain)
		local eTip = earTipTint(newAccent)
		local gMetal = goldTint(newAccent)
		local bCol = bellyTint(newMain)
		local orbGold = gMetal:Lerp(SPIRIT_GOLD_BRIGHT, 0.55)
		local orbCyan = newMain:Lerp(SPIRIT_TURQUOISE, 0.55)
		local goldRingColor = ColorSequence.new(orbGold, gMetal)
		local cyanRingColor = ColorSequence.new(orbCyan, newMain:Lerp(SPIRIT_TEAL, 0.4))
		local edgeBeamSeq = ColorSequence.new(orbGold, orbCyan)
		local auraDustSeq = ColorSequence.new(orbGold, orbCyan)
		local footDustSeq = ColorSequence.new(orbGold, SPIRIT_STAR_WHITE)

		for _, part in crystalParts do
			if part.Parent then
				part.Color = cTint
			end
		end
		for _, part in innerGlowParts do
			if part.Parent then
				part.Color = gTint
			end
		end
		for _, part in headGlowParts do
			if part.Parent then
				part.Color = hTint
			end
		end
		for _, part in earBaseParts do
			if part.Parent then
				part.Color = eBase
			end
		end
		for _, part in earMidParts do
			if part.Parent then
				part.Color = eMid
			end
		end
		for _, part in earTipParts do
			if part.Parent then
				part.Color = eTip
			end
		end
		for _, part in bellyParts do
			if part.Parent then
				part.Color = bCol
			end
		end
		for _, part in goldMetalParts do
			if part.Parent then
				part.Color = gMetal
			end
		end
		if celestialHighlight.Parent then
			celestialHighlight.FillColor = newMain:Lerp(SPIRIT_HIGHLIGHT_FILL, 0.55)
			celestialHighlight.OutlineColor = SPIRIT_HIGHLIGHT_OUTLINE:Lerp(newMain, 0.12)
		end
		for _, item in ringBeams do
			if item.beam.Parent then
				item.beam.Color = if item.isGold then goldRingColor else cyanRingColor
			end
		end
		for _, beam in constellationBeams do
			if beam.Parent then
				beam.Color = edgeBeamSeq
			end
		end
		for _, item in orbitLabels do
			if item.label.Parent then
				if item.palette == "gold" then
					item.label.ImageColor3 = orbGold
				elseif item.palette == "white" then
					item.label.ImageColor3 = SPIRIT_STAR_WHITE
				else
					item.label.ImageColor3 = orbCyan
				end
			end
		end
		if celestialTrail.Parent then
			celestialTrail.Color = edgeBeamSeq
		end
		if footStardust.Parent then
			footStardust.Color = footDustSeq
		end
		if starAuraEmitter.Parent then
			starAuraEmitter.Color = auraDustSeq
		end
		if spiritPointLight.Parent then
			spiritPointLight.Color = spiritLight(newMain, newAccent)
		end
	end

	local effectsEnabled = true
	local function setEffectsEnabled(enabled: boolean)
		if effectsEnabled == enabled then
			return
		end
		effectsEnabled = enabled
		if celestialHighlight.Parent then
			celestialHighlight.Enabled = enabled
		end
		for _, emit in starEmitters do
			if emit.Parent then
				emit.Enabled = enabled
			end
		end
		for _, item in ringBeams do
			if item.beam.Parent then
				item.beam.Enabled = enabled
			end
		end
		for _, beam in constellationBeams do
			if beam.Parent then
				beam.Enabled = enabled
			end
		end
		for _, beam in bodyConstellationBeams do
			if beam.Parent then
				beam.Enabled = enabled
			end
		end
		for _, bb in starBillboards do
			if bb.Parent then
				bb.Enabled = enabled
			end
		end
		if celestialTrail.Parent then
			celestialTrail.Enabled = enabled
		end
		if spiritPointLight.Parent then
			spiritPointLight.Enabled = enabled
		end
	end

	applyColors(mainColor, accentColor)
	updateOrbits(0)

	local fx: CelestialSpiritFX = {
		Update = function(t: number, lowDetail: boolean?)
			if lowDetail then
				setEffectsEnabled(false)
				return
			end
			setEffectsEnabled(true)
			updateOrbits(t)
		end,
		SetColors = applyColors,
		Burst = function(count: number?)
			local total = count or 20
			if starAuraEmitter.Parent then
				starAuraEmitter:Emit(math.max(6, math.floor(total * 0.55)))
			end
			if footStardust.Parent then
				footStardust:Emit(math.max(8, math.floor(total * 0.75)))
			end
		end,
		SetEffectsEnabled = setEffectsEnabled,
	}
	return fx
end

local function createImportedCompanion(
	imported: Model,
	mainColor: Color3,
	accentColor: Color3,
	parent: Instance?,
	starId: string?
): Companion
	imported.Name = if starId and starId ~= "" then "CompanionSpirit_" .. starId else "CompanionSpirit"
	local core = imported.PrimaryPart
	if not core then
		core = make("Part", {
			Name = "Core",
			Shape = Enum.PartType.Ball,
			Transparency = 1,
			Size = Vector3.one * 0.5,
			CFrame = imported:GetPivot(),
			Parent = imported,
		})
		imported.PrimaryPart = core
	end
	local corePart = core :: BasePart

	-- Respect optional manual Scale attribute; gently normalise extreme import sizes.
	local currentScale = imported:GetScale()
	if not isFiniteNumber(currentScale) or currentScale <= 0 then
		error("invalid current scale")
	end
	local customScale = imported:GetAttribute("Scale")
	if type(customScale) == "number" and isFiniteNumber(customScale) and customScale > 0 then
		local targetScale = currentScale * customScale
		if not isFiniteNumber(targetScale) or targetScale <= 0 then
			error("invalid custom scale")
		end
		imported:ScaleTo(targetScale)
	else
		local _, boxSize = imported:GetBoundingBox()
		if not isValidExtentsSize(boxSize) then
			error("invalid bounding box")
		end
		local maxDim = math.max(boxSize.X, boxSize.Y, boxSize.Z)
		if maxDim < 0.8 or maxDim > 5.0 then
			imported:ScaleTo(currentScale * (2.6 / maxDim))
		end
	end

	local destroyed = false
	local celestialFx = AssetModels.ApplyCelestialSpirit(imported, corePart, mainColor, accentColor, true)

	local reaction: { kind: string, start: number }? = nil
	local current: CFrame? = nil
	local yawOffset = imported:GetAttribute("YawDegrees")
	local baseRot = if type(yawOffset) == "number" and isFiniteNumber(yawOffset)
		then CFrame.Angles(0, math.rad(yawOffset), 0)
		else CFrame.identity

	imported.Parent = parent or Workspace

	local companion: Companion = {
		Model = imported,
		Update = function(rootCFrame: CFrame, dt: number, t: number, lowDetail: boolean?)
			if destroyed or not imported.Parent or not isValidCFrame(rootCFrame) then
				return
			end
			local safeDt = if isFiniteNumber(dt) and dt >= 0 then dt else 0
			local safeT = if isFiniteNumber(t) then t else os.clock()
			local now = os.clock()
			local target = rootCFrame * CFrame.new(2.9, 0.15 + math.sin(safeT * 2.0) * 0.24, 0.85)
			local pos = target.Position
			if current == nil then
				current = target
			end
			local alpha = 1 - math.exp(-safeDt * 4.5)
			local newPos = (current :: CFrame).Position:Lerp(pos, alpha)
			current = CFrame.new(newPos)

			local extraY, spin, droop, shiver = 0, 0, 0, 0
			if not lowDetail and reaction then
				local p = (now - reaction.start) / (if reaction.kind == "Happy" then 1.0 else 1.3)
				if p >= 1 then
					reaction = nil
				elseif reaction.kind == "Happy" then
					extraY = math.abs(math.sin(p * math.pi * 2)) * 1.1
					spin = p * math.pi * 2
				else
					droop = math.sin(p * math.pi) * 0.45
					shiver = math.sin(now * 40) * 0.07 * (1 - p)
				end
			end

			local rawLook = rootCFrame.LookVector
			local look = if rawLook.Magnitude > 0.01 and math.abs(rawLook.Unit.Y) < 0.999 then rawLook.Unit else Vector3.new(0, 0, -1)
			local tilt = if lowDetail
				then CFrame.identity
				else CFrame.Angles(math.sin(safeT * 1.4) * 0.05 - droop, spin, math.sin(safeT * 1.7) * 0.04)
			local cf = CFrame.lookAt(newPos, newPos + look) * CFrame.new(shiver, extraY - droop * 0.4, 0) * tilt * baseRot
			imported:PivotTo(cf)
			celestialFx.Update(safeT, lowDetail)
		end,
		React = function(kind: string)
			if destroyed or not imported.Parent then
				return
			end
			reaction = { kind = kind, start = os.clock() }
			if kind == "Happy" then
				celestialFx.Burst(20)
			end
		end,
		SetColors = function(newMain: Color3, newAccent: Color3)
			if destroyed or not imported.Parent then
				return
			end
			celestialFx.SetColors(newMain, newAccent)
		end,
		Destroy = function()
			destroyed = true
			destroySafe(imported)
		end,
	}
	return companion
end

-- Shows `fallback` at once and swaps in the sculpted Lumi when its meshes have
-- loaded (the first load yields; the player must never wait for it).
local function swapWhenSculpted(lumi: any, fallback: Companion, mainColor: Color3, accentColor: Color3): Companion
	local current = fallback
	local colors = { mainColor, accentColor }
	local quality: string? = nil
	local destroyed = false
	local wrapper: Companion
	wrapper = {
		Model = fallback.Model,
		Update = function(rootCFrame: CFrame, dt: number, t: number, lowDetail: boolean?)
			current.Update(rootCFrame, dt, t, lowDetail)
		end,
		React = function(kind: string)
			current.React(kind)
		end,
		SetColors = function(newMain: Color3, newAccent: Color3)
			colors = { newMain, newAccent }
			current.SetColors(newMain, newAccent)
		end,
		SetQuality = function(q: string)
			quality = q
			local set = current.SetQuality
			if set then
				set(q)
			end
		end,
		Destroy = function()
			destroyed = true
			current.Destroy()
		end,
	}
	lumi.load(function(ok: boolean)
		local old = fallback.Model
		if not ok or destroyed or old.Parent == nil then
			return
		end
		local built, sculpted = pcall(lumi.create, colors[1], colors[2], old.Parent)
		if not built or type(sculpted) ~= "table" then
			warn("[ASTREIA.AssetModels] Lumi sculpté : " .. tostring(sculpted))
			return
		end
		local companion = sculpted :: Companion
		companion.Model.Name = old.Name
		local set = companion.SetQuality
		if set and quality then
			set(quality)
		end
		current = companion
		wrapper.Model = companion.Model
		fallback.Destroy()
	end)
	return wrapper
end

local createDrawnCompanion: (mainColor: Color3, accentColor: Color3, parent: Instance?) -> Companion

function AssetModels.CreateCompanion(main: Color3?, accent: Color3?, parent: Instance?, starId: string?): Companion
	local mainColor = main or Color3.fromRGB(150, 240, 230)
	local accentColor = accent or Color3.fromRGB(255, 220, 160)

	-- Auto-mount priority:
	--   1. Per-star imported model (AstreiaCompanion_<StarId>)
	--   2. Sculpted Lumi (LumiSpirit, uploaded meshes); while they load, 3 or 4 stands in
	--   3. Generic Blender Lumi (AstreiaCompanion)
	--   4. Procedural Celestial Spirit Lumi fallback (always succeeds, 0 external dependency)
	if type(starId) == "string" and starId ~= "" then
		local importedStar = AssetModels.TryCloneImported("AstreiaCompanion_" .. starId)
		if importedStar then
			local ok, builtCompanion = pcall(createImportedCompanion, importedStar, mainColor, accentColor, parent, starId)
			if ok and builtCompanion then
				return builtCompanion
			end
			destroySafe(importedStar)
		end
	end

	local lumi = sculptedLumi()
	if lumi and lumi.available() then
		if lumi.ready() then
			local ok, sculpted = pcall(lumi.create, mainColor, accentColor, parent)
			if ok and type(sculpted) == "table" then
				return sculpted :: Companion
			end
			warn("[ASTREIA.AssetModels] Lumi sculpté : " .. tostring(sculpted))
		else
			return swapWhenSculpted(lumi, createDrawnCompanion(mainColor, accentColor, parent), mainColor, accentColor)
		end
	end
	return createDrawnCompanion(mainColor, accentColor, parent)
end

-- The old Blender model (AstreiaCompanion) when the place has it, else the bunny drawn in code.
function createDrawnCompanion(mainColor: Color3, accentColor: Color3, parent: Instance?): Companion
	local model, core = newModel("CompanionSpirit")

	local mountedMesh: Model? = nil
	local antennaPivot = CFrame.new(0, 2.2, 0.05)

	local rawMesh = AssetModels.TryCloneImported(COMPANION_MESH)
	if rawMesh then
		local meshOk, meshAntennaPivot = pcall(function(): CFrame
			rawMesh.Name = "Lumi"
			rawMesh:PivotTo(CFrame.identity)
			rawMesh:ScaleTo(COMPANION_MESH_SCALE)
			local meshCore = rawMesh.PrimaryPart
			if meshCore and meshCore.Name == "Core" and meshCore.Transparency == 1 then
				meshCore:Destroy()
			end
			local foundPivot = antennaPivot
			local remainingParts = 0
			for _, d in rawMesh:GetDescendants() do
				if d:IsA("BasePart") then
					if isBubblePart(d) then
						d:Destroy()
					else
						remainingParts += 1
						local name = string.match(d.Name, "^(%a+)_") or d.Name
						d.Anchored = true
						d.CanCollide = false
						d.CanQuery = false
						d.CanTouch = false
						d.CastShadow = false
						d.Massless = true
						if name == "Antenna" then
							local candidate = CFrame.new(d.Position - Vector3.new(0, d.Size.Y / 2, 0))
							if isValidCFrame(candidate) then
								foundPivot = candidate
							end
						end
					end
				end
			end
			if remainingParts == 0 then
				error("empty companion mesh after core removal")
			end
			return foundPivot
		end)
		if meshOk then
			mountedMesh = rawMesh
			antennaPivot = meshAntennaPivot
		else
			destroySafe(rawMesh)
		end
	end

	if mountedMesh then
		mountedMesh.Parent = model
	else
		local bodyCol = crystalTint(mainColor)
		local glowCol = innerGlowTint(mainColor)
		local headGlowCol = headGlowTint(mainColor)
		local earBaseCol = earBaseTint(mainColor)
		local earMidCol = earMidTint(mainColor)
		local earTipCol = earTipTint(accentColor)
		local goldCol = goldTint(accentColor)
		local bellyCol = bellyTint(mainColor)

		-- Smooth teardrop/egg translucent spirit silhouette (SmoothPlastic, never Glass!)
		local bodyPart = ball(model, "Body", Vector3.new(2.20, 2.75, 1.95), bodyCol, CFrame.new(0, 0.25, 0), Enum.Material.SmoothPlastic, 0.26)
		tagPart(bodyPart, "Crystal")

		local lowerBodyPart = ball(model, "LowerBody", Vector3.new(2.10, 1.35, 1.88), bodyCol, CFrame.new(0, -0.55, 0), Enum.Material.SmoothPlastic, 0.30)
		tagPart(lowerBodyPart, "Crystal")

		-- Soft internal radiance inside torso and head (glows clearly through SmoothPlastic!)
		local bodyGlow = ball(model, "BodyGlow", Vector3.new(1.52, 1.82, 1.34), glowCol, CFrame.new(0, -0.05, 0.02), Enum.Material.Neon, 0.62)
		tagPart(bodyGlow, "InnerGlow")
		local headGlow = ball(model, "HeadGlow", Vector3.new(1.36, 1.12, 1.18), headGlowCol, CFrame.new(0, 0.72, -0.04), Enum.Material.Neon, 0.68)
		tagPart(headGlow, "HeadGlow")

		-- Subtle cosmic nebula & starry cloth texture on back/sides of body
		make("Decal", {
			Name = "CosmicBack",
			Texture = TEX_GALAXY,
			Face = Enum.NormalId.Back,
			Color3 = SPIRIT_TURQUOISE,
			Transparency = 0.62,
			Parent = bodyPart,
		})
		for _, face in { Enum.NormalId.Left, Enum.NormalId.Right } do
			make("Decal", {
				Name = "CosmicFlank",
				Texture = TEX_STARRY_CLOTH,
				Face = face,
				Color3 = SPIRIT_TURQUOISE,
				Transparency = 0.64,
				Parent = bodyPart,
			})
		end

		-- Soft deep-blue belly medallion + razor-sharp constellation Beams + luminous crescent moon
		local bellyPart = ball(model, "Belly", Vector3.new(1.06, 0.96, 0.20), bellyCol, CFrame.new(0, -0.34, -0.86), Enum.Material.SmoothPlastic, 0.45)
		tagPart(bellyPart, "Belly")

		local surfaceBeamCol = ColorSequence.new(SPIRIT_STAR_WHITE, SPIRIT_GOLD_BRIGHT)
		local bellyStarSpecs = {
			{ pos = Vector3.new(-0.32, -0.14, -0.94), size = 0.16, tex = TEX_STAR_POINT },
			{ pos = Vector3.new(-0.14, -0.26, -0.98), size = 0.20, tex = TEX_FOUR_POINT },
			{ pos = Vector3.new(0.06, -0.18, -0.99), size = 0.18, tex = TEX_FOUR_POINT },
			{ pos = Vector3.new(0.24, -0.34, -0.96), size = 0.16, tex = TEX_STAR_POINT },
			{ pos = Vector3.new(0.02, -0.48, -0.98), size = 0.15, tex = TEX_STAR_POINT },
			{ pos = Vector3.new(-0.22, -0.52, -0.95), size = 0.14, tex = TEX_STAR_POINT },
		}
		local bellyAtts: { Attachment } = {}
		for idx, spec in bellyStarSpecs do
			local att = makeSurfaceStarNode(core, "BellyStar" .. idx, spec.pos, spec.size, spec.tex, SPIRIT_STAR_WHITE)
			table.insert(bellyAtts, att)
		end
		local bellyEdges = { { 1, 2 }, { 2, 3 }, { 3, 4 }, { 2, 5 }, { 5, 6 } }
		for idx, edge in bellyEdges do
			makeSurfaceConstellationBeam(core, "BellyConstellationBeam" .. idx, bellyAtts[edge[1]], bellyAtts[edge[2]], 0.022, 0.15, surfaceBeamCol)
		end

		-- Crisp luminous crescent moon on upper-right of the belly medallion
		makeSurfaceStarNode(core, "BellyCrescentIcon", Vector3.new(0.26, -0.10, -0.96), 0.38, TEX_CRESCENT, Color3.fromRGB(255, 246, 214))

		-- Delicate golden curved arc cradling the bottom of the belly medallion
		local arcL = make("Attachment", {
			Name = "BellyArcL",
			CFrame = CFrame.fromMatrix(Vector3.new(-0.34, -0.62, -0.92), Vector3.new(0.55, -0.835, 0).Unit, Vector3.zAxis),
			Parent = core,
		}) :: Attachment
		local arcR = make("Attachment", {
			Name = "BellyArcR",
			CFrame = CFrame.fromMatrix(Vector3.new(0.34, -0.62, -0.92), Vector3.new(0.55, 0.835, 0).Unit, Vector3.zAxis),
			Parent = core,
		}) :: Attachment
		arcL:SetAttribute("BodyConstellationFX", true)
		arcR:SetAttribute("BodyConstellationFX", true)
		makeSurfaceConstellationBeam(core, "BellyGoldArc", arcL, arcR, 0.024, 0.18, ColorSequence.new(SPIRIT_GOLD, SPIRIT_GOLD_BRIGHT), 0.24, 0.24)

		-- Bright forehead 4-point star + 5-node constellation tiara across the brow
		buildFourPointStar3D(model, "ForeheadStar", CFrame.new(0, 1.02, -0.84), 0.20, SPIRIT_STAR_WHITE, Enum.Material.Neon, "ConstellationAccent")
		local tiaraSpecs = {
			{ pos = Vector3.new(-0.56, 1.02, -0.66), size = 0.14, tex = TEX_STAR_POINT },
			{ pos = Vector3.new(-0.30, 1.16, -0.73), size = 0.20, tex = TEX_FOUR_POINT },
			{ pos = Vector3.new(0.00, 1.02, -0.86), size = 0.55, tex = TEX_FOUR_POINT },
			{ pos = Vector3.new(0.30, 1.16, -0.73), size = 0.20, tex = TEX_FOUR_POINT },
			{ pos = Vector3.new(0.56, 1.02, -0.66), size = 0.14, tex = TEX_STAR_POINT },
		}
		local tiaraAtts: { Attachment } = {}
		for idx, spec in tiaraSpecs do
			local att = makeSurfaceStarNode(core, "ForeheadNode" .. idx, spec.pos, spec.size, spec.tex, SPIRIT_STAR_WHITE)
			table.insert(tiaraAtts, att)
		end
		for idx = 1, 4 do
			makeSurfaceConstellationBeam(core, "ForeheadTiaraBeam" .. idx, tiaraAtts[idx], tiaraAtts[idx + 1], 0.022, 0.18, surfaceBeamCol)
		end

		-- Kawaii luminous nose / little mouth between the eyes
		local nosePart = ball(model, "Nose", Vector3.new(0.14, 0.08, 0.06), Color3.fromRGB(240, 252, 255), CFrame.new(0, 0.36, -0.97), Enum.Material.Neon, 0.04)
		tagPart(nosePart, "ConstellationAccent")

		-- Symmetric features: luminous eyes & cheeks, 2 cute feet, 2 soft arms, 2 VERY LONG slender ears + golden ear jewelry
		for side = -1, 1, 2 do
			-- Kawaii luminous oval eyes & soft glowing oval cheeks
			local eyePart = ball(model, "Eye", Vector3.new(0.28, 0.36, 0.10), SPIRIT_EYE_GLOW, CFrame.new(side * 0.40, 0.52, -0.94), Enum.Material.Neon, 0.04)
			tagPart(eyePart, "Eye")
			local cheekPart = ball(
				model,
				"Cheek",
				Vector3.new(0.24, 0.11, 0.06),
				SPIRIT_CHEEK_GLOW,
				CFrame.new(side * 0.62, 0.30, -0.84) * CFrame.Angles(0, math.rad(-side * 22), 0),
				Enum.Material.Neon,
				0.25
			)
			tagPart(cheekPart, "Cheek")

			-- Two cute little round glowing feet at the bottom
			local footPart = ball(
				model,
				"Foot",
				Vector3.new(0.56, 0.62, 0.54),
				bodyCol,
				CFrame.new(side * 0.52, -1.22, -0.05) * CFrame.Angles(math.rad(8), 0, math.rad(side * 8)),
				Enum.Material.SmoothPlastic,
				0.24
			)
			tagPart(footPart, "Crystal")
			footPart:SetAttribute("FootSide", side)

			local footGlow = ball(model, "FootGlow", 0.30, glowCol, CFrame.new(side * 0.52, -1.22, -0.05), Enum.Material.Neon, 0.55)
			tagPart(footGlow, "InnerGlow")
			footGlow:SetAttribute("FootSide", side)

			-- Two small soft arms tucked gently at the sides
			local armPart = ball(
				model,
				"Arm",
				Vector3.new(0.42, 0.72, 0.40),
				bodyCol,
				CFrame.new(side * 1.05, -0.15, -0.22) * CFrame.Angles(0, 0, math.rad(side * 24)),
				Enum.Material.SmoothPlastic,
				0.26
			)
			tagPart(armPart, "Crystal")

			-- Two VERY LONG slender graceful ears (1.95 studs tall, smooth single silhouette!)
			local earAxis = CFrame.new(side * 0.44, 1.48, 0.04) * CFrame.Angles(math.rad(-6), 0, math.rad(-side * 13))
			local earMain = ball(model, "Ear", Vector3.new(0.48, 1.95, 0.30), earBaseCol, earAxis * CFrame.new(0, 0.92, 0), Enum.Material.SmoothPlastic, 0.28)
			tagPart(earMain, "EarBase", side)

			local earInner = ball(model, "EarInner", Vector3.new(0.26, 1.50, 0.12), earMidCol, earAxis * CFrame.new(0, 0.86, -0.09), Enum.Material.Neon, 0.52)
			tagPart(earInner, "EarMid", side)

			local earTipGlow = ball(model, "EarTipGlow", Vector3.new(0.24, 0.42, 0.14), earTipCol, earAxis * CFrame.new(0, 1.48, -0.02), Enum.Material.Neon, 0.45)
			tagPart(earTipGlow, "EarTip", side)

			-- Shimmering gold stardust sparkles embedded inside each long ear
			emitter(earMain, {
				Name = "EarSparkle",
				Texture = TEX_SPARKLE,
				Color = ColorSequence.new(SPIRIT_GOLD_BRIGHT, SPIRIT_STAR_WHITE),
				LockedToPart = true,
				Rate = 18,
				Size = NumberSequence.new({
					NumberSequenceKeypoint.new(0, 0),
					NumberSequenceKeypoint.new(0.45, 0.09),
					NumberSequenceKeypoint.new(1, 0),
				}),
				Lifetime = NumberRange.new(0.7, 1.3),
				Speed = NumberRange.new(0.05, 0.15),
				SpreadAngle = Vector2.new(180, 180),
				LightEmission = 1,
				LightInfluence = 0,
				Transparency = NumberSequence.new({
					NumberSequenceKeypoint.new(0, 0.18),
					NumberSequenceKeypoint.new(0.5, 0.05),
					NumberSequenceKeypoint.new(1, 1),
				}),
			})

			-- Fine golden 3D metal rings hugging the slender ears (+ dangling star charm on left ear)
			if side == -1 then
				buildGoldRing3D(model, "EarRing", earAxis * CFrame.new(0, 0.38, 0), 0.22, 0.036, goldCol, "GoldOrnament", side, 0.145)
				buildGoldRing3D(model, "EarRing", earAxis * CFrame.new(0, 0.68, 0), 0.245, 0.036, goldCol, "GoldOrnament", side, 0.16)
				buildFourPointStar3D(
					model,
					"EarCharm",
					earAxis * CFrame.new(-0.27, 0.46, -0.05) * CFrame.Angles(0, math.rad(-14), 0),
					0.24,
					goldCol,
					Enum.Material.Metal,
					"GoldOrnament",
					side
				)
			else
				buildGoldRing3D(model, "EarRing", earAxis * CFrame.new(0, 0.56, 0), 0.24, 0.036, goldCol, "GoldOrnament", side, 0.155)
			end
		end

		-- Sculpted 3D golden metal temple & ear-base ornaments (#F2CF7E)
		buildCrescent3D(
			model,
			"TempleCrescent",
			CFrame.new(-0.62, 1.14, -0.56) * CFrame.Angles(math.rad(-10), math.rad(-26), math.rad(18)),
			0.21,
			0.062,
			goldCol,
			"GoldOrnament"
		)
		buildFourPointStar3D(
			model,
			"EarBaseStarR",
			CFrame.new(0.56, 1.50, -0.32) * CFrame.Angles(math.rad(-12), math.rad(22), math.rad(-14)),
			0.32,
			goldCol,
			Enum.Material.Metal,
			"GoldOrnament"
		)
		buildFourPointStar3D(
			model,
			"TempleStarL",
			CFrame.new(-0.56, 1.42, -0.36) * CFrame.Angles(math.rad(-10), math.rad(-22), math.rad(14)),
			0.20,
			goldCol,
			Enum.Material.Metal,
			"GoldOrnament"
		)
	end

	-- Apply the unified Celestial Spirit visual & VFX suite (SmoothPlastic + Highlight + rich star FX!)
	local celestialFx = AssetModels.ApplyCelestialSpirit(model, core, mainColor, accentColor, mountedMesh ~= nil)
	model.Parent = parent or Workspace

	-- Parts animated relative to the body (built at the origin, so their
	-- current CFrame is their local offset).
	type AnimPart = { part: BasePart, offset: CFrame, size: Vector3, kind: string, side: number }
	local anim: { AnimPart } = {}
	for _, d in model:GetDescendants() do
		if d:IsA("BasePart") then
			local name = string.match(d.Name, "^(%a+)_") or d.Name
			local earAttr = d:GetAttribute("EarSide")
			local hasEarSide = type(earAttr) == "number"
			local footAttr = d:GetAttribute("FootSide")
			local hasFootSide = type(footAttr) == "number"
			local side = if hasEarSide
				then (earAttr :: number)
				elseif hasFootSide then (footAttr :: number)
				else (if d.Position.X >= 0 then 1 else -1)
			-- Imported eyes/ears are single meshes (both sides, eyes + mouth):
			-- they follow the body instead of blinking/wiggling per side.
			local kind = if name == "Eye" then "Eye"
				elseif name == "EyeShine" then "Shine"
				elseif not mountedMesh and (name == "Body" or name == "LowerBody" or name == "BodyGlow" or name == "HeadGlow") then "Breathe"
				elseif name == "Bud" or name == "Antenna" then "Antenna"
				elseif not mountedMesh and (hasEarSide or name == "Ear" or name == "EarInner" or name == "EarTipGlow") then "Ear"
				elseif not mountedMesh and (hasFootSide or name == "Foot" or name == "FootGlow") then "Foot"
				elseif name == "Arm" then "Arm"
				else "Follow"
			table.insert(anim, { part = d, offset = d.CFrame, size = d.Size, kind = kind, side = side })
		end
	end

	local ANTENNA_PIVOT = antennaPivot
	local EAR_PIVOT_RIGHT = CFrame.new(0.44, 1.48, 0.04)
	local EAR_PIVOT_LEFT = CFrame.new(-0.44, 1.48, 0.04)
	local FOOT_PIVOT_RIGHT = CFrame.new(0.52, -0.96, -0.05)
	local FOOT_PIVOT_LEFT = CFrame.new(-0.52, -0.96, -0.05)
	local nextBlink = os.clock() + 2 + math.random() * 3
	local blinkUntil = 0
	local reaction: { kind: string, start: number }? = nil

	local current: CFrame? = nil
	local companion: Companion = {
		Model = model,
		Update = function(rootCFrame: CFrame, dt: number, t: number, lowDetail: boolean?)
			if not model.Parent or not isValidCFrame(rootCFrame) then
				return
			end
			local safeDt = if isFiniteNumber(dt) and dt >= 0 then dt else 0
			local safeT = if isFiniteNumber(t) then t else os.clock()
			local now = os.clock()
			-- Float proudly at waist/chest height beside the player, serene & gently bobbing.
			local target = rootCFrame * CFrame.new(2.9, 0.15 + math.sin(safeT * 2.0) * 0.24, 0.85)
			local pos = target.Position
			if current == nil then
				current = target
			end
			local alpha = 1 - math.exp(-safeDt * 4.5)
			local newPos = (current :: CFrame).Position:Lerp(pos, alpha)
			current = CFrame.new(newPos)

			-- Reactions: happy = two hops + a spin, sad = droop + little shiver.
			local extraY, spin, droop, shiver = 0, 0, 0, 0
			local antennaBoost = 1
			if not lowDetail and reaction then
				local p = (now - reaction.start) / (if reaction.kind == "Happy" then 1.0 else 1.3)
				if p >= 1 then
					reaction = nil
				elseif reaction.kind == "Happy" then
					extraY = math.abs(math.sin(p * math.pi * 2)) * 1.1
					spin = p * math.pi * 2
					antennaBoost = 2.5
				else
					droop = math.sin(p * math.pi) * 0.45
					shiver = math.sin(now * 40) * 0.07 * (1 - p)
					antennaBoost = 0.3
				end
			end

			local rawLook = rootCFrame.LookVector
			local look = if rawLook.Magnitude > 0.01 and math.abs(rawLook.Unit.Y) < 0.999 then rawLook.Unit else Vector3.new(0, 0, -1)
			local tilt = if lowDetail
				then CFrame.identity
				else CFrame.Angles(math.sin(safeT * 1.4) * 0.05 - droop, spin, math.sin(safeT * 1.7) * 0.04)
			local cf = CFrame.lookAt(newPos, newPos + look) * CFrame.new(shiver, extraY - droop * 0.4, 0) * tilt
			model:PivotTo(cf)
			celestialFx.Update(safeT, lowDetail)

			if lowDetail then
				return
			end

			-- Blink every few seconds.
			if now >= nextBlink then
				blinkUntil = now + 0.14
				nextBlink = now + 2.5 + math.random() * 3.5
			end
			local eyeScale = if now < blinkUntil then 0.12 elseif reaction and reaction.kind == "Happy" then 0.55 else 1
			local breathe = 1 + math.sin(safeT * 2.0) * 0.022
			local sway = math.sin(safeT * 1.8) * 0.25 * antennaBoost

			for _, a in anim do
				if a.part.Parent then
					if a.kind == "Eye" then
						a.part.Size = Vector3.new(a.size.X, a.size.Y * eyeScale, a.size.Z)
						a.part.CFrame = cf * a.offset
					elseif a.kind == "Shine" then
						a.part.Transparency = if eyeScale < 0.5 then 1 else 0
						a.part.CFrame = cf * a.offset
					elseif a.kind == "Breathe" then
						a.part.Size = a.size * breathe
						a.part.CFrame = cf * a.offset
					elseif a.kind == "Antenna" then
						a.part.CFrame = cf * ANTENNA_PIVOT * CFrame.Angles(0, 0, sway) * ANTENNA_PIVOT:Inverse() * a.offset
					elseif a.kind == "Ear" then
						local side = a.side
						local base = if side > 0 then EAR_PIVOT_RIGHT else EAR_PIVOT_LEFT
						local phaseOff = if side > 0 then 0 else 0.85
						local earSwayZ = math.sin(safeT * 2.4 + phaseOff) * 0.08 + math.sin(safeT * 1.1 + phaseOff * 2) * 0.03
						local earSwayX = math.sin(safeT * 1.9 + phaseOff) * 0.04
						local flop = if reaction and reaction.kind ~= "Happy" then 0.35 else 0
						a.part.CFrame = cf * base * CFrame.Angles(earSwayX, 0, (earSwayZ + flop) * side) * base:Inverse() * a.offset
					elseif a.kind == "Foot" then
						local side = a.side
						local base = if side > 0 then FOOT_PIVOT_RIGHT else FOOT_PIVOT_LEFT
						local footPhase = if side > 0 then 0 else math.pi
						local footKick = math.sin(safeT * 2.8 + footPhase) * 0.14
						a.part.CFrame = cf * base * CFrame.Angles(footKick, 0, 0) * base:Inverse() * a.offset
					elseif a.kind == "Arm" then
						local side = a.side
						local base = CFrame.new(Vector3.new(side * 0.88, 0.12, -0.22))
						local wave = math.sin(safeT * 2.2 + side) * 0.08 + (if reaction and reaction.kind == "Happy" then 0.55 else 0)
						a.part.CFrame = cf * base * CFrame.Angles(0, 0, wave * side) * base:Inverse() * a.offset
					else
						a.part.CFrame = cf * a.offset
					end
				end
			end
		end,
		-- "Happy" after a catch, "Sad" after a miss.
		React = function(kind: string)
			if not model.Parent then
				return
			end
			reaction = { kind = kind, start = os.clock() }
			if kind == "Happy" then
				celestialFx.Burst(24)
			end
		end,
		SetColors = function(newMain: Color3, newAccent: Color3)
			if not model.Parent then
				return
			end
			celestialFx.SetColors(newMain, newAccent)
		end,
		Destroy = function()
			destroySafe(model)
		end,
	}
	return companion
end

-- ============================================================================
-- 6. Equipment: nets & lanterns (procedural, or imported Blender meshes)
-- ============================================================================

-- If the Blender FBX models are imported into ReplicatedStorage.AstreiaAssets
-- (or legacy AstreiaMeshes, one Model per file, pivot at the grip / hanging ring),
-- they replace the procedural versions automatically via TryCloneImported.
local NET_MESHES: { [string]: string } = {
	StarterNet = "AstreiaNet_T1_Osier",
	SilkweaveNet = "AstreiaNet_T2_Soie",
	AuroraNet = "AstreiaNet_T3_Aurore",
	AstreiaNet = "AstreiaNet_T3_Aurore",
}
local LANTERN_MESH = "AstreiaLantern"

local function attachSwingTrail(core: BasePart, topPos: Vector3, bottomPos: Vector3, color: Color3)
	if core:FindFirstChild("SwingTrail") then
		return
	end
	local top = make("Attachment", { Name = "TrailTop", Position = topPos, Parent = core })
	local bottom = make("Attachment", { Name = "TrailBottom", Position = bottomPos, Parent = core })
	make("Trail", {
		Name = "SwingTrail",
		Attachment0 = top,
		Attachment1 = bottom,
		Color = ColorSequence.new(color, Color3.new(1, 1, 1)),
		LightEmission = 1,
		LightInfluence = 0,
		Lifetime = 0.3,
		Transparency = NumberSequence.new(0.3, 1),
		Enabled = false,
		Parent = core,
	})
end

-- Net: grip at the origin, handle along +Y, hoop opening facing -Z.
function AssetModels.BuildNet(equipmentId: string): Model
	local item = Config.EquipmentById[equipmentId] or Config.EquipmentById.StarterNet
	local tier = item.Tier
	local imported = AssetModels.TryCloneImported(NET_MESHES[item.Id] or "")
	if imported then
		imported.Name = "Net_" .. item.Id
		local core = imported.PrimaryPart
		if core then
			local boxCf, boxSize = imported:GetBoundingBox()
			local topWorld = boxCf.Position + Vector3.new(0, boxSize.Y * 0.5, 0)
			local span = math.clamp(boxSize.Y * 0.35, 1.0, 2.0)
			local topLocal = core.CFrame:PointToObjectSpace(topWorld)
			local bottomLocal = core.CFrame:PointToObjectSpace(topWorld - Vector3.new(0, span, 0))
			attachSwingTrail(core, topLocal, bottomLocal, item.Color)
			if tier >= 2 then
				light(core, item.Color, 6 + tier * 2, 0.5 + tier * 0.15)
			end
		end
		return imported
	end

	local model, core = newModel("Net_" .. item.Id)
	local handleColor = if tier >= 3 then Color3.fromRGB(46, 36, 82) elseif tier == 2 then Color3.fromRGB(84, 58, 48) else Color3.fromRGB(122, 86, 66)
	local hoopColor = if tier >= 4 then Color3.fromRGB(255, 204, 122) elseif tier == 3 then Color3.fromRGB(214, 168, 96) elseif tier == 2 then Color3.fromRGB(196, 206, 228) else Color3.fromRGB(150, 110, 80)
	local hoopMaterial = if tier >= 2 then Enum.Material.Metal else Enum.Material.Wood
	local handleLen = 3.2
	local hoopR = 0.85
	local hoopCenter = Vector3.new(0, handleLen + hoopR, 0)

	make("Part", {
		Name = "Handle",
		Shape = Enum.PartType.Cylinder,
		Material = Enum.Material.Wood,
		Color = handleColor,
		Size = Vector3.new(handleLen, 0.18, 0.18),
		CFrame = CFrame.new(0, handleLen / 2, 0) * CFrame.Angles(0, 0, math.rad(90)),
		Parent = model,
	})
	for i = 0, 2 do
		make("Part", {
			Name = "Grip",
			Shape = Enum.PartType.Cylinder,
			Material = Enum.Material.Fabric,
			Color = item.Color,
			Size = Vector3.new(0.1, 0.22, 0.22),
			CFrame = CFrame.new(0, 0.35 + i * 0.16, 0) * CFrame.Angles(0, 0, math.rad(90)),
			Parent = model,
		})
	end
	-- Hoop: ring of tangent segments in the XY plane
	local segments = 18
	for i = 1, segments do
		local a = (i / segments) * math.pi * 2
		block(model, "Part", "Hoop", Vector3.new(0.13, 2 * math.pi * hoopR / segments + 0.03, 0.13), hoopColor,
			CFrame.new(hoopCenter) * CFrame.Angles(0, 0, a) * CFrame.new(hoopR, 0, 0), hoopMaterial)
	end
	-- Bag: shimmering ellipsoid behind the hoop (ForceField reads as a mesh)
	ball(model, "Bag", Vector3.new(1.6, 1.6, 2.3), item.Color, CFrame.new(hoopCenter + Vector3.new(0, -0.1, 0.95)), Enum.Material.ForceField, 0.1)

	-- Tier ornaments
	if tier == 1 then
		ball(model, "Charm", 0.22, Color3.fromRGB(255, 204, 122), CFrame.new(hoopR * 0.7, hoopCenter.Y - hoopR * 0.8, 0))
	elseif tier == 2 then
		ball(model, "Moon", 0.32, Color3.fromRGB(190, 220, 255), CFrame.new(hoopCenter + Vector3.new(0, hoopR + 0.25, 0)))
		ball(model, "MoonShade", 0.26, Color3.fromRGB(40, 36, 70), CFrame.new(hoopCenter + Vector3.new(0.1, hoopR + 0.3, -0.06)), Enum.Material.SmoothPlastic)
	else
		for i = 0, 5 do
			local a = math.pi / 2 + i * math.pi / 3
			block(model, "Part", "Crystal", Vector3.new(0.14, 0.3, 0.14), if tier >= 4 then Color3.fromRGB(255, 230, 160) else Color3.fromRGB(88, 232, 214),
				CFrame.new(hoopCenter) * CFrame.Angles(0, 0, a) * CFrame.new(hoopR + 0.15, 0, 0) * CFrame.Angles(0, 0, math.rad(90)))
		end
		if tier >= 4 then
			for i = 0, 4 do
				block(model, "WedgePart", "CrownSpike", Vector3.new(0.1, 0.35, 0.18), Color3.fromRGB(255, 220, 140),
					CFrame.new(hoopCenter) * CFrame.Angles(0, 0, math.pi / 2 + (i - 2) * 0.28) * CFrame.new(hoopR + 0.3, 0, 0) * CFrame.Angles(0, 0, math.rad(-90)))
			end
		end
	end
	if tier >= 2 then
		local bag = model:FindFirstChild("Bag") :: BasePart
		light(bag, item.Color, 6 + tier * 2, 0.6 + tier * 0.2)
	end

	-- Swing trail across the hoop (enabled during a catch swing)
	attachSwingTrail(core, hoopCenter + Vector3.new(0, hoopR, 0), hoopCenter - Vector3.new(0, hoopR, 0), item.Color)
	return model
end

-- Lantern: hangs from its ring at the origin, body below (-Y).
function AssetModels.BuildLantern(equipmentId: string): Model
	local item = Config.EquipmentById[equipmentId] or Config.EquipmentById.StarterLantern
	local tier = item.Tier
	local imported = AssetModels.TryCloneImported(LANTERN_MESH)
	if imported then
		imported.Name = "Lantern_" .. item.Id
		for _, d in imported:GetDescendants() do
			if d:IsA("BasePart") and (string.find(d.Name, "Star") or string.find(d.Name, "Trim")) then
				d.Color = item.Color
			end
		end
		local glowPart = imported:FindFirstChild("Star_Neon", true)
		if glowPart then
			light(glowPart, item.Color, 8 + tier * 3, 1 + tier * 0.3)
		end
		return imported
	end

	local model, _core = newModel("Lantern_" .. item.Id)
	local brass = Color3.fromRGB(214, 168, 96)
	ball(model, "Ring", 0.22, brass, CFrame.new(0, -0.1, 0), Enum.Material.Metal)
	make("Part", {
		Name = "Cap",
		Shape = Enum.PartType.Cylinder,
		Material = Enum.Material.Metal,
		Color = brass,
		Size = Vector3.new(0.18, 0.8, 0.8),
		CFrame = CFrame.new(0, -0.32, 0) * CFrame.Angles(0, 0, math.rad(90)),
		Parent = model,
	})
	make("Part", {
		Name = "Glass",
		Shape = Enum.PartType.Cylinder,
		Material = Enum.Material.Glass,
		Color = item.Color:Lerp(Color3.new(1, 1, 1), 0.5),
		Transparency = 0.45,
		Size = Vector3.new(0.75, 0.66, 0.66),
		CFrame = CFrame.new(0, -0.8, 0) * CFrame.Angles(0, 0, math.rad(90)),
		Parent = model,
	})
	for i = 0, 3 do
		local a = i * math.pi / 2 + math.pi / 4
		block(model, "Part", "Post", Vector3.new(0.06, 0.78, 0.06), brass, CFrame.new(math.cos(a) * 0.34, -0.8, math.sin(a) * 0.34), Enum.Material.Metal)
	end
	local flame = ball(model, "Flame", 0.28, item.Color, CFrame.new(0, -0.8, 0))
	light(flame, item.Color, 8 + tier * 3, 1 + tier * 0.3)
	if tier >= 3 then
		emitter(flame, { Color = ColorSequence.new(item.Color, Color3.new(1, 1, 1)), Rate = 4 + tier * 2, Size = NumberSequence.new(0.1, 0) })
	end
	make("Part", {
		Name = "Base",
		Shape = Enum.PartType.Cylinder,
		Material = Enum.Material.Wood,
		Color = Color3.fromRGB(84, 58, 48),
		Size = Vector3.new(0.16, 0.84, 0.84),
		CFrame = CFrame.new(0, -1.24, 0) * CFrame.Angles(0, 0, math.rad(90)),
		Parent = model,
	})
	return model
end

export type EquipmentHandle = {
	Swing: () -> (),
	Update: (t: number) -> (),
	Destroy: () -> (),
}

local EQUIP_TAG = "AstreiaEquipment"

local function attachWeld(model: Model, part0: BasePart, c0: CFrame, parent: Instance): Weld?
	local core = model.PrimaryPart
	if not core then
		return nil
	end
	model:PivotTo(part0.CFrame * c0)
	weldToCore(model)
	model.Parent = parent
	local weld = Instance.new("Weld")
	weld.Name = "EquipWeld"
	weld.Part0 = part0
	weld.Part1 = core
	weld.C0 = c0
	weld.Parent = core
	return weld
end

function AssetModels.AttachEquipment(character: Model, netId: string?, lanternId: string?): EquipmentHandle
	AssetModels.DetachEquipment(character)
	local folder = Instance.new("Folder")
	folder.Name = EQUIP_TAG
	folder.Parent = character

	local netWeld: Weld? = nil
	local netBase = CFrame.identity
	local trail: Trail? = nil
	local grip = character:FindFirstChild("RightGripAttachment", true) :: Attachment?
	if netId and grip and grip.Parent and grip.Parent:IsA("BasePart") then
		local net = AssetModels.BuildNet(netId)
		-- Handle tilted forward-up, like a resting tool.
		netBase = grip.CFrame * CFrame.Angles(math.rad(-50), 0, 0)
		netWeld = attachWeld(net, grip.Parent :: BasePart, netBase, folder)
		trail = net:FindFirstChild("SwingTrail", true) :: Trail?
	end

	local lanternWeld: Weld? = nil
	local lanternBase = CFrame.identity
	local torso = (character:FindFirstChild("LowerTorso") or character:FindFirstChild("Torso")) :: BasePart?
	if lanternId and torso then
		local lantern = AssetModels.BuildLantern(lanternId)
		lantern:ScaleTo(0.75)
		local isR15 = torso.Name == "LowerTorso"
		lanternBase = CFrame.new(-1.05, if isR15 then 0.15 else -0.65, -0.1)
		lanternWeld = attachWeld(lantern, torso, lanternBase, folder)
	end

	local swinging = false
	local handle: EquipmentHandle = {
		Swing = function()
			local weld = netWeld
			if not weld or swinging then
				return
			end
			swinging = true
			task.spawn(function()
				if trail then
					trail.Enabled = true
				end
				local TweenService = game:GetService("TweenService")
				local up = TweenService:Create(weld, TweenInfo.new(0.14, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
					C0 = netBase * CFrame.Angles(math.rad(-55), 0, 0),
				})
				up:Play()
				up.Completed:Wait()
				local down = TweenService:Create(weld, TweenInfo.new(0.2, Enum.EasingStyle.Quad, Enum.EasingDirection.In), {
					C0 = netBase * CFrame.Angles(math.rad(70), math.rad(-20), 0),
				})
				down:Play()
				down.Completed:Wait()
				local back = TweenService:Create(weld, TweenInfo.new(0.4, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { C0 = netBase })
				back:Play()
				back.Completed:Wait()
				if trail then
					trail.Enabled = false
				end
				swinging = false
			end)
		end,
		Update = function(t: number)
			if lanternWeld then
				lanternWeld.C0 = lanternBase * CFrame.Angles(math.sin(t * 2.1) * 0.12, 0, math.sin(t * 1.6) * 0.1)
			end
		end,
		Destroy = function()
			folder:Destroy()
		end,
	}
	return handle
end

function AssetModels.DetachEquipment(character: Model)
	local existing = character:FindFirstChild(EQUIP_TAG)
	if existing then
		existing:Destroy()
	end
end

-- ============================================================================
-- 5. Studio showcase
-- ============================================================================

-- Builds a row of every star (plus mutated variants and a companion) on
-- glowing pedestals so the art can be reviewed in Studio. Returns the Model.
function AssetModels.BuildShowcase(origin: Vector3?): Model
	local base = origin or Vector3.new(0, 64, 60)
	local existing = Workspace:FindFirstChild("AstreiaShowcase")
	if existing then
		existing:Destroy()
	end
	local showcase = Instance.new("Model")
	showcase.Name = "AstreiaShowcase"
	showcase.Parent = Workspace

	local spacing = 7
	for i, star in Config.Stars do
		local p = base + Vector3.new((i - 5.5) * spacing, 0, 0)
		make("Part", {
			Name = "Pedestal",
			Shape = Enum.PartType.Cylinder,
			Material = Enum.Material.Slate,
			Color = Color3.fromRGB(150, 140, 190),
			Size = Vector3.new(1, 4, 4),
			CFrame = CFrame.new(p) * CFrame.Angles(0, 0, math.rad(90)),
			Parent = showcase,
		})
		AssetModels.BuildStar(star.Id, { cframe = CFrame.new(p + Vector3.new(0, 3, 0)), parent = showcase })
	end
	-- Mutations on the Legendary star, one row behind
	for i, mutation in Config.Mutations do
		local p = base + Vector3.new((i - 2.5) * spacing * 1.4, 0, 10)
		make("Part", {
			Name = "Pedestal",
			Shape = Enum.PartType.Cylinder,
			Material = Enum.Material.Slate,
			Color = mutation.Color,
			Size = Vector3.new(1, 4, 4),
			CFrame = CFrame.new(p) * CFrame.Angles(0, 0, math.rad(90)),
			Parent = showcase,
		})
		AssetModels.BuildStar("BorealShard", {
			mutationId = mutation.Id,
			cframe = CFrame.new(p + Vector3.new(0, 3.5, 0)),
			parent = showcase,
		})
	end
	-- Equipment row (nets standing on their grip, lanterns hanging)
	for i, item in Config.Nets do
		local net = AssetModels.BuildNet(item.Id)
		net:PivotTo(CFrame.new(base + Vector3.new((i - 4.5) * 4, 0.5, 20)))
		net.Parent = showcase
	end
	for i, item in Config.Lanterns do
		local lantern = AssetModels.BuildLantern(item.Id)
		lantern:PivotTo(CFrame.new(base + Vector3.new((i - 4.5) * 4 + 18, 3, 20)))
		lantern.Parent = showcase
	end
	-- Companion
	local companion = AssetModels.CreateCompanion(nil, nil, showcase)
	companion.Model:PivotTo(CFrame.new(base + Vector3.new(0, 4, -8)) * CFrame.Angles(0, math.pi, 0))
	return showcase
end

return AssetModels
