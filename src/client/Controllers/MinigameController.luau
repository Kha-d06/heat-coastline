--!strict
--[[
	MinigameController — presents server-issued heist minigames (Minigame screen).
	Hack: a code flashes for a moment; type it back. Timing: stop the needle in the zone
	(Space / click / ButtonA) the required number of times. Answers go back to the server,
	which re-derives the expected answer from the seed and checks solve time.
]]

local ContextActionService = game:GetService("ContextActionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Cleanup = require(ReplicatedStorage.Shared.Core.Cleanup)
local Minigame = require(ReplicatedStorage.Shared.World.Minigame)
local Screens = require(script.Parent.Parent.UI.Screens)
local Net = require(script.Parent.Parent.Net)

local MinigameController = {}
MinigameController.Name = "MinigameController"

local panel: Frame
local session = Cleanup.new()

local function close()
	session:Clean()
	panel.Visible = false
end

local function submit(token: number, answer: string)
	Net.MinigameResult.Fire({ Token = token, Answer = string.sub(answer, 1, 16) })
	close()
end

local function runHack(challenge: Net.MinigameChallenge)
	local code = Minigame.Code(challenge.Seed, challenge.Difficulty)
	local display = Screens.Label(panel, "Display")
	local input = Screens.Frame(panel, "Input")
	local box = Screens.TextBox(input, "Box")
	Screens.Label(panel, "Prompt").Text = "Memorise the access code"
	display.Text = string.gsub(code, ".", "%0 ")
	input.Visible = false
	box.Text = ""
	task.delay(1.6 + challenge.Difficulty * 0.4, function()
		if panel.Visible then
			display.Text = string.rep("• ", #code)
			Screens.Label(panel, "Prompt").Text = "Enter the code"
			input.Visible = true
			box:CaptureFocus()
		end
	end)
	session:Connect(Screens.Button(input, "Submit").Activated, function()
		submit(challenge.Token, box.Text)
	end)
	session:Connect(box.FocusLost, function(enterPressed: boolean)
		if enterPressed then
			submit(challenge.Token, box.Text)
		end
	end)
	session:Add(function()
		input.Visible = false
	end)
end

local function runTiming(challenge: Net.MinigameChallenge)
	local rules = Minigame.Timing(challenge.Difficulty)
	local track = Screens.Frame(panel, "Track")
	local zone = Screens.Frame(track, "Zone")
	local needle = Screens.Frame(track, "Needle")
	local display = Screens.Label(panel, "Display")
	Screens.Label(panel, "Prompt").Text = "Press SPACE / click when the needle is in the green"
	track.Visible = true
	local rng = Random.new()
	local zoneStart = 0
	local function moveZone()
		zoneStart = rng:NextNumber(0.1, 0.9 - rules.ZoneWidth)
		zone.Position = UDim2.fromScale(zoneStart, 0)
		zone.Size = UDim2.fromScale(rules.ZoneWidth, 1)
	end
	moveZone()
	local hits = 0
	local t = 0
	display.Text = `0 / {rules.Hits}`
	session:Connect(RunService.RenderStepped, function(dt)
		t += dt * rules.Speed
		local x = 1 - math.abs((t % 2) - 1) -- ping-pong 0..1
		needle.Position = UDim2.fromScale(x, 0.5)
	end)
	ContextActionService:BindActionAtPriority("HC_MinigamePress", function(_, state)
		if state ~= Enum.UserInputState.Begin then
			return Enum.ContextActionResult.Sink
		end
		local x = needle.Position.X.Scale
		if x >= zoneStart and x <= zoneStart + rules.ZoneWidth then
			hits += 1
			display.Text = `{hits} / {rules.Hits}`
			moveZone()
			if hits >= rules.Hits then
				submit(challenge.Token, tostring(hits))
			end
		else
			submit(challenge.Token, tostring(hits)) -- miss = fail
		end
		return Enum.ContextActionResult.Sink
	end, false, Enum.ContextActionPriority.High.Value + 10, Enum.KeyCode.Space, Enum.UserInputType.MouseButton1, Enum.KeyCode.ButtonA)
	session:Add(function()
		ContextActionService:UnbindAction("HC_MinigamePress")
		track.Visible = false
	end)
end

function MinigameController:Init()
	panel = Screens.Frame(Screens.Get("Minigame"), "Panel")
end

function MinigameController:Start()
	Net.MinigameStart.On(function(challenge)
		close()
		panel.Visible = true
		Screens.Label(panel, "Title").Text = string.upper(challenge.Title)
		local deadline = os.clock() + challenge.TimeLimit
		local timer = Screens.Label(panel, "Timer")
		session:Connect(RunService.Heartbeat, function()
			local left = deadline - os.clock()
			timer.Text = string.format("%.1fs", math.max(0, left))
			if left <= 0 then
				submit(challenge.Token, "")
			end
		end)
		if challenge.Kind == "Hack" then
			runHack(challenge)
		else
			runTiming(challenge)
		end
	end)
end

return MinigameController
