--!strict
--[[
	TrafficSignalService (Phase 32) — signalized junctions on the city grids.
	• Junctions come from `SignalJunction` boxes (NodeId, HalfX, HalfZ) built by the
	  bootstrap. Light timing is World/Signals (pure function of server time), so clients
	  render lamps locally and the server enforces the very same state.
	• AI traffic asks `StopDistance` whether to hold at the stop line.
	• Red-light running: a player driver entering a junction box along an axis that has
	  been red for longer than the grace period fires `RedLightRun` (FineService turns it
	  into a ticket). Police with the siren on are exempt. Very fast runs also report
	  RecklessDriving.
]]

local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.Shared.Config.Signals)
local Tags = require(ReplicatedStorage.Shared.Config.Tags)
local Signal = require(ReplicatedStorage.Shared.Core.Signal)
local Format = require(ReplicatedStorage.Shared.Util.Format)
local Signals = require(ReplicatedStorage.Shared.World.Signals)
local CrimeService = require(script.Parent.CrimeService)
local RegionService = require(script.Parent.RegionService)
local TeamService = require(script.Parent.TeamService)
local VehicleService = require(script.Parent.VehicleService)
local Net = require(script.Parent.Parent.Net)

export type Junction = { NodeId: number, Position: Vector3, HalfX: number, HalfZ: number, Box: BasePart }
export type Violation = {
	Driver: Player,
	Vehicle: Model,
	NodeId: number,
	Position: Vector3,
	Speed: number,
	OccurredAt: number,
}

local junctions: { [number]: Junction } = {}
local inside: { [Model]: number } = {} -- vehicle → junction id it is currently inside
local cooldowns: { [Player]: { [number]: number } } = {}
local redLightRun: Signal.Signal<Violation> = Signal.new()

local TrafficSignalService = {}
TrafficSignalService.Name = "TrafficSignalService"
TrafficSignalService.Dependencies = { "CrimeService", "RegionService", "TeamService", "VehicleService" }
TrafficSignalService.RedLightRun = redLightRun

local function register(instance: Instance)
	if not instance:IsA("BasePart") then
		return
	end
	local id, halfX, halfZ = instance:GetAttribute("NodeId"), instance:GetAttribute("HalfX"), instance:GetAttribute("HalfZ")
	if type(id) == "number" and type(halfX) == "number" and type(halfZ) == "number" then
		junctions[id] = { NodeId = id, Position = instance.Position, HalfX = halfX, HalfZ = halfZ, Box = instance }
	end
end

function TrafficSignalService.Get(nodeId: number): Junction?
	return junctions[nodeId]
end

function TrafficSignalService.IsSignalized(nodeId: number): boolean
	return Config.Enabled and junctions[nodeId] ~= nil
end

function TrafficSignalService.GetState(nodeId: number, axis: Signals.Axis): Signals.Light
	return Signals.State(nodeId, axis, workspace:GetServerTimeNow())
end

--[[
	For an AI car heading towards `nodeId` along `direction`, with `remaining` studs left
	to the node centre and travelling at `speed`: returns how many studs it may still
	drive before it must be stopped (math.huge = no restriction).
]]
function TrafficSignalService.StopDistance(nodeId: number, direction: Vector3, remaining: number, speed: number): number
	local junction = if Config.Enabled then junctions[nodeId] else nil
	if not junction then
		return math.huge
	end
	local axis = Signals.AxisOf(direction)
	local light = Signals.State(nodeId, axis, workspace:GetServerTimeNow())
	if light == "Green" then
		return math.huge
	end
	local crossHalf = if axis == "X" then junction.HalfZ else junction.HalfX
	local toStop = remaining - (crossHalf + Config.AiStopBehindEdge)
	if toStop < -2 then
		return math.huge -- already past the stop line: clear the junction
	end
	if light == "Yellow" and toStop < speed * Config.AiYellowCommitSeconds then
		return math.huge -- too close to stop safely
	end
	return math.max(0, toStop)
end

local function junctionAt(position: Vector3): Junction?
	for _, junction in junctions do
		local delta = position - junction.Position
		if math.abs(delta.X) < junction.HalfZ and math.abs(delta.Z) < junction.HalfX and math.abs(delta.Y) < 20 then
			return junction
		end
	end
	return nil
end

local function enforce()
	local now = workspace:GetServerTimeNow()
	local clock = os.clock()
	for model, state in VehicleService.GetAll() do
		local driver = state.Driver
		local chassis = state.Chassis
		if not driver or not chassis or chassis.Parent == nil then
			inside[model] = nil
			continue
		end
		local junction = junctionAt(chassis.Position)
		local previous = inside[model]
		inside[model] = if junction then junction.NodeId else nil
		if not junction or previous == junction.NodeId then
			continue
		end
		local velocity = chassis.AssemblyLinearVelocity
		local flat = Vector3.new(velocity.X, 0, velocity.Z)
		local speed = flat.Magnitude
		if speed < Config.MinSpeed then
			continue
		end
		if Config.SirenExempt and TeamService.IsPolice(driver) and model:GetAttribute("Siren") == true then
			continue
		end
		local axis = Signals.AxisOf(flat)
		if Signals.State(junction.NodeId, axis, now) ~= "Red" or Signals.RedFor(junction.NodeId, axis, now) < Config.GraceSeconds then
			continue
		end
		local perDriver = cooldowns[driver]
		if not perDriver then
			perDriver = {}
			cooldowns[driver] = perDriver
		end
		local ready = perDriver :: { [number]: number }
		if (ready[junction.NodeId] or 0) > clock then
			continue
		end
		ready[junction.NodeId] = clock + Config.Cooldown
		junction.Box:SetAttribute("FlashAt", now)
		local violation: Violation = {
			Driver = driver,
			Vehicle = model,
			NodeId = junction.NodeId,
			Position = chassis.Position,
			Speed = speed,
			OccurredAt = now,
		}
		if speed >= Config.RecklessSpeed then
			CrimeService.Report({
				Kind = "RecklessDriving",
				Offender = driver,
				Source = "Camera",
				Position = chassis.Position,
				Region = (RegionService.GetAt(chassis.Position)) :: any,
				Vehicle = model,
				OccurredAt = now,
			})
		end
		Net.Notify.Fire(driver, {
			Kind = "Warning",
			Text = `Red-light camera: ran a red at {math.floor(Format.StudsToMph(speed))} mph.`,
		})
		redLightRun:Fire(violation)
	end
end

function TrafficSignalService:Init()
	for _, instance in CollectionService:GetTagged(Tags.SignalJunction) do
		register(instance)
	end
	CollectionService:GetInstanceAddedSignal(Tags.SignalJunction):Connect(register)
	CollectionService:GetInstanceRemovedSignal(Tags.SignalJunction):Connect(function(instance)
		local id = instance:GetAttribute("NodeId")
		if type(id) == "number" then
			junctions[id] = nil
		end
	end)
end

function TrafficSignalService:Start()
	if not Config.Enabled then
		return
	end
	game:GetService("Players").PlayerRemoving:Connect(function(player)
		cooldowns[player] = nil
	end)
	task.spawn(function()
		while true do
			task.wait(Config.EnforceInterval)
			for model in inside do
				if model.Parent == nil then
					inside[model] = nil
				end
			end
			enforce()
		end
	end)
end

return TrafficSignalService
