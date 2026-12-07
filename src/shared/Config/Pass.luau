--!strict
--[[
	Coastline Pass (Phase 29): a seasonal track earned from rep on any track. Seasons share
	Config/Crews' window (SeasonEpoch + SeasonLengthDays). The free track pays cash and a
	wrap; the premium track (CoastlinePass game pass) is cosmetic-only: wraps and badges.
]]

local Crews = require(script.Parent.Crews)

export type RewardKind = "Cash" | "Wrap" | "Badge"
export type Reward = { Kind: RewardKind, Amount: number?, Id: string? }
export type Tier = { Free: Reward?, Premium: Reward? }

local TIERS = 30
local XP_PER_TIER = 1500

local function cash(amount: number): Reward
	return { Kind = "Cash", Amount = amount }
end

local function item(kind: RewardKind, id: string): Reward
	return { Kind = kind, Id = id }
end

local Tiers: { Tier } = {}
for tier = 1, TIERS do
	local free: Reward? = cash(400 + tier * 60)
	local premium: Reward? = nil
	if tier == 15 then
		free = item("Wrap", "TideRunner")
	elseif tier == 30 then
		free = cash(10000)
	end
	if tier == 1 then
		premium = item("Badge", "PassHolder")
	elseif tier == 10 then
		premium = item("Wrap", "AuroraFoil")
	elseif tier == 20 then
		premium = item("Wrap", "PrismNeon")
	elseif tier == 25 then
		premium = item("Badge", "Tidecaller")
	elseif tier == 30 then
		premium = item("Wrap", "Solstice")
	end
	Tiers[tier] = { Free = free, Premium = premium }
end

local function season(now: number): number
	return math.floor((now - Crews.SeasonEpoch) / (Crews.SeasonLengthDays * 86400)) + 1
end

local function seasonEnds(now: number): number
	return Crews.SeasonEpoch + season(now) * Crews.SeasonLengthDays * 86400
end

return table.freeze({
	Tiers = table.freeze(Tiers),
	TierCount = TIERS,
	XpPerTier = XP_PER_TIER,
	XpPerRep = 1,
	Season = season,
	SeasonEnds = seasonEnds,
	TierFor = function(xp: number): number
		return math.min(TIERS, math.floor(xp / XP_PER_TIER))
	end,
})
