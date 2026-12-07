--!strict
--[[
	ShowroomService — featured cars on the Solara Motors pedestals (Tags.ShowroomPedestal).
	Display models are built with VehicleFactory, fully anchored with seats removed, tagged
	ShowroomCar (clients spin them locally) and rotate every Housing.ShowroomRotateSeconds.
	Their prompt opens the dealer menu focused on that model.
]]

local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Housing = require(ReplicatedStorage.Shared.Config.Housing)
local Tags = require(ReplicatedStorage.Shared.Config.Tags)
local Vehicles = require(ReplicatedStorage.Shared.Config.Vehicles)
local Cleanup = require(ReplicatedStorage.Shared.Core.Cleanup)
local Format = require(ReplicatedStorage.Shared.Util.Format)
local VehicleFactory = require(script.Parent.Parent.Vehicles.VehicleFactory)
local Net = require(script.Parent.Parent.Net)

local COLORS = { "Pearl", "Midnight", "Crimson", "Sunset", "Cyan" }

local displays = Cleanup.new()
local rotation = 0

local ShowroomService = {}
ShowroomService.Name = "ShowroomService"
ShowroomService.Dependencies = {}

local function featured(): { Vehicles.VehicleDefinition }
	local list: { Vehicles.VehicleDefinition } = {}
	for _, definition in Vehicles.Definitions do
		if definition.Purchasable and definition.Kind == "Car" and definition.TeamOnly == nil then
			table.insert(list, definition)
		end
	end
	table.sort(list, function(a: Vehicles.VehicleDefinition, b: Vehicles.VehicleDefinition): boolean
		return a.Price > b.Price
	end)
	return list
end

local function display(pedestal: BasePart, definition: Vehicles.VehicleDefinition, colorName: string)
	local top = pedestal.CFrame * CFrame.new(0, pedestal.Size.Y / 2, 0)
	local model = VehicleFactory.Build(definition, colorName, "SHOWRM", top + Vector3.new(0, definition.BodySize.Y / 2 + 1.5, 0))
	for _, descendant in model:GetDescendants() do
		if descendant:IsA("VehicleSeat") or descendant:IsA("Seat") then
			descendant:Destroy()
		elseif descendant:IsA("BasePart") then
			descendant.Anchored = true
			descendant.CanCollide = false
		end
	end
	model.Name = `Showroom_{definition.Id}`
	model:SetAttribute("PedestalCenter", top.Position)
	model:SetAttribute("Price", definition.Price)
	model.ModelStreamingMode = Enum.ModelStreamingMode.Atomic
	CollectionService:AddTag(model, Tags.ShowroomCar)
	local prompt = Instance.new("ProximityPrompt")
	prompt.ActionText = `Buy · {Format.Money(definition.Price)}`
	prompt.ObjectText = definition.DisplayName
	prompt.HoldDuration = 0
	prompt.MaxActivationDistance = 16
	prompt.RequiresLineOfSight = false
	prompt.Parent = pedestal
	displays:Add(prompt)
	displays:Connect(prompt.Triggered, function(player: Player)
		Net.OpenMenu.Fire(player, { Kind = "Dealer", Context = definition.Id })
	end)
	model.Parent = pedestal.Parent
	displays:Add(model)
end

local function refresh()
	displays:Clean()
	local cars = featured()
	if #cars == 0 then
		return
	end
	local pedestals: { BasePart } = {}
	for _, instance in CollectionService:GetTagged(Tags.ShowroomPedestal) do
		if instance:IsA("BasePart") then
			table.insert(pedestals, instance)
		end
	end
	table.sort(pedestals, function(a: BasePart, b: BasePart): boolean
		return (tonumber(a:GetAttribute("Slot")) or 0) < (tonumber(b:GetAttribute("Slot")) or 0)
	end)
	for index, pedestal in pedestals do
		local definition = cars[((rotation + index - 1) % #cars) + 1]
		local colorName = COLORS[((rotation + index) % #COLORS) + 1]
		if not Vehicles.Colors[colorName] then
			colorName = "Pearl"
		end
		display(pedestal, definition, colorName)
	end
	rotation += #pedestals
end

function ShowroomService:Start()
	task.spawn(function()
		while true do
			refresh()
			task.wait(Housing.ShowroomRotateSeconds)
		end
	end)
end

return ShowroomService
