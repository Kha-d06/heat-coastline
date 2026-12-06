--!strict
--[[
	Inter-city jobs & logistics (legal + illicit), fully data-driven.
	Depots are Studio parts tagged `JobDepot` with attribute DepotId; definitions below
	reference depots by id so routes can be re-pointed without code changes.
]]

local Vehicles = require(script.Parent.Vehicles)
local World = require(script.Parent.World)

export type JobKind = "CargoDelivery" | "Passenger" | "Tow" | "Smuggling"

export type CargoTrait =
	"Fragile" -- payout reduced by vehicle/cargo damage
	| "Timed" -- bonus for beating TimeLimitSeconds, penalty after
	| "Oversized" -- restricts vehicle classes, slower handling
	| "Contraband" -- illicit; can be scanned/spotted
	| "VIP" -- passenger: rating affected by driving style

export type RepTrack = "Criminal" | "Police" | "Driver"

export type Detection = {
	-- Heat if a police player/scanner checks the vehicle while carrying.
	ScanHeat: number,
	-- Heat if a witness/camera spots the handoff or the cargo.
	SpottedHeat: number,
	-- Pings on-duty police with an approximate area when the run starts.
	AlertsPoliceOnStart: boolean,
	-- Rival-crew interception event chance (post-slice).
	RivalInterceptChance: number,
}

export type JobDefinition = {
	Id: string,
	Kind: JobKind,
	DisplayName: string,
	Legal: boolean,
	VehicleClasses: { Vehicles.VehicleClass },
	-- Allow the player's own garage vehicle (true) or require a provided job vehicle (false).
	AllowPersonalVehicle: boolean,
	OriginRegion: World.RegionId,
	DestinationRegion: World.RegionId,
	-- Depot ids; empty array = any depot in the region (randomised per run).
	OriginDepots: { string },
	DestinationDepots: { string },
	Traits: { CargoTrait },
	BasePayout: number,
	PayoutCurrency: "Cash" | "DirtyCash",
	TimeLimitSeconds: number?,
	-- Fraction of payout lost per 1% vehicle/cargo damage (Fragile).
	DamagePenaltyPerPercent: number?,
	Detection: Detection?,
	Rep: { Track: RepTrack, Amount: number },
	CooldownSeconds: number,
	MinRank: number,
}

return {}
