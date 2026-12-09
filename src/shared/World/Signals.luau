--!strict
--[[
	Deterministic traffic-signal timing shared by server (AI traffic + enforcement) and
	client (lamp rendering). Each junction alternates between its X-axis road and its
	Z-axis road: Green → Yellow → all-red, then the other axis.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.Shared.Config.Signals)

export type Light = "Green" | "Yellow" | "Red"
export type Axis = "X" | "Z"

local Signals = {}

function Signals.Period(): number
	return 2 * (Config.GreenSeconds + Config.YellowSeconds + Config.AllRedSeconds)
end

function Signals.AxisOf(direction: Vector3): Axis
	return if math.abs(direction.X) >= math.abs(direction.Z) then "X" else "Z"
end

-- Seconds into this axis' own half-cycle (0 = just turned green).
local function local_(nodeId: number, axis: Axis, time: number): number
	local period = Signals.Period()
	local phase = (time + nodeId * Config.OffsetPerNode) % period
	if axis == "Z" then
		phase = (phase - period / 2) % period
	end
	return phase
end

function Signals.State(nodeId: number, axis: Axis, time: number): Light
	local t = local_(nodeId, axis, time)
	if t < Config.GreenSeconds then
		return "Green"
	elseif t < Config.GreenSeconds + Config.YellowSeconds then
		return "Yellow"
	end
	return "Red"
end

-- How long the axis has been red (0 if it is not red).
function Signals.RedFor(nodeId: number, axis: Axis, time: number): number
	local t = local_(nodeId, axis, time)
	local redStart = Config.GreenSeconds + Config.YellowSeconds
	return if t >= redStart then t - redStart else 0
end

-- Seconds until the axis next turns green.
function Signals.UntilGreen(nodeId: number, axis: Axis, time: number): number
	local t = local_(nodeId, axis, time)
	return if t < Config.GreenSeconds then 0 else Signals.Period() - t
end

return Signals
