--!strict
-- Client entry point. The only LocalScript; everything else is a Controller or Component.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Component = require(ReplicatedStorage.Shared.Core.Component)
local Loader = require(ReplicatedStorage.Shared.Core.Loader)

Loader.Boot(script.Parent.Controllers, "Controller")

local components = script.Parent:FindFirstChild("Components")
if components then
	Component.BindAll(components)
end
