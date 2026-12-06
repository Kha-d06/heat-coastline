--!strict
local World = require(script.Parent.Parent.Parent.Types.World)

local Regions: { [World.RegionId]: World.RegionDefinition } = {
	PortSolara = {
		Id = "PortSolara",
		DisplayName = "Port Solara",
		Kind = "City",
		WitnessDensity = 1.0,
		PoliceResponseMultiplier = 1.0,
		Districts = {
			{ Id = "Downtown", DisplayName = "Downtown", AmbienceProfile = "CityNeon" },
			{ Id = "Beachfront", DisplayName = "Solara Beachfront", AmbienceProfile = "CoastalNeon" },
			{ Id = "Suburbs", DisplayName = "Palm Heights", AmbienceProfile = "Suburban" },
		},
	},
	Bayview = {
		Id = "Bayview",
		DisplayName = "Bayview",
		Kind = "City",
		WitnessDensity = 0.7,
		PoliceResponseMultiplier = 0.85,
		Districts = {
			{ Id = "Docks", DisplayName = "Bayview Docks", AmbienceProfile = "IndustrialSodium" },
			{ Id = "OldTown", DisplayName = "Old Town", AmbienceProfile = "CoastalTown" },
		},
	},
	Outskirts = {
		Id = "Outskirts",
		DisplayName = "The Outskirts",
		Kind = "Wilds",
		WitnessDensity = 0.25,
		PoliceResponseMultiplier = 0.6,
		Districts = {
			{ Id = "CoastalHighway", DisplayName = "Coastal Highway", AmbienceProfile = "OpenRoad" },
			{ Id = "Wetlands", DisplayName = "Saltmarsh Wetlands", AmbienceProfile = "Swamp" },
		},
	},
}

return table.freeze(Regions)
