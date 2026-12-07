--!strict
--[[
	Heist prep missions (PrepService). Big heists have a planning board of optional preps;
	each finished prep gives the next run of that finale a bonus. Preps are per player and
	are spent when that player leads (starts) the finale.
	Kinds:
	  Deliver — steal a car of an allowed class and drive it to a safehouse
	  Scout   — stay near the target site for `Seconds`
	  Pickup  — grab a package spawned somewhere on the road network (small heat)
	Bonuses: Escape (escape radius ×), Time (+seconds), Loot (loot ×), Keycard (grants a
	Keycard tool on completion).
]]

export type PrepKind = "Deliver" | "Scout" | "Pickup"
export type BonusKind = "Escape" | "Time" | "Loot" | "Keycard"

export type PrepDefinition = {
	Id: string,
	DisplayName: string,
	Objective: string,
	Kind: PrepKind,
	Bonus: BonusKind,
	Amount: number,
	Seconds: number?,
	Classes: { string }?,
}

local Preps: { [string]: PrepDefinition } = {
	GetawayCar = {
		Id = "GetawayCar",
		DisplayName = "Getaway car",
		Objective = "Steal a fast car (not your own) and drop it at a safehouse",
		Kind = "Deliver",
		Bonus = "Escape",
		Amount = 0.85,
		Classes = { "Sports", "Super", "Muscle" },
	},
	Scout = {
		Id = "Scout",
		DisplayName = "Case the target",
		Objective = "Hang around the target unnoticed",
		Kind = "Scout",
		Bonus = "Time",
		Amount = 90,
		Seconds = 15,
	},
	Keycard = {
		Id = "Keycard",
		DisplayName = "Lift a keycard",
		Objective = "Grab the courier's dropped keycard",
		Kind = "Pickup",
		Bonus = "Keycard",
		Amount = 1,
	},
	Uniforms = {
		Id = "Uniforms",
		DisplayName = "Worker uniforms",
		Objective = "Collect the uniforms package",
		Kind = "Pickup",
		Bonus = "Loot",
		Amount = 1.1,
	},
	Thermite = {
		Id = "Thermite",
		DisplayName = "Thermite charges",
		Objective = "Pick up the thermite from the supplier's drop",
		Kind = "Pickup",
		Bonus = "Time",
		Amount = 60,
	},
}

return table.freeze({
	Preps = Preps,
	-- Finale heist id -> available preps (board order).
	Boards = table.freeze({
		Bank = { "Scout", "Keycard", "GetawayCar" },
		Casino = { "Scout", "Uniforms", "Thermite", "GetawayCar" },
		CargoShip = { "Scout", "Uniforms", "GetawayCar" },
		ArtGallery = { "Scout", "Uniforms", "GetawayCar" },
		Yacht = { "Scout", "Keycard", "Thermite" },
		FreightTrain = { "Scout", "Thermite", "GetawayCar" },
	}),
	PickupMinDistance = 300,
	PickupMaxDistance = 900,
	DeliverRadius = 30,
	ScoutRadius = 70,
	TimeoutSeconds = 600,
})
