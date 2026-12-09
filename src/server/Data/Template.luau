--!strict
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Data = require(ReplicatedStorage.Shared.Types.Data)
local Economy = require(ReplicatedStorage.Shared.Config.Economy)

local CURRENT_SCHEMA = 3

local Template: Data.PlayerData = {
	SchemaVersion = CURRENT_SCHEMA,
	Cash = Economy.StartingCash,
	DirtyCash = 0,
	Rep = { Criminal = 0, Police = 0, Driver = 0 },
	Infamy = 0,
	Vehicles = {
		V1 = {
			Model = "Compact",
			Color = "Pearl",
			Wrap = "",
			Plate = "SOLARA",
			Mods = { Engine = 0, Brakes = 0, Handling = 0, Nitro = 0, Armor = 0 },
			Health = 100,
			Fuel = 100,
		},
	},
	NextVehicleUid = 2,
	Weapons = { Owned = { Pistol = true }, Primary = "", Sidearm = "Pistol", Utility = "" },
	Tools = {},
	DuffelTier = 1,
	Properties = {},
	HomeProperty = "",
	Outfit = 1,
	Cosmetics = { Wraps = {}, Badges = {}, Badge = "" },
	Crew = "",
	RaceBest = {},
	JobCooldowns = {},
	Laundered = { Day = 0, Amount = 0 },
	Receipts = {},
	Entitlements = {},
	Tutorial = { Track = "", Step = 0, Completed = false, Skipped = false },
	Challenges = { DailyKey = 0, WeeklyKey = 0, Progress = {}, Claimed = {} },
	Achievements = {},
	Title = "",
	Businesses = {},
	GarageSlots = 4,
	PrivateServer = {},
	Stats = {},
	Preps = {},
	ActivityBests = {},
	Furniture = {},
	HomeOpen = false,
	Pass = { Season = 0, Xp = 0, Claimed = {} },
	MentorUserId = 0,
	MentorGraduates = 0,
	Fines = { Items = {}, Points = 0, PointsAt = 0, SuspendedUntil = 0, NextId = 1, Paid = 0 },
	Ledger = {},
	Settings = {},
}

return {
	CurrentSchema = CURRENT_SCHEMA,
	Template = Template,
}
