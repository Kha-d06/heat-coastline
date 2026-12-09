--[[
	Lune unit tests for pure game modules (configs, data migrations, shared logic).
	Modules are loaded from the Rojo sourcemap into an in-memory DataModel, so the same
	`require(script.Parent...)` paths used in Roblox work here.

	Usage (after `rojo sourcemap default.project.json -o sourcemap.json`):
		lune run tools/unit-tests.luau .
	Exits non-zero when any test fails.
]]

local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")
local roblox = require("@lune/roblox")
local serde = require("@lune/serde")

local ROOT = process.args[1] or "."
local game = roblox.Instance.new("DataModel")
local sourcemap = serde.decode("json", fs.readFile(ROOT .. "/sourcemap.json"))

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
	for _, path in node.filePaths or {} do
		if string.match(path, "%.luau?$") then
			fileOf[inst] = ROOT .. "/" .. path
		end
	end
	for _, child in node.children or {} do
		build(child, inst)
	end
end
build(sourcemap, nil)

-- Lune's roblox library has no Random: a small deterministic LCG with the same API.
local RandomPolyfill = {}
RandomPolyfill.__index = RandomPolyfill
function RandomPolyfill.new(seed: number?)
	return setmetatable({ state = math.floor(seed or os.clock() * 1e6) % 2147483647 + 1 }, RandomPolyfill)
end
function RandomPolyfill:NextNumber(min: number?, max: number?): number
	self.state = (self.state * 48271) % 2147483647
	local unit = self.state / 2147483647
	local low, high = min or 0, max or 1
	return low + (high - low) * unit
end
function RandomPolyfill:NextInteger(min: number, max: number): number
	return math.min(max, min + math.floor(self:NextNumber() * (max - min + 1)))
end

local cache = {}
local function requireInst(inst)
	if cache[inst] ~= nil then
		return cache[inst]
	end
	local path = fileOf[inst]
	assert(path, "no file for " .. inst:GetFullName())
	local env = setmetatable({
		game = game,
		script = inst,
		require = requireInst,
		Instance = roblox.Instance,
		Vector3 = roblox.Vector3,
		CFrame = roblox.CFrame,
		Color3 = roblox.Color3,
		Enum = roblox.Enum,
		UDim2 = roblox.UDim2,
		UDim = roblox.UDim,
		Vector2 = roblox.Vector2,
		NumberRange = roblox.NumberRange,
		Random = RandomPolyfill,
	}, { __index = _G })
	local fn = luau.load(fs.readFile(path), { debugName = path, environment = env })
	local result = fn()
	cache[inst] = result
	return result
end

local function load(path: string)
	local inst = game
	for segment in string.gmatch(path, "[^%.]+") do
		inst = if inst == game then game:GetService(segment) else inst:FindFirstChild(segment)
		assert(inst, "missing " .. path)
	end
	return requireInst(inst)
end

-- ── Tiny test runner ────────────────────────────────────────────────
local passed, failed = 0, 0
local function test(name: string, fn: () -> ())
	local ok, err = pcall(fn)
	if ok then
		passed += 1
		print("  ok   " .. name)
	else
		failed += 1
		print("  FAIL " .. name .. "\n       " .. tostring(err))
	end
end
local function expect(condition: any, message: string)
	if not condition then
		error(message, 2)
	end
end

local Shared = "ReplicatedStorage.Shared"
local Economy = load(Shared .. ".Config.Economy")
local Heists = load(Shared .. ".Config.Heists")
local Customization = load(Shared .. ".Config.Customization")
local Housing = load(Shared .. ".Config.Housing")
local Pass = load(Shared .. ".Config.Pass")
local Cosmetics = load(Shared .. ".Config.Cosmetics")
local Vehicles = load(Shared .. ".Config.Vehicles")
local Progression = load(Shared .. ".Config.Progression")
local Pursuit = load(Shared .. ".Config.Pursuit")
local Events = load(Shared .. ".Config.Events")
local Cosmetics = load(Shared .. ".Config.Cosmetics")
local PrivateServer = load(Shared .. ".Config.PrivateServer")
local Tutorial = load(Shared .. ".Config.Tutorial")
local Prep = load(Shared .. ".Config.Prep")
local Minigame = load(Shared .. ".World.Minigame")
local RoadGraph = load(Shared .. ".World.RoadGraph")
local Template = load("ServerScriptService.Server.Data.Template")
local Migrations = load("ServerScriptService.Server.Data.Migrations")

