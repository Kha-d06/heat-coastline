--!strict
--[[
	HeistService — robbery/heist stage machine for every site (see Config/Heists).
	Open → (first action, MinPolice met) → Active → stages … → Ended → Cooldown → Open.
	Server owns everything: prompts (tagged TeamPrompt, team-filtered on the client),
	minigame validation (seeded answers + minimum solve time), drills, lasers, alarms,
	loot (LootService duffel) and escape detection.
	ReplicatedStorage attribute `Heist_<Id>` = "Open" | "Active" | "Cooldown" drives
	the phone Heists app.
]]

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Heists = require(ReplicatedStorage.Shared.Config.Heists)
local LiveEvent = require(ReplicatedStorage.Shared.World.LiveEvent)
local Tags = require(ReplicatedStorage.Shared.Config.Tags)
local Cleanup = require(ReplicatedStorage.Shared.Core.Cleanup)
local Logger = require(ReplicatedStorage.Shared.Core.Logger)
local Signal = require(ReplicatedStorage.Shared.Core.Signal)
local Minigame = require(ReplicatedStorage.Shared.World.Minigame)
local CombatService = require(script.Parent.CombatService)
local CrimeService = require(script.Parent.CrimeService)
local HeistToolService = require(script.Parent.HeistToolService)
local LootService = require(script.Parent.LootService)
local PlayerSessionService = require(script.Parent.PlayerSessionService)
local RankService = require(script.Parent.RankService)
local TeamService = require(script.Parent.TeamService)
local Net = require(script.Parent.Parent.Net)

local log = Logger.new("Heist")

type SiteState = "Open" | "Active" | "Cooldown"

type Drill = { Progress: number, Jammed: boolean, Gui: BillboardGui }

type Target = {
	Part: BasePart,
	Stage: number,
	Prompt: ProximityPrompt?,
	JamPrompt: ProximityPrompt?,
	Done: boolean,
	Transparency: number,
	CanCollide: boolean,
	Drill: Drill?,
}

export type Site = {
	Key: string,
	Model: Model,
	Definition: Heists.HeistDefinition,
	Center: Vector3,
	State: SiteState,
	StageIndex: number,
	Participants: { [Player]: boolean },
	Escaped: { [Player]: boolean },
	Loud: boolean,
	Deadline: number,
	Targets: { Target },
	Lasers: { BasePart },
	Dynamic: boolean,
	Cleaner: Cleanup.Cleaner,
	Leader: Player?, -- who started the current run
	LootBonus: number, -- run multipliers set by start hooks (heist preps)
	EscapeBonus: number,
}

type Pending = { Player: Player, Site: Site, Target: Target, Kind: string, Answer: string, IssuedAt: number }

local sites: { [Model]: Site } = {}
local pending: { [number]: Pending } = {}
local nextToken = 1
local siteCounter = 0
local startHooks: { (site: Site, leader: Player) -> () } = {}

local started: Signal.Signal<Site> = Signal.new()
local ended: Signal.Signal<Site, boolean> = Signal.new()
local escaped: Signal.Signal<Player, Site> = Signal.new()

local HeistService = {}
HeistService.Name = "HeistService"
HeistService.Dependencies = { "CombatService", "CrimeService", "HeistToolService", "LootService", "PlayerSessionService", "RankService", "TeamService" }
HeistService.Started = started
HeistService.Ended = ended
HeistService.Escaped = escaped

local STAGE_TAG: { [Heists.StageKind]: string } = {
	Grab = Tags.LootPile,
	Smash = Tags.DisplayCase,
	Hack = Tags.HackPanel,
	Drill = Tags.VaultDoor,
}

local function roleOf(player: Player): Heists.RoleId?
	local role = player:GetAttribute("HeistRole")
	if type(role) == "string" and Heists.Roles[role :: Heists.RoleId] then
		return role :: Heists.RoleId
	end
	return nil
end

local function siteHasRole(site: Site, role: Heists.RoleId): boolean
	for player in site.Participants do
		if roleOf(player) == role then
			return true
		end
	end
	return false
end

local function distinctRoles(site: Site): number
	local seen: { [string]: boolean } = {}
	local count = 0
	for player in site.Participants do
		local role = roleOf(player)
		if role and not seen[role] then
			seen[role] = true
			count += 1
		end
	end
	return count
