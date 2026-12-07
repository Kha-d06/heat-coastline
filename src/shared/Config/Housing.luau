--!strict
--[[
	Apartments, furniture and the showroom (Phase 28).
	Apartment interiors are built on demand far from the map (InteriorOrigin + slot * spacing)
	and torn down when empty; furniture positions are stored relative to the room centre.
]]

export type ApartmentDefinition = {
	Id: string,
	DisplayName: string,
	Price: number,
	Size: Vector3, -- interior room size (X, height, Z)
	Slots: number, -- furniture capacity
	Theme: Color3, -- accent neon
	View: string, -- window backdrop label
	Entrance: Vector3, -- street door (StudioBootstrap places the ApartmentEntrance here)
}

export type FurnitureDefinition = {
	Id: string,
	DisplayName: string,
	Price: number,
	Size: Vector3,
	Color: Color3,
	Material: Enum.Material,
	Glow: boolean?, -- adds a point light
}

local rgb = Color3.fromRGB

local Apartments: { [string]: ApartmentDefinition } = {
	CanalStudio = {
		Id = "CanalStudio",
		DisplayName = "Canal Street Studio",
		Price = 30000,
		Size = Vector3.new(40, 14, 30),
		Slots = 12,
		Theme = rgb(60, 230, 255),
		View = "Canal-side neon",
		Entrance = Vector3.new(-536, 2, -600),
	},
	MidtownLoft = {
		Id = "MidtownLoft",
		DisplayName = "Midtown Loft",
		Price = 85000,
		Size = Vector3.new(60, 18, 44),
		Slots = 24,
		Theme = rgb(255, 60, 180),
		View = "Downtown skyline",
		Entrance = Vector3.new(-81, 2, -375),
	},
	SkylinePenthouse = {
		Id = "SkylinePenthouse",
		DisplayName = "Skyline Penthouse",
		Price = 200000,
		Size = Vector3.new(90, 22, 64),
		Slots = 40,
		Theme = rgb(255, 190, 70),
		View = "The whole coast",
		Entrance = Vector3.new(-326, 2, 125),
	},
}

local Furniture: { [string]: FurnitureDefinition } = {
	Sofa = { Id = "Sofa", DisplayName = "Velvet sofa", Price = 1200, Size = Vector3.new(8, 3, 3.5), Color = rgb(120, 40, 90), Material = Enum.Material.Fabric },
	Armchair = { Id = "Armchair", DisplayName = "Armchair", Price = 600, Size = Vector3.new(3.5, 3, 3.5), Color = rgb(70, 50, 120), Material = Enum.Material.Fabric },
	Bed = { Id = "Bed", DisplayName = "King bed", Price = 2000, Size = Vector3.new(7, 2.5, 9), Color = rgb(230, 230, 240), Material = Enum.Material.Fabric },
	CoffeeTable = { Id = "CoffeeTable", DisplayName = "Glass coffee table", Price = 500, Size = Vector3.new(5, 1.5, 3), Color = rgb(170, 220, 240), Material = Enum.Material.Glass },
	DiningTable = { Id = "DiningTable", DisplayName = "Dining table", Price = 900, Size = Vector3.new(8, 3, 4), Color = rgb(110, 75, 45), Material = Enum.Material.Wood },
	TV = { Id = "TV", DisplayName = "Wall screen", Price = 1500, Size = Vector3.new(8, 4.5, 0.5), Color = rgb(20, 24, 40), Material = Enum.Material.Glass, Glow = true },
	Rug = { Id = "Rug", DisplayName = "Neon rug", Price = 400, Size = Vector3.new(10, 0.2, 7), Color = rgb(60, 230, 255), Material = Enum.Material.Neon },
	Plant = { Id = "Plant", DisplayName = "Palm plant", Price = 250, Size = Vector3.new(2, 6, 2), Color = rgb(50, 140, 70), Material = Enum.Material.Grass },
	Lamp = { Id = "Lamp", DisplayName = "Floor lamp", Price = 300, Size = Vector3.new(1.5, 7, 1.5), Color = rgb(255, 200, 120), Material = Enum.Material.Neon, Glow = true },
	Shelf = { Id = "Shelf", DisplayName = "Bookshelf", Price = 700, Size = Vector3.new(6, 8, 1.5), Color = rgb(90, 60, 40), Material = Enum.Material.Wood },
	Arcade = { Id = "Arcade", DisplayName = "Retro arcade cabinet", Price = 3500, Size = Vector3.new(3, 6.5, 3), Color = rgb(255, 60, 180), Material = Enum.Material.Neon, Glow = true },
	TrophyCase = { Id = "TrophyCase", DisplayName = "Trophy case", Price = 2500, Size = Vector3.new(6, 7, 2), Color = rgb(230, 182, 60), Material = Enum.Material.Glass, Glow = true },
	NeonSign = { Id = "NeonSign", DisplayName = "Neon wall sign", Price = 1800, Size = Vector3.new(8, 3, 0.4), Color = rgb(150, 80, 255), Material = Enum.Material.Neon, Glow = true },
	Bar = { Id = "Bar", DisplayName = "Home bar counter", Price = 4000, Size = Vector3.new(10, 4, 3), Color = rgb(40, 30, 30), Material = Enum.Material.Marble },
}

return table.freeze({
	Apartments = table.freeze(Apartments),
	Furniture = table.freeze(Furniture),
	InteriorOrigin = Vector3.new(-6000, 600, -6000),
	InteriorSpacing = 160,
	RemoveRefund = 0.5,
	EnterRange = 14,
	-- Featured cars on the Solara Motors pedestals rotate this often.
	ShowroomRotateSeconds = 600,
})
