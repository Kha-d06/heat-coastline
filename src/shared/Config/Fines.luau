--!strict
-- Traffic fines, license points and warrants (Phase 33). Times are real seconds (os.time),
-- so fines and suspensions persist across sessions.

export type Offence = {
	Label: string,
	Fine: number, -- default amount (speed cameras pass their own)
	Points: number,
	Officer: boolean, -- may be written by an officer at a traffic stop
}

local Offences: { [string]: Offence } = {
	RedLight = { Label = "Ran a red light", Fine = 200, Points = 3, Officer = true },
	Speeding = { Label = "Speeding", Fine = 250, Points = 2, Officer = true },
	RecklessDriving = { Label = "Reckless driving", Fine = 450, Points = 4, Officer = true },
	IllegalParking = { Label = "Illegal parking", Fine = 80, Points = 0, Officer = true },
	NoLights = { Label = "Driving without lights", Fine = 60, Points = 1, Officer = true },
	DrivingSuspended = { Label = "Driving while suspended", Fine = 600, Points = 0, Officer = false },
}

-- Order shown to officers on the ticket menu.
local OfficerOrder = { "Speeding", "RedLight", "RecklessDriving", "IllegalParking", "NoLights" }

return table.freeze({
	Enabled = true,
	Offences = table.freeze(Offences),
	OfficerOrder = table.freeze(OfficerOrder),
	MaxItems = 24, -- oldest fines fold into one "Combined fines" record beyond this

	DueSeconds = 20 * 60, -- pay within 20 minutes of real time
	LateFee = 0.25, -- +25% once overdue

	MaxPoints = 12, -- reaching this suspends the license
	SuspensionSeconds = 15 * 60,
	PointDecaySeconds = 30 * 60, -- one point forgiven per 30 minutes

	-- Officer traffic stops.
	Ticket = table.freeze({
		Range = 30, -- officer ↔ driver
		MaxTargetSpeed = 6, -- the car must be pulled over (studs/s)
		Commission = 0.3, -- share of the fine paid to the officer
		Rep = 15, -- police rep per ticket
		TargetCooldown = 180, -- per driver
	}),

	-- Driving while suspended near a patrol.
	SuspendedCheck = table.freeze({ Interval = 3, PoliceRange = 90, Cooldown = 120 }),

	-- Warrants: overdue totals at or above this make a warrant; a patrol in range reports it.
	Warrant = table.freeze({ OverdueTotal = 800, PoliceRange = 120, Cooldown = 300 }),
})
