--!strict
-- Team picker overlay: shown on first spawn and on demand (phone Career app).

local Players = game:GetService("Players")

local Screens = require(script.Parent.Parent.UI.Screens)
local Net = require(script.Parent.Parent.Net)

local TeamSelectController = {}
TeamSelectController.Name = "TeamSelectController"

local panel: Frame

function TeamSelectController.Show()
	panel.Visible = true
end

function TeamSelectController.Hide()
	panel.Visible = false
end

function TeamSelectController:Start()
	local overlay = Screens.Get("Overlay")
	panel = Screens.Frame(overlay, "TeamSelect")
	Screens.Button(panel, "Criminal").Activated:Connect(function()
		Net.RequestTeam.Fire("Criminal")
		TeamSelectController.Hide()
	end)
	Screens.Button(panel, "Police").Activated:Connect(function()
		Net.RequestTeam.Fire("Police")
		TeamSelectController.Hide()
	end)

	local player = Players.LocalPlayer
	if player.Character then
		TeamSelectController.Show()
	else
		player.CharacterAdded:Once(function()
			TeamSelectController.Show()
		end)
	end
end

return TeamSelectController
