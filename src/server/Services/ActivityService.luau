--!strict
--[[
	ActivityService — drift zones, drag strips, off-road trails and the demolition derby
	(Config/Activities). Everything is server-scored from the driven vehicle's chassis at
	10 Hz; the client only renders Net.ActivityHud. Bests persist in data.ActivityBests.
]]

local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Activities = require(ReplicatedStorage.Shared.Config.Activities)
local Tags = require(ReplicatedStorage.Shared.Config.Tags)
local Logger = require(ReplicatedStorage.Shared.Core.Logger)
local Signal = require(ReplicatedStorage.Shared.Core.Signal)
local CombatService = require(script.Parent.CombatService)
local DataService = require(script.Parent.DataService)
local EconomyService = require(script.Parent.EconomyService)
local PlayerSessionService = require(script.Parent.PlayerSessionService)
local RankService = require(script.Parent.RankService)
local VehicleService = require(script.Parent.VehicleService)
local Net = require(script.Parent.Parent.Net)

type VehicleState = VehicleService.VehicleState

local log = Logger.new("Activity")
local TICK = 0.1

type DriftRun = { Zone: BasePart, Points: number, LastDriftAt: number, LastHud: number }
type DragRun = { Id: string, Start: BasePart, GoAt: number, Running: boolean, LastCount: number }
type TrailRun = { Trail: Activities.TrailDefinition, Points: { BasePart }, Next: number, StartedAt: number }
type DerbyState = {
	Phase: "Idle" | "Lobby" | "Running" | "Cooldown",
	Arena: BasePart?,
	EndsAt: number,
	Entrants: { [Player]: boolean },
	Prize: number,
}

local drifts: { [Player]: DriftRun } = {}
local drags: { [Player]: DragRun } = {}
local dragCooldown: { [Player]: number } = {}
local trails: { [Player]: TrailRun } = {}
local trailCooldown: { [Player]: number } = {}
local derby: DerbyState = { Phase = "Idle", Arena = nil, EndsAt = 0, Entrants = {}, Prize = 0 }
local finished: Signal.Signal<Player, string, string> = Signal.new()

local ActivityService = {}
ActivityService.Name = "ActivityService"
ActivityService.Dependencies = { "CombatService", "DataService", "EconomyService", "PlayerSessionService", "RankService", "VehicleService" }
-- (player, kind "Drift"|"Drag"|"Trail"|"Derby", headline-ready description)
ActivityService.Finished = finished

local function hud(player: Player, title: string, body: string, active: boolean, waypoint: Vector3?)
	Net.ActivityHud.Fire(player, { Title = title, Body = body, Active = active, Waypoint = waypoint })
end

local function notify(player: Player, kind: "Info" | "Success" | "Warning", text: string)
	Net.Notify.Fire(player, { Kind = kind, Text = text })
end

local function inBox(part: BasePart, position: Vector3): boolean
	local relative = part.CFrame:PointToObjectSpace(position)
	local half = part.Size / 2
	return math.abs(relative.X) <= half.X and math.abs(relative.Y) <= half.Y and math.abs(relative.Z) <= half.Z
end

local function tagged(tag: string): { BasePart }
	local list: { BasePart } = {}
	for _, instance in CollectionService:GetTagged(tag) do
		if instance:IsA("BasePart") then
			table.insert(list, instance)
		end
	end
	return list
end

local function zoneAt(tag: string, position: Vector3): BasePart?
	for _, part in tagged(tag) do
		if inBox(part, position) then
			return part
		end
	end
	return nil
end

local function nameOf(part: BasePart): string
	local display = part:GetAttribute("DisplayName")
	return if type(display) == "string" then display else part.Name
end

-- Records `value` if it beats the stored best. Lower is better for times.
local function recordBest(player: Player, key: string, value: number, lowerIsBetter: boolean): boolean
	local data = DataService.Get(player)
	if not data then
		return false
	end
	local previous = data.ActivityBests[key]
	local better = previous == nil or (if lowerIsBetter then value < previous else value > previous)
	if better then
		DataService.Update(player, function(profile)
			profile.ActivityBests[key] = value
		end)
	end
	return better
end

