--!strict
-- Deterministic world clock shared by server and client.
-- WorldClockService publishes ReplicatedStorage attribute "ClockEpoch" (server time at hour 0).

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Game = require(script.Parent.Parent.Config.Game)
local Lighting = require(script.Parent.Parent.Config.Lighting)

local Clock = {}

function Clock.GetEpoch(): number
	local epoch = ReplicatedStorage:GetAttribute("ClockEpoch")
	return if type(epoch) == "number" then epoch else 0
end

-- Current in-game hour, 0..24.
function Clock.GetHour(): number
	local elapsed = workspace:GetServerTimeNow() - Clock.GetEpoch()
	return (elapsed / Game.DayLengthSeconds * 24) % 24
end

function Clock.IsNight(hour: number?): boolean
	local h = hour or Clock.GetHour()
	return h >= Lighting.NightStart or h < Lighting.NightEnd
end

return Clock
