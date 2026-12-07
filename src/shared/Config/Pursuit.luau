--!strict
--[[
	Police upgrades & getaway mechanics (PursuitService).
	Police unlocks are gated by Police rank (RankService track "Police").
	Getaways: HideSpot (dumpsters/bushes), CarWash volumes, and swapping into a car the
	police haven't profiled while out of sight.
]]

export type UnlockId = "RadioRoadblock" | "K9" | "PIT" | "Spotlight"
export type Unlock = { Id: UnlockId, DisplayName: string, Caption: string, Rank: number }

local Unlocks: { Unlock } = {
	{ Id = "RadioRoadblock", DisplayName = "Radio roadblock", Caption = "Call a roadblock ahead of a suspect (T)", Rank = 2 },
	{ Id = "K9", DisplayName = "K9 partner", Caption = "Sniffs out loot duffels near you", Rank = 3 },
	{ Id = "PIT", DisplayName = "PIT maneuver", Caption = "Tap a fleeing car's rear quarter to spin it", Rank = 4 },
	{ Id = "Spotlight", DisplayName = "Heli spotlight", Caption = "Suspects under your helicopter stay spotted", Rank = 5 },
}

return table.freeze({
	Unlocks = Unlocks,
	Roadblock = table.freeze({
		CooldownSeconds = 60,
		MaxSuspectDistance = 1500,
		LeadSeconds = 6, -- predict this far ahead along the suspect's velocity
		LifetimeSeconds = 75,
		Width = 26,
	}),
	K9 = table.freeze({
		Radius = 14,
		IntervalSeconds = 2,
		PairCooldownSeconds = 30,
	}),
	Pit = table.freeze({
		MinSpeed = 35, -- officer studs/s
		Range = 10,
		MinSideOffset = 1.5,
		SpinSeconds = 2.2,
		TargetCooldownSeconds = 8,
		Rep = 15,
	}),
	Spotlight = table.freeze({
		MaxAltitude = 260,
		ConeDegrees = 28,
		Padding = 18,
	}),
	Hide = table.freeze({
		MaxSeconds = 90,
		RevealRange = 10, -- police this close always find a hider
		SearchHold = 1.5,
	}),
	CarWash = table.freeze({
		Price = 250,
		MaxSpeed = 25,
		CooldownSeconds = 60,
	}),
})
