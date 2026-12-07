--!strict
--[[
	JobService — inter-city logistics (Config/Jobs).
	Flow: JobBoard prompt at a JobDepot → menu → JobAccept {Job, Depot}. The server picks a
	destination depot in the destination region, provides the job vehicle (or validates
	your own), and tracks the run until you arrive within DELIVER_RANGE.
	  CargoDelivery: Timed bonus/penalty, Fragile damage penalty.
	  Passenger (VIP): rating drops with impacts; payout scales with rating.
	  Tow: a wreck spawns in the origin region — hook it with a tow truck, deliver it.
	  Smuggling: dirty payout; police get a dispatch and can search the vehicle.
	Convoy bonus: +10% per other driver within CONVOY_RANGE at delivery (max +30%).
]]

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Jobs = require(ReplicatedStorage.Shared.Config.Jobs)
local LiveEvent = require(ReplicatedStorage.Shared.World.LiveEvent)
local Game = require(ReplicatedStorage.Shared.Config.Game)
local Tags = require(ReplicatedStorage.Shared.Config.Tags)
local Vehicles = require(ReplicatedStorage.Shared.Config.Vehicles)
local JobTypes = require(ReplicatedStorage.Shared.Types.Jobs)
local RoadGraph = require(ReplicatedStorage.Shared.World.RoadGraph)
local Logger = require(ReplicatedStorage.Shared.Core.Logger)
local Signal = require(ReplicatedStorage.Shared.Core.Signal)
local CrimeService = require(script.Parent.CrimeService)
local DataService = require(script.Parent.DataService)
local EconomyService = require(script.Parent.EconomyService)
local GarageService = require(script.Parent.GarageService)
local PlayerSessionService = require(script.Parent.PlayerSessionService)
local RankService = require(script.Parent.RankService)
local RegionService = require(script.Parent.RegionService)
local RoadNetworkService = require(script.Parent.RoadNetworkService)
local StateService = require(script.Parent.StateService)
local TeamService = require(script.Parent.TeamService)
local VehicleService = require(script.Parent.VehicleService)
local Net = require(script.Parent.Parent.Net)

local log = Logger.new("Jobs")

local DELIVER_RANGE = 35
local DEPOT_RANGE = 30
local CONVOY_RANGE = 90
local HOOK_RANGE = 20
local SEARCH_RANGE = 14
local SEARCH_BOUNTY = 600

type Run = {
	Player: Player,
	Definition: JobTypes.JobDefinition,
	Destination: BasePart,
	StartedAt: number, -- server time
	Deadline: number,
	Vehicle: VehicleService.VehicleState?,
	ProvidedVehicle: boolean,
	StartHealth: number,
	Rating: number,
	LastHealth: number,
	TowTarget: VehicleService.VehicleState?,
	Hooked: boolean,
	SearchPrompt: ProximityPrompt?,
}

local runs: { [Player]: Run } = {}
local completed: Signal.Signal<Player, JobTypes.JobDefinition, number> = Signal.new()

local JobService = {}
JobService.Name = "JobService"
JobService.Dependencies = {
	"CrimeService",
	"DataService",
	"EconomyService",
	"GarageService",
	"PlayerSessionService",
	"RankService",
	"RegionService",
	"RoadNetworkService",
	"StateService",
	"TeamService",
	"VehicleService",
}
JobService.Completed = completed

local function notify(player: Player, kind: "Info" | "Success" | "Warning" | "Danger", text: string)
	Net.Notify.Fire(player, { Kind = kind, Text = text })
end

local function rootOf(player: Player): BasePart?
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	return if root and root:IsA("BasePart") then root else nil
end

function JobService.GetRun(player: Player): Run?
	return runs[player]
end

local function depots(): { BasePart }
	local list: { BasePart } = {}
	for _, depot in CollectionService:GetTagged(Tags.JobDepot) do
		if depot:IsA("BasePart") then
			table.insert(list, depot)
		end
	end
	return list
end

local function depotRegion(depot: BasePart): string
	local region = depot:GetAttribute("Region")
	if type(region) == "string" then
		return region
	end
	return (RegionService.GetAt(depot.Position))
