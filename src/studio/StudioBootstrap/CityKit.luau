--!strict
--[[
	CityKit: procedural, generic New-York-style city dressing for the greybox world.

	All content is original and generic: brownstone rows with stoops and fire escapes,
	pre-war brick lofts with storefronts and rooftop water tanks, setback "deco" towers,
	glass towers, sidewalks with curbs, crosswalks, lane paint, street lamps, hydrants,
	trees, steam vents, metro entrances and bus shelters. No real names, logos or landmarks.

	Everything is deterministic (seeded) so re-running the bootstrap gives the same city,
	anchored, and placed so it never overlaps gameplay sites (the `Avoid` boxes).
]]

export type Box = { MinX: number, MaxX: number, MinZ: number, MaxZ: number }
export type Link = { A: Vector3, B: Vector3, Class: string, Width: number }
export type Style = "Downtown" | "Midtown" | "Brownstone" | "Loft" | "Docks"
export type Options = {
	Links: { Link },
	Avoid: { Box },
	Seed: number,
	StyleAt: (position: Vector3) -> Style,
}
export type Result = {
	Buildings: number,
	Parts: number,
	Lamps: number,
	-- Grid intersections (with the road half-widths along each axis); Phase 32 puts signals here.
	Intersections: { { Position: Vector3, HalfX: number, HalfZ: number, Arms: { Vector3 } } },
}

local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Tags = require(ReplicatedStorage.Shared.Config.Tags)

local CityKit = {}

local rgb = Color3.fromRGB
local GROUND_Y = 2
local ROAD_TOP = 2.2
local SIDEWALK = 12
local CURB_HEIGHT = 0.5
local FLOOR = 11

local Colors = {
	Brownstone = { rgb(110, 72, 56), rgb(96, 64, 52), rgb(128, 86, 66), rgb(84, 58, 48) },
	Brick = { rgb(142, 70, 52), rgb(120, 60, 48), rgb(158, 92, 66), rgb(104, 72, 62), rgb(170, 150, 120) },
	Stone = { rgb(196, 188, 170), rgb(176, 170, 160), rgb(150, 146, 140), rgb(210, 200, 182) },
	Glass = { rgb(70, 96, 120), rgb(58, 80, 96), rgb(92, 118, 130), rgb(64, 74, 92) },
	Awning = { rgb(26, 92, 60), rgb(150, 30, 36), rgb(24, 52, 110), rgb(30, 30, 34), rgb(170, 110, 30) },
	Trim = rgb(62, 58, 54),
	Window = rgb(38, 46, 56),
	WindowLit = rgb(255, 214, 150),
	Iron = rgb(30, 32, 34),
	Sidewalk = rgb(164, 162, 156),
	Curb = rgb(130, 128, 124),
	Paint = rgb(236, 236, 228),
	Yellow = rgb(240, 190, 40),
	Hydrant = rgb(190, 40, 30),
	LampPole = rgb(46, 64, 54),
	Leaves = rgb(70, 110, 56),
	Bark = rgb(84, 64, 48),
	Metro = rgb(32, 96, 60),
	Tank = rgb(120, 94, 70),
}

local SHOPS = {
	"DELI",
	"PIZZA",
	"BODEGA",
	"DINER",
	"BAGELS",
	"LAUNDROMAT",
	"PHARMACY",
	"HARDWARE",
	"COFFEE",
	"BOOKS",
	"FLOWERS",
	"TAILOR",
	"NOODLES",
	"BAKERY",
	"PAWN",
	"SHOES",
	"OPTICIAN",
	"GROCERY",
	"BARBER",
	"TACOS",
}

-- ── Deterministic RNG (Park–Miller) ─────────────────────────────────────

type Rng = { Next: (self: Rng) -> number, Int: (self: Rng, lo: number, hi: number) -> number, Pick: <T>(self: Rng, list: { T }) -> T }

