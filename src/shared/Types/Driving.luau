--!strict
--[[
	Cruising & street racing.
	Placement in Studio: `MeetupZone` volumes, `RaceCheckpoint` parts (attributes RaceId, Index),
	`RaceStart` grids. Rules and race metadata live in Config/Racing + Config/Cruising.
]]

local Vehicles = require(script.Parent.Vehicles)
local World = require(script.Parent.World)

export type RaceKind = "Sprint" | "Circuit" | "HeadToHead"

export type RaceDefinition = {
	Id: string,
	Kind: RaceKind,
	DisplayName: string,
	Region: World.RegionId,
	Laps: number, -- 1 for sprints
	MaxRacers: number,
	AllowedClasses: { Vehicles.VehicleClass }?, -- nil = any road car
	EntryFee: number,
	PrizePool: { number }, -- payout by finishing place (in addition to entry fees)
	Leaderboard: boolean,
}

export type RaceRules = {
	CountdownSeconds: number,
	CheckpointRadiusStuds: number,
	-- Anti-cheat: a segment completed faster than distance / (class top speed * factor) is rejected.
	MinSegmentTimeFactor: number,
	DnfTimeoutSeconds: number,
	-- Racers are non-collidable with each other for this long after GO (anti-ramming).
	GhostStartSeconds: number,
	-- Racing near police or through cameras emits StreetRacing crime events.
	StreetRacingHeat: number,
}

export type ChallengeRules = {
	-- Impromptu 1v1: flash headlights (or honk) at a nearby driver N times within the window.
	HeadlightFlashesRequired: number,
	HornCountsAsFlash: boolean,
	ChallengeWindowSeconds: number,
	MaxChallengeDistanceStuds: number,
	AcceptTimeoutSeconds: number,
	-- Auto-generated point-to-point route length along the road graph.
	RouteLengthStuds: NumberRange,
	MaxCashWager: number,
	-- Pink slips are gated behind FeatureFlags.PinkSlipWagers (policy review pending).
	PinkSlipsAllowed: boolean,
	PerOpponentCooldownSeconds: number,
}

export type CruiseRules = {
	ConvoyRadiusStuds: number,
	ConvoyMinVehicles: number,
	ConvoyMinSpeedStudsPerSecond: number,
	-- Driver-rep and clean-cash trickle per minute while in a valid convoy.
	ConvoyRepPerMinute: number,
	ConvoyCashPerMinute: number,
	ConvoyMaxBonusMinutesPerSession: number,
	MeetupRepPerMinute: number,
}

export type RadioTrack = {
	Id: number,
	Length: number,
	Title: string,
}

export type RadioStation = {
	Id: string,
	DisplayName: string,
	Genre: string,
	-- Licensed/owned audio asset ids only, with their length in seconds. Playback position
	-- is derived from server time so every passenger (and every car on the station) hears
	-- the same moment.
	Tracks: { RadioTrack },
}

return {}
