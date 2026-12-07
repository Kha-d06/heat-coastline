--!strict
--[[
	Monetization catalogue. Rules: cosmetics and convenience only — nothing sold changes
	combat, vehicle stats, wanted heat or heist payouts.
	Ids are placeholders (0 = not configured): create the passes/products on the Creator
	Dashboard and paste their ids here. Unconfigured entries show "Coming soon" and are never
	prompted. Private servers are configured on the Creator Dashboard (no code needed).
]]

export type Grant = {
	Wraps: { string }?,
	Badge: string?,
}

export type GamePass = {
	Key: string,
	Id: number,
	DisplayName: string,
	Caption: string,
}

export type DevProduct = {
	Key: string,
	Id: number,
	DisplayName: string,
	Caption: string,
	Grant: Grant,
	OncePerPlayer: boolean,
}

local GamePasses: { [string]: GamePass } = {
	VIP = {
		Key = "VIP",
		Id = 0,
		DisplayName = "Coastline VIP",
		Caption = "Faster vehicle summons, free resprays, VIP badge",
	},
	CoastlinePass = {
		Key = "CoastlinePass",
		Id = 0,
		DisplayName = "Coastline Pass (Premium)",
		Caption = "Unlocks the premium track: exclusive wraps and badges every season",
	},
	DuffelPlus = {
		Key = "DuffelPlus",
		Id = 0,
		DisplayName = "Duffel+",
		Caption = "Starts you on the 12k duffel (bigger bags still bought in-game)",
	},
}

local DevProducts: { [string]: DevProduct } = {
	StreetPack = {
		Key = "StreetPack",
		Id = 0,
		DisplayName = "Street Wrap Pack",
		Caption = "Carbon Weave + Sunset Glass wraps",
		Grant = { Wraps = { "Carbon", "SunsetGlass" } },
		OncePerPlayer = true,
	},
	HighRollerPack = {
		Key = "HighRollerPack",
		Id = 0,
		DisplayName = "High Roller Pack",
		Caption = "Gilded Tide wrap + High Roller badge",
		Grant = { Wraps = { "GildedTide" }, Badge = "HighRoller" },
		OncePerPlayer = true,
	},
}

return table.freeze({
	GamePasses = GamePasses,
	DevProducts = DevProducts,
	VIP = table.freeze({
		SummonBurst = 2,
		SummonRefillPerSecond = 1 / 4, -- vs 1/8 for everyone else
		FreeRespray = true,
		Badge = "VIP",
	}),
	DuffelPlusTier = 2,
	ReceiptHistory = 100, -- receipts kept per profile for idempotency
})
