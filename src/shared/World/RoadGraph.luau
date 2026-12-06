--!strict
--[[
	RoadGraph — immutable road network + A* routing. Built on the server from tagged
	RoadNode parts and shipped to clients (RoadGraphSync) so GPS works even when the
	node parts are streamed out.
]]

export type NodeClass = "Highway" | "Bridge" | "Tunnel" | "Arterial" | "Street" | "Alley" | "Dirt"

export type Node = {
	Id: number,
	Position: Vector3,
	Class: NodeClass,
	Links: { number },
}

export type RoadGraph = {
	Nodes: { [number]: Node },
	Count: number,
	Nearest: (self: RoadGraph, position: Vector3) -> Node?,
	FindPath: (self: RoadGraph, from: Vector3, to: Vector3) -> { Vector3 },
	FindNodePath: (self: RoadGraph, fromId: number, toId: number) -> { number },
	RandomWalk: (self: RoadGraph, fromId: number, minLength: number, rng: Random) -> { number },
}

-- Cost multipliers favour highways for long routes (GPS prefers fast roads).
local CLASS_COST: { [NodeClass]: number } = {
	Highway = 0.7,
	Bridge = 0.7,
	Tunnel = 0.75,
	Arterial = 0.9,
	Street = 1,
	Alley = 1.4,
	Dirt = 1.6,
}

local RoadGraph = {}

local function heapPush(heap: { { number } }, item: { number })
	table.insert(heap, item)
	local index = #heap
	while index > 1 do
		local parent = index // 2
		if heap[parent][1] <= heap[index][1] then
			break
		end
		heap[parent], heap[index] = heap[index], heap[parent]
		index = parent
	end
end

local function heapPop(heap: { { number } }): { number }?
	local count = #heap
	if count == 0 then
		return nil
	end
	local top = heap[1]
	heap[1] = heap[count]
	heap[count] = nil
	count -= 1
	local index = 1
	while true do
		local left, right = index * 2, index * 2 + 1
		local smallest = index
		if left <= count and heap[left][1] < heap[smallest][1] then
			smallest = left
		end
		if right <= count and heap[right][1] < heap[smallest][1] then
			smallest = right
		end
		if smallest == index then
			break
		end
		heap[smallest], heap[index] = heap[index], heap[smallest]
		index = smallest
	end
	return top
end

function RoadGraph.new(nodeList: { Node }): RoadGraph
	local nodes: { [number]: Node } = {}
	local count = 0
	for _, node in nodeList do
		nodes[node.Id] = node
		count += 1
	end
	-- Make links bidirectional and drop dangling ids.
	for _, node in nodes do
		local cleaned = {}
		for _, linkId in node.Links do
			local other = nodes[linkId]
			if other and linkId ~= node.Id then
				table.insert(cleaned, linkId)
				if not table.find(other.Links, node.Id) then
					table.insert(other.Links, node.Id)
				end
			end
		end
		node.Links = cleaned
	end

	local graph: RoadGraph

	local function nearest(_self: RoadGraph, position: Vector3): Node?
		local best: Node? = nil
		local bestDistance = math.huge
		for _, node in nodes do
			local distance = (node.Position - position).Magnitude
			if distance < bestDistance then
				best = node
				bestDistance = distance
			end
		end
		return best
	end

	local function findNodePath(_self: RoadGraph, fromId: number, toId: number): { number }
		local goal = nodes[toId]
		if not nodes[fromId] or not goal then
			return {}
		end
		local open: { { number } } = {}
		local cameFrom: { [number]: number } = {}
		local gScore: { [number]: number } = { [fromId] = 0 }
		local closed: { [number]: boolean } = {}
		heapPush(open, { 0, fromId })

		while true do
			local item = heapPop(open)
			if not item then
				return {}
			end
			local currentId = item[2]
			if currentId == toId then
				local path = { currentId }
				while cameFrom[currentId] do
					currentId = cameFrom[currentId]
					table.insert(path, 1, currentId)
				end
				return path
			end
			if not closed[currentId] then
				closed[currentId] = true
				local current = nodes[currentId]
				for _, neighbourId in current.Links do
					local neighbour = nodes[neighbourId]
					if not closed[neighbourId] then
						local cost = (neighbour.Position - current.Position).Magnitude * CLASS_COST[neighbour.Class]
						local tentative = gScore[currentId] + cost
						if tentative < (gScore[neighbourId] or math.huge) then
							gScore[neighbourId] = tentative
							cameFrom[neighbourId] = currentId
							local h = (goal.Position - neighbour.Position).Magnitude * 0.7
							heapPush(open, { tentative + h, neighbourId })
						end
					end
				end
			end
		end
	end

	local function findPath(self: RoadGraph, from: Vector3, to: Vector3): { Vector3 }
		local startNode = nearest(self, from)
		local endNode = nearest(self, to)
		if not startNode or not endNode then
			return {}
		end
		local points = {}
		for _, id in findNodePath(self, startNode.Id, endNode.Id) do
			table.insert(points, nodes[id].Position)
		end
		table.insert(points, to)
		return points
	end

	-- Random non-backtracking walk of at least minLength studs (impromptu race routes).
	local function randomWalk(_self: RoadGraph, fromId: number, minLength: number, rng: Random): { number }
		local path = { fromId }
		local visited: { [number]: boolean } = { [fromId] = true }
		local length = 0
		local current = nodes[fromId]
		if not current then
			return {}
		end
		for _ = 1, 400 do
			if length >= minLength then
				break
			end
			local options = {}
			for _, id in current.Links do
				if not visited[id] then
					table.insert(options, id)
				end
			end
			if #options == 0 then
				break
			end
			local nextNode = nodes[options[rng:NextInteger(1, #options)]]
			length += (nextNode.Position - current.Position).Magnitude
			visited[nextNode.Id] = true
			table.insert(path, nextNode.Id)
			current = nextNode
		end
		return path
	end

	graph = {
		Nodes = nodes,
		Count = count,
		Nearest = nearest,
		FindPath = findPath,
		FindNodePath = findNodePath,
		RandomWalk = randomWalk,
	}
	return graph
end

return RoadGraph
