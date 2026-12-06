--!strict
-- Sea, boats, helicopters and parachutes. SeaLevel is the Y of the terrain-water surface
-- that StudioBootstrap fills around the coast.

return table.freeze({
	SeaLevel = 0,
	BoatFloatOffset = 0.6, -- hull centre sits this far above the surface
	BoatBuoyancy = 6, -- spring strength (× mass × gravity per stud submerged)
	BoatDamping = 0.8,
	BoatLateralDrag = 0.9,
	HeliClimbSpeed = 32,
	HeliMaxAltitude = 900,
	HeliResponsiveness = 2.5,
	ParachuteMinHeight = 35,
	ParachuteFallSpeed = 18,
	ParachuteGlideSpeed = 28, -- stays under Movement.MaxOnFootSpeed
	SummonRange = 2500, -- max distance to a Marina / Helipad for summoning
})
