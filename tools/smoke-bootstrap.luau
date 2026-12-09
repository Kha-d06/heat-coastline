--[[
	Headless smoke test for src/studio/StudioBootstrap (Lune, outside Roblox).
	Builds the world/lighting/UI into an in-memory DataModel using Roblox's real class
	reflection (bad property names fail), checks tag/attribute contracts, and routes GPS
	across the generated road graph.

	Usage (after `rojo sourcemap default.project.json -o sourcemap.json`):
		lune run tools/smoke-bootstrap.luau .
]]

local fs = require("@lune/fs")
local luau = require("@lune/luau")
local roblox = require("@lune/roblox")
local serde = require("@lune/serde")
local process = require("@lune/process")

local ROOT = process.args[1] or "."
local game = roblox.Instance.new("DataModel")
local sourcemap = serde.decode("json", fs.readFile(ROOT .. "/sourcemap.json"))

-- Build instance tree mirroring the sourcemap (ModuleScripts with file paths).
local fileOf = {}
local function build(node, parent)
	local inst
	if node.className == "DataModel" then
		inst = game
	elseif parent == game then
		inst = game:GetService(node.className)
	else
		inst = roblox.Instance.new(node.className)
		inst.Name = node.name
		inst.Parent = parent
	end
	if node.filePaths then
		for _, path in node.filePaths do
			if string.match(path, "%.luau?$") then
				fileOf[inst] = ROOT .. "/" .. path
			end
		end
	end
	for _, child in node.children or {} do
		build(child, inst)
	end
end
build(sourcemap, nil)

local tags = {}
local CollectionService = {
	AddTag = function(_, inst, tag)
		tags[tag] = (tags[tag] or 0) + 1
		inst:AddTag(tag)
	end,
	GetTags = function(_, inst) return inst:GetTags() end,
}
local terrain = { FillBlock = function() end }
local workspace = game:GetService("Workspace")

local gameProxy = setmetatable({}, {
	__index = function(_, key)
		if key == "GetService" then
			return function(_, name)
				if name == "CollectionService" then return CollectionService end
				return game:GetService(name)
			end
		end
		return game[key]
	end,
})
local workspaceProxy = setmetatable({}, {
	__index = function(_, key)
		if key == "Terrain" then return terrain end
		local v = workspace[key]
		if type(v) == "function" then
			return function(_, ...) return v(workspace, ...) end
		end
		return v
	end,
	__newindex = function(_, key, value) workspace[key] = value end,
})

local cache = {}
local function requireInst(inst)
	if cache[inst] ~= nil then return cache[inst] end
	local path = fileOf[inst]
	assert(path, "no file for " .. inst:GetFullName())
	local env = setmetatable({
		game = gameProxy, workspace = workspace, __terrain = terrain, script = inst, require = requireInst,
		Instance = roblox.Instance, Vector3 = roblox.Vector3, CFrame = roblox.CFrame, Color3 = roblox.Color3,
		BrickColor = roblox.BrickColor, Enum = roblox.Enum, UDim2 = roblox.UDim2, UDim = roblox.UDim,
		Vector2 = roblox.Vector2, NumberRange = roblox.NumberRange, NumberSequence = roblox.NumberSequence,
		ColorSequence = roblox.ColorSequence, Font = roblox.Font, Rect = roblox.Rect,
		NumberSequenceKeypoint = roblox.NumberSequenceKeypoint, ColorSequenceKeypoint = roblox.ColorSequenceKeypoint,
		TweenInfo = { new = function(...) return { ... } end },
	}, { __index = _G })
	local fn = luau.load((string.gsub(fs.readFile(path), "workspace%.Terrain", "__terrain")), { debugName = path, environment = env })
	local result = fn()
	cache[inst] = result
	return result
end

