--!strict
--[[
	Minigame rules shared by server (validation) and client (presentation).
	Hack: memorise a digit code shown briefly, then type it.
	Timing: stop a sweeping needle inside the green zone N times.
]]

local Minigame = {}

function Minigame.Code(seed: number, difficulty: number): string
	local rng = Random.new(seed)
	local digits = {}
	for _ = 1, 3 + math.clamp(difficulty, 1, 4) do
		table.insert(digits, tostring(rng:NextInteger(0, 9)))
	end
	return table.concat(digits)
end

export type TimingRules = { Hits: number, ZoneWidth: number, Speed: number }

function Minigame.Timing(difficulty: number): TimingRules
	local d = math.clamp(difficulty, 1, 4)
	return { Hits = 2 + d, ZoneWidth = 0.22 - d * 0.03, Speed = 0.7 + d * 0.25 }
end

function Minigame.TimeLimit(kind: string, difficulty: number): number
	return if kind == "Hack" then 12 + difficulty * 2 else 15 + difficulty * 3
end

return Minigame
