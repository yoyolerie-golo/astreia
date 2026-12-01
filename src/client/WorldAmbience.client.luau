--!strict
--[[
	ASTREIA - World ambience animator (client)
	Animates the decor built by src/world/MapBuilder, locally on each client:
	  - Models with attribute AstreiaFloat = amplitude (studs) bob up and down
	    (satellite islets, distant rocks, the Spire obelisk).
	  - Models with attribute AstreiaSpin = degrees/second rotate around their
	    pivot (the shard ring around the obelisk).
	Only decorative models are tagged (CanQuery = false), so server raycasts
	and gameplay are unaffected. "Réduire les animations" damps the motion.
]]

local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Modules = script.Parent:WaitForChild("Modules")
local Settings = require(Modules:WaitForChild("Settings"))

type Animated = {
	model: Model,
	base: CFrame,
	float: number,
	spin: number,
	phase: number,
	speed: number,
}

local animated: { [Model]: Animated } = {}

local function track(instance: Instance)
	if not instance:IsA("Model") or animated[instance] then
		return
	end
	local float = instance:GetAttribute("AstreiaFloat")
	local spin = instance:GetAttribute("AstreiaSpin")
	if type(float) ~= "number" and type(spin) ~= "number" then
		return
	end
	animated[instance] = {
		model = instance,
		base = instance:GetPivot(),
		float = if type(float) == "number" then float else 0,
		spin = if type(spin) == "number" then spin else 0,
		phase = math.random() * math.pi * 2,
		speed = 0.35 + math.random() * 0.35,
	}
	instance.AncestryChanged:Connect(function(_, parent)
		if parent == nil then
			animated[instance] = nil
		end
	end)
end

local watchedRoots: { [Instance]: boolean } = {}

local function watch(root: Instance)
	if watchedRoots[root] then
		return
	end
	watchedRoots[root] = true
	root.AncestryChanged:Connect(function(_, parent)
		if parent == nil then
			watchedRoots[root] = nil
		end
	end)
	for _, descendant in root:GetDescendants() do
		track(descendant)
	end
	root.DescendantAdded:Connect(function(descendant)
		-- Models are filled after being parented; wait a frame for their parts.
		task.defer(track, descendant)
	end)
end

for _, name in { "FloatingIslands", "AstreiaSky" } do
	task.spawn(function()
		local root = Workspace:WaitForChild(name, 60)
		if root then
			watch(root)
		end
	end)
end
-- AstreiaSky may be rebuilt: catch it when it reappears.
Workspace.ChildAdded:Connect(function(child)
	if child.Name == "AstreiaSky" then
		task.defer(watch, child)
	end
end)

RunService.RenderStepped:Connect(function()
	local t = os.clock()
	local damp = if Settings.reducedMotion() then 0.3 else 1
	for model, entry in animated do
		if not model.Parent then
			animated[model] = nil
			continue
		end
		local offset = CFrame.new(0, math.sin(t * entry.speed + entry.phase) * entry.float * damp, 0)
		local rotation = if entry.spin ~= 0 then CFrame.Angles(0, math.rad(t * entry.spin * damp), 0) else CFrame.identity
		model:PivotTo(entry.base * offset * rotation)
	end
end)
