--!strict
--[[
	ASTREIA - Star visuals (Phase 4 + Celestial Constellation pass)
	Local-only dressing for the server's star anchors (Workspace.SpawnedStars):
	  - Shooting-star fall: on StarSpawned, a comet with a trail falls from the
	    sky to the anchor; the anchor is hidden until impact.
	  - Idle: gentle bob + slow spin + lightweight celestial mini-constellation
	    (3 orbiting luminous stars linked by ultra-thin Beams, soft internal
	    PointLight & rising stardust, zero soap-bubble spheres).
	  - Epic+: vertical light pillar visible from far away (taller for
	    Legendary / Mythic), so rare stars read across the archipelago.
	Nothing here is replicated; the server keeps owning the anchors.
]]

local Debris = game:GetService("Debris")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Types = require(Shared:WaitForChild("Types"))
local Remotes = require(Shared:WaitForChild("Remotes"))

local Modules = script.Parent:WaitForChild("Modules")
local UIUtil = require(Modules:WaitForChild("UIUtil"))
local SoundIds = require(Modules:WaitForChild("SoundIds"))
local Settings = require(Modules:WaitForChild("Settings"))
local WorldAssets = require(Modules:WaitForChild("WorldAssets"))

-- Unique 3D star models from src/world/AssetModels (if replicated).
-- Resolved once before decorating, so every star gets its model.
local AssetModels: any = WorldAssets.get()

local create = UIUtil.create

-- Approved Roblox texture asset IDs
local TEX_FOUR_POINT = "rbxassetid://102648375149008"
local TEX_SPARKLE = "rbxassetid://117030931093084"
local TEX_RIBBON = "rbxassetid://104224046703361"

local GOLD_CHAMPAGNE = Color3.fromRGB(242, 207, 126)

local FALL_SECONDS = 1.15
local FALL_OFFSET = Vector3.new(60, 170, 35)
local BOB_HEIGHT = 0.5
local CULL_DISTANCE = 110
local CULL_DISTANCE_SQ = CULL_DISTANCE * CULL_DISTANCE

local spawnedFolder = Workspace:WaitForChild("SpawnedStars")

-- Local folder for everything we create in the world.
local fxFolder = create("Folder", { Name = "AstreiaStarFX", Parent = Workspace })

type ConstellationNode = {
	att: Attachment,
	gui: BillboardGui,
	radius: number,
	speed: number,
	phase: number,
	yAmp: number,
	tiltZ: number,
}

type Decorated = {
	anchor: BasePart,
	base: CFrame,
	phase: number,
	constellationHub: BasePart,
	nodes: { ConstellationNode },
	beams: { Beam },
	glowLight: PointLight,
	dustEmitter: ParticleEmitter,
	pillar: BasePart?,
	model: Model?,
	hidden: boolean,
	culled: boolean,
}
local decorated: { [BasePart]: Decorated } = {}
local pendingFalls: { [string]: boolean } = {} -- InstanceIds announced by StarSpawned

local function playWorldSound(key: string, parent: Instance)
	local id = (SoundIds.World :: any)[key]
	if type(id) ~= "string" or id == "" then
		return
	end
	local sound = create("Sound", {
		SoundId = id,
		RollOffMaxDistance = 250,
		Volume = 0.8,
		Parent = parent,
	})
	sound:Play()
	Debris:AddItem(sound, 6)
end

local function starOf(anchor: BasePart): (Types.StarConfig?, number)
	local starId = anchor:GetAttribute("StarId")
	local star = if type(starId) == "string" then Config.StarsById[starId :: any] else nil
	local rarity = star and Config.RaritiesById[star.Rarity]
	return star, if rarity then rarity.Order else 1
end

local function setConstellationActive(entry: Decorated, active: boolean)
	if entry.glowLight.Parent then
		entry.glowLight.Enabled = active
	end
	if entry.dustEmitter.Parent then
		entry.dustEmitter.Enabled = active
	end
	for _, beam in entry.beams do
		if beam.Parent then
			beam.Enabled = active
		end
	end
	for _, node in entry.nodes do
		if node.gui.Parent then
			node.gui.Enabled = active
		end
	end
end

local function setHidden(entry: Decorated, hidden: boolean)
	entry.hidden = hidden
	-- With a 3D model, the plain server ball stays hidden; the model shows instead.
	entry.anchor.LocalTransparencyModifier = if hidden or entry.model then 1 else 0
	if entry.model then
		entry.model.Parent = if hidden then nil else fxFolder
	end
	entry.constellationHub.Parent = if hidden then nil else fxFolder
	setConstellationActive(entry, (not hidden) and (not entry.culled))
	for _, child in entry.anchor:GetDescendants() do
		if child:IsA("PointLight") or child:IsA("ParticleEmitter") then
			child.Enabled = not hidden
		end
	end
	if entry.pillar then
		entry.pillar.Transparency = if hidden then 1 else 0.6
	end
