--!strict
--[[
	CameraController — FOV springs and trauma-based screen shake.
	Other controllers call AddFovKick / Shake; both respect the reduced-motion setting.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Spring = require(ReplicatedStorage.Shared.Util.Spring)
local MovementController = require(script.Parent.MovementController)
local ThemeController = require(script.Parent.ThemeController)

local BASE_FOV = 70

local fov = Spring.new(BASE_FOV, 10, 0.9)
local trauma = 0
local extraFov: { [string]: number } = {}
local noiseSeed = math.random() * 1000

local CameraController = {}
CameraController.Name = "CameraController"
CameraController.Dependencies = { "MovementController", "ThemeController" }

-- Persistent FOV offset by source (e.g. "Vehicle" speed). Set 0 to clear.
function CameraController.SetFovOffset(source: string, degrees: number)
	extraFov[source] = if degrees ~= 0 then degrees else nil
end

-- One-shot FOV kick (e.g. nitro, impact).
function CameraController.AddFovKick(degrees: number)
	if not ThemeController.IsReducedMotion() then
		fov:Impulse(degrees * 12)
	end
end

-- Adds shake trauma 0..1 (stacks, decays).
local shakeEnabled = true

function CameraController.SetShakeEnabled(enabled: boolean)
	shakeEnabled = enabled
end

function CameraController.Shake(amount: number)
	if shakeEnabled and not ThemeController.IsReducedMotion() then
		trauma = math.clamp(trauma + amount, 0, 1)
	end
end

function CameraController:Start()
	RunService:BindToRenderStep("HC_Camera", Enum.RenderPriority.Camera.Value + 1, function(dt)
		local camera = workspace.CurrentCamera
		if not camera then
			return
		end
		local target = BASE_FOV
		local character = Players.LocalPlayer.Character
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")
		if MovementController.IsSprinting() and humanoid and humanoid.MoveDirection.Magnitude > 0.1 then
			target += 6
		end
		for _, degrees in extraFov do
			target += degrees
		end
		fov.Target = target
		camera.FieldOfView = math.clamp(fov:Step(dt), 50, 110)

		if trauma > 0 then
			local shake = trauma * trauma
			local t = os.clock() * 18
			local pitch = math.noise(noiseSeed, t) * 2.2 * shake
			local yaw = math.noise(noiseSeed + 10, t) * 2.2 * shake
			local roll = math.noise(noiseSeed + 20, t) * 1.5 * shake
			camera.CFrame *= CFrame.Angles(math.rad(pitch), math.rad(yaw), math.rad(roll))
			trauma = math.max(0, trauma - dt * 1.4)
		end
	end)
end

return CameraController
