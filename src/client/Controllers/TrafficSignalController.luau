--!strict
--[[
	TrafficSignalController (Phase 32) — lights the lamps of streamed-in signal heads
	(Tags.TrafficSignal, attributes NodeId + Axis) from the shared deterministic timing
	in World/Signals, so no network traffic is needed. Only lamps whose state changed are
	touched; heads far from the camera are skipped.
]]

local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Tags = require(ReplicatedStorage.Shared.Config.Tags)
local Signals = require(ReplicatedStorage.Shared.World.Signals)

local INTERVAL = 0.2
local RANGE = 700

local ON: { [string]: Color3 } = {
	Red = Color3.fromRGB(255, 40, 30),
	Yellow = Color3.fromRGB(255, 190, 40),
	Green = Color3.fromRGB(40, 255, 140),
}
local OFF: { [string]: Color3 } = {
	Red = Color3.fromRGB(70, 18, 16),
	Yellow = Color3.fromRGB(74, 58, 14),
	Green = Color3.fromRGB(14, 60, 34),
}

local shown: { [Instance]: string } = setmetatable({}, { __mode = "k" }) :: any

local TrafficSignalController = {}
TrafficSignalController.Name = "TrafficSignalController"
TrafficSignalController.Dependencies = {}

local function render(head: Instance, light: string)
	if shown[head] == light then
		return
	end
	shown[head] = light
	for lampName, onColor in ON do
		local lamp = head:FindFirstChild(lampName)
		if lamp and lamp:IsA("BasePart") then
			local active = lampName == light
			lamp.Color = if active then onColor else OFF[lampName]
			lamp.Material = if active then Enum.Material.Neon else Enum.Material.SmoothPlastic
		end
	end
end

function TrafficSignalController:Start()
	CollectionService:GetInstanceRemovedSignal(Tags.TrafficSignal):Connect(function(instance)
		shown[instance] = nil
	end)
	task.spawn(function()
		while true do
			task.wait(INTERVAL)
			local camera = workspace.CurrentCamera
			local eye = if camera then camera.CFrame.Position else Vector3.zero
			local now = workspace:GetServerTimeNow()
			for _, head in CollectionService:GetTagged(Tags.TrafficSignal) do
				local nodeId, axis = head:GetAttribute("NodeId"), head:GetAttribute("Axis")
				if head:IsA("Model") and type(nodeId) == "number" and (axis == "X" or axis == "Z") then
					local primary = head.PrimaryPart
					if primary and (primary.Position - eye).Magnitude <= RANGE then
						render(head, Signals.State(nodeId, axis, now))
					end
				end
			end
		end
	end)
end

return TrafficSignalController
