--!strict
--[[
	RaceController — race HUD, checkpoint markers, countdown, results and 1v1 offers.
	Y / ButtonY accepts a challenge, N / ButtonB declines. Backspace leaves a race.
]]

local ContextActionService = game:GetService("ContextActionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Cleanup = require(ReplicatedStorage.Shared.Core.Cleanup)
local Signal = require(ReplicatedStorage.Shared.Core.Signal)
local GpsController = require(script.Parent.GpsController)
local HudController = require(script.Parent.HudController)
local Net = require(script.Parent.Parent.Net)

local RaceController = {}
RaceController.Name = "RaceController"
RaceController.Dependencies = { "GpsController", "HudController" }

local leaderboard: Signal.Signal<Net.LeaderboardPayload> = Signal.new()
RaceController.LeaderboardReceived = leaderboard

local markers = Cleanup.new()
local current: Net.RaceStatus? = nil
local countdownFor: number? = nil
local pendingOffer: Net.ChallengeOfferData? = nil

local function ordinal(n: number): string
	local suffix = if n % 10 == 1 and n % 100 ~= 11
		then "st"
		elseif n % 10 == 2 and n % 100 ~= 12 then "nd"
		elseif n % 10 == 3 and n % 100 ~= 13 then "rd"
		else "th"
	return `{n}{suffix}`
end

local function marker(position: Vector3, primary: boolean): Part
	local part = Instance.new("Part")
	part.Name = "HC_Checkpoint"
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	part.Shape = Enum.PartType.Cylinder
	part.Material = Enum.Material.Neon
	part.Color = if primary then Color3.fromRGB(255, 61, 165) else Color3.fromRGB(0, 229, 255)
	part.Transparency = if primary then 0.55 else 0.8
	part.Size = Vector3.new(60, 18, 18)
	part.CFrame = CFrame.new(position + Vector3.new(0, 30, 0)) * CFrame.Angles(0, 0, math.rad(90))
	part.Parent = workspace.CurrentCamera
	return part
end

local function clear()
	markers:Clean()
	current = nil
	countdownFor = nil
	HudController.SetRace(false)
	GpsController.ClearWaypoint()
end

function RaceController.Request(raceId: string)
	Net.LeaderboardRequest.Fire(raceId)
end

function RaceController.SetWager(amount: number)
	Net.ChallengeWager.Fire(math.max(0, math.floor(amount)))
end

function RaceController.IsRacing(): boolean
	local status = current
	return status ~= nil and (status.State == "Racing" or status.State == "Countdown")
end

function RaceController:Start()
	Net.RaceUpdate.On(function(status)
		if status.State == "Cancelled" or status.State == "Finished" then
			clear()
			return
		end
		local previous = current
		current = status
		local lap = if status.Laps > 1 then `LAP {status.Lap}/{status.Laps}` else `CP {status.CheckpointIndex}/{status.CheckpointCount}`
		local started = if status.State == "Racing" then status.StartAt else nil
		HudController.SetRace(true, `{ordinal(status.Position)} / {status.Racers}`, lap, started)
		if not previous or previous.CheckpointIndex ~= status.CheckpointIndex or previous.Lap ~= status.Lap then
			markers:Clean()
			markers:Add(marker(status.Next, true))
			markers:Add(marker(status.After, false))
			GpsController.SetWaypoint(status.Next, status.Title)
		end
		if status.State == "Countdown" and countdownFor ~= status.StartAt then
			countdownFor = status.StartAt
			local startAt = status.StartAt
			task.spawn(function()
				while workspace:GetServerTimeNow() < startAt do
					local left = math.ceil(startAt - workspace:GetServerTimeNow())
					HudController.Banner(tostring(left), status.Title, 0.9)
					task.wait(1)
				end
				HudController.Banner("GO!", status.Title, 1)
			end)
		elseif status.State == "Lobby" and not previous then
			HudController.Banner(string.upper(status.Title), "Waiting for racers…  Backspace to leave", 3)
		end
	end)

	Net.RaceResults.On(function(result)
		clear()
		HudController.ShowResults(result.Title, result.Lines)
	end)

	Net.LeaderboardData.On(function(payload)
		leaderboard:Fire(payload)
	end)

	Net.ChallengeOffer.On(function(offer)
		pendingOffer = offer
		local challenger = Players:GetPlayerByUserId(offer.From)
		local name = if challenger then challenger.DisplayName else "A driver"
		local stakes = if offer.Wager > 0 then ` for ${offer.Wager}` else ""
		HudController.Toast("Warning", `{name} wants to race{stakes}!  Y accept · N decline`)
		task.delay(10, function()
			if pendingOffer == offer then
				pendingOffer = nil
			end
		end)
	end)

	ContextActionService:BindAction("HC_ChallengeAnswer", function(_, state, input)
		local offer = pendingOffer
		if state ~= Enum.UserInputState.Begin or not offer then
			return Enum.ContextActionResult.Pass
		end
		pendingOffer = nil
		local accept = input.KeyCode == Enum.KeyCode.Y or input.KeyCode == Enum.KeyCode.ButtonY
		Net.ChallengeRespond.Fire({ Id = offer.Id, Accept = accept })
		return Enum.ContextActionResult.Sink
	end, false, Enum.KeyCode.Y, Enum.KeyCode.N)

	ContextActionService:BindAction("HC_LeaveRace", function(_, state)
		if state == Enum.UserInputState.Begin and current then
			Net.RaceLeave.Fire(0)
			clear()
		end
		return Enum.ContextActionResult.Pass
	end, false, Enum.KeyCode.Backspace)
end

return RaceController
