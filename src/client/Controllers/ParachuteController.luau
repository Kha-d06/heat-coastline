--!strict
--[[
	ParachuteController — Space while free-falling higher than ParachuteMinHeight above the
	ground deploys a canopy: fall speed is capped and you glide with the move input
	(kept under the server's on-foot speed limit). Lands automatically.
]]

local ContextActionService = game:GetService("ContextActionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Water = require(ReplicatedStorage.Shared.Config.Water)
local Cleanup = require(ReplicatedStorage.Shared.Core.Cleanup)
local HudController = require(script.Parent.HudController)

local player = Players.LocalPlayer
local active = Cleanup.new()
local deployed = false

local ParachuteController = {}
ParachuteController.Name = "ParachuteController"
ParachuteController.Dependencies = { "HudController" }

local function heightAboveGround(root: BasePart, character: Model): number
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { character }
	local result = workspace:Raycast(root.Position, Vector3.new(0, -500, 0), params)
	return if result then result.Distance else 500
end

local function stow()
	deployed = false
	active:Clean()
end

local function deploy(character: Model, humanoid: Humanoid, root: BasePart)
	deployed = true
	local canopy = Instance.new("Part")
	canopy.Name = "HC_Canopy"
	canopy.Size = Vector3.new(10, 0.6, 6)
	canopy.Color = Color3.fromRGB(255, 61, 165)
	canopy.Material = Enum.Material.Fabric
	canopy.CanCollide = false
	canopy.CanQuery = false
	canopy.Massless = true
	local weld = Instance.new("Weld")
	weld.Part0 = root
	weld.Part1 = canopy
	weld.C0 = CFrame.new(0, 7, 0)
	weld.Parent = canopy
	canopy.Parent = character
	active:Add(canopy)
	HudController.Toast("Info", "Parachute deployed")
	active:Connect(RunService.Heartbeat, function()
		if humanoid.Health <= 0 or humanoid.SeatPart or humanoid.FloorMaterial ~= Enum.Material.Air then
			stow()
			return
		end
		local velocity = root.AssemblyLinearVelocity
		local glide = humanoid.MoveDirection * Water.ParachuteGlideSpeed
		root.AssemblyLinearVelocity = Vector3.new(glide.X, math.max(velocity.Y, -Water.ParachuteFallSpeed), glide.Z)
	end)
end

function ParachuteController:Start()
	ContextActionService:BindAction("HC_Parachute", function(_, state)
		if state ~= Enum.UserInputState.Begin or deployed then
			return Enum.ContextActionResult.Pass
		end
		local character = player.Character
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")
		local root = character and character:FindFirstChild("HumanoidRootPart")
		if not character or not humanoid or not root or not root:IsA("BasePart") or humanoid.SeatPart then
			return Enum.ContextActionResult.Pass
		end
		if humanoid:GetState() == Enum.HumanoidStateType.Freefall and heightAboveGround(root, character) > Water.ParachuteMinHeight then
			deploy(character, humanoid, root)
			return Enum.ContextActionResult.Sink
		end
		return Enum.ContextActionResult.Pass
	end, false, Enum.KeyCode.Space, Enum.KeyCode.ButtonA)
	player.CharacterRemoving:Connect(stow)
end

return ParachuteController
