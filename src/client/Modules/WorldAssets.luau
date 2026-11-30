--!strict
--[[
	ASTREIA - WorldAssets bridge (client)
	Finds src/world's AssetModels module if it is replicated to clients
	(ReplicatedStorage.AstreiaWorld, from the .rbxm or a Rojo mapping) and
	returns it. Returns nil if it is not there, so callers keep their
	built-in fallback visuals.

		local AssetModels = WorldAssets.get()  -- yields up to 5 s the first time
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local CANDIDATE_NAMES = { "AstreiaWorld", "World" }

local WorldAssets = {}

local resolved = false
local cached: any = nil

function WorldAssets.get(): any
	if resolved then
		return cached
	end
	local deadline = os.clock() + 5
	repeat
		for _, name in CANDIDATE_NAMES do
			local container = ReplicatedStorage:FindFirstChild(name)
			local module = container and container:FindFirstChild("AssetModels")
			if module and module:IsA("ModuleScript") then
				local ok, result = pcall(require, module)
				if ok then
					cached = result
				else
					warn("[ASTREIA.WorldAssets] AssetModels n'a pas pu être chargé : " .. tostring(result))
				end
				resolved = true
				return cached
			end
		end
		task.wait(0.25)
	until os.clock() > deadline
	resolved = true
	return nil
end

-- Non-yielding: returns AssetModels if already resolved, else nil and starts
-- resolving in the background (for UI code that must not block).
local resolving = false
function WorldAssets.peek(): any
	if resolved then
		return cached
	end
	if not resolving then
		resolving = true
		task.spawn(WorldAssets.get)
	end
	return nil
end

return WorldAssets
