--!strict
--[[
	ASTREIA - Star visuals (Phase 4)
	Local-only dressing for the server's star anchors (Workspace.SpawnedStars):
	  - Shooting-star fall: on StarSpawned, a comet with a trail falls from the
	    sky to the anchor; the anchor is hidden until impact.
	  - Idle: gentle bob + slow spin + soft neon halo for every star.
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

local FALL_SECONDS = 1.15
local FALL_OFFSET = Vector3.new(60, 170, 35)
local BOB_HEIGHT = 0.5

local spawnedFolder = Workspace:WaitForChild("SpawnedStars")

-- Local folder for everything we create in the world.
local fxFolder = create("Folder", { Name = "AstreiaStarFX", Parent = Workspace })

type Decorated = {
	anchor: BasePart,
	base: CFrame,
	phase: number,
	halo: BasePart,
	pillar: BasePart?,
	model: Model?,
	hidden: boolean,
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

local function setHidden(entry: Decorated, hidden: boolean)
	entry.hidden = hidden
	-- With a 3D model, the plain server ball stays hidden; the model shows instead.
	entry.anchor.LocalTransparencyModifier = if hidden or entry.model then 1 else 0
	if entry.model then
		entry.model.Parent = if hidden then nil else fxFolder
	end
	entry.halo.Transparency = if hidden then 1 else (if entry.model then 0.95 else 0.85)
	for _, child in entry.anchor:GetDescendants() do
		if child:IsA("PointLight") or child:IsA("ParticleEmitter") then
			child.Enabled = not hidden
		end
	end
	if entry.pillar then
		entry.pillar.Transparency = if hidden then 1 else 0.6
	end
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
		Parent = comet,
	})
	create("PointLight", { Color = star.AuraColor, Brightness = 3, Range = 16, Parent = comet })
	playWorldSound("StarFall", comet)

	local tween = TweenService:Create(comet, TweenInfo.new(FALL_SECONDS, Enum.EasingStyle.Quad, Enum.EasingDirection.In), {
		CFrame = CFrame.new(target),
	})
	tween:Play()
	tween.Completed:Wait()

	-- Impact: ring puff + flash light.
	local impact = create("Attachment", { Parent = comet })
	local puff: ParticleEmitter = create("ParticleEmitter", {
		Color = ColorSequence.new(star.AuraColor, star.SecondaryColor),
		LightEmission = 1,
		LightInfluence = 0,
		Size = NumberSequence.new(0.6, 0),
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
		-- Pop the halo in.
		entry.halo.Size = Vector3.one * 0.5
		TweenService:Create(entry.halo, TweenInfo.new(0.5, Enum.EasingStyle.Back), {
			Size = Vector3.one * (entry.anchor.Size.X * 1.5),
		}):Play()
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

	local halo: Part = create("Part", {
		Name = "Halo",
		Shape = Enum.PartType.Ball,
		Material = Enum.Material.Neon,
		Color = starConfig.SecondaryColor,
		Transparency = 0.82,
		Size = Vector3.one * (anchor.Size.X * 1.5),
		Anchored = true,
		CanCollide = false,
		CanQuery = false,
		CanTouch = false,
		CastShadow = false,
		CFrame = anchor.CFrame,
		Parent = fxFolder,
	})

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
			halo.Transparency = 0.95
		end
	end

	local entry: Decorated = {
		anchor = anchor,
		base = anchor.CFrame,
		phase = math.random() * math.pi * 2,
		halo = halo,
		pillar = pillar,
		model = starModel,
		hidden = false,
	}
	decorated[anchor] = entry

	anchor.AncestryChanged:Connect(function(_, parent)
		if parent == nil then
			decorated[anchor] = nil
			if starModel then
				starModel:Destroy()
			end
			-- Fade the local dressing instead of popping it.
			TweenService:Create(halo, TweenInfo.new(0.5), { Transparency = 1, Size = Vector3.one * 0.2 }):Play()
			Debris:AddItem(halo, 0.6)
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

-- Idle motion: bob, spin, halo follow, pillar shimmer.
RunService.RenderStepped:Connect(function()
	local t = os.clock()
	local calm = Settings.reducedMotion()
	for anchor, entry in decorated do
		local offset = if calm then 0 else math.sin(t * 1.6 + entry.phase) * BOB_HEIGHT
		local cf = entry.base * CFrame.new(0, offset, 0) * CFrame.Angles(0, t * 0.8 + entry.phase, 0)
		anchor.CFrame = cf
		entry.halo.CFrame = cf
		if entry.model and not entry.hidden then
			entry.model:PivotTo(cf)
		end
		if entry.pillar and not entry.hidden then
			entry.pillar.Transparency = 0.6 + math.sin(t * 2 + entry.phase) * 0.12
		end
	end
end)
