--!strict
-- Reads the active live event's reward multipliers (published by EventService as
-- ReplicatedStorage attributes `EventMult_<Key>`). Safe on client and server.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local LiveEvent = {}

function LiveEvent.Multiplier(key: string): number
	local value = ReplicatedStorage:GetAttribute(`EventMult_{key}`)
	return if type(value) == "number" and value > 0 then value else 1
end

function LiveEvent.Active(): string?
	local id = ReplicatedStorage:GetAttribute("LiveEvent")
	return if type(id) == "string" and id ~= "" then id else nil
end

return LiveEvent
