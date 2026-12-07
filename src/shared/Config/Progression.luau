--!strict
--[[
	Long-term progression (ProgressionService):
	  Businesses — buy fronts that earn clean cash per hour (stored until collected, capped);
	               upgrades raise income and the daily launder cap.
	  Garage     — extra garage slots for clean cash.
	  Challenges — 3 daily + 3 weekly drawn deterministically from pools; counted from
	               lifetime stat increments (data.Stats) between resets.
	  Achievements — lifetime stat goals; some unlock nametag titles or rare cars.
	  Car meets  — players at a meetup vote for the best ride each round.
	Stat keys are the strings in `Stats` below; services call ProgressionService.Track.
]]

local Data = require(script.Parent.Parent.Types.Data)

export type StatId =
	"HeistsEscaped"
	| "LootSold"
	| "Arrests"
	| "RacesWon"
	| "JobsDone"
	| "AtmsRobbed"
	| "Pits"
	| "MeetWins"
	| "EscortsDelivered"
	| "CarWashes"

export type Reward = { Cash: number?, Rep: number?, Track: ("Criminal" | "Police" | "Driver")?, Vehicle: string? }

export type Challenge = { Id: string, Text: string, Stat: StatId, Goal: number, Reward: Reward }

export type Achievement = {
	Id: string,
	DisplayName: string,
	Caption: string,
	Stat: StatId,
	Goal: number,
	Title: string?, -- unlocks this nametag title
	Reward: Reward?,
}

export type Business = {
	Id: string,
	DisplayName: string,
	Caption: string,
	Price: number,
	RankRequired: number, -- Criminal rank
	IncomePerHour: { number }, -- by level (1-based)
	UpgradePrices: { number }, -- price to reach level index+1
	MaxStoredHours: number,
	LaunderCapBonus: { number }, -- added to the daily launder cap, by level
}

local Businesses: { [string]: Business } = {
	Laundromat = {
		Id = "Laundromat",
		DisplayName = "Spin Cycle Laundromat",
		Caption = "Front business — raises your daily launder cap",
		Price = 40000,
		RankRequired = 2,
		IncomePerHour = { 1200, 2000, 3200 },
		UpgradePrices = { 30000, 70000 },
		MaxStoredHours = 8,
		LaunderCapBonus = { 15000, 30000, 50000 },
	},
	AutoShop = {
		Id = "AutoShop",
		DisplayName = "Coastline Auto Body",
		Caption = "Steady income from repairs",
		Price = 90000,
		RankRequired = 4,
		IncomePerHour = { 3000, 4800, 7000 },
		UpgradePrices = { 60000, 120000 },
		MaxStoredHours = 8,
		LaunderCapBonus = { 0, 0, 10000 },
	},
	Nightclub = {
		Id = "Nightclub",
		DisplayName = "Neon Tide Nightclub",
		Caption = "Big earner, big upkeep-free payouts",
		Price = 220000,
		RankRequired = 7,
		IncomePerHour = { 7500, 11000, 16000 },
		UpgradePrices = { 150000, 300000 },
		MaxStoredHours = 6,
		LaunderCapBonus = { 10000, 20000, 40000 },
	},
}

local Daily: { Challenge } = {
	{ Id = "D_Heist2", Text = "Escape from 2 heists", Stat = "HeistsEscaped", Goal = 2, Reward = { Cash = 4000, Rep = 120, Track = "Criminal" } },
	{ Id = "D_Fence", Text = "Fence $15,000 of loot", Stat = "LootSold", Goal = 15000, Reward = { Cash = 3000, Rep = 80, Track = "Criminal" } },
	{ Id = "D_Atm", Text = "Rob 3 ATMs", Stat = "AtmsRobbed", Goal = 3, Reward = { Cash = 2500, Rep = 60, Track = "Criminal" } },
	{ Id = "D_Arrest3", Text = "Arrest 3 suspects", Stat = "Arrests", Goal = 3, Reward = { Cash = 4000, Rep = 120, Track = "Police" } },
	{ Id = "D_Pit", Text = "Land 2 PIT maneuvers", Stat = "Pits", Goal = 2, Reward = { Cash = 2500, Rep = 80, Track = "Police" } },
	{ Id = "D_Race", Text = "Win a race", Stat = "RacesWon", Goal = 1, Reward = { Cash = 3000, Rep = 100, Track = "Driver" } },
	{ Id = "D_Jobs", Text = "Finish 3 jobs", Stat = "JobsDone", Goal = 3, Reward = { Cash = 3000, Rep = 80, Track = "Driver" } },
	{ Id = "D_Wash", Text = "Lose a vehicle profile at a car wash", Stat = "CarWashes", Goal = 1, Reward = { Cash = 1500, Rep = 40, Track = "Criminal" } },
}

