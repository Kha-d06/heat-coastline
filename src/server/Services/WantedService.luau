--!strict
--[[
	WantedService — the only consumer of CrimeService.Reported.
	• Heat → stars (1–6). Witness-gated: a crime only counts if a player, Witness NPC,
	  SecurityCamera or officer has line of sight (ranges scale with weather + night),
	  unless the source is inherently reported (SpeedTrap / Alarm / Camera / Scanner / Officer).
	• Profiles: the vehicle (model + colour + plate) and outfit you were seen in. Police
	  identify you by profile at range, or by anyone up close.
	• Spotted vs Searching: police sightings refresh LastKnown; once unseen, heat cools
	  down (faster outside the search radius). Unseen resprays, plate swaps and outfit
	  changes break the matching profile and cut heat.
	• Arrests (CombatService.Arrested): bounty + rep for the officer (pair anti-farm), dirty
	  cash + duffel loss and jail time for the suspect.
	Public attributes on Player: Stars, WantedState ("Spotted"|"Searching"), LastKnown,
	SearchRadius, JailedUntil.
]]

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Crime = require(ReplicatedStorage.Shared.Types.Crime)
local Economy = require(ReplicatedStorage.Shared.Config.Economy)
local Tags = require(ReplicatedStorage.Shared.Config.Tags)
local Wanted = require(ReplicatedStorage.Shared.Config.Wanted)
local LiveEvent = require(ReplicatedStorage.Shared.World.LiveEvent)
local Logger = require(ReplicatedStorage.Shared.Core.Logger)
local Signal = require(ReplicatedStorage.Shared.Core.Signal)
local Clock = require(ReplicatedStorage.Shared.World.Clock)
local AntiCheatService = require(script.Parent.AntiCheatService)
local CombatService = require(script.Parent.CombatService)
local CrimeService = require(script.Parent.CrimeService)
local DataService = require(script.Parent.DataService)
local EconomyService = require(script.Parent.EconomyService)
local ModShopService = require(script.Parent.ModShopService)
local PlayerSessionService = require(script.Parent.PlayerSessionService)
local RankService = require(script.Parent.RankService)
local RegionService = require(script.Parent.RegionService)
local StateService = require(script.Parent.StateService)
local TeamService = require(script.Parent.TeamService)
local VehicleService = require(script.Parent.VehicleService)
local WeatherService = require(script.Parent.WeatherService)
local Net = require(script.Parent.Parent.Net)

local log = Logger.new("Wanted")

type VehicleProfile = { Model: Model, Color: string, Plate: string }

type Record = {
	Heat: number,
	LastSeenAt: number,
	LastCrimeAt: number,
	LastKnown: Vector3?,
	Vehicle: VehicleProfile?,
	Outfit: number?,
	LastEvadeAt: number,
}

local records: { [Player]: Record } = {}
local detectionModifiers: { (suspect: Player, position: Vector3) -> number } = {}
local starsChanged: Signal.Signal<Player, number, number> = Signal.new()
local arrestedSignal: Signal.Signal<Player, Player?, number> = Signal.new()
-- Extra observers (AI police) that can identify suspects: (suspect, root) -> seen?
local observers: { (suspect: Player, root: BasePart) -> boolean } = {}

local ALWAYS_REPORTED: { [Crime.ReportSource]: boolean } = {
	SpeedTrap = true,
	Alarm = true,
	Camera = true,
	Scanner = true,
	Officer = true,
}

local WantedService = {}
WantedService.Name = "WantedService"
WantedService.Dependencies = {
	"AntiCheatService",
	"CombatService",
	"CrimeService",
	"DataService",
	"EconomyService",
	"ModShopService",
	"PlayerSessionService",
	"RankService",
	"RegionService",
	"StateService",
	"TeamService",
	"VehicleService",
	"WeatherService",
}
WantedService.StarsChanged = starsChanged
WantedService.Arrested = arrestedSignal

local function record(player: Player): Record
	local existing = records[player]
	if existing then
		return existing
	end
	local created: Record = {
		Heat = 0,
		LastSeenAt = 0,
		LastCrimeAt = 0,
		LastKnown = nil,
		Vehicle = nil,
		Outfit = nil,
		LastEvadeAt = 0,
	}
	records[player] = created
	return created
