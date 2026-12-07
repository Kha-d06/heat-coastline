--!strict
--[[
	SocialController — the phone "Social" app: live bounties (and placing one on a player),
	your rivals, and mentoring (offers, your mentor/mentees, rookies to coach).
	State arrives via Net.SocialUpdate; actions go through BountyPlace / MentorAction.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Admin = require(ReplicatedStorage.Shared.Config.Admin)
local Social = require(ReplicatedStorage.Shared.Config.Social)
local Format = require(ReplicatedStorage.Shared.Util.Format)
local MenuController = require(script.Parent.MenuController)
local PhoneController = require(script.Parent.PhoneController)
local Net = require(script.Parent.Parent.Net)

type Spec = MenuController.Spec
type Item = MenuController.Item

local player = Players.LocalPlayer
local status: Net.SocialStatus? = nil
local AMOUNTS = { 1000, 5000, 10000, 25000 }

local SocialController = {}
SocialController.Name = "SocialController"
SocialController.Dependencies = { "MenuController", "PhoneController" }

local function bountyTargetPage(userId: number): Spec?
	local target = Players:GetPlayerByUserId(userId)
	if not target then
		return { Title = "Bounty", Subtitle = "Player left", Items = {} }
	end
	local items: { Item } = {}
	for _, amount in AMOUNTS do
		table.insert(items, {
			Id = `Amount{amount}`,
			Label = `Place {Format.Money(amount)}`,
			OnPick = function()
				Net.BountyPlace.Fire({ Target = userId, Amount = amount })
				PhoneController.Back()
			end,
		})
	end
	return {
		Title = `Bounty on {target.DisplayName}`,
		Subtitle = "Paid to whoever arrests or takes them down. Refunded if it lapses.",
		Items = items,
	}
end

local function bountyPickPage(): Spec
	local items: { Item } = {}
	for _, other in Players:GetPlayers() do
		if other ~= player then
			table.insert(items, {
				Id = tostring(other.UserId),
				Label = other.DisplayName,
				Caption = tostring(other:GetAttribute("Team") or ""),
				Detail = "›",
				OnPick = function()
					PhoneController.Navigate("Social", `Target|{other.UserId}`)
				end,
			})
		end
	end
	table.sort(items, function(a: Item, b: Item): boolean
		return a.Label < b.Label
	end)
	return { Title = "Place a bounty", Subtitle = `${Social.Bounty.Min}–${Social.Bounty.Max} clean cash`, Items = items }
end

local function reportPage(userId: number?): Spec
	local items: { Item } = {}
	if userId then
		for _, reason in Admin.Reasons do
			table.insert(items, {
				Id = reason,
				Label = reason,
				OnPick = function()
					Net.ReportPlayer.Fire({ Target = userId, Reason = reason })
					PhoneController.Navigate("Social", "")
				end,
			})
		end
		return { Title = "Report · reason", Subtitle = "Moderators see your report", Items = items }
	end
	for _, other in Players:GetPlayers() do
		if other ~= player then
			table.insert(items, {
				Id = tostring(other.UserId),
				Label = other.DisplayName,
				Caption = `@{other.Name}`,
				Detail = "›",
				OnPick = function()
					PhoneController.Navigate("Social", `Report|{other.UserId}`)
				end,
			})
		end
	end
	return { Title = "Report a player", Subtitle = "Pick who you're reporting", Items = items }
end

local function mentorPage(current: Net.SocialStatus): Spec
	local items: { Item } = {}
	local mentor = current.Mentor
	if mentor then
		table.insert(items, {
			Id = "Mentor",
			Label = `Your mentor: {mentor.Name}`,
			Caption = `Graduate at {Social.Mentor.GraduateRep} total rep · +{math.floor(Social.Mentor.RookieRepBonus * 100)}% rep while they're online`,
			Detail = "End",
			OnPick = function()
				Net.MentorAction.Fire({ Op = "End", Target = mentor.UserId })
			end,
		})
	end
	for _, offer in current.Offers do
		table.insert(items, {
			Id = `Offer{offer.UserId}`,
			Label = `Offer from {offer.Name}`,
			Caption = `Rank {offer.Value} veteran · tap to accept`,
			Detail = "Accept",
			OnPick = function()
				Net.MentorAction.Fire({ Op = "Accept", Target = offer.UserId })
			end,
		})
		table.insert(items, {
			Id = `Decline{offer.UserId}`,
			Label = `Decline {offer.Name}`,
			OnPick = function()
				Net.MentorAction.Fire({ Op = "Decline", Target = offer.UserId })
			end,
		})
	end
	for _, mentee in current.Mentees do
		table.insert(items, {
			Id = `Mentee{mentee.UserId}`,
			Label = `Mentee: {mentee.Name}`,
			Caption = `{math.floor(mentee.Value)}/{Social.Mentor.GraduateRep} rep to graduate`,
			Detail = "End",
			OnPick = function()
				Net.MentorAction.Fire({ Op = "End", Target = mentee.UserId })
			end,
		})
	end
	for _, rookie in current.Rookies do
		table.insert(items, {
			Id = `Rookie{rookie.UserId}`,
			Label = `Coach {rookie.Name}`,
			Caption = `Rookie · {math.floor(rookie.Value)} rep`,
			Detail = "Offer",
			OnPick = function()
				Net.MentorAction.Fire({ Op = "Offer", Target = rookie.UserId })
			end,
		})
	end
	if #items == 0 then
		table.insert(items, {
			Id = "None",
			Label = if current.Rookie then "No mentor offers yet" else "No rookies online right now",
			Caption = `Veterans (rank {Social.Mentor.VeteranMinRank}+) can coach players under {Social.Mentor.RookieMaxRep} rep`,
			Disabled = true,
		})
	end
	return {
		Title = "Mentoring",
		Subtitle = `You've graduated {current.Graduates} rookies · mentors earn a cut of their rookies' rep`,
		Items = items,
	}
end

local function app(context: string): Spec?
	local current = status
	if not current then
		return { Title = "Social", Subtitle = "Loading…", Items = {} }
	end
	if context == "Place" then
		return bountyPickPage()
	elseif context == "Mentor" then
		return mentorPage(current)
	end
	if context == "Report" then
		return reportPage(nil)
	end
	local reported = string.match(context, "^Report|(%d+)$")
	if reported then
		return reportPage(tonumber(reported))
	end
	local target = string.match(context, "^Target|(%d+)$")
	if target then
		return bountyTargetPage(tonumber(target) or 0)
	end
	local items: { Item } = {
		{
			Id = "Place",
			Label = "Place a bounty",
			Caption = "Put clean cash on someone's head",
			Detail = "›",
			OnPick = function()
				PhoneController.Navigate("Social", "Place")
			end,
		},
		{
			Id = "Mentor",
			Label = "Mentoring",
			Caption = if current.Mentor
				then `Mentor: {(current.Mentor :: Net.PersonEntry).Name}`
				else `{#current.Mentees} mentees · {#current.Offers} offers`,
			Detail = "›",
			OnPick = function()
				PhoneController.Navigate("Social", "Mentor")
			end,
		},
	}
	table.insert(items, {
		Id = "Report",
		Label = "Report a player",
		Caption = "Cheating, harassment, griefing…",
		Detail = "›",
		OnPick = function()
			PhoneController.Navigate("Social", "Report")
		end,
	})
	for _, bounty in current.Bounties do
		table.insert(items, {
			Id = `Bounty{bounty.UserId}`,
			Label = `WANTED: {bounty.Name}`,
			Caption = if bounty.UserId == player.UserId then "That's you — watch your back" else "Arrest or take them down to collect",
			Detail = Format.Money(bounty.Value),
			Disabled = true,
		})
	end
	for _, rival in current.Rivals do
		table.insert(items, {
			Id = `Rival{rival.UserId}`,
			Label = `Rival: {rival.Name}`,
			Caption = `+${Social.Rival.RivalKillCash} every time you take them down`,
			Disabled = true,
		})
	end
	return { Title = "Social", Subtitle = "Bounties, rivals and mentoring", Items = items }
end

function SocialController:Start()
	PhoneController.Register("Social", app)
	Net.SocialUpdate.On(function(data)
		status = data
		PhoneController.Refresh()
	end)
end

return SocialController
