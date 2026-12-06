--!strict
--[[
	WantedController — wanted feedback for both teams.
	Police: minimap blips for wanted suspects (exact while Spotted, last-known while
	Searching), dispatch calls → toast + GPS waypoint (P to accept the latest call).
	Criminals: star-change banners; jail countdown objective.
]]

local ContextActionService = game:GetService("ContextActionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Cleanup = require(ReplicatedStorage.Shared.Core.Cleanup)
local GpsController = require(script.Parent.GpsController)
local HudController = require(script.Parent.HudController)
local Net = require(script.Parent.Parent.Net)

local player = Players.LocalPlayer

local WantedController = {}
WantedController.Name = "WantedController"
WantedController.Dependencies = { "GpsController", "HudController" }

local tracked: { [Player]: boolean } = {}
local lastCall: Net.DispatchCall? = nil

local function isPolice(): boolean
	return player:GetAttribute("Team") == "Police"
end

local function refreshBlips()
	local police = isPolice()
	for _, other in Players:GetPlayers() do
		local id = `Suspect_{other.UserId}`
		local stars = other:GetAttribute("Stars")
		local wanted = other ~= player and police and type(stars) == "number" and stars > 0
		if wanted then
			local position: Vector3? = nil
			if other:GetAttribute("WantedState") == "Spotted" then
				local character = other.Character
				local root = character and character:FindFirstChild("HumanoidRootPart")
				if root and root:IsA("BasePart") then
					position = root.Position
				end
			end
			if not position then
				local known = other:GetAttribute("LastKnown")
				position = if typeof(known) == "Vector3" then known else nil
			end
			if position then
				GpsController.SetBlip(id, position, if other:GetAttribute("WantedState") == "Spotted" then "Status.Danger" else "Accent.Sunset")
				tracked[other] = true
			end
		elseif tracked[other] then
			GpsController.RemoveBlip(id)
			tracked[other] = nil
		end
	end
end

function WantedController:Start()
	Net.Dispatch.On(function(call)
		lastCall = call
		local suspect = Players:GetPlayerByUserId(call.Suspect)
		local name = if suspect then suspect.DisplayName else "Unknown"
		HudController.Toast("Danger", `DISPATCH {string.rep("★", call.Stars)} {call.Crime} · {call.Region} · {name}  [P]`)
	end)

	ContextActionService:BindAction("HC_AcceptDispatch", function(_, state)
		local call = lastCall
		if state == Enum.UserInputState.Begin and call and isPolice() then
			GpsController.SetWaypoint(call.Position, `Dispatch: {call.Crime}`)
			lastCall = nil
		end
		return Enum.ContextActionResult.Pass
	end, false, Enum.KeyCode.P, Enum.KeyCode.DPadDown)

	local previousStars = 0
	player:GetAttributeChangedSignal("Stars"):Connect(function()
		local value = player:GetAttribute("Stars")
		local stars = if type(value) == "number" then value else 0
		if stars > previousStars then
			HudController.Banner(string.rep("★", stars), "Wanted level increased", 2.5)
		end
		previousStars = stars
	end)

	local jailCleaner = Cleanup.new()
	player:GetAttributeChangedSignal("JailedUntil"):Connect(function()
		jailCleaner:Clean()
		local releaseAt = player:GetAttribute("JailedUntil")
		if type(releaseAt) == "number" then
			HudController.SetObjective("Locked up", "Serve your time — you'll be released at your spawn", releaseAt)
			jailCleaner:Add(function()
				HudController.SetObjective(nil)
			end)
		end
	end)

	local accumulator = 0
	RunService.Heartbeat:Connect(function(dt)
		accumulator += dt
		if accumulator >= 0.25 then
			accumulator = 0
			refreshBlips()
		end
	end)
	Players.PlayerRemoving:Connect(function(other)
		if tracked[other] then
			GpsController.RemoveBlip(`Suspect_{other.UserId}`)
			tracked[other] = nil
		end
	end)
end

return WantedController
