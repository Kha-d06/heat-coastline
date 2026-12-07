--!strict
--[[
	CombatService — server-authoritative weapons and law-enforcement tools.
	• Loadouts: criminals equip owned weapons (Black Market); police draw the Armory kit.
	• Hitscan: clients send {Origin, Direction, ShotAt}; the server checks rate, ammo,
	  origin, then rewinds every target (AntiCheatService.GetCFrameAt) and ray-tests a
	  capsule hitbox, confirming line of sight against the static world.
	• Wanted criminals dropped to 0 HP by police go Downed; tasers stun. Both are cuffable
	  (prompt tagged CuffPrompt, police-only on the client) → Arrested signal (WantedService).
	• Police deployables: spike strips (pop tyres) and roadblocks.
	Damage rules: police never hurt police or unwanted criminals; spawn protection applies.
]]

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Economy = require(ReplicatedStorage.Shared.Config.Economy)
local Tags = require(ReplicatedStorage.Shared.Config.Tags)
local Weapons = require(ReplicatedStorage.Shared.Config.Weapons)
local Cleanup = require(ReplicatedStorage.Shared.Core.Cleanup)
local Logger = require(ReplicatedStorage.Shared.Core.Logger)
local Signal = require(ReplicatedStorage.Shared.Core.Signal)
local RateLimiter = require(ReplicatedStorage.Shared.Util.RateLimiter)
local AntiCheatService = require(script.Parent.AntiCheatService)
local CrimeService = require(script.Parent.CrimeService)
local DataService = require(script.Parent.DataService)
local EconomyService = require(script.Parent.EconomyService)
local PlayerSessionService = require(script.Parent.PlayerSessionService)
local RankService = require(script.Parent.RankService)
local StateService = require(script.Parent.StateService)
local TeamService = require(script.Parent.TeamService)
local VehicleService = require(script.Parent.VehicleService)
local Net = require(script.Parent.Parent.Net)

local log = Logger.new("Combat")
local Combat = Weapons.Combat
local Definitions = Weapons.Definitions

type Runtime = {
	Equipped: string?,
	Mags: { [string]: number },
	LastShot: number,
	ReloadUntil: number,
	LastAttacker: Player?,
	LastAttackedAt: number,
	Deployed: { [string]: { Instance } },
	LastDeploy: number,
	Cleaner: Cleanup.Cleaner,
}

local runtimes: { [Player]: Runtime } = {}
local pairCooldowns: { [string]: number } = {}
local loadoutLimiter = RateLimiter.new(6, 2)
local reloadLimiter = RateLimiter.new(4, 1)

local downed: Signal.Signal<Player, Player?> = Signal.new()
-- (suspect, officer) — officer is nil for AI police arrests.
local arrested: Signal.Signal<Player, Player?> = Signal.new()
local killed: Signal.Signal<Player, Player?> = Signal.new()
local damaged: Signal.Signal<Player, Player, number> = Signal.new()
-- Parts/models with attribute Damageable=true (convoy trucks, AI units, cameras) hit by weapons.
local structureDamaged: Signal.Signal<Instance, number, Player> = Signal.new()
-- (shooter, muzzle position) for every validated shot: pedestrians flee, audio, AI.
local shotFired: Signal.Signal<Player, Vector3> = Signal.new()

local CombatService = {}
CombatService.Name = "CombatService"
CombatService.Dependencies = {
	"AntiCheatService",
	"CrimeService",
	"DataService",
	"EconomyService",
	"PlayerSessionService",
	"RankService",
	"StateService",
	"TeamService",
	"VehicleService",
}
CombatService.Downed = downed
CombatService.Arrested = arrested
CombatService.Killed = killed
CombatService.Damaged = damaged
CombatService.ShotFired = shotFired
CombatService.StructureDamaged = structureDamaged

local function runtime(player: Player): Runtime
	local existing = runtimes[player]
	if existing then
		return existing
	end
	local created: Runtime = {
		Equipped = nil,
		Mags = {},
		LastShot = 0,
		ReloadUntil = 0,
		LastAttacker = nil,
		LastAttackedAt = 0,
		Deployed = { SpikeStrip = {}, Roadblock = {} },
		LastDeploy = 0,
		Cleaner = Cleanup.new(),
	}
	runtimes[player] = created
	return created
