--!strict
--[[
	Wanted system tuning. Heat is a hidden number; stars are thresholds over it.
	Crimes only add heat when witnessed (players, Witness NPCs, cameras, officers) or when
	the source is inherently reported (speed traps, alarms, scanners).
]]

local Crime = require(script.Parent.Parent.Types.Crime)

local CrimeHeat: { [Crime.CrimeKind]: number } = {
	Speeding = 8,
	TollEvasion = 10,
	RecklessDriving = 10,
	StreetRacing = 22,
	VehicleTheft = 30,
	Carjacking = 45,
	Assault = 35,
	Robbery = 70,
	HeistAlarm = 130,
	Smuggling = 55,
	EvadingPolice = 18,
	AssaultOnOfficer = 80,
	OutstandingWarrant = 25, -- unpaid overdue fines spotted by a patrol (Phase 33)
}

-- Heat required for 1..6 stars.
local StarThresholds = { 20, 60, 130, 230, 360, 520 }

-- Visible outfits (greybox body colours). Index = PlayerData.Outfit.
local Outfits: { { Name: string, Torso: Color3, Legs: Color3 } } = {
	{ Name = "Street", Torso = Color3.fromRGB(40, 40, 48), Legs = Color3.fromRGB(30, 34, 60) },
	{ Name = "Beach", Torso = Color3.fromRGB(255, 140, 66), Legs = Color3.fromRGB(220, 210, 180) },
	{ Name = "Hoodie", Torso = Color3.fromRGB(120, 30, 90), Legs = Color3.fromRGB(20, 20, 24) },
	{ Name = "Suit", Torso = Color3.fromRGB(20, 22, 30), Legs = Color3.fromRGB(20, 22, 30) },
	{ Name = "Hi-Vis", Torso = Color3.fromRGB(220, 255, 60), Legs = Color3.fromRGB(50, 60, 80) },
	{ Name = "Neon", Torso = Color3.fromRGB(0, 229, 255), Legs = Color3.fromRGB(255, 61, 165) },
}

return table.freeze({
	CrimeHeat = table.freeze(CrimeHeat),
	StarThresholds = table.freeze(StarThresholds),
	MaxHeat = 700,
	Outfits = table.freeze(Outfits),
	PoliceOutfit = { Torso = Color3.fromRGB(30, 60, 140), Legs = Color3.fromRGB(20, 26, 50) },

	-- Witnessing (all ranges are multiplied by the weather Detection factor, ×0.7 at night).
	WitnessRange = 110,
	CameraRange = 90,
	OfficerSightRange = 200,
	CloseIdentifyRange = 60, -- police recognise you regardless of profile when this close
	PlateScanRange = 140, -- police in vehicles read plates of profiled cars
	NightDetection = 0.7,

	-- Search & cooldown.
	SpottedHoldSeconds = 6, -- stay "Spotted" this long after the last sighting
	CooldownDelay = 25, -- seconds unseen before heat starts to fall
	DecayPerSecond = 3,
	OutsideRadiusDecayMultiplier = 2.5,
	SearchRadiusBase = 160,
	SearchRadiusPerStar = 45,

	-- Profile breaking (unseen respray / plate swap / outfit change).
	ProfileBreakHeatCut = 0.4,

	-- Evading: driving fast while spotted.
	EvadeSpeed = 70,
	EvadeInterval = 20,

	-- Arrest / bounty.
	BountyPerStar = 750,
	PoliceRepPerStar = 40,
	JailSecondsPerStar = 12,
	JailSecondsMin = 15,
	DeathHeatMultiplier = 0.5,

	-- Police dispatch pings for crimes at or above this many stars.
	DispatchMinStars = 2,
})
