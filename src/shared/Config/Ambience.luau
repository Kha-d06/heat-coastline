--!strict
--[[
	Ambience profiles referenced by Config/World/Regions districts (AmbienceProfile).
	Loop ids are empty until licensed/owned ambience is chosen; reverb applies regardless.
]]

export type Profile = {
	Reverb: Enum.ReverbType,
	Loop: string,
	Volume: number,
	-- Rain/fog overlays already come from Weather; this tints ambient light per district.
	AmbientTint: Color3,
}

local Profiles: { [string]: Profile } = {
	CityNeon = { Reverb = Enum.ReverbType.City, Loop = "", Volume = 0.35, AmbientTint = Color3.fromRGB(255, 120, 210) },
	CoastalNeon = { Reverb = Enum.ReverbType.Plain, Loop = "", Volume = 0.4, AmbientTint = Color3.fromRGB(120, 220, 255) },
	Suburban = { Reverb = Enum.ReverbType.Forest, Loop = "", Volume = 0.25, AmbientTint = Color3.fromRGB(255, 220, 180) },
	IndustrialSodium = { Reverb = Enum.ReverbType.Hangar, Loop = "", Volume = 0.4, AmbientTint = Color3.fromRGB(255, 170, 70) },
	CoastalTown = { Reverb = Enum.ReverbType.Alley, Loop = "", Volume = 0.3, AmbientTint = Color3.fromRGB(200, 210, 255) },
	OpenRoad = { Reverb = Enum.ReverbType.Plain, Loop = "", Volume = 0.2, AmbientTint = Color3.fromRGB(255, 200, 150) },
	Swamp = { Reverb = Enum.ReverbType.Forest, Loop = "", Volume = 0.35, AmbientTint = Color3.fromRGB(150, 220, 160) },
}

return table.freeze({
	Profiles = table.freeze(Profiles),
	Default = "OpenRoad",
	CrossfadeSeconds = 2.5,
})