end

local function buildStarConstellation(
	anchor: BasePart,
	starConfig: Types.StarConfig,
	phase: number
): (BasePart, { ConstellationNode }, { Beam }, PointLight, ParticleEmitter)
	local hub: Part = create("Part", {
		Name = "StarConstellationHub",
		Transparency = 1,
		Size = Vector3.one * 0.2,
		Anchored = true,
		CanCollide = false,
		CanQuery = false,
		CanTouch = false,
		CastShadow = false,
		Massless = true,
		CFrame = anchor.CFrame,
		Parent = fxFolder,
	})

	local baseRadius = math.clamp(anchor.Size.X * 0.85, 1.55, 2.35)
	local nodeColors = {
		GOLD_CHAMPAGNE,
		starConfig.SecondaryColor,
		starConfig.AuraColor:Lerp(Color3.fromRGB(255, 245, 215), 0.35),
	}
	local nodeSpecs = {
		{ radius = baseRadius * 1.04, speed = 0.64, phaseOffset = 0.0, yAmp = 0.42, tiltZ = 0.26 },
		{ radius = baseRadius * 0.94, speed = 0.56, phaseOffset = (math.pi * 2) / 3, yAmp = 0.36, tiltZ = -0.22 },
		{ radius = baseRadius * 1.08, speed = 0.60, phaseOffset = (math.pi * 4) / 3, yAmp = 0.46, tiltZ = 0.18 },
	}

	local nodes: { ConstellationNode } = {}
	for i, spec in nodeSpecs do
		local a = phase + spec.phaseOffset
		local initPos = Vector3.new(
			math.cos(a) * spec.radius,
			math.sin(a * 1.2) * spec.yAmp,
			math.sin(a) * spec.radius
		)
		local att: Attachment = create("Attachment", {
			Name = "ConstellationStar" .. i,
			Position = initPos,
			Parent = hub,
		})
		local gui: BillboardGui = create("BillboardGui", {
			Name = "StarNodeIcon",
			Adornee = att,
			Size = UDim2.fromScale(0.32, 0.32),
			LightInfluence = 0,
			AlwaysOnTop = false,
			MaxDistance = CULL_DISTANCE + 10,
			Parent = att,
		})
		create("ImageLabel", {
			Name = "Star",
			BackgroundTransparency = 1,
			Size = UDim2.fromScale(1, 1),
			Image = TEX_FOUR_POINT,
			ImageColor3 = nodeColors[i],
			Parent = gui,
		})
		table.insert(nodes, {
			att = att,
			gui = gui,
			radius = spec.radius,
			speed = spec.speed,
			phase = phase + spec.phaseOffset,
			yAmp = spec.yAmp,
			tiltZ = spec.tiltZ,
		})
	end

	local beams: { Beam } = {}
	local edges = { { 1, 2 }, { 2, 3 }, { 3, 1 } }
	local beamColor = ColorSequence.new(GOLD_CHAMPAGNE, starConfig.AuraColor)
	local beamTransparency = NumberSequence.new(0.45)
	for i, edge in edges do
		local beam: Beam = create("Beam", {
			Name = "ConstellationBeam" .. i,
			Attachment0 = nodes[edge[1]].att,
			Attachment1 = nodes[edge[2]].att,
			Width0 = 0.03,
			Width1 = 0.03,
			Transparency = beamTransparency,
			Color = beamColor,
			LightEmission = 1,
			LightInfluence = 0,
			FaceCamera = true,
			Texture = TEX_RIBBON,
			TextureSpeed = 0.3,
			TextureLength = 2,
			Parent = hub,
		})
		table.insert(beams, beam)
	end

	local glowLight: PointLight = create("PointLight", {
		Name = "StarSoftLight",
		Color = starConfig.AuraColor:Lerp(Color3.fromRGB(255, 240, 204), 0.3),
		Brightness = 0.75,
		Range = 5.5,
		Shadows = false,
		Parent = hub,
	})

	local dustEmitter: ParticleEmitter = create("ParticleEmitter", {
		Name = "StarDust",
		Texture = TEX_SPARKLE,
		Color = ColorSequence.new(GOLD_CHAMPAGNE, starConfig.SecondaryColor),
		Rate = 5,
		Size = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0),
			NumberSequenceKeypoint.new(0.3, 0.12),
			NumberSequenceKeypoint.new(1, 0),
		}),
		Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0.2),
			NumberSequenceKeypoint.new(0.5, 0.12),
			NumberSequenceKeypoint.new(1, 1),
		}),
		Lifetime = NumberRange.new(1.1, 1.8),
		Speed = NumberRange.new(0.15, 0.4),
		Acceleration = Vector3.new(0, 0.6, 0),
		SpreadAngle = Vector2.new(35, 35),
		LightEmission = 1,
		LightInfluence = 0,
		Parent = hub,
	})

	return hub, nodes, beams, glowLight, dustEmitter
