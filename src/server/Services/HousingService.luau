--!strict
--[[
	HousingService — apartments (Config/Housing). Buy at the street entrance, step inside
	an interior built on demand far off-map, place/remove furniture (validated and saved
	server-side), open the door to visitors (crew can always visit) and leave via the exit
	pad. Interiors are destroyed once empty; owners leaving the game send visitors home.
]]

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Housing = require(ReplicatedStorage.Shared.Config.Housing)
local Tags = require(ReplicatedStorage.Shared.Config.Tags)
local Cleanup = require(ReplicatedStorage.Shared.Core.Cleanup)
local Logger = require(ReplicatedStorage.Shared.Core.Logger)
local RateLimiter = require(ReplicatedStorage.Shared.Util.RateLimiter)
local CrewService = require(script.Parent.CrewService)
local DataService = require(script.Parent.DataService)
local EconomyService = require(script.Parent.EconomyService)
local PlayerSessionService = require(script.Parent.PlayerSessionService)
local WantedService = require(script.Parent.WantedService)
local Net = require(script.Parent.Parent.Net)

type Apartment = Housing.ApartmentDefinition
type Interior = {
	Owner: Player,
	Apartment: Apartment,
	Slot: number,
	Origin: Vector3,
	Model: Model,
	Occupants: { [Player]: boolean },
	Cleaner: Cleanup.Cleaner,
}

local log = Logger.new("Housing")
local limiter = RateLimiter.new(6, 1)

local interiors: { [Player]: Interior } = {} -- by owner
local location: { [Player]: { Interior: Interior, Return: CFrame } } = {}
local usedSlots: { [number]: boolean } = {}
local folder: Folder

local HousingService = {}
HousingService.Name = "HousingService"
HousingService.Dependencies = { "CrewService", "DataService", "EconomyService", "PlayerSessionService", "WantedService" }

local function notify(player: Player, kind: "Info" | "Success" | "Warning", text: string)
	Net.Notify.Fire(player, { Kind = kind, Text = text })
end

local function rootOf(player: Player): BasePart?
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	return if root and root:IsA("BasePart") then root else nil
end

local function nearEntrance(player: Player, apartmentId: string): boolean
	local root = rootOf(player)
	if not root then
		return false
	end
	for _, entrance in CollectionService:GetTagged(Tags.ApartmentEntrance) do
		if
			entrance:IsA("BasePart")
			and entrance:GetAttribute("ApartmentId") == apartmentId
			and (entrance.Position - root.Position).Magnitude <= Housing.EnterRange + 6
		then
			return true
		end
	end
	return false
end

local function canVisit(visitor: Player, owner: Player): boolean
	if visitor == owner then
		return true
	end
	local data = DataService.Get(owner)
	if data and data.HomeOpen then
		return true
	end
	local crew = CrewService.GetCrewId(owner)
	return crew ~= nil and crew == CrewService.GetCrewId(visitor)
end

local function sendStatus(player: Player, doors: { Net.DoorEntry }?)
	local here = location[player]
	local furniture: { Net.FurnitureEntry } = {}
	local open = false
	if here then
		local data = DataService.Get(here.Interior.Owner)
		if data then
			open = data.HomeOpen
			for _, item in data.Furniture[here.Interior.Apartment.Id] or {} do
				table.insert(furniture, { Item = item.Item, X = item.X, Z = item.Z, Yaw = item.Yaw })
			end
		end
	else
		local data = DataService.Get(player)
		open = data ~= nil and data.HomeOpen
	end
	Net.HomeUpdate.Fire(player, {
		Inside = if here then here.Interior.Apartment.Id else "",
		Owner = if here then here.Interior.Owner.UserId else 0,
		Open = open,
		Origin = if here then here.Interior.Origin else nil,
		Furniture = furniture,
		Doors = doors or {},
	})
end

local function broadcast(interior: Interior)
	for occupant in interior.Occupants do
		sendStatus(occupant)
	end
end