local bootstrapInst = game:GetService("ServerStorage"):FindFirstChild("StudioBootstrap")
local Bootstrap = requireInst(bootstrapInst)
local ok, err = pcall(function()
	Bootstrap.ApplyPlaceSettings()
end)
print("ApplyPlaceSettings", ok, err)
local world = Bootstrap.BuildWorld()
print("world descendants", #world:GetDescendants())
local city = Bootstrap.GetCity()
assert(city, "city not built")
print("city", city.Buildings, "buildings", city.Lamps, "lamps", city.Parts, "parts", #city.Intersections, "intersections")
assert(city.Buildings >= 100, "too few city buildings")
assert(#city.Intersections >= 20, "too few intersections")
-- No building footprint may cover a road slab.
do
	local slabs = {}
	for _, slab in world.Roads:GetChildren() do
		if string.match(slab.Name, "^Street_") or string.match(slab.Name, "^Arterial_") or string.match(slab.Name, "^Highway_") then
			table.insert(slabs, slab)
		end
	end
	local bad = 0
	for _, building in world.City.Buildings:GetChildren() do
		for _, piece in building:GetChildren() do
			if piece.Name == "Body" or piece.Name == "Curtain" or piece.Name == "Tier1" then
				for _, slab in slabs do
					local rel = slab.CFrame:PointToObjectSpace(piece.CFrame.Position)
					local hx = slab.Size.X / 2 + piece.Size.X / 2 - 1
					local hz = slab.Size.Z / 2 + piece.Size.Z / 2 - 1
					if math.abs(rel.X) < math.min(hx, slab.Size.X / 2 + 1) and math.abs(rel.Z) < hz then
						bad += 1
						print("building on road", building.Name, piece.CFrame.Position, slab.Name)
					end
				end
			end
		end
	end
	assert(bad == 0, "buildings overlap roads")
end
local okL, errL = pcall(Bootstrap.SetupLighting, "NightNeon")
print("SetupLighting", okL, errL)
local okU, errU = pcall(Bootstrap.BuildUI)
print("BuildUI", okU, errU)
local sorted = {}
for k, v in tags do table.insert(sorted, k .. "=" .. v) end
table.sort(sorted)
print(table.concat(sorted, " "))
-- Contract checks
local heists = {}
local depotIds = {}
local dragStarts, dragFinishes = {}, {}
for _, d in world:GetDescendants() do
	if d:HasTag("RobberyTarget") then table.insert(heists, d:GetAttribute("HeistId")) end
	if d:HasTag("RoadNode") then assert(type(d:GetAttribute("NodeId")) == "number") end
	if d:HasTag("JobDepot") then
		assert(d:GetAttribute("DepotId"))
		depotIds[d:GetAttribute("DepotId")] = true
	end
	if d:HasTag("RaceCheckpoint") then assert(d:GetAttribute("RaceId") and d:GetAttribute("Index")) end
	if d:HasTag("TrailCheckpoint") then assert(d:GetAttribute("Trail") and d:GetAttribute("Index")) end
	if d:HasTag("DragStart") then dragStarts[d:GetAttribute("DragId")] = true end
	if d:HasTag("DragFinish") then dragFinishes[d:GetAttribute("DragId")] = true end
end
for id in dragStarts do
	assert(dragFinishes[id], "drag strip without finish: " .. tostring(id))
end
-- Every depot a job names must exist in the world.
local Jobs = requireInst(game:GetService("ReplicatedStorage").Shared.Config.Jobs)
for jobId, job in Jobs do
	for _, list in { job.OriginDepots, job.DestinationDepots } do
		for _, depotId in list do
			assert(depotIds[depotId], `job {jobId} names missing depot {depotId}`)
		end
	end
end
-- Every heist definition (except dynamic convoy/van sites) has a site.
local Heists = requireInst(game:GetService("ReplicatedStorage").Shared.Config.Heists)
for heistId in Heists.Definitions do
	if heistId ~= "ArmoredConvoy" and heistId ~= "CourierVan" then
		assert(table.find(heists, heistId), "no site for heist " .. heistId)
	end
end
table.sort(heists)
print("heists", table.concat(heists, ","))
local sg = game:GetService("StarterGui")
local names = {}
for _, c in sg:GetChildren() do table.insert(names, c.Name) end
print("StarterGui", table.concat(names, ","))

-- GPS check over the generated graph.
local RoadGraph = requireInst(game:GetService("ReplicatedStorage").Shared.World.RoadGraph)
local list = {}
for _, d in world:GetDescendants() do
	if d:HasTag("RoadNode") then
		local links = {}
		for token in string.gmatch(d:GetAttribute("Links"), "%d+") do table.insert(links, tonumber(token)) end
		table.insert(list, { Id = d:GetAttribute("NodeId"), Position = d.CFrame.Position, Class = d:GetAttribute("RoadClass"), Links = links })
	end
end
local graph = RoadGraph.new(list)
local failures = 0
local function route(name, a, b)
	local path = graph:FindPath(a, b)
	print(name, #path > 0 and "OK" or "NO ROUTE", #path, "waypoints")
	if #path == 0 then
		failures += 1
	end
end
route("Solara bank -> Bayview docks", roblox.Vector3.new(-375, 2, -125), roblox.Vector3.new(3175, 2, 125))
route("Beachfront -> Wetlands shack", roblox.Vector3.new(125, 2, 375), roblox.Vector3.new(900, 1, 840))
route("Bayview -> Downtown", roblox.Vector3.new(2675, 2, -140), roblox.Vector3.new(0, 2, 0))

for _, check in { { "ApplyPlaceSettings", ok, err }, { "SetupLighting", okL, errL }, { "BuildUI", okU, errU } } do
	if not check[2] then
		print("FAILED", check[1], check[3])
		failures += 1
	end
end
for _, required in { "RobberyTarget", "RoadNode", "RegionVolume", "SpeedTrap", "TollGate", "FuelPump", "JobDepot", "RaceStart", "RaceCheckpoint", "Fence", "Safehouse", "SpawnPoint", "Marina", "Helipad", "JailCell", "TrafficSignal", "SignalJunction" } do
	if not tags[required] then
		print("MISSING TAG", required)
		failures += 1
	end
end
if failures > 0 then
	process.exit(1)
end
print("smoke OK")
