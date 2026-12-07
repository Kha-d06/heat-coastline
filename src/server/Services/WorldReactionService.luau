--!strict
--[[
	WorldReactionService — the city notices what players do (Config/Reactions).
	News headlines (Net.NewsFlash + backlog for late joiners), per-district crime heat with
	a half-life (ReplicatedStorage DistrictHeat_<District>), police patrol pay and a
	detection bonus in hot districts, and protection money for crews holding turf.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Events = require(ReplicatedStorage.Shared.Config.Events)
local Racing = require(ReplicatedStorage.Shared.Config.Racing)
local Reactions = require(ReplicatedStorage.Shared.Config.Reactions)
local Social = require(ReplicatedStorage.Shared.Config.Social)
local Regions = require(ReplicatedStorage.Shared.Config.World.Regions)
local Logger = require(ReplicatedStorage.Shared.Core.Logger)
local Crime = require(ReplicatedStorage.Shared.Types.Crime)
local ActivityService = require(script.Parent.ActivityService)
local CrewService = require(script.Parent.CrewService)
local CrimeService = require(script.Parent.CrimeService)
local EconomyService = require(script.Parent.EconomyService)
local EventService = require(script.Parent.EventService)
local HeistService = require(script.Parent.HeistService)
local PlayerSessionService = require(script.Parent.PlayerSessionService)
local RaceService = require(script.Parent.RaceService)
local RegionService = require(script.Parent.RegionService)
local SocialService = require(script.Parent.SocialService)
local TeamService = require(script.Parent.TeamService)
local TurfService = require(script.Parent.TurfService)
local WantedService = require(script.Parent.WantedService)
local Net = require(script.Parent.Parent.Net)

local log = Logger.new("WorldReaction")

local backlog: { Net.NewsItem } = {}
local heat: { [string]: number } = {}
local announcedHot: { [string]: boolean } = {}
local patrolSeconds: { [Player]: number } = {}
local districtNames: { [string]: string } = {}
for _, region in Regions do
	for _, district in region.Districts do
		districtNames[district.Id] = district.DisplayName
		heat[district.Id] = 0
	end
end

local WorldReactionService = {}
WorldReactionService.Name = "WorldReactionService"
WorldReactionService.Dependencies = {
	"ActivityService",
	"CrewService",
	"CrimeService",
	"EconomyService",
	"EventService",
	"HeistService",
	"PlayerSessionService",
	"RaceService",
	"RegionService",
	"SocialService",
	"TeamService",
	"TurfService",
	"WantedService",
}

function WorldReactionService.Headline(text: string)
	local item: Net.NewsItem = { Text = string.sub(text, 1, 96), At = workspace:GetServerTimeNow() }
	table.insert(backlog, item)
	while #backlog > Reactions.News.Backlog do
		table.remove(backlog, 1)
	end
	for _, player in Players:GetPlayers() do
		Net.NewsFlash.Fire(player, item)
	end
end

function WorldReactionService.GetHeat(district: string): number
	return heat[district] or 0
end

local function publish(district: string)
	ReplicatedStorage:SetAttribute(`DistrictHeat_{district}`, math.floor(heat[district] or 0))
end

local function onCrime(event: Crime.CrimeEvent)
	local weight = (Reactions.CrimeHeat :: any)[event.Kind] :: number?
	if not weight then
		return
	end
	local _, district = RegionService.GetAt(event.Position)
	if district == "" or heat[district] == nil then
		return
	end
	heat[district] = math.min(Reactions.MaxHeat, heat[district] + weight)
	publish(district)
	if heat[district] >= Reactions.HotThreshold and not announcedHot[district] then
		announcedHot[district] = true
		WorldReactionService.Headline(`Crime wave in {districtNames[district]} — police step up patrols`)
	end
end

local function decay(dt: number)
	local factor = 0.5 ^ (dt / Reactions.HalfLifeSeconds)
	for district, value in heat do
		local nextValue = value * factor
		if nextValue < 0.5 then
			nextValue = 0
		end
		heat[district] = nextValue
		if nextValue < Reactions.HotThreshold * 0.5 then
			announcedHot[district] = nil
		end
		publish(district)
	end
end

local function districtOf(player: Player): string
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if root and root:IsA("BasePart") then
		local _, district = RegionService.GetAt(root.Position)
		return district
	end
	return ""
end

-- Police on patrol in hot districts earn pay each minute.
local function patrol(dt: number)
	local settings = Reactions.PatrolPay
	for _, officer in TeamService.GetPlayers("Police") do
		local level = heat[districtOf(officer)] or 0
		if level >= settings.MinHeat then
			local before = patrolSeconds[officer] or 0
			local after = before + dt
			patrolSeconds[officer] = after
			if math.floor(after / 60) > math.floor(before / 60) then
				local pay = math.floor(settings.PayPerMinuteAtMax * level / Reactions.MaxHeat)
				if pay > 0 then
					EconomyService.Add(officer, "Cash", pay, "HotPatrol")
					Net.Notify.Fire(officer, { Kind = "Info", Text = `Hot-zone patrol pay +${pay}` })
				end
			end
		end
	end
end

local function collectProtection()
	local settings = Reactions.Protection
	for district, name in districtNames do
		local owner = TurfService.GetOwner(district)
		if owner then
			local members = CrewService.GetOnlineMembers(owner)
			if #members > 0 then
				if (heat[district] or 0) >= Reactions.CrackdownThreshold then
					for _, member in members do
						Net.Notify.Fire(member, { Kind = "Warning", Text = `Crackdown in {name} — no protection money this time` })
					end
				else
					local share = math.floor(settings.PayPerDistrict / #members)
					for _, member in members do
						EconomyService.Add(member, "DirtyCash", share, "Protection")
						Net.Notify.Fire(member, { Kind = "Success", Text = `Protection from {name}: +${share} dirty` })
					end
				end
			end
		end
	end
end

function WorldReactionService:Init()
	for district in districtNames do
		publish(district)
	end
end

function WorldReactionService:Start()
	CrimeService.Reported:Connect(onCrime)
	WantedService.AddDetectionModifier(function(_suspect: Player, position: Vector3): number
		local _, district = RegionService.GetAt(position)
		return if (heat[district] or 0) >= Reactions.HotThreshold then Reactions.HotDetectionMultiplier else 1
	end)
	HeistService.Ended:Connect(function(site: HeistService.Site, success: boolean)
		local name = site.Definition.DisplayName
		if site.Definition.Id == "Atm" then
			return
		end
		WorldReactionService.Headline(
			if success then `Robbers got away from {name} — police still searching` else `Police foil robbery at {name}`
		)
	end)
	WantedService.Arrested:Connect(function(suspect: Player, officer: Player?, stars: number)
		if stars >= Reactions.News.ArrestMinStars then
			local by = if officer then ` by {officer.DisplayName}` else ""
			WorldReactionService.Headline(`{stars}-star fugitive {suspect.DisplayName} arrested{by}`)
		end
	end)
	EventService.Changed:Connect(function(id: string?)
		local definition = if id then Events.Definitions[id] else nil
		if definition then
			WorldReactionService.Headline(`LIVE: {definition.DisplayName} — {definition.Description}`)
		end
	end)
	RaceService.Finished:Connect(function(racer: Player, raceId: string, place: number, time: number)
		local race = Racing.Races[raceId]
		if place == 1 and race then
			WorldReactionService.Headline(`{racer.DisplayName} wins the {race.DisplayName} in {string.format("%.1f", time)}s`)
		end
	end)
	ActivityService.Finished:Connect(function(_player: Player, kind: string, headline: string)
		if kind ~= "Drag" then
			WorldReactionService.Headline(headline)
		end
	end)
	SocialService.BountyClaimed:Connect(function(claimer: Player, target: Player, amount: number)
		if amount >= Social.Bounty.HeadlineAt then
			WorldReactionService.Headline(`{claimer.DisplayName} cashes a ${amount} bounty on {target.DisplayName}`)
		end
	end)
	SocialService.Rivalry:Connect(function(a: Player, b: Player)
		WorldReactionService.Headline(`Bad blood: {a.DisplayName} and {b.DisplayName} are now rivals`)
	end)
	PlayerSessionService.ClientReady:Connect(function(session)
		for _, item in backlog do
			Net.NewsFlash.Fire(session.Player, item)
		end
	end)
	PlayerSessionService.SessionEnding:Connect(function(session)
		patrolSeconds[session.Player] = nil
	end)
	task.spawn(function()
		local protectionClock = 0
		while true do
			local dt = task.wait(5)
			decay(dt)
			patrol(dt)
			protectionClock += dt
			if protectionClock >= Reactions.Protection.IntervalSeconds then
				protectionClock = 0
				collectProtection()
			end
		end
	end)
	log:Info("ready")
end

return WorldReactionService