local function newRng(seed: number): Rng
	local state = math.floor(seed) % 2147483647
	if state <= 0 then
		state += 2147483646
	end
	local rng = {} :: any
	function rng.Next(_self: Rng): number
		state = (state * 16807) % 2147483647
		return (state - 1) / 2147483646
	end
	function rng.Int(self: Rng, lo: number, hi: number): number
		return lo + math.floor(self:Next() * (hi - lo + 1))
	end
	function rng.Pick<T>(self: Rng, list: { T }): T
		return list[self:Int(1, #list)]
	end
	return rng :: Rng
end

-- ── Part helpers ───────────────────────────────────────────────────────

-- Horizontal frame at `position` whose LookVector is `look` (yaw only). Used instead of
-- CFrame.lookAt so frames are exact for axis-aligned streets in every runtime.
local function facing(position: Vector3, look: Vector3): CFrame
	return CFrame.new(position) * CFrame.Angles(0, math.atan2(-look.X, -look.Z), 0)
end

local partCount = 0

local function part(parent: Instance, name: string, size: Vector3, cframe: CFrame, color: Color3, material: Enum.Material, solid: boolean?): Part
	local p = Instance.new("Part")
	p.Name = name
	p.Anchored = true
	p.Size = size
	p.CFrame = cframe
	p.Color = color
	p.Material = material
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	if not solid then
		p.CanCollide = false
		p.CanQuery = false
		p.CanTouch = false
		p.CastShadow = false
	end
	p.Parent = parent
	partCount += 1
	return p
end

local function cylinder(parent: Instance, name: string, length: number, diameter: number, cframe: CFrame, color: Color3, material: Enum.Material, solid: boolean?): Part
	-- Cylinders run along their X axis; rotate so `length` is vertical.
	local p = part(parent, name, Vector3.new(length, diameter, diameter), cframe * CFrame.Angles(0, 0, math.pi / 2), color, material, solid)
	p.Shape = Enum.PartType.Cylinder
	return p
end

local function wedge(parent: Instance, name: string, size: Vector3, cframe: CFrame, color: Color3, material: Enum.Material): WedgePart
	local w = Instance.new("WedgePart")
	w.Name = name
	w.Anchored = true
	w.Size = size
	w.CFrame = cframe
	w.Color = color
	w.Material = material
	w.Parent = parent
	partCount += 1
	return w
end

local function label(board: BasePart, text: string, color: Color3, font: Enum.Font)
	local gui = Instance.new("SurfaceGui")
	gui.Face = Enum.NormalId.Front
	gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	gui.PixelsPerStud = 24
	gui.LightInfluence = 0.6
	gui.Parent = board
	local text_ = Instance.new("TextLabel")
	text_.Size = UDim2.fromScale(1, 1)
	text_.BackgroundTransparency = 1
	text_.Text = text
	text_.TextScaled = true
	text_.Font = font
	text_.TextColor3 = color
	text_.Parent = gui
end

local function model(parent: Instance, name: string): Model
	local m = Instance.new("Model")
	m.Name = name
	m.Parent = parent
	return m
end

local function folder(parent: Instance, name: string): Folder
	local f = Instance.new("Folder")
	f.Name = name
	f.Parent = parent
	return f
end

-- ── Overlap bookkeeping ────────────────────────────────────────────────

local function overlaps(boxes: { Box }, minX: number, maxX: number, minZ: number, maxZ: number): boolean
	for _, box in boxes do
		if minX < box.MaxX and maxX > box.MinX and minZ < box.MaxZ and maxZ > box.MinZ then
			return true
		end
	end
	return false
end

-- Axis-aligned footprint of a lot given its front-centre frame, width and depth.
local function footprint(frame: CFrame, width: number, depth: number): (number, number, number, number)
	local minX, maxX, minZ, maxZ = 1e9, -1e9, 1e9, -1e9
	for _, corner in { Vector3.new(-width / 2, 0, -2), Vector3.new(width / 2, 0, -2), Vector3.new(-width / 2, 0, depth), Vector3.new(width / 2, 0, depth) } do
		local p: Vector3 = frame * corner
		minX = math.min(minX, p.X)
		maxX = math.max(maxX, p.X)
		minZ = math.min(minZ, p.Z)
		maxZ = math.max(maxZ, p.Z)
	end
	return minX, maxX, minZ, maxZ
end

-- ── Building pieces (local frame: origin at front-bottom-centre, street towards -Z) ─

local function windowGrid(parent: Instance, frame: CFrame, width: number, floors: number, startFloor: number, columns: number, rng: Rng, litChance: number, lintels: boolean?)
	local spacing = width / columns
	for floor = startFloor, floors do
		local y = (floor - 1) * FLOOR + FLOOR * 0.55
		for column = 1, columns do
			local x = -width / 2 + spacing * (column - 0.5)
			local lit = rng:Next() < litChance
			local pane = part(parent, "Window", Vector3.new(math.min(3.6, spacing * 0.55), 5.6, 0.3), frame * CFrame.new(x, y, -0.1), if lit then Colors.WindowLit else Colors.Window, if lit then Enum.Material.Neon else Enum.Material.Glass)
			if lit then
				pane.Transparency = 0.35
			else
				pane.Reflectance = 0.18
			end
			-- Stone lintel above each window (low-rise only; keeps part counts down).
			if lintels then
				part(parent, "Lintel", Vector3.new(math.min(4.4, spacing * 0.65), 0.6, 0.5), frame * CFrame.new(x, y + 3.2, -0.2), Colors.Stone[1], Enum.Material.Limestone)
			end
		end
	end
end

local function cornice(parent: Instance, frame: CFrame, width: number, height: number, color: Color3)
	part(parent, "Cornice", Vector3.new(width + 1.6, 1.4, 2.2), frame * CFrame.new(0, height + 0.2, -0.6), color, Enum.Material.Concrete, true)
	part(parent, "CorniceBrackets", Vector3.new(width + 0.6, 1, 1.2), frame * CFrame.new(0, height - 1, -0.4), color, Enum.Material.Concrete)
end

local function fireEscape(parent: Instance, frame: CFrame, width: number, floors: number)
	local w = math.min(width * 0.55, 16)
	for floor = 2, floors do
		local y = (floor - 1) * FLOOR + 0.2
		part(parent, "FireEscapeDeck", Vector3.new(w, 0.3, 3.4), frame * CFrame.new(0, y, -1.8), Colors.Iron, Enum.Material.DiamondPlate)
		part(parent, "FireEscapeRail", Vector3.new(w, 0.25, 0.25), frame * CFrame.new(0, y + 3.2, -3.4), Colors.Iron, Enum.Material.Metal)
		if floor < floors then
			-- Diagonal stair between decks.
			local stair = CFrame.new(0, y + FLOOR / 2, -1.8) * CFrame.Angles(0, 0, math.atan2(FLOOR, w * 0.6))
			part(parent, "FireEscapeStair", Vector3.new(math.sqrt((w * 0.6) ^ 2 + FLOOR ^ 2), 0.25, 1.6), frame * stair, Colors.Iron, Enum.Material.DiamondPlate)
		end
	end
	part(parent, "FireEscapeLadder", Vector3.new(1.6, FLOOR - 1, 0.2), frame * CFrame.new(w / 2 - 1, FLOOR * 0.5 + 1, -3.4), Colors.Iron, Enum.Material.Metal)
end

local function waterTank(parent: Instance, roof: CFrame)
	for _, offset in { Vector3.new(-2.6, 0, -2.6), Vector3.new(2.6, 0, -2.6), Vector3.new(-2.6, 0, 2.6), Vector3.new(2.6, 0, 2.6) } do
		part(parent, "TankLeg", Vector3.new(0.6, 7, 0.6), roof * CFrame.new(offset + Vector3.new(0, 3.5, 0)), Colors.Iron, Enum.Material.Metal)
	end
	cylinder(parent, "WaterTank", 9, 8.5, roof * CFrame.new(0, 11.5, 0), Colors.Tank, Enum.Material.WoodPlanks, true)
	cylinder(parent, "TankRoof", 1.4, 6, roof * CFrame.new(0, 16.7, 0), Colors.Iron, Enum.Material.Metal)
	part(parent, "TankBand", Vector3.new(8.7, 0.3, 8.7), roof * CFrame.new(0, 10, 0), Colors.Iron, Enum.Material.Metal)
end

local function storefront(parent: Instance, frame: CFrame, width: number, rng: Rng)
	local awningColor = rng:Pick(Colors.Awning)
	part(parent, "ShopGlass", Vector3.new(width - 3, 7, 0.4), frame * CFrame.new(0, 4.6, -0.15), Colors.Window, Enum.Material.Glass).Reflectance = 0.25
	part(parent, "ShopDoor", Vector3.new(3.4, 7.4, 0.5), frame * CFrame.new(width / 2 - 3.5, 3.9, -0.3), Colors.Iron, Enum.Material.Metal)
	part(parent, "ShopBulkhead", Vector3.new(width - 3, 1.2, 0.6), frame * CFrame.new(0, 0.8, -0.3), Colors.Trim, Enum.Material.Granite)
	-- Sloped canvas awning.
	local awning = wedge(parent, "Awning", Vector3.new(width - 2, 2.2, 4), frame * CFrame.new(0, 9.4, -2), awningColor, Enum.Material.Fabric)
	awning.CanCollide = false
	awning.CastShadow = true
	local board = part(parent, "ShopSign", Vector3.new(width - 4, 2, 0.3), frame * CFrame.new(0, 10.4, -0.25), rgb(24, 24, 26), Enum.Material.SmoothPlastic)
	label(board, rng:Pick(SHOPS), Color3.new(1, 1, 1), Enum.Font.GothamBold)
end

local function brownstone(parent: Instance, frame: CFrame, width: number, depth: number, rng: Rng)
	local floors = rng:Int(3, 5)
	local height = floors * FLOOR + 2
	local color = rng:Pick(Colors.Brownstone)
	local m = model(parent, "Brownstone")
	part(m, "Body", Vector3.new(width, height, depth), frame * CFrame.new(0, height / 2, depth / 2), color, Enum.Material.Sandstone, true)
	part(m, "Roof", Vector3.new(width - 0.4, 0.6, depth - 0.4), frame * CFrame.new(0, height + 0.3, depth / 2), rgb(54, 54, 58), Enum.Material.Asphalt)
	cornice(m, frame, width, height, Colors.Trim)
	windowGrid(m, frame, width, floors, 2, if width > 26 then 4 else 3, rng, 0.18, true)
	-- Raised parlour: stoop with iron railings.
	local stoopX = -width / 2 + 4
	wedge(m, "Stoop", Vector3.new(5, 5, 7), frame * CFrame.new(stoopX, 2.5, -5.5), color, Enum.Material.Sandstone)
	part(m, "StoopLanding", Vector3.new(5, 5, 2), frame * CFrame.new(stoopX, 2.5, -1), color, Enum.Material.Sandstone, true)
	part(m, "FrontDoor", Vector3.new(3.6, 7, 0.4), frame * CFrame.new(stoopX, 8.5, -0.1), rgb(48, 30, 22), Enum.Material.Wood)
	for _, side in { -1, 1 } do
		part(m, "StoopRail", Vector3.new(0.25, 0.25, 8.2), frame * CFrame.new(stoopX + side * 2.6, 5.6, -3.6) * CFrame.Angles(math.rad(-35), 0, 0), Colors.Iron, Enum.Material.Metal)
	end
	-- Garden-level windows behind a low iron fence.
	part(m, "GardenWindow", Vector3.new(4, 3, 0.3), frame * CFrame.new(width / 4, 2.4, -0.1), Colors.Window, Enum.Material.Glass)
	part(m, "AreaFence", Vector3.new(width / 2 - 2, 2.4, 0.2), frame * CFrame.new(width / 4, 1.2, -4), Colors.Iron, Enum.Material.Metal)
	if rng:Next() < 0.35 then
		fireEscape(m, frame, width, floors)
	end
	return height
end

local function loft(parent: Instance, frame: CFrame, width: number, depth: number, rng: Rng, tall: boolean)
	local floors = if tall then rng:Int(6, 12) else rng:Int(4, 7)
	local height = floors * FLOOR + 2
	local m = model(parent, "Loft")
	part(m, "Body", Vector3.new(width, height, depth), frame * CFrame.new(0, height / 2, depth / 2), rng:Pick(Colors.Brick), Enum.Material.Brick, true)
	part(m, "Roof", Vector3.new(width - 0.4, 0.6, depth - 0.4), frame * CFrame.new(0, height + 0.3, depth / 2), rgb(50, 50, 54), Enum.Material.Asphalt)
	-- Stone base band + corner piers.
	part(m, "BaseBand", Vector3.new(width + 0.2, 1.2, 0.6), frame * CFrame.new(0, FLOOR + 0.4, -0.3), Colors.Stone[2], Enum.Material.Limestone)
	for _, side in { -1, 1 } do
		part(m, "Pier", Vector3.new(1.6, height, 0.8), frame * CFrame.new(side * (width / 2 - 0.8), height / 2, -0.4), Colors.Stone[3], Enum.Material.Limestone)
	end
	cornice(m, frame, width, height, Colors.Stone[1])
	storefront(m, frame, width, rng)
	windowGrid(m, frame, width, floors, 2, math.max(3, math.floor(width / 7)), rng, 0.22)
	if rng:Next() < 0.6 then
		fireEscape(m, frame, width, floors)
	end
	if rng:Next() < 0.55 then
		waterTank(m, frame * CFrame.new(rng:Int(-3, 3), height + 0.6, depth * 0.6))
	end
	-- Rooftop bulkhead.
	part(m, "Bulkhead", Vector3.new(8, 7, 8), frame * CFrame.new(-width / 4, height + 3.5, depth * 0.3), rng:Pick(Colors.Brick), Enum.Material.Brick, true)
	return height
end

-- Setback "deco" tower: three stepped tiers with stone piers and a crown.
local function decoTower(parent: Instance, frame: CFrame, width: number, depth: number, rng: Rng)
	local m = model(parent, "DecoTower")
	local stone = rng:Pick(Colors.Stone)
	local glass = rng:Pick(Colors.Glass)
	local tiers = { { 1, rng:Int(8, 12) }, { 0.78, rng:Int(5, 9) }, { 0.56, rng:Int(4, 7) } }
	local base = 0
	local tierWidth, tierDepth = width, depth
	for index, tier in tiers do
		local scale, floors = tier[1], tier[2]
		tierWidth, tierDepth = width * scale, depth * scale
		local height = floors * FLOOR
		local centre = frame * CFrame.new(0, base + height / 2, depth / 2)
		local body = part(m, `Tier{index}`, Vector3.new(tierWidth - 1, height, tierDepth - 1), centre, glass, Enum.Material.Glass, true)
		body.Reflectance = 0.2
		-- Vertical stone piers on all four faces give the classic ribbed look.
		local piers = math.max(3, math.floor(tierWidth / 9))
		for pier = 0, piers do
			local x = -tierWidth / 2 + pier * tierWidth / piers
			part(m, "Pier", Vector3.new(1.4, height, tierDepth + 0.4), centre * CFrame.new(x, 0, 0), stone, Enum.Material.Limestone, true)
		end
		for pier = 1, piers - 1 do
			local z = -tierDepth / 2 + pier * tierDepth / piers
			part(m, "SidePier", Vector3.new(tierWidth + 0.4, height, 1.4), centre * CFrame.new(0, 0, z), stone, Enum.Material.Limestone)
		end
		part(m, "Setback", Vector3.new(tierWidth + 1, 1.6, tierDepth + 1), centre * CFrame.new(0, height / 2 + 0.8, 0), stone, Enum.Material.Limestone, true)
		base += height + 1.6
	end
	-- Crown + spire with aviation light.
	local crown = frame * CFrame.new(0, base, depth / 2)
	part(m, "Crown", Vector3.new(tierWidth * 0.5, 10, tierDepth * 0.5), crown * CFrame.new(0, 5, 0), stone, Enum.Material.Limestone, true)
	part(m, "Spire", Vector3.new(1.2, 26, 1.2), crown * CFrame.new(0, 23, 0), rgb(190, 190, 196), Enum.Material.Metal)
	local beacon = part(m, "AviationLight", Vector3.new(1.2, 1.2, 1.2), crown * CFrame.new(0, 36.6, 0), rgb(255, 40, 40), Enum.Material.Neon)
	local glow = Instance.new("PointLight")
	glow.Color = rgb(255, 40, 40)
	glow.Range = 24
	glow.Brightness = 2
	glow.Parent = beacon
	-- Lobby.
	part(m, "Lobby", Vector3.new(width * 0.5, 12, 0.6), frame * CFrame.new(0, 6, -0.3), Colors.Window, Enum.Material.Glass).Reflectance = 0.3
	part(m, "Canopy", Vector3.new(width * 0.55, 0.8, 5), frame * CFrame.new(0, 12.6, -2.5), rgb(180, 160, 110), Enum.Material.Metal)
	return base + 36
end

local function glassTower(parent: Instance, frame: CFrame, width: number, depth: number, rng: Rng)
	local m = model(parent, "GlassTower")
	local floors = rng:Int(14, 26)
	local height = floors * FLOOR
	local centre = frame * CFrame.new(0, height / 2, depth / 2)
	local body = part(m, "Curtain", Vector3.new(width, height, depth), centre, rng:Pick(Colors.Glass), Enum.Material.Glass, true)
	body.Reflectance = 0.3
	for floor = 3, floors, 3 do
		part(m, "Spandrel", Vector3.new(width + 0.3, 0.8, depth + 0.3), frame * CFrame.new(0, floor * FLOOR, depth / 2), rgb(40, 44, 50), Enum.Material.Metal)
	end
	for _, side in { -1, 1 } do
		part(m, "Fin", Vector3.new(0.8, height, depth + 0.6), centre * CFrame.new(side * width / 2, 0, 0), rgb(160, 166, 174), Enum.Material.Metal)
	end
	part(m, "Mechanical", Vector3.new(width * 0.6, 8, depth * 0.6), frame * CFrame.new(0, height + 4, depth / 2), rgb(120, 124, 130), Enum.Material.Metal, true)
	part(m, "Lobby", Vector3.new(width - 4, 14, 0.6), frame * CFrame.new(0, 7, -0.4), rgb(210, 220, 228), Enum.Material.Glass).Transparency = 0.4
	return height + 8
end

local function warehouse(parent: Instance, frame: CFrame, width: number, depth: number, rng: Rng)
	local m = model(parent, "Warehouse")
	local height = rng:Int(2, 4) * FLOOR
	part(m, "Body", Vector3.new(width, height, depth), frame * CFrame.new(0, height / 2, depth / 2), rng:Pick(Colors.Brick), Enum.Material.Brick, true)
	part(m, "Roof", Vector3.new(width - 0.4, 0.6, depth - 0.4), frame * CFrame.new(0, height + 0.3, depth / 2), rgb(70, 72, 76), Enum.Material.Metal)
	part(m, "RollerDoor", Vector3.new(math.min(14, width - 6), 10, 0.4), frame * CFrame.new(0, 5, -0.1), rgb(110, 116, 120), Enum.Material.Metal)
	windowGrid(m, frame, width, math.floor(height / FLOOR), 2, math.max(2, math.floor(width / 9)), rng, 0.05)
	local board = part(m, "PaintedSign", Vector3.new(width * 0.7, 3, 0.2), frame * CFrame.new(0, height - 2.4, -0.15), rgb(220, 214, 200), Enum.Material.SmoothPlastic)
	label(board, rng:Pick({ "STORAGE", "FREIGHT", "COLD STORE", "PRINTWORKS", "MACHINE SHOP", "TEXTILES" }), rgb(40, 40, 44), Enum.Font.Oswald)
	return height
end

-- ── Street furniture (frame: on the sidewalk, facing the road at -Z) ───

local function lamp(parent: Instance, position: Vector3, toRoad: Vector3, lit: boolean)
	local m = model(parent, "StreetLamp")
	local frame = facing(position, toRoad)
	cylinder(m, "Pole", 17, 0.7, frame * CFrame.new(0, 8.5, 0), Colors.LampPole, Enum.Material.Metal, true)
	cylinder(m, "Base", 1.6, 1.3, frame * CFrame.new(0, 0.8, 0), Colors.LampPole, Enum.Material.Metal)
	part(m, "Arm", Vector3.new(0.4, 0.4, 6), frame * CFrame.new(0, 16.6, -3), Colors.LampPole, Enum.Material.Metal)
	local head = part(m, "Head", Vector3.new(1.6, 0.6, 2.6), frame * CFrame.new(0, 16.3, -6), rgb(255, 236, 200), Enum.Material.Neon)
	if lit then
		local spot = Instance.new("SpotLight")
		spot.Face = Enum.NormalId.Bottom
		spot.Angle = 120
		spot.Range = 38
		spot.Brightness = 1.6
		spot.Color = rgb(255, 222, 176)
		spot.Shadows = false
		spot.Parent = head
	end
	return m
end

local function hydrant(parent: Instance, position: Vector3)
	cylinder(parent, "Hydrant", 2.4, 1, CFrame.new(position + Vector3.new(0, 1.2, 0)), Colors.Hydrant, Enum.Material.Metal, true)
	cylinder(parent, "HydrantCap", 0.5, 1.3, CFrame.new(position + Vector3.new(0, 2.5, 0)), Colors.Hydrant, Enum.Material.Metal)
	part(parent, "HydrantNozzle", Vector3.new(1.8, 0.45, 0.45), CFrame.new(position + Vector3.new(0, 1.6, 0)), Colors.Hydrant, Enum.Material.Metal)
end

local function tree(parent: Instance, position: Vector3, rng: Rng)
	local m = model(parent, "StreetTree")
	part(m, "TreePit", Vector3.new(4.5, 0.1, 4.5), CFrame.new(position + Vector3.new(0, 0.05, 0)), rgb(70, 52, 38), Enum.Material.Ground)
	cylinder(m, "Trunk", 10, 0.9, CFrame.new(position + Vector3.new(0, 5, 0)), Colors.Bark, Enum.Material.Wood, true)
	local size = 9 + rng:Int(0, 4)
	for index = 1, 3 do
		local offset = Vector3.new(rng:Int(-2, 2), 10 + index * 1.6, rng:Int(-2, 2))
		local crown = part(m, "Canopy", Vector3.new(size, size * 0.75, size), CFrame.new(position + offset), Colors.Leaves:Lerp(rgb(50, 90, 44), rng:Next()), Enum.Material.Grass)
		crown.Shape = Enum.PartType.Ball
	end
end

local function trashCan(parent: Instance, position: Vector3)
	cylinder(parent, "TrashCan", 3, 2, CFrame.new(position + Vector3.new(0, 1.5, 0)), rgb(40, 70, 52), Enum.Material.DiamondPlate, true)
end

local function newsBox(parent: Instance, position: Vector3, yaw: number)
	part(parent, "NewsBox", Vector3.new(1.8, 3.4, 1.6), CFrame.new(position + Vector3.new(0, 1.7, 0)) * CFrame.Angles(0, yaw, 0), rgb(30, 70, 150), Enum.Material.Metal, true)
end

local function steamVent(parent: Instance, position: Vector3)
	local cover = cylinder(parent, "Manhole", 0.12, 3.2, CFrame.new(position + Vector3.new(0, 0.06, 0)), rgb(44, 44, 46), Enum.Material.DiamondPlate)
	local steam = Instance.new("ParticleEmitter")
	steam.Name = "Steam"
	steam.Rate = 6
	steam.Lifetime = NumberRange.new(3, 5)
	steam.Speed = NumberRange.new(3, 6)
	steam.SpreadAngle = Vector2.new(12, 12)
	steam.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 2), NumberSequenceKeypoint.new(1, 10) })
	steam.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.55), NumberSequenceKeypoint.new(1, 1) })
	steam.Color = ColorSequence.new(rgb(230, 230, 232))
	steam.LightInfluence = 1
	steam.Acceleration = Vector3.new(1, 2, 0)
	steam.Parent = cover
