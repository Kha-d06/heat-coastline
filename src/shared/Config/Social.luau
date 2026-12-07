--!strict
-- Player bounties, rivalries and mentoring (Phase 29).

return table.freeze({
	Bounty = table.freeze({
		Min = 1000,
		Max = 50000,
		DurationSeconds = 900, -- unclaimed bounties refund their placers
		HeadlineAt = 10000,
	}),
	Rival = table.freeze({
		WindowSeconds = 900, -- kills older than this don't count toward a rivalry
		KillsEach = 2, -- each side needs this many kills on the other
		RevengeSeconds = 600,
		RevengeCash = 400,
		RivalKillCash = 600,
		PairCooldownSeconds = 120, -- anti-farm: one payout per pair per window
	}),
	Mentor = table.freeze({
		RookieMaxRep = 3000, -- total rep across tracks to count as a rookie
		VeteranMinRank = 6, -- highest rank on any track to mentor
		GraduateRep = 8000, -- rookie graduates at this total rep
		MaxMentees = 3,
		MentorCashPerRep = 0.5, -- paid to an online mentor when their rookie earns rep
		RookieRepBonus = 0.1, -- extra rep for rookies while their mentor is online
		GraduateMentorCash = 5000,
		GraduateRookieCash = 2500,
		Badge = "Mentor",
	}),
})
