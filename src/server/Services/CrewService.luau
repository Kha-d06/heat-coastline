--!strict
--[[
	CrewService — player crews (syndicates).
	• Records live in DataStore "Crews_v1" keyed by crew id; "CrewNames_v1" reserves names.
	  Every change goes through UpdateAsync so concurrent servers can't clobber each other.
	  If DataStores are unavailable (Studio without API access) changes stay in memory.
	• Membership is verified against the record when a player joins, so kicks made from
	  another server apply on next join. Data field `Crew` mirrors the id for quick lookup.
	• Roles: Leader > Officer > Member. Leader can promote/demote/kick anyone and disband;
	  officers can invite and kick members.
	• Publishes Player attributes Crew (id), CrewName, CrewTag; prefixes the nametag.
]]

local DataStoreService = game:GetService("DataStoreService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TextService = game:GetService("TextService")

local Crews = require(ReplicatedStorage.Shared.Config.Crews)
local Signal = require(ReplicatedStorage.Shared.Core.Signal)
local RateLimiter = require(ReplicatedStorage.Shared.Util.RateLimiter)
local DataService = require(script.Parent.DataService)
local EconomyService = require(script.Parent.EconomyService)
local PlayerSessionService = require(script.Parent.PlayerSessionService)
local RankService = require(script.Parent.RankService)
local Net = require(script.Parent.Parent.Net)

export type Role = "Leader" | "Officer" | "Member"

export type Record = {
	Id: string,
	Name: string,
	Tag: string,
	Created: number,
	Members: { [string]: string }, -- userId -> role
	Names: { [string]: string }, -- userId -> last known display name
	Xp: number, -- crew level progress (Crews.Levels)
	Vault: number, -- shared clean cash, deposited/withdrawn at the Crew HQ
}

local recordStore: DataStore? = nil
local nameStore: DataStore? = nil
local records: { [string]: Record } = {}
local invites: { [Player]: { [string]: number } } = {} -- crewId -> expiry
local limiter = RateLimiter.new(4, 0.5)
local crewChanged: Signal.Signal<Player, string> = Signal.new()

local CrewService = {}
CrewService.Name = "CrewService"
CrewService.Dependencies = { "DataService", "EconomyService", "PlayerSessionService", "RankService" }
-- (player, crewId or "") whenever a player's crew membership changes.
CrewService.CrewChanged = crewChanged

local ROLE_ORDER: { [string]: number } = { Leader = 3, Officer = 2, Member = 1 }

local function notify(player: Player, kind: "Info" | "Success" | "Warning" | "Danger", text: string)
	Net.Notify.Fire(player, { Kind = kind, Text = text })
end

local function key(player: Player): string
	return tostring(player.UserId)
end

local function count(record: Record): number
	local n = 0
	for _ in record.Members do
		n += 1
	end
	return n
end

local function sanitize(raw: any, id: string): Record?
	if type(raw) ~= "table" or type(raw.Name) ~= "string" or type(raw.Members) ~= "table" then
		return nil
	end
	local members: { [string]: string } = {}
	for userId, role in raw.Members do
		if type(userId) == "string" and type(role) == "string" and ROLE_ORDER[role] then
			members[userId] = role
		end
	end
	local names: { [string]: string } = {}
	if type(raw.Names) == "table" then
		for userId, name in raw.Names do
			if type(userId) == "string" and type(name) == "string" then
				names[userId] = name
			end
		end
	end
	return {
		Id = id,
		Name = raw.Name,
		Tag = if type(raw.Tag) == "string" then raw.Tag else "",
		Created = if type(raw.Created) == "number" then raw.Created else 0,
		Members = members,
		Names = names,
		Xp = if type(raw.Xp) == "number" then math.max(0, raw.Xp) else 0,
		Vault = if type(raw.Vault) == "number" then math.max(0, raw.Vault) else 0,
	}
end

local function load(crewId: string, refresh: boolean?): Record?
	if crewId == "" then
		return nil
	end
	if records[crewId] and not refresh then
		return records[crewId]
	end
	local store = recordStore
	if not store then
		return records[crewId]
	end
	local ok, raw = pcall(function()
		return store:GetAsync(crewId)
	end)
	if not ok then
		return records[crewId]
	end
	local record = sanitize(raw, crewId)
	records[crewId] = record
	return record
end

-- Atomically mutate a record. `mutator` returns false to abort. Returns the new record.
local function mutate(crewId: string, mutator: (record: Record) -> boolean): Record?
	local result: Record? = nil
	local store = recordStore
	local stored = false
	if store then
		local ok = pcall(function()
			store:UpdateAsync(crewId, function(raw: any): any
				local record = sanitize(raw, crewId)
				if not record or not mutator(record) then
					result = nil
					return nil
				end
				result = record
				if next(record.Members) == nil then
					return nil -- empty crews are handled by the disband path
				end
				return {
					Name = record.Name,
					Tag = record.Tag,
					Created = record.Created,
					Members = record.Members,
					Names = record.Names,
					Xp = record.Xp,
					Vault = record.Vault,
				}
			end)
		end)
		stored = ok
	end
	if not stored then
		local cached = records[crewId]
		if cached and mutator(cached) then
			result = cached
		end
	end
	records[crewId] = result or records[crewId]
	return result
end

local function applyNametag(player: Player)
	local character = player.Character
	local humanoid = if character then character:FindFirstChildOfClass("Humanoid") else nil
	if not humanoid then
		return
	end
	local tag = player:GetAttribute("CrewTag")
	local title = player:GetAttribute("TitleText")
	local rankTitle = player:GetAttribute("PoliceTitle")
	local base = if type(rankTitle) == "string" then `{rankTitle} {player.DisplayName}` else player.DisplayName
	local name = if type(tag) == "string" and tag ~= "" then `[{tag}] {base}` else base
	humanoid.DisplayName = if type(title) == "string" and title ~= "" then `{name} · {title}` else name
end

local function setMembership(player: Player, record: Record?)
	local id = if record then record.Id else ""
	DataService.Update(player, function(data)
		data.Crew = id
	end)
	player:SetAttribute("Crew", if id ~= "" then id else nil)
	player:SetAttribute("CrewName", if record then record.Name else nil)
	player:SetAttribute("CrewTag", if record then record.Tag else nil)
	applyNametag(player)
	crewChanged:Fire(player, id)
end

local function onlineMembers(record: Record): { Player }
	local list: { Player } = {}
	for userId in record.Members do
		local player = Players:GetPlayerByUserId(tonumber(userId) or 0)
		if player then
			table.insert(list, player)
		end
	end
	return list
end

local function sendInfo(player: Player)
	local id = player:GetAttribute("Crew")
	local record = if type(id) == "string" then records[id] else nil
	if not record then
		Net.CrewInfo.Fire(player, { Id = "", Name = "", Tag = "", Role = "", Members = {}, Level = 0, Xp = 0, NextXp = 0, Vault = 0 })
		return
	end
	local members: { Net.CrewMember } = {}
	for userId, role in record.Members do
		local numeric = tonumber(userId) or 0
		table.insert(members, {
			UserId = numeric,
			Name = string.sub(record.Names[userId] or userId, 1, 32),
			Role = role,
			Online = Players:GetPlayerByUserId(numeric) ~= nil,
		})
	end
	table.sort(members, function(a: Net.CrewMember, b: Net.CrewMember): boolean
		local ra, rb = ROLE_ORDER[a.Role] or 0, ROLE_ORDER[b.Role] or 0
		if ra ~= rb then
			return ra > rb
		end
		return a.Name < b.Name
	end)
	while #members > Crews.MaxMembers do
		table.remove(members)
	end
	Net.CrewInfo.Fire(player, {
		Id = record.Id,
		Name = record.Name,
		Tag = record.Tag,
		Role = record.Members[key(player)] or "",
		Members = members,
		Level = Crews.LevelFor(record.Xp),
		Xp = record.Xp,
		NextXp = Crews.NextLevelXp(record.Xp),
		Vault = record.Vault,
	})
end

local function broadcast(record: Record)
	for _, member in onlineMembers(record) do
		sendInfo(member)
	end
end

-- Re-reads membership for everyone currently attached to `record`.
local function resync(record: Record)
	for _, player in Players:GetPlayers() do
		local current = player:GetAttribute("Crew")
		local member = record.Members[key(player)] ~= nil
		if current == record.Id and not member then
			setMembership(player, nil)
			sendInfo(player)
		elseif member and current ~= record.Id then
			setMembership(player, record)
		end
	end
	broadcast(record)
end

local function filterText(player: Player, text: string): string?
	local ok, result = pcall(function()
		local filtered = TextService:FilterStringAsync(text, player.UserId)
		return filtered:GetNonChatStringForBroadcastAsync()
	end)
	if ok and type(result) == "string" then
		return result
	end
	return nil
end

local function reserveName(name: string, crewId: string): boolean
	local store = nameStore
	if not store then
		for _, record in records do
			if string.lower(record.Name) == string.lower(name) then
				return false
			end
		end
		return true
	end
	local claimed = false
	local ok = pcall(function()
		store:UpdateAsync(string.lower(name), function(current: any): any
			if type(current) == "string" and current ~= "" then
				claimed = false
				return nil
			end
			claimed = true
			return crewId
		end)
	end)
	return ok and claimed
end

local function releaseName(name: string)
	local store = nameStore
	if store then
		pcall(function()
			store:RemoveAsync(string.lower(name))
		end)
	end
end

local function disband(record: Record)
	local store = recordStore
	if store then
		pcall(function()
			store:RemoveAsync(record.Id)
		end)
	end
	releaseName(record.Name)
	record.Members = {}
	records[record.Id] = nil
	for _, player in Players:GetPlayers() do
		if player:GetAttribute("Crew") == record.Id then
			setMembership(player, nil)
			notify(player, "Warning", `{record.Name} was disbanded`)
			sendInfo(player)
		end
	end
end

local function onCreate(player: Player, request: Net.CrewCreateRequest)
	if not limiter:Allow(player) then
		return
	end
	if player:GetAttribute("Crew") ~= nil then
		return notify(player, "Warning", "Leave your current crew first")
	end
	local name = string.gsub(request.Name, "^%s+", "")
	name = string.gsub(name, "%s+$", "")
	local tag = string.upper(request.Tag)
	if #name < Crews.NameLength.Min or #name > Crews.NameLength.Max or not string.match(name, "^[%w ]+$") then
		return notify(player, "Warning", "Crew names are 3-24 letters, numbers or spaces")
	end
	if #tag < Crews.TagLength.Min or #tag > Crews.TagLength.Max or not string.match(tag, "^%w+$") then
		return notify(player, "Warning", "Tags are 2-5 letters or numbers")
	end
	local rank = math.max(RankService.GetRank(player, "Criminal"), RankService.GetRank(player, "Police"), RankService.GetRank(player, "Driver"))
	if rank < Crews.CreateMinRank then
		return notify(player, "Warning", `Reach rank {Crews.CreateMinRank} to found a crew`)
	end
	if EconomyService.GetBalance(player, "Cash") < Crews.CreateCost then
		return notify(player, "Warning", `Founding a crew costs ${Crews.CreateCost}`)
	end
	local filteredName = filterText(player, name)
	local filteredTag = filterText(player, tag)
	if filteredName ~= name or filteredTag ~= tag then
		return notify(player, "Warning", "That name isn't allowed")
	end
	local crewId = `C{player.UserId}_{os.time()}`
	if not reserveName(name, crewId) then
		return notify(player, "Warning", "That crew name is taken")
	end
	if not EconomyService.Spend(player, "Cash", Crews.CreateCost, "crew-create") then
		releaseName(name)
		return notify(player, "Warning", "Not enough clean cash")
	end
	local record: Record = {
		Id = crewId,
		Name = name,
		Tag = tag,
		Created = os.time(),
		Members = { [key(player)] = "Leader" },
		Names = { [key(player)] = player.DisplayName },
		Xp = 0,
		Vault = 0,
	}
	local store = recordStore
	if store then
		pcall(function()
			store:SetAsync(crewId, {
				Name = record.Name,
				Tag = record.Tag,
				Created = record.Created,
				Members = record.Members,
				Names = record.Names,
				Xp = 0,
				Vault = 0,
			})
		end)
	end
	records[crewId] = record
	setMembership(player, record)
	sendInfo(player)
	notify(player, "Success", `Founded [{tag}] {name}`)
end

local function onInvite(player: Player, userId: number)
	if not limiter:Allow(player) then
		return
	end
	local crewId = player:GetAttribute("Crew")
	local record = if type(crewId) == "string" then records[crewId] else nil
	if not record then
		return notify(player, "Warning", "You're not in a crew")
	end
	local role = record.Members[key(player)]
	if (ROLE_ORDER[role or ""] or 0) < ROLE_ORDER.Officer then
		return notify(player, "Warning", "Only officers can invite")
	end
	local target = Players:GetPlayerByUserId(userId)
	if not target or target == player then
		return notify(player, "Warning", "Pick a player in this server")
	end
	if target:GetAttribute("Crew") ~= nil then
		return notify(player, "Warning", `{target.DisplayName} is already in a crew`)
	end
	if count(record) >= Crews.MaxMembers then
		return notify(player, "Warning", "Your crew is full")
	end
	local pending = invites[target] or {}
	invites[target] = pending
	pending[record.Id] = os.clock() + Crews.InviteTimeoutSeconds
	Net.CrewInvite.Fire(target, { CrewId = record.Id, Name = record.Name, From = player.UserId })
	notify(player, "Info", `Invited {target.DisplayName}`)
end

local function onRespond(player: Player, answer: Net.CrewAnswer)
	if not limiter:Allow(player) then
		return
	end
	local pending = invites[player]
	local expiry = if pending then pending[answer.CrewId] else nil
	if not pending or not expiry then
		return
	end
	pending[answer.CrewId] = nil
	if not answer.Accept then
		return
	end
	if os.clock() > expiry then
		return notify(player, "Warning", "That invite expired")
	end
	if player:GetAttribute("Crew") ~= nil then
		return notify(player, "Warning", "Leave your current crew first")
	end
	local userKey = key(player)
	local record = mutate(answer.CrewId, function(record)
		if count(record) >= Crews.MaxMembers then
			return false
		end
		record.Members[userKey] = "Member"
		record.Names[userKey] = player.DisplayName
		return true
	end)
	if not record then
		return notify(player, "Warning", "Couldn't join (crew full or gone)")
	end
	invites[player] = nil
	setMembership(player, record)
	broadcast(record)
	for _, member in onlineMembers(record) do
		notify(member, "Success", `{player.DisplayName} joined {record.Name}`)
	end
end

local function onAction(player: Player, request: Net.CrewActionRequest)
	if not limiter:Allow(player) then
		return
	end
	local crewId = player:GetAttribute("Crew")
	local record = if type(crewId) == "string" then records[crewId] else nil
	if not record then
		return
	end
	local selfKey = key(player)
	local targetKey = tostring(request.Target)
	local op = request.Op

	if op == "Disband" then
		if record.Members[selfKey] ~= "Leader" then
			return notify(player, "Warning", "Only the leader can disband")
		end
		disband(record)
		return
	end

	if op == "Leave" then
		local updated = mutate(record.Id, function(current)
			if current.Members[selfKey] == nil then
				return false
			end
			local wasLeader = current.Members[selfKey] == "Leader"
			current.Members[selfKey] = nil
			if wasLeader then
				-- Hand leadership to the most senior remaining member.
				local best: string? = nil
				for userId, role in current.Members do
					if best == nil or (ROLE_ORDER[role] or 0) > (ROLE_ORDER[current.Members[best]] or 0) then
						best = userId
					end
				end
				if best then
					current.Members[best] = "Leader"
				end
			end
			return true
		end)
		if updated and next(updated.Members) == nil then
			disband(updated)
			return
		end
		setMembership(player, nil)
		sendInfo(player)
		notify(player, "Info", `You left {record.Name}`)
		if updated then
			resync(updated)
		end
		return
	end

	if targetKey == selfKey then
		return
	end
	local myRole = record.Members[selfKey] or ""
	local updated = mutate(record.Id, function(current)
		local targetRole = current.Members[targetKey]
		if targetRole == nil or current.Members[selfKey] ~= myRole then
			return false
		end
		if op == "Kick" then
			if myRole == "Leader" or (myRole == "Officer" and targetRole == "Member") then
				current.Members[targetKey] = nil
				return true
			end
		elseif op == "Promote" and myRole == "Leader" then
			if targetRole == "Member" then
				current.Members[targetKey] = "Officer"
				return true
			elseif targetRole == "Officer" then
				current.Members[targetKey] = "Leader"
				current.Members[selfKey] = "Officer"
				return true
			end
		elseif op == "Demote" and myRole == "Leader" and targetRole == "Officer" then
			current.Members[targetKey] = "Member"
			return true
		end
		return false
	end)
	if not updated then
		return notify(player, "Warning", "You can't do that")
	end
	resync(updated)
end

-- Public API -----------------------------------------------------------------

-- ── Crew levels & vault (Phase 29) ───────────────────────────────────
local pendingXp: { [string]: number } = {}

-- Queues crew XP; flushed to the DataStore in batches (see Start).
function CrewService.AddXp(crewId: string, amount: number)
	if crewId ~= "" and amount > 0 and records[crewId] then
		pendingXp[crewId] = (pendingXp[crewId] or 0) + amount
	end
end

function CrewService.GetLevel(crewId: string): number
	local record = records[crewId]
	return if record then Crews.LevelFor(record.Xp) else 0
end

local function flushXp()
	for crewId, amount in pendingXp do
		pendingXp[crewId] = nil
		local before = CrewService.GetLevel(crewId)
		local updated = mutate(crewId, function(current)
			current.Xp += amount
			return true
		end)
		if updated then
			local after = Crews.LevelFor(updated.Xp)
			for _, member in onlineMembers(updated) do
				if after > before then
					notify(member, "Success", `Crew level {after}! Vault cap now ${Crews.VaultCap(after)}`)
				end
			end
			broadcast(updated)
		end
	end
end

-- Deposit or withdraw clean cash. Withdrawals need Officer+; the HQ prompt is the gate.
function CrewService.Vault(player: Player, deposit: boolean, amount: number)
	local crewId = player:GetAttribute("Crew")
	local record = if type(crewId) == "string" then records[crewId] else nil
	amount = math.floor(amount)
	if not record or amount <= 0 then
		return
	end
	local level = Crews.LevelFor(record.Xp)
	if level < Crews.HqLevel then
		return notify(player, "Warning", `The crew HQ unlocks at crew level {Crews.HqLevel}`)
	end
	local role = record.Members[key(player)]
	if deposit then
		local room = Crews.VaultCap(level) - record.Vault
		amount = math.min(amount, room)
		if amount <= 0 then
			return notify(player, "Warning", "The vault is full — level up the crew")
		end
		if not EconomyService.Spend(player, "Cash", amount, "crew-vault-deposit") then
			return notify(player, "Warning", "Not enough clean cash")
		end
		local updated = mutate(record.Id, function(current)
			current.Vault += amount
			return true
		end)
		if not updated then
			EconomyService.Add(player, "Cash", amount, "crew-vault-refund")
			return notify(player, "Warning", "Vault busy — try again")
		end
		notify(player, "Success", `Deposited ${amount}`)
		broadcast(updated)
	else
		if role ~= "Leader" and role ~= "Officer" then
			return notify(player, "Warning", "Only officers can withdraw")
		end
		local taken = 0
		local updated = mutate(record.Id, function(current)
			taken = math.min(amount, current.Vault)
			if taken <= 0 then
				return false
			end
			current.Vault -= taken
			return true
		end)
		if not updated or taken <= 0 then
			return notify(player, "Warning", "The vault is empty")
		end
		EconomyService.Add(player, "Cash", taken, "crew-vault-withdraw")
		notify(player, "Success", `Withdrew ${taken}`)
		broadcast(updated)
	end
end

function CrewService.GetCrewId(player: Player): string?
	local id = player:GetAttribute("Crew")
	return if type(id) == "string" and id ~= "" then id else nil
end

function CrewService.GetRecord(crewId: string): Record?
	return load(crewId)
end

function CrewService.GetName(crewId: string): string
	local record = load(crewId)
	return if record then `[{record.Tag}] {record.Name}` else "Unknown crew"
end

function CrewService.GetOnlineMembers(crewId: string): { Player }
	local record = records[crewId]
	return if record then onlineMembers(record) else {}
end

function CrewService:Init()
	local ok, a, b = pcall(function()
		return DataStoreService:GetDataStore("Crews_v1"), DataStoreService:GetDataStore("CrewNames_v1")
	end)
	if ok then
		recordStore = a
		nameStore = b
	else
		warn("[CrewService] DataStores unavailable; crews are session-only")
	end
end

function CrewService:Start()
	-- Crew XP: a quarter of every member's rep, written in batches.
	RankService.RepAdded:Connect(function(player: Player, _track, amount: number)
		local crewId = player:GetAttribute("Crew")
		if type(crewId) == "string" then
			CrewService.AddXp(crewId, amount * Crews.XpPerRep)
		end
	end)
	Net.CrewVault.On(function(player, request)
		if limiter:Allow(player) then
			CrewService.Vault(player, request.Deposit, request.Amount)
		end
	end)
	task.spawn(function()
		while true do
			task.wait(Crews.XpFlushSeconds)
			flushXp()
		end
	end)
	game:BindToClose(flushXp)
	PlayerSessionService.ClientReady:Connect(function(session)
		local player = session.Player
		local cleaner = PlayerSessionService.GetCleaner(player)
		cleaner:Add(player.CharacterAdded:Connect(function(character)
			character:WaitForChild("Humanoid", 10)
			applyNametag(player)
		end))
		cleaner:Add(player:GetAttributeChangedSignal("TitleText"):Connect(function()
			applyNametag(player)
		end))
		cleaner:Add(player:GetAttributeChangedSignal("PoliceTitle"):Connect(function()
			applyNametag(player)
		end))
		task.spawn(function()
			local data = DataService.WaitFor(player)
			if not data or player.Parent ~= Players then
				return
			end
			local record = load(data.Crew, true)
			if record and record.Members[key(player)] then
				if record.Names[key(player)] ~= player.DisplayName then
					local name = player.DisplayName
					local userKey = key(player)
					record = mutate(record.Id, function(current)
						current.Names[userKey] = name
						return current.Members[userKey] ~= nil
					end) or record
				end
				setMembership(player, record)
				broadcast(record :: Record)
			else
				if data.Crew ~= "" then
					notify(player, "Warning", "You're no longer in your crew")
				end
				setMembership(player, nil)
				sendInfo(player)
			end
		end)
	end)
	PlayerSessionService.SessionEnding:Connect(function(session)
		local player = session.Player
		invites[player] = nil
		local id = player:GetAttribute("Crew")
		local record = if type(id) == "string" then records[id] else nil
		if record then
			task.defer(broadcast, record)
		end
	end)

	Net.CrewCreate.On(onCreate)
	Net.CrewInviteSend.On(onInvite)
	Net.CrewRespond.On(onRespond)
	Net.CrewAction.On(onAction)

	-- Pick up changes made by other servers.
	task.spawn(function()
		while true do
			task.wait(Crews.RefreshSeconds)
			local seen: { [string]: boolean } = {}
			for _, player in Players:GetPlayers() do
				local id = player:GetAttribute("Crew")
				if type(id) == "string" and not seen[id] then
					seen[id] = true
					local record = load(id, true)
					if record then
						resync(record)
					else
						-- Disbanded elsewhere.
						for _, other in Players:GetPlayers() do
							if other:GetAttribute("Crew") == id then
								setMembership(other, nil)
								sendInfo(other)
							end
						end
					end
				end
			end
		end
	end)
end

return CrewService
