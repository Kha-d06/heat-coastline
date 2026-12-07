--!strict
-- HeistController — heist objective/alarm presentation from Net.HeistUpdate; K uses a jammer.


local ContextActionService = game:GetService("ContextActionService")

local CameraController = require(script.Parent.CameraController)
local HudController = require(script.Parent.HudController)
local Net = require(script.Parent.Parent.Net)



local HeistController = {}
HeistController.Name = "HeistController"
HeistController.Dependencies = { "CameraController", "HudController" }

local current: string? = nil
local wasLoud = false

-- Heist id the local player is currently part of (nil when none).
function HeistController.GetActive(): string?
	return current
end

function HeistController:Start()
	-- K: use a camera jammer (Black Market tool).
	ContextActionService:BindAction("HC_Jammer", function(_, state)
		if state == Enum.UserInputState.Begin then
			Net.ToolUse.Fire("Jammer")
		end
		return Enum.ContextActionResult.Pass
	end, false, Enum.KeyCode.K)

	Net.HeistUpdate.On(function(status)
		if status.Active then
			if current ~= status.Heist then
				current = status.Heist
				wasLoud = false
				HudController.Banner(string.upper(status.Title), "Heist in progress", 2.5)
			end
			if status.Loud and not wasLoud then
				wasLoud = true
				HudController.Toast("Danger", "ALARM TRIPPED — police are on the way")
				CameraController.Shake(0.4)
			end
			HudController.SetObjective(status.Title, status.Objective, if status.Deadline > 0 then status.Deadline else nil)
		else
			current = nil
			HudController.SetObjective(nil)
			if status.Objective ~= "" then
				HudController.Banner("ESCAPED", status.Objective, 3)
			end
		end
	end)
end

return HeistController
