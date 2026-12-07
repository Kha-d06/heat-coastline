--!strict
--[[
	ConvoyService — scheduled road runs (Config/Heists.Runs), each kind independent:
	  ArmoredConvoy — armored truck; shoot it to a stop, drill the rear doors, grab crates.
	  CourierVan    — soft target; stop it and grab parcels (no drill).
	  VipEscort     — police escort a motorcade: officers nearby earn pay each minute and
	                  a delivery bonus; criminals who stop it collect a ransom instead.
	Runs drive a road-graph route (ConvoyRoute markers or a random walk) kinematically.
	Hitting a run with attribute Damageable reports a crime; at the run's
	DisableHealthFraction it stops and (for heist runs) HeistService takes over the
	model as a dynamic site. ReplicatedStorage `Run_<Kind>` = position while on the road
	(ConvoyActive/ConvoyPosition kept for the armored convoy).
]]

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Heists = require(ReplicatedStorage.Shared.Config.Heists)
local Tags = require(ReplicatedStorage.Shared.Config.Tags)
local Vehicles = require(ReplicatedStorage.Shared.Config.Vehicles)
local Logger = require(ReplicatedStorage.Shared.Core.Logger)
local Signal = require(ReplicatedStorage.Shared.Core.Signal)
local CombatService = require(script.Parent.CombatService)
local CrimeService = require(script.Parent.CrimeService)
local EconomyService = require(script.Parent.EconomyService)
local HeistService = require(script.Parent.HeistService)
local RankService = require(script.Parent.RankService)
local RoadNetworkService = require(script.Parent.RoadNetworkService)
local TeamService = require(script.Parent.TeamService)
local VehicleFactory = require(script.Parent.Parent.Vehicles.VehicleFactory)
local Net = require(script.Parent.Parent.Net)

local log = Logger.new("Convoy")
local Escort = Heists.Escort

type Run = {
	Definition: Heists.RunDefinition,
	Model: Model,
	Path: { Vector3 },
	Index: number,
	Health: number,
	MaxHealth: number,
	Disabled: boolean,
	Attackers: { [Player]: boolean },
	EscortSeconds: { [Player]: number },
}

local active: { [Heists.RunKind]: Run } = {}

local escortDelivered: Signal.Signal<Player> = Signal.new()

local ConvoyService = {}
ConvoyService.Name = "ConvoyService"
ConvoyService.EscortDelivered = escortDelivered -- each paid escorting officer
ConvoyService.Dependencies =
	{ "CombatService", "CrimeService", "EconomyService", "HeistService", "RankService", "RoadNetworkService", "TeamService" }

