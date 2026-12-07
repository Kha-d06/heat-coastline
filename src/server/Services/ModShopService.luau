--!strict
--[[
	ModShopService — performance/visual mods, respray, plates, repair and refuel.
	Purchases require driving your own vehicle inside a `ModShop` zone (repair/refuel
	also work at `RepairBay` / `FuelPump`). Respraying while unseen breaks your wanted
	vehicle profile (WantedService listens to Resprayed).
]]

local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TextService = game:GetService("TextService")

local Tags = require(ReplicatedStorage.Shared.Config.Tags)
local Cosmetics = require(ReplicatedStorage.Shared.Config.Cosmetics)
local Customization = require(ReplicatedStorage.Shared.Config.Customization)
local Products = require(ReplicatedStorage.Shared.Config.Products)
local Vehicles = require(ReplicatedStorage.Shared.Config.Vehicles)
local Signal = require(ReplicatedStorage.Shared.Core.Signal)
local RateLimiter = require(ReplicatedStorage.Shared.Util.RateLimiter)
local VehicleFactory = require(script.Parent.Parent.Vehicles.VehicleFactory)
local DataService = require(script.Parent.DataService)
local EconomyService = require(script.Parent.EconomyService)
local RankService = require(script.Parent.RankService)
local VehicleService = require(script.Parent.VehicleService)
local Net = require(script.Parent.Parent.Net)

local SHOP_RANGE = 40

local limiter = RateLimiter.new(6, 1)
local resprayed: Signal.Signal<Player, VehicleService.VehicleState> = Signal.new()
local plateChanged: Signal.Signal<Player, VehicleService.VehicleState> = Signal.new()

local ModShopService = {}
ModShopService.Name = "ModShopService"
ModShopService.Dependencies = { "VehicleService", "DataService", "EconomyService", "RankService" }
ModShopService.Resprayed = resprayed
ModShopService.PlateChanged = plateChanged

local function notify(player: Player, kind: "Info" | "Success" | "Warning" | "Danger", text: string)
	Net.Notify.Fire(player, { Kind = kind, Text = text })
end

local function nearTagged(position: Vector3, tag: string, range: number): boolean
	for _, instance in CollectionService:GetTagged(tag) do
		if instance:IsA("BasePart") and (instance.Position - position).Magnitude <= range then
			return true
		end
	end
	return false
end

-- Refuels the vehicle `player` is driving (or their personal vehicle nearby).
function ModShopService.Refuel(player: Player, state: VehicleService.VehicleState): boolean
	local missing = math.ceil(100 - state.Fuel)
	if missing <= 0 then
		notify(player, "Info", "Tank is already full")
		return false
	end
	local price = missing * Vehicles.Mods.FuelPricePerPercent
	if not EconomyService.Spend(player, "Cash", price, "Fuel") then
		notify(player, "Warning", "Not enough cash for fuel")
		return false
	end
	VehicleService.Refuel(state)
	notify(player, "Success", `Refuelled (-${price})`)
	return true
end

function ModShopService.Repair(player: Player, state: VehicleService.VehicleState): boolean
	local missing = math.ceil((1 - state.Health / state.Definition.MaxHealth) * 100)
	if missing <= 0 then
		notify(player, "Info", "No damage to repair")
		return false
	end
	local price = missing * Vehicles.Mods.RepairPricePerHealth
	if not EconomyService.Spend(player, "Cash", price, "Repair") then
		notify(player, "Warning", "Not enough cash for repairs")
		return false
	end
	VehicleService.Repair(state)
	notify(player, "Success", `Repaired (-${price})`)
	return true
end

local function filterPlate(player: Player, raw: string): string?
	local stripped = string.gsub(raw, "[^%w ]", "")
	local cleaned = string.upper(stripped)
	cleaned = string.sub(cleaned, 1, 8)
	if #cleaned < 2 then
		return nil
	end
	local ok, result = pcall(function()
		local filtered = TextService:FilterStringAsync(cleaned, player.UserId, Enum.TextFilterContext.PublicChat)
		return filtered:GetNonChatStringForBroadcastAsync()
	end)
	if not ok or type(result) ~= "string" or string.find(result, "#") then
		return nil
	end
	return result
end

