--!strict
--[[
	Pool — reuse short-lived instances (tracers, markers) instead of creating and
	destroying them every frame. `create` builds a fresh object; `reset` hides it when
	released. At most `max` idle objects are kept; extras are handed to `destroy`.
]]

export type Pool<T> = {
	Get: (self: Pool<T>) -> T,
	Release: (self: Pool<T>, item: T) -> (),
	Size: (self: Pool<T>) -> number,
	Clear: (self: Pool<T>) -> (),
}

local Pool = {}

function Pool.new<T>(create: () -> T, reset: (T) -> (), destroy: (T) -> (), max: number?): Pool<T>
	local idle: { T } = {}
	local limit = max or 64
	local pool = {} :: Pool<T>

	function pool.Get(_self: Pool<T>): T
		local item = table.remove(idle)
		if item ~= nil then
			return item
		end
		return create()
	end

	function pool.Release(_self: Pool<T>, item: T)
		reset(item)
		if #idle < limit then
			table.insert(idle, item)
		else
			destroy(item)
		end
	end

	function pool.Size(_self: Pool<T>): number
		return #idle
	end

	function pool.Clear(_self: Pool<T>)
		for _, item in idle do
			destroy(item)
		end
		table.clear(idle)
	end

	return pool
end

return Pool
