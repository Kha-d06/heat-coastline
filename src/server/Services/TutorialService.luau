--!strict
--[[
	TutorialService — guided onboarding (Phase 17). One track per team (Config/Tutorial).
	Steps complete from real gameplay signals (summons, heists, fences, arrests…), so the
	tutorial teaches the actual loop. Progress persists in PlayerData.Tutorial; finishing
	either track pays Config/Tutorial.Reward once. Players can skip or restart from the phone.
]]

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Tutorial = require(ReplicatedStorage.Shared.Config.Tutorial)
local RateLimiter = require(ReplicatedStorage.Shared.Util.RateLimiter)
local DataService = require(script.Parent.DataService)
local EconomyService = require(script.Parent.EconomyService)
local GarageService = require(script.Parent.GarageService)
local HeistService = require(script.Parent.HeistService)
local LootService = require(script.Parent.LootService)
local PlayerSessionService = require(script.Parent.PlayerSessionService)
local RankService = require(script.Parent.RankService)
local TeamService = require(script.Parent.TeamService)
local WantedService = require(script.Parent.WantedService)
local Net = require(script.Parent.Parent.Net)

local limiter = RateLimiter.new(4, 1)

local TutorialService = {}
TutorialService.Name = "TutorialService"
TutorialService.Dependencies = {
	"DataService",
	"EconomyService",
	"GarageService",
	"HeistService",
	"LootService",
	"PlayerSessionService",
	"RankService",
	"TeamService",
	"WantedService",
}

local function rootPosition(player: Player): Vector3?
	local character = player.Character
	local root = if character then character:FindFirstChild("HumanoidRootPart") else nil
	return if root and root:IsA("BasePart") then root.Position else nil
end

local function positionOf(instance: Instance): Vector3?
	if instance:IsA("BasePart") then
		return instance.Position
	elseif instance:IsA("Model") then
		return instance:GetPivot().Position
	end
	return nil
end

local function nearestTagged(step: Tutorial.Step, from: Vector3?): Vector3?
	if not step.Tag then
		return nil
	end
	local best: Vector3? = nil
	local bestDistance = math.huge
	for _, instance in CollectionService:GetTagged(step.Tag) do
		if not step.HeistId or instance:GetAttribute("HeistId") == step.HeistId then
			local position = positionOf(instance)
			if position then
				local distance = if from then (position - from).Magnitude else 0
				if distance < bestDistance then
					best, bestDistance = position, distance
				end
			end
		end
	end
	return best
end

local function active(player: Player): (Tutorial.Step?, number, { Tutorial.Step }?)
	local data = DataService.Get(player)
	if not data or data.Tutorial.Completed or data.Tutorial.Skipped then
		return nil, 0, nil
	end
	local track = (Tutorial.Tracks :: any)[data.Tutorial.Track] :: { Tutorial.Step }?
	if not track then
		return nil, 0, nil
	end
	return track[data.Tutorial.Step], data.Tutorial.Step, track
end

local function send(player: Player)
	local data = DataService.Get(player)
	if not data then
		return
	end
	local step, index, track = active(player)
	if not step or not track then
		Net.TutorialState.Fire(player, {
			Track = data.Tutorial.Track,
			Step = 0,
			Total = 0,
			Title = "",
			Text = "",
			Waypoint = nil,
			Done = true,
		})
		return
	end
	Net.TutorialState.Fire(player, {
		Track = data.Tutorial.Track,
		Step = index,
		Total = #track,
		Title = step.Title,
		Text = step.Text,
		Waypoint = nearestTagged(step, rootPosition(player)),
		Done = false,
	})
end

local function start(player: Player, track: string)
	if not (Tutorial.Tracks :: any)[track] then
		return
	end
	DataService.Update(player, function(data)
		if data.Tutorial.Track ~= track then
			data.Tutorial.Track = track
			data.Tutorial.Step = 1
		end
	end)
	send(player)
end