end

local function humanoidOf(player: Player): (Humanoid?, BasePart?)
	local character = player.Character
	if not character then
		return nil, nil
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	local root = character:FindFirstChild("HumanoidRootPart")
	if humanoid and humanoid.Health > 0 and root and root:IsA("BasePart") then
		return humanoid, root
	end
	return nil, nil
end

local function notify(player: Player, kind: "Info" | "Success" | "Warning" | "Danger", text: string)
	Net.Notify.Fire(player, { Kind = kind, Text = text })
end

local function isRestrained(player: Player): boolean
	return player:GetAttribute("Downed") == true
		or player:GetAttribute("Tased") == true
		or player:GetAttribute("Cuffed") == true
end

local function stars(player: Player): number
	local value = player:GetAttribute("Stars")
	return if type(value) == "number" then value else 0
end

-- Returns the weapon id equipped in `slot` for this player (police use the Armory kit).
function CombatService.GetSlotWeapon(player: Player, slot: Weapons.Slot): string?
	if TeamService.IsPolice(player) then
		local kit = Combat.PoliceLoadout
		local id = if slot == "Primary" then kit.Primary elseif slot == "Sidearm" then kit.Sidearm else kit.Utility
		return if id ~= "" then id else nil
	end
	local data = DataService.Get(player)
	if not data then
		return nil
	end
	local id = if slot == "Primary"
		then data.Weapons.Primary
		elseif slot == "Sidearm" then data.Weapons.Sidearm
		else data.Weapons.Utility
	if id == "" or not data.Weapons.Owned[id] then
		return nil
	end
	return id
end

function CombatService.GetEquipped(player: Player): string?
	local state = runtimes[player]
	return if state then state.Equipped else nil
end

local function sendStatus(player: Player)
	local state = runtime(player)
	local id = state.Equipped
	local definition = if id then Definitions[id] else nil
	Net.WeaponState.Fire(player, {
		Weapon = id or "",
		Ammo = if id then state.Mags[id] or 0 else 0,
		Magazine = if definition then definition.Magazine else 0,
		Reloading = os.clock() < state.ReloadUntil,
	})
end

local function attachModel(player: Player, id: string?)
	local character = player.Character
	if not character then
		return
	end
	local old = character:FindFirstChild("HC_Weapon")
	if old then
		old:Destroy()
	end
	if not id then
		return
	end
	local hand = character:FindFirstChild("RightHand") or character:FindFirstChild("Right Arm")
	if not hand or not hand:IsA("BasePart") then
		return
	end
	local definition = Definitions[id]
	local length = if definition and definition.Slot == "Primary" then 2.6 else 1.2
	local model = Instance.new("Part")
	model.Name = "HC_Weapon"
	model.Size = Vector3.new(0.3, 0.45, length)
	model.Color = if definition and definition.Kind == "Taser"
		then Color3.fromRGB(250, 210, 40)
		else Color3.fromRGB(28, 28, 34)
	model.Material = Enum.Material.SmoothPlastic
	model.CanCollide = false
	model.CanQuery = false
	model.CanTouch = false
	model.Massless = true
	local weld = Instance.new("Weld")
	weld.Part0 = hand
	weld.Part1 = model
	weld.C0 = CFrame.new(0, -hand.Size.Y / 2, -length / 2 + 0.2)
	weld.Parent = model
	model.Parent = character
end

function CombatService.Equip(player: Player, slot: Weapons.Slot?)
	local state = runtime(player)
	local id = if slot then CombatService.GetSlotWeapon(player, slot) else nil
	if id == state.Equipped then
		id = nil -- pressing the same slot holsters
	end
	state.Equipped = id
	if id and state.Mags[id] == nil then
		state.Mags[id] = Definitions[id].Magazine
	end
	player:SetAttribute("Equipped", id)
	attachModel(player, id)
	sendStatus(player)
