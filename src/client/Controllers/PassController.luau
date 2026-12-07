--!strict
--[[
	PassController — the phone "Pass" app: Coastline Pass tiers with free and premium
	rewards (Net.PassUpdate), claimed through Net.PassClaim.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Cosmetics = require(ReplicatedStorage.Shared.Config.Cosmetics)
local Pass = require(ReplicatedStorage.Shared.Config.Pass)
local Format = require(ReplicatedStorage.Shared.Util.Format)
local Locale = require(ReplicatedStorage.Shared.Util.Locale)
local MenuController = require(script.Parent.MenuController)
local PhoneController = require(script.Parent.PhoneController)
local Net = require(script.Parent.Parent.Net)

type Spec = MenuController.Spec
type Item = MenuController.Item

local status: Net.PassStatus? = nil

local PassController = {}
PassController.Name = "PassController"
PassController.Dependencies = { "MenuController", "PhoneController" }

local function describe(reward: Pass.Reward): string
	if reward.Kind == "Cash" then
		return Format.Money(reward.Amount or 0)
	elseif reward.Kind == "Wrap" then
		local wrap = Cosmetics.Wraps[reward.Id or ""]
		return `{if wrap then wrap.DisplayName else reward.Id} wrap`
	end
	return `{reward.Id} badge`
end

local function app(_context: string): Spec?
	local current = status
	if not current then
		return { Title = "Coastline Pass", Subtitle = "Loading…", Items = {} }
	end
	local claimed: { [string]: boolean } = {}
	for _, keyName in current.Claimed do
		claimed[keyName] = true
	end
	local items: { Item } = {}
	for tier, rewards in Pass.Tiers do
		local unlocked = tier <= current.Tier
		for _, premium in { false, true } do
			local reward = if premium then rewards.Premium else rewards.Free
			if reward then
				local keyName = `{tier}{if premium then "P" else "F"}`
				local done = claimed[keyName] == true
				local locked = premium and not current.Premium
				table.insert(items, {
					Id = keyName,
					Label = `Tier {tier}{if premium then " ★" else ""} · {describe(reward)}`,
					Caption = if done
						then "Claimed"
						elseif not unlocked then `{tier * Pass.XpPerTier - math.floor(current.Xp)} XP to go`
						elseif locked then "Premium track (Coastline Pass)"
						else "Ready to claim",
					Detail = if done then "✓" elseif unlocked and not locked then "CLAIM" else "",
					Disabled = done or not unlocked or locked,
					OnPick = function()
						Net.PassClaim.Fire({ Tier = tier, Premium = premium })
					end,
				})
			end
		end
	end
	local remaining = math.max(0, current.EndsAt - os.time())
	return {
		Title = `{Locale.T("Pass.Title", "Coastline Pass")} · Season {current.Season}`,
		Subtitle = `Tier {current.Tier}/{Pass.TierCount} · {math.floor(current.Xp)} XP · ends in {Format.Duration(remaining)}{if current.Premium
			then " · PREMIUM"
			else ""}`,
		Items = items,
	}
end

function PassController:Start()
	PhoneController.Register("Pass", app)
	Net.PassUpdate.On(function(data)
		status = data
		PhoneController.Refresh()
	end)
end

return PassController
