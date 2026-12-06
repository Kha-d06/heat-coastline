--!strict
--[[
	Ordered schema migrations. Migrations[n] upgrades a profile from schema n to n+1.
	Reconcile() already fills new keys from the template; migrations handle renames,
	type changes and data fixes.
]]

local Migrations: { [number]: (data: { [string]: any }) -> () } = {}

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