end

local function metroEntrance(parent: Instance, position: Vector3, along: Vector3)
	local m = model(parent, "MetroEntrance")
	local frame = facing(position, along)
	part(m, "Stairwell", Vector3.new(6, 0.2, 12), frame * CFrame.new(0, 0.12, 0), rgb(20, 20, 22), Enum.Material.Slate)
	for _, side in { -1, 1 } do
		part(m, "Railing", Vector3.new(0.3, 3.4, 12), frame * CFrame.new(side * 3.1, 1.7, 0), Colors.Metro, Enum.Material.Metal, true)
		cylinder(m, "LampPost", 7, 0.4, frame * CFrame.new(side * 3.1, 3.5, -6), Colors.Metro, Enum.Material.Metal)
		local globe = part(m, "Globe", Vector3.new(1.4, 1.4, 1.4), frame * CFrame.new(side * 3.1, 7.4, -6), rgb(120, 230, 140), Enum.Material.Neon)
		globe.Shape = Enum.PartType.Ball
	end
	part(m, "BackRail", Vector3.new(6.4, 3.4, 0.3), frame * CFrame.new(0, 1.7, 6), Colors.Metro, Enum.Material.Metal, true)
	local board = part(m, "MetroSign", Vector3.new(6, 1.6, 0.3), frame * CFrame.new(0, 3.8, 6), rgb(20, 20, 22), Enum.Material.SmoothPlastic)
	board.CFrame *= CFrame.Angles(0, math.pi, 0)
	label(board, "METRO", Color3.new(1, 1, 1), Enum.Font.GothamBold)
