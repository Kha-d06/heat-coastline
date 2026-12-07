--!strict
--[[
	PursuitController — police-side pursuit tools: the phone "Police" app (rank unlocks +
	radio roadblock) and T to call a roadblock. Server validates everything (PursuitService).
]]

local ContextActionService = game:GetService("ContextActionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Economy = require(ReplicatedStorage.Shared.Config.Economy)
local Pursuit = require(ReplicatedStorage.Shared.Config.Pursuit)
local MenuController = require(script.Parent.MenuController)
local PhoneController = require(script.Parent.PhoneController)
local StateController = require(script.Parent.StateController)
local Net = require(script.Parent.Parent.Net)

type Spec = MenuController.Spec
type Item = MenuController.Item

local player = Players.LocalPlayer

local PursuitController = {}
PursuitController.Name = "PursuitController"
PursuitController.Dependencies = { "MenuController", "PhoneController", "StateController" }

local function policeRank(): number
	local state = StateController.Get()
	return if state then Economy.RankForRep(state.PoliceRep) else 0
end

function PursuitController.CallRoadblock()
	if player:GetAttribute("Team") == "Police" then
		Net.RoadblockCall.Fire(0)
	end
end

local function policeApp(_context: string): Spec?
	if player:GetAttribute("Team") ~= "Police" then
		return {
			Title = "Police",
			Subtitle = "Getaway tips",
			Items = {
				{ Id = "Hide", Label = "Hide spots", Caption = "Dumpsters and hedges hide you while unseen" },
				{ Id = "Wash", Label = "Car wash", Caption = "Wipes your car's profile when nobody's watching" },
				{ Id = "Swap", Label = "Swap cars", Caption = "Police lose track if you switch rides out of sight" },
			},
		}
	end
	local rank = policeRank()
	local items: { Item } = {
		{
			Id = "Roadblock",
			Label = "Call radio roadblock",
			Caption = "Barriers + spikes ahead of the nearest suspect (T)",
			Disabled = rank < Pursuit.Unlocks[1].Rank,
			OnPick = function()
				PursuitController.CallRoadblock()
				PhoneController.Toggle(false)
			end,
		},
	}
	for _, unlock in Pursuit.Unlocks do
		local unlocked = rank >= unlock.Rank
		table.insert(items, {
			Id = unlock.Id,
			Label = unlock.DisplayName,
			Caption = unlock.Caption,
			Detail = if unlocked then "UNLOCKED" else `RANK {unlock.Rank}`,
			Disabled = not unlocked,
		})
	end
	return { Title = "Police", Subtitle = `Police rank {rank}`, Items = items }
end

function PursuitController:Start()
	PhoneController.Register("Police", policeApp)
	ContextActionService:BindAction("HC_Roadblock", function(_, state)
		if state == Enum.UserInputState.Begin and player:GetAttribute("Team") == "Police" then
			PursuitController.CallRoadblock()
		end
		return Enum.ContextActionResult.Pass
	end, false, Enum.KeyCode.T)
end

return PursuitController
