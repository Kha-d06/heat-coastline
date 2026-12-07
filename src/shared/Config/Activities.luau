--!strict
--[[
	Driving activities (Phase 27). All are tag-driven volumes placed in Studio:
	  DriftZone       — box volume; score sideways driving inside it (DisplayName attribute).
	  DragStart/Finish — box volumes sharing a DragId; stop in the start box, launch on green.
	  TrailCheckpoint — box volumes with Trail + Index; drive through Index 1 to start.
	  DerbyArena      — box volume; drive in to open a lobby, last car running wins.
	Bests persist in PlayerData.ActivityBests ("Drift:<zone>", "Drag:<id>", "Trail:<id>").
]]

export type TrailDefinition = {
	Id: string,
	DisplayName: string,
	TimeLimit: number,
	Prize: number,
	Rep: number,
}

local Drift = table.freeze({
	MinSpeed = 30, -- studs/s
	MinAngle = 12, -- degrees between heading and velocity
	MaxAngle = 80,
	PointsPerStud = 1, -- points per stud travelled sideways-ish, scaled by angle
	ComboGraceSeconds = 1.6, -- combo banks after this long without drifting
	CashPerPoint = 0.4,
	RepPerPoint = 0.03,
	MaxCashPerCombo = 2500,
	MinBankPoints = 150,
})

local Drag = table.freeze({
	CountdownSeconds = 3,
	MaxStartSpeed = 3,
	TimeoutSeconds = 40,
	FinishCash = 300,
	RecordBonus = 500,
	Rep = 30,
})

local Trails: { [string]: TrailDefinition } = {
	SaltmarshLoop = { Id = "SaltmarshLoop", DisplayName = "Saltmarsh Loop", TimeLimit = 120, Prize = 1200, Rep = 60 },
	RidgebackRun = { Id = "RidgebackRun", DisplayName = "Ridgeback Run", TimeLimit = 100, Prize = 1000, Rep = 50 },
}

local Derby = table.freeze({
	LobbySeconds = 40,
	MinPlayers = 2,
	RoundSeconds = 240,
	PrizePerEntrant = 800,
	MinPrize = 1500,
	Rep = 120,
	CooldownSeconds = 60,
})

return table.freeze({
	Drift = Drift,
	Drag = Drag,
	Trails = table.freeze(Trails),
	Derby = Derby,
	CheckpointRadius = 30,
})
