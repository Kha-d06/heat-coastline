--!strict
--[[
	StudioBootstrap: generates the greybox world, Lighting presets and the UI hierarchy
	in edit mode. It is idempotent, so you can re-run it after changing config or this file.

	It owns only what it creates:
	  • Workspace.HC_World      (destroyed and rebuilt on every run)
	  • Lighting.HC_*           (effects + HC_Presets folder; overwritten)
	  • StarterGui HUD/Overlay/Menu/Minigame/Phone (replaced via Builder.BuildAll)
	  • Teams Criminals/Police  (created if missing)
	  • Terrain water           (FillBlock, which is idempotent)
	Anything else in the place is left alone.

	Run from the Studio command bar (with Rojo synced):
		require(game.ServerStorage.StudioBootstrap).Run()
	Or pieces of it:
		local B = require(game.ServerStorage.StudioBootstrap)
		B.BuildWorld()  B.SetupLighting("NightNeon")  B.BuildUI()  B.ApplyPlaceSettings()

	Map overview (1 stud ≈ 0.28 m). Sea level Y = 0, ground top Y = 2:
	  Port Solara   X -700..700,   Z -700..700   (Downtown NW, Palm Heights suburbs E, Beachfront S)
	  Coastal Hwy   X  700..2500 along Z = 0; Solara–Bay Bridge (toll) over the inlet X 1450..1750
	  Wetlands      south of the highway (Saltmarsh Causeway bridge, fence shack)
	  Bayview       X 2500..3500,  Z -500..500   (Old Town W, Docks E, harbor + cargo ship)
]]

local CollectionService = game:GetService("CollectionService")
local Lighting = game:GetService("Lighting")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local StarterGui = game:GetService("StarterGui")
local Teams = game:GetService("Teams")

local Builder = require(ReplicatedStorage.Shared.UI.Builder)
local CityKit = require(script.CityKit)
local Housing = require(ReplicatedStorage.Shared.Config.Housing)
local LightingConfig = require(ReplicatedStorage.Shared.Config.Lighting)
local Tags = require(ReplicatedStorage.Shared.Config.Tags)

type Attrs = { [string]: any }
type NodeSpec = { Id: number, Position: Vector3, Class: string, Links: { number } }

local ROOT_NAME = "HC_World"

local rgb = Color3.fromRGB
local Palette = {
	Asphalt = rgb(34, 35, 42),
	Highway = rgb(28, 29, 35),
	Concrete = rgb(118, 120, 128),
	Pavement = rgb(92, 94, 102),
	Sand = rgb(214, 196, 150),
	Grass = rgb(66, 104, 58),
	Mud = rgb(82, 72, 52),
	Wall = rgb(58, 60, 70),
	WallLight = rgb(150, 150, 160),
	Glass = rgb(120, 180, 220),
	NeonPink = rgb(255, 60, 200),
	NeonCyan = rgb(0, 220, 255),
	NeonAmber = rgb(255, 170, 40),
	Laser = rgb(255, 30, 40),
	Steel = rgb(70, 74, 82),
	Gold = rgb(240, 200, 90),
	Police = rgb(40, 90, 255),
	Container = { rgb(180, 60, 40), rgb(40, 110, 160), rgb(60, 140, 80), rgb(200, 150, 40) },
}

local root: Instance = workspace

local Bootstrap = {}

-- ── Instance helpers ────────────────────────────────────────────────────

local function setAttributes(instance: Instance, attributes: Attrs?)
	if attributes then
		for key, value in attributes do
			instance:SetAttribute(key, value)
		end
	end
end

local function tag(instance: Instance, tagName: string, attributes: Attrs?): Instance
	CollectionService:AddTag(instance, tagName)
	setAttributes(instance, attributes)
	return instance
end

local function folder(parent: Instance, name: string): Folder
	local existing = parent:FindFirstChild(name)
	if existing and existing:IsA("Folder") then
		return existing
	end
	local created = Instance.new("Folder")
	created.Name = name
	created.Parent = parent
	return created
end

local function model(parent: Instance, name: string): Model
	local created = Instance.new("Model")
	created.Name = name
	created.Parent = parent
	return created
end

local function block(parent: Instance, name: string, size: Vector3, cframe: CFrame, color: Color3, material: Enum.Material?): Part
	local part = Instance.new("Part")
	part.Name = name
	part.Anchored = true
	part.Size = size
	part.CFrame = cframe
	part.Color = color
	part.Material = material or Enum.Material.SmoothPlastic
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	part.Parent = parent
	return part
end

-- Invisible, non-colliding volume/marker.
local function marker(parent: Instance, name: string, size: Vector3, cframe: CFrame, tagName: string?, attributes: Attrs?): Part
	local part = block(parent, name, size, cframe, Palette.NeonCyan, Enum.Material.ForceField)
	part.Transparency = 1
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	if tagName then
		tag(part, tagName, attributes)
	else
		setAttributes(part, attributes)
	end
	return part
end

local function neon(parent: Instance, name: string, size: Vector3, cframe: CFrame, color: Color3): Part
	local part = block(parent, name, size, cframe, color, Enum.Material.Neon)
	part.CanCollide = false
	part.CastShadow = false
	return part
end

local function light(part: BasePart, color: Color3, range: number, brightness: number)
	local point = Instance.new("PointLight")
	point.Color = color
	point.Range = range
	point.Brightness = brightness
	point.Shadows = false
	point.Parent = part
end

-- A slab from `a` to `b` (top surface passes through both points).
local function segment(parent: Instance, name: string, a: Vector3, b: Vector3, width: number, thickness: number, color: Color3, material: Enum.Material): Part
	local delta = b - a
	local length = delta.Magnitude
	local mid = (a + b) / 2
	local cframe = CFrame.lookAt(mid, b) * CFrame.new(0, -thickness / 2, 0)
	return block(parent, name, Vector3.new(width, thickness, length), cframe, color, material)
end

-- Room shell: floor, roof (optional) and four walls with a doorway on one side.
local function room(
	parent: Instance,
	name: string,
	center: Vector3, -- floor centre (floor top = center.Y)
	size: Vector3,
	door: "North" | "South" | "East" | "West",
	doorWidth: number,
	color: Color3,
	roof: boolean
): Model
	local shell = model(parent, name)
	local w, h, d = size.X, size.Y, size.Z
	local t = 1.5
	block(shell, "Floor", Vector3.new(w, 1, d), CFrame.new(center - Vector3.new(0, 0.5, 0)), Palette.Pavement, Enum.Material.Concrete)
	if roof then
		block(shell, "Roof", Vector3.new(w + 2, 1.5, d + 2), CFrame.new(center + Vector3.new(0, h + 0.75, 0)), color, Enum.Material.Concrete)
	end
	local function wall(sideName: string, wallCenter: Vector3, length: number, alongX: boolean, hasDoor: boolean)
		local sizeFor = function(len: number): Vector3
			return if alongX then Vector3.new(len, h, t) else Vector3.new(t, h, len)
		end
		if not hasDoor then
			block(shell, sideName, sizeFor(length), CFrame.new(wallCenter + Vector3.new(0, h / 2, 0)), color, Enum.Material.Concrete)
			return
		end
		local piece = (length - doorWidth) / 2
		local offset = (doorWidth + piece) / 2
		local axis = if alongX then Vector3.new(1, 0, 0) else Vector3.new(0, 0, 1)
		block(shell, sideName .. "A", sizeFor(piece), CFrame.new(wallCenter - axis * offset + Vector3.new(0, h / 2, 0)), color, Enum.Material.Concrete)
		block(shell, sideName .. "B", sizeFor(piece), CFrame.new(wallCenter + axis * offset + Vector3.new(0, h / 2, 0)), color, Enum.Material.Concrete)
		block(shell, sideName .. "Lintel", sizeFor(doorWidth) * Vector3.new(1, 0, 1) + Vector3.new(0, h * 0.3, 0), CFrame.new(wallCenter + Vector3.new(0, h * 0.85, 0)), color, Enum.Material.Concrete)
	end
	wall("NorthWall", center + Vector3.new(0, 0, -d / 2), w, true, door == "North")
	wall("SouthWall", center + Vector3.new(0, 0, d / 2), w, true, door == "South")
	wall("WestWall", center + Vector3.new(-w / 2, 0, 0), d, false, door == "West")
	wall("EastWall", center + Vector3.new(w / 2, 0, 0), d, false, door == "East")
	return shell
end

local function sign(parent: Instance, text: string, cframe: CFrame, width: number, color: Color3)
	local board = neon(parent, "Sign", Vector3.new(width, 5, 0.6), cframe, color)
	board.Transparency = 0.2
	for _, face in { Enum.NormalId.Front, Enum.NormalId.Back } do
		local gui = Instance.new("SurfaceGui")
		gui.Face = face
		gui.LightInfluence = 0
		gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
		gui.PixelsPerStud = 20
		gui.Parent = board
		local label = Instance.new("TextLabel")
		label.Size = UDim2.fromScale(1, 1)
		label.BackgroundTransparency = 1
		label.Text = text
		label.TextScaled = true
		label.Font = Enum.Font.GothamBlack
		label.TextColor3 = Color3.new(1, 1, 1)
		label.Parent = gui
	end
end

local function camera(parent: Instance, position: Vector3, lookAt: Vector3): Part
	local head = block(parent, "SecurityCamera", Vector3.new(1.4, 1.2, 2.2), CFrame.lookAt(position, lookAt), rgb(30, 30, 34), Enum.Material.Metal)
	head.CanCollide = false
	tag(head, Tags.SecurityCamera, { Damageable = true })
	local lens = neon(parent, "CameraLens", Vector3.new(0.5, 0.5, 0.2), head.CFrame * CFrame.new(0, 0, -1.15), Palette.Laser)
	lens.Parent = head
	return head
end

local function witness(parent: Instance, name: string, position: Vector3)
	local npc = model(parent, name)
	local torso = block(npc, "Torso", Vector3.new(2, 3, 1), CFrame.new(position + Vector3.new(0, 3.5, 0)), rgb(90, 110, 140), Enum.Material.Fabric)
	block(npc, "Legs", Vector3.new(2, 2, 1), CFrame.new(position + Vector3.new(0, 1, 0)), rgb(40, 40, 60), Enum.Material.Fabric)
	block(npc, "Head", Vector3.new(1.2, 1.2, 1.2), CFrame.new(position + Vector3.new(0, 5.6, 0)), rgb(205, 170, 140), Enum.Material.SmoothPlastic)
	npc.PrimaryPart = torso
	tag(npc, Tags.Witness)
end

local function servicePoint(parent: Instance, name: string, tagName: string, position: Vector3, color: Color3, attributes: Attrs?): Part
	local pad = block(parent, name, Vector3.new(8, 0.4, 8), CFrame.new(position + Vector3.new(0, 0.2, 0)), color, Enum.Material.Neon)
	pad.CanCollide = false
	pad.Transparency = 0.35
	pad.CastShadow = false
	tag(pad, tagName, attributes)
	return pad
end

local function spawnLocation(parent: Instance, name: string, position: Vector3, teamColor: BrickColor)
	local spawn = Instance.new("SpawnLocation")
	spawn.Name = name
	spawn.Anchored = true
	spawn.Size = Vector3.new(12, 1, 12)
	spawn.CFrame = CFrame.new(position + Vector3.new(0, 0.5, 0))
	spawn.Neutral = false
	spawn.TeamColor = teamColor
	spawn.AllowTeamChangeOnTouch = false
	spawn.Duration = 0 -- CombatService handles spawn protection (ProtectedUntil)
	spawn.Material = Enum.Material.Neon
	spawn.Color = teamColor.Color
	spawn.Transparency = 0.4
	spawn.Parent = parent
	tag(spawn, Tags.SpawnPoint, { Team = if teamColor == BrickColor.new("Bright blue") then "Police" else "Criminal" })
	marker(parent, name .. "SafeZone", Vector3.new(40, 20, 40), CFrame.new(position + Vector3.new(0, 10, 0)), Tags.SafeZone)