local function renderFurniture(interior: Interior)
	local old = interior.Model:FindFirstChild("Furniture")
	if old then
		old:Destroy()
	end
	local holder = Instance.new("Folder")
	holder.Name = "Furniture"
	holder.Parent = interior.Model
	local data = DataService.Get(interior.Owner)
	local floorY = interior.Origin.Y
	for index, item in (data and data.Furniture[interior.Apartment.Id]) or {} do
		local definition = Housing.Furniture[item.Item]
		if definition then
			local part = Instance.new("Part")
			part.Name = `{definition.Id}_{index}`
			part.Anchored = true
			part.Size = definition.Size
			part.Color = definition.Color
			part.Material = definition.Material
			part.TopSurface = Enum.SurfaceType.Smooth
			part.BottomSurface = Enum.SurfaceType.Smooth
			part.CFrame = CFrame.new(interior.Origin.X + item.X, floorY + definition.Size.Y / 2, interior.Origin.Z + item.Z)
				* CFrame.Angles(0, math.rad(item.Yaw), 0)
			part:SetAttribute("FurnitureIndex", index)
			if definition.Glow then
				local glow = Instance.new("PointLight")
				glow.Color = definition.Color
				glow.Range = 14
				glow.Brightness = 1.2
				glow.Parent = part
			end
			part.Parent = holder
		end
	end
end

local function block(parent: Instance, name: string, size: Vector3, cframe: CFrame, color: Color3, material: Enum.Material): Part
	local part = Instance.new("Part")
	part.Name = name
	part.Anchored = true
	part.Size = size
	part.CFrame = cframe
	part.Color = color
	part.Material = material
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	part.Parent = parent
	return part
end

local function leave(player: Player, teleport: boolean)
	local here = location[player]
	if not here then
		return
	end
	location[player] = nil
	local interior = here.Interior
	interior.Occupants[player] = nil
	if teleport then
		local character = player.Character
		if character then
			character:PivotTo(here.Return)
		end
	end
	sendStatus(player)
	if next(interior.Occupants) == nil then
		interiors[interior.Owner] = nil
		usedSlots[interior.Slot] = nil
		interior.Cleaner:Destroy()
	end
end

local function buildInterior(owner: Player, apartment: Apartment): Interior
	local slot = 1
	while usedSlots[slot] do
		slot += 1
	end
	usedSlots[slot] = true
	local origin = Housing.InteriorOrigin + Vector3.new((slot - 1) * Housing.InteriorSpacing, 0, 0)
	local cleaner = Cleanup.new()
	local room = Instance.new("Model")
	room.Name = `Apartment_{owner.UserId}`
	room.ModelStreamingMode = Enum.ModelStreamingMode.Atomic
	cleaner:Add(room)
	local size = apartment.Size
	local wall = Color3.fromRGB(34, 32, 44)
	block(room, "Floor", Vector3.new(size.X, 1, size.Z), CFrame.new(origin - Vector3.new(0, 0.5, 0)), Color3.fromRGB(70, 56, 48), Enum.Material.WoodPlanks)
	block(room, "Ceiling", Vector3.new(size.X, 1, size.Z), CFrame.new(origin + Vector3.new(0, size.Y + 0.5, 0)), wall, Enum.Material.SmoothPlastic)
	for _, side in { -1, 1 } do
		block(room, "WallX", Vector3.new(1, size.Y, size.Z), CFrame.new(origin + Vector3.new(side * (size.X / 2 + 0.5), size.Y / 2, 0)), wall, Enum.Material.Plaster)
	end
	block(room, "WallBack", Vector3.new(size.X, size.Y, 1), CFrame.new(origin + Vector3.new(0, size.Y / 2, size.Z / 2 + 0.5)), wall, Enum.Material.Plaster)
	-- Front wall is a panoramic window with the apartment's neon view behind it.
	local window = block(room, "Window", Vector3.new(size.X, size.Y, 0.4), CFrame.new(origin + Vector3.new(0, size.Y / 2, -size.Z / 2 - 0.2)), Color3.fromRGB(30, 40, 70), Enum.Material.Glass)
	window.Transparency = 0.5
	for index = 1, 6 do
		local height = 6 + (index * 37 % 11) * 2
		local skyline = block(
			room,
			"Skyline",
			Vector3.new(size.X / 7, height, 2),
			CFrame.new(origin + Vector3.new(-size.X / 2 + index * size.X / 7, height / 2 - 4, -size.Z / 2 - 30)),
			if index % 2 == 0 then apartment.Theme else Color3.fromRGB(40, 50, 90),
			Enum.Material.Neon
		)
		skyline.CanCollide = false
	end
	local trim = block(room, "Trim", Vector3.new(size.X, 0.4, 0.4), CFrame.new(origin + Vector3.new(0, size.Y - 0.5, size.Z / 2 - 0.2)), apartment.Theme, Enum.Material.Neon)
	local light = Instance.new("PointLight")
	light.Color = apartment.Theme
	light.Range = math.max(size.X, size.Z)
	light.Brightness = 1.5
	light.Parent = trim
	local exitPad = block(room, "ExitPad", Vector3.new(6, 0.3, 6), CFrame.new(origin + Vector3.new(0, 0.15, size.Z / 2 - 4)), apartment.Theme, Enum.Material.Neon)
	exitPad.CanCollide = false
	local prompt = Instance.new("ProximityPrompt")
	prompt.ActionText = "Leave"
	prompt.ObjectText = apartment.DisplayName
	prompt.HoldDuration = 0
	prompt.MaxActivationDistance = 10
	prompt.RequiresLineOfSight = false
	prompt.Parent = exitPad
	room.Parent = folder

	local interior: Interior = {
		Owner = owner,
		Apartment = apartment,
		Slot = slot,
		Origin = origin,
		Model = room,
		Occupants = {},
		Cleaner = cleaner,
	}
	cleaner:Connect(prompt.Triggered, function(player: Player)
		if location[player] and location[player].Interior == interior then
			leave(player, true)
		end
	end)
	renderFurniture(interior)
	return interior