end

-- Deterministic "heist of the hour": same answer on every server at the same time.
local function hotHeistAt(now: number): (string, number)
	local hot = Heists.HotHeist
	local epoch = math.floor(now / hot.RotationSeconds)
	local index = (epoch * 7 + 3) % #hot.Pool + 1
	return hot.Pool[index], (epoch + 1) * hot.RotationSeconds
end

local function isHot(id: string): boolean
	return ReplicatedStorage:GetAttribute("HotHeist") == id
end

local function notify(player: Player, kind: "Info" | "Success" | "Warning" | "Danger", text: string)
	Net.Notify.Fire(player, { Kind = kind, Text = text })
end

local function rootOf(player: Player): BasePart?
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	return if root and root:IsA("BasePart") then root else nil
end

local function restrained(player: Player): boolean
	return player:GetAttribute("Downed") == true
		or player:GetAttribute("Tased") == true
		or player:GetAttribute("Cuffed") == true
		or player:GetAttribute("Jailed") == true
end

local function publishSiteState()
	local states: { [string]: SiteState } = {}
	for _, site in sites do
		local id = site.Definition.Id
		local current = states[id]
		if site.State == "Open" or current == nil then
			states[id] = site.State
		elseif site.State == "Active" and current == "Cooldown" then
			states[id] = "Active"
		end
	end
	for id in Heists.Definitions do
		ReplicatedStorage:SetAttribute(`Heist_{id}`, states[id])
	end
end

local function sendStatus(site: Site, player: Player, active: boolean)
	local stage = site.Definition.Stages[site.StageIndex]
	Net.HeistUpdate.Fire(player, {
		Heist = site.Definition.Id,
		Title = site.Definition.DisplayName,
		Objective = if stage and active then stage.Objective else "",
		Deadline = site.Deadline,
		Loud = site.Loud,
		Active = active,
	})
end

local function broadcast(site: Site)
	for player in site.Participants do
		if not site.Escaped[player] then
			sendStatus(site, player, site.State == "Active")
		end
	end
end

local function stageTargets(site: Site, index: number): { Target }
	local list = {}
	for _, target in site.Targets do
		if target.Stage == index then
			table.insert(list, target)
		end
	end
	return list
end

local function refreshPrompts(site: Site)
	for _, target in site.Targets do
		local prompt = target.Prompt
		if prompt then
			local current = target.Stage == site.StageIndex and site.State ~= "Cooldown" and not target.Done
			local drill = target.Drill
			prompt.Enabled = current and (drill == nil or drill.Jammed)
			if drill and drill.Jammed then
				prompt.ActionText = "Restart drill"
			end
		end
		local jam = target.JamPrompt
		if jam then
			local drill = target.Drill
			jam.Enabled = drill ~= nil and not drill.Jammed and not target.Done and site.State == "Active"
		end
	end
end

local function alarm(site: Site)
	if site.Loud then
		return
	end
	site.Loud = true
	site.Model:SetAttribute("Alarm", true)
	for player in site.Participants do
		if player.Parent == Players then
			local root = rootOf(player)
			CrimeService.Report({
				Kind = site.Definition.Crime,
				Offender = player,
				Source = "Alarm",
				Position = if root then root.Position else site.Center,
				HeatBonus = site.Definition.HeatBonus,
				OccurredAt = workspace:GetServerTimeNow(),
			})
		end
	end
	broadcast(site)
	log:Info(`alarm at {site.Key}`)
end

local function reset(site: Site)
	site.Cleaner:Clean()
	site.State = "Open"
	site.StageIndex = 1
	site.Participants = {}
	site.Escaped = {}
	site.Loud = false
	site.Model:SetAttribute("Alarm", nil)
	site.Model:SetAttribute("State", "Open")
	for _, target in site.Targets do
		target.Done = false
		target.Part.Transparency = target.Transparency
		target.Part.CanCollide = target.CanCollide
		target.Part:SetAttribute("DrillProgress", nil)
		if target.Drill then
			target.Drill.Gui:Destroy()
			target.Drill = nil
		end
		if target.Prompt then
			target.Prompt.ActionText = target.Part:GetAttribute("ActionText") :: string? or target.Prompt.ActionText
		end
	end
	for _, laser in site.Lasers do
		laser:SetAttribute("Disabled", nil)
	end
	refreshPrompts(site)
	publishSiteState()
