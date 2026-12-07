--!strict
--[[
	PursuitService — police upgrades and getaway mechanics (Config/Pursuit).
	Police (unlocked by Police rank):
	  RadioRoadblock — Net.RoadblockCall drops barriers + a spike strip on the road ahead
	                   of the nearest wanted suspect.
	  K9             — officers on foot detect loot duffels nearby (reports Smuggling).
	  PIT            — a police car tapping a wanted car's rear quarter at speed spins it
	                   (model attributes SpinOutUntil/SpinOutDir, applied by the driver's client).
	  Spotlight      — a police helicopter keeps suspects beneath it spotted (WantedService observer).
	Getaways:
	  HideSpot — hide while unseen; police within RevealRange (or a Search) find you.
	  CarWash  — drive through to break the vehicle profile (costs cash, must be unseen).
	  Car swap — taking the wheel of a car police don't have on file breaks the profile.
]]

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Pursuit = require(ReplicatedStorage.Shared.Config.Pursuit)
local Tags = require(ReplicatedStorage.Shared.Config.Tags)
local Traffic = require(ReplicatedStorage.Shared.Config.Traffic)
local Logger = require(ReplicatedStorage.Shared.Core.Logger)
local Signal = require(ReplicatedStorage.Shared.Core.Signal)
local CombatService = require(script.Parent.CombatService)
local CrimeService = require(script.Parent.CrimeService)
local EconomyService = require(script.Parent.EconomyService)
local LootService = require(script.Parent.LootService)
local PlayerSessionService = require(script.Parent.PlayerSessionService)
local RankService = require(script.Parent.RankService)
local RoadNetworkService = require(script.Parent.RoadNetworkService)
local TeamService = require(script.Parent.TeamService)
local VehicleService = require(script.Parent.VehicleService)
local WantedService = require(script.Parent.WantedService)
local Net = require(script.Parent.Parent.Net)

local log = Logger.new("Pursuit")

type Hider = { Spot: BasePart, Since: number, Transparency: { [BasePart]: number } }

local hiders: { [Player]: Hider } = {}
local roadblockCooldown: { [Player]: number } = {}
local k9Cooldown: { [string]: number } = {}
local pitCooldown: { [Model]: number } = {}
local washCooldown: { [Player]: number } = {}

local pitted: Signal.Signal<Player> = Signal.new()
local washed: Signal.Signal<Player> = Signal.new()

local PursuitService = {}
PursuitService.Name = "PursuitService"
PursuitService.Pitted = pitted -- officer who landed a PIT
PursuitService.Washed = washed -- player whose vehicle profile a car wash broke
PursuitService.Dependencies = {
	"CombatService",
	"CrimeService",
	"EconomyService",
	"LootService",
	"PlayerSessionService",
	"RankService",
	"RoadNetworkService",
	"TeamService",
	"VehicleService",
	"WantedService",
}

local UNLOCK_RANK: { [Pursuit.UnlockId]: number } = {}
for _, unlock in Pursuit.Unlocks do
	UNLOCK_RANK[unlock.Id] = unlock.Rank
end

local function notify(player: Player, kind: "Info" | "Success" | "Warning" | "Danger", text: string)
	Net.Notify.Fire(player, { Kind = kind, Text = text })
end

local function rootOf(player: Player): BasePart?
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	return if root and root:IsA("BasePart") then root else nil
end

local function stars(player: Player): number
	local value = player:GetAttribute("Stars")
	return if type(value) == "number" then value else 0
end

function PursuitService.HasUnlock(player: Player, id: Pursuit.UnlockId): boolean
	return TeamService.IsPolice(player) and RankService.GetRank(player, "Police") >= (UNLOCK_RANK[id] or math.huge)
end

local function flat(vector: Vector3): Vector3
	local v = Vector3.new(vector.X, 0, vector.Z)
	return if v.Magnitude > 1e-3 then v.Unit else Vector3.new(0, 0, -1)
end

-- ── Radio roadblock ────────────────────────────────────────────────
local function onRoadblockCall(officer: Player, _payload: number)
	if not PursuitService.HasUnlock(officer, "RadioRoadblock") then
		notify(officer, "Warning", `Radio roadblocks unlock at Police rank {UNLOCK_RANK.RadioRoadblock}`)
		return
	end
	local now = os.clock()
	local readyAt = roadblockCooldown[officer] or 0
	if now < readyAt then
		notify(officer, "Warning", `Dispatch busy — {math.ceil(readyAt - now)}s`)
		return
	end
	local officerRoot = rootOf(officer)
	if not officerRoot then
		return
	end
	local settings = Pursuit.Roadblock
	local found: { Player: Player, Position: Vector3 }? = nil
	local bestDistance = settings.MaxSuspectDistance
	for _, suspect in Players:GetPlayers() do
		local lastKnown = suspect:GetAttribute("LastKnown")
		if stars(suspect) > 0 and typeof(lastKnown) == "Vector3" then
			local distance = (lastKnown - officerRoot.Position).Magnitude
			if distance < bestDistance then
				found = { Player = suspect, Position = lastKnown }
				bestDistance = distance
			end
		end
	end
	if not found then
		notify(officer, "Info", "No wanted suspects in range")
		return
	end
	local best = found.Player
	-- Lead the suspect along their velocity when they're visibly on the move.
	local predicted: Vector3 = found.Position
	local suspectRoot = rootOf(best)
	if suspectRoot and best:GetAttribute("WantedState") == "Spotted" then
		predicted = suspectRoot.Position + suspectRoot.AssemblyLinearVelocity * settings.LeadSeconds
	end
	local graph = RoadNetworkService.Get()
	local node = graph:Nearest(predicted)
	if not node then
		return
	end
	local direction = Vector3.new(0, 0, -1)
	local neighbourId = node.Links[1]
	local neighbour = if neighbourId then graph.Nodes[neighbourId] else nil
	if neighbour then
		direction = flat(neighbour.Position - node.Position)
	end
	local base = node.Position - Vector3.new(0, Traffic.NodeHeightAboveRoad, 0)
	local across = Vector3.new(-direction.Z, 0, direction.X)
	local half = settings.Width / 4
	CombatService.PlaceDeployable(officer, "Roadblock", base + across * half, direction, settings.LifetimeSeconds)
	CombatService.PlaceDeployable(officer, "Roadblock", base - across * half, direction, settings.LifetimeSeconds)
	-- Spikes on the approach side (towards the suspect).
	local approach = if (predicted - base):Dot(direction) >= 0 then direction else -direction
	CombatService.PlaceDeployable(officer, "SpikeStrip", base + approach * 22, across, settings.LifetimeSeconds)
	roadblockCooldown[officer] = now + settings.CooldownSeconds
	for _, police in TeamService.GetPlayers("Police") do
		notify(police, "Info", `{officer.DisplayName} called a roadblock for {best.DisplayName}`)
	end
	log:Info(`{officer.Name} roadblock at node {node.Id}`)
end

-- ── K9 ─────────────────────────────────────────────────────────────
local function k9Sweep()
	local settings = Pursuit.K9
	local now = os.clock()
	for _, officer in TeamService.GetPlayers("Police") do
		local officerRoot = rootOf(officer)
		if officerRoot and not VehicleService.GetOccupied(officer) and PursuitService.HasUnlock(officer, "K9") then
			for _, suspect in TeamService.GetPlayers("Criminal") do
				local root = rootOf(suspect)
				if root and stars(suspect) == 0 and (root.Position - officerRoot.Position).Magnitude <= settings.Radius then
					local carrying = LootService.GetDuffel(suspect)
					local key = `{officer.UserId}:{suspect.UserId}`
					if carrying > 0 and now >= (k9Cooldown[key] or 0) then
						k9Cooldown[key] = now + settings.PairCooldownSeconds
						CrimeService.Report({
							Kind = "Smuggling",
							Offender = suspect,
							Source = "Officer",
							Position = root.Position,
							OccurredAt = workspace:GetServerTimeNow(),
						})
						notify(officer, "Success", `K9 alert — {suspect.DisplayName} is carrying loot`)
						notify(suspect, "Danger", "A police dog smelled your duffel!")
					end
				end
			end
		end
	end
end

-- ── PIT maneuver ───────────────────────────────────────────────────
local function pitSweep()
	local settings = Pursuit.Pit
	local now = os.clock()
	local all = VehicleService.GetAll()
	for _, police in all do
		local officer = police.Driver
		if
			officer
			and police.Definition.Kind == "Car"
			and PursuitService.HasUnlock(officer, "PIT")
			and VehicleService.GetSpeed(police) >= settings.MinSpeed
		then
			for model, suspect in all do
				local driver = suspect.Driver
				if
					suspect ~= police
					and driver
					and suspect.Definition.Kind == "Car"
					and stars(driver) > 0
					and now >= (pitCooldown[model] or 0)
				then
					local offset = suspect.Chassis.CFrame:PointToObjectSpace(police.Chassis.Position)
					local behind = offset.Z > 0 and offset.Z < settings.Range
					local side = math.abs(offset.X) >= settings.MinSideOffset and math.abs(offset.X) < 6
					if behind and side and math.abs(offset.Y) < 4 then
						pitCooldown[model] = now + settings.TargetCooldownSeconds
						model:SetAttribute("SpinOutDir", if offset.X > 0 then 1 else -1)
						model:SetAttribute("SpinOutUntil", workspace:GetServerTimeNow() + settings.SpinSeconds)
						RankService.AddRep(officer, "Police", settings.Rep)
						pitted:Fire(officer)
						notify(officer, "Success", "PIT!")
						notify(driver, "Danger", "You got PIT'd!")
					end
				end
			end
		end
	end
end

-- ── Heli spotlight ─────────────────────────────────────────────────
local function spotlightSees(suspect: Player, root: BasePart): boolean
	local settings = Pursuit.Spotlight
	local tanCone = math.tan(math.rad(settings.ConeDegrees))
	for _, officer in TeamService.GetPlayers("Police") do
		local heli = VehicleService.GetDriven(officer)
		if heli and heli.Definition.Kind == "Helicopter" and PursuitService.HasUnlock(officer, "Spotlight") then
			local position = heli.Chassis.Position
			local altitude = position.Y - root.Position.Y
			if altitude > 0 and altitude <= settings.MaxAltitude then
				local horizontal = Vector3.new(position.X - root.Position.X, 0, position.Z - root.Position.Z).Magnitude
				if horizontal <= altitude * tanCone + settings.Padding and not hiders[suspect] then
					return true
				end
			end
		end
	end
	return false
end

local function updateSpotlight(state: VehicleService.VehicleState, driver: Player?)
	if state.Definition.Kind ~= "Helicopter" then
		return
	end
	local existing = state.Chassis:FindFirstChild("HC_Spotlight")
	local wants = driver ~= nil and PursuitService.HasUnlock(driver, "Spotlight")
	if wants and not existing then
		local light = Instance.new("SpotLight")
		light.Name = "HC_Spotlight"
		light.Face = Enum.NormalId.Bottom
		light.Angle = Pursuit.Spotlight.ConeDegrees * 2
		light.Range = 60
		light.Brightness = 6
		light.Color = Color3.fromRGB(235, 245, 255)
		light.Shadows = true
		light.Parent = state.Chassis
	elseif not wants and existing then
		existing:Destroy()
	end
end

-- ── Hide spots ─────────────────────────────────────────────────────
local function setVisible(player: Player, hider: Hider?, visible: boolean)
	local character = player.Character
	if not character then
		return
	end
	for _, descendant in character:GetDescendants() do
		if descendant:IsA("BasePart") and descendant.Name ~= "HumanoidRootPart" then
			if visible then
				if hider and hider.Transparency[descendant] then
					descendant.Transparency = hider.Transparency[descendant]
				end
			elseif hider then
				hider.Transparency[descendant] = descendant.Transparency
				descendant.Transparency = 1
			end
		end
	end
end

local function unhide(player: Player, reason: string?)
	local hider = hiders[player]
	if not hider then
		return
	end
	hiders[player] = nil
	player:SetAttribute("Hidden", nil)
	setVisible(player, hider, true)
	local root = rootOf(player)
	if root then
		root.Anchored = false
		root.CFrame = hider.Spot.CFrame * CFrame.new(0, 1, -(hider.Spot.Size.Z / 2 + 3))
	end
	if reason then
		notify(player, "Warning", reason)
	end
end

local function hide(player: Player, spot: BasePart)
	if hiders[player] then
		if hiders[player].Spot == spot then
			unhide(player, nil)
		end
		return
	end
	if VehicleService.GetOccupied(player) or player:GetAttribute("Cuffed") or player:GetAttribute("Downed") then
		return
	end
	if player:GetAttribute("WantedState") == "Spotted" then
		notify(player, "Warning", "Police can see you — break line of sight first")
		return
	end
	for _, other in hiders do
		if other.Spot == spot then
			notify(player, "Warning", "Someone's already in there")
			return
		end
	end
	local root = rootOf(player)
	if not root then
		return
	end
	local hider: Hider = { Spot = spot, Since = os.clock(), Transparency = {} }
	hiders[player] = hider
	player:SetAttribute("Hidden", true)
	setVisible(player, hider, false)
	root.CFrame = spot.CFrame
	root.Anchored = true
	notify(player, "Info", "Hidden — use the prompt again to leave")
end

local function search(officer: Player, spot: BasePart)
	for player, hider in hiders do
		if hider.Spot == spot then
			unhide(player, "Found by police!")
			notify(officer, "Success", `Found {player.DisplayName}`)
			return
		end
	end
	notify(officer, "Info", "Nobody here")
end

local function makePrompt(part: BasePart, action: string, team: string, hold: number): ProximityPrompt
	local prompt = Instance.new("ProximityPrompt")
	prompt.ActionText = action
	prompt.ObjectText = "Hiding spot"
	prompt.HoldDuration = hold
	prompt.MaxActivationDistance = 8
	prompt.RequiresLineOfSight = false
	prompt:SetAttribute("Team", team)
	prompt:AddTag(Tags.TeamPrompt)
	prompt.Parent = part
	return prompt
end

local function bindHideSpot(instance: Instance)
	if not instance:IsA("BasePart") or instance:FindFirstChild("HC_Hide") then
		return
	end
	local hidePrompt = makePrompt(instance, "Hide / Leave", "Criminal", 0.6)
	hidePrompt.Name = "HC_Hide"
	hidePrompt.Triggered:Connect(function(player: Player)
		if TeamService.IsCriminal(player) then
			hide(player, instance)
		end
	end)
	local searchPrompt = makePrompt(instance, "Search", "Police", Pursuit.Hide.SearchHold)
	searchPrompt.Name = "HC_Search"
	searchPrompt.Triggered:Connect(function(officer: Player)
		if TeamService.IsPolice(officer) then
			search(officer, instance)
		end
	end)
end

local function hideSweep()
	local now = os.clock()
	for player, hider in hiders do
		if player.Parent ~= Players or not rootOf(player) then
			hiders[player] = nil
			player:SetAttribute("Hidden", nil)
		elseif now - hider.Since > Pursuit.Hide.MaxSeconds then
			unhide(player, "You can't stay hidden forever")
		end
	end
end

-- Hidden suspects are invisible to sight checks unless an officer is right on top of them.
local function hiddenScale(suspect: Player, position: Vector3): number
	if not hiders[suspect] then
		return 1
	end
	for _, officer in TeamService.GetPlayers("Police") do
		local root = rootOf(officer)
		if root and (root.Position - position).Magnitude <= Pursuit.Hide.RevealRange then
			return 1
		end
	end
	return 0
end

-- ── Car wash & swaps ───────────────────────────────────────────────
local function inside(part: BasePart, position: Vector3): boolean
	local localPosition = part.CFrame:PointToObjectSpace(position)
	local half = part.Size / 2
	return math.abs(localPosition.X) <= half.X and math.abs(localPosition.Y) <= half.Y + 4 and math.abs(localPosition.Z) <= half.Z
end

local function washSweep()
	local settings = Pursuit.CarWash
	local washes = CollectionService:GetTagged(Tags.CarWash)
	if #washes == 0 then
		return
	end
	local now = os.clock()
	for _, state in VehicleService.GetAll() do
		local driver = state.Driver
		if driver and now >= (washCooldown[driver] or 0) and VehicleService.GetSpeed(state) <= settings.MaxSpeed then
			for _, wash in washes do
				if wash:IsA("BasePart") and inside(wash, state.Chassis.Position) then
					washCooldown[driver] = now + settings.CooldownSeconds
					if WantedService.GetVehicleProfile(driver) ~= state.Model then
						notify(driver, "Info", "Sparkling clean (police don't have this car on file)")
					elseif driver:GetAttribute("WantedState") == "Spotted" then
						notify(driver, "Warning", "Police are watching — lose them first")
					elseif EconomyService.Spend(driver, "Cash", settings.Price, "CarWash") then
						WantedService.BreakProfile(driver, "Vehicle")
						washed:Fire(driver)
					else
						notify(driver, "Warning", `Car wash costs ${settings.Price}`)
					end
					break
				end
			end
		end
	end
end

local function onDriverChanged(state: VehicleService.VehicleState, driver: Player?, _previous: Player?)
	updateSpotlight(state, driver)
	if not driver or not TeamService.IsCriminal(driver) or stars(driver) <= 0 then
		return
	end
	local profile = WantedService.GetVehicleProfile(driver)
	if profile and profile ~= state.Model then
		WantedService.BreakProfile(driver, "Vehicle")
	end
end

function PursuitService.IsHidden(player: Player): boolean
	return hiders[player] ~= nil
end

function PursuitService:Init() end

function PursuitService:Start()
	Net.RoadblockCall.On(onRoadblockCall)
	WantedService.AddObserver(spotlightSees)
	WantedService.AddDetectionModifier(hiddenScale)
	VehicleService.DriverChanged:Connect(onDriverChanged)
	for _, instance in CollectionService:GetTagged(Tags.HideSpot) do
		bindHideSpot(instance)
	end
	CollectionService:GetInstanceAddedSignal(Tags.HideSpot):Connect(bindHideSpot)
	TeamService.TeamChanged:Connect(function(player: Player)
		unhide(player, nil)
	end)
	PlayerSessionService.SessionEnding:Connect(function(session)
		local player = session.Player
		hiders[player] = nil
		roadblockCooldown[player] = nil
		washCooldown[player] = nil
	end)
	local slow, fast = 0, 0
	RunService.Heartbeat:Connect(function(dt)
		fast += dt
		slow += dt
		if fast >= 0.15 then
			fast = 0
			pitSweep()
		end
		if slow >= Pursuit.K9.IntervalSeconds then
			slow = 0
			k9Sweep()
			hideSweep()
			washSweep()
			for model, untilTime in pitCooldown do
				if model.Parent == nil or os.clock() > untilTime + 30 then
					pitCooldown[model] = nil
				end
			end
		end
	end)
end

return PursuitService
