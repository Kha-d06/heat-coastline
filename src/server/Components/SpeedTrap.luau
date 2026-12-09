--!strict
--[[
	SpeedTrap — highway camera. Measures player-driven vehicles inside the radius:
	over limit + tolerance → recorded fine + license points (FineService); over the heat threshold → Speeding crime (captures the
	vehicle profile). Sets attribute FlashAt for the client flash effect.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Highway = require(ReplicatedStorage.Shared.Config.World.Highway)
local Tags = require(ReplicatedStorage.Shared.Config.Tags)
local Cleanup = require(ReplicatedStorage.Shared.Core.Cleanup)
local Component = require(ReplicatedStorage.Shared.Core.Component)
local Format = require(ReplicatedStorage.Shared.Util.Format)
local Services = script.Parent.Parent.Services
local CrimeService = require(Services.CrimeService)
local FineService = require(Services.FineService)
local RegionService = require(Services.RegionService)
local TeamService = require(Services.TeamService)
local VehicleService = require(Services.VehicleService)
local Net = require(script.Parent.Parent.Net)

return Component.Define({
	Tag = Tags.SpeedTrap,
	Predicate = function(instance: Instance): boolean
		return instance:IsA("BasePart")
	end,
	Construct = function(instance: Instance, cleaner: Cleanup.Cleaner): boolean
		local part = instance :: BasePart
		local ruleId = part:GetAttribute("RuleId")
		local rule = Highway.SpeedTraps[if type(ruleId) == "string" then ruleId else "HighwayStandard"]
			or Highway.SpeedTraps.HighwayStandard
		local cooldowns: { [Player]: number } = {}

		cleaner:Add(task.spawn(function()
			while true do
				task.wait(0.25)
				local now = os.clock()
				for _, state in VehicleService.GetAll() do
					local driver = state.Driver
					if driver and not TeamService.IsPolice(driver) and (cooldowns[driver] or 0) < now then
						local position = state.Chassis.Position
						if (position - part.Position).Magnitude <= Highway.SpeedTrapRadius then
							local velocity = state.Chassis.AssemblyLinearVelocity
							local speed = Vector3.new(velocity.X, 0, velocity.Z).Magnitude
							if speed > rule.LimitStudsPerSecond + rule.ToleranceStudsPerSecond then
								cooldowns[driver] = now + Highway.SpeedTrapCooldown
								part:SetAttribute("FlashAt", workspace:GetServerTimeNow())
								local mph = math.floor(Format.StudsToMph(speed))
								Net.Notify.Fire(driver, {
									Kind = "Warning",
									Text = `Speed camera: {mph} mph.`,
								})
								FineService.Issue(driver, "Speeding", { Amount = rule.Fine, Issuer = "Speed camera" })
								if speed > rule.HeatThresholdStudsPerSecond then
									local region = RegionService.GetAt(position)
									CrimeService.Report({
										Kind = "Speeding",
										Offender = driver,
										Source = "SpeedTrap",
										Position = position,
										Region = region :: any,
										HeatBonus = rule.Heat,
										Vehicle = if rule.CapturesVehicleProfile then state.Model else nil,
										OccurredAt = workspace:GetServerTimeNow(),
									})
								end
							end
						end
					end
				end
			end
		end))
		return true
	end,
})