end

local function busShelter(parent: Instance, position: Vector3, toRoad: Vector3)
	local m = model(parent, "BusShelter")
	local frame = facing(position, toRoad)
	part(m, "Roof", Vector3.new(12, 0.4, 5), frame * CFrame.new(0, 8, 0), rgb(60, 64, 70), Enum.Material.Metal, true)
	part(m, "BackPane", Vector3.new(12, 7.4, 0.2), frame * CFrame.new(0, 4.2, 2.3), rgb(200, 220, 230), Enum.Material.Glass).Transparency = 0.6
	for _, x in { -5.9, 5.9 } do
		part(m, "Post", Vector3.new(0.3, 8, 0.3), frame * CFrame.new(x, 4, 2.3), rgb(60, 64, 70), Enum.Material.Metal, true)
	end
	part(m, "Bench", Vector3.new(8, 0.4, 1.4), frame * CFrame.new(0, 1.8, 1.4), rgb(80, 84, 90), Enum.Material.Metal, true)
	local ad = part(m, "AdPanel", Vector3.new(4, 6, 0.4), frame * CFrame.new(-5.9, 4.2, 0), rgb(240, 240, 236), Enum.Material.Neon)
	ad.Transparency = 0.15
end

-- ── Streets ────────────────────────────────────────────────────────────