local function finish(player: Player)
	local data = DataService.Get(player)
	if not data or data.Tutorial.Completed then
		return
	end
	local track = data.Tutorial.Track
	DataService.Update(player, function(mutable)
		mutable.Tutorial.Completed = true
	end)
	if not data.Tutorial.Skipped then
		EconomyService.Add(player, "Cash", Tutorial.Reward.Cash, "tutorial")
		RankService.AddRep(player, if track == "Police" then "Police" else "Criminal", Tutorial.Reward.Rep)
		Net.Notify.Fire(player, { Kind = "Success", Text = `Tutorial complete! +${Tutorial.Reward.Cash}` })
	end
	send(player)
end

-- Advance if the player's current step is of `kind`.
function TutorialService.Signal(player: Player, kind: Tutorial.StepKind)
	local step, index, track = active(player)
	if not step or not track or step.Kind ~= kind then
		return
	end
	if index >= #track then
		finish(player)
		return
	end
	DataService.Update(player, function(data)
		data.Tutorial.Step = index + 1
	end)
	Net.Notify.Fire(player, { Kind = "Success", Text = `✓ {step.Title}` })
	send(player)
end

local function poll(player: Player)
	local step = active(player)
	if not step then
		return
	end
	local position = rootPosition(player)
	if step.Kind == "Reach" and position then
		local target = nearestTagged(step, position)
		if target and (target - position).Magnitude <= (step.Radius or 30) then
			TutorialService.Signal(player, "Reach")
		end
	elseif step.Kind == "BagLoot" then
		local carrying = LootService.GetDuffel(player)
		if carrying > 0 then
			TutorialService.Signal(player, "BagLoot")
		end
	elseif step.Kind == "LoseHeat" then
		if WantedService.GetStars(player) == 0 then
			TutorialService.Signal(player, "LoseHeat")
		end
	elseif step.Kind == "Equip" then
		if player:GetAttribute("Equipped") ~= nil then
			TutorialService.Signal(player, "Equip")
		end
	end
end

function TutorialService:Init() end

function TutorialService:Start()
	GarageService.Summoned:Connect(function(player, _model)
		TutorialService.Signal(player, "Summon")
	end)
	HeistService.Escaped:Connect(function(player, _site)
		TutorialService.Signal(player, "Escape")
	end)
	LootService.Sold:Connect(function(player, _amount)
		TutorialService.Signal(player, "Sell")
	end)
	WantedService.Arrested:Connect(function(_suspect, officer, _stars)
		if officer then
			TutorialService.Signal(officer, "Arrest")
		end
	end)

	Net.TutorialAction.On(function(player, op)
		if not limiter:Allow(player) then
			return
		end
		if op == "OpenedPhone" then
			TutorialService.Signal(player, "OpenPhone")
		elseif op == "Skip" then
			DataService.Update(player, function(data)
				data.Tutorial.Skipped = true
			end)
			send(player)
		elseif op == "Restart" then
			local team = TeamService.GetTeam(player)
			DataService.Update(player, function(data)
				data.Tutorial = { Track = "", Step = 0, Completed = false, Skipped = false }
			end)
			if team then
				start(player, if team == "Police" then "Police" else "Criminal")
			end
		end
	end)

	PlayerSessionService.ClientReady:Connect(function(session)
		local player = session.Player
		local cleaner = PlayerSessionService.GetCleaner(player)
		task.spawn(function()
			if not DataService.WaitFor(player) then
				return
			end
			local function onTeam()
				local team = TeamService.GetTeam(player)
				if team then
					start(player, if team == "Police" then "Police" else "Criminal")
				end
			end
			cleaner:Add(player:GetAttributeChangedSignal("Team"):Connect(onTeam))
			onTeam()
		end)
	end)

	task.spawn(function()
		while true do
			task.wait(1)
			for _, player in Players:GetPlayers() do
				poll(player)
			end
		end
	end)
end

return TutorialService
