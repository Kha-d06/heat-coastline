--!strict
-- Publishes the shared clock epoch. Clients derive time of day locally (Shared/World/Clock).

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Game = require(ReplicatedStorage.Shared.Config.Game)
local Lighting = require(ReplicatedStorage.Shared.Config.Lighting)
local Clock = require(ReplicatedStorage.Shared.World.Clock)

local WorldClockService = {}
WorldClockService.Name = "WorldClockService"

function WorldClockService.SetHour(hour: number)
	local offset = (hour % 24) / 24 * Game.DayLengthSeconds
	ReplicatedStorage:SetAttribute("ClockEpoch", workspace:GetServerTimeNow() - offset)
end

function WorldClockService.GetHour(): number
	return Clock.GetHour()
end

function WorldClockService.IsNight(): boolean
	return Clock.IsNight()
end

function WorldClockService:Init()
	WorldClockService.SetHour(Lighting.StartHour)
end

return WorldClockService
