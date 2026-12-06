--!strict
--[[
	AntiCheatService — server-side movement sanity + position history.
	• Flags on-foot speed / teleport violations and rubber-bands after repeated strikes.
	• Keeps a ~1.5 s ring buffer of root positions for lag-compensated hit validation (Phase 3).
	Server-initiated moves must call AuthorizeTeleport first.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Movement = require(ReplicatedStorage.Shared.Config.Movement)
local Logger = require(ReplicatedStorage.Shared.Core.Logger)
local PlayerSessionService = require(script.Parent.PlayerSessionService)

local log = Logger.new("AntiCheat")

local HISTORY_SECONDS = 1.5

type Sample = { Time: number, CFrame: CFrame }
type Track = {
	LastGood: CFrame?,
	LastTime: number,
	Strikes: number,
	GraceUntil: number,
	History: { Sample },
}

local tracks: { [Player]: Track } = {}

local AntiCheatService = {}
AntiCheatService.Name = "AntiCheatService"
AntiCheatService.Dependencies = { "PlayerSessionService" }

local function getTrack(player: Player): Track
	local track = tracks[player]
	if not track then
		local created: Track = { LastGood = nil, LastTime = 0, Strikes = 0, GraceUntil = 0, History = {} }
		tracks[player] = created
		return created
	end
	return track
end

function AntiCheatService.AuthorizeTeleport(player: Player, seconds: number?)
	local track = getTrack(player)
	track.GraceUntil = os.clock() + (seconds or 2)
	track.LastGood = nil
end

function AntiCheatService.Flag(player: Player, reason: string)
	log:Warn(`{player.Name} ({player.UserId}): {reason}`)
end

-- Root CFrame of `player` at server time `at` (nearest sample), for hit rewinding.
function AntiCheatService.GetCFrameAt(player: Player, at: number): CFrame?
	local track = tracks[player]
	if not track or #track.History == 0 then
		return nil
	end
	local best = track.History[#track.History]
	local bestDelta = math.huge
	for _, sample in track.History do
		local delta = math.abs(sample.Time - at)
		if delta < bestDelta then
			best = sample
			bestDelta = delta
		end
	end
	return best.CFrame
end

local function sample(player: Player, root: BasePart, humanoid: Humanoid, now: number, serverNow: number)
	local track = getTrack(player)

	table.insert(track.History, { Time = serverNow, CFrame = root.CFrame })
	while #track.History > 0 and serverNow - track.History[1].Time > HISTORY_SECONDS do
		table.remove(track.History, 1)
	end

	if now < track.GraceUntil or humanoid.SeatPart ~= nil or player:GetAttribute("InVehicle") then
		track.LastGood = root.CFrame
		track.LastTime = now
		track.Strikes = 0
		return
	end

	local last = track.LastGood
	if not last or now - track.LastTime < Movement.CheckInterval then
		if not last then
			track.LastGood = root.CFrame
			track.LastTime = now
		end
		return
	end

	local dt = now - track.LastTime
	local delta = root.Position - last.Position
	local horizontal = Vector3.new(delta.X, 0, delta.Z).Magnitude
	local speed = horizontal / dt

	if horizontal > Movement.TeleportThreshold or speed > Movement.MaxOnFootSpeed then
		track.Strikes += 1
		if track.Strikes >= Movement.StrikesBeforeCorrection then
			AntiCheatService.Flag(player, string.format("speed %.1f studs/s", speed))
			root.CFrame = last
			root.AssemblyLinearVelocity = Vector3.zero
			track.Strikes = 0
		end
		return
	end

	track.Strikes = math.max(0, track.Strikes - 1)
	track.LastGood = root.CFrame
	track.LastTime = now
end

function AntiCheatService:Init()
	PlayerSessionService.SessionStarted:Connect(function(session)
		local player = session.Player
		session.Cleaner:Connect(player.CharacterAdded, function()
			AntiCheatService.AuthorizeTeleport(player, 3)
			getTrack(player).History = {}
		end)
	end)
	PlayerSessionService.SessionEnding:Connect(function(session)
		tracks[session.Player] = nil
	end)
end

function AntiCheatService:Start()
	RunService.Heartbeat:Connect(function()
		local now = os.clock()
		local serverNow = workspace:GetServerTimeNow()
		for _, player in Players:GetPlayers() do
			local character = player.Character
			if character then
				local root = character:FindFirstChild("HumanoidRootPart")
				local humanoid = character:FindFirstChildOfClass("Humanoid")
				if root and root:IsA("BasePart") and humanoid and humanoid.Health > 0 then
					sample(player, root, humanoid, now, serverNow)
				end
			end
		end
	end)
end

return AntiCheatService
