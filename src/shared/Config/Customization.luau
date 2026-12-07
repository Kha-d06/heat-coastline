--!strict
--[[
	Visual customization for owned cars (Phase 26): body kits, rims, underglow, liveries
	and horns. Each slot holds one option; installing costs the listed price once per
	install. Horns re-pitch the shared horn sound (no new audio assets).
]]

export type Slot = "BodyKit" | "Rims" | "Underglow" | "Livery" | "Horn"

export type Option = {
	Id: string,
	DisplayName: string,
	Price: number,
	-- Rims / underglow / livery tint. nil = follow the paint colour.
	Color: Color3?,
	Material: Enum.Material?,
	-- Horn playback speed.
	Pitch: number?,
	-- Horn plays twice in quick succession.
	Double: boolean?,
	-- Minimum Driver rank to install (0 = always).
	Rank: number?,
}

local Slots: { Slot } = { "BodyKit", "Rims", "Underglow", "Livery", "Horn" }

local SlotNames: { [Slot]: string } = {
	BodyKit = "Body kit",
	Rims = "Rims",
	Underglow = "Underglow",
	Livery = "Livery",
	Horn = "Horn",
}

local Options: { [Slot]: { Option } } = {
	BodyKit = {
		{ Id = "Stock", DisplayName = "Stock", Price = 0 },
		{ Id = "Street", DisplayName = "Street (lip + ducktail)", Price = 2500 },
		{ Id = "Track", DisplayName = "Track (splitter + wing + skirts)", Price = 6000, Rank = 3 },
		{ Id = "Rally", DisplayName = "Rally (roof rack + mudflaps)", Price = 4500, Rank = 2 },
	},
	Rims = {
		{ Id = "Stock", DisplayName = "Stock steel", Price = 0 },
		{ Id = "Chrome", DisplayName = "Chrome", Price = 1500, Color = Color3.fromRGB(210, 214, 222), Material = Enum.Material.Metal },
		{ Id = "Carbon", DisplayName = "Carbon", Price = 2200, Color = Color3.fromRGB(28, 28, 32), Material = Enum.Material.Slate },
		{ Id = "Gold", DisplayName = "Gold", Price = 4000, Color = Color3.fromRGB(230, 182, 60), Material = Enum.Material.Metal, Rank = 4 },
		{ Id = "Neon", DisplayName = "Neon ring", Price = 3500, Color = Color3.fromRGB(60, 230, 255), Material = Enum.Material.Neon, Rank = 3 },
	},
	Underglow = {
		{ Id = "Paint", DisplayName = "Match paint", Price = 0 },
		{ Id = "Off", DisplayName = "Off", Price = 0 },
		{ Id = "Cyan", DisplayName = "Cyan", Price = 800, Color = Color3.fromRGB(40, 230, 255) },
		{ Id = "Pink", DisplayName = "Hot pink", Price = 800, Color = Color3.fromRGB(255, 60, 180) },
		{ Id = "Violet", DisplayName = "Violet", Price = 800, Color = Color3.fromRGB(150, 80, 255) },
		{ Id = "Sunset", DisplayName = "Sunset orange", Price = 800, Color = Color3.fromRGB(255, 130, 40) },
		{ Id = "Lime", DisplayName = "Lime", Price = 800, Color = Color3.fromRGB(140, 255, 60) },
	},
	Livery = {
		{ Id = "None", DisplayName = "None", Price = 0 },
		{ Id = "Stripe", DisplayName = "Centre stripe (white)", Price = 1200, Color = Color3.fromRGB(240, 240, 245) },
		{ Id = "TwinStripe", DisplayName = "Twin stripes (black)", Price = 1500, Color = Color3.fromRGB(18, 18, 22) },
		{ Id = "SideSlash", DisplayName = "Side slash (neon pink)", Price = 2000, Color = Color3.fromRGB(255, 60, 180), Material = Enum.Material.Neon },
		{ Id = "RaceNumber", DisplayName = "Race number roundel", Price = 1800, Color = Color3.fromRGB(240, 240, 245), Rank = 2 },
	},
	Horn = {
		{ Id = "Classic", DisplayName = "Classic", Price = 0, Pitch = 1 },
		{ Id = "Deep", DisplayName = "Deep", Price = 600, Pitch = 0.7 },
		{ Id = "Chirp", DisplayName = "Chirp", Price = 600, Pitch = 1.5 },
		{ Id = "Dual", DisplayName = "Dual tone", Price = 900, Pitch = 1.1, Double = true },
		{ Id = "Truck", DisplayName = "Air horn", Price = 1200, Pitch = 0.55, Double = true, Rank = 3 },
	},
}

local Defaults: { [Slot]: string } = {
	BodyKit = "Stock",
	Rims = "Stock",
	Underglow = "Paint",
	Livery = "None",
	Horn = "Classic",
}

local function find(slot: string, id: string): Option?
	local list = (Options :: any)[slot] :: { Option }?
	if not list then
		return nil
	end
	for _, option in list do
		if option.Id == id then
			return option
		end
	end
	return nil
end

return table.freeze({
	Slots = Slots,
	SlotNames = SlotNames,
	Options = Options,
	Defaults = Defaults,
	Find = find,
	-- Only cars (not boats/helis/bikes) take body kits and rims.
	CarOnly = { BodyKit = true, Rims = true } :: { [string]: boolean },
})
