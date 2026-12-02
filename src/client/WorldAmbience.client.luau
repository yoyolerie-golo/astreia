--!strict
--[[
	ASTREIA - World ambience animator (client)
	Animates the decor built by src/world/MapBuilder, locally on each client:
	  - Models with attribute AstreiaFloat = amplitude (studs) bob up and down
	    (satellite islets, distant rocks, the Spire obelisk).
	  - Models with attribute AstreiaSpin = degrees/second rotate around their
	    pivot (the shard ring around the obelisk).
	Only decorative models are tagged (CanQuery = false), so server raycasts
	and gameplay are unaffected. Distance culling & 15 Hz distant throttling
	preserve 60 FPS on mobile; "Réduire les animations" cleanly pauses motion.
]]

local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Modules = script.Parent:WaitForChild("Modules")
local Settings = require(Modules:WaitForChild("Settings"))

local NEAR_CULL_DIST = 240
local NEAR_CULL_DIST_SQ = NEAR_CULL_DIST * NEAR_CULL_DIST
local FAR_CULL_DIST = 650
local FAR_CULL_DIST_SQ = FAR_CULL_DIST * FAR_CULL_DIST
local FAR_UPDATE_INTERVAL = 1 / 15

type Animated = {
	model: Model,
	base: CFrame,
	basePos: Vector3,
	float: number,
	spin: number,
	phase: number,
	speed: number,
	isFar: boolean,
	lastUpdate: number,
	ancestryConn: RBXScriptConnection?,
}

local animated: { [Model]: Animated } = {}

local function untrack(model: Model)
	local entry = animated[model]
	if not entry then
		return
	end
	animated[model] = nil
	if entry.ancestryConn then
		entry.ancestryConn:Disconnect()
		entry.ancestryConn = nil
	end
end

local function track(instance: Instance)
	if not instance:IsA("Model") or animated[instance] then
		return
	end
	local float = instance:GetAttribute("AstreiaFloat")
	local spin = instance:GetAttribute("AstreiaSpin")
	if type(float) ~= "number" and type(spin) ~= "number" then
		return
	end
	local base = instance:GetPivot()
	local isFar = instance.Name == "FarRock" or string.find(instance.Name, "FarRock", 1, true) ~= nil
	local entry: Animated = {
		model = instance,
		base = base,
		basePos = base.Position,
		float = if type(float) == "number" then float else 0,
		spin = if type(spin) == "number" then spin else 0,
		phase = math.random() * math.pi * 2,
		speed = 0.35 + math.random() * 0.35,
		isFar = isFar,
		lastUpdate = -math.random() * FAR_UPDATE_INTERVAL,
		ancestryConn = nil,
	}
	entry.ancestryConn = instance.AncestryChanged:Connect(function(_, parent)
		if parent == nil then
			untrack(instance)
		end
	end)
	animated[instance] = entry
end

local watchedRoots: { [Instance]: { RBXScriptConnection } } = {}

local function watch(root: Instance)
	if watchedRoots[root] then
		return
	end
	local conns: { RBXScriptConnection } = {}
	watchedRoots[root] = conns
	table.insert(conns, root.AncestryChanged:Connect(function(_, parent)
		if parent == nil then
			local list = watchedRoots[root]
			watchedRoots[root] = nil
			if list then
				for _, conn in list do
					conn:Disconnect()
				end
			end
		end
	end))
	for _, descendant in root:GetDescendants() do
		track(descendant)
	end
	table.insert(conns, root.DescendantAdded:Connect(function(descendant)
		-- Models are filled after being parented; wait a frame for their parts.
		task.defer(track, descendant)
	end))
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

local wasReduced = false

RunService.RenderStepped:Connect(function()
	if Settings.reducedMotion() then
		if not wasReduced then
			wasReduced = true
			for model, entry in animated do
				if not model.Parent then
					untrack(model)
				else
					model:PivotTo(entry.base)
				end
			end
		end
		return
	end
	wasReduced = false

	local camera = Workspace.CurrentCamera
	if not camera then
		return
	end
	local camPos = camera.CFrame.Position
	local t = os.clock()

	for model, entry in animated do
		if not model.Parent then
			untrack(model)
			continue
		end

		local delta = entry.basePos - camPos
		local distSq = delta.X * delta.X + delta.Y * delta.Y + delta.Z * delta.Z
		if distSq > FAR_CULL_DIST_SQ then
			continue
		end

		if entry.isFar or distSq > NEAR_CULL_DIST_SQ then
			if (t - entry.lastUpdate) < FAR_UPDATE_INTERVAL then
				continue
			end
			entry.lastUpdate = t
		end

		local offset = CFrame.new(0, math.sin(t * entry.speed + entry.phase) * entry.float, 0)
		local rotation = if entry.spin ~= 0 then CFrame.Angles(0, math.rad(t * entry.spin), 0) else CFrame.identity
		model:PivotTo(entry.base * offset * rotation)
	end
end)
