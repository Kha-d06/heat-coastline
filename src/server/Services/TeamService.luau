--!strict
--[[
	TeamService — Criminal / Police teams, spawning and respawning.
	CharacterAutoLoads is off: characters spawn only after data loads.
	Switching to Police is refused while wanted (Stars > 0), carrying loot, or over the police cap.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Teams = game:GetService("Teams")

local Game = require(ReplicatedStorage.Shared.Config.Game)
local Logger = require(ReplicatedStorage.Shared.Core.Logger)
local Signal = require(ReplicatedStorage.Shared.Core.Signal)
local RateLimiter = require(ReplicatedStorage.Shared.Util.RateLimiter)
local DataService = require(script.Parent.DataService)
local StateService = require(script.Parent.StateService)
local Net = require(script.Parent.Parent.Net)

local log = Logger.new("TeamService")

export type TeamName = "Criminal" | "Police"

local RESPAWN_SECONDS = 6

local teamObjects: { [TeamName]: Team } = {}
local limiter = RateLimiter.new(2, 0.2)
local teamChanged: Signal.Signal<Player, TeamName> = Signal.new()
local characterSpawned: Signal.Signal<Player, Model> = Signal.new()

local TeamService = {}
TeamService.Name = "TeamService"
TeamService.Dependencies = { "DataService", "StateService" }
TeamService.TeamChanged = teamChanged
TeamService.CharacterSpawned = characterSpawned

local function ensureTeam(name: string, color: BrickColor): Team
	local existing = Teams:FindFirstChild(name)
	if existing and existing:IsA("Team") then
		return existing
	end
	local team = Instance.new("Team")
	team.Name = name
	team.TeamColor = color
	team.AutoAssignable = false
	team.Parent = Teams
	return team
end

function TeamService.GetTeam(player: Player): TeamName?
	if player.Team == teamObjects.Police then
		return "Police"
	elseif player.Team == teamObjects.Criminal then
		return "Criminal"
	end
	return nil
end

function TeamService.IsPolice(player: Player): boolean
	return player.Team == teamObjects.Police
end

function TeamService.IsCriminal(player: Player): boolean
	return player.Team == teamObjects.Criminal
end

function TeamService.GetPlayers(team: TeamName): { Player }
	return teamObjects[team]:GetPlayers()
end

function TeamService.Spawn(player: Player)
	if player.Parent == Players and DataService.IsLoaded(player) then
		task.spawn(function()
			local ok, err = pcall(function()
				player:LoadCharacterAsync()
			end)
			if not ok then
				log:Warn(`spawn failed for {player.Name}: {err}`)
			end
		end)
	end
end

function TeamService.Respawn(player: Player, delaySeconds: number?)
	task.delay(delaySeconds or RESPAWN_SECONDS, TeamService.Spawn, player)
end

function TeamService.CanJoin(player: Player, team: TeamName): (boolean, string?)
	if TeamService.GetTeam(player) == team then
		return false, "Already on that team"
	end
	if team == "Police" then
		local stars = player:GetAttribute("Stars")
		if type(stars) == "number" and stars > 0 then
			return false, "Lose your wanted level first"
		end
		if StateService.GetTransient(player).DuffelValue > 0 then
			return false, "Stash or fence your loot first"
		end
		local police = #teamObjects.Police:GetPlayers()
		local total = math.max(1, #Players:GetPlayers())
		if (police + 1) / total > Game.PoliceMaxShare and police >= 1 then
			return false, "Police force is full"
		end
	end
	return true, nil
end

function TeamService.SetTeam(player: Player, team: TeamName, respawn: boolean)
	player.Team = teamObjects[team]
	player:SetAttribute("Team", team)
	teamChanged:Fire(player, team)
	if respawn then
		TeamService.Spawn(player)
	end
end

local function onCharacterAdded(player: Player, character: Model)
	local humanoid = character:WaitForChild("Humanoid", 10)
	if humanoid and humanoid:IsA("Humanoid") then
		humanoid.Died:Once(function()
			-- CombatService may already have scheduled a custom respawn (e.g. arrest).
			if not player:GetAttribute("RespawnHandled") then
				TeamService.Respawn(player)
			end
			player:SetAttribute("RespawnHandled", nil)
		end)
	end
	characterSpawned:Fire(player, character)
end

function TeamService:Init()
	Players.CharacterAutoLoads = false
	teamObjects.Criminal = ensureTeam("Criminals", BrickColor.new("Hot pink"))
	teamObjects.Police = ensureTeam("Police", BrickColor.new("Bright blue"))

	DataService.Loaded:Connect(function(player)
		player.CharacterAdded:Connect(function(character)
			onCharacterAdded(player, character)
		end)
		TeamService.SetTeam(player, "Criminal", true)
	end)
end

function TeamService:Start()
	Net.RequestTeam.On(function(player, choice)
		if not limiter:Allow(player) then
			return
		end
		local ok, reason = TeamService.CanJoin(player, choice)
		if not ok then
			Net.Notify.Fire(player, { Kind = "Warning", Text = reason or "Can't switch team" })
			return
		end
		log:Debug(`{player.Name} -> {choice}`)
		TeamService.SetTeam(player, choice, true)
	end)
end

return TeamService
