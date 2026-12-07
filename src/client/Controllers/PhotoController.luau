--!strict
--[[
	PhotoController — photo mode (phone Camera app). Hides every ScreenGui, freezes the
	character's controls and gives a free camera:
	  mouse / right stick look · WASD move · Q/E down/up · Shift slow
	  F cycles filters · G toggles depth of field · Backspace / ButtonB exits.
	Purely local: nothing is sent to the server except the PhotoMode attribute (client-set,
	used by local UI only).
]]

local ContextActionService = game:GetService("ContextActionService")
local Lighting = game:GetService("Lighting")
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Cleanup = require(ReplicatedStorage.Shared.Core.Cleanup)
local MenuController = require(script.Parent.MenuController)
local PhoneController = require(script.Parent.PhoneController)

type Spec = MenuController.Spec
type Filter = { Name: string, Brightness: number, Contrast: number, Saturation: number, Tint: Color3 }

local FILTERS: { Filter } = {
	{ Name = "Natural", Brightness = 0, Contrast = 0, Saturation = 0, Tint = Color3.new(1, 1, 1) },
	{ Name = "Noir", Brightness = 0, Contrast = 0.25, Saturation = -1, Tint = Color3.new(1, 1, 1) },
	{ Name = "Sunset", Brightness = 0.02, Contrast = 0.1, Saturation = 0.15, Tint = Color3.fromRGB(255, 220, 190) },
	{ Name = "Neon", Brightness = 0, Contrast = 0.2, Saturation = 0.4, Tint = Color3.fromRGB(235, 215, 255) },
	{ Name = "Teal", Brightness = 0, Contrast = 0.12, Saturation = -0.1, Tint = Color3.fromRGB(200, 240, 245) },
}

local MOVE_KEYS: { [Enum.KeyCode]: Vector3 } = {
	[Enum.KeyCode.W] = Vector3.new(0, 0, -1),
	[Enum.KeyCode.S] = Vector3.new(0, 0, 1),
	[Enum.KeyCode.A] = Vector3.new(-1, 0, 0),
	[Enum.KeyCode.D] = Vector3.new(1, 0, 0),
	[Enum.KeyCode.E] = Vector3.new(0, 1, 0),
	[Enum.KeyCode.Q] = Vector3.new(0, -1, 0),
}

local player = Players.LocalPlayer
local session: Cleanup.Cleaner? = nil

local PhotoController = {}
PhotoController.Name = "PhotoController"
PhotoController.Dependencies = { "MenuController", "PhoneController" }

function PhotoController.IsActive(): boolean
	return session ~= nil
end

function PhotoController.Exit()
	local cleaner = session
	if cleaner then
		session = nil
		cleaner:Destroy()
	end
end