end

local function pairKey(a: Player, b: Player, kind: string): string
	return `{kind}:{a.UserId}:{b.UserId}`
end

-- True (and starts the window) if `a` may be rewarded for `kind` against `b` now.
function CombatService.ConsumePairReward(a: Player, b: Player, kind: string): boolean
	local key = pairKey(a, b, kind)
	local now = os.clock()
	local until_ = pairCooldowns[key]
	if until_ and now < until_ then
		return false
	end
	pairCooldowns[key] = now + Combat.PairCooldownSeconds
	return true
end

local function setDowned(victim: Player, humanoid: Humanoid, attacker: Player?)
	if victim:GetAttribute("Downed") then
		return
	end
	humanoid.Health = 1
	victim:SetAttribute("Downed", true)
	CombatService.Equip(victim, nil)
	downed:Fire(victim, attacker)
	notify(victim, "Danger", "You're down — police can cuff you")
	task.delay(Combat.DownedSeconds, function()
		if victim:GetAttribute("Downed") and not victim:GetAttribute("Cuffed") then
			victim:SetAttribute("Downed", nil)
			if humanoid.Parent and humanoid.Health > 0 then
				humanoid.Health = Combat.DownedRecoverHealth
			end
		end
	end)
end

local function tase(victim: Player)
	if victim:GetAttribute("Cuffed") then
		return
	end
	victim:SetAttribute("Tased", true)
	CombatService.Equip(victim, nil)
	local token = os.clock()
	victim:SetAttribute("TasedAt", token)
	task.delay(Combat.TasedSeconds, function()
		if victim:GetAttribute("TasedAt") == token then
			victim:SetAttribute("Tased", nil)
		end
	end)
end

-- Public taser hit (AI police). Only wanted, non-police targets are affected.
function CombatService.Tase(victim: Player): boolean
	if TeamService.IsPolice(victim) or stars(victim) <= 0 or isRestrained(victim) then
		return false
	end
	tase(victim)
	return true
end

-- Cuffs a downed/tased wanted suspect. officer = nil for AI police.
function CombatService.ArrestBy(victim: Player, officer: Player?): boolean
	if not (victim:GetAttribute("Downed") or victim:GetAttribute("Tased")) or stars(victim) <= 0 then
		return false
	end
	if victim:GetAttribute("Cuffed") then
		return false
	end
	victim:SetAttribute("Cuffed", true)
	victim:SetAttribute("Downed", nil)
	victim:SetAttribute("Tased", nil)
	arrested:Fire(victim, officer)
	return true
end

type CrimeExemption = (attacker: Player, victim: Player) -> boolean
local crimeExemptions: { CrimeExemption } = {}

-- Exemptions make player-vs-player damage legal (e.g. sanctioned crew wars).
function CombatService.AddCrimeExemption(exemption: CrimeExemption)
	table.insert(crimeExemptions, exemption)
end

type DamageModifier = (victim: Player, attacker: Player?, amount: number) -> number
local damageModifiers: { DamageModifier } = {}

-- Modifiers return a multiplier for incoming damage (e.g. heist Muscle role).
function CombatService.AddDamageModifier(modifier: DamageModifier)
	table.insert(damageModifiers, modifier)
end

