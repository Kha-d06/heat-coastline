--!strict
-- JobController — job objective, GPS routing and cancel (X on the phone / J key).

local ContextActionService = game:GetService("ContextActionService")

local GpsController = require(script.Parent.GpsController)
local HudController = require(script.Parent.HudController)
local Net = require(script.Parent.Parent.Net)

local JobController = {}
JobController.Name = "JobController"
JobController.Dependencies = { "GpsController", "HudController" }

local active: Net.JobStatus? = nil

function JobController.GetActive(): Net.JobStatus?
	return active
end

function JobController.Cancel()
	if active then
		Net.JobCancel.Fire(0)
	end
end

function JobController:Start()
	Net.JobUpdate.On(function(status)
		if status.Active then
			local first = active == nil
			active = status
			local body = if status.Detail ~= "" then `{status.Objective}\n{status.Detail}` else status.Objective
			HudController.SetObjective(status.Title, body, if status.Deadline > 0 then status.Deadline else nil)
			GpsController.SetWaypoint(status.Destination, status.Title)
			if first then
				HudController.Banner(string.upper(status.Title), "Job started — follow the GPS  ·  J to cancel", 2.5)
			end
		else
			active = nil
			HudController.SetObjective(nil)
			GpsController.ClearWaypoint()
		end
	end)
	ContextActionService:BindAction("HC_CancelJob", function(_, state)
		if state == Enum.UserInputState.Begin then
			JobController.Cancel()
		end
		return Enum.ContextActionResult.Pass
	end, false, Enum.KeyCode.J)
end

return JobController
