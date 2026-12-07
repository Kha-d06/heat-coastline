--!strict
return table.freeze({
	WalkSpeed = 16,
	SprintSpeed = 27,
	CarryHeavySpeedMultiplier = 0.82, -- full duffel
	StaminaMax = 100,
	StaminaDrainPerSecond = 16,
	StaminaRegenPerSecond = 14,
	StaminaRegenDelay = 1.2,
	StaminaMinToSprint = 12,

	-- Parkour
	VaultMaxHeight = 4.6, -- obstacles up to this height are vaulted
	ClimbMaxHeight = 9.5, -- ledges up to this height are climbed
	ParkourReach = 3.5, -- forward probe distance
	VaultDuration = 0.32,
	ClimbDuration = 0.55,
	ParkourStaminaCost = 10,

	-- Server sanity limits (AntiCheatService)
	MaxOnFootSpeed = 42,
	TeleportThreshold = 90,
	CheckInterval = 0.25,
	StrikesBeforeCorrection = 3,
	-- Vehicles: flag when a driven assembly beats the fastest top speed (+nitro) by this factor
	-- for VehicleOverspeedSeconds straight. Client-owned physics, so flag-only (no correction).
	VehicleSpeedTolerance = 1.25,
	VehicleOverspeedSeconds = 1.5,
	FlagCooldownSeconds = 10,
})
