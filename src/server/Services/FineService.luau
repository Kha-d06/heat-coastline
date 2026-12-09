--!strict
--[[
	FineService (Phase 33) — traffic fines, license points, suspensions and warrants.
	• Issue(player, offence, opts) records a fine (persisted in data.Fines), adds license
	  points (decaying over real time) and suspends the license at MaxPoints.
	• Sources: red-light cameras (TrafficSignalService.RedLightRun), speed cameras
	  (SpeedTrap component), officer traffic stops (FineAction Ticket) and driving while
	  suspended near a patrol.
	• Pay from the phone "Fines" app (FineAction Pay/PayAll). Overdue fines add a late fee;
	  a big enough overdue total is a warrant: a patrol in range reports OutstandingWarrant
	  (heat). Being arrested settles overdue fines.
	• Player attribute `Warrant` (boolean) and `LicenseSuspended` (boolean) for HUD/police.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.Shared.Config.Fines)
local Data = require(ReplicatedStorage.Shared.Types.Data)
local Signal = require(ReplicatedStorage.Shared.Core.Signal)
local RateLimiter = require(ReplicatedStorage.Shared.Util.RateLimiter)
local CrimeService = require(script.Parent.CrimeService)
local DataService = require(script.Parent.DataService)
local EconomyService = require(script.Parent.EconomyService)
local PlayerSessionService = require(script.Parent.PlayerSessionService)
local RankService = require(script.Parent.RankService)
local RegionService = require(script.Parent.RegionService)
local TeamService = require(script.Parent.TeamService)
local TrafficSignalService = require(script.Parent.TrafficSignalService)
local VehicleService = require(script.Parent.VehicleService)
local WantedService = require(script.Parent.WantedService)
local Net = require(script.Parent.Parent.Net)

export type IssueOptions = { Amount: number?, Issuer: string?, Officer: Player? }

local limiter = RateLimiter.new(5, 1)
local ticketCooldowns: { [Player]: number } = {}
local suspendedCooldowns: { [Player]: number } = {}
local warrantCooldowns: { [Player]: number } = {}
local issued: Signal.Signal<Player, string, number> = Signal.new()

local FineService = {}
FineService.Name = "FineService"
FineService.Dependencies = {
	"CrimeService",
	"DataService",
	"EconomyService",
	"PlayerSessionService",
	"RankService",
	"RegionService",
	"TeamService",
	"TrafficSignalService",
	"VehicleService",
	"WantedService",
}
FineService.Issued = issued

-- ── Pure helpers (also used by tests through the module) ─────────────────

local function amountDue(record: Data.FineRecord, now: number): number
	if now > record.DueAt then
		return math.floor(record.Amount * (1 + Config.LateFee))
	end
	return record.Amount
end
FineService.AmountDue = amountDue

local function decayPoints(fines: any, now: number)
	if fines.Points <= 0 then
		fines.PointsAt = now
		return
	end
	local steps = math.floor((now - fines.PointsAt) / Config.PointDecaySeconds)
	if steps > 0 then
		fines.Points = math.max(0, fines.Points - steps)
		fines.PointsAt += steps * Config.PointDecaySeconds
	end
end

local function overdueTotal(fines: any, now: number): number
	local total = 0
	for _, record: Data.FineRecord in fines.Items do
		if now > record.DueAt then
			total += amountDue(record, now)
		end
	end
	return total
end

-- ── Sync ───────────────────────────────────────────────────────────────

local function send(player: Player)
	local data = DataService.Get(player)
	if not data then
		return
	end
	local now = os.time()
	local fines = data.Fines
	decayPoints(fines, now)
	local entries: { Net.FineEntry } = {}
	local total = 0
	for _, record in fines.Items do
		local due = amountDue(record, now)
		total += due
		local offence = Config.Offences[record.Offence]
		table.insert(entries, {
			Id = record.Id,
			Offence = record.Offence,
			Label = if offence then offence.Label else record.Offence,
			Amount = due,
			IssuedAt = record.IssuedAt,
			DueAt = record.DueAt,
			Issuer = string.sub(record.Issuer, 1, 32),
			Overdue = now > record.DueAt,
		})
	end
	local warrant = overdueTotal(fines, now) >= Config.Warrant.OverdueTotal
	player:SetAttribute("Warrant", warrant)
	player:SetAttribute("LicenseSuspended", fines.SuspendedUntil > now)
	Net.FinesUpdate.Fire(player, {
		Fines = entries,
		Points = math.clamp(fines.Points, 0, 255),
		MaxPoints = Config.MaxPoints,
		SuspendedUntil = fines.SuspendedUntil,
		Warrant = warrant,
		Total = total,
		Paid = fines.Paid,
	})
end

-- ── Public API ─────────────────────────────────────────────────────────

function FineService.IsSuspended(player: Player): boolean
	local data = DataService.Get(player)
	return data ~= nil and data.Fines.SuspendedUntil > os.time()
end

function FineService.HasWarrant(player: Player): boolean
	local data = DataService.Get(player)
	return data ~= nil and overdueTotal(data.Fines, os.time()) >= Config.Warrant.OverdueTotal
end

-- Records a fine. Returns the amount issued (0 if nothing was issued).
function FineService.Issue(player: Player, offenceId: string, options: IssueOptions?): number
	local offence = Config.Offences[offenceId]
	if not Config.Enabled or not offence then
		return 0
	end
	local opts: IssueOptions = options or {}
	local amount = math.max(0, math.floor(opts.Amount or offence.Fine))
	local issuer = opts.Issuer or "Traffic camera"
	local now = os.time()
	local suspendedNow = false
	local ok = DataService.Update(player, function(data)
		local fines = data.Fines
		decayPoints(fines, now)
		table.insert(fines.Items, {
			Id = `F{fines.NextId}`,
			Offence = offenceId,
			Amount = amount,
			IssuedAt = now,
			DueAt = now + Config.DueSeconds,
			Issuer = issuer,
		})
		fines.NextId += 1
		-- Fold the oldest fines together so the list stays bounded.
		while #fines.Items > Config.MaxItems do
			local first = table.remove(fines.Items, 1) :: Data.FineRecord
			local second = fines.Items[1]
			second.Amount += amountDue(first, now)
			second.DueAt = math.min(second.DueAt, first.DueAt)
		end
		if offence.Points > 0 then
			fines.Points += offence.Points
			if fines.Points >= Config.MaxPoints and fines.SuspendedUntil <= now then
				fines.SuspendedUntil = now + Config.SuspensionSeconds
				fines.Points = 0
				suspendedNow = true
			end
		end
	end)
	if not ok then
		return 0
	end
	local pointsText = if offence.Points > 0 then ` +{offence.Points} points.` else ""
	Net.Notify.Fire(player, {
		Kind = "Warning",
		Text = `Fine: {offence.Label} ${amount} ({issuer}).{pointsText} Pay on your phone.`,
	})
	if suspendedNow then
		Net.Notify.Fire(player, {
			Kind = "Danger",
			Text = `License suspended for {math.floor(Config.SuspensionSeconds / 60)} minutes. Driving near police will cost you.`,
		})
	end
	issued:Fire(player, offenceId, amount)
	send(player)
	return amount
end

local function pay(player: Player, id: string?)
	local data = DataService.Get(player)
	if not data then
		return
	end
	local now = os.time()
	local selected: { Data.FineRecord } = {}
	local total = 0
	for _, record in data.Fines.Items do
		if id == nil or record.Id == id then
			table.insert(selected, record)
			total += amountDue(record, now)
		end
	end
	if #selected == 0 then
		return
	end
	if total > 0 and not EconomyService.Spend(player, "Cash", total, "TrafficFines") then
		Net.Notify.Fire(player, { Kind = "Warning", Text = `Not enough cash: ${total} due.` })
		return
	end
	DataService.Update(player, function(mutable)
		for _, record in selected do
			local index = table.find(mutable.Fines.Items, record)
			if index then
				table.remove(mutable.Fines.Items, index)
			end
		end
		mutable.Fines.Paid += total
	end)
	Net.Notify.Fire(player, { Kind = "Success", Text = `Paid ${total} in fines.` })
	send(player)
end

local function driverSpeed(player: Player): (number?, Model?)
	local state = VehicleService.GetOccupied(player)
	if not state or not state.Chassis then
		return nil, nil
	end
	local velocity = state.Chassis.AssemblyLinearVelocity
	return Vector3.new(velocity.X, 0, velocity.Z).Magnitude, state.Model
end

local function rootOf(player: Player): BasePart?
	local character = player.Character
	local root = if character then character:FindFirstChild("HumanoidRootPart") else nil
	return if root and root:IsA("BasePart") then root else nil
end

local function ticket(officer: Player, targetId: number, offenceId: string)
	local offence = Config.Offences[offenceId]
	local target = Players:GetPlayerByUserId(targetId)
	local function refuse(text: string)
		Net.Notify.Fire(officer, { Kind = "Warning", Text = text })
	end
	if not offence or not offence.Officer or not target or target == officer then
		return
	end
	if not TeamService.IsPolice(officer) then
		return refuse("Only police can write tickets.")
	end
	if TeamService.IsPolice(target) then
		return refuse("You cannot ticket another officer.")
	end
	if WantedService.GetStars(target) > 0 then
		return refuse("They're wanted: arrest them instead.")
	end
	local a, b = rootOf(officer), rootOf(target)
	if not a or not b or (a.Position - b.Position).Magnitude > Config.Ticket.Range then
		return refuse("Get closer to the driver.")
	end
	local speed = driverSpeed(target)
	if not speed then
		return refuse("They need to be in a vehicle.")
	end
	if speed > Config.Ticket.MaxTargetSpeed then
		return refuse("Pull them over first.")
	end
	local now = os.clock()
	if (ticketCooldowns[target] or 0) > now then
		return refuse("They were ticketed recently.")
	end
	ticketCooldowns[target] = now + Config.Ticket.TargetCooldown
	local amount = FineService.Issue(target, offenceId, { Issuer = `Officer {officer.DisplayName}`, Officer = officer })
	if amount > 0 then
		local commission = math.floor(amount * Config.Ticket.Commission)
		EconomyService.Add(officer, "Cash", commission, "TicketCommission")
		RankService.AddRep(officer, "Police", Config.Ticket.Rep)
		Net.Notify.Fire(officer, {
			Kind = "Success",
			Text = `Ticket written: {offence.Label} for {target.DisplayName}. +${commission}`,
		})
	end
end

local function policeNear(position: Vector3, range: number): boolean
	for _, officer in TeamService.GetPlayers("Police") do
		local root = rootOf(officer)
		if root and (root.Position - position).Magnitude <= range then
			return true
		end
	end
	return false
end

local function patrolChecks()
	local now = os.time()
	local clock = os.clock()
	for _, player in Players:GetPlayers() do
		local data = DataService.Get(player)
		local root = rootOf(player)
		if not data or not root or TeamService.IsPolice(player) then
			continue
		end
		-- Driving while suspended.
		if data.Fines.SuspendedUntil > now and (suspendedCooldowns[player] or 0) < clock then
			local state = VehicleService.GetDriven(player)
			if state and policeNear(root.Position, Config.SuspendedCheck.PoliceRange) then
				suspendedCooldowns[player] = clock + Config.SuspendedCheck.Cooldown
				FineService.Issue(player, "DrivingSuspended", { Issuer = "Patrol plate check" })
			end
		end
		-- Warrants.
		local warrant = overdueTotal(data.Fines, now) >= Config.Warrant.OverdueTotal
		if player:GetAttribute("Warrant") ~= warrant then
			send(player)
		end
		if warrant and (warrantCooldowns[player] or 0) < clock and policeNear(root.Position, Config.Warrant.PoliceRange) then
			warrantCooldowns[player] = clock + Config.Warrant.Cooldown
			CrimeService.Report({
				Kind = "OutstandingWarrant",
				Offender = player,
				Source = "Scanner",
				Position = root.Position,
				Region = (RegionService.GetAt(root.Position)) :: any,
				OccurredAt = workspace:GetServerTimeNow(),
			})
			Net.Notify.Fire(player, { Kind = "Danger", Text = "A patrol flagged your unpaid fines: warrant active!" })
		end
	end
end

function FineService:Init() end

function FineService:Start()
	if not Config.Enabled then
		return
	end
	TrafficSignalService.RedLightRun:Connect(function(violation)
		FineService.Issue(violation.Driver, "RedLight", { Issuer = "Red-light camera" })
	end)
	WantedService.Arrested:Connect(function(suspect: Player, _officer: Player?, _stars: number)
		-- Serving time settles overdue fines.
		local now = os.time()
		local cleared = 0
		DataService.Update(suspect, function(data)
			for index = #data.Fines.Items, 1, -1 do
				if now > data.Fines.Items[index].DueAt then
					table.remove(data.Fines.Items, index)
					cleared += 1
				end
			end
		end)
		if cleared > 0 then
			Net.Notify.Fire(suspect, { Kind = "Info", Text = `Your arrest settled {cleared} overdue fine(s).` })
			send(suspect)
		end
	end)
	Net.FineAction.On(function(player, request)
		if not limiter:Allow(player) then
			return
		end
		if request.Op == "Pay" then
			pay(player, request.Id)
		elseif request.Op == "PayAll" then
			pay(player, nil)
		elseif request.Op == "Ticket" then
			ticket(player, request.Target, request.Offence)
		end
	end)
	PlayerSessionService.ClientReady:Connect(function(session)
		task.spawn(function()
			if DataService.WaitFor(session.Player) then
				send(session.Player)
			end
		end)
	end)
	PlayerSessionService.SessionEnding:Connect(function(session)
		local player = session.Player
		ticketCooldowns[player] = nil
		suspendedCooldowns[player] = nil
		warrantCooldowns[player] = nil
	end)
	task.spawn(function()
		local interval = math.min(Config.SuspendedCheck.Interval, 5)
		local refreshAt = 0
		while true do
			task.wait(interval)
			patrolChecks()
			-- Refresh everyone's due timers on the phone about once a minute.
			if os.clock() > refreshAt then
				refreshAt = os.clock() + 60
				for _, player in Players:GetPlayers() do
					send(player)
				end
			end
		end
	end)
end

return FineService
