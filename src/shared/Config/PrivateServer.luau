--!strict
--[[
	Private server owner settings (PrivateServerService). Saved in the owner's
	data.PrivateServer and applied whenever they're in one of their private servers.
	Published as ReplicatedStorage attributes `PS_<Key>` (defaults on every server).
]]

export type Setting = { Key: string, Label: string, Options: { number }, OptionLabels: { string }, Default: number }

local Weathers = { "Clear", "Overcast", "Rain", "Storm", "Fog" }

local Settings: { Setting } = {
	{
		Key = "TrafficDensity",
		Label = "Traffic density",
		Options = { 0, 0.5, 1, 1.5 },
		OptionLabels = { "Off", "Light", "Normal", "Heavy" },
		Default = 1,
	},
	{
		Key = "PedestrianDensity",
		Label = "Pedestrians",
		Options = { 0, 0.5, 1, 1.5 },
		OptionLabels = { "Off", "Few", "Normal", "Busy" },
		Default = 1,
	},
	{
		Key = "LiveEvents",
		Label = "Live events",
		Options = { 1, 0 },
		OptionLabels = { "On", "Off" },
		Default = 1,
	},
	{
		Key = "LockWeather",
		Label = "Weather",
		Options = { 0, 1, 2, 3, 4, 5 },
		OptionLabels = { "Dynamic", "Clear", "Overcast", "Rain", "Storm", "Fog" },
		Default = 0,
	},
	{
		Key = "LockHour",
		Label = "Time of day",
		Options = { -1, 9, 13, 18, 22, 2 },
		OptionLabels = { "Dynamic", "Morning", "Noon", "Sunset", "Night", "Late night" },
		Default = -1,
	},
}

return table.freeze({
	Settings = Settings,
	Weathers = Weathers,
	EnforceSeconds = 20,
})
