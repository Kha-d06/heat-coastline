--!strict
--[[
	GarageService — owned vehicles: summon to the nearest road (boats → Marina,
	helicopters → Helipad), buy from the dealer (boats/aircraft behind feature flags).
	One personal vehicle spawned per player; summoning again replaces it.
]]

local CollectionService = game:GetService("CollectionService")
local HttpService = game:GetService("HttpService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Game = require(ReplicatedStorage.Shared.Config.Game)
local Tags = require(ReplicatedStorage.Shared.Config.Tags)
local Products = require(ReplicatedStorage.Shared.Config.Products)
local Vehicles = require(ReplicatedStorage.Shared.Config.Vehicles)
local Water = require(ReplicatedStorage.Shared.Config.Water)
local Signal = require(ReplicatedStorage.Shared.Core.Signal)
local RateLimiter = require(ReplicatedStorage.Shared.Util.RateLimiter)
local DataService = require(script.Parent.DataService)
local EconomyService = require(script.Parent.EconomyService)
local RoadNetworkService = require(script.Parent.RoadNetworkService)
local VehicleService = require(script.Parent.VehicleService)
local Net = require(script.Parent.Parent.Net)

local MAX_GARAGE = 20
local summonLimiter = RateLimiter.new(1, 1 / 8)
local vipSummonLimiter = RateLimiter.new(Products.VIP.SummonBurst, Products.VIP.SummonRefillPerSecond)
local buyLimiter = RateLimiter.new(3, 0.5)

local GarageService = {}
GarageService.Name = "GarageService"
-- (player, model id) after a successful summon.
local summoned: Signal.Signal<Player, string> = Signal.new()
GarageService.Summoned = summoned
GarageService.Dependencies = { "VehicleService", "DataService", "EconomyService", "RoadNetworkService" }

local function notify(player: Player, kind: "Info" | "Success" | "Warning" | "Danger", text: string)
	Net.Notify.Fire(player, { Kind = kind, Text = text })
end

-- A spawn CFrame on the road network near `position`, facing along the road.
function GarageService.FindRoadSpawn(position: Vector3, maxDistance: number): CFrame?
	local graph = RoadNetworkService.Get()
	local node = graph:Nearest(position)
	if not node or (node.Position - position).Magnitude > maxDistance then
		return nil
	end
	local nextId = node.Links[1]
	local nextNode = if nextId then graph.Nodes[nextId] else nil
	local forward = if nextNode then (nextNode.Position - node.Position) else Vector3.new(0, 0, -1)
	forward = Vector3.new(forward.X, 0, forward.Z)
	if forward.Magnitude < 0.1 then
		forward = Vector3.new(0, 0, -1)
	end
	local right = forward.Unit:Cross(Vector3.yAxis)
	local spot = node.Position + right * 7 + Vector3.new(0, 1, 0)
	return CFrame.lookAt(spot, spot + forward.Unit)
end

-- Nearest Marina (boats) or Helipad (helicopters) within Water.SummonRange.
function GarageService.FindPad(kind: "Boat" | "Helicopter" | "Car", position: Vector3): CFrame?
	local tag = if kind == "Boat" then Tags.Marina else Tags.Helipad
	local best: BasePart? = nil
	local bestDistance = Water.SummonRange
	for _, pad in CollectionService:GetTagged(tag) do
		if pad:IsA("BasePart") then
			local distance = (pad.Position - position).Magnitude
			if distance < bestDistance then
				best, bestDistance = pad, distance
			end
		end
	end
	if not best then
		return nil
	end
	local y = if kind == "Boat" then Water.SeaLevel else best.Position.Y + best.Size.Y / 2
	return CFrame.new(best.Position.X, y, best.Position.Z) * best.CFrame.Rotation
end

function GarageService.Summon(player: Player, uid: string): boolean
	local data = DataService.Get(player)
	local record = data and data.Vehicles[uid]
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if not data or not record or not root or not root:IsA("BasePart") then
		return false
	end
	local definition = Vehicles.Definitions[record.Model]
	if not definition then
		return false
	end
	if record.Health <= 0 then
		local fee = Vehicles.Mods.RepairPricePerHealth * 100
		if not EconomyService.Spend(player, "Cash", fee, "VehicleRecovery") then
			notify(player, "Warning", `Your {definition.DisplayName} is wrecked. Recovery costs ${fee}.`)
			return false
		end
		record.Health = 100
		notify(player, "Info", `Recovered your {definition.DisplayName} (-${fee})`)
	end

	local existing = VehicleService.GetPersonal(player)
	if existing then
		if existing.Driver and existing.Driver ~= player then
			notify(player, "Warning", "Someone is driving your current vehicle")
			return false
		end
		VehicleService.Despawn(existing, "resummon")
	end

	local spawnAt: CFrame
	if definition.Kind ~= "Car" then
		local pad = GarageService.FindPad(definition.Kind, root.Position)
		if not pad then
			notify(player, "Warning", if definition.Kind == "Boat" then "No marina nearby" else "No helipad nearby")
			return false
		end
		spawnAt = pad
	else
		spawnAt = GarageService.FindRoadSpawn(root.Position, 350)
			or (root.CFrame * CFrame.new(0, 0, -14) - Vector3.new(0, 2.5, 0))
	end
	VehicleService.Spawn({
		Definition = definition,
		CFrame = spawnAt,
		Kind = "Personal",
		Color = record.Color,
		Wrap = record.Wrap,
		Custom = record.Custom,
		Plate = record.Plate,
		Owner = player,
		RecordUid = uid,
		Mods = table.clone(record.Mods),
		Health = record.Health,
		Fuel = record.Fuel,
		Locked = true,
	})
	DataService.MarkChanged(player)
	Net.VehicleReady.Fire(player, spawnAt.Position)
	summoned:Fire(player, record.Model)
	return true
end

function GarageService.Buy(player: Player, modelId: string): boolean
	local definition = Vehicles.Definitions[modelId]
	local data = DataService.Get(player)
	if not definition or not data or not definition.Purchasable or definition.TeamOnly then
		return false
	end
	if (definition.Kind == "Boat" and not Game.Features.Boats) or (definition.Kind == "Helicopter" and not Game.Features.Aircraft) then
		return false
	end
	local count = 0
	for _ in data.Vehicles do
		count += 1
	end
	if count >= math.min(MAX_GARAGE, data.GarageSlots) then
		notify(player, "Warning", "Your garage is full — buy a slot in the Profile app")
		return false
	end
	if not EconomyService.Spend(player, "Cash", definition.Price, `BuyVehicle:{modelId}`) then
		notify(player, "Warning", "Not enough cash")
		return false
	end
	DataService.Update(player, function(mutable)
		local uid = `V{mutable.NextVehicleUid}`
		mutable.NextVehicleUid += 1
		mutable.Vehicles[uid] = {
			Model = modelId,
			Color = "Pearl",
			Wrap = "",
			Plate = string.upper(string.sub(HttpService:GenerateGUID(false), 1, 6)),
			Mods = { Engine = 0, Brakes = 0, Handling = 0, Nitro = 0, Armor = 0 },
			Health = 100,
			Fuel = 100,
		}
	end)
	notify(player, "Success", `Bought {definition.DisplayName}! Summon it from your phone's Garage app.`)
	return true
end

-- Gives a vehicle without charging (rewards, monetization bundles).
function GarageService.Grant(player: Player, modelId: string, color: string?): boolean
	if not Vehicles.Definitions[modelId] then
		return false
	end
	return DataService.Update(player, function(mutable)
		local uid = `V{mutable.NextVehicleUid}`
		mutable.NextVehicleUid += 1
		mutable.Vehicles[uid] = {
			Model = modelId,
			Color = color or "Pearl",
			Wrap = "",
			Plate = string.upper(string.sub(HttpService:GenerateGUID(false), 1, 6)),
			Mods = { Engine = 0, Brakes = 0, Handling = 0, Nitro = 0, Armor = 0 },
			Health = 100,
			Fuel = 100,
		}
	end)
end

function GarageService:Start()
	Net.GarageSummon.On(function(player, uid)
		local limiter = if player:GetAttribute("VIP") == true then vipSummonLimiter else summonLimiter
		if limiter:Allow(player) then
			GarageService.Summon(player, uid)
		else
			notify(player, "Warning", "Summon is on cooldown")
		end
	end)
	Net.VehicleBuy.On(function(player, modelId)
		if buyLimiter:Allow(player) then
			GarageService.Buy(player, modelId)
		end
	end)
end

return GarageService