function PhotoController.Enter()
	if session then
		return
	end
	local camera = workspace.CurrentCamera
	if not camera then
		return
	end
	PhoneController.Toggle(false)
	local cleaner = Cleanup.new()
	session = cleaner

	-- Hide all UI (restore exactly what was enabled).
	local playerGui = player:WaitForChild("PlayerGui")
	local hidden: { ScreenGui } = {}
	for _, gui in playerGui:GetChildren() do
		if gui:IsA("ScreenGui") and gui.Enabled then
			gui.Enabled = false
			table.insert(hidden, gui)
		end
	end
	player:SetAttribute("PhotoMode", true)

	local previousType = camera.CameraType
	local previousBehavior = UserInputService.MouseBehavior
	camera.CameraType = Enum.CameraType.Scriptable
	local origin = camera.CFrame
	local position = origin.Position
	local _, yawStart, _ = origin:ToOrientation()
	local pitch, yaw = 0, yawStart

	local correction = Instance.new("ColorCorrectionEffect")
	correction.Name = "HC_PhotoFilter"
	correction.Parent = Lighting
	local blur = Instance.new("DepthOfFieldEffect")
	blur.Name = "HC_PhotoDof"
	blur.Enabled = false
	blur.FarIntensity = 0.6
	blur.FocusDistance = 25
	blur.InFocusRadius = 18
	blur.NearIntensity = 0.4
	blur.Parent = Lighting

	local hint = Instance.new("ScreenGui")
	hint.Name = "HC_PhotoHint"
	hint.ResetOnSpawn = false
	hint.IgnoreGuiInset = true
	local hintLabel = Instance.new("TextLabel")
	hintLabel.AnchorPoint = Vector2.new(0.5, 1)
	hintLabel.Position = UDim2.new(0.5, 0, 1, -12)
	hintLabel.Size = UDim2.fromOffset(620, 22)
	hintLabel.BackgroundTransparency = 1
	hintLabel.TextColor3 = Color3.fromRGB(235, 235, 240)
	hintLabel.TextStrokeTransparency = 0.5
	hintLabel.Font = Enum.Font.GothamMedium
	hintLabel.TextSize = 14
	hintLabel.Parent = hint
	hint.Parent = playerGui

	local filterIndex = 1
	local function applyFilter()
		local filter = FILTERS[filterIndex]
		correction.Brightness = filter.Brightness
		correction.Contrast = filter.Contrast
		correction.Saturation = filter.Saturation
		correction.TintColor = filter.Tint
		hintLabel.Text = `PHOTO MODE · Filter: {filter.Name} (F) · Depth of field: {if blur.Enabled then "on" else "off"} (G) · Backspace to exit`
	end
	applyFilter()

	local held: { [Enum.KeyCode]: boolean } = {}
	local function sink(_: string, state: Enum.UserInputState, input: InputObject): Enum.ContextActionResult
		local key = input.KeyCode
		if MOVE_KEYS[key] then
			held[key] = state == Enum.UserInputState.Begin
		elseif state == Enum.UserInputState.Begin then
			if key == Enum.KeyCode.F then
				filterIndex = filterIndex % #FILTERS + 1
				applyFilter()
			elseif key == Enum.KeyCode.G then
				blur.Enabled = not blur.Enabled
				applyFilter()
			elseif key == Enum.KeyCode.Backspace or key == Enum.KeyCode.ButtonB then
				task.defer(PhotoController.Exit)
			end
		end
		return Enum.ContextActionResult.Sink
	end
	ContextActionService:BindActionAtPriority(
		"HC_PhotoMode",
		sink,
		false,
		Enum.ContextActionPriority.High.Value + 100,
		Enum.KeyCode.W,
		Enum.KeyCode.A,
		Enum.KeyCode.S,
		Enum.KeyCode.D,
		Enum.KeyCode.Q,
		Enum.KeyCode.E,
		Enum.KeyCode.F,
		Enum.KeyCode.G,
		Enum.KeyCode.Space,
		Enum.KeyCode.Backspace,
		Enum.KeyCode.ButtonB
	)

	cleaner:Add(RunService.RenderStepped:Connect(function(dt)
		UserInputService.MouseBehavior = Enum.MouseBehavior.LockCenter
		local delta = UserInputService:GetMouseDelta()
		yaw -= delta.X * 0.004
		pitch = math.clamp(pitch - delta.Y * 0.004, -1.4, 1.4)
		for _, input in UserInputService:GetGamepadState(Enum.UserInputType.Gamepad1) do
			if input.KeyCode == Enum.KeyCode.Thumbstick2 and input.Position.Magnitude > 0.15 then
				yaw -= input.Position.X * dt * 2
				pitch = math.clamp(pitch + input.Position.Y * dt * 2, -1.4, 1.4)
			end
		end
		local rotation = CFrame.fromOrientation(pitch, yaw, 0)
		local move = Vector3.zero
		for key, direction in MOVE_KEYS do
			if held[key] then
				move += direction
			end
		end
		local speed = if UserInputService:IsKeyDown(Enum.KeyCode.LeftShift) then 8 else 30
		if move.Magnitude > 0 then
			position += rotation:VectorToWorldSpace(move.Unit) * speed * dt
		end
		-- Keep the camera near the player so streaming stays valid.
		local character = player.Character
		local root = character and character:FindFirstChild("HumanoidRootPart")
		if root and root:IsA("BasePart") then
			local offset = position - root.Position
			if offset.Magnitude > 120 then
				position = root.Position + offset.Unit * 120
			end
		end
		camera.CFrame = CFrame.new(position) * rotation
	end))

	cleaner:Add(function()
		ContextActionService:UnbindAction("HC_PhotoMode")
		camera.CameraType = previousType
		UserInputService.MouseBehavior = previousBehavior
		for _, gui in hidden do
			gui.Enabled = true
		end
		player:SetAttribute("PhotoMode", nil)
	end)
	cleaner:Add(correction)
	cleaner:Add(blur)
	cleaner:Add(hint)
	cleaner:Add(player.CharacterRemoving:Connect(function()
		task.defer(PhotoController.Exit)
	end))
end

local function cameraApp(_context: string): Spec?
	return {
		Title = "Camera",
		Subtitle = "Photo mode hides the HUD",
		Items = {
			{
				Id = "Photo",
				Label = "Open photo mode",
				Caption = "WASD/QE move · mouse look · F filters · G depth of field",
				OnPick = function()
					task.defer(PhotoController.Enter)
				end,
			},
		},
	}
end

function PhotoController:Start()
	PhoneController.Register("Camera", cameraApp)
end

return PhotoController
