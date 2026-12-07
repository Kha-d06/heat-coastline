--!strict
--[[
	VehicleFactory — builds a drivable greybox vehicle from a VehicleDefinition.

	Contract with the client chassis/visual component (names matter):
		Model (PrimaryPart = Chassis)
		├ Chassis      : Part, collides, carries all mass
		├ Body/Cabin   : welded cosmetic parts (Massless)
		├ Wheel<FL|FR|RL|RR> : Massless non-colliding cylinders, Weld "Axle" to Chassis
		├ Chassis.Attachment "Wheel<..>" : suspension mount points
		├ DriverSeat / Seat<n> : Seats (CanTouch false → prompt-only sitting)
		├ Headlights / Taillights : Neon parts with SpotLight
		└ LightBar (police)
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Customization = require(ReplicatedStorage.Shared.Config.Customization)
local Cosmetics = require(ReplicatedStorage.Shared.Config.Cosmetics)
local Vehicles = require(ReplicatedStorage.Shared.Config.Vehicles)

type Definition = Vehicles.VehicleDefinition

local VehicleFactory = {}

local function weld(part: BasePart, to: BasePart)
	local constraint = Instance.new("WeldConstraint")
	constraint.Part0 = to
	constraint.Part1 = part
	constraint.Parent = part
end

local function part(name: string, size: Vector3, cframe: CFrame, color: Color3, material: Enum.Material, parent: Instance): Part
	local p = Instance.new("Part")
	p.Name = name
	p.Size = size
	p.CFrame = cframe
	p.Color = color
	p.Material = material
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.CanCollide = false
	p.CanTouch = false
	p.Massless = true
	p.Parent = parent
	return p
end

function VehicleFactory.Build(definition: Definition, colorName: string, plate: string, at: CFrame): Model
	local model = Instance.new("Model")
	model.Name = definition.Id
	local color = Vehicles.Colors[colorName] or Vehicles.Colors.Pearl
	local h = definition.Handling
	local body = definition.BodySize

	-- Chassis rides at wheel radius + rest length above ground (cars only).
	local isCar = definition.Kind == "Car"
	local rideHeight = if isCar then h.WheelRadius + h.SuspensionRest * 0.5 + body.Y / 2 else body.Y / 2 + 0.5
	local base = at * CFrame.new(0, rideHeight, 0)

	local chassis = Instance.new("Part")
	chassis.Name = "Chassis"
	chassis.Size = body
	chassis.CFrame = base
	chassis.Color = color
	chassis.Material = Enum.Material.SmoothPlastic
	chassis.TopSurface = Enum.SurfaceType.Smooth
	chassis.BottomSurface = Enum.SurfaceType.Smooth
	chassis.CustomPhysicalProperties = PhysicalProperties.new(definition.Density, 0.3, 0.2, 1, 1)
	chassis.Parent = model
	model.PrimaryPart = chassis

	local cabinOffset = CFrame.new(0, body.Y / 2 + definition.CabinSize.Y / 2, body.Z * 0.04)
	local cabin = part("Cabin", definition.CabinSize, base * cabinOffset, Color3.fromRGB(18, 20, 30), Enum.Material.Glass, model)
	cabin.Transparency = 0.35
	cabin.CanCollide = true
	weld(cabin, chassis)

	-- Wheels + suspension mounts.
	local halfX = body.X / 2 - 0.2
	local halfZ = body.Z / 2 - h.WheelRadius - 0.4
	local mounts: { [string]: Vector3 } = {
		WheelFL = Vector3.new(-halfX, -body.Y / 2, -halfZ),
		WheelFR = Vector3.new(halfX, -body.Y / 2, -halfZ),
		WheelRL = Vector3.new(-halfX, -body.Y / 2, halfZ),
		WheelRR = Vector3.new(halfX, -body.Y / 2, halfZ),
	}
	if not isCar then
		table.clear(mounts)
	end
	for name, offset in mounts do
		local attachment = Instance.new("Attachment")
		attachment.Name = name
		attachment.Position = offset
		attachment.Parent = chassis

		local wheel = part(
			name,
			Vector3.new(1.1, h.WheelRadius * 2, h.WheelRadius * 2),
			base * CFrame.new(offset - Vector3.new(0, h.SuspensionRest * 0.5, 0)),
			Color3.fromRGB(22, 22, 26),
			Enum.Material.SmoothPlastic,
			model
		)
		wheel.Shape = Enum.PartType.Cylinder
		local axle = Instance.new("Weld")
		axle.Name = "Axle"
		axle.Part0 = chassis
		axle.Part1 = wheel
		axle.C0 = CFrame.new(offset - Vector3.new(0, h.SuspensionRest * 0.5, 0))
		axle.Parent = wheel
	end

	if definition.Kind == "Helicopter" then
		local mast = part("Mast", Vector3.new(0.6, 1.2, 0.6), base * cabinOffset * CFrame.new(0, definition.CabinSize.Y / 2 + 0.6, 0), Color3.fromRGB(30, 30, 36), Enum.Material.Metal, model)
		weld(mast, chassis)
		local rotor = part("Rotor", Vector3.new(26, 0.2, 1.2), mast.CFrame * CFrame.new(0, 0.7, 0), Color3.fromRGB(25, 25, 30), Enum.Material.Metal, model)
		local rotorWeld = Instance.new("Weld")
		rotorWeld.Name = "RotorWeld"
		rotorWeld.Part0 = chassis
		rotorWeld.Part1 = rotor
		rotorWeld.C0 = chassis.CFrame:ToObjectSpace(rotor.CFrame)
		rotorWeld.Parent = rotor
		local boom = part("TailBoom", Vector3.new(0.8, 0.8, body.Z * 0.6), base * CFrame.new(0, body.Y * 0.2, body.Z * 0.75), color, Enum.Material.SmoothPlastic, model)
		weld(boom, chassis)
		local skid = part("Skids", Vector3.new(body.X + 1, 0.3, body.Z * 0.8), base * CFrame.new(0, -body.Y / 2 - 0.6, 0), Color3.fromRGB(30, 30, 36), Enum.Material.Metal, model)
		skid.CanCollide = true
		weld(skid, chassis)
	elseif definition.Kind == "Boat" then
		local bow = part("Bow", Vector3.new(body.X * 0.8, body.Y, body.X * 0.8), base * CFrame.new(0, 0, -body.Z / 2 - body.X * 0.25) * CFrame.Angles(0, math.rad(45), 0), color, Enum.Material.SmoothPlastic, model)
		bow.CanCollide = true
		weld(bow, chassis)
	end

	-- Seats: driver front-left, then passengers.
	local seatSpots = {
		Vector3.new(-body.X * 0.22, body.Y / 2 + 0.4, -body.Z * 0.05),
		Vector3.new(body.X * 0.22, body.Y / 2 + 0.4, -body.Z * 0.05),
		Vector3.new(-body.X * 0.22, body.Y / 2 + 0.4, body.Z * 0.18),
		Vector3.new(body.X * 0.22, body.Y / 2 + 0.4, body.Z * 0.18),
	}
	for index = 1, math.min(definition.Seats, #seatSpots) do
		local seat = Instance.new("Seat")
		seat.Name = if index == 1 then "DriverSeat" else `Seat{index}`
		seat.Size = Vector3.new(2, 0.6, 2)
		seat.CFrame = base * CFrame.new(seatSpots[index])
		seat.Transparency = 1
		seat.CanCollide = false
		seat.CanTouch = false
		seat.Massless = true
		seat.Parent = model
		weld(seat, chassis)
	end

	-- Lights.
	local front = -body.Z / 2
	local headlights = part(
		"Headlights",
		Vector3.new(body.X * 0.8, 0.4, 0.2),
		base * CFrame.new(0, body.Y * 0.15, front - 0.05),
		Color3.fromRGB(255, 248, 230),
		Enum.Material.Neon,
		model
	)
	headlights.Transparency = 0.6
	weld(headlights, chassis)
	local spot = Instance.new("SpotLight")
	spot.Name = "Beam"
	spot.Face = Enum.NormalId.Front
	spot.Range = 60
	spot.Angle = 70
	spot.Brightness = 3
	spot.Enabled = false
	spot.Parent = headlights

	local taillights = part(
		"Taillights",
		Vector3.new(body.X * 0.8, 0.35, 0.2),
		base * CFrame.new(0, body.Y * 0.15, -front + 0.05),
		Color3.fromRGB(255, 30, 50),
		Enum.Material.Neon,
		model
	)
	weld(taillights, chassis)

	-- Underglow strip for the neon-night look.
	local glow = part("Underglow", Vector3.new(body.X * 0.9, 0.1, body.Z * 0.85), base * CFrame.new(0, -body.Y / 2 - 0.05, 0), color, Enum.Material.Neon, model)
	glow.Transparency = 0.4
	weld(glow, chassis)

	if definition.Siren then
		local bar = part(
			"LightBar",
			Vector3.new(definition.CabinSize.X * 0.8, 0.4, 1),
			base * cabinOffset * CFrame.new(0, definition.CabinSize.Y / 2 + 0.2, 0),
			Color3.fromRGB(30, 30, 40),
			Enum.Material.SmoothPlastic,
			model
		)
		weld(bar, chassis)
		for index, lightColor in { Color3.fromRGB(255, 30, 40), Color3.fromRGB(40, 90, 255) } do
			local lamp = part(
				if index == 1 then "LampRed" else "LampBlue",
				Vector3.new(definition.CabinSize.X * 0.35, 0.35, 0.8),
				bar.CFrame * CFrame.new((index - 1.5) * definition.CabinSize.X * 0.4, 0.2, 0),
				lightColor,
				Enum.Material.Neon,
				model
			)
			lamp.Transparency = 0.7
			weld(lamp, chassis)
			local light = Instance.new("PointLight")
			light.Color = lightColor
			light.Range = 24
			light.Brightness = 4
			light.Enabled = false
			light.Parent = lamp
		end
	end

	-- Plate.
	local plateGui = Instance.new("SurfaceGui")
	plateGui.Name = "PlateGui"
	plateGui.Face = Enum.NormalId.Back
	plateGui.CanvasSize = Vector2.new(200, 60)
	plateGui.Parent = taillights
	local plateLabel = Instance.new("TextLabel")
	plateLabel.Name = "Plate"
	plateLabel.Size = UDim2.fromScale(1, 1)
	plateLabel.BackgroundColor3 = Color3.fromRGB(240, 240, 240)
	plateLabel.TextScaled = true
	plateLabel.Font = Enum.Font.GothamBold
	plateLabel.Text = plate
	plateLabel.Parent = plateGui

	model:SetAttribute("Model", definition.Id)
	model:SetAttribute("Color", colorName)
	model:SetAttribute("Plate", plate)
	return model
end

function VehicleFactory.Recolor(model: Model, colorName: string)
	local color = Vehicles.Colors[colorName]
	if not color then
		return
	end
	for _, name in { "Chassis", "Underglow" } do
		local target = model:FindFirstChild(name)
		if target and target:IsA("BasePart") then
			target.Color = color
		end
	end
	model:SetAttribute("Color", colorName)
end

-- Visual customization (Config/Customization). Rebuilds the "Custom" folder of kit and
-- livery parts, retints rims and underglow, and publishes horn attributes for clients.
function VehicleFactory.ApplyCustom(model: Model, custom: { [string]: string })
	local chassis = model:FindFirstChild("Chassis")
	if not (chassis and chassis:IsA("BasePart")) then
		return
	end
	local old = model:FindFirstChild("Custom")
	if old then
		old:Destroy()
	end
	local folder = Instance.new("Folder")
	folder.Name = "Custom"
	folder.Parent = model
	local isCar = model:FindFirstChild("WheelFL") ~= nil
	local size = chassis.Size
	local base = chassis.CFrame
	local paint = chassis.Color
	local dark = Color3.fromRGB(20, 20, 24)

	local function add(name: string, partSize: Vector3, offset: CFrame, color: Color3, material: Enum.Material?)
		local p = part(name, partSize, base * offset, color, material or Enum.Material.SmoothPlastic, folder)
		weld(p, chassis)
	end

	local kit = if isCar then custom.BodyKit else "Stock"
	local top = size.Y / 2
	local front = -size.Z / 2
	local rear = size.Z / 2
	if kit == "Street" then
		add("Lip", Vector3.new(size.X * 0.9, 0.2, 0.6), CFrame.new(0, -top + 0.1, front - 0.2), dark)
		add("Ducktail", Vector3.new(size.X * 0.8, 0.25, 0.7), CFrame.new(0, top + 0.12, rear - 0.4), paint)
	elseif kit == "Track" then
		add("Splitter", Vector3.new(size.X * 1.02, 0.15, 1), CFrame.new(0, -top + 0.05, front - 0.3), dark)
		add("WingBlade", Vector3.new(size.X * 0.95, 0.15, 1.1), CFrame.new(0, top + 1.1, rear - 0.6), dark)
		for side = -1, 1, 2 do
			add("WingStand", Vector3.new(0.15, 1, 0.4), CFrame.new(side * size.X * 0.3, top + 0.55, rear - 0.6), dark)
			add("Skirt", Vector3.new(0.2, 0.3, size.Z * 0.6), CFrame.new(side * (size.X / 2 + 0.05), -top + 0.15, 0), dark)
		end
	elseif kit == "Rally" then
		add("RoofRack", Vector3.new(size.X * 0.7, 0.2, size.Z * 0.3), CFrame.new(0, top + 0.9 + size.Y * 0.6, 0), dark, Enum.Material.Metal)
		for side = -1, 1, 2 do
			add("Mudflap", Vector3.new(0.9, 0.9, 0.08), CFrame.new(side * (size.X / 2 - 0.6), -top - 0.2, rear - 0.05), dark)
		end
	end

	local livery = Customization.Find("Livery", custom.Livery or "")
	if livery and livery.Color then
		local tint = livery.Color :: Color3
		local id = livery.Id
		if id == "Stripe" then
			add("LiveryStripe", Vector3.new(size.X * 0.18, 0.04, size.Z * 0.98), CFrame.new(0, top + 0.02, 0), tint, livery.Material)
		elseif id == "TwinStripe" then
			for side = -1, 1, 2 do
				add("LiveryStripe", Vector3.new(size.X * 0.1, 0.04, size.Z * 0.98), CFrame.new(side * size.X * 0.12, top + 0.02, 0), tint, livery.Material)
			end
		elseif id == "SideSlash" then
			for side = -1, 1, 2 do
				add("LiverySlash", Vector3.new(0.04, size.Y * 0.2, size.Z * 0.7), CFrame.new(side * (size.X / 2 + 0.02), 0, 0) * CFrame.Angles(math.rad(8), 0, 0), tint, livery.Material)
			end
		elseif id == "RaceNumber" then
			for side = -1, 1, 2 do
				local disc = part("LiveryRoundel", Vector3.new(0.05, size.Y * 0.6, size.Y * 0.6), base * CFrame.new(side * (size.X / 2 + 0.03), 0, 0), tint, Enum.Material.SmoothPlastic, folder)
				disc.Shape = Enum.PartType.Cylinder
				weld(disc, chassis)
			end
		end
	end

	local rims = Customization.Find("Rims", custom.Rims or "")
	for _, wheelName in { "WheelFL", "WheelFR", "WheelRL", "WheelRR" } do
		local wheel = model:FindFirstChild(wheelName)
		if wheel and wheel:IsA("BasePart") then
			local cap = wheel:FindFirstChild("Rim")
			if cap then
				cap:Destroy()
			end
			if rims and rims.Color then
				local disc = part("Rim", Vector3.new(1.15, wheel.Size.Y * 0.6, wheel.Size.Z * 0.6), wheel.CFrame, rims.Color :: Color3, rims.Material or Enum.Material.Metal, wheel)
				disc.Shape = Enum.PartType.Cylinder
				weld(disc, wheel)
			end
		end
	end

	local glowOption = custom.Underglow or "Paint"
	local underglow = model:FindFirstChild("Underglow")
	if underglow and underglow:IsA("BasePart") then
		local option = Customization.Find("Underglow", glowOption)
		underglow.Transparency = if glowOption == "Off" then 1 else 0.4
		if option and option.Color then
			underglow.Color = option.Color :: Color3
		end
	end

	local horn = Customization.Find("Horn", custom.Horn or "") or Customization.Find("Horn", "Classic")
	model:SetAttribute("HornPitch", if horn then horn.Pitch else 1)
	model:SetAttribute("HornDouble", if horn and horn.Double then true else nil)
	model:SetAttribute("Underglow", glowOption)
end

-- Cosmetic wrap: chassis material + accent tint. "" restores the paint finish.
function VehicleFactory.ApplyWrap(model: Model, wrapId: string)
	local wrap = Cosmetics.Wraps[wrapId]
	local chassis = model:FindFirstChild("Chassis")
	local underglow = model:FindFirstChild("Underglow")
	if chassis and chassis:IsA("BasePart") then
		chassis.Material = if wrap then wrap.Material else Enum.Material.SmoothPlastic
	end
	if underglow and underglow:IsA("BasePart") then
		local paint = Vehicles.Colors[tostring(model:GetAttribute("Color"))]
		underglow.Color = if wrap then wrap.Accent elseif paint then paint else underglow.Color
	end
	model:SetAttribute("Wrap", if wrap then wrapId else nil)
end

function VehicleFactory.SetPlate(model: Model, plate: string)
	local taillights = model:FindFirstChild("Taillights")
	local gui = taillights and taillights:FindFirstChild("PlateGui")
	local label = gui and gui:FindFirstChild("Plate")
	if label and label:IsA("TextLabel") then
		label.Text = plate
	end
	model:SetAttribute("Plate", plate)
end

return VehicleFactory