end

local function starsFor(heat: number): number
	local stars = 0
	for index, threshold in Wanted.StarThresholds do
		if heat >= threshold then
			stars = index
		end
	end
	return stars
end

function WantedService.GetStars(player: Player): number
	local value = player:GetAttribute("Stars")
	return if type(value) == "number" then value else 0
end

function WantedService.GetHeat(player: Player): number
	return record(player).Heat
end

local function rootOf(player: Player): BasePart?
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	return if root and root:IsA("BasePart") then root else nil
end

local function detectionScale(): number
	return WeatherService.GetDetection() * (if Clock.IsNight() then Wanted.NightDetection else 1)
end

local function publish(player: Player, rec: Record)
	local previous = WantedService.GetStars(player)
	local stars = starsFor(rec.Heat)
	if stars ~= previous then
		player:SetAttribute("Stars", if stars > 0 then stars else nil)
		starsChanged:Fire(player, stars, previous)
		if stars == 0 then
			rec.Vehicle = nil
			rec.Outfit = nil
			rec.LastKnown = nil
			player:SetAttribute("WantedState", nil)
			player:SetAttribute("LastKnown", nil)
			player:SetAttribute("SearchRadius", nil)
			Net.Notify.Fire(player, { Kind = "Success", Text = "You lost the heat" })
		end
	end
	if stars > 0 then
		player:SetAttribute("SearchRadius", Wanted.SearchRadiusBase + Wanted.SearchRadiusPerStar * stars)
	end
end

function WantedService.AddHeat(player: Player, amount: number)
	local rec = record(player)
	rec.Heat = math.clamp(rec.Heat + amount, 0, Wanted.MaxHeat)
	publish(player, rec)
end

function WantedService.Clear(player: Player)
	local rec = record(player)
	rec.Heat = 0
	publish(player, rec)
end

