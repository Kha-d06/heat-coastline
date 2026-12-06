--!strict
--[[
	Cleanup — typed facade over Trove (sleitnick/trove).
	Every controller, service session, component and vehicle owns exactly one
	Cleaner; destroying it releases connections, instances, threads and callbacks.

		local cleaner = Cleanup.new()
		cleaner:Connect(part.Touched, onTouched)
		cleaner:Add(Instance.new("Highlight"))
		cleaner:Add(function() ... end)
		cleaner:Destroy()
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Trove = require(ReplicatedStorage.Packages.Trove)

export type Cleaner = {
	-- Tracks an Instance, RBXScriptConnection, thread, function, or object with Destroy/Disconnect.
	Add: <T>(self: Cleaner, object: T, cleanupMethod: string?) -> T,
	Connect: (self: Cleaner, signal: RBXScriptSignal, handler: (...any) -> ()) -> RBXScriptConnection,
	-- Creates a child Cleaner that is cleaned together with this one.
	Extend: (self: Cleaner) -> Cleaner,
	Clean: (self: Cleaner) -> (),
	Destroy: (self: Cleaner) -> (),
}

local Cleanup = {}

function Cleanup.new(): Cleaner
	return (Trove.new() :: any) :: Cleaner
end

return Cleanup