end

local function enter(player: Player, owner: Player, apartment: Apartment)
	if location[player] then
		return
	end
	if WantedService.GetStars(player) > 0 then
		notify(player, "Warning", "Lose the cops before heading home")
		return
	end
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	local root = rootOf(player)
	if not character or not humanoid or not root or humanoid.Health <= 0 then
		return
	end
	local interior = interiors[owner]
	if interior and interior.Apartment ~= apartment then
		notify(player, "Warning", "They're at home in another apartment")
		return
	end
	if not interior then
		interior = buildInterior(owner, apartment)
		interiors[owner] = interior
	end
	local active = interior :: Interior
	humanoid.Sit = false
	location[player] = { Interior = active, Return = root.CFrame + root.CFrame.LookVector * -6 }
	active.Occupants[player] = true
	character:PivotTo(CFrame.new(active.Origin + Vector3.new(0, 3.5, apartment.Size.Z / 2 - 8)))
	sendStatus(player)
	if owner ~= player then
		notify(owner, "Info", `{player.DisplayName} is visiting`)
	end
end

local function owns(player: Player, apartmentId: string): boolean
	local data = DataService.Get(player)
	return data ~= nil and data.Properties[apartmentId] == true
end

local function onHome(player: Player, request: Net.HomeRequest)
	local op = request.Op
	local apartment = Housing.Apartments[request.Apartment]
	if op == "Exit" then
		leave(player, true)
		return
	elseif op == "ToggleOpen" then
		DataService.Update(player, function(data)
			data.HomeOpen = not data.HomeOpen
		end)
		local interior = interiors[player]
		if interior then
			broadcast(interior)
		else
			sendStatus(player)
		end
		return
	end
	if not apartment then
		return
	end
	if op == "Buy" then
		if owns(player, apartment.Id) then
			return
		end
		if not nearEntrance(player, apartment.Id) then
			notify(player, "Warning", "Buy it at the building's entrance")
			return
		end
		if not EconomyService.Spend(player, "Cash", apartment.Price, `Apartment:{apartment.Id}`) then
			notify(player, "Warning", "Not enough cash")
			return
		end
		DataService.Update(player, function(data)
			data.Properties[apartment.Id] = true
			if data.HomeProperty == "" then
				data.HomeProperty = apartment.Id
			end
		end)
		notify(player, "Success", `Welcome home — {apartment.DisplayName} is yours`)
		log:Info(`{player.Name} bought {apartment.Id}`)
	elseif op == "SetHome" then
		if owns(player, apartment.Id) then
			DataService.Update(player, function(data)
				data.HomeProperty = apartment.Id
			end)
			notify(player, "Success", `{apartment.DisplayName} set as home`)
		end
	elseif op == "Enter" then
		if owns(player, apartment.Id) and nearEntrance(player, apartment.Id) then
			enter(player, player, apartment)
		end
	elseif op == "ListDoors" then
		local doors: { Net.DoorEntry } = {}
		for _, other in Players:GetPlayers() do
			if other ~= player and owns(other, apartment.Id) and canVisit(player, other) and #doors < 32 then
				table.insert(doors, { UserId = other.UserId, Name = string.sub(other.DisplayName, 1, 32), Apartment = apartment.Id })
			end
		end
		sendStatus(player, doors)
	elseif op == "Visit" then
		local owner = Players:GetPlayerByUserId(request.Target)
		if owner and owns(owner, apartment.Id) and canVisit(player, owner) and nearEntrance(player, apartment.Id) then
			enter(player, owner, apartment)
		end
	end
