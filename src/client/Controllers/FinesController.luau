--!strict
--[[
	FinesController (Phase 33) — the phone "Fines" app.
	• Everyone: license points, suspension timer, warrant flag and the list of fines with
	  Pay / Pay all (Net.FineAction).
	• Police: "Write a ticket" → nearby players (within ticket range) → offence picker.
	  The server checks every rule (range, pulled over, not wanted, cooldown).
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Fines = require(ReplicatedStorage.Shared.Config.Fines)
local Locale = require(ReplicatedStorage.Shared.Util.Locale)
local MenuController = require(script.Parent.MenuController)
local PhoneController = require(script.Parent.PhoneController)
local Net = require(script.Parent.Parent.Net)

type Spec = MenuController.Spec
type Item = MenuController.Item

local status: Net.FinesStatus? = nil
local ticketTarget: number = 0

local FinesController = {}
FinesController.Name = "FinesController"
FinesController.Dependencies = { "MenuController", "PhoneController" }

local function minutes(seconds: number): string
	local m = math.max(0, math.ceil(seconds / 60))
	return if m >= 60 then `{math.floor(m / 60)}h {m % 60}m` else `{m}m`
end

local function isPolice(): boolean
	local team = Players.LocalPlayer.Team
	return team ~= nil and team.Name == "Police"
end

local function rootOf(player: Player): BasePart?
	local character = player.Character
	local root = if character then character:FindFirstChild("HumanoidRootPart") else nil
	return if root and root:IsA("BasePart") then root else nil
end

local function ticketTargets(): Spec
	local items: { Item } = {}
	local me = rootOf(Players.LocalPlayer)
	for _, player in Players:GetPlayers() do
		local root = rootOf(player)
		if player ~= Players.LocalPlayer and me and root then
			local distance = (root.Position - me.Position).Magnitude
			if distance <= Fines.Ticket.Range * 1.5 then
				local humanoid = (player.Character :: Model):FindFirstChildOfClass("Humanoid")
				local seated = humanoid ~= nil and humanoid.SeatPart ~= nil
				table.insert(items, {
					Id = `T{player.UserId}`,
					Label = player.DisplayName,
					Caption = if seated then "In a vehicle" else "On foot",
					Detail = `{math.floor(distance)} studs`,
					Disabled = not seated,
					OnPick = function()
						ticketTarget = player.UserId
						PhoneController.Navigate("Fines", "Offence")
					end,
				})
			end
		end
	end
	if #items == 0 then
		table.insert(items, { Id = "None", Label = "Nobody close enough", Caption = "Pull a driver over, then stand next to their car", Disabled = true })
	end
	return { Title = Locale.T("Fines.Ticket", "Write a ticket"), Subtitle = "Drivers must be stopped and not wanted.", Items = items }
end

local function offencePicker(): Spec
	local items: { Item } = {}
	for _, id in Fines.OfficerOrder do
		local offence = Fines.Offences[id]
		table.insert(items, {
			Id = id,
			Label = offence.Label,
			Caption = if offence.Points > 0 then `{offence.Points} points` else "No points",
			Detail = `${offence.Fine}`,
			OnPick = function()
				Net.FineAction.Fire({ Op = "Ticket", Id = "", Target = ticketTarget, Offence = id })
				PhoneController.Navigate("Fines", nil)
			end,
		})
	end
	local target = Players:GetPlayerByUserId(ticketTarget)
	return {
		Title = "Offence",
		Subtitle = `Ticket for {if target then target.DisplayName else "driver"}. You keep {math.floor(Fines.Ticket.Commission * 100)}% of the fine.`,
		Items = items,
	}
end

local function finesApp(context: string): Spec?
	if context == "Targets" then
		return ticketTargets()
	elseif context == "Offence" then
		return offencePicker()
	end
	local items: { Item } = {}
	local current = status
	local now = os.time()
	if current then
		local suspended = current.SuspendedUntil > now
		table.insert(items, {
			Id = "License",
			Label = if suspended then "License SUSPENDED" else "License valid",
			Caption = if suspended
				then `Back in {minutes(current.SuspendedUntil - now)}. Driving near police costs extra.`
				else `{current.Points}/{current.MaxPoints} points (one forgiven every {math.floor(Fines.PointDecaySeconds / 60)}m)`,
			Disabled = true,
		})
		if current.Warrant then
			table.insert(items, { Id = "Warrant", Label = "WARRANT ACTIVE", Caption = "Overdue fines: patrols will report you. Pay to clear it.", Disabled = true })
		end
		if #current.Fines > 0 then
			table.insert(items, {
				Id = "PayAll",
				Label = Locale.T("Fines.PayAll", "Pay all fines"),
				Caption = `{#current.Fines} fine(s)`,
				Detail = `${math.floor(current.Total)}`,
				OnPick = function()
					Net.FineAction.Fire({ Op = "PayAll", Id = "", Target = 0, Offence = "" })
				end,
			})
		end
		for index = #current.Fines, 1, -1 do
			local fine = current.Fines[index]
			table.insert(items, {
				Id = fine.Id,
				Label = fine.Label,
				Caption = if fine.Overdue then `OVERDUE (+{math.floor(Fines.LateFee * 100)}%) · {fine.Issuer}` else `Due in {minutes(fine.DueAt - now)} · {fine.Issuer}`,
				Detail = `Pay ${math.floor(fine.Amount)}`,
				OnPick = function()
					Net.FineAction.Fire({ Op = "Pay", Id = fine.Id, Target = 0, Offence = "" })
				end,
			})
		end
		if #current.Fines == 0 then
			table.insert(items, { Id = "Clean", Label = "No unpaid fines", Caption = `Lifetime paid: ${math.floor(current.Paid)}`, Disabled = true })
		end
	end
	if isPolice() then
		table.insert(items, 1, {
			Id = "Ticket",
			Label = Locale.T("Fines.Ticket", "Write a ticket"),
			Caption = "Traffic stop: fine a pulled-over driver",
			Detail = "›",
			OnPick = function()
				PhoneController.Navigate("Fines", "Targets")
			end,
		})
	end
	return {
		Title = Locale.T("Fines.Title", "Fines & license"),
		Subtitle = "Red-light and speed cameras, police tickets. Pay before they're overdue.",
		Items = items,
	}
end

function FinesController:Start()
	PhoneController.Register("Fines", finesApp)
	Net.FinesUpdate.On(function(data)
		status = data
		PhoneController.Refresh()
	end)
end

return FinesController