end

local function findDepot(id: string): BasePart?
	for _, depot in depots() do
		if depot:GetAttribute("DepotId") == id then
			return depot
		end
	end
	return nil
end

local function pickDestination(definition: JobTypes.JobDefinition, origin: BasePart): BasePart?
	local options: { BasePart } = {}
	for _, depot in depots() do
		if depot ~= origin then
			local id = depot:GetAttribute("DepotId")
			-- "Drop…" depots (marinas, helipads) are only used by jobs that list them.
			local listed = if #definition.DestinationDepots == 0
				then string.sub(tostring(id), 1, 4) ~= "Drop"
				else table.find(definition.DestinationDepots, id :: string) ~= nil
			if listed and depotRegion(depot) == definition.DestinationRegion then
				table.insert(options, depot)
			end
		end
	end
	return if #options > 0 then options[math.random(1, #options)] else nil
end

local function vehicleFor(definition: JobTypes.JobDefinition): Vehicles.VehicleDefinition?
	for _, class in definition.VehicleClasses do
		for _, candidate in Vehicles.Definitions do
			local flagged = (candidate.Kind == "Boat" and not Game.Features.Boats)
				or (candidate.Kind == "Helicopter" and not Game.Features.Aircraft)
			if candidate.Class == class and candidate.TeamOnly == nil and candidate.Id ~= "ArmoredTruck" and not flagged then
				return candidate
			end
		end
	end
	return nil
end

local function sendStatus(run: Run, objective: string, active: boolean)
	local detail = if run.Definition.Kind == "Passenger" then string.format("VIP rating %.1f ★", run.Rating) else ""
	local target = if run.TowTarget and not run.Hooked then run.TowTarget.Chassis.Position else run.Destination.Position
	Net.JobUpdate.Fire(run.Player, {
		Job = run.Definition.Id,
		Title = run.Definition.DisplayName,
		Objective = objective,
		Detail = detail,
		Destination = target,
		Deadline = run.Deadline,
		Active = active,
	})
end

local function cleanupRun(run: Run)
	runs[run.Player] = nil
	if run.SearchPrompt then
		run.SearchPrompt:Destroy()
	end
	local vehicle = run.Vehicle
	if vehicle then
		vehicle.Model:SetAttribute("Contraband", nil)
		vehicle.Model:SetAttribute("JobId", nil)
		if run.ProvidedVehicle then
			task.delay(8, function()
				if vehicle.Model.Parent then
					VehicleService.EjectAll(vehicle)
					VehicleService.Despawn(vehicle, "job-ended")
				end
			end)
		end
	end
	local tow = run.TowTarget
	if tow and tow.Model.Parent then
		VehicleService.Despawn(tow, "job-ended")
	end
end

function JobService.Fail(player: Player, reason: string)
	local run = runs[player]
	if not run then
		return
	end
	sendStatus(run, "", false)
	notify(player, "Danger", `Job failed: {reason}`)
	cleanupRun(run)
end

local function addSearchPrompt(run: Run, vehicle: VehicleService.VehicleState)
	local prompt = Instance.new("ProximityPrompt")
	prompt.Name = "SearchPrompt"
	prompt.ActionText = "Search vehicle"
	prompt.ObjectText = "Suspicious cargo"
	prompt.HoldDuration = 2
	prompt.MaxActivationDistance = SEARCH_RANGE
	prompt.RequiresLineOfSight = false
	prompt.UIOffset = Vector2.new(0, 120)
	prompt:SetAttribute("Team", "Police")
	prompt:AddTag(Tags.TeamPrompt)
	prompt.Parent = vehicle.Chassis
	run.SearchPrompt = prompt
	prompt.Triggered:Connect(function(officer: Player)
		local officerRoot = rootOf(officer)
		if not TeamService.IsPolice(officer) or not officerRoot or runs[run.Player] ~= run then
			return
		end
		if (officerRoot.Position - vehicle.Chassis.Position).Magnitude > SEARCH_RANGE + 4 then
			return
		end
		local detection = run.Definition.Detection
		CrimeService.Report({
			Kind = "Smuggling",
			Offender = run.Player,
			Source = "Officer",
			Position = vehicle.Chassis.Position,
			HeatBonus = if detection then detection.ScanHeat * 10 else 0,
			Vehicle = vehicle.Model,
			OccurredAt = workspace:GetServerTimeNow(),
		})
		EconomyService.Add(officer, "Cash", SEARCH_BOUNTY, "contraband-seized")
		RankService.AddRep(officer, "Police", 30)
		notify(officer, "Success", `Contraband seized! +${SEARCH_BOUNTY}`)
		JobService.Fail(run.Player, "contraband seized by police")
	end)