end

local function tower(parent: Instance, name: string, position: Vector3, size: Vector3, trim: Color3)
	local body = block(parent, name, size, CFrame.new(position + Vector3.new(0, size.Y / 2, 0)), Palette.Wall, Enum.Material.Glass)
	body.Transparency = 0.15
	body.Reflectance = 0.1
	for index = 1, math.floor(size.Y / 40) do
		neon(parent, name .. "Trim", Vector3.new(size.X + 0.4, 0.5, size.Z + 0.4), CFrame.new(position + Vector3.new(0, index * 40, 0)), trim)
	end
end

local function house(parent: Instance, name: string, position: Vector3)
	block(parent, name, Vector3.new(30, 14, 26), CFrame.new(position + Vector3.new(0, 7, 0)), Palette.WallLight, Enum.Material.Plaster)
	local roofPart = Instance.new("WedgePart")
	roofPart.Name = name .. "Roof"
	roofPart.Anchored = true
	roofPart.Size = Vector3.new(30, 6, 13)
	roofPart.CFrame = CFrame.new(position + Vector3.new(0, 17, -6.5))
	roofPart.Color = rgb(120, 60, 50)
	roofPart.Material = Enum.Material.Slate
	roofPart.Parent = parent
	local back = roofPart:Clone()
	back.CFrame = CFrame.new(position + Vector3.new(0, 17, 6.5)) * CFrame.Angles(0, math.pi, 0)
	back.Parent = parent
end

-- ── World: ground, sea, road graph ──────────────────────────────────────

local nodes: { NodeSpec } = {}
local roadLinks: { { A: number, B: number, Class: string } } = {}

local ROAD_WIDTH: { [string]: number } = {
	Highway = 60,
	Bridge = 60,
	Arterial = 40,
	Street = 28,
	Alley = 16,
	Dirt = 20,
	Tunnel = 40,
}

local function addNode(position: Vector3, class: string): number
	local id = #nodes + 1
	local spec: NodeSpec = { Id = id, Position = position, Class = class, Links = {} }
	table.insert(nodes, spec)
	return id
end

local function addLink(a: number, b: number, class: string)
	table.insert(nodes[a].Links, b)
	table.insert(nodes[b].Links, a)
	table.insert(roadLinks, { A = a, B = b, Class = class })
end

local function buildGround(world: Instance)
	local ground = folder(world, "Ground")
	block(ground, "SolaraGround", Vector3.new(1400, 10, 1400), CFrame.new(0, -3, 0), Palette.Concrete, Enum.Material.Concrete)
	block(ground, "SolaraBeach", Vector3.new(1400, 6, 140), CFrame.new(0, -2, 770), Palette.Sand, Enum.Material.Sand)
	block(ground, "HighwayWest", Vector3.new(750, 10, 1150), CFrame.new(1075, -3, -325), Palette.Grass, Enum.Material.Grass)
	block(ground, "HighwayEast", Vector3.new(750, 10, 1150), CFrame.new(2125, -3, -325), Palette.Grass, Enum.Material.Grass)
	block(ground, "WetlandsNorth", Vector3.new(750, 10, 130), CFrame.new(1075, -4, 315), Palette.Mud, Enum.Material.Mud)
	block(ground, "WetlandsSouth", Vector3.new(750, 10, 610), CFrame.new(1075, -4, 745), Palette.Mud, Enum.Material.Mud)
	block(ground, "BayviewGround", Vector3.new(1000, 10, 1000), CFrame.new(3000, -3, 0), Palette.Concrete, Enum.Material.Concrete)
	block(ground, "BayviewQuay", Vector3.new(200, 10, 1000), CFrame.new(3400, -3, 0), Palette.Pavement, Enum.Material.Concrete)

	-- Sea (terrain water; FillBlock is idempotent). Surface at Water.SeaLevel = 0.
	local terrain = workspace.Terrain
	terrain:FillBlock(CFrame.new(1600, -20, 1550), Vector3.new(6400, 40, 1500), Enum.Material.Water) -- southern sea
	terrain:FillBlock(CFrame.new(1600, -20, 0), Vector3.new(300, 40, 2600), Enum.Material.Water) -- inlet under the bridge
	terrain:FillBlock(CFrame.new(3700, -20, 0), Vector3.new(400, 40, 1600), Enum.Material.Water) -- Bayview harbor
	terrain:FillBlock(CFrame.new(1075, -3, 410), Vector3.new(750, 6, 60), Enum.Material.Water) -- saltmarsh creek
end

local function buildRoadGraph()
	table.clear(nodes)
	table.clear(roadLinks)
	local surface = 2.2

	-- Port Solara grid.
	local solaraXs = { -500, -250, 0, 250, 500 }
	local solaraZs = { -500, -250, 0, 250, 500 }
	local solara: { [number]: { [number]: number } } = {}
	for i, x in solaraXs do
		solara[i] = {}
		for j, z in solaraZs do
			local arterial = x == 0 or z == 0 or z == 500
			solara[i][j] = addNode(Vector3.new(x, surface, z), if arterial then "Arterial" else "Street")
		end
	end
	for i = 1, #solaraXs do
		for j = 1, #solaraZs do
			if i < #solaraXs then
				local z = solaraZs[j]
				addLink(solara[i][j], solara[i + 1][j], if z == 0 or z == 500 then "Arterial" else "Street")
			end
			if j < #solaraZs then
				addLink(solara[i][j], solara[i][j + 1], if solaraXs[i] == 0 then "Arterial" else "Street")
			end
		end
	end

	-- Coastal Highway + Solara–Bay Bridge.
	local highway = {
		{ Vector3.new(650, surface, 0), "Highway" },
		{ Vector3.new(850, surface, 0), "Highway" },
		{ Vector3.new(1050, surface, 0), "Highway" },
		{ Vector3.new(1250, surface, 0), "Highway" },
		{ Vector3.new(1400, 20, 0), "Bridge" },
		{ Vector3.new(1600, 24, 0), "Bridge" },
		{ Vector3.new(1800, 20, 0), "Bridge" },
		{ Vector3.new(1950, surface, 0), "Highway" },
		{ Vector3.new(2150, surface, 0), "Highway" },
		{ Vector3.new(2350, surface, 0), "Highway" },
	}
	local previous = solara[5][3] -- (500, 0)
	local highwayIds: { number } = {}
	for _, entry in highway do
		local id = addNode(entry[1] :: Vector3, entry[2] :: string)
		local class = if (entry[2] :: string) == "Bridge" or nodes[previous].Class == "Bridge" then "Bridge" else "Highway"
		addLink(previous, id, class)
		table.insert(highwayIds, id)
		previous = id
	end

	-- Bayview grid.
	local bayXs = { 2550, 2800, 3050, 3300 }
	local bayZs = { -250, 0, 250 }
	local bay: { [number]: { [number]: number } } = {}
	for i, x in bayXs do
		bay[i] = {}
		for j, z in bayZs do
			bay[i][j] = addNode(Vector3.new(x, surface, z), if z == 0 then "Arterial" else "Street")
		end
	end
	for i = 1, #bayXs do
		for j = 1, #bayZs do
			if i < #bayXs then
				addLink(bay[i][j], bay[i + 1][j], if bayZs[j] == 0 then "Arterial" else "Street")
			end
			if j < #bayZs then
				addLink(bay[i][j], bay[i][j + 1], "Street")
			end
		end
	end
	addLink(previous, bay[1][2], "Highway")

	-- Wetlands: dirt road + Saltmarsh Causeway (low bridge over the creek).
	local wetlandsA = addNode(Vector3.new(1050, surface, 260), "Dirt")
	local causeway = addNode(Vector3.new(1050, 6, 410), "Bridge")
	local wetlandsB = addNode(Vector3.new(1050, 1.2, 560), "Dirt")
	local shack = addNode(Vector3.new(900, 1.2, 800), "Dirt")
	addLink(highwayIds[3], wetlandsA, "Dirt")
	addLink(wetlandsA, causeway, "Bridge")
	addLink(causeway, wetlandsB, "Bridge")
	addLink(wetlandsB, shack, "Dirt")
end

local function buildRoads(world: Instance)
	local roads = folder(world, "Roads")
	local graph = folder(world, "RoadGraph")
	for _, link in roadLinks do
		local a, b = nodes[link.A], nodes[link.B]
		local width = ROAD_WIDTH[link.Class] or 28
		local color = if link.Class == "Highway" or link.Class == "Bridge"
			then Palette.Highway
			elseif link.Class == "Dirt" then Palette.Mud
			else Palette.Asphalt
		local material = if link.Class == "Dirt" then Enum.Material.Ground else Enum.Material.Asphalt
		-- Extend each slab by half a width so intersections overlap cleanly.
		local direction = (b.Position - a.Position).Unit
		local extend = direction * (width / 2)
		local lift = if link.Class == "Arterial" then 0.05 elseif link.Class == "Street" then 0 else 0.02
		local slab = segment(roads, `{link.Class}_{link.A}_{link.B}`, a.Position - extend + Vector3.new(0, lift, 0), b.Position + extend + Vector3.new(0, lift, 0), width, 1.2, color, material)
		if link.Class == "Highway" or link.Class == "Bridge" then
			-- Lane markings (4 lanes) + centre divider.
			for _, offset in { -15, 15 } do
				local mark = slab:Clone()
				mark.Name = "LaneMark"
				mark.Size = Vector3.new(0.5, 0.1, slab.Size.Z)
				mark.CFrame = slab.CFrame * CFrame.new(offset, 0.62, 0)
				mark.Color = Color3.new(0.9, 0.9, 0.9)
				mark.Material = Enum.Material.SmoothPlastic
				mark.CanCollide = false
				mark.Parent = roads
			end
			local divider = slab:Clone()
			divider.Name = "Divider"
			divider.Size = Vector3.new(1.5, 1.5, slab.Size.Z)
			divider.CFrame = slab.CFrame * CFrame.new(0, 1.35, 0)
			divider.Color = Palette.Concrete
			divider.Material = Enum.Material.Concrete
			divider.Parent = roads
		end
		-- Bridges: railings + pillars down into the water.
		local elevated = math.max(a.Position.Y, b.Position.Y) > 5
		if elevated then
			for _, side in { -1, 1 } do
				local rail = slab:Clone()
				rail.Name = "Railing"
				rail.Size = Vector3.new(1, 3, slab.Size.Z)
				rail.CFrame = slab.CFrame * CFrame.new(side * (width / 2 - 0.5), 2, 0)
				rail.Color = Palette.Steel
				rail.Material = Enum.Material.Metal
				rail.Parent = roads
			end
			local length = (b.Position - a.Position).Magnitude
			for step = 0, math.floor(length / 80) do
				local point = a.Position:Lerp(b.Position, math.clamp(step * 80 / length, 0, 1))
				if point.Y > 5 then
					local height = point.Y + 40
					block(roads, "Pillar", Vector3.new(8, height, 8), CFrame.new(point.X, point.Y - 1.2 - height / 2, point.Z), Palette.Concrete, Enum.Material.Concrete)
				end
			end
		end
	end
	for _, node in nodes do
		local linkIds: { string } = {}
		for _, id in node.Links do
			table.insert(linkIds, tostring(id))
		end
		marker(graph, `Node{node.Id}`, Vector3.new(4, 4, 4), CFrame.new(node.Position + Vector3.new(0, 2, 0)), Tags.RoadNode, {
			NodeId = node.Id,
			Links = table.concat(linkIds, ","),
			RoadClass = node.Class,
		})
	end

	-- Parked cars along some streets (carjack/hotwire targets).
	local parked = folder(world, "ParkedCars")
	local count = 0
	for index, link in roadLinks do
		if link.Class == "Street" and index % 3 == 0 and count < 14 then
			local a, b = nodes[link.A].Position, nodes[link.B].Position
			local direction = (b - a).Unit
			local side = direction:Cross(Vector3.yAxis).Unit
			local spot = (a + b) / 2 + side * 10 + Vector3.new(0, 0.5, 0)
			count += 1
			marker(parked, `Parked{count}`, Vector3.new(6, 1, 12), CFrame.lookAt(spot, spot + direction), Tags.ParkedVehicleSpawn)
		end
	end
