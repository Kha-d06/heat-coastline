--!strict
--[[
	HudController — owns the HUD screen. Other controllers push UI state through its API
	(toasts, banners, objective panel, vehicle/weapon widgets, race panel, fullscreen states).
	Renders Net.Notify (single listener) as toasts.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local Theme = require(ReplicatedStorage.Shared.Config.Theme)
local Weather = require(ReplicatedStorage.Shared.Config.Weather)
local Regions = require(ReplicatedStorage.Shared.Config.World.Regions)
local Format = require(ReplicatedStorage.Shared.Util.Format)
local Clock = require(ReplicatedStorage.Shared.World.Clock)
local MovementController = require(script.Parent.MovementController)
local StateController = require(script.Parent.StateController)
local Screens = require(script.Parent.Parent.UI.Screens)
local Net = require(script.Parent.Parent.Net)

type Kind = "Info" | "Success" | "Warning" | "Danger"

local KIND_TOKEN: { [Kind]: string } = {
	Info = "Accent.Cyan",
	Success = "Status.Ok",
	Warning = "Status.Warn",
	Danger = "Status.Danger",
}
local MAX_TOASTS = 4

local player = Players.LocalPlayer
local hud: ScreenGui
local overlay: ScreenGui
local objectiveDeadline: number? = nil
local bannerToken = 0
local fullscreenToken = 0
local raceStartedAt: number? = nil

local HudController = {}
HudController.Name = "HudController"
HudController.Dependencies = { "MovementController", "StateController" }

function HudController.Toast(kind: Kind, text: string)
	local container = Screens.Frame(hud, "Toasts")
	local template = Screens.Find(hud, "Templates/Toast")
	local toast = template:Clone() :: Frame
	local accent = toast:FindFirstChild("Accent")
	if accent and accent:IsA("Frame") then
		accent.BackgroundColor3 = Theme.Colors[KIND_TOKEN[kind]]
	end
	Screens.Label(toast, "Text").Text = text
	toast.LayoutOrder = -math.floor(os.clock() * 100)
	toast.Parent = container

	local scale = Instance.new("UIScale")
	scale.Scale = 0.85
	scale.Parent = toast
	TweenService:Create(scale, Theme.Motion.Bouncy, { Scale = 1 }):Play()

	local toasts: { Frame } = {}
	for _, child in container:GetChildren() do
		if child:IsA("Frame") then
			table.insert(toasts, child)
		end
	end
	if #toasts > MAX_TOASTS then
		table.sort(toasts, function(a: Frame, b: Frame): boolean
			return a.LayoutOrder > b.LayoutOrder
		end)
		toasts[1]:Destroy()
	end
	task.delay(4.5, function()
		if toast.Parent then
			TweenService:Create(scale, Theme.Motion.Smooth, { Scale = 0 }):Play()
			task.wait(0.3)
			toast:Destroy()
		end
	end)
end

function HudController.Banner(title: string, subtitle: string?, duration: number?)
	bannerToken += 1
	local token = bannerToken
	local banner = Screens.Label(hud, "Banner")
	banner.Text = title
	Screens.Label(banner, "Subtitle").Text = subtitle or ""
	banner.TextTransparency = 1
	banner.Visible = true
	TweenService:Create(banner, Theme.Motion.Smooth, { TextTransparency = 0 }):Play()
	task.delay(duration or 2.5, function()
		if token == bannerToken then
			local tween = TweenService:Create(banner, Theme.Motion.Smooth, { TextTransparency = 1 })
			tween:Play()
			tween.Completed:Wait()
			if token == bannerToken then
				banner.Visible = false
			end
		end
	end)
end

function HudController.SetObjective(title: string?, body: string?, deadline: number?)
	local panel = Screens.Frame(hud, "Objective")
	if not title then
		panel.Visible = false
		objectiveDeadline = nil
		return
	end
	Screens.Label(panel, "Title").Text = string.upper(title)
	Screens.Label(panel, "Body").Text = body or ""
	objectiveDeadline = deadline
	Screens.Label(panel, "Timer").Text = ""
	panel.Visible = true
end

export type VehicleHud = {
	Speed: number,
	Fuel: number,
	Nitro: number,
	Health: number,
	Radio: string,
}

function HudController.SetVehicle(info: VehicleHud?)
	local widget = Screens.Frame(hud, "BottomRight/Vehicle")
	if not info then
		widget.Visible = false
		return
	end
	widget.Visible = true
	Screens.Label(widget, "Speed").Text = tostring(math.floor(Format.StudsToMph(info.Speed)))
	Screens.SetBar(Screens.Find(widget, "Bars/Fuel"), info.Fuel)
	Screens.SetBar(Screens.Find(widget, "Bars/Nitro"), info.Nitro)
	Screens.SetBar(Screens.Find(widget, "Bars/Health"), info.Health)
	Screens.Label(widget, "Radio").Text = info.Radio
end

function HudController.SetWeapon(name: string, ammo: string)
	Screens.Label(hud, "BottomRight/Weapon/WeaponName").Text = string.upper(name)
	Screens.Label(hud, "BottomRight/Weapon/Ammo").Text = ammo
end

function HudController.SetRace(visible: boolean, position: string?, lap: string?, startedAt: number?)
	local panel = Screens.Frame(hud, "Race")
	panel.Visible = visible
	raceStartedAt = if visible then startedAt else nil
	if visible then
		Screens.Label(panel, "Position").Text = position or ""
		Screens.Label(panel, "Lap").Text = lap or ""
	end
end

function HudController.Fullscreen(title: string, subtitle: string, duration: number, token: string?)
	fullscreenToken += 1
	local mine = fullscreenToken
	local frame = Screens.Frame(overlay, "Fullscreen")
	local titleLabel = Screens.Label(frame, "Title")
	titleLabel.Text = title
	if token then
		titleLabel.TextColor3 = Theme.Colors[token] or titleLabel.TextColor3
	end
	Screens.Label(frame, "Subtitle").Text = subtitle
	frame.Visible = true
	task.delay(duration, function()
		if mine == fullscreenToken then
			frame.Visible = false
		end
	end)
end

function HudController.ShowResults(title: string, lines: { string })
	local panel = Screens.Frame(overlay, "Results")
	Screens.Label(panel, "Title").Text = title
	local list = Screens.Scrolling(panel, "List")
	for _, child in list:GetChildren() do
		if child:IsA("TextLabel") then
			child:Destroy()
		end
	end
	for index, line in lines do
		local row = Instance.new("TextLabel")
		row.BackgroundTransparency = 1
		row.Size = UDim2.new(1, 0, 0, 24)
		row.FontFace = Theme.Fonts.Body
		row.TextSize = Theme.TextSize.Body
		row.TextColor3 = Theme.Colors["Text.Primary"]
		row.TextXAlignment = Enum.TextXAlignment.Left
		row.Text = line
		row.LayoutOrder = index
		row.Parent = list
	end
	panel.Visible = true
end

local function regionText(): string
	local region = player:GetAttribute("Region")
	local district = player:GetAttribute("District")
	local definition = if type(region) == "string" then (Regions :: any)[region] else nil
	if not definition then
		return ""
	end
	if type(district) == "string" and district ~= "" then
		for _, entry in definition.Districts do
			if entry.Id == district then
				return `{entry.DisplayName} · {definition.DisplayName}`
			end
		end
	end
	return definition.DisplayName
end

local function bindWanted()
	local wanted = Screens.Frame(hud, "BottomLeft/Wanted")
	local function refresh()
		local stars = player:GetAttribute("Stars")
		local count = if type(stars) == "number" then stars else 0
		for index = 1, 6 do
			local star = wanted:FindFirstChild("Star" .. index)
			if star and star:IsA("TextLabel") then
				local active = index <= count
				star.TextTransparency = if active then 0 else 0.82
				star.TextColor3 = if active then Theme.Colors["Status.Warn"] else Theme.Colors["Text.Primary"]
			end
		end
		local search = Screens.Label(wanted, "Search")
		local state = player:GetAttribute("WantedState")
		search.Text = if count > 0 and state == "Searching"
			then "SEARCHING"
			elseif count > 0 and state == "Spotted" then "SPOTTED"
			else ""
	end
	player:GetAttributeChangedSignal("Stars"):Connect(refresh)
	player:GetAttributeChangedSignal("WantedState"):Connect(refresh)
	refresh()
end

function HudController:Init()
	hud = Screens.Get("HUD")
	overlay = Screens.Get("Overlay")
end

function HudController:Start()
	Net.Notify.On(function(notice)
		HudController.Toast(notice.Kind, notice.Text)
	end)

	StateController.Observe(function(state)
		Screens.Label(hud, "Wallet/Cash").Text = Format.Money(state.Cash)
		Screens.Label(hud, "Wallet/Dirty").Text = if state.DirtyCash > 0 then `{Format.Money(state.DirtyCash)} dirty` else ""
		Screens.Label(hud, "Wallet/Duffel").Text = if state.DuffelValue > 0
			then `Bag {Format.Money(state.DuffelValue)} / {Format.Money(state.DuffelCapacity)}`
			else ""
	end)

	local regionLabel = Screens.Label(hud, "BottomLeft/Minimap/RegionLabel")
	local lastRegion: any = nil
	local function onRegion()
		regionLabel.Text = regionText()
		local region = player:GetAttribute("Region")
		if lastRegion ~= nil and region ~= lastRegion then
			local definition = if type(region) == "string" then (Regions :: any)[region] else nil
			if definition then
				HudController.Banner(string.upper(definition.DisplayName), nil, 2.5)
			end
		end
		lastRegion = region
	end
	player:GetAttributeChangedSignal("Region"):Connect(onRegion)
	player:GetAttributeChangedSignal("District"):Connect(onRegion)
	onRegion()

	bindWanted()

	local health = Screens.Find(hud, "BottomLeft/Vitals/Health")
	local armor = Screens.Find(hud, "BottomLeft/Vitals/Armor")
	local stamina = Screens.Find(hud, "BottomLeft/Vitals/Stamina")
	MovementController.StaminaChanged:Connect(function(value)
		Screens.SetBar(stamina, value)
	end)

	local clockLabel = Screens.Label(hud, "Wallet/Clock")
	local objectiveTimer = Screens.Label(hud, "Objective/Timer")
	local raceTime = Screens.Label(hud, "Race/Time")
	local accumulator = 0
	RunService.Heartbeat:Connect(function(dt)
		accumulator += dt
		local character = player.Character
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")
		if humanoid then
			Screens.SetBar(health, humanoid.Health / math.max(1, humanoid.MaxHealth))
			local armorValue = character and character:GetAttribute("Armor")
			Screens.SetBar(armor, if type(armorValue) == "number" then armorValue / 100 else 0)
		end
		if raceStartedAt then
			raceTime.Text = Format.RaceTime((workspace:GetServerTimeNow() - raceStartedAt) * 1000)
		end
		if accumulator < 0.25 then
			return
		end
		accumulator = 0
		local weather = ReplicatedStorage:GetAttribute("Weather")
		local weatherText = if type(weather) == "string" and (Weather :: any)[weather] then weather else "Clear"
		clockLabel.Text = `{Format.ClockTime(Clock.GetHour())}  {string.upper(weatherText)}`
		if objectiveDeadline then
			objectiveTimer.Text = Format.Duration(objectiveDeadline - workspace:GetServerTimeNow())
		end
	end)
end

return HudController
