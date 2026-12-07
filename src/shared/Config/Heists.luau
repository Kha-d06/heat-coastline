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
	-- Quick street crime: one hack, grab the cassette, walk away. Several per map.
	Atm = {
		Id = "Atm",
		DisplayName = "ATM",
		Crime = "Robbery",
		HeatBonus = -60,
		MinPolice = 0,
		CooldownSeconds = 420,
		TimeLimit = 150,
		EscapeRadius = 160,
		Rep = 25,
		Stages = {
			{ Kind = "Hack", Objective = "Glitch the ATM's timing", Minigame = "Timing", Difficulty = 1, Loud = true },
			{ Kind = "Grab", Objective = "Pull the cash cassette" },
			{ Kind = "Escape", Objective = "Walk it off" },
		},
	},
	CourierVan = {
		Id = "CourierVan",
		DisplayName = "Courier Van",
		Crime = "Robbery",
		HeatBonus = 0,
		MinPolice = 0,
		CooldownSeconds = 0,
		TimeLimit = 180,
		EscapeRadius = 300,
		Rep = 120,
		Stages = {
			{ Kind = "Grab", Objective = "Grab the parcels", Loud = true },
			{ Kind = "Escape", Objective = "Get clear of the van" },
		},
	},
	-- Phase 27 heists.
	ArtGallery = {
		Id = "ArtGallery",
		DisplayName = "Vanta Art Gallery",
		Crime = "HeistAlarm",
		HeatBonus = -10,
		MinPolice = 0,
		CooldownSeconds = 1500,
		TimeLimit = 480,
		EscapeRadius = 380,
		Rep = 320,
		Stages = {
			{ Kind = "Hack", Objective = "Loop the gallery's motion sensors (lasers drop)", Minigame = "Timing", Difficulty = 2 },
			{ Kind = "Smash", Objective = "Lift the marked canvases", Required = 4, Loud = true },
			{ Kind = "Escape", Objective = "Get the art out of Palm Heights" },
		},
	},
	Yacht = {
		Id = "Yacht",
		DisplayName = "The Meridian Superyacht",
		Crime = "HeistAlarm",
		HeatBonus = 10,
		MinPolice = 0,
		CooldownSeconds = 2100,
		TimeLimit = 600,
		EscapeRadius = 520,
		Rep = 520,
		Stages = {
			{ Kind = "Hack", Objective = "Board and hack the bridge console", Minigame = "Hack", Difficulty = 3 },
			{ Kind = "Drill", Objective = "Drill the owner's safe — hold the deck", Seconds = 45, Loud = true },
			{ Kind = "Grab", Objective = "Bag the safe contents", Required = 2 },
			{ Kind = "Escape", Objective = "Escape by boat or helicopter" },
		},
	},
	FreightTrain = {
		Id = "FreightTrain",
		DisplayName = "Coastline Freight Train",
		Crime = "HeistAlarm",
		HeatBonus = 20,
		MinPolice = 0,
		CooldownSeconds = 1800,
		TimeLimit = 540,
		EscapeRadius = 450,
		Rep = 450,
		Stages = {
			{ Kind = "Drill", Objective = "Cut into the strongbox car — defend the drill", Seconds = 40, Loud = true },
			{ Kind = "Grab", Objective = "Unload the bullion crates", Required = 3 },
			{ Kind = "Escape", Objective = "Lose the rail police" },
		},
	},
}

export type RoleId = "Hacker" | "Driver" | "Muscle" | "Lookout"
export type RoleDefinition = { Id: RoleId, DisplayName: string, Caption: string, Order: number }

-- Crew roles: picked in the phone Heists app, bonuses apply while in a heist.
local Roles: { [RoleId]: RoleDefinition } = {
	Hacker = { Id = "Hacker", DisplayName = "Hacker", Caption = "Easier hacks, faster drills", Order = 1 },
	Driver = { Id = "Driver", DisplayName = "Driver", Caption = "Crew escapes 20% closer", Order = 2 },
	Muscle = { Id = "Muscle", DisplayName = "Muscle", Caption = "Take 20% less damage mid-heist", Order = 3 },
	Lookout = { Id = "Lookout", DisplayName = "Lookout", Caption = "Crew sees nearby police on the map", Order = 4 },
}

export type RunKind = "ArmoredConvoy" | "CourierVan" | "VipEscort"

export type RunDefinition = {
	Kind: RunKind,
	DisplayName: string,
	Vehicle: string, -- Config/Vehicles id
	Color: string,
	Plate: string,
	HeistId: string?, -- disabled runs become this heist site; nil for escorts
	IntervalSeconds: number,
	FirstDelaySeconds: number,
	Speed: number,
	HealthMultiplier: number,
	DisableHealthFraction: number,
	Crates: number,
	CrateValue: number,
	MinRouteNodes: number,
	DrillDoors: boolean,
}

-- Scheduled road runs (ConvoyService). Each kind runs independently.
local Runs: { [RunKind]: RunDefinition } = {
	ArmoredConvoy = {
		Kind = "ArmoredConvoy",
		DisplayName = "Armored Convoy",
		Vehicle = "ArmoredTruck",
		Color = "Gunmetal",
		Plate = "SECURE",
		HeistId = "ArmoredConvoy",
		IntervalSeconds = 900,
		FirstDelaySeconds = 240,
		Speed = 38,
		HealthMultiplier = 1,
		DisableHealthFraction = 0.5,
		Crates = 4,
		CrateValue = 4000,
		MinRouteNodes = 6,
		DrillDoors = true,
	},
	CourierVan = {
		Kind = "CourierVan",
		DisplayName = "Courier Van",
		Vehicle = "Van",
		Color = "TaxiYellow",
		Plate = "PARCEL",
		HeistId = "CourierVan",
		IntervalSeconds = 420,
		FirstDelaySeconds = 120,
		Speed = 44,
		HealthMultiplier = 0.5,
		DisableHealthFraction = 0.5,
		Crates = 2,
		CrateValue = 1500,
		MinRouteNodes = 5,
		DrillDoors = false,
	},
	-- Police side: escort the motorcade to its destination for steady pay;
	-- criminals who stop it earn a ransom instead.
	VipEscort = {
		Kind = "VipEscort",
		DisplayName = "VIP Motorcade",
		Vehicle = "Sedan",
		Color = "Midnight",
		Plate = "VIP 01",
		HeistId = nil,
		IntervalSeconds = 1200,
		FirstDelaySeconds = 480,
		Speed = 30,
		HealthMultiplier = 1.5,
		DisableHealthFraction = 0.3,
		Crates = 0,
		CrateValue = 0,
		MinRouteNodes = 8,
		DrillDoors = false,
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
	Roles = Roles,
	RoleLootBonus = 0.05, -- per distinct role among participants
	HackerDifficultyDelta = -1,
	HackerDrillMultiplier = 1.25,
	DriverEscapeMultiplier = 0.8,
	MuscleDamageMultiplier = 0.8,
	LookoutPingSeconds = 8,
	LookoutRadius = 450,
	Runs = Runs,
	Escort = table.freeze({
		Radius = 120, -- police within this of the VIP earn pay
		PayPerMinute = 600,
		DeliveryBonus = 2500,
		Rep = 150,
		Ransom = 6000,
		RansomRep = 200,
	}),
	-- One heist per hour gets boosted loot + rep (deterministic by server time).
	HotHeist = table.freeze({
		RotationSeconds = 3600,
		LootMultiplier = 1.25,
		RepMultiplier = 1.5,
		Pool = table.freeze({ "GasStation", "Jewelry", "Bank", "CargoShip", "Casino", "Atm" }),
	}),
})
