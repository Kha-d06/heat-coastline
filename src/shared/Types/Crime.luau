--!strict
--[[
	Crime events: the single contract between gameplay systems and the Wanted system.
	Every system (speed traps, carjacking, robberies, smuggling, racing) emits CrimeEvents
	onto the server CrimeEventBus; WantedService (Phase 4) is the only consumer that turns
	them into heat, profiles and police alerts. Until Phase 4 the bus just logs.
]]

local World = require(script.Parent.World)

export type CrimeKind =
	"Speeding"
	| "TollEvasion"
	| "RecklessDriving"
	| "StreetRacing"
	| "VehicleTheft"
	| "Carjacking"
	| "Assault"
	| "Robbery"
	| "HeistAlarm"
	| "Smuggling"
	| "EvadingPolice"
	| "AssaultOnOfficer"
	| "OutstandingWarrant"

export type ReportSource = "Witness" | "Camera" | "SpeedTrap" | "Officer" | "Alarm" | "Scanner"

export type CrimeEvent = {
	Kind: CrimeKind,
	Offender: Player,
	Source: ReportSource,
	Position: Vector3,
	Region: World.RegionId?,
	-- Extra heat on top of the CrimeKind's base weight (e.g. speed-trap overspeed).
	HeatBonus: number?,
	-- Vehicle instance the offender used, for vehicle-profile capture.
	Vehicle: Model?,
	OccurredAt: number,
}

return {}
