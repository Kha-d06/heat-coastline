--!strict
--[[
	StateService — replicates each player's private snapshot (Net.StateSync).
	Coalesces changes: at most one sync per player per FLUSH_INTERVAL.
	Transient (non-persisted) values such as the carried duffel are registered here.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Customization = require(ReplicatedStorage.Shared.Config.Customization)
local Economy = require(ReplicatedStorage.Shared.Config.Economy)
local Progression = require(ReplicatedStorage.Shared.Config.Progression)
local DataService = require(script.Parent.DataService)
local PlayerSessionService = require(script.Parent.PlayerSessionService)
local Net = require(script.Parent.Parent.Net)

local FLUSH_INTERVAL = 0.2

export type Transient = {
	DuffelValue: number,
	DuffelCapacity: number,
}

local dirty: { [Player]: boolean } = {}
local transient: { [Player]: Transient } = {}
local lastFlush = 0

local StateService = {}
StateService.Name = "StateService"
StateService.Dependencies = { "DataService" }

local function keys(map: { [string]: any }): { string }
	local list: { string } = {}
	for key, value in map do
		if value then
			table.insert(list, key)
		end
	end
	table.sort(list)
	return list
end

function StateService.MarkDirty(player: Player)
	dirty[player] = true
end

function StateService.GetTransient(player: Player): Transient
	local state = transient[player]
	if not state then
		state = { DuffelValue = 0, DuffelCapacity = 0 }
		transient[player] = state
	end
	return state
end

function StateService.SetTransient(player: Player, mutator: (state: Transient) -> ())
	mutator(StateService.GetTransient(player))
	dirty[player] = true
end

local function build(player: Player): Net.PrivateState?
	local data = DataService.Get(player)
	if not data then
		return nil
	end
	local state = StateService.GetTransient(player)

	local vehicles: { Net.VehicleEntry } = {}
	for uid, record in data.Vehicles do
		local custom: { [string]: string } = record.Custom or {}
		table.insert(vehicles, {
			Uid = uid,
			Model = record.Model,
			Color = record.Color,
			Wrap = record.Wrap,
			Plate = record.Plate,
			Health = math.clamp(math.floor(record.Health), 0, 100),
			Fuel = math.clamp(math.floor(record.Fuel), 0, 100),
			Mods = record.Mods,
			Custom = {
				BodyKit = custom.BodyKit or Customization.Defaults.BodyKit,
				Rims = custom.Rims or Customization.Defaults.Rims,
				Underglow = custom.Underglow or Customization.Defaults.Underglow,
				Livery = custom.Livery or Customization.Defaults.Livery,
				Horn = custom.Horn or Customization.Defaults.Horn,
			},
		})
	end
	table.sort(vehicles, function(a: Net.VehicleEntry, b: Net.VehicleEntry): boolean
		return a.Uid < b.Uid
	end)

	local tools: { Net.CountEntry } = {}
	for id, count in data.Tools do
		if count > 0 then
			table.insert(tools, { Id = id, Count = math.min(count, 65535) })
		end
	end

	local raceBest: { Net.TimeEntry } = {}
	for id, value in data.RaceBest do
		table.insert(raceBest, { Id = id, Value = value })
	end
	local cooldowns: { Net.TimeEntry } = {}
	for id, value in data.JobCooldowns do
		table.insert(cooldowns, { Id = id, Value = value })
	end

	local day = os.time() // 86400
	return {
		Cash = data.Cash,
		DirtyCash = data.DirtyCash,
		CriminalRep = data.Rep.Criminal,
		PoliceRep = data.Rep.Police,
		DriverRep = data.Rep.Driver,
		Infamy = data.Infamy,
		Vehicles = vehicles,
		Weapons = keys(data.Weapons.Owned),
		Primary = data.Weapons.Primary,
		Sidearm = data.Weapons.Sidearm,
		Utility = data.Weapons.Utility,
		Tools = tools,
		DuffelTier = data.DuffelTier,
		DuffelValue = math.floor(state.DuffelValue),
		DuffelCapacity = math.floor(state.DuffelCapacity),
		Properties = keys(data.Properties),
		HomeProperty = data.HomeProperty,
		Outfit = data.Outfit,
		Wraps = keys(data.Cosmetics.Wraps),
		Badges = keys(data.Cosmetics.Badges),
		Badge = data.Cosmetics.Badge,
		Crew = data.Crew,
		LaunderedToday = if data.Laundered.Day == day then data.Laundered.Amount else 0,
		LaunderCap = Economy.DailyLaunderCap + Progression.LaunderCapBonus(data.Businesses),
		RaceBest = raceBest,
		JobCooldowns = cooldowns,
	}
end

function StateService:Init()
	DataService.Changed:Connect(function(player)
		dirty[player] = true
	end)
	PlayerSessionService.SessionEnding:Connect(function(session)
		dirty[session.Player] = nil
		transient[session.Player] = nil
	end)
end

function StateService:Start()
	RunService.Heartbeat:Connect(function()
		local now = os.clock()
		if now - lastFlush < FLUSH_INTERVAL then
			return
		end
		lastFlush = now
		for player in dirty do
			dirty[player] = nil
			if player.Parent == Players then
				local snapshot = build(player)
				if snapshot then
					Net.StateSync.Fire(player, snapshot)
				end
			end
		end
	end)
end

return StateService
