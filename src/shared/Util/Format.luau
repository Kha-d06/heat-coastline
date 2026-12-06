--!strict
local Format = {}

function Format.Money(amount: number): string
	local negative = amount < 0
	local whole = tostring(math.floor(math.abs(amount)))
	local formatted = whole:reverse():gsub("(%d%d%d)", "%1,"):reverse()
	if formatted:sub(1, 1) == "," then
		formatted = formatted:sub(2)
	end
	return (if negative then "-$" else "$") .. formatted
end

function Format.Duration(seconds: number): string
	local total = math.max(0, math.floor(seconds))
	return string.format("%d:%02d", total // 60, total % 60)
end

function Format.RaceTime(milliseconds: number): string
	local ms = math.max(0, math.floor(milliseconds))
	return string.format("%d:%02d.%03d", ms // 60000, (ms // 1000) % 60, ms % 1000)
end

function Format.ClockTime(hours: number): string
	local h = math.floor(hours) % 24
	local m = math.floor((hours % 1) * 60)
	return string.format("%02d:%02d", h, m)
end

-- Roblox: 1 stud ≈ 0.28 m. studs/s -> mph.
function Format.StudsToMph(studsPerSecond: number): number
	return studsPerSecond * 0.28 * 2.23694
end

return Format
