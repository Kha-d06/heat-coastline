--!strict
--[[
	AdminService — moderation tools for admins (Config/Admin): kick, timed/permanent bans
	(DataStore Admin.BanStore, checked on join), goto/bring, freeze, clear wanted level,
	filtered announcements, forcing a live event, Studio-only cash grants, and player
	reports. Every action is audited (in-memory ring + server log) and pushed to online
	admins with Net.AdminUpdate. Non-admin requests are dropped and logged.
]]

local DataStoreService = game:GetService("DataStoreService")
local GroupService = game:GetService("GroupService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TextService = game:GetService("TextService")

local Admin = require(ReplicatedStorage.Shared.Config.Admin)
local Events = require(ReplicatedStorage.Shared.Config.Events)
local Logger = require(ReplicatedStorage.Shared.Core.Logger)
local RateLimiter = require(ReplicatedStorage.Shared.Util.RateLimiter)
local EconomyService = require(script.Parent.EconomyService)
local PlayerSessionService = require(script.Parent.PlayerSessionService)
local WantedService = require(script.Parent.WantedService)
local Net = require(script.Parent.Parent.Net)

local log = Logger.new("Admin")
local limiter = RateLimiter.new(8, 1)

local admins: { [Player]: boolean } = {}
local audit: { string } = {}
local reports: { Net.ReportEntry } = {}
local lastReport: { [Player]: number } = {}
local banStore: DataStore? = nil

local AdminService = {}
AdminService.Name = "AdminService"
AdminService.Dependencies = { "EconomyService", "PlayerSessionService", "WantedService" }

local function notify(player: Player, kind: "Info" | "Success" | "Warning", text: string)
	Net.Notify.Fire(player, { Kind = kind, Text = text })
end

local function cashGrantsAllowed(): boolean
	return RunService:IsStudio() or Admin.AllowCashGrants
end

local function push()
	for admin in admins do
		Net.AdminUpdate.Fire(admin, { Log = audit, Reports = reports, CashGrants = cashGrantsAllowed() })
	end
end

local function record(text: string)
	local line = string.sub(`{os.date("!%H:%M:%S")} {text}`, 1, 160)
	table.insert(audit, 1, line)
	while #audit > Admin.AuditSize do
		table.remove(audit)
	end
	log:Info(text)
	push()
end

local function checkAdmin(player: Player): boolean
	if Admin.StudioIsAdmin and RunService:IsStudio() then
		return true
	end
	if table.find(Admin.UserIds, player.UserId) then
		return true
	end
	if Admin.CreatorIsAdmin and game.CreatorType == Enum.CreatorType.User and game.CreatorId == player.UserId then
		return true
	end
	if Admin.GroupId ~= 0 then
		local ok, groups = pcall(function()
			return GroupService:GetGroupsAsync(player.UserId)
		end)
		if ok and type(groups) == "table" then
			for _, group in groups :: { any } do
				if group.Id == Admin.GroupId and type(group.Rank) == "number" and group.Rank >= Admin.MinGroupRank then
					return true
				end
			end
		end
	end
	return false
end

function AdminService.IsAdmin(player: Player): boolean
	return admins[player] == true
end

local function filter(from: Player, text: string): string?
	local ok, result = pcall(function()
		local filtered = TextService:FilterStringAsync(text, from.UserId, Enum.TextFilterContext.PublicChat)
		return filtered:GetNonChatStringForBroadcastAsync()
	end)
	return if ok and type(result) == "string" then result else nil
end

local function rootOf(player: Player): BasePart?
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	return if root and root:IsA("BasePart") then root else nil
end

-- ── Bans ─────────────────────────────────────────────────────────────
local function banMessage(entry: any): string
	local reason = if type(entry.Reason) == "string" then entry.Reason else "Rule violation"
	if type(entry.Until) == "number" and entry.Until > 0 then
		return `Banned from HEAT: Coastline ({reason}). Ends {os.date("!%Y-%m-%d %H:%M UTC", entry.Until)}.`
	end
	return `Banned from HEAT: Coastline ({reason}).`
end

local function activeBan(userId: number): any?
	local store = banStore
	if not store then
		return nil
	end
	local ok, entry = pcall(function()
		return store:GetAsync(tostring(userId))
	end)
	if not ok or type(entry) ~= "table" then
		return nil
	end
	if type(entry.Until) == "number" and entry.Until > 0 and entry.Until <= os.time() then
		return nil
	end
	return entry
end

local function setBan(userId: number, entry: any?)
	local store = banStore
	if not store then
		return false
	end
	local ok = pcall(function()
		if entry then
			store:SetAsync(tostring(userId), entry)
		else
			store:RemoveAsync(tostring(userId))
		end
	end)
	return ok
end

-- ── Actions ──────────────────────────────────────────────────────────
local function onAction(admin: Player, request: Net.AdminRequest)
	if not admins[admin] then
		log:Warn(`non-admin {admin.Name} ({admin.UserId}) sent AdminAction {request.Op}`)
		return
	end
	local op = request.Op
	local target = Players:GetPlayerByUserId(request.Target)
	local targetName = if target then `{target.Name} ({target.UserId})` else tostring(request.Target)
	local reason = string.sub(request.Text, 1, 48)

	if op == "Refresh" then
		push()
	elseif op == "Kick" and target then
		if admins[target] then
			return notify(admin, "Warning", "Admins can't kick admins")
		end
		record(`{admin.Name} kicked {targetName}: {reason}`)
		target:Kick(`Removed by a moderator: {reason}`)
	elseif op == "Ban" then
		if target and admins[target] then
			return notify(admin, "Warning", "Admins can't ban admins")
		end
		local seconds = math.max(0, math.floor(request.Number))
		local entry = { Until = if seconds > 0 then os.time() + seconds else 0, Reason = reason, By = admin.UserId }
		if not setBan(request.Target, entry) then
			notify(admin, "Warning", "Ban store unavailable — kicked only")
		end
		record(`{admin.Name} banned {targetName} for {if seconds > 0 then `{seconds // 3600}h` else "ever"}: {reason}`)
		if target then
			target:Kick(banMessage(entry))
		end
	elseif op == "Unban" then
		if setBan(request.Target, nil) then
			record(`{admin.Name} unbanned {targetName}`)
		else
			notify(admin, "Warning", "Ban store unavailable")
		end
	elseif op == "Goto" and target then
		local from, to = rootOf(admin), rootOf(target)
		if from and to and admin.Character then
			admin.Character:PivotTo(to.CFrame * CFrame.new(0, 0, 5))
			record(`{admin.Name} went to {targetName}`)
		end
	elseif op == "Bring" and target then
		local from, to = rootOf(admin), rootOf(target)
		if from and to and target.Character then
			local humanoid = target.Character:FindFirstChildOfClass("Humanoid")
			if humanoid then
				humanoid.Sit = false
			end
			target.Character:PivotTo(from.CFrame * CFrame.new(0, 0, -5))
			record(`{admin.Name} brought {targetName}`)
		end
	elseif (op == "Freeze" or op == "Unfreeze") and target then
		local root = rootOf(target)
		if root then
			root.Anchored = op == "Freeze"
			target:SetAttribute("AdminFrozen", if op == "Freeze" then true else nil)
			notify(target, "Warning", if op == "Freeze" then "A moderator froze you" else "You've been unfrozen")
			record(`{admin.Name} {string.lower(op)}d {targetName}`)
		end
	elseif op == "ClearWanted" and target then
		WantedService.Clear(target)
		record(`{admin.Name} cleared wanted level of {targetName}`)
	elseif op == "Announce" then
		local text = filter(admin, string.sub(request.Text, 1, 120))
		if not text or text == "" then
			return notify(admin, "Warning", "Announcement was filtered")
		end
		for _, player in Players:GetPlayers() do
			notify(player, "Warning", `[ANNOUNCEMENT] {text}`)
		end
		record(`{admin.Name} announced: {text}`)
	elseif op == "ForceEvent" then
		local id = request.Text
		if id ~= "" and not Events.Definitions[id] then
			return
		end
		ReplicatedStorage:SetAttribute("ForceLiveEvent", if id == "" then nil else id)
		record(`{admin.Name} {if id == "" then "cleared the forced event" else `forced event {id}`}`)
	elseif op == "GiveCash" and target then
		if not cashGrantsAllowed() then
			return notify(admin, "Warning", "Cash grants are disabled on live servers")
		end
		local amount = math.clamp(math.floor(request.Number), 1, 1000000)
		EconomyService.Add(target, "Cash", amount, "AdminGrant")
		record(`{admin.Name} granted ${amount} to {targetName}`)
	end
end

local function onReport(reporter: Player, request: Net.ReportRequest)
	local now = os.clock()
	if now - (lastReport[reporter] or -math.huge) < Admin.ReportCooldownSeconds then
		return notify(reporter, "Info", "You can send another report in a minute")
	end
	local target = Players:GetPlayerByUserId(request.Target)
	if not target or target == reporter or not table.find(Admin.Reasons, request.Reason) then
		return
	end
	lastReport[reporter] = now
	table.insert(reports, 1, {
		At = os.time(),
		Reporter = string.sub(reporter.Name, 1, 32),
		Target = string.sub(target.Name, 1, 32),
		TargetId = target.UserId,
		Reason = request.Reason,
	})
	while #reports > Admin.MaxReports do
		table.remove(reports)
	end
	notify(reporter, "Success", "Thanks — moderators have been notified")
	log:Info(`report: {reporter.Name} -> {target.Name} ({request.Reason})`)
	for admin in admins do
		notify(admin, "Warning", `Report: {target.Name} — {request.Reason}`)
	end
	push()
end

function AdminService:Init()
	local ok, store = pcall(function()
		return DataStoreService:GetDataStore(Admin.BanStore)
	end)
	banStore = if ok then store else nil
	PlayerSessionService.SessionStarted:Connect(function(session)
		local player = session.Player
		task.spawn(function()
			local ban = activeBan(player.UserId)
			if ban and player.Parent == Players then
				player:Kick(banMessage(ban))
				return
			end
			if checkAdmin(player) and player.Parent == Players then
				admins[player] = true
				player:SetAttribute("Admin", true)
				push()
			end
		end)
	end)
end

function AdminService:Start()
	Net.AdminAction.On(function(player, request)
		if limiter:Allow(player) then
			task.spawn(onAction, player, request)
		end
	end)
	Net.ReportPlayer.On(function(player, request)
		if limiter:Allow(player) then
			onReport(player, request)
		end
	end)
	PlayerSessionService.SessionEnding:Connect(function(session)
		admins[session.Player] = nil
		lastReport[session.Player] = nil
	end)
end

return AdminService
