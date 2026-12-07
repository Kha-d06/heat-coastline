--!strict
--[[
	HomeController — apartments on the client: the street-entrance "Property" menu (buy,
	enter, visit open doors), the phone "Home" app and furniture placement mode (a ghost
	piece follows the cursor on your floor; R/X rotates, click/A places, Backspace/B cancels).
	The server validates every placement (HousingService).
]]

local ContextActionService = game:GetService("ContextActionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Housing = require(ReplicatedStorage.Shared.Config.Housing)
local Cleanup = require(ReplicatedStorage.Shared.Core.Cleanup)
local Format = require(ReplicatedStorage.Shared.Util.Format)
local GpsController = require(script.Parent.GpsController)
local MenuController = require(script.Parent.MenuController)
local PhoneController = require(script.Parent.PhoneController)
local StateController = require(script.Parent.StateController)
local Net = require(script.Parent.Parent.Net)

type Spec = MenuController.Spec
type Item = MenuController.Item

local player = Players.LocalPlayer
local status: Net.HomeStatus? = nil
local placing: Cleanup.Cleaner? = nil
local lastDoorRequest = { Context = "", At = 0 }

local HomeController = {}
HomeController.Name = "HomeController"
HomeController.Dependencies = { "GpsController", "MenuController", "PhoneController", "StateController" }

local function owned(apartmentId: string): boolean
	local state = StateController.Get()
	return state ~= nil and table.find(state.Properties, apartmentId) ~= nil
end

local function insideOwn(): boolean
	local current = status
	return current ~= nil and current.Inside ~= "" and current.Owner == player.UserId
end

local function stopPlacing()
	local cleaner = placing
	if cleaner then
		placing = nil
		cleaner:Destroy()
	end
end

local function startPlacing(itemId: string)
	stopPlacing()
	local current = status
	local definition = Housing.Furniture[itemId]
	local origin = current and current.Origin
	local apartment = current and Housing.Apartments[current.Inside]
	if not definition or not origin or not apartment then
		return
	end
	local floorOrigin: Vector3 = origin
	local cleaner = Cleanup.new()
	placing = cleaner
	local ghost = Instance.new("Part")
	ghost.Name = "HC_FurnitureGhost"
	ghost.Anchored = true
	ghost.CanCollide = false
	ghost.CanQuery = false
	ghost.CanTouch = false
	ghost.Size = definition.Size
	ghost.Color = definition.Color
	ghost.Material = Enum.Material.ForceField
	ghost.Transparency = 0.3
	ghost.Parent = workspace
	cleaner:Add(ghost)
	local yaw = 0
	local localX, localZ = 0, 0
	local reach = math.max(definition.Size.X, definition.Size.Z) / 2
	local limitX = apartment.Size.X / 2 - reach
	local limitZ = apartment.Size.Z / 2 - reach

	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	cleaner:Connect(RunService.RenderStepped, function()
		local camera = workspace.CurrentCamera
		if not camera then
			return
		end
		local exclude: { Instance } = { ghost }
		if player.Character then
			table.insert(exclude, player.Character)
		end
		params.FilterDescendantsInstances = exclude
		local screen = if UserInputService.GamepadEnabled and not UserInputService.MouseEnabled
			then camera.ViewportSize / 2
			else UserInputService:GetMouseLocation()
		local ray = camera:ViewportPointToRay(screen.X, screen.Y)
		local hit = workspace:Raycast(ray.Origin, ray.Direction * 200, params)
		local point = if hit then hit.Position else ray.Origin + ray.Direction * 20
		localX = math.clamp(math.floor((point.X - floorOrigin.X) * 2 + 0.5) / 2, -limitX, limitX)
		localZ = math.clamp(math.floor((point.Z - floorOrigin.Z) * 2 + 0.5) / 2, -limitZ, limitZ)
		ghost.CFrame = CFrame.new(floorOrigin.X + localX, floorOrigin.Y + definition.Size.Y / 2, floorOrigin.Z + localZ)
			* CFrame.Angles(0, math.rad(yaw), 0)
	end)
	ContextActionService:BindActionAtPriority("HC_FurnitureRotate", function(_, state: Enum.UserInputState)
		if state == Enum.UserInputState.Begin then
			yaw = (yaw + 45) % 360
		end
		return Enum.ContextActionResult.Sink
	end, false, 3000, Enum.KeyCode.R, Enum.KeyCode.ButtonX)
	ContextActionService:BindActionAtPriority("HC_FurniturePlace", function(_, state: Enum.UserInputState)
		if state == Enum.UserInputState.Begin then
			Net.FurnitureAction.Fire({ Op = "Place", Item = itemId, X = localX, Z = localZ, Yaw = yaw, Index = 0 })
			stopPlacing()
		end
		return Enum.ContextActionResult.Sink
	end, false, 3000, Enum.UserInputType.MouseButton1, Enum.UserInputType.Touch, Enum.KeyCode.ButtonA)
	ContextActionService:BindActionAtPriority("HC_FurnitureCancel", function(_, state: Enum.UserInputState)
		if state == Enum.UserInputState.Begin then
			stopPlacing()
		end
		return Enum.ContextActionResult.Sink
	end, false, 3000, Enum.KeyCode.Backspace, Enum.KeyCode.ButtonB)
	cleaner:Add(function()
		for _, action in { "HC_FurnitureRotate", "HC_FurniturePlace", "HC_FurnitureCancel" } do
			ContextActionService:UnbindAction(action)
		end
	end)
end

-- Street entrance menu.
local function propertyMenu(context: string): Spec?
	local apartment = Housing.Apartments[context]
	local state = StateController.Get()
	if not apartment or not state then
		return nil
	end
	-- Ask the server which doors are open (throttled: refreshes rebuild this menu).
	local now = os.clock()
	if lastDoorRequest.Context ~= context or now - lastDoorRequest.At > 5 then
		lastDoorRequest.Context = context
		lastDoorRequest.At = now
		Net.HomeAction.Fire({ Op = "ListDoors", Apartment = context, Target = 0 })
	end
	local items: { Item } = {}
	if owned(apartment.Id) then
		table.insert(items, {
			Id = "Enter",
			Label = "Go inside",
			Caption = `{apartment.Slots} furniture slots · {apartment.View}`,
			OnPick = function()
				Net.HomeAction.Fire({ Op = "Enter", Apartment = apartment.Id, Target = 0 })
				MenuController.Close()
			end,
		})
	else
		table.insert(items, {
			Id = "Buy",
			Label = `Buy {apartment.DisplayName}`,
			Caption = `{apartment.Slots} furniture slots · {apartment.View}`,
			Detail = Format.Money(apartment.Price),
			Disabled = state.Cash < apartment.Price,
			OnPick = function()
				Net.HomeAction.Fire({ Op = "Buy", Apartment = apartment.Id, Target = 0 })
			end,
		})
	end
	local known = status
	local doors: { Net.DoorEntry } = if known then known.Doors else {}
	for _, door in doors do
		if door.Apartment == apartment.Id then
			table.insert(items, {
				Id = `Visit{door.UserId}`,
				Label = `Visit {door.Name}`,
				Caption = "Door's open",
				OnPick = function()
					Net.HomeAction.Fire({ Op = "Visit", Apartment = apartment.Id, Target = door.UserId })
					MenuController.Close()
				end,
			})
		end
	end
	return { Title = apartment.DisplayName, Subtitle = `Cash {Format.Money(state.Cash)}`, Items = items }
end

local function homeApp(context: string): Spec?
	local state = StateController.Get()
	local current = status
	if not state then
		return nil
	end
	local items: { Item } = {}
	if context == "Catalog" then
		local list: { Housing.FurnitureDefinition } = {}
		for _, definition in Housing.Furniture do
			table.insert(list, definition)
		end
		table.sort(list, function(a: Housing.FurnitureDefinition, b: Housing.FurnitureDefinition): boolean
			return a.Price < b.Price
		end)
		for _, definition in list do
			table.insert(items, {
				Id = definition.Id,
				Label = definition.DisplayName,
				Detail = Format.Money(definition.Price),
				Disabled = state.Cash < definition.Price,
				OnPick = function()
					PhoneController.Toggle(false)
					startPlacing(definition.Id)
				end,
			})
		end
		return { Title = "Furniture", Subtitle = "Pick a piece, then click to place · R rotates", Items = items }
	end
	if current and current.Inside ~= "" then
		local apartment = Housing.Apartments[current.Inside]
		if insideOwn() and apartment then
			table.insert(items, {
				Id = "Place",
				Label = "Place furniture",
				Caption = `{#current.Furniture}/{apartment.Slots} slots used`,
				Detail = "›",
				Disabled = #current.Furniture >= apartment.Slots,
				OnPick = function()
					PhoneController.Navigate("Home", "Catalog")
				end,
			})
			table.insert(items, {
				Id = "Door",
				Label = if current.Open then "Door: open to visitors" else "Door: crew only",
				Caption = "Tap to toggle",
				OnPick = function()
					Net.HomeAction.Fire({ Op = "ToggleOpen", Apartment = "", Target = 0 })
				end,
			})
			for index, piece in current.Furniture do
				local definition = Housing.Furniture[piece.Item]
				if definition then
					table.insert(items, {
						Id = `Piece{index}`,
						Label = definition.DisplayName,
						Caption = "Remove (50% refund)",
						Detail = "✕",
						OnPick = function()
							Net.FurnitureAction.Fire({ Op = "Remove", Item = "", X = 0, Z = 0, Yaw = 0, Index = index })
						end,
					})
				end
			end
		end
		table.insert(items, {
			Id = "Leave",
			Label = "Leave apartment",
			OnPick = function()
				Net.HomeAction.Fire({ Op = "Exit", Apartment = "", Target = 0 })
				PhoneController.Toggle(false)
			end,
		})
		return { Title = if apartment then apartment.DisplayName else "Apartment", Subtitle = "At home", Items = items }
	end
	for id, apartment in Housing.Apartments do
		local mine = table.find(state.Properties, id) ~= nil
		table.insert(items, {
			Id = id,
			Label = apartment.DisplayName,
			Caption = if mine
				then (if state.HomeProperty == id then "Your home · tap for GPS" else "Owned · tap to set as home")
				else `For sale · {Format.Money(apartment.Price)} · tap for GPS`,
			Detail = if mine then "★" else "",
			OnPick = function()
				if mine and state.HomeProperty ~= id then
					Net.HomeAction.Fire({ Op = "SetHome", Apartment = id, Target = 0 })
				end
				GpsController.SetWaypoint(apartment.Entrance, apartment.DisplayName)
				PhoneController.Toggle(false)
			end,
		})
	end
	table.sort(items, function(a: Item, b: Item): boolean
		return a.Label < b.Label
	end)
	return { Title = "Home", Subtitle = "Apartments around Port Solara", Items = items }
end

function HomeController:Start()
	MenuController.Register("Property", propertyMenu)
	PhoneController.Register("Home", homeApp)
	Net.HomeUpdate.On(function(data)
		status = data
		if data.Inside == "" then
			stopPlacing()
		end
		MenuController.Refresh()
		PhoneController.Refresh()
	end)
end

return HomeController
