--!strict
--[[
	CrimeService — the crime event bus.
	Gameplay systems (speed traps, tolls, carjacking, robberies, smuggling, street racing)
	call CrimeService.Report(event). WantedService (Phase 4) subscribes to Reported and
	owns all heat/profile logic, so producers never touch wanted state directly.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Crime = require(ReplicatedStorage.Shared.Types.Crime)
local Logger = require(ReplicatedStorage.Shared.Core.Logger)
local Signal = require(ReplicatedStorage.Shared.Core.Signal)

local log = Logger.new("CrimeService")

local reported: Signal.Signal<Crime.CrimeEvent> = Signal.new()

local CrimeService = {}
CrimeService.Name = "CrimeService"
CrimeService.Reported = reported

function CrimeService.Report(event: Crime.CrimeEvent)
	if event.Offender.Parent == nil then
		return -- offender already left
	end
	log:Debug(`{event.Kind} by {event.Offender.Name} via {event.Source}`)
	reported:Fire(event)
end

return CrimeService
