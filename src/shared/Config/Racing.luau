--!strict
-- Street racing + cruising rules. Values are tuning placeholders until vehicle handling is tuned.

local Driving = require(script.Parent.Parent.Types.Driving)

local Rules: Driving.RaceRules = {
	CountdownSeconds = 5,
	CheckpointRadiusStuds = 40,
	MinSegmentTimeFactor = 1.15,
	DnfTimeoutSeconds = 60,
	GhostStartSeconds = 6,
	StreetRacingHeat = 1,
}

local Challenge: Driving.ChallengeRules = {
	HeadlightFlashesRequired = 2,
	HornCountsAsFlash = true,
	ChallengeWindowSeconds = 3,
	MaxChallengeDistanceStuds = 60,
	AcceptTimeoutSeconds = 10,
	RouteLengthStuds = NumberRange.new(1500, 3000),
	MaxCashWager = 25000,
	PinkSlipsAllowed = false,
	PerOpponentCooldownSeconds = 120,
}

local Cruise: Driving.CruiseRules = {
	ConvoyRadiusStuds = 80,
	ConvoyMinVehicles = 3,
	ConvoyMinSpeedStudsPerSecond = 30,
	ConvoyRepPerMinute = 4,
	ConvoyCashPerMinute = 40,
	ConvoyMaxBonusMinutesPerSession = 20,
	MeetupRepPerMinute = 2,
}

local Races: { [string]: Driving.RaceDefinition } = {
	CoastalSprint = {
		Id = "CoastalSprint",
		Kind = "Sprint",
		DisplayName = "Coastal Sprint",
		Region = "Outskirts",
		Laps = 1,
		MaxRacers = 8,
		EntryFee = 500,
		PrizePool = { 2500, 1200, 600 },
		Leaderboard = true,
	},
	DowntownCircuit = {
		Id = "DowntownCircuit",
		Kind = "Circuit",
		DisplayName = "Downtown Neon Circuit",
		Region = "PortSolara",
		Laps = 3,
		MaxRacers = 8,
		EntryFee = 750,
		PrizePool = { 3500, 1800, 900 },
		Leaderboard = true,
	},
}

local Stations: { Driving.RadioStation } = {
	-- Fill with licensed/owned audio asset ids.
	{ Id = "SolaraFM", DisplayName = "Solara FM", Genre = "Synthwave", Tracks = {} },
	{ Id = "BayviewBeats", DisplayName = "Bayview Beats", Genre = "Hip-Hop", Tracks = {} },
}

return table.freeze({
	Rules = table.freeze(Rules),
	Challenge = table.freeze(Challenge),
	Cruise = table.freeze(Cruise),
	Races = table.freeze(Races),
	Stations = table.freeze(Stations),
})
