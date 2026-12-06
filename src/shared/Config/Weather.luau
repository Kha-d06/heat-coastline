--!strict
export type WeatherState = "Clear" | "Overcast" | "Rain" | "Storm" | "Fog"

export type WeatherDefinition = {
	Duration: NumberRange, -- seconds
	Next: { [WeatherState]: number }, -- transition weights
	Traction: number, -- tyre grip multiplier
	Detection: number, -- witness / camera range multiplier
	Overlay: string?, -- lighting preset blended on top
	OverlayWeight: number,
	Rain: number, -- 0..1 particle intensity
}

local Weather: { [WeatherState]: WeatherDefinition } = {
	Clear = {
		Duration = NumberRange.new(360, 720),
		Next = { Clear = 2, Overcast = 3, Fog = 1 },
		Traction = 1,
		Detection = 1,
		Overlay = nil,
		OverlayWeight = 0,
		Rain = 0,
	},
	Overcast = {
		Duration = NumberRange.new(180, 360),
		Next = { Clear = 2, Rain = 3, Fog = 1 },
		Traction = 1,
		Detection = 0.95,
		Overlay = "Rainstorm",
		OverlayWeight = 0.35,
		Rain = 0,
	},
	Rain = {
		Duration = NumberRange.new(180, 360),
		Next = { Overcast = 2, Storm = 1, Clear = 1 },
		Traction = 0.85,
		Detection = 0.8,
		Overlay = "Rainstorm",
		OverlayWeight = 0.75,
		Rain = 0.6,
	},
	Storm = {
		Duration = NumberRange.new(120, 240),
		Next = { Rain = 3, Overcast = 1 },
		Traction = 0.78,
		Detection = 0.65,
		Overlay = "Rainstorm",
		OverlayWeight = 1,
		Rain = 1,
	},
	Fog = {
		Duration = NumberRange.new(150, 300),
		Next = { Clear = 3, Overcast = 1 },
		Traction = 0.95,
		Detection = 0.6,
		Overlay = "CoastalFog",
		OverlayWeight = 1,
		Rain = 0,
	},
}

return table.freeze(Weather)
