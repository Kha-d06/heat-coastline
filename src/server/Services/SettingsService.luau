--!strict
--[[
	SettingsService — persists per-player client settings (volumes, reduced motion…) in
	PlayerData.Settings. Only whitelisted keys with clamped values are accepted.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Audio = require(ReplicatedStorage.Shared.Config.Audio)
local RateLimiter = require(ReplicatedStorage.Shared.Util.RateLimiter)
local DataService = require(script.Parent.DataService)
local PlayerSessionService = require(script.Parent.PlayerSessionService)
local Net = require(script.Parent.Parent.Net)

-- key -> { min, max, default }
local ALLOWED: { [string]: { Min: number, Max: number, Default: number } } = {
	ReducedMotion = { Min = 0, Max = 1, Default = 0 },
	TutorialHints = { Min = 0, Max = 1, Default = 1 },
	CameraShake = { Min = 0, Max = 1, Default = 1 },
}
for key, value in Audio.DefaultVolumes do
	ALLOWED[key] = { Min = 0, Max = 1, Default = value }
end

local limiter = RateLimiter.new(10, 4)

local SettingsService = {}
SettingsService.Name = "SettingsService"
SettingsService.Dependencies = { "DataService", "PlayerSessionService" }

function SettingsService.Get(player: Player, key: string): number
	local rule = ALLOWED[key]
	local data = DataService.Get(player)
	local value = if data then data.Settings[key] else nil
	return if type(value) == "number" then value elseif rule then rule.Default else 0
end

local function sync(player: Player)
	local entries: { Net.SettingEntry } = {}
	for key in ALLOWED do
		table.insert(entries, { Key = key, Value = SettingsService.Get(player, key) })
	end
	Net.SettingsSync.Fire(player, entries)
end

function SettingsService:Init() end

function SettingsService:Start()
	Net.SettingSet.On(function(player, entry)
		if not limiter:Allow(player) then
			return
		end
		local rule = ALLOWED[entry.Key]
		if not rule or entry.Value ~= entry.Value then
			return
		end
		local value = math.clamp(entry.Value, rule.Min, rule.Max)
		DataService.Update(player, function(data)
			data.Settings[entry.Key] = value
		end)
	end)
	PlayerSessionService.ClientReady:Connect(function(session)
		task.spawn(function()
			if DataService.WaitFor(session.Player) then
				sync(session.Player)
			end
		end)
	end)
end

return SettingsService
