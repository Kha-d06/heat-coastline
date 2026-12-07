--!strict
--[[
	EconomyService — the only code allowed to change Cash / DirtyCash.
	Every change is ledgered with a reason code (audit + analytics funnels).
]]

local AnalyticsService = game:GetService("AnalyticsService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Data = require(ReplicatedStorage.Shared.Types.Data)
local Economy = require(ReplicatedStorage.Shared.Config.Economy)
local Progression = require(ReplicatedStorage.Shared.Config.Progression)
local Logger = require(ReplicatedStorage.Shared.Core.Logger)
local Signal = require(ReplicatedStorage.Shared.Core.Signal)
local DataService = require(script.Parent.DataService)

local log = Logger.new("EconomyService")

export type Currency = "Cash" | "DirtyCash"

local moneyChanged: Signal.Signal<Player, Currency, number, string> = Signal.new()

local EconomyService = {}
EconomyService.Name = "EconomyService"
EconomyService.Dependencies = { "DataService" }
EconomyService.MoneyChanged = moneyChanged

type Earning = { At: number, Amount: number }
local earnings: { [Player]: { Earning } } = {}
local anomalyLoggedAt: { [Player]: number } = {}

-- Conversions and paid products are not "earned" and never count as anomalies.
local function isExempt(reason: string): boolean
	local lower = string.lower(reason)
	return string.find(lower, "launder", 1, true) ~= nil or string.find(lower, "product", 1, true) ~= nil
end

local function watchEarnings(player: Player, delta: number, reason: string)
	if delta <= 0 or isExempt(reason) then
		return
	end
	local now = os.clock()
	local list = earnings[player] or {}
	earnings[player] = list
	table.insert(list, { At = now, Amount = delta })
	local total = 0
	local index = 1
	while index <= #list do
		if now - list[index].At > Economy.AnomalyWindowSeconds then
			table.remove(list, index)
		else
			total += list[index].Amount
			index += 1
		end
	end
	local single = delta >= Economy.AnomalySingleGrant
	if (total >= Economy.AnomalyThreshold or single) and now - (anomalyLoggedAt[player] or -math.huge) > 60 then
		anomalyLoggedAt[player] = now
		log:Warn(
			`money anomaly: {player.Name} ({player.UserId}) earned {total} in {Economy.AnomalyWindowSeconds}s (last +{delta} "{reason}")`
		)
		pcall(function()
			AnalyticsService:LogCustomEvent(player, "MoneyAnomaly", total)
		end)
	end
end

function EconomyService.ForgetPlayer(player: Player)
	earnings[player] = nil
	anomalyLoggedAt[player] = nil
end

local function record(player: Player, data: Data.PlayerData, currency: Currency, delta: number, reason: string)
	watchEarnings(player, delta, reason)
	table.insert(data.Ledger, { At = os.time(), Currency = currency, Delta = delta, Reason = reason })
	while #data.Ledger > Economy.LedgerSize do
		table.remove(data.Ledger, 1)
	end
	local flow = if delta >= 0 then Enum.AnalyticsEconomyFlowType.Source else Enum.AnalyticsEconomyFlowType.Sink
	local balance = if currency == "Cash" then data.Cash else data.DirtyCash
	pcall(function()
		AnalyticsService:LogEconomyEvent(player, flow, currency, math.abs(delta), balance, reason)
	end)
	moneyChanged:Fire(player, currency, delta, reason)
end

function EconomyService.GetBalance(player: Player, currency: Currency): number
	local data = DataService.Get(player)
	if not data then
		return 0
	end
	return if currency == "Cash" then data.Cash else data.DirtyCash
end

function EconomyService.Add(player: Player, currency: Currency, amount: number, reason: string): boolean
	amount = math.floor(amount)
	if amount <= 0 or amount ~= amount then
		return false
	end
	return DataService.Update(player, function(data)
		if currency == "Cash" then
			data.Cash += amount
		else
			data.DirtyCash += amount
		end
		record(player, data, currency, amount, reason)
	end)
end

-- Spends if affordable. Returns false (and changes nothing) otherwise.
function EconomyService.Spend(player: Player, currency: Currency, amount: number, reason: string): boolean
	amount = math.floor(amount)
	local data = DataService.Get(player)
	if not data or amount < 0 or amount ~= amount then
		return false
	end
	local balance = if currency == "Cash" then data.Cash else data.DirtyCash
	if balance < amount then
		return false
	end
	if amount == 0 then
		return true
	end
	return DataService.Update(player, function(mutable)
		if currency == "Cash" then
			mutable.Cash -= amount
		else
			mutable.DirtyCash -= amount
		end
		record(player, mutable, currency, -amount, reason)
	end)
end

-- Removes up to `amount` (fines, confiscation). Returns the amount actually taken.
function EconomyService.Take(player: Player, currency: Currency, amount: number, reason: string): number
	local balance = EconomyService.GetBalance(player, currency)
	local taken = math.min(balance, math.floor(math.max(0, amount)))
	if taken > 0 then
		EconomyService.Spend(player, currency, taken, reason)
	end
	return taken
end

-- Converts dirty cash to clean at `rate`, respecting the daily launder cap.
function EconomyService.Launder(player: Player, amount: number, rate: number, reason: string): number
	local data = DataService.Get(player)
	if not data then
		return 0
	end
	local day = os.time() // 86400
	if data.Laundered.Day ~= day then
		data.Laundered.Day = day
		data.Laundered.Amount = 0
	end
	local cap = Economy.DailyLaunderCap + Progression.LaunderCapBonus(data.Businesses)
	local allowed = math.max(0, cap - data.Laundered.Amount)
	local dirty = math.min(math.floor(amount), data.DirtyCash, allowed)
	if dirty <= 0 then
		return 0
	end
	local clean = math.floor(dirty * rate)
	DataService.Update(player, function(mutable)
		mutable.DirtyCash -= dirty
		mutable.Cash += clean
		mutable.Laundered.Amount += dirty
		record(player, mutable, "DirtyCash", -dirty, reason)
		record(player, mutable, "Cash", clean, reason)
	end)
	log:Debug(`{player.Name} laundered {dirty} -> {clean}`)
	return clean
end

function EconomyService:Init() end

function EconomyService:Start()
	Players.PlayerRemoving:Connect(EconomyService.ForgetPlayer)
end

return EconomyService
