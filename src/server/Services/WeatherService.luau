--!strict
--[[
	WeatherService — server-authoritative weather state machine.
	Published as ReplicatedStorage attributes: Weather, WeatherPrevious, WeatherChangedAt.
	Gameplay modifiers (traction, detection) are read from Config/Weather.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Weather = require(ReplicatedStorage.Shared.Config.Weather)
local Signal = require(ReplicatedStorage.Shared.Core.Signal)

type State = Weather.WeatherState

local rng = Random.new()
local current: State = "Clear"
local changed: Signal.Signal<State> = Signal.new()
local forcedToken = 0

local WeatherService = {}
WeatherService.Name = "WeatherService"
WeatherService.Changed = changed

local function pickNext(from: State): State
	local weights = Weather[from].Next
	local total = 0
	for _, weight in weights do
		total += weight
	end
	local roll = rng:NextNumber() * total
	for state, weight in weights do
		roll -= weight
		if roll <= 0 then
			return state
		end
	end
	return "Clear"
end

local function apply(state: State)
	ReplicatedStorage:SetAttribute("WeatherPrevious", current)
	current = state
	ReplicatedStorage:SetAttribute("Weather", state)
	ReplicatedStorage:SetAttribute("WeatherChangedAt", workspace:GetServerTimeNow())
	changed:Fire(state)
end

function WeatherService.Get(): State
	return current
end

function WeatherService.GetTraction(): number
	return Weather[current].Traction
end

function WeatherService.GetDetection(): number
	return Weather[current].Detection
end

-- Admin/live-event hook.
function WeatherService.Force(state: State)
	forcedToken += 1
	apply(state)
end

function WeatherService:Init()
	ReplicatedStorage:SetAttribute("Weather", current)
	ReplicatedStorage:SetAttribute("WeatherPrevious", current)
	ReplicatedStorage:SetAttribute("WeatherChangedAt", 0)
end

function WeatherService:Start()
	while true do
		local token = forcedToken
		local duration = Weather[current].Duration
		task.wait(rng:NextNumber(duration.Min, duration.Max))
		if token == forcedToken then
			apply(pickNext(current))
		end
	end
end

return WeatherService
