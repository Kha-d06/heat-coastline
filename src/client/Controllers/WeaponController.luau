--!strict
--[[
	WeaponController — aiming, firing, reloading and combat feedback.
	Client predicts tracers + ammo; the server validates every shot (CombatService).
	PC: 1/2/3 equip · LMB fire · R reload · G spike strip · B roadblock (police)
	Gamepad: L1 cycle · R2 fire · X reload · Touch: Fire / Reload buttons.
]]

local ContextActionService = game:GetService("ContextActionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Audio = require(ReplicatedStorage.Shared.Config.Audio)
local Weapons = require(ReplicatedStorage.Shared.Config.Weapons)
local Pool = require(ReplicatedStorage.Shared.Util.Pool)
local AudioController = require(script.Parent.AudioController)
local CameraController = require(script.Parent.CameraController)
local HudController = require(script.Parent.HudController)
local InputController = require(script.Parent.InputController)
local Net = require(script.Parent.Parent.Net)

local player = Players.LocalPlayer
local SLOTS: { Weapons.Slot } = { "Primary", "Sidearm", "Utility" }

local equipped: string? = nil
local ammo = 0
local reloading = false
local triggerHeld = false
local lastShot = 0
local slotIndex = 0

local WeaponController = {}
WeaponController.Name = "WeaponController"
WeaponController.Dependencies = { "AudioController", "CameraController", "HudController", "InputController" }

function WeaponController.GetEquipped(): string?
	return equipped
end

local function playSound(id: string, parent: Instance, volume: number)
	AudioController.Play(id, parent, "Effects", volume)
end

local function gunshotFor(weaponId: string?): string
	local specific = if weaponId then Audio.Weapons[weaponId] else nil
	return if specific and specific ~= "" then specific else Audio.Gunshot
end

-- Tracers are pooled: automatic fire would otherwise create/destroy dozens of parts a second.
local tracerPool = Pool.new(function(): Part
	local beam = Instance.new("Part")
	beam.Name = "HC_Tracer"
	beam.Anchored = true
	beam.CanCollide = false
	beam.CanQuery = false
	beam.CanTouch = false
	beam.CastShadow = false
	beam.Material = Enum.Material.Neon
	beam.Transparency = 0.25
	return beam
end, function(beam: Part)
	beam.Parent = nil
end, function(beam: Part)
	beam:Destroy()
end, 48)

local function tracer(origin: Vector3, target: Vector3, color: Color3)
	local distance = (target - origin).Magnitude
	if distance < 0.5 then
		return
	end
	local beam = tracerPool:Get()
	beam.Color = color
	beam.Size = Vector3.new(0.08, 0.08, distance)
	beam.CFrame = CFrame.lookAt(origin:Lerp(target, 0.5), target)
	beam.Parent = workspace.CurrentCamera
	task.delay(0.06, function()
		tracerPool:Release(beam)
	end)
end

local function restrained(): boolean
	return player:GetAttribute("Downed") == true
		or player:GetAttribute("Tased") == true
		or player:GetAttribute("Cuffed") == true
end

local function aimRay(): (Vector3?, Vector3?)
	local character = player.Character
	local head = character and character:FindFirstChild("Head")
	local camera = workspace.CurrentCamera
	if not head or not head:IsA("BasePart") or not camera then
		return nil, nil
	end
	local screen: Vector2
	if InputController.GetPlatform() == "Keyboard" then
		screen = UserInputService:GetMouseLocation()
	else
		screen = camera.ViewportSize / 2
	end
	local ray = camera:ViewportPointToRay(screen.X, screen.Y)
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { character :: Instance, camera }
	local result = workspace:Raycast(ray.Origin, ray.Direction * 600, params)
	local target = if result then result.Position else ray.Origin + ray.Direction * 600
	local origin = head.Position
	return origin, (target - origin).Unit
end

local function fire()
	local id = equipped
	if not id or reloading or restrained() then
		return
	end
	local definition = Weapons.Definitions[id]
	local now = os.clock()
	if now - lastShot < 1 / definition.FireRate then
		return
	end
	if ammo <= 0 then
		Net.WeaponReload.Fire(0)
		return
	end
	local origin, direction = aimRay()
	if not origin or not direction then
		return
	end
	lastShot = now
	ammo -= 1
	Net.WeaponFire.Fire({ Origin = origin, Direction = direction, ShotAt = workspace:GetServerTimeNow() })

	local color = if definition.Kind == "Taser" then Color3.fromRGB(255, 230, 60) else Color3.fromRGB(255, 200, 140)
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { player.Character :: Instance, workspace.CurrentCamera }
	local hit = workspace:Raycast(origin, direction * definition.Range, params)
	tracer(origin, if hit then hit.Position else origin + direction * definition.Range, color)
	local character = player.Character
	if character then
		playSound(gunshotFor(id), character, 0.5)
	end
	CameraController.Shake(if definition.Slot == "Primary" then 0.15 else 0.08)
	HudController.SetWeapon(definition.DisplayName, `{ammo} / {definition.Magazine}`)
end

local function equipSlot(slot: Weapons.Slot | "None")
	if restrained() then
		return
	end
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	local seat = humanoid and humanoid.SeatPart
	if seat and seat.Name == "DriverSeat" then
		return
	end
	Net.WeaponEquip.Fire(slot)
end

local function renderStatus()
	local id = equipped
	if not id then
		HudController.SetWeapon("Unarmed", "")
		return
	end
	local definition = Weapons.Definitions[id]
	HudController.SetWeapon(
		definition.DisplayName,
		if reloading then "Reloading…" else `{ammo} / {definition.Magazine}`
	)
end

function WeaponController:Start()
	Net.WeaponState.On(function(status)
		equipped = if status.Weapon ~= "" then status.Weapon else nil
		ammo = status.Ammo
		reloading = status.Reloading
		if reloading then
			local character = player.Character
			if character then
				playSound(Audio.Reload, character, 0.5)
			end
		end
		renderStatus()
	end)

	Net.ShotFx.On(function(effect)
		local definition = Weapons.Definitions[effect.Weapon]
		local color = if definition and definition.Kind == "Taser"
			then Color3.fromRGB(255, 230, 60)
			else Color3.fromRGB(255, 200, 140)
		for _, hit in effect.Hits do
			tracer(effect.Origin, hit, color)
		end
		local shooter = Players:GetPlayerByUserId(effect.Shooter)
		local character = shooter and shooter.Character
		if character then
			playSound(gunshotFor(effect.Weapon), character, 0.6)
		end
	end)

	Net.HitMarker.On(function(confirm)
		HudController.Toast(
			if confirm.Finished then "Success" else "Info",
			if confirm.Finished then "Target down" elseif confirm.Headshot then `Headshot  {confirm.Damage}` else `Hit  {confirm.Damage}`
		)
	end)

	local function bindSlot(name: string, slot: Weapons.Slot, key: Enum.KeyCode)
		ContextActionService:BindAction(name, function(_, state)
			if state == Enum.UserInputState.Begin then
				equipSlot(slot)
			end
			return Enum.ContextActionResult.Pass
		end, false, key)
	end
	bindSlot("HC_Slot1", "Primary", Enum.KeyCode.One)
	bindSlot("HC_Slot2", "Sidearm", Enum.KeyCode.Two)
	bindSlot("HC_Slot3", "Utility", Enum.KeyCode.Three)

	ContextActionService:BindAction("HC_CycleWeapon", function(_, state)
		if state == Enum.UserInputState.Begin then
			slotIndex = slotIndex % (#SLOTS + 1) + 1
			equipSlot(if slotIndex > #SLOTS then "None" else SLOTS[slotIndex])
		end
		return Enum.ContextActionResult.Pass
	end, false, Enum.KeyCode.ButtonL1)

	ContextActionService:BindAction("HC_Fire", function(_, state)
		if not equipped then
			return Enum.ContextActionResult.Pass
		end
		triggerHeld = state == Enum.UserInputState.Begin
		if triggerHeld then
			fire()
		end
		return Enum.ContextActionResult.Pass
	end, false, Enum.UserInputType.MouseButton1, Enum.KeyCode.ButtonR2)

	ContextActionService:BindAction("HC_Reload", function(_, state)
		if state == Enum.UserInputState.Begin and equipped then
			Net.WeaponReload.Fire(0)
		end
		return Enum.ContextActionResult.Pass
	end, false, Enum.KeyCode.R, Enum.KeyCode.ButtonX)

	ContextActionService:BindAction("HC_Deploy", function(_, state, input)
		if state == Enum.UserInputState.Begin and player:GetAttribute("Team") == "Police" then
			Net.DeployRequest.Fire(if input.KeyCode == Enum.KeyCode.G then "SpikeStrip" else "Roadblock")
		end
		return Enum.ContextActionResult.Pass
	end, false, Enum.KeyCode.G, Enum.KeyCode.B)

	InputController.BindTouch("Fire", function()
		if not equipped then
			slotIndex = 2
			equipSlot("Sidearm")
		else
			fire()
		end
	end)
	InputController.BindTouch("Reload", function()
		Net.WeaponReload.Fire(0)
	end)

	-- Automatic fire + face the camera while armed (over-the-shoulder aim).
	RunService.RenderStepped:Connect(function()
		local id = equipped
		local character = player.Character
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")
		local root = character and character:FindFirstChild("HumanoidRootPart")
		if not id or not humanoid or not root or not root:IsA("BasePart") then
			if humanoid then
				humanoid.AutoRotate = true
			end
			return
		end
		if triggerHeld and Weapons.Definitions[id].Automatic then
			fire()
		end
		local camera = workspace.CurrentCamera
		if camera and not humanoid.SeatPart and not restrained() then
			humanoid.AutoRotate = false
			local look = camera.CFrame.LookVector
			local flat = Vector3.new(look.X, 0, look.Z)
			if flat.Magnitude > 0.1 then
				root.CFrame = CFrame.lookAt(root.Position, root.Position + flat.Unit)
			end
		else
			humanoid.AutoRotate = true
		end
	end)

	renderStatus()
end

return WeaponController
