--!strict
--[[
	CrewController — the phone's Crew app: your crew and roster, pending invites,
	district turf, season leaderboards and Infamy prestige.
	Context pages: "" (home), "Member|<userId>", "Turf", "Board|Players", "Board|Crews".
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Crews = require(ReplicatedStorage.Shared.Config.Crews)
local Format = require(ReplicatedStorage.Shared.Util.Format)
local HudController = require(script.Parent.HudController)
local MenuController = require(script.Parent.MenuController)
local PhoneController = require(script.Parent.PhoneController)
local Net = require(script.Parent.Parent.Net)

type Spec = MenuController.Spec
type Item = MenuController.Item
type Invite = { CrewId: string, Name: string, From: string }

local player = Players.LocalPlayer
local info: Net.CrewInfoData = { Id = "", Name = "", Tag = "", Role = "", Members = {}, Level = 0, Xp = 0, NextXp = 0, Vault = 0 }
local turf: { Net.TurfEntry } = {}
local boards: { [string]: Net.SeasonBoardData } = {}
local invites: { Invite } = {}

local CrewController = {}
CrewController.Name = "CrewController"
CrewController.Dependencies = { "HudController", "MenuController", "PhoneController" }

local function daysLeft(): string
	local endsAt = ReplicatedStorage:GetAttribute("SeasonEndsAt")
	if type(endsAt) ~= "number" then
		return "—"
	end
	local seconds = math.max(0, endsAt - os.time())
	return `{math.floor(seconds / 86400)}d {math.floor(seconds % 86400 / 3600)}h`
end

local function findPlayerByName(text: string): Player?
	local query = string.lower(text)
	for _, other in Players:GetPlayers() do
		if other ~= player and (string.lower(other.Name) == query or string.lower(other.DisplayName) == query) then
			return other
		end
	end
	for _, other in Players:GetPlayers() do
		if other ~= player and string.find(string.lower(other.DisplayName), query, 1, true) == 1 then
			return other
		end
	end
	return nil
end

local function memberPage(userId: number): Spec?
	local member: Net.CrewMember? = nil
	for _, entry in info.Members do
		if entry.UserId == userId then
			member = entry
		end
	end
	if not member then
		return { Title = "Crew", Subtitle = "Member not found", Items = {} }
	end
	local items: { Item } = {}
	local function action(id: string, label: string, op: "Kick" | "Promote" | "Demote")
		table.insert(items, {
			Id = id,
			Label = label,
			OnPick = function()
				Net.CrewAction.Fire({ Op = op, Target = userId })
				PhoneController.Back()
			end,
		})
	end
	if info.Role == "Leader" then
		if member.Role == "Member" then
			action("Promote", "Promote to Officer", "Promote")
		elseif member.Role == "Officer" then
			action("Promote", "Hand over leadership", "Promote")
			action("Demote", "Demote to Member", "Demote")
		end
		action("Kick", "Kick from crew", "Kick")
	elseif info.Role == "Officer" and member.Role == "Member" then
		action("Kick", "Kick from crew", "Kick")
	end
	return {
		Title = member.Name,
		Subtitle = `{member.Role} · {if member.Online then "Online" else "Offline"}`,
		Items = items,
	}
end

local function turfPage(): Spec?
	local items: { Item } = {}
	local mine = if info.Id ~= "" then `[{info.Tag}] {info.Name}` else nil
	for _, entry in turf do
		local owned = mine ~= nil and entry.Owner == mine
		table.insert(items, {
			Id = entry.District,
			Label = entry.District,
			Caption = if entry.Owner ~= "" then `Held by {entry.Owner}` else "Unclaimed",
			Detail = if owned then "YOURS" else `{entry.Points} pts`,
		})
	end
	return {
		Title = "Turf",
		Subtitle = `Season ends in {daysLeft()} · owners get +{math.floor(Crews.TurfFenceBonus * 100)}% at local fences`,
		Items = items,
	}
end

local function boardPage(kind: "Players" | "Crews"): Spec?
	local data = boards[kind]
	local items: { Item } = {}
	if data then
		for index, entry in data.Entries do
			table.insert(items, {
				Id = `B{index}`,
				Label = `{index}. {entry.Name}`,
				Detail = if kind == "Players" then `{math.floor(entry.Value)} rep` else `{math.floor(entry.Value)} pts`,
			})
		end
	end
	return {
		Title = if kind == "Players" then "Season: Top Players" else "Season: Top Crews",
		Subtitle = if data then `Season {data.Season} · ends in {daysLeft()}` else "Loading…",
		Items = items,
	}
end

local function warPage(): Spec?
	local items: { Item } = {}
	local enemy = player:GetAttribute("WarEnemy")
	if type(enemy) == "string" then
		local endsAt = player:GetAttribute("WarEndsAt")
		local remaining = if type(endsAt) == "number" then math.max(0, endsAt - workspace:GetServerTimeNow()) else 0
		local score = player:GetAttribute("WarScore")
		return {
			Title = `At war with {enemy}`,
			Subtitle = `Score {if type(score) == "string" then score else "0-0"} · {Format.Duration(remaining)} left`,
			Items = {
				{ Id = "Rules", Label = "Kills score points", Caption = "No wanted level for fighting the rival crew; kills add turf" },
			},
		}
	end
	local seen: { [string]: boolean } = {}
	for _, other in Players:GetPlayers() do
		local crewId = other:GetAttribute("Crew")
		local name = other:GetAttribute("CrewName")
		if type(crewId) == "string" and type(name) == "string" and crewId ~= info.Id and not seen[crewId] then
			seen[crewId] = true
			local count = 0
			for _, member in Players:GetPlayers() do
				if member:GetAttribute("Crew") == crewId then
					count += 1
				end
			end
			table.insert(items, {
				Id = crewId,
				Label = name,
				Caption = `{count} online`,
				Detail = "DECLARE",
				Disabled = count < Crews.War.MinOnline or (info.Role ~= "Leader" and info.Role ~= "Officer"),
				OnPick = function()
					Net.CrewWarDeclare.Fire(crewId)
					PhoneController.Back()
				end,
			})
		end
	end
	return {
		Title = "Crew war",
		Subtitle = if #items == 0
			then "No rival crews in this server"
			else `{Crews.War.DurationSeconds // 60} min · winners get {Format.Money(Crews.War.WinnerCashEach)} each + turf`,
		Items = items,
	}
end

local function homePage(): Spec?
	local items: { Item } = {}
	for index, invite in invites do
		table.insert(items, {
			Id = `Invite{index}`,
			Label = `Join {invite.Name}?`,
			Caption = `Invited by {invite.From} · tap to accept`,
			Detail = "ACCEPT",
			OnPick = function()
				Net.CrewRespond.Fire({ CrewId = invite.CrewId, Accept = true })
				table.clear(invites)
				PhoneController.Refresh()
			end,
		})
	end

	local input: { Placeholder: string, Action: string, OnSubmit: (text: string) -> () }? = nil
	if info.Id == "" then
		input = {
			Placeholder = `Name|TAG (costs {Format.Money(Crews.CreateCost)})`,
			Action = "Found",
			OnSubmit = function(text: string)
				local name, tag = string.match(text, "^(.-)|(.+)$")
				if name and tag then
					Net.CrewCreate.Fire({ Name = string.sub(name, 1, 24), Tag = string.sub(tag, 1, 5) })
				end
			end,
		}
	else
		for _, member in info.Members do
			local userId = member.UserId
			table.insert(items, {
				Id = `M{userId}`,
				Label = member.Name,
				Caption = member.Role,
				Detail = if member.Online then "●" else "",
				OnPick = if userId ~= player.UserId
					then function()
						PhoneController.Navigate("Crew", `Member|{userId}`)
					end
					else nil,
			})
		end
		if info.Role == "Leader" or info.Role == "Officer" then
			input = {
				Placeholder = "Invite player by name",
				Action = "Invite",
				OnSubmit = function(text: string)
					local target = findPlayerByName(text)
					if target then
						Net.CrewInviteSend.Fire(target.UserId)
					end
				end,
			}
		end
	end

	if info.Id ~= "" then
		table.insert(items, {
			Id = "Level",
			Label = `Crew level {info.Level}`,
			Caption = `{math.floor(info.Xp)}/{math.floor(info.NextXp)} XP · vault {Format.Money(info.Vault)} (HQ from level {Crews.HqLevel})`,
			Disabled = true,
		})
		local enemy = player:GetAttribute("WarEnemy")
		table.insert(items, {
			Id = "War",
			Label = if type(enemy) == "string" then `WAR vs {enemy}` else "Crew war",
			Caption = if type(enemy) == "string" then "View the score" else "Declare on a rival crew in this server",
			OnPick = function()
				PhoneController.Navigate("Crew", "War")
			end,
		})
	end
	table.insert(items, {
		Id = "Turf",
		Label = "Turf map",
		Caption = "Who runs each district this season",
		OnPick = function()
			PhoneController.Navigate("Crew", "Turf")
		end,
	})
	for _, kind in { "Players", "Crews" } do
		table.insert(items, {
			Id = `Board{kind}`,
			Label = `Season board: {kind}`,
			OnPick = function()
				Net.SeasonBoardRequest.Fire(kind :: any)
				PhoneController.Navigate("Crew", `Board|{kind}`)
			end,
		})
	end
	local infamy = player:GetAttribute("Infamy")
	table.insert(items, {
		Id = "Prestige",
		Label = "Gain Infamy (prestige)",
		Caption = `Infamy {if type(infamy) == "number" then infamy else 0} · needs top criminal rank; resets criminal rep`,
		OnPick = function()
			Net.PrestigeRequest.Fire(1)
		end,
	})
	if info.Id ~= "" then
		table.insert(items, {
			Id = "Leave",
			Label = if info.Role == "Leader" then "Leave (hands over leadership)" else "Leave crew",
			OnPick = function()
				Net.CrewAction.Fire({ Op = "Leave", Target = 0 })
			end,
		})
		if info.Role == "Leader" then
			table.insert(items, {
				Id = "Disband",
				Label = "Disband crew",
				Caption = "Removes everyone; the name becomes available again",
				OnPick = function()
					Net.CrewAction.Fire({ Op = "Disband", Target = 0 })
				end,
			})
		end
	end

	return {
		Title = if info.Id ~= "" then `[{info.Tag}] {info.Name} · Lv {info.Level}` else "Crew",
		Subtitle = if info.Id ~= ""
			then `{#info.Members}/{Crews.MaxMembers} members · you are {info.Role}`
			else "Not in a crew — found one or accept an invite",
		Items = items,
		Input = input,
	}
end

local function app(context: string): Spec?
	if context == "Turf" then
		return turfPage()
	elseif context == "War" then
		return warPage()
	end
	local page, argument = string.match(context, "^(%w+)|(.+)$")
	if page == "Member" and argument then
		return memberPage(tonumber(argument) or 0)
	elseif page == "Board" and (argument == "Players" or argument == "Crews") then
		return boardPage(argument)
	end
	return homePage()
end

function CrewController.GetInfo(): Net.CrewInfoData
	return info
end

-- Crew HQ vault (opened by the HQ prompt; the server enforces level and role).
local function hqMenu(_context: string): Spec?
	if info.Id == "" then
		return { Title = "Crew HQ", Subtitle = "Join a crew to use the HQ", Items = {} }
	end
	local items: { Item } = {}
	local cap = Crews.VaultCap(math.max(info.Level, 1))
	for _, amount in { 1000, 10000, 50000 } do
		table.insert(items, {
			Id = `Deposit{amount}`,
			Label = `Deposit {Format.Money(amount)}`,
			Disabled = info.Level < Crews.HqLevel,
			OnPick = function()
				Net.CrewVault.Fire({ Deposit = true, Amount = amount })
			end,
		})
	end
	if info.Role == "Leader" or info.Role == "Officer" then
		for _, amount in { 1000, 10000, 50000 } do
			table.insert(items, {
				Id = `Withdraw{amount}`,
				Label = `Withdraw {Format.Money(amount)}`,
				Disabled = info.Level < Crews.HqLevel or info.Vault <= 0,
				OnPick = function()
					Net.CrewVault.Fire({ Deposit = false, Amount = amount })
				end,
			})
		end
	end
	return {
		Title = `[{info.Tag}] HQ · Level {info.Level}`,
		Subtitle = if info.Level < Crews.HqLevel
			then `The vault unlocks at crew level {Crews.HqLevel}`
			else `Vault {Format.Money(info.Vault)} / {Format.Money(cap)}`,
		Items = items,
	}
end

function CrewController:Init()
	PhoneController.Register("Crew", app)
	MenuController.Register("CrewHQ", hqMenu)
end

function CrewController:Start()
	Net.CrewInfo.On(function(data)
		info = data
		PhoneController.Refresh()
		MenuController.Refresh()
	end)
	Net.CrewInvite.On(function(data)
		local from = Players:GetPlayerByUserId(data.From)
		for index = #invites, 1, -1 do
			if invites[index].CrewId == data.CrewId then
				table.remove(invites, index)
			end
		end
		local fromName = if from then from.DisplayName else "someone"
		table.insert(invites, { CrewId = data.CrewId, Name = data.Name, From = fromName })
		HudController.Toast("Info", `{fromName} invited you to {data.Name} — open Phone › Crew`)
		task.delay(Crews.InviteTimeoutSeconds, function()
			for index = #invites, 1, -1 do
				if invites[index].CrewId == data.CrewId then
					table.remove(invites, index)
				end
			end
		end)
		PhoneController.Refresh()
	end)
	Net.TurfInfo.On(function(data)
		turf = data
		PhoneController.Refresh()
	end)
	Net.SeasonBoard.On(function(data)
		boards[data.Kind] = data
		PhoneController.Refresh()
	end)
end

return CrewController
