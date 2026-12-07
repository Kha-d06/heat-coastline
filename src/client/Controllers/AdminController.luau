--!strict
--[[
	AdminController — the moderation panel (F8, admins only: player attribute Admin).
	Pages: players → actions, reports, audit log, live events, announcements. Every
	action is validated and audited server-side (AdminService).
]]

local ContextActionService = game:GetService("ContextActionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Admin = require(ReplicatedStorage.Shared.Config.Admin)
local Events = require(ReplicatedStorage.Shared.Config.Events)
local MenuController = require(script.Parent.MenuController)
local Net = require(script.Parent.Parent.Net)

type Spec = MenuController.Spec
type Item = MenuController.Item

local player = Players.LocalPlayer
local status: Net.AdminStatus = { Log = {}, Reports = {}, CashGrants = false }

local AdminController = {}
AdminController.Name = "AdminController"
AdminController.Dependencies = { "MenuController" }

local function act(op: Net.AdminOp, target: number, text: string?, number: number?)
	Net.AdminAction.Fire({ Op = op, Target = target, Text = text or "", Number = number or 0 })
end

local function go(page: string)
	MenuController.Open("Admin", page)
end

local function durationLabel(seconds: number): string
	if seconds == 0 then
		return "permanently"
	elseif seconds < 86400 then
		return `{seconds // 3600}h`
	end
	return `{seconds // 86400}d`
end

local function playerPage(userId: number): Spec
	local target = Players:GetPlayerByUserId(userId)
	if not target then
		return {
			Title = "Player left",
			Items = {
				{ Id = "Unban", Label = `Unban {userId}`, OnPick = function()
					act("Unban", userId)
				end },
				{ Id = "Back", Label = "Back", OnPick = function()
					go("")
				end },
			},
		}
	end
	local frozen = target:GetAttribute("AdminFrozen") == true
	local items: { Item } = {
		{ Id = "Goto", Label = "Go to", OnPick = function()
			act("Goto", userId)
		end },
		{ Id = "Bring", Label = "Bring here", OnPick = function()
			act("Bring", userId)
		end },
		{ Id = "Freeze", Label = if frozen then "Unfreeze" else "Freeze", OnPick = function()
			act(if frozen then "Unfreeze" else "Freeze", userId)
		end },
		{ Id = "Clear", Label = "Clear wanted level", OnPick = function()
			act("ClearWanted", userId)
		end },
	}
	if status.CashGrants then
		table.insert(items, { Id = "Cash", Label = "Give $10,000 (test)", OnPick = function()
			act("GiveCash", userId, "", 10000)
		end })
	end
	for _, reason in Admin.Reasons do
		table.insert(items, { Id = `Kick{reason}`, Label = `Kick · {reason}`, OnPick = function()
			act("Kick", userId, reason)
		end })
	end
	for _, seconds in Admin.BanDurations do
		table.insert(items, {
			Id = `Ban{seconds}`,
			Label = `Ban {durationLabel(seconds)} · Exploiting`,
			OnPick = function()
				act("Ban", userId, "Exploiting", seconds)
			end,
		})
	end
	table.insert(items, { Id = "Back", Label = "Back", OnPick = function()
		go("")
	end })
	return { Title = `{target.DisplayName} (@{target.Name})`, Subtitle = `UserId {userId} · {target:GetAttribute("Team") or "—"}`, Items = items }
end

local function adminMenu(context: string): Spec?
	if player:GetAttribute("Admin") ~= true then
		return nil
	end
	local userId = tonumber(string.match(context, "^Player|(%d+)$") or "")
	if userId then
		return playerPage(userId)
	end
	local items: { Item } = {}
	if context == "Reports" then
		for index, report in status.Reports do
			table.insert(items, {
				Id = `Report{index}`,
				Label = `{report.Target} — {report.Reason}`,
				Caption = `by {report.Reporter} · {os.date("!%H:%M", report.At)} UTC`,
				Detail = "›",
				OnPick = function()
					go(`Player|{report.TargetId}`)
				end,
			})
		end
	elseif context == "Log" then
		for index, line in status.Log do
			table.insert(items, { Id = `Log{index}`, Label = line, Disabled = true })
		end
	elseif context == "Events" then
		table.insert(items, { Id = "None", Label = "Back to the schedule", OnPick = function()
			act("ForceEvent", 0, "")
		end })
		for id, definition in Events.Definitions do
			table.insert(items, { Id = id, Label = `Force: {definition.DisplayName}`, Caption = definition.Description, OnPick = function()
				act("ForceEvent", 0, id)
			end })
		end
	else
		for _, label in { "Reports", "Log", "Events" } do
			table.insert(items, {
				Id = label,
				Label = if label == "Reports" then `Reports ({#status.Reports})` elseif label == "Log" then "Audit log" else "Live events",
				Detail = "›",
				OnPick = function()
					go(label)
				end,
			})
		end
		for _, other in Players:GetPlayers() do
			table.insert(items, {
				Id = `P{other.UserId}`,
				Label = other.DisplayName,
				Caption = `@{other.Name} · {other:GetAttribute("Team") or "—"}`,
				Detail = "›",
				OnPick = function()
					go(`Player|{other.UserId}`)
				end,
			})
		end
		return {
			Title = "Moderation",
			Subtitle = "Every action is logged",
			Items = items,
			Input = {
				Placeholder = "Server announcement…",
				Action = "Send",
				OnSubmit = function(text: string)
					act("Announce", 0, string.sub(text, 1, 120))
				end,
			},
		}
	end
	table.insert(items, { Id = "Back", Label = "Back", OnPick = function()
		go("")
	end })
	return { Title = context, Items = items }
end

function AdminController:Start()
	MenuController.Register("Admin", adminMenu)
	Net.AdminUpdate.On(function(data)
		status = data
		MenuController.Refresh()
	end)
	ContextActionService:BindAction("HC_AdminPanel", function(_, state: Enum.UserInputState)
		if state ~= Enum.UserInputState.Begin then
			return Enum.ContextActionResult.Pass
		end
		if player:GetAttribute("Admin") ~= true then
			return Enum.ContextActionResult.Pass
		end
		if MenuController.IsOpen() then
			MenuController.Close()
		else
			act("Refresh", 0)
			go("")
		end
		return Enum.ContextActionResult.Sink
	end, false, Admin.OpenKey)
end

return AdminController
