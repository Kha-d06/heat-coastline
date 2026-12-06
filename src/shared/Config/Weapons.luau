--!strict
--[[
	Weapon + combat tuning. Hitscan weapons are validated server-side with lag-compensated
	rewind; damage/fire rates live only here. Prices are clean Cash at the Black Market
	(criminals) — police draw the Armory loadout for free.
]]

export type Slot = "Primary" | "Sidearm" | "Utility"
export type Kind = "Gun" | "Taser"
export type Team = "Any" | "Police" | "Criminal"

export type WeaponDefinition = {
	Id: string,
	DisplayName: string,
	Slot: Slot,
	Kind: Kind,
	Team: Team,
	Damage: number,
	HeadshotMultiplier: number,
	VehicleDamage: number,
	FireRate: number, -- shots per second
	Automatic: boolean,
	Range: number,
	Magazine: number,
	ReloadSeconds: number,
	Spread: number, -- degrees, client-applied cosmetic + server tolerance
	Pellets: number,
	Price: number,
	RankRequired: number,
}

local function weapon(definition: WeaponDefinition): WeaponDefinition
	return definition
end

local Definitions: { [string]: WeaponDefinition } = {
	Pistol = weapon({
		Id = "Pistol",
		DisplayName = "P9 Pistol",
		Slot = "Sidearm",
		Kind = "Gun",
		Team = "Any",
		Damage = 18,
		HeadshotMultiplier = 1.6,
		VehicleDamage = 4,
		FireRate = 4,
		Automatic = false,
		Range = 220,
		Magazine = 12,
		ReloadSeconds = 1.4,
		Spread = 1.2,
		Pellets = 1,
		Price = 0,
		RankRequired = 0,
	}),
	Revolver = weapon({
		Id = "Revolver",
		DisplayName = "Marlin .44",
		Slot = "Sidearm",
		Kind = "Gun",
		Team = "Criminal",
		Damage = 38,
		HeadshotMultiplier = 1.5,
		VehicleDamage = 8,
		FireRate = 1.6,
		Automatic = false,
		Range = 260,
		Magazine = 6,
		ReloadSeconds = 2.2,
		Spread = 0.8,
		Pellets = 1,
		Price = 7500,
		RankRequired = 3,
	}),
	SMG = weapon({
		Id = "SMG",
		DisplayName = "Vortex SMG",
		Slot = "Primary",
		Kind = "Gun",
		Team = "Any",
		Damage = 11,
		HeadshotMultiplier = 1.4,
		VehicleDamage = 3,
		FireRate = 11,
		Automatic = true,
		Range = 170,
		Magazine = 30,
		ReloadSeconds = 1.8,
		Spread = 2.6,
		Pellets = 1,
		Price = 12000,
		RankRequired = 2,
	}),
	Shotgun = weapon({
		Id = "Shotgun",
		DisplayName = "Breaker 12",
		Slot = "Primary",
		Kind = "Gun",
		Team = "Any",
		Damage = 9, -- per pellet
		HeadshotMultiplier = 1.2,
		VehicleDamage = 2,
		FireRate = 1.1,
		Automatic = false,
		Range = 70,
		Magazine = 6,
		ReloadSeconds = 2.6,
		Spread = 6,
		Pellets = 8,
		Price = 15000,
		RankRequired = 4,
	}),
	Rifle = weapon({
		Id = "Rifle",
		DisplayName = "Coastline AR",
		Slot = "Primary",
		Kind = "Gun",
		Team = "Any",
		Damage = 20,
		HeadshotMultiplier = 1.5,
		VehicleDamage = 6,
		FireRate = 7,
		Automatic = true,
		Range = 380,
		Magazine = 30,
		ReloadSeconds = 2.1,
		Spread = 1.4,
		Pellets = 1,
		Price = 32000,
		RankRequired = 6,
	}),
	Taser = weapon({
		Id = "Taser",
		DisplayName = "Stun Gun",
		Slot = "Utility",
		Kind = "Taser",
		Team = "Police",
		Damage = 0,
		HeadshotMultiplier = 1,
		VehicleDamage = 0,
		FireRate = 0.5,
		Automatic = false,
		Range = 45,
		Magazine = 1,
		ReloadSeconds = 2,
		Spread = 0.5,
		Pellets = 1,
		Price = 0,
		RankRequired = 0,
	}),
}

local Combat = table.freeze({
	MaxHealth = 100,
	-- Wanted criminals hit to 0 by police go Downed (cuffable) instead of dying.
	DownedSeconds = 15,
	DownedRecoverHealth = 25,
	TasedSeconds = 3.5,
	CuffHoldSeconds = 1.2,
	CuffRange = 9,
	-- Lag compensation.
	MaxRewindSeconds = 0.4,
	OriginTolerance = 12, -- studs between claimed muzzle origin and rewound shooter head
	HitboxRadius = 2.6,
	HeadHeight = 1.5, -- studs above root considered a headshot
	FireRateTolerance = 0.85, -- allow 15% faster than nominal (jitter)
	-- Kill/arrest economy anti-farm: the same pair yields no reward within this window.
	PairCooldownSeconds = 300,
	-- Deployables (police).
	SpikeStripMax = 2,
	RoadblockMax = 2,
	DeployableLifetime = 90,
	DeployCooldown = 4,
	SpikedSpeedMultiplier = 0.45,
	-- Safe-zone protection on spawn.
	SpawnProtectionSeconds = 6,
	-- Police armory loadout (free).
	PoliceLoadout = table.freeze({ Primary = "SMG", Sidearm = "Pistol", Utility = "Taser" }),
})

return table.freeze({
	Definitions = table.freeze(Definitions),
	Combat = Combat,
})
