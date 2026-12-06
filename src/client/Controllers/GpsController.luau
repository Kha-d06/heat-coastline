--!strict
--[[
	GpsController — minimap + GPS routing over the road graph (Net.RoadGraphSync).
	The minimap canvas rotates with the camera; roads are drawn once, then the World
	frame is offset each frame so the player stays centred.

		GpsController.SetWaypoint(position, "Bayview Docks")
		GpsController.SetBlip("heist:jewelry", position, "Accent.Pink")
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Theme = require(ReplicatedStorage.Shared.Config.Theme)
local Signal = require(ReplicatedStorage.Shared.Core.Signal)
local RoadGraph = require(ReplicatedStorage.Shared.World.RoadGraph)
local Screens = require(script.Parent.Parent.UI.Screens)
local Net = require(script.Parent.Parent.Net)

local PIXELS_PER_STUD = 0.12
local ARRIVE_DISTANCE = 35
local REROUTE_DISTANCE = 80

local player = Players.LocalPlayer
local graph: RoadGraph.RoadGraph? = nil
local world: Frame
local roadsLayer: Frame
local routeLayer: Frame
local blipLayer: Frame
local canvasScale: UIScale
local waypoint: { Position: Vector3, Label: string }? = nil
local route: { Vector3 } = {}
local blips: { [string]: Frame } = {}
local routeChanged: Signal.Signal<boolean> = Signal.new()
local graphReady: Signal.Signal<> = Signal.new()

local GpsController = {}
GpsController.Name = "GpsController"
GpsController.RouteChanged = routeChanged
GpsController.GraphReady = graphReady

local function toMap(position: Vector3): Vector2
	return Vector2.new(position.X * PIXELS_PER_STUD, position.Z * PIXELS_PER_STUD)
end

local function line(parent: Instance, a: Vector3, b: Vector3, thickness: number, color: Color3, transparency: number)
	local pa, pb = toMap(a), toMap(b)
	local delta = pb - pa
	local frame = Instance.new("Frame")
	frame.BorderSizePixel = 0
	frame.AnchorPoint = Vector2.new(0.5, 0.5)
	frame.Position = UDim2.fromOffset((pa.X + pb.X) / 2, (pa.Y + pb.Y) / 2)
	frame.Size = UDim2.fromOffset(delta.Magnitude + thickness * 0.5, thickness)
	frame.Rotation = math.deg(math.atan2(delta.Y, delta.X))
	frame.BackgroundColor3 = color
	frame.BackgroundTransparency = transparency
	frame.Parent = parent
end

local function clearChildren(parent: Instance)
	for _, child in parent:GetChildren() do
		child:Destroy()
	end
end

local function drawRoads()
	local current = graph
	if not current then
		return
	end
	clearChildren(roadsLayer)
	local drawn: { [string]: boolean } = {}
	for _, node in current.Nodes do
		for _, linkId in node.Links do
			local key = if node.Id < linkId then `{node.Id}:{linkId}` else `{linkId}:{node.Id}`
			if not drawn[key] then
				drawn[key] = true
				local other = current.Nodes[linkId]
				local major = node.Class == "Highway" or node.Class == "Bridge"
				line(
					roadsLayer,
					node.Position,
					other.Position,
					if major then 5 else 3,
					if major then Theme.Colors["Text.Secondary"] else Theme.Colors["Text.Muted"],
					if major then 0.2 else 0.45
				)
			end
		end
	end
end

local function drawRoute()
	clearChildren(routeLayer)
	for index = 1, #route - 1 do
		line(routeLayer, route[index], route[index + 1], 4, Theme.Colors["Accent.Pink"], 0)
	end
end

local function rootPosition(): Vector3?
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	return if root and root:IsA("BasePart") then root.Position else nil
end

local function recompute()
	local current = graph
	local from = rootPosition()
	if not waypoint or not current or not from then
		route = {}
	else
		route = current:FindPath(from, waypoint.Position)
		table.insert(route, 1, from)
	end
	drawRoute()
end

function GpsController.GetGraph(): RoadGraph.RoadGraph?
	return graph
end

function GpsController.SetWaypoint(position: Vector3, label: string)
	waypoint = { Position = position, Label = label }
	recompute()
	GpsController.SetBlip("waypoint", position, "Accent.Pink")
	routeChanged:Fire(true)
end

function GpsController.ClearWaypoint()
	waypoint = nil
	route = {}
	drawRoute()
	GpsController.RemoveBlip("waypoint")
	routeChanged:Fire(false)
end

function GpsController.GetWaypoint(): (Vector3?, string?)
	if waypoint then
		return waypoint.Position, waypoint.Label
	end
	return nil, nil
end

function GpsController.SetBlip(id: string, position: Vector3, token: string)
	local blip = blips[id]
	if not blip then
		local created = Instance.new("Frame")
		created.Name = id
		created.AnchorPoint = Vector2.new(0.5, 0.5)
		created.Size = UDim2.fromOffset(10, 10)
		created.BorderSizePixel = 0
		created.ZIndex = 3
		local corner = Instance.new("UICorner")
		corner.CornerRadius = UDim.new(1, 0)
		corner.Parent = created
		created.Parent = blipLayer
		blips[id] = created
		blip = created
	end
	local point = toMap(position)
	blip.Position = UDim2.fromOffset(point.X, point.Y)
	blip.BackgroundColor3 = Theme.Colors[token] or Theme.Colors["Accent.Cyan"]
end

function GpsController.RemoveBlip(id: string)
	local blip = blips[id]
	if blip then
		blip:Destroy()
		blips[id] = nil
	end
end

local function layer(name: string, parent: Instance, z: number): Frame
	local frame = Instance.new("Frame")
	frame.Name = name
	frame.BackgroundTransparency = 1
	frame.Size = UDim2.new()
	frame.ZIndex = z
	frame.Parent = parent
	return frame
end

function GpsController:Init()
	Net.RoadGraphSync.On(function(nodes)
		local list: { RoadGraph.Node } = {}
		for _, node in nodes do
			table.insert(list, {
				Id = node.Id,
				Position = node.Position,
				Class = node.Class,
				Links = table.clone(node.Links),
			})
		end
		graph = RoadGraph.new(list)
		drawRoads()
		if waypoint then
			recompute()
		end
		graphReady:Fire()
	end)
end

function GpsController:Start()
	local hud = Screens.Get("HUD")
	local minimap = Screens.Frame(hud, "BottomLeft/Minimap")
	local canvas = Screens.Frame(minimap, "Canvas")
	local arrow = Screens.Label(minimap, "Arrow")
	canvasScale = Instance.new("UIScale")
	canvasScale.Parent = canvas
	world = layer("World", canvas, 1)
	roadsLayer = layer("Roads", world, 1)
	routeLayer = layer("Route", world, 2)
	blipLayer = layer("Blips", world, 3)
	drawRoads()

	local rerouteTimer = 0
	RunService.RenderStepped:Connect(function(dt)
		local camera = workspace.CurrentCamera
		local position = rootPosition()
		if not camera or not position then
			return
		end
		local look = camera.CFrame.LookVector
		local heading = math.deg(math.atan2(look.X, -look.Z))
		canvas.Rotation = -heading
		local mapPoint = toMap(position)
		world.Position = UDim2.fromOffset(-mapPoint.X, -mapPoint.Y)

		local character = player.Character
		local root = character and character:FindFirstChild("HumanoidRootPart")
		if root and root:IsA("BasePart") then
			local facing = root.CFrame.LookVector
			arrow.Rotation = math.deg(math.atan2(facing.X, -facing.Z)) - heading
			local speed = root.AssemblyLinearVelocity.Magnitude
			canvasScale.Scale = math.clamp(1.2 - speed / 250, 0.45, 1.2)
		end

		if waypoint then
			if (Vector3.new(position.X, 0, position.Z) - Vector3.new(waypoint.Position.X, 0, waypoint.Position.Z)).Magnitude < ARRIVE_DISTANCE then
				GpsController.ClearWaypoint()
				return
			end
			rerouteTimer += dt
			if rerouteTimer > 2 then
				rerouteTimer = 0
				local nearest = math.huge
				for _, point in route do
					nearest = math.min(nearest, (point - position).Magnitude)
				end
				if nearest > REROUTE_DISTANCE then
					recompute()
				elseif #route > 0 then
					route[1] = position
					drawRoute()
				end
			end
		end
	end)
end

return GpsController
