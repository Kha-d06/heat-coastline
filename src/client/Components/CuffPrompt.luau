--!strict
-- CuffPrompt (client) — only police (other than the suspect) see the cuff prompt.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Tags = require(ReplicatedStorage.Shared.Config.Tags)
local Cleanup = require(ReplicatedStorage.Shared.Core.Cleanup)
local Component = require(ReplicatedStorage.Shared.Core.Component)

local player = Players.LocalPlayer

return Component.Define({
	Tag = Tags.CuffPrompt,
	Predicate = function(instance: Instance): boolean
		return instance:IsA("ProximityPrompt")
	end,
	Construct = function(instance: Instance, cleaner: Cleanup.Cleaner): boolean
		local prompt = instance :: ProximityPrompt
		local function update()
			local own = player.Character ~= nil and prompt:IsDescendantOf(player.Character)
			prompt.Enabled = player:GetAttribute("Team") == "Police" and not own
		end
		cleaner:Connect(player:GetAttributeChangedSignal("Team"), update)
		update()
		return true
	end,
})