-- Central damage entry point (weapons, explosions, scripted hazards).
function CombatService.ApplyDamage(attacker: Player?, victim: Player, amount: number, weaponId: string?): boolean
	local humanoid, root = humanoidOf(victim)
	if not humanoid or not root or amount <= 0 then
		return false
	end
	local protectedUntil = victim:GetAttribute("ProtectedUntil")
	if type(protectedUntil) == "number" and workspace:GetServerTimeNow() < protectedUntil then
		return false
	end
	if victim:GetAttribute("Cuffed") then
		return false
	end
	for _, modifier in damageModifiers do
		amount *= modifier(victim, attacker, amount)
	end
	if amount <= 0 then
		return false
	end
	if attacker then
		if attacker == victim then
			return false
		end
		local attackerPolice = TeamService.IsPolice(attacker)
		local victimPolice = TeamService.IsPolice(victim)
		if attackerPolice and victimPolice then
			return false
		end
		if attackerPolice and stars(victim) <= 0 then
			notify(attacker, "Warning", "That civilian isn't wanted")
			return false
		end
		local exempt = false
		for _, exemption in crimeExemptions do
			exempt = exempt or exemption(attacker, victim)
		end
		if not attackerPolice and not exempt then
			CrimeService.Report({
				Kind = if victimPolice then "AssaultOnOfficer" else "Assault",
				Offender = attacker,
				Source = if victimPolice then "Officer" else "Witness",
				Position = root.Position,
				OccurredAt = workspace:GetServerTimeNow(),
			})
		end
		local state = runtime(victim)
		state.LastAttacker = attacker
		state.LastAttackedAt = os.clock()

		if attackerPolice and humanoid.Health - amount <= 0 then
			setDowned(victim, humanoid, attacker)
			damaged:Fire(victim, attacker, amount)
			return true
		end
	end
	if victim:GetAttribute("Downed") then
		return false
	end
	humanoid:TakeDamage(amount)
	if attacker then
		damaged:Fire(victim, attacker, amount)
	end
	local _ = weaponId
	return true
end

-- Closest distance between ray (origin, unit dir, max t) and segment a..b; returns (dist, t).
local function rayToSegment(origin: Vector3, direction: Vector3, maxT: number, a: Vector3, b: Vector3): (number, number)
	local best, bestT = math.huge, 0
	for i = 0, 4 do
		local point = a:Lerp(b, i / 4)
		local t = math.clamp((point - origin):Dot(direction), 0, maxT)
		local distance = (origin + direction * t - point).Magnitude
		if distance < best then
			best, bestT = distance, t
		end
	end
	return best, bestT
end

type Hit = { Player: Player?, Position: Vector3, Headshot: boolean, Vehicle: Model?, Structure: Instance? }

local function trace(shooter: Player, origin: Vector3, direction: Vector3, range: number, shotAt: number): Hit
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	local exclude: { Instance } = {}
	for _, other in Players:GetPlayers() do
		if other.Character then
			table.insert(exclude, other.Character)
		end
	end
	local occupied = VehicleService.GetOccupied(shooter)
	if occupied then
		table.insert(exclude, occupied.Model)
	end
	params.FilterDescendantsInstances = exclude

	local worldHit = workspace:Raycast(origin, direction * range, params)
	local worldT = if worldHit then worldHit.Distance else range

	local bestPlayer: Player? = nil
	local bestT = worldT
	local headshot = false
	local now = workspace:GetServerTimeNow()
	local at = math.clamp(shotAt, now - Combat.MaxRewindSeconds, now)
	for _, target in Players:GetPlayers() do
		if target ~= shooter then
			local humanoid = humanoidOf(target)
			local rewound = if humanoid then AntiCheatService.GetCFrameAt(target, at) else nil
			if rewound then
				local feet = rewound.Position - Vector3.new(0, 2.5, 0)
				local head = rewound.Position + Vector3.new(0, Combat.HeadHeight, 0)
				local distance, t = rayToSegment(origin, direction, range, feet, head)
				if distance <= Combat.HitboxRadius and t < bestT then
					bestPlayer = target
					bestT = t
					local hitPoint = origin + direction * t
					headshot = hitPoint.Y >= rewound.Position.Y + Combat.HeadHeight - 0.6
				end
			end
		end
	end

	local position = origin + direction * bestT
	local vehicle: Model? = nil
	local structure: Instance? = nil
	if not bestPlayer and worldHit then
		local model = worldHit.Instance:FindFirstAncestorWhichIsA("Model")
		if model and VehicleService.GetFromModel(model) then
			vehicle = model
		end
		if worldHit.Instance:GetAttribute("Damageable") then
			structure = worldHit.Instance
		end
		local current = if structure then nil else worldHit.Instance:FindFirstAncestorWhichIsA("Model")
		while current do
			if current:GetAttribute("Damageable") then
				structure = current
				break
			end
			current = current:FindFirstAncestorWhichIsA("Model")
		end
	end
	return { Player = bestPlayer, Position = position, Headshot = headshot, Vehicle = vehicle, Structure = structure }
