--!strict
--[[
	PoliceAIService — pooled AI patrol officers (Features.AiPolice, off by default).
	When wanted criminals outnumber on-duty human police, units spawn near the suspect's
	last-known position, path toward them (PathfindingService), taser on sight and cuff
	stunned/downed suspects. Units act as WantedService observers, can be shot
	(Damageable → CombatService.StructureDamaged, reported as AssaultOnOfficer) and
	despawn when idle. Arrests by AI pay no bounty.
]]

local PathfindingService = game:GetService("PathfindingService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Game = require(ReplicatedStorage.Shared.Config.Game)
local PoliceAI = require(ReplicatedStorage.Shared.Config.PoliceAI)
local Logger = require(ReplicatedStorage.Shared.Core.Logger)
local CombatService = require(script.Parent.CombatService)
local CrimeService = require(script.Parent.CrimeService)
local RoadNetworkService = require(script.Parent.RoadNetworkService)
local TeamService = require(script.Parent.TeamService)
local WantedService = require(script.Parent.WantedService)

local log = Logger.new("PoliceAI")

type Unit = {
	Model: Model,
	Humanoid: Humanoid,
	Root: BasePart,
	Target: Player?,
	LastTaser: number,
	LastPath: number,
	Waypoints: { Vector3 },
	IdleSince: number,
}

local units: { Unit } = {}
local folder: Folder

local PoliceAIService = {}
PoliceAIService.Name = "PoliceAIService"
PoliceAIService.Dependencies = { "CombatService", "CrimeService", "RoadNetworkService", "TeamService", "WantedService" }

local function rootOf(player: Player): BasePart?
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	return if root and root:IsA("BasePart") then root else nil
end

local function stars(player: Player): number
	local value = player:GetAttribute("Stars")
	return if type(value) == "number" then value else 0
end

local function lineOfSight(from: Vector3, to: Vector3, ignore: { Instance }): boolean
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = ignore
	return workspace:Raycast(from, to - from, params) == nil
end

local function buildRig(at: CFrame): Model
	local model: Model
	local created: Model? = nil
	pcall(function()
		local description = Instance.new("HumanoidDescription")
		description.TorsoColor = Color3.fromRGB(30, 60, 140)
		description.LeftArmColor = Color3.fromRGB(30, 60, 140)
		description.RightArmColor = Color3.fromRGB(30, 60, 140)
		description.LeftLegColor = Color3.fromRGB(20, 26, 50)
		description.RightLegColor = Color3.fromRGB(20, 26, 50)
		local rig: Instance = (Players :: any):CreateHumanoidModelFromDescriptionAsync(description, Enum.HumanoidRigType.R15)
		if rig:IsA("Model") then
			created = rig
		end
	end)
	if created then
		model = created
	else
		-- Minimal fallback rig.
		model = Instance.new("Model")
		local root = Instance.new("Part")
		root.Name = "HumanoidRootPart"
		root.Size = Vector3.new(2, 2, 1)
		root.Transparency = 1
		root.Parent = model
		local torso = Instance.new("Part")
		torso.Name = "Torso"
		torso.Size = Vector3.new(2, 3, 1)
		torso.Color = Color3.fromRGB(30, 60, 140)
		torso.Parent = model
		local weld = Instance.new("WeldConstraint")
		weld.Part0 = root
		weld.Part1 = torso
		weld.Parent = root
		local humanoid = Instance.new("Humanoid")
		humanoid.HipHeight = 2
		humanoid.Parent = model
		model.PrimaryPart = root
	end
	model.Name = "PatrolOfficer"
	model:SetAttribute("Damageable", true)
	model:SetAttribute("PoliceUnit", true)
	model:PivotTo(at)
	return model
end

local function spawnUnit(target: Player): Unit?
	local root = rootOf(target)
	if not root then
		return nil
	end
	local graph = RoadNetworkService.Get()
	local rng = Random.new()
	local angle = rng:NextNumber(0, math.pi * 2)
	local distance = rng:NextNumber(PoliceAI.SpawnDistance.Min, PoliceAI.SpawnDistance.Max)
	local guess = root.Position + Vector3.new(math.cos(angle), 0, math.sin(angle)) * distance
	local node = graph:Nearest(guess)
	local spawnAt = if node then node.Position else guess
	local model = buildRig(CFrame.new(spawnAt + Vector3.new(0, 4, 0)))
	local humanoid = model:FindFirstChildOfClass("Humanoid")
	local unitRoot = model:FindFirstChild("HumanoidRootPart")
	if not humanoid or not unitRoot or not unitRoot:IsA("BasePart") then
		model:Destroy()
		return nil
	end
	humanoid.WalkSpeed = PoliceAI.WalkSpeed
	humanoid.MaxHealth = PoliceAI.MaxHealth
	humanoid.Health = PoliceAI.MaxHealth
	humanoid.DisplayName = "Patrol Officer"
	model.Parent = folder
	unitRoot:SetNetworkOwner(nil)
	local unit: Unit = {
		Model = model,
		Humanoid = humanoid,
		Root = unitRoot,
		Target = target,
		LastTaser = 0,
		LastPath = 0,
		Waypoints = {},
		IdleSince = os.clock(),
	}
	humanoid.Died:Once(function()
		task.delay(5, function()
			model:Destroy()
		end)
	end)
	table.insert(units, unit)
	return unit
end

local function despawn(unit: Unit)
	local index = table.find(units, unit)
	if index then
		table.remove(units, index)
	end
	unit.Model:Destroy()
end

local function wantedSuspects(): { Player }
	local list: { Player } = {}
	for _, player in Players:GetPlayers() do
		if stars(player) > 0 and not player:GetAttribute("Jailed") and TeamService.IsCriminal(player) then
			table.insert(list, player)
		end
	end
	return list
end

local function desiredUnits(): number
	local suspects = wantedSuspects()
	local humans = #TeamService.GetPlayers("Police")
	if #suspects == 0 or humans >= #suspects * PoliceAI.HumanCoverageRatio then
		return 0
	end
	local total = 0
	for _, suspect in suspects do
		total += stars(suspect) * PoliceAI.UnitsPerStar
	end
	return math.min(PoliceAI.MaxUnits, total)
end

local function pathTo(unit: Unit, goal: Vector3)
	local now = os.clock()
	if now - unit.LastPath < PoliceAI.RepathSeconds then
		return
	end
	unit.LastPath = now
	task.spawn(function()
		local path = PathfindingService:CreatePath({ AgentRadius = 2, AgentHeight = 5, AgentCanJump = true })
		local ok = pcall(function()
			path:ComputeAsync(unit.Root.Position, goal)
		end)
		if ok and path.Status == Enum.PathStatus.Success then
			local points: { Vector3 } = {}
			for _, waypoint in path:GetWaypoints() do
				table.insert(points, waypoint.Position)
			end
			table.remove(points, 1)
			unit.Waypoints = points
		else
			unit.Waypoints = { goal }
		end
	end)
end

local function tickUnit(unit: Unit)
	if unit.Humanoid.Health <= 0 then
		return
	end
	local target = unit.Target
	if not target or target.Parent ~= Players or stars(target) <= 0 or target:GetAttribute("Jailed") then
		-- Retarget to the closest wanted suspect.
		local best: Player? = nil
		local bestDistance = math.huge
		for _, suspect in wantedSuspects() do
			local root = rootOf(suspect)
			if root then
				local distance = (root.Position - unit.Root.Position).Magnitude
				if distance < bestDistance then
					best, bestDistance = suspect, distance
				end
			end
		end
		unit.Target = best
		target = best
	end
	if not target then
		return
	end
	unit.IdleSince = os.clock()
	local root = rootOf(target)
	local known = target:GetAttribute("LastKnown")
	local goal = if root and target:GetAttribute("WantedState") == "Spotted"
		then root.Position
		elseif typeof(known) == "Vector3" then known
		else nil
	if not goal then
		return
	end
	local distance = if root then (root.Position - unit.Root.Position).Magnitude else math.huge
	local now = os.clock()
	if root and distance <= PoliceAI.CuffRange and (target:GetAttribute("Tased") or target:GetAttribute("Downed")) then
		unit.Humanoid:MoveTo(unit.Root.Position)
		if CombatService.ArrestBy(target, nil) then
			log:Info(`AI unit arrested {target.Name}`)
		end
		return
	end
	if root and distance <= PoliceAI.TaserRange and now - unit.LastTaser > PoliceAI.TaserCooldown then
		local ignore: { Instance } = { unit.Model }
		if target.Character then
			table.insert(ignore, target.Character)
		end
		if lineOfSight(unit.Root.Position + Vector3.new(0, 1.5, 0), root.Position, ignore) then
			unit.LastTaser = now
			CombatService.Tase(target)
		end
	end
	pathTo(unit, goal)
	local nextPoint = unit.Waypoints[1]
	if nextPoint then
		if (nextPoint - unit.Root.Position).Magnitude < 4 then
			table.remove(unit.Waypoints, 1)
			nextPoint = unit.Waypoints[1]
		end
		if nextPoint then
			unit.Humanoid:MoveTo(nextPoint)
		end
	end
end

local function observer(suspect: Player, root: BasePart): boolean
	for _, unit in units do
		if unit.Humanoid.Health > 0 and (unit.Root.Position - root.Position).Magnitude <= PoliceAI.SightRange then
			local ignore: { Instance } = { unit.Model }
			if suspect.Character then
				table.insert(ignore, suspect.Character)
			end
			if lineOfSight(unit.Root.Position + Vector3.new(0, 1.5, 0), root.Position, ignore) then
				return true
			end
		end
	end
	return false
end

function PoliceAIService.GetUnits(): { Unit }
	return units
end

function PoliceAIService:Init()
	folder = Instance.new("Folder")
	folder.Name = "PoliceUnits"
	folder.Parent = workspace
end

function PoliceAIService:Start()
	if not Game.Features.AiPolice then
		return
	end
	WantedService.AddObserver(observer)
	CombatService.StructureDamaged:Connect(function(model: Instance, amount: number, attacker: Player)
		for _, unit in units do
			if unit.Model == model then
				unit.Humanoid:TakeDamage(amount * 3)
				if TeamService.IsCriminal(attacker) then
					CrimeService.Report({
						Kind = "AssaultOnOfficer",
						Offender = attacker,
						Source = "Officer",
						Position = unit.Root.Position,
						OccurredAt = workspace:GetServerTimeNow(),
					})
				end
				return
			end
		end
	end)
	local accumulator = 0
	RunService.Heartbeat:Connect(function(dt)
		accumulator += dt
		if accumulator < PoliceAI.Tick then
			return
		end
		accumulator = 0
		-- Scale the pool.
		local alive = 0
		for _, unit in units do
			if unit.Humanoid.Health > 0 then
				alive += 1
			end
		end
		local desired = desiredUnits()
		if alive < desired then
			local suspects = wantedSuspects()
			if #suspects > 0 then
				spawnUnit(suspects[math.random(1, #suspects)])
			end
		end
		for _, unit in table.clone(units) do
			if unit.Model.Parent == nil then
				local index = table.find(units, unit)
				if index then
					table.remove(units, index)
				end
			elseif desired == 0 and os.clock() - unit.IdleSince > PoliceAI.DespawnIdleSeconds then
				despawn(unit)
			else
				tickUnit(unit)
			end
		end
	end)
end

return PoliceAIService