local function key(position: Vector3): string
	return `{math.floor(position.X + 0.5)},{math.floor(position.Z + 0.5)}`
end

-- Public: builds the whole city. Returns stats and the intersection list.
function CityKit.Build(parent: Instance, options: Options): Result
	partCount = 0
	local rng = newRng(options.Seed)
	local city = folder(parent, "City")
	local streets = folder(city, "Streets")
	local furniture = folder(city, "Furniture")
	local buildings = folder(city, "Buildings")
	local avoid = options.Avoid
	local placed: { Box } = {}
	local lamps = 0
	local buildingCount = 0

	-- Node table: half road widths along each axis + arms.
	type NodeInfo = { Position: Vector3, HalfX: number, HalfZ: number, Arms: { Vector3 }, Grid: boolean }
	local nodeInfo: { [string]: NodeInfo } = {}
	local function info(position: Vector3): NodeInfo
		local k = key(position)
		local existing = nodeInfo[k]
		if existing then
			return existing
		end
		local created: NodeInfo = { Position = position, HalfX = 0, HalfZ = 0, Arms = {}, Grid = false }
		nodeInfo[k] = created
		return created
	end
	local gridLinks: { Link } = {}
	for _, link in options.Links do
		local delta = link.B - link.A
		local alongX = math.abs(delta.Z) < 0.5
		local alongZ = math.abs(delta.X) < 0.5
		if (alongX or alongZ) and math.abs(delta.Y) < 0.5 then
			for _, ends in { { link.A, link.B }, { link.B, link.A } } do
				local node = info(ends[1])
				if alongX then
					node.HalfX = math.max(node.HalfX, link.Width / 2)
				else
					node.HalfZ = math.max(node.HalfZ, link.Width / 2)
				end
				table.insert(node.Arms, (ends[2] - ends[1]).Unit)
			end
			if link.Class == "Street" or link.Class == "Arterial" then
				table.insert(gridLinks, link)
				info(link.A).Grid = true
				info(link.B).Grid = true
			end
		end
	end

	local function paint(name: string, size: Vector3, cframe: CFrame, color: Color3)
		part(streets, name, size, cframe, color, Enum.Material.SmoothPlastic).CanQuery = false
	end

	-- Intersections: crosswalks, stop lines and sidewalk corner squares.
	local intersections: { { Position: Vector3, HalfX: number, HalfZ: number, Arms: { Vector3 } } } = {}
	for _, node in nodeInfo do
		if not node.Grid then
			continue
		end
		local p = Vector3.new(node.Position.X, ROAD_TOP, node.Position.Z)
		if #node.Arms >= 3 then
			table.insert(intersections, { Position = p, HalfX = node.HalfX, HalfZ = node.HalfZ, Arms = node.Arms })
		end
		for _, arm in node.Arms do
			local alongX = math.abs(arm.X) > 0.5
			local roadHalf = if alongX then node.HalfX else node.HalfZ
			local crossHalf = if alongX then node.HalfZ else node.HalfX
			if roadHalf > 20.5 then
				continue -- highway approach: no crosswalk
			end
			local frame = facing(p, arm)
			local walkCentre = crossHalf + 5
			for offset = -roadHalf + 2, roadHalf - 2, 3.2 do
				paint("Zebra", Vector3.new(1.8, 0.06, 7), frame * CFrame.new(offset, 0.05, -walkCentre), Colors.Paint)
			end
			-- Stop line across the inbound (right-hand) half, behind the crosswalk.
			paint("StopLine", Vector3.new(roadHalf - 1, 0.06, 1.2), frame * CFrame.new(-roadHalf / 2, 0.05, -(walkCentre + 5.5)), Colors.Paint)
		end
		-- Sidewalk corners.
		if node.HalfX > 0 and node.HalfZ > 0 then
			for _, sx in { -1, 1 } do
				for _, sz in { -1, 1 } do
					local cx = node.Position.X + sx * (node.HalfZ + SIDEWALK / 2)
					local cz = node.Position.Z + sz * (node.HalfX + SIDEWALK / 2)
					if not overlaps(avoid, cx - SIDEWALK / 2, cx + SIDEWALK / 2, cz - SIDEWALK / 2, cz + SIDEWALK / 2) then
						part(streets, "SidewalkCorner", Vector3.new(SIDEWALK, CURB_HEIGHT + 0.2, SIDEWALK), CFrame.new(cx, GROUND_Y + (CURB_HEIGHT + 0.2) / 2, cz), Colors.Sidewalk, Enum.Material.Pavement, true)
					end
				end
			end
		end
	end

	-- Links: lane paint, sidewalks, furniture and building lots.
	local function nodeHalf(position: Vector3, alongX: boolean): number
		local node = nodeInfo[key(position)]
		if not node then
			return 0
		end
		return if alongX then node.HalfZ else node.HalfX
	end

	for linkIndex, link in gridLinks do
		local a, b = link.A, link.B
		local direction = (b - a).Unit
		local alongX = math.abs(direction.X) > 0.5
		local length = (b - a).Magnitude
		local half = link.Width / 2
		local startClear = nodeHalf(a, alongX)
		local endClear = nodeHalf(b, alongX)
		local frame = facing(Vector3.new(a.X, ROAD_TOP, a.Z), direction)

		-- Lane paint (between crosswalks).
		local paintFrom, paintTo = startClear + 18, length - endClear - 18
		if paintTo > paintFrom then
			local mid = (paintFrom + paintTo) / 2
			for _, offset in { -0.5, 0.5 } do
				paint("CentreLine", Vector3.new(0.35, 0.06, paintTo - paintFrom), frame * CFrame.new(offset, 0.05, -mid), Colors.Yellow)
			end
			if link.Class == "Arterial" then
				for _, offset in { -half / 2, half / 2 } do
					for distance = paintFrom + 5, paintTo - 5, 30 do
						paint("LaneDash", Vector3.new(0.4, 0.06, 10), frame * CFrame.new(offset, 0.05, -distance), Colors.Paint)
					end
				end
			end
			-- A manhole or steam vent per block.
			local ventAt = paintFrom + rng:Next() * (paintTo - paintFrom)
			local ventPos = (frame * CFrame.new(rng:Int(-6, 6), 0, -ventAt)).Position
			if rng:Next() < 0.45 then
				steamVent(streets, ventPos)
			else
				cylinder(streets, "Manhole", 0.12, 3.2, CFrame.new(ventPos + Vector3.new(0, 0.06, 0)), rgb(44, 44, 46), Enum.Material.DiamondPlate)
			end
		end

		for _, side in { -1, 1 } do
			-- Side vector: +1 = right of travel A→B.
			local right = Vector3.new(-direction.Z, 0, direction.X) * side
			local toRoad = -right
			local walkFrom, walkTo = startClear + SIDEWALK, length - endClear - SIDEWALK
			if walkTo <= walkFrom then
				continue
			end
			local walkCentreOffset = half + SIDEWALK / 2
			-- Sidewalk in ≤ 40-stud chunks so gameplay sites (driveways, lots) punch gaps.
			local chunks = math.ceil((walkTo - walkFrom) / 40)
			local chunkLength = (walkTo - walkFrom) / chunks
			local walkable: { boolean } = {}
			for chunk = 1, chunks do
				local distance = walkFrom + (chunk - 0.5) * chunkLength
				local centre = a + direction * distance + right * walkCentreOffset
				local sizeX = if alongX then chunkLength else SIDEWALK
				local sizeZ = if alongX then SIDEWALK else chunkLength
				local blocked = overlaps(avoid, centre.X - sizeX / 2, centre.X + sizeX / 2, centre.Z - sizeZ / 2, centre.Z + sizeZ / 2)
				walkable[chunk] = not blocked
				if not blocked then
					part(streets, "Sidewalk", Vector3.new(sizeX, CURB_HEIGHT + 0.2, sizeZ), CFrame.new(centre.X, GROUND_Y + (CURB_HEIGHT + 0.2) / 2, centre.Z), Colors.Sidewalk, Enum.Material.Pavement, true)
					local curbCentre = a + direction * distance + right * (half + 0.4)
					part(streets, "Curb", Vector3.new(if alongX then chunkLength else 0.8, CURB_HEIGHT + 0.3, if alongX then 0.8 else chunkLength), CFrame.new(curbCentre.X, GROUND_Y + (CURB_HEIGHT + 0.3) / 2, curbCentre.Z), Colors.Curb, Enum.Material.Concrete, true)
				end
			end
			local function onWalk(distance: number): boolean
				local chunk = math.clamp(math.floor((distance - walkFrom) / chunkLength) + 1, 1, chunks)
				return walkable[chunk] == true
			end
			local surface = GROUND_Y + CURB_HEIGHT + 0.2

			-- Furniture: lamps every 45 studs at the curb, trees between, plus a few extras.
			local lampIndex = 0
			for distance = walkFrom + 10, walkTo - 6, 45 do
				if onWalk(distance) then
					lampIndex += 1
					local spot = a + direction * distance + right * (half + 2)
					lamp(furniture, Vector3.new(spot.X, surface, spot.Z), toRoad, lampIndex % 2 == 1)
					lamps += 1
				end
				local treeAt = distance + 22
				if treeAt < walkTo - 8 and onWalk(treeAt) and rng:Next() < 0.7 then
					local spot = a + direction * treeAt + right * (half + 3.5)
					tree(furniture, Vector3.new(spot.X, surface, spot.Z), rng)
				end
			end
			if onWalk(walkFrom + 4) then
				local spot = a + direction * (walkFrom + 4) + right * (half + 2)
				hydrant(furniture, Vector3.new(spot.X, surface, spot.Z))
			end
			if onWalk(walkTo - 4) and rng:Next() < 0.6 then
				local spot = a + direction * (walkTo - 4) + right * (half + 2.5)
				trashCan(furniture, Vector3.new(spot.X, surface, spot.Z))
				newsBox(furniture, Vector3.new(spot.X, surface, spot.Z) + direction * 3, math.atan2(toRoad.X, toRoad.Z))
			end
			if link.Class == "Arterial" and side == 1 and (linkIndex % 3 == 0) and onWalk(walkFrom + 14) then
				local spot = a + direction * (walkFrom + 14) + right * (half + SIDEWALK - 4)
				metroEntrance(furniture, Vector3.new(spot.X, surface, spot.Z), direction)
			elseif link.Class == "Arterial" and side == -1 and (linkIndex % 4 == 1) and onWalk((walkFrom + walkTo) / 2) then
				local spot = a + direction * ((walkFrom + walkTo) / 2) + right * (half + SIDEWALK - 3)
				busShelter(furniture, Vector3.new(spot.X, surface, spot.Z), toRoad)
			end

			-- Building lots along the back of the sidewalk.
			local frontOffset = half + SIDEWALK
			local cursor = walkFrom - SIDEWALK + 2
			local limit = walkTo + SIDEWALK - 2
			while cursor < limit - 18 do
				local probe = a + direction * cursor
				local style = options.StyleAt(probe)
				local width = if style == "Downtown"
					then rng:Int(44, 64)
					elseif style == "Midtown" then rng:Int(30, 48)
					elseif style == "Docks" then rng:Int(40, 60)
					elseif style == "Brownstone" then rng:Int(20, 26)
					else rng:Int(26, 40)
				width = math.min(width, limit - cursor)
				local depth = if style == "Downtown" then rng:Int(50, 70) elseif style == "Brownstone" then rng:Int(36, 44) else rng:Int(40, 60)
				local centreAlong = cursor + width / 2
				local front = a + direction * centreAlong + right * frontOffset
				local lotFrame = facing(Vector3.new(front.X, GROUND_Y, front.Z), -right)
				local minX, maxX, minZ, maxZ = footprint(lotFrame, width, depth)
				if width >= 18 and not overlaps(avoid, minX - 4, maxX + 4, minZ - 4, maxZ + 4) and not overlaps(placed, minX + 0.2, maxX - 0.2, minZ + 2.2, maxZ - 0.2) then
					table.insert(placed, { MinX = minX, MaxX = maxX, MinZ = minZ, MaxZ = maxZ })
					buildingCount += 1
					local roll = rng:Next()
					if style == "Downtown" then
						if roll < 0.45 then
							decoTower(buildings, lotFrame, width, depth, rng)
						elseif roll < 0.85 then
							glassTower(buildings, lotFrame, width, depth, rng)
						else
							loft(buildings, lotFrame, width, depth, rng, true)
						end
					elseif style == "Midtown" then
						if roll < 0.2 then
							decoTower(buildings, lotFrame, width, depth, rng)
						else
							loft(buildings, lotFrame, width, depth, rng, roll < 0.6)
						end
					elseif style == "Brownstone" then
						if roll < 0.8 then
							brownstone(buildings, lotFrame, width, depth, rng)
						else
							loft(buildings, lotFrame, width, depth, rng, false)
						end
					elseif style == "Docks" then
						warehouse(buildings, lotFrame, width, depth, rng)
					else
						loft(buildings, lotFrame, width, depth, rng, false)
					end
					cursor += width
				else
					cursor += 6
				end
			end
		end
	end

	return { Buildings = buildingCount, Parts = partCount, Lamps = lamps, Intersections = intersections }
