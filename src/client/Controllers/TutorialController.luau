--!strict
--[[
	TutorialController — renders the Coach card for the onboarding track, sets the GPS
	waypoint for location steps, reports phone opening, and hides itself when hints are off.
]]

local TweenService = game:GetService("TweenService")

local AudioController = require(script.Parent.AudioController)
local GpsController = require(script.Parent.GpsController)
local HudController = require(script.Parent.HudController)
local Screens = require(script.Parent.Parent.UI.Screens)
local Net = require(script.Parent.Parent.Net)

local status: Net.TutorialStatus? = nil
local card: Frame
local ownsWaypoint = false

local TutorialController = {}
TutorialController.Name = "TutorialController"
TutorialController.Dependencies = { "AudioController", "GpsController", "HudController" }

function TutorialController.IsActive(): boolean
	local current = status
	return current ~= nil and not current.Done
end

local function render()
	local current = status
	local hints = AudioController.GetSetting("TutorialHints") >= 0.5
	if not current or current.Done then
		card.Visible = false
		if ownsWaypoint then
			GpsController.ClearWaypoint()
			ownsWaypoint = false
		end
		return
	end
	card.Visible = hints
	Screens.Label(card, "Header").Text = `TUTORIAL · {current.Step}/{current.Total}`
	Screens.Label(card, "Title").Text = current.Title
	Screens.Label(card, "Body").Text = current.Text
	local fill = Screens.Find(card, "Progress/Fill") :: Frame
	TweenService:Create(fill, TweenInfo.new(0.3), {
		Size = UDim2.fromScale(math.clamp((current.Step - 1) / math.max(current.Total, 1), 0.04, 1), 1),
	}):Play()
	local waypoint = current.Waypoint
	if waypoint then
		GpsController.SetWaypoint(waypoint, current.Title)
		ownsWaypoint = true
	elseif ownsWaypoint then
		GpsController.ClearWaypoint()
		ownsWaypoint = false
	end
end

function TutorialController:Init()
	local gui = Screens.Get("Coach")
	card = Screens.Frame(gui, "Card")
end

function TutorialController:Start()
	Net.TutorialState.On(function(data)
		local previous = status
		status = data
		if previous and not previous.Done and data.Done then
			HudController.Banner("YOU'RE READY", "The coast is yours", 3)
		elseif data.Done == false and (not previous or previous.Step ~= data.Step) then
			HudController.Toast("Info", `Tutorial: {data.Title}`)
		end
		render()
	end)
	Screens.Button(card, "Skip").Activated:Connect(function()
		Net.TutorialAction.Fire("Skip")
	end)
	-- Phone opening is a UI-only step: report the first time the device shows.
	local phone = Screens.Get("Phone")
	local device = Screens.Frame(phone, "Device")
	device:GetPropertyChangedSignal("Visible"):Connect(function()
		local current = status
		if device.Visible and current and not current.Done and current.Step == 1 then
			Net.TutorialAction.Fire("OpenedPhone")
		end
	end)
	-- Re-render when hint visibility changes from Settings.
	task.spawn(function()
		local last = AudioController.GetSetting("TutorialHints")
		while true do
			task.wait(1)
			local now = AudioController.GetSetting("TutorialHints")
			if now ~= last then
				last = now
				render()
			end
		end
	end)
end

return TutorialController
