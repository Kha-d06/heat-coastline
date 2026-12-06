--!strict
--[[
	HeistToolService — Black Market heist tools and camera takedowns.
	• Keycard: consumed by HeistService to skip a Hack stage target.
	• Camera jammer (T / phone): disables SecurityCameras within JammerRadius for
	  JammerSeconds.
	• Shooting a SecurityCamera (Damageable part) disables it for CameraDisabledSeconds.
	Disabled cameras stop counting as witnesses (WantedService checks Disabled).
]]

local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Heists = require(ReplicatedStorage.Shared.Config.Heists)
local Tags = require(ReplicatedStorage.Shared.Config.Tags)
local RateLimiter = require(ReplicatedStorage.Shared.Util.RateLimiter)
local CombatService = require(script.Parent.CombatService)
local DataService = require(script.Parent.DataService)
local EconomyService = require(script.Parent.EconomyService)
local RankService = require(script.Parent.RankService)
local StateService = require(script.Parent.StateService)
local TeamService = require(script.Parent.TeamService)
local Net = require(script.Parent.Parent.Net)

local limiter = RateLimiter.new(4, 1)
local BLACK_MARKET_RANGE = 30

local HeistToolService = {}
HeistToolService.Name = "HeistToolService"
HeistToolService.Dependencies = { "CombatService", "DataService", "EconomyService", "RankService", "StateService", "TeamService" }

local function notify(player: Player, kind: "Info" | "Success" | "Warning" | "Danger", text: string)
	Net.Notify.Fire(player, { Kind = kind, Text = text })
end

function HeistToolService.Count(player: Player, tool: string): number
	local data = DataService.Get(player)
	return if data then data.Tools[tool] or 0 else 0
end

-- Consumes one tool; returns false if none owned.
function HeistToolService.Consume(player: Player, tool: string): boolean
	if HeistToolService.Count(player, tool) <= 0 then
		return false
	end
	DataService.Update(player, function(data)
		local remaining = (data.Tools[tool] or 1) - 1
		data.Tools[tool] = if remaining > 0 then remaining else nil
	end)
	StateService.MarkDirty(player)
	return true
end

function HeistToolService.DisableCamera(camera: BasePart, seconds: number)
	local token = os.clock()
	camera:SetAttribute("Disabled", true)
	camera:SetAttribute("DisabledToken", token)
	camera.Color = Color3.fromRGB(40, 40, 40)
	local sparks = Instance.new("Sparkles")
	sparks.Name = "HC_Sparks"
	sparks.SparkleColor = Color3.fromRGB(255, 200, 80)
	sparks.Parent = camera
	task.delay(seconds, function()
		if camera:GetAttribute("DisabledToken") == token then
			camera:SetAttribute("Disabled", nil)
			camera.Color = Color3.fromRGB(230, 230, 235)
			sparks:Destroy()
		end
	end)
end

local function rootOf(player: Player): BasePart?
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	return if root and root:IsA("BasePart") then root else nil
end

local function onBuy(player: Player, tool: string)
	if not limiter:Allow(player) or not TeamService.IsCriminal(player) then
		return
	end
	local definition = Heists.Tools[tool]
	local root = rootOf(player)
	if not definition or not root then
		return
	end
	local near = false
	for _, market in CollectionService:GetTagged(Tags.BlackMarket) do
		if market:IsA("BasePart") and (market.Position - root.Position).Magnitude <= BLACK_MARKET_RANGE then
			near = true
		end
	end
	if not near then
		return
	end
	if RankService.GetRank(player, "Criminal") < definition.RankRequired then
		notify(player, "Warning", `Requires criminal rank {definition.RankRequired}`)
		return
	end
	if HeistToolService.Count(player, tool) >= definition.Max then
		notify(player, "Info", "You can't carry more of those")
		return
	end
	if not EconomyService.Spend(player, "Cash", definition.Price, `tool:{tool}`) then
		notify(player, "Warning", "Not enough cash")
		return
	end
	DataService.Update(player, function(data)
		data.Tools[tool] = (data.Tools[tool] or 0) + 1
	end)
	StateService.MarkDirty(player)
	notify(player, "Success", `Bought {definition.DisplayName}`)
end

local function onUse(player: Player, tool: string)
	if not limiter:Allow(player) or tool ~= "Jammer" or not TeamService.IsCriminal(player) then
		return
	end
	local root = rootOf(player)
	if not root or not HeistToolService.Consume(player, "Jammer") then
		return
	end
	local count = 0
	for _, camera in CollectionService:GetTagged(Tags.SecurityCamera) do
		if camera:IsA("BasePart") and (camera.Position - root.Position).Magnitude <= Heists.JammerRadius then
			HeistToolService.DisableCamera(camera, Heists.JammerSeconds)
			count += 1
		end
	end
	notify(player, "Success", `Jammer active — {count} cameras blinded`)
end

function HeistToolService:Init() end

function HeistToolService:Start()
	local function prepare(instance: Instance)
		if instance:IsA("BasePart") then
			instance:SetAttribute("Damageable", true)
		end
	end
	for _, camera in CollectionService:GetTagged(Tags.SecurityCamera) do
		prepare(camera)
	end
	CollectionService:GetInstanceAddedSignal(Tags.SecurityCamera):Connect(prepare)
	CombatService.StructureDamaged:Connect(function(instance: Instance)
		if instance:IsA("BasePart") and instance:HasTag(Tags.SecurityCamera) and not instance:GetAttribute("Disabled") then
			HeistToolService.DisableCamera(instance, Heists.CameraDisabledSeconds)
		end
	end)
	Net.ToolBuy.On(onBuy)
	Net.ToolUse.On(onUse)
end

return HeistToolService
