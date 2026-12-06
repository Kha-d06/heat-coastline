--!strict
--[[
	Radio — deterministic, server-time-synced playback shared by every client.
	A station loops its tracks from server time 0; Aux playlists loop from AuxStartedAt.
	Given the same inputs every client computes the same (track, offset).
]]

local Driving = require(script.Parent.Parent.Types.Driving)
local Racing = require(script.Parent.Parent.Config.Racing)

local Radio = {}

-- Flattened library used by Aux playlists (indices are 1-based into this list).
function Radio.Library(): { Driving.RadioTrack }
	local list = {}
	for _, station in Racing.Stations do
		for _, track in station.Tracks do
			table.insert(list, track)
		end
	end
	return list
end

function Radio.FindStation(id: string): Driving.RadioStation?
	for _, station in Racing.Stations do
		if station.Id == id then
			return station
		end
	end
	return nil
end

-- Returns the track and the offset (seconds) to play at server time `now`.
function Radio.Position(tracks: { Driving.RadioTrack }, startedAt: number, now: number): (Driving.RadioTrack?, number)
	local total = 0
	for _, track in tracks do
		total += math.max(1, track.Length)
	end
	if total <= 0 then
		return nil, 0
	end
	local elapsed = (now - startedAt) % total
	for _, track in tracks do
		local length = math.max(1, track.Length)
		if elapsed < length then
			return track, elapsed
		end
		elapsed -= length
	end
	return tracks[1], 0
end

return Radio