end

local function finish(site: Site, success: boolean)
	if site.State ~= "Active" then
		return
	end
	site.State = "Cooldown"
	site.Model:SetAttribute("State", "Cooldown")
	for player in site.Participants do
		if player.Parent == Players then
			sendStatus(site, player, false)
		end
	end
	ended:Fire(site, success)
	refreshPrompts(site)
	publishSiteState()
	if site.Dynamic then
		task.delay(10, function()
			sites[site.Model] = nil
			site.Cleaner:Destroy()
			site.Model:Destroy()
			publishSiteState()
		end)
	else
		local reopenAt = workspace:GetServerTimeNow() + site.Definition.CooldownSeconds
		site.Model:SetAttribute("ReopensAt", reopenAt)
		task.delay(site.Definition.CooldownSeconds, function()
			if sites[site.Model] == site then
				site.Model:SetAttribute("ReopensAt", nil)
				reset(site)
			end
		end)
	end
end

local function begin(site: Site, player: Player): boolean
	local definition = site.Definition
	if #TeamService.GetPlayers("Police") < definition.MinPolice then
		notify(player, "Warning", `Needs {definition.MinPolice} police online`)
		return false
	end
	site.State = "Active"
	site.Model:SetAttribute("State", "Active")
	site.Deadline = workspace:GetServerTimeNow() + definition.TimeLimit
	site.Leader = player
	site.LootBonus = 1
	site.EscapeBonus = 1
	for _, hook in startHooks do
		hook(site, player)
	end
	started:Fire(site)
	publishSiteState()
	log:Info(`{player.Name} started {site.Key}`)
	return true
end

local function join(site: Site, player: Player)
	if not site.Participants[player] then
		site.Participants[player] = true
		sendStatus(site, player, true)
		if site.Loud then
			-- Late joiners of a loud heist are reported too.
			CrimeService.Report({
				Kind = site.Definition.Crime,
				Offender = player,
				Source = "Alarm",
				Position = site.Center,
				HeatBonus = site.Definition.HeatBonus,
				OccurredAt = workspace:GetServerTimeNow(),
			})
		end
	end
end

