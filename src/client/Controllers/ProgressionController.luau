--!strict
--[[
	ProgressionController — phone Business + Profile apps (challenges, achievements, titles,
	garage slots, car-meet vote) and the Coach "CHALLENGES" tracker. Server state arrives
	via Net.ProgressSync; actions go through Net.ProgressAction / Net.MeetVote.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Economy = require(ReplicatedStorage.Shared.Config.Economy)
local Progression = require(ReplicatedStorage.Shared.Config.Progression)
local Vehicles = require(ReplicatedStorage.Shared.Config.Vehicles)
local Format = require(ReplicatedStorage.Shared.Util.Format)
local MenuController = require(script.Parent.MenuController)
local PhoneController = require(script.Parent.PhoneController)
local StateController = require(script.Parent.StateController)
local TutorialController = require(script.Parent.TutorialController)
local Screens = require(script.Parent.Parent.UI.Screens)
local Net = require(script.Parent.Parent.Net)

type Spec = MenuController.Spec
type Item = MenuController.Item

local player = Players.LocalPlayer
local progress: Net.ProgressData? = nil

local ProgressionController = {}
ProgressionController.Name = "ProgressionController"
ProgressionController.Dependencies = { "MenuController", "PhoneController", "StateController", "TutorialController" }

function ProgressionController.Get(): Net.ProgressData?
	return progress
end

local function act(op: Net.ProgressOp, id: string)
	Net.ProgressAction.Fire({ Op = op, Id = id })
end

local function businessRecord(id: string): Net.BusinessEntry?
	if progress then
		for _, entry in progress.Businesses do
			if entry.Id == id then
				return entry
			end
		end
	end
	return nil
end

local function sortedBusinesses(): { Progression.Business }
	local list: { Progression.Business } = {}
	for _, business in Progression.Businesses do
		table.insert(list, business)
	end
	table.sort(list, function(a: Progression.Business, b: Progression.Business): boolean
		return a.Price < b.Price
	end)
	return list
end

local function businessDetail(business: Progression.Business, record: Net.BusinessEntry): Spec
	local items: { Item } = {
		{
			Id = "Collect",
			Label = `Collect {Format.Money(record.Stored)}`,
			Caption = `Earning {Format.Money(business.IncomePerHour[record.Level])}/hour (holds {business.MaxStoredHours}h)`,
			Disabled = record.Stored <= 0,
			OnPick = function()
				act("CollectBusiness", business.Id)
			end,
		},
	}
	local upgrade = business.UpgradePrices[record.Level]
	if upgrade then
		local nextIncome = business.IncomePerHour[record.Level + 1]
		table.insert(items, {
			Id = "Upgrade",
			Label = `Upgrade to level {record.Level + 1}`,
			Caption = `{Format.Money(nextIncome)}/hour · launder cap +{Format.Money(business.LaunderCapBonus[record.Level + 1])}`,
			Detail = Format.Money(upgrade),
			OnPick = function()
				act("UpgradeBusiness", business.Id)
			end,
		})
	end
	return { Title = business.DisplayName, Subtitle = `Level {record.Level}`, Items = items }
end

local function businessApp(context: string): Spec?
	if string.sub(context, 1, 2) == "B:" then
		local id = string.sub(context, 3)
		local business = Progression.Businesses[id]
		local record = businessRecord(id)
		if business and record then
			return businessDetail(business, record)
		end
	end
	local state = StateController.Get()
	local rank = if state then Economy.RankForRep(state.CriminalRep) else 0
	local items: { Item } = {}
	for _, business in sortedBusinesses() do
		local record = businessRecord(business.Id)
		if record then
			table.insert(items, {
				Id = business.Id,
				Label = business.DisplayName,
				Caption = `Level {record.Level} · {Format.Money(business.IncomePerHour[record.Level])}/hour`,
				Detail = Format.Money(record.Stored),
				OnPick = function()
					PhoneController.Navigate("Business", `B:{business.Id}`)
				end,
			})
		else
			local locked = rank < business.RankRequired
			table.insert(items, {
				Id = business.Id,
				Label = business.DisplayName,
				Caption = if locked then `Criminal rank {business.RankRequired} · {business.Caption}` else business.Caption,
				Detail = Format.Money(business.Price),
				Disabled = locked,
				OnPick = function()
					act("BuyBusiness", business.Id)
				end,
			})
		end
	end
	return { Title = "Businesses", Subtitle = "Fronts pay clean cash while you play", Items = items }
end

local function titlesSpec(): Spec
	local items: { Item } = {
		{
			Id = "None",
			Label = "No title",
			Detail = if progress and progress.Title == "" then "EQUIPPED" else nil,
			OnPick = function()
				act("SetTitle", "")
			end,
		},
	}
	local unlocked: { [string]: boolean } = {}
	if progress then
		for _, id in progress.Achievements do
			unlocked[id] = true
		end
	end
	for _, achievement in Progression.Achievements do
		local title = achievement.Title
		if title then
			local owned = unlocked[achievement.Id] == true
			table.insert(items, {
				Id = achievement.Id,
				Label = title,
				Caption = if owned then achievement.DisplayName else `Locked — {achievement.Caption}`,
				Detail = if progress and progress.Title == achievement.Id then "EQUIPPED" else nil,
				Disabled = not owned,
				OnPick = function()
					act("SetTitle", achievement.Id)
				end,
			})
		end
	end
	return { Title = "Titles", Subtitle = "Shown on your nametag", Items = items }
end

local function achievementsSpec(): Spec
	local unlocked: { [string]: boolean } = {}
	if progress then
		for _, id in progress.Achievements do
			unlocked[id] = true
		end
	end
	local items: { Item } = {}
	for _, achievement in Progression.Achievements do
		local reward = achievement.Reward
		local rewardText = if reward and reward.Vehicle and Vehicles.Definitions[reward.Vehicle]
			then ` · rare car: {Vehicles.Definitions[reward.Vehicle].DisplayName}`
			elseif reward and reward.Cash then ` · {Format.Money(reward.Cash)}`
			else ""
		table.insert(items, {
			Id = achievement.Id,
			Label = achievement.DisplayName,
			Caption = achievement.Caption .. rewardText,
			Detail = if unlocked[achievement.Id] then "DONE" else nil,
		})
	end
	return { Title = "Achievements", Subtitle = `{#(if progress then progress.Achievements else {})}/{#Progression.Achievements} unlocked`, Items = items }
end

local function meetSpec(): Spec
	local items: { Item } = {}
	for _, other in Players:GetPlayers() do
		if other ~= player and other:GetAttribute("InMeetup") then
			table.insert(items, {
				Id = tostring(other.UserId),
				Label = other.DisplayName,
				Caption = "Vote for this ride",
				OnPick = function()
					Net.MeetVote.Fire(other.UserId)
					PhoneController.Back()
				end,
			})
		end
	end
	local meet = Progression.Meet
	return {
		Title = "Car meet vote",
		Subtitle = if #items == 0 then "Nobody else is showing off yet" else `Winner every {meet.RoundSeconds // 60} min: {Format.Money(meet.WinnerCash)}`,
		Items = items,
	}
end

local function profileApp(context: string): Spec?
	if context == "Titles" then
		return titlesSpec()
	elseif context == "Achievements" then
		return achievementsSpec()
	elseif context == "Meet" then
		return meetSpec()
	end
	local items: { Item } = {}
	if player:GetAttribute("InMeetup") then
		table.insert(items, {
			Id = "Meet",
			Label = "Car meet: vote best ride",
			Detail = "VOTE",
			OnPick = function()
				PhoneController.Navigate("Profile", "Meet")
			end,
		})
	end
	local title = player:GetAttribute("TitleText")
	table.insert(items, {
		Id = "Title",
		Label = `Title: {if type(title) == "string" then title else "none"}`,
		Detail = "CHANGE",
		OnPick = function()
			PhoneController.Navigate("Profile", "Titles")
		end,
	})
	if progress then
		local now = workspace:GetServerTimeNow()
		for _, entry in progress.Challenges do
			local reset = if entry.Weekly then progress.WeeklyResetAt else progress.DailyResetAt
			table.insert(items, {
				Id = entry.Id,
				Label = (if entry.Weekly then "Weekly · " else "Daily · ") .. entry.Text,
				Caption = `{entry.Progress}/{entry.Goal} · resets in {Format.Duration(math.max(0, reset - now))}`,
				Detail = if entry.Done then "DONE" else nil,
			})
		end
	end
	table.insert(items, {
		Id = "Achievements",
		Label = "Achievements",
		Detail = "VIEW",
		OnPick = function()
			PhoneController.Navigate("Profile", "Achievements")
		end,
	})
	local slots = if progress then progress.GarageSlots else Progression.Garage.BaseSlots
	local garage = Progression.Garage
	local maxed = slots >= garage.MaxSlots
	table.insert(items, {
		Id = "Slot",
		Label = `Garage slots: {slots}/{garage.MaxSlots}`,
		Caption = if maxed then "Fully expanded" else "Buy another slot",
		Detail = if maxed then nil else Format.Money(garage.SlotBasePrice * (slots + 1 - garage.BaseSlots)),
		Disabled = maxed,
		OnPick = function()
			act("BuySlot", "")
		end,
	})
	return { Title = "Profile", Subtitle = player.DisplayName, Items = items }
end

local function renderTracker()
	local gui = Screens.Get("Coach")
	local tracker = Screens.Frame(gui, "Tracker")
	local lines: { string } = {}
	if progress then
		for _, entry in progress.Challenges do
			if not entry.Done and not entry.Weekly and #lines < 3 then
				table.insert(lines, `• {entry.Text}  {entry.Progress}/{entry.Goal}`)
			end
		end
	end
	tracker.Visible = #lines > 0 and not TutorialController.IsActive() and not player:GetAttribute("PhotoMode")
	Screens.Label(tracker, "Lines").Text = table.concat(lines, "\n")
end

function ProgressionController:Start()
	PhoneController.Register("Business", businessApp)
	PhoneController.Register("Profile", profileApp)
	Net.ProgressSync.On(function(data)
		progress = data
		renderTracker()
		PhoneController.Refresh()
	end)
	player:GetAttributeChangedSignal("PhotoMode"):Connect(renderTracker)
	task.spawn(function()
		while true do
			task.wait(5)
			renderTracker()
		end
	end)
end

return ProgressionController
