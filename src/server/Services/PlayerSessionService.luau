--!strict
--[[
	PlayerSessionService — authoritative per-player session lifecycle.
	Owns one Cleaner per player; any per-player state elsewhere should hang off
	GetCleaner(player) so it is released automatically on leave.

	Other services: connect to SessionStarted / SessionEnding / ClientReady in Init.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Cleanup = require(ReplicatedStorage.Shared.Core.Cleanup)
local Logger = require(ReplicatedStorage.Shared.Core.Logger)
local Signal = require(ReplicatedStorage.Shared.Core.Signal)
local Net = require(script.Parent.Parent.Net)

local log = Logger.new("PlayerSessionService")

export type Platform = "Keyboard" | "Gamepad" | "Touch"

export type Session = {
	Player: Player,
	Cleaner: Cleanup.Cleaner,
	JoinedAt: number,
	Platform: Platform?,
	ClientReady: boolean,
}

local sessions: { [Player]: Session } = {}

local sessionStarted: Signal.Signal<Session> = Signal.new()
local sessionEnding: Signal.Signal<Session> = Signal.new()
local clientReady: Signal.Signal<Session> = Signal.new()

local PlayerSessionService = {}
PlayerSessionService.Name = "PlayerSessionService"
PlayerSessionService.SessionStarted = sessionStarted
PlayerSessionService.SessionEnding = sessionEnding
PlayerSessionService.ClientReady = clientReady

function PlayerSessionService.GetSession(player: Player): Session?
	return sessions[player]
end

-- Errors if the player has no session: callers should only act on players in-game.
function PlayerSessionService.GetCleaner(player: Player): Cleanup.Cleaner
	local session = sessions[player]
	if not session then
		error(`No session for {player.Name}`, 2)
	end
	return session.Cleaner
end

function PlayerSessionService.GetSessions(): { [Player]: Session }
	return sessions
end

local function onPlayerAdded(player: Player)
	if sessions[player] then
		return
	end
	local session: Session = {
		Player = player,
		Cleaner = Cleanup.new(),
		JoinedAt = workspace:GetServerTimeNow(),
		Platform = nil,
		ClientReady = false,
	}
	sessions[player] = session
	sessionStarted:Fire(session)
end

local function onPlayerRemoving(player: Player)
	local session = sessions[player]
	if not session then
		return
	end
	sessionEnding:Fire(session)
	-- Defer so SessionEnding handlers (e.g. data release in Phase 1) run before cleanup.
	task.defer(function()
		sessions[player] = nil
		session.Cleaner:Destroy()
	end)
end

local function onClientReady(player: Player, info: { Platform: Platform })
	local session = sessions[player]
	-- Ignore unknown players and duplicates (one handshake per session).
	if not session or session.ClientReady then
		return
	end
	session.ClientReady = true
	session.Platform = info.Platform
	log:Debug(`{player.Name} client ready ({info.Platform})`)
	clientReady:Fire(session)

	if RunService:IsStudio() then
		Net.Notify.Fire(player, { Kind = "Info", Text = "Welcome to Port Solara (dev build)" })
	end
end

function PlayerSessionService:Start()
	Net.ClientReady.On(onClientReady)
	Players.PlayerAdded:Connect(onPlayerAdded)
	Players.PlayerRemoving:Connect(onPlayerRemoving)
	for _, player in Players:GetPlayers() do
		onPlayerAdded(player)
	end
end

return PlayerSessionService