end

local function buildRegions(world: Instance)
	local regions = folder(world, "Regions")
	local function volume(name: string, regionId: string, districtId: string?, center: Vector3, size: Vector3)
		marker(regions, name, size, CFrame.new(center), Tags.RegionVolume, { RegionId = regionId, DistrictId = districtId })
	end
	-- Largest first; RegionService picks the smallest containing volume.
	volume("Outskirts", "Outskirts", nil, Vector3.new(1600, 150, 0), Vector3.new(8000, 900, 5000))
	volume("CoastalHighway", "Outskirts", "CoastalHighway", Vector3.new(1600, 150, -100), Vector3.new(1800, 900, 600))
	volume("Wetlands", "Outskirts", "Wetlands", Vector3.new(1075, 150, 650), Vector3.new(800, 900, 800))
	volume("PortSolara", "PortSolara", nil, Vector3.new(0, 150, 50), Vector3.new(1400, 900, 1500))
	volume("Downtown", "PortSolara", "Downtown", Vector3.new(-200, 150, -200), Vector3.new(1000, 900, 1000))
	volume("Suburbs", "PortSolara", "Suburbs", Vector3.new(500, 150, 0), Vector3.new(400, 900, 1400))
	volume("Beachfront", "PortSolara", "Beachfront", Vector3.new(-200, 150, 550), Vector3.new(1000, 900, 500))
	volume("Bayview", "Bayview", nil, Vector3.new(3050, 150, 0), Vector3.new(1100, 900, 1200))
	volume("OldTown", "Bayview", "OldTown", Vector3.new(2750, 150, 0), Vector3.new(500, 900, 1000))
	volume("Docks", "Bayview", "Docks", Vector3.new(3300, 150, 0), Vector3.new(600, 900, 1200))
end

-- ── Highway features ────────────────────────────────────────────────────

local function buildHighwayFeatures(world: Instance)
	local features = folder(world, "HighwayFeatures")
	-- Speed traps: camera head on a pole at the roadside (SpeedTrapRadius = 45).
	local function speedTrap(name: string, position: Vector3, ruleId: string)
		block(features, name .. "Pole", Vector3.new(1, 12, 1), CFrame.new(position.X, 6 + 2, position.Z), Palette.Steel, Enum.Material.Metal)
		local head = block(features, name, Vector3.new(2, 2, 3), CFrame.new(position.X, 15, position.Z), rgb(240, 200, 40), Enum.Material.Metal)
		tag(head, Tags.SpeedTrap, { RuleId = ruleId })
	end
	speedTrap("SpeedTrapHwyWest", Vector3.new(950, 0, -36), "HighwayStandard")
	speedTrap("SpeedTrapHwyEast", Vector3.new(2250, 0, 36), "HighwayStandard")
	speedTrap("SpeedTrapDowntown", Vector3.new(-125, 0, 26), "CityArterial")
	speedTrap("SpeedTrapBayview", Vector3.new(2925, 0, -26), "CityArterial")

	-- Toll plaza before the Solara–Bay Bridge (eastbound and westbound share one zone).
	local tollZone = marker(features, "TollZone", Vector3.new(14, 16, 64), CFrame.new(1180, 10, 0), Tags.TollGate, { RuleId = "SolaraBayBridge" })
	tollZone.CanTouch = false
	block(features, "TollGantry", Vector3.new(4, 2, 70), CFrame.new(1180, 18, 0), Palette.Steel, Enum.Material.Metal)
	for _, z in { -36, 36 } do
		block(features, "TollPost", Vector3.new(3, 16, 3), CFrame.new(1180, 10, z), Palette.Steel, Enum.Material.Metal)
	end
	block(features, "TollBooth", Vector3.new(8, 10, 6), CFrame.new(1180, 7, 0), Palette.WallLight, Enum.Material.Plaster)
	sign(features, "SOLARA–BAY BRIDGE · TOLL $50", CFrame.new(1180, 22, 0) * CFrame.Angles(0, math.pi / 2, 0), 40, Palette.NeonAmber)

	-- Street lights along Solara arterials and the highway.
	local lights = folder(world, "StreetLights")
	local function lamp(position: Vector3)
		block(lights, "LampPost", Vector3.new(0.8, 16, 0.8), CFrame.new(position + Vector3.new(0, 8, 0)), Palette.Steel, Enum.Material.Metal)
		local bulb = neon(lights, "Bulb", Vector3.new(2, 0.6, 2), CFrame.new(position + Vector3.new(0, 16.3, 0)), rgb(255, 214, 160))
		light(bulb, rgb(255, 200, 150), 45, 1.4)
	end
	for x = -500, 500, 125 do
		lamp(Vector3.new(x, 2, if x % 250 == 0 then 23 else -23))
	end
	for z = -500, 500, 125 do
		lamp(Vector3.new(if z % 250 == 0 then 23 else -23, 2, z))
	end
	for x = 700, 2300, 200 do
		if x < 1300 or x > 1900 then
			lamp(Vector3.new(x, 2, 34))
		end
	end
end

-- ── Points of interest ──────────────────────────────────────────────────

local function setHeistModel(site: Model, heistId: string, displayName: string)
	site:SetAttribute("HeistId", heistId)
	site:SetAttribute("DisplayName", displayName)
	site.ModelStreamingMode = Enum.ModelStreamingMode.Atomic
	tag(site, Tags.RobberyTarget)
end

local function laser(parent: Instance, name: string, size: Vector3, cframe: CFrame): Part
	local beam = neon(parent, name, size, cframe, Palette.Laser)
	beam.Transparency = 0.3
	beam.CanTouch = true
	tag(beam, Tags.LaserGrid)
	return beam
end

local function buildGasStation(parent: Instance, name: string, center: Vector3, heist: boolean)
	local station = model(parent, name)
	room(station, "Shop", center + Vector3.new(-30, 0, 0), Vector3.new(50, 16, 40), "East", 10, Palette.WallLight, true)
	block(station, "Canopy", Vector3.new(60, 2, 50), CFrame.new(center + Vector3.new(35, 18, 0)), Palette.WallLight, Enum.Material.Metal)
	neon(station, "CanopyTrim", Vector3.new(60.5, 0.6, 50.5), CFrame.new(center + Vector3.new(35, 17, 0)), Palette.NeonCyan)
	for index, z in { -12, 12 } do
		block(station, "PumpBody", Vector3.new(3, 6, 2), CFrame.new(center + Vector3.new(35, 3, z)), rgb(200, 40, 50), Enum.Material.Metal)
		servicePoint(station, `FuelPump{index}`, Tags.FuelPump, center + Vector3.new(35, 0, z + 6), Palette.NeonAmber)
	end
	sign(station, if heist then "SUNDROP FUEL" else "COASTLINE GAS", CFrame.new(center + Vector3.new(-30, 22, 0)) * CFrame.Angles(0, math.pi / 2, 0), 30, Palette.NeonCyan)
	if heist then
		block(station, "Counter", Vector3.new(4, 4, 18), CFrame.new(center + Vector3.new(-40, 2, 0)), Palette.Wall, Enum.Material.Wood)
		for index, z in { -5, 5 } do
			local register = block(station, `Register{index}`, Vector3.new(2, 1.2, 2), CFrame.new(center + Vector3.new(-40, 4.6, z)), rgb(40, 40, 46), Enum.Material.Metal)
			tag(register, Tags.LootPile, { Value = 600, HoldSeconds = 3 })
		end
		camera(station, center + Vector3.new(-12, 14, -16), center + Vector3.new(-40, 2, 0))
		setHeistModel(station, "GasStation", "Sundrop Fuel")
	end
end

-- Street ATM: hack the screen (Timing), then pull the cassette. `yaw` faces the road.
local function buildAtm(parent: Instance, name: string, position: Vector3, yaw: number)
	local atm = model(parent, name)
	local base = CFrame.new(position) * CFrame.Angles(0, yaw, 0)
	block(atm, "Housing", Vector3.new(4, 7, 3), base * CFrame.new(0, 3.5, 0), rgb(46, 50, 60), Enum.Material.Metal)
	neon(atm, "Header", Vector3.new(4.2, 0.8, 3.2), base * CFrame.new(0, 7.4, 0), Palette.NeonCyan)
	local screen = block(atm, "Screen", Vector3.new(2.4, 1.6, 0.3), base * CFrame.new(0, 4.6, -1.6), rgb(20, 80, 120), Enum.Material.Glass)
	tag(screen, Tags.HackPanel)
	local cassette = block(atm, "Cassette", Vector3.new(2, 0.8, 0.4), base * CFrame.new(0, 2.6, -1.6), rgb(30, 30, 34), Enum.Material.Metal)
	tag(cassette, Tags.LootPile, { Value = 900, HoldSeconds = 2.5 })
	setHeistModel(atm, "Atm", "ATM")
end

-- Getaway props: dumpsters/hedges (HideSpot) and a drive-through car wash (CarWash volume).
local function hideSpot(parent: Instance, name: string, position: Vector3, hedge: boolean)
	local size = if hedge then Vector3.new(8, 5, 4) else Vector3.new(6, 5, 4)
	local color = if hedge then rgb(46, 110, 52) else rgb(36, 84, 64)
	local spot = block(parent, name, size, CFrame.new(position + Vector3.new(0, size.Y / 2, 0)), color, if hedge then Enum.Material.Grass else Enum.Material.Metal)
	tag(spot, Tags.HideSpot)
end

local function carWash(parent: Instance, name: string, center: Vector3)
	local wash = model(parent, name)
	for _, z in { -8, 8 } do
		block(wash, "Wall", Vector3.new(30, 10, 1), CFrame.new(center + Vector3.new(0, 5, z)), Palette.WallLight, Enum.Material.Plaster)
	end
	block(wash, "Roof", Vector3.new(30, 1, 17), CFrame.new(center + Vector3.new(0, 10.5, 0)), Palette.WallLight, Enum.Material.Metal)
	neon(wash, "Trim", Vector3.new(30.4, 0.6, 17.4), CFrame.new(center + Vector3.new(0, 10, 0)), Palette.NeonCyan)
	for _, x in { -8, 0, 8 } do
		block(wash, "Brush", Vector3.new(1.2, 8, 1.2), CFrame.new(center + Vector3.new(x, 5, -6)), rgb(40, 120, 230), Enum.Material.Fabric)
		block(wash, "Brush", Vector3.new(1.2, 8, 1.2), CFrame.new(center + Vector3.new(x, 5, 6)), rgb(40, 120, 230), Enum.Material.Fabric)
	end
	local volume = block(wash, "WashVolume", Vector3.new(28, 6, 14), CFrame.new(center + Vector3.new(0, 3, 0)), rgb(120, 200, 255), Enum.Material.ForceField)
	volume.Transparency = 0.85
	volume.CanCollide = false
	tag(volume, Tags.CarWash, { DisplayName = "Car Wash" })
	sign(wash, "SUDS CAR WASH $250", CFrame.new(center + Vector3.new(-15.6, 13, 0)) * CFrame.Angles(0, -math.pi / 2, 0), 18, Palette.NeonCyan)
