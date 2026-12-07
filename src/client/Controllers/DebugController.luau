--!strict
--[[
	DebugController — F3 performance overlay (FPS, ping, memory, instances, streaming)
	and F1 controls reference (platform aware). The overlay is created at runtime so
	it never ships in the StarterGui hierarchy.
]]

local ContextActionService = game:GetService("ContextActionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Stats = game:GetService("Stats")

local PrivateServer = require(ReplicatedStorage.Shared.Config.PrivateServer)
local AudioController = require(script.Parent.AudioController)
local InputController = require(script.Parent.InputController)
local MenuController = require(script.Parent.MenuController)
local PhoneController = require(script.Parent.PhoneController)
local ThemeController = require(script.Parent.ThemeController)

local player = Players.LocalPlayer

local Net = require(script.Parent.Parent.Net)

local DebugController = {}
DebugController.Name = "DebugController"
DebugController.Dependencies = { "AudioController", "InputController", "MenuController", "PhoneController", "ThemeController" }

local overlay: ScreenGui? = nil

local CONTROLS: { [string]: { { string } } } = {
	Keyboard = {
		{ "Move / Sprint", "WASD · Shift (tap to toggle)" },
		{ "Vault / climb", "Space near a ledge" },
		{ "Weapons", "1 / 2 / 3 · LMB fire · R reload" },
		{ "Phone", "M" },
		{ "Vehicle", "E drive · F ride/exit · Space handbrake · Shift nitro" },
		{ "Car signals", "H horn · L lights · Q siren · R radio" },
		{ "Boat / heli", "WASD steer · heli: Space climb · Ctrl descend" },
		{ "Parachute", "Space while falling from height" },
		{ "1v1 race", "Flash lights (L) twice at a driver · Y/N to answer" },
		{ "Police", "G spike strip · B roadblock · P accept dispatch" },
		{ "Jobs / races", "J cancel job · Backspace leave race" },
		{ "Heists", "E interact · T trunk stash · K camera jammer" },
		{ "Debug", "F3 performance overlay" },
	},
	Gamepad = {
		{ "Move / Sprint", "Left stick · L3" },
		{ "Weapons", "L1 cycle · R2 fire · X reload" },
		{ "Phone", "Select" },
		{ "Vehicle", "Y drive · R2/L2 throttle · A handbrake · X nitro · B exit" },
		{ "Car signals", "L1 horn · D-pad up lights · left siren · right radio" },
		{ "Police", "D-pad down accept dispatch" },
	},
	Touch = {
		{ "Move", "Thumbstick · Sprint / Jump buttons" },
		{ "Weapons", "Fire / Reload buttons" },
		{ "Vehicle", "Thumbstick drive · Nitro / Horn / Lights buttons" },
		{ "Phone", "Phone button" },
	},
}

local function showControls()
	local platform = InputController.GetPlatform()
	local items = {}
	for index, entry in CONTROLS[platform] or CONTROLS.Keyboard do
		table.insert(items, { Id = `C{index}`, Label = entry[1], Caption = entry[2] })
	end
	MenuController.OpenSpec({ Title = "Controls", Subtitle = platform, Items = items })
end

local function toggleOverlay()
	local existing = overlay
	if existing then
		existing:Destroy()
		overlay = nil
		return
	end
	local gui = Instance.new("ScreenGui")
	gui.Name = "HC_Perf"
	gui.ResetOnSpawn = false
	gui.DisplayOrder = 100
	local label = Instance.new("TextLabel")
	label.Size = UDim2.fromOffset(260, 120)
	label.Position = UDim2.fromOffset(8, 60)
	label.BackgroundColor3 = Color3.new(0, 0, 0)
	label.BackgroundTransparency = 0.4
	label.TextColor3 = Color3.fromRGB(0, 229, 255)
	label.Font = Enum.Font.Code
	label.TextSize = 14
	label.TextXAlignment = Enum.TextXAlignment.Left
	label.TextYAlignment = Enum.TextYAlignment.Top
	label.Parent = gui
	gui.Parent = player:WaitForChild("PlayerGui")
	overlay = gui
	local frames, elapsed = 0, 0
	local connection: RBXScriptConnection
	connection = RunService.RenderStepped:Connect(function(dt)
		if overlay ~= gui then
			connection:Disconnect()
			return
		end
		frames += 1
		elapsed += dt
		if elapsed >= 0.5 then
			local fps = frames / elapsed
			frames, elapsed = 0, 0
			label.Text = string.format(
				" FPS      %d\n Ping     %d ms\n Memory   %d MB\n Region   %s / %s\n Streamed %s",
				fps,
				player:GetNetworkPing() * 1000,
				Stats:GetTotalMemoryUsageMb(),
				tostring(player:GetAttribute("Region")),
				tostring(player:GetAttribute("District")),
				tostring(workspace.StreamingEnabled)
			)
		end
	end)
end

local VOLUME_ROWS: { { Key: string, Label: string } } = {
	{ Key = "MusicVolume", Label = "Music volume" },
	{ Key = "EffectsVolume", Label = "Effects volume" },
	{ Key = "VehicleVolume", Label = "Vehicle volume" },
	{ Key = "InterfaceVolume", Label = "Interface volume" },
}

function DebugController:Init()
	PhoneController.Register("Settings", function(_context: string)
		local reduced = ThemeController.IsReducedMotion()
		local items: { MenuController.Item } = {}
		for _, entry in VOLUME_ROWS do
			local value = AudioController.GetSetting(entry.Key)
			table.insert(items, {
				Id = entry.Key,
				Label = entry.Label,
				Caption = "Tap to change (saved to your profile)",
				Detail = `{math.floor(value * 100 + 0.5)}%`,
				OnPick = function()
					local nextValue = value + 0.25
					AudioController.SetSetting(entry.Key, if nextValue > 1.001 then 0 else nextValue)
					PhoneController.Refresh()
				end,
			})
		end
		local function toggle(key: string, label: string, caption: string)
			local on = AudioController.GetSetting(key) >= 0.5
			table.insert(items, {
				Id = key,
				Label = label,
				Caption = caption,
				Detail = if on then "ON" else "OFF",
				OnPick = function()
					AudioController.SetSetting(key, if on then 0 else 1)
					PhoneController.Refresh()
				end,
			})
		end
		toggle("TutorialHints", "Tutorial hints", "Show onboarding tips and objective arrows")
		table.insert(items, {
			Id = "RestartTutorial",
			Label = "Restart tutorial",
			Caption = "Replay the guided intro for your current team",
			OnPick = function()
				Net.TutorialAction.Fire("Restart")
			end,
		})
		toggle("CameraShake", "Camera shake", "Explosions, gunfire and crashes")
		for _, item in {
				{
					Id = "Motion",
					Label = "Reduced motion",
					Caption = "Less camera shake, FOV kicks and UI motion",
					Detail = if reduced then "ON" else "OFF",
					OnPick = function()
						AudioController.SetSetting("ReducedMotion", if reduced then 0 else 1)
						PhoneController.Refresh()
					end,
				},
				{
					Id = "Controls",
					Label = "Controls",
					Caption = "Keyboard · gamepad · touch (F1)",
					OnPick = function()
						PhoneController.Toggle(false)
						showControls()
					end,
				},
				{
					Id = "Perf",
					Label = "Performance overlay",
					Caption = "FPS · ping · memory (F3)",
					Detail = if overlay then "ON" else "OFF",
					OnPick = function()
						toggleOverlay()
						PhoneController.Refresh()
					end,
				},
			} :: { MenuController.Item } do
			table.insert(items, item)
		end
		-- Private server owner controls (server validates ownership).
		if game.PrivateServerId ~= "" and game.PrivateServerOwnerId == player.UserId then
			for _, setting in PrivateServer.Settings do
				local value = ReplicatedStorage:GetAttribute(`PS_{setting.Key}`)
				local current = if type(value) == "number" then value else setting.Default
				local index = table.find(setting.Options, current) or 1
				table.insert(items, {
					Id = `PS_{setting.Key}`,
					Label = `Server · {setting.Label}`,
					Caption = "Private server setting (tap to cycle)",
					Detail = string.upper(setting.OptionLabels[index]),
					OnPick = function()
						local nextValue = setting.Options[index % #setting.Options + 1]
						Net.PrivateServerSet.Fire({ Key = setting.Key, Value = nextValue })
						task.delay(0.3, PhoneController.Refresh)
					end,
				})
			end
		end
		return {
			Title = "Settings",
			Subtitle = "Audio, accessibility and diagnostics",
			Items = items,
		}
	end)
end

function DebugController:Start()
	ContextActionService:BindAction("HC_Controls", function(_, state)
		if state == Enum.UserInputState.Begin then
			showControls()
		end
		return Enum.ContextActionResult.Pass
	end, false, Enum.KeyCode.F1)
	ContextActionService:BindAction("HC_PerfOverlay", function(_, state)
		if state == Enum.UserInputState.Begin then
			toggleOverlay()
		end
		return Enum.ContextActionResult.Pass
	end, false, Enum.KeyCode.F3)
end

return DebugController
