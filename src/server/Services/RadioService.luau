--!strict
--[[
	RadioService — the driver picks a station (or their Aux playlist); state lives on
	vehicle attributes (RadioStation, AuxPlaylist, AuxStartedAt) and every occupant's
	client computes the same playback position from server time (Shared/World/Radio).
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local RateLimiter = require(ReplicatedStorage.Shared.Util.RateLimiter)
local Radio = require(ReplicatedStorage.Shared.World.Radio)
local VehicleService = require(script.Parent.VehicleService)
local Net = require(script.Parent.Parent.Net)

local limiter = RateLimiter.new(6, 2)

local RadioService = {}
RadioService.Name = "RadioService"
RadioService.Dependencies = { "VehicleService" }

function RadioService:Start()
	Net.RadioSetStation.On(function(player, station)
		if not limiter:Allow(player) then
			return
		end
		local state = VehicleService.GetDriven(player)
		if not state then
			return
		end
		if station ~= "" and station ~= "Aux" and not Radio.FindStation(station) then
			return
		end
		state.Model:SetAttribute("RadioStation", station)
	end)

	Net.RadioSetAux.On(function(player, tracks)
		if not limiter:Allow(player) then
			return
		end
		local state = VehicleService.GetDriven(player)
		if not state then
			return
		end
		local libraryCount = #Radio.Library()
		local valid = {}
		for _, index in tracks do
			if index >= 1 and index <= libraryCount then
				table.insert(valid, tostring(index))
			end
		end
		state.Model:SetAttribute("AuxPlaylist", table.concat(valid, ","))
		state.Model:SetAttribute("AuxStartedAt", workspace:GetServerTimeNow())
		state.Model:SetAttribute("RadioStation", "Aux")
	end)
end

return RadioService
