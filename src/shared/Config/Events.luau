--!strict
--[[
	Live events. A deterministic rotation (same on every server, from UTC time) runs one
	event per window; `Multipliers` scale rewards while it is active. Every event can also
	grant a cosmetic wrap to players who complete any job, heist or race during it.
	Multiplier keys: HeistRep, JobPay, CruiseRep, CruiseCash, RacePrize.
]]

export type EventDefinition = {
	Id: string,
	DisplayName: string,
	Description: string,
	Multipliers: { [string]: number },
	Weather: string?, -- forced weather while active
	ClockHour: number?, -- informative: best enjoyed at this hour
	RewardWrap: string?,
}

local Definitions: { [string]: EventDefinition } = {
	DoubleHeat = {
		Id = "DoubleHeat",
		DisplayName = "Double Heat",
		Description = "Double heist rep for every successful escape",
		Multipliers = { HeistRep = 2 },
	},
	RushHour = {
		Id = "RushHour",
		DisplayName = "Rush Hour",
		Description = "+50% pay on every legal and smuggling job",
		Multipliers = { JobPay = 1.5 },
	},
	NeonCruise = {
		Id = "NeonCruise",
		DisplayName = "Neon Cruise Night",
		Description = "Double convoy rep & cash, +50% race prizes",
		Multipliers = { CruiseRep = 2, CruiseCash = 2, RacePrize = 1.5 },
		RewardWrap = "NeonPulse",
	},
	CoastalStorm = {
		Id = "CoastalStorm",
		DisplayName = "Coastal Storm",
		Description = "A storm rolls in — witnesses see less, heists pay +25% rep",
		Multipliers = { HeistRep = 1.25 },
		Weather = "Storm",
		RewardWrap = "StormChrome",
	},
}

return table.freeze({
	Definitions = Definitions,
	Rotation = { "DoubleHeat", "RushHour", "NeonCruise", "CoastalStorm" },
	WindowSeconds = 2 * 3600, -- one rotation slot per 2 hours
	ActiveSeconds = 40 * 60, -- event runs for the first 40 min of its slot
	Enabled = true,
})