end

local function buildJewelry(parent: Instance, center: Vector3)
	local store = model(parent, "LumenJewelers")
	room(store, "Shell", center, Vector3.new(90, 20, 64), "East", 12, Palette.Wall, true)
	sign(store, "LUMEN JEWELERS", CFrame.new(center + Vector3.new(46, 24, 0)) * CFrame.Angles(0, math.pi / 2, 0), 34, Palette.NeonPink)
	local index = 0
	for _, x in { -25, 0, 25 } do
		for _, z in { -14, 14 } do
			index += 1
			if index <= 5 then
				local case = block(store, `DisplayCase{index}`, Vector3.new(10, 4, 5), CFrame.new(center + Vector3.new(x, 2, z)), Palette.Glass, Enum.Material.Glass)
				case.Transparency = 0.4
				tag(case, Tags.DisplayCase, { Value = 1500, HoldSeconds = 2 })
				neon(store, "Gems", Vector3.new(6, 0.5, 2), CFrame.new(center + Vector3.new(x, 3.2, z)), Palette.Gold)
			end
		end
	end
	camera(store, center + Vector3.new(-42, 16, -28), center)
	camera(store, center + Vector3.new(42, 16, 28), center)
	witness(store, "Clerk", center + Vector3.new(-38, 0, 0))
	setHeistModel(store, "Jewelry", "Lumen Jewelers")
end

local function buildBank(parent: Instance, center: Vector3)
	local bank = model(parent, "SolaraFederalBank")
	room(bank, "Lobby", center, Vector3.new(140, 30, 110), "East", 16, Palette.WallLight, true)
	sign(bank, "SOLARA FEDERAL", CFrame.new(center + Vector3.new(71, 36, 0)) * CFrame.Angles(0, math.pi / 2, 0), 40, Palette.NeonCyan)
	local panel = block(bank, "SecurityPanel", Vector3.new(3, 4, 0.6), CFrame.new(center + Vector3.new(20, 5, -54)), rgb(20, 30, 40), Enum.Material.Metal)
	tag(panel, Tags.HackPanel)
	-- Vault room at the west end, reached through a laser corridor.
	room(bank, "Vault", center + Vector3.new(-45, 0, 0), Vector3.new(40, 20, 50), "East", 12, Palette.Steel, true)
	for index, x in { -10, 0, 10 } do
		laser(bank, `Laser{index}`, Vector3.new(0.3, 12, 34), CFrame.new(center + Vector3.new(x, 6, 0)) * CFrame.Angles(0, 0, math.rad(if index % 2 == 0 then 20 else -20)))
	end
	local door = block(bank, "VaultDoor", Vector3.new(2, 16, 12), CFrame.new(center + Vector3.new(-25, 8, 0)), Palette.Steel, Enum.Material.DiamondPlate)
	tag(door, Tags.VaultDoor)
	for index, z in { -14, 0, 14 } do
		local cash = block(bank, `CashPallet{index}`, Vector3.new(5, 3, 5), CFrame.new(center + Vector3.new(-55, 1.5, z)), rgb(80, 160, 90), Enum.Material.Fabric)
		tag(cash, Tags.LootPile, { Value = 6000, HoldSeconds = 4 })
	end
	camera(bank, center + Vector3.new(60, 26, -50), center)
	camera(bank, center + Vector3.new(-5, 18, 50), center + Vector3.new(-30, 0, 0))
	witness(bank, "Teller", center + Vector3.new(40, 0, -30))
	setHeistModel(bank, "Bank", "Solara Federal Bank")
end

local function buildCasino(parent: Instance, center: Vector3)
	local casino = model(parent, "GildedTideCasino")
	room(casino, "Floor", center, Vector3.new(190, 36, 170), "East", 24, Palette.Wall, true)
	sign(casino, "THE GILDED TIDE", CFrame.new(center + Vector3.new(96, 42, 0)) * CFrame.Angles(0, math.pi / 2, 0), 60, Palette.Gold)
	for index = 1, 6 do
		neon(casino, "FloorNeon", Vector3.new(14, 0.4, 6), CFrame.new(center + Vector3.new(50 - index * 14, 0.3, 30)), if index % 2 == 0 then Palette.NeonPink else Palette.NeonCyan)
	end
	-- Stage 1: security office. Stage 2: cage timing lock. Stage 3: counting-room vault.
	room(casino, "SecurityOffice", center + Vector3.new(60, 0, -60), Vector3.new(40, 14, 30), "South", 8, Palette.Steel, true)
	local office = block(casino, "SecurityConsole", Vector3.new(6, 4, 2), CFrame.new(center + Vector3.new(60, 2, -70)), rgb(20, 30, 40), Enum.Material.Metal)
	tag(office, Tags.HackPanel, { Stage = 1 })
	local cage = block(casino, "CageLock", Vector3.new(2, 4, 2), CFrame.new(center + Vector3.new(-30, 4, -40)), Palette.Gold, Enum.Material.Metal)
	tag(cage, Tags.HackPanel, { Stage = 2 })
	for index, x in { -42, -34 } do
		laser(casino, `Laser{index}`, Vector3.new(0.3, 14, 22), CFrame.new(center + Vector3.new(x, 7, -40)))
	end
	room(casino, "CountingRoom", center + Vector3.new(-70, 0, -40), Vector3.new(40, 18, 40), "East", 12, Palette.Steel, true)
	local vault = block(casino, "CountingRoomVault", Vector3.new(2, 14, 12), CFrame.new(center + Vector3.new(-50, 7, -40)), Palette.Steel, Enum.Material.DiamondPlate)
	tag(vault, Tags.VaultDoor)
	for index, z in { -52, -44, -36, -28 } do
		local cart = block(casino, `CashCart{index}`, Vector3.new(4, 4, 6), CFrame.new(center + Vector3.new(-80, 2, z)), Palette.Gold, Enum.Material.Metal)
		tag(cart, Tags.LootPile, { Value = 7000, HoldSeconds = 4 })
	end
	camera(casino, center + Vector3.new(90, 32, 80), center)
	camera(casino, center + Vector3.new(-90, 30, -80), center + Vector3.new(-40, 0, -40))
	camera(casino, center + Vector3.new(0, 32, -80), center)
	witness(casino, "Dealer", center + Vector3.new(10, 0, 40))
	local pad = block(casino, "RoofHelipad", Vector3.new(40, 1, 40), CFrame.new(center + Vector3.new(40, 37.5, 40)), rgb(40, 40, 46), Enum.Material.Concrete)
	tag(pad, Tags.Helipad)
	setHeistModel(casino, "Casino", "The Gilded Tide Casino")
end