end

local function onFurniture(player: Player, request: Net.FurnitureRequest)
	local here = location[player]
	if not here or here.Interior.Owner ~= player then
		notify(player, "Warning", "Decorate from inside your own apartment")
		return
	end
	local interior = here.Interior
	local apartment = interior.Apartment
	local data = DataService.Get(player)
	if not data then
		return
	end
	local list = data.Furniture[apartment.Id] or {}
	if request.Op == "Remove" then
		local item = list[request.Index]
		if not item then
			return
		end
		local definition = Housing.Furniture[item.Item]
		DataService.Update(player, function(profile)
			table.remove(profile.Furniture[apartment.Id], request.Index)
		end)
		if definition then
			EconomyService.Add(player, "Cash", math.floor(definition.Price * Housing.RemoveRefund), "FurnitureRefund")
		end
	else
		local definition = Housing.Furniture[request.Item]
		if not definition then
			return
		end
		if #list >= apartment.Slots then
			notify(player, "Warning", `This place holds {apartment.Slots} pieces`)
			return
		end
		local reach = math.max(definition.Size.X, definition.Size.Z) / 2
		local x, z = request.X, request.Z
		if x ~= x or z ~= z or math.abs(x) > apartment.Size.X / 2 - reach or math.abs(z) > apartment.Size.Z / 2 - reach then
			notify(player, "Warning", "That doesn't fit there")
			return
		end
		if not EconomyService.Spend(player, "Cash", definition.Price, `Furniture:{definition.Id}`) then
			notify(player, "Warning", "Not enough cash")
			return
		end
		local yaw = math.floor((request.Yaw % 360) / 15 + 0.5) * 15
		DataService.Update(player, function(profile)
			local placed = profile.Furniture[apartment.Id] or {}
			table.insert(placed, { Item = definition.Id, X = math.floor(x * 2 + 0.5) / 2, Z = math.floor(z * 2 + 0.5) / 2, Yaw = yaw })
			profile.Furniture[apartment.Id] = placed
		end)
	end
	renderFurniture(interior)
	broadcast(interior)
end

function HousingService.IsInside(player: Player): boolean
	return location[player] ~= nil
end

function HousingService:Init()
	folder = Instance.new("Folder")
	folder.Name = "HC_Interiors"
	folder.Parent = workspace
end

function HousingService:Start()
	Net.HomeAction.On(function(player, request)
		if limiter:Allow(player) then
			onHome(player, request)
		end
	end)
	Net.FurnitureAction.On(function(player, request)
		if limiter:Allow(player) then
			onFurniture(player, request)
		end
	end)
	-- Street entrances open the Property menu.
	local function hookEntrance(instance: Instance)
		if not instance:IsA("BasePart") then
			return
		end
		local apartmentId = instance:GetAttribute("ApartmentId")
		local apartment = if type(apartmentId) == "string" then Housing.Apartments[apartmentId] else nil
		if not apartment then
			return
		end
		local prompt = Instance.new("ProximityPrompt")
		prompt.ActionText = "Apartments"
		prompt.ObjectText = apartment.DisplayName
		prompt.HoldDuration = 0
		prompt.MaxActivationDistance = Housing.EnterRange
		prompt.RequiresLineOfSight = false
		prompt.Parent = instance
		prompt.Triggered:Connect(function(player: Player)
			Net.OpenMenu.Fire(player, { Kind = "Property", Context = apartment.Id })
		end)
	end
	for _, entrance in CollectionService:GetTagged(Tags.ApartmentEntrance) do
		hookEntrance(entrance)
	end
	CollectionService:GetInstanceAddedSignal(Tags.ApartmentEntrance):Connect(hookEntrance)

	PlayerSessionService.ClientReady:Connect(function(session)
		local player = session.Player
		sendStatus(player)
		session.Cleaner:Connect(player.CharacterAdded, function()
			-- Respawning (death, team change) puts you back on the street.
			leave(player, false)
		end)
	end)
	PlayerSessionService.SessionEnding:Connect(function(session)
		local player = session.Player
		leave(player, false)
		local interior = interiors[player]
		if interior then
			for occupant in table.clone(interior.Occupants) do
				notify(occupant, "Info", "The owner left — back to the street")
				leave(occupant, true)
			end
		end
	end)
	log:Info("ready")
end

return HousingService
