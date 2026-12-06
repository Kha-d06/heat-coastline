--!strict
--[[
	StoreController — the phone's Store app (cosmetics + convenience only) and the live
	event banner. Purchases are prompted client-side; delivery is server-authoritative in
	MonetizationService. Unconfigured ids (0) show "Coming soon".
]]

local MarketplaceService = game:GetService("MarketplaceService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Cosmetics = require(ReplicatedStorage.Shared.Config.Cosmetics)
local Events = require(ReplicatedStorage.Shared.Config.Events)
local Products = require(ReplicatedStorage.Shared.Config.Products)
local Format = require(ReplicatedStorage.Shared.Util.Format)
local LiveEvent = require(ReplicatedStorage.Shared.World.LiveEvent)
local HudController = require(script.Parent.HudController)
local MenuController = require(script.Parent.MenuController)
local PhoneController = require(script.Parent.PhoneController)
local StateController = require(script.Parent.StateController)

type Spec = MenuController.Spec
type Item = MenuController.Item

local player = Players.LocalPlayer

local StoreController = {}
StoreController.Name = "StoreController"
StoreController.Dependencies = { "HudController", "MenuController", "PhoneController", "StateController" }

local function sortedKeys<T>(map: { [string]: T }): { string }
	local keys: { string } = {}
	for key in map do
		table.insert(keys, key)
	end
	table.sort(keys)
	return keys
end

local function eventItem(): Item?
	local id = LiveEvent.Active()
	local definition = if id then Events.Definitions[id] else nil
	if not definition then
		return nil
	end
	local endsAt = ReplicatedStorage:GetAttribute("LiveEventEndsAt")
	local left = if type(endsAt) == "number" then Format.Duration(math.max(0, endsAt - os.time())) else ""
	local reward = if definition.RewardWrap and Cosmetics.Wraps[definition.RewardWrap]
		then ` · reward: {Cosmetics.Wraps[definition.RewardWrap].DisplayName} wrap`
		else ""
	return {
		Id = "Event",
		Label = `LIVE: {definition.DisplayName}`,
		Caption = `{definition.Description}{reward}`,
		Detail = left,
	}
end

local function app(context: string): Spec?
	local state = StateController.Get()
	local items: { Item } = {}
	if context == "Wraps" then
		local owned: { [string]: boolean } = {}
		for _, wrapId in if state then state.Wraps else {} do
			owned[wrapId] = true
		end
		for _, wrapId in sortedKeys(Cosmetics.Wraps) do
			local wrap = Cosmetics.Wraps[wrapId]
			table.insert(items, {
				Id = wrapId,
				Label = wrap.DisplayName,
				Caption = wrap.Caption,
				Detail = if owned[wrapId] then "OWNED" else wrap.Source,
			})
		end
		return { Title = "Wraps", Subtitle = "Apply owned wraps free at any Mod Shop", Items = items }
	end

	local banner = eventItem()
	if banner then
		table.insert(items, banner)
	end
	for _, key in sortedKeys(Products.GamePasses) do
		local pass = Products.GamePasses[key]
		local owned = player:GetAttribute(key) == true
		table.insert(items, {
			Id = `Pass_{key}`,
			Label = pass.DisplayName,
			Caption = pass.Caption,
			Detail = if owned then "OWNED" elseif pass.Id == 0 then "Coming soon" else "Game pass",
			Disabled = owned or pass.Id == 0,
			OnPick = function()
				MarketplaceService:PromptGamePassPurchase(player, pass.Id)
			end,
		})
	end
	for _, key in sortedKeys(Products.DevProducts) do
		local product = Products.DevProducts[key]
		table.insert(items, {
			Id = `Product_{key}`,
			Label = product.DisplayName,
			Caption = product.Caption,
			Detail = if product.Id == 0 then "Coming soon" else "Robux",
			Disabled = product.Id == 0,
			OnPick = function()
				MarketplaceService:PromptProductPurchase(player, product.Id)
			end,
		})
	end
	table.insert(items, {
		Id = "Wraps",
		Label = "My wraps",
		Caption = "Event, Infamy and store wraps",
		OnPick = function()
			PhoneController.Navigate("Store", "Wraps")
		end,
	})
	return { Title = "Store", Subtitle = "Cosmetics & convenience only — never pay-to-win", Items = items }
end

function StoreController:Init()
	PhoneController.Register("Store", app)
end

function StoreController:Start()
	ReplicatedStorage:GetAttributeChangedSignal("LiveEvent"):Connect(function()
		local id = LiveEvent.Active()
		local definition = if id then Events.Definitions[id] else nil
		if definition then
			HudController.Toast("Info", `LIVE EVENT · {definition.DisplayName}: {definition.Description}`)
		end
		PhoneController.Refresh()
	end)
end

return StoreController
