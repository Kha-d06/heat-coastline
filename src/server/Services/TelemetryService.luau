--!strict
--[[
	TelemetryService — gameplay analytics (Roblox AnalyticsService custom + funnel
	events). Never blocks gameplay: every call is pcall-wrapped. Economy events are
	logged by EconomyService itself.
	Onboarding funnel: Joined → ChoseTeam → FirstVehicle → FirstActivity.
]]

local AnalyticsService = game:GetService("AnalyticsService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Logger = require(ReplicatedStorage.Shared.Core.Logger)
local CombatService = require(script.Parent.CombatService)
local HeistService = require(script.Parent.HeistService)
local JobService = require(script.Parent.JobService)
local PlayerSessionService = require(script.Parent.PlayerSessionService)
local ProgressionService = require(script.Parent.ProgressionService)
local PursuitService = require(script.Parent.PursuitService)
local RaceService = require(script.Parent.RaceService)
local TeamService = require(script.Parent.TeamService)
local VehicleService = require(script.Parent.VehicleService)
local WantedService = require(script.Parent.WantedService)

local log = Logger.new("Telemetry")

local STEPS = { Joined = 1, ChoseTeam = 2, FirstVehicle = 3, FirstActivity = 4 }

local reached: { [Player]: { [string]: boolean } } = {}

local TelemetryService = {}
TelemetryService.Name = "TelemetryService"
TelemetryService.Dependencies = {
	"CombatService",
	"HeistService",
	"JobService",
	"PlayerSessionService",
	"ProgressionService",
	"PursuitService",
	"RaceService",
	"TeamService",
	"VehicleService",
	"WantedService",
}

function TelemetryService.Event(player: Player, name: string, value: number?)
	local ok, err = pcall(function()
		AnalyticsService:LogCustomEvent(player, name, value or 1)
	end)
	if not ok then
		log:Debug(`custom event {name} failed: {err}`)
	end
end

local function step(player: Player, name: string)
	local record = reached[player]
	if not record or record[name] then
		return
	end
	record[name] = true
	local index = (STEPS :: any)[name] :: number
	pcall(function()
		AnalyticsService:LogOnboardingFunnelStepEvent(player, index, name)
	end)
end

function TelemetryService:Init() end

function TelemetryService:Start()
	PlayerSessionService.SessionStarted:Connect(function(session)
		reached[session.Player] = {}
		step(session.Player, "Joined")
	end)
	PlayerSessionService.SessionEnding:Connect(function(session)
		TelemetryService.Event(session.Player, "SessionMinutes", math.floor((workspace:GetServerTimeNow() - session.JoinedAt) / 60))
		reached[session.Player] = nil
	end)
	TeamService.TeamChanged:Connect(function(player: Player, team: string)
		step(player, "ChoseTeam")
		TelemetryService.Event(player, `Team_{team}`)
	end)
	VehicleService.DriverChanged:Connect(function(state: VehicleService.VehicleState)
		local driver = state.Driver
		if driver then
			step(driver, "FirstVehicle")
		end
	end)
	HeistService.Started:Connect(function(site: HeistService.Site)
		for player in site.Participants do
			step(player, "FirstActivity")
			TelemetryService.Event(player, `HeistStart_{site.Definition.Id}`)
		end
	end)
	HeistService.Escaped:Connect(function(player: Player, site: HeistService.Site)
		TelemetryService.Event(player, `HeistEscape_{site.Definition.Id}`)
		local role = player:GetAttribute("HeistRole")
		TelemetryService.Event(player, `HeistRole_{if type(role) == "string" then role else "None"}`)
		if HeistService.IsHot(site.Definition.Id) then
			TelemetryService.Event(player, "HotHeistEscape")
		end
	end)
	ProgressionService.Achieved:Connect(function(player: Player, id: string)
		TelemetryService.Event(player, `Achievement_{id}`)
	end)
	PursuitService.Pitted:Connect(function(officer: Player)
		TelemetryService.Event(officer, "Pit")
	end)
	PursuitService.Washed:Connect(function(player: Player)
		TelemetryService.Event(player, "CarWash")
	end)
	JobService.Completed:Connect(function(player: Player, definition, amount: number)
		step(player, "FirstActivity")
		TelemetryService.Event(player, `Job_{definition.Id}`, amount)
	end)
	RaceService.Finished:Connect(function(player: Player, raceId: string, place: number)
		step(player, "FirstActivity")
		TelemetryService.Event(player, `Race_{raceId}`, place)
	end)
	WantedService.Arrested:Connect(function(suspect: Player, officer: Player?, stars: number)
		TelemetryService.Event(suspect, "Arrested", stars)
		if officer then
			step(officer, "FirstActivity")
			TelemetryService.Event(officer, "Arrest", stars)
		end
	end)
	CombatService.Killed:Connect(function(victim: Player)
		TelemetryService.Event(victim, "Died")
	end)
end

return TelemetryService
