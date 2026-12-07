--!strict
--[[
	EconomyService — the only code allowed to change Cash / DirtyCash.
	Every change is ledgered with a reason code (audit + analytics funnels).
]]

local AnalyticsService = game:GetService("AnalyticsService")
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

local function record(player: Player, data: Data.PlayerData, currency: Currency, delta: number, reason: string)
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

return EconomyService
