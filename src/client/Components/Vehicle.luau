--!strict
--[[
	Vehicle (client) — visuals and audio for every streamed-in vehicle.
	• Wheel spin/steer via the Axle weld C0 (local only, never replicated)
	• Headlights, brake lights, siren lamps, horn, engine pitch, nitro flame
	• Synced radio for occupants (Shared/World/Radio, server-time deterministic)
	• Local prompt visibility: Drive vs Hotwire vs Ride depending on who you are
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Audio = require(ReplicatedStorage.Shared.Config.Audio)
local Tags = require(ReplicatedStorage.Shared.Config.Tags)
local Vehicles = require(ReplicatedStorage.Shared.Config.Vehicles)
local Cleanup = require(ReplicatedStorage.Shared.Core.Cleanup)
local Component = require(ReplicatedStorage.Shared.Core.Component)
local Radio = require(ReplicatedStorage.Shared.World.Radio)
local Driving = require(ReplicatedStorage.Shared.Types.Driving)
local AudioController = require(script.Parent.Parent.Controllers.AudioController)
local VehicleController = require(script.Parent.Parent.Controllers.VehicleController)

local player = Players.LocalPlayer
local WHEELS = { "WheelFL", "WheelFR", "WheelRL", "WheelRR" }

local function sound(parent: Instance, id: string, looped: boolean, volume: number): Sound?
	if id == "" then
		return nil
	end
	local s = Instance.new("Sound")
	s.SoundId = id
	s.Looped = looped
	s.Volume = volume
	s.RollOffMaxDistance = 220
	s.SoundGroup = AudioController.Group("Vehicles")
	s.Parent = parent
	return s
end

local function isOccupant(model: Model): boolean
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	local seat = humanoid and humanoid.SeatPart
	return seat ~= nil and seat:IsDescendantOf(model)
end

local function updatePrompts(model: Model, chassis: BasePart)
	local drive = chassis:FindFirstChild("DrivePrompt") :: ProximityPrompt?
	local hotwire = chassis:FindFirstChild("HotwirePrompt") :: ProximityPrompt?
	local ride = chassis:FindFirstChild("RidePrompt") :: ProximityPrompt?
	local team = player:GetAttribute("Team")
	local wrecked = model:GetAttribute("Wrecked") == true
	local owner = model:GetAttribute("OwnerUserId")
	local assigned = model:GetAttribute("AssignedUserId")
	local teamOnly = model:GetAttribute("TeamOnly")
	local locked = model:GetAttribute("Locked") == true
	local mine = owner == player.UserId or assigned == player.UserId
	local hotwired = model:GetAttribute(`Hotwired_{player.UserId}`) == true
	local teamOk = teamOnly == nil or teamOnly == "" or teamOnly == team

	local canDrive = not wrecked and teamOk and (mine or hotwired or not locked)
	if drive then
		drive.Enabled = canDrive
	end
	if hotwire then
		local kind = model:GetAttribute("Kind")
		hotwire.Enabled = not wrecked
			and not canDrive
			and team == "Criminal"
			and teamOnly ~= "Police"
			and kind ~= "Job"
			and kind ~= "Heist"
	end
	if ride then
		local modelId = model:GetAttribute("Model")
		local definition = if type(modelId) == "string" then Vehicles.Definitions[modelId] else nil
		ride.Enabled = not wrecked and definition ~= nil and definition.Seats > 1
	end
end

local function trackList(model: Model): ({ Driving.RadioTrack }, number)
	local station = model:GetAttribute("RadioStation")
	if station == "Aux" then
		local library = Radio.Library()
		local list = {}
		local raw = model:GetAttribute("AuxPlaylist")
		if type(raw) == "string" then
			for token in string.gmatch(raw, "%d+") do
				local track = library[tonumber(token) :: number]
				if track then
					table.insert(list, track)
				end
			end
		end
		local started = model:GetAttribute("AuxStartedAt")
		return list, if type(started) == "number" then started else 0
	elseif type(station) == "string" and station ~= "" then
		local found = Radio.FindStation(station)
		return if found then found.Tracks else {}, 0
	end
	return {}, 0
end

return Component.Define({
	Tag = Tags.Vehicle,
	Predicate = function(instance: Instance): boolean
		return instance:IsA("Model")
	end,
	Construct = function(instance: Instance, cleaner: Cleanup.Cleaner): boolean
		local model = instance :: Model
		local chassis = model.PrimaryPart or model:WaitForChild("Chassis", 10) :: BasePart?
		if not chassis then
			return false
		end
		local modelId = model:GetAttribute("Model")
		local definition = if type(modelId) == "string" then Vehicles.Definitions[modelId] else nil
		local radius = if definition then definition.Handling.WheelRadius else 1.2

		local wheels: { { Weld: Weld, Base: CFrame, Front: boolean, Angle: number } } = {}
		for _, name in WHEELS do
			local wheel = model:FindFirstChild(name)
			local axle = wheel and wheel:FindFirstChild("Axle")
			if axle and axle:IsA("Weld") then
				table.insert(wheels, {
					Weld = axle,
					Base = axle.C0,
					Front = name == "WheelFL" or name == "WheelFR",
					Angle = 0,
				})
			end
		end

		local rotor = model:FindFirstChild("Rotor")
		local rotorWeld = rotor and rotor:FindFirstChild("RotorWeld")
		local rotorBase = if rotorWeld and rotorWeld:IsA("Weld") then rotorWeld.C0 else nil
		local rotorAngle = 0
		local headlights = model:FindFirstChild("Headlights") :: BasePart?
		local beam = headlights and headlights:FindFirstChild("Beam") :: SpotLight?
		local taillights = model:FindFirstChild("Taillights") :: BasePart?
		local lampRed = model:FindFirstChild("LampRed") :: BasePart?
		local lampBlue = model:FindFirstChild("LampBlue") :: BasePart?

		local engine = sound(chassis, Audio.EngineLoop, true, 0.4)
		local siren = sound(chassis, Audio.Siren, true, 0.7)
		local horn = sound(chassis, Audio.Horn, false, 0.8)
		local nitroSound = sound(chassis, Audio.Nitro, false, 0.6)
		local screech = sound(chassis, Audio.TireScreech, true, 0)
		local rotorSound = if rotor then sound(chassis, Audio.RotorLoop, true, 0) else nil
		for _, s in { screech, rotorSound } do
			if s then
				cleaner:Add(s)
				s:Play()
			end
		end
		local lastVelocity = Vector3.zero
		local lastImpactAt = 0
		local radio = Instance.new("Sound")
		radio.Name = "RadioPlayer"
		radio.Volume = 0.5
		radio.Parent = chassis
		cleaner:Add(radio)
		for _, s in { engine, siren, horn, nitroSound } do
			if s then
				cleaner:Add(s)
			end
		end
		if engine then
			engine:Play()
		end

		local flame = Instance.new("ParticleEmitter")
		flame.Name = "NitroFlame"
		flame.Color = ColorSequence.new(Color3.fromRGB(80, 180, 255), Color3.fromRGB(255, 80, 200))
		flame.LightEmission = 1
		flame.Lifetime = NumberRange.new(0.15, 0.3)
		flame.Rate = 0
		flame.Speed = NumberRange.new(14)
		flame.Size = NumberSequence.new(0.8, 0)
		flame.EmissionDirection = Enum.NormalId.Back
		flame.Parent = taillights or chassis
		cleaner:Add(flame)

		local function onAttribute(name: string)
			if name == "Headlights" and beam and headlights then
				local on = model:GetAttribute("Headlights") == true
				beam.Enabled = on
				headlights.Transparency = if on then 0 else 0.6
			elseif name == "Siren" and siren then
				if model:GetAttribute("Siren") == true then
					siren:Play()
				else
					siren:Stop()
				end
			elseif name == "HornAt" and horn then
				local pitch = model:GetAttribute("HornPitch")
				horn.PlaybackSpeed = if typeof(pitch) == "number" then pitch else 1
				horn:Play()
				local hornSound: Sound = horn
				if model:GetAttribute("HornDouble") == true then
					task.delay(0.18, function()
						if hornSound.Parent then
							hornSound:Play()
						end
					end)
				end
			elseif name == "NitroActive" then
				local on = model:GetAttribute("NitroActive") == true
				flame.Rate = if on then 120 else 0
				if on and nitroSound then
					nitroSound:Play()
				end
			end
			if
				name == "OwnerUserId"
				or name == "AssignedUserId"
				or name == "Locked"
				or name == "Wrecked"
				or name == "TeamOnly"
				or string.sub(name, 1, 9) == "Hotwired_"
			then
				updatePrompts(model, chassis)
			end
		end
		cleaner:Connect(model.AttributeChanged, onAttribute)
		cleaner:Connect(player:GetAttributeChangedSignal("Team"), function()
			updatePrompts(model, chassis)
		end)
		updatePrompts(model, chassis)
		onAttribute("Headlights")
		onAttribute("Siren")

		local radioKey = 0
		local lastPos = chassis.Position
		local sirenClock = 0
		cleaner:Connect(RunService.RenderStepped, function(dt)
			if chassis.Parent == nil then
				return
			end
			local velocity = chassis.AssemblyLinearVelocity
			local forwardSpeed = velocity:Dot(chassis.CFrame.LookVector)
			local steer = VehicleController.GetSteer(model)
			for _, wheel in wheels do
				wheel.Angle = (wheel.Angle + forwardSpeed / radius * dt) % (math.pi * 2)
				local yaw = if wheel.Front then -steer else 0
				wheel.Weld.C0 = wheel.Base * CFrame.Angles(0, yaw, 0) * CFrame.Angles(-wheel.Angle, 0, 0)
			end

			if rotorWeld and rotorWeld:IsA("Weld") and rotorBase then
				local spinning = model:GetAttribute("DriverUserId") ~= nil and model:GetAttribute("Wrecked") ~= true
				rotorAngle = (rotorAngle + dt * (if spinning then 28 else 2)) % (math.pi * 2)
				rotorWeld.C0 = rotorBase * CFrame.Angles(0, rotorAngle, 0)
			end

			-- Brake lights glow brighter when decelerating.
			if taillights then
				local delta = (lastPos - chassis.Position).Magnitude / math.max(dt, 1e-3)
				taillights.Transparency = if delta < math.abs(forwardSpeed) - 1 then 0 else 0.35
			end
			lastPos = chassis.Position

			-- Tire screech follows sideways slip; big velocity drops are crashes.
			local lateral = math.abs(velocity:Dot(chassis.CFrame.RightVector))
			if screech then
				local target = if lateral > 18 and math.abs(forwardSpeed) > 20 then math.clamp((lateral - 18) / 30, 0, 0.8) else 0
				screech.Volume += (target - screech.Volume) * math.min(1, dt * 8)
			end
			if rotorSound then
				local spinning = model:GetAttribute("DriverUserId") ~= nil and model:GetAttribute("Wrecked") ~= true
				rotorSound.Volume += ((if spinning then 0.7 else 0) - rotorSound.Volume) * math.min(1, dt * 2)
			end
			local jolt = (lastVelocity - velocity).Magnitude
			lastVelocity = velocity
			local now = os.clock()
			if jolt > 45 and now - lastImpactAt > 0.6 then
				lastImpactAt = now
				AudioController.Play(Audio.Impact, chassis, "Vehicles", math.clamp(jolt / 120, 0.3, 1))
			end

			if engine then
				local ratio = if definition then math.abs(forwardSpeed) / definition.Handling.MaxSpeed else 0
				engine.PlaybackSpeed = 0.7 + math.clamp(ratio, 0, 1.4) * 0.9
			end

			if lampRed and lampBlue then
				if model:GetAttribute("Siren") == true then
					sirenClock += dt
					local phase = math.floor(sirenClock * 6) % 2 == 0
					lampRed.Transparency = if phase then 0 else 0.7
					lampBlue.Transparency = if phase then 0.7 else 0
					local red = lampRed:FindFirstChildOfClass("PointLight")
					local blue = lampBlue:FindFirstChildOfClass("PointLight")
					if red and blue then
						red.Enabled = phase
						blue.Enabled = not phase
					end
				else
					lampRed.Transparency = 0.7
					lampBlue.Transparency = 0.7
				end
			end

			-- Radio: only occupants hear it, resynced on station change or drift.
			if isOccupant(model) then
				local tracks, startedAt = trackList(model)
				local track, offset = Radio.Position(tracks, startedAt, workspace:GetServerTimeNow())
				if track then
					local key = track.Id
					if key ~= radioKey or math.abs(radio.TimePosition - offset) > 2 then
						radioKey = key
						radio.SoundId = `rbxassetid://{track.Id}`
						radio.TimePosition = offset
						radio:Play()
					end
				elseif radio.IsPlaying then
					radio:Stop()
					radioKey = 0
				end
			elseif radio.IsPlaying then
				radio:Stop()
				radioKey = 0
			end
		end)
		return true
	end,
})