-- ── Drift ────────────────────────────────────────────────────────────
local function bankDrift(player: Player, run: DriftRun)
	drifts[player] = nil
	local settings = Activities.Drift
	local points = math.floor(run.Points)
	if points < settings.MinBankPoints then
		hud(player, "", "", false)
		return
	end
	local cash = math.min(settings.MaxCashPerCombo, math.floor(points * settings.CashPerPoint))
	EconomyService.Add(player, "Cash", cash, "Drift")
	RankService.AddRep(player, "Driver", points * settings.RepPerPoint)
	local zone = nameOf(run.Zone)
	local best = recordBest(player, `Drift:{run.Zone.Name}`, points, false)
	notify(player, "Success", `Drift combo {points} pts → +${cash}{if best then " · NEW BEST" else ""}`)
	hud(player, "", "", false)
	if best then
		finished:Fire(player, "Drift", `{player.DisplayName} sets a {points}-point drift record at {zone}`)
	end
end

local function tickDrift(player: Player, state: VehicleState, now: number)
	local chassis = state.Chassis
	local zone = zoneAt(Tags.DriftZone, chassis.Position)
	local run = drifts[player]
	if run and (not zone or zone ~= run.Zone) then
		bankDrift(player, run)
		run = nil
	end
	if not zone then
		return
	end
	local settings = Activities.Drift
	local velocity = chassis.AssemblyLinearVelocity * Vector3.new(1, 0, 1)
	local speed = velocity.Magnitude
	local look = chassis.CFrame.LookVector * Vector3.new(1, 0, 1)
	local drifting = false
	if speed >= settings.MinSpeed and look.Magnitude > 0.1 then
		local cosine = math.clamp(velocity.Unit:Dot(look.Unit), -1, 1)
		local angle = math.deg(math.acos(cosine))
		if angle >= settings.MinAngle and angle <= settings.MaxAngle then
			drifting = true
			if not run then
				run = { Zone = zone, Points = 0, LastDriftAt = now, LastHud = 0 }
				drifts[player] = run
			end
			local active = run :: DriftRun
			active.Points += speed * TICK * settings.PointsPerStud * (angle / 45)
			active.LastDriftAt = now
		end
	end
	if run then
		if not drifting and now - run.LastDriftAt > settings.ComboGraceSeconds then
			bankDrift(player, run)
		elseif now - run.LastHud > 0.4 then
			run.LastHud = now
			hud(player, `DRIFT · {nameOf(zone)}`, `{math.floor(run.Points)} pts{if drifting then "  ▲" else "  (keep it sideways!)"}`, true)
		end
	end
end

-- ── Drag strip ───────────────────────────────────────────────────────
local function finishLine(id: string): BasePart?
	for _, part in tagged(Tags.DragFinish) do
		if part:GetAttribute("DragId") == id then
			return part
		end
	end
	return nil
end

local function endDrag(player: Player)
	drags[player] = nil
	dragCooldown[player] = os.clock() + 5
end

local function tickDrag(player: Player, state: VehicleState, now: number)
	local settings = Activities.Drag
	local chassis = state.Chassis
	local run = drags[player]
	if not run then
		if (dragCooldown[player] or 0) > os.clock() or VehicleService.GetSpeed(state) > settings.MaxStartSpeed then
			return
		end
		local start = zoneAt(Tags.DragStart, chassis.Position)
		local id = start and start:GetAttribute("DragId")
		if start and type(id) == "string" and finishLine(id) then
			drags[player] = { Id = id, Start = start, GoAt = now + settings.CountdownSeconds, Running = false, LastCount = -1 }
		end
		return
	end
	if not run.Running then
		if not inBox(run.Start, chassis.Position) then
			endDrag(player)
			hud(player, "DRAG", "FALSE START", false)
			notify(player, "Warning", "False start — line up again")
			return
		end
		local remaining = math.ceil(run.GoAt - now)
		if remaining <= 0 then
			run.Running = true
			local finish = finishLine(run.Id)
			hud(player, "DRAG", "GO GO GO!", true, if finish then finish.Position else nil)
		elseif remaining ~= run.LastCount then
			run.LastCount = remaining
			hud(player, "DRAG", `Hold it… {remaining}`, true)
		end
		return
	end
	local elapsed = now - run.GoAt
	local finish = finishLine(run.Id)
	if finish and inBox(finish, chassis.Position) then
		endDrag(player)
		local time = math.floor(elapsed * 1000) / 1000
		local best = recordBest(player, `Drag:{run.Id}`, time, true)
		local cash = settings.FinishCash + (if best then settings.RecordBonus else 0)
		EconomyService.Add(player, "Cash", cash, "DragRace")
		RankService.AddRep(player, "Driver", settings.Rep)
		hud(player, "", "", false)
		notify(player, "Success", `Drag run {string.format("%.3f", time)}s → +${cash}{if best then " · NEW BEST" else ""}`)
		finished:Fire(player, "Drag", `{player.DisplayName} runs the {nameOf(finish)} in {string.format("%.2f", time)}s`)
	elseif elapsed > settings.TimeoutSeconds then
		endDrag(player)
		hud(player, "", "", false)
	end
