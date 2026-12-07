--!strict
--[[
	VehicleController — client chassis simulation for the vehicle you drive.
	Raycast suspension per wheel, slip-based lateral grip (weather + mods aware), drive /
	brake / reverse / handbrake, nitro (server-approved via NitroActive), self-righting.
	The server validates speed/teleports and owns health, fuel and nitro reserve.

	Controls: WASD / left stick (+R2/L2) · Space handbrake · Shift/X nitro · H/L1 horn ·
	L/DPadUp lights · Q/DPadLeft siren · R/DPadRight radio · F/ButtonB exit
]]

local ContextActionService = game:GetService("ContextActionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Tags = require(ReplicatedStorage.Shared.Config.Tags)
local Racing = require(ReplicatedStorage.Shared.Config.Racing)
local Vehicles = require(ReplicatedStorage.Shared.Config.Vehicles)
local Weapons = require(ReplicatedStorage.Shared.Config.Weapons)
local Water = require(ReplicatedStorage.Shared.Config.Water)
local Weather = require(ReplicatedStorage.Shared.Config.Weather)
local Cleanup = require(ReplicatedStorage.Shared.Core.Cleanup)
local Signal = require(ReplicatedStorage.Shared.Core.Signal)
local CameraController = require(script.Parent.CameraController)
local HudController = require(script.Parent.HudController)
local GpsController = require(script.Parent.GpsController)
local InputController = require(script.Parent.InputController)
local Net = require(script.Parent.Parent.Net)

local WHEELS = { "WheelFL", "WheelFR", "WheelRL", "WheelRR" }
local ACTION_PRIORITY = Enum.ContextActionPriority.High.Value

type Drive = {
	Model: Model,
	Chassis: BasePart,
	Definition: Vehicles.VehicleDefinition,
	Cleaner: Cleanup.Cleaner,
	Handbrake: boolean,
	NitroHeld: boolean,
	Descend: boolean,
	Steer: number,
	FlippedFor: number,
	SpinApplied: number,
	LastVelocity: Vector3,
}

local player = Players.LocalPlayer
local drive: Drive? = nil
local controls: any = nil
local triggerGas = 0
local triggerBrake = 0
local entered: Signal.Signal<Model> = Signal.new()
local exited: Signal.Signal<Model> = Signal.new()

local VehicleController = {}
VehicleController.Name = "VehicleController"
VehicleController.Dependencies = { "CameraController", "GpsController", "HudController", "InputController" }
VehicleController.Entered = entered
VehicleController.Exited = exited

function VehicleController.GetDriven(): Model?
	return if drive then drive.Model else nil
end

-- Visual steer angle (radians) for the wheel animator.
function VehicleController.GetSteer(model: Model): number
	local current = drive
	return if current and current.Model == model then current.Steer else 0
end

local function numberAttribute(model: Model, name: string, default: number): number
	local value = model:GetAttribute(name)
	return if type(value) == "number" then value else default
end

local function traction(): number
	local state = ReplicatedStorage:GetAttribute("Weather")
	local definition = if type(state) == "string" then (Weather :: any)[state] else nil
	return if definition then definition.Traction else 1
end

local function radioCycle(model: Model)
	local options = { "" }
	for _, station in Racing.Stations do
		table.insert(options, station.Id)
	end
	table.insert(options, "Aux")
	local currentStation = model:GetAttribute("RadioStation")
	local index = table.find(options, if type(currentStation) == "string" then currentStation else "") or 1
	Net.RadioSetStation.Fire(options[index % #options + 1])
end

local function inputs(current: Drive): (number, number)
	local move = if controls then controls:GetMoveVector() else Vector3.zero
	local throttle = math.clamp(-move.Z + triggerGas - triggerBrake, -1, 1)
	local disabled = current.Model:GetAttribute("Wrecked") == true or numberAttribute(current.Model, "Fuel", 100) <= 0
	return if disabled then 0 else throttle, math.clamp(move.X, -1, 1)
end

-- Boats: spring buoyancy around SeaLevel, thrust only while floating, yaw steering.
local function stepBoat(current: Drive, dt: number)
	local chassis = current.Chassis
	local h = current.Definition.Handling
	local throttle, steer = inputs(current)
	local mass = chassis.AssemblyMass
	local gravity = workspace.Gravity
	local cf = chassis.CFrame
	local velocity = chassis.AssemblyLinearVelocity
	local depth = (Water.SeaLevel + Water.BoatFloatOffset) - chassis.Position.Y
	if depth > -1 then
		local lift = mass * gravity * (1 + math.max(depth, 0) * Water.BoatBuoyancy) - velocity.Y * mass * Water.BoatDamping
		chassis:ApplyImpulse(Vector3.new(0, math.max(lift, 0) * dt, 0))
		local forward = Vector3.new(cf.LookVector.X, 0, cf.LookVector.Z).Unit
		local right = Vector3.new(cf.RightVector.X, 0, cf.RightVector.Z).Unit
		local speed = velocity:Dot(forward)
		local boost = if current.NitroHeld and current.Model:GetAttribute("NitroActive") == true then current.Definition.NitroBoost else 1
		local top = h.MaxSpeed * boost
		local push = if throttle >= 0 then h.Acceleration * throttle * (1 - math.clamp(speed / top, 0, 1)) else h.Acceleration * 0.5 * throttle
		chassis:ApplyImpulse((forward * push - right * velocity:Dot(right) * Water.BoatLateralDrag) * mass * dt)
		local yawRate = -steer * math.rad(h.SteerAngle) * math.clamp(math.abs(speed) / 30, 0.25, 1) * (if speed < -1 then -1 else 1)
		local angular = chassis.AssemblyAngularVelocity
		chassis.AssemblyAngularVelocity = Vector3.new(angular.X * 0.9, yawRate, angular.Z * 0.9)
	end
	current.Steer = steer * 0.4
	CameraController.SetFovOffset("Vehicle", math.clamp(velocity.Magnitude / h.MaxSpeed, 0, 1) * 10)
end

-- Helicopters: hover with velocity targets; Space/R2 climb, Ctrl/L2 descend, A/D yaw.
local function stepHeli(current: Drive, dt: number)
	local chassis = current.Chassis
	local h = current.Definition.Handling
	local move = if controls then controls:GetMoveVector() else Vector3.zero
	local disabled = current.Model:GetAttribute("Wrecked") == true or numberAttribute(current.Model, "Fuel", 100) <= 0
	local mass = chassis.AssemblyMass
	local velocity = chassis.AssemblyLinearVelocity
	if disabled then
		return -- autorotation: just fall
	end
	local climb = (if current.Handbrake then 1 else 0) - (if current.Descend then 1 else 0) + triggerGas - triggerBrake
	if chassis.Position.Y > Water.HeliMaxAltitude then
		climb = math.min(climb, 0)
	end
	local cf = chassis.CFrame
	local yaw = math.atan2(-cf.LookVector.X, -cf.LookVector.Z)
	local flatForward = Vector3.new(-math.sin(yaw), 0, -math.cos(yaw))
	local target = flatForward * (-move.Z) * h.MaxSpeed + Vector3.new(0, math.clamp(climb, -1, 1) * Water.HeliClimbSpeed, 0)
	local blend = math.min(1, dt * Water.HeliResponsiveness)
	local desired = velocity:Lerp(target, blend)
	-- Cancel gravity and steer velocity.
	chassis:ApplyImpulse((desired - velocity) * mass + Vector3.new(0, workspace.Gravity * mass * dt, 0))
	yaw -= move.X * math.rad(h.SteerAngle) * dt
	local pitch = math.rad(-12) * (-move.Z)
	local roll = math.rad(-10) * move.X
	local upright = CFrame.new(chassis.Position) * CFrame.fromOrientation(pitch, yaw, roll)
	chassis.CFrame = chassis.CFrame:Lerp(upright, math.min(1, dt * 4))
	chassis.AssemblyAngularVelocity = Vector3.zero
	current.Steer = 0
	CameraController.SetFovOffset("Vehicle", math.clamp(velocity.Magnitude / h.MaxSpeed, 0, 1) * 8)
end

local function step(current: Drive, dt: number)
	local chassis = current.Chassis
	local model = current.Model
	local definition = current.Definition
	local h = definition.Handling
	if chassis.Anchored or chassis.Parent == nil then
		return
	end
	if definition.Kind == "Boat" then
		stepBoat(current, dt)
		return
	elseif definition.Kind == "Helicopter" then
		stepHeli(current, dt)
		return
	end

	local engine = 1 + numberAttribute(model, "ModEngine", 0) * Vehicles.Mods.EnginePerLevel
	local brakes = 1 + numberAttribute(model, "ModBrakes", 0) * Vehicles.Mods.BrakesPerLevel
	local gripMultiplier = (1 + numberAttribute(model, "ModHandling", 0) * Vehicles.Mods.HandlingPerLevel) * traction()
	local nitroOn = current.NitroHeld and model:GetAttribute("NitroActive") == true
	local boost = if nitroOn then definition.NitroBoost else 1
	local disabled = model:GetAttribute("Wrecked") == true or numberAttribute(model, "Fuel", 100) <= 0

	local move = if controls then controls:GetMoveVector() else Vector3.zero
	local throttle = math.clamp(-move.Z + triggerGas - triggerBrake, -1, 1)
	local steerInput = math.clamp(move.X, -1, 1)
	if disabled then
		throttle = 0
	end
	-- PIT maneuver (server sets SpinOutUntil/SpinOutDir): lose grip, kick a yaw spin once.
	local spinUntil = numberAttribute(model, "SpinOutUntil", 0)
	if workspace:GetServerTimeNow() < spinUntil then
		gripMultiplier *= 0.15
		throttle = 0
		if current.SpinApplied ~= spinUntil then
			current.SpinApplied = spinUntil
			local direction = numberAttribute(model, "SpinOutDir", 1)
			chassis:ApplyAngularImpulse(chassis.CFrame.UpVector * direction * chassis.AssemblyMass * 9)
		end
	end

	local cf = chassis.CFrame
	local up = cf.UpVector
	local forward = cf.LookVector
	local mass = chassis.AssemblyMass
	local gravity = workspace.Gravity
	local velocity = chassis.AssemblyLinearVelocity
	local speedForward = velocity:Dot(forward)
	local speedRatio = math.clamp(math.abs(speedForward) / h.MaxSpeed, 0, 1)

	local targetSteer = math.rad(h.SteerAngle) * steerInput * (1 - h.SteerSpeedFalloff * speedRatio)
	current.Steer += (targetSteer - current.Steer) * math.min(1, dt * 10)

	local rest = h.SuspensionRest
	local radius = h.WheelRadius
	local springK = mass * gravity / 4 / (rest * 0.5) * (h.SuspensionStiffness / 9)
	local damping = 2 * math.sqrt(springK * mass / 4) * h.SuspensionDamping

	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { model, player.Character :: Instance }

	local grounded = 0
	for _, name in WHEELS do
		local attachment = chassis:FindFirstChild(name)
		if attachment and attachment:IsA("Attachment") then
			local origin = attachment.WorldPosition
			local result = workspace:Raycast(origin, -up * (rest + radius), params)
			if result then
				grounded += 1
				local compression = (rest + radius) - result.Distance
				local pointVelocity = chassis:GetVelocityAtPosition(origin)
				local force = math.max(0, springK * compression - damping * pointVelocity:Dot(up))
				chassis:ApplyImpulseAtPosition(up * force * dt, origin)

				local isFront = name == "WheelFL" or name == "WheelFR"
				local wheelFrame = if isFront then cf * CFrame.Angles(0, -current.Steer, 0) else cf
				local right = wheelFrame.RightVector
				local slip = pointVelocity:Dot(right)
				local grip = (if not isFront and current.Handbrake then h.HandbrakeGrip else h.Grip) * gripMultiplier
				local perFrame = 1 - (1 - math.clamp(grip, 0, 0.98)) ^ (dt * 60)
				chassis:ApplyImpulseAtPosition(-right * slip * (mass / 4) * perFrame, origin)
			end
		end
	end

	if grounded > 0 then
		local groundShare = grounded / 4
		local driveDirection = (forward - up * forward:Dot(up)).Unit
		local popped = if model:GetAttribute("TiresPopped") then Weapons.Combat.SpikedSpeedMultiplier else 1
		local topSpeed = h.MaxSpeed * engine * boost * popped
		local impulse = Vector3.zero
		if throttle > 0.05 then
			if speedForward < -2 then
				impulse = driveDirection * math.min(h.Braking * brakes * dt, -speedForward)
			else
				local ratio = math.clamp(speedForward / topSpeed, 0, 1)
				local acceleration = h.Acceleration * engine * boost * (1 - ratio * ratio)
				impulse = driveDirection * acceleration * throttle * dt
			end
		elseif throttle < -0.05 then
			if speedForward > 2 then
				impulse = -driveDirection * math.min(h.Braking * brakes * dt, speedForward)
			else
				local ratio = math.clamp(-speedForward / h.ReverseSpeed, 0, 1)
				impulse = driveDirection * h.Acceleration * 0.6 * (1 - ratio) * throttle * dt
			end
		else
			impulse = -driveDirection * speedForward * 0.35 * dt
		end
		if current.Handbrake then
			impulse += -driveDirection * math.sign(speedForward) * math.min(math.abs(speedForward), h.Braking * 0.4 * dt)
		end
		chassis:ApplyImpulse(impulse * mass * groundShare)

		-- Roll/pitch stabiliser keeps greybox chassis planted.
		local angular = chassis.AssemblyAngularVelocity
		local right = cf.RightVector
		local roll = angular:Dot(forward)
		local pitch = angular:Dot(right)
		chassis.AssemblyAngularVelocity = angular - (forward * roll + right * pitch) * math.min(1, dt * 4)
	end

	-- Self-righting when flipped and stopped.
	if up.Y < 0.25 and velocity.Magnitude < 6 then
		current.FlippedFor += dt
		if current.FlippedFor > 2 then
			current.FlippedFor = 0
			local look = Vector3.new(forward.X, 0, forward.Z)
			if look.Magnitude < 0.1 then
				look = Vector3.new(0, 0, -1)
			end
			chassis.CFrame = CFrame.lookAt(chassis.Position + Vector3.new(0, 4, 0), chassis.Position + Vector3.new(0, 4, 0) + look.Unit)
			chassis.AssemblyLinearVelocity = Vector3.zero
			chassis.AssemblyAngularVelocity = Vector3.zero
		end
	else
		current.FlippedFor = 0
	end

	-- Camera juice.
	local dv = (velocity - current.LastVelocity).Magnitude
	if dv > 45 then
		CameraController.Shake(math.clamp(dv / 140, 0.2, 0.8))
	end
	current.LastVelocity = velocity
	CameraController.SetFovOffset("Vehicle", speedRatio * 12 + (if nitroOn then 8 else 0))
end

local function bindActions(current: Drive)
	local function signal(kind: Net.VehicleSignalKind)
		Net.VehicleSignal.Fire(kind)
	end

	ContextActionService:BindActionAtPriority("HC_Handbrake", function(_, state)
		current.Handbrake = state == Enum.UserInputState.Begin
		return Enum.ContextActionResult.Sink
	end, false, ACTION_PRIORITY, Enum.KeyCode.Space, Enum.KeyCode.ButtonA)

	ContextActionService:BindActionAtPriority("HC_Nitro", function(_, state)
		if state == Enum.UserInputState.Begin then
			current.NitroHeld = true
			signal("NitroStart")
			CameraController.AddFovKick(5)
		elseif state == Enum.UserInputState.End then
			current.NitroHeld = false
			signal("NitroStop")
		end
		return Enum.ContextActionResult.Sink
	end, false, ACTION_PRIORITY, Enum.KeyCode.LeftShift, Enum.KeyCode.ButtonX)

	local function tap(name: string, kind: Net.VehicleSignalKind?, callback: (() -> ())?, ...: Enum.KeyCode)
		ContextActionService:BindActionAtPriority(name, function(_, state)
			if state == Enum.UserInputState.Begin then
				if kind then
					signal(kind)
				end
				if callback then
					callback()
				end
			end
			return Enum.ContextActionResult.Sink
		end, false, ACTION_PRIORITY, ...)
	end
	ContextActionService:BindActionAtPriority("HC_Descend", function(_, state)
		current.Descend = state == Enum.UserInputState.Begin
		return if current.Definition.Kind == "Helicopter" then Enum.ContextActionResult.Sink else Enum.ContextActionResult.Pass
	end, false, ACTION_PRIORITY, Enum.KeyCode.LeftControl)
	tap("HC_Horn", "Horn", nil, Enum.KeyCode.H, Enum.KeyCode.ButtonL1)
	tap("HC_Lights", "Headlights", nil, Enum.KeyCode.L, Enum.KeyCode.DPadUp)
	tap("HC_Siren", "Siren", nil, Enum.KeyCode.Q, Enum.KeyCode.DPadLeft)
	tap("HC_Radio", nil, function()
		radioCycle(current.Model)
	end, Enum.KeyCode.R, Enum.KeyCode.DPadRight)
	tap("HC_Exit", nil, function()
		local character = player.Character
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")
		if humanoid then
			humanoid.Sit = false
			humanoid.Jump = true
		end
	end, Enum.KeyCode.F, Enum.KeyCode.ButtonB)

	current.Cleaner:Add(function()
		for _, name in { "HC_Descend", "HC_Handbrake", "HC_Nitro", "HC_Horn", "HC_Lights", "HC_Siren", "HC_Radio", "HC_Exit" } do
			ContextActionService:UnbindAction(name)
		end
	end)

	local touchBindings = {
		InputController.BindTouch("Nitro", function()
			current.NitroHeld = not current.NitroHeld
			signal(if current.NitroHeld then "NitroStart" else "NitroStop")
		end),
		InputController.BindTouch("Horn", function()
			signal("Horn")
		end),
		InputController.BindTouch("Lights", function()
			signal("Headlights")
		end),
	}
	for _, connection in touchBindings do
		if connection then
			current.Cleaner:Add(connection)
		end
	end
end

local function radioName(model: Model): string
	local station = model:GetAttribute("RadioStation")
	if type(station) ~= "string" or station == "" then
		return "Radio off  [R]"
	elseif station == "Aux" then
		return "♪ Aux playlist"
	end
	for _, entry in Racing.Stations do
		if entry.Id == station then
			return `♪ {entry.DisplayName}`
		end
	end
	return ""
end

local function startDriving(seat: BasePart)
	local model = seat.Parent
	if not model or not model:IsA("Model") or not model:HasTag(Tags.Vehicle) then
		return
	end
	local chassis = model.PrimaryPart
	local modelId = model:GetAttribute("Model")
	local definition = if type(modelId) == "string" then Vehicles.Definitions[modelId] else nil
	if not chassis or not definition then
		return
	end
	local current: Drive = {
		Model = model,
		Chassis = chassis,
		Definition = definition,
		Cleaner = Cleanup.new(),
		Handbrake = false,
		NitroHeld = false,
		Descend = false,
		Steer = 0,
		FlippedFor = 0,
		SpinApplied = 0,
		LastVelocity = chassis.AssemblyLinearVelocity,
	}
	drive = current
	bindActions(current)

	local hudTimer = 0
	current.Cleaner:Connect(RunService.Heartbeat, function(dt)
		step(current, dt)
		hudTimer += dt
		if hudTimer > 0.1 then
			hudTimer = 0
			HudController.SetVehicle({
				Speed = chassis.AssemblyLinearVelocity.Magnitude,
				Fuel = numberAttribute(model, "Fuel", 100) / 100,
				Nitro = numberAttribute(model, "Nitro", 0),
				Health = numberAttribute(model, "Health", 100) / 100,
				Radio = radioName(model),
			})
		end
	end)
	current.Cleaner:Add(function()
		HudController.SetVehicle(nil)
		CameraController.SetFovOffset("Vehicle", 0)
		if current.NitroHeld then
			Net.VehicleSignal.Fire("NitroStop")
		end
	end)
	entered:Fire(model)
end

local function stopDriving()
	local current = drive
	if current then
		drive = nil
		current.Cleaner:Destroy()
		exited:Fire(current.Model)
	end
end

function VehicleController:Start()
	Net.VehicleReady.On(function(position: Vector3)
		GpsController.SetWaypoint(position, "Your vehicle")
		HudController.Toast("Success", "Vehicle delivered — follow the GPS")
	end)

	local ok, module = pcall(function()
		local playerModule = player:WaitForChild("PlayerScripts"):WaitForChild("PlayerModule")
		return (require :: any)(playerModule)
	end)
	if ok and module then
		controls = module:GetControls()
	end

	UserInputService.InputChanged:Connect(function(input)
		if input.KeyCode == Enum.KeyCode.ButtonR2 then
			triggerGas = input.Position.Z
		elseif input.KeyCode == Enum.KeyCode.ButtonL2 then
			triggerBrake = input.Position.Z
		end
	end)

	local characterCleaner = Cleanup.new()
	local function onCharacter(character: Model)
		characterCleaner:Clean()
		stopDriving()
		local humanoid = character:WaitForChild("Humanoid") :: Humanoid
		characterCleaner:Connect(humanoid:GetPropertyChangedSignal("SeatPart"), function()
			stopDriving()
			local seat = humanoid.SeatPart
			if seat and seat.Name == "DriverSeat" then
				startDriving(seat)
			end
		end)
	end
	if player.Character then
		task.spawn(onCharacter, player.Character)
	end
	player.CharacterAdded:Connect(onCharacter)
	player.CharacterRemoving:Connect(stopDriving)
end

return VehicleController
