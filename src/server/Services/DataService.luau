--!strict
--[[
	DataService — session-locked player profiles (ProfileStore).
	Characters are not spawned until data is loaded (TeamService listens to Loaded).
	In Studio without API access ProfileStore transparently uses a mock store.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local Data = require(ReplicatedStorage.Shared.Types.Data)
local Logger = require(ReplicatedStorage.Shared.Core.Logger)
local Signal = require(ReplicatedStorage.Shared.Core.Signal)
local ProfileStore = require(ServerScriptService.ServerPackages.ProfileStore)
local Migrations = require(script.Parent.Parent.Data.Migrations)
local Template = require(script.Parent.Parent.Data.Template)
local PlayerSessionService = require(script.Parent.PlayerSessionService)

local log = Logger.new("DataService")

type Profile = ProfileStore.Profile<Data.PlayerData>

local store = ProfileStore.New("PlayerData_v1", Template.Template :: any)
local profiles: { [Player]: Profile } = {}

local loaded: Signal.Signal<Player, Data.PlayerData> = Signal.new()
local changed: Signal.Signal<Player> = Signal.new()

local DataService = {}
DataService.Name = "DataService"
DataService.Dependencies = { "PlayerSessionService" }
DataService.Loaded = loaded
-- Fired whenever a service mutates data (StateService replicates on this).
DataService.Changed = changed

function DataService.Get(player: Player): Data.PlayerData?
	local profile = profiles[player]
	return if profile then (profile.Data :: any) :: Data.PlayerData else nil
end

function DataService.IsLoaded(player: Player): boolean
	return profiles[player] ~= nil
end

-- Yields until the player's data loads (or they leave). Returns nil if they left.
function DataService.WaitFor(player: Player): Data.PlayerData?
	while player.Parent == Players and not profiles[player] do
		task.wait(0.1)
	end
	return DataService.Get(player)
end

-- Mutate through here so replication and auditing stay consistent.
function DataService.Update(player: Player, mutator: (data: Data.PlayerData) -> ()): boolean
	local data = DataService.Get(player)
	if not data then
		return false
	end
	mutator(data)
	changed:Fire(player)
	return true
end

function DataService.MarkChanged(player: Player)
	changed:Fire(player)
end

local function loadProfile(player: Player)
	local profile = store:StartSessionAsync(`Player_{player.UserId}`, {
		Cancel = function()
			return player.Parent ~= Players
		end,
	} :: any)

	if not profile then
		if player.Parent == Players then
			player:Kick("Your data could not be loaded. Please rejoin.")
		end
		return
	end

	profile:AddUserId(player.UserId)
	profile:Reconcile()
	Migrations.Migrate(profile.Data :: any, Template.CurrentSchema)

	profile.OnSessionEnd:Connect(function()
		profiles[player] = nil
		if player.Parent == Players then
			player:Kick("Your data session ended (joined another server?). Please rejoin.")
		end
	end)

	if player.Parent ~= Players then
		profile:EndSession()
		return
	end

	profiles[player] = profile
	log:Debug(`loaded {player.Name}`)
	loaded:Fire(player, (profile.Data :: any) :: Data.PlayerData)
	changed:Fire(player)
end

function DataService:Init()
	PlayerSessionService.SessionStarted:Connect(function(session)
		loadProfile(session.Player)
	end)
	PlayerSessionService.SessionEnding:Connect(function(session)
		local profile = profiles[session.Player]
		if profile then
			profiles[session.Player] = nil
			profile:EndSession()
		end
	end)
end

return DataService
