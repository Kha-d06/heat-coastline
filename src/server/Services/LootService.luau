--!strict
--[[
	LootService — the duffel bag, vehicle trunks and the Fence.
	Duffel loot is goods, not money: it is lost on arrest, half-dropped on death, can be
	stashed in a vehicle trunk (TrunkPrompt) and sold at a Fence for DirtyCash. The Fence
	also launders DirtyCash → Cash at Economy.FenceRate (+crew bonus) within the daily cap.
]]

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Economy = require(ReplicatedStorage.Shared.Config.Economy)
local Heists = require(ReplicatedStorage.Shared.Config.Heists)
local Tags = require(ReplicatedStorage.Shared.Config.Tags)
local Signal = require(ReplicatedStorage.Shared.Core.Signal)
local RateLimiter = require(ReplicatedStorage.Shared.Util.RateLimiter)
local CombatService = require(script.Parent.CombatService)
local DataService = require(script.Parent.DataService)
local EconomyService = require(script.Parent.EconomyService)
local StateService = require(script.Parent.StateService)
local TeamService = require(script.Parent.TeamService)
local VehicleService = require(script.Parent.VehicleService)
local Net = require(script.Parent.Parent.Net)

local FENCE_RANGE = 25
local limiter = RateLimiter.new(5, 1)
local sold: Signal.Signal<Player, number> = Signal.new()
-- Extra fence-rate bonuses (e.g. turf ownership): (player, fence) -> bonus fraction.
local rateModifiers: { (player: Player, fence: BasePart) -> number } = {}

local LootService = {}
LootService.Name = "LootService"
LootService.Dependencies = { "CombatService", "DataService", "EconomyService", "StateService", "TeamService", "VehicleService" }
LootService.Sold = sold

local function notify(player: Player, kind: "Info" | "Success" | "Warning" | "Danger", text: string)
	Net.Notify.Fire(player, { Kind = kind, Text = text })
end

function LootService.AddRateModifier(modifier: (player: Player, fence: BasePart) -> number)
	table.insert(rateModifiers, modifier)
end

function LootService.GetDuffel(player: Player): (number, number)
	local state = StateService.GetTransient(player)
	return state.DuffelValue, state.DuffelCapacity
end

local function refreshCapacity(player: Player)
	local data = DataService.Get(player)
	local tier = Heists.DuffelTiers[if data then data.DuffelTier else 1] or Heists.DuffelTiers[1]
	StateService.SetTransient(player, function(state)
		state.DuffelCapacity = tier.Capacity
	end)
end

-- Adds loot up to capacity; returns the amount actually bagged.
function LootService.AddLoot(player: Player, value: number): number
	local current, capacity = LootService.GetDuffel(player)
	local added = math.max(0, math.min(math.floor(value), capacity - current))
	if added > 0 then
		StateService.SetTransient(player, function(state)
			state.DuffelValue += added
		end)
	end
	if added < value then
		notify(player, "Warning", "Duffel full — stash loot in a trunk or fence it")
	end
	return added
end

function LootService.ClearDuffel(player: Player): number
	local value = LootService.GetDuffel(player)
	StateService.SetTransient(player, function(state)
		state.DuffelValue = 0
	end)
	return value
end

local function nearFence(player: Player): BasePart?
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if not root or not root:IsA("BasePart") then
		return nil
	end
	for _, fence in CollectionService:GetTagged(Tags.Fence) do
		if fence:IsA("BasePart") and (fence.Position - root.Position).Magnitude <= FENCE_RANGE then
			return fence
		end
	end
	return nil
end

local function crewBonus(player: Player, fence: BasePart): number
	local crew = player:GetAttribute("Crew")
	if type(crew) ~= "string" or crew == "" then
		return 0
	end
	local count = 0
	for _, other in Players:GetPlayers() do
		local character = other.Character
		local root = character and character:FindFirstChild("HumanoidRootPart")
		if other ~= player and other:GetAttribute("Crew") == crew and root and root:IsA("BasePart") then
			if (root.Position - fence.Position).Magnitude <= FENCE_RANGE * 2 then
				count += 1
			end
		end
	end
	return math.min(count, 3) * Economy.FenceRateCrewBonus
