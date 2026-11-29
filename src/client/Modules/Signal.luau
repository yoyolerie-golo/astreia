--!strict
--[[
	ASTREIA - Client Signal
	Minimal, dependency-free signal used by client modules to talk to each other
	(ClientState -> HUD, UIBus -> panels, etc.). Handlers run in their own thread
	so one erroring listener never breaks the others.
]]

export type Connection = {
	Connected: boolean,
	Disconnect: (self: Connection) -> (),
}

export type Signal<T...> = {
	Connect: (self: Signal<T...>, handler: (T...) -> ()) -> Connection,
	Once: (self: Signal<T...>, handler: (T...) -> ()) -> Connection,
	Fire: (self: Signal<T...>, T...) -> (),
	Wait: (self: Signal<T...>) -> T...,
	DisconnectAll: (self: Signal<T...>) -> (),
}

local Signal = {}
Signal.__index = Signal

function Signal.new<T...>(): Signal<T...>
	local self = setmetatable({
		_handlers = {} :: { [any]: (T...) -> () },
	}, Signal)
	return (self :: any) :: Signal<T...>
end

function Signal:Connect(handler: (...any) -> ()): Connection
	local key = {}
	self._handlers[key] = handler

	local connection = {
		Connected = true,
	}
	local handlers = self._handlers
	function connection.Disconnect(conn: any)
		if conn.Connected then
			conn.Connected = false
			handlers[key] = nil
		end
	end
	return (connection :: any) :: Connection
end

function Signal:Once(handler: (...any) -> ()): Connection
	local connection: Connection
	connection = self:Connect(function(...)
		connection:Disconnect()
		handler(...)
	end)
	return connection
end

function Signal:Fire(...: any)
	for _, handler in pairs(self._handlers) do
		task.spawn(handler, ...)
	end
end

function Signal:Wait(): ...any
	local thread = coroutine.running()
	self:Once(function(...)
		task.spawn(thread, ...)
	end)
	return coroutine.yield()
end

function Signal:DisconnectAll()
	table.clear(self._handlers)
end

return Signal
