--!strict
--[[
	CruiseService — rewards for driving together and hanging out.
	• Convoys: ≥ ConvoyMinVehicles driven vehicles within ConvoyRadius moving faster than
	  ConvoyMinSpeed → each driver earns rep + clean cash per minute (capped per session).
	  Passengers count as cruising too (shared radio makes it social).
	• Meetups: players inside a MeetupZone part earn a small rep trickle and are flagged
	  InMeetup (the HUD and phone show it).
]]

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Game = require(ReplicatedStorage.Shared.Config.Game)
local Racing = require(ReplicatedStorage.Shared.Config.Racing)
local Tags = require(ReplicatedStorage.Shared.Config.Tags)
local EconomyService = require(script.Parent.EconomyService)
local PlayerSessionService = require(script.Parent.PlayerSessionService)
local LiveEvent = require(ReplicatedStorage.Shared.World.LiveEvent)
local RankService = require(script.Parent.RankService)
local VehicleService = require(script.Parent.VehicleService)
local Net = require(script.Parent.Parent.Net)

local Cruise = Racing.Cruise
local TICK = 5

local convoySeconds: { [Player]: number } = {}
local convoyMinutesEarned: { [Player]: number } = {}
local meetupSeconds: { [Player]: number } = {}

local CruiseService = {}
CruiseService.Name = "CruiseService"
CruiseService.Dependencies = { "EconomyService", "PlayerSessionService", "RankService", "VehicleService" }

local function inside(part: BasePart, position: Vector3): boolean
	local relative = part.CFrame:PointToObjectSpace(position)
	local half = part.Size / 2
	return math.abs(relative.X) <= half.X and math.abs(relative.Y) <= half.Y + 10 and math.abs(relative.Z) <= half.Z
end

local function tickConvoys()
	local moving: { VehicleService.VehicleState } = {}
	for _, state in VehicleService.GetAll() do
		if state.Driver and VehicleService.GetSpeed(state) >= Cruise.ConvoyMinSpeedStudsPerSecond then
			table.insert(moving, state)
		end
	end
	local inConvoy: { [Player]: number } = {}
	for _, state in moving do
		local count = 0
		for _, other in moving do
			if (other.Chassis.Position - state.Chassis.Position).Magnitude <= Cruise.ConvoyRadiusStuds then
				count += 1
			end
		end
		if count >= Cruise.ConvoyMinVehicles then
			for _, occupant in VehicleService.GetOccupants(state) do
				inConvoy[occupant] = count
			end
		end
	end
	for _, player in Players:GetPlayers() do
		local size = inConvoy[player]
		if size then
			if not player:GetAttribute("InConvoy") then
				Net.Notify.Fire(player, { Kind = "Info", Text = `Convoy x{size} — cruising bonus active` })
			end
			player:SetAttribute("InConvoy", size)
			convoySeconds[player] = (convoySeconds[player] or 0) + TICK
			if convoySeconds[player] >= 60 then
				convoySeconds[player] -= 60
				local earned = convoyMinutesEarned[player] or 0
				if earned < Cruise.ConvoyMaxBonusMinutesPerSession then
					convoyMinutesEarned[player] = earned + 1
					RankService.AddRep(player, "Driver", Cruise.ConvoyRepPerMinute * LiveEvent.Multiplier("CruiseRep"))
					EconomyService.Add(player, "Cash", math.floor(Cruise.ConvoyCashPerMinute * LiveEvent.Multiplier("CruiseCash")), "convoy")
				end
			end
		else
			player:SetAttribute("InConvoy", nil)
		end
	end
end

local function tickMeetups()
	local zones: { BasePart } = {}
	for _, zone in CollectionService:GetTagged(Tags.MeetupZone) do
		if zone:IsA("BasePart") then
			table.insert(zones, zone)
		end
	end
	for _, player in Players:GetPlayers() do
		local character = player.Character
		local root = character and character:FindFirstChild("HumanoidRootPart")
		local present = false
		if root and root:IsA("BasePart") then
			for _, zone in zones do
				if inside(zone, root.Position) then
					present = true
					break
				end
			end
		end
		if present then
			if not player:GetAttribute("InMeetup") then
				Net.Notify.Fire(player, { Kind = "Info", Text = "Car meet — show off your ride" })
			end
			player:SetAttribute("InMeetup", true)
			meetupSeconds[player] = (meetupSeconds[player] or 0) + TICK
			if meetupSeconds[player] >= 60 then
				meetupSeconds[player] -= 60
				RankService.AddRep(player, "Driver", Cruise.MeetupRepPerMinute)
			end
		else
			player:SetAttribute("InMeetup", nil)
		end
	end
end

function CruiseService:Init() end

function CruiseService:Start()
	PlayerSessionService.SessionEnding:Connect(function(session)
		convoySeconds[session.Player] = nil
		convoyMinutesEarned[session.Player] = nil
		meetupSeconds[session.Player] = nil
	end)
	task.spawn(function()
		while true do
			task.wait(TICK)
			if Game.Features.Cruising then
				tickConvoys()
				tickMeetups()
			end
		end
	end)
end

return CruiseService
