--!strict
-- Global game settings and feature flags. Flip flags here; never branch on place ids.

export type FeatureFlags = {
	AiPolice: boolean, -- pooled AI patrol/SWAT units (post-slice)
	PinkSlipWagers: boolean, -- vehicle wagers in 1v1 races (policy review before enabling)
	Boats: boolean,
	Aircraft: boolean,
	Smuggling: boolean,
	StreetRacing: boolean,
	Cruising: boolean,
}

local Game = table.freeze({
	Name = "HEAT: Coastline",
	BuildVersion = "0.1.0-phase0",
	MaxPlayers = 40,
	-- Police share cap of server population.
	PoliceMaxShare = 0.4,
	-- Full day/night cycle length in seconds (24 minutes).
	DayLengthSeconds = 24 * 60,

	Features = table.freeze({
		AiPolice = false,
		PinkSlipWagers = false,
		Boats = false,
		Aircraft = false,
		Smuggling = true,
		StreetRacing = true,
		Cruising = true,
	} :: FeatureFlags),
})

return Game
