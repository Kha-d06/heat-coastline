--!strict
--[[
	PoliceCareerService — police ranks you can see and use (Config/Pursuit).
	  • Titles + a shoulder insignia by Police rank (attribute PoliceTitle → nametag).
	  • Backup call (rank 3): dispatch to every officer at your position.
	  • Unmarked interceptor (rank 4): spawns on the nearest road, one per officer.
	  • SWAT armor (rank 6): 25% less damage (CombatService damage modifier).
	  • Detective work: serious crimes drop an Evidence marker at the scene. Police
	    collect it (reveals a wanted suspect or reopens a cold case); criminals can wipe it.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Pursuit = require(ReplicatedStorage.Shared.Config.Pursuit)
local Tags = require(ReplicatedStorage.Shared.Config.Tags)
local Vehicles = require(ReplicatedStorage.Shared.Config.Vehicles)
local Logger = require(ReplicatedStorage.Shared.Core.Logger)
local Signal = require(ReplicatedStorage.Shared.Core.Signal)
local Crime = require(ReplicatedStorage.Shared.Types.Crime)
local CombatService = require(script.Parent.CombatService)
local CrimeService = require(script.Parent.CrimeService)
local EconomyService = require(script.Parent.EconomyService)
local GarageService = require(script.Parent.GarageService)
local PlayerSessionService = require(script.Parent.PlayerSessionService)
local PursuitService = require(script.Parent.PursuitService)
local RankService = require(script.Parent.RankService)
local RegionService = require(script.Parent.RegionService)
local TeamService = require(script.Parent.TeamService)
local VehicleService = require(script.Parent.VehicleService)
local WantedService = require(script.Parent.WantedService)
local Net = require(script.Parent.Parent.Net)

local log = Logger.new("PoliceCareer")
local Career = Pursuit.Career
local Evidence = Pursuit.Evidence

local backupReady: { [Player]: number } = {}
local unmarkedReady: { [Player]: number } = {}
local unmarked: { [Player]: VehicleService.VehicleState } = {}
local markers: { BasePart } = {}
local collected: Signal.Signal<Player, Player> = Signal.new()

local PoliceCareerService = {}
PoliceCareerService.Name = "PoliceCareerService"
PoliceCareerService.Dependencies = {
	"CombatService",
	"CrimeService",
	"EconomyService",
	"GarageService",
	"PlayerSessionService",
	"PursuitService",
	"RankService",
	"RegionService",
	"TeamService",
	"VehicleService",
	"WantedService",
}
PoliceCareerService.EvidenceCollected = collected -- (officer, suspect)

local function notify(player: Player, kind: "Info" | "Success" | "Warning" | "Danger", text: string)
	Net.Notify.Fire(player, { Kind = kind, Text = text })
end

local function rootOf(player: Player): BasePart?
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	return if root and root:IsA("BasePart") then root else nil
end

function PoliceCareerService.GetTitle(player: Player): string
	local rank = RankService.GetRank(player, "Police")
	return if rank <= 0 then "Recruit" else Pursuit.Titles[math.min(rank, #Pursuit.Titles)]
end

-- ── Titles & insignia ──────────────────────────────────────────────
local function applyInsignia(player: Player)
	local character = player.Character
	local police = TeamService.IsPolice(player)
	player:SetAttribute("PoliceTitle", if police then PoliceCareerService.GetTitle(player) else nil)
	if not character then
		return
	end
	local existing = character:FindFirstChild("HC_Insignia")
	if existing then
		existing:Destroy()
	end
	local torso = character:FindFirstChild("UpperTorso") or character:FindFirstChild("Torso")
	if not police or not torso or not torso:IsA("BasePart") then
		return
	end
	local rank = math.max(1, math.min(RankService.GetRank(player, "Police"), #Pursuit.InsigniaColors))
	local insignia = Instance.new("Part")
	insignia.Name = "HC_Insignia"
	insignia.Size = Vector3.new(0.5, 0.25, 0.5)
	insignia.Material = Enum.Material.Neon
	insignia.Color = Pursuit.InsigniaColors[rank]
	insignia.CanCollide = false
	insignia.CanQuery = false
	insignia.Massless = true
	insignia.CFrame = torso.CFrame * CFrame.new(torso.Size.X / 2 - 0.2, torso.Size.Y / 2, 0)
	local weld = Instance.new("WeldConstraint")
	weld.Part0 = torso
	weld.Part1 = insignia
	weld.Parent = insignia
	insignia.Parent = character
end

-- ── Backup & unmarked car ──────────────────────────────────────────
local function callBackup(officer: Player)
	local root = rootOf(officer)
	if not root then
		return
	end
	local now = os.clock()
	if now < (backupReady[officer] or 0) then
		notify(officer, "Warning", "Backup already requested")
		return
	end
	backupReady[officer] = now + Career.BackupCooldownSeconds
	local region = RegionService.GetAt(root.Position)
	for _, other in TeamService.GetPlayers("Police") do
		if other ~= officer then
			Net.Dispatch.Fire(other, {
				Crime = "OfficerNeedsBackup",
				Position = root.Position,
				Stars = 0,
				Suspect = officer.UserId,
				Region = region,
			})
			notify(other, "Danger", `{PoliceCareerService.GetTitle(officer)} {officer.DisplayName} needs backup!`)
		end
	end
	notify(officer, "Success", "Backup requested")
end

local function spawnUnmarked(officer: Player)
	local root = rootOf(officer)
	local definition = Vehicles.Definitions[Career.UnmarkedVehicle]
	if not root or not definition then
		return
	end
	local now = os.clock()
	if now < (unmarkedReady[officer] or 0) then
		notify(officer, "Warning", `Motor pool busy — {math.ceil(unmarkedReady[officer] - now)}s`)
		return
	end
	local spawn = GarageService.FindRoadSpawn(root.Position, 150)
	if not spawn then
		notify(officer, "Warning", "No road nearby to drop the car")
		return
	end
	local previous = unmarked[officer]
	if previous and previous.Model.Parent then
		VehicleService.Despawn(previous, "replaced")
	end
	unmarkedReady[officer] = now + Career.UnmarkedCooldownSeconds
	unmarked[officer] = VehicleService.Spawn({
		Definition = definition,
		CFrame = spawn,
		Kind = "Police",
		Color = "Midnight",
		Plate = "UNIT " .. tostring(officer.UserId % 1000),
		AssignedTo = officer,
		Health = 100,
		Fuel = 100,
	})
	notify(officer, "Success", "Unmarked interceptor dropped on the road")
end

local function onAction(officer: Player, op: Net.PoliceOp)
	if op == "Backup" then
		if PursuitService.HasUnlock(officer, "Backup") then
			callBackup(officer)
		else
			notify(officer, "Warning", "Backup unlocks at Police rank 3")
		end
	elseif op == "Unmarked" then
		if PursuitService.HasUnlock(officer, "Unmarked") then
			spawnUnmarked(officer)
		else
			notify(officer, "Warning", "Unmarked cars unlock at Police rank 4")
		end
	end
end

-- ── Evidence ───────────────────────────────────────────────────────
local function removeMarker(marker: BasePart)
	local index = table.find(markers, marker)
	if index then
		table.remove(markers, index)
	end
	marker:Destroy()
end

local function makePrompt(part: BasePart, action: string, team: string, hold: number): ProximityPrompt
	local prompt = Instance.new("ProximityPrompt")
	prompt.ActionText = action
	prompt.ObjectText = "Evidence"
	prompt.HoldDuration = hold
	prompt.MaxActivationDistance = 8
	prompt.RequiresLineOfSight = false
	prompt:SetAttribute("Team", team)
	prompt:AddTag(Tags.TeamPrompt)
	prompt.Parent = part
	return prompt
end

local function collect(officer: Player, marker: BasePart)
	if not TeamService.IsPolice(officer) or marker.Parent == nil then
		return
	end
	local suspectId = marker:GetAttribute("Suspect")
	local suspect = if type(suspectId) == "number" then Players:GetPlayerByUserId(suspectId) else nil
	local kind = marker:GetAttribute("Crime")
	removeMarker(marker)
	EconomyService.Add(officer, "Cash", Evidence.Cash, "Evidence")
	RankService.AddRep(officer, "Police", Evidence.Rep)
	if not suspect or not TeamService.IsCriminal(suspect) then
		notify(officer, "Info", "Evidence logged — the suspect is gone")
		return
	end
	local root = rootOf(suspect)
	if WantedService.GetStars(suspect) > 0 then
		WantedService.AddHeat(suspect, Evidence.HotHeat)
		if root then
			WantedService.Reveal(suspect, root.Position)
		end
		notify(officer, "Success", `Evidence ties {suspect.DisplayName} to the {kind} — location updated`)
	else
		WantedService.AddHeat(suspect, Evidence.ReopenHeat)
		if root then
			WantedService.Reveal(suspect, root.Position)
		end
		notify(officer, "Success", `Case reopened: {suspect.DisplayName}`)
		notify(suspect, "Danger", "Detectives linked you to an old crime!")
	end
	collected:Fire(officer, suspect)
end

local function dropEvidence(event: Crime.CrimeEvent)
	if not table.find(Evidence.Kinds, event.Kind) then
		return
	end
	while #markers >= Evidence.MaxMarkers do
		removeMarker(markers[1])
	end
	local offset = Vector3.new(math.random() * 2 - 1, 0, math.random() * 2 - 1) * Evidence.ScatterRadius
	local marker = Instance.new("Part")
	marker.Name = "Evidence"
	marker.Anchored = true
	marker.CanCollide = false
	marker.Size = Vector3.new(0.6, 0.9, 0.6)
	marker.Color = Color3.fromRGB(255, 205, 40)
	marker.Material = Enum.Material.SmoothPlastic
	local origin = event.Position + offset + Vector3.new(0, 4, 0)
	local hit = workspace:Raycast(origin, Vector3.new(0, -20, 0))
	marker.Position = (if hit then hit.Position else event.Position) + Vector3.new(0, 0.45, 0)
	marker:SetAttribute("Suspect", event.Offender.UserId)
	marker:SetAttribute("Crime", event.Kind)
	marker:AddTag(Tags.Evidence)
	makePrompt(marker, "Collect evidence", "Police", Evidence.CollectHold).Triggered:Connect(function(officer: Player)
		collect(officer, marker)
	end)
	makePrompt(marker, "Wipe evidence", "Criminal", Evidence.WipeHold).Triggered:Connect(function(player: Player)
		if TeamService.IsCriminal(player) and marker.Parent then
			removeMarker(marker)
			notify(player, "Success", "Evidence wiped")
		end
	end)
	marker.Parent = workspace
	table.insert(markers, marker)
	task.delay(Evidence.LifetimeSeconds, function()
		if marker.Parent then
			removeMarker(marker)
		end
	end)
end

function PoliceCareerService:Init() end

function PoliceCareerService:Start()
	Net.PoliceAction.On(onAction)
	CrimeService.Reported:Connect(dropEvidence)
	CombatService.AddDamageModifier(function(victim: Player, _attacker: Player?, _amount: number): number
		return if PursuitService.HasUnlock(victim, "Swat") then Career.SwatDamageMultiplier else 1
	end)
	TeamService.CharacterSpawned:Connect(function(player: Player)
		task.defer(applyInsignia, player)
	end)
	TeamService.TeamChanged:Connect(function(player: Player)
		applyInsignia(player)
		local car = unmarked[player]
		if car and car.Model.Parent then
			VehicleService.Despawn(car, "team change")
		end
		unmarked[player] = nil
	end)
	RankService.RankUp:Connect(function(player: Player, track, _rank: number)
		if track == "Police" then
			applyInsignia(player)
			notify(player, "Success", `Promoted to {PoliceCareerService.GetTitle(player)}`)
		end
	end)
	PlayerSessionService.SessionEnding:Connect(function(session)
		local player = session.Player
		local car = unmarked[player]
		if car and car.Model.Parent then
			VehicleService.Despawn(car, "left")
		end
		unmarked[player] = nil
		backupReady[player] = nil
		unmarkedReady[player] = nil
	end)
	log:Info("ready")
end

return PoliceCareerService
