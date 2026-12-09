--!strict
-- Traffic signals (Phase 32). Timing is a pure function of server time + junction id
-- (World/Signals), so clients render the same state the server enforces without any
-- network traffic.

return table.freeze({
	Enabled = true,
	GreenSeconds = 14,
	YellowSeconds = 3.5,
	AllRedSeconds = 1.5,
	-- Neighbouring junctions are staggered by this many seconds per node id (green-wave feel).
	OffsetPerNode = 4.7,

	-- AI traffic: car pivot stops this far beyond the crossing road's edge.
	AiStopBehindEdge = 18,
	-- On yellow, AI keeps going if it cannot stop within this many seconds of travel.
	AiYellowCommitSeconds = 1.4,

	-- Red-light enforcement for player drivers.
	EnforceInterval = 0.15,
	MinSpeed = 12, -- studs/s; rolling crawls through red are ignored
	GraceSeconds = 0.6, -- light must have been red at least this long
	Cooldown = 12, -- per driver per junction
	RecklessSpeed = 110, -- running a red this fast also reports RecklessDriving
	SirenExempt = true, -- police with siren on may proceed
})
