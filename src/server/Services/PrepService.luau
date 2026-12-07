--!strict
--[[
	PrepService — heist prep missions (Config/Prep). A criminal starts a prep for a finale
	from the phone (Net.PrepAction); progress is checked server-side once a second.
	Completed preps are saved in data.Preps[finale] and spent when that player starts the
	finale (HeistService start hook applies Escape/Time/Loot bonuses). Net.PrepUpdate
	drives the HUD objective, waypoint and the phone's planning board.
]]

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Prep = require(ReplicatedStorage.Shared.Config.Prep)
local Tags = require(ReplicatedStorage.Shared.Config.Tags)
local Logger = require(ReplicatedStorage.Shared.Core.Logger)
local Signal = require(ReplicatedStorage.Shared.Core.Signal)
local CrimeService = require(script.Parent.CrimeService)
local DataService = require(script.Parent.DataService)
local HeistService = require(script.Parent.HeistService)
local PlayerSessionService = require(script.Parent.PlayerSessionService)
local RoadNetworkService = require(script.Parent.RoadNetworkService)
local StateService = require(script.Parent.StateService)
local TeamService = require(script.Parent.TeamService)
local VehicleService = require(script.Parent.VehicleService)
local Net = require(script.Parent.Parent.Net)

local log = Logger.new("Prep")

type Active = {
	Finale: string,
	Prep: Prep.PrepDefinition,
	Target: Vector3,
	Progress: number,
	StartedAt: number,
	Pickup: BasePart?,
}

local active: { [Player]: Active } = {}
local completedSignal: Signal.Signal<Player, string, string> = Signal.new()

local PrepService = {}
PrepService.Name = "PrepService"
PrepService.Dependencies = {
	"CrimeService",
	"DataService",
	"HeistService",
	"PlayerSessionService",
	"RoadNetworkService",
	"StateService",
	"TeamService",
	"VehicleService",
}
PrepService.Completed = completedSignal

local function notify(player: Player, kind: "Info" | "Success" | "Warning" | "Danger", text: string)
	Net.Notify.Fire(player, { Kind = kind, Text = text })
end

local function rootOf(player: Player): BasePart?
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	return if root and root:IsA("BasePart") then root else nil
end

local function completedList(player: Player): { string }
	local list: { string } = {}
	local data = DataService.Get(player)
	if data then
		for finale, preps in data.Preps do
			for id in preps do
				table.insert(list, `{finale}:{id}`)
			end
		end
	end
	return list
end

local function send(player: Player)
	local current = active[player]
	Net.PrepUpdate.Fire(player, {
		Finale = if current then current.Finale else "",
		Prep = if current then current.Prep.Id else "",
		Objective = if current then current.Prep.Objective else "",
		Waypoint = if current then current.Target else nil,
		Active = current ~= nil,
		Completed = completedList(player),
	})
end

local function siteCenter(finale: string): Vector3?
	for _, site in HeistService.GetSites() do
		if site.Definition.Id == finale then
			return site.Center
		end
	end
	return nil
end

local function nearestSafehouse(position: Vector3): Vector3?
	local best: Vector3? = nil
	local bestDistance = math.huge
	for _, marker in CollectionService:GetTagged(Tags.Safehouse) do
		if marker:IsA("BasePart") then
			local distance = (marker.Position - position).Magnitude
			if distance < bestDistance then
				best, bestDistance = marker.Position, distance
			end
		end
	end
	return best
end