local function deepCopy(value)
	if type(value) ~= "table" then
		return value
	end
	local copy = {}
	for key, inner in value do
		copy[key] = deepCopy(inner)
	end
	return copy
end

print("Data")
test("template schema matches migration chain", function()
	expect(Template.Template.SchemaVersion == Template.CurrentSchema, "template SchemaVersion drifted")
	expect(Template.CurrentSchema >= 3, "expected schema v3+")
end)
test("v1 profile migrates to current schema", function()
	-- Simulates DataService: Reconcile (template fill) then Migrate.
	local data = deepCopy(Template.Template)
	data.SchemaVersion = 1
	data.Receipts = { good = 123, [5] = 9, bad = "x" }
	data.Entitlements = nil
	data.Vehicles = {}
	for index = 1, 6 do
		data.Vehicles["V" .. index] = { Model = "Sedan" }
	end
	Migrations.Migrate(data, Template.CurrentSchema)
	expect(data.SchemaVersion == Template.CurrentSchema, "SchemaVersion not bumped")
	expect(data.Receipts.good == 123 and data.Receipts.bad == nil and data.Receipts[5] == nil, "receipts not normalised")
	expect(type(data.Entitlements) == "table", "entitlements missing")
	expect(data.Tutorial.Completed and data.Tutorial.Skipped, "veterans should skip the tutorial")
	expect(data.GarageSlots == 6, "garage slots should cover owned cars (got " .. tostring(data.GarageSlots) .. ")")
end)
test("current profile is untouched by migrate", function()
	local data = deepCopy(Template.Template)
	Migrations.Migrate(data, Template.CurrentSchema)
	expect(data.Tutorial.Completed == false, "new players must get the tutorial")
	expect(data.GarageSlots == Progression.Garage.BaseSlots, "base garage slots mismatch")
end)