end

-- ── Traffic signals (Phase 32) ─────────────────────────────────────────

export type Junction = { Position: Vector3, HalfX: number, HalfZ: number, Arms: { Vector3 } }

local LAMP_OFF: { [string]: Color3 } = {
	Red = rgb(70, 18, 16),
	Yellow = rgb(74, 58, 14),
	Green = rgb(14, 60, 34),
}

local function signalHead(parent: Instance, frame: CFrame, nodeId: number, axis: string)
	local m = model(parent, "SignalHead")
	part(m, "Housing", Vector3.new(1.7, 5, 1.4), frame, rgb(36, 36, 30), Enum.Material.Metal)
	part(m, "Backplate", Vector3.new(2.8, 6, 0.15), frame * CFrame.new(0, 0, 0.8), rgb(14, 14, 14), Enum.Material.SmoothPlastic)
	for index, lampName in { "Red", "Yellow", "Green" } do
		local lens = part(m, lampName, Vector3.new(1.15, 1.15, 1.15), frame * CFrame.new(0, 3 - index * 1.55 + 0.1, -0.62), LAMP_OFF[lampName], Enum.Material.SmoothPlastic)
		lens.Shape = Enum.PartType.Ball
		part(m, "Visor", Vector3.new(1.4, 0.15, 0.9), frame * CFrame.new(0, 3 - index * 1.55 + 0.8, -1.05), rgb(36, 36, 30), Enum.Material.Metal)
	end
	m.PrimaryPart = m:FindFirstChild("Housing") :: BasePart
	CollectionService:AddTag(m, Tags.TrafficSignal)
	m:SetAttribute("NodeId", nodeId)
	m:SetAttribute("Axis", axis)
