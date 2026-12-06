--!strict
--[[
	StreamProbe — Studio-only streaming diagnostic.
	Tag any part/model "StreamProbe" to log when it streams in/out on this client and
	outline it while present. Used to verify streaming radii along the highway corridor.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Cleanup = require(ReplicatedStorage.Shared.Core.Cleanup)
local Component = require(ReplicatedStorage.Shared.Core.Component)
local Logger = require(ReplicatedStorage.Shared.Core.Logger)
local Tags = require(ReplicatedStorage.Shared.Config.Tags)

local log = Logger.new("StreamProbe")

return Component.Define({
	Tag = Tags.StreamProbe,
	Predicate = function(instance: Instance): boolean
		return RunService:IsStudio() and (instance:IsA("BasePart") or instance:IsA("Model"))
	end,
	Construct = function(instance: Instance, cleaner: Cleanup.Cleaner): boolean
		local name = instance:GetFullName()
		log:Debug(`streamed IN  {name}`)

		local highlight = cleaner:Add(Instance.new("Highlight"))
		highlight.FillTransparency = 1
		highlight.OutlineColor = Color3.fromRGB(0, 230, 255)
		highlight.Adornee = instance
		highlight.Parent = instance

		cleaner:Add(function()
			log:Debug(`streamed OUT {name}`)
		end)
		return true
	end,
})
