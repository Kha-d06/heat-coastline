--!strict
--[[
	Signal — typed, ordered, yield-safe event.
	Handlers run in their own thread (task.spawn), so one failing or yielding
	handler never blocks the others. Connection order is preserved.

		local Damaged: Signal.Signal<Player, number> = Signal.new()
		Damaged:Connect(function(player, amount) ... end)
		Damaged:Fire(player, 25)
]]

export type Connection = {
	Connected: boolean,
	Disconnect: (self: Connection) -> (),
	Destroy: (self: Connection) -> (),
}

export type Signal<T...> = {
	Connect: (self: Signal<T...>, handler: (T...) -> ()) -> Connection,
	Once: (self: Signal<T...>, handler: (T...) -> ()) -> Connection,
	Wait: (self: Signal<T...>) -> T...,
	Fire: (self: Signal<T...>, T...) -> (),
	DisconnectAll: (self: Signal<T...>) -> (),
	Destroy: (self: Signal<T...>) -> (),
}

type Slot<T...> = {
	Connection: Connection,
	Handler: (T...) -> (),
}

local Signal = {}

function Signal.new<T...>(): Signal<T...>
	local slots: { Slot<T...> } = {}

	local function connect(_self: Signal<T...>, handler: (T...) -> ()): Connection
		local connection: Connection

		local function disconnect(_connection: Connection)
			if not connection.Connected then
				return
			end
			connection.Connected = false
			for index, slot in slots do
				if slot.Connection == connection then
					table.remove(slots, index)
					break
				end
			end
		end

		connection = { Connected = true, Disconnect = disconnect, Destroy = disconnect }
		table.insert(slots, { Connection = connection, Handler = handler })
		return connection
	end

	local function once(self: Signal<T...>, handler: (T...) -> ()): Connection
		local connection: Connection
		connection = connect(self, function(...: T...)
			connection:Disconnect()
			handler(...)
		end)
		return connection
	end

	local function waitFor(self: Signal<T...>): T...
		local thread = coroutine.running()
		once(self, function(...: T...)
			task.spawn(thread, ...)
		end)
		return coroutine.yield()
	end

	local function fire(_self: Signal<T...>, ...: T...)
		-- Snapshot so handlers that (dis)connect during Fire don't affect this dispatch.
		for _, slot in table.clone(slots) do
			if slot.Connection.Connected then
				task.spawn(slot.Handler, ...)
			end
		end
	end

	local function disconnectAll(_self: Signal<T...>)
		for _, slot in slots do
			slot.Connection.Connected = false
		end
		table.clear(slots)
	end

	local signal: Signal<T...> = {
		Connect = connect,
		Once = once,
		Wait = waitFor,
		Fire = fire,
		DisconnectAll = disconnectAll,
		Destroy = disconnectAll,
	}
	return signal
end

return Signal
