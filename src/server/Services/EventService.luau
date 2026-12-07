--!strict
--[[
	EventService — live events.
	A deterministic rotation from UTC time picks the event for each window, so every server
	runs the same event at the same moment without cross-server messaging. While active:
	• ReplicatedStorage attributes LiveEvent / LiveEventEndsAt / EventMult_<Key>
	  (read via Shared/World/LiveEvent by reward code on server and client).
	• Optional forced weather (WeatherService.Force) for the duration.
	• Optional reward wrap for anyone completing a job, heist escape or race during it.
	Studio testing: set ReplicatedStorage attribute `ForceLiveEvent` to an event id
	("" / unset to return to the rotation).
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Events = require(ReplicatedStorage.Shared.Config.Events)
local Signal = require(ReplicatedStorage.Shared.Core.Signal)
local HeistService = require(script.Parent.HeistService)
local JobService = require(script.Parent.JobService)
local MonetizationService = require(script.Parent.MonetizationService)
local RaceService = require(script.Parent.RaceService)
local WeatherService = require(script.Parent.WeatherService)
local WorldClockService = require(script.Parent.WorldClockService)
local Net = require(script.Parent.Parent.Net)

local POLL_SECONDS = 15

local active: Events.EventDefinition? = nil
local endsAt = 0
local publishedKeys: { string } = {}
local changed: Signal.Signal<string?> = Signal.new()

local EventService = {}
EventService.Name = "EventService"
EventService.Dependencies = { "HeistService", "JobService", "MonetizationService", "RaceService", "WeatherService", "WorldClockService" }
EventService.Changed = changed

-- Which event (and its end time) the rotation schedules for a UTC time, if any.
function EventService.Scheduled(now: number): (Events.EventDefinition?, number)
	local forced = ReplicatedStorage:GetAttribute("ForceLiveEvent")
	if type(forced) == "string" and Events.Definitions[forced] then
		return Events.Definitions[forced], now + Events.ActiveSeconds
	end
	if not Events.Enabled or #Events.Rotation == 0 or ReplicatedStorage:GetAttribute("PS_LiveEvents") == 0 then
		return nil, 0
	end
	local window = math.floor(now / Events.WindowSeconds)
	local startsAt = window * Events.WindowSeconds
	if now - startsAt >= Events.ActiveSeconds then
		return nil, 0
	end
	local id = Events.Rotation[window % #Events.Rotation + 1]
	return Events.Definitions[id], startsAt + Events.ActiveSeconds
end

function EventService.GetActive(): Events.EventDefinition?
	return active
end

local function setActive(definition: Events.EventDefinition?, until_: number)
	if (definition and definition.Id) == (active and active.Id) then
		endsAt = until_
		ReplicatedStorage:SetAttribute("LiveEventEndsAt", endsAt)
		return
	end
	for _, key in publishedKeys do
		ReplicatedStorage:SetAttribute(`EventMult_{key}`, nil)
	end
	table.clear(publishedKeys)
	active = definition
	endsAt = until_
	if definition then
		for key, value in definition.Multipliers do
			ReplicatedStorage:SetAttribute(`EventMult_{key}`, value)
			table.insert(publishedKeys, key)
		end
		local weather = definition.Weather
		if weather then
			WeatherService.Force(weather :: any)
		end
		local hour = definition.ClockHour
		if hour then
			WorldClockService.SetHour(hour)
		end
	end
	ReplicatedStorage:SetAttribute("LiveEvent", if definition then definition.Id else nil)
	ReplicatedStorage:SetAttribute("LiveEventEndsAt", if definition then endsAt else nil)
	for _, player in Players:GetPlayers() do
		Net.Notify.Fire(player, {
			Kind = "Info",
			Text = if definition then `LIVE EVENT: {definition.DisplayName} — {definition.Description}` else "The live event has ended",
		})
	end
	changed:Fire(if definition then definition.Id else nil)
end

local function reward(player: Player)
	local definition = active
	if definition and definition.RewardWrap then
		MonetizationService.GrantWrap(player, definition.RewardWrap)
	end
end

function EventService:Init() end

function EventService:Start()
	HeistService.Escaped:Connect(function(player, _site)
		reward(player)
	end)
	JobService.Completed:Connect(function(player, _definition, _amount)
		reward(player)
	end)
	RaceService.Finished:Connect(function(player, _raceId, _place, _time)
		reward(player)
	end)
	ReplicatedStorage:GetAttributeChangedSignal("ForceLiveEvent"):Connect(function()
		local definition, until_ = EventService.Scheduled(os.time())
		setActive(definition, until_)
	end)
	task.spawn(function()
		while true do
			local definition, until_ = EventService.Scheduled(os.time())
			setActive(definition, until_)
			task.wait(POLL_SECONDS)
		end
	end)
end

return EventService
