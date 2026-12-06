--!strict
--[[
	ConvoyService — the Armored Convoy heist.
	Every Convoy.IntervalSeconds an armored truck drives a road-graph route (between two
	ConvoyRoute markers, or random far nodes) kinematically. Shooting it (attribute
	Damageable) reports HeistAlarm; at DisableHealthFraction it stops, rear doors become a
	VaultDoor (drill) and cash crates appear as LootPiles — then HeistService runs it as a
	dynamic "ArmoredConvoy" site. Police get a dispatch + the truck's live position.
]]

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Heists = require(ReplicatedStorage.Shared.Config.Heists)
local Tags = require(ReplicatedStorage.Shared.Config.Tags)
local Vehicles = require(ReplicatedStorage.Shared.Config.Vehicles)
local Logger = require(ReplicatedStorage.Shared.Core.Logger)
local CombatService = require(script.Parent.CombatService)
local CrimeService = require(script.Parent.CrimeService)
local HeistService = require(script.Parent.HeistService)
local RoadNetworkService = require(script.Parent.RoadNetworkService)
local TeamService = require(script.Parent.TeamService)
local VehicleFactory = require(script.Parent.Parent.Vehicles.VehicleFactory)
local Net = require(script.Parent.Parent.Net)

local log = Logger.new("Convoy")
local Convoy = Heists.Convoy

type Run = {
	Model: Model,
	Path: { Vector3 },
	Index: number,
	Health: number,
	MaxHealth: number,
	Disabled: boolean,
}

local active: Run? = nil

local ConvoyService = {}
ConvoyService.Name = "ConvoyService"
ConvoyService.Dependencies = { "CombatService", "CrimeService", "HeistService", "RoadNetworkService", "TeamService" }

local function routeNodes(): { Vector3 }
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
	local walk = graph:RandomWalk(ids[rng:NextInteger(1, #ids)], Convoy.MinRouteNodes * 2, rng)
	local points = {}
	for _, id in walk do
		table.insert(points, graph.Nodes[id].Position)
	end
	return points
end

local function notifyAll(team: "Criminal" | "Police" | nil, kind: "Info" | "Danger", text: string)
	for _, player in Players:GetPlayers() do
		if team == nil or TeamService.GetTeam(player) == team then
			Net.Notify.Fire(player, { Kind = kind, Text = text })
		end
	end
end

local function disable(run: Run)
	run.Disabled = true
	local model = run.Model
	model:SetAttribute("Damageable", nil)
	model:SetAttribute("HeistId", "ArmoredConvoy")
	local chassis = model.PrimaryPart
	if not chassis then
		return
	end
	local definition = Vehicles.Definitions.ArmoredTruck
	local body = definition.BodySize
	local doors = Instance.new("Part")
	doors.Name = "RearDoors"
	doors.Anchored = true
	doors.Size = Vector3.new(body.X * 0.9, body.Y * 1.6, 0.4)
	doors.CFrame = chassis.CFrame * CFrame.new(0, body.Y * 0.6, body.Z / 2 + 0.3)
	doors.Color = Color3.fromRGB(70, 74, 82)
	doors.Material = Enum.Material.DiamondPlate
	doors:AddTag(Tags.VaultDoor)
	doors.Parent = model
	for index = 1, Convoy.CrateCount do
		local crate = Instance.new("Part")
		crate.Name = `Crate{index}`
		crate.Anchored = true
		crate.Size = Vector3.new(1.6, 1.2, 1.6)
		crate.CFrame = chassis.CFrame * CFrame.new((index % 2 - 0.5) * 2.4, body.Y * 0.2, body.Z / 2 - 1.5 - math.floor((index - 1) / 2) * 2)
		crate.Color = Color3.fromRGB(60, 160, 90)
		crate.Material = Enum.Material.Metal
		crate.CanCollide = false
		crate:SetAttribute("Value", Convoy.CrateValue)
		crate:SetAttribute("HoldSeconds", 2.5)
		crate:AddTag(Tags.LootPile)
		crate.Parent = model
	end
	HeistService.RegisterSite(model, true)
	notifyAll("Police", "Danger", "Armored convoy disabled — respond!")
	log:Info("convoy disabled")
end

local function spawnConvoy()
	if active then
		return
	end
	local path = routeNodes()
	if #path < 2 then
		log:Warn("no road route for the convoy")
		return
	end
	local definition = Vehicles.Definitions.ArmoredTruck
	local start = CFrame.lookAt(path[1] + Vector3.new(0, 3, 0), path[2] + Vector3.new(0, 3, 0))
	local model = VehicleFactory.Build(definition, "Gunmetal", "SECURE", start)
	for _, part in model:GetDescendants() do
		if part:IsA("BasePart") then
			part.Anchored = true
		end
	end
	model:SetAttribute("Damageable", true)
	model:SetAttribute("Convoy", true)
	model.Parent = workspace
	local run: Run = {
		Model = model,
		Path = path,
		Index = 2,
		Health = definition.MaxHealth,
		MaxHealth = definition.MaxHealth,
		Disabled = false,
	}
	active = run
	notifyAll(nil, "Info", "An armored convoy is on the move")
	ReplicatedStorage:SetAttribute("ConvoyActive", true)
end

local function step(dt: number)
	local run = active
	if not run then
		return
	end
	if run.Model.Parent == nil then
		active = nil
		ReplicatedStorage:SetAttribute("ConvoyActive", nil)
		ReplicatedStorage:SetAttribute("ConvoyPosition", nil)
		return
	end
	if run.Disabled then
		return
	end
	local pivot = run.Model:GetPivot()
	local target = run.Path[run.Index]
	if not target then
		-- Delivered safely: despawn.
		run.Model:Destroy()
		notifyAll(nil, "Info", "The armored convoy reached the vault")
		return
	end
	local goal = target + Vector3.new(0, 3, 0)
	local delta = goal - pivot.Position
	local distance = delta.Magnitude
	local move = Convoy.Speed * dt
	if distance <= move then
		run.Index += 1
		run.Model:PivotTo(CFrame.lookAt(goal, goal + (if distance > 0.1 then delta.Unit else pivot.LookVector)))
	else
		local position = pivot.Position + delta.Unit * move
		local look = pivot.LookVector:Lerp(delta.Unit, math.min(1, dt * 3))
		run.Model:PivotTo(CFrame.lookAt(position, position + look))
	end
	ReplicatedStorage:SetAttribute("ConvoyPosition", run.Model:GetPivot().Position)
end

function ConvoyService.Spawn()
	spawnConvoy()
end

function ConvoyService:Init() end

function ConvoyService:Start()
	CombatService.StructureDamaged:Connect(function(model: Instance, amount: number, attacker: Player)
		local run = active
		if not run or run.Model ~= model or run.Disabled then
			return
		end
		local truck = run.Model
		if not TeamService.IsCriminal(attacker) then
			return
		end
		local first = run.Health == run.MaxHealth
		run.Health -= amount
		if first then
			CrimeService.Report({
				Kind = "HeistAlarm",
				Offender = attacker,
				Source = "Alarm",
				Position = truck:GetPivot().Position,
				HeatBonus = Heists.Definitions.ArmoredConvoy.HeatBonus,
				OccurredAt = workspace:GetServerTimeNow(),
			})
		end
		if run.Health <= run.MaxHealth * Convoy.DisableHealthFraction then
			disable(run)
		end
	end)
	task.delay(Convoy.FirstDelaySeconds, function()
		while true do
			spawnConvoy()
			task.wait(Convoy.IntervalSeconds)
		end
	end)
	RunService.Heartbeat:Connect(step)
end

return ConvoyService
