--!strict
--[[
	TrafficService — ambient AI cars on the road graph (Phase 15).
	• Pooled around players: spawn 180–420 studs from someone, despawn beyond 650.
	• Kinematic (anchored, PivotTo on Heartbeat) like the armored convoy: cheap, no physics
	  fights with player cars. Each car drives its lane (right-hand side), random-walks the
	  graph without U-turns, brakes for players/cars ahead and queues behind other traffic.
	• Stops at red traffic lights (Phase 32, TrafficSignalService); panicking cars run them.
	• Gunfire nearby → panic (faster). Shooting a car (Damageable) also panics it.
	• "Carjack" prompt (criminals): the driver bails, the car becomes a real drivable
	  Ambient vehicle and a Carjacking crime is reported.
	• Traffic cover: WantedService detection modifier shrinks police sighting range for a
	  suspect whose vehicle is surrounded by traffic.
	Model attribute `Traffic` = true; never tagged `Vehicle` (not a VehicleService car).
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Audio = require(ReplicatedStorage.Shared.Config.Audio)
local Traffic = require(ReplicatedStorage.Shared.Config.Traffic)
local Vehicles = require(ReplicatedStorage.Shared.Config.Vehicles)
local RoadGraph = require(ReplicatedStorage.Shared.World.RoadGraph)
local CombatService = require(script.Parent.CombatService)
local CrimeService = require(script.Parent.CrimeService)
local RegionService = require(script.Parent.RegionService)
local RoadNetworkService = require(script.Parent.RoadNetworkService)
local TeamService = require(script.Parent.TeamService)
local TrafficSignalService = require(script.Parent.TrafficSignalService)
local VehicleService = require(script.Parent.VehicleService)
local WantedService = require(script.Parent.WantedService)
local VehicleFactory = require(script.Parent.Parent.Vehicles.VehicleFactory)

type Car = {
	Model: Model,
	Definition: Vehicles.VehicleDefinition,
	Color: string,
	From: RoadGraph.Node,
	To: RoadGraph.Node,
	Progress: number, -- studs travelled along From→To
	Speed: number,
	RideOffset: number,
	PanicUntil: number,
	Prompt: ProximityPrompt,
	BlockedSince: number,
	LastHonk: number,
}

local cars: { Car } = {}
local byModel: { [Model]: Car } = {}
local rng = Random.new()

local TrafficService = {}
TrafficService.Name = "TrafficService"
TrafficService.Dependencies = {
	"CombatService",
	"CrimeService",
	"RegionService",
	"RoadNetworkService",
	"TeamService",
	"TrafficSignalService",
	"VehicleService",
	"WantedService",
}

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

local function nearestDistance(position: Vector3, points: { Vector3 }): number
	local best = math.huge
	for _, point in points do
		best = math.min(best, (point - position).Magnitude)
	end
	return best
end

-- Lane position at `progress` along From→To (right-hand lane, road surface level).
local function laneCFrame(car: Car): CFrame
	local a, b = car.From.Position, car.To.Position
	local length = math.max((b - a).Magnitude, 0.01)
	local t = math.clamp(car.Progress / length, 0, 1)
	local direction = (b - a).Unit
	local right = direction:Cross(Vector3.yAxis)
	right = if right.Magnitude > 0.01 then right.Unit else Vector3.xAxis
	local class = if car.From.Class == "Bridge" or car.To.Class == "Bridge" then "Bridge" else car.To.Class
	local offset = Traffic.LaneOffset[class] or 6
	local point = a:Lerp(b, t) + right * offset - Vector3.new(0, Traffic.NodeHeightAboveRoad, 0)
	return CFrame.lookAt(point, point + direction)
end

local function chooseNext(graph: RoadGraph.RoadGraph, from: RoadGraph.Node, current: RoadGraph.Node): RoadGraph.Node?
	local options: { RoadGraph.Node } = {}
	for _, id in current.Links do
		local node = graph.Nodes[id]
		if node and node ~= from then
			table.insert(options, node)
		end
	end
	if #options == 0 then
		return graph.Nodes[current.Links[1] or -1]
	end
	return options[rng:NextInteger(1, #options)]
end

local function despawn(car: Car)
	local index = table.find(cars, car)
	if index then
		table.remove(cars, index)
	end
	byModel[car.Model] = nil
	car.Model:Destroy()
end

local function carjack(car: Car, player: Player)
	if not TeamService.IsCriminal(player) or car.Model.Parent == nil then
		return
	end
	local character = player.Character
	local root = if character then character:FindFirstChild("HumanoidRootPart") else nil
	if not root or not root:IsA("BasePart") or (root.Position - car.Model:GetPivot().Position).Magnitude > 16 then
		return
	end
	local ground = laneCFrame(car)
	local definition, color = car.Definition, car.Color
	despawn(car)
	local state = VehicleService.Spawn({
		Definition = definition,
		CFrame = ground,
		Kind = "Ambient",
		Color = color,
		Health = 100,
		Fuel = rng:NextInteger(40, 100),
		Locked = false,
	})
	state.Hotwired[player] = true
	state.Model:SetAttribute(`Hotwired_{player.UserId}`, true)
	CrimeService.Report({
		Kind = "Carjacking",
		Offender = player,
		Source = "Witness",
		Position = ground.Position,
		Region = (RegionService.GetAt(ground.Position)) :: any,
		Vehicle = state.Model,
		OccurredAt = workspace:GetServerTimeNow(),
	})
	VehicleService.SeatDriver(player, state, true)
end

local function spawnNear(graph: RoadGraph.RoadGraph, points: { Vector3 }): boolean
	if #points == 0 or graph.Count < 2 then
		return false
	end
	local anchor = points[rng:NextInteger(1, #points)]
	-- Sample a handful of nodes in the spawn band that are not too close to anyone.
	for _ = 1, 12 do
		local id = rng:NextInteger(1, graph.Count)
		local node = graph.Nodes[id]
		if node and #node.Links > 0 then
			local distance = (node.Position - anchor).Magnitude
			if distance >= Traffic.SpawnMin and distance <= Traffic.SpawnMax and nearestDistance(node.Position, points) >= Traffic.SpawnMin then
				local nextNode = graph.Nodes[node.Links[rng:NextInteger(1, #node.Links)]]
				if nextNode then
					local modelId = Traffic.Models[rng:NextInteger(1, #Traffic.Models)]
					local definition = Vehicles.Definitions[modelId]
					if definition then
						local color = Traffic.Colors[rng:NextInteger(1, #Traffic.Colors)]
						local probe: Car = {
							Model = nil :: any,
							Definition = definition,
							Color = color,
							From = node,
							To = nextNode,
							Progress = 0,
							Speed = 0,
							RideOffset = 0,
							PanicUntil = 0,
							Prompt = nil :: any,
							BlockedSince = 0,
							LastHonk = 0,
						}
						local ground = laneCFrame(probe)
						local model = VehicleFactory.Build(definition, color, "", ground)
						model.Name = `Traffic_{modelId}`
						for _, part in model:GetDescendants() do
							if part:IsA("BasePart") then
								part.Anchored = true
							elseif part:IsA("ProximityPrompt") then
								part:Destroy() -- factory prompts are for real vehicles only
							end
						end
						model:SetAttribute("Traffic", true)
						model:SetAttribute("Damageable", true)
						model:SetAttribute("Headlights", true)
						probe.Model = model
						probe.RideOffset = model:GetPivot().Position.Y - ground.Position.Y
						local chassis = model.PrimaryPart :: BasePart
						local prompt = Instance.new("ProximityPrompt")
						prompt.Name = "CarjackPrompt"
						prompt.ActionText = "Carjack"
						prompt.ObjectText = definition.DisplayName
						prompt.HoldDuration = 0.6
						prompt.MaxActivationDistance = 12
						prompt.RequiresLineOfSight = false
						prompt.Parent = chassis
						prompt.Triggered:Connect(function(player: Player)
							carjack(probe, player)
						end)
						probe.Prompt = prompt
						model.Parent = workspace
						table.insert(cars, probe)
						byModel[model] = probe
						return true
					end
				end
			end
		end
	end
	return false
end

-- Anything blocking the lane ahead? (players, player vehicles, other traffic)
local function blocked(car: Car, pivot: CFrame, points: { Vector3 }): number
	local look = pivot.LookVector
	local closest = math.huge
	local function consider(position: Vector3, extra: number)
		local delta = position - pivot.Position
		local ahead = delta:Dot(look)
		if ahead > 0 and ahead < Traffic.BrakeDistance + extra then
			local lateral = (delta - look * ahead).Magnitude
			if lateral < 5 then
				closest = math.min(closest, ahead - extra)
			end
		end
	end
	for _, point in points do
		consider(point, 0)
	end
	for _, other in cars do
		if other ~= car and other.To == car.To then
			consider(other.Model:GetPivot().Position, Traffic.FollowGap - Traffic.BrakeDistance + 6)
		end
	end
	for model in VehicleService.GetAll() do
		local primary = model.PrimaryPart
		if primary then
			consider(primary.Position, 2)
		end
	end
	return closest
end

local function step(dt: number)
	local graph = RoadNetworkService.Get()
	local points = roots()
	local now = os.clock()
	for index = #cars, 1, -1 do
		local car = cars[index]
		if car.Model.Parent == nil then
			table.remove(cars, index)
			byModel[car.Model] = nil
			continue
		end
		local pivot = car.Model:GetPivot()
		if nearestDistance(pivot.Position, points) > Traffic.DespawnDistance then
			despawn(car)
			continue
		end
		local class = if car.From.Class == "Bridge" or car.To.Class == "Bridge" then "Bridge" else car.To.Class
		local cruise = (Traffic.Speeds[class] or 26) * (if now < car.PanicUntil then Traffic.PanicSpeedMultiplier else 1)
		local gap = blocked(car, pivot, points)
		-- Honk at whatever is blocking the lane for a couple of seconds.
		if gap < 8 then
			if car.BlockedSince == 0 then
				car.BlockedSince = now
			elseif now - car.BlockedSince > 2 and now - car.LastHonk > Traffic.HonkCooldown and Audio.TrafficHorn ~= "" then
				car.LastHonk = now
				local horn = Instance.new("Sound")
				horn.SoundId = Audio.TrafficHorn
				horn.Volume = 0.7
				horn.RollOffMaxDistance = 160
				horn.Parent = car.Model.PrimaryPart
				horn:Play()
				task.delay(2, horn.Destroy, horn)
			end
		else
			car.BlockedSince = 0
		end
		local target = if gap < Traffic.BrakeDistance then cruise * math.clamp((gap - 4) / Traffic.BrakeDistance, 0, 1) else cruise
		-- Traffic lights: hold at the stop line on red (and on yellow when there is room).
		-- Panicking drivers run lights.
		if now >= car.PanicUntil and TrafficSignalService.IsSignalized(car.To.Id) then
			local segment = car.To.Position - car.From.Position
			local remaining = segment.Magnitude - car.Progress
			local room = TrafficSignalService.StopDistance(car.To.Id, segment, remaining, car.Speed)
			if room < Traffic.BrakeDistance then
				target = math.min(target, cruise * math.clamp(room / Traffic.BrakeDistance, 0, 1))
			end
		end
		car.Speed += (target - car.Speed) * math.min(1, dt * (if target < car.Speed then 4 else 1.2))
		car.Progress += car.Speed * dt
		local length = (car.To.Position - car.From.Position).Magnitude
		if car.Progress >= length then
			local nextNode = chooseNext(graph, car.From, car.To)
			if not nextNode then
				despawn(car)
				continue
			end
			car.Progress -= length
			car.From, car.To = car.To, nextNode
		end
		local ground = laneCFrame(car)
		-- Smooth heading through corners.
		local look = pivot.LookVector:Lerp(ground.LookVector, math.min(1, dt * 4))
		local position = ground.Position + Vector3.new(0, car.RideOffset, 0)
		car.Model:PivotTo(CFrame.lookAt(position, position + look))
	end
end

function TrafficService.GetCount(): number
	return #cars
end

function TrafficService.IsTraffic(model: Instance?): boolean
	return model ~= nil and model:IsA("Model") and byModel[model] ~= nil
end

function TrafficService:Init() end

function TrafficService:Start()
	if not Traffic.Enabled then
		return
	end
	CombatService.ShotFired:Connect(function(_shooter, origin)
		local now = os.clock()
		for _, car in cars do
			if (car.Model:GetPivot().Position - origin).Magnitude < 120 then
				car.PanicUntil = now + Traffic.PanicSeconds
			end
		end
	end)
	CombatService.StructureDamaged:Connect(function(instance, _amount, _attacker)
		local model = instance:FindFirstAncestorOfClass("Model")
		local car = if instance:IsA("Model") then byModel[instance] elseif model then byModel[model] else nil
		if car then
			car.PanicUntil = os.clock() + Traffic.PanicSeconds
		end
	end)
	WantedService.AddDetectionModifier(function(suspect, position)
		if not VehicleService.GetOccupied(suspect) then
			return 1
		end
		local nearby = 0
		for _, car in cars do
			if (car.Model:GetPivot().Position - position).Magnitude < Traffic.CoverRadius then
				nearby += 1
			end
		end
		return math.max(Traffic.CoverMin, 1 - nearby * Traffic.CoverPerCar)
	end)

	RunService.Heartbeat:Connect(step)
	task.spawn(function()
		while true do
			task.wait(Traffic.SpawnInterval)
			local points = roots()
			local density = ReplicatedStorage:GetAttribute("PS_TrafficDensity")
			local scale = if type(density) == "number" then density else 1
			local cap = math.floor(math.min(Traffic.MaxCars, #points * Traffic.CarsPerPlayer) * scale)
			if #cars < cap then
				spawnNear(RoadNetworkService.Get(), points)
			end
		end
	end)
end

return TrafficService
