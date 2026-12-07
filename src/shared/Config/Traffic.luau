--!strict
-- Ambient traffic + pedestrians (Phase 15). Server-simulated, pooled around players.

return table.freeze({
	Enabled = true,
	MaxCars = 24, -- whole server
	CarsPerPlayer = 6,
	SpawnMin = 180, -- studs from the nearest player
	SpawnMax = 420,
	DespawnDistance = 650,
	SpawnInterval = 0.75,
	NodeHeightAboveRoad = 2, -- RoadNode parts sit this far above the asphalt
	Speeds = table.freeze({
		Highway = 52,
		Bridge = 50,
		Tunnel = 45,
		Arterial = 34,
		Street = 26,
		Alley = 14,
		Dirt = 18,
	} :: { [string]: number }),
	LaneOffset = table.freeze({
		Highway = 22,
		Bridge = 22,
		Tunnel = 10,
		Arterial = 10,
		Street = 6,
		Alley = 0,
		Dirt = 0,
	} :: { [string]: number }),
	Models = { "Compact", "Sedan", "Sedan", "Van", "Muscle", "Offroad" },
	Colors = { "Pearl", "Midnight", "Gunmetal", "Crimson", "Cyan", "Sunset", "Lime" },
	BrakeDistance = 22, -- stop for anything this close ahead
	FollowGap = 16,
	HonkCooldown = 4,
	PanicSpeedMultiplier = 1.6, -- after gunfire nearby
	PanicSeconds = 8,

	-- Traffic cover: each traffic car near a suspect's vehicle trims police sighting range.
	CoverRadius = 45,
	CoverPerCar = 0.08,
	CoverMin = 0.6,

	Pedestrians = table.freeze({
		Enabled = true,
		Max = 30,
		PerPlayer = 8,
		SpawnMin = 60,
		SpawnMax = 220,
		DespawnDistance = 320,
		WalkSpeed = 6,
		FleeSpeed = 20,
		FleeRadius = 90, -- gunfire within this range makes pedestrians flee
		FleeSeconds = 6,
		SidewalkOffset = 4, -- beyond the road edge
		CityOnly = true, -- only in PortSolara / Bayview
	}),
})
