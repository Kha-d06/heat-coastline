--!strict
--[[
	Robberies & heists — data-driven stage machines.
	A site is a Model tagged RobberyTarget with attribute HeistId. Stage targets are
	descendants of the site carrying the stage's tag:
	  Grab  → LootPile  (hold prompt; attributes Value, HoldSeconds)
	  Smash → DisplayCase (hold prompt; attribute Value)
	  Hack  → HackPanel (minigame; Disables LaserGrid descendants when done)
	  Drill → VaultDoor (place drill, defend for Seconds; police can jam)
	  Escape → leave EscapeRadius of the site with loot
	LaserGrid parts inside the site cycle on/off; touching an active laser trips the alarm.
]]

local Crime = require(script.Parent.Parent.Types.Crime)

export type StageKind = "Grab" | "Smash" | "Hack" | "Drill" | "Escape"

export type Stage = {
	Kind: StageKind,
	Objective: string,
	Required: number?, -- targets to complete before advancing (default: all)
	Loud: boolean?, -- completing/starting this stage trips the alarm
	Seconds: number?, -- Drill duration
	Minigame: ("Hack" | "Timing")?,
	Difficulty: number?,
}

export type HeistDefinition = {
	Id: string,
	DisplayName: string,
	Crime: Crime.CrimeKind,
	HeatBonus: number,
	MinPolice: number,
	CooldownSeconds: number,
	TimeLimit: number,
	EscapeRadius: number,
	Rep: number,
	Stages: { Stage },
}

local Definitions: { [string]: HeistDefinition } = {
	GasStation = {
		Id = "GasStation",
		DisplayName = "Gas Station",
		Crime = "Robbery",
		HeatBonus = -45, -- petty: ~1 star
		MinPolice = 0,
		CooldownSeconds = 300,
		TimeLimit = 240,
		EscapeRadius = 220,
		Rep = 40,
		Stages = {
			{ Kind = "Grab", Objective = "Empty the registers", Loud = true },
			{ Kind = "Escape", Objective = "Get away from the station" },
		},
	},
	Jewelry = {
		Id = "Jewelry",
		DisplayName = "Lumen Jewelers",
		Crime = "Robbery",
		HeatBonus = 0,
		MinPolice = 0,
		CooldownSeconds = 900,
		TimeLimit = 300,
		EscapeRadius = 350,
		Rep = 120,
		Stages = {
			{ Kind = "Smash", Objective = "Smash the display cases", Required = 4, Loud = true },
			{ Kind = "Escape", Objective = "Escape before the police lock down the block" },
		},
	},
	Bank = {
		Id = "Bank",
		DisplayName = "Solara Federal Bank",
		Crime = "HeistAlarm",
		HeatBonus = 0,
		MinPolice = 0,
		CooldownSeconds = 1800,
		TimeLimit = 600,
		EscapeRadius = 450,
		Rep = 400,
		Stages = {
			{ Kind = "Hack", Objective = "Hack the security panel (lasers drop)", Minigame = "Hack", Difficulty = 2 },
			{ Kind = "Drill", Objective = "Drill the vault — defend the drill", Seconds = 45, Loud = true },
			{ Kind = "Grab", Objective = "Bag the vault cash", Required = 3 },
			{ Kind = "Escape", Objective = "Escape the downtown cordon" },
		},
	},
	CargoShip = {
		Id = "CargoShip",
		DisplayName = "Bayview Cargo Ship",
		Crime = "HeistAlarm",
		HeatBonus = 0,
		MinPolice = 0,
		CooldownSeconds = 1800,
		TimeLimit = 600,
		EscapeRadius = 500,
		Rep = 450,
		Stages = {
			{ Kind = "Hack", Objective = "Crack the container locks", Minigame = "Timing", Difficulty = 2, Loud = true },
			{ Kind = "Grab", Objective = "Unload the marked containers", Required = 3 },
			{ Kind = "Escape", Objective = "Get the cargo off the docks" },
		},
	},
	-- A vault heist that happens to be in a casino — no gambling mechanics anywhere.
	Casino = {
		Id = "Casino",
		DisplayName = "The Gilded Tide Casino",
		Crime = "HeistAlarm",
		HeatBonus = 20,
		MinPolice = 0,
		CooldownSeconds = 2400,
		TimeLimit = 720,
		EscapeRadius = 500,
		Rep = 600,
		Stages = {
			{ Kind = "Hack", Objective = "Spoof the security office (cameras loop)", Minigame = "Hack", Difficulty = 3 },
			{ Kind = "Hack", Objective = "Crack the cage timing lock", Minigame = "Timing", Difficulty = 3 },
			{ Kind = "Drill", Objective = "Drill the counting-room vault — hold the floor", Seconds = 60, Loud = true },
			{ Kind = "Grab", Objective = "Bag the cash carts", Required = 4 },
			{ Kind = "Escape", Objective = "Escape the Beachfront strip" },
		},
	},
	ArmoredConvoy = {
		Id = "ArmoredConvoy",
		DisplayName = "Armored Convoy",
		Crime = "HeistAlarm",
		HeatBonus = 40,
		MinPolice = 0,
		CooldownSeconds = 0, -- each convoy is a fresh site
		TimeLimit = 300,
		EscapeRadius = 400,
		Rep = 300,
		Stages = {
			{ Kind = "Drill", Objective = "Drill the rear doors", Seconds = 25, Loud = true },
			{ Kind = "Grab", Objective = "Grab the cash crates" },
			{ Kind = "Escape", Objective = "Lose the escort" },
		},
	},
}

export type ToolDefinition = { DisplayName: string, Price: number, RankRequired: number, Max: number, Caption: string }

-- Black Market heist tools (clean cash, stored in PlayerData.Tools counts).
local Tools: { [string]: ToolDefinition } = {
	Keycard = { DisplayName = "Cloned keycard", Price = 3500, RankRequired = 3, Max = 3, Caption = "Skips a hack panel" },
	Jammer = { DisplayName = "Camera jammer", Price = 2000, RankRequired = 2, Max = 3, Caption = "Blinds cameras near you for 60s (K)" },
}

return table.freeze({
	Definitions = Definitions,
	DuffelTiers = table.freeze({
		{ Capacity = 6000, Price = 0 },
		{ Capacity = 12000, Price = 8000 },
		{ Capacity = 25000, Price = 22000 },
		{ Capacity = 50000, Price = 60000 },
	}),
	Tools = Tools,
	CameraDisabledSeconds = 120,
	JammerRadius = 90,
	JammerSeconds = 60,
	DefaultHoldSeconds = 3,
	DefaultLootValue = 800,
	LaserPeriod = 3,
	LaserOnFraction = 0.6,
	DrillRange = 40,
	MinigameMinSeconds = 2.5,
	Convoy = table.freeze({
		IntervalSeconds = 900,
		FirstDelaySeconds = 240,
		Speed = 38, -- studs/s along the road graph
		DisableHealthFraction = 0.5,
		CrateCount = 4,
		CrateValue = 4000,
		MinRouteNodes = 6,
	}),
})
