--!strict
--[[
	MovementController — sprint + stamina and context parkour (vault / ledge climb).
	Jump into an obstacle while moving: ≤ VaultMaxHeight vaults over, ≤ ClimbMaxHeight
	climbs onto it. Server sanity is enforced by AntiCheatService (speed limits).
]]

local ContextActionService = game:GetService("ContextActionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Movement = require(ReplicatedStorage.Shared.Config.Movement)
local Cleanup = require(ReplicatedStorage.Shared.Core.Cleanup)
local Signal = require(ReplicatedStorage.Shared.Core.Signal)
local InputController = require(script.Parent.InputController)
local StateController = require(script.Parent.StateController)

local player = Players.LocalPlayer

local stamina = Movement.StaminaMax
local sprintHeld = false
local sprintToggled = false
local lastDrain = 0
local busy = false
local heavyFactor = 1
local staminaChanged: Signal.Signal<number> = Signal.new()
local parkoured: Signal.Signal<string> = Signal.new()

local MovementController = {}
MovementController.Name = "MovementController"
MovementController.Dependencies = { "InputController", "StateController" }
MovementController.StaminaChanged = staminaChanged
MovementController.Parkoured = parkoured

function MovementController.GetStamina(): number
	return stamina / Movement.StaminaMax
end

function MovementController.IsSprinting(): boolean
	return (sprintHeld or sprintToggled) and stamina > 0
end

local function probe(root: BasePart, humanoid: Humanoid): (string?, Vector3?)
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { root.Parent :: Instance }

	local look = Vector3.new(root.CFrame.LookVector.X, 0, root.CFrame.LookVector.Z).Unit
	local feet = root.Position - Vector3.new(0, humanoid.HipHeight + root.Size.Y / 2, 0)

	-- Something in front at knee height?
	local knee = workspace:Raycast(feet + Vector3.new(0, 1.2, 0), look * Movement.ParkourReach, params)
	if not knee then
		return nil, nil
	end
	-- Find the obstacle top by casting down from above it.
	local probeStart = feet + look * (Movement.ParkourReach + 0.8) + Vector3.new(0, Movement.ClimbMaxHeight + 1, 0)
	local down = workspace:Raycast(probeStart, Vector3.new(0, -(Movement.ClimbMaxHeight + 1.5), 0), params)
	if not down then
		return nil, nil
	end
	local height = down.Position.Y - feet.Y
	if height < 1 then
		return nil, nil
	end
	-- Head clearance above the landing spot.
	if workspace:Raycast(down.Position + Vector3.new(0, 0.2, 0), Vector3.new(0, 5, 0), params) then
		return nil, nil
	end
	if height <= Movement.VaultMaxHeight then
		-- Vault lands beyond the obstacle if there's floor there; otherwise step up on it.
		local beyond = workspace:Raycast(
			down.Position + look * 3 + Vector3.new(0, 1, 0),
			Vector3.new(0, -(height + 3), 0),
			params
		)
		if beyond and math.abs(beyond.Position.Y - feet.Y) < 2 then
			return "Vault", beyond.Position
		end
		return "Climb", down.Position
	elseif height <= Movement.ClimbMaxHeight then
		return "Climb", down.Position
	end
	return nil, nil
end

local function perform(kind: string, landing: Vector3, root: BasePart, humanoid: Humanoid)
	busy = true
	stamina = math.max(0, stamina - Movement.ParkourStaminaCost)
	lastDrain = os.clock()
	parkoured:Fire(kind)

	local start = root.CFrame
	local duration = if kind == "Vault" then Movement.VaultDuration else Movement.ClimbDuration
	local targetPosition = landing + Vector3.new(0, humanoid.HipHeight + root.Size.Y / 2, 0)
	local apex = math.max(start.Position.Y, targetPosition.Y) + (if kind == "Vault" then 1.5 else 0.5)
	local rotation = start - start.Position

	humanoid.AutoRotate = false
	humanoid:ChangeState(Enum.HumanoidStateType.Physics)
	local elapsed = 0
	while elapsed < duration and root.Parent and humanoid.Health > 0 do
		elapsed += RunService.Heartbeat:Wait()
		local t = math.clamp(elapsed / duration, 0, 1)
		local eased = 1 - (1 - t) ^ 3
		local horizontal = start.Position:Lerp(targetPosition, eased)
		-- Climb rises first then moves forward; vault arcs.
		local y = if kind == "Climb"
			then start.Position.Y + (targetPosition.Y - start.Position.Y) * math.min(1, t * 1.6)
			else start.Position.Y + (apex - start.Position.Y) * math.sin(t * math.pi) + (targetPosition.Y - start.Position.Y) * t
		root.CFrame = CFrame.new(horizontal.X, y, horizontal.Z) * rotation
		root.AssemblyLinearVelocity = Vector3.zero
	end
	humanoid:ChangeState(Enum.HumanoidStateType.Running)
	humanoid.AutoRotate = true
	busy = false
end

local function bindCharacter(character: Model, cleaner: Cleanup.Cleaner)
	local humanoid = character:WaitForChild("Humanoid") :: Humanoid
	local root = character:WaitForChild("HumanoidRootPart") :: BasePart
	stamina = Movement.StaminaMax

	cleaner:Connect(UserInputService.JumpRequest, function()
		if busy or humanoid.SeatPart or humanoid.Health <= 0 then
			return
		end
		if humanoid.MoveDirection.Magnitude < 0.2 or stamina < Movement.ParkourStaminaCost then
			return
		end
		local kind, landing = probe(root, humanoid)
		if kind and landing then
			humanoid.Jump = false
			task.spawn(perform, kind, landing, root, humanoid)
		end
	end)

	cleaner:Connect(RunService.Heartbeat, function(dt)
		local moving = humanoid.MoveDirection.Magnitude > 0.1
		local wantsSprint = (sprintHeld or sprintToggled) and moving and not humanoid.SeatPart
		local now = os.clock()

		if wantsSprint and stamina > 0 and (stamina > Movement.StaminaMinToSprint or humanoid.WalkSpeed > Movement.WalkSpeed) then
			stamina = math.max(0, stamina - Movement.StaminaDrainPerSecond * dt)
			lastDrain = now
			humanoid.WalkSpeed = Movement.SprintSpeed * heavyFactor
		else
			if not moving then
				sprintToggled = false
			end
			humanoid.WalkSpeed = Movement.WalkSpeed * heavyFactor
			if now - lastDrain > Movement.StaminaRegenDelay then
				stamina = math.min(Movement.StaminaMax, stamina + Movement.StaminaRegenPerSecond * dt)
			end
		end
		-- Server-driven restraint states (downed, tased, cuffed, jailed) freeze movement.
		local player = Players.LocalPlayer
		if
			player:GetAttribute("Downed")
			or player:GetAttribute("Tased")
			or player:GetAttribute("Cuffed")
		then
			humanoid.WalkSpeed = 0
			humanoid.Jump = false
		end
		staminaChanged:Fire(stamina / Movement.StaminaMax)
	end)
end

function MovementController:Start()
	ContextActionService:BindAction("HC_Sprint", function(_, state, input)
		if input.UserInputType == Enum.UserInputType.Keyboard then
			sprintHeld = state == Enum.UserInputState.Begin
		elseif state == Enum.UserInputState.Begin then
			sprintToggled = not sprintToggled
		end
		return Enum.ContextActionResult.Pass
	end, false, Enum.KeyCode.LeftShift, Enum.KeyCode.ButtonL3)

	InputController.BindTouch("Sprint", function()
		sprintToggled = not sprintToggled
	end)

	StateController.Observe(function(state)
		local capacity = math.max(1, state.DuffelCapacity)
		local load = math.clamp(state.DuffelValue / capacity, 0, 1)
		heavyFactor = 1 - (1 - Movement.CarryHeavySpeedMultiplier) * load
	end)

	local characterCleaner = Cleanup.new()
	local function onCharacter(character: Model)
		characterCleaner:Clean()
		task.spawn(bindCharacter, character, characterCleaner)
	end
	if player.Character then
		onCharacter(player.Character)
	end
	player.CharacterAdded:Connect(onCharacter)
end

return MovementController