end

local function spawnTowTarget(run: Run, origin: BasePart): boolean
	local region = run.Definition.OriginRegion
	local graph = RoadNetworkService.Get()
	local candidates: { RoadGraph.Node } = {}
	for _, node in graph.Nodes do
		if (RegionService.GetAt(node.Position)) == region and (node.Position - origin.Position).Magnitude > 150 then
			table.insert(candidates, node)
		end
	end
	if #candidates == 0 then
		return false
	end
	local node = candidates[math.random(1, #candidates)]
	local definition = Vehicles.Definitions.Sedan
	local state = VehicleService.Spawn({
		Definition = definition,
		CFrame = CFrame.new(node.Position + Vector3.new(6, 3, 0)) * CFrame.Angles(0, math.random() * math.pi * 2, 0),
		Kind = "Job",
		Color = "Gunmetal",
		Health = 8,
		Fuel = 0,
		Locked = true,
	})
	state.Model:SetAttribute("TowTarget", run.Player.UserId)
	run.TowTarget = state
	local prompt = Instance.new("ProximityPrompt")
	prompt.ActionText = "Hook up"
	prompt.ObjectText = "Breakdown"
	prompt.HoldDuration = 1.5
	prompt.MaxActivationDistance = HOOK_RANGE
	prompt.RequiresLineOfSight = false
	prompt.Parent = state.Chassis
	prompt.Triggered:Connect(function(player: Player)
		if player ~= run.Player or run.Hooked then
			return
		end
		local truck = VehicleService.GetDriven(player)
		if not truck or truck.Definition.Class ~= "TowTruck" then
			notify(player, "Warning", "Back a tow truck up to the wreck")
			return
		end
		if (truck.Chassis.Position - state.Chassis.Position).Magnitude > HOOK_RANGE + 10 then
			return
		end
		run.Hooked = true
		prompt:Destroy()
		for _, part in state.Model:GetDescendants() do
			if part:IsA("BasePart") then
				part.Massless = true
				part.CanCollide = false
			end
		end
		local offset = truck.Definition.BodySize.Z / 2 + definition.BodySize.Z / 2 + 1
		state.Chassis.CFrame = truck.Chassis.CFrame * CFrame.new(0, 1.5, offset) * CFrame.Angles(math.rad(-8), 0, 0)
		local weld = Instance.new("WeldConstraint")
		weld.Part0 = truck.Chassis
		weld.Part1 = state.Chassis
		weld.Parent = state.Chassis
		state.Chassis:SetNetworkOwner(player)
		run.Vehicle = truck
		sendStatus(run, "Tow the wreck to the recovery yard", true)
	end)
	return true
end

function JobService.Accept(player: Player, jobId: string, depotId: string): boolean
	local definition = Jobs[jobId]
	local origin = findDepot(depotId)
	local root = rootOf(player)
	if not definition or not origin or not root or runs[player] then
		return false
	end
	if (root.Position - origin.Position).Magnitude > DEPOT_RANGE + 10 then
		return false
	end
	if
		depotRegion(origin) ~= definition.OriginRegion
		or (#definition.OriginDepots > 0 and table.find(definition.OriginDepots, depotId) == nil)
		or (#definition.OriginDepots == 0 and string.sub(depotId, 1, 4) == "Drop")
	then
		notify(player, "Warning", "That job doesn't start here")
		return false
	end
	if not definition.Legal and not TeamService.IsCriminal(player) then
		notify(player, "Warning", "Smuggling is for criminals")
		return false
	end
	if TeamService.IsPolice(player) then
		notify(player, "Warning", "Go off duty to take civilian jobs")
		return false
	end
	local track = definition.Rep.Track
	if RankService.GetRank(player, track) < definition.MinRank then
		notify(player, "Warning", `Requires {track} rank {definition.MinRank}`)
		return false
	end
	local data = DataService.Get(player)
	local now = workspace:GetServerTimeNow()
	local cooldown = if data then data.JobCooldowns[jobId] else nil
	if cooldown and now < cooldown then
		notify(player, "Warning", `Available again in {math.ceil(cooldown - now)}s`)
		return false
	end
	local destination = pickDestination(definition, origin)
	if not destination then
		notify(player, "Warning", "No destination depot found in the target region")
		return false
	end

	local run: Run = {
		Player = player,
		Definition = definition,
		Destination = destination,
		StartedAt = now,
		Deadline = if definition.TimeLimitSeconds then now + definition.TimeLimitSeconds else 0,
		Vehicle = nil,
		ProvidedVehicle = false,
		StartHealth = 1,
		Rating = 5,
		LastHealth = 1,
		TowTarget = nil,
		Hooked = false,
		SearchPrompt = nil,
	}

	if not definition.AllowPersonalVehicle then
		local vehicleDefinition = vehicleFor(definition)
		local spawnAt = if vehicleDefinition and (vehicleDefinition.Kind == "Boat" or vehicleDefinition.Kind == "Helicopter")
			then GarageService.FindPad(vehicleDefinition.Kind, origin.Position)
			else GarageService.FindRoadSpawn(origin.Position, 250)
		if not vehicleDefinition or not spawnAt then
			notify(player, "Warning", "No job vehicle available here")
			return false
		end
		local state = VehicleService.Spawn({
			Definition = vehicleDefinition,
			CFrame = spawnAt,
			Kind = "Job",
			AssignedTo = player,
			Color = if vehicleDefinition.Class == "Taxi" then "TaxiYellow" else "Pearl",
			Locked = true,
		})
		run.Vehicle = state
		run.ProvidedVehicle = true
		state.Model:SetAttribute("JobId", jobId)
		VehicleService.SeatDriver(player, state, true)
	end
	runs[player] = run

	if definition.Kind == "Tow" then
		if not spawnTowTarget(run, origin) then
			cleanupRun(run)
			notify(player, "Warning", "No breakdowns to recover right now")
			return false
		end
		sendStatus(run, "Drive to the breakdown and hook it up", true)
	elseif definition.Kind == "Passenger" then
		sendStatus(run, "Drive the VIP smoothly to the drop-off", true)
	else
		sendStatus(run, `Deliver to {destination:GetAttribute("DisplayName") or definition.DestinationRegion}`, true)
	end

	local detection = definition.Detection
	if detection and detection.AlertsPoliceOnStart then
		for _, officer in TeamService.GetPlayers("Police") do
			Net.Dispatch.Fire(officer, {
				Crime = "Smuggling tip-off",
				Position = origin.Position + Vector3.new(math.random(-120, 120), 0, math.random(-120, 120)),
				Stars = 1,
				Suspect = 0,
				Region = definition.OriginRegion,
			})
		end
	end
	log:Info(`{player.Name} accepted {jobId}`)
	return true
end

local function hasTrait(definition: JobTypes.JobDefinition, trait: JobTypes.CargoTrait): boolean
	for _, candidate in definition.Traits do
		if candidate == trait then
			return true
		end
	end
	return false
end

local function payout(run: Run): number
	local definition = run.Definition
	local amount = definition.BasePayout
	local now = workspace:GetServerTimeNow()
	if hasTrait(definition, "Timed") and definition.TimeLimitSeconds then
		amount *= if now <= run.Deadline then 1.25 else 0.7
	end
	local vehicle = run.Vehicle
	if hasTrait(definition, "Fragile") and vehicle then
		local lostPercent = math.max(0, (run.StartHealth - vehicle.Health / vehicle.Definition.MaxHealth) * 100)
		amount *= math.max(0.2, 1 - lostPercent * (definition.DamagePenaltyPerPercent or 0.01))
	end
	if definition.Kind == "Passenger" then
		amount *= 0.5 + run.Rating / 10
	end
	-- Convoy bonus: other drivers travelling with you.
	if vehicle then
		local others = 0
		for _, state in VehicleService.GetAll() do
			if state ~= vehicle and state.Driver and state.Driver ~= run.Player then
				if (state.Chassis.Position - vehicle.Chassis.Position).Magnitude <= CONVOY_RANGE then
					others += 1
				end
			end
		end
		if others > 0 then
			amount *= 1 + math.min(others, 3) * 0.1
			notify(run.Player, "Info", `Convoy bonus +{math.min(others, 3) * 10}%`)
		end
	end
	return math.floor(amount)
end

local function deliver(run: Run)
	local definition = run.Definition
	local amount = math.floor(payout(run) * LiveEvent.Multiplier("JobPay"))
	EconomyService.Add(run.Player, definition.PayoutCurrency, amount, `job:{definition.Id}`)
	RankService.AddRep(run.Player, definition.Rep.Track, definition.Rep.Amount)
	DataService.Update(run.Player, function(data)
		data.JobCooldowns[definition.Id] = workspace:GetServerTimeNow() + definition.CooldownSeconds
	end)
	StateService.MarkDirty(run.Player)
	sendStatus(run, "", false)
	notify(run.Player, "Success", `{definition.DisplayName} complete: ${amount}`)
	completed:Fire(run.Player, definition, amount)
	cleanupRun(run)
end

local function tick()
	local now = workspace:GetServerTimeNow()
	for player, run in runs do
		local definition = run.Definition
		if player.Parent ~= Players or player:GetAttribute("Jailed") then
			JobService.Fail(player, "interrupted")
			continue
		end
		if definition.TimeLimitSeconds and now > run.StartedAt + definition.TimeLimitSeconds * 2 then
			JobService.Fail(player, "out of time")
			continue
		end
		-- Bind the player's vehicle when using their own car.
		if not run.Vehicle and definition.Kind ~= "Tow" then
			local driven = VehicleService.GetDriven(player)
			if driven and table.find(definition.VehicleClasses, driven.Definition.Class) then
				run.Vehicle = driven
				run.StartHealth = driven.Health / driven.Definition.MaxHealth
				run.LastHealth = run.StartHealth
				if not definition.Legal then
					driven.Model:SetAttribute("Contraband", true)
					addSearchPrompt(run, driven)
				end
			end
		end
		local vehicle = run.Vehicle
		if vehicle then
			if vehicle.Wrecked or vehicle.Model.Parent == nil then
				JobService.Fail(player, "vehicle destroyed")
				continue
			end
			local health = vehicle.Health / vehicle.Definition.MaxHealth
			if definition.Kind == "Passenger" and health < run.LastHealth - 0.01 then
				run.Rating = math.max(1, run.Rating - (run.LastHealth - health) * 25)
				sendStatus(run, "Drive the VIP smoothly to the drop-off", true)
			end
			run.LastHealth = health
			local driving = VehicleService.GetDriven(player) == vehicle
			local delivered = (vehicle.Chassis.Position - run.Destination.Position).Magnitude <= DELIVER_RANGE
			if driving and delivered and (definition.Kind ~= "Tow" or run.Hooked) then
				deliver(run)
			end
		end
	end
end

function JobService:Init() end

function JobService:Start()
	Net.JobAccept.On(function(player: Player, request)
		JobService.Accept(player, request.Job, request.Depot)
	end)
	Net.JobCancel.On(function(player: Player, _)
		JobService.Fail(player, "cancelled")
	end)
	TeamService.TeamChanged:Connect(function(player: Player)
		JobService.Fail(player, "changed team")
	end)
	PlayerSessionService.SessionEnding:Connect(function(session)
		local run = runs[session.Player]
		if run then
			cleanupRun(run)
		end
	end)
	local accumulator = 0
	RunService.Heartbeat:Connect(function(dt)
		accumulator += dt
		if accumulator >= 0.25 then
			accumulator = 0
			tick()
		end
	end)
end

return JobService
