--!strict
--[[
	Screens — resolves a ScreenGui by name in PlayerGui.
	If StarterGui holds the Studio-authored template (StudioBootstrap ran), wait for the
	engine to clone it; otherwise build it at runtime from the shared Builder.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local StarterGui = game:GetService("StarterGui")

local Builder = require(ReplicatedStorage.Shared.UI.Builder)

local Screens = {}

local cache: { [string]: ScreenGui } = {}

function Screens.Get(name: string): ScreenGui
	local cached = cache[name]
	if cached and cached.Parent then
		return cached
	end
	local playerGui = Players.LocalPlayer:WaitForChild("PlayerGui")
	local gui: Instance?
	if StarterGui:FindFirstChild(name) then
		gui = playerGui:WaitForChild(name)
	else
		gui = playerGui:FindFirstChild(name)
		if not gui then
			local build = Builder.Screens[name]
			if not build then
				error(`No builder for screen "{name}"`)
			end
			local built = build()
			built.Parent = playerGui
			gui = built
		end
	end
	assert(gui and gui:IsA("ScreenGui"), `{name} is not a ScreenGui`)
	cache[name] = gui
	return gui
end

-- Typed descendant lookup by slash path: Screens.Find(hud, "BottomLeft/Minimap/Canvas").
function Screens.Find(root: Instance, path: string): Instance
	local current = root
	for segment in string.gmatch(path, "[^/]+") do
		local child = current:FindFirstChild(segment)
		if not child then
			error(`UI element missing: {root.Name}/{path} (at "{segment}")`)
		end
		current = child
	end
	return current
end

function Screens.Label(root: Instance, path: string): TextLabel
	local found = Screens.Find(root, path)
	assert(found:IsA("TextLabel"), `{path} is not a TextLabel`)
	return found
end

function Screens.Button(root: Instance, path: string): TextButton
	local found = Screens.Find(root, path)
	assert(found:IsA("TextButton"), `{path} is not a TextButton`)
	return found
end

function Screens.Frame(root: Instance, path: string): Frame
	local found = Screens.Find(root, path)
	assert(found:IsA("Frame"), `{path} is not a Frame`)
	return found
end

function Screens.TextBox(root: Instance, path: string): TextBox
	local found = Screens.Find(root, path)
	assert(found:IsA("TextBox"), `{path} is not a TextBox`)
	return found
end

function Screens.Scrolling(root: Instance, path: string): ScrollingFrame
	local found = Screens.Find(root, path)
	assert(found:IsA("ScrollingFrame"), `{path} is not a ScrollingFrame`)
	return found
end

-- Sets a bar's Fill width (0..1).
function Screens.SetBar(bar: Instance, fraction: number)
	local fill = bar:FindFirstChild("Fill")
	if fill and fill:IsA("GuiObject") then
		fill.Size = UDim2.fromScale(math.clamp(fraction, 0, 1), 1)
	end
end

return Screens
