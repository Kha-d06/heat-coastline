--!strict
-- TeamPrompt (client) — hides server prompts that belong to the other team
-- (attribute Team = "Criminal" | "Police"). The server still validates every trigger.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Tags = require(ReplicatedStorage.Shared.Config.Tags)
local Cleanup = require(ReplicatedStorage.Shared.Core.Cleanup)
local Component = require(ReplicatedStorage.Shared.Core.Component)

local player = Players.LocalPlayer

return Component.Define({
	Tag = Tags.TeamPrompt,
	Predicate = function(instance: Instance): boolean
		return instance:IsA("ProximityPrompt")
	end,
	Construct = function(instance: Instance, cleaner: Cleanup.Cleaner): boolean
		local prompt = instance :: ProximityPrompt
		local function allowed(): boolean
			local team = prompt:GetAttribute("Team")
			return team == nil or team == player:GetAttribute("Team")
		end
		local function update()
			if prompt.Enabled and not allowed() then
				prompt.Enabled = false
			end
		end
		cleaner:Connect(prompt:GetPropertyChangedSignal("Enabled"), update)
		cleaner:Connect(player:GetAttributeChangedSignal("Team"), update)
		update()
		return true
	end,
})
