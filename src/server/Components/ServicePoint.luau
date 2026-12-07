--!strict
--[[
	ServicePoint — prompts on world service locations:
	  ModShop    → "Customize" (opens the mod shop menu while driving your car)
	  Dealership → "Browse vehicles"
	  FuelPump   → "Refuel" (vehicle you drive / your car within range)
	  RepairBay  → "Repair"
	One component per tag, sharing this implementation.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Tags = require(ReplicatedStorage.Shared.Config.Tags)
local Cleanup = require(ReplicatedStorage.Shared.Core.Cleanup)
local Component = require(ReplicatedStorage.Shared.Core.Component)
local Services = script.Parent.Parent.Services
local ModShopService = require(Services.ModShopService)
local OutfitService = require(Services.OutfitService)
local VehicleService = require(Services.VehicleService)
local Net = require(script.Parent.Parent.Net)

local RANGE = 40

local function vehicleFor(player: Player, near: Vector3): VehicleService.VehicleState?
	local driven = VehicleService.GetDriven(player)
	if driven and (driven.Chassis.Position - near).Magnitude <= RANGE then
		return driven
	end
	local personal = VehicleService.GetPersonal(player)
	if personal and (personal.Chassis.Position - near).Magnitude <= RANGE then
		return personal
	end
	return nil
end

local function prompt(parent: Instance, action: string, object: string, hold: number): ProximityPrompt
	local p = Instance.new("ProximityPrompt")
	p.ActionText = action
	p.ObjectText = object
	p.HoldDuration = hold
	p.MaxActivationDistance = 18
	p.RequiresLineOfSight = false
	p.Parent = parent
	return p
end

local function define(tag: string, setup: (part: BasePart, cleaner: Cleanup.Cleaner) -> ())
	return Component.Define({
		Tag = tag,
		Predicate = function(instance: Instance): boolean
			return instance:IsA("BasePart")
		end,
		Construct = function(instance: Instance, cleaner: Cleanup.Cleaner): boolean
			setup(instance :: BasePart, cleaner)
			return true
		end,
	})
end

local ServicePoint = {}

ServicePoint.ModShop = define(Tags.ModShop, function(part, cleaner)
	local p = cleaner:Add(prompt(part, "Customize", "Mod Shop", 0))
	cleaner:Connect(p.Triggered, function(player: Player)
		local state = VehicleService.GetDriven(player)
		if state and state.Owner == player and (state.Chassis.Position - part.Position).Magnitude <= RANGE then
			Net.OpenMenu.Fire(player, { Kind = "ModShop", Context = state.RecordUid or "" })
		else
			Net.Notify.Fire(player, { Kind = "Info", Text = "Drive your own vehicle in to customize it" })
		end
	end)
end)

ServicePoint.Dealership = define(Tags.Dealership, function(part, cleaner)
	local p = cleaner:Add(prompt(part, "Browse vehicles", "Dealership", 0))
	cleaner:Connect(p.Triggered, function(player: Player)
		Net.OpenMenu.Fire(player, { Kind = "Dealer", Context = "" })
	end)
end)

ServicePoint.FuelPump = define(Tags.FuelPump, function(part, cleaner)
	local p = cleaner:Add(prompt(part, "Refuel", "Fuel Pump", 1.2))
	cleaner:Connect(p.Triggered, function(player: Player)
		local state = vehicleFor(player, part.Position)
		if state then
			ModShopService.Refuel(player, state)
		else
			Net.Notify.Fire(player, { Kind = "Info", Text = "Bring a vehicle to the pump" })
		end
	end)
end)

ServicePoint.RepairBay = define(Tags.RepairBay, function(part, cleaner)
	local p = cleaner:Add(prompt(part, "Repair", "Repair Bay", 1.5))
	cleaner:Connect(p.Triggered, function(player: Player)
		local state = vehicleFor(player, part.Position)
		if state then
			ModShopService.Repair(player, state)
		else
			Net.Notify.Fire(player, { Kind = "Info", Text = "Bring a vehicle to the bay" })
		end
	end)
end)

ServicePoint.CrewHQ = define(Tags.CrewHQ, function(part, cleaner)
	local p = cleaner:Add(prompt(part, "Crew vault", "Crew HQ", 0))
	cleaner:Connect(p.Triggered, function(player: Player)
		Net.OpenMenu.Fire(player, { Kind = "CrewHQ", Context = "" })
	end)
end)

ServicePoint.BlackMarket = define(Tags.BlackMarket, function(part, cleaner)
	local p = cleaner:Add(prompt(part, "Deal", "Black Market", 0))
	cleaner:Connect(p.Triggered, function(player: Player)
		if player:GetAttribute("Team") == "Criminal" then
			Net.OpenMenu.Fire(player, { Kind = "BlackMarket", Context = "" })
		else
			Net.Notify.Fire(player, { Kind = "Info", Text = "The dealer doesn't talk to cops" })
		end
	end)
end)

ServicePoint.Armory = define(Tags.Armory, function(part, cleaner)
	local p = cleaner:Add(prompt(part, "Armory", "Police Armory", 0))
	cleaner:Connect(p.Triggered, function(player: Player)
		if player:GetAttribute("Team") == "Police" then
			Net.OpenMenu.Fire(player, { Kind = "Armory", Context = "" })
		end
	end)
end)

ServicePoint.Wardrobe = define(Tags.Wardrobe, function(part, cleaner)
	local p = cleaner:Add(prompt(part, "Change outfit", "Wardrobe", 1))
	cleaner:Connect(p.Triggered, function(player: Player)
		local name = OutfitService.Cycle(player)
		if name then
			Net.Notify.Fire(player, { Kind = "Info", Text = `Outfit: {name}` })
		end
	end)
end)

ServicePoint.Fence = define(Tags.Fence, function(part, cleaner)
	local p = cleaner:Add(prompt(part, "Fence", "Fence", 0))
	cleaner:Connect(p.Triggered, function(player: Player)
		if player:GetAttribute("Team") == "Criminal" then
			Net.OpenMenu.Fire(player, { Kind = "Fence", Context = "" })
		end
	end)
end)

ServicePoint.JobDepot = define(Tags.JobDepot, function(part, cleaner)
	local name = part:GetAttribute("DisplayName")
	local p = cleaner:Add(prompt(part, "Job board", if type(name) == "string" then name else "Depot", 0))
	cleaner:Connect(p.Triggered, function(player: Player)
		local depotId = part:GetAttribute("DepotId")
		local region = part:GetAttribute("Region")
		if type(depotId) == "string" then
			Net.OpenMenu.Fire(player, {
				Kind = "JobBoard",
				Context = `{depotId}|{if type(region) == "string" then region else ""}`,
			})
		end
	end)
end)

return ServicePoint
