--!strict
--[[
	AudioController — mix groups, persisted volumes, adaptive music and world one-shots.
	• SoundGroups under SoundService: Music · Effects · Vehicles · Interface. Volumes come
	  from SettingsSync (PlayerData.Settings) and are changed from the phone Settings app.
	• Music director: Calm → Wanted (1–2★) → Chase (3★+ or Spotted) / Heist / Race, with
	  crossfades. Tracks are Config/Audio.Music ids; empty ids mean silence for that state.
	• Heist alarms: RobberyTarget models whose State attribute is "Active" loop the alarm.
	• Other systems: AudioController.Play(id, parent, group, volume) / Group(name).
]]

local CollectionService = game:GetService("CollectionService")
local Debris = game:GetService("Debris")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local SoundService = game:GetService("SoundService")
local TweenService = game:GetService("TweenService")

local Audio = require(ReplicatedStorage.Shared.Config.Audio)
local Tags = require(ReplicatedStorage.Shared.Config.Tags)
local CameraController = require(script.Parent.CameraController)
local HeistController = require(script.Parent.HeistController)
local RaceController = require(script.Parent.RaceController)
local ThemeController = require(script.Parent.ThemeController)
local Net = require(script.Parent.Parent.Net)

export type GroupName = "Music" | "Effects" | "Vehicles" | "Interface"

local GROUP_SETTING: { [GroupName]: string } = {
	Music = "MusicVolume",
	Effects = "EffectsVolume",
	Vehicles = "VehicleVolume",
	Interface = "InterfaceVolume",
}

local player = Players.LocalPlayer
local groups: { [string]: SoundGroup } = {}
local settings: { [string]: number } = {}
local musicState = ""
local musicSound: Sound? = nil
local alarms: { [Instance]: Sound } = {}

local AudioController = {}
AudioController.Name = "AudioController"
AudioController.Dependencies = { "CameraController", "HeistController", "RaceController", "ThemeController" }

function AudioController.Group(name: GroupName): SoundGroup
	return groups[name]
end

function AudioController.GetSetting(key: string): number
	local value = settings[key]
	if value ~= nil then
		return value
	end
	return Audio.DefaultVolumes[key] or (if key == "TutorialHints" or key == "CameraShake" then 1 else 0)
end

-- Persists a setting (volumes, toggles) and applies it locally right away.
function AudioController.SetSetting(key: string, value: number)
	settings[key] = value
	Net.SettingSet.Fire({ Key = key, Value = value })
	for name, settingKey in GROUP_SETTING do
		if settingKey == key and groups[name] then
			groups[name].Volume = value
		end
	end
	if key == "ReducedMotion" then
		ThemeController.SetReducedMotion(value >= 0.5)
	elseif key == "CameraShake" then
		CameraController.SetShakeEnabled(value >= 0.5)
	end
end

-- One-shot sound; returns nil for empty ids.
function AudioController.Play(id: string, parent: Instance, group: GroupName, volume: number?): Sound?
	if id == "" then
		return nil
	end
	local sound = Instance.new("Sound")
	sound.SoundId = id
	sound.Volume = volume or 0.6
	sound.SoundGroup = groups[group]
	sound.RollOffMaxDistance = 300
	sound.Parent = parent
	sound:Play()
	Debris:AddItem(sound, 6)
	return sound
end

local function desiredMusic(): string
	if RaceController.IsRacing() then
		return "Race"
	end
	if HeistController.GetActive() then
		return "Heist"
	end
	local stars = player:GetAttribute("Stars")
	if type(stars) == "number" and stars > 0 then
		if stars >= 3 or player:GetAttribute("WantedState") == "Spotted" then
			return "Chase"
		end
		return "Wanted"
	end
	return "Calm"
end

local function updateMusic()
	local state = desiredMusic()
	if state == musicState then
		return
	end
	musicState = state
	local fade = TweenInfo.new(Audio.MusicFadeSeconds)
	local old = musicSound
	if old then
		local tween = TweenService:Create(old, fade, { Volume = 0 })
		tween.Completed:Connect(function()
			old:Destroy()
		end)
		tween:Play()
	end
	musicSound = nil
	local id = Audio.Music[state] or ""
	if id ~= "" then
		local sound = Instance.new("Sound")
		sound.Name = `Music_{state}`
		sound.SoundId = id
		sound.Looped = true
		sound.Volume = 0
		sound.SoundGroup = groups.Music
		sound.Parent = SoundService
		sound:Play()
		TweenService:Create(sound, fade, { Volume = 0.6 }):Play()
		musicSound = sound
	end