end

local function spreadDirection(direction: Vector3, degrees: number, rng: Random): Vector3
	if degrees <= 0 then
		return direction
	end
	local frame = CFrame.lookAt(Vector3.zero, direction)
	local angle = math.rad(degrees) * math.sqrt(rng:NextNumber())
	local spin = rng:NextNumber() * math.pi * 2
	return (frame * CFrame.Angles(0, 0, spin) * CFrame.Angles(angle, 0, 0)).LookVector
end

local function onFire(player: Player, request: { Origin: Vector3, Direction: Vector3, ShotAt: number })
	local state = runtime(player)
	local id = state.Equipped
	if not id or isRestrained(player) then
		return
	end
	local definition = Definitions[id]
	local humanoid, root = humanoidOf(player)
	if not definition or not humanoid or not root then
		return
	end
	if humanoid.SeatPart and humanoid.SeatPart.Name == "DriverSeat" then
		return -- no shooting while driving
	end
	local now = os.clock()
	if now < state.ReloadUntil then
		return
	end
	if now - state.LastShot < (1 / definition.FireRate) * Combat.FireRateTolerance then
		return
	end
	local ammo = state.Mags[id] or 0
	if ammo <= 0 then
		return
	end
	local direction = request.Direction
	if direction.Magnitude < 0.5 or direction.Magnitude > 1.5 then
		return
	end
	shotFired:Fire(player, root.Position)
	direction = direction.Unit
	local origin = request.Origin
	local tolerance = Combat.OriginTolerance + root.AssemblyLinearVelocity.Magnitude * 0.3
	if (origin - root.Position).Magnitude > tolerance then
		AntiCheatService.Flag(player, "shot origin out of range")
		return
	end

	state.LastShot = now
	state.Mags[id] = ammo - 1

	local rng = Random.new()
	local hits: { Vector3 } = {}
	local totalDamage = 0
	local anyHead = false
	local finished = false
	local tased: Player? = nil
	for _ = 1, definition.Pellets do
		local hit = trace(player, origin, spreadDirection(direction, if definition.Pellets > 1 then definition.Spread else 0, rng), definition.Range, request.ShotAt)
		if #hits < 8 then
			table.insert(hits, hit.Position)
		end
		local target = hit.Player
		if target then
			if definition.Kind == "Taser" then
				if TeamService.IsPolice(player) and stars(target) > 0 and not TeamService.IsPolice(target) then
					tased = target
				end
			else
				local amount = definition.Damage * (if hit.Headshot then definition.HeadshotMultiplier else 1)
				if CombatService.ApplyDamage(player, target, amount, id) then
					totalDamage += amount
					anyHead = anyHead or hit.Headshot
					local targetHumanoid = humanoidOf(target)
					if not targetHumanoid or target:GetAttribute("Downed") then
						finished = true
					end
				end
			end
		elseif hit.Structure and definition.VehicleDamage > 0 then
			structureDamaged:Fire(hit.Structure, definition.VehicleDamage, player)
		elseif hit.Vehicle and definition.VehicleDamage > 0 then
			local vehicleState = VehicleService.GetFromModel(hit.Vehicle)
			if vehicleState then
				VehicleService.Damage(vehicleState, definition.VehicleDamage)
			end
		end
	end
	if tased then
		tase(tased)
		totalDamage = 1
		finished = true
	end

	-- Replicate tracers to everyone except the shooter (who predicted locally).
	for _, other in Players:GetPlayers() do
		if other ~= player then
			Net.ShotFx.Fire(other, { Shooter = player.UserId, Weapon = id, Origin = origin, Hits = hits })
		end
	end
	if totalDamage > 0 then
		Net.HitMarker.Fire(player, { Damage = math.floor(totalDamage), Headshot = anyHead, Finished = finished })
	end
	if state.Mags[id] == 0 then
		sendStatus(player)
	end