end

-- Builds a signal pole + mast arm per approach and an invisible junction box per node.
-- `nodeIdAt` maps a junction position to its RoadGraph NodeId. Returns the head count.
function CityKit.BuildSignals(parent: Instance, junctions: { Junction }, nodeIdAt: (position: Vector3) -> number?): number
	local signals = folder(parent, "TrafficSignals")
	local heads = 0
	for _, junction in junctions do
		local nodeId = nodeIdAt(junction.Position)
		if not nodeId then
			continue
		end
		local p = junction.Position
		local box = part(signals, `Junction{nodeId}`, Vector3.new(junction.HalfZ * 2, 12, junction.HalfX * 2), CFrame.new(p.X, p.Y + 6, p.Z), Colors.Paint, Enum.Material.SmoothPlastic)
		box.Transparency = 1
		CollectionService:AddTag(box, Tags.SignalJunction)
		box:SetAttribute("NodeId", nodeId)
		box:SetAttribute("HalfX", junction.HalfX)
		box:SetAttribute("HalfZ", junction.HalfZ)
		for _, arm in junction.Arms do
			local alongX = math.abs(arm.X) > 0.5
			local axis = if alongX then "X" else "Z"
			local roadHalf = if alongX then junction.HalfX else junction.HalfZ
			local crossHalf = if alongX then junction.HalfZ else junction.HalfX
			-- Right-hand side for traffic arriving along -arm.
			local rightIn = -Vector3.new(-arm.Z, 0, arm.X)
			local base = Vector3.new(p.X, GROUND_Y + CURB_HEIGHT + 0.2, p.Z) + arm * (crossHalf + 12) + rightIn * (roadHalf + 3)
			local m = model(signals, "SignalPole")
			cylinder(m, "Pole", 19, 0.9, CFrame.new(base + Vector3.new(0, 9.5, 0)), rgb(60, 62, 58), Enum.Material.Metal, true)
			local mastLength = roadHalf + 1
			local mastCentre = base - rightIn * (mastLength / 2) + Vector3.new(0, 18.4, 0)
			part(m, "Mast", if alongX then Vector3.new(0.6, 0.6, mastLength) else Vector3.new(mastLength, 0.6, 0.6), CFrame.new(mastCentre), rgb(60, 62, 58), Enum.Material.Metal)
			local over = base - rightIn * (roadHalf / 2 + 3) + Vector3.new(0, 15.4, 0)
			signalHead(m, facing(over, arm), nodeId, axis)
			signalHead(m, facing(base + Vector3.new(0, 10, 0) + arm * 0.9, arm), nodeId, axis)
			-- Pedestrian push-button box (dressing).
			part(m, "PushButton", Vector3.new(0.6, 0.9, 0.4), CFrame.new(base + Vector3.new(0, 4, 0) + arm * 0.6), rgb(200, 170, 40), Enum.Material.Metal)
			heads += 2
		end
	end
	return heads
end

-- Collects axis-aligned XZ boxes for every BasePart under `roots`, skipping huge volumes.
function CityKit.CollectAvoid(roots: { Instance }, maxSpan: number): { Box }
	local boxes: { Box } = {}
	for _, rootInstance in roots do
		for _, descendant in rootInstance:GetDescendants() do
			if descendant:IsA("BasePart") then
				local cf, size = descendant.CFrame, descendant.Size
				local ex = math.abs(cf.RightVector.X) * size.X + math.abs(cf.UpVector.X) * size.Y + math.abs(cf.LookVector.X) * size.Z
				local ez = math.abs(cf.RightVector.Z) * size.X + math.abs(cf.UpVector.Z) * size.Y + math.abs(cf.LookVector.Z) * size.Z
				if ex <= maxSpan and ez <= maxSpan then
					local p = cf.Position
					table.insert(boxes, { MinX = p.X - ex / 2, MaxX = p.X + ex / 2, MinZ = p.Z - ez / 2, MaxZ = p.Z + ez / 2 })
				end
			end
		end
	end
	return boxes
end

return CityKit