local function purchase(player: Player, request: Net.ModRequest)
	local state = VehicleService.GetDriven(player)
	if not state then
		notify(player, "Warning", "Drive your vehicle into the shop first")
		return
	end
	local position = state.Chassis.Position
	local category = request.Category

	if category == "Refuel" then
		if nearTagged(position, Tags.FuelPump, SHOP_RANGE) or nearTagged(position, Tags.ModShop, SHOP_RANGE) then
			ModShopService.Refuel(player, state)
		end
		return
	elseif category == "Repair" then
		if nearTagged(position, Tags.RepairBay, SHOP_RANGE) or nearTagged(position, Tags.ModShop, SHOP_RANGE) then
			ModShopService.Repair(player, state)
		end
		return
	end

	if not nearTagged(position, Tags.ModShop, SHOP_RANGE) then
		notify(player, "Warning", "You need to be at a mod shop")
		return
	end
	if state.Kind ~= "Personal" or state.Owner ~= player or not state.RecordUid then
		notify(player, "Warning", "You can only modify vehicles you own")
		return
	end
	local uid = state.RecordUid :: string
	local data = DataService.Get(player)
	local record = data and data.Vehicles[uid]
	if not record then
		return
	end

	if category == "Respray" then
		local color = request.Value
		if not Vehicles.Colors[color] or color == "PoliceBlue" then
			return
		end
		local free = Products.VIP.FreeRespray and player:GetAttribute("VIP") == true
		if not free and not EconomyService.Spend(player, "Cash", Vehicles.Mods.ResprayPrice, "Respray") then
			notify(player, "Warning", "Not enough cash")
			return
		end
		DataService.Update(player, function()
			record.Color = color
		end)
		VehicleFactory.Recolor(state.Model, color)
		if record.Custom then
			VehicleFactory.ApplyCustom(state.Model, record.Custom)
		end
		notify(player, "Success", `Resprayed {color}`)
		resprayed:Fire(player, state)
		return
	elseif category == "Wrap" then
		local wrapId = request.Value
		if wrapId ~= "" and not (Cosmetics.Wraps[wrapId] and data and data.Cosmetics.Wraps[wrapId]) then
			notify(player, "Warning", "You don't own that wrap")
			return
		end
		DataService.Update(player, function()
			record.Wrap = wrapId
		end)
		VehicleFactory.ApplyWrap(state.Model, wrapId)
		if record.Custom then
			VehicleFactory.ApplyCustom(state.Model, record.Custom)
		end
		notify(player, "Success", if wrapId == "" then "Wrap removed" else `Applied {Cosmetics.Wraps[wrapId].DisplayName}`)
		return
	elseif Customization.SlotNames[category :: any] then
		local slot = category :: string
		local option = Customization.Find(slot, request.Value)
		if not option then
			return
		end
		if Customization.CarOnly[slot] and state.Definition.Kind ~= "Car" then
			notify(player, "Warning", `{Customization.SlotNames[slot :: any]} only fits cars`)
			return
		end
		local custom = record.Custom or {}
		if (custom[slot] or (Customization.Defaults :: any)[slot]) == option.Id then
			notify(player, "Info", "Already installed")
			return
		end
		local rank = option.Rank or 0
		if rank > 0 and RankService.GetRank(player, "Driver") < rank then
			notify(player, "Warning", `Needs Driver rank {rank}`)
			return
		end
		if option.Price > 0 and not EconomyService.Spend(player, "Cash", option.Price, `Custom:{slot}`) then
			notify(player, "Warning", "Not enough cash")
			return
		end
		DataService.Update(player, function()
			local next = table.clone(custom)
			next[slot] = option.Id
			record.Custom = next
		end)
		VehicleFactory.ApplyCustom(state.Model, record.Custom :: { [string]: string })
		notify(player, "Success", `{Customization.SlotNames[slot :: any]}: {option.DisplayName}`)
		return
	elseif category == "Plate" then
		local plate = filterPlate(player, request.Value)
		if not plate then
			notify(player, "Warning", "That plate isn't allowed")
			return
		end
		if not EconomyService.Spend(player, "Cash", Vehicles.Mods.PlatePrice, "Plate") then
			notify(player, "Warning", "Not enough cash")
			return
		end
		DataService.Update(player, function()
			record.Plate = plate
		end)
		VehicleFactory.SetPlate(state.Model, plate)
		notify(player, "Success", `New plate: {plate}`)
		plateChanged:Fire(player, state)
		return
	end

	-- Performance mods.
	local key = category :: string
	local prices = Vehicles.Mods.Prices[key]
	if not prices then
		return
	end
	local mods = record.Mods :: any
	local level = mods[key] :: number
	if level >= Vehicles.Mods.MaxLevel then
		notify(player, "Info", `{key} is maxed`)
		return
	end
	local price = prices[level + 1]
	if not EconomyService.Spend(player, "Cash", price, `Mod:{key}`) then
		notify(player, "Warning", "Not enough cash")
		return
	end
	DataService.Update(player, function()
		mods[key] = level + 1
	end)
	state.Mods = table.clone(record.Mods)
	VehicleService.Publish(state)
	notify(player, "Success", `{key} upgraded to level {level + 1}`)
end

function ModShopService:Start()
	Net.ModShopPurchase.On(function(player, request)
		if limiter:Allow(player) then
			task.spawn(purchase, player, request)
		end
	end)
end

return ModShopService
