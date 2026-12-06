--!strict
--[[
	RankService — reputation tracks (Criminal / Police / Driver) and Infamy prestige.
	Ranks are mirrored to public Player attributes (CriminalRank, PoliceRank, DriverRank,
	Infamy) for nameplates, leaderboards and gating checks on both sides.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Economy = require(ReplicatedStorage.Shared.Config.Economy)
local Signal = require(ReplicatedStorage.Shared.Core.Signal)
local DataService = require(script.Parent.DataService)

export type Track = Economy.RepTrack

local rankUp: Signal.Signal<Player, Track, number> = Signal.new()
local repAdded: Signal.Signal<Player, Track, number> = Signal.new()
local prestiged: Signal.Signal<Player, number> = Signal.new()

local RankService = {}
RankService.Name = "RankService"
RankService.Dependencies = { "DataService" }
RankService.RankUp = rankUp
RankService.RepAdded = repAdded
RankService.Prestiged = prestiged

local function publish(player: Player)
	local data = DataService.Get(player)
	if not data then
		return
	end
	player:SetAttribute("CriminalRank", Economy.RankForRep(data.Rep.Criminal))
	player:SetAttribute("PoliceRank", Economy.RankForRep(data.Rep.Police))
	player:SetAttribute("DriverRank", Economy.RankForRep(data.Rep.Driver))
	player:SetAttribute("Infamy", data.Infamy)
end

local function getRep(rep: { Criminal: number, Police: number, Driver: number }, track: Track): number
	if track == "Criminal" then
		return rep.Criminal
	elseif track == "Police" then
		return rep.Police
	end
	return rep.Driver
end

function RankService.GetRep(player: Player, track: Track): number
	local data = DataService.Get(player)
	return if data then getRep(data.Rep, track) else 0
end

function RankService.GetRank(player: Player, track: Track): number
	return Economy.RankForRep(RankService.GetRep(player, track))
end

function RankService.AddRep(player: Player, track: Track, amount: number)
	if amount <= 0 then
		return
	end
	local before = RankService.GetRank(player, track)
	DataService.Update(player, function(data)
		local gain = math.floor(amount)
		if track == "Criminal" then
			data.Rep.Criminal += gain
		elseif track == "Police" then
			data.Rep.Police += gain
		else
			data.Rep.Driver += gain
		end
	end)
	local after = RankService.GetRank(player, track)
	publish(player)
	repAdded:Fire(player, track, math.floor(amount))
	if after > before then
		rankUp:Fire(player, track, after)
	end
end

-- Prestige: requires max Criminal rank; resets Criminal rep, grants an Infamy tier + badge.
function RankService.Prestige(player: Player): boolean
	local data = DataService.Get(player)
	if not data then
		return false
	end
	if Economy.RankForRep(data.Rep.Criminal) < #Economy.RankThresholds or data.Infamy >= Economy.MaxInfamy then
		return false
	end
	DataService.Update(player, function(mutable)
		mutable.Rep.Criminal = 0
		mutable.Infamy += 1
		mutable.Cosmetics.Badges[`Infamy{mutable.Infamy}`] = true
	end)
	publish(player)
	prestiged:Fire(player, data.Infamy)
	return true
end

function RankService:Init()
	DataService.Loaded:Connect(function(player)
		publish(player)
	end)
end

return RankService