local function routeNodes(minNodes: number): { Vector3 }
	local graph = RoadNetworkService.Get()
	if graph.Count < 2 then
		return {}
	end
	local markers: { BasePart } = {}
	for _, marker in CollectionService:GetTagged(Tags.ConvoyRoute) do
		if marker:IsA("BasePart") then
			table.insert(markers, marker)
		end
	end
	local rng = Random.new()
	if #markers >= 2 then
		local a = markers[rng:NextInteger(1, #markers)]
		local b = a
		while b == a do
			b = markers[rng:NextInteger(1, #markers)]
		end
		return graph:FindPath(a.Position, b.Position)
	end
	local ids = {}
	for id in graph.Nodes do
		table.insert(ids, id)
	end
	local walk = graph:RandomWalk(ids[rng:NextInteger(1, #ids)], minNodes * 2, rng)
	local points = {}
	for _, id in walk do
		table.insert(points, graph.Nodes[id].Position)
	end
	return points
end

local function notifyAll(team: "Criminal" | "Police" | nil, kind: "Info" | "Success" | "Danger", text: string)
	for _, player in Players:GetPlayers() do
		if team == nil or TeamService.GetTeam(player) == team then
			Net.Notify.Fire(player, { Kind = kind, Text = text })
		end
	end
end

local function publish(run: Run, position: Vector3?)
	local kind = run.Definition.Kind
	ReplicatedStorage:SetAttribute(`Run_{kind}`, position)
	if kind == "ArmoredConvoy" then
		ReplicatedStorage:SetAttribute("ConvoyActive", if position then true else nil)
		ReplicatedStorage:SetAttribute("ConvoyPosition", position)
	end
end

local function addLoot(run: Run, chassis: BasePart, body: Vector3)
	local definition = run.Definition
	local model = run.Model
	if definition.DrillDoors then
		local doors = Instance.new("Part")
		doors.Name = "RearDoors"
		doors.Anchored = true
		doors.Size = Vector3.new(body.X * 0.9, body.Y * 1.6, 0.4)
		doors.CFrame = chassis.CFrame * CFrame.new(0, body.Y * 0.6, body.Z / 2 + 0.3)
		doors.Color = Color3.fromRGB(70, 74, 82)
		doors.Material = Enum.Material.DiamondPlate
		doors:AddTag(Tags.VaultDoor)
		doors.Parent = model
	end
	for index = 1, definition.Crates do
		local crate = Instance.new("Part")
		crate.Name = `Crate{index}`
		crate.Anchored = true
		crate.Size = Vector3.new(1.6, 1.2, 1.6)
		crate.CFrame = chassis.CFrame
			* CFrame.new((index % 2 - 0.5) * 2.4, body.Y * 0.2, body.Z / 2 - 1.5 - math.floor((index - 1) / 2) * 2)
		crate.Color = if definition.DrillDoors then Color3.fromRGB(60, 160, 90) else Color3.fromRGB(170, 130, 80)
		crate.Material = if definition.DrillDoors then Enum.Material.Metal else Enum.Material.Cardboard
		crate.CanCollide = false
		crate:SetAttribute("Value", definition.CrateValue)
		crate:SetAttribute("HoldSeconds", 2.5)
		crate:AddTag(Tags.LootPile)
		crate.Parent = model
	end
end

local function disable(run: Run)
	run.Disabled = true
	local definition = run.Definition
	local model = run.Model
	model:SetAttribute("Damageable", nil)
	publish(run, nil)
	local chassis = model.PrimaryPart
	local vehicle = Vehicles.Definitions[definition.Vehicle]
	if definition.HeistId and chassis and vehicle then
		model:SetAttribute("HeistId", definition.HeistId)
		addLoot(run, chassis, vehicle.BodySize)
		HeistService.RegisterSite(model, true)
		notifyAll("Police", "Danger", `{definition.DisplayName} stopped — respond!`)
	elseif definition.Kind == "VipEscort" then
		-- Ransom goes to everyone who helped stop the motorcade.
		for attacker in run.Attackers do
			if attacker.Parent == Players and TeamService.IsCriminal(attacker) then
				EconomyService.Add(attacker, "DirtyCash", Escort.Ransom, "VipRansom")
				RankService.AddRep(attacker, "Criminal", Escort.RansomRep)
				Net.Notify.Fire(attacker, { Kind = "Success", Text = `Motorcade stopped — ${Escort.Ransom} ransom` })
			end
		end
		notifyAll("Police", "Danger", "The VIP motorcade was stopped")
		task.delay(20, function()
			model:Destroy()
		end)
	end
	log:Info(`{definition.Kind} disabled`)
end

local function deliver(run: Run)
	local definition = run.Definition
	if definition.Kind == "VipEscort" then
		for officer, seconds in run.EscortSeconds do
			if officer.Parent == Players and TeamService.IsPolice(officer) and seconds >= 30 then
				EconomyService.Add(officer, "Cash", Escort.DeliveryBonus, "VipDelivered")
				RankService.AddRep(officer, "Police", Escort.Rep)
				Net.Notify.Fire(officer, { Kind = "Success", Text = `VIP delivered — +${Escort.DeliveryBonus}` })
				escortDelivered:Fire(officer)
			end
		end
	end
	notifyAll(nil, "Info", `The {definition.DisplayName} reached its destination`)
	run.Model:Destroy()
end

local function spawnRun(definition: Heists.RunDefinition)
	if active[definition.Kind] then
		return
	end
	local vehicle = Vehicles.Definitions[definition.Vehicle]
	if not vehicle then
		log:Warn(`unknown vehicle {definition.Vehicle} for {definition.Kind}`)
		return
	end
	local path = routeNodes(definition.MinRouteNodes)
	if #path < 2 then
		log:Warn(`no road route for {definition.Kind}`)
		return
	end
	local start = CFrame.lookAt(path[1] + Vector3.new(0, 3, 0), path[2] + Vector3.new(0, 3, 0))
	local model = VehicleFactory.Build(vehicle, definition.Color, definition.Plate, start)
	for _, part in model:GetDescendants() do
		if part:IsA("BasePart") then
			part.Anchored = true
		end
	end
	model:SetAttribute("Damageable", true)
	model:SetAttribute("RunKind", definition.Kind)
	if definition.Kind == "ArmoredConvoy" then
		model:SetAttribute("Convoy", true)
	end
	model.Parent = workspace
	local health = vehicle.MaxHealth * definition.HealthMultiplier
	local run: Run = {
		Definition = definition,
		Model = model,
		Path = path,
		Index = 2,
		Health = health,
		MaxHealth = health,
		Disabled = false,
		Attackers = {},
		EscortSeconds = {},
	}
	active[definition.Kind] = run
	if definition.Kind == "VipEscort" then
		notifyAll("Police", "Info", "VIP motorcade departing — escort it for pay")
		notifyAll("Criminal", "Info", "A VIP motorcade is on the move — stop it for a ransom")
	else
		notifyAll(nil, "Info", `A {definition.DisplayName} is on the move`)
	end
	publish(run, start.Position)
end

local function stepRun(run: Run, dt: number)
	local definition = run.Definition
	if run.Model.Parent == nil then
		active[definition.Kind] = nil
		publish(run, nil)
		return
	end
	if run.Disabled then
		return
	end
	local pivot = run.Model:GetPivot()
	local target = run.Path[run.Index]
	if not target then
		deliver(run)
		return
	end
	local goal = target + Vector3.new(0, 3, 0)
	local delta = goal - pivot.Position
	local distance = delta.Magnitude
	local move = definition.Speed * dt
	if distance <= move then
		run.Index += 1
		run.Model:PivotTo(CFrame.lookAt(goal, goal + (if distance > 0.1 then delta.Unit else pivot.LookVector)))
	else
		local position = pivot.Position + delta.Unit * move
		local look = pivot.LookVector:Lerp(delta.Unit, math.min(1, dt * 3))
		run.Model:PivotTo(CFrame.lookAt(position, position + look))
	end
	publish(run, run.Model:GetPivot().Position)
end

-- Escort pay: police within Escort.Radius accrue time; paid per full minute.
local function payEscorts(run: Run, dt: number)
	local position = run.Model:GetPivot().Position
	for _, officer in TeamService.GetPlayers("Police") do
		local character = officer.Character
		local root = character and character:FindFirstChild("HumanoidRootPart")
		if root and root:IsA("BasePart") and (root.Position - position).Magnitude <= Escort.Radius then
			local before = run.EscortSeconds[officer] or 0
			local after = before + dt
			run.EscortSeconds[officer] = after
			if math.floor(after / 60) > math.floor(before / 60) then
				EconomyService.Add(officer, "Cash", Escort.PayPerMinute, "VipEscort")
			end
		end
	end
end

local function step(dt: number)
	for _, run in active do
		stepRun(run, dt)
		if run.Definition.Kind == "VipEscort" and not run.Disabled and run.Model.Parent then
			payEscorts(run, dt)
		end
	end
end

local function onDamaged(model: Instance, amount: number, attacker: Player)
	for _, run in active do
		if run.Model == model and not run.Disabled then
			local truck = run.Model
			if not TeamService.IsCriminal(attacker) then
				return
			end
			local first = run.Health == run.MaxHealth
			run.Health -= amount
			run.Attackers[attacker] = true
			if first then
				local heistId = run.Definition.HeistId
				local heist = if heistId then Heists.Definitions[heistId] else nil
				CrimeService.Report({
					Kind = if heist then heist.Crime else "Assault",
					Offender = attacker,
					Source = "Alarm",
					Position = truck:GetPivot().Position,
					HeatBonus = if heist then heist.HeatBonus else 60,
					OccurredAt = workspace:GetServerTimeNow(),
				})
			end
			if run.Health <= run.MaxHealth * run.Definition.DisableHealthFraction then
				disable(run)
			end
			return
		end
	end
end

-- Spawns a run now (debug / live events). Defaults to the armored convoy.
function ConvoyService.Spawn(kind: Heists.RunKind?)
	local runKind: Heists.RunKind = kind or "ArmoredConvoy"
	local definition = Heists.Runs[runKind]
	if definition then
		spawnRun(definition)
	end
end

function ConvoyService.GetActive(kind: Heists.RunKind): Model?
	local run = active[kind]
	return if run then run.Model else nil
end

function ConvoyService:Init() end

function ConvoyService:Start()
	CombatService.StructureDamaged:Connect(onDamaged)
	for _, definition in Heists.Runs do
		task.delay(definition.FirstDelaySeconds, function()
			while true do
				spawnRun(definition)
				task.wait(definition.IntervalSeconds)
			end
		end)
	end
	RunService.Heartbeat:Connect(step)
end

return ConvoyService
