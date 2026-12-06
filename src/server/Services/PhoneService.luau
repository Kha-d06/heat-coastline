--!strict
--[[
	PhoneService — server side of the smartphone.
	• Places: a directory of map points (depots, heists, fences, shops, races, meetups,
	  safehouses…) built from tags and sent on ClientReady, so the Map/GPS app works even
	  for places that haven't streamed in.
	• Bank app: clean-cash transfers (rank-gated, capped, cooldown) and remote laundering
	  at Economy.PhoneLaunderRate (blocked while wanted).
]]

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Economy = require(ReplicatedStorage.Shared.Config.Economy)
local Heists = require(ReplicatedStorage.Shared.Config.Heists)
local Racing = require(ReplicatedStorage.Shared.Config.Racing)
local Tags = require(ReplicatedStorage.Shared.Config.Tags)
local RateLimiter = require(ReplicatedStorage.Shared.Util.RateLimiter)
local EconomyService = require(script.Parent.EconomyService)
local PlayerSessionService = require(script.Parent.PlayerSessionService)
local RankService = require(script.Parent.RankService)
local StateService = require(script.Parent.StateService)
local Net = require(script.Parent.Parent.Net)

local limiter = RateLimiter.new(4, 0.5)
local lastTransfer: { [Player]: number } = {}

local PhoneService = {}
PhoneService.Name = "PhoneService"
PhoneService.Dependencies = { "EconomyService", "PlayerSessionService", "RankService", "StateService" }

local CATEGORIES: { { Tag: string, Category: string, Default: string } } = {
	{ Tag = Tags.JobDepot, Category = "Jobs", Default = "Job Depot" },
	{ Tag = Tags.Fence, Category = "Fence", Default = "Fence" },
	{ Tag = Tags.ModShop, Category = "Mods", Default = "Mod Shop" },
	{ Tag = Tags.Dealership, Category = "Dealer", Default = "Dealership" },
	{ Tag = Tags.FuelPump, Category = "Fuel", Default = "Gas Pump" },
	{ Tag = Tags.RepairBay, Category = "Repair", Default = "Repair Bay" },
	{ Tag = Tags.BlackMarket, Category = "Black Market", Default = "Black Market" },
	{ Tag = Tags.Armory, Category = "Police", Default = "Police Armory" },
	{ Tag = Tags.Wardrobe, Category = "Wardrobe", Default = "Wardrobe" },
	{ Tag = Tags.MeetupZone, Category = "Meetup", Default = "Car Meet" },
	{ Tag = Tags.RaceStart, Category = "Race", Default = "Race Start" },
	{ Tag = Tags.Safehouse, Category = "Safehouse", Default = "Safehouse" },
}

function PhoneService.BuildPlaces(): { Net.Place }
	local places: { Net.Place } = {}
	local counter = 0
	local function add(name: string, category: string, position: Vector3)
		if #places >= 256 then
			return
		end
		counter += 1
		table.insert(places, {
			Id = `P{counter}`,
			Name = string.sub(name, 1, 40),
			Category = string.sub(category, 1, 16),
			Position = position,
		})
	end
	for _, entry in CATEGORIES do
		for _, instance in CollectionService:GetTagged(entry.Tag) do
			if instance:IsA("BasePart") then
				local display = instance:GetAttribute("DisplayName")
				local name = if type(display) == "string" then display else entry.Default
				if entry.Tag == Tags.RaceStart then
					local raceId = instance:GetAttribute("RaceId")
					local race = if type(raceId) == "string" then Racing.Races[raceId] else nil
					name = if race then race.DisplayName else name
				end
				add(name, entry.Category, instance.Position)
			end
		end
	end
	for _, instance in CollectionService:GetTagged(Tags.RobberyTarget) do
		if instance:IsA("Model") then
			local id = instance:GetAttribute("HeistId")
			local definition = if type(id) == "string" then Heists.Definitions[id] else nil
			if definition then
				add(definition.DisplayName, "Heist", instance:GetPivot().Position)
			end
		end
	end
	return places
end

local function onTransfer(player: Player, request: Net.TransferRequest)
	if not limiter:Allow(player) then
		return
	end
	local target = Players:GetPlayerByUserId(request.To)
	local amount = math.floor(request.Amount)
	local function fail(text: string)
		Net.Notify.Fire(player, { Kind = "Warning", Text = text })
	end
	if not target or target == player then
		return fail("Pick a player in this server")
	end
	if amount <= 0 or amount > Economy.TransferMax then
		return fail(`Transfers are limited to ${Economy.TransferMax}`)
	end
	local rank = math.max(RankService.GetRank(player, "Criminal"), RankService.GetRank(player, "Police"), RankService.GetRank(player, "Driver"))
	if rank < Economy.TransferMinRank then
		return fail(`Reach rank {Economy.TransferMinRank} to send money`)
	end
	local now = os.clock()
	if now - (lastTransfer[player] or -math.huge) < Economy.TransferCooldownSeconds then
		return fail("Transfer cooling down")
	end
	if not EconomyService.Spend(player, "Cash", amount, `transfer-to:{target.UserId}`) then
		return fail("Not enough clean cash")
	end
	lastTransfer[player] = now
	EconomyService.Add(target, "Cash", amount, `transfer-from:{player.UserId}`)
	Net.Notify.Fire(player, { Kind = "Success", Text = `Sent ${amount} to {target.DisplayName}` })
	Net.Notify.Fire(target, { Kind = "Success", Text = `{player.DisplayName} sent you ${amount}` })
end

local function onLaunder(player: Player, amount: number)
	if not limiter:Allow(player) then
		return
	end
	local stars = player:GetAttribute("Stars")
	if type(stars) == "number" and stars > 0 then
		Net.Notify.Fire(player, { Kind = "Warning", Text = "The bank won't touch you while you're wanted" })
		return
	end
	local clean = EconomyService.Launder(player, amount, Economy.PhoneLaunderRate, "phone-launder")
	Net.Notify.Fire(player, {
		Kind = if clean > 0 then "Success" else "Warning",
		Text = if clean > 0 then `Laundered → ${clean} clean` else "Nothing laundered (cap or balance)",
	})
	StateService.MarkDirty(player)
end

function PhoneService:Init() end

function PhoneService:Start()
	PlayerSessionService.ClientReady:Connect(function(session)
		Net.PlacesSync.Fire(session.Player, PhoneService.BuildPlaces())
	end)
	PlayerSessionService.SessionEnding:Connect(function(session)
		lastTransfer[session.Player] = nil
	end)
	Net.BankTransfer.On(onTransfer)
	Net.PhoneLaunder.On(onLaunder)
end

return PhoneService
