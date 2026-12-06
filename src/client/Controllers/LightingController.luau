--!strict
--[[
	LightingController — client-side time-of-day + weather lighting.
	Blends Config/Lighting presets by in-game hour, overlays weather presets with a
	30 s crossfade, drives rain particles around the camera. The server never writes
	Lighting, so these local changes are authoritative per client.
]]

local Lighting = game:GetService("Lighting")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local LightingConfig = require(ReplicatedStorage.Shared.Config.Lighting)
local WeatherConfig = require(ReplicatedStorage.Shared.Config.Weather)
local Clock = require(ReplicatedStorage.Shared.World.Clock)

type Preset = LightingConfig.Preset

local UPDATE_INTERVAL = 0.1
local WEATHER_FADE = 30

local LightingController = {}
LightingController.Name = "LightingController"

local function ensure<T>(className: string, name: string): T
	local existing = Lighting:FindFirstChild(name)
	if existing and existing.ClassName == className then
		return (existing :: any) :: T
	end
	local created = Instance.new(className)
	created.Name = name
	created.Parent = Lighting
	return (created :: any) :: T
end

local function lerpPreset(a: Preset, b: Preset, t: number): Preset
	if t <= 0 then
		return a
	elseif t >= 1 then
		return b
	end
	local result = {}
	for key, value in a :: any do
		local other = (b :: any)[key]
		if type(value) == "number" then
			result[key] = value + (other - value) * t
		else
			result[key] = (value :: Color3):Lerp(other, t)
		end
	end
	return (result :: any) :: Preset
end

local function basePreset(hour: number): Preset
	local keys = LightingConfig.TimeKeys
	for index = 1, #keys - 1 do
		local a, b = keys[index], keys[index + 1]
		if hour >= a.Hour and hour < b.Hour then
			local t = (hour - a.Hour) / (b.Hour - a.Hour)
			local smooth = t * t * (3 - 2 * t)
			return lerpPreset(LightingConfig.Presets[a.Preset], LightingConfig.Presets[b.Preset], smooth)
		end
	end
	return LightingConfig.Presets.NightNeon
end

local function withWeather(base: Preset, state: string): (Preset, number)
	local definition = (WeatherConfig :: any)[state] :: WeatherConfig.WeatherDefinition?
	if not definition then
		return base, 0
	end
	local overlay = definition.Overlay
	if not overlay then
		return base, definition.Rain
	end
	return lerpPreset(base, LightingConfig.Presets[overlay], definition.OverlayWeight), definition.Rain
end

function LightingController:Start()
	local atmosphere = ensure("Atmosphere", "HC_Atmosphere") :: Atmosphere
	local color = ensure("ColorCorrectionEffect", "HC_ColorCorrection") :: ColorCorrectionEffect
	local bloom = ensure("BloomEffect", "HC_Bloom") :: BloomEffect
	local sunRays = ensure("SunRaysEffect", "HC_SunRays") :: SunRaysEffect
	local dof = ensure("DepthOfFieldEffect", "HC_DepthOfField") :: DepthOfFieldEffect

	-- Rain emitter that follows the camera.
	local rainPart = Instance.new("Part")
	rainPart.Name = "HC_Rain"
	rainPart.Anchored = true
	rainPart.CanCollide = false
	rainPart.CanQuery = false
	rainPart.CanTouch = false
	rainPart.Transparency = 1
	rainPart.Size = Vector3.new(140, 1, 140)
	rainPart.Parent = workspace.CurrentCamera
	local rain = Instance.new("ParticleEmitter")
	rain.Texture = "rbxasset://textures/particles/sparkles_main.dds"
	rain.Color = ColorSequence.new(Color3.fromRGB(200, 215, 235))
	rain.Size = NumberSequence.new(0.08)
	rain.Transparency = NumberSequence.new(0.45)
	rain.Lifetime = NumberRange.new(0.9, 1.1)
	rain.Speed = NumberRange.new(90, 110)
	rain.EmissionDirection = Enum.NormalId.Bottom
	rain.Orientation = Enum.ParticleOrientation.VelocityParallel
	rain.LightInfluence = 0.6
	rain.Rate = 0
	rain.Parent = rainPart

	local accumulator = 0
	RunService.Heartbeat:Connect(function(dt)
		accumulator += dt
		if accumulator < UPDATE_INTERVAL then
			return
		end
		accumulator = 0

		local hour = Clock.GetHour()
		local base = basePreset(hour)
		local current = ReplicatedStorage:GetAttribute("Weather")
		local previous = ReplicatedStorage:GetAttribute("WeatherPrevious")
		local changedAt = ReplicatedStorage:GetAttribute("WeatherChangedAt")
		local fade = 1
		if type(changedAt) == "number" and changedAt > 0 then
			fade = math.clamp((workspace:GetServerTimeNow() - changedAt) / WEATHER_FADE, 0, 1)
		end
		local currentPreset, currentRain = withWeather(base, if type(current) == "string" then current else "Clear")
		local previousPreset, previousRain = withWeather(base, if type(previous) == "string" then previous else "Clear")
		local preset = lerpPreset(previousPreset, currentPreset, fade)
		local rainAmount = previousRain + (currentRain - previousRain) * fade

		Lighting.ClockTime = hour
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

		local camera = workspace.CurrentCamera
		if camera then
			rainPart.CFrame = CFrame.new(camera.CFrame.Position + Vector3.new(0, 45, 0))
			if rainPart.Parent ~= camera then
				rainPart.Parent = camera
			end
		end
		rain.Rate = rainAmount * 2200
	end)
end

return LightingController
