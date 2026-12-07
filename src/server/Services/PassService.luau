--!strict
--[[
	PassService — the seasonal Coastline Pass (Config/Pass). Every rep gain on any track
	earns pass XP; tiers unlock rewards claimed from the phone "Pass" app. The premium
	track needs the CoastlinePass game pass (player attribute PassPremium) and is
	cosmetic-only. Progress resets when the season rolls over.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Pass = require(ReplicatedStorage.Shared.Config.Pass)
local RateLimiter = require(ReplicatedStorage.Shared.Util.RateLimiter)
local DataService = require(script.Parent.DataService)
local EconomyService = require(script.Parent.EconomyService)
local MonetizationService = require(script.Parent.MonetizationService)
local PlayerSessionService = require(script.Parent.PlayerSessionService)
local RankService = require(script.Parent.RankService)
local Net = require(script.Parent.Parent.Net)

local limiter = RateLimiter.new(6, 1)
local lastSent: { [Player]: number } = {}

local PassService = {}
PassService.Name = "PassService"
PassService.Dependencies = { "DataService", "EconomyService", "MonetizationService", "PlayerSessionService", "RankService" }

local function current(): number
	return Pass.Season(os.time())
end

-- Rolls the stored pass forward to this season if needed.
local function ensureSeason(player: Player)
	local data = DataService.Get(player)
	if data and data.Pass.Season ~= current() then
		DataService.Update(player, function(profile)
			profile.Pass = { Season = current(), Xp = 0, Claimed = {} }
		end)
	end
end

local function send(player: Player)
	local data = DataService.Get(player)
	if not data then
		return
	end
	local claimed: { string } = {}
	for keyName in data.Pass.Claimed do
		table.insert(claimed, keyName)
	end
	lastSent[player] = os.clock()
	Net.PassUpdate.Fire(player, {
		Season = current(),
		Xp = data.Pass.Xp,
		Tier = Pass.TierFor(data.Pass.Xp),
		Premium = player:GetAttribute("PassPremium") == true,
		EndsAt = Pass.SeasonEnds(os.time()),
		Claimed = claimed,
	})
end

local function grant(player: Player, reward: Pass.Reward)
	if reward.Kind == "Cash" then
		EconomyService.Add(player, "Cash", reward.Amount or 0, "PassReward")
		Net.Notify.Fire(player, { Kind = "Success", Text = `Pass reward: +${reward.Amount or 0}` })
	elseif reward.Kind == "Wrap" and reward.Id then
		MonetizationService.GrantWrap(player, reward.Id)
	elseif reward.Kind == "Badge" and reward.Id then
		MonetizationService.GrantBadge(player, reward.Id)
		Net.Notify.Fire(player, { Kind = "Success", Text = `Pass reward: {reward.Id} badge` })
	end
end

local function claim(player: Player, request: Net.PassClaimRequest)
	ensureSeason(player)
	local data = DataService.Get(player)
	local tier = Pass.Tiers[request.Tier]
	if not data or not tier then
		return
	end
	if Pass.TierFor(data.Pass.Xp) < request.Tier then
		return
	end
	local reward = if request.Premium then tier.Premium else tier.Free
	if not reward then
		return
	end
	if request.Premium and player:GetAttribute("PassPremium") ~= true then
		Net.Notify.Fire(player, { Kind = "Info", Text = "Premium rewards need the Coastline Pass" })
		return
	end
	local claimKey = `{request.Tier}{if request.Premium then "P" else "F"}`
	if data.Pass.Claimed[claimKey] then
		return
	end
	DataService.Update(player, function(profile)
		profile.Pass.Claimed[claimKey] = true
	end)
	grant(player, reward)
	send(player)
end

function PassService.AddXp(player: Player, amount: number)
	if amount <= 0 then
		return
	end
	ensureSeason(player)
	local data = DataService.Get(player)
	if not data then
		return
	end
	local before = Pass.TierFor(data.Pass.Xp)
	DataService.Update(player, function(profile)
		profile.Pass.Xp += amount
	end)
	local after = Pass.TierFor(data.Pass.Xp)
	if after > before then
		Net.Notify.Fire(player, { Kind = "Success", Text = `Coastline Pass tier {after} unlocked — claim it on your phone` })
		send(player)
	elseif os.clock() - (lastSent[player] or 0) > 10 then
		send(player)
	end
end

function PassService:Start()
	RankService.RepAdded:Connect(function(player: Player, _track, amount: number)
		PassService.AddXp(player, amount * Pass.XpPerRep)
	end)
	Net.PassClaim.On(function(player, request)
		if limiter:Allow(player) then
			claim(player, request)
		end
	end)
	PlayerSessionService.ClientReady:Connect(function(session)
		local player = session.Player
		task.spawn(function()
			if DataService.WaitFor(player) and player.Parent == Players then
				ensureSeason(player)
				send(player)
			end
		end)
		session.Cleaner:Connect(player:GetAttributeChangedSignal("PassPremium"), function()
			send(player)
		end)
	end)
	PlayerSessionService.SessionEnding:Connect(function(session)
		lastSent[session.Player] = nil
	end)
end

return PassService
