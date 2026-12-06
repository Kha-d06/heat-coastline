--!strict
--[[
	Sound asset ids. Built-in rbxasset sounds are used where they exist; the rest are
	empty until you upload/choose licensed audio — code skips empty ids gracefully.
]]

return table.freeze({
	EngineLoop = "", -- looping engine hum, pitch-shifted by speed
	Horn = "rbxasset://sounds/electronicpingshort.wav",
	Siren = "", -- looping siren
	Nitro = "rbxasset://sounds/swoosh.wav",
	Impact = "rbxasset://sounds/hit.wav",
	Gunshot = "rbxasset://sounds/swoosh.wav",
	Reload = "rbxasset://sounds/switch.wav",
	Alarm = "", -- looping alarm bell for robberies
	Cash = "rbxasset://sounds/electronicpingshort.wav",
	CameraFlash = "rbxasset://sounds/switch.wav",
	RainLoop = "",
	UiHover = "rbxasset://sounds/electronicpingshort.wav",
	UiClick = "rbxasset://sounds/switch.wav",
})