end

-- ── Off-road trails ──────────────────────────────────────────────────
local function trailPoints(id: string): { BasePart }
	local points: { BasePart } = {}
	for _, part in tagged(Tags.TrailCheckpoint) do
		if part:GetAttribute("Trail") == id then
			table.insert(points, part)
		end
	end
	table.sort(points, function(a: BasePart, b: BasePart): boolean
		return (tonumber(a:GetAttribute("Index")) or 0) < (tonumber(b:GetAttribute("Index")) or 0)
	end)
	return points
end

local function tickTrail(player: Player, state: VehicleState, now: number)
	local position = state.Chassis.Position
	local radius = Activities.CheckpointRadius
	local run = trails[player]
	if not run then
		if (trailCooldown[player] or 0) > os.clock() then
			return
		end
		for _, part in tagged(Tags.TrailCheckpoint) do
			local id = part:GetAttribute("Trail")
			local trail = if type(id) == "string" then Activities.Trails[id] else nil
			if trail and part:GetAttribute("Index") == 1 and (part.Position - position).Magnitude <= radius then
				local points = trailPoints(trail.Id)
				if #points >= 2 then
					trails[player] = { Trail = trail, Points = points, Next = 2, StartedAt = now }
					hud(player, trail.DisplayName, `Checkpoint 1/{#points} · {trail.TimeLimit}s`, true, points[2].Position)
				end
				return
			end
		end
		return
	end
	local trail = run.Trail
	local elapsed = now - run.StartedAt
	if elapsed > trail.TimeLimit then
		trails[player] = nil
		trailCooldown[player] = os.clock() + 5
		hud(player, "", "", false)
		notify(player, "Warning", `{trail.DisplayName}: out of time`)
		return
	end
	local target = run.Points[run.Next]
	if (target.Position - position).Magnitude <= radius then
		run.Next += 1
		if run.Next > #run.Points then
			trails[player] = nil
			trailCooldown[player] = os.clock() + 10
			local time = math.floor(elapsed * 100) / 100
			local best = recordBest(player, `Trail:{trail.Id}`, time, true)
			EconomyService.Add(player, "Cash", trail.Prize, "Trail")
			RankService.AddRep(player, "Driver", trail.Rep)
			hud(player, "", "", false)
			notify(player, "Success", `{trail.DisplayName} {string.format("%.2f", time)}s → +${trail.Prize}{if best then " · NEW BEST" else ""}`)
			finished:Fire(player, "Trail", `{player.DisplayName} conquers the {trail.DisplayName} in {string.format("%.1f", time)}s`)
			return
		end
		local nextPoint = run.Points[run.Next]
		hud(player, trail.DisplayName, `Checkpoint {run.Next - 1}/{#run.Points} · {math.ceil(trail.TimeLimit - elapsed)}s left`, true, nextPoint.Position)
	end
end

-- ── Demolition derby ─────────────────────────────────────────────────
local function driversIn(arena: BasePart): { [Player]: VehicleState }
	local found: { [Player]: VehicleState } = {}
	for _, state in VehicleService.GetAll() do
		local driver = state.Driver
		if driver and not state.Wrecked and state.Definition.Kind == "Car" and inBox(arena, state.Chassis.Position) then
			found[driver] = state
		end
	end
	return found
end

local function derbyHud(text: string, active: boolean)
	for player in derby.Entrants do
		hud(player, "DEMOLITION DERBY", text, active)
	end
end

