--!strict
--[[
	RegionService — which region/district each player is in.
	Reads `RegionVolume` parts (attributes RegionId, DistrictId); the smallest containing
	volume wins, so district volumes can sit inside a region volume.
	Publishes Player attributes Region / District.
]]

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Tags = require(ReplicatedStorage.Shared.Config.Tags)
local Signal = require(ReplicatedStorage.Shared.Core.Signal)

local UPDATE_INTERVAL = 0.5

type Volume = { Part: BasePart, Region: string, District: string, Size: number }

local volumes: { Volume } = {}
local regionChanged: Signal.Signal<Player, string, string> = Signal.new()

local RegionService = {}
RegionService.Name = "RegionService"
RegionService.RegionChanged = regionChanged

local function rebuild()
	table.clear(volumes)
	for _, instance in CollectionService:GetTagged(Tags.RegionVolume) do
		if instance:IsA("BasePart") then
			local region = instance:GetAttribute("RegionId")
			local district = instance:GetAttribute("DistrictId")
			table.insert(volumes, {
				Part = instance,
				Region = if type(region) == "string" then region else "Outskirts",
				District = if type(district) == "string" then district else "",
				Size = instance.Size.X * instance.Size.Y * instance.Size.Z,
			})
		end
	end
	table.sort(volumes, function(a: Volume, b: Volume): boolean
		return a.Size < b.Size
	end)
end

local function contains(part: BasePart, point: Vector3): boolean
	local localPoint = part.CFrame:PointToObjectSpace(point)
	local half = part.Size / 2
	return math.abs(localPoint.X) <= half.X and math.abs(localPoint.Y) <= half.Y and math.abs(localPoint.Z) <= half.Z
end

-- Returns region id + district id at a world position ("Outskirts", "" if none).
function RegionService.GetAt(position: Vector3): (string, string)
	local region, district = nil, nil
	for _, volume in volumes do
		if contains(volume.Part, position) then
			if district == nil and volume.District ~= "" then
				district = volume.District
				region = volume.Region
			elseif region == nil then
				region = volume.Region
			end
			if district then
				break
			end
		end
	end
	return region or "Outskirts", district or ""
end

function RegionService:Init()
	rebuild()
	CollectionService:GetInstanceAddedSignal(Tags.RegionVolume):Connect(rebuild)
	CollectionService:GetInstanceRemovedSignal(Tags.RegionVolume):Connect(rebuild)
end

function RegionService:Start()
	while true do
		task.wait(UPDATE_INTERVAL)
		for _, player in Players:GetPlayers() do
			local character = player.Character
			local root = character and character:FindFirstChild("HumanoidRootPart")
			if root and root:IsA("BasePart") then
				local region, district = RegionService.GetAt(root.Position)
				if player:GetAttribute("Region") ~= region or player:GetAttribute("District") ~= district then
					player:SetAttribute("Region", region)
					player:SetAttribute("District", district)
					regionChanged:Fire(player, region, district)
				end
			end
		end
	end
end

return RegionService
