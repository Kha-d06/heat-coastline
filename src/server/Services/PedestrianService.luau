--!strict
--[[
	PedestrianService — ambient walkers on city sidewalks (Phase 15).
	• Pooled around players in PortSolara/Bayview: spawn 60–220 studs away, despawn past 320.
	• Simple anchored part-rigs walking the sidewalk beside road-graph links (cheap; no
	  Humanoids). Tagged `Witness`, so they report crimes they can see (WantedService).
	• Gunfire within FleeRadius: they sprint away for a few seconds, then despawn out of view.
]]

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Audio = require(ReplicatedStorage.Shared.Config.Audio)
local Tags = require(ReplicatedStorage.Shared.Config.Tags)
local Traffic = require(ReplicatedStorage.Shared.Config.Traffic)
local RoadGraph = require(ReplicatedStorage.Shared.World.RoadGraph)
local CombatService = require(script.Parent.CombatService)
local RegionService = require(script.Parent.RegionService)
local RoadNetworkService = require(script.Parent.RoadNetworkService)

type Ped = {
	Model: Model,
	From: RoadGraph.Node,
	To: RoadGraph.Node,
	Side: number,
	Progress: number,
	FleeFrom: Vector3?,
	FleeUntil: number,
	Phase: number,
}

local Config = Traffic.Pedestrians
local ROAD_HALF_WIDTH: { [string]: number } = { Arterial = 20, Street = 14, Alley = 8 }
local SHIRTS = { Color3.fromRGB(200, 70, 90), Color3.fromRGB(60, 120, 200), Color3.fromRGB(240, 200, 80), Color3.fromRGB(80, 170, 120), Color3.fromRGB(230, 230, 235), Color3.fromRGB(40, 40, 48) }
local SKIN = { Color3.fromRGB(240, 205, 170), Color3.fromRGB(200, 150, 110), Color3.fromRGB(140, 95, 65), Color3.fromRGB(90, 60, 45) }

local peds: { Ped } = {}
local rng = Random.new()

local PedestrianService = {}
PedestrianService.Name = "PedestrianService"
PedestrianService.Dependencies = { "CombatService", "RegionService", "RoadNetworkService" }

local function roots(): { Vector3 }
	local list: { Vector3 } = {}
	for _, player in Players:GetPlayers() do
		local character = player.Character
		local root = if character then character:FindFirstChild("HumanoidRootPart") else nil
		if root and root:IsA("BasePart") then
			table.insert(list, root.Position)
		end
	end
	return list
end

local function nearest(position: Vector3, points: { Vector3 }): number
	local best = math.huge
	for _, point in points do
		best = math.min(best, (point - position).Magnitude)
	end
	return best
end

local function sidewalkPoint(ped: Ped): (Vector3, Vector3)
	local a, b = ped.From.Position, ped.To.Position
	local length = math.max((b - a).Magnitude, 0.01)
	local direction = (b - a).Unit
	local right = direction:Cross(Vector3.yAxis)
	right = if right.Magnitude > 0.01 then right.Unit else Vector3.xAxis
	local half = math.max(ROAD_HALF_WIDTH[ped.From.Class] or 14, ROAD_HALF_WIDTH[ped.To.Class] or 14)
	local point = a:Lerp(b, math.clamp(ped.Progress / length, 0, 1)) + right * ped.Side * (half + Config.SidewalkOffset) - Vector3.new(0, Traffic.NodeHeightAboveRoad, 0)
	return point, direction
end

