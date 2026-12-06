--!strict
--[[
	CameraFlash (client) — white flash + shutter sound when a SpeedTrap or TollGate
	sets its FlashAt attribute. Bundle module: one definition per tag.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Audio = require(ReplicatedStorage.Shared.Config.Audio)
local Tags = require(ReplicatedStorage.Shared.Config.Tags)
local Cleanup = require(ReplicatedStorage.Shared.Core.Cleanup)
local Component = require(ReplicatedStorage.Shared.Core.Component)

local function construct(instance: Instance, cleaner: Cleanup.Cleaner): boolean
	local anchor: BasePart? = if instance:IsA("BasePart")
		then instance
		elseif instance:IsA("Model") then instance.PrimaryPart or instance:FindFirstChildWhichIsA("BasePart")
		else nil
	if not anchor then
		return false
	end
	local light = cleaner:Add(Instance.new("PointLight"))
	light.Brightness = 0
	light.Range = 40
	light.Color = Color3.new(1, 1, 1)
	light.Parent = anchor
	local shutter: Sound? = nil
	if Audio.CameraFlash ~= "" then
		local s = cleaner:Add(Instance.new("Sound"))
		s.SoundId = Audio.CameraFlash
		s.Parent = anchor
		shutter = s
	end
	cleaner:Connect(instance:GetAttributeChangedSignal("FlashAt"), function()
		light.Brightness = 12
		if shutter then
			shutter:Play()
		end
		task.delay(0.12, function()
			light.Brightness = 0
		end)
	end)
	return true
end

return {
	SpeedTrap = Component.Define({ Tag = Tags.SpeedTrap, Construct = construct }),
	TollGate = Component.Define({ Tag = Tags.TollGate, Construct = construct }),
}