end

local function refreshAlarm(site: Instance)
	local active = site:GetAttribute("State") == "Active"
	local existing = alarms[site]
	if active and not existing and Audio.Alarm ~= "" then
		local anchor = if site:IsA("Model") then site.PrimaryPart or site:FindFirstChildWhichIsA("BasePart", true) else nil
		if anchor then
			local sound = Instance.new("Sound")
			sound.Name = "HeistAlarm"
			sound.SoundId = Audio.Alarm
			sound.Looped = true
			sound.Volume = 0.7
			sound.RollOffMaxDistance = 400
			sound.SoundGroup = groups.Effects
			sound.Parent = anchor
			sound:Play()
			alarms[site] = sound
		end
	elseif not active and existing then
		existing:Destroy()
		alarms[site] = nil
	end
end

local function watchSite(site: Instance)
	site:GetAttributeChangedSignal("State"):Connect(function()
		refreshAlarm(site)
	end)
	refreshAlarm(site)
end

function AudioController:Init()
	for name, settingKey in GROUP_SETTING do
		local group = SoundService:FindFirstChild(`HC_{name}`)
		if not (group and group:IsA("SoundGroup")) then
			local created = Instance.new("SoundGroup")
			created.Name = `HC_{name}`
			created.Parent = SoundService
			group = created
		end
		local soundGroup = group :: SoundGroup
		soundGroup.Volume = Audio.DefaultVolumes[settingKey] or 0.8
		groups[name] = soundGroup
	end
end

function AudioController:Start()
	Net.SettingsSync.On(function(entries)
		for _, entry in entries do
			settings[entry.Key] = entry.Value
		end
		for name, settingKey in GROUP_SETTING do
			groups[name].Volume = AudioController.GetSetting(settingKey)
		end
		ThemeController.SetReducedMotion(AudioController.GetSetting("ReducedMotion") >= 0.5)
		CameraController.SetShakeEnabled(AudioController.GetSetting("CameraShake") >= 0.5)
	end)
	local lastStars = 0
	player:GetAttributeChangedSignal("Stars"):Connect(function()
		local stars = player:GetAttribute("Stars")
		local count = if type(stars) == "number" then stars else 0
		if count > lastStars then
			AudioController.Play(Audio.StarUp, SoundService, "Interface", 0.7)
		end
		lastStars = count
	end)
	for _, site in CollectionService:GetTagged(Tags.RobberyTarget) do
		watchSite(site)
	end
	CollectionService:GetInstanceAddedSignal(Tags.RobberyTarget):Connect(watchSite)
	CollectionService:GetInstanceRemovedSignal(Tags.RobberyTarget):Connect(function(site)
		local sound = alarms[site]
		if sound then
			sound:Destroy()
			alarms[site] = nil
		end
	end)
	-- Vault drills hum while DrillProgress is set and the drill isn't jammed.
	local drills: { [Instance]: Sound } = {}
	local function watchDrill(part: Instance)
		if not part:IsA("BasePart") or Audio.Drill == "" then
			return
		end
		local function refresh()
			local running = part:GetAttribute("DrillProgress") ~= nil and part:GetAttribute("Jammed") ~= true
			local existing = drills[part]
			if running and not existing then
				local sound = Instance.new("Sound")
				sound.Name = "DrillLoop"
				sound.SoundId = Audio.Drill
				sound.Looped = true
				sound.Volume = 0.6
				sound.SoundGroup = groups.Effects
				sound.Parent = part
				sound:Play()
				drills[part] = sound
			elseif not running and existing then
				existing:Destroy()
				drills[part] = nil
			end
		end
		part.AttributeChanged:Connect(refresh)
		refresh()
	end
	for _, part in CollectionService:GetTagged(Tags.VaultDoor) do
		watchDrill(part)
	end
	CollectionService:GetInstanceAddedSignal(Tags.VaultDoor):Connect(watchDrill)
	CollectionService:GetInstanceRemovedSignal(Tags.VaultDoor):Connect(function(part)
		local sound = drills[part]
		if sound then
			sound:Destroy()
			drills[part] = nil
		end
	end)

	task.spawn(function()
		while true do
			updateMusic()
			task.wait(1)
		end
	end)
end

return AudioController
