--!strict
--[[
	AmbienceController — district ambience: SoundService reverb + crossfaded ambience
	loop, driven by the Region/District player attributes (RegionService).
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local SoundService = game:GetService("SoundService")
local TweenService = game:GetService("TweenService")

local Ambience = require(ReplicatedStorage.Shared.Config.Ambience)
local Regions = require(ReplicatedStorage.Shared.Config.World.Regions)

local player = Players.LocalPlayer

local AmbienceController = {}
AmbienceController.Name = "AmbienceController"

local currentProfile = ""
local currentLoop: Sound? = nil

local function profileFor(regionId: any, districtId: any): string
	local region = if type(regionId) == "string" then (Regions :: any)[regionId] else nil
	if region then
		for _, district in region.Districts do
			if district.Id == districtId then
				return district.AmbienceProfile
			end
		end
		local first = region.Districts[1]
		if first then
			return first.AmbienceProfile
		end
	end
	return Ambience.Default
end

local function apply()
	local name = profileFor(player:GetAttribute("Region"), player:GetAttribute("District"))
	if name == currentProfile then
		return
	end
	currentProfile = name
	local profile = Ambience.Profiles[name] or Ambience.Profiles[Ambience.Default]
	SoundService.AmbientReverb = profile.Reverb
	local fade = TweenInfo.new(Ambience.CrossfadeSeconds)
	local old = currentLoop
	if old then
		local tween = TweenService:Create(old, fade, { Volume = 0 })
		tween.Completed:Once(function()
			old:Destroy()
		end)
		tween:Play()
		currentLoop = nil
	end
	if profile.Loop ~= "" then
		local loop = Instance.new("Sound")
		loop.Name = `HC_Ambience_{name}`
		loop.SoundId = profile.Loop
		loop.Looped = true
		loop.Volume = 0
		loop.Parent = SoundService
		loop:Play()
		TweenService:Create(loop, fade, { Volume = profile.Volume }):Play()
		currentLoop = loop
	end
end

function AmbienceController:Start()
	player:GetAttributeChangedSignal("Region"):Connect(apply)
	player:GetAttributeChangedSignal("District"):Connect(apply)
	apply()
end

return AmbienceController
