--!strict
-- Onboarding tracks (Phase 17). Each step's `Kind` is checked by TutorialService.

export type StepKind =
	"OpenPhone"
	| "Summon"
	| "Reach" -- get within Radius of the nearest instance tagged `Tag` (optional HeistId filter)
	| "BagLoot"
	| "Escape"
	| "LoseHeat"
	| "Sell"
	| "Arrest"
	| "Equip"

export type Step = {
	Kind: StepKind,
	Title: string,
	Text: string,
	Tag: string?,
	HeistId: string?,
	Radius: number?,
}

local Criminal: { Step } = {
	{ Kind = "OpenPhone", Title = "Your phone", Text = "Press M (Select / Phone button) to open your phone. Every app lives here." },
	{ Kind = "Summon", Title = "Get a ride", Text = "Phone → Garage → summon your car. It spawns on the nearest road." },
	{ Kind = "Reach", Title = "Case the gas station", Text = "Drive to Sundrop Fuel in Downtown. Follow the GPS line on your minimap.", Tag = "RobberyTarget", HeistId = "GasStation", Radius = 45 },
	{ Kind = "BagLoot", Title = "Hit the registers", Text = "Hold E on a register to bag the cash. Witnesses and cameras will report you!" },
	{ Kind = "Escape", Title = "Get away", Text = "Leave the area with the loot in your duffel. Driving is faster than running." },
	{ Kind = "LoseHeat", Title = "Lose the heat", Text = "Stay out of sight until your stars cool down. Respray your car or change outfit unseen to break your profile." },
	{ Kind = "Sell", Title = "Fence the goods", Text = "Sell your loot at a fence (Docks or Saltmarsh). You'll get dirty cash — launder it in the Bank app.", Tag = "Fence", Radius = 0 },
}

local Police: { Step } = {
	{ Kind = "OpenPhone", Title = "Your phone", Text = "Press M (Select / Phone button) to open your phone. Dispatch, GPS and your garage are here." },
	{ Kind = "Reach", Title = "Gear up", Text = "Visit the Armory at the police station to pick your loadout.", Tag = "Armory", Radius = 14 },
	{ Kind = "Equip", Title = "Draw your taser", Text = "Press 1/2/3 to equip a weapon. The taser stops a suspect so you can cuff them." },
	{ Kind = "Summon", Title = "Patrol car", Text = "Phone → Garage → summon a cruiser. Q toggles the siren." },
	{ Kind = "Reach", Title = "Watch the highway", Text = "Drive to a speed trap on the Coastal Highway. Speeders get flagged to you.", Tag = "SpeedTrap", Radius = 60 },
	{ Kind = "Arrest", Title = "Make an arrest", Text = "Accept a dispatch with P, chase the suspect, taser or down them, then hold E to cuff." },
}

return table.freeze({
	Tracks = table.freeze({ Criminal = Criminal, Police = Police }),
	Reward = table.freeze({ Cash = 2500, Rep = 100 }),
})
