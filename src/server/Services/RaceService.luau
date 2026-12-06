--!strict
--[[
	RaceService — street racing.
	• Track races (Config/Racing.Races): RaceStart prompt (attribute RaceId) opens a lobby;
	  checkpoints are RaceCheckpoint parts with RaceId + Index. Circuits loop back to the
	  start line for each lap. Entry fees form a pot on top of the prize pool.
	• 1v1 challenges: flash headlights / honk at a driver HeadlightFlashesRequired times →
	  they get an offer (Y/N). Route = road-graph walk of RouteLengthStuds. Cash wagers are
	  escrowed; pink slips stay behind the PinkSlipWagers flag.
	• Validation: checkpoints are server-checked; a segment faster than
	  distance / (top speed × MinSegmentTimeFactor) disqualifies. Ghost start via a
	  non-colliding collision group. Racing near police / cameras reports StreetRacing.
	• Personal bests in PlayerData.RaceBest; global top-10 in an OrderedDataStore.
]]

local CollectionService = game:GetService("CollectionService")
local DataStoreService = game:GetService("DataStoreService")
local PhysicsService = game:GetService("PhysicsService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Game = require(ReplicatedStorage.Shared.Config.Game)
local LiveEvent = require(ReplicatedStorage.Shared.World.LiveEvent)
local Racing = require(ReplicatedStorage.Shared.Config.Racing)
local Tags = require(ReplicatedStorage.Shared.Config.Tags)
local Driving = require(ReplicatedStorage.Shared.Types.Driving)
local Logger = require(ReplicatedStorage.Shared.Core.Logger)
local Signal = require(ReplicatedStorage.Shared.Core.Signal)
local Format = require(ReplicatedStorage.Shared.Util.Format)
local RateLimiter = require(ReplicatedStorage.Shared.Util.RateLimiter)
local AntiCheatService = require(script.Parent.AntiCheatService)
local CrimeService = require(script.Parent.CrimeService)
local DataService = require(script.Parent.DataService)
local EconomyService = require(script.Parent.EconomyService)
local PlayerSessionService = require(script.Parent.PlayerSessionService)
local RankService = require(script.Parent.RankService)
local RoadNetworkService = require(script.Parent.RoadNetworkService)
local StateService = require(script.Parent.StateService)
local TeamService = require(script.Parent.TeamService)
local VehicleService = require(script.Parent.VehicleService)
local Net = require(script.Parent.Parent.Net)

local log = Logger.new("Race")
local Rules = Racing.Rules
local ChallengeRules = Racing.Challenge

local GHOST_GROUP = "HC_RaceGhost"
local LOBBY_SECONDS = 20
local START_RANGE = 70
local HEAT_INTERVAL = 30
local POLICE_NOTICE_RANGE = 220

type Racer = {
	Player: Player,
	Vehicle: VehicleService.VehicleState,
	Next: number, -- index into checkpoints of the next target
	Lap: number,
	LastAt: number,
	LastPosition: Vector3,
	Finished: number?, -- finish time (seconds since start)
	Disqualified: boolean,
	Paid: number,
}

type Race = {
	Id: string,
	Title: string,
	Kind: Driving.RaceKind,
	Definition: Driving.RaceDefinition?,
	Checkpoints: { Vector3 },
	Laps: number,
	State: "Lobby" | "Countdown" | "Racing" | "Finished" | "Cancelled",
	Racers: { Racer },
	StartAt: number,
	LobbyEndsAt: number,
	FirstFinishAt: number?,
	Pot: number,
	LastHeatAt: number,
}

local races: { Race } = {}
type Flashes = { Count: number, Started: number, Target: Player }
local challengeFlashes: { [Player]: Flashes } = {}
local offers: { [number]: { From: Player, To: Player, Wager: number, ExpiresAt: number } } = {}
local opponentCooldowns: { [string]: number } = {}
local preferredWager: { [Player]: number } = {}
local nextOffer = 1
local leaderboardLimiter = RateLimiter.new(3, 0.5)
local finished: Signal.Signal<Player, string, number, number> = Signal.new()

local RaceService = {}
RaceService.Name = "RaceService"
RaceService.Dependencies = {
	"AntiCheatService",
	"CrimeService",
	"DataService",
	"EconomyService",
	"PlayerSessionService",
	"RankService",
	"RoadNetworkService",
	"StateService",
	"TeamService",
	"VehicleService",
}
RaceService.Finished = finished

local function notify(player: Player, kind: "Info" | "Success" | "Warning" | "Danger", text: string)
	Net.Notify.Fire(player, { Kind = kind, Text = text })
end

local function raceOf(player: Player): (Race?, Racer?)
	for _, race in races do
		for _, racer in race.Racers do
			if racer.Player == player then
				return race, racer
			end
		end
	end
	return nil, nil
end
RaceService.GetRace = raceOf

local function trackCheckpoints(raceId: string): ({ Vector3 }, Vector3?)
	local list: { { Index: number, Position: Vector3 } } = {}
	for _, part in CollectionService:GetTagged(Tags.RaceCheckpoint) do
		if part:IsA("BasePart") and part:GetAttribute("RaceId") == raceId then
			local index = part:GetAttribute("Index")
			table.insert(list, { Index = if type(index) == "number" then index else 0, Position = part.Position })
		end
	end
	table.sort(list, function(a: { Index: number, Position: Vector3 }, b: { Index: number, Position: Vector3 }): boolean
		return a.Index < b.Index
	end)
	local points: { Vector3 } = {}
	for _, entry in list do
		table.insert(points, entry.Position)
	end
	local start: Vector3? = nil
	for _, part in CollectionService:GetTagged(Tags.RaceStart) do
		if part:IsA("BasePart") and part:GetAttribute("RaceId") == raceId then
			start = part.Position
		end
	end
	return points, start
end

local function setGhost(race: Race, enabled: boolean)
	for _, racer in race.Racers do
		for _, part in racer.Vehicle.Model:GetDescendants() do
			if part:IsA("BasePart") then
				part.CollisionGroup = if enabled then GHOST_GROUP else "Default"
			end
		end
	end
end

local function standings(race: Race): { Racer }
	local list = table.clone(race.Racers)
	table.sort(list, function(a: Racer, b: Racer): boolean
		if a.Disqualified ~= b.Disqualified then
			return not a.Disqualified
		end
		if a.Finished or b.Finished then
			if a.Finished and b.Finished then
				return a.Finished < b.Finished
			end
			return a.Finished ~= nil
		end
		local aProgress = a.Lap * 1000 + a.Next
		local bProgress = b.Lap * 1000 + b.Next
		if aProgress ~= bProgress then
			return aProgress > bProgress
		end
		local target = race.Checkpoints[a.Next]
		if target then
			return (a.Vehicle.Chassis.Position - target).Magnitude < (b.Vehicle.Chassis.Position - target).Magnitude
		end
		return false
	end)
	return list
end

local function sendStatus(race: Race)
	local order = standings(race)
	local count = #race.Checkpoints
	for place, racer in order do
		local nextPoint = race.Checkpoints[racer.Next] or race.Checkpoints[count] or Vector3.zero
		local afterPoint = race.Checkpoints[racer.Next + 1] or race.Checkpoints[1] or nextPoint
		Net.RaceUpdate.Fire(racer.Player, {
			Race = race.Id,
			Title = race.Title,
			State = race.State,
			StartAt = race.StartAt,
			Lap = math.min(racer.Lap, race.Laps),
			Laps = race.Laps,
			Position = place,
			Racers = #race.Racers,
			CheckpointIndex = racer.Next,
			CheckpointCount = count,
			Next = nextPoint,
			After = afterPoint,
		})
	end
end

local function removeRace(race: Race)
	local index = table.find(races, race)
	if index then
		table.remove(races, index)
	end
end

local function cancel(race: Race, reason: string)
	if race.State == "Finished" or race.State == "Cancelled" then
		return
	end
	race.State = "Cancelled"
	setGhost(race, false)
	for _, racer in race.Racers do
		racer.Vehicle.Chassis.Anchored = false
		if racer.Paid > 0 then
			EconomyService.Add(racer.Player, "Cash", racer.Paid, "race-refund")
		end
		notify(racer.Player, "Warning", `Race cancelled: {reason}`)
	end
	sendStatus(race)
	removeRace(race)
end

local function submitLeaderboard(raceId: string, player: Player, time: number)
	task.spawn(function()
		local ok, err = pcall(function()
			local store = DataStoreService:GetOrderedDataStore(`RaceLB_{raceId}`)
			local key = tostring(player.UserId)
			local value = math.floor(time * 1000)
			local transform = function(old: number?): number?
				if old and old <= value then
					return nil
				end
				return value
			end;
			(store :: any):UpdateAsync(key, transform)
		end)
		if not ok then
			log:Debug(`leaderboard write failed: {err}`)
		end
	end)
end

local function conclude(race: Race)
	race.State = "Finished"
	setGhost(race, false)
	local order = standings(race)
	local lines: { string } = {}
	local prizes = if race.Definition then race.Definition.PrizePool else {}
	for place, racer in order do
		local time = racer.Finished
		local prize = 0
		if time and not racer.Disqualified then
			local base: number = prizes[place] or 0
			prize = math.floor(base * LiveEvent.Multiplier("RacePrize"))
			if place == 1 then
				prize += race.Pot -- entry fees / wagers go to the winner
			end
			if prize > 0 then
				EconomyService.Add(racer.Player, "Cash", prize, `race:{race.Id}`)
			end
			RankService.AddRep(racer.Player, "Driver", math.max(10, 60 - (place - 1) * 15))
			finished:Fire(racer.Player, race.Id, place, time)
			if race.Definition then
				local best: number? = nil
				DataService.Update(racer.Player, function(data)
					local previous = data.RaceBest[race.Id]
					if not previous or time < previous then
						data.RaceBest[race.Id] = time
						best = time
					end
				end)
				StateService.MarkDirty(racer.Player)
				if best and race.Definition.Leaderboard then
					submitLeaderboard(race.Id, racer.Player, time)
					notify(racer.Player, "Success", "New personal best!")
				end
			end
		end
		local status = if racer.Disqualified then "DQ" elseif time then Format.RaceTime(time) else "DNF"
		table.insert(lines, `{place}. {racer.Player.DisplayName}  {status}{if prize > 0 then `  +${prize}` else ""}`)
	end
	for _, racer in race.Racers do
		Net.RaceResults.Fire(racer.Player, { Race = race.Id, Title = race.Title, Lines = lines })
	end
	sendStatus(race)
	removeRace(race)
end

local function topSpeed(racer: Racer): number
	local definition = racer.Vehicle.Definition
	return definition.Handling.MaxSpeed * definition.NitroBoost * 1.3
end

local function startCountdown(race: Race)
	local valid: { Racer } = {}
	local start = race.Checkpoints[#race.Checkpoints] -- grid near the last/start point
	local startPoint = if race.Kind == "Circuit" then start else race.Checkpoints[1]
	for _, racer in race.Racers do
		local driving = VehicleService.GetDriven(racer.Player) == racer.Vehicle
		local near = startPoint == nil or race.Kind == "HeadToHead" or (racer.Vehicle.Chassis.Position - startPoint).Magnitude <= START_RANGE * 3
		if driving and near then
			table.insert(valid, racer)
		elseif racer.Paid > 0 then
			EconomyService.Add(racer.Player, "Cash", racer.Paid, "race-refund")
			race.Pot -= racer.Paid
		end
	end
	race.Racers = valid
	if #valid < (if race.Kind == "HeadToHead" then 2 else 1) then
		cancel(race, "not enough racers at the start")
		return
	end
	race.State = "Countdown"
	race.StartAt = workspace:GetServerTimeNow() + Rules.CountdownSeconds
	for _, racer in race.Racers do
		racer.Vehicle.Chassis.AssemblyLinearVelocity = Vector3.zero
		racer.Vehicle.Chassis.Anchored = true
	end
	setGhost(race, true)
	sendStatus(race)
	task.delay(Rules.CountdownSeconds, function()
		if race.State ~= "Countdown" then
			return
		end
		race.State = "Racing"
		local now = os.clock()
		for _, racer in race.Racers do
			racer.Vehicle.Chassis.Anchored = false
			racer.LastAt = now
			racer.LastPosition = racer.Vehicle.Chassis.Position
		end
		sendStatus(race)
		task.delay(Rules.GhostStartSeconds, function()
			if race.State == "Racing" then
				setGhost(race, false)
			end
		end)
	end)
end

local function addRacer(race: Race, player: Player, vehicle: VehicleService.VehicleState, fee: number): boolean
	if #race.Racers >= (if race.Definition then race.Definition.MaxRacers else 2) then
		return false
	end
	if fee > 0 and not EconomyService.Spend(player, "Cash", fee, `race-entry:{race.Id}`) then
		notify(player, "Warning", "Can't afford the entry")
		return false
	end
	race.Pot += fee
	table.insert(race.Racers, {
		Player = player,
		Vehicle = vehicle,
		Next = 1,
		Lap = 1,
		LastAt = os.clock(),
		LastPosition = vehicle.Chassis.Position,
		Finished = nil,
		Disqualified = false,
		Paid = fee,
	})
	return true
end

function RaceService.JoinTrack(player: Player, raceId: string): boolean
	local definition = Racing.Races[raceId]
	if not definition or not Game.Features.StreetRacing or raceOf(player) then
		return false
	end
	local vehicle = VehicleService.GetDriven(player)
	if not vehicle then
		notify(player, "Info", "Drive to the start line to enter")
		return false
	end
	if definition.AllowedClasses and not table.find(definition.AllowedClasses, vehicle.Definition.Class) then
		notify(player, "Warning", "Your vehicle class isn't allowed")
		return false
	end
	local checkpoints = trackCheckpoints(raceId)
	if #checkpoints == 0 then
		notify(player, "Warning", "This track has no checkpoints yet")
		return false
	end
	local race: Race? = nil
	for _, existing in races do
		if existing.Id == raceId and existing.State == "Lobby" then
			race = existing
		end
	end
	if not race then
		local created: Race = {
			Id = raceId,
			Title = definition.DisplayName,
			Kind = definition.Kind,
			Definition = definition,
			Checkpoints = checkpoints,
			Laps = if definition.Kind == "Circuit" then definition.Laps else 1,
			State = "Lobby",
			Racers = {},
			StartAt = 0,
			LobbyEndsAt = workspace:GetServerTimeNow() + LOBBY_SECONDS,
			FirstFinishAt = nil,
			Pot = 0,
			LastHeatAt = 0,
		}
		table.insert(races, created)
		race = created
		task.delay(LOBBY_SECONDS, function()
			if created.State == "Lobby" then
				startCountdown(created)
			end
		end)
	end
	assert(race, "race")
	if not addRacer(race, player, vehicle, definition.EntryFee) then
		return false
	end
	race.StartAt = race.LobbyEndsAt + Rules.CountdownSeconds
	sendStatus(race)
	notify(player, "Info", `Joined {definition.DisplayName} — starting soon`)
	return true
end

function RaceService.Leave(player: Player)
	local race, racer = raceOf(player)
	if not race or not racer then
		return
	end
	if race.State == "Lobby" then
		local index = table.find(race.Racers, racer)
		if index then
			table.remove(race.Racers, index)
		end
		if racer.Paid > 0 then
			EconomyService.Add(player, "Cash", racer.Paid, "race-refund")
			race.Pot -= racer.Paid
		end
		if #race.Racers == 0 then
			race.State = "Cancelled"
			removeRace(race)
		end
	else
		racer.Disqualified = true
		racer.Vehicle.Chassis.Anchored = false
	end
	Net.RaceUpdate.Fire(player, {
		Race = race.Id,
		Title = race.Title,
		State = "Cancelled",
		StartAt = 0,
		Lap = 0,
		Laps = 0,
		Position = 0,
		Racers = 0,
		CheckpointIndex = 0,
		CheckpointCount = 0,
		Next = Vector3.zero,
		After = Vector3.zero,
	})
end

-- ── 1v1 challenges ────────────────────────────────────────────────
local function routeBetween(a: Vector3, b: Vector3): { Vector3 }
	local graph = RoadNetworkService.Get()
	local startNode = graph:Nearest((a + b) / 2)
	if not startNode then
		return {}
	end
	local rng = Random.new()
	local range = ChallengeRules.RouteLengthStuds
	local target = rng:NextNumber(range.Min, range.Max)
	local walk = graph:RandomWalk(startNode.Id, 60, rng)
	local points: { Vector3 } = {}
	local length = 0
	local previous = startNode.Position
	for _, id in walk do
		local position = graph.Nodes[id].Position
		length += (position - previous).Magnitude
		previous = position
		if length >= 120 and (#points == 0 or (position - points[#points]).Magnitude > 150) then
			table.insert(points, position)
		end
		if length >= target then
			break
		end
	end
	return points
end

local function startChallenge(from: Player, to: Player, wager: number)
	local a = VehicleService.GetDriven(from)
	local b = VehicleService.GetDriven(to)
	if not a or not b or raceOf(from) or raceOf(to) then
		return
	end
	local route = routeBetween(a.Chassis.Position, b.Chassis.Position)
	if #route < 2 then
		notify(from, "Warning", "No road route here for a race")
		notify(to, "Warning", "No road route here for a race")
		return
	end
	local race: Race = {
		Id = `H2H_{from.UserId}_{to.UserId}`,
		Title = `{from.DisplayName} vs {to.DisplayName}`,
		Kind = "HeadToHead",
		Definition = nil,
		Checkpoints = route,
		Laps = 1,
		State = "Lobby",
		Racers = {},
		StartAt = 0,
		LobbyEndsAt = 0,
		FirstFinishAt = nil,
		Pot = 0,
		LastHeatAt = 0,
	}
	if not addRacer(race, from, a, wager) then
		return
	end
	if not addRacer(race, to, b, wager) then
		EconomyService.Add(from, "Cash", wager, "race-refund")
		return
	end
	table.insert(races, race)
	opponentCooldowns[`{from.UserId}:{to.UserId}`] = os.clock() + ChallengeRules.PerOpponentCooldownSeconds
	startCountdown(race)
end

local function onSignal(player: Player, state: VehicleService.VehicleState, kind: string)
	if not Game.Features.StreetRacing then
		return
	end
	if kind ~= "Headlights" and not (kind == "Horn" and ChallengeRules.HornCountsAsFlash) then
		return
	end
	if state.Driver ~= player or raceOf(player) then
		return
	end
	-- Nearest other driver ahead within range.
	local best: Player? = nil
	local bestDistance = ChallengeRules.MaxChallengeDistanceStuds
	for _, other in VehicleService.GetAll() do
		local driver = other.Driver
		if driver and driver ~= player and other ~= state then
			local offset = other.Chassis.Position - state.Chassis.Position
			local distance = offset.Magnitude
			if distance <= bestDistance and offset.Unit:Dot(state.Chassis.CFrame.LookVector) > 0.2 then
				best = driver
				bestDistance = distance
			end
		end
	end
	if not best then
		return
	end
	local now = os.clock()
	local entry: Flashes? = challengeFlashes[player]
	if not entry or entry.Target ~= best or now - entry.Started > ChallengeRules.ChallengeWindowSeconds then
		local created: Flashes = { Count = 0, Started = now, Target = best }
		challengeFlashes[player] = created
		entry = created
	end
	assert(entry, "entry")
	entry.Count += 1
	if entry.Count < ChallengeRules.HeadlightFlashesRequired then
		return
	end
	challengeFlashes[player] = nil
	local cooldown = opponentCooldowns[`{player.UserId}:{best.UserId}`]
	if cooldown and now < cooldown then
		notify(player, "Info", "You just raced them — try someone else")
		return
	end
	local wager = math.clamp(preferredWager[player] or 0, 0, ChallengeRules.MaxCashWager)
	if wager > 0 and (EconomyService.GetBalance(player, "Cash") < wager or EconomyService.GetBalance(best, "Cash") < wager) then
		wager = 0
	end
	local id = nextOffer
	nextOffer += 1
	offers[id] = { From = player, To = best, Wager = wager, ExpiresAt = now + ChallengeRules.AcceptTimeoutSeconds }
	Net.ChallengeOffer.Fire(best, { Id = id, From = player.UserId, Wager = wager })
	notify(player, "Info", `Challenge sent to {best.DisplayName}{if wager > 0 then ` for ${wager}` else ""}`)
end

local function onRespond(player: Player, answer: Net.ChallengeAnswer)
	local offer = offers[answer.Id]
	if not offer or offer.To ~= player then
		return
	end
	offers[answer.Id] = nil
	if os.clock() > offer.ExpiresAt then
		return
	end
	if not answer.Accept then
		notify(offer.From, "Info", `{player.DisplayName} declined`)
		return
	end
	startChallenge(offer.From, player, offer.Wager)
end

-- ── Tick ──────────────────────────────────────────────────────────
local function tick()
	local now = os.clock()
	for _, race in table.clone(races) do
		if race.State == "Racing" then
			local elapsed = workspace:GetServerTimeNow() - race.StartAt
			local allDone = true
			for _, racer in race.Racers do
				if not racer.Finished and not racer.Disqualified then
					local vehicle = racer.Vehicle
					if racer.Player.Parent ~= Players or VehicleService.GetDriven(racer.Player) ~= vehicle or vehicle.Wrecked then
						racer.Disqualified = true
					else
						allDone = false
						local target = race.Checkpoints[racer.Next]
						local position = vehicle.Chassis.Position
						if target and (position - target).Magnitude <= Rules.CheckpointRadiusStuds then
							local segment = (target - racer.LastPosition).Magnitude
							local minimum = segment / (topSpeed(racer) * Rules.MinSegmentTimeFactor)
							if now - racer.LastAt < minimum then
								racer.Disqualified = true
								AntiCheatService.Flag(racer.Player, `race segment too fast ({segment} studs in {now - racer.LastAt}s)`)
								notify(racer.Player, "Danger", "Disqualified: impossible segment time")
							else
								racer.LastAt = now
								racer.LastPosition = target
								racer.Next += 1
								if racer.Next > #race.Checkpoints then
									if racer.Lap >= race.Laps then
										racer.Finished = elapsed
										race.FirstFinishAt = race.FirstFinishAt or now
									else
										racer.Lap += 1
										racer.Next = 1
									end
								end
							end
						end
						-- Street racing heat near police.
						if now - race.LastHeatAt > HEAT_INTERVAL then
							for _, officer in TeamService.GetPlayers("Police") do
								local character = officer.Character
								local root = character and character:FindFirstChild("HumanoidRootPart")
								if root and root:IsA("BasePart") and (root.Position - position).Magnitude < POLICE_NOTICE_RANGE then
									race.LastHeatAt = now
									for _, other in race.Racers do
										if not other.Finished and not other.Disqualified then
											CrimeService.Report({
												Kind = "StreetRacing",
												Offender = other.Player,
												Source = "Officer",
												Position = other.Vehicle.Chassis.Position,
												HeatBonus = Rules.StreetRacingHeat,
												Vehicle = other.Vehicle.Model,
												OccurredAt = workspace:GetServerTimeNow(),
											})
										end
									end
									break
								end
							end
						end
					end
				end
			end
			local first = race.FirstFinishAt
			if allDone or (first and now - first > Rules.DnfTimeoutSeconds) then
				conclude(race)
			else
				sendStatus(race)
			end
		end
	end
	for id, offer in offers do
		if now > offer.ExpiresAt then
			offers[id] = nil
		end
	end
end

local function sendLeaderboard(player: Player, raceId: string)
	if not leaderboardLimiter:Allow(player) or not Racing.Races[raceId] then
		return
	end
	task.spawn(function()
		local entries: { Net.LeaderEntry } = {}
		local ok = pcall(function()
			local store = DataStoreService:GetOrderedDataStore(`RaceLB_{raceId}`)
			local page = store:GetSortedAsync(true, 10):GetCurrentPage()
			for _, item in page do
				local userId = tonumber(item.key) or 0
				local name = `#{userId}`
				local okName, result = pcall(function()
					return Players:GetNameFromUserIdAsync(userId)
				end)
				if okName then
					name = result
				end
				table.insert(entries, { Name = string.sub(name, 1, 32), Time = (item.value :: number) / 1000 })
			end
		end)
		if not ok then
			log:Debug("leaderboard read failed")
		end
		if player.Parent == Players then
			Net.LeaderboardData.Fire(player, { Race = raceId, Entries = entries })
		end
	end)
end

function RaceService:Init()
	pcall(function()
		PhysicsService:RegisterCollisionGroup(GHOST_GROUP)
	end)
	PhysicsService:CollisionGroupSetCollidable(GHOST_GROUP, GHOST_GROUP, false)
end

function RaceService:Start()
	VehicleService.Signalled:Connect(onSignal)
	Net.ChallengeRespond.On(onRespond)
	Net.ChallengeWager.On(function(player: Player, amount: number)
		preferredWager[player] = math.clamp(amount, 0, ChallengeRules.MaxCashWager)
	end)
	Net.RaceLeave.On(function(player: Player, _)
		RaceService.Leave(player)
	end)
	Net.LeaderboardRequest.On(sendLeaderboard)
	TeamService.TeamChanged:Connect(function(player: Player)
		RaceService.Leave(player)
	end)
	PlayerSessionService.SessionEnding:Connect(function(session)
		local player = session.Player
		RaceService.Leave(player)
		challengeFlashes[player] = nil
		preferredWager[player] = nil
	end)

	-- Start-line prompts.
	local function bindStart(instance: Instance)
		if not instance:IsA("BasePart") then
			return
		end
		local raceId = instance:GetAttribute("RaceId")
		local definition = if type(raceId) == "string" then Racing.Races[raceId] else nil
		if not definition then
			return
		end
		local prompt = Instance.new("ProximityPrompt")
		prompt.ActionText = `Enter race ({Format.Money(definition.EntryFee)})`
		prompt.ObjectText = definition.DisplayName
		prompt.MaxActivationDistance = 30
		prompt.RequiresLineOfSight = false
		prompt.KeyboardKeyCode = Enum.KeyCode.G
		prompt.Parent = instance
		prompt.Triggered:Connect(function(player: Player)
			RaceService.JoinTrack(player, definition.Id)
		end)
	end
	for _, instance in CollectionService:GetTagged(Tags.RaceStart) do
		bindStart(instance)
	end
	CollectionService:GetInstanceAddedSignal(Tags.RaceStart):Connect(bindStart)

	local accumulator = 0
	RunService.Heartbeat:Connect(function(dt)
		accumulator += dt
		if accumulator >= 0.1 then
			accumulator = 0
			tick()
		end
	end)
end

return RaceService
