--!strict
--[[
	Ordered schema migrations. Migrations[n] upgrades a profile from schema n to n+1.
	Reconcile() already fills new keys from the template; migrations handle renames,
	type changes and data fixes.
]]

local Migrations: { [number]: (data: { [string]: any }) -> () } = {}

-- v1 -> v2: monetization. Receipts must be a PurchaseId -> timestamp map; add Entitlements.
Migrations[1] = function(data)
	local receipts: { [string]: number } = {}
	if type(data.Receipts) == "table" then
		for purchaseId, at in data.Receipts :: { [any]: any } do
			if type(purchaseId) == "string" and type(at) == "number" then
				receipts[purchaseId] = at
			end
		end
	end
	data.Receipts = receipts
	if type(data.Entitlements) ~= "table" then
		data.Entitlements = {}
	end
end

-- v2 -> v3: onboarding + progression. Existing players skip the tutorial (they already
-- know the game) and get garage slots for every car they already own.
Migrations[2] = function(data)
	data.Tutorial = { Track = "", Step = 0, Completed = true, Skipped = true }
	local owned = 0
	if type(data.Vehicles) == "table" then
		for _ in data.Vehicles :: { [any]: any } do
			owned += 1
		end
	end
	data.GarageSlots = math.max(4, owned)
end

local function migrate(data: { [string]: any }, targetVersion: number)
	local version = tonumber(data.SchemaVersion) or 1
	while version < targetVersion do
		local step = Migrations[version]
		if step then
			step(data)
		end
		version += 1
	end
	data.SchemaVersion = targetVersion
end

return {
	Migrate = migrate,
}
