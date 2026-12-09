--!strict
-- Persistent player profile schema (ProfileStore). Bump SchemaVersion + add a migration on breaking changes.

export type ModLevels = {
	Engine: number,
	Brakes: number,
	Handling: number,
	Nitro: number,
	Armor: number,
}

export type VehicleRecord = {
	Model: string,
	Color: string,
	Wrap: string,
	Plate: string,
	Mods: ModLevels,
	-- Visual customization slot -> option id (Config/Customization). nil = all defaults.
	Custom: { [string]: string }?,
	Health: number, -- 0..100
	Fuel: number, -- 0..100
}

export type LedgerEntry = {
	At: number,
	Currency: "Cash" | "DirtyCash",
	Delta: number,
	Reason: string,
}

export type BusinessRecord = {
	Level: number,
	Stored: number, -- clean cash waiting to be collected
	LastTick: number, -- os.time() of the last income tick
}

export type FineRecord = {
	Id: string,
	Offence: string,
	Amount: number,
	IssuedAt: number,
	DueAt: number,
	Issuer: string,
}

export type PlayerData = {
	SchemaVersion: number,
	Cash: number,
	DirtyCash: number,
	Rep: { Criminal: number, Police: number, Driver: number },
	Infamy: number,
	Vehicles: { [string]: VehicleRecord },
	NextVehicleUid: number,
	Weapons: { Owned: { [string]: boolean }, Primary: string, Sidearm: string, Utility: string },
	Tools: { [string]: number },
	DuffelTier: number,
	Properties: { [string]: boolean },
	HomeProperty: string,
	Outfit: number,
	Cosmetics: { Wraps: { [string]: boolean }, Badges: { [string]: boolean }, Badge: string },
	Crew: string,
	RaceBest: { [string]: number },
	JobCooldowns: { [string]: number },
	Laundered: { Day: number, Amount: number },
	Receipts: { [string]: number }, -- PurchaseId -> granted at (idempotent ProcessReceipt)
	Entitlements: { [string]: boolean }, -- one-time product grants already delivered
	-- v3: onboarding + progression
	Tutorial: { Track: string, Step: number, Completed: boolean, Skipped: boolean },
	Challenges: { DailyKey: number, WeeklyKey: number, Progress: { [string]: number }, Claimed: { [string]: boolean } },
	Achievements: { [string]: number }, -- id -> unlocked at (os.time)
	Title: string, -- equipped title id ("" = none)
	Businesses: { [string]: BusinessRecord },
	GarageSlots: number,
	PrivateServer: { [string]: number }, -- owner settings for their private servers
	Stats: { [string]: number },
	Preps: { [string]: { [string]: boolean } }, -- finale heist id -> completed prep ids
	ActivityBests: { [string]: number },
	-- apartment id -> placed furniture (X/Z relative to room centre, Yaw in degrees)
	Furniture: { [string]: { { Item: string, X: number, Z: number, Yaw: number } } },
	HomeOpen: boolean, -- anyone may visit while true (crew can always visit)
	Pass: { Season: number, Xp: number, Claimed: { [string]: boolean } }, -- "<tier>F" / "<tier>P"
	MentorUserId: number, -- rookie side: who mentors you (0 = none)
	MentorGraduates: number, -- mentor side: rookies you've graduated -- "Drift:<zone>" score, "Drag:<id>"/"Trail:<id>" seconds
	-- Phase 33: traffic fines + license points (os.time timestamps)
	Fines: {
		Items: { FineRecord },
		Points: number,
		PointsAt: number, -- last time points were decayed
		SuspendedUntil: number,
		NextId: number,
		Paid: number, -- lifetime paid
	},
	Ledger: { LedgerEntry },
	Settings: { [string]: number },
}

return {}