print("Economy")
test("rank thresholds are ascending", function()
	local last = -1
	for _, threshold in Economy.RankThresholds do
		expect(threshold > last, "threshold not ascending")
		last = threshold
	end
	expect(Economy.RankForRep(0) <= 1, "rank at 0 rep")
	expect(Economy.RankForRep(math.huge) == #Economy.RankThresholds, "max rank")
end)

print("Heists")
test("every heist ends with an Escape stage", function()
	for id, definition in Heists.Definitions do
		expect(definition.Id == id, id .. " id mismatch")
		expect(definition.Stages[#definition.Stages].Kind == "Escape", id .. " must end with Escape")
	end
end)
test("runs reference real vehicles and heists", function()
	for kind, run in Heists.Runs do
		expect(run.Kind == kind, kind .. " kind mismatch")
		expect(Vehicles.Definitions[run.Vehicle], kind .. " vehicle missing")
		expect(Vehicles.Colors[run.Color], kind .. " colour missing")
		expect(run.HeistId == nil or Heists.Definitions[run.HeistId], kind .. " heist missing")
	end
end)
test("hot heist pool + roles", function()
	for _, id in Heists.HotHeist.Pool do
		expect(Heists.Definitions[id], "hot heist " .. id .. " missing")
	end
	for id, role in Heists.Roles do
		expect(role.Id == id, "role id mismatch " .. id)
	end
end)
test("minigames are deterministic", function()
	expect(Minigame.Code(12345, 2) == Minigame.Code(12345, 2), "code not deterministic")
	expect(Minigame.Timing(1).Hits >= 1, "timing hits")
end)

print("World")
test("road graph routes across links", function()
	local graph = RoadGraph.new({
		{ Id = 1, Position = roblox.Vector3.new(0, 0, 0), Class = "Street", Links = { 2 } },
		{ Id = 2, Position = roblox.Vector3.new(100, 0, 0), Class = "Street", Links = { 3 } },
		{ Id = 3, Position = roblox.Vector3.new(100, 0, 100), Class = "Highway", Links = {} },
		{ Id = 4, Position = roblox.Vector3.new(500, 0, 500), Class = "Street", Links = { 99 } },
	})
	expect(graph.Count == 4, "node count")
	local path = graph:FindPath(roblox.Vector3.new(1, 0, 1), roblox.Vector3.new(99, 0, 99))
	expect(#path >= 2, "expected a path, got " .. #path)
	expect(graph:Nearest(roblox.Vector3.new(490, 0, 490)).Id == 4, "nearest node")
end)

print("Progression")
test("challenge ids unique and pools large enough", function()
	local seen = {}
	for _, pool in { Progression.Daily, Progression.Weekly } do
		for _, challenge in pool do
			expect(not seen[challenge.Id], "duplicate challenge " .. challenge.Id)
			seen[challenge.Id] = true
			expect(challenge.Goal > 0, challenge.Id .. " goal")
		end
	end
	expect(#Progression.Daily >= Progression.DailyCount, "daily pool too small")
	expect(#Progression.Weekly >= Progression.WeeklyCount, "weekly pool too small")
end)
test("reward vehicles exist and are not sold", function()
	local function check(reward, label)
		if reward and reward.Vehicle then
			local definition = Vehicles.Definitions[reward.Vehicle]
			expect(definition, label .. " vehicle missing")
			expect(not definition.Purchasable, label .. " rare car is purchasable")
		end
	end
	for _, challenge in Progression.Weekly do
		check(challenge.Reward, challenge.Id)
	end
	for _, achievement in Progression.Achievements do
		check(achievement.Reward, achievement.Id)
	end
end)
test("businesses have per-level tables", function()
	for id, business in Progression.Businesses do
		expect(#business.IncomePerHour == #business.UpgradePrices + 1, id .. " upgrade table length")
		expect(#business.LaunderCapBonus == #business.IncomePerHour, id .. " launder table length")
	end
	local bonus = Progression.LaunderCapBonus({ Laundromat = { Level = 2, Stored = 0, LastTick = 0 } })
	expect(bonus == Progression.Businesses.Laundromat.LaunderCapBonus[2], "launder cap bonus")
end)

print("Systems")
test("pursuit unlocks ascend by rank", function()
	local last = 0
	for _, unlock in Pursuit.Unlocks do
		expect(unlock.Rank >= last, "unlock order")
		last = unlock.Rank
	end
end)
test("live events reference real content", function()
	for _, id in Events.Rotation do
		local definition = Events.Definitions[id]
		expect(definition, "rotation id " .. id)
		expect(definition.RewardWrap == nil or Cosmetics.Wraps[definition.RewardWrap], id .. " wrap missing")
	end
end)
test("private server defaults are valid options", function()
	for _, setting in PrivateServer.Settings do
		expect(table.find(setting.Options, setting.Default), setting.Key .. " default")
		expect(#setting.Options == #setting.OptionLabels, setting.Key .. " labels")
	end
end)
test("tutorial tracks have steps", function()
	for track, steps in Tutorial.Tracks do
		expect(#steps > 0, track .. " empty")
	end
end)

print("Expansion")
test("prep boards reference real heists and preps", function()
	for finale, board in Prep.Boards do
		expect(Heists.Definitions[finale], "finale " .. finale)
		for _, prepId in board do
			local prep = Prep.Preps[prepId]
			expect(prep and prep.Id == prepId, "prep " .. prepId)
		end
	end
end)

test("customization defaults exist and ids are unique per slot", function()
	for _, slot in Customization.Slots do
		expect(Customization.Find(slot, Customization.Defaults[slot]), "default for " .. slot)
		local seen = {}
		for _, option in Customization.Options[slot] do
			expect(not seen[option.Id], "duplicate " .. slot .. "." .. option.Id)
			seen[option.Id] = true
			expect(option.Price >= 0, "price " .. option.Id)
		end
	end
end)

test("every furniture piece fits in every apartment", function()
	for apartmentId, apartment in Housing.Apartments do
		expect(apartment.Slots > 0 and apartment.Price > 0, "apartment " .. apartmentId)
		for itemId, item in Housing.Furniture do
			local reach = math.max(item.Size.X, item.Size.Z) / 2
			expect(reach < apartment.Size.X / 2 and reach < apartment.Size.Z / 2, itemId .. " in " .. apartmentId)
			expect(item.Size.Y < apartment.Size.Y, itemId .. " height in " .. apartmentId)
		end
	end
end)

test("pass rewards reference real wraps", function()
	expect(#Pass.Tiers == Pass.TierCount, "tier count")
	for tier, rewards in Pass.Tiers do
		for _, reward in { rewards.Free, rewards.Premium } do
			if reward and reward.Kind == "Wrap" then
				expect(Cosmetics.Wraps[reward.Id], `tier {tier} wrap {reward.Id}`)
			end
		end
		-- Premium is cosmetic-only (product rule).
		expect(rewards.Premium == nil or rewards.Premium.Kind ~= "Cash", `tier {tier} premium cash`)
	end
	expect(Pass.Season(1767225600) == 1, "season 1 starts at the epoch")
end)

test("service dependencies exist and form no cycle", function()
	local dir = ROOT .. "/src/server/Services"
	local deps = {}
	for _, file in fs.readDir(dir) do
		local name = string.match(file, "^(%w+)%.luau$")
		if name then
			local source = fs.readFile(dir .. "/" .. file)
			local list = string.match(source, name .. "%.Dependencies = (%b{})") or "{}"
			deps[name] = {}
			for dep in string.gmatch(list, '"(%w+)"') do
				table.insert(deps[name], dep)
			end
		end
	end
	local state = {}
	local function visit(name: string, path: string)
		expect(deps[name] ~= nil, "unknown dependency " .. name .. " via " .. path)
		if state[name] == "done" or deps[name] == nil then
			return
		end
		expect(state[name] ~= "visiting", "cycle: " .. path .. " -> " .. name)
		if state[name] == "visiting" then
			return
		end
		state[name] = "visiting"
		for _, dep in deps[name] do
			visit(dep, path .. " -> " .. name)
		end
		state[name] = "done"
	end
	for name in deps do
		visit(name, "")
	end
end)

test("locale table is well formed", function()
	local text = fs.readFile(ROOT .. "/src/locale/Game.csv")
	local lines = string.split(text, "\n")
	local header = string.split(lines[1], ",")
	expect(header[1] == "Key" and header[2] == "Source", "header")
	local keys = {}
	local rows = 0
	for index = 2, #lines do
		local line = lines[index]
		if line ~= "" then
			rows += 1
			-- Every row has a value for every column (no embedded commas in this table).
			local cells = string.split(line, ",")
			expect(#cells == #header, `row {index} has {#cells} cells`)
			expect(not keys[cells[1]], "duplicate key " .. cells[1])
			keys[cells[1]] = true
			for column = 5, #header do
				expect(cells[column] ~= "", `row {index} missing {header[column]}`)
			end
		end
	end
	expect(rows >= 40, "expected the core UI strings")
end)

test("phone apps have unique ids and a translation", function()
	local text = fs.readFile(ROOT .. "/src/locale/Game.csv")
	local builder = fs.readFile(ROOT .. "/src/shared/UI/Builder.luau")
	local seen = {}
	for id, label in string.gmatch(builder, '{ Id = "(%w+)", Glyph = "[^"]*", Label = "([^"]+)"') do
		expect(not seen[id], "duplicate phone app " .. id)
		seen[id] = true
		expect(string.find(text, "," .. label .. ",", 1, true) ~= nil, "no translation for app label " .. label)
	end
	expect(seen.Home and seen.Pass and seen.Social and seen.News, "new apps listed")
end)

test("activities, social and crew configs are sane", function()
	local Activities = load(Shared .. ".Config.Activities")
	local Social = load(Shared .. ".Config.Social")
	local Crews = load(Shared .. ".Config.Crews")
	expect(Activities.Drift.MinAngle < Activities.Drift.MaxAngle, "drift angles")
	for id, trail in Activities.Trails do
		expect(trail.Id == id and trail.TimeLimit > 0 and trail.Prize > 0, "trail " .. id)
	end
	expect(Activities.Derby.MinPlayers >= 2, "derby needs two")
	expect(Social.Bounty.Min > 0 and Social.Bounty.Min < Social.Bounty.Max, "bounty range")
	expect(Social.Mentor.RookieMaxRep < Social.Mentor.GraduateRep, "rookies graduate above the rookie cap")
	for index = 2, #Crews.Levels do
		expect(Crews.Levels[index] > Crews.Levels[index - 1], "crew levels ascend")
	end
	expect(Crews.LevelFor(0) == 1 and Crews.LevelFor(Crews.Levels[3]) == 3, "level lookup")
end)

test("traffic signals never show two greens", function()
	local Signals = load(Shared .. ".World.Signals")
	local Config = load(Shared .. ".Config.Signals")
	expect(Config.GreenSeconds > 0 and Config.YellowSeconds > 0 and Config.AllRedSeconds > 0, "signal timings positive")
	for nodeId = 1, 40 do
		local greens, reds = 0, 0
		for tenth = 0, math.floor(Signals.Period() * 10) do
			local t = 1000 + tenth / 10
			local x, z = Signals.State(nodeId, "X", t), Signals.State(nodeId, "Z", t)
			expect(not (x ~= "Red" and z ~= "Red"), `node {nodeId} conflicting at {t}`)
			if x == "Green" then
				greens += 1
			end
			if x == "Red" and z == "Red" then
				reds += 1
			end
			if x == "Red" then
				expect(Signals.UntilGreen(nodeId, "X", t) > 0, "red waits for green")
			end
		end
		expect(greens > 0 and reds > 0, `node {nodeId} cycles through green and all-red`)
	end
	expect(Signals.AxisOf(roblox.Vector3.new(5, 0, 1)) == "X" and Signals.AxisOf(roblox.Vector3.new(1, 0, -5)) == "Z", "axis of travel")
end)

test("fines config is consistent", function()
	local Fines = load(Shared .. ".Config.Fines")
	for id, offence in Fines.Offences do
		expect(offence.Fine > 0 and offence.Points >= 0 and #offence.Label > 0, "offence " .. id)
	end
	for _, id in Fines.OfficerOrder do
		expect(Fines.Offences[id] and Fines.Offences[id].Officer, "officer offence " .. id)
	end
	expect(Fines.MaxPoints > 0 and Fines.DueSeconds > 0 and Fines.SuspensionSeconds > 0, "fine timings")
	expect(Fines.Ticket.Commission > 0 and Fines.Ticket.Commission < 1, "commission share")
	expect(string.find(fs.readFile(ROOT .. "/src/shared/Config/Wanted.luau"), "OutstandingWarrant", 1, true) ~= nil, "warrant heat weight")
	expect(string.find(fs.readFile(ROOT .. "/src/server/Data/Template.luau"), "Fines = {", 1, true) ~= nil, "template has fines")
end)

print(string.format("\n%d passed, %d failed", passed, failed))
if failed > 0 then
	process.exit(1)
end
