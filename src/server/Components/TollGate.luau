--!strict
--[[
	TollGate — bridge/highway toll zone (the tagged part's volume). Slow crossings are
	auto-charged; blasting through (or not being able to pay) is TollEvasion.
	Police are exempt.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Highway = require(ReplicatedStorage.Shared.Config.World.Highway)
local Tags = require(ReplicatedStorage.Shared.Config.Tags)
local Cleanup = require(ReplicatedStorage.Shared.Core.Cleanup)
local Component = require(ReplicatedStorage.Shared.Core.Component)
local Services = script.Parent.Parent.Services
local CrimeService = require(Services.CrimeService)
local EconomyService = require(Services.EconomyService)
local RegionService = require(Services.RegionService)
local TeamService = require(Services.TeamService)
local VehicleService = require(Services.VehicleService)
local Net = require(script.Parent.Parent.Net)

local PASS_COOLDOWN = 20

local function inside(part: BasePart, point: Vector3): boolean
	local localPoint = part.CFrame:PointToObjectSpace(point)
	local half = part.Size / 2 + Vector3.new(0, 6, 0)
	return math.abs(localPoint.X) <= half.X and math.abs(localPoint.Y) <= half.Y and math.abs(localPoint.Z) <= half.Z
end

return Component.Define({
	Tag = Tags.TollGate,
	Predicate = function(instance: Instance): boolean
		return instance:IsA("BasePart")
	end,
	Construct = function(instance: Instance, cleaner: Cleanup.Cleaner): boolean
		local part = instance :: BasePart
		local ruleId = part:GetAttribute("RuleId")
		local rule = Highway.Tolls[if type(ruleId) == "string" then ruleId else "SolaraBayBridge"]
			or Highway.Tolls.SolaraBayBridge
		local passed: { [Player]: number } = {}

		cleaner:Add(task.spawn(function()
			while true do
				task.wait(0.2)
				local now = os.clock()
				for _, state in VehicleService.GetAll() do
					local driver = state.Driver
					if driver and (passed[driver] or 0) < now and inside(part, state.Chassis.Position) then
						passed[driver] = now + PASS_COOLDOWN
						if not TeamService.IsPolice(driver) then
							local velocity = state.Chassis.AssemblyLinearVelocity
							local speed = Vector3.new(velocity.X, 0, velocity.Z).Magnitude
							local paid = speed <= Highway.TollSlowSpeed
								and EconomyService.Spend(driver, "Cash", rule.Fee, "Toll")
							if paid then
								Net.Notify.Fire(driver, { Kind = "Info", Text = `Toll paid: ${rule.Fee}` })
							else
								part:SetAttribute("FlashAt", workspace:GetServerTimeNow())
								Net.Notify.Fire(driver, { Kind = "Danger", Text = "You ran the toll! Police notified." })
								local position = state.Chassis.Position
								local region = RegionService.GetAt(position)
								CrimeService.Report({
									Kind = "TollEvasion",
									Offender = driver,
									Source = "Camera",
									Position = position,
									Region = region :: any,
									HeatBonus = rule.EvasionHeat,
									Vehicle = if rule.CapturesVehicleProfile then state.Model else nil,
									OccurredAt = workspace:GetServerTimeNow(),
								})
							end
						end
					end
				end
			end
		end))
		return true
	end,
})
