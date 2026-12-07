--!strict
-- Vehicle wraps (cosmetic only — no stat changes). Owned wraps live in
-- PlayerData.Cosmetics.Wraps; applying one at a Mod Shop is free.

export type WrapSource = "Store" | "Event" | "Infamy" | "Rank" | "Pass"

export type WrapDefinition = {
	Id: string,
	DisplayName: string,
	Material: Enum.Material,
	Accent: Color3, -- underglow / trim tint
	Source: WrapSource,
	Caption: string,
}

local Wraps: { [string]: WrapDefinition } = {
	NeonPulse = {
		Id = "NeonPulse",
		DisplayName = "Neon Pulse",
		Material = Enum.Material.Neon,
		Accent = Color3.fromRGB(255, 60, 200),
		Source = "Event",
		Caption = "Neon Cruise Night event reward",
	},
	StormChrome = {
		Id = "StormChrome",
		DisplayName = "Storm Chrome",
		Material = Enum.Material.Foil,
		Accent = Color3.fromRGB(120, 170, 255),
		Source = "Event",
		Caption = "Coastal Storm event reward",
	},
	Carbon = {
		Id = "Carbon",
		DisplayName = "Carbon Weave",
		Material = Enum.Material.DiamondPlate,
		Accent = Color3.fromRGB(60, 60, 70),
		Source = "Store",
		Caption = "Street Pack",
	},
	SunsetGlass = {
		Id = "SunsetGlass",
		DisplayName = "Sunset Glass",
		Material = Enum.Material.Glass,
		Accent = Color3.fromRGB(255, 140, 60),
		Source = "Store",
		Caption = "Street Pack",
	},
	GildedTide = {
		Id = "GildedTide",
		DisplayName = "Gilded Tide",
		Material = Enum.Material.Metal,
		Accent = Color3.fromRGB(240, 200, 90),
		Source = "Store",
		Caption = "High Roller Pack",
	},
	Infamous = {
		Id = "Infamous",
		DisplayName = "Infamous",
		Material = Enum.Material.Granite,
		Accent = Color3.fromRGB(200, 20, 40),
		Source = "Infamy",
		Caption = "Reach Infamy 1",
	},
	-- Coastline Pass rewards (Phase 29).
	TideRunner = {
		Id = "TideRunner",
		DisplayName = "Tide Runner",
		Material = Enum.Material.Foil,
		Accent = Color3.fromRGB(40, 200, 255),
		Source = "Pass",
		Caption = "Coastline Pass tier 15 (free)",
	},
	AuroraFoil = {
		Id = "AuroraFoil",
		DisplayName = "Aurora Foil",
		Material = Enum.Material.Foil,
		Accent = Color3.fromRGB(150, 80, 255),
		Source = "Pass",
		Caption = "Coastline Pass tier 10 (premium)",
	},
	PrismNeon = {
		Id = "PrismNeon",
		DisplayName = "Prism Neon",
		Material = Enum.Material.Glass,
		Accent = Color3.fromRGB(255, 60, 180),
		Source = "Pass",
		Caption = "Coastline Pass tier 20 (premium)",
	},
	Solstice = {
		Id = "Solstice",
		DisplayName = "Solstice Gold",
		Material = Enum.Material.Metal,
		Accent = Color3.fromRGB(255, 190, 70),
		Source = "Pass",
		Caption = "Coastline Pass tier 30 (premium)",
	},
}

return table.freeze({
	Wraps = Wraps,
})
