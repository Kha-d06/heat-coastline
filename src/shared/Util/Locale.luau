--!strict
--[[
	Locale — translations for code-built strings. Static GUI text is localized
	automatically by Roblox from LocalizationService.Game (src/locale/Game.csv) when its
	Source text matches; dynamic text calls Locale.T(key, fallback, args?).
	On the server (or before the translator loads) T returns the formatted fallback.
]]

local LocalizationService = game:GetService("LocalizationService")
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")

local Locale = {}

local translator: Translator? = nil
local requested = false

local function load()
	if requested or not RunService:IsClient() then
		return
	end
	requested = true
	task.spawn(function()
		local player = Players.LocalPlayer
		local ok, result = pcall(function()
			return LocalizationService:GetTranslatorForPlayerAsync(player)
		end)
		if ok then
			translator = result
		end
	end)
end

local function substitute(text: string, args: { [string]: any }?): string
	if not args then
		return text
	end
	return (string.gsub(text, "{(%w+)}", function(name: string): string
		local value = args[name]
		return if value ~= nil then tostring(value) else `\{{name}\}`
	end))
end

-- Translate `key`; falls back to `fallback` (English) with {name} placeholders filled.
function Locale.T(key: string, fallback: string, args: { [string]: any }?): string
	load()
	local active = translator
	if active then
		local ok, result = pcall(function()
			return active:FormatByKey(key, args or {})
		end)
		if ok and type(result) == "string" and result ~= "" then
			return result
		end
	end
	return substitute(fallback, args)
end

return Locale
