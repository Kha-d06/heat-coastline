--!strict
-- Crews / syndicates, turf and seasons.

-- Crew levels (Phase 29): XP needed to reach level N is Levels[N].
local Levels = { 0, 2000, 6000, 15000, 30000, 60000, 100000, 160000, 250000, 400000 }

local function levelFor(xp: number): number
	local level = 1
	for index, needed in Levels do
		if xp >= needed then
			level = index
		end
	end
	return level
end

local function nextLevelXp(xp: number): number
	local level = levelFor(xp)
	return Levels[level + 1] or Levels[#Levels]
end

return table.freeze({
	Levels = table.freeze(Levels),
	LevelFor = levelFor,
	NextLevelXp = nextLevelXp,
	XpPerRep = 0.25,
	XpFlushSeconds = 60,
	HqLevel = 2, -- crew HQ vault unlocks
	VaultCap = function(level: number): number
		return 50000 * level
	end,
	CreateCost = 25000,
	CreateMinRank = 3, -- highest of criminal / police / driver rank
	MaxMembers = 12,
	SyndicateMembers = 6, -- crews this large that hold turf are "Syndicates"
	NameLength = NumberRange.new(3, 24),
	TagLength = NumberRange.new(2, 5),
	InviteTimeoutSeconds = 60,
	RefreshSeconds = 120,

	-- Turf points per activity in a district.
	TurfPoints = table.freeze({
		HeistEscape = 1, -- × heist Rep
		RaceWin = 25,
		JobDelivered = 5,
		ConvoyMinute = 1,
	}),
	TurfFenceBonus = 0.05, -- fence rate bonus for members inside their crew's turf
	TurfFlushSeconds = 60,

	-- Seasons: fixed-length windows counted from SeasonEpoch (UTC seconds).
	SeasonEpoch = 1767225600, -- 2026-01-01
	SeasonLengthDays = 28,
	BoardSize = 10,

	-- Crew wars (CrewWarService): leaders/officers declare on another crew in the server.
	War = table.freeze({
		DurationSeconds = 900,
		MinOnline = 2, -- online members each side needs
		PairCooldownSeconds = 3600,
		TurfPointsPerKill = 5,
		WinnerCashEach = 5000,
		WinnerTurfPoints = 40, -- split across the winners' current districts
		WinnerRep = 200,
	}),
})
