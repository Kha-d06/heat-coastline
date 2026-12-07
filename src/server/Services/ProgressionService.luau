--!strict
--[[
	ProgressionService — businesses, garage slots, daily/weekly challenges, achievements +
	titles, and car-meet votes (Config/Progression).
	Stats: ProgressionService.Track(player, stat, amount) bumps lifetime data.Stats, advances
	active challenges (auto-claimed on completion) and unlocks achievements. Most stats are
	tracked here from other services' signals.
	Net.ProgressSync carries everything the phone's Business/Profile apps and the Coach
	tracker need; Net.ProgressAction handles buys/upgrades/collects/title changes.
	Player attribute TitleText = equipped title (CrewService puts it on the nametag).
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Progression = require(ReplicatedStorage.Shared.Config.Progression)
local Vehicles = require(ReplicatedStorage.Shared.Config.Vehicles)
local Logger = require(ReplicatedStorage.Shared.Core.Logger)
local Signal = require(ReplicatedStorage.Shared.Core.Signal)
local RateLimiter = require(ReplicatedStorage.Shared.Util.RateLimiter)
local Data = require(ReplicatedStorage.Shared.Types.Data)
local ConvoyService = require(script.Parent.ConvoyService)
local DataService = require(script.Parent.DataService)
local EconomyService = require(script.Parent.EconomyService)
local GarageService = require(script.Parent.GarageService)
local HeistService = require(script.Parent.HeistService)
local JobService = require(script.Parent.JobService)
local LootService = require(script.Parent.LootService)
local PlayerSessionService = require(script.Parent.PlayerSessionService)
local PursuitService = require(script.Parent.PursuitService)
local RaceService = require(script.Parent.RaceService)
local RankService = require(script.Parent.RankService)
local WantedService = require(script.Parent.WantedService)
local Net = require(script.Parent.Parent.Net)

local log = Logger.new("Progression")

local DAY = 86400
local WEEK = 7 * DAY
local WEEK_OFFSET = 3 * DAY -- epoch was a Thursday; weeks roll over on Monday 00:00 UTC

local actionLimiter = RateLimiter.new(6, 1)
local achieved: Signal.Signal<Player, string> = Signal.new()

local ProgressionService = {}
ProgressionService.Name = "ProgressionService"
ProgressionService.Dependencies = {
	"ConvoyService",
	"DataService",
	"EconomyService",
	"GarageService",
	"HeistService",
	"JobService",
	"LootService",
	"PlayerSessionService",
	"PursuitService",
	"RaceService",
	"RankService",
	"WantedService",
}
ProgressionService.Achieved = achieved

local function notify(player: Player, kind: "Info" | "Success" | "Warning" | "Danger", text: string)
	Net.Notify.Fire(player, { Kind = kind, Text = text })
end

local function dayKey(now: number): number
	return now // DAY
end

local function weekKey(now: number): number
	return (now + WEEK_OFFSET) // WEEK
end

-- Deterministic pick of `count` distinct entries from `pool` for a period key.
local function pick(pool: { Progression.Challenge }, count: number, key: number): { Progression.Challenge }
	local indices: { number } = {}
	for index = 1, #pool do
		indices[index] = index
	end
	local rng = Random.new(key * 7919 + 17)
	for index = #indices, 2, -1 do
		local swap = rng:NextInteger(1, index)
		indices[index], indices[swap] = indices[swap], indices[index]
	end
	local result: { Progression.Challenge } = {}
	for index = 1, math.min(count, #indices) do
		table.insert(result, pool[indices[index]])
	end
	return result
end

local function activeChallenges(now: number): ({ Progression.Challenge }, { Progression.Challenge })
	return pick(Progression.Daily, Progression.DailyCount, dayKey(now)), pick(Progression.Weekly, Progression.WeeklyCount, weekKey(now))
end

-- Resets challenge progress when the day/week rolls over (mutates `data`).
local function rollChallenges(data: Data.PlayerData, now: number)
	local challenges = data.Challenges
	local day, week = dayKey(now), weekKey(now)
	if challenges.DailyKey ~= day then
		challenges.DailyKey = day
		for _, challenge in Progression.Daily do
			challenges.Progress[challenge.Id] = nil
			challenges.Claimed[challenge.Id] = nil
		end
	end
	if challenges.WeeklyKey ~= week then
		challenges.WeeklyKey = week
		for _, challenge in Progression.Weekly do
			challenges.Progress[challenge.Id] = nil
			challenges.Claimed[challenge.Id] = nil
		end
	end
end

local function grant(player: Player, reward: Progression.Reward, reason: string)
	if reward.Cash and reward.Cash > 0 then
		EconomyService.Add(player, "Cash", reward.Cash, reason)
	end
	if reward.Rep and reward.Track then
		RankService.AddRep(player, reward.Track, reward.Rep)
	end
	if reward.Vehicle and Vehicles.Definitions[reward.Vehicle] then
		GarageService.Grant(player, reward.Vehicle, "Gold")
		notify(player, "Success", `Rare car unlocked: {Vehicles.Definitions[reward.Vehicle].DisplayName}!`)
	end
end

local function titleFor(id: string): string?
	for _, achievement in Progression.Achievements do
		if achievement.Id == id then
			return achievement.Title
		end
	end
	return nil
end

-- Accrues business income up to each front's storage cap (mutates `data`).
local function accrue(data: Data.PlayerData, now: number)
	for id, record in data.Businesses do
		local business = Progression.Businesses[id]
		if business then
			local income = business.IncomePerHour[math.clamp(record.Level, 1, #business.IncomePerHour)]
			local cap = income * business.MaxStoredHours
			local elapsed = math.max(0, now - record.LastTick)
			record.Stored = math.min(cap, record.Stored + income * elapsed / 3600)
			record.LastTick = now
		end
	end
end

function ProgressionService.Sync(player: Player)
	local data = DataService.Get(player)
	if not data then
		return
	end
	local now = os.time()
	DataService.Update(player, function(mutable)
		rollChallenges(mutable, now)
		accrue(mutable, now)
	end)
	local daily, weekly = activeChallenges(now)
	local entries: { Net.ChallengeEntry } = {}
	for _, list in { daily, weekly } do
		for _, challenge in list do
			local progress = data.Challenges.Progress[challenge.Id] or 0
			table.insert(entries, {
				Id = challenge.Id,
				Text = challenge.Text,
				Progress = math.min(challenge.Goal, math.floor(progress)),
				Goal = challenge.Goal,
				Done = data.Challenges.Claimed[challenge.Id] == true,
				Weekly = list == weekly,
			})
		end
	end
	local businesses: { Net.BusinessEntry } = {}
	for id, record in data.Businesses do
		table.insert(businesses, { Id = id, Level = record.Level, Stored = math.floor(record.Stored) })
	end
	local unlocked: { string } = {}
	for id in data.Achievements do
		table.insert(unlocked, id)
	end
	Net.ProgressSync.Fire(player, {
		Challenges = entries,
		DailyResetAt = (dayKey(now) + 1) * DAY,
		WeeklyResetAt = (weekKey(now) + 1) * WEEK - WEEK_OFFSET,
		Businesses = businesses,
		GarageSlots = data.GarageSlots,
		Title = data.Title,
		Achievements = unlocked,
	})
end

function ProgressionService.Track(player: Player, stat: Progression.StatId, amount: number?)
	local delta = amount or 1
	local data = DataService.Get(player)
	if not data or delta <= 0 then
		return
	end
	local now = os.time()
	local rewards: { { Reward: Progression.Reward, Text: string } } = {}
	local unlockedNow: { Progression.Achievement } = {}
	DataService.Update(player, function(mutable)
		rollChallenges(mutable, now)
		mutable.Stats[stat] = (mutable.Stats[stat] or 0) + delta
		local daily, weekly = activeChallenges(now)
		for _, list in { daily, weekly } do
			for _, challenge in list do
				if challenge.Stat == stat and not mutable.Challenges.Claimed[challenge.Id] then
					local progress = (mutable.Challenges.Progress[challenge.Id] or 0) + delta
					mutable.Challenges.Progress[challenge.Id] = progress
					if progress >= challenge.Goal then
						mutable.Challenges.Claimed[challenge.Id] = true
						table.insert(rewards, { Reward = challenge.Reward, Text = challenge.Text })
					end
				end
			end
		end
		local total = mutable.Stats[stat]
		for _, achievement in Progression.Achievements do
			if achievement.Stat == stat and total >= achievement.Goal and not mutable.Achievements[achievement.Id] then
				mutable.Achievements[achievement.Id] = now
				table.insert(unlockedNow, achievement)
			end
		end
	end)
	for _, entry in rewards do
		notify(player, "Success", `Challenge complete: {entry.Text}`)
		grant(player, entry.Reward, "Challenge")
	end
	for _, achievement in unlockedNow do
		local suffix = if achievement.Title then ` — title "{achievement.Title}" unlocked` else ""
		notify(player, "Success", `Achievement: {achievement.DisplayName}{suffix}`)
		if achievement.Reward then
			grant(player, achievement.Reward, "Achievement")
		end
		achieved:Fire(player, achievement.Id)
		log:Info(`{player.Name} unlocked {achievement.Id}`)
	end
	ProgressionService.Sync(player)
end

-- ── Actions ────────────────────────────────────────────────────────
local function slotPrice(current: number): number
	local garage = Progression.Garage
	return garage.SlotBasePrice * (current + 1 - garage.BaseSlots)
end

local function onAction(player: Player, request: Net.ProgressRequest)
	if not actionLimiter:Allow(player) then
		return
	end
	local data = DataService.Get(player)
	if not data then
		return
	end
	local now = os.time()
	local op = request.Op
	if op == "BuyBusiness" then
		local business = Progression.Businesses[request.Id]
		if not business or data.Businesses[request.Id] then
			return
		end
		if RankService.GetRank(player, "Criminal") < business.RankRequired then
			notify(player, "Warning", `Requires Criminal rank {business.RankRequired}`)
			return
		end
		if not EconomyService.Spend(player, "Cash", business.Price, `Business:{business.Id}`) then
			notify(player, "Warning", "Not enough clean cash")
			return
		end
		DataService.Update(player, function(mutable)
			mutable.Businesses[business.Id] = { Level = 1, Stored = 0, LastTick = now }
		end)
		notify(player, "Success", `You own {business.DisplayName}`)
	elseif op == "UpgradeBusiness" then
		local business = Progression.Businesses[request.Id]
		local record = data.Businesses[request.Id]
		if not business or not record then
			return
		end
		local price = business.UpgradePrices[record.Level]
		if not price then
			notify(player, "Info", "Already fully upgraded")
			return
		end
		if not EconomyService.Spend(player, "Cash", price, `BusinessUpgrade:{business.Id}`) then
			notify(player, "Warning", "Not enough clean cash")
			return
		end
		DataService.Update(player, function(mutable)
			accrue(mutable, now)
			mutable.Businesses[business.Id].Level += 1
		end)
		notify(player, "Success", `{business.DisplayName} upgraded to level {record.Level}`)
	elseif op == "CollectBusiness" then
		local record = data.Businesses[request.Id]
		if not record then
			return
		end
		local payout = 0
		DataService.Update(player, function(mutable)
			accrue(mutable, now)
			local mutableRecord = mutable.Businesses[request.Id]
			payout = math.floor(mutableRecord.Stored)
			mutableRecord.Stored -= payout
		end)
		if payout > 0 then
			EconomyService.Add(player, "Cash", payout, `BusinessCollect:{request.Id}`)
			notify(player, "Success", `Collected ${payout}`)
		else
			notify(player, "Info", "Nothing to collect yet")
		end
	elseif op == "BuySlot" then
		if data.GarageSlots >= Progression.Garage.MaxSlots then
			notify(player, "Info", "Garage is at maximum size")
			return
		end
		local price = slotPrice(data.GarageSlots)
		if not EconomyService.Spend(player, "Cash", price, "GarageSlot") then
			notify(player, "Warning", `A new slot costs ${price}`)
			return
		end
		DataService.Update(player, function(mutable)
			mutable.GarageSlots += 1
		end)
		notify(player, "Success", `Garage expanded to {data.GarageSlots} slots`)
	elseif op == "SetTitle" then
		local title = if request.Id == "" then "" else titleFor(request.Id)
		if title == nil or (request.Id ~= "" and not data.Achievements[request.Id]) then
			return
		end
		DataService.Update(player, function(mutable)
			mutable.Title = request.Id
		end)
		player:SetAttribute("TitleText", if title ~= "" then title else nil)
	end
	ProgressionService.Sync(player)
end

-- ── Car meet votes ─────────────────────────────────────────────────
local votes: { [Player]: Player } = {}

local function onVote(voter: Player, userId: number)
	if not voter:GetAttribute("InMeetup") then
		notify(voter, "Warning", "Head to a car meet to vote")
		return
	end
	local target = Players:GetPlayerByUserId(userId)
	if not target or target == voter or not target:GetAttribute("InMeetup") then
		return
	end
	votes[voter] = target
	notify(voter, "Info", `Voted for {target.DisplayName}'s ride`)
end

local function closeMeetRound()
	local tally: { [Player]: number } = {}
	local voters = 0
	for voter, target in votes do
		if voter.Parent == Players and target.Parent == Players then
			tally[target] = (tally[target] or 0) + 1
			voters += 1
		end
	end
	table.clear(votes)
	if voters < Progression.Meet.MinVoters then
		return
	end
	local winner: Player? = nil
	local best = 0
	for player, count in tally do
		if count > best then
			winner, best = player, count
		end
	end
	if not winner then
		return
	end
	local meet = Progression.Meet
	EconomyService.Add(winner, "Cash", meet.WinnerCash, "MeetWin")
	RankService.AddRep(winner, "Driver", meet.WinnerRep)
	ProgressionService.Track(winner, "MeetWins", 1)
	for _, player in Players:GetPlayers() do
		if player:GetAttribute("InMeetup") then
			notify(player, "Success", `Best ride: {winner.DisplayName} ({best} votes)`)
		end
	end
end

function ProgressionService:Init() end

function ProgressionService:Start()
	Net.ProgressAction.On(onAction)
	Net.MeetVote.On(onVote)

	HeistService.Escaped:Connect(function(player: Player, site)
		ProgressionService.Track(player, "HeistsEscaped", 1)
		if site.Definition.Id == "Atm" then
			ProgressionService.Track(player, "AtmsRobbed", 1)
		end
	end)
	LootService.Sold:Connect(function(player: Player, amount: number)
		ProgressionService.Track(player, "LootSold", amount)
	end)
	WantedService.Arrested:Connect(function(_suspect: Player, officer: Player?, _stars: number)
		if officer then
			ProgressionService.Track(officer, "Arrests", 1)
		end
	end)
	RaceService.Finished:Connect(function(player: Player, _raceId: string, place: number, _time: number)
		if place == 1 then
			ProgressionService.Track(player, "RacesWon", 1)
		end
	end)
	JobService.Completed:Connect(function(player: Player)
		ProgressionService.Track(player, "JobsDone", 1)
	end)
	PursuitService.Pitted:Connect(function(officer: Player)
		ProgressionService.Track(officer, "Pits", 1)
	end)
	PursuitService.Washed:Connect(function(player: Player)
		ProgressionService.Track(player, "CarWashes", 1)
	end)
	ConvoyService.EscortDelivered:Connect(function(officer: Player)
		ProgressionService.Track(officer, "EscortsDelivered", 1)
	end)

	PlayerSessionService.ClientReady:Connect(function(session)
		local player = session.Player
		task.spawn(function()
			local data = DataService.WaitFor(player)
			if not data or player.Parent ~= Players then
				return
			end
			local title = titleFor(data.Title)
			player:SetAttribute("TitleText", title)
			ProgressionService.Sync(player)
		end)
	end)
	PlayerSessionService.SessionEnding:Connect(function(session)
		votes[session.Player] = nil
		for voter, target in votes do
			if target == session.Player then
				votes[voter] = nil
			end
		end
	end)
	task.spawn(function()
		while true do
			task.wait(Progression.Meet.RoundSeconds)
			closeMeetRound()
		end
	end)
	-- Refresh business balances for open phones every few minutes.
	task.spawn(function()
		while true do
			task.wait(180)
			for _, player in Players:GetPlayers() do
				if DataService.IsLoaded(player) then
					ProgressionService.Sync(player)
				end
			end
		end
	end)
end

return ProgressionService