local function buildRig(at: CFrame): Model
	local model = Instance.new("Model")
	model.Name = "Pedestrian"
	local function piece(name: string, size: Vector3, offset: Vector3, color: Color3): Part
		local part = Instance.new("Part")
		part.Name = name
		part.Size = size
		part.Anchored = true
		part.CanCollide = false
		part.CanTouch = false
		part.CastShadow = false
		part.Color = color
		part.Material = Enum.Material.SmoothPlastic
		part.CFrame = at * CFrame.new(offset)
		part.Parent = model
		return part
	end
	local skin = SKIN[rng:NextInteger(1, #SKIN)]
	local torso = piece("Torso", Vector3.new(2, 2.4, 1), Vector3.new(0, 3.4, 0), SHIRTS[rng:NextInteger(1, #SHIRTS)])
	piece("Legs", Vector3.new(1.8, 2.2, 0.9), Vector3.new(0, 1.1, 0), Color3.fromRGB(40, 44, 60))
	piece("Head", Vector3.new(1.1, 1.1, 1.1), Vector3.new(0, 5.2, 0), skin)
	model.PrimaryPart = torso
	return model
end

local function spawnNear(graph: RoadGraph.RoadGraph, points: { Vector3 }): boolean
	if #points == 0 or graph.Count < 2 then
		return false
	end
	local anchor = points[rng:NextInteger(1, #points)]
	for _ = 1, 10 do
		local node = graph.Nodes[rng:NextInteger(1, graph.Count)]
		if node and (node.Class == "Street" or node.Class == "Arterial") and #node.Links > 0 then
			local distance = (node.Position - anchor).Magnitude
			local region = RegionService.GetAt(node.Position)
			local inCity = region == "PortSolara" or region == "Bayview"
			if distance >= Config.SpawnMin and distance <= Config.SpawnMax and nearest(node.Position, points) >= Config.SpawnMin and (inCity or not Config.CityOnly) then
				local nextNode = graph.Nodes[node.Links[rng:NextInteger(1, #node.Links)]]
				if nextNode and nextNode.Class ~= "Highway" and nextNode.Class ~= "Bridge" then
					local ped: Ped = {
						Model = nil :: any,
						From = node,
						To = nextNode,
						Side = if rng:NextNumber() < 0.5 then -1 else 1,
						Progress = rng:NextNumber(0, (nextNode.Position - node.Position).Magnitude),
						FleeFrom = nil,
						FleeUntil = 0,
						Phase = rng:NextNumber(0, math.pi * 2),
					}
					local point, direction = sidewalkPoint(ped)
					ped.Model = buildRig(CFrame.lookAt(point, point + direction))
					CollectionService:AddTag(ped.Model, Tags.Witness)
					ped.Model.Parent = workspace
					table.insert(peds, ped)
					return true
				end
			end
		end
	end
	return false
end

local function step(dt: number)
	local graph = RoadNetworkService.Get()
	local points = roots()
	local now = os.clock()
	for index = #peds, 1, -1 do
		local ped = peds[index]
		local model = ped.Model
		if model.Parent == nil then
			table.remove(peds, index)
			continue
		end
		local pivot = model:GetPivot()
		local fleeing = ped.FleeFrom ~= nil and now < ped.FleeUntil
		if nearest(pivot.Position, points) > Config.DespawnDistance or (ped.FleeFrom ~= nil and not fleeing) then
			model:Destroy()
			table.remove(peds, index)
			continue
		end
		local speed = if fleeing then Config.FleeSpeed else Config.WalkSpeed
		ped.Phase += dt * speed * 0.9
		local bob = math.abs(math.sin(ped.Phase)) * 0.25
		if fleeing then
			local away = pivot.Position - (ped.FleeFrom :: Vector3)
			away = Vector3.new(away.X, 0, away.Z)
			away = if away.Magnitude > 0.1 then away.Unit else pivot.LookVector
			local position = pivot.Position + away * speed * dt
			model:PivotTo(CFrame.lookAt(position, position + away))
			continue
		end
		ped.Progress += speed * dt
		local length = (ped.To.Position - ped.From.Position).Magnitude
		if ped.Progress >= length then
			local options: { RoadGraph.Node } = {}
			for _, id in ped.To.Links do
				local node = graph.Nodes[id]
				if node and node ~= ped.From and node.Class ~= "Highway" and node.Class ~= "Bridge" then
					table.insert(options, node)
				end
			end
			if #options == 0 then
				model:Destroy()
				table.remove(peds, index)
				continue
			end
			ped.Progress = 0
			ped.From, ped.To = ped.To, options[rng:NextInteger(1, #options)]
		end
		local point, direction = sidewalkPoint(ped)
		local base = CFrame.lookAt(point, point + direction) * CFrame.new(0, bob, 0)
		-- Pivot is the torso; rebuild from the ground frame.
		model:PivotTo(base * CFrame.new(0, 3.4, 0))
	end
end

function PedestrianService.GetCount(): number
	return #peds
end

function PedestrianService:Init() end

function PedestrianService:Start()
	if not Config.Enabled then
		return
	end
	CombatService.ShotFired:Connect(function(_shooter, origin)
		local now = os.clock()
		for _, ped in peds do
			if (ped.Model:GetPivot().Position - origin).Magnitude < Config.FleeRadius then
				if ped.FleeFrom == nil and Audio.Scream ~= "" and ped.Model.PrimaryPart and math.random() < 0.4 then
					local scream = Instance.new("Sound")
					scream.SoundId = Audio.Scream
					scream.Volume = 0.6
					scream.RollOffMaxDistance = 120
					scream.Parent = ped.Model.PrimaryPart
					scream:Play()
				end
				ped.FleeFrom = origin
				ped.FleeUntil = now + Config.FleeSeconds
			end
		end
	end)
	RunService.Heartbeat:Connect(step)
	task.spawn(function()
		while true do
			task.wait(0.5)
			local points = roots()
			local density = ReplicatedStorage:GetAttribute("PS_PedestrianDensity")
			local scale = if type(density) == "number" then density else 1
			local cap = math.floor(math.min(Config.Max, #points * Config.PerPlayer) * scale)
			if #peds < cap then
				spawnNear(RoadNetworkService.Get(), points)
			end
		end
	end)
end

return PedestrianService
