--!strict
--[[
	MenuController — generic contextual menu (Menu screen) + built-in menus.
	Server opens menus with Net.OpenMenu {Kind, Context}; feature controllers register a
	builder per kind. Open menus rebuild automatically when private state changes.

		MenuController.Register("Fence", function(context) return spec end)
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")

local Customization = require(ReplicatedStorage.Shared.Config.Customization)
local Cosmetics = require(ReplicatedStorage.Shared.Config.Cosmetics)
local Game = require(ReplicatedStorage.Shared.Config.Game)
local Heists = require(ReplicatedStorage.Shared.Config.Heists)
local Jobs = require(ReplicatedStorage.Shared.Config.Jobs)
local JobTypes = require(ReplicatedStorage.Shared.Types.Jobs)
local Vehicles = require(ReplicatedStorage.Shared.Config.Vehicles)
local Weapons = require(ReplicatedStorage.Shared.Config.Weapons)
local Format = require(ReplicatedStorage.Shared.Util.Format)
local StateController = require(script.Parent.StateController)
local Screens = require(script.Parent.Parent.UI.Screens)
local Net = require(script.Parent.Parent.Net)

export type Item = {
	Id: string,
	Label: string,
	Caption: string?,
	Detail: string?,
	Disabled: boolean?,
	OnPick: (() -> ())?,
}

export type Spec = {
	Title: string,
	Subtitle: string?,
	Items: { Item },
	Input: { Placeholder: string, Action: string, OnSubmit: (text: string) -> () }?,
}

type Builder = (context: string) -> Spec?

local player = Players.LocalPlayer
local builders: { [string]: Builder } = {}
local panel: Frame
local current: { Kind: string, Context: string }? = nil

local MenuController = {}
MenuController.Name = "MenuController"
MenuController.Dependencies = { "StateController" }

function MenuController.Register(kind: string, builder: Builder)
	builders[kind] = builder
end

function MenuController.Close()
	current = nil
	panel.Visible = false
	GuiService.SelectedObject = nil
end

function MenuController.IsOpen(): boolean
	return panel.Visible
end

local function render(spec: Spec)
	Screens.Label(panel, "Title").Text = spec.Title
	Screens.Label(panel, "Subtitle").Text = spec.Subtitle or ""

	local inputFrame = Screens.Frame(panel, "Input")
	local input = spec.Input
	inputFrame.Visible = input ~= nil
	if input then
		local box = Screens.TextBox(inputFrame, "Box")
		box.PlaceholderText = input.Placeholder
		local submit = Screens.Button(inputFrame, "Submit")
		submit.Text = input.Action
		local connection = submit:GetAttribute("Bound")
		if not connection then
			submit:SetAttribute("Bound", true)
			submit.Activated:Connect(function()
				local active = current
				local builder = active and builders[active.Kind]
				local latest = builder and active and builder(active.Context)
				if latest and latest.Input then
					latest.Input.OnSubmit(box.Text)
					box.Text = ""
				end
			end)
		end
	end

	local list = Screens.Scrolling(panel, "List")
	for _, child in list:GetChildren() do
		if child:IsA("GuiButton") then
			child:Destroy()
		end
	end
	local template = Screens.Find(Screens.Get("Menu"), "Templates/Row")
	local first: GuiObject? = nil
	for index, item in spec.Items do
		local row = template:Clone() :: TextButton
		row.Name = item.Id
		row.LayoutOrder = index
		Screens.Label(row, "Label").Text = item.Label
		Screens.Label(row, "Caption").Text = item.Caption or ""
		Screens.Label(row, "Detail").Text = item.Detail or ""
		row.AutoButtonColor = false
		if item.Disabled then
			row.BackgroundTransparency = 0.6
			Screens.Label(row, "Label").TextTransparency = 0.5
		end
		local onPick = item.OnPick
		if onPick and not item.Disabled then
			row.Activated:Connect(function()
				onPick()
			end)
		end
		row.Parent = list
		if not first then
			first = row
		end
	end
	if first and GuiService:IsTenFootInterface() then
		GuiService.SelectedObject = first
	end
end

function MenuController.Open(kind: string, context: string)
	local builder = builders[kind]
	if not builder then
		return
	end
	local spec = builder(context)
	if not spec then
		return
	end
	current = { Kind = kind, Context = context }
	render(spec)
	panel.Visible = true
end

-- Opens an ad-hoc menu (no registered builder).
function MenuController.OpenSpec(spec: Spec)
	builders.__adhoc = function()
		return spec
	end
	MenuController.Open("__adhoc", "")
end

local function refresh()
	local active = current
	if active and panel.Visible then
		local builder = builders[active.Kind]
		local spec = builder and builder(active.Context)
		if spec then
			render(spec)
		end
	end
end
MenuController.Refresh = refresh

-- ── Built-in menus ───────────────────────────────────────────────────
local function modShop(context: string): Spec?
	local state = StateController.Get()
	if not state then
		return nil
	end
	local entry: Net.VehicleEntry? = nil
	for _, vehicle in state.Vehicles do
		if vehicle.Uid == context then
			entry = vehicle
		end
	end
	if not entry then
		return nil
	end
	local definition = Vehicles.Definitions[entry.Model]
	local items: { Item } = {}
	local vip = Players.LocalPlayer:GetAttribute("VIP") == true
	local function buy(category: Net.ModCategory, value: string)
		return function()
			Net.ModShopPurchase.Fire({ Category = category, Value = value })
		end
	end

	table.insert(items, {
		Id = "Repair",
		Label = "Repair",
		Caption = "Restore body health",
		Detail = "",
		OnPick = buy("Repair", ""),
	})
	table.insert(items, { Id = "Refuel", Label = "Refuel", Caption = "Fill the tank", OnPick = buy("Refuel", "") })

	local levels = entry.Mods :: any
	for _, key in { "Engine", "Brakes", "Handling", "Nitro", "Armor" } do
		local level = levels[key] :: number
		local maxed = level >= Vehicles.Mods.MaxLevel
		local price = if maxed then 0 else Vehicles.Mods.Prices[key][level + 1]
		table.insert(items, {
			Id = key,
			Label = `{key}  {string.rep("■", level)}{string.rep("□", Vehicles.Mods.MaxLevel - level)}`,
			Caption = if maxed then "Maxed" else `Upgrade to level {level + 1}`,
			Detail = if maxed then "" else Format.Money(price),
			Disabled = maxed or state.Cash < price,
			OnPick = buy(key :: any, ""),
		})
	end

	local colorNames: { string } = {}
	for name: string in Vehicles.Colors do
		if name ~= "PoliceBlue" and name ~= "TaxiYellow" then
			table.insert(colorNames, name)
		end
	end
	table.sort(colorNames)
	for _, name in colorNames do
		table.insert(items, {
			Id = `Color_{name}`,
			Label = `Respray: {name}`,
			Caption = if name == entry.Color then "Current colour" else "Breaks your wanted vehicle profile if unseen",
			Detail = if vip then "Free (VIP)" else Format.Money(Vehicles.Mods.ResprayPrice),
			Disabled = name == entry.Color or (not vip and state.Cash < Vehicles.Mods.ResprayPrice),
			OnPick = buy("Respray", name),
		})
	end

	for _, wrapId in state.Wraps do
		local wrap = Cosmetics.Wraps[wrapId]
		if wrap then
			table.insert(items, {
				Id = `Wrap_{wrapId}`,
				Label = `Wrap: {wrap.DisplayName}`,
				Caption = if entry.Wrap == wrapId then "Applied" else wrap.Caption,
				Detail = "Free",
				Disabled = entry.Wrap == wrapId,
				OnPick = buy("Wrap", wrapId),
			})
		end
	end
	if entry.Wrap ~= "" then
		table.insert(items, { Id = "Wrap_None", Label = "Remove wrap", Detail = "Free", OnPick = buy("Wrap", "") })
	end

	local driverRank = tonumber(Players.LocalPlayer:GetAttribute("DriverRank")) or 0
	local installed = entry.Custom :: any
	for _, slot in Customization.Slots do
		if not (Customization.CarOnly[slot] and definition and definition.Kind ~= "Car") then
			for _, option in Customization.Options[slot] do
				local current = installed[slot] == option.Id
				local rank = option.Rank or 0
				local locked = rank > driverRank
				table.insert(items, {
					Id = `{slot}_{option.Id}`,
					Label = `{Customization.SlotNames[slot]}: {option.DisplayName}`,
					Caption = if current then "Installed" elseif locked then `Needs Driver rank {rank}` else nil,
					Detail = if option.Price > 0 then Format.Money(option.Price) else "Free",
					Disabled = current or locked or state.Cash < option.Price,
					OnPick = buy(slot :: any, option.Id),
				})
			end
		end
	end

	return {
		Title = if definition then definition.DisplayName else "Mod Shop",
		Subtitle = `Plate {entry.Plate} · Cash {Format.Money(state.Cash)}`,
		Items = items,
		Input = {
			Placeholder = `New plate ({Format.Money(Vehicles.Mods.PlatePrice)})`,
			Action = "Plate",
			OnSubmit = function(text: string)
				Net.ModShopPurchase.Fire({ Category = "Plate", Value = string.sub(text, 1, 8) })
			end,
		},
	}
end

local function dealer(context: string): Spec?
	local state = StateController.Get()
	if not state then
		return nil
	end
	local list: { Vehicles.VehicleDefinition } = {}
	for _, definition in Vehicles.Definitions do
		local flagged = (definition.Kind == "Boat" and not Game.Features.Boats)
			or (definition.Kind == "Helicopter" and not Game.Features.Aircraft)
		if definition.Purchasable and not definition.TeamOnly and not flagged then
			table.insert(list, definition)
		end
	end
	table.sort(list, function(a: Vehicles.VehicleDefinition, b: Vehicles.VehicleDefinition): boolean
		-- A showroom pedestal opens the dealer with its car first.
		if (a.Id == context) ~= (b.Id == context) then
			return a.Id == context
		end
		return a.Price < b.Price
	end)
	local items: { Item } = {}
	for _, definition in list do
		local mph = math.floor(Format.StudsToMph(definition.Handling.MaxSpeed))
		table.insert(items, {
			Id = definition.Id,
			Label = definition.DisplayName,
			Caption = `{definition.Class} · {mph} mph · {definition.Seats} seats`,
			Detail = Format.Money(definition.Price),
			Disabled = state.Cash < definition.Price,
			OnPick = function()
				Net.VehicleBuy.Fire(definition.Id)
			end,
		})
	end
	return {
		Title = "Solara Motors",
		Subtitle = `Cash {Format.Money(state.Cash)} · delivered to your garage`,
		Items = items,
	}
end

local function blackMarket(_context: string): Spec?
	local state = StateController.Get()
	if not state then
		return nil
	end
	local list: { Weapons.WeaponDefinition } = {}
	for _, definition in Weapons.Definitions do
		if definition.Team ~= "Police" then
			table.insert(list, definition)
		end
	end
	table.sort(list, function(a: Weapons.WeaponDefinition, b: Weapons.WeaponDefinition): boolean
		return a.Price < b.Price
	end)
	local rank = player:GetAttribute("CriminalRank")
	local myRank = if type(rank) == "number" then rank else 0
	local items: { Item } = {}
	for _, definition in list do
		local owned = table.find(state.Weapons, definition.Id) ~= nil
		local slotted = state.Primary == definition.Id or state.Sidearm == definition.Id or state.Utility == definition.Id
		local locked = myRank < definition.RankRequired
		table.insert(items, {
			Id = definition.Id,
			Label = definition.DisplayName,
			Caption = `{definition.Slot} · {definition.Damage * definition.Pellets} dmg · {definition.Magazine} rounds`,
			Detail = if slotted
				then "Equipped"
				elseif owned then "Equip"
				elseif locked then `Rank {definition.RankRequired}`
				else Format.Money(definition.Price),
			Disabled = slotted or (not owned and (locked or state.Cash < definition.Price)),
			OnPick = function()
				if owned then
					Net.WeaponLoadout.Fire({ Slot = definition.Slot, Weapon = definition.Id })
				else
					Net.WeaponBuy.Fire(definition.Id)
				end
			end,
		})
	end
	local toolCounts: { [string]: number } = {}
	for _, entry in state.Tools do
		toolCounts[entry.Id] = entry.Count
	end
	for id, tool in Heists.Tools do
		local owned = toolCounts[id] or 0
		table.insert(items, {
			Id = `Tool_{id}`,
			Label = `{tool.DisplayName} ({owned}/{tool.Max})`,
			Caption = tool.Caption,
			Detail = if myRank < tool.RankRequired then `Rank {tool.RankRequired}` else Format.Money(tool.Price),
			Disabled = owned >= tool.Max or myRank < tool.RankRequired or state.Cash < tool.Price,
			OnPick = function()
				Net.ToolBuy.Fire(id)
			end,
		})
	end
	local nextTier = state.DuffelTier + 1
	local tier = Heists.DuffelTiers[nextTier]
	if tier then
		table.insert(items, {
			Id = "Duffel",
			Label = `Duffel bag tier {nextTier}`,
			Caption = `Carry up to {Format.Money(tier.Capacity)} of loot`,
			Detail = Format.Money(tier.Price),
			Disabled = state.Cash < tier.Price,
			OnPick = function()
				Net.DuffelUpgrade.Fire(nextTier)
			end,
		})
	end
	return {
		Title = "Black Market",
		Subtitle = `Clean cash only · {Format.Money(state.Cash)}`,
		Items = items,
	}
end

local function fence(_context: string): Spec?
	local state = StateController.Get()
	if not state then
		return nil
	end
	local remaining = math.max(0, state.LaunderCap - state.LaunderedToday)
	local items: { Item } = {
		{
			Id = "Sell",
			Label = "Sell duffel loot",
			Caption = "Goods → dirty cash (100%)",
			Detail = Format.Money(state.DuffelValue),
			Disabled = state.DuffelValue <= 0,
			OnPick = function()
				Net.FenceAction.Fire({ Op = "SellLoot", Amount = 0 })
			end,
		},
	}
	for _, share in { 0.25, 0.5, 1 } do
		local amount = math.floor(math.min(state.DirtyCash * share, remaining))
		table.insert(items, {
			Id = `Launder{share}`,
			Label = if share == 1 then "Launder all" else `Launder {math.floor(share * 100)}%`,
			Caption = "Dirty → clean at the fence's rate (crewmates nearby improve it)",
			Detail = Format.Money(amount),
			Disabled = amount <= 0,
			OnPick = function()
				Net.FenceAction.Fire({ Op = "Launder", Amount = amount })
			end,
		})
	end
	return {
		Title = "The Fence",
		Subtitle = `Dirty {Format.Money(state.DirtyCash)} · daily room {Format.Money(remaining)}`,
		Items = items,
	}
end

local function jobBoard(context: string): Spec?
	local state = StateController.Get()
	if not state then
		return nil
	end
	local depotId, region = string.match(context, "^([^|]*)|(.*)$")
	if not depotId then
		return nil
	end
	local team = player:GetAttribute("Team")
	local now = workspace:GetServerTimeNow()
	local cooldowns: { [string]: number } = {}
	for _, entry in state.JobCooldowns do
		cooldowns[entry.Id] = entry.Value
	end
	local list: { JobTypes.JobDefinition } = {}
	for _, definition in Jobs do
		-- "Drop…" depots (marinas, helipads) only host jobs that list them.
		local depotOk = if #definition.OriginDepots > 0
			then table.find(definition.OriginDepots, depotId) ~= nil
			else string.sub(depotId, 1, 4) ~= "Drop"
		if (region == "" or definition.OriginRegion == region) and depotOk then
			table.insert(list, definition)
		end
	end
	table.sort(list, function(a: JobTypes.JobDefinition, b: JobTypes.JobDefinition): boolean
		return a.BasePayout < b.BasePayout
	end)
	local items: { Item } = {}
	for _, definition in list do
		local cooldown = cooldowns[definition.Id]
		local waiting = cooldown ~= nil and cooldown > now
		local blocked = (not definition.Legal and team ~= "Criminal") or team == "Police"
		local currency = if definition.PayoutCurrency == "DirtyCash" then " dirty" else ""
		table.insert(items, {
			Id = definition.Id,
			Label = (if definition.Legal then "" else "⚠ ") .. definition.DisplayName,
			Caption = `{definition.OriginRegion} → {definition.DestinationRegion} · {table.concat(definition.VehicleClasses, "/")}`,
			Detail = if waiting
				then Format.Duration((cooldown :: number) - now)
				else `{Format.Money(definition.BasePayout)}{currency}`,
			Disabled = waiting or blocked,
			OnPick = function()
				Net.JobAccept.Fire({ Job = definition.Id, Depot = depotId :: string })
				MenuController.Close()
			end,
		})
	end
	return {
		Title = "Job Board",
		Subtitle = if region ~= "" then `Depot · {region}` else "Depot",
		Items = items,
	}
end

local function armory(_context: string): Spec?
	local kit = Weapons.Combat.PoliceLoadout
	local items: { Item } = {}
	for _, id in { kit.Primary, kit.Sidearm, kit.Utility } do
		local definition = Weapons.Definitions[id]
		if definition then
			table.insert(items, {
				Id = id,
				Label = definition.DisplayName,
				Caption = `{definition.Slot} · issued`,
				Detail = "Free",
				Disabled = true,
			})
		end
	end
	table.insert(items, { Id = "Spike", Label = "Spike strip  [G]", Caption = "Pops tyres of fleeing vehicles", Disabled = true })
	table.insert(items, { Id = "Block", Label = "Roadblock  [B]", Caption = "Temporary barrier", Disabled = true })
	return { Title = "Police Armory", Subtitle = "Standard issue — taser a wanted suspect, then cuff", Items = items }
end

function MenuController:Init()
	local menu = Screens.Get("Menu")
	panel = Screens.Frame(menu, "Panel")
	Screens.Button(panel, "Close").Activated:Connect(MenuController.Close)

	MenuController.Register("ModShop", modShop)
	MenuController.Register("Dealer", dealer)
	MenuController.Register("BlackMarket", blackMarket)
	MenuController.Register("Armory", armory)
	MenuController.Register("Fence", fence)
	MenuController.Register("JobBoard", jobBoard)
end

function MenuController:Start()
	Net.OpenMenu.On(function(request)
		MenuController.Open(request.Kind, request.Context)
	end)
	StateController.Changed:Connect(refresh)
end

return MenuController
