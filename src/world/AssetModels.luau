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
	-- Common: golden solar orb with two thin crossed orbital rings + four diamond rays
	DawnSpark = function(model, core, star)
		local warmGold = star.AuraColor:Lerp(Color3.fromRGB(255, 186, 98), 0.45)
		local brightDawn = star.SecondaryColor
		ball(model, "SolarOrb", 1.05, warmGold, O)
		ball(model, "SolarShell", 1.32, brightDawn, O, Enum.Material.Glass, 0.56)
		gem(model, O, 0.72, 1.38, brightDawn, star.AuraColor)

		-- Four golden diamond rays arranged around the solar core
		for i = 0, 3 do
			local a = i * math.pi / 2 + math.pi / 4
			local rayCf = CFrame.Angles(0, a, 0)
				* CFrame.new(0, 0, 1.48)
				* CFrame.Angles(math.rad(90), 0, 0)
			gem(model, rayCf, 0.36, 0.78, brightDawn, warmGold)
		end

		-- Two thin crossed orbital rings
		ring(model, CFrame.Angles(math.rad(32), math.rad(18), 0), 1.68, 20, Vector3.new(0.08, 0.08, 0.34), warmGold, "OrbitRing")
		ring(model, CFrame.Angles(math.rad(-38), math.rad(-32), math.rad(16)), 1.88, 22, Vector3.new(0.07, 0.07, 0.34), star.AuraColor, "OrbitRing")

		emitter(core, { Color = ColorSequence.new(star.SecondaryColor), Rate = 6, Size = NumberSequence.new(0.18, 0) })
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

		-- Luminous golden-amber lantern abdomen
		ball(model, "LanternCore", Vector3.new(0.74, 0.66, 0.96), amberCore, CFrame.new(0, -0.06, 0.56))
		ball(model, "LanternGlow", Vector3.new(0.94, 0.86, 1.16), amberGlow, CFrame.new(0, -0.06, 0.56), Enum.Material.Glass, 0.52)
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

		-- Two orbiting stardust motes
		ball(model, "DustMote", 0.2, star.AuraColor, CFrame.new(0.98, -0.36, 0.72))
		ball(model, "DustMote", 0.16, amberGlow, CFrame.new(-0.92, 0.52, -0.36))

		emitter(core, {
			Color = ColorSequence.new(star.SecondaryColor),
			Rate = 5,
			Acceleration = Vector3.new(0, 0.8, 0),
			Speed = NumberRange.new(0.2, 0.5),
			Size = NumberSequence.new(0.15, 0),
			Lifetime = NumberRange.new(2, 3),
		})
		light(core, amberCore, 8, 0.95)
	end,

	-- Uncommon: faceted lunar teardrop in glass/neon with orbiting droplet halo
	VesperaTear = function(model, core, star)
		local deepTeal = star.AuraColor:Lerp(Color3.fromRGB(64, 184, 178), 0.35)
		ball(model, "DropCore", Vector3.new(1.12, 1.32, 1.12), star.AuraColor, CFrame.new(0, -0.24, 0))
		gem(model, CFrame.new(0, -0.22, 0), 1.05, 1.75, star.SecondaryColor, deepTeal)

		-- Faceted crystal apex forming the tapered teardrop point
		for i = 0, 3 do
			local yaw = i * math.pi / 2
			block(model, "CornerWedgePart", "DropApex", Vector3.new(0.54, 1.18, 0.54), star.SecondaryColor,
				CFrame.new(0, 0.72, 0) * CFrame.Angles(0, yaw, 0) * CFrame.new(-0.27, 0, 0.27))
			block(model, "CornerWedgePart", "DropApexGlass", Vector3.new(0.68, 1.38, 0.68), star.SecondaryColor,
				CFrame.new(0, 0.78, 0) * CFrame.Angles(0, yaw, 0) * CFrame.new(-0.34, 0, 0.34), Enum.Material.Glass, 0.5)
		end

		-- Outer translucent glass droplet shell
		ball(model, "Shell", Vector3.new(1.52, 1.76, 1.52), star.SecondaryColor, CFrame.new(0, -0.2, 0), Enum.Material.Glass, 0.52)

		-- Delicate lunar ripple ring + 5 orbiting satellite droplets
		ring(model, CFrame.new(0, -0.18, 0) * CFrame.Angles(math.rad(16), 0, math.rad(-10)), 1.58, 18, Vector3.new(0.08, 0.08, 0.34), star.AuraColor, "Ripple")
		for i = 1, 5 do
			local a = (i / 5) * math.pi * 2
			local r = 1.72 + (i % 2) * 0.2
			local y = -0.35 + ((i % 3) - 1) * 0.38
			local dPos = CFrame.new(math.cos(a) * r, y, math.sin(a) * r)
			ball(model, "MiniDrop", Vector3.new(0.24, 0.34, 0.24), if i % 2 == 0 then star.SecondaryColor else star.AuraColor, dPos)
		end

		emitter(core, {
			Color = ColorSequence.new(star.SecondaryColor),
			Rate = 4,
			EmissionDirection = Enum.NormalId.Bottom,
			SpreadAngle = Vector2.new(10, 10),
			Acceleration = Vector3.new(0, -4, 0),
			Size = NumberSequence.new(0.2, 0.05),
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
		ball(model, "CloudCrown", 1.12, pearlBright, CFrame.new(0, 0.54, -0.06), Enum.Material.SmoothPlastic, 0.16)
		ball(model, "CloudLeft", 0.96, pearlSoft, CFrame.new(-0.78, 0.1, 0.14), Enum.Material.SmoothPlastic, 0.18)
		ball(model, "CloudRight", 1.02, pearlSoft, CFrame.new(0.82, 0.16, -0.12), Enum.Material.SmoothPlastic, 0.18)
		ball(model, "CloudFront", 0.84, pearlBright, CFrame.new(-0.36, -0.2, 0.52), Enum.Material.Glass, 0.32)
		ball(model, "CloudBack", 0.88, pearlSoft, CFrame.new(0.42, -0.16, -0.48), Enum.Material.Glass, 0.32)
		ball(model, "CloudBase", Vector3.new(1.62, 0.68, 1.18), pearlSoft, CFrame.new(0, -0.34, 0.02), Enum.Material.SmoothPlastic, 0.14)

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
			ball(model, "WindTip", 0.2, star.SecondaryColor, tilt * CFrame.new(math.cos(tipAngle) * arcRadius, 0, math.sin(tipAngle) * arcRadius))
		end

		emitter(core, {
			Color = ColorSequence.new(star.SecondaryColor),
			Rate = 4,
			Size = NumberSequence.new(0.9, 1.6),
			Transparency = NumberSequence.new(0.75, 1),
			Speed = NumberRange.new(0.2, 0.6),
			Lifetime = NumberRange.new(2, 3),
		})
		light(core, star.AuraColor, 10, 1)
	end,

	-- Rare: faceted boreal aurora crystal + glass shell + 2 satellite crystals + tilted aurora ribbon
	BorealShard = function(model, core, star)
		local tilt = CFrame.Angles(0, math.rad(45), math.rad(12))
		local auroraViolet = Color3.fromRGB(168, 132, 255)

		-- Main faceted crystal + translucent glass shell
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

		emitter(core, { Color = ColorSequence.new(star.AuraColor, star.SecondaryColor), Rate = 10, Size = NumberSequence.new(0.22, 0) })
		light(core, star.AuraColor, 12, 1.3)
	end,

	-- Rare: sculpted 3D solar flame with ember core, spiral crown of 6 flame tongues & thin solar ring
	SolsticeFlame = function(model, core, star)
		local deepEmber = Color3.fromRGB(238, 92, 62)
		local hotGold = star.SecondaryColor

		-- Ember core + bright solar heart + warm glass aura
		ball(model, "Ember", 1.06, star.AuraColor, CFrame.new(0, -0.26, 0))
		ball(model, "Heart", 0.72, hotGold, CFrame.new(0, -0.16, 0))
		ball(model, "EmberShell", 1.3, star.AuraColor, CFrame.new(0, -0.24, 0), Enum.Material.Glass, 0.54)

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

		-- Thin golden solar ring + 3 floating ember sparks
		ring(model, CFrame.new(0, -0.12, 0) * CFrame.Angles(math.rad(22), 0, math.rad(-14)), 1.68, 22, Vector3.new(0.08, 0.08, 0.36), hotGold, "SolarRing")
		for i = 1, 3 do
			local a = (i / 3) * math.pi * 2 + 0.4
			ball(model, "EmberSpark", 0.2, hotGold, CFrame.new(math.cos(a) * 1.35, 0.85 + i * 0.18, math.sin(a) * 1.35))
		end

		emitter(core, {
			Name = "Flame",
			Color = ColorSequence.new({
				ColorSequenceKeypoint.new(0, star.SecondaryColor),
				ColorSequenceKeypoint.new(0.5, star.AuraColor),
				ColorSequenceKeypoint.new(1, Color3.fromRGB(200, 70, 60)),
			}),
			Rate = 28,
			EmissionDirection = Enum.NormalId.Top,
			SpreadAngle = Vector2.new(18, 18),
			Speed = NumberRange.new(1.5, 3),
			Lifetime = NumberRange.new(0.5, 0.9),
			Size = NumberSequence.new({
				NumberSequenceKeypoint.new(0, 0.6),
				NumberSequenceKeypoint.new(0.4, 0.9),
				NumberSequenceKeypoint.new(1, 0),
			}),
			Transparency = NumberSequence.new(0.2, 1),
		})
		emitter(core, { Name = "Embers", Color = ColorSequence.new(star.SecondaryColor), Rate = 6, Acceleration = Vector3.new(0, 2, 0) })
		light(core, star.AuraColor, 14, 1.6)
	end,

	-- Epic: cosmic orb inside translucent glass + forcefield nebula veils, dust rings & mini-stars
	NebulaVeil = function(model, core, star)
		local starCyan = Color3.fromRGB(162, 218, 255)

		ball(model, "Orb", 1.12, star.AuraColor, O)
		gem(model, O, 0.86, 1.5, star.SecondaryColor, star.AuraColor)

		-- Translucent Glass veils so the nebula envelope shines cleanly inside ViewportFrames
		ball(model, "GlassVeilInner", Vector3.new(2.25, 1.65, 2.25), star.SecondaryColor, CFrame.Angles(0.32, 0.2, 0.18), Enum.Material.Glass, 0.55)
		ball(model, "GlassVeilOuter", Vector3.new(2.85, 2.05, 2.65), star.AuraColor, CFrame.Angles(-0.24, 0.85, -0.15), Enum.Material.Glass, 0.62)

		-- Shimmering ForceField shells for the 3D world
		ball(model, "Veil", Vector3.new(2.6, 2.0, 2.6), star.SecondaryColor, CFrame.Angles(0.3, 0, 0.2), Enum.Material.ForceField, 0.25)
		ball(model, "VeilOuter", Vector3.new(3.25, 2.35, 2.95), star.AuraColor, CFrame.Angles(-0.2, 0.8, 0), Enum.Material.ForceField, 0.48)

		-- Crossed cosmic dust rings
		ring(model, CFrame.Angles(math.rad(28), math.rad(15), math.rad(-12)), 1.95, 22, Vector3.new(0.1, 0.08, 0.42), star.SecondaryColor, "NebulaRing")
		ring(model, CFrame.Angles(math.rad(-34), math.rad(-25), math.rad(22)), 2.22, 24, Vector3.new(0.08, 0.08, 0.4), starCyan, "NebulaRing")

		-- Six orbiting mini-stars nestled in the nebula
		for i = 1, 6 do
			local a = (i / 6) * math.pi * 2
			local r = 1.65 + (i % 2) * 0.48
			local y = ((i % 3) - 1) * 0.55
			local col = if i % 3 == 0 then starCyan elseif i % 2 == 0 then star.SecondaryColor else Color3.fromRGB(255, 232, 186)
			gem(model, CFrame.new(math.cos(a) * r, y, math.sin(a) * r), 0.24, 0.36, col, star.AuraColor)
		end

		emitter(core, {
			Color = ColorSequence.new(star.AuraColor, star.SecondaryColor),
			Rate = 6,
			Size = NumberSequence.new(1.2, 2.2),
			Transparency = NumberSequence.new(0.7, 1),
			Speed = NumberRange.new(0.1, 0.4),
			Lifetime = NumberRange.new(2.5, 4),
			RotSpeed = NumberRange.new(-20, 20),
		})
		emitter(core, { Color = ColorSequence.new(Color3.new(1, 1, 1)), Rate = 8, Size = NumberSequence.new(0.12, 0) })
		light(core, star.AuraColor, 16, 1.6)
	end,

	-- Epic: dark eclipse sun with crisp crimson corona rim & golden spiked crown
	EclipseCrown = function(model, core, star)
		ball(model, "Corona", 2.22, star.AuraColor, O, Enum.Material.Neon, 0.52)
		ball(model, "CoronaGlass", 1.92, star.AuraColor, O, Enum.Material.Glass, 0.54)
		ball(model, "Eclipse", 1.56, Color3.fromRGB(24, 14, 38), O, Enum.Material.SmoothPlastic)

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
		ring(model, CFrame.Angles(math.rad(-24), 0, math.rad(12)), 1.88, 24, Vector3.new(0.09, 0.09, 0.42), star.AuraColor, "EclipseRim")

		emitter(core, { Color = ColorSequence.new(star.AuraColor, star.SecondaryColor), Rate = 12, Speed = NumberRange.new(1, 2) })
		light(core, star.AuraColor, 16, 1.8)
	end,

	-- Legendary: royal five-point 3D star with dual halos and faceted attendant gems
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
		ball(model, "Heart", 1.06, star.AuraColor, O)
		ball(model, "HeartShell", 1.32, star.SecondaryColor, O, Enum.Material.Glass, 0.5)
		ring(model, CFrame.Angles(math.rad(90), 0, 0) * CFrame.new(0, 0.25, 0), 2.08, 24, Vector3.new(0.12, 0.12, 0.4), star.SecondaryColor, "Halo")
		ring(model, CFrame.Angles(math.rad(28), math.rad(12), math.rad(-16)), 2.28, 24, Vector3.new(0.09, 0.09, 0.38), richGold, "RoyalOrbit")
		for i = 1, 3 do
			local a = i * math.pi * 2 / 3
			local pos = CFrame.new(math.cos(a) * 2.48, math.sin(a * 2) * 0.42, math.sin(a) * 2.48)
			gem(model, pos, 0.42, 0.62, star.SecondaryColor, richGold)
		end
		emitter(core, { Color = ColorSequence.new(star.AuraColor, star.SecondaryColor), Rate = 16, Speed = NumberRange.new(1, 2.5) })
		light(core, star.AuraColor, 20, 2.2)
	end,

	-- Mythic: crystal heart with inner cyan prism, glass shell, crossed celestial orbits & satellites
	AstreiaHeart = function(model, core, star)
		ball(model, "LobeL", 1.24, star.AuraColor, CFrame.new(-0.48, 0.3, 0))
		ball(model, "LobeR", 1.24, star.AuraColor, CFrame.new(0.48, 0.3, 0))
		block(model, "Part", "Point", Vector3.new(1.24, 1.24, 1.02), star.AuraColor, CFrame.new(0, -0.32, 0) * CFrame.Angles(0, 0, math.rad(45)))
		gem(model, CFrame.new(0, 0.04, 0), 0.72, 1.12, star.SecondaryColor, star.AuraColor)
		ball(model, "Shell", Vector3.new(2.75, 2.55, 1.9), star.SecondaryColor, CFrame.new(0, 0.05, 0), Enum.Material.Glass, 0.56)
		ring(model, CFrame.Angles(math.rad(72), 0, 0), 2.02, 22, Vector3.new(0.11, 0.11, 0.44), star.SecondaryColor, "Orbit")
		ring(model, CFrame.Angles(math.rad(-58), math.rad(40), 0), 2.3, 22, Vector3.new(0.1, 0.1, 0.4), star.AuraColor, "Orbit")
		for i = 1, 4 do
			local a = (i / 4) * math.pi * 2 + math.pi / 4
			local satCf = CFrame.Angles(math.rad(72), 0, 0) * CFrame.new(math.cos(a) * 2.02, 0, math.sin(a) * 2.02)
			gem(model, satCf, 0.28, 0.42, if i % 2 == 0 then star.SecondaryColor else Color3.fromRGB(255, 232, 246), star.AuraColor)
		end
		emitter(core, {
			Name = "Pulse",
			Color = ColorSequence.new(star.AuraColor),
			Rate = 1.5,
			Speed = NumberRange.new(0),
			Size = NumberSequence.new(1.5, 6),
			Transparency = NumberSequence.new(0.6, 1),
			Lifetime = NumberRange.new(1.2),
			LockedToPart = true,
		})
		emitter(core, { Color = ColorSequence.new(star.AuraColor, star.SecondaryColor), Rate = 22, Speed = NumberRange.new(1.5, 3) })
		light(core, star.AuraColor, 24, 2.6)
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
-- 4. Companion spirit
-- ============================================================================

export type Companion = {
	Model: Model,
	Update: (rootCFrame: CFrame, dt: number, t: number) -> (),
	React: (kind: string) -> (),
	SetColors: (main: Color3, accent: Color3) -> (),
	-- Only the sculpted Lumi has quality tiers ("high", "medium", "low").
	SetQuality: ((quality: string) -> ())?,
	Destroy: () -> (),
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
-- Bloom turns large Neon surfaces pure white: only these small accents glow.
local COMPANION_NEON: { [string]: boolean } = { Bud = true, Shine = true, Tail = true, EyeShine = true }
-- Parts tinted with the companion's main colour (procedural and imported names).
local COMPANION_SKIN: { [string]: boolean } = { Body = true, Base = true, Ear = true, Arm = true, Ears = true, Antenna = true, Tail = true }

-- Light aura colours would read as white at night: keep the hue, deepen it.
-- Tuned in game: paler values bloom to near-white at twilight.
local function bodyTint(c: Color3): Color3
	local h, s, v = c:ToHSV()
	return Color3.fromHSV(h, math.max(s, 0.68), math.min(v, 0.72))
end

local function spiritLight(c: Color3): Color3
	return c:Lerp(Color3.fromRGB(255, 244, 228), 0.5)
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

	-- Only restyle Blender convention parts (<Part>_<Material>) so custom textured
	-- per-star models (e.g. AstreiaCompanion_<StarId>) preserve their own artwork.
	local matte = Enum.Material.SmoothPlastic
	for _, d in imported:GetDescendants() do
		if d:IsA("BasePart") then
			local prefix, suffix = string.match(d.Name, "^([%a]+)_([%a]+)")
			if prefix and suffix and IMPORT_MATERIALS[suffix] then
				if not COMPANION_NEON[prefix] then
					d.Material = matte
				end
				if prefix == "Tail" then
					d.Material = matte
					d.Transparency = 0.15
				end
			end
		end
	end

	local destroyed = false

	local function applyImportedTint(newMain: Color3, newAccent: Color3)
		if destroyed then
			return
		end
		local newSkin = bodyTint(newMain)
		for _, d in imported:GetDescendants() do
			if d:IsA("BasePart") then
				local prefix, suffix = string.match(d.Name, "^([%a]+)_([%a]+)")
				if prefix and suffix and IMPORT_MATERIALS[suffix] then
					if COMPANION_SKIN[prefix] then
						d.Color = newSkin
					elseif prefix == "Bud" then
						d.Color = newAccent
					end
				end
			elseif d:IsA("Trail") then
				d.Color = ColorSequence.new(newMain, newAccent)
			elseif d:IsA("ParticleEmitter") and d.Name == "Sparkle" then
				d.Color = ColorSequence.new(newAccent, newMain)
			elseif d:IsA("PointLight") and d.Name == "SpiritLight" then
				d.Color = spiritLight(newMain)
			end
		end
	end

	local t0 = make("Attachment", { Name = "TailTop", Position = Vector3.new(0, 0.25, 0.6), Parent = corePart })
	local t1 = make("Attachment", { Name = "TailBottom", Position = Vector3.new(0, -0.45, 0.6), Parent = corePart })
	make("Trail", {
		Name = "Tail",
		Attachment0 = t0,
		Attachment1 = t1,
		Color = ColorSequence.new(mainColor, accentColor),
		LightEmission = 1,
		LightInfluence = 0,
		Lifetime = 0.8,
		Transparency = NumberSequence.new(0.5, 1),
		WidthScale = NumberSequence.new(1, 0),
		Parent = corePart,
	})
	local sparkle = emitter(corePart, {
		Name = "Sparkle",
		Color = ColorSequence.new(accentColor, mainColor),
		Rate = 6,
		Size = NumberSequence.new(0.18, 0),
	})
	local glowPoint = make("Attachment", { Name = "SpiritGlow", Position = Vector3.new(0, 2.2, -1.9), Parent = corePart })
	make("PointLight", { Name = "SpiritLight", Color = spiritLight(mainColor), Range = 9, Brightness = 0.55, Shadows = false, Parent = glowPoint })

	local reaction: { kind: string, start: number }? = nil
	local current: CFrame? = nil
	local yawOffset = imported:GetAttribute("YawDegrees")
	local baseRot = if type(yawOffset) == "number" and isFiniteNumber(yawOffset)
		then CFrame.Angles(0, math.rad(yawOffset), 0)
		else CFrame.identity

	applyImportedTint(mainColor, accentColor)
	imported.Parent = parent or Workspace

	local companion: Companion = {
		Model = imported,
		Update = function(rootCFrame: CFrame, dt: number, t: number)
			if destroyed or not imported.Parent or not isValidCFrame(rootCFrame) then
				return
			end
			local safeDt = if isFiniteNumber(dt) and dt >= 0 then dt else 0
			local safeT = if isFiniteNumber(t) then t else os.clock()
			local now = os.clock()
			local target = rootCFrame * CFrame.new(3.4, -0.7 + math.sin(safeT * 2.4) * 0.22, 1.4)
			local pos = target.Position
			if current == nil then
				current = target
			end
			local alpha = 1 - math.exp(-safeDt * 4.5)
			local newPos = (current :: CFrame).Position:Lerp(pos, alpha)
			current = CFrame.new(newPos)

			local extraY, spin, droop, shiver = 0, 0, 0, 0
			if reaction then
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
			local tilt = CFrame.Angles(math.sin(safeT * 1.7) * 0.15 - droop, spin, math.sin(safeT * 2.1) * 0.12)
			local cf = CFrame.lookAt(newPos, newPos + look) * CFrame.new(shiver, extraY - droop * 0.4, 0) * tilt * baseRot
			imported:PivotTo(cf)
		end,
		React = function(kind: string)
			if destroyed or not imported.Parent then
				return
			end
			reaction = { kind = kind, start = os.clock() }
			if kind == "Happy" and sparkle and sparkle.Parent then
				sparkle:Emit(20)
			end
		end,
		SetColors = function(newMain: Color3, newAccent: Color3)
			if destroyed or not imported.Parent then
				return
			end
			applyImportedTint(newMain, newAccent)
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
		Update = function(rootCFrame: CFrame, dt: number, t: number)
			current.Update(rootCFrame, dt, t)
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
	--   4. Procedural Lumi fallback (always succeeds, 0 external dependency)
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

	-- ~3.5 studs bunny spirit, floats beside the player near the ground. Large
	-- surfaces are matte, tinted with the companion's colour; the glow comes
	-- from a soft light in front of the face, a faint halo and Neon accents.
	local skin = bodyTint(mainColor)
	local matte = Enum.Material.SmoothPlastic

	local mountedMesh: Model? = nil
	local bud: BasePart? = nil
	local antennaPivot = CFrame.new(0, 2.2, 0.05)

	local rawMesh = AssetModels.TryCloneImported(COMPANION_MESH)
	if rawMesh then
		local meshOk, meshBud, meshAntennaPivot = pcall(function(): (BasePart?, CFrame)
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
					remainingParts += 1
					local name = string.match(d.Name, "^(%a+)_") or d.Name
					d.Anchored = true
					d.CanCollide = false
					d.CanQuery = false
					d.CanTouch = false
					d.CastShadow = false
					d.Massless = true
					if not COMPANION_NEON[name] then
						d.Material = matte
					end
					if name == "Tail" then
						d.Material = matte
						d.Transparency = 0.15
					elseif name == "Antenna" then
						-- Sway pivot at the antenna's base (top of the head).
						local candidate = CFrame.new(d.Position - Vector3.new(0, d.Size.Y / 2, 0))
						if isValidCFrame(candidate) then
							foundPivot = candidate
						end
					end
				end
			end
			if remainingParts == 0 then
				error("empty companion mesh after core removal")
			end
			local foundBud = rawMesh:FindFirstChild("Bud_Neon", true)
			local budPart: BasePart? = if foundBud and foundBud:IsA("BasePart") then foundBud else nil
			return budPart, foundPivot
		end)
		if meshOk then
			mountedMesh = rawMesh
			bud = meshBud
			antennaPivot = meshAntennaPivot
		else
			destroySafe(rawMesh)
		end
	end

	local glow: BasePart
	if mountedMesh then
		mountedMesh.Parent = model
		glow = ball(model, "Aura", Vector3.new(3.6, 3.5, 3.4), mainColor, CFrame.new(0, 0.1, 0.1), Enum.Material.ForceField, 0.75)
	else
		-- Body: a tall egg (head + torso in one) on a wider soft base
		ball(model, "Body", Vector3.new(2.2, 2.9, 2.0), skin, CFrame.new(0, 0.35, 0), matte)
		ball(model, "Base", Vector3.new(2.45, 1.5, 2.25), skin, CFrame.new(0, -0.75, 0.02), matte)
		glow = ball(model, "Aura", Vector3.new(3.3, 4.1, 3.1), mainColor, CFrame.new(0, 0.2, 0), Enum.Material.ForceField, 0.75)
		-- Lighter belly
		ball(model, "Belly", Vector3.new(1.1, 1.0, 0.3), Color3.fromRGB(255, 242, 224), CFrame.new(0, -0.35, -0.92), matte)
		for side = -1, 1, 2 do
			-- Small dark oval eyes, set wide, with a shine
			ball(model, "Eye", Vector3.new(0.2, 0.32, 0.1), Color3.fromRGB(26, 22, 44), CFrame.new(side * 0.36, 0.85, -0.95), matte)
			ball(model, "EyeShine", 0.07, Color3.new(1, 1, 1), CFrame.new(side * 0.36 + 0.04, 0.93, -1.0))
			ball(model, "Cheek", Vector3.new(0.22, 0.1, 0.06), Color3.fromRGB(255, 150, 196), CFrame.new(side * 0.6, 0.62, -0.88), matte)
			-- Long bunny ears (pivot at their base, see the "Ear" animation)
			ball(model, "Ear", Vector3.new(0.5, 1.55, 0.36), skin,
				CFrame.new(side * 0.42, 2.25, 0.08) * CFrame.Angles(math.rad(-8), 0, math.rad(-side * 14)), matte)
			ball(model, "EarInner", Vector3.new(0.26, 1.1, 0.1), Color3.fromRGB(255, 196, 218),
				CFrame.new(side * 0.44, 2.2, -0.08) * CFrame.Angles(math.rad(-8), 0, math.rad(-side * 14)), matte)
			-- Stubby arms
			ball(model, "Arm", Vector3.new(0.42, 0.75, 0.42), skin,
				CFrame.new(side * 1.08, -0.05, -0.25) * CFrame.Angles(0, 0, math.rad(side * 22)), matte)
		end
		-- Star bud floating above the head (keeps the old "antenna" sway)
		bud = ball(model, "Bud", 0.32, accentColor, CFrame.new(0, 3.25, 0.05))
		-- Wispy tail trail
		local t0 = make("Attachment", { Name = "TailTop", Position = Vector3.new(0, -0.6, 0.9), Parent = core })
		local t1 = make("Attachment", { Name = "TailBottom", Position = Vector3.new(0, -1.3, 0.9), Parent = core })
		make("Trail", {
			Name = "Tail",
			Attachment0 = t0,
			Attachment1 = t1,
			Color = ColorSequence.new(mainColor, accentColor),
			LightEmission = 1,
			LightInfluence = 0,
			Lifetime = 0.8,
			Transparency = NumberSequence.new(0.5, 1),
			WidthScale = NumberSequence.new(1, 0),
			Parent = core,
		})
	end
	if bud then
		light(bud, accentColor, 6, 0.8)
	end
	emitter(core, { Name = "Sparkle", Color = ColorSequence.new(accentColor, mainColor), Rate = 6, Size = NumberSequence.new(0.18, 0) })
	-- Spirit glow: a soft light above and in front of the face (a light inside
	-- the body would not reach its surface).
	local glowPoint = make("Attachment", { Name = "SpiritGlow", Position = Vector3.new(0, 2.2, -1.9), Parent = core })
	make("PointLight", { Name = "SpiritLight", Color = spiritLight(mainColor), Range = 9, Brightness = 0.55, Shadows = false, Parent = glowPoint })

	model.Parent = parent or Workspace

	-- Parts animated relative to the body (built at the origin, so their
	-- current CFrame is their local offset).
	type AnimPart = { part: BasePart, offset: CFrame, size: Vector3, kind: string }
	local anim: { AnimPart } = {}
	for _, d in model:GetDescendants() do
		if d:IsA("BasePart") then
			local name = string.match(d.Name, "^(%a+)_") or d.Name
			-- Imported eyes/ears are single meshes (both sides, eyes + mouth):
			-- they follow the body instead of blinking/wiggling per side.
			local kind = if name == "Eye" then "Eye"
				elseif name == "EyeShine" then "Shine"
				elseif name == "Aura" or (not mountedMesh and (name == "Body" or name == "Base")) then "Breathe"
				elseif name == "Bud" or name == "Antenna" then "Antenna"
				elseif name == "Ear" or name == "EarInner" then "Ear"
				elseif name == "Arm" then "Arm"
				else "Follow"
			table.insert(anim, { part = d, offset = d.CFrame, size = d.Size, kind = kind })
		end
	end
	local sparkle = core:FindFirstChild("Sparkle") :: ParticleEmitter?

	local ANTENNA_PIVOT = antennaPivot
	local nextBlink = os.clock() + 2 + math.random() * 3
	local blinkUntil = 0
	local reaction: { kind: string, start: number }? = nil

	local current: CFrame? = nil
	local companion: Companion = {
		Model = model,
		Update = function(rootCFrame: CFrame, dt: number, t: number)
			if not model.Parent or not isValidCFrame(rootCFrame) then
				return
			end
			local safeDt = if isFiniteNumber(dt) and dt >= 0 then dt else 0
			local safeT = if isFiniteNumber(t) then t else os.clock()
			local now = os.clock()
			-- Float beside the player near the ground (reference: walks at your side),
			-- bobbing gently, lagging softly behind.
			local target = rootCFrame * CFrame.new(3.4, -0.7 + math.sin(safeT * 2.4) * 0.22, 1.4)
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
			if reaction then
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
			local tilt = CFrame.Angles(math.sin(safeT * 1.7) * 0.15 - droop, spin, math.sin(safeT * 2.1) * 0.12)
			local cf = CFrame.lookAt(newPos, newPos + look) * CFrame.new(shiver, extraY - droop * 0.4, 0) * tilt
			model:PivotTo(cf)

			-- Blink every few seconds.
			if now >= nextBlink then
				blinkUntil = now + 0.14
				nextBlink = now + 2.5 + math.random() * 3.5
			end
			local eyeScale = if now < blinkUntil then 0.12 elseif reaction and reaction.kind == "Happy" then 0.55 else 1
			local breathe = 1 + math.sin(safeT * 2) * 0.04
			local sway = math.sin(safeT * 1.8) * 0.25 * antennaBoost
			local earWiggle = math.sin(safeT * 3.1) * 0.12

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
						local side = if a.offset.Position.X > 0 then 1 else -1
						-- Pivot at the ear base (just above the head).
						local base = CFrame.new(Vector3.new(a.offset.Position.X, 1.6, a.offset.Position.Z))
						local flop = if reaction and reaction.kind ~= "Happy" then 0.35 else 0
						a.part.CFrame = cf * base * CFrame.Angles(0, 0, (earWiggle + flop) * side) * base:Inverse() * a.offset
					elseif a.kind == "Arm" then
						local side = if a.offset.Position.X > 0 then 1 else -1
						local base = CFrame.new(Vector3.new(a.offset.Position.X * 0.8, 0.25, a.offset.Position.Z))
						local wave = math.sin(safeT * 2.6 + side) * 0.12 + (if reaction and reaction.kind == "Happy" then 0.6 else 0)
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
			if kind == "Happy" and sparkle and sparkle.Parent then
				sparkle:Emit(20)
			end
		end,
		SetColors = function(newMain: Color3, newAccent: Color3)
			if not model.Parent then
				return
			end
			local newSkin = bodyTint(newMain)
			if glow.Parent then
				glow.Color = newMain
			end
			if bud and bud.Parent then
				bud.Color = newAccent
			end
			for _, d in model:GetDescendants() do
				if d:IsA("BasePart") and COMPANION_SKIN[string.match(d.Name, "^(%a+)_") or d.Name] then
					d.Color = newSkin
				elseif d:IsA("Trail") then
					d.Color = ColorSequence.new(newMain, newAccent)
				elseif d:IsA("PointLight") and d.Name == "SpiritLight" then
					d.Color = spiritLight(newMain)
				end
			end
		end,
		Destroy = function()
			destroySafe(model)
		end,
	}
	companion.SetColors(mainColor, accentColor)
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
