--!strict
-- Speed-trap and toll rules. Studio parts reference these by RuleId attribute.
-- Units: studs/second (UI converts for display). Values are tuning placeholders for Phase 2.

local World = require(script.Parent.Parent.Parent.Types.World)

local SpeedTraps: { [string]: World.SpeedTrapRule } = {
	HighwayStandard = {
		Id = "HighwayStandard",
		LimitStudsPerSecond = 120,
		ToleranceStudsPerSecond = 20,
		HeatThresholdStudsPerSecond = 190,
		Heat = 1,
		Fine = 250,
		CapturesVehicleProfile = true,
	},
	CityArterial = {
		Id = "CityArterial",
		LimitStudsPerSecond = 80,
		ToleranceStudsPerSecond = 15,
		HeatThresholdStudsPerSecond = 140,
		Heat = 1,
		Fine = 150,
		CapturesVehicleProfile = true,
	},
}

local Tolls: { [string]: World.TollRule } = {
	SolaraBayBridge = {
		Id = "SolaraBayBridge",
		Fee = 50,
		EvasionHeat = 1,
		CapturesVehicleProfile = true,
	},
}

return table.freeze({
	-- Crossing a toll gate faster than this counts as running it.
	TollSlowSpeed = 45,
	-- Radius around a speed-trap camera in which vehicles are measured.
	SpeedTrapRadius = 45,
	SpeedTrapCooldown = 12,
	SpeedTraps = table.freeze(SpeedTraps),
	Tolls = table.freeze(Tolls),
})