end

local function playFall(entry: Decorated, star: Types.StarConfig, order: number)
	setHidden(entry, true)
	local target = entry.base.Position
	local start = target + FALL_OFFSET

	local comet: Part = create("Part", {
		Name = "Comet",
		Shape = Enum.PartType.Ball,
		Material = Enum.Material.Neon,
		Color = star.AuraColor,
		Size = Vector3.one * (1.4 + order * 0.15),
		Anchored = true,
		CanCollide = false,
		CanQuery = false,
		CanTouch = false,
		CastShadow = false,
		CFrame = CFrame.new(start),
		Parent = fxFolder,
	})
	local a0 = create("Attachment", { Position = Vector3.new(0, 0.6, 0), Parent = comet })
	local a1 = create("Attachment", { Position = Vector3.new(0, -0.6, 0), Parent = comet })
	create("Trail", {
		Attachment0 = a0,
		Attachment1 = a1,
		Color = ColorSequence.new(star.SecondaryColor, star.AuraColor),
		LightEmission = 1,
		LightInfluence = 0,
		Lifetime = 0.55,
		Transparency = NumberSequence.new(0, 1),
		WidthScale = NumberSequence.new(1, 0),
		FaceCamera = true,
		Texture = TEX_RIBBON,
		Parent = comet,
	})
	create("PointLight", { Color = star.AuraColor, Brightness = 2.4, Range = 14, Shadows = false, Parent = comet })
	playWorldSound("StarFall", comet)

	local tween = TweenService:Create(comet, TweenInfo.new(FALL_SECONDS, Enum.EasingStyle.Quad, Enum.EasingDirection.In), {
		CFrame = CFrame.new(target),
	})
	tween:Play()
	tween.Completed:Wait()

	-- Impact: stardust ring puff + sound.
	local impact = create("Attachment", { Parent = comet })
	local puff: ParticleEmitter = create("ParticleEmitter", {
		Texture = TEX_SPARKLE,
		Color = ColorSequence.new(star.AuraColor, star.SecondaryColor),
		LightEmission = 1,
		LightInfluence = 0,
		Size = NumberSequence.new(0.55, 0),
		Transparency = NumberSequence.new(0, 1),
		Lifetime = NumberRange.new(0.5, 0.9),
		Speed = NumberRange.new(10, 18),
		SpreadAngle = Vector2.new(10, 180),
		EmissionDirection = Enum.NormalId.Top,
		Drag = 5,
		Rate = 0,
		Parent = impact,
	})
	puff:Emit(20 + order * 6)
	comet.Transparency = 1
	playWorldSound("StarLand", comet)
	Debris:AddItem(comet, 1.5)

	if entry.anchor.Parent then
		setHidden(entry, false)
		if entry.dustEmitter.Parent then
			entry.dustEmitter:Emit(10)
		end
	end
end