end

local function onReload(player: Player)
	if not reloadLimiter:Allow(player) then
		return
	end
	local state = runtime(player)
	local id = state.Equipped
	if not id or os.clock() < state.ReloadUntil then
		return
	end
	local definition = Definitions[id]
	if (state.Mags[id] or 0) >= definition.Magazine then
		return
	end
	state.ReloadUntil = os.clock() + definition.ReloadSeconds
	sendStatus(player)
	task.delay(definition.ReloadSeconds, function()
		if player.Parent and state.Equipped == id then
			state.Mags[id] = definition.Magazine
			sendStatus(player)
		end
	end)
end

local function nearTagged(player: Player, tag: string, range: number): boolean
	local _, root = humanoidOf(player)
	if not root then
		return false
	end
	for _, instance in CollectionService:GetTagged(tag) do
		if instance:IsA("BasePart") and (instance.Position - root.Position).Magnitude <= range then
			return true
		end
	end
	return false
end

function CombatService.Buy(player: Player, id: string): boolean
	local definition = Definitions[id]
	if not definition or definition.Team == "Police" or definition.Price <= 0 then
		return false
	end
	if not TeamService.IsCriminal(player) then
		notify(player, "Warning", "Only criminals deal with the Black Market")
		return false
	end
	if not nearTagged(player, Tags.BlackMarket, 30) then
		return false
	end
	local data = DataService.Get(player)
	if not data or data.Weapons.Owned[id] then
		return false
	end
	if RankService.GetRank(player, "Criminal") < definition.RankRequired then
		notify(player, "Warning", `Requires criminal rank {definition.RankRequired}`)
		return false
	end
	if not EconomyService.Spend(player, "Cash", definition.Price, `weapon:{id}`) then
		notify(player, "Warning", "Not enough cash")
		return false
	end
	DataService.Update(player, function(profile)
		profile.Weapons.Owned[id] = true
		if definition.Slot == "Primary" then
			profile.Weapons.Primary = id
		elseif definition.Slot == "Sidearm" then
			profile.Weapons.Sidearm = id
		else
			profile.Weapons.Utility = id
		end
	end)
	StateService.MarkDirty(player)
	notify(player, "Success", `Bought {definition.DisplayName}`)
	return true
end

local function onLoadout(player: Player, request: Net.LoadoutRequest)
	if not loadoutLimiter:Allow(player) then
		return
	end
	local data = DataService.Get(player)
	local definition = Definitions[request.Weapon]
	if not data or (request.Weapon ~= "" and (not definition or not data.Weapons.Owned[request.Weapon])) then
		return
	end
	if definition and definition.Slot ~= request.Slot then
		return
	end
	DataService.Update(player, function(profile)
		if request.Slot == "Primary" then
			profile.Weapons.Primary = request.Weapon
		elseif request.Slot == "Sidearm" then
			profile.Weapons.Sidearm = request.Weapon
		elseif request.Slot == "Utility" then
			profile.Weapons.Utility = request.Weapon
		end
	end)
	StateService.MarkDirty(player)
end

-- ── Arrest ─────────────────────────────────────────────────────────
local function addCuffPrompt(victim: Player)
	local _, root = humanoidOf(victim)
	if not root or root:FindFirstChild("CuffPrompt") then
		return
	end
	local prompt = Instance.new("ProximityPrompt")
	prompt.Name = "CuffPrompt"
	prompt.ActionText = "Cuff"
	prompt.ObjectText = victim.DisplayName
	prompt.HoldDuration = Combat.CuffHoldSeconds
	prompt.MaxActivationDistance = Combat.CuffRange
	prompt.RequiresLineOfSight = false
	prompt.KeyboardKeyCode = Enum.KeyCode.E
	prompt.GamepadKeyCode = Enum.KeyCode.ButtonY
	prompt:AddTag(Tags.CuffPrompt)
	prompt.Parent = root
	prompt.Triggered:Connect(function(officer: Player)
		local _, officerRoot = humanoidOf(officer)
		if not officerRoot or not TeamService.IsPolice(officer) or isRestrained(officer) then
			return
		end
		if (officerRoot.Position - root.Position).Magnitude > Combat.CuffRange + 3 then
			return
		end
		if not (victim:GetAttribute("Downed") or victim:GetAttribute("Tased")) or stars(victim) <= 0 then
			return
		end
		prompt:Destroy()
		log:Info(`{officer.Name} arrested {victim.Name}`)
		CombatService.ArrestBy(victim, officer)
	end)
