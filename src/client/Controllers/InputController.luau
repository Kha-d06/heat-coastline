--!strict
--[[
	InputController — tracks the active input platform (Keyboard / Gamepad / Touch),
	toggles touch buttons and exposes a helper to wire them.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local Signal = require(ReplicatedStorage.Shared.Core.Signal)
local Screens = require(script.Parent.Parent.UI.Screens)

export type Platform = "Keyboard" | "Gamepad" | "Touch"

local platform: Platform = "Keyboard"
local platformChanged: Signal.Signal<Platform> = Signal.new()

local InputController = {}
InputController.Name = "InputController"
InputController.PlatformChanged = platformChanged

local function classify(inputType: Enum.UserInputType): Platform?
	if inputType == Enum.UserInputType.Touch then
		return "Touch"
	elseif string.find(inputType.Name, "Gamepad") then
		return "Gamepad"
	elseif inputType == Enum.UserInputType.Keyboard or string.find(inputType.Name, "Mouse") then
		return "Keyboard"
	end
	return nil
end

function InputController.GetPlatform(): Platform
	return platform
end

-- Connects a touch HUD button by name (HUD/Touch/<name>).
function InputController.BindTouch(name: string, onActivated: () -> ()): RBXScriptConnection?
	local hud = Screens.Get("HUD")
	local touch = hud:FindFirstChild("Touch")
	local button = touch and touch:FindFirstChild(name)
	if button and button:IsA("GuiButton") then
		return button.Activated:Connect(function()
			onActivated()
		end)
	end
	return nil
end

function InputController:Init()
	local initial = classify(UserInputService:GetLastInputType())
	if initial then
		platform = initial
	elseif UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled then
		platform = "Touch"
	end
end

function InputController:Start()
	local hud = Screens.Get("HUD")
	local touch = hud:FindFirstChild("Touch")

	local function refresh()
		if touch and touch:IsA("GuiObject") then
			touch.Visible = platform == "Touch"
		end
	end
	refresh()

	UserInputService.LastInputTypeChanged:Connect(function(inputType)
		local next = classify(inputType)
		if next and next ~= platform then
			platform = next
			refresh()
			platformChanged:Fire(platform)
		end
	end)
end

return InputController