local function spawnPickup(player: Player, current: Active, from: Vector3): Vector3?
	local graph = RoadNetworkService.Get()
	local candidates: { Vector3 } = {}
	for _, node in graph.Nodes do
		local distance = (node.Position - from).Magnitude
		if distance >= Prep.PickupMinDistance and distance <= Prep.PickupMaxDistance then
			table.insert(candidates, node.Position)
		end
	end
	if #candidates == 0 then
		for _, node in graph.Nodes do
			table.insert(candidates, node.Position)
		end
	end
	if #candidates == 0 then
		return nil
	end
	local spot = candidates[math.random(1, #candidates)] + Vector3.new(6, -0.5, 6)
	local package = Instance.new("Part")
	package.Name = "PrepPackage"
	package.Anchored = true
	package.CanCollide = false
	package.Size = Vector3.new(2, 1.4, 2)
	package.Color = Color3.fromRGB(200, 150, 60)
	package.Material = Enum.Material.Cardboard
	package.Position = spot
	local prompt = Instance.new("ProximityPrompt")
	prompt.ActionText = "Take"
	prompt.ObjectText = current.Prep.DisplayName
	prompt.HoldDuration = 1.5
	prompt.MaxActivationDistance = 10
	prompt.RequiresLineOfSight = false
	prompt.Parent = package
	prompt.Triggered:Connect(function(who: Player)
		if who == player and active[player] == current then
			current.Progress = 1
		end
	end)
	package.Parent = workspace
	current.Pickup = package
	return spot
end

local function stop(player: Player)
	local current = active[player]
	if current then
		active[player] = nil
		local pickup = current.Pickup
		if pickup then
			pickup:Destroy()
		end
	end
end

local function complete(player: Player, current: Active)
	stop(player)
	local prep = current.Prep
	DataService.Update(player, function(data)
		local board = data.Preps[current.Finale] or {}
		board[prep.Id] = true
		data.Preps[current.Finale] = board
		if prep.Bonus == "Keycard" then
			data.Tools.Keycard = (data.Tools.Keycard or 0) + 1
		end
	end)
	StateService.MarkDirty(player)
	notify(player, "Success", `Prep done: {prep.DisplayName}`)
	completedSignal:Fire(player, current.Finale, prep.Id)
	send(player)
end

local function begin(player: Player, finale: string, prepId: string)
	local board = (Prep.Boards :: any)[finale] :: { string }?
	local prep = Prep.Preps[prepId]
	if not board or not prep or not table.find(board, prepId) or not TeamService.IsCriminal(player) then
		return
	end
	local data = DataService.Get(player)
	if data and data.Preps[finale] and data.Preps[finale][prepId] then
		notify(player, "Info", "Already done — spend it on the finale")
		return
	end
	local root = rootOf(player)
	if not root then
		return
	end
	stop(player)
	local current: Active = {
		Finale = finale,
		Prep = prep,
		Target = root.Position,
		Progress = 0,
		StartedAt = os.clock(),
		Pickup = nil,
	}
	local target: Vector3? = nil
	if prep.Kind == "Scout" then
		target = siteCenter(finale)
	elseif prep.Kind == "Deliver" then
		target = nearestSafehouse(root.Position)
	else
		target = spawnPickup(player, current, root.Position)
	end
	if not target then
		notify(player, "Warning", "That prep isn't available on this server")
		return
	end
	current.Target = target
	active[player] = current
	notify(player, "Info", `Prep started: {prep.DisplayName}`)
	send(player)
	log:Info(`{player.Name} started {finale}:{prepId}`)
end

local function tick()
	local now = os.clock()
	for player, current in active do
		local root = rootOf(player)
		local prep = current.Prep
		if player.Parent ~= Players or not TeamService.IsCriminal(player) then
			stop(player)
		elseif now - current.StartedAt > Prep.TimeoutSeconds then
			stop(player)
			notify(player, "Warning", `Prep failed: {prep.DisplayName} took too long`)
			send(player)
		elseif root then
			if prep.Kind == "Scout" then
				local near = (root.Position - current.Target).Magnitude <= Prep.ScoutRadius
				local seen = player:GetAttribute("WantedState") == "Spotted"
				if near and not seen then
					current.Progress += 1 / (prep.Seconds or 15)
				end
			elseif prep.Kind == "Deliver" then
				local vehicle = VehicleService.GetDriven(player)
				if
					vehicle
					and vehicle.Owner ~= player
					and table.find(prep.Classes or {}, vehicle.Definition.Class)
					and (vehicle.Chassis.Position - current.Target).Magnitude <= Prep.DeliverRadius
				then
					current.Progress = 1
				end
			end
			if current.Progress >= 1 then
				if prep.Kind == "Pickup" then
					CrimeService.Report({
						Kind = "Robbery",
						Offender = player,
						Source = "Witness",
						Position = root.Position,
						HeatBonus = -60,
						OccurredAt = workspace:GetServerTimeNow(),
					})
				end
				complete(player, current)
			end
		end
	end
end

-- Applies the leader's completed preps to a starting finale, then spends them.
local function onHeistStart(site: HeistService.Site, leader: Player)
	local finale = site.Definition.Id
	local data = DataService.Get(leader)
	local board = data and data.Preps[finale]
	if not board or next(board) == nil then
		return
	end
	local applied: { string } = {}
	for prepId in board do
		local prep = Prep.Preps[prepId]
		if prep then
			if prep.Bonus == "Escape" then
				site.EscapeBonus *= prep.Amount
			elseif prep.Bonus == "Time" then
				site.Deadline += prep.Amount
			elseif prep.Bonus == "Loot" then
				site.LootBonus *= prep.Amount
			end
			table.insert(applied, prep.DisplayName)
		end
	end
	DataService.Update(leader, function(mutable)
		mutable.Preps[finale] = nil
	end)
	notify(leader, "Success", `Prep bonuses active: {table.concat(applied, ", ")}`)
	send(leader)
end

function PrepService:Init() end

function PrepService:Start()
	Net.PrepAction.On(function(player: Player, request: Net.PrepRequest)
		if request.Cancel then
			stop(player)
			send(player)
		else
			begin(player, request.Finale, request.Prep)
		end
	end)
	HeistService.AddStartHook(onHeistStart)
	PlayerSessionService.ClientReady:Connect(function(session)
		task.spawn(function()
			if DataService.WaitFor(session.Player) then
				send(session.Player)
			end
		end)
	end)
	PlayerSessionService.SessionEnding:Connect(function(session)
		stop(session.Player)
	end)
	task.spawn(function()
		while true do
			task.wait(1)
			tick()
		end
	end)
end

return PrepService
