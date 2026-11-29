--!strict
--[[
	ASTREIA - Net helpers
	InvokeServer with a timeout. A RemoteFunction whose OnServerInvoke is not
	set yet (server feature still in progress) yields forever; this turns that
	into a normal failed ApiResponse so the UI never locks up.

		local res = Net.invoke("RequestSellStars", { sellAllUnlocked = true })
		if res.ok then ... else Toast.fromError(res) end
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Remotes = require(Shared:WaitForChild("Remotes"))

local DEFAULT_TIMEOUT = 12

local Net = {}

export type Response = {
	ok: boolean,
	data: any,
	errorCode: string?,
	message: string?,
	timedOut: boolean?,
}

function Net.invoke(name: Remotes.FunctionName, payload: any?, timeoutSeconds: number?): Response
	local remote = Remotes.GetFunction(name)
	local thread = coroutine.running()
	local finished = false

	task.spawn(function()
		local ok, result = pcall(function()
			return remote:InvokeServer(payload)
		end)
		if finished then
			return -- arrived after the timeout; ProfileUpdated will still sync state
		end
		finished = true
		if ok and type(result) == "table" then
			task.spawn(thread, result)
		else
			task.spawn(thread, {
				ok = false,
				errorCode = "ERR_INTERNAL",
				message = nil,
			})
		end
	end)

	task.delay(timeoutSeconds or DEFAULT_TIMEOUT, function()
		if finished then
			return
		end
		finished = true
		warn("[ASTREIA.Net] " .. name .. " timed out")
		task.spawn(thread, {
			ok = false,
			errorCode = "ERR_INTERNAL",
			message = "Les étoiles ne répondent pas pour le moment. Réessaie dans un instant.",
			timedOut = true,
		})
	end)

	return coroutine.yield() :: Response
end

return Net
