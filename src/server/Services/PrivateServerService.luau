--!strict
--[[
	PrivateServerService — owner-controlled settings for private servers (Config/PrivateServer).
	The owner's saved choices (data.PrivateServer) apply while they're present; changes arrive
	via Net.PrivateServerSet (owner only, whitelisted keys/values). Every server publishes
	ReplicatedStorage `PS_<Key>` (defaults on public servers) which Traffic/Pedestrian/Event
	services read; weather and clock locks are re-enforced periodically.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local PrivateServer = require(ReplicatedStorage.Shared.Config.PrivateServer)
local Logger = require(ReplicatedStorage.Shared.Core.Logger)
local DataService = require(script.Parent.DataService)
local WeatherService = require(script.Parent.WeatherService)
local WorldClockService = require(script.Parent.WorldClockService)
local Net = require(script.Parent.Parent.Net)

local log = Logger.new("PrivateServer")

local PrivateServerService = {}
PrivateServerService.Name = "PrivateServerService"
PrivateServerService.Dependencies = { "DataService", "WeatherService", "WorldClockService" }

local SETTINGS: { [string]: PrivateServer.Setting } = {}
for _, setting in PrivateServer.Settings do
	SETTINGS[setting.Key] = setting
end

function PrivateServerService.IsPrivate(): boolean
	return game.PrivateServerId ~= "" and game.PrivateServerOwnerId ~= 0
end

function PrivateServerService.IsOwner(player: Player): boolean
	return PrivateServerService.IsPrivate() and player.UserId == game.PrivateServerOwnerId
end

function PrivateServerService.Get(key: string): number
	local value = ReplicatedStorage:GetAttribute(`PS_{key}`)
	local setting = SETTINGS[key]
	return if type(value) == "number" then value elseif setting then setting.Default else 0
end

local function enforce()
	local weather = PrivateServerService.Get("LockWeather")
	local name = PrivateServer.Weathers[weather]
	if name and WeatherService.Get() ~= name then
		WeatherService.Force(name :: any)
	end
	local hour = PrivateServerService.Get("LockHour")
	if hour >= 0 then
		WorldClockService.SetHour(hour)
	end
end

local function apply(key: string, value: number)
	ReplicatedStorage:SetAttribute(`PS_{key}`, value)
	if key == "LockWeather" or key == "LockHour" then
		enforce()
	end
end

local function onSet(player: Player, entry: Net.SettingEntry)
	if not PrivateServerService.IsOwner(player) then
		return
	end
	local setting = SETTINGS[entry.Key]
	if not setting or not table.find(setting.Options, entry.Value) then
		return
	end
	DataService.Update(player, function(data)
		data.PrivateServer[setting.Key] = entry.Value
	end)
	apply(setting.Key, entry.Value)
	log:Info(`owner set {setting.Key} = {entry.Value}`)
end

function PrivateServerService:Init()
	for _, setting in PrivateServer.Settings do
		ReplicatedStorage:SetAttribute(`PS_{setting.Key}`, setting.Default)
	end
end

function PrivateServerService:Start()
	Net.PrivateServerSet.On(onSet)
	if not PrivateServerService.IsPrivate() then
		return
	end
	DataService.Loaded:Connect(function(player: Player, data)
		if player.UserId ~= game.PrivateServerOwnerId then
			return
		end
		for key, value in data.PrivateServer do
			local setting = SETTINGS[key]
			if setting and table.find(setting.Options, value) then
				apply(key, value)
			end
		end
	end)
	task.spawn(function()
		while true do
			task.wait(PrivateServer.EnforceSeconds)
			enforce()
		end
	end)
end

return PrivateServerService
