--!strict
--[[
	ASTREIA - Internal Server Service Registry
	Allows .server.luau scripts to expose typed in-memory APIs to each other
	without BindableEvent serialization overhead or polling.
	ServerScriptService.Server.Services
]]

local DEFAULT_TIMEOUT_SECONDS = 15

local registry: { [string]: any } = {}
local waiters: { [string]: { thread } } = {}

local Services = {}

function Services.Register<T>(serviceName: string, api: T): T
	if registry[serviceName] ~= nil then
		warn(string.format("[ASTREIA.Services] Service '%s' est déjà enregistré; remplacement.", serviceName))
	end

	registry[serviceName] = api

	local pending = waiters[serviceName]
	if pending then
		waiters[serviceName] = nil
		for _, thread in ipairs(pending) do
			task.spawn(thread, api)
		end
	end

	return api
end

function Services.GetOptional<T>(serviceName: string): T?
	return registry[serviceName] :: T?
end

function Services.WaitFor<T>(serviceName: string, timeoutSeconds: number?): T
	local existing = registry[serviceName]
	if existing ~= nil then
		return existing :: T
	end

	local timeout = timeoutSeconds or DEFAULT_TIMEOUT_SECONDS
	local currentThread = coroutine.running()

	local list = waiters[serviceName]
	if not list then
		list = {}
		waiters[serviceName] = list
	end
	table.insert(list, currentThread)

	local timedOut = false
	local timeoutTask = task.delay(timeout, function()
		if registry[serviceName] == nil then
			timedOut = true
			local currentList = waiters[serviceName]
			if currentList then
				local idx = table.find(currentList, currentThread)
				if idx then
					table.remove(currentList, idx)
				end
			end
			task.spawn(currentThread, nil)
		end
	end)

	local resolved = coroutine.yield()
	if not timedOut then
		pcall(task.cancel, timeoutTask)
	end

	if resolved == nil then
		error(string.format("[ASTREIA.Services] Timeout (%.1fs) en attendant le service '%s'.", timeout, serviceName))
	end

	return resolved :: T
end

return table.freeze(Services)