end

local function onFence(player: Player, request: Net.FenceRequest)
	if not limiter:Allow(player) or not TeamService.IsCriminal(player) then
		return
	end
	local fence = nearFence(player)
	if not fence then
		return
	end
	if request.Op == "SellLoot" then
		local value = LootService.ClearDuffel(player)
		if value > 0 then
			EconomyService.Add(player, "DirtyCash", value, "fence-loot")
			sold:Fire(player, value)
			notify(player, "Success", `Sold loot for ${value} dirty`)
		end
	else
		local rate = Economy.FenceRate + crewBonus(player, fence)
		for _, modifier in rateModifiers do
			rate += modifier(player, fence)
		end
		rate = math.min(rate, 0.95)
		local amount = if request.Amount <= 0 then EconomyService.GetBalance(player, "DirtyCash") else request.Amount
		local clean = EconomyService.Launder(player, amount, rate, "fence-launder")
		if clean > 0 then
			notify(player, "Success", `Laundered → ${clean} clean`)
		else
			notify(player, "Warning", "Nothing to launder (or daily cap reached)")
		end
	end
	StateService.MarkDirty(player)
end

local function onTrunk(player: Player, state: VehicleService.VehicleState)
	local capacity = state.Definition.TrunkCapacity
	local carried = LootService.GetDuffel(player)
	if carried > 0 then
		local space = math.max(0, capacity - state.Trunk.Value)
		local moved = math.min(space, carried)
		if moved <= 0 then
			notify(player, "Warning", "Trunk is full")
			return
		end
		state.Trunk.Value += moved
		StateService.SetTransient(player, function(transient)
			transient.DuffelValue -= moved
		end)
		state.Model:SetAttribute("TrunkValue", state.Trunk.Value)
		notify(player, "Info", `Stashed ${moved} in the trunk`)
	elseif state.Trunk.Value > 0 then
		local taken = LootService.AddLoot(player, state.Trunk.Value)
		state.Trunk.Value -= taken
		state.Model:SetAttribute("TrunkValue", state.Trunk.Value)
		notify(player, "Info", `Took ${taken} from the trunk`)
	else
		notify(player, "Info", "Trunk is empty")
	end
end

local function onUpgrade(player: Player, tier: number)
	if not limiter:Allow(player) then
		return
	end
	local data = DataService.Get(player)
	local definition = Heists.DuffelTiers[tier]
	if not data or not definition or tier ~= data.DuffelTier + 1 then
		return
	end
	if not EconomyService.Spend(player, "Cash", definition.Price, `duffel:{tier}`) then
		notify(player, "Warning", "Not enough cash")
		return
	end
	DataService.Update(player, function(profile)
		profile.DuffelTier = tier
	end)
	refreshCapacity(player)
	StateService.MarkDirty(player)
	notify(player, "Success", `Duffel upgraded — holds ${definition.Capacity}`)
end

function LootService:Init() end

function LootService:Start()
	DataService.Loaded:Connect(function(player: Player)
		refreshCapacity(player)
	end)
	for _, player in Players:GetPlayers() do
		if DataService.IsLoaded(player) then
			refreshCapacity(player)
		end
	end
	VehicleService.TrunkTriggered:Connect(onTrunk)
	CombatService.Killed:Connect(function(victim: Player)
		local value = LootService.GetDuffel(victim)
		if value > 0 then
			StateService.SetTransient(victim, function(state)
				state.DuffelValue = math.floor(value / 2)
			end)
		end
	end)
	TeamService.TeamChanged:Connect(function(player: Player)
		LootService.ClearDuffel(player)
	end)
	Net.FenceAction.On(onFence)
	Net.DuffelUpgrade.On(onUpgrade)
end

return LootService
