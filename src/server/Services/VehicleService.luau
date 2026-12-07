--!strict
--[[
	VehicleService — authoritative vehicle lifecycle.
	• Spawning (personal / job / ambient parked / police / heist), despawn + persistence
	• Seats via ProximityPrompts (Drive / Hotwire / Ride), network ownership to the driver
	• Server validation: speed + teleport checks, impact damage, fuel, nitro reserve
	• Parked ambient cars at `ParkedVehicleSpawn` markers (carjacking/hotwiring targets)
	The client chassis (VehicleController) only simulates forces; every number that matters
	(health, fuel, nitro, ownership, crimes) is decided here.
]]

local CollectionService = game:GetService("CollectionService")
local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Data = require(ReplicatedStorage.Shared.Types.Data)
local Tags = require(ReplicatedStorage.Shared.Config.Tags)
local Vehicles = require(ReplicatedStorage.Shared.Config.Vehicles)
local Cleanup = require(ReplicatedStorage.Shared.Core.Cleanup)
local Logger = require(ReplicatedStorage.Shared.Core.Logger)
local Signal = require(ReplicatedStorage.Shared.Core.Signal)
local RateLimiter = require(ReplicatedStorage.Shared.Util.RateLimiter)
local VehicleFactory = require(script.Parent.Parent.Vehicles.VehicleFactory)
local AntiCheatService = require(script.Parent.AntiCheatService)
local CrimeService = require(script.Parent.CrimeService)
local DataService = require(script.Parent.DataService)
local PlayerSessionService = require(script.Parent.PlayerSessionService)
local RegionService = require(script.Parent.RegionService)
local TeamService = require(script.Parent.TeamService)
local Net = require(script.Parent.Parent.Net)

local log = Logger.new("VehicleService")

export type Kind = "Personal" | "Job" | "Ambient" | "Police" | "Heist"

export type VehicleState = {
	Id: string,
	Model: Model,
	Chassis: BasePart,
	Definition: Vehicles.VehicleDefinition,
	Kind: Kind,
	Owner: Player?,
	RecordUid: string?, -- key into owner's data.Vehicles
	AssignedTo: Player?, -- job vehicles
	Driver: Player?,
	Health: number,
	Fuel: number,
	Nitro: number,
	NitroActive: boolean,
	Mods: Data.ModLevels,
	Wrecked: boolean,
	Locked: boolean,
	Hotwired: { [Player]: boolean },
	LastOccupied: number,
	LastPosition: Vector3,
	LastVelocity: Vector3,
	Strikes: number,
	Distance: number,
	Trunk: { Value: number },
	SpawnMarker: BasePart?,
	Cleaner: Cleanup.Cleaner,
	Meta: { [string]: any },
}

export type SpawnParams = {
	Definition: Vehicles.VehicleDefinition,
	CFrame: CFrame,
	Kind: Kind,
	Color: string?,
	Wrap: string?,
	Custom: { [string]: string }?,
	Plate: string?,
	Owner: Player?,
	RecordUid: string?,
	AssignedTo: Player?,
	Mods: Data.ModLevels?,
	Health: number?,
	Fuel: number?,
	Locked: boolean?,
}

local TICK = 0.1
local NITRO_REGEN_PER_SECOND = 0.04
local AMBIENT_RESPAWN_SECONDS = 120

local folder: Folder
local states: { [Model]: VehicleState } = {}
local signalLimiter = RateLimiter.new(8, 4)

local spawned: Signal.Signal<VehicleState> = Signal.new()
local despawning: Signal.Signal<VehicleState> = Signal.new()
local driverChanged: Signal.Signal<VehicleState, Player?, Player?> = Signal.new()
local wrecked: Signal.Signal<VehicleState> = Signal.new()
local trunkTriggered: Signal.Signal<Player, VehicleState> = Signal.new()
local stolen: Signal.Signal<Player, VehicleState> = Signal.new()
local signalled: Signal.Signal<Player, VehicleState, string> = Signal.new()

