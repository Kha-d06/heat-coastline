--!strict
--[[
	Logger — scoped, levelled logging.
	Debug output is Studio-only. Warn/Error are forwarded to registered sinks
	(AnalyticsService / error reporting hook in later phases).

		local log = Logger.new("VehicleService")
		log:Info("spawned", vehicleId)
]]

local RunService = game:GetService("RunService")

export type Level = "Debug" | "Info" | "Warn" | "Error"
export type Sink = (level: Level, scope: string, message: string) -> ()

export type Logger = {
	Scope: string,
	Debug: (self: Logger, ...any) -> (),
	Info: (self: Logger, ...any) -> (),
	Warn: (self: Logger, ...any) -> (),
	Error: (self: Logger, ...any) -> (),
}

local LEVEL_RANK: { [Level]: number } = { Debug = 1, Info = 2, Warn = 3, Error = 4 }

local minimumRank = if RunService:IsStudio() then LEVEL_RANK.Debug else LEVEL_RANK.Info
local sinks: { Sink } = {}

local function format(...: any): string
	local count = select("#", ...)
	local parts = table.create(count)
	for index = 1, count do
		parts[index] = tostring((select(index, ...)))
	end
	return table.concat(parts, " ")
end

local function emit(level: Level, scope: string, ...: any)
	if LEVEL_RANK[level] < minimumRank then
		return
	end

	local message = format(...)
	if level == "Warn" or level == "Error" then
		warn(`[{level:upper()}][{scope}] {message}`)
		for _, sink in sinks do
			task.spawn(sink, level, scope, message)
		end
	else
		print(`[{scope}] {message}`)
	end
end

local Logger = {}

function Logger.new(scope: string): Logger
	return {
		Scope = scope,
		Debug = function(_self: Logger, ...: any)
			emit("Debug", scope, ...)
		end,
		Info = function(_self: Logger, ...: any)
			emit("Info", scope, ...)
		end,
		Warn = function(_self: Logger, ...: any)
			emit("Warn", scope, ...)
		end,
		Error = function(_self: Logger, ...: any)
			emit("Error", scope, ...)
		end,
	}
end

function Logger.SetMinimumLevel(level: Level)
	minimumRank = LEVEL_RANK[level]
end

-- Registers a sink for Warn/Error messages. Returns an unregister function.
function Logger.AddSink(sink: Sink): () -> ()
	table.insert(sinks, sink)
	return function()
		local index = table.find(sinks, sink)
		if index then
			table.remove(sinks, index)
		end
	end
end

return Logger
