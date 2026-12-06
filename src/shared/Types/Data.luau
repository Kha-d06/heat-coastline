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
	Health: number, -- 0..100
	Fuel: number, -- 0..100
}

export type LedgerEntry = {
	At: number,
	Currency: "Cash" | "DirtyCash",
	Delta: number,
	Reason: string,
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
	Stats: { [string]: number },
	Ledger: { LedgerEntry },
	Settings: { [string]: number },
}

return {}