local function tickDerby(now: number)
	if derby.Phase == "Cooldown" then
		if now >= derby.EndsAt then
			derby.Phase = "Idle"
		end
		return
	elseif derby.Phase == "Idle" then
		for _, arena in tagged(Tags.DerbyArena) do
			local inside = driversIn(arena)
			if next(inside) then
				derby.Phase = "Lobby"
				derby.Arena = arena
				derby.EndsAt = now + Activities.Derby.LobbySeconds
				derby.Entrants = {}
				return
			end
		end
		return
	end
	local arena = derby.Arena
	if not arena then
		derby.Phase = "Idle"
		return
	end
	local inside = driversIn(arena)
	if derby.Phase == "Lobby" then
		for player in inside do
			if not derby.Entrants[player] then
				derby.Entrants[player] = true
				notify(player, "Info", "Derby lobby joined — stay in the arena to compete")
			end
		end
		local waiting = 0
		for _ in derby.Entrants do
			waiting += 1
		end
		derbyHud(`Starting in {math.ceil(derby.EndsAt - now)}s · {waiting} drivers`, true)
		if now < derby.EndsAt then
			return
		end
		local entrants: { [Player]: boolean } = {}
		local count = 0
		for player in inside do
			entrants[player] = true
			count += 1
		end
		if count < Activities.Derby.MinPlayers then
			derbyHud("Not enough drivers — derby cancelled", false)
			derby.Entrants = {}
			derby.Phase = "Cooldown"
			derby.EndsAt = now + 10
			return
		end
		derby.Entrants = entrants
		derby.Prize = math.max(Activities.Derby.MinPrize, count * Activities.Derby.PrizePerEntrant)
		derby.Phase = "Running"
		derby.EndsAt = now + Activities.Derby.RoundSeconds
		derbyHud(`WRECK THEM ALL · prize ${derby.Prize}`, true)
		return
	end
	-- Running: anyone wrecked, out of their car or outside the arena is eliminated.
	local survivors: { Player } = {}
	for player in table.clone(derby.Entrants) do
		if inside[player] then
			table.insert(survivors, player)
		else
			derby.Entrants[player] = nil
			hud(player, "DEMOLITION DERBY", "ELIMINATED", false)
			notify(player, "Warning", "You're out of the derby")
		end
	end
	if #survivors <= 1 or now >= derby.EndsAt then
		local winner: Player? = nil
		local bestHealth = -1
		for _, player in survivors do
			local health = inside[player].Health
			if health > bestHealth then
				winner, bestHealth = player, health
			end
		end
		if winner then
			EconomyService.Add(winner, "Cash", derby.Prize, "Derby")
			RankService.AddRep(winner, "Driver", Activities.Derby.Rep)
			notify(winner, "Success", `Derby champion! +${derby.Prize}`)
			finished:Fire(winner, "Derby", `{winner.DisplayName} wins the demolition derby`)
		end
		derbyHud("Derby over", false)
		derby.Entrants = {}
		derby.Phase = "Cooldown"
		derby.EndsAt = now + Activities.Derby.CooldownSeconds
	else
		derbyHud(`{#survivors} cars left · {math.ceil(derby.EndsAt - now)}s`, true)
	end
end

local function clear(player: Player)
	drifts[player] = nil
	drags[player] = nil
	dragCooldown[player] = nil
	trails[player] = nil
	trailCooldown[player] = nil
	derby.Entrants[player] = nil
end

function ActivityService:Start()
	CombatService.AddCrimeExemption(function(attacker: Player, victim: Player): boolean
		return derby.Phase == "Running" and derby.Entrants[attacker] == true and derby.Entrants[victim] == true
	end)
	PlayerSessionService.SessionEnding:Connect(function(session)
		clear(session.Player)
	end)
	local accumulated = 0
	RunService.Heartbeat:Connect(function(dt: number)
		accumulated += dt
		if accumulated < TICK then
			return
		end
		accumulated = 0
		local now = workspace:GetServerTimeNow()
		local driving: { [Player]: boolean } = {}
		for _, state in VehicleService.GetAll() do
			local driver = state.Driver
			if driver and not state.Wrecked and state.Definition.Kind == "Car" then
				driving[driver] = true
				tickDrift(driver, state, now)
				tickDrag(driver, state, now)
				tickTrail(driver, state, now)
			end
		end
		-- Leaving the driver's seat cancels drag/trail runs and banks drifts.
		for player, run in drifts do
			if not driving[player] then
				bankDrift(player, run)
			end
		end
		for player in drags do
			if not driving[player] then
				endDrag(player)
				hud(player, "", "", false)
			end
		end
		for player in trails do
			if not driving[player] then
				trails[player] = nil
				hud(player, "", "", false)
			end
		end
		tickDerby(now)
	end)
	log:Info("ready")
end

return ActivityService
