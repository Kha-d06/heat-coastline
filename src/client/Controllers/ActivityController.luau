--!strict
--[[
	ActivityController — renders Net.ActivityHud (drift combos, drag countdowns, trail
	checkpoints, derby status) through the HUD objective panel and the GPS waypoint.
]]

local GpsController = require(script.Parent.GpsController)
local HudController = require(script.Parent.HudController)
local Net = require(script.Parent.Parent.Net)

local showing = false
local waypointShown = false

local ActivityController = {}
ActivityController.Name = "ActivityController"
ActivityController.Dependencies = { "GpsController", "HudController" }

function ActivityController:Start()
	Net.ActivityHud.On(function(status)
		if status.Active then
			showing = true
			HudController.SetObjective(status.Title, status.Body, nil)
			local waypoint = status.Waypoint
			if waypoint then
				waypointShown = true
				GpsController.SetWaypoint(waypoint, status.Title)
			end
		elseif showing then
			showing = false
			HudController.SetObjective(nil)
			if waypointShown then
				waypointShown = false
				GpsController.ClearWaypoint()
			end
		end
	end)
end

return ActivityController
