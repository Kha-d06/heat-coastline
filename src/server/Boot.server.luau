--!strict
-- Server entry point. The only Script on the server; everything else is a Service or Component.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Component = require(ReplicatedStorage.Shared.Core.Component)
local Loader = require(ReplicatedStorage.Shared.Core.Loader)
local Logger = require(ReplicatedStorage.Shared.Core.Logger)
local Game = require(ReplicatedStorage.Shared.Config.Game)

local log = Logger.new("ServerBoot")

if not workspace.StreamingEnabled then
	log:Warn("Workspace.StreamingEnabled is OFF. Every system assumes streaming; enable it in Studio.")
end

Loader.Boot(script.Parent.Services, "Service")

local components = script.Parent:FindFirstChild("Components")
if components then
	Component.BindAll(components)
end

ReplicatedStorage:SetAttribute("ServerBooted", true)
log:Info(`{Game.Name} {Game.BuildVersion} server ready`)
