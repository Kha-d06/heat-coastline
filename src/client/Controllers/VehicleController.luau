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
	Steer: number,
	FlippedFor: number,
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

local function step(current: Drive, dt: number)
	local chassis = current.Chassis
	local model = current.Model
	local definition = current.Definition
	local h = definition.Handling
	if chassis.Anchored or chassis.Parent == nil then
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
		for _, name in { "HC_Handbrake", "HC_Nitro", "HC_Horn", "HC_Lights", "HC_Siren", "HC_Radio", "HC_Exit" } do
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
		Steer = 0,
		FlippedFor = 0,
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
