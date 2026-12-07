--!strict
--[[
	ThemeController — runtime half of the design system:
	• resolves Token_* attributes on every GUI in PlayerGui (incl. later-added ones)
	• responsive UIScale per viewport (PC / console / mobile)
	• hover/press micro-interactions + sounds on elements with attribute Interactive
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local SoundService = game:GetService("SoundService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local Theme = require(ReplicatedStorage.Shared.Config.Theme)
local ThemeApply = require(ReplicatedStorage.Shared.UI.ThemeApply)
local Screens = require(script.Parent.Parent.UI.Screens)

local ThemeController = {}
ThemeController.Name = "ThemeController"

local reducedMotion = false

local function playSound(id: string, volume: number)
	local sound = Instance.new("Sound")
	sound.SoundId = id
	sound.Volume = volume
	SoundService:PlayLocalSound(sound)
	task.delay(2, sound.Destroy, sound)
end

local function decorate(button: GuiButton)
	if button:GetAttribute("Decorated") then
		return
	end
	button:SetAttribute("Decorated", true)
	local scale = Instance.new("UIScale")
	scale.Name = "InteractScale"
	scale.Parent = button

	local function tweenTo(value: number)
		if reducedMotion then
			scale.Scale = 1
			return
		end
		TweenService:Create(scale, Theme.Motion.Snappy, { Scale = value }):Play()
	end

	button.MouseEnter:Connect(function()
		tweenTo(1.04)
		playSound(Theme.Sounds.Hover, 0.15)
	end)
	button.MouseLeave:Connect(function()
		tweenTo(1)
	end)
	button.MouseButton1Down:Connect(function()
		tweenTo(0.96)
	end)
	button.MouseButton1Up:Connect(function()
		tweenTo(1.04)
	end)
	button.Activated:Connect(function()
		playSound(Theme.Sounds.Click, 0.35)
	end)
end

local function onDescendant(instance: Instance)
	ThemeApply.Apply(instance)
	if instance:IsA("GuiButton") and instance:GetAttribute("Interactive") then
		decorate(instance)
	end
end

function ThemeController.SetReducedMotion(enabled: boolean)
	reducedMotion = enabled
end

function ThemeController.IsReducedMotion(): boolean
	return reducedMotion
end

-- Unscaled pixel heights of tall panels that must always fit on screen.
local TALL_PANELS: { [string]: number } = { Phone = 628, Menu = 580 }

local function updateScale(playerGui: Instance)
	local camera = workspace.CurrentCamera
	if not camera then
		return
	end
	local viewport = camera.ViewportSize
	-- Touch devices (phones) may go smaller; tall panels (Phone, Menu) also fit the height.
	local touch = UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled
	local minimum = if touch then 0.45 else 0.62
	local value = math.clamp(math.min(viewport.X / 1600, viewport.Y / 900), minimum, 1.3)
	for _, gui in playerGui:GetChildren() do
		local scale = gui:FindFirstChild("Scale")
		if gui:IsA("ScreenGui") and scale and scale:IsA("UIScale") then
			local fit = TALL_PANELS[gui.Name]
			scale.Scale = if fit then math.min(value, math.max(0.35, (viewport.Y - 24) / fit)) else value
		end
	end
end

function ThemeController:Start()
	local playerGui = Players.LocalPlayer:WaitForChild("PlayerGui")
	Screens.Get("HUD")
	Screens.Get("Overlay")

	for _, descendant in playerGui:GetDescendants() do
		onDescendant(descendant)
	end
	playerGui.DescendantAdded:Connect(onDescendant)
	playerGui.ChildAdded:Connect(function()
		updateScale(playerGui)
	end)

	local camera = workspace.CurrentCamera
	if camera then
		camera:GetPropertyChangedSignal("ViewportSize"):Connect(function()
			updateScale(playerGui)
		end)
	end
	updateScale(playerGui)
end

return ThemeController