-- Line of sight from `from` to the offender (ignoring characters and the offender's car).
local function canSee(from: Vector3, offender: Player, target: Vector3, ignore: { Instance }): boolean
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	local exclude = table.clone(ignore)
	for _, other in Players:GetPlayers() do
		if other.Character then
			table.insert(exclude, other.Character)
		end
	end
	local vehicle = VehicleService.GetOccupied(offender)
	if vehicle then
		table.insert(exclude, vehicle.Model)
	end
	params.FilterDescendantsInstances = exclude
	local delta = target - from
	return workspace:Raycast(from, delta, params) == nil
end

-- Returns the witnessing source, or nil if nobody saw it.
local function findWitness(offender: Player, position: Vector3): Crime.ReportSource?
	local scale = detectionScale()
	for _, other in Players:GetPlayers() do
		if other ~= offender then
			local root = rootOf(other)
			if root then
				local range = if TeamService.IsPolice(other) then Wanted.OfficerSightRange else Wanted.WitnessRange
				if (root.Position - position).Magnitude <= range * scale and canSee(root.Position + Vector3.new(0, 1.5, 0), offender, position, {}) then
					return if TeamService.IsPolice(other) then "Officer" else "Witness"
				end
			end
		end
	end
	for _, camera in CollectionService:GetTagged(Tags.SecurityCamera) do
		if camera:IsA("BasePart") and camera:GetAttribute("Disabled") ~= true then
			if (camera.Position - position).Magnitude <= Wanted.CameraRange * scale and canSee(camera.Position, offender, position, { camera }) then
				return "Camera"
			end
		end
	end
	for _, npc in CollectionService:GetTagged(Tags.Witness) do
		local part = if npc:IsA("BasePart") then npc elseif npc:IsA("Model") then npc.PrimaryPart else nil
		if part and (part.Position - position).Magnitude <= Wanted.WitnessRange * scale then
			if canSee(part.Position + Vector3.new(0, 1.5, 0), offender, position, { npc }) then
				return "Witness"
			end
		end
	end
	return nil
end

local function outfitOf(player: Player): number
	local data = DataService.Get(player)
	return if data then data.Outfit else 1
end

local function captureProfiles(player: Player, rec: Record, vehicleModel: Model?)
	local occupied = VehicleService.GetOccupied(player)
	local model = vehicleModel or (if occupied then occupied.Model else nil)
	if model then
		local color = model:GetAttribute("Color")
		local plate = model:GetAttribute("Plate")
		rec.Vehicle = {
			Model = model,
			Color = if type(color) == "string" then color else "",
			Plate = if type(plate) == "string" then plate else "",
		}
	end
	if not occupied then
		rec.Outfit = outfitOf(player)
	end
end

local function dispatch(offender: Player, kind: string, position: Vector3)
	local stars = WantedService.GetStars(offender)
	if stars < Wanted.DispatchMinStars then
		return
	end
	local region = RegionService.GetAt(position)
	for _, officer in TeamService.GetPlayers("Police") do
		Net.Dispatch.Fire(officer, {
			Crime = kind,
			Position = position,
			Stars = stars,
			Suspect = offender.UserId,
			Region = region,
		})
	end
end

local function onCrime(event: Crime.CrimeEvent)
	local offender = event.Offender
	if TeamService.IsPolice(offender) or offender:GetAttribute("JailedUntil") then
		return
	end
	local source: Crime.ReportSource? = event.Source
	if not ALWAYS_REPORTED[event.Source] then
		source = findWitness(offender, event.Position)
	end
	if not source then
		log:Debug(`unwitnessed {event.Kind} by {offender.Name}`)
		return
	end
	local rec = record(offender)
	local before = WantedService.GetStars(offender)
	rec.Heat = math.clamp(rec.Heat + Wanted.CrimeHeat[event.Kind] + (event.HeatBonus or 0), 0, Wanted.MaxHeat)
	rec.LastCrimeAt = os.clock()
	rec.LastSeenAt = os.clock()
	rec.LastKnown = event.Position
	offender:SetAttribute("LastKnown", event.Position)
	offender:SetAttribute("WantedState", "Spotted")
	captureProfiles(offender, rec, event.Vehicle)
	publish(offender, rec)
	if WantedService.GetStars(offender) > before then
		Net.Notify.Fire(offender, { Kind = "Danger", Text = `{event.Kind} reported ({source})` })
	end
	dispatch(offender, event.Kind, event.Position)
end

local function matchesVehicle(rec: Record, model: Model): boolean
	local profile = rec.Vehicle
	if not profile or profile.Model ~= model then
		return false
	end
	return model:GetAttribute("Color") == profile.Color and model:GetAttribute("Plate") == profile.Plate
end

-- Can any officer currently identify this suspect?
local function coverScale(suspect: Player, position: Vector3): number
	local scale = 1
	for _, modifier in detectionModifiers do
		scale *= math.max(0, modifier(suspect, position))
	end
	return scale
end

local function isSpotted(suspect: Player, rec: Record, root: BasePart): boolean
	local scale = detectionScale() * coverScale(suspect, root.Position)
	if scale <= 0 then
		return false
	end
	local vehicle = VehicleService.GetOccupied(suspect)
	for _, officer in TeamService.GetPlayers("Police") do
		local officerRoot = rootOf(officer)
		if officerRoot and not officer:GetAttribute("Downed") then
			local distance = (officerRoot.Position - root.Position).Magnitude
			if distance <= Wanted.OfficerSightRange * scale then
				local identified = distance <= Wanted.CloseIdentifyRange * scale
				if not identified then
					if vehicle then
						identified = matchesVehicle(rec, vehicle.Model)
							and (VehicleService.GetOccupied(officer) ~= nil and distance <= Wanted.PlateScanRange * scale or distance <= Wanted.OfficerSightRange * scale * 0.6)
					else
						identified = rec.Outfit ~= nil and rec.Outfit == outfitOf(suspect)
					end
				end
				if identified and canSee(officerRoot.Position + Vector3.new(0, 1.5, 0), suspect, root.Position, {}) then
					return true
				end
			end
		end
	end
	return false
end

local function breakProfile(player: Player, kind: "Vehicle" | "Outfit")
	local rec = records[player]
	if not rec or rec.Heat <= 0 then
		return
	end
	if player:GetAttribute("WantedState") == "Spotted" then
		Net.Notify.Fire(player, { Kind = "Warning", Text = "Police saw the change — profile still active" })
		return
	end
	local had = if kind == "Vehicle" then rec.Vehicle ~= nil else rec.Outfit ~= nil
	if kind == "Vehicle" then
		rec.Vehicle = nil
	else
		rec.Outfit = nil
	end
	if had then
		rec.Heat *= 1 - Wanted.ProfileBreakHeatCut
		publish(player, rec)
		Net.Notify.Fire(player, { Kind = "Success", Text = `{kind} profile broken — heat reduced` })
	end
end
WantedService.BreakProfile = breakProfile

-- Marks the suspect as just seen at `position` (detective leads, informants).
function WantedService.Reveal(player: Player, position: Vector3)
	local rec = records[player]
	if not rec or rec.Heat <= 0 then
		return
	end
	rec.LastSeenAt = os.clock()
	rec.LastKnown = position
	player:SetAttribute("LastKnown", position)
	publish(player, rec)
end

-- The vehicle model police have on file for this suspect (nil when none).
function WantedService.GetVehicleProfile(player: Player): Model?
	local rec = records[player]
	local profile = rec and rec.Vehicle
	return if profile then profile.Model else nil
end

local function tick(dt: number)
	local now = os.clock()
	for player, rec in records do
		if rec.Heat > 0 and player.Parent == Players and not player:GetAttribute("JailedUntil") then
			local root = rootOf(player)
			if root then
				local seen = isSpotted(player, rec, root)
				if not seen then
					for _, observer in observers do
						if observer(player, root) then
							seen = true
							break
						end
					end
				end
				if seen then
					rec.LastSeenAt = now
					rec.LastKnown = root.Position
					player:SetAttribute("LastKnown", root.Position)
					local vehicle = VehicleService.GetDriven(player)
					if vehicle and VehicleService.GetSpeed(vehicle) > Wanted.EvadeSpeed and now - rec.LastEvadeAt > Wanted.EvadeInterval then
						rec.LastEvadeAt = now
						CrimeService.Report({
							Kind = "EvadingPolice",
							Offender = player,
							Source = "Officer",
							Position = root.Position,
							Vehicle = vehicle.Model,
							OccurredAt = workspace:GetServerTimeNow(),
						})
					end
				end
				local spotted = now - rec.LastSeenAt <= Wanted.SpottedHoldSeconds
				player:SetAttribute("WantedState", if spotted then "Spotted" else "Searching")
				if now - rec.LastSeenAt > Wanted.CooldownDelay then
					local radius = Wanted.SearchRadiusBase + Wanted.SearchRadiusPerStar * WantedService.GetStars(player)
					local lastKnown = rec.LastKnown
					local outside = lastKnown ~= nil and (root.Position - lastKnown).Magnitude > radius
					rec.Heat = math.max(0, rec.Heat - Wanted.DecayPerSecond * dt * (if outside then Wanted.OutsideRadiusDecayMultiplier else 1))
					publish(player, rec)
				end
			end
		end
	end
end

-- ── Arrest & jail ──────────────────────────────────────────────────
local function jailCell(): BasePart?
	local cells = CollectionService:GetTagged(Tags.JailCell)
	local options: { BasePart } = {}
	for _, cell in cells do
		if cell:IsA("BasePart") then
			table.insert(options, cell)
		end
	end
	return if #options > 0 then options[math.random(1, #options)] else nil
end

-- Multiplies police sighting ranges for a suspect (traffic cover, hide spots → 0).
function WantedService.AddDetectionModifier(modifier: (suspect: Player, position: Vector3) -> number)
	table.insert(detectionModifiers, modifier)
end

function WantedService.AddObserver(observer: (suspect: Player, root: BasePart) -> boolean)
	table.insert(observers, observer)
end

local function onArrested(suspect: Player, officer: Player?)
	local stars = math.max(1, WantedService.GetStars(suspect))
	-- Officer reward (once per pair per window). AI arrests pay nobody.
	if not officer then
		Net.Notify.Fire(suspect, { Kind = "Danger", Text = "Arrested by a patrol unit" })
	elseif CombatService.ConsumePairReward(officer, suspect, "arrest") then
		local bounty = math.floor(Wanted.BountyPerStar * stars * LiveEvent.Multiplier("ArrestPay"))
		EconomyService.Add(officer, "Cash", bounty, "bounty")
		RankService.AddRep(officer, "Police", Wanted.PoliceRepPerStar * stars)
		Net.Notify.Fire(officer, { Kind = "Success", Text = `Arrest! Bounty ${bounty}` })
	else
		Net.Notify.Fire(officer, { Kind = "Info", Text = "Arrest logged (no repeat bounty)" })
	end
	-- Suspect penalties.
	local dirty = EconomyService.GetBalance(suspect, "DirtyCash")
	EconomyService.Take(suspect, "DirtyCash", math.floor(dirty * Economy.ArrestDirtyCashLoss), "arrest")
	StateService.SetTransient(suspect, function(state)
		state.DuffelValue = 0
	end)
	WantedService.Clear(suspect)
	arrestedSignal:Fire(suspect, officer, stars)

	local seconds = math.max(Wanted.JailSecondsMin, Wanted.JailSecondsPerStar * stars)
	local releaseAt = workspace:GetServerTimeNow() + seconds
	suspect:SetAttribute("JailedUntil", releaseAt)
	Net.Notify.Fire(suspect, { Kind = "Danger", Text = `Arrested — {seconds}s in county lockup` })

	local cell = jailCell()
	local root = rootOf(suspect)
	if cell and root then
		AntiCheatService.AuthorizeTeleport(suspect, 3)
		root.CFrame = cell.CFrame + Vector3.new(0, 3, 0)
		suspect:SetAttribute("Cuffed", nil)
		suspect:SetAttribute("Jailed", true)
	end
	task.delay(seconds, function()
		if suspect.Parent == Players and suspect:GetAttribute("JailedUntil") == releaseAt then
			suspect:SetAttribute("JailedUntil", nil)
			suspect:SetAttribute("Jailed", nil)
			suspect:SetAttribute("Cuffed", nil)
			TeamService.Spawn(suspect)
		end
	end)
end

-- Keeps jailed players inside their cell.
local function enforceJail()
	for _, player in Players:GetPlayers() do
		if player:GetAttribute("Jailed") then
			local root = rootOf(player)
			local cell = jailCell()
			if root and cell and (root.Position - cell.Position).Magnitude > 30 then
				AntiCheatService.AuthorizeTeleport(player, 2)
				root.CFrame = cell.CFrame + Vector3.new(0, 3, 0)
			end
		end
	end
end

function WantedService:Init() end

function WantedService:Start()
	CrimeService.Reported:Connect(onCrime)
	CombatService.Arrested:Connect(onArrested)
	CombatService.Killed:Connect(function(victim: Player, _killer: Player?)
		local rec = records[victim]
		if rec and rec.Heat > 0 then
			rec.Heat *= Wanted.DeathHeatMultiplier
			rec.Outfit = nil
			publish(victim, rec)
		end
	end)
	ModShopService.Resprayed:Connect(function(player: Player)
		breakProfile(player, "Vehicle")
	end)
	ModShopService.PlateChanged:Connect(function(player: Player)
		breakProfile(player, "Vehicle")
	end)
	TeamService.TeamChanged:Connect(function(player: Player)
		WantedService.Clear(player)
	end)
	TeamService.CharacterSpawned:Connect(function(player: Player)
		if player:GetAttribute("Jailed") then
			task.defer(enforceJail)
		end
	end)
	PlayerSessionService.SessionEnding:Connect(function(session)
		records[session.Player] = nil
	end)

	local accumulator = 0
	RunService.Heartbeat:Connect(function(dt)
		accumulator += dt
		if accumulator >= 0.5 then
			tick(accumulator)
			enforceJail()
			accumulator = 0
		end
	end)
end

return WantedService