local function decorate(instance: Instance)
	if not instance:IsA("BasePart") or decorated[instance] then
		return
	end
	local anchor = instance
	local star, order = starOf(anchor)
	if not star then
		anchor:GetAttributeChangedSignal("StarId"):Wait()
		star, order = starOf(anchor)
		if not star then
			return
		end
	end
	local starConfig = star :: Types.StarConfig
	local phase = math.random() * math.pi * 2

	local hub, nodes, beams, glowLight, dustEmitter = buildStarConstellation(anchor, starConfig, phase)

	local pillar: Part? = nil
	if order >= 4 then
		local height = if order >= 6 then 420 elseif order >= 5 then 300 else 140
		pillar = create("Part", {
			Name = "Pillar",
			Shape = Enum.PartType.Cylinder,
			Material = Enum.Material.Neon,
			Color = starConfig.AuraColor,
			Transparency = 0.6,
			-- Cylinder axis is X: rotate it upright.
			Size = Vector3.new(height, 0.7 + (order - 4) * 0.35, 0.7 + (order - 4) * 0.35),
			CFrame = CFrame.new(anchor.Position + Vector3.new(0, height / 2, 0)) * CFrame.Angles(0, 0, math.rad(90)),
			Anchored = true,
			CanCollide = false,
			CanQuery = false,
			CanTouch = false,
			CastShadow = false,
			Parent = fxFolder,
		})
	end

	local starModel: Model? = nil
	if AssetModels then
		local ok, built = pcall(AssetModels.BuildStar, starConfig.Id, { anchored = true, cframe = anchor.CFrame })
		if ok and built then
			starModel = built
			built.Parent = fxFolder
			anchor.LocalTransparencyModifier = 1
		end
	end

	local entry: Decorated = {
		anchor = anchor,
		base = anchor.CFrame,
		phase = phase,
		constellationHub = hub,
		nodes = nodes,
		beams = beams,
		glowLight = glowLight,
		dustEmitter = dustEmitter,
		pillar = pillar,
		model = starModel,
		hidden = false,
		culled = false,
	}
	decorated[anchor] = entry

	anchor.AncestryChanged:Connect(function(_, parent)
		if parent == nil then
			decorated[anchor] = nil
			if starModel then
				starModel:Destroy()
			end
			setConstellationActive(entry, false)
			Debris:AddItem(hub, 0.2)
			if pillar then
				TweenService:Create(pillar, TweenInfo.new(0.8), { Transparency = 1 }):Play()
				Debris:AddItem(pillar, 0.9)
			end
		end
	end)

	local instanceId = anchor:GetAttribute("StarInstanceId")
	local key = if type(instanceId) == "string" then instanceId else anchor.Name
	if pendingFalls[key] and not Settings.reducedMotion() then
		pendingFalls[key] = nil
		task.spawn(playFall, entry, starConfig, order)
	end
end

-- StarSpawned can arrive before or after the anchor replicates.
Remotes.GetEvent("StarSpawned").OnClientEvent:Connect(function(payload: Types.ActiveStarData)
	if type(payload) ~= "table" or type(payload.InstanceId) ~= "string" then
		return
	end
	for anchor, entry in decorated do
		local id = anchor:GetAttribute("StarInstanceId")
		if id == payload.InstanceId or anchor.Name == payload.InstanceId then
			if not Settings.reducedMotion() then
				local star, order = starOf(anchor)
				if star then
					task.spawn(playFall, entry, star, order)
				end
			end
			return
		end
	end
	pendingFalls[payload.InstanceId] = true
	task.delay(5, function()
		pendingFalls[payload.InstanceId] = nil
	end)
end)

spawnedFolder.ChildAdded:Connect(function(child)
	task.defer(decorate, child)
end)
for _, child in spawnedFolder:GetChildren() do
	task.spawn(decorate, child)
end

-- Idle motion: bob, spin, 3-star orbital mini-constellation, pillar shimmer (with 110-stud camera culling).
RunService.RenderStepped:Connect(function()
	local t = os.clock()
	local calm = Settings.reducedMotion()
	local orbitClock = if calm then t * 0.35 else t
	local camera = Workspace.CurrentCamera
	local camPos: Vector3? = if camera then camera.CFrame.Position else nil

	for anchor, entry in decorated do
		if entry.hidden then
			continue
		end

		local isFar = false
		if camPos then
			local diff = entry.base.Position - camPos
			isFar = (diff.X * diff.X + diff.Y * diff.Y + diff.Z * diff.Z) > CULL_DISTANCE_SQ
		end

		if isFar then
			if not entry.culled then
				entry.culled = true
				setConstellationActive(entry, false)
			end
			continue
		elseif entry.culled then
			entry.culled = false
			setConstellationActive(entry, true)
		end

		local offset = if calm then 0 else math.sin(t * 1.6 + entry.phase) * BOB_HEIGHT
		local bobPos = entry.base.Position + Vector3.new(0, offset, 0)
		local cf = entry.base * CFrame.new(0, offset, 0) * CFrame.Angles(0, t * 0.8 + entry.phase, 0)
		anchor.CFrame = cf
		entry.constellationHub.CFrame = CFrame.new(bobPos)

		for _, node in entry.nodes do
			local a = orbitClock * node.speed + node.phase
			local x = math.cos(a) * node.radius
			local z = math.sin(a) * node.radius
			local y = math.sin(a * 1.2) * node.yAmp + x * node.tiltZ
			node.att.Position = Vector3.new(x, y, z)
		end

		if entry.model then
			entry.model:PivotTo(cf)
		end
		if entry.pillar then
			entry.pillar.Transparency = 0.6 + math.sin(t * 2 + entry.phase) * 0.12
		end
	end
end)
