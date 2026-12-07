--!strict
--[[
	NewsController — the breaking-news ticker (Net.NewsFlash) at the top of the screen and
	the phone "News" app: recent headlines plus live district crime heat
	(ReplicatedStorage DistrictHeat_<District>, published by WorldReactionService).
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Reactions = require(ReplicatedStorage.Shared.Config.Reactions)
local Regions = require(ReplicatedStorage.Shared.Config.World.Regions)
local Locale = require(ReplicatedStorage.Shared.Util.Locale)
local MenuController = require(script.Parent.MenuController)
local PhoneController = require(script.Parent.PhoneController)
local Net = require(script.Parent.Parent.Net)

type Spec = MenuController.Spec
type Item = MenuController.Item

local TICKER_SECONDS = 8

local headlines: { Net.NewsItem } = {}
local ticker: TextLabel? = nil
local tickerToken = 0

local NewsController = {}
NewsController.Name = "NewsController"
NewsController.Dependencies = { "MenuController", "PhoneController" }

local function buildTicker(): TextLabel
	local gui = Instance.new("ScreenGui")
	gui.Name = "HC_NewsTicker"
	gui.ResetOnSpawn = false
	gui.DisplayOrder = 9
	local label = Instance.new("TextLabel")
	label.Name = "Ticker"
	label.AnchorPoint = Vector2.new(0.5, 0)
	label.Position = UDim2.new(0.5, 0, 0, 6)
	label.Size = UDim2.fromOffset(560, 26)
	label.BackgroundColor3 = Color3.fromRGB(14, 12, 24)
	label.BackgroundTransparency = 0.25
	label.TextColor3 = Color3.fromRGB(255, 214, 120)
	label.Font = Enum.Font.GothamBold
	label.TextSize = 14
	label.TextTruncate = Enum.TextTruncate.AtEnd
	label.Visible = false
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 8)
	corner.Parent = label
	label.Parent = gui
	gui.Parent = Players.LocalPlayer:WaitForChild("PlayerGui")
	return label
end

local function flash(item: Net.NewsItem)
	local label = ticker
	if not label then
		return
	end
	tickerToken += 1
	local token = tickerToken
	label.Text = `{Locale.T("News.Breaking", "BREAKING")} · {item.Text}`
	label.TextTransparency = 1
	label.Visible = true
	TweenService:Create(label, TweenInfo.new(0.3), { TextTransparency = 0 }):Play()
	task.delay(TICKER_SECONDS, function()
		if token == tickerToken then
			label.Visible = false
		end
	end)
end

local function ago(at: number): string
	local seconds = math.max(0, workspace:GetServerTimeNow() - at)
	if seconds < 60 then
		return "just now"
	elseif seconds < 3600 then
		return `{math.floor(seconds / 60)}m ago`
	end
	return `{math.floor(seconds / 3600)}h ago`
end

local function heatLabel(level: number): string
	if level >= Reactions.CrackdownThreshold then
		return "CRACKDOWN"
	elseif level >= Reactions.HotThreshold then
		return "HOT"
	elseif level >= Reactions.PatrolPay.MinHeat then
		return "Tense"
	end
	return "Calm"
end

local function newsApp(context: string): Spec?
	local items: { Item } = {}
	if context == "Heat" then
		for _, region in Regions do
			for _, district in region.Districts do
				local level = ReplicatedStorage:GetAttribute(`DistrictHeat_{district.Id}`)
				local value = if typeof(level) == "number" then level else 0
				table.insert(items, {
					Id = district.Id,
					Label = district.DisplayName,
					Caption = region.DisplayName,
					Detail = `{heatLabel(value)} · {value}`,
				})
			end
		end
		table.sort(items, function(a: Item, b: Item): boolean
			return a.Label < b.Label
		end)
		return {
			Title = "District heat",
			Subtitle = "Hot districts: sharper witnesses, police patrol pay. Crackdowns halt protection money.",
			Items = items,
		}
	end
	table.insert(items, {
		Id = "Heat",
		Label = "District crime heat",
		Caption = "Where the city is on edge",
		Detail = "›",
		OnPick = function()
			PhoneController.Navigate("News", "Heat")
		end,
	})
	for index = #headlines, 1, -1 do
		local item = headlines[index]
		table.insert(items, { Id = `News{index}`, Label = item.Text, Caption = ago(item.At), Disabled = true })
	end
	return { Title = Locale.T("News.Title", "Coastline News"), Subtitle = "Live from Port Solara", Items = items }
end

function NewsController:Start()
	ticker = buildTicker()
	PhoneController.Register("News", newsApp)
	Net.NewsFlash.On(function(item)
		table.insert(headlines, item)
		while #headlines > Reactions.News.Backlog do
			table.remove(headlines, 1)
		end
		if workspace:GetServerTimeNow() - item.At < 30 then
			flash(item)
		end
		PhoneController.Refresh()
	end)
end

return NewsController
