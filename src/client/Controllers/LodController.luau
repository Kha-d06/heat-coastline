--!strict
--[[
	LodController — client-side level of detail for vehicles (Tags.Vehicle). Every half
	second, vehicles beyond LIGHT_RANGE from the camera have their lights dimmed to zero
	and particle emitters disabled; beyond DETAIL_RANGE their cosmetic "Custom" kit parts
	(Phase 26 body kits/liveries) go transparent locally. Original values are cached
	per instance, so the Vehicle component keeps full control of Enabled/Rate.
]]

local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Tags = require(ReplicatedStorage.Shared.Config.Tags)

local LIGHT_RANGE = 260
local DETAIL_RANGE = 420
local INTERVAL = 0.5

type Cached = { Brightness: { [Light]: number }, Transparency: { [BasePart]: number }, Far: boolean, Hidden: boolean }

local cache: { [Model]: Cached } = setmetatable({}, { __mode = "k" }) :: any

local LodController = {}
LodController.Name = "LodController"
LodController.Dependencies = {}

local function apply(model: Model, distance: number)
	local entry = cache[model]
	if not entry then
		entry = { Brightness = {}, Transparency = {}, Far = false, Hidden = false }
		cache[model] = entry
	end
	local state = entry :: Cached
	local far = distance > LIGHT_RANGE
	if far ~= state.Far then
		state.Far = far
		for _, descendant in model:GetDescendants() do
			if descendant:IsA("Light") then
				if far then
					state.Brightness[descendant] = descendant.Brightness
					descendant.Brightness = 0
				else
					descendant.Brightness = state.Brightness[descendant] or descendant.Brightness
				end
			elseif descendant:IsA("ParticleEmitter") then
				-- Only toggles emission visibility; the component still owns Rate.
				descendant.Enabled = not far
			end
		end
	end
	local hidden = distance > DETAIL_RANGE
	if hidden ~= state.Hidden then
		state.Hidden = hidden
		local custom = model:FindFirstChild("Custom")
		if custom then
			for _, part in custom:GetDescendants() do
				if part:IsA("BasePart") then
					if hidden then
						state.Transparency[part] = part.LocalTransparencyModifier
						part.LocalTransparencyModifier = 1
					else
						part.LocalTransparencyModifier = state.Transparency[part] or 0
					end
				end
			end
		end
	end
end

function LodController:Start()
	task.spawn(function()
		while true do
			task.wait(INTERVAL)
			local camera = workspace.CurrentCamera
			if camera then
				local eye = camera.CFrame.Position
				for _, instance in CollectionService:GetTagged(Tags.Vehicle) do
					if instance:IsA("Model") and instance.PrimaryPart then
						apply(instance, (instance:GetPivot().Position - eye).Magnitude)
					end
				end
			end
		end
	end)
end

return LodController
