--!strict
--[[
	Police upgrades & getaway mechanics (PursuitService).
	Police unlocks are gated by Police rank (RankService track "Police").
	Getaways: HideSpot (dumpsters/bushes), CarWash volumes, and swapping into a car the
	police haven't profiled while out of sight.
]]

export type UnlockId = "RadioRoadblock" | "K9" | "PIT" | "Backup" | "Unmarked" | "Spotlight" | "Swat"
export type Unlock = { Id: UnlockId, DisplayName: string, Caption: string, Rank: number }

local Unlocks: { Unlock } = {
	{ Id = "RadioRoadblock", DisplayName = "Radio roadblock", Caption = "Call a roadblock ahead of a suspect (T)", Rank = 2 },
	{ Id = "K9", DisplayName = "K9 partner", Caption = "Sniffs out loot duffels near you", Rank = 3 },
	{ Id = "PIT", DisplayName = "PIT maneuver", Caption = "Tap a fleeing car's rear quarter to spin it", Rank = 4 },
	{ Id = "Backup", DisplayName = "Call backup", Caption = "Alert every officer to your position", Rank = 3 },
	{ Id = "Unmarked", DisplayName = "Unmarked car", Caption = "Spawn an unmarked interceptor nearby", Rank = 4 },
	{ Id = "Spotlight", DisplayName = "Heli spotlight", Caption = "Suspects under your helicopter stay spotted", Rank = 5 },
	{ Id = "Swat", DisplayName = "SWAT armor", Caption = "Take 25% less damage", Rank = 6 },
}
table.sort(Unlocks, function(a: Unlock, b: Unlock): boolean
	return a.Rank < b.Rank
end)

-- Police career titles by Police rank (index = rank; rank 0 = Recruit).
local Titles = { "Cadet", "Officer", "Corporal", "Sergeant", "Lieutenant", "Captain", "Commander", "Deputy Chief", "Chief" }
local InsigniaColors = {
	Color3.fromRGB(150, 150, 160),
	Color3.fromRGB(80, 140, 255),
	Color3.fromRGB(80, 140, 255),
	Color3.fromRGB(240, 200, 90),
	Color3.fromRGB(240, 200, 90),
	Color3.fromRGB(255, 255, 255),
	Color3.fromRGB(255, 255, 255),
	Color3.fromRGB(255, 80, 80),
	Color3.fromRGB(255, 80, 80),
}

return table.freeze({
	Unlocks = Unlocks,
	Titles = Titles,
	InsigniaColors = InsigniaColors,
	Career = table.freeze({
		BackupCooldownSeconds = 45,
		UnmarkedCooldownSeconds = 120,
		UnmarkedVehicle = "PoliceUnmarked",
		SwatDamageMultiplier = 0.75,
	}),
	-- Detective work: crimes leave evidence markers police can collect (criminals can wipe).
	Evidence = table.freeze({
		Kinds = table.freeze({ "Robbery", "HeistAlarm", "Assault", "AssaultOnOfficer", "Carjacking" }),
		LifetimeSeconds = 300,
		MaxMarkers = 24,
		CollectHold = 2,
		WipeHold = 3,
		ReopenHeat = 45, -- heat added when the suspect had cooled off (case reopened)
		HotHeat = 10, -- heat added (and location revealed) when still wanted
		Cash = 300,
		Rep = 20,
		ScatterRadius = 6,
	}),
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
