--!strict
--[[
	MonetizationService — game passes, developer products and cosmetic grants.
	• ProcessReceipt is idempotent: each PurchaseId is recorded in PlayerData.Receipts before
	  PurchaseGranted is returned, so a retried receipt never double-grants. Receipts for
	  players whose data isn't loaded return NotProcessedYet (Roblox retries later).
	• Products marked OncePerPlayer are tracked in PlayerData.Entitlements.
	• Game passes are checked on join and after an in-game purchase: VIP (attribute VIP,
	  faster summons, free resprays, badge) and Duffel+ (duffel tier floor).
	• Also the single place that grants wraps/badges (events, Infamy, store).
	Everything sold is cosmetic or convenience; see Config/Products.
]]

local MarketplaceService = game:GetService("MarketplaceService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Cosmetics = require(ReplicatedStorage.Shared.Config.Cosmetics)
local Products = require(ReplicatedStorage.Shared.Config.Products)
local DataService = require(script.Parent.DataService)
local PlayerSessionService = require(script.Parent.PlayerSessionService)
local RankService = require(script.Parent.RankService)
local Net = require(script.Parent.Parent.Net)

local productsById: { [number]: Products.DevProduct } = {}
local passesById: { [number]: Products.GamePass } = {}

local MonetizationService = {}
MonetizationService.Name = "MonetizationService"
MonetizationService.Dependencies = { "DataService", "PlayerSessionService", "RankService" }

local function notify(player: Player, kind: "Info" | "Success" | "Warning" | "Danger", text: string)
	Net.Notify.Fire(player, { Kind = kind, Text = text })
end

-- Grants a wrap; returns true if it was new.
function MonetizationService.GrantWrap(player: Player, wrapId: string): boolean
	local wrap = Cosmetics.Wraps[wrapId]
	local data = DataService.Get(player)
	if not wrap or not data or data.Cosmetics.Wraps[wrapId] then
		return false
	end
	DataService.Update(player, function(mutable)
		mutable.Cosmetics.Wraps[wrapId] = true
	end)
	notify(player, "Success", `Unlocked wrap: {wrap.DisplayName} (apply it at a Mod Shop)`)
	return true
end

function MonetizationService.GrantBadge(player: Player, badge: string)
	DataService.Update(player, function(data)
		data.Cosmetics.Badges[badge] = true
		if data.Cosmetics.Badge == "" then
			data.Cosmetics.Badge = badge
		end
	end)
end

local function applyGrant(player: Player, grant: Products.Grant)
	for _, wrapId in grant.Wraps or {} do
		MonetizationService.GrantWrap(player, wrapId)
	end
	if grant.Badge then
		MonetizationService.GrantBadge(player, grant.Badge)
	end
end

local function ownsPass(player: Player, pass: Products.GamePass): boolean
	if pass.Id == 0 then
		return false
	end
	local ok, owns = pcall(function()
		return MarketplaceService:UserOwnsGamePassAsync(player.UserId, pass.Id)
	end)
	return ok and owns == true
end

local function applyPasses(player: Player)
	if player.Parent ~= Players then
		return
	end
	if ownsPass(player, Products.GamePasses.VIP) then
		player:SetAttribute("VIP", true)
		MonetizationService.GrantBadge(player, Products.VIP.Badge)
	end
	if ownsPass(player, Products.GamePasses.CoastlinePass) then
		player:SetAttribute("PassPremium", true)
	end
	if ownsPass(player, Products.GamePasses.DuffelPlus) then
		player:SetAttribute("DuffelPlus", true)
		DataService.Update(player, function(data)
			data.DuffelTier = math.max(data.DuffelTier, Products.DuffelPlusTier)
		end)
	end
end

local function processReceipt(receipt: any): Enum.ProductPurchaseDecision
	local player = Players:GetPlayerByUserId(receipt.PlayerId)
	local data = if player then DataService.Get(player) else nil
	if not player or not data then
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end
	local purchaseId = tostring(receipt.PurchaseId)
	if data.Receipts[purchaseId] then
		return Enum.ProductPurchaseDecision.PurchaseGranted -- already delivered
	end
	local product = productsById[receipt.ProductId]
	if not product then
		warn(`[Monetization] Unknown product {receipt.ProductId}; leaving receipt unprocessed`)
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end
	local alreadyOwned = product.OncePerPlayer and data.Entitlements[product.Key] == true
	DataService.Update(player, function(mutable)
		mutable.Receipts[purchaseId] = os.time()
		if product.OncePerPlayer then
			mutable.Entitlements[product.Key] = true
		end
		-- Trim the oldest receipts so the profile stays small.
		local ids: { string } = {}
		for id in mutable.Receipts do
			table.insert(ids, id)
		end
		if #ids > Products.ReceiptHistory then
			table.sort(ids, function(a: string, b: string): boolean
				return mutable.Receipts[a] < mutable.Receipts[b]
			end)
			for index = 1, #ids - Products.ReceiptHistory do
				mutable.Receipts[ids[index]] = nil
			end
		end
	end)
	if not alreadyOwned then
		applyGrant(player, product.Grant)
	end
	notify(player, "Success", `Thanks! {product.DisplayName} delivered`)
	return Enum.ProductPurchaseDecision.PurchaseGranted
end

function MonetizationService:Init()
	for _, product in Products.DevProducts do
		if product.Id ~= 0 then
			productsById[product.Id] = product
		end
	end
	for _, pass in Products.GamePasses do
		if pass.Id ~= 0 then
			passesById[pass.Id] = pass
		end
	end
end

function MonetizationService:Start()
	MarketplaceService.ProcessReceipt = processReceipt

	MarketplaceService.PromptGamePassPurchaseFinished:Connect(function(player, passId, purchased)
		if purchased and passesById[passId] then
			applyPasses(player)
			notify(player, "Success", `{passesById[passId].DisplayName} unlocked`)
		end
	end)

	PlayerSessionService.ClientReady:Connect(function(session)
		local player = session.Player
		task.spawn(function()
			if DataService.WaitFor(player) then
				applyPasses(player)
				-- Grandfather Infamy wraps for players who prestiged before wraps existed.
				local infamy = player:GetAttribute("Infamy")
				if type(infamy) == "number" and infamy >= 1 then
					MonetizationService.GrantWrap(player, "Infamous")
				end
			end
		end)
	end)

	RankService.Prestiged:Connect(function(player, infamy)
		if infamy >= 1 then
			MonetizationService.GrantWrap(player, "Infamous")
		end
	end)
end

return MonetizationService
