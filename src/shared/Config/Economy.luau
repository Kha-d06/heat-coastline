--!strict
-- Money, ranks and laundering rules. All values are tuning placeholders.

export type RepTrack = "Criminal" | "Police" | "Driver"

local Economy = {
	StartingCash = 2500,
	LedgerSize = 50,

	-- Rep needed to reach each rank (index = rank). Rank 0 = 0 rep.
	RankThresholds = { 100, 300, 650, 1200, 2000, 3200, 4800, 7000, 10000, 14000, 19000, 25000 },
	-- Prestige (Infamy): requires max criminal rank; resets Criminal rep, keeps money/assets.
	MaxInfamy = 10,

	-- Fence: dirty cash -> clean cash.
	FenceRate = 0.8, -- 20% fee
	FenceRateCrewBonus = 0.05, -- per crewmate present (max 3)
	DailyLaunderCap = 250000,
	-- Remote laundering through the phone Bank app: worse rate, blocked while wanted.
	PhoneLaunderRate = 0.65,

	-- Player-to-player bank transfers (clean cash only).
	TransferMax = 50000,
	TransferCooldownSeconds = 30,
	TransferMinRank = 2,

	-- Arrest consequences.
	ArrestDirtyCashLoss = 0.35,
	-- Death (not arrest) drops a smaller share.
	DeathDirtyCashLoss = 0.15,
	-- Money anomaly logging (EconomyService): earnings (clean + dirty sources, excluding
	-- laundering conversions and Robux products) above this within the window are logged.
	AnomalyWindowSeconds = 600,
	AnomalyThreshold = 400000,
	AnomalySingleGrant = 150000,
}

function Economy.RankForRep(rep: number): number
	local rank = 0
	for index, threshold in Economy.RankThresholds do
		if rep >= threshold then
			rank = index
		else
			break
		end
	end
	return rank
end

return table.freeze(Economy)
