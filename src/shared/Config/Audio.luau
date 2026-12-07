--!strict
--[[
	Sound asset ids. Built-in rbxasset sounds are used where they exist; everything else is
	"" until you upload or choose licensed/owned audio. Code skips empty ids gracefully.
	Mix groups: Music · Effects · Vehicles · Interface (player volume settings per group).
]]

return table.freeze({
	-- Vehicles
	EngineLoop = "", -- looping engine hum, pitch-shifted by speed
	Horn = "rbxasset://sounds/electronicpingshort.wav",
	TrafficHorn = "rbxasset://sounds/electronicpingshort.wav",
	Siren = "", -- looping siren
	Nitro = "rbxasset://sounds/swoosh.wav",
	TireScreech = "", -- looping, volume follows lateral slip
	Impact = "rbxasset://sounds/hit.wav",
	RotorLoop = "", -- helicopter blades

	-- Weapons (per weapon id; falls back to Gunshot)
	Gunshot = "rbxasset://sounds/swoosh.wav",
	Weapons = table.freeze({
		Pistol = "",
		Revolver = "",
		SMG = "",
		Shotgun = "",
		Rifle = "",
		Taser = "rbxasset://sounds/electronicpingshort.wav",
	} :: { [string]: string }),
	Reload = "rbxasset://sounds/switch.wav",

	-- World
	Alarm = "", -- looping alarm bell at active heists
	Drill = "", -- looping vault drill
	Scream = "", -- pedestrians fleeing gunfire
	CameraFlash = "rbxasset://sounds/switch.wav",
	RainLoop = "",
	Cash = "rbxasset://sounds/electronicpingshort.wav",

	-- Interface
	UiHover = "rbxasset://sounds/electronicpingshort.wav",
	UiClick = "rbxasset://sounds/switch.wav",
	Notify = "rbxasset://sounds/electronicpingshort.wav",
	StarUp = "rbxasset://sounds/switch.wav",

	-- Adaptive music: the director picks one by game state and crossfades.
	Music = table.freeze({
		Calm = "", -- free roam
		Wanted = "", -- 1-2 stars
		Chase = "", -- 3+ stars or actively spotted
		Heist = "", -- inside an active heist
		Race = "", -- racing
	} :: { [string]: string }),
	MusicFadeSeconds = 2.5,

	DefaultVolumes = table.freeze({
		MusicVolume = 0.5,
		EffectsVolume = 0.8,
		VehicleVolume = 0.8,
		InterfaceVolume = 0.6,
	} :: { [string]: number }),
})
