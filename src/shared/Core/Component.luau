--!strict
--[[
	Component — CollectionService tag binder, StreamingEnabled-safe.

	Studio-placed instances carry a tag (+ attributes); code binds behaviour to them.
	A component is constructed when a tagged instance exists inside an allowed
	ancestor (default: Workspace) and is torn down — via its Cleaner — when it is
	untagged, destroyed, reparented out of scope, or streamed out on the client.
	Templates sitting in ReplicatedStorage/ServerStorage are never bound.

	Component module (in a Components folder):

		return Component.Define({
			Tag = Tags.FuelPump,
			Predicate = function(instance) return instance:IsA("Model") end,
			Construct = function(instance, cleaner)
				local prompt = cleaner:Add(Instance.new("ProximityPrompt"))
				...
				return state -- any value; retrievable with binder:Get(instance)
			end,
		})

	Construct may yield; if the instance goes away meanwhile, its Cleaner is
	destroyed as soon as Construct returns.
]]

local CollectionService = game:GetService("CollectionService")

local Cleanup = require(script.Parent.Cleanup)
local Logger = require(script.Parent.Logger)
local Signal = require(script.Parent.Signal)

local log = Logger.new("Component")

local function traceback(err: any): string
	return debug.traceback(tostring(err), 2)
end

export type Definition<T> = {
	Tag: string,
	Ancestors: { Instance }?,
	Predicate: ((instance: Instance) -> boolean)?,
	Construct: (instance: Instance, cleaner: Cleanup.Cleaner) -> T,
}

export type Binder<T> = {
	Tag: string,
	Added: Signal.Signal<Instance, T>,
	Removed: Signal.Signal<Instance>,
	Get: (self: Binder<T>, instance: Instance) -> T?,
	GetAll: (self: Binder<T>) -> { [Instance]: T },
	Destroy: (self: Binder<T>) -> (),
}

type Entry<T> = {
	Cleaner: Cleanup.Cleaner,
	State: T?,
	Ready: boolean,
}

local Component = {}

-- Identity helper that gives component modules full type inference.
function Component.Define<T>(definition: Definition<T>): Definition<T>
	return definition
end

function Component.Bind<T>(definition: Definition<T>): Binder<T>
	local tag = definition.Tag
	local ancestors: { Instance } = definition.Ancestors or { workspace }
	local predicate = definition.Predicate

	local entries: { [Instance]: Entry<T> } = {}
	local watchers: { [Instance]: RBXScriptConnection } = {}
	local root = Cleanup.new()
	local added: Signal.Signal<Instance, T> = Signal.new()
	local removed: Signal.Signal<Instance> = Signal.new()

	local function isInScope(instance: Instance): boolean
		for _, ancestor in ancestors do
			if instance:IsDescendantOf(ancestor) then
				return true
			end
		end
		return false
	end

	local function unbind(instance: Instance)
		local entry = entries[instance]
		if not entry then
			return
		end
		entries[instance] = nil
		entry.Cleaner:Destroy()
		if entry.Ready then
			removed:Fire(instance)
		end
	end

	local function bind(instance: Instance)
		if entries[instance] or not isInScope(instance) then
			return
		end
		if predicate and not predicate(instance) then
			return
		end

		local entry: Entry<T> = { Cleaner = Cleanup.new(), State = nil, Ready = false }
		entries[instance] = entry

		task.spawn(function()
			local ok, result = xpcall(definition.Construct, traceback, instance, entry.Cleaner)

			if entries[instance] ~= entry then
				-- Unbound while constructing (streamed out, untagged, destroyed).
				entry.Cleaner:Destroy()
				return
			end
			if not ok then
				entries[instance] = nil
				entry.Cleaner:Destroy()
				log:Error(`[{tag}] Construct failed for {instance:GetFullName()}`, result)
				return
			end

			local state = (result :: any) :: T
			entry.State = state
			entry.Ready = true
			added:Fire(instance, state)
		end)
	end

	local function onTagged(instance: Instance)
		if not watchers[instance] then
			watchers[instance] = instance.AncestryChanged:Connect(function()
				if isInScope(instance) then
					bind(instance)
				else
					unbind(instance)
				end
			end)
		end
		bind(instance)
	end

	local function onUntagged(instance: Instance)
		local watcher = watchers[instance]
		if watcher then
			watcher:Disconnect()
			watchers[instance] = nil
		end
		unbind(instance)
	end

	root:Connect(CollectionService:GetInstanceAddedSignal(tag), onTagged)
	root:Connect(CollectionService:GetInstanceRemovedSignal(tag), onUntagged)
	for _, instance in CollectionService:GetTagged(tag) do
		onTagged(instance)
	end

	local binder: Binder<T> = {
		Tag = tag,
		Added = added,
		Removed = removed,

		Get = function(_self: Binder<T>, instance: Instance): T?
			local entry = entries[instance]
			return if entry and entry.Ready then entry.State else nil
		end,

		GetAll = function(_self: Binder<T>): { [Instance]: T }
			local result: { [Instance]: T } = {}
			for instance, entry in entries do
				local state = entry.State
				if entry.Ready and state ~= nil then
					result[instance] = state
				end
			end
			return result
		end,

		Destroy = function(_self: Binder<T>)
			root:Destroy()
			for _, watcher in watchers do
				watcher:Disconnect()
			end
			table.clear(watchers)
			for instance in table.clone(entries) do
				unbind(instance)
			end
			added:Destroy()
			removed:Destroy()
		end,
	}
	return binder
end

local function isDefinition(value: any): boolean
	return type(value) == "table" and type(value.Tag) == "string" and type(value.Construct) == "function"
end

-- Binds every component module (top-level ModuleScripts) under `container`.
-- A module returns one Component.Define(...) or a table of them (a bundle).
function Component.BindAll(container: Instance): { Binder<any> }
	local binders: { Binder<any> } = {}
	local seenTags: { [string]: string } = {}

	local function bindOne(definition: any, path: string)
		local previous = seenTags[definition.Tag]
		if previous then
			error(`Tag "{definition.Tag}" is bound by both {previous} and {path}`, 0)
		end
		seenTags[definition.Tag] = path
		table.insert(binders, Component.Bind(definition :: Definition<any>))
	end

	for _, descendant in container:GetDescendants() do
		if descendant:IsA("ModuleScript") and descendant:FindFirstAncestorWhichIsA("ModuleScript") == nil then
			local path = descendant:GetFullName()
			local ok, result = pcall(require, descendant)
			if not ok then
				error(`Failed to require component {path}: {result}`, 0)
			end
			if isDefinition(result) then
				bindOne(result, path)
			elseif type(result) == "table" then
				local count = 0
				for _, value in result do
					if isDefinition(value) then
						bindOne(value, path)
						count += 1
					end
				end
				if count == 0 then
					error(`{path} must return Component.Define(...) or a table of them`, 0)
				end
			else
				error(`{path} must return Component.Define(...) or a table of them`, 0)
			end
		end
	end

	return binders
end

return Component