end

local function removeCuffPrompt(victim: Player)
	local character = victim.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	local prompt = root and root:FindFirstChild("CuffPrompt")
	if prompt then
		prompt:Destroy()
	end
end

-- ── Deployables ────────────────────────────────────────────────────
local function deploy(player: Player, kind: "SpikeStrip" | "Roadblock")
	local state = runtime(player)
	local _, root = humanoidOf(player)
	if not root or not TeamService.IsPolice(player) or isRestrained(player) then
		return
	end
	if os.clock() - state.LastDeploy < Combat.DeployCooldown then
		return
	end
	local humanoid = humanoidOf(player)
	if humanoid and humanoid.SeatPart then
		return
	end
	state.LastDeploy = os.clock()
	local look = Vector3.new(root.CFrame.LookVector.X, 0, root.CFrame.LookVector.Z).Unit
	local ahead = root.Position + look * 8
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { player.Character :: Instance }
	local ground = workspace:Raycast(ahead + Vector3.new(0, 4, 0), Vector3.new(0, -20, 0), params)
	local base = if ground then ground.Position else ahead - Vector3.new(0, 3, 0)
	CombatService.PlaceDeployable(player, kind, base, look, nil)
end

-- Places a police deployable at `base` facing `look` (also used by radio roadblock calls).
-- Counts toward the owner's per-kind cap; `lifetime` defaults to DeployableLifetime.
function CombatService.PlaceDeployable(player: Player, kind: "SpikeStrip" | "Roadblock", base: Vector3, look: Vector3, lifetime: number?): BasePart
	local state = runtime(player)
	local list = state.Deployed[kind]
	local max = if kind == "SpikeStrip" then Combat.SpikeStripMax else Combat.RoadblockMax
	while #list >= max do
		local oldest = table.remove(list, 1)
		if oldest then
			oldest:Destroy()
		end
	end

	local part = Instance.new("Part")
	part.Anchored = true
	part.Name = kind
	part:AddTag(Tags.Deployable)
	part:SetAttribute("OwnerUserId", player.UserId)
	if kind == "SpikeStrip" then
		part.Size = Vector3.new(16, 0.3, 1.6)
		part.CFrame = CFrame.lookAt(base + Vector3.new(0, 0.15, 0), base + Vector3.new(0, 0.15, 0) + look) * CFrame.Angles(0, math.rad(90), 0)
		part.Color = Color3.fromRGB(40, 40, 46)
		part.Material = Enum.Material.DiamondPlate
		part.CanCollide = false
		local hitVehicles: { [Model]: boolean } = {}
		part.Touched:Connect(function(other: BasePart)
			local model = other:FindFirstAncestorWhichIsA("Model")
			while model and not VehicleService.GetFromModel(model) do
				model = model:FindFirstAncestorWhichIsA("Model")
			end
			if model and not hitVehicles[model] then
				local vehicle = VehicleService.GetFromModel(model)
				if vehicle and vehicle.Kind ~= "Police" then
					hitVehicles[model] = true
					model:SetAttribute("TiresPopped", true)
					VehicleService.Damage(vehicle, 6)
					local driver = vehicle.Driver
					if driver then
						notify(driver, "Danger", "Tyres shredded! Find a repair bay")
					end
				end
			end
		end)
	else
		part.Size = Vector3.new(14, 4, 1.5)
		part.CFrame = CFrame.lookAt(base + Vector3.new(0, 2, 0), base + Vector3.new(0, 2, 0) + look)
		part.Color = Color3.fromRGB(235, 235, 240)
		part.Material = Enum.Material.SmoothPlastic
		local stripe = Instance.new("Part")
		stripe.Anchored = true
		stripe.CanCollide = false
		stripe.Size = Vector3.new(14.1, 0.8, 1.6)
		stripe.CFrame = part.CFrame
		stripe.Color = Color3.fromRGB(40, 90, 255)
		stripe.Material = Enum.Material.Neon
		stripe.Parent = part
	end
	part.Parent = workspace
	table.insert(list, part)
	task.delay(lifetime or Combat.DeployableLifetime, function()
		local index = table.find(list, part)
		if index then
			table.remove(list, index)
		end
		part:Destroy()
	end)
	return part
