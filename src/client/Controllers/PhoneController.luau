--!strict
--[[
	PhoneController — the smartphone (Phone screen). M / Select / touch "Phone" toggles.
	Apps are registered builders returning a list spec (same shape as MenuController.Spec)
	for a context string, so apps can navigate between pages:
		PhoneController.Register("Crew", function(context) return spec end)
	Built-in: Map/GPS, Jobs, Heists, Garage, Bank, Radio, Races (+ Crew placeholder).
]]

local ContextActionService = game:GetService("ContextActionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Economy = require(ReplicatedStorage.Shared.Config.Economy)
local Heists = require(ReplicatedStorage.Shared.Config.Heists)
local Racing = require(ReplicatedStorage.Shared.Config.Racing)
local Vehicles = require(ReplicatedStorage.Shared.Config.Vehicles)
local Format = require(ReplicatedStorage.Shared.Util.Format)
local Clock = require(ReplicatedStorage.Shared.World.Clock)
local Radio = require(ReplicatedStorage.Shared.World.Radio)
local GpsController = require(script.Parent.GpsController)
local InputController = require(script.Parent.InputController)
local JobController = require(script.Parent.JobController)
local MenuController = require(script.Parent.MenuController)
local RaceController = require(script.Parent.RaceController)
local StateController = require(script.Parent.StateController)
local Screens = require(script.Parent.Parent.UI.Screens)
local Net = require(script.Parent.Parent.Net)

type Spec = MenuController.Spec
type Item = MenuController.Item
type App = (context: string) -> Spec?

local player = Players.LocalPlayer
local apps: { [string]: App } = {}
local places: { Net.Place } = {}
local leaderboards: { [string]: { Net.LeaderEntry } } = {}
local auxSelection: { number } = {}

local gui: ScreenGui
local device: Frame
local home: ScrollingFrame
local view: Frame
local current: { App: string, Context: string }? = nil
local history: { { App: string, Context: string } } = {}

local PhoneController = {}
PhoneController.Name = "PhoneController"
PhoneController.Dependencies = { "GpsController", "InputController", "JobController", "MenuController", "RaceController", "StateController" }

function PhoneController.Register(id: string, app: App)
	apps[id] = app
end

function PhoneController.GetPlaces(): { Net.Place }
	return places
end

local function myPosition(): Vector3
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	return if root and root:IsA("BasePart") then root.Position else Vector3.zero
end

local function render(spec: Spec)
	Screens.Label(view, "Title").Text = spec.Title
	Screens.Label(view, "Subtitle").Text = spec.Subtitle or ""
	local inputFrame = Screens.Frame(view, "Input")
	local input = spec.Input
	inputFrame.Visible = input ~= nil
	if input then
		Screens.TextBox(inputFrame, "Box").PlaceholderText = input.Placeholder
		Screens.Button(inputFrame, "Submit").Text = input.Action
	end
	local list = Screens.Scrolling(view, "List")
	for _, child in list:GetChildren() do
		if child:IsA("GuiButton") then
			child:Destroy()
		end
	end
	local template = Screens.Find(gui, "Templates/Row")
	for index, item in spec.Items do
		local row = template:Clone() :: TextButton
		row.Name = item.Id
		row.LayoutOrder = index
		row.AutoButtonColor = false
		Screens.Label(row, "Label").Text = item.Label
		Screens.Label(row, "Caption").Text = item.Caption or ""
		Screens.Label(row, "Detail").Text = item.Detail or ""
		if item.Disabled then
			row.BackgroundTransparency = 0.6
		end
		local onPick = item.OnPick
		if onPick and not item.Disabled then
			row.Activated:Connect(function()
				onPick()
			end)
		end
		row.Parent = list
	end
end

function PhoneController.Refresh()
	local page = current
	if not page or not device.Visible then
		return
	end
	local app = apps[page.App]
	local spec = app and app(page.Context)
	if spec then
		render(spec)
	end
end

function PhoneController.Navigate(appId: string, context: string?)
	if current then
		table.insert(history, current)
	end
	current = { App = appId, Context = context or "" }
	home.Visible = false
	view.Visible = true
	PhoneController.Refresh()
end

function PhoneController.Back()
	local previous = table.remove(history)
	if previous then
		current = previous
		PhoneController.Refresh()
	else
		current = nil
		view.Visible = false
		home.Visible = true
	end
end

function PhoneController.Toggle(open: boolean?)
	local visible = if open == nil then not device.Visible else open
	device.Visible = visible
	if visible then
		MenuController.Close()
		history = {}
		current = nil
		view.Visible = false
		home.Visible = true
	end
end

local function waypointItem(place: Net.Place, from: Vector3): Item
	return {
		Id = place.Id,
		Label = place.Name,
		Caption = place.Category,
		Detail = `{math.floor((place.Position - from).Magnitude)} st`,
		OnPick = function()
			GpsController.SetWaypoint(place.Position, place.Name)
			PhoneController.Toggle(false)
		end,
	}
end

local function placesIn(category: string): { Net.Place }
	local from = myPosition()
	local list: { Net.Place } = {}
	for _, place in places do
		if place.Category == category then
			table.insert(list, place)
		end
	end
	table.sort(list, function(a: Net.Place, b: Net.Place): boolean
		return (a.Position - from).Magnitude < (b.Position - from).Magnitude
	end)
	return list
end

-- ── Apps ──────────────────────────────────────────────────────────
local function mapApp(context: string): Spec?
	local from = myPosition()
	if context ~= "" then
		local items: { Item } = {}
		for _, place in placesIn(context) do
			table.insert(items, waypointItem(place, from))
		end
		return { Title = context, Subtitle = "Tap to set a GPS waypoint", Items = items }
	end
	local counts: { [string]: number } = {}
	for _, place in places do
		counts[place.Category] = (counts[place.Category] or 0) + 1
	end
	local categories: { string } = {}
	for category in counts do
		table.insert(categories, category)
	end
	table.sort(categories)
	local items: { Item } = {}
	local waypoint, label = GpsController.GetWaypoint()
	if waypoint then
		table.insert(items, {
			Id = "Clear",
			Label = "Clear waypoint",
			Caption = label or "",
			Detail = `{math.floor((waypoint - from).Magnitude)} st`,
			OnPick = function()
				GpsController.ClearWaypoint()
				PhoneController.Refresh()
			end,
		})
	end
	for _, category in categories do
		table.insert(items, {
			Id = category,
			Label = category,
			Caption = `{counts[category]} locations`,
			OnPick = function()
				PhoneController.Navigate("Map", category)
			end,
		})
	end
	return { Title = "Map", Subtitle = "Port Solara · Coastal Hwy · Bayview", Items = items }
end

local function jobsApp(_context: string): Spec?
	local items: { Item } = {}
	local active = JobController.GetActive()
	if active then
		table.insert(items, {
			Id = "Active",
			Label = active.Title,
			Caption = active.Objective,
			Detail = "Cancel",
			OnPick = function()
				JobController.Cancel()
				PhoneController.Refresh()
			end,
		})
	end
	local from = myPosition()
	for _, place in placesIn("Jobs") do
		table.insert(items, waypointItem(place, from))
	end
	return {
		Title = "Jobs",
		Subtitle = if active then "Job in progress" else "Head to a depot to pick up work",
		Items = items,
	}
end

local ROLE_ORDER: { Net.HeistRole } = { "None", "Hacker", "Driver", "Muscle", "Lookout" }

local function rolesApp(): Spec
	local items: { Item } = {}
	local currentRole = player:GetAttribute("HeistRole")
	for _, role in ROLE_ORDER do
		local definition = if role ~= "None" then Heists.Roles[role :: Heists.RoleId] else nil
		local selected = (role == "None" and currentRole == nil) or currentRole == role
		table.insert(items, {
			Id = role,
			Label = if definition then definition.DisplayName else "No role",
			Caption = if definition then definition.Caption else "Play without a specialty",
			Detail = if selected then "SELECTED" else nil,
			OnPick = function()
				Net.HeistRoleSet.Fire(role)
				task.delay(0.3, PhoneController.Back)
			end,
		})
	end
	local bonus = math.floor(Heists.RoleLootBonus * 100)
	return { Title = "Crew role", Subtitle = `+{bonus}% loot per different role in the crew`, Items = items }
end

local function nearestPlace(name: string): Net.Place?
	local best: Net.Place? = nil
	local bestDistance = math.huge
	local from = myPosition()
	for _, candidate in placesIn("Heist") do
		if candidate.Name == name then
			local distance = (candidate.Position - from).Magnitude
			if distance < bestDistance then
				best = candidate
				bestDistance = distance
			end
		end
	end
	return best
end

local function waypointPick(position: Vector3, label: string): () -> ()
	return function()
		GpsController.SetWaypoint(position, label)
		PhoneController.Toggle(false)
	end
end

local function heistsApp(context: string): Spec?
	if context == "Roles" then
		return rolesApp()
	end
	local items: { Item } = {}
	local role = player:GetAttribute("HeistRole")
	local roleDefinition = if type(role) == "string" then Heists.Roles[role :: Heists.RoleId] else nil
	table.insert(items, {
		Id = "Role",
		Label = `Role: {if roleDefinition then roleDefinition.DisplayName else "none"}`,
		Caption = if roleDefinition then roleDefinition.Caption else "Pick a crew specialty",
		Detail = "CHANGE",
		OnPick = function()
			PhoneController.Navigate("Heists", "Roles")
		end,
	})
	local list: { Heists.HeistDefinition } = {}
	for _, definition in Heists.Definitions do
		table.insert(list, definition)
	end
	table.sort(list, function(a: Heists.HeistDefinition, b: Heists.HeistDefinition): boolean
		return a.Rep < b.Rep
	end)
	local hot = ReplicatedStorage:GetAttribute("HotHeist")
	for _, definition in list do
		local state = ReplicatedStorage:GetAttribute(`Heist_{definition.Id}`)
		local status = if type(state) == "string" then state else "Unavailable"
		local place: Net.Place? = nearestPlace(definition.DisplayName)
		local runPosition = ReplicatedStorage:GetAttribute(`Run_{definition.Id}`)
		if Heists.Runs[definition.Id :: Heists.RunKind] then
			if typeof(runPosition) == "Vector3" then
				status = "On the road"
				place = { Id = definition.Id, Name = definition.DisplayName, Category = "Heist", Position = runPosition }
			elseif status ~= "Active" then
				status = "Not scheduled"
			end
		end
		local target = place
		local isHot = hot == definition.Id
		table.insert(items, {
			Id = definition.Id,
			Label = if isHot then `HOT · {definition.DisplayName}` else definition.DisplayName,
			Caption = `{#definition.Stages} stages · {definition.Rep} rep`
				.. (if isHot then ` · x{Heists.HotHeist.RepMultiplier} rep` else ""),
			Detail = string.upper(status),
			Disabled = target == nil,
			OnPick = if target then waypointPick(target.Position, definition.DisplayName) else nil,
		})
	end
	local motorcade = ReplicatedStorage:GetAttribute("Run_VipEscort")
	local escort = Heists.Runs.VipEscort
	table.insert(items, {
		Id = "VipEscort",
		Label = escort.DisplayName,
		Caption = "Stop it for a ransom",
		Detail = if typeof(motorcade) == "Vector3" then "ON THE ROAD" else "NOT SCHEDULED",
		Disabled = typeof(motorcade) ~= "Vector3",
		OnPick = if typeof(motorcade) == "Vector3" then waypointPick(motorcade, escort.DisplayName) else nil,
	})
	return { Title = "Heists", Subtitle = "Open = ready · HOT = bonus loot this hour", Items = items }
end

local function garageApp(_context: string): Spec?
	local state = StateController.Get()
	if not state then
		return nil
	end
	local items: { Item } = {}
	for _, vehicle in state.Vehicles do
		local definition = Vehicles.Definitions[vehicle.Model]
		table.insert(items, {
			Id = vehicle.Uid,
			Label = if definition then definition.DisplayName else vehicle.Model,
			Caption = `{vehicle.Color} · {vehicle.Plate} · {vehicle.Health}% body`,
			Detail = "Summon",
			OnPick = function()
				Net.GarageSummon.Fire(vehicle.Uid)
				PhoneController.Toggle(false)
			end,
		})
	end
	return { Title = "Garage", Subtitle = "Delivered to the nearest road", Items = items }
end

local function bankApp(_context: string): Spec?
	local state = StateController.Get()
	if not state then
		return nil
	end
	local remaining = math.max(0, state.LaunderCap - state.LaunderedToday)
	local items: { Item } = {
		{ Id = "Clean", Label = "Clean cash", Detail = Format.Money(state.Cash) },
		{ Id = "Dirty", Label = "Dirty cash", Caption = "Fence it or launder it", Detail = Format.Money(state.DirtyCash) },
	}
	for _, share in { 0.25, 1 } do
		local amount = math.floor(math.min(state.DirtyCash * share, remaining))
		table.insert(items, {
			Id = `Launder{share}`,
			Label = if share == 1 then "Launder all" else "Launder 25%",
			Caption = `Phone rate {math.floor(Economy.PhoneLaunderRate * 100)}% (fences pay {math.floor(Economy.FenceRate * 100)}%)`,
			Detail = Format.Money(amount),
			Disabled = amount <= 0,
			OnPick = function()
				Net.PhoneLaunder.Fire(amount)
			end,
		})
	end
	local from = myPosition()
	for _, place in placesIn("Fence") do
		table.insert(items, waypointItem(place, from))
		break
	end
	return {
		Title = "Bank",
		Subtitle = `Laundered today {Format.Money(state.LaunderedToday)} / {Format.Money(state.LaunderCap)}`,
		Items = items,
		Input = {
			Placeholder = "Send: name amount",
			Action = "Send",
			OnSubmit = function(text: string)
				local name, amountText = string.match(text, "^%s*(%S+)%s+(%d+)%s*$")
				if not name or not amountText then
					return
				end
				local lowered = string.lower(name)
				for _, other in Players:GetPlayers() do
					if other ~= player and (string.sub(string.lower(other.Name), 1, #lowered) == lowered or string.sub(string.lower(other.DisplayName), 1, #lowered) == lowered) then
						Net.BankTransfer.Fire({ To = other.UserId, Amount = tonumber(amountText) :: number })
						return
					end
				end
			end,
		},
	}
end

local function radioApp(context: string): Spec?
	local library = Radio.Library()
	if context == "Aux" then
		local items: { Item } = {}
		for index, track in library do
			local selected = table.find(auxSelection, index) ~= nil
			table.insert(items, {
				Id = `T{index}`,
				Label = track.Title,
				Caption = Format.Duration(track.Length),
				Detail = if selected then "✓" else "+",
				OnPick = function()
					local position = table.find(auxSelection, index)
					if position then
						table.remove(auxSelection, position)
					elseif #auxSelection < 20 then
						table.insert(auxSelection, index)
					end
					PhoneController.Refresh()
				end,
			})
		end
		table.insert(items, 1, {
			Id = "Play",
			Label = "Play aux playlist",
			Caption = `{#auxSelection} tracks · synced to everyone in the car`,
			Disabled = #auxSelection == 0,
			OnPick = function()
				Net.RadioSetAux.Fire(auxSelection)
			end,
		})
		return {
			Title = "Aux",
			Subtitle = if #library == 0 then "No licensed tracks configured yet (Config/Racing.Stations)" else "Pick up to 20 tracks",
			Items = items,
		}
	end
	local items: { Item } = {
		{
			Id = "Off",
			Label = "Radio off",
			OnPick = function()
				Net.RadioSetStation.Fire("")
			end,
		},
	}
	for _, station in Racing.Stations do
		table.insert(items, {
			Id = station.Id,
			Label = station.DisplayName,
			Caption = `{station.Genre} · {#station.Tracks} tracks`,
			OnPick = function()
				Net.RadioSetStation.Fire(station.Id)
			end,
		})
	end
	table.insert(items, {
		Id = "Aux",
		Label = "Aux playlist",
		Caption = "Build a shared playlist",
		OnPick = function()
			PhoneController.Navigate("Radio", "Aux")
		end,
	})
	return { Title = "Radio", Subtitle = "Drive a vehicle to change the station (R cycles)", Items = items }
end

local function racesApp(context: string): Spec?
	local state = StateController.Get()
	if context ~= "" then
		local definition = Racing.Races[context]
		local items: { Item } = {}
		for index, entry in leaderboards[context] or {} do
			table.insert(items, { Id = `L{index}`, Label = `{index}. {entry.Name}`, Detail = Format.RaceTime(entry.Time) })
		end
		return {
			Title = if definition then definition.DisplayName else context,
			Subtitle = if leaderboards[context] then "Global top 10" else "Loading leaderboard…",
			Items = items,
		}
	end
	local best: { [string]: number } = {}
	if state then
		for _, entry in state.RaceBest do
			best[entry.Id] = entry.Value
		end
	end
	local items: { Item } = {}
	for _, race in Racing.Races do
		local pb = best[race.Id]
		table.insert(items, {
			Id = race.Id,
			Label = race.DisplayName,
			Caption = `{race.Kind} · {race.Region} · PB {if pb then Format.RaceTime(pb) else "—"}`,
			Detail = "Top 10",
			OnPick = function()
				RaceController.Request(race.Id)
				PhoneController.Navigate("Races", race.Id)
			end,
		})
	end
	local from = myPosition()
	for _, place in placesIn("Race") do
		table.insert(items, waypointItem(place, from))
	end
	for _, place in placesIn("Meetup") do
		table.insert(items, waypointItem(place, from))
	end
	return {
		Title = "Races",
		Subtitle = "Flash headlights twice at a driver for a 1v1",
		Items = items,
		Input = {
			Placeholder = `1v1 wager (max {Format.Money(Racing.Challenge.MaxCashWager)})`,
			Action = "Set",
			OnSubmit = function(text: string)
				RaceController.SetWager(tonumber(text) or 0)
			end,
		},
	}
end

local function crewPlaceholder(_context: string): Spec?
	return { Title = "Crew", Subtitle = "Crews are not available on this server", Items = {} }
end

function PhoneController:Init()
	gui = Screens.Get("Phone")
	device = Screens.Frame(gui, "Device")
	home = Screens.Scrolling(device, "Home")
	view = Screens.Frame(device, "AppView")
	PhoneController.Register("Map", mapApp)
	PhoneController.Register("Jobs", jobsApp)
	PhoneController.Register("Heists", heistsApp)
	PhoneController.Register("Garage", garageApp)
	PhoneController.Register("Bank", bankApp)
	PhoneController.Register("Radio", radioApp)
	PhoneController.Register("Races", racesApp)
	if not apps.Crew then
		PhoneController.Register("Crew", crewPlaceholder)
	end
end

function PhoneController:Start()
	for _, child in home:GetChildren() do
		if child:IsA("GuiButton") then
			local id = child.Name
			child.Activated:Connect(function()
				history = {}
				current = nil
				PhoneController.Navigate(id)
			end)
		end
	end
	Screens.Button(view, "Back").Activated:Connect(function()
		PhoneController.Back()
	end)
	local inputFrame = Screens.Frame(view, "Input")
	local box = Screens.TextBox(inputFrame, "Box")
	Screens.Button(inputFrame, "Submit").Activated:Connect(function()
		local page = current
		local app = page and apps[page.App]
		local spec = app and page and app(page.Context)
		if spec and spec.Input then
			spec.Input.OnSubmit(box.Text)
			box.Text = ""
		end
	end)

	Net.PlacesSync.On(function(list)
		places = list
		PhoneController.Refresh()
	end)
	RaceController.LeaderboardReceived:Connect(function(payload: Net.LeaderboardPayload)
		leaderboards[payload.Race] = payload.Entries
		PhoneController.Refresh()
	end)
	StateController.Changed:Connect(PhoneController.Refresh)

	ContextActionService:BindAction("HC_Phone", function(_, state)
		if state == Enum.UserInputState.Begin then
			PhoneController.Toggle()
		end
		return Enum.ContextActionResult.Pass
	end, false, Enum.KeyCode.M, Enum.KeyCode.ButtonSelect)
	InputController.BindTouch("Phone", function()
		PhoneController.Toggle()
	end)

	local clock = Screens.Label(device, "StatusBar/Clock")
	local accumulator = 0
	RunService.Heartbeat:Connect(function(dt)
		accumulator += dt
		if accumulator >= 1 and device.Visible then
			accumulator = 0
			clock.Text = Format.ClockTime(Clock.GetHour())
			PhoneController.Refresh()
		end
	end)
end

return PhoneController