local VehicleService = {}
VehicleService.Name = "VehicleService"
VehicleService.Dependencies = { "DataService", "TeamService", "CrimeService", "AntiCheatService", "RegionService" }
VehicleService.Spawned = spawned
VehicleService.Despawning = despawning
VehicleService.DriverChanged = driverChanged
VehicleService.Wrecked = wrecked
VehicleService.TrunkTriggered = trunkTriggered
VehicleService.Stolen = stolen
VehicleService.Signalled = signalled

-- Extra access rules (e.g. crewmates may drive each other's cars). Return true to allow.
local accessRules: { (player: Player, state: VehicleState) -> boolean } = {}

local function playerFromHumanoid(humanoid: Humanoid?): Player?
	local character = humanoid and humanoid.Parent
	if character and character:IsA("Model") then
		return Players:GetPlayerFromCharacter(character)
	end
	return nil
end
VehicleService.PlayerFromHumanoid = playerFromHumanoid

function VehicleService.AddAccessRule(rule: (player: Player, state: VehicleState) -> boolean)
	table.insert(accessRules, rule)
end

function VehicleService.GetFromModel(model: Instance?): VehicleState?
	if model and model:IsA("Model") then
		return states[model]
	end
	return nil
end

function VehicleService.GetAll(): { [Model]: VehicleState }
	return states
end

-- Vehicle the player is seated in (driver or passenger).
function VehicleService.GetOccupied(player: Player): VehicleState?
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	local seat = humanoid and humanoid.SeatPart
	if seat then
		return VehicleService.GetFromModel(seat.Parent)
	end
	return nil
end

function VehicleService.GetDriven(player: Player): VehicleState?
	local state = VehicleService.GetOccupied(player)
	return if state and state.Driver == player then state else nil
end

function VehicleService.GetPersonal(player: Player): VehicleState?
	for _, state in states do
		if state.Owner == player and state.Kind == "Personal" then
			return state
		end
	end
	return nil
end

function VehicleService.GetOccupants(state: VehicleState): { Player }
	local list = {}
	for _, child in state.Model:GetChildren() do
		if child:IsA("Seat") and child.Occupant then
			local occupant = playerFromHumanoid(child.Occupant)
			if occupant then
				table.insert(list, occupant)
			end
		end
	end
	return list
end

function VehicleService.GetSpeed(state: VehicleState): number
	return state.Chassis.AssemblyLinearVelocity.Magnitude
end

function VehicleService.CanDrive(player: Player, state: VehicleState): boolean
	if state.Wrecked then
		return false
	end
	local teamOnly = state.Definition.TeamOnly
	if teamOnly == "Police" and not TeamService.IsPolice(player) then
		return false
	end
	if state.Kind == "Job" then
		return state.AssignedTo == player
	end
	if state.Kind == "Heist" then
		return state.Meta.Drivable == true
	end
	if not state.Locked or state.Owner == player or state.Hotwired[player] then
		return true
	end
	for _, rule in accessRules do
		if rule(player, state) then
			return true
		end
	end
	return false
end

local function modMultiplier(state: VehicleState, key: "Engine" | "Brakes" | "Handling" | "Nitro" | "Armor"): number
	local mods = state.Mods
	if key == "Engine" then
		return 1 + mods.Engine * Vehicles.Mods.EnginePerLevel
	elseif key == "Brakes" then
		return 1 + mods.Brakes * Vehicles.Mods.BrakesPerLevel
	elseif key == "Handling" then
		return 1 + mods.Handling * Vehicles.Mods.HandlingPerLevel
	elseif key == "Nitro" then
		return 1 + mods.Nitro * Vehicles.Mods.NitroPerLevel
	end
	return 1 - mods.Armor * Vehicles.Mods.ArmorPerLevel
end


-- Pushes gameplay numbers to Model attributes (read by the client chassis + HUD).
local function publish(state: VehicleState)
	local model = state.Model
	model:SetAttribute("Health", math.floor(state.Health / state.Definition.MaxHealth * 100))
	model:SetAttribute("Fuel", math.floor(state.Fuel))
	model:SetAttribute("Nitro", state.Nitro)
	model:SetAttribute("NitroActive", state.NitroActive)
	model:SetAttribute("Wrecked", state.Wrecked)
	model:SetAttribute("Locked", state.Locked)
	model:SetAttribute("ModEngine", state.Mods.Engine)
	model:SetAttribute("ModBrakes", state.Mods.Brakes)
	model:SetAttribute("ModHandling", state.Mods.Handling)
	model:SetAttribute("ModNitro", state.Mods.Nitro)
	model:SetAttribute("ModArmor", state.Mods.Armor)
end
VehicleService.Publish = publish

local function seatOf(state: VehicleState, name: string): Seat?
	local seat = state.Model:FindFirstChild(name)
	return if seat and seat:IsA("Seat") then seat else nil
end

local function humanoidOf(player: Player): Humanoid?
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if humanoid and humanoid.Health > 0 then
		return humanoid
	end
	return nil
end

local function within(player: Player, position: Vector3, distance: number): boolean
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	return root ~= nil and root:IsA("BasePart") and (root.Position - position).Magnitude <= distance
end

local function eject(seat: Seat)
	local occupant = seat.Occupant
	if occupant then
		occupant.Sit = false
		occupant.Jump = true
		local weld = seat:FindFirstChild("SeatWeld")
		if weld then
			weld:Destroy()
		end
	end
end

function VehicleService.EjectAll(state: VehicleState)
	for _, child in state.Model:GetChildren() do
		if child:IsA("Seat") then
			eject(child)
		end
	end
end

-- Seats `player` as driver; ejects a current driver (carjacking) if `force`.
function VehicleService.SeatDriver(player: Player, state: VehicleState, force: boolean?): boolean
	local seat = seatOf(state, "DriverSeat")
	local humanoid = humanoidOf(player)
	if not seat or not humanoid or humanoid.SeatPart then
		return false
	end
	if seat.Occupant then
		if not force then
			return false
		end
		eject(seat)
		task.wait(0.15)
	end
	state.Chassis.Anchored = false
	AntiCheatService.AuthorizeTeleport(player, 1.5)
	seat:Sit(humanoid)
	return true
end

function VehicleService.SeatPassenger(player: Player, state: VehicleState): boolean
	local humanoid = humanoidOf(player)
	if not humanoid or humanoid.SeatPart then
		return false
	end
	for index = 2, 4 do
		local seat = seatOf(state, `Seat{index}`)
		if seat and not seat.Occupant then
			AntiCheatService.AuthorizeTeleport(player, 1.5)
			seat:Sit(humanoid)
			return true
		end
	end
	return false
end

local function persist(state: VehicleState)
	local owner, uid = state.Owner, state.RecordUid
	if owner and uid and state.Kind == "Personal" then
		DataService.Update(owner, function(data)
			local record = data.Vehicles[uid]
			if record then
				record.Health = if state.Wrecked then 0 else math.floor(state.Health / state.Definition.MaxHealth * 100)
				record.Fuel = math.floor(state.Fuel)
			end
		end)
	end
end

function VehicleService.Despawn(state: VehicleState, reason: string)
	if not states[state.Model] then
		return
	end
	despawning:Fire(state)
	persist(state)
	VehicleService.EjectAll(state)
	states[state.Model] = nil
	state.Cleaner:Destroy()
	log:Debug(`despawn {state.Definition.Id} ({reason})`)

	local marker = state.SpawnMarker
	if state.Kind == "Ambient" and marker then
		task.delay(AMBIENT_RESPAWN_SECONDS, function()
			VehicleService.SpawnAmbient(marker)
		end)
	end
end

local function wreck(state: VehicleState)
	if state.Wrecked then
		return
	end
	state.Wrecked = true
	state.Health = 0
	state.NitroActive = false
	publish(state)
	local fire = Instance.new("Fire")
	fire.Size = 8
	fire.Heat = 12
	fire.Parent = state.Chassis
	local smoke = Instance.new("Smoke")
	smoke.Opacity = 0.4
	smoke.RiseVelocity = 8
	smoke.Parent = state.Chassis
	wrecked:Fire(state)
	task.delay(2, function()
		if states[state.Model] then
			VehicleService.EjectAll(state)
		end
	end)
	task.delay(25, function()
		if states[state.Model] then
			VehicleService.Despawn(state, "wrecked")
		end
	end)
end

function VehicleService.Damage(state: VehicleState, amount: number)
	if state.Wrecked or amount <= 0 then
		return
	end
	state.Health = math.max(0, state.Health - amount * modMultiplier(state, "Armor"))
	publish(state)
	if state.Health <= 0 then
		wreck(state)
	end
end

function VehicleService.Repair(state: VehicleState)
	state.Health = state.Definition.MaxHealth
	state.Model:SetAttribute("TiresPopped", nil)
	publish(state)
end

function VehicleService.Refuel(state: VehicleState)
	state.Fuel = 100
	publish(state)
end

local function onDriverSeatChanged(state: VehicleState)
	local seat = seatOf(state, "DriverSeat")
	if not seat then
		return
	end
	local previous = state.Driver
	local occupant = seat.Occupant
	local driver = playerFromHumanoid(occupant)

	if driver and not VehicleService.CanDrive(driver, state) then
		-- Sat via physics/exploit without permission.
		eject(seat)
		return
	end
	state.Driver = driver
	state.LastOccupied = os.clock()
	if driver then
		state.Chassis.Anchored = false
		local ok = pcall(function()
			state.Chassis:SetNetworkOwner(driver)
		end)
		if not ok then
			log:Warn("could not set network owner")
		end
	else
		state.NitroActive = false
		if not state.Chassis.Anchored then
			pcall(function()
				state.Chassis:SetNetworkOwner(nil)
			end)
		end
	end
	state.Model:SetAttribute("DriverUserId", if driver then driver.UserId else nil)
	publish(state)
	driverChanged:Fire(state, driver, previous)
end

local function trackOccupancy(state: VehicleState)
	for _, child in state.Model:GetChildren() do
		if child:IsA("Seat") then
			local seat = child
			local current: Player? = nil
			state.Cleaner:Connect(seat:GetPropertyChangedSignal("Occupant"), function()
				if current then
					current:SetAttribute("InVehicle", nil)
				end
				local occupant = seat.Occupant
				current = playerFromHumanoid(occupant)
				if current then
					current:SetAttribute("InVehicle", state.Id)
					state.LastOccupied = os.clock()
				end
				if seat.Name == "DriverSeat" then
					onDriverSeatChanged(state)
				end
			end)
			state.Cleaner:Add(function()
				if current then
					current:SetAttribute("InVehicle", nil)
				end
			end)
		end
	end
end

local function addPrompts(state: VehicleState)
	local chassis = state.Chassis
	local displayName = state.Definition.DisplayName

	local drive = Instance.new("ProximityPrompt")
	drive.Name = "DrivePrompt"
	drive.ActionText = "Drive"
	drive.ObjectText = displayName
	drive.KeyboardKeyCode = Enum.KeyCode.E
	drive.GamepadKeyCode = Enum.KeyCode.ButtonY
	drive.MaxActivationDistance = 12
	drive.RequiresLineOfSight = false
	drive.Parent = chassis

	local hotwire = Instance.new("ProximityPrompt")
	hotwire.Name = "HotwirePrompt"
	hotwire.ActionText = "Hotwire"
	hotwire.ObjectText = displayName
	hotwire.HoldDuration = Vehicles.HotwireSeconds
	hotwire.KeyboardKeyCode = Enum.KeyCode.E
	hotwire.GamepadKeyCode = Enum.KeyCode.ButtonY
	hotwire.MaxActivationDistance = 10
	hotwire.RequiresLineOfSight = false
	hotwire.Parent = chassis

	local ride = Instance.new("ProximityPrompt")
	ride.Name = "RidePrompt"
	ride.ActionText = "Ride"
	ride.ObjectText = displayName
	ride.KeyboardKeyCode = Enum.KeyCode.F
	ride.GamepadKeyCode = Enum.KeyCode.ButtonX
	ride.MaxActivationDistance = 12
	ride.RequiresLineOfSight = false
	ride.UIOffset = Vector2.new(0, 60)
	ride.Enabled = state.Definition.Seats > 1
	ride.Parent = chassis

	local trunkAttachment = Instance.new("Attachment")
	trunkAttachment.Name = "TrunkPoint"
	trunkAttachment.Position = Vector3.new(0, 0, state.Definition.BodySize.Z / 2 + 0.5)
	trunkAttachment.Parent = chassis
	local trunk = Instance.new("ProximityPrompt")
	trunk.Name = "TrunkPrompt"
	trunk.ActionText = "Trunk"
	trunk.ObjectText = displayName
	trunk.KeyboardKeyCode = Enum.KeyCode.T
	trunk.GamepadKeyCode = Enum.KeyCode.DPadDown
	trunk.MaxActivationDistance = 7
	trunk.RequiresLineOfSight = false
	trunk.Enabled = state.Definition.TrunkCapacity > 0
	trunk.Parent = trunkAttachment

	state.Cleaner:Connect(drive.Triggered, function(player: Player)
		if VehicleService.CanDrive(player, state) and within(player, chassis.Position, 16) then
			VehicleService.SeatDriver(player, state, false)
		end
	end)

	state.Cleaner:Connect(hotwire.Triggered, function(player: Player)
		if state.Wrecked or not TeamService.IsCriminal(player) or not within(player, chassis.Position, 14) then
			return
		end
		if state.Definition.TeamOnly == "Police" or state.Kind == "Job" or state.Kind == "Heist" then
			return
		end
		if VehicleService.CanDrive(player, state) then
			VehicleService.SeatDriver(player, state, false)
			return
		end
		local victim = state.Driver
		state.Hotwired[player] = true
		state.Model:SetAttribute(`Hotwired_{player.UserId}`, true)
		local kind = if victim then "Carjacking" else "VehicleTheft"
		local region = RegionService.GetAt(chassis.Position)
		CrimeService.Report({
			Kind = kind,
			Offender = player,
			Source = "Witness",
			Position = chassis.Position,
			Region = region :: any,
			Vehicle = state.Model,
			OccurredAt = workspace:GetServerTimeNow(),
		})
		stolen:Fire(player, state)
		VehicleService.SeatDriver(player, state, true)
		if victim then
			Net.Notify.Fire(victim, { Kind = "Danger", Text = `{player.DisplayName} carjacked you!` })
		end
	end)

	state.Cleaner:Connect(ride.Triggered, function(player: Player)
		if state.Wrecked or not within(player, chassis.Position, 16) then
			return
		end
		-- Passengers need the driver's or owner's vehicle to be unlocked to them, or be a crewmate.
		if VehicleService.CanDrive(player, state) or state.Driver ~= nil then
			VehicleService.SeatPassenger(player, state)
		end
	end)

	state.Cleaner:Connect(trunk.Triggered, function(player: Player)
		if within(player, trunkAttachment.WorldPosition, 10) and (VehicleService.CanDrive(player, state) or state.Hotwired[player]) then
			trunkTriggered:Fire(player, state)
		end
	end)
end

function VehicleService.Spawn(params: SpawnParams): VehicleState
	local definition = params.Definition
	local plate = params.Plate or string.upper(string.sub(HttpService:GenerateGUID(false), 1, 6))
	local model = VehicleFactory.Build(definition, params.Color or "Pearl", plate, params.CFrame)
	if params.Wrap and params.Wrap ~= "" then
		VehicleFactory.ApplyWrap(model, params.Wrap)
	end
	if params.Custom then
		VehicleFactory.ApplyCustom(model, params.Custom)
	end
	local id = HttpService:GenerateGUID(false)
	local cleaner = Cleanup.new()
	cleaner:Add(model)
	local chassis = model.PrimaryPart
	assert(chassis, "vehicle has no chassis")

	local state: VehicleState = {
		Id = id,
		Model = model,
		Chassis = chassis,
		Definition = definition,
		Kind = params.Kind,
		Owner = params.Owner,
		RecordUid = params.RecordUid,
		AssignedTo = params.AssignedTo,
		Driver = nil,
		Health = definition.MaxHealth * math.clamp((params.Health or 100) / 100, 0.05, 1),
		Fuel = math.clamp(params.Fuel or 100, 0, 100),
		Nitro = 1,
		NitroActive = false,
		Mods = params.Mods or { Engine = 0, Brakes = 0, Handling = 0, Nitro = 0, Armor = 0 },
		Wrecked = false,
		Locked = if params.Locked == nil then true else params.Locked,
		Hotwired = {},
		LastOccupied = os.clock(),
		LastPosition = params.CFrame.Position,
		LastVelocity = Vector3.zero,
		Strikes = 0,
		Distance = 0,
		Trunk = { Value = 0 },
		SpawnMarker = nil,
		Cleaner = cleaner,
		Meta = {},
	}

	model:SetAttribute("VehicleId", id)
	model:SetAttribute("Kind", params.Kind)
	model:SetAttribute("DisplayName", definition.DisplayName)
	model:SetAttribute("OwnerUserId", if params.Owner then params.Owner.UserId else nil)
	model:SetAttribute("AssignedUserId", if params.AssignedTo then params.AssignedTo.UserId else nil)
	model:SetAttribute("TeamOnly", definition.TeamOnly)
	model:SetAttribute("Siren", false)
	model:SetAttribute("Headlights", false)
	model:SetAttribute("RadioStation", "")
	model.ModelStreamingMode = Enum.ModelStreamingMode.Atomic
	publish(state)
	addPrompts(state)
	trackOccupancy(state)
	CollectionService:AddTag(model, Tags.Vehicle)

	states[model] = state
	model.Parent = folder
	-- Settle on the ground before sleeping.
	chassis.Anchored = false
	spawned:Fire(state)
	return state
end

function VehicleService.SpawnAmbient(marker: BasePart)
	if marker.Parent == nil then
		return
	end
	-- Don't pop cars into existence in front of players.
	for _, player in Players:GetPlayers() do
		if within(player, marker.Position, 150) then
			task.delay(30, VehicleService.SpawnAmbient, marker)
			return
		end
	end
	local modelId = marker:GetAttribute("Model")
	local definition = if type(modelId) == "string" then Vehicles.Definitions[modelId] else nil
	if not definition then
		local options = { "Compact", "Sedan", "Sedan", "Muscle", "Van", "Offroad", "Sports" }
		definition = Vehicles.Definitions[options[math.random(1, #options)]]
	end
	local colors = { "Pearl", "Midnight", "Gunmetal", "Crimson", "Cyan", "Sunset", "Lime" }
	local state = VehicleService.Spawn({
		Definition = definition :: Vehicles.VehicleDefinition,
		CFrame = marker.CFrame - Vector3.new(0, marker.Size.Y / 2, 0),
		Kind = "Ambient",
		Color = colors[math.random(1, #colors)],
		Health = 100,
		Fuel = math.random(35, 100),
		Locked = true,
	})
	state.SpawnMarker = marker
end

-- Validation + simulation bookkeeping for one vehicle.
local function step(state: VehicleState, dt: number, now: number)
	local chassis = state.Chassis
	if chassis.Parent == nil then
		return
	end
	local position = chassis.Position
	local velocity = chassis.AssemblyLinearVelocity
	local definition = state.Definition

	-- Impact damage from sudden velocity change.
	local dv = (velocity - state.LastVelocity).Magnitude
	if dv > Vehicles.ImpactDamageThreshold and not chassis.Anchored then
		VehicleService.Damage(state, (dv - Vehicles.ImpactDamageThreshold) * Vehicles.ImpactDamageScale)
	end

	-- Speed / teleport validation for player-driven vehicles.
	local driver = state.Driver
	if driver then
		local horizontal = Vector3.new(velocity.X, 0, velocity.Z).Magnitude
		local limit = definition.Handling.MaxSpeed * modMultiplier(state, "Engine") * definition.NitroBoost + 30
		local moved = (Vector3.new(position.X, 0, position.Z) - Vector3.new(state.LastPosition.X, 0, state.LastPosition.Z)).Magnitude
		if horizontal > limit or moved > limit * dt * 2 + 40 then
			state.Strikes += 1
			if state.Strikes >= 3 then
				AntiCheatService.Flag(driver, string.format("vehicle speed %.0f (limit %.0f)", horizontal, limit))
				pcall(function()
					chassis:SetNetworkOwner(nil)
				end)
				chassis.CFrame = CFrame.new(state.LastPosition) * (chassis.CFrame - chassis.Position)
				chassis.AssemblyLinearVelocity = Vector3.zero
				task.delay(0.5, function()
					if state.Driver == driver and chassis.Parent then
						pcall(function()
							chassis:SetNetworkOwner(driver)
						end)
					end
				end)
				state.Strikes = 0
				state.LastVelocity = Vector3.zero
				return
			end
		else
			state.Strikes = math.max(0, state.Strikes - 1)
			state.Distance += moved
			state.Fuel = math.max(0, state.Fuel - moved * definition.FuelPerStud)
		end
	end

	-- Nitro reserve.
	if state.NitroActive then
		state.Nitro -= dt / math.max(0.1, definition.NitroSeconds * modMultiplier(state, "Nitro"))
		if state.Nitro <= 0 or not driver then
			state.Nitro = math.max(0, state.Nitro)
			state.NitroActive = false
			state.Model:SetAttribute("NitroActive", false)
		end
	elseif state.Nitro < 1 then
		state.Nitro = math.min(1, state.Nitro + NITRO_REGEN_PER_SECOND * dt)
	end

	-- Sleep parked vehicles (saves physics budget).
	if not driver and not chassis.Anchored and velocity.Magnitude < 1.5 and now - state.LastOccupied > Vehicles.ParkSeconds then
		chassis.Anchored = true
	end

	state.LastPosition = position
	state.LastVelocity = velocity
end

local function onSignal(player: Player, kind: Net.VehicleSignalKind)
	if not signalLimiter:Allow(player) then
		return
	end
	local state = VehicleService.GetDriven(player)
	if not state then
		return
	end
	local model = state.Model
	if kind == "Horn" then
		model:SetAttribute("HornAt", workspace:GetServerTimeNow())
	elseif kind == "Headlights" then
		model:SetAttribute("Headlights", not model:GetAttribute("Headlights"))
	elseif kind == "Siren" then
		if state.Definition.Siren then
			model:SetAttribute("Siren", not model:GetAttribute("Siren"))
		end
	elseif kind == "NitroStart" then
		if state.Nitro > 0.05 and state.Definition.NitroSeconds > 0 and not state.Wrecked then
			state.NitroActive = true
			model:SetAttribute("NitroActive", true)
		end
	elseif kind == "NitroStop" then
		state.NitroActive = false
		model:SetAttribute("NitroActive", false)
	end
	signalled:Fire(player, state, kind)
end

function VehicleService:Init()
	local existing = workspace:FindFirstChild("Vehicles")
	if existing and existing:IsA("Folder") then
		folder = existing
	else
		folder = Instance.new("Folder")
		folder.Name = "Vehicles"
		folder.Parent = workspace
	end

	PlayerSessionService.SessionEnding:Connect(function(session)
		for _, state in table.clone(states) do
			if state.Owner == session.Player or state.AssignedTo == session.Player then
				VehicleService.Despawn(state, "owner left")
			end
			state.Hotwired[session.Player] = nil
		end
	end)
end

function VehicleService:Start()
	Net.VehicleSignal.On(onSignal)

	for _, marker in CollectionService:GetTagged(Tags.ParkedVehicleSpawn) do
		if marker:IsA("BasePart") then
			task.spawn(VehicleService.SpawnAmbient, marker)
		end
	end

	local accumulator = 0
	local publishAccumulator = 0
	RunService.Heartbeat:Connect(function(dt)
		accumulator += dt
		publishAccumulator += dt
		if accumulator < TICK then
			return
		end
		local elapsed = accumulator
		accumulator = 0
		local now = os.clock()
		for _, state in states do
			step(state, elapsed, now)
		end
		if publishAccumulator > 0.5 then
			publishAccumulator = 0
			for _, state in states do
				if state.Driver then
					state.Model:SetAttribute("Fuel", math.floor(state.Fuel))
					state.Model:SetAttribute("Nitro", math.floor(state.Nitro * 100) / 100)
				end
			end
		end
	end)

	-- Abandon cleanup.
	while true do
		task.wait(10)
		local now = os.clock()
		for _, state in table.clone(states) do
			if not state.Driver and #VehicleService.GetOccupants(state) == 0 and now - state.LastOccupied > Vehicles.AbandonSeconds then
				local owner = state.Owner
				local ownerNear = owner ~= nil and within(owner, state.Chassis.Position, 400)
				if state.Kind ~= "Personal" or not ownerNear then
					if state.Kind ~= "Ambient" or next(state.Hotwired) ~= nil then
						VehicleService.Despawn(state, "abandoned")
					end
				end
			end
		end
	end
end

return VehicleService
