--!strict
--[[
	World geography: regions, districts and the highway/GPS road graph.

	Placement lives in Studio, rules live in config:
	  • Region/district bounds  → parts tagged `RegionVolume` with attributes RegionId / DistrictId
	  • Road graph              → parts tagged `RoadNode` with attributes NodeId, Links ("A,B,C"), RoadClass
	  • Speed traps / tolls     → parts tagged `SpeedTrap` / `TollGate` with attribute RuleId
]]

export type RegionId = "PortSolara" | "Bayview" | "Outskirts"

export type DistrictDefinition = {
	Id: string,
	DisplayName: string,
	-- Lighting/audio profile overrides (e.g. neon-heavy downtown, sodium-lit docks).
	AmbienceProfile: string,
}

export type RegionDefinition = {
	Id: RegionId,
	DisplayName: string,
	Kind: "City" | "Wilds",
	Districts: { DistrictDefinition },
	-- Scales police response weight and witness density (Phase 4).
	WitnessDensity: number,
	PoliceResponseMultiplier: number,
}

export type RoadClass = "Highway" | "Bridge" | "Tunnel" | "Arterial" | "Street" | "Alley" | "Dirt"

-- Runtime road graph (built from tagged RoadNode parts; used by GPS + AI later).
export type RoadNode = {
	Id: string,
	Position: Vector3,
	Region: RegionId,
	Class: RoadClass,
	Links: { string },
}

export type SpeedTrapRule = {
	Id: string,
	LimitStudsPerSecond: number,
	-- Speed above limit before a trigger; generous so normal cruising never flags.
	ToleranceStudsPerSecond: number,
	-- "Blasting past" threshold that adds wanted heat rather than just a fine.
	HeatThresholdStudsPerSecond: number,
	Heat: number,
	Fine: number,
	-- Captures the vehicle fingerprint into the wanted profile (Phase 4).
	CapturesVehicleProfile: boolean,
}

export type TollRule = {
	Id: string,
	Fee: number,
	EvasionHeat: number,
	CapturesVehicleProfile: boolean,
}

return {}