local function advance(site: Site)
	local stage = site.Definition.Stages[site.StageIndex]
	local targets = stageTargets(site, site.StageIndex)
	local done = 0
	for _, target in targets do
		if target.Done then
			done += 1
		end
	end
	local required = math.min(stage.Required or #targets, #targets)
	if stage.Kind ~= "Escape" and done >= required then
		site.StageIndex += 1
		local nextStage = site.Definition.Stages[site.StageIndex]
		if nextStage and nextStage.Loud and nextStage.Kind ~= "Drill" then
			alarm(site)
		end
		refreshPrompts(site)
		broadcast(site)
	end
end

local function complete(site: Site, target: Target, player: Player)
	if target.Done then
		return
	end
	target.Done = true
	local stage = site.Definition.Stages[target.Stage]
	local value = target.Part:GetAttribute("Value")
	local loot = if type(value) == "number" then value else Heists.DefaultLootValue
	local multiplier = (1 + Heists.RoleLootBonus * distinctRoles(site))
		* LiveEvent.Multiplier(`HeistLoot_{site.Definition.Id}`)
		* site.LootBonus
	if isHot(site.Definition.Id) then
		multiplier *= Heists.HotHeist.LootMultiplier
	end
	loot = math.floor(loot * multiplier)
	if stage.Kind == "Grab" or stage.Kind == "Smash" then
		local bagged = LootService.AddLoot(player, loot)
		if bagged > 0 then
			notify(player, "Success", `+${bagged} loot`)
		end
		target.Part.Transparency = if stage.Kind == "Smash" then 0.85 else 1
		target.Part.CanCollide = false
	elseif stage.Kind == "Hack" then
		for _, laser in site.Lasers do
			laser:SetAttribute("Disabled", true)
			laser.Transparency = 1
		end
		for _, descendant in site.Model:GetDescendants() do
			if descendant:IsA("BasePart") and descendant:HasTag(Tags.SecurityCamera) then
				HeistToolService.DisableCamera(descendant, site.Definition.TimeLimit)
			end
		end
		notify(player, "Success", "Security bypassed")
	elseif stage.Kind == "Drill" then
		target.Part.Transparency = 1
		target.Part.CanCollide = false
		local drill = target.Drill
		if drill then
			drill.Gui:Destroy()
			target.Drill = nil
		end
		for other in site.Participants do
			notify(other, "Success", "Drill complete — get inside")
		end
	end
	if stage.Loud then
		alarm(site)
	end
	refreshPrompts(site)
	advance(site)
end

local function issueMinigame(site: Site, target: Target, player: Player)
	local stage = site.Definition.Stages[target.Stage]
	local kind: "Hack" | "Timing" = if stage.Minigame == "Timing" then "Timing" else "Hack"
	local difficulty = stage.Difficulty or 1
	if roleOf(player) == "Hacker" then
		difficulty = math.max(1, difficulty + Heists.HackerDifficultyDelta)
	end
	local seed = math.random(1, 2 ^ 30)
	local token = nextToken
	nextToken += 1
	local answer = if kind == "Hack" then Minigame.Code(seed, difficulty) else tostring(Minigame.Timing(difficulty).Hits)
	pending[token] = { Player = player, Site = site, Target = target, Kind = kind, Answer = answer, IssuedAt = os.clock() }
	Net.MinigameStart.Fire(player, {
		Token = token,
		Kind = kind,
		Seed = seed,
		Difficulty = difficulty,
		TimeLimit = Minigame.TimeLimit(kind, difficulty),
		Title = site.Definition.DisplayName,
	})
end

local function onMinigameResult(player: Player, answer: Net.MinigameAnswer)
	local entry = pending[answer.Token]
	if not entry or entry.Player ~= player then
		return
	end
	pending[answer.Token] = nil
	local elapsed = os.clock() - entry.IssuedAt
	local stage = entry.Site.Definition.Stages[entry.Target.Stage]
	local limit = Minigame.TimeLimit(entry.Kind, stage.Difficulty or 1) + 2
	local correct = if entry.Kind == "Hack"
		then answer.Answer == entry.Answer
		else (tonumber(answer.Answer) or 0) >= (tonumber(entry.Answer) or math.huge)
	if correct and elapsed >= Heists.MinigameMinSeconds and elapsed <= limit and entry.Site.State == "Active" then
		complete(entry.Site, entry.Target, player)
	else
		notify(player, "Danger", "Failed — security alerted")
		alarm(entry.Site)
	end
end

local function startDrill(site: Site, target: Target)
	local drill = target.Drill
	if drill then
		drill.Jammed = false
		target.Part:SetAttribute("Jammed", nil)
		refreshPrompts(site)
		return
	end
	local gui = Instance.new("BillboardGui")
	gui.Name = "DrillGui"
	gui.Size = UDim2.fromOffset(160, 40)
	gui.StudsOffset = Vector3.new(0, 4, 0)
	gui.AlwaysOnTop = true
	gui.MaxDistance = 120
	local label = Instance.new("TextLabel")
	label.Name = "Label"
	label.Size = UDim2.fromScale(1, 1)
	label.BackgroundTransparency = 0.3
	label.BackgroundColor3 = Color3.fromRGB(10, 12, 20)
	label.TextColor3 = Color3.fromRGB(0, 229, 255)
	label.TextScaled = true
	label.Font = Enum.Font.GothamBold
	label.Text = "DRILL 0%"
	label.Parent = gui
	gui.Parent = target.Part
	target.Drill = { Progress = 0, Jammed = false, Gui = gui }
	local stage = site.Definition.Stages[target.Stage]
	if stage.Loud then
		alarm(site)
	end
	for other in site.Participants do
		notify(other, "Info", "Drill placed — defend it")
	end
	refreshPrompts(site)
end

local function onAction(site: Site, target: Target, player: Player)
	if not TeamService.IsCriminal(player) or restrained(player) then
		return
	end
	local root = rootOf(player)
	if not root or (root.Position - target.Part.Position).Magnitude > 20 then
		return
	end
	if site.State == "Cooldown" or target.Done or target.Stage ~= site.StageIndex then
		return
	end
	if site.State == "Open" and not begin(site, player) then
		return
	end
	join(site, player)
	local stage = site.Definition.Stages[target.Stage]
	if stage.Kind == "Hack" then
		if HeistToolService.Consume(player, "Keycard") then
			notify(player, "Success", "Keycard accepted")
			complete(site, target, player)
		else
			issueMinigame(site, target, player)
		end
	elseif stage.Kind == "Drill" then
		startDrill(site, target)
	else
		complete(site, target, player)
	end
	if stage.Loud and stage.Kind ~= "Drill" then
		alarm(site)
	end
end

local function makePrompt(part: BasePart, action: string, hold: number, team: string): ProximityPrompt
	local prompt = Instance.new("ProximityPrompt")
	prompt.ActionText = action
	prompt.ObjectText = ""
	prompt.HoldDuration = hold
	prompt.MaxActivationDistance = 10
	prompt.RequiresLineOfSight = false
	prompt.Enabled = false
	prompt:SetAttribute("Team", team)
	prompt:AddTag(Tags.TeamPrompt)
	prompt.Parent = part
	return prompt
end

local ACTION_TEXT: { [Heists.StageKind]: string } = {
	Grab = "Grab loot",
	Smash = "Smash case",
	Hack = "Hack",
	Drill = "Place drill",
	Escape = "",
}

function HeistService.RegisterSite(model: Model, dynamic: boolean?): Site?
	local id = model:GetAttribute("HeistId")
	local definition = if type(id) == "string" then Heists.Definitions[id] else nil
	if not definition or sites[model] then
		return nil
	end
	siteCounter += 1
	local pivot = model:GetPivot()
	local site: Site = {
		Key = `{definition.Id}#{siteCounter}`,
		Model = model,
		Definition = definition,
		Center = pivot.Position,
		State = "Open",
		StageIndex = 1,
		Participants = {},
		Escaped = {},
		Loud = false,
		Deadline = 0,
		Targets = {},
		Lasers = {},
		Dynamic = dynamic == true,
		Cleaner = Cleanup.new(),
		Leader = nil,
		LootBonus = 1,
		EscapeBonus = 1,
	}
	for index, stage in definition.Stages do
		local tag = STAGE_TAG[stage.Kind]
		if tag then
			for _, descendant in model:GetDescendants() do
				-- Optional `Stage` attribute pins a target to one stage (e.g. two Hack stages).
				local pinned = descendant:GetAttribute("Stage")
				if descendant:IsA("BasePart") and descendant:HasTag(tag) and (type(pinned) ~= "number" or pinned == index) then
					local hold = descendant:GetAttribute("HoldSeconds")
					local target: Target = {
						Part = descendant,
						Stage = index,
						Prompt = nil,
						JamPrompt = nil,
						Done = false,
						Transparency = descendant.Transparency,
						CanCollide = descendant.CanCollide,
						Drill = nil,
					}
					local prompt = makePrompt(
						descendant,
						ACTION_TEXT[stage.Kind],
						if type(hold) == "number" then hold elseif stage.Kind == "Hack" then 0.5 else Heists.DefaultHoldSeconds,
						"Criminal"
					)
					prompt.ObjectText = definition.DisplayName
					descendant:SetAttribute("ActionText", prompt.ActionText)
					prompt.Triggered:Connect(function(player: Player)
						onAction(site, target, player)
					end)
					target.Prompt = prompt
					if stage.Kind == "Drill" then
						local jam = makePrompt(descendant, "Jam drill", 1.5, "Police")
						jam.UIOffset = Vector2.new(0, 60)
						jam.Triggered:Connect(function(officer: Player)
							local drill = target.Drill
							local officerRoot = rootOf(officer)
							if drill and TeamService.IsPolice(officer) and officerRoot and (officerRoot.Position - descendant.Position).Magnitude < 20 then
								drill.Jammed = true
								descendant:SetAttribute("Jammed", true)
								for other in site.Participants do
									notify(other, "Danger", "The drill was jammed!")
								end
								refreshPrompts(site)
							end
						end)
						target.JamPrompt = jam
					end
					table.insert(site.Targets, target)
				end
			end
		end
	end
	for _, descendant in model:GetDescendants() do
		if descendant:IsA("BasePart") and descendant:HasTag(Tags.LaserGrid) then
			table.insert(site.Lasers, descendant)
			descendant.CanCollide = false
			descendant.Touched:Connect(function(hit: BasePart)
				if descendant:GetAttribute("Active") ~= true or descendant:GetAttribute("Disabled") then
					return
				end
				local character = hit:FindFirstAncestorWhichIsA("Model")
				local player = character and Players:GetPlayerFromCharacter(character)
				if player and TeamService.IsCriminal(player) and site.State ~= "Cooldown" then
					if site.State == "Open" and not begin(site, player) then
						return
					end
					join(site, player)
					notify(player, "Danger", "Laser tripped!")
					alarm(site)
				end
			end)
		end
	end
	sites[model] = site
	model:SetAttribute("State", "Open")
	refreshPrompts(site)
	publishSiteState()
	return site
end

function HeistService.GetSites(): { [Model]: Site }
	return sites
end

-- Runs when a heist starts, before Started fires (adjust Deadline/LootBonus/EscapeBonus).
function HeistService.AddStartHook(hook: (site: Site, leader: Player) -> ())
	table.insert(startHooks, hook)
end

-- True while the player is a participant of an active heist.
function HeistService.IsInHeist(player: Player): boolean
	for _, site in sites do
		if site.State == "Active" and site.Participants[player] and not site.Escaped[player] then
			return true
		end
	end
	return false
end

function HeistService.IsHot(id: string): boolean
	return isHot(id)
end

local function onRoleSet(player: Player, role: Net.HeistRole)
	if not TeamService.IsCriminal(player) then
		return
	end
	if HeistService.IsInHeist(player) then
		notify(player, "Warning", "Can't swap roles mid-heist")
		return
	end
	if role == "None" then
		player:SetAttribute("HeistRole", nil)
		notify(player, "Info", "Heist role cleared")
	elseif Heists.Roles[role :: Heists.RoleId] then
		player:SetAttribute("HeistRole", role)
		notify(player, "Success", `Role: {Heists.Roles[role :: Heists.RoleId].DisplayName}`)
	end
end

local lookoutClock = 0
local function lookoutPings(dt: number)
	lookoutClock += dt
	if lookoutClock < Heists.LookoutPingSeconds then
		return
	end
	lookoutClock = 0
	local police = TeamService.GetPlayers("Police")
	for _, site in sites do
		if site.State == "Active" and siteHasRole(site, "Lookout") then
			local points: { Vector3 } = {}
			for _, officer in police do
				local root = rootOf(officer)
				if root and (root.Position - site.Center).Magnitude <= Heists.LookoutRadius and #points < 12 then
					table.insert(points, root.Position)
				end
			end
			for player in site.Participants do
				if player.Parent == Players and not site.Escaped[player] then
					Net.LookoutPing.Fire(player, points)
				end
			end
		end
	end
end

local function refreshHotHeist()
	local id, endsAt = hotHeistAt(workspace:GetServerTimeNow())
	if ReplicatedStorage:GetAttribute("HotHeist") ~= id then
		ReplicatedStorage:SetAttribute("HotHeist", id)
		ReplicatedStorage:SetAttribute("HotHeistEndsAt", endsAt)
		local definition = Heists.Definitions[id]
		if definition then
			for _, player in Players:GetPlayers() do
				if TeamService.IsCriminal(player) then
					notify(player, "Info", `Heist of the hour: {definition.DisplayName} — bonus loot & rep`)
				end
			end
		end
	end
end

local laserClock = 0
local function tick(dt: number)
	local now = workspace:GetServerTimeNow()
	laserClock += dt
	for _, site in sites do
		-- Lasers cycle (offset per laser by index so grids sweep).
		for index, laser in site.Lasers do
			if not laser:GetAttribute("Disabled") then
				local phase = ((laserClock + index * 0.4) % Heists.LaserPeriod) / Heists.LaserPeriod
				local active = phase < Heists.LaserOnFraction
				if laser:GetAttribute("Active") ~= active then
					laser:SetAttribute("Active", active)
					laser.Transparency = if active then 0.2 else 0.95
				end
			end
		end

		if site.State == "Active" then
			-- Drills progress while a participant is near and not jammed.
			for _, target in site.Targets do
				local drill = target.Drill
				if drill and not drill.Jammed and not target.Done then
					local defended = false
					local rate = 1
					for player in site.Participants do
						local root = rootOf(player)
						if root and not restrained(player) and (root.Position - target.Part.Position).Magnitude <= Heists.DrillRange then
							defended = true
							if roleOf(player) == "Hacker" then
								rate = Heists.HackerDrillMultiplier
							end
						end
					end
					if defended then
						local stage = site.Definition.Stages[target.Stage]
						drill.Progress = math.min(1, drill.Progress + dt * rate / (stage.Seconds or 30))
						target.Part:SetAttribute("DrillProgress", drill.Progress)
						local label = drill.Gui:FindFirstChild("Label")
						if label and label:IsA("TextLabel") then
							label.Text = `DRILL {math.floor(drill.Progress * 100)}%`
						end
						if drill.Progress >= 1 then
							local anyone: Player? = next(site.Participants)
							if anyone then
								complete(site, target, anyone)
							end
						end
					end
				end
			end

			-- Escapes / drop-outs. A Driver in the crew shortens the getaway.
			local escapeRadius = site.Definition.EscapeRadius * site.EscapeBonus
			if siteHasRole(site, "Driver") then
				escapeRadius *= Heists.DriverEscapeMultiplier
			end
			local remaining = 0
			for player in site.Participants do
				if not site.Escaped[player] then
					local root = rootOf(player)
					if player.Parent ~= Players or player:GetAttribute("Jailed") or not TeamService.IsCriminal(player) then
						site.Escaped[player] = false
					elseif root and (root.Position - site.Center).Magnitude > escapeRadius then
						local carrying = LootService.GetDuffel(player)
						if carrying > 0 then
							site.Escaped[player] = true
							local repMultiplier = LiveEvent.Multiplier("HeistRep")
							if isHot(site.Definition.Id) then
								repMultiplier *= Heists.HotHeist.RepMultiplier
							end
							RankService.AddRep(player, "Criminal", site.Definition.Rep * repMultiplier)
							escaped:Fire(player, site)
							Net.HeistUpdate.Fire(player, {
								Heist = site.Definition.Id,
								Title = site.Definition.DisplayName,
								Objective = "Escaped! Fence the loot or stash it",
								Deadline = 0,
								Loud = site.Loud,
								Active = false,
							})
							notify(player, "Success", `Escaped with ${carrying} — find a Fence`)
						else
							site.Escaped[player] = false
							sendStatus(site, player, false)
						end
					else
						remaining += 1
					end
				end
			end
			if (next(site.Participants) ~= nil and remaining == 0) or now > site.Deadline then
				local success = false
				for _, ok in site.Escaped do
					success = success or ok
				end
				finish(site, success)
			end
		end
	end
end

function HeistService:Init() end

function HeistService:Start()
	for _, instance in CollectionService:GetTagged(Tags.RobberyTarget) do
		if instance:IsA("Model") then
			HeistService.RegisterSite(instance)
		end
	end
	CollectionService:GetInstanceAddedSignal(Tags.RobberyTarget):Connect(function(instance)
		if instance:IsA("Model") then
			HeistService.RegisterSite(instance)
		end
	end)
	CollectionService:GetInstanceRemovedSignal(Tags.RobberyTarget):Connect(function(instance)
		if not instance:IsA("Model") then
			return
		end
		local site = sites[instance]
		if site then
			sites[instance] = nil
			site.Cleaner:Destroy()
			publishSiteState()
		end
	end)
	Net.MinigameResult.On(onMinigameResult)
	Net.HeistRoleSet.On(onRoleSet)
	CombatService.AddDamageModifier(function(victim: Player, _attacker: Player?, _amount: number): number
		if roleOf(victim) == "Muscle" and HeistService.IsInHeist(victim) then
			return Heists.MuscleDamageMultiplier
		end
		return 1
	end)
	refreshHotHeist()
	task.spawn(function()
		while true do
			task.wait(30)
			refreshHotHeist()
		end
	end)
	PlayerSessionService.SessionEnding:Connect(function(session)
		for token, entry in pending do
			if entry.Player == session.Player then
				pending[token] = nil
			end
		end
	end)
	local accumulator = 0
	RunService.Heartbeat:Connect(function(dt)
		accumulator += dt
		if accumulator >= 0.1 then
			tick(accumulator)
			lookoutPings(accumulator)
			accumulator = 0
		end
	end)
	publishSiteState()
end

return HeistService
