--!strict
-- Holds the latest private state snapshot from the server (Net.StateSync).

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Signal = require(ReplicatedStorage.Shared.Core.Signal)
local Net = require(script.Parent.Parent.Net)

local changed: Signal.Signal<Net.PrivateState> = Signal.new()
local current: Net.PrivateState? = nil

local StateController = {}
StateController.Name = "StateController"
StateController.Changed = changed

function StateController.Get(): Net.PrivateState?
	return current
end

-- Calls `callback` now (if state exists) and on every change.
function StateController.Observe(callback: (Net.PrivateState) -> ()): Signal.Connection
	if current then
		task.spawn(callback, current)
	end
	return changed:Connect(callback)
end

function StateController:Init()
	Net.StateSync.On(function(state)
		current = state
		changed:Fire(state)
	end)
end

return StateController
