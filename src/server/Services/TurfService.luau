--!strict
--[[
	TurfService — crew turf control, seasons and season leaderboards.
	• Crews earn turf points in a district by escaping heists there, winning races that
	  finish there, completing jobs there and running convoys through it. The crew with the
	  most points this season owns the district. Points batch locally and flush with
	  UpdateAsync (merge-by-increment), so many servers can contribute at once.
	• Owners get Crews.TurfFenceBonus on fence sales inside their turf (LootService hook).
	• Publishes ReplicatedStorage attributes `Turf_<District>` (owner display name) and
	  Season / SeasonEndsAt.
	• Season boards: OrderedDataStores SeasonRep_S<n> (players, total rep earned) and
	  SeasonCrew_S<n> (crews, turf points). Also handles Infamy prestige requests.
]]

local DataStoreService = game:GetService("DataStoreService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Crews = require(ReplicatedStorage.Shared.Config.Crews)
local Regions = require(ReplicatedStorage.Shared.Config.World.Regions)
local RateLimiter = require(ReplicatedStorage.Shared.Util.RateLimiter)
local CrewService = require(script.Parent.CrewService)
local HeistService = require(script.Parent.HeistService)
local JobService = require(script.Parent.JobService)
local LootService = require(script.Parent.LootService)
local PlayerSessionService = require(script.Parent.PlayerSessionService)
local RaceService = require(script.Parent.RaceService)
local RankService = require(script.Parent.RankService)
local RegionService = require(script.Parent.RegionService)
local Net = require(script.Parent.Parent.Net)

type DistrictTurf = { Points: { [string]: number }, Names: { [string]: string } }
type BoardCache = { At: number, Data: Net.SeasonBoardData }

local SEASON_LENGTH = Crews.SeasonLengthDays * 86400
local BOARD_CACHE_SECONDS = 60

local turfStore: DataStore? = nil
local season = 0
local turf: { [string]: DistrictTurf } = {} -- district -> merged totals
local pendingTurf: { [string]: { [string]: number } } = {} -- district -> crewId -> points
local pendingRep: { [string]: number } = {} -- userId -> rep
local pendingCrew: { [string]: number } = {} -- crewId -> points
local boardCache: { [string]: BoardCache } = {}
local nameCache: { [string]: string } = {}
local limiter = RateLimiter.new(3, 0.3)

local TurfService = {}
TurfService.Name = "TurfService"
TurfService.Dependencies = {
	"CrewService",
	"HeistService",
	"JobService",
	"LootService",
	"PlayerSessionService",
	"RaceService",
	"RankService",
	"RegionService",
}

local function districts(): { string }
	local list: { string } = {}
	for _, region in Regions do
		for _, district in region.Districts do
			table.insert(list, district.Id)
		end
	end
	table.sort(list)
	return list
end

local DISTRICTS = districts()

local function currentSeason(): number
	return math.floor((os.time() - Crews.SeasonEpoch) / SEASON_LENGTH) + 1
end

local function seasonEndsAt(n: number): number
	return Crews.SeasonEpoch + n * SEASON_LENGTH
end

local function ownerOf(district: string): (string?, number)
	local entry = turf[district]
	if not entry then
		return nil, 0
	end
	local best: string? = nil
	local bestPoints = 0
	for crewId, points in entry.Points do
		if points > bestPoints then
			best, bestPoints = crewId, points
		end
	end
	return best, bestPoints
end

function TurfService.GetOwner(district: string): string?
	return (ownerOf(district))
end

function TurfService.GetSeason(): number
	return season
end

local function turfInfo(): { Net.TurfEntry }
	local list: { Net.TurfEntry } = {}
	for _, district in DISTRICTS do
		if #list >= 16 then
			break
		end
		local owner, points = ownerOf(district)
		local entry = turf[district]
		table.insert(list, {
			District = string.sub(district, 1, 24),
			Owner = string.sub(if owner and entry then entry.Names[owner] or "" else "", 1, 24),
			Points = math.clamp(math.floor(points), 0, 4294967295),
		})
	end
	return list
end

local function publish()
	for _, district in DISTRICTS do
		local owner = ownerOf(district)
		local entry = turf[district]
		ReplicatedStorage:SetAttribute(`Turf_{district}`, if owner and entry then entry.Names[owner] else nil)
	end
	ReplicatedStorage:SetAttribute("Season", season)
	ReplicatedStorage:SetAttribute("SeasonEndsAt", seasonEndsAt(season))
	local info = turfInfo()
	for _, player in Players:GetPlayers() do
		Net.TurfInfo.Fire(player, info)
	end
end

-- Award turf points to the player's crew in the district containing `position`.
function TurfService.AddPoints(player: Player, position: Vector3, points: number)
	local crewId = CrewService.GetCrewId(player)
	if not crewId or points <= 0 then
		return
	end
	local _, district = RegionService.GetAt(position)
	if district == "" then
		return
	end
	local bucket = pendingTurf[district] or {}
	pendingTurf[district] = bucket
	bucket[crewId] = (bucket[crewId] or 0) + points
	pendingCrew[crewId] = (pendingCrew[crewId] or 0) + points
	-- Reflect locally right away so the owner flips without waiting for the flush.
	local entry = turf[district] or { Points = {}, Names = {} }
	turf[district] = entry
	entry.Points[crewId] = (entry.Points[crewId] or 0) + points
	local tag = player:GetAttribute("CrewTag")
	local name = player:GetAttribute("CrewName")
	if type(tag) == "string" and type(name) == "string" then
		entry.Names[crewId] = `[{tag}] {name}`
	end
end

local function characterPosition(player: Player): Vector3?
	local character = player.Character
	local root = if character then character:FindFirstChild("HumanoidRootPart") else nil
	return if root and root:IsA("BasePart") then root.Position else nil
end

local function loadTurf()
	local store = turfStore
	if not store then
		return
	end
	for _, district in DISTRICTS do
		local ok, raw = pcall(function()
			return store:GetAsync(district)
		end)
		if ok and type(raw) == "table" and type(raw.Points) == "table" then
			local entry: DistrictTurf = { Points = {}, Names = {} }
			for crewId, points in raw.Points do
				if type(crewId) == "string" and type(points) == "number" then
					entry.Points[crewId] = points
				end
			end
			if type(raw.Names) == "table" then
				for crewId, name in raw.Names do
					if type(crewId) == "string" and type(name) == "string" then
						entry.Names[crewId] = name
					end
				end
			end
			turf[district] = entry
		end
	end
end

local function flushTurf()
	local store = turfStore
	if not store then
		table.clear(pendingTurf)
		return
	end
	for district, bucket in pendingTurf do
		pendingTurf[district] = nil
		local names: { [string]: string } = {}
		local local_ = turf[district]
		for crewId in bucket do
			names[crewId] = if local_ then local_.Names[crewId] else nil
		end
		local ok, merged = pcall(function()
			return store:UpdateAsync(district, function(raw: any): any
				local points: { [string]: number } = {}
				local stored: { [string]: string } = {}
				if type(raw) == "table" then
					if type(raw.Points) == "table" then
						for crewId, value in raw.Points do
							if type(crewId) == "string" and type(value) == "number" then
								points[crewId] = value
							end
						end
					end
					if type(raw.Names) == "table" then
						for crewId, value in raw.Names do
							if type(crewId) == "string" and type(value) == "string" then
								stored[crewId] = value
							end
						end
					end
				end
				for crewId, value in bucket do
					points[crewId] = (points[crewId] or 0) + value
					stored[crewId] = names[crewId] or stored[crewId]
				end
				return { Points = points, Names = stored }
			end)
		end)
		if ok and type(merged) == "table" then
			local entry: DistrictTurf = { Points = {}, Names = {} }
			for crewId, value in (merged :: any).Points do
				entry.Points[crewId] = value
			end
			for crewId, value in (merged :: any).Names do
				entry.Names[crewId] = value
			end
			turf[district] = entry
		else
			-- Retry next flush.
			local retry = pendingTurf[district] or {}
			pendingTurf[district] = retry
			for crewId, value in bucket do
				retry[crewId] = (retry[crewId] or 0) + value
			end
		end
	end
end

local function flushBoard(storeName: string, pending: { [string]: number })
	local ok, store = pcall(function()
		return DataStoreService:GetOrderedDataStore(storeName)
	end)
	if not ok then
		table.clear(pending)
		return
	end
	for id, amount in pending do
		pending[id] = nil
		local saved = pcall(function()
			(store :: any):UpdateAsync(id, function(current: any): any
				return math.floor((if type(current) == "number" then current else 0) + amount)
			end)
		end)
		if not saved then
			pending[id] = (pending[id] or 0) + amount
		end
	end
end

local function flush()
	local now = currentSeason()
	if now ~= season then
		-- New season: wipe local state and start fresh stores.
		season = now
		table.clear(turf)
		table.clear(pendingTurf)
		table.clear(pendingRep)
		table.clear(pendingCrew)
		table.clear(boardCache)
		local ok, store = pcall(function()
			return DataStoreService:GetDataStore(`Turf_S{season}`)
		end)
		turfStore = if ok then store else nil
		loadTurf()
	else
		flushTurf()
	end
	flushBoard(`SeasonRep_S{season}`, pendingRep)
	flushBoard(`SeasonCrew_S{season}`, pendingCrew)
	publish()
end

local function resolveName(kind: string, id: string): string
	local cacheKey = `{kind}:{id}`
	if nameCache[cacheKey] then
		return nameCache[cacheKey]
	end
	local name = id
	if kind == "Crews" then
		name = CrewService.GetName(id)
	else
		local userId = tonumber(id)
		local online = if userId then Players:GetPlayerByUserId(userId) else nil
		if online then
			name = online.DisplayName
		elseif userId then
			local ok, result = pcall(function()
				return Players:GetNameFromUserIdAsync(userId)
			end)
			if ok and type(result) == "string" then
				name = result
			end
		end
	end
	nameCache[cacheKey] = name
	return name
end

local function onBoardRequest(player: Player, kind: "Players" | "Crews")
	if not limiter:Allow(player) then
		return
	end
	local cached = boardCache[kind]
	if cached and os.clock() - cached.At < BOARD_CACHE_SECONDS then
		Net.SeasonBoard.Fire(player, cached.Data)
		return
	end
	local entries: { Net.BoardEntry } = {}
	local storeName = if kind == "Crews" then `SeasonCrew_S{season}` else `SeasonRep_S{season}`
	local ok, pages = pcall(function()
		local store = DataStoreService:GetOrderedDataStore(storeName)
		return (store :: any):GetSortedAsync(false, Crews.BoardSize)
	end)
	if ok and pages then
		local page = (pages :: any):GetCurrentPage()
		for _, item in page do
			if type(item) == "table" and #entries < Crews.BoardSize then
				table.insert(entries, {
					Name = string.sub(resolveName(kind, tostring(item.key)), 1, 32),
					Value = tonumber(item.value) or 0,
				})
			end
		end
	end
	local data: Net.SeasonBoardData = { Kind = kind, Season = season, EndsAt = seasonEndsAt(season), Entries = entries }
	boardCache[kind] = { At = os.clock(), Data = data }
	Net.SeasonBoard.Fire(player, data)
end

local function onPrestige(player: Player, _value: number)
	if not limiter:Allow(player) then
		return
	end
	if RankService.Prestige(player) then
		local infamy = player:GetAttribute("Infamy")
		Net.Notify.Fire(player, { Kind = "Success", Text = `Infamy {infamy}! Criminal rank reset, badge unlocked.` })
	else
		Net.Notify.Fire(player, { Kind = "Warning", Text = "Reach the top criminal rank to gain Infamy" })
	end
end

function TurfService:Init() end

function TurfService:Start()
	season = currentSeason()
	local ok, store = pcall(function()
		return DataStoreService:GetDataStore(`Turf_S{season}`)
	end)
	turfStore = if ok then store else nil
	task.spawn(function()
		loadTurf()
		publish()
	end)

	LootService.AddRateModifier(function(player, fence)
		local crewId = CrewService.GetCrewId(player)
		if not crewId then
			return 0
		end
		local _, district = RegionService.GetAt(fence.Position)
		return if district ~= "" and TurfService.GetOwner(district) == crewId then Crews.TurfFenceBonus else 0
	end)

	HeistService.Escaped:Connect(function(player, site)
		TurfService.AddPoints(player, site.Center, site.Definition.Rep * Crews.TurfPoints.HeistEscape)
	end)
	RaceService.Finished:Connect(function(player, _raceId, place, _time)
		local position = characterPosition(player)
		if place == 1 and position then
			TurfService.AddPoints(player, position, Crews.TurfPoints.RaceWin)
		end
	end)
	JobService.Completed:Connect(function(player, _definition, _amount)
		local position = characterPosition(player)
		if position then
			TurfService.AddPoints(player, position, Crews.TurfPoints.JobDelivered)
		end
	end)
	RankService.RepAdded:Connect(function(player, _track, amount)
		if amount > 0 then
			local id = tostring(player.UserId)
			pendingRep[id] = (pendingRep[id] or 0) + amount
		end
	end)

	PlayerSessionService.ClientReady:Connect(function(session)
		Net.TurfInfo.Fire(session.Player, turfInfo())
	end)
	Net.SeasonBoardRequest.On(onBoardRequest)
	Net.PrestigeRequest.On(onPrestige)

	task.spawn(function()
		local convoyTick = 0
		while true do
			task.wait(Crews.TurfFlushSeconds)
			convoyTick += Crews.TurfFlushSeconds
			if convoyTick >= 60 then
				convoyTick = 0
				for _, player in Players:GetPlayers() do
					local position = characterPosition(player)
					if player:GetAttribute("InConvoy") and position then
						TurfService.AddPoints(player, position, Crews.TurfPoints.ConvoyMinute)
					end
				end
			end
			flush()
		end
	end)

	game:BindToClose(function()
		flushTurf()
		flushBoard(`SeasonRep_S{season}`, pendingRep)
		flushBoard(`SeasonCrew_S{season}`, pendingCrew)
	end)
end

return TurfService
