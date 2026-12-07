--!strict
--[[
	CrewWarService — sanctioned crew vs crew fights inside one server (Config/Crews.War).
	A Leader/Officer declares on another crew with enough members online (Net.CrewWarDeclare).
	While at war: damage between the two crews is not a crime (CombatService exemption),
	each kill scores 1 and drops turf points in the victim's district. When time runs out
	the higher score wins cash, rep and turf. Player attributes for the HUD/phone:
	WarEnemy (crew name), WarEndsAt (server time), WarScore ("us-them").
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Crews = require(ReplicatedStorage.Shared.Config.Crews)
local Logger = require(ReplicatedStorage.Shared.Core.Logger)
local CombatService = require(script.Parent.CombatService)
local CrewService = require(script.Parent.CrewService)
local EconomyService = require(script.Parent.EconomyService)
local PlayerSessionService = require(script.Parent.PlayerSessionService)
local RankService = require(script.Parent.RankService)
local TurfService = require(script.Parent.TurfService)
local Net = require(script.Parent.Parent.Net)

local log = Logger.new("CrewWar")
local War = Crews.War

type WarState = { A: string, B: string, Scores: { [string]: number }, EndsAt: number }

local wars: { WarState } = {}
local cooldowns: { [string]: number } = {}

local CrewWarService = {}
CrewWarService.Name = "CrewWarService"
CrewWarService.Dependencies = { "CombatService", "CrewService", "EconomyService", "PlayerSessionService", "RankService", "TurfService" }

local function notify(player: Player, kind: "Info" | "Success" | "Warning" | "Danger", text: string)
	Net.Notify.Fire(player, { Kind = kind, Text = text })
end

local function pairKey(a: string, b: string): string
	return if a < b then `{a}|{b}` else `{b}|{a}`
end

local function warOf(crewId: string?): WarState?
	if not crewId then
		return nil
	end
	for _, war in wars do
		if war.A == crewId or war.B == crewId then
			return war
		end
	end
	return nil
end

local function enemyOf(war: WarState, crewId: string): string
	return if war.A == crewId then war.B else war.A
end

function CrewWarService.AtWar(a: Player, b: Player): boolean
	local crewA, crewB = CrewService.GetCrewId(a), CrewService.GetCrewId(b)
	if not crewA or not crewB or crewA == crewB then
		return false
	end
	local war = warOf(crewA)
	return war ~= nil and enemyOf(war, crewA) == crewB
end

local function publish(war: WarState?)
	for _, player in Players:GetPlayers() do
		local crewId = CrewService.GetCrewId(player)
		local current = warOf(crewId)
		if crewId and current and (war == nil or current == war) then
			local enemy = enemyOf(current, crewId)
			player:SetAttribute("WarEnemy", CrewService.GetName(enemy))
			player:SetAttribute("WarEndsAt", current.EndsAt)
			player:SetAttribute("WarScore", `{current.Scores[crewId] or 0}-{current.Scores[enemy] or 0}`)
		elseif not current then
			player:SetAttribute("WarEnemy", nil)
			player:SetAttribute("WarEndsAt", nil)
			player:SetAttribute("WarScore", nil)
		end
	end
end

local function finish(war: WarState)
	local index = table.find(wars, war)
	if index then
		table.remove(wars, index)
	end
	local scoreA, scoreB = war.Scores[war.A] or 0, war.Scores[war.B] or 0
	local winner = if scoreA > scoreB then war.A elseif scoreB > scoreA then war.B else nil
	local names = `{CrewService.GetName(war.A)} {scoreA} – {scoreB} {CrewService.GetName(war.B)}`
	for _, crewId in { war.A, war.B } do
		for _, member in CrewService.GetOnlineMembers(crewId) do
			if winner == nil then
				notify(member, "Info", `Crew war drawn: {names}`)
			elseif crewId == winner then
				notify(member, "Success", `Crew war won! {names}`)
			else
				notify(member, "Danger", `Crew war lost: {names}`)
			end
		end
	end
	if winner then
		local members = CrewService.GetOnlineMembers(winner)
		local share = math.max(1, math.floor(War.WinnerTurfPoints / math.max(1, #members)))
		for _, member in members do
			EconomyService.Add(member, "Cash", War.WinnerCashEach, "CrewWarWin")
			RankService.AddRep(member, "Criminal", War.WinnerRep)
			local character = member.Character
			local root = character and character:FindFirstChild("HumanoidRootPart")
			if root and root:IsA("BasePart") then
				TurfService.AddPoints(member, root.Position, share)
			end
		end
	end
	publish(nil)
	log:Info(`war ended {names}`)
end

local function onDeclare(player: Player, targetCrew: string)
	local crewId = CrewService.GetCrewId(player)
	local record = crewId and CrewService.GetRecord(crewId)
	if not crewId or not record then
		notify(player, "Warning", "Join a crew first")
		return
	end
	local role = record.Members[tostring(player.UserId)]
	if role ~= "Leader" and role ~= "Officer" then
		notify(player, "Warning", "Only leaders and officers can declare war")
		return
	end
	if targetCrew == crewId or not CrewService.GetRecord(targetCrew) then
		return
	end
	if warOf(crewId) or warOf(targetCrew) then
		notify(player, "Warning", "One of the crews is already at war")
		return
	end
	if #CrewService.GetOnlineMembers(crewId) < War.MinOnline or #CrewService.GetOnlineMembers(targetCrew) < War.MinOnline then
		notify(player, "Warning", `Both crews need {War.MinOnline}+ members online`)
		return
	end
	local key = pairKey(crewId, targetCrew)
	local readyAt = cooldowns[key] or 0
	if os.clock() < readyAt then
		notify(player, "Warning", `Truce holds for {math.ceil((readyAt - os.clock()) / 60)} more min`)
		return
	end
	cooldowns[key] = os.clock() + War.PairCooldownSeconds
	local war: WarState = {
		A = crewId,
		B = targetCrew,
		Scores = { [crewId] = 0, [targetCrew] = 0 },
		EndsAt = workspace:GetServerTimeNow() + War.DurationSeconds,
	}
	table.insert(wars, war)
	publish(war)
	for _, side in { crewId, targetCrew } do
		for _, member in CrewService.GetOnlineMembers(side) do
			notify(member, "Danger", `CREW WAR: {CrewService.GetName(crewId)} vs {CrewService.GetName(targetCrew)} — {War.DurationSeconds // 60} min`)
		end
	end
	task.delay(War.DurationSeconds, function()
		if table.find(wars, war) then
			finish(war)
		end
	end)
	log:Info(`{player.Name} declared {crewId} vs {targetCrew}`)
end

local function onKilled(victim: Player, killer: Player?)
	if not killer or not CrewWarService.AtWar(killer, victim) then
		return
	end
	local crewId = CrewService.GetCrewId(killer)
	local war = warOf(crewId)
	if not crewId or not war then
		return
	end
	war.Scores[crewId] = (war.Scores[crewId] or 0) + 1
	local character = victim.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if root and root:IsA("BasePart") then
		TurfService.AddPoints(killer, root.Position, War.TurfPointsPerKill)
	end
	publish(war)
end

function CrewWarService:Init() end

function CrewWarService:Start()
	Net.CrewWarDeclare.On(onDeclare)
	CombatService.AddCrimeExemption(CrewWarService.AtWar)
	CombatService.Killed:Connect(onKilled)
	CrewService.CrewChanged:Connect(function(_player: Player, _crewId: string)
		publish(nil)
	end)
	PlayerSessionService.ClientReady:Connect(function(_session)
		publish(nil)
	end)
end

return CrewWarService
