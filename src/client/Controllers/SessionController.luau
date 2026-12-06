--!strict
--[[
	SessionController — client half of the session handshake.
	Reports the primary input platform (drives UI glyphs/layout and analytics) and
	Server notices are rendered by HudController (Blink events have a single listener).
]]

local UserInputService = game:GetService("UserInputService")

local Net = require(script.Parent.Parent.Net)

type Platform = "Keyboard" | "Gamepad" | "Touch"

local SessionController = {}
SessionController.Name = "SessionController"

local function detectPlatform(): Platform
	if UserInputService.KeyboardEnabled then
		return "Keyboard"
	elseif UserInputService.GamepadEnabled then
		return "Gamepad"
	elseif UserInputService.TouchEnabled then
		return "Touch"
	end
	return "Keyboard"
end

function SessionController:Start()
	Net.ClientReady.Fire({ Platform = detectPlatform() })
end

return SessionController
