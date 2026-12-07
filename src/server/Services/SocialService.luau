--!strict
--[[
	SocialService — player bounties, rivalries and mentoring (Config/Social).
	Bounties: any player can put clean cash on another player; the next officer to arrest
	them or player to take them down claims it (not the placers, not the target's crew).
	Unclaimed bounties refund. Rivalries: mutual kills within a window make two players
	rivals (bonus cash per rival takedown); paying back a recent killer earns revenge cash.
	Mentoring: veterans mentor rookies; mentors earn cash as rookies earn rep and a big
	reward when they graduate. Everything reaches the phone "Social" app via SocialUpdate.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Economy = require(ReplicatedStorage.Shared.Config.Economy)
local Social = require(ReplicatedStorage.Shared.Config.Social)
local Logger = require(ReplicatedStorage.Shared.Core.Logger)
local Signal = require(ReplicatedStorage.Shared.Core.Signal)
local RateLimiter = require(ReplicatedStorage.Shared.Util.RateLimiter)
local CombatService = require(script.Parent.CombatService)
local CrewService = require(script.Parent.CrewService)
local DataService = require(script.Parent.DataService)
local EconomyService = require(script.Parent.EconomyService)
local MonetizationService = require(script.Parent.MonetizationService)
local PlayerSessionService = require(script.Parent.PlayerSessionService)
local RankService = require(script.Parent.RankService)
local WantedService = require(script.Parent.WantedService)
local Net = require(script.Parent.Parent.Net)

local log = Logger.new("Social")
local limiter = RateLimiter.new(4, 0.5)

type Bounty = { Total: number, Placers: { [Player]: number }, ExpiresAt: number }

local bounties: { [Player]: Bounty } = {}
local kills: { [Player]: { [Player]: { number } } } = {} -- killer -> victim -> times
local rivals: { [Player]: { [Player]: boolean } } = {}
local pairPaidAt: { [string]: number } = {}
local offers: { [Player]: { [Player]: boolean } } = {} -- rookie -> mentors offering
local granting = false
local bountyClaimed: Signal.Signal<Player, Player, number> = Signal.new()
local rivalry: Signal.Signal<Player, Player> = Signal.new()

local SocialService = {}
SocialService.Name = "SocialService"
SocialService.Dependencies = {
	"CombatService",
	"CrewService",
	"DataService",
	"EconomyService",
	"MonetizationService",
	"PlayerSessionService",
	"RankService",
	"WantedService",
}
-- (claimer, target, amount)
SocialService.BountyClaimed = bountyClaimed
-- (a, b) when two players become rivals
SocialService.Rivalry = rivalry

local function notify(player: Player, kind: "Info" | "Success" | "Warning", text: string)
	Net.Notify.Fire(player, { Kind = kind, Text = text })
end

local function totalRep(player: Player): number
	local data = DataService.Get(player)
	return if data then data.Rep.Criminal + data.Rep.Police + data.Rep.Driver else 0
end

local function bestRank(player: Player): number
	local data = DataService.Get(player)
	if not data then
		return 0
	end
	return math.max(Economy.RankForRep(data.Rep.Criminal), Economy.RankForRep(data.Rep.Police), Economy.RankForRep(data.Rep.Driver))
end

local function isRookie(player: Player): boolean
	return totalRep(player) < Social.Mentor.RookieMaxRep
end

local function mentorOf(player: Player): Player?
	local data = DataService.Get(player)
	if not data or data.MentorUserId == 0 then
		return nil
	end
	return Players:GetPlayerByUserId(data.MentorUserId)
end

local function menteesOf(mentor: Player): { Player }
	local list: { Player } = {}
	for _, other in Players:GetPlayers() do
		local data = DataService.Get(other)
		if data and data.MentorUserId == mentor.UserId then
			table.insert(list, other)
		end
	end
	return list
end

local function entry(player: Player, value: number): Net.PersonEntry
	return { UserId = player.UserId, Name = string.sub(player.DisplayName, 1, 32), Value = value }
end

local function send(player: Player)
	if player.Parent ~= Players then
		return
	end
	local data = DataService.Get(player)
	if not data then
		return
	end
	local bountyList: { Net.PersonEntry } = {}
	for target, bounty in bounties do
		if #bountyList < 32 then
			table.insert(bountyList, entry(target, bounty.Total))
		end
	end
	table.sort(bountyList, function(a: Net.PersonEntry, b: Net.PersonEntry): boolean
		return a.Value > b.Value
	end)
	local rivalList: { Net.PersonEntry } = {}
	for other in rivals[player] or {} do
		if #rivalList < 16 then
			table.insert(rivalList, entry(other, 0))
		end
	end
	local mentor = mentorOf(player)
	local mentees: { Net.PersonEntry } = {}
	for _, mentee in menteesOf(player) do
		table.insert(mentees, entry(mentee, totalRep(mentee)))
	end
	local offerList: { Net.PersonEntry } = {}
	for offerer in offers[player] or {} do
		if #offerList < 8 then
			table.insert(offerList, entry(offerer, bestRank(offerer)))
		end
	end
	local rookies: { Net.PersonEntry } = {}
	if bestRank(player) >= Social.Mentor.VeteranMinRank then
		for _, other in Players:GetPlayers() do
			local otherData = DataService.Get(other)
			if other ~= player and otherData and otherData.MentorUserId == 0 and isRookie(other) and #rookies < 32 then
				table.insert(rookies, entry(other, totalRep(other)))
			end
		end
	end
	Net.SocialUpdate.Fire(player, {
		Bounties = bountyList,
		Rivals = rivalList,
		Mentor = if mentor then entry(mentor, bestRank(mentor)) else nil,
		Mentees = mentees,
		Offers = offerList,
		Rookies = rookies,
		Graduates = math.clamp(data.MentorGraduates, 0, 65535),
		Rookie = data.MentorUserId == 0 and isRookie(player),
	})
end

local function sendAll()
	for _, player in Players:GetPlayers() do
		send(player)
	end
end

-- ── Bounties ─────────────────────────────────────────────────────────
local function refund(target: Player, reason: string)
	local bounty = bounties[target]
	if not bounty then
		return
	end
	bounties[target] = nil
	if target.Parent == Players then
		target:SetAttribute("Bounty", nil)
	end
	for placer, amount in bounty.Placers do
		if placer.Parent == Players then
			EconomyService.Add(placer, "Cash", amount, "BountyRefund")
			notify(placer, "Info", `Bounty on {target.DisplayName} {reason} — ${amount} refunded`)
		end
	end
end

local function place(player: Player, request: Net.BountyRequest)
	local target = Players:GetPlayerByUserId(request.Target)
	local amount = math.floor(request.Amount)
	if not target or target == player then
		return
	end
	local settings = Social.Bounty
	if amount < settings.Min or amount > settings.Max then
		return notify(player, "Warning", `Bounties are ${settings.Min}–${settings.Max}`)
	end
	local crew = CrewService.GetCrewId(player)
	if crew and crew == CrewService.GetCrewId(target) then
		return notify(player, "Warning", "You can't put a bounty on your own crew")
	end
	if not EconomyService.Spend(player, "Cash", amount, "BountyPlace") then
		return notify(player, "Warning", "Not enough clean cash")
	end
	local bounty = bounties[target] or { Total = 0, Placers = {}, ExpiresAt = 0 }
	bounty.Total += amount
	bounty.Placers[player] = (bounty.Placers[player] or 0) + amount
	bounty.ExpiresAt = os.clock() + settings.DurationSeconds
	bounties[target] = bounty
	target:SetAttribute("Bounty", bounty.Total)
	notify(player, "Success", `Bounty placed on {target.DisplayName}`)
	notify(target, "Warning", `Someone put a ${bounty.Total} bounty on your head`)
	log:Info(`{player.Name} placed {amount} on {target.Name}`)
	sendAll()
end

local function claimBounty(target: Player, claimer: Player)
	local bounty = bounties[target]
	if not bounty or claimer == target or bounty.Placers[claimer] then
		return
	end
	local crew = CrewService.GetCrewId(target)
	if crew and crew == CrewService.GetCrewId(claimer) then
		return
	end
	bounties[target] = nil
	target:SetAttribute("Bounty", nil)
	EconomyService.Add(claimer, "Cash", bounty.Total, "BountyClaim")
	notify(claimer, "Success", `Bounty collected on {target.DisplayName}: +${bounty.Total}`)
	notify(target, "Warning", `{claimer.DisplayName} collected the bounty on you`)
	bountyClaimed:Fire(claimer, target, bounty.Total)
	sendAll()
end

-- ── Rivalries ───────────────────────────────────────────────────────
local function recentKills(killer: Player, victim: Player, now: number): number
	local list = kills[killer] and kills[killer][victim]
	if not list then
		return 0
	end
	local count = 0
	for _, at in list do
		if now - at <= Social.Rival.WindowSeconds then
			count += 1
		end
	end
	return count
end

local function pairKey(a: Player, b: Player): string
	return if a.UserId < b.UserId then `{a.UserId}:{b.UserId}` else `{b.UserId}:{a.UserId}`
end

local function onKill(victim: Player, killer: Player)
	local settings = Social.Rival
	local now = os.clock()
	kills[killer] = kills[killer] or {}
	local list = kills[killer][victim] or {}
	table.insert(list, now)
	while #list > 8 do
		table.remove(list, 1)
	end
	kills[killer][victim] = list

	local key = pairKey(killer, victim)
	local paidRecently = now - (pairPaidAt[key] or -math.huge) < settings.PairCooldownSeconds
	local isRival = rivals[killer] ~= nil and rivals[killer][victim] == true
	if isRival and not paidRecently then
		pairPaidAt[key] = now
		EconomyService.Add(killer, "Cash", settings.RivalKillCash, "RivalKill")
		notify(killer, "Success", `Rival down: {victim.DisplayName} (+${settings.RivalKillCash})`)
	elseif not paidRecently then
		-- Revenge: the victim had taken you down recently.
		local theirs = kills[victim] and kills[victim][killer]
		local last = theirs and theirs[#theirs]
		if last and now - last <= settings.RevengeSeconds then
			pairPaidAt[key] = now
			EconomyService.Add(killer, "Cash", settings.RevengeCash, "Revenge")
			notify(killer, "Success", `Revenge on {victim.DisplayName} (+${settings.RevengeCash})`)
		end
	end

	if not isRival and recentKills(killer, victim, now) >= settings.KillsEach and recentKills(victim, killer, now) >= settings.KillsEach then
		rivals[killer] = rivals[killer] or {}
		rivals[victim] = rivals[victim] or {}
		rivals[killer][victim] = true
		rivals[victim][killer] = true
		notify(killer, "Warning", `{victim.DisplayName} is now your rival`)
		notify(victim, "Warning", `{killer.DisplayName} is now your rival`)
		rivalry:Fire(killer, victim)
		send(killer)
		send(victim)
	end
end

-- ── Mentoring ───────────────────────────────────────────────────────
local function graduate(rookie: Player)
	local settings = Social.Mentor
	local data = DataService.Get(rookie)
	if not data or data.MentorUserId == 0 then
		return
	end
	local mentorId = data.MentorUserId
	DataService.Update(rookie, function(profile)
		profile.MentorUserId = 0
	end)
	EconomyService.Add(rookie, "Cash", settings.GraduateRookieCash, "MentorGraduate")
	notify(rookie, "Success", `You graduated! +${settings.GraduateRookieCash}`)
	local mentor = Players:GetPlayerByUserId(mentorId)
	if mentor then
		EconomyService.Add(mentor, "Cash", settings.GraduateMentorCash, "MentorGraduate")
		DataService.Update(mentor, function(profile)
			profile.MentorGraduates += 1
		end)
		MonetizationService.GrantBadge(mentor, settings.Badge)
		notify(mentor, "Success", `{rookie.DisplayName} graduated! +${settings.GraduateMentorCash}`)
		send(mentor)
	end
	send(rookie)
end

local function onRep(player: Player, track: Economy.RepTrack, amount: number)
	if granting then
		return
	end
	local data = DataService.Get(player)
	if not data or data.MentorUserId == 0 then
		return
	end
	local settings = Social.Mentor
	local mentor = mentorOf(player)
	if mentor then
		local cash = math.floor(amount * settings.MentorCashPerRep)
		if cash > 0 then
			EconomyService.Add(mentor, "Cash", cash, "MentorShare")
		end
		granting = true
		RankService.AddRep(player, track, amount * settings.RookieRepBonus)
		granting = false
	end
	if totalRep(player) >= settings.GraduateRep then
		graduate(player)
	end
end

local function onMentor(player: Player, request: Net.MentorRequest)
	local settings = Social.Mentor
	local other = Players:GetPlayerByUserId(request.Target)
	local op = request.Op
	if op == "Offer" then
		if not other or other == player then
			return
		end
		local otherData = DataService.Get(other)
		if bestRank(player) < settings.VeteranMinRank then
			return notify(player, "Warning", `Mentors need rank {settings.VeteranMinRank} on any track`)
		end
		if not otherData or otherData.MentorUserId ~= 0 or not isRookie(other) then
			return notify(player, "Warning", "They aren't looking for a mentor")
		end
		if #menteesOf(player) >= settings.MaxMentees then
			return notify(player, "Warning", `You can mentor {settings.MaxMentees} rookies at once`)
		end
		offers[other] = offers[other] or {}
		offers[other][player] = true
		notify(other, "Info", `{player.DisplayName} offered to mentor you — check Social on your phone`)
		notify(player, "Success", `Offer sent to {other.DisplayName}`)
		send(other)
	elseif op == "Accept" then
		if not other or not (offers[player] and offers[player][other]) then
			return
		end
		offers[player] = nil
		if #menteesOf(other) >= settings.MaxMentees then
			return notify(player, "Warning", "That mentor is fully booked")
		end
		DataService.Update(player, function(profile)
			profile.MentorUserId = other.UserId
		end)
		notify(player, "Success", `{other.DisplayName} is now your mentor`)
		notify(other, "Success", `{player.DisplayName} accepted your mentorship`)
		send(player)
		send(other)
	elseif op == "Decline" then
		if other and offers[player] then
			offers[player][other] = nil
		end
		send(player)
	elseif op == "End" then
		local data = DataService.Get(player)
		if data and data.MentorUserId ~= 0 then
			local mentor = mentorOf(player)
			DataService.Update(player, function(profile)
				profile.MentorUserId = 0
			end)
			if mentor then
				send(mentor)
			end
		elseif other then
			-- Mentor ending with a mentee.
			local otherData = DataService.Get(other)
			if otherData and otherData.MentorUserId == player.UserId then
				DataService.Update(other, function(profile)
					profile.MentorUserId = 0
				end)
				send(other)
			end
		end
		send(player)
	end
end

function SocialService.GetBounty(player: Player): number
	local bounty = bounties[player]
	return if bounty then bounty.Total else 0
end

function SocialService:Start()
	Net.BountyPlace.On(function(player, request)
		if limiter:Allow(player) then
			place(player, request)
		end
	end)
	Net.MentorAction.On(function(player, request)
		if limiter:Allow(player) then
			onMentor(player, request)
		end
	end)
	WantedService.Arrested:Connect(function(suspect: Player, officer: Player?, _stars: number)
		if officer then
			claimBounty(suspect, officer)
		end
	end)
	CombatService.Killed:Connect(function(victim: Player, killer: Player?)
		if killer and killer ~= victim then
			claimBounty(victim, killer)
			onKill(victim, killer)
		end
	end)
	RankService.RepAdded:Connect(onRep)
	PlayerSessionService.ClientReady:Connect(function(session)
		task.spawn(function()
			if DataService.WaitFor(session.Player) then
				sendAll()
			end
		end)
	end)
	PlayerSessionService.SessionEnding:Connect(function(session)
		local player = session.Player
		refund(player, "lapsed (they left)")
		-- Bounties this player placed stay live (the cash is already spent); if they
		-- expire, only placers still online are refunded.
		kills[player] = nil
		for _, list in kills do
			list[player] = nil
		end
		rivals[player] = nil
		for _, set in rivals do
			set[player] = nil
		end
		offers[player] = nil
		for _, set in offers do
			set[player] = nil
		end
		task.defer(sendAll)
	end)
	task.spawn(function()
		while true do
			task.wait(15)
			local now = os.clock()
			for target, bounty in bounties do
				if now >= bounty.ExpiresAt then
					refund(target, "expired")
					sendAll()
				end
			end
		end
	end)
	log:Info("ready")
end

return SocialService
