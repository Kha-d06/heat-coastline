--!strict
--[[
	ShowroomController — spins streamed-in showroom display cars (Tags.ShowroomCar) on their
	pedestals locally. Purely cosmetic; the server never moves them.
]]

local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Tags = require(ReplicatedStorage.Shared.Config.Tags)

local SPIN_DEGREES_PER_SECOND = 20

local ShowroomController = {}
ShowroomController.Name = "ShowroomController"
ShowroomController.Dependencies = {}

function ShowroomController:Start()
	RunService.RenderStepped:Connect(function(dt: number)
		for _, instance in CollectionService:GetTagged(Tags.ShowroomCar) do
			if instance:IsA("Model") then
				local pivot = instance:GetPivot()
				local center = pivot.Position
				instance:PivotTo(CFrame.new(center) * CFrame.Angles(0, math.rad(SPIN_DEGREES_PER_SECOND * dt), 0) * pivot.Rotation)
			end
		end
	end)
end

return ShowroomController