local function buildCargoShip(parent: Instance, center: Vector3)
	-- `center` = waterline centre. Hull runs along Z.
	local ship = model(parent, "BayviewCargoShip")
	block(ship, "Hull", Vector3.new(60, 22, 320), CFrame.new(center + Vector3.new(0, 3, 0)), rgb(60, 70, 90), Enum.Material.Metal)
	block(ship, "Deck", Vector3.new(58, 1, 316), CFrame.new(center + Vector3.new(0, 14.5, 0)), rgb(110, 60, 50), Enum.Material.DiamondPlate)
	block(ship, "Bridge", Vector3.new(40, 30, 30), CFrame.new(center + Vector3.new(0, 30, 140)), Palette.WallLight, Enum.Material.Metal)
	local panel = block(ship, "LockConsole", Vector3.new(3, 4, 1), CFrame.new(center + Vector3.new(0, 17, 120)), rgb(20, 30, 40), Enum.Material.Metal)
	tag(panel, Tags.HackPanel)
	for index = 1, 9 do
		local z = -130 + index * 26
		local color = Palette.Container[(index % #Palette.Container) + 1]
		local container = block(ship, `Container{index}`, Vector3.new(16, 16, 24), CFrame.new(center + Vector3.new(if index % 2 == 0 then -14 else 14, 23, z)), color, Enum.Material.CorrodedMetal)
		if index == 2 or index == 5 or index == 8 then
			container.Name = `MarkedContainer{index}`
			neon(ship, "Marker", Vector3.new(16.4, 1, 1), CFrame.new(container.CFrame.Position + Vector3.new(0, 8.6, 0)), Palette.NeonAmber)
			tag(container, Tags.LootPile, { Value = 8000, HoldSeconds = 5 })
		end
	end
	camera(ship, center + Vector3.new(0, 40, 120), center + Vector3.new(0, 15, 0))
	setHeistModel(ship, "CargoShip", "Bayview Cargo Ship")
	-- Gangway from the quay.
	segment(parent, "Gangway", Vector3.new(center.X - 75, 2.2, center.Z - 40), Vector3.new(center.X - 30, 15, center.Z - 40), 8, 1, Palette.Steel, Enum.Material.Metal)
end

-- ── Phase 27 heists ─────────────────────────────────────────────────

local function buildArtGallery(parent: Instance, center: Vector3)
	local gallery = model(parent, "VantaArtGallery")
	room(gallery, "Hall", center, Vector3.new(110, 24, 80), "West", 14, Palette.WallLight, true)
	sign(gallery, "VANTA GALLERY", CFrame.new(center + Vector3.new(-56, 28, 0)) * CFrame.Angles(0, -math.pi / 2, 0), 36, Palette.NeonPink)
	local panel = block(gallery, "SensorPanel", Vector3.new(3, 4, 0.6), CFrame.new(center + Vector3.new(-40, 5, -39)), rgb(20, 30, 40), Enum.Material.Metal)
	tag(panel, Tags.HackPanel)
	for index, x in { -10, 10 } do
		laser(gallery, `Laser{index}`, Vector3.new(0.3, 12, 60), CFrame.new(center + Vector3.new(x, 6, 0)) * CFrame.Angles(0, 0, math.rad(if index == 1 then 18 else -18)))
	end
	local frames = { Palette.NeonPink, Palette.NeonCyan, Palette.NeonAmber, Palette.Gold, Palette.NeonPink, Palette.NeonCyan }
	for index = 1, 6 do
		local z = if index <= 3 then -38 else 38
		local x = 15 + ((index - 1) % 3) * 12
		local canvas = block(gallery, `Canvas{index}`, Vector3.new(8, 6, 0.6), CFrame.new(center + Vector3.new(x, 8, z)), frames[index], Enum.Material.Fabric)
		tag(canvas, Tags.DisplayCase, { Value = 2600, HoldSeconds = 2.5 })
		block(gallery, "Frame", Vector3.new(9, 7, 0.4), CFrame.new(center + Vector3.new(x, 8, z + (if z < 0 then -0.4 else 0.4))), Palette.Gold, Enum.Material.Wood)
	end
	block(gallery, "Plinth", Vector3.new(4, 4, 4), CFrame.new(center + Vector3.new(30, 2, 0)), Palette.WallLight, Enum.Material.Marble)
	neon(gallery, "Sculpture", Vector3.new(2, 5, 2), CFrame.new(center + Vector3.new(30, 6.5, 0)), Palette.NeonCyan)
	camera(gallery, center + Vector3.new(-50, 20, -36), center)
	camera(gallery, center + Vector3.new(50, 20, 36), center)
	witness(gallery, "Curator", center + Vector3.new(-30, 0, 20))
	setHeistModel(gallery, "ArtGallery", "Vanta Art Gallery")
end

local function buildYacht(parent: Instance, center: Vector3)
	-- `center` = waterline centre. Hull runs along X.
	local yacht = model(parent, "MeridianSuperyacht")
	block(yacht, "Hull", Vector3.new(160, 14, 40), CFrame.new(center + Vector3.new(0, 1, 0)), rgb(235, 238, 244), Enum.Material.SmoothPlastic)
	block(yacht, "Bow", Vector3.new(30, 14, 28), CFrame.new(center + Vector3.new(90, 1, 0)) * CFrame.Angles(0, math.rad(45), 0), rgb(235, 238, 244), Enum.Material.SmoothPlastic)
	block(yacht, "Deck", Vector3.new(158, 1, 38), CFrame.new(center + Vector3.new(0, 8.5, 0)), rgb(150, 110, 70), Enum.Material.WoodPlanks)
	room(yacht, "Salon", center + Vector3.new(-10, 9, 0), Vector3.new(70, 14, 30), "West", 10, rgb(235, 238, 244), true)
	block(yacht, "Bridge", Vector3.new(36, 10, 24), CFrame.new(center + Vector3.new(10, 28, 0)), rgb(30, 36, 48), Enum.Material.Glass)
	neon(yacht, "Waterline", Vector3.new(161, 0.6, 40.6), CFrame.new(center + Vector3.new(0, 2.5, 0)), Palette.NeonCyan)
	local console = block(yacht, "BridgeConsole", Vector3.new(4, 3, 1.5), CFrame.new(center + Vector3.new(20, 11, -10)), rgb(20, 30, 40), Enum.Material.Metal)
	tag(console, Tags.HackPanel)
	local safe = block(yacht, "OwnersSafe", Vector3.new(2, 8, 6), CFrame.new(center + Vector3.new(-40, 13, 0)), Palette.Steel, Enum.Material.DiamondPlate)
	tag(safe, Tags.VaultDoor)
	for index, z in { -6, 6 } do
		local stash = block(yacht, `SafeStash{index}`, Vector3.new(3, 2, 3), CFrame.new(center + Vector3.new(-43, 10, z)), Palette.Gold, Enum.Material.Metal)
		tag(stash, Tags.LootPile, { Value = 11000, HoldSeconds = 4 })
	end
	local pad = block(yacht, "AftHelipad", Vector3.new(30, 1, 30), CFrame.new(center + Vector3.new(-62, 9.5, 0)), rgb(40, 40, 46), Enum.Material.Concrete)
	tag(pad, Tags.Helipad, { DisplayName = "Meridian Helipad" })
	camera(yacht, center + Vector3.new(30, 26, 18), center)
	witness(yacht, "Deckhand", center + Vector3.new(40, 9, 10))
	setHeistModel(yacht, "Yacht", "The Meridian Superyacht")
end

local function buildFreightTrain(parent: Instance, from: Vector3, to: Vector3)
	-- Rails from `from` to `to` (along X); the train parks in the middle.
	segment(parent, "RailBed", from, to, 14, 1, rgb(90, 80, 70), Enum.Material.Slate)
	for _, offset in { -3, 3 } do
		segment(parent, "Rail", from + Vector3.new(0, 0.5, offset), to + Vector3.new(0, 0.5, offset), 0.6, 0.5, Palette.Steel, Enum.Material.Metal)
	end
	local train = model(parent, "CoastlineFreight")
	local mid = (from + to) / 2
	local colors = { rgb(200, 60, 40), Palette.Steel, Palette.Container[1], Palette.Container[2], Palette.Steel }
	for index = 1, 5 do
		local x = (index - 3) * 34
		local car = block(train, if index == 1 then "Locomotive" else `Car{index}`, Vector3.new(30, 14, 10), CFrame.new(mid + Vector3.new(x, 8, 0)), colors[index], if index == 1 then Enum.Material.Metal else Enum.Material.CorrodedMetal)
		if index == 3 then
			car.Name = "StrongboxCar"
			neon(train, "StrongboxStripe", Vector3.new(30.4, 1, 10.4), CFrame.new(mid + Vector3.new(x, 12, 0)), Palette.NeonAmber)
			local door = block(train, "StrongboxDoor", Vector3.new(8, 10, 0.6), CFrame.new(mid + Vector3.new(x, 7, 5.4)), Palette.Steel, Enum.Material.DiamondPlate)
			tag(door, Tags.VaultDoor)
			for crate = 1, 3 do
				local box = block(train, `BullionCrate{crate}`, Vector3.new(3, 2, 3), CFrame.new(mid + Vector3.new(x - 8 + crate * 4, 2, 9)), Palette.Gold, Enum.Material.Metal)
				tag(box, Tags.LootPile, { Value = 7500, HoldSeconds = 4 })
			end
		end
	end
	camera(train, mid + Vector3.new(-80, 14, 12), mid)
	witness(train, "Engineer", mid + Vector3.new(-68, 1, 8))
	setHeistModel(train, "FreightTrain", "Coastline Freight Train")
end

-- ── Phase 27 activities ─────────────────────────────────────────────

local function buildDriftPad(parent: Instance, name: string, center: Vector3, size: Vector2, displayName: string)
	local pad = model(parent, name)
	block(pad, "Asphalt", Vector3.new(size.X, 0.4, size.Y), CFrame.new(center + Vector3.new(0, 0.2, 0)), Palette.Asphalt, Enum.Material.Asphalt)
	for index = 0, 7 do
		local angle = index * math.pi / 4
		neon(pad, "Cone", Vector3.new(1.4, 2.5, 1.4), CFrame.new(center + Vector3.new(math.cos(angle) * 30, 1.6, math.sin(angle) * 30)), Palette.NeonAmber)
	end
	marker(pad, "DriftVolume", Vector3.new(size.X, 20, size.Y), CFrame.new(center + Vector3.new(0, 10, 0)), Tags.DriftZone, { DisplayName = displayName })
	sign(pad, string.upper(displayName), CFrame.new(center + Vector3.new(0, 14, -size.Y / 2 - 2)), 40, Palette.NeonPink)
end

local function buildDragStrip(parent: Instance, from: Vector3, to: Vector3, id: string, displayName: string)
	local strip = model(parent, id)
	segment(strip, "Strip", from + Vector3.new(0, 0.4, 0), to + Vector3.new(0, 0.4, 0), 30, 0.4, Palette.Asphalt, Enum.Material.Asphalt)
	local dir = (to - from).Unit
	local look = CFrame.lookAt(from, to)
	marker(strip, "StartBox", Vector3.new(28, 12, 14), look * CFrame.new(0, 6, -10), Tags.DragStart, { DragId = id, DisplayName = displayName })
	marker(strip, "FinishBox", Vector3.new(30, 14, 10), CFrame.lookAt(to, to + dir) * CFrame.new(0, 7, 0), Tags.DragFinish, { DragId = id, DisplayName = displayName })
	neon(strip, "StartLine", Vector3.new(28, 0.2, 1), look * CFrame.new(0, 0.7, -3), Palette.NeonCyan)
	neon(strip, "FinishLine", Vector3.new(30, 0.2, 1), CFrame.lookAt(to, to + dir) * CFrame.new(0, 0.7, 0), Palette.NeonPink)
	local tree = block(strip, "ChristmasTree", Vector3.new(1, 10, 1), look * CFrame.new(-17, 5, -6), Palette.Steel, Enum.Material.Metal)
	for index, color in { rgb(255, 200, 40), rgb(255, 200, 40), rgb(60, 255, 80) } do
		neon(strip, "Lamp", Vector3.new(1.4, 1, 1.4), tree.CFrame * CFrame.new(0, 5.6 - index * 1.6, 0), color)
	end
	sign(strip, string.upper(displayName), look * CFrame.new(0, 16, -18) * CFrame.Angles(0, math.pi, 0), 40, Palette.NeonCyan)
end

local function buildTrail(parent: Instance, id: string, points: { Vector3 })
	local trail = folder(parent, id)
	for index, position in points do
		local gate = marker(trail, `Checkpoint{index}`, Vector3.new(20, 14, 20), CFrame.new(position + Vector3.new(0, 7, 0)), Tags.TrailCheckpoint, { Trail = id, Index = index })
		gate.Transparency = 1
		for _, side in { -1, 1 } do
			neon(trail, "Flag", Vector3.new(0.8, 10, 0.8), CFrame.new(position + Vector3.new(side * 12, 5, 0)), if index == 1 then Palette.NeonCyan else Palette.NeonAmber)
		end
		if index > 1 then
			local previous = points[index - 1]
			segment(trail, "Track", previous + Vector3.new(0, 0.2, 0), position + Vector3.new(0, 0.2, 0), 14, 0.4, Palette.Mud, Enum.Material.Ground)
		end
	end
end

local function buildDerbyArena(parent: Instance, center: Vector3, size: number)
	local arena = model(parent, "DerbyArena")
	block(arena, "Floor", Vector3.new(size, 0.4, size), CFrame.new(center + Vector3.new(0, 0.2, 0)), Palette.Mud, Enum.Material.Ground)
	local half = size / 2
	for _, wall in {
		{ Vector3.new(0, 3, -half), Vector3.new(size, 6, 2) },
		{ Vector3.new(-half, 3, 0), Vector3.new(2, 6, size) },
		{ Vector3.new(half, 3, 0), Vector3.new(2, 6, size) },
		{ Vector3.new(-half * 0.6, 3, half), Vector3.new(size * 0.4, 6, 2) },
		{ Vector3.new(half * 0.6, 3, half), Vector3.new(size * 0.4, 6, 2) },
	} do
		block(arena, "Barrier", wall[2], CFrame.new(center + wall[1]), rgb(60, 60, 66), Enum.Material.Concrete)
	end
	for index = 1, 4 do
		local corner = Vector3.new(if index <= 2 then -half + 4 else half - 4, 6, if index % 2 == 0 then -half + 4 else half - 4)
		local lamp = neon(arena, "FloodLight", Vector3.new(2, 2, 2), CFrame.new(center + corner + Vector3.new(0, 12, 0)), Palette.NeonAmber)
		light(lamp, Palette.NeonAmber, 80, 2)
		block(arena, "Pole", Vector3.new(1, 18, 1), CFrame.new(center + corner + Vector3.new(0, 3, 0)), Palette.Steel, Enum.Material.Metal)
	end
	marker(arena, "ArenaVolume", Vector3.new(size - 4, 20, size - 4), CFrame.new(center + Vector3.new(0, 10, 0)), Tags.DerbyArena, { DisplayName = "Bayview Derby Bowl" })
	sign(arena, "DERBY BOWL — DRIVE IN TO JOIN", CFrame.new(center + Vector3.new(0, 12, half + 2)) * CFrame.Angles(0, math.pi, 0), 50, Palette.NeonPink)
end

local function dropPoint(parent: Instance, name: string, position: Vector3, depotId: string, region: string, displayName: string)
	servicePoint(parent, name, Tags.JobDepot, position, Palette.NeonAmber, {
		DepotId = depotId,
		Region = region,
		DisplayName = displayName,
	})
end

local function buildPoliceStation(parent: Instance, name: string, center: Vector3, big: boolean)
	local station = model(parent, name)
	local size = if big then Vector3.new(120, 24, 90) else Vector3.new(70, 18, 60)
	room(station, "Building", center, size, "South", 14, Palette.WallLight, true)
	sign(station, "POLICE", CFrame.new(center + Vector3.new(0, size.Y + 4, size.Z / 2 + 1)), 24, Palette.Police)
	spawnLocation(station, "PoliceSpawn", center + Vector3.new(0, 0, size.Z / 2 + 24), BrickColor.new("Bright blue"))
	servicePoint(station, "Armory", Tags.Armory, center + Vector3.new(-size.X / 2 + 10, 0, 0), Palette.Police, { DisplayName = `{name} Armory` })
	servicePoint(station, "Locker", Tags.Wardrobe, center + Vector3.new(-size.X / 2 + 10, 0, 18), Palette.NeonCyan, { DisplayName = "Locker Room", Team = "Police" })
	for index = 1, if big then 3 else 2 do
		local x = size.X / 2 - 12 * index
		block(station, `CellBars{index}`, Vector3.new(10, 10, 0.5), CFrame.new(center + Vector3.new(x, 5, -size.Z / 2 + 12)), Palette.Steel, Enum.Material.Metal).Transparency = 0.5
		marker(station, `JailCell{index}`, Vector3.new(8, 1, 8), CFrame.new(center + Vector3.new(x, 0.5, -size.Z / 2 + 6)), Tags.JailCell)
	end
	if big then
		local pad = block(station, "RoofHelipad", Vector3.new(40, 1, 40), CFrame.new(center + Vector3.new(30, size.Y + 2, 0)), rgb(40, 40, 46), Enum.Material.Concrete)
		tag(pad, Tags.Helipad)
	end
end

local function buildSafehouse(parent: Instance, name: string, center: Vector3, displayName: string)
	local safehouse = model(parent, name)
	room(safehouse, "House", center, Vector3.new(50, 16, 40), "South", 10, rgb(150, 120, 100), true)
	tag(marker(safehouse, "SafehouseMarker", Vector3.new(6, 6, 6), CFrame.new(center + Vector3.new(0, 3, 0))), Tags.Safehouse, { DisplayName = displayName })
	spawnLocation(safehouse, "CriminalSpawn", center + Vector3.new(0, 0, 40), BrickColor.new("Hot pink"))
	servicePoint(safehouse, "Wardrobe", Tags.Wardrobe, center + Vector3.new(-15, 0, -10), Palette.NeonPink, { DisplayName = `{displayName} Wardrobe`, Team = "Criminal" })
	-- Garage: a door + bay in front for summoned cars.
	block(safehouse, "GarageDoor", Vector3.new(16, 10, 1), CFrame.new(center + Vector3.new(34, 5, 20)), Palette.Steel, Enum.Material.CorrodedMetal)
	block(safehouse, "GarageApron", Vector3.new(18, 0.4, 20), CFrame.new(center + Vector3.new(34, 0.2, 30)), Palette.Pavement, Enum.Material.Concrete)
end

local function buildDepot(parent: Instance, name: string, center: Vector3, depotId: string, region: string, displayName: string)
	local depot = model(parent, name)
	block(depot, "Warehouse", Vector3.new(80, 24, 50), CFrame.new(center + Vector3.new(0, 12, -30)), Palette.Steel, Enum.Material.CorrodedMetal)
	sign(depot, string.upper(displayName), CFrame.new(center + Vector3.new(0, 28, -4.5)), 40, Palette.NeonAmber)
	servicePoint(depot, "JobBoard", Tags.JobDepot, center + Vector3.new(0, 0, 6), Palette.NeonAmber, {
		DepotId = depotId,
		Region = region,
		DisplayName = displayName,
	})
	block(depot, "LoadingDock", Vector3.new(60, 0.4, 24), CFrame.new(center + Vector3.new(0, 0.2, 18)), Palette.Pavement, Enum.Material.Concrete)
end

local function buildShops(parent: Instance, center: Vector3, prefix: string, withDealer: boolean)
	local shops = model(parent, prefix .. "Customs")
	room(shops, "Garage", center, Vector3.new(80, 20, 60), "South", 30, Palette.Wall, true)
	sign(shops, `{string.upper(prefix)} CUSTOMS`, CFrame.new(center + Vector3.new(0, 24, 31)), 36, Palette.NeonPink)
	servicePoint(shops, "ModShop", Tags.ModShop, center + Vector3.new(-15, 0, 0), Palette.NeonPink, { DisplayName = `{prefix} Customs` })
	servicePoint(shops, "RepairBay", Tags.RepairBay, center + Vector3.new(15, 0, 0), Palette.NeonCyan, { DisplayName = `{prefix} Repairs` })
	if withDealer then
		local lot = model(parent, "SolaraMotors")
		block(lot, "Showroom", Vector3.new(70, 18, 40), CFrame.new(center + Vector3.new(0, 9, -250 + 20)), Palette.Glass, Enum.Material.Glass).Transparency = 0.3
		sign(lot, "SOLARA MOTORS", CFrame.new(center + Vector3.new(0, 22, -250 + 41)), 36, Palette.NeonCyan)
		servicePoint(lot, "Dealership", Tags.Dealership, center + Vector3.new(0, 0, -250 + 50), Palette.NeonCyan, { DisplayName = "Solara Motors" })
		-- Phase 28: featured-car pedestals in front of the showroom.
		for slot, dx in { -40, 0, 40 } do
			local pedestal = block(lot, `Pedestal{slot}`, Vector3.new(16, 1, 16), CFrame.new(center + Vector3.new(dx, 0.5, -250 + 70)), Palette.Steel, Enum.Material.Marble)
			tag(pedestal, Tags.ShowroomPedestal, { Slot = slot })
			neon(lot, "PedestalRing", Vector3.new(16.4, 0.3, 16.4), CFrame.new(center + Vector3.new(dx, 1.05, -250 + 70)), Palette.NeonCyan)
		end
	end
end

local function buildBlackMarket(parent: Instance, center: Vector3)
	local market = model(parent, "DocksBlackMarket")
	room(market, "Warehouse", center, Vector3.new(70, 22, 50), "West", 12, Palette.Steel, true)
	servicePoint(market, "BlackMarket", Tags.BlackMarket, center + Vector3.new(10, 0, -10), Palette.NeonPink, { DisplayName = "Container 9 (Black Market)" })
	servicePoint(market, "Fence", Tags.Fence, center + Vector3.new(10, 0, 12), Palette.NeonAmber, { DisplayName = "Docks Fence" })
	local bulb = neon(market, "Bulb", Vector3.new(1, 1, 1), CFrame.new(center + Vector3.new(0, 20, 0)), Palette.NeonAmber)
	light(bulb, Palette.NeonAmber, 40, 1.2)
end

local function buildRaces(world: Instance)
	local races = folder(world, "Races")
	local function gate(raceId: string, index: number, position: Vector3, facing: Vector3)
		local cp = marker(races, `{raceId}_CP{index}`, Vector3.new(70, 30, 6), CFrame.lookAt(position + Vector3.new(0, 15, 0), position + Vector3.new(0, 15, 0) + facing), Tags.RaceCheckpoint, {
			RaceId = raceId,
			Index = index,
		})
		cp.Transparency = 0.85
		cp.Color = Palette.NeonCyan
	end
	local function start(raceId: string, position: Vector3)
		local pad = servicePoint(races, `{raceId}_Start`, Tags.RaceStart, position, Palette.NeonCyan, { RaceId = raceId })
		pad.Size = Vector3.new(12, 0.4, 12)
	end
	-- Coastal Sprint: Solara edge → Bayview over the bridge.
	start("CoastalSprint", Vector3.new(640, 2.2, -45))
	local sprint = { Vector3.new(850, 2.2, 0), Vector3.new(1250, 2.2, 0), Vector3.new(1600, 24, 0), Vector3.new(1950, 2.2, 0), Vector3.new(2350, 2.2, 0), Vector3.new(2800, 2.2, 0) }
	for index, position in sprint do
		gate("CoastalSprint", index, position, Vector3.xAxis)
	end
	-- Downtown Neon Circuit: loop around the bank/jewelry blocks (3 laps).
	start("DowntownCircuit", Vector3.new(40, 2.2, 40))
	local circuit = {
		{ Vector3.new(0, 2.2, -250), -Vector3.zAxis },
		{ Vector3.new(-250, 2.2, -250), -Vector3.xAxis },
		{ Vector3.new(-250, 2.2, 0), Vector3.zAxis },
		{ Vector3.new(0, 2.2, 0), Vector3.xAxis },
	}
	for index, entry in circuit do
		gate("DowntownCircuit", index, entry[1], entry[2])
	end
end

-- ── Set dressing (greybox art pass) ────────────────────────────────────
-- Cheap, non-gameplay detail: beach palms, rooftop beacons, benches and planters.
-- Everything is anchored, non-colliding where players walk through, and CastShadow off
-- for small parts to keep the shadow budget down.

local function palm(parent: Instance, base: Vector3, lean: number)
	local trunkHeight = 22
	local tilt = CFrame.Angles(0, lean, math.rad(8))
	local trunk = block(parent, "PalmTrunk", Vector3.new(1.4, trunkHeight, 1.4), CFrame.new(base) * tilt * CFrame.new(0, trunkHeight / 2, 0), rgb(120, 90, 60), Enum.Material.Wood)
	trunk.CastShadow = false
	local top = (CFrame.new(base) * tilt * CFrame.new(0, trunkHeight, 0)).Position
	for index = 0, 4 do
		local angle = index * math.pi * 2 / 5 + lean
		local frond = block(
			parent,
			"PalmFrond",
			Vector3.new(1.6, 0.3, 11),
			CFrame.new(top) * CFrame.Angles(0, angle, 0) * CFrame.Angles(math.rad(-18), 0, 0) * CFrame.new(0, 0, -5),
			rgb(52, 140, 70),
			Enum.Material.Grass
		)
		frond.CanCollide = false
		frond.CastShadow = false
	end
end

local function bench(parent: Instance, position: Vector3, yaw: number)
	local frame = CFrame.new(position) * CFrame.Angles(0, yaw, 0)
	local seat = block(parent, "BenchSeat", Vector3.new(6, 0.4, 2), frame * CFrame.new(0, 1.6, 0), rgb(130, 95, 60), Enum.Material.WoodPlanks)
	seat.CastShadow = false
	local back = block(parent, "BenchBack", Vector3.new(6, 1.6, 0.3), frame * CFrame.new(0, 2.6, 0.9), rgb(130, 95, 60), Enum.Material.WoodPlanks)
	back.CastShadow = false
	for _, x in { -2.6, 2.6 } do
		block(parent, "BenchLeg", Vector3.new(0.3, 1.4, 1.8), frame * CFrame.new(x, 0.7, 0), Palette.Steel, Enum.Material.Metal).CastShadow = false
	end
end

local function planter(parent: Instance, position: Vector3)
	block(parent, "Planter", Vector3.new(5, 2, 5), CFrame.new(position + Vector3.new(0, 1, 0)), Palette.Concrete, Enum.Material.Concrete)
	local shrub = block(parent, "Shrub", Vector3.new(4, 2.4, 4), CFrame.new(position + Vector3.new(0, 3.1, 0)), Palette.Grass, Enum.Material.Grass)
	shrub.CanCollide = false
	shrub.CastShadow = false
end

local function beacon(parent: Instance, roof: Vector3)
	block(parent, "Antenna", Vector3.new(0.6, 18, 0.6), CFrame.new(roof + Vector3.new(0, 9, 0)), Palette.Steel, Enum.Material.Metal)
	local lamp = neon(parent, "AviationLight", Vector3.new(1.2, 1.2, 1.2), CFrame.new(roof + Vector3.new(0, 18.6, 0)), rgb(255, 40, 40))
	light(lamp, rgb(255, 40, 40), 30, 2)
end

local function buildProps(world: Instance)
	local props = folder(world, "Props")
	-- Beachfront palms (skip the marina pier at x = -250).
	for x = -650, 650, 100 do
		if math.abs(x + 250) > 30 then
			palm(props, Vector3.new(x, 1, 722 + (x % 200) / 20), math.rad((x * 37) % 360))
		end
	end
	-- Rooftop beacons on the downtown towers (heights match tower() calls).
	beacon(props, Vector3.new(-375, 222, 125))
	beacon(props, Vector3.new(-125, 302, -375))
	beacon(props, Vector3.new(-600, 182, -600))
	-- Street furniture along the main east-west boulevard.
	for _, x in { -440, -310, -60, 190, 310, 440 } do
		bench(props, Vector3.new(x, 2, 30), math.pi)
		planter(props, Vector3.new(x + 10, 2, -30))
	end
	-- Boardwalk lot edge.
	for x = 60, 190, 65 do
		bench(props, Vector3.new(x, 2, 455), 0)
	end
end

-- ── City dressing (generic NYC-style blocks; see CityKit) ─────────────────
-- Runs last so it can read every gameplay site and keep clear of it.

local cityResult: CityKit.Result? = nil

local function cityStyle(position: Vector3): CityKit.Style
	if position.X > 2000 then
		return if position.X >= 3150 then "Docks" else "Loft"
	end
	if position.X < 0 and position.Z < 0 then
		return "Downtown"
	elseif position.X < 250 and position.Z < 250 then
		return "Midtown"
	end
	return "Brownstone"
end

local function buildCity(world: Instance)
	local links: { CityKit.Link } = {}
	for _, link in roadLinks do
		table.insert(links, { A = nodes[link.A].Position, B = nodes[link.B].Position, Class = link.Class, Width = ROAD_WIDTH[link.Class] or 28 })
	end
	local skip = { Ground = true, Roads = true, RoadGraph = true, Regions = true, ParkedCars = true, Props = true }
	local roots: { Instance } = {}
	for _, child in world:GetChildren() do
		if not skip[child.Name] then
			table.insert(roots, child)
		end
	end
	cityResult = CityKit.Build(world, {
		Links = links,
		Avoid = CityKit.CollectAvoid(roots, 400),
		Seed = 7341,
		StyleAt = cityStyle,
	})
	CityKit.BuildSignals(world, (cityResult :: CityKit.Result).Intersections, function(position: Vector3): number?
		for _, node in nodes do
			if math.abs(node.Position.X - position.X) < 0.5 and math.abs(node.Position.Z - position.Z) < 0.5 then
				return node.Id
			end
		end
		return nil
	end)
end

local function buildPointsOfInterest(world: Instance)
	local poi = folder(world, "PortSolara")
	local bay = folder(world, "Bayview")
	local outskirts = folder(world, "Outskirts")

	-- Port Solara (block centres sit between the 250-stud street grid).
	buildDepot(poi, "SolaraFreight", Vector3.new(-375, 2, -375), "SolaraFreight", "PortSolara", "Solara Freight")
	buildPoliceStation(poi, "SolaraPD", Vector3.new(125, 2, -390), true)
	buildSafehouse(poi, "PalmHeightsSafehouse", Vector3.new(375, 2, -390), "Palm Heights Safehouse")
	buildBank(poi, Vector3.new(-375, 2, -125))
	buildJewelry(poi, Vector3.new(-125, 2, -125))
	buildGasStation(poi, "SundropFuel", Vector3.new(-125, 2, 125), true)
	buildShops(poi, Vector3.new(125, 2, 125), "Coastline", true) -- + Solara Motors at (125, -125)
	buildCasino(poi, Vector3.new(-375, 2, 390))
	servicePoint(poi, "Boutique", Tags.Wardrobe, Vector3.new(-125, 2, 375), Palette.NeonPink, { DisplayName = "Solara Boutique" })
	local lot = block(poi, "BoardwalkLot", Vector3.new(180, 0.4, 150), CFrame.new(125, 2.4, 375), Palette.Asphalt, Enum.Material.Asphalt)
	lot.Name = "BoardwalkLot"
	marker(poi, "BoardwalkMeetup", Vector3.new(180, 16, 150), CFrame.new(125, 10, 375), Tags.MeetupZone, { DisplayName = "Boardwalk Car Meet" })
	for x = 50, 200, 30 do
		neon(poi, "LotNeon", Vector3.new(0.4, 0.2, 18), CFrame.new(x, 2.7, 330), Palette.NeonPink)
	end
	-- Marina pier into the southern sea.
	block(poi, "Pier", Vector3.new(16, 1, 180), CFrame.new(-250, 1.5, 820), rgb(120, 90, 60), Enum.Material.WoodPlanks)
	local marina = block(poi, "MarinaDock", Vector3.new(30, 0.6, 30), CFrame.new(-250, 0.3, 925), rgb(120, 90, 60), Enum.Material.WoodPlanks)
	tag(marina, Tags.Marina, { DisplayName = "Solara Marina" })
	-- Downtown skyline + suburbs filler.
	tower(poi, "TowerA", Vector3.new(-375, 2, 125), Vector3.new(90, 220, 90), Palette.NeonCyan)
	tower(poi, "TowerB", Vector3.new(-125, 2, -375), Vector3.new(80, 300, 80), Palette.NeonPink)
	tower(poi, "TowerC", Vector3.new(-600, 2, -600), Vector3.new(120, 180, 120), Palette.NeonAmber)
	for _, position in { Vector3.new(375, 2, -125), Vector3.new(375, 2, 125), Vector3.new(375, 2, 375), Vector3.new(620, 2, -200), Vector3.new(620, 2, 200) } do
		for dx = -60, 60, 60 do
			house(poi, "House", position + Vector3.new(dx, 0, if dx == 0 then 40 else -30))
		end
	end
	witness(poi, "Pedestrian1", Vector3.new(-60, 2, -40))
	witness(poi, "Pedestrian2", Vector3.new(-300, 2, 280))
	witness(poi, "Pedestrian3", Vector3.new(60, 2, 300))
	-- Getaways: dumpsters in the side streets, a car wash behind Sundrop Fuel.
	hideSpot(poi, "DumpsterA", Vector3.new(-215, 2, 40), false)
	hideSpot(poi, "DumpsterB", Vector3.new(215, 2, -40), false)
	hideSpot(poi, "DumpsterC", Vector3.new(40, 2, -215), false)
	hideSpot(poi, "HedgeA", Vector3.new(-40, 2, 215), true)
	carWash(poi, "SolaraCarWash", Vector3.new(-90, 2, 190))
	-- Street ATMs (screen faces the road).
	buildAtm(poi, "AtmMarket", Vector3.new(60, 2, 19), math.pi)
	buildAtm(poi, "AtmDowntown", Vector3.new(-190, 2, -19), 0)
	buildAtm(poi, "AtmBoardwalk", Vector3.new(19, 2, 310), -math.pi / 2)
	-- Armored convoy endpoints.
	marker(poi, "ConvoyStartSolara", Vector3.new(6, 6, 6), CFrame.new(-250, 5, 0), Tags.ConvoyRoute)

	-- Bayview.
	buildSafehouse(bay, "OldTownSafehouse", Vector3.new(2675, 2, -140), "Old Town Hideout")
	buildPoliceStation(bay, "BayviewPD", Vector3.new(2925, 2, -140), false)
	buildGasStation(bay, "BayviewGas", Vector3.new(2675, 2, 125), false)
	buildShops(bay, Vector3.new(2925, 2, 125), "Bayview", false)
	buildBlackMarket(bay, Vector3.new(3175, 2, -125))
	buildDepot(bay, "BayviewDocksDepot", Vector3.new(3175, 2, 125), "BayviewDocks", "Bayview", "Bayview Docks")
	buildCargoShip(bay, Vector3.new(3560, 0, 60))
	for index = 1, 3 do
		block(bay, "Crane", Vector3.new(6, 70, 6), CFrame.new(3460, 37, -300 + index * 150), Palette.NeonAmber, Enum.Material.Metal)
		block(bay, "CraneArm", Vector3.new(80, 4, 4), CFrame.new(3480, 70, -300 + index * 150), Palette.NeonAmber, Enum.Material.Metal)
	end
	for index = 1, 8 do
		block(bay, "StackedContainer", Vector3.new(24, 16, 10), CFrame.new(3380, 10, -420 + index * 14), Palette.Container[(index % 4) + 1], Enum.Material.CorrodedMetal)
	end
	local helipad = block(bay, "DocksHelipad", Vector3.new(40, 1, 40), CFrame.new(3400, 2.5, 380), rgb(40, 40, 46), Enum.Material.Concrete)
	tag(helipad, Tags.Helipad, { DisplayName = "Docks Helipad" })
	local bayMarina = block(bay, "HarborMarina", Vector3.new(30, 0.6, 30), CFrame.new(3530, 0.3, -300), rgb(120, 90, 60), Enum.Material.WoodPlanks)
	tag(bayMarina, Tags.Marina, { DisplayName = "Bayview Harbor Marina" })
	witness(bay, "DockWorker", Vector3.new(3300, 2, 80))
	witness(bay, "Local", Vector3.new(2700, 2, 40))
	hideSpot(bay, "DockDumpster", Vector3.new(2800, 2, -60), false)
	hideSpot(bay, "TownHedge", Vector3.new(2800, 2, 300), true)
	carWash(bay, "BayviewCarWash", Vector3.new(2710, 2, 190))
	buildAtm(bay, "AtmOldTown", Vector3.new(2800, 2, 19), math.pi)
	marker(bay, "ConvoyEndBayview", Vector3.new(6, 6, 6), CFrame.new(3050, 5, 0), Tags.ConvoyRoute)
	for _, position in { Vector3.new(2675, 2, -400), Vector3.new(2925, 2, -400), Vector3.new(2675, 2, 380), Vector3.new(2925, 2, 380) } do
		house(bay, "TownHouse", position)
	end

	-- Outskirts: highway rest stop, tow yard, wetlands hideout.
	buildGasStation(outskirts, "RestStopGas", Vector3.new(850, 2, -110), false)
	buildDepot(outskirts, "HighwayTowYard", Vector3.new(1050, 2, -150), "HighwayTow", "Outskirts", "Highway Tow Yard")
	servicePoint(outskirts, "RestStopRepair", Tags.RepairBay, Vector3.new(1050, 2, -60), Palette.NeonCyan, { DisplayName = "Rest Stop Repairs" })
	marker(outskirts, "RestStopMeetup", Vector3.new(160, 16, 80), CFrame.new(1250, 10, -110), Tags.MeetupZone, { DisplayName = "Rest Stop Meet" })
	block(outskirts, "RestStopLot", Vector3.new(160, 0.4, 80), CFrame.new(1250, 2.4, -110), Palette.Asphalt, Enum.Material.Asphalt)
	local shack = model(outskirts, "MarshShack")
	room(shack, "Shack", Vector3.new(900, 1, 840), Vector3.new(30, 12, 24), "North", 8, rgb(90, 70, 50), true)
	servicePoint(shack, "MarshFence", Tags.Fence, Vector3.new(900, 1, 845), Palette.NeonAmber, { DisplayName = "Saltmarsh Fence" })
	tag(marker(shack, "MarshSafehouse", Vector3.new(6, 6, 6), CFrame.new(900, 4, 840)), Tags.Safehouse, { DisplayName = "Marsh Hideout" })
	hideSpot(outskirts, "MarshReeds", Vector3.new(870, 1, 810), true)
	spawnLocation(shack, "MarshSpawn", Vector3.new(940, 1, 800), BrickColor.new("Hot pink"))

	-- Phase 27: new heists, activities and smuggling drop points.
	local activities = folder(world, "Activities")
	buildArtGallery(poi, Vector3.new(620, 2, -420))
	buildYacht(poi, Vector3.new(300, 0, 1050))
	buildFreightTrain(outskirts, Vector3.new(1800, 2, -350), Vector3.new(2450, 2, -350))
	buildDriftPad(activities, "RidgeDriftPad", Vector3.new(1250, 2, -500), Vector2.new(220, 160), "Ridge Drift Pad")
	buildDriftPad(activities, "EastsideDriftYard", Vector3.new(2350, 2, -150), Vector2.new(160, 120), "Eastside Drift Yard")
	buildDragStrip(activities, Vector3.new(1820, 2, -650), Vector3.new(2220, 2, -650), "CoastStrip", "Coast Quarter-Mile")
	buildTrail(activities, "SaltmarshLoop", {
		Vector3.new(1150, 1, 520),
		Vector3.new(1350, 1, 600),
		Vector3.new(1300, 1, 740),
		Vector3.new(1100, 1, 700),
		Vector3.new(960, 1, 600),
		Vector3.new(1120, 1, 470),
	})
	buildTrail(activities, "RidgebackRun", {
		Vector3.new(800, 2, -700),
		Vector3.new(1000, 2, -850),
		Vector3.new(1300, 2, -800),
		Vector3.new(1420, 2, -650),
	})
	buildDerbyArena(activities, Vector3.new(3175, 2, 390), 130)
	dropPoint(poi, "DropSolaraMarina", Vector3.new(-262, 0.6, 925), "DropSolaraMarina", "PortSolara", "Solara Marina Drop")
	dropPoint(bay, "DropBayviewHarbor", Vector3.new(3518, 0.6, -300), "DropBayviewHarbor", "Bayview", "Harbor Drop")
	dropPoint(bay, "DropDocksHelipad", Vector3.new(3428, 2, 380), "DropDocksHelipad", "Bayview", "Docks Helipad Drop")
	dropPoint(poi, "DropCasinoRoof", Vector3.new(-320, 40, 445), "DropCasinoRoof", "PortSolara", "Casino Roof Drop")

	-- Phase 29: Crew HQ (vault) in Bayview.
	local hq = model(bay, "CrewHQ")
	room(hq, "Hall", Vector3.new(3175, 2, -380), Vector3.new(60, 20, 40), "South", 12, Palette.Steel, true)
	sign(hq, "CREW HQ", CFrame.new(3175, 26, -359), 30, Palette.NeonPink)
	servicePoint(hq, "CrewVault", Tags.CrewHQ, Vector3.new(3175, 2, -385), Palette.NeonPink, { DisplayName = "Crew HQ" })

	-- Phase 28: apartment entrances at the tower bases (positions live in Config/Housing).
	for id, apartment in Housing.Apartments do
		local door = block(poi, `{id}Entrance`, Vector3.new(6, 0.4, 6), CFrame.new(apartment.Entrance + Vector3.new(0, 0.2, 0)), apartment.Theme, Enum.Material.Neon)
		door.CanCollide = false
		door.Transparency = 0.3
		tag(door, Tags.ApartmentEntrance, { ApartmentId = id, DisplayName = apartment.DisplayName })
		sign(poi, string.upper(apartment.DisplayName), CFrame.new(apartment.Entrance + Vector3.new(-2, 12, 0)) * CFrame.Angles(0, math.pi / 2, 0), 26, apartment.Theme)
	end

	-- Debug probe for streaming tests (Phase 0).
	marker(world, "StreamProbe", Vector3.new(2, 2, 2), CFrame.new(1600, 40, -200), Tags.StreamProbe)
end

-- ── Public API ──────────────────────────────────────────────────────────

function Bootstrap.BuildWorld(): Folder
	local existing = workspace:FindFirstChild(ROOT_NAME)
	if existing then
		existing:Destroy()
	end
	local world = Instance.new("Folder")
	world.Name = ROOT_NAME
	world.Parent = workspace
	root = world

	buildGround(world)
	buildRoadGraph()
	buildRoads(world)
	buildRegions(world)
	buildHighwayFeatures(world)
	buildPointsOfInterest(world)
	buildRaces(world)
	buildProps(world)
	buildCity(world)
	return world
end

-- Applies a preset (Day, Sunset, NightNeon, Rainstorm, CoastalFog, Dawn) for editing and
-- writes every preset as a Configuration under Lighting.HC_Presets for designers.
-- At runtime LightingController blends presets by clock/weather.
function Bootstrap.SetupLighting(presetName: string?)
	pcall(function()
		(Lighting :: any).Technology = Enum.Technology.Future
	end)
	Lighting.GlobalShadows = true

	local function ensure(className: string, name: string): Instance
		local existing = Lighting:FindFirstChild(name)
		if existing and existing.ClassName == className then
			return existing
		end
		if existing then
			existing:Destroy()
		end
		local created = Instance.new(className)
		created.Name = name
		created.Parent = Lighting
		return created
	end
	local atmosphere = ensure("Atmosphere", "HC_Atmosphere") :: Atmosphere
	local color = ensure("ColorCorrectionEffect", "HC_ColorCorrection") :: ColorCorrectionEffect
	local bloom = ensure("BloomEffect", "HC_Bloom") :: BloomEffect
	local sunRays = ensure("SunRaysEffect", "HC_SunRays") :: SunRaysEffect
	local dof = ensure("DepthOfFieldEffect", "HC_DepthOfField") :: DepthOfFieldEffect

	local presets = folder(Lighting, "HC_Presets")
	for name, preset in LightingConfig.Presets do
		local config = presets:FindFirstChild(name) or Instance.new("Configuration")
		config.Name = name
		for key, value in preset :: any do
			config:SetAttribute(key, value)
		end
		config.Parent = presets
	end

	local name = presetName or "Day"
	local preset = LightingConfig.Presets[name]
	assert(preset, `Unknown lighting preset {name}`)
	local clock: { [string]: number } = { Dawn = 6.5, Day = 13, Sunset = 18.5, NightNeon = 22, Rainstorm = 15, CoastalFog = 7.5 }
	Lighting.ClockTime = clock[name] or 13
	Lighting.Ambient = preset.Ambient
	Lighting.OutdoorAmbient = preset.OutdoorAmbient
	Lighting.Brightness = preset.Brightness
	Lighting.ExposureCompensation = preset.ExposureCompensation
	Lighting.EnvironmentDiffuseScale = preset.EnvironmentDiffuseScale
	Lighting.EnvironmentSpecularScale = preset.EnvironmentSpecularScale
	Lighting.ShadowSoftness = preset.ShadowSoftness
	Lighting.ColorShift_Top = preset.ColorShift_Top
	atmosphere.Density = preset.AtmosphereDensity
	atmosphere.Offset = preset.AtmosphereOffset
	atmosphere.Color = preset.AtmosphereColor
	atmosphere.Decay = preset.AtmosphereDecay
	atmosphere.Glare = preset.AtmosphereGlare
	atmosphere.Haze = preset.AtmosphereHaze
	color.Brightness = preset.CCBrightness
	color.Contrast = preset.CCContrast
	color.Saturation = preset.CCSaturation
	color.TintColor = preset.CCTint
	bloom.Intensity = preset.BloomIntensity
	bloom.Size = preset.BloomSize
	bloom.Threshold = preset.BloomThreshold
	sunRays.Intensity = preset.SunRaysIntensity
	sunRays.Spread = preset.SunRaysSpread
	dof.FarIntensity = preset.DofFarIntensity
	dof.FocusDistance = preset.DofFocusDistance
	dof.InFocusRadius = preset.DofInFocusRadius
	dof.NearIntensity = 0
	Lighting:SetAttribute("HC_Preset", name)

	-- Volumetric clouds + calmer, darker harbour water read far more realistic under Future.
	pcall(function()
		local terrain = workspace.Terrain
		local clouds = terrain:FindFirstChildOfClass("Clouds") or Instance.new("Clouds")
		clouds.Cover = if name == "Rainstorm" then 0.92 elseif name == "CoastalFog" then 0.75 else 0.55
		clouds.Density = if name == "Rainstorm" then 0.85 else 0.6
		clouds.Color = if name == "NightNeon" then Color3.fromRGB(70, 72, 96) else Color3.fromRGB(240, 240, 244)
		clouds.Parent = terrain
		terrain.WaterColor = Color3.fromRGB(28, 62, 76)
		terrain.WaterReflectance = 0.85
		terrain.WaterTransparency = 0.35
		terrain.WaterWaveSize = 0.12
		terrain.WaterWaveSpeed = 8
	end)
end

-- Builds HUD (minimap, wanted, bars, speedometer, weapon), Overlay, Menu, Minigame and the
-- Smartphone (Map/GPS, Jobs, Heists, Garage, Bank, Crew, Radio, Races, Store, Settings)
-- into StarterGui. Clients use these templates; without them they build at runtime.
function Bootstrap.BuildUI()
	Builder.BuildAll(StarterGui)
end

function Bootstrap.ApplyPlaceSettings()
	local settings: { { Name: string, Value: any } } = {
		{ Name = "StreamingEnabled", Value = true },
		{ Name = "StreamingTargetRadius", Value = 1024 },
		{ Name = "StreamingMinRadius", Value = 384 },
		{ Name = "ModelStreamingBehavior", Value = Enum.ModelStreamingBehavior.Improved },
		{ Name = "SignalBehavior", Value = Enum.SignalBehavior.Deferred },
	}
	for _, entry in settings do
		local ok, err = pcall(function()
			(workspace :: any)[entry.Name] = entry.Value
		end)
		if not ok then
			warn(`[StudioBootstrap] Set Workspace.{entry.Name} manually ({err})`)
		end
	end
	for _, spec in { { "Criminals", BrickColor.new("Hot pink") }, { "Police", BrickColor.new("Bright blue") } } do
		local teamName = spec[1] :: string
		if not Teams:FindFirstChild(teamName) then
			local team = Instance.new("Team")
			team.Name = teamName
			team.TeamColor = spec[2] :: BrickColor
			team.AutoAssignable = false
			team.Parent = Teams
		end
	end
end

-- Everything, idempotently. Returns a short summary for the output window.
function Bootstrap.Run(lightingPreset: string?): string
	local started = os.clock()
	Bootstrap.ApplyPlaceSettings()
	local world = Bootstrap.BuildWorld()
	Bootstrap.SetupLighting(lightingPreset or "Day")
	Bootstrap.BuildUI()
	local counts: { [string]: number } = {}
	for _, descendant in world:GetDescendants() do
		for _, tagName in CollectionService:GetTags(descendant) do
			counts[tagName] = (counts[tagName] or 0) + 1
		end
	end
	local parts: { string } = {}
	for tagName, count in counts do
		table.insert(parts, `{tagName}={count}`)
	end
	table.sort(parts)
	local city = cityResult
	local cityText = if city then ` · city {city.Buildings} buildings, {city.Lamps} lamps, {city.Parts} parts` else ""
	local summary = `[StudioBootstrap] built {#world:GetDescendants()} instances in {string.format("%.2f", os.clock() - started)}s · road nodes {#nodes} · {table.concat(parts, " ")}{cityText}`
	print(summary)
	return summary
end

-- Exposed for tooling/tests.
function Bootstrap.GetRoot(): Instance
	return root
end

function Bootstrap.GetCity(): CityKit.Result?
	return cityResult
end

return Bootstrap
