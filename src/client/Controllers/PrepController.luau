--!strict
--[[
	PrepController — the phone "Plans" app (planning boards for big heists) and the active
	prep objective/waypoint, from Net.PrepUpdate. Actions go through Net.PrepAction.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Heists = require(ReplicatedStorage.Shared.Config.Heists)
local Prep = require(ReplicatedStorage.Shared.Config.Prep)
local GpsController = require(script.Parent.GpsController)
local HudController = require(script.Parent.HudController)
local MenuController = require(script.Parent.MenuController)
local PhoneController = require(script.Parent.PhoneController)
local Net = require(script.Parent.Parent.Net)

type Spec = MenuController.Spec
type Item = MenuController.Item

local status: Net.PrepStatus? = nil

local PrepController = {}
PrepController.Name = "PrepController"
PrepController.Dependencies = { "GpsController", "HudController", "MenuController", "PhoneController" }

local function isDone(finale: string, prepId: string): boolean
	if status then
		return table.find(status.Completed, `{finale}:{prepId}`) ~= nil
	end
	return false
end

local BONUS_TEXT = {
	Escape = function(amount: number): string
		return `Escape radius -{math.floor((1 - amount) * 100 + 0.5)}%`
	end,
	Time = function(amount: number): string
		return `+{amount}s on the clock`
	end,
	Loot = function(amount: number): string
		return `+{math.floor((amount - 1) * 100 + 0.5)}% loot`
	end,
	Keycard = function(_amount: number): string
		return "Free keycard (skips a hack)"
	end,
}

local function boardSpec(finale: string): Spec?
	local board = (Prep.Boards :: any)[finale] :: { string }?
	local definition = Heists.Definitions[finale]
	if not board or not definition then
		return nil
	end
	local items: { Item } = {}
	local current = status
	for _, prepId in board do
		local prep = Prep.Preps[prepId]
		local done = isDone(finale, prepId)
		local running = current ~= nil and current.Active and current.Finale == finale and current.Prep == prepId
		table.insert(items, {
			Id = prepId,
			Label = prep.DisplayName,
			Caption = `{prep.Objective} · {BONUS_TEXT[prep.Bonus](prep.Amount)}`,
			Detail = if done then "READY" elseif running then "CANCEL" else "START",
			Disabled = done,
			OnPick = function()
				Net.PrepAction.Fire({ Finale = finale, Prep = prepId, Cancel = running })
				PhoneController.Toggle(false)
			end,
		})
	end
	return {
		Title = definition.DisplayName,
		Subtitle = "Finished preps are spent when you start this heist",
		Items = items,
	}
end

local function plansApp(context: string): Spec?
	if context ~= "" then
		return boardSpec(context)
	end
	local items: { Item } = {}
	for finale, board in Prep.Boards :: any do
		local definition = Heists.Definitions[finale]
		if definition then
			local done = 0
			for _, prepId in board :: { string } do
				if isDone(finale, prepId) then
					done += 1
				end
			end
			table.insert(items, {
				Id = finale,
				Label = definition.DisplayName,
				Caption = `{done}/{#board} preps ready`,
				OnPick = function()
					PhoneController.Navigate("Plans", finale)
				end,
			})
		end
	end
	table.sort(items, function(a: Item, b: Item): boolean
		return a.Label < b.Label
	end)
	return { Title = "Planning boards", Subtitle = "Optional preps make big heists easier", Items = items }
end

function PrepController:Start()
	PhoneController.Register("Plans", plansApp)
	Net.PrepUpdate.On(function(data)
		local wasActive = status ~= nil and status.Active
		status = data
		local waypoint = data.Waypoint
		if data.Active and waypoint then
			GpsController.SetWaypoint(waypoint, "Prep")
			HudController.SetObjective("HEIST PREP", data.Objective, nil)
		elseif wasActive then
			HudController.SetObjective(nil)
			GpsController.ClearWaypoint()
		end
		PhoneController.Refresh()
	end)
end

return PrepController
