--!strict
--[[
	Loader — deterministic Service/Controller lifecycle.

	A lifecycle module is a ModuleScript whose table has:
		Name: string                  -- must equal the ModuleScript's name
		Dependencies: { string }?     -- names that must Init before this one
		Init: (self) -> ()            -- optional. Must NOT yield. Create state, connect to other modules' signals.
		Start: (self) -> ()           -- optional. May yield. Begin external I/O (players, network, loops).

	Order: every Init runs (dependency order, alphabetical tie-break), then every Start
	runs in its own thread. Init failures abort boot (fail fast); Start failures are
	isolated and logged.

	Modules reference each other with plain typed `require`s; the Loader only
	orchestrates *when* lifecycle methods run.
]]

local Logger = require(script.Parent.Logger)

local log = Logger.new("Loader")

local function traceback(err: any): string
	return debug.traceback(tostring(err), 2)
end

export type Lifecycle = {
	Name: string,
	Dependencies: { string }?,
	Init: ((self: any) -> ())?,
	Start: ((self: any) -> ())?,
}

local Loader = {}

local function validate(value: any, source: ModuleScript): Lifecycle
	local path = source:GetFullName()
	if type(value) ~= "table" then
		error(`{path} must return a table`, 0)
	end
	if value.Name ~= source.Name then
		error(`{path} must set Name = "{source.Name}" (got {tostring(value.Name)})`, 0)
	end
	if value.Dependencies ~= nil and type(value.Dependencies) ~= "table" then
		error(`{path}.Dependencies must be an array of names`, 0)
	end
	if value.Init ~= nil and type(value.Init) ~= "function" then
		error(`{path}.Init must be a function`, 0)
	end
	if value.Start ~= nil and type(value.Start) ~= "function" then
		error(`{path}.Start must be a function`, 0)
	end
	return value :: Lifecycle
end

-- Requires every top-level ModuleScript under `container` (nested sub-modules are private).
function Loader.Collect(container: Instance): { Lifecycle }
	local modules: { Lifecycle } = {}
	for _, descendant in container:GetDescendants() do
		if descendant:IsA("ModuleScript") and descendant:FindFirstAncestorWhichIsA("ModuleScript") == nil then
			local ok, result = pcall(require, descendant)
			if not ok then
				error(`Failed to require {descendant:GetFullName()}: {result}`, 0)
			end
			table.insert(modules, validate(result, descendant))
		end
	end
	table.sort(modules, function(a: Lifecycle, b: Lifecycle): boolean
		return a.Name < b.Name
	end)
	return modules
end

local function orderByDependencies(modules: { Lifecycle }, label: string): { Lifecycle }
	local byName: { [string]: Lifecycle } = {}
	for _, module in modules do
		if byName[module.Name] then
			error(`Duplicate {label} "{module.Name}"`, 0)
		end
		byName[module.Name] = module
	end

	local ordered: { Lifecycle } = {}
	local visiting: { [string]: boolean } = {}
	local done: { [string]: boolean } = {}
	local path: { string } = {}

	local function visit(module: Lifecycle)
		if done[module.Name] then
			return
		end
		if visiting[module.Name] then
			error(`{label} dependency cycle: {table.concat(path, " -> ")} -> {module.Name}`, 0)
		end
		visiting[module.Name] = true
		table.insert(path, module.Name)

		for _, dependencyName in module.Dependencies or {} do
			local dependency = byName[dependencyName]
			if not dependency then
				error(`{module.Name} depends on unknown {label} "{dependencyName}"`, 0)
			end
			visit(dependency)
		end

		table.remove(path)
		visiting[module.Name] = nil
		done[module.Name] = true
		table.insert(ordered, module)
	end

	for _, module in modules do
		visit(module)
	end
	return ordered
end

function Loader.Run(modules: { Lifecycle }, label: string)
	local startedAt = os.clock()
	local ordered = orderByDependencies(modules, label)

	for _, module in ordered do
		local init = module.Init
		if init then
			local thread = coroutine.create(init)
			local ok, err = coroutine.resume(thread, module)
			if not ok then
				error(`{module.Name}:Init failed: {err}\n{debug.traceback(thread)}`, 0)
			end
			if coroutine.status(thread) ~= "dead" then
				error(`{module.Name}:Init yielded. Move yielding work to Start.`, 0)
			end
		end
	end

	for _, module in ordered do
		local start = module.Start
		if start then
			task.spawn(function()
				local failure: string? = nil
				xpcall(start, function(err: any)
					failure = traceback(err)
				end, module)
				if failure then
					log:Error(`{module.Name}:Start failed`, failure)
				end
			end)
		end
	end

	log:Info(`{#ordered} {label}(s) booted in {string.format("%.1f", (os.clock() - startedAt) * 1000)} ms`)
end

function Loader.Boot(container: Instance, label: string)
	Loader.Run(Loader.Collect(container), label)
end

return Loader