end

-- ── Lifecycle ──────────────────────────────────────────────────────
local function onCharacter(player: Player, character: Model)
	local state = runtime(player)
	state.Equipped = nil
	state.Mags = {}
	state.ReloadUntil = 0
	state.LastAttacker = nil
	player:SetAttribute("Equipped", nil)
	player:SetAttribute("Downed", nil)
	player:SetAttribute("Tased", nil)
	player:SetAttribute("Cuffed", nil)
	player:SetAttribute("ProtectedUntil", workspace:GetServerTimeNow() + Combat.SpawnProtectionSeconds)
	sendStatus(player)

	local humanoid = character:WaitForChild("Humanoid", 10)
	if not humanoid or not humanoid:IsA("Humanoid") then
		return
	end
	humanoid.Died:Once(function()
		local killer = if os.clock() - state.LastAttackedAt < 10 then state.LastAttacker else nil
		local dirty = EconomyService.GetBalance(player, "DirtyCash")
		local lost = EconomyService.Take(player, "DirtyCash", math.floor(dirty * Economy.DeathDirtyCashLoss), "death")
		if killer and killer.Parent and lost > 0 and TeamService.IsCriminal(killer) then
			if CombatService.ConsumePairReward(killer, player, "kill") then
				EconomyService.Add(killer, "DirtyCash", lost, "kill-drop")
			end
		end
		killed:Fire(player, killer)
	end)
end

function CombatService:Init() end

function CombatService:Start()
	TeamService.CharacterSpawned:Connect(onCharacter)
	TeamService.TeamChanged:Connect(function(player: Player)
		CombatService.Equip(player, nil)
	end)
	PlayerSessionService.SessionEnding:Connect(function(session)
		local player = session.Player
		local state = runtimes[player]
		if state then
			for _, list in state.Deployed do
				for _, instance in list do
					instance:Destroy()
				end
			end
			state.Cleaner:Destroy()
			runtimes[player] = nil
		end
		for key in pairCooldowns do
			if string.find(key, `:{player.UserId}`, 1, true) then
				pairCooldowns[key] = nil
			end
		end
	end)

	-- Cuff prompts follow restraint attributes.
	local function watch(player: Player)
		local function update()
			if (player:GetAttribute("Downed") or player:GetAttribute("Tased")) and not player:GetAttribute("Cuffed") then
				addCuffPrompt(player)
			else
				removeCuffPrompt(player)
			end
		end
		player:GetAttributeChangedSignal("Downed"):Connect(update)
		player:GetAttributeChangedSignal("Tased"):Connect(update)
		player:GetAttributeChangedSignal("Cuffed"):Connect(update)
	end
	for _, player in Players:GetPlayers() do
		watch(player)
	end
	Players.PlayerAdded:Connect(watch)

	Net.WeaponEquip.On(function(player: Player, slot)
		if isRestrained(player) then
			return
		end
		CombatService.Equip(player, if slot == "None" then nil else slot :: Weapons.Slot)
	end)
	Net.WeaponFire.On(onFire)
	Net.WeaponReload.On(function(player: Player, _)
		onReload(player)
	end)
	Net.WeaponBuy.On(function(player: Player, id: string)
		CombatService.Buy(player, id)
	end)
	Net.WeaponLoadout.On(onLoadout)
	Net.DeployRequest.On(function(player: Player, kind)
		deploy(player, kind)
	end)
end

return CombatService
