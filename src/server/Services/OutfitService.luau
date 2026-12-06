--!strict
--[[
	OutfitService — greybox outfits (body colours) per PlayerData.Outfit; police wear
	uniform. Changing outfit at a Wardrobe while unseen breaks the outfit profile.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Wanted = require(ReplicatedStorage.Shared.Config.Wanted)
local DataService = require(script.Parent.DataService)
local StateService = require(script.Parent.StateService)
local TeamService = require(script.Parent.TeamService)
local WantedService = require(script.Parent.WantedService)

local OutfitService = {}
OutfitService.Name = "OutfitService"
OutfitService.Dependencies = { "DataService", "StateService", "TeamService", "WantedService" }

local function apply(player: Player)
	local character = player.Character
	if not character then
		return
	end
	local torso: Color3
	local legs: Color3
	if TeamService.IsPolice(player) then
		torso, legs = Wanted.PoliceOutfit.Torso, Wanted.PoliceOutfit.Legs
	else
		local data = DataService.Get(player)
		local outfit = Wanted.Outfits[if data then data.Outfit else 1] or Wanted.Outfits[1]
		torso, legs = outfit.Torso, outfit.Legs
	end
	local colors = character:FindFirstChildOfClass("BodyColors")
	if not colors then
		colors = Instance.new("BodyColors")
		colors.Parent = character
	end
	assert(colors, "BodyColors")
	colors.TorsoColor3 = torso
	colors.LeftArmColor3 = torso
	colors.RightArmColor3 = torso
	colors.LeftLegColor3 = legs
	colors.RightLegColor3 = legs
	for _, item in character:GetChildren() do
		if item:IsA("Shirt") or item:IsA("Pants") or item:IsA("ShirtGraphic") then
			item:Destroy()
		end
	end
end

function OutfitService.Set(player: Player, index: number): boolean
	if index < 1 or index > #Wanted.Outfits or TeamService.IsPolice(player) then
		return false
	end
	DataService.Update(player, function(data)
		data.Outfit = index
	end)
	StateService.MarkDirty(player)
	apply(player)
	WantedService.BreakProfile(player, "Outfit")
	return true
end

function OutfitService.Cycle(player: Player): string?
	local data = DataService.Get(player)
	if not data then
		return nil
	end
	local nextIndex = data.Outfit % #Wanted.Outfits + 1
	if OutfitService.Set(player, nextIndex) then
		return Wanted.Outfits[nextIndex].Name
	end
	return nil
end

function OutfitService:Init() end

function OutfitService:Start()
	TeamService.CharacterSpawned:Connect(function(player: Player, character: Model)
		character:WaitForChild("Humanoid", 10)
		task.wait(0.2)
		apply(player)
	end)
	TeamService.TeamChanged:Connect(function(player: Player)
		apply(player)
	end)
end

return OutfitService
