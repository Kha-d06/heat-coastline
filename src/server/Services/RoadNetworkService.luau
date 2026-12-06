--!strict
--[[
	RoadNetworkService — builds the road graph from `RoadNode` parts
	(attributes NodeId: number, Links: "3,7,9", RoadClass: string) and ships it to
	each client once (RoadGraphSync) so GPS keeps working while parts are streamed out.
]]

local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Tags = require(ReplicatedStorage.Shared.Config.Tags)
local Logger = require(ReplicatedStorage.Shared.Core.Logger)
local RoadGraph = require(ReplicatedStorage.Shared.World.RoadGraph)
local PlayerSessionService = require(script.Parent.PlayerSessionService)
local Net = require(script.Parent.Parent.Net)

local log = Logger.new("RoadNetworkService")

local VALID_CLASSES: { [string]: RoadGraph.NodeClass } = {
	Highway = "Highway",
	Bridge = "Bridge",
	Tunnel = "Tunnel",
	Arterial = "Arterial",
	Street = "Street",
	Alley = "Alley",
	Dirt = "Dirt",
}

local graph: RoadGraph.RoadGraph = RoadGraph.new({})
local payload: { Net.RoadNodeData } = {}

local RoadNetworkService = {}
RoadNetworkService.Name = "RoadNetworkService"
RoadNetworkService.Dependencies = { "PlayerSessionService" }

function RoadNetworkService.Get(): RoadGraph.RoadGraph
	return graph
end

local function build()
	local nodes: { RoadGraph.Node } = {}
	for _, instance in CollectionService:GetTagged(Tags.RoadNode) do
		if instance:IsA("BasePart") then
			local id = instance:GetAttribute("NodeId")
			local linkText = instance:GetAttribute("Links")
			local class = instance:GetAttribute("RoadClass")
			if type(id) == "number" then
				local links: { number } = {}
				if type(linkText) == "string" then
					for token in string.gmatch(linkText, "%d+") do
						table.insert(links, tonumber(token) :: number)
					end
				end
				local node: RoadGraph.Node = {
					Id = id,
					Position = instance.Position,
					Class = if type(class) == "string" and VALID_CLASSES[class] then VALID_CLASSES[class] else "Street",
					Links = links,
				}
				table.insert(nodes, node)
			end
		end
	end
	graph = RoadGraph.new(nodes)

	table.clear(payload)
	for _, node in graph.Nodes do
		local links: { number } = {}
		for index, link in node.Links do
			if index > 8 then
				break
			end
			table.insert(links, link)
		end
		table.insert(payload, {
			Id = node.Id,
			Position = node.Position,
			Class = node.Class,
			Links = links,
		})
	end
	log:Info(`road graph: {graph.Count} nodes`)
end

function RoadNetworkService:Init()
	build()
	PlayerSessionService.ClientReady:Connect(function(session)
		Net.RoadGraphSync.Fire(session.Player, payload)
	end)
end

return RoadNetworkService
