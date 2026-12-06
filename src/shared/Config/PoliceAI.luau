--!strict
-- AI police tuning (active only with Features.AiPolice). Units fill gaps when human
-- police are outnumbered by wanted criminals; they never pay bounties.

return table.freeze({
	MaxUnits = 6,
	UnitsPerStar = 1,
	-- Only deploy when human officers < wanted suspects × this ratio.
	HumanCoverageRatio = 0.5,
	SpawnDistance = NumberRange.new(140, 240),
	DespawnIdleSeconds = 30,
	SightRange = 160,
	TaserRange = 40,
	TaserCooldown = 4,
	CuffRange = 7,
	WalkSpeed = 22,
	MaxHealth = 120,
	RepathSeconds = 1.5,
	Tick = 0.25,
})