local Weekly: { Challenge } = {
	{ Id = "W_Heist10", Text = "Escape from 10 heists", Stat = "HeistsEscaped", Goal = 10, Reward = { Cash = 20000, Rep = 600, Track = "Criminal" } },
	{ Id = "W_Fence", Text = "Fence $150,000 of loot", Stat = "LootSold", Goal = 150000, Reward = { Cash = 25000, Rep = 500, Track = "Criminal" } },
	{ Id = "W_Arrest15", Text = "Arrest 15 suspects", Stat = "Arrests", Goal = 15, Reward = { Cash = 20000, Rep = 600, Track = "Police" } },
	{ Id = "W_Escort", Text = "Deliver 3 VIP motorcades", Stat = "EscortsDelivered", Goal = 3, Reward = { Cash = 15000, Rep = 400, Track = "Police" } },
	{ Id = "W_Race5", Text = "Win 5 races", Stat = "RacesWon", Goal = 5, Reward = { Cash = 20000, Rep = 500, Track = "Driver" } },
	{ Id = "W_Meet", Text = "Win a car meet vote", Stat = "MeetWins", Goal = 1, Reward = { Vehicle = "Stingray", Rep = 300, Track = "Driver" } },
}

local Achievements: { Achievement } = {
	{ Id = "FirstScore", DisplayName = "First Score", Caption = "Escape a heist", Stat = "HeistsEscaped", Goal = 1, Title = "Rookie Crook" },
	{ Id = "Mastermind", DisplayName = "Mastermind", Caption = "Escape 50 heists", Stat = "HeistsEscaped", Goal = 50, Title = "Mastermind", Reward = { Vehicle = "Halcyon" } },
	{ Id = "Fence100k", DisplayName = "Moving Product", Caption = "Fence $100,000 in total", Stat = "LootSold", Goal = 100000, Title = "Fixer" },
	{ Id = "FirstCollar", DisplayName = "First Collar", Caption = "Make an arrest", Stat = "Arrests", Goal = 1, Title = "Cadet" },
	{ Id = "Lawbringer", DisplayName = "Lawbringer", Caption = "Make 100 arrests", Stat = "Arrests", Goal = 100, Title = "Lawbringer", Reward = { Cash = 50000 } },
	{ Id = "PitMaster", DisplayName = "PIT Master", Caption = "Land 25 PIT maneuvers", Stat = "Pits", Goal = 25, Title = "Pursuit Ace" },
	{ Id = "Podium", DisplayName = "Podium", Caption = "Win a race", Stat = "RacesWon", Goal = 1, Title = "Racer" },
	{ Id = "StreetKing", DisplayName = "Street King", Caption = "Win 25 races", Stat = "RacesWon", Goal = 25, Title = "Street King", Reward = { Vehicle = "Stingray" } },
	{ Id = "Workhorse", DisplayName = "Workhorse", Caption = "Finish 50 jobs", Stat = "JobsDone", Goal = 50, Title = "Workhorse" },
	{ Id = "ShowStopper", DisplayName = "Show Stopper", Caption = "Win 5 car meet votes", Stat = "MeetWins", Goal = 5, Title = "Show Stopper" },
}

-- Extra daily launder cap from owned fronts (data.Businesses).
local function launderCapBonus(owned: { [string]: Data.BusinessRecord }): number
	local bonus = 0
	for id, record in owned do
		local business = Businesses[id]
		if business then
			bonus += business.LaunderCapBonus[math.clamp(record.Level, 1, #business.LaunderCapBonus)] or 0
		end
	end
	return bonus
end

return table.freeze({
	LaunderCapBonus = launderCapBonus,
	Businesses = Businesses,
	Garage = table.freeze({
		BaseSlots = 4,
		MaxSlots = 12,
		SlotBasePrice = 15000, -- slot n (beyond base) costs SlotBasePrice * (n - BaseSlots)
	}),
	Daily = Daily,
	Weekly = Weekly,
	DailyCount = 3,
	WeeklyCount = 3,
	Achievements = Achievements,
	Meet = table.freeze({
		RoundSeconds = 600,
		MinVoters = 2,
		WinnerCash = 3000,
		WinnerRep = 150,
	}),
})
