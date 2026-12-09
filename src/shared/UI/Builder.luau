--!strict
--[[
	UI Builder — the single definition of every screen's instance hierarchy.

	• StudioBootstrap calls Builder.BuildAll(StarterGui) so designers can tweak layouts in Studio.
	• Client controllers look elements up by these names; if a screen is missing from
	  PlayerGui (bootstrap not run yet) the client builds it at runtime as a fallback.

	Naming here is a contract with the controllers — rename both together.
]]

local Theme = require(script.Parent.Parent.Config.Theme)
local ThemeApply = require(script.Parent.ThemeApply)

type Props = { [string]: any }

local Builder = {}

local SPECIAL = {
	Tokens = true,
	Corner = true,
	Stroke = true,
	Padding = true,
	List = true,
	Gradient = true,
	Children = true,
}

-- Generic constructor with design-system shorthands.
local function make(className: string, props: Props): Instance
	local instance = Instance.new(className)
	local target = instance :: any

	if instance:IsA("GuiObject") then
		target.BorderSizePixel = 0
		target.BackgroundTransparency = 1
	end
	if instance:IsA("TextLabel") or instance:IsA("TextButton") or instance:IsA("TextBox") then
		target.FontFace = Theme.Fonts.Body
		target.TextSize = Theme.TextSize.Body
		target.TextColor3 = Theme.Colors["Text.Primary"]
		target.BackgroundTransparency = 1
		target.TextXAlignment = Enum.TextXAlignment.Left
	end
	if instance:IsA("TextButton") then
		target.AutoButtonColor = false
	end

	for key, value in props do
		if not SPECIAL[key] then
			target[key] = value
		end
	end

	local tokens = props.Tokens
	if type(tokens) == "table" then
		for property, token in tokens do
			instance:SetAttribute("Token_" .. property, token)
		end
	end

	if props.Corner then
		local corner = Instance.new("UICorner")
		corner.CornerRadius = Theme.Radius[props.Corner] or Theme.Radius.Medium
		corner.Parent = instance
	end
	if props.Stroke then
		local stroke = Instance.new("UIStroke")
		stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
		stroke.Thickness = 1
		stroke:SetAttribute("Token_Color", if type(props.Stroke) == "string" then props.Stroke else "Stroke.Hairline")
		stroke.Parent = instance
	end
	if props.Padding then
		local padding = Instance.new("UIPadding")
		local amount = UDim.new(0, props.Padding)
		padding.PaddingTop, padding.PaddingBottom = amount, amount
		padding.PaddingLeft, padding.PaddingRight = amount, amount
		padding.Parent = instance
	end
	if props.List then
		local spec = props.List
		local layout = Instance.new("UIListLayout")
		layout.SortOrder = Enum.SortOrder.LayoutOrder
		layout.FillDirection = spec.Direction or Enum.FillDirection.Vertical
		layout.Padding = UDim.new(0, spec.Padding or 6)
		layout.HorizontalAlignment = spec.HAlign or Enum.HorizontalAlignment.Left
		layout.VerticalAlignment = spec.VAlign or Enum.VerticalAlignment.Top
		layout.Parent = instance
	end
	if props.Gradient then
		local gradient = Instance.new("UIGradient")
		gradient.Rotation = 90
		gradient.Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0),
			NumberSequenceKeypoint.new(1, 0.25),
		})
		gradient.Parent = instance
	end
	if props.Children then
		for _, child in props.Children :: { Instance } do
			child.Parent = instance
		end
	end
	return instance
end
Builder.Make = make

local function glass(name: string, props: Props): Instance
	props.Name = name
	props.Tokens = props.Tokens or { BackgroundColor3 = "Surface.Glass" }
	props.Corner = props.Corner or "Medium"
	if props.Stroke == nil then
		props.Stroke = true
	end
	if props.Gradient == nil then
		props.Gradient = true
	end
	return make("Frame", props)
end
Builder.Glass = glass

local function label(name: string, props: Props): Instance
	props.Name = name
	props.Tokens = props.Tokens or { TextColor3 = "Text.Primary" }
	return make("TextLabel", props)
end
Builder.Label = label

local function button(name: string, text: string, props: Props): Instance
	props.Name = name
	props.Text = text
	props.Tokens = props.Tokens or { BackgroundColor3 = "Surface.GlassHi", TextColor3 = "Text.Primary" }
	props.Corner = props.Corner or "Small"
	props.Stroke = if props.Stroke == nil then true else props.Stroke
	props.TextXAlignment = props.TextXAlignment or Enum.TextXAlignment.Center
	local instance = make("TextButton", props)
	instance:SetAttribute("Interactive", true)
	return instance
end
Builder.Button = button

local function bar(name: string, token: string, order: number): Instance
	return make("Frame", {
		Name = name,
		LayoutOrder = order,
		Size = UDim2.new(1, 0, 0, 6),
		Tokens = { BackgroundColor3 = "Surface.GlassHi" },
		Corner = "Pill",
		Children = {
			make("Frame", {
				Name = "Fill",
				Size = UDim2.fromScale(1, 1),
				BackgroundTransparency = 0,
				Tokens = { BackgroundColor3 = token },
				Corner = "Pill",
			}),
		},
	})
end
Builder.Bar = bar

local function screen(name: string, displayOrder: number): ScreenGui
	local gui = Instance.new("ScreenGui")
	gui.Name = name
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.DisplayOrder = displayOrder
	local scale = Instance.new("UIScale")
	scale.Name = "Scale"
	scale.Parent = gui
	return gui
end
Builder.Screen = screen

-- ── HUD ──────────────────────────────────────────────────────────────
function Builder.BuildHud(): ScreenGui
	local gui = screen("HUD", 5)

	local stars = {}
	for index = 1, 6 do
		table.insert(
			stars,
			label("Star" .. index, {
				LayoutOrder = index,
				Text = "★",
				Size = UDim2.fromOffset(22, 22),
				TextSize = 22,
				TextXAlignment = Enum.TextXAlignment.Center,
				TextTransparency = 0.8,
				Tokens = { TextColor3 = "Text.Primary" },
			})
		)
	end
	table.insert(
		stars,
		label("Search", {
			LayoutOrder = 10,
			Text = "",
			Size = UDim2.fromOffset(90, 22),
			Tokens = { TextColor3 = "Status.Warn", FontFace = "Title", TextSize = "Caption" },
		})
	)

	make("Frame", {
		Name = "BottomLeft",
		Parent = gui,
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, 20, 1, -20),
		Size = UDim2.fromOffset(250, 340),
		List = { Padding = 8, VAlign = Enum.VerticalAlignment.Bottom },
		Children = {
			glass("Minimap", {
				LayoutOrder = 1,
				Size = UDim2.fromOffset(240, 240),
				ClipsDescendants = true,
				Corner = "Large",
				Children = {
					make("Frame", { Name = "Canvas", AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5) }),
					label("Arrow", {
						Text = "▲",
						AnchorPoint = Vector2.new(0.5, 0.5),
						Position = UDim2.fromScale(0.5, 0.5),
						Size = UDim2.fromOffset(18, 18),
						TextSize = 18,
						ZIndex = 5,
						TextXAlignment = Enum.TextXAlignment.Center,
						Tokens = { TextColor3 = "Accent.Cyan" },
					}),
					label("RegionLabel", {
						AnchorPoint = Vector2.new(0.5, 1),
						Position = UDim2.new(0.5, 0, 1, -6),
						Size = UDim2.new(1, -16, 0, 18),
						ZIndex = 5,
						TextXAlignment = Enum.TextXAlignment.Center,
						Text = "",
						Tokens = { TextColor3 = "Text.Primary", FontFace = "Title", TextSize = "Caption" },
					}),
				},
			}),
			make("Frame", {
				Name = "Wanted",
				LayoutOrder = 2,
				Size = UDim2.new(1, 0, 0, 22),
				List = { Direction = Enum.FillDirection.Horizontal, Padding = 2 },
				Children = stars,
			}),
			make("Frame", {
				Name = "Vitals",
				LayoutOrder = 3,
				Size = UDim2.fromOffset(240, 30),
				List = { Padding = 4 },
				Children = {
					bar("Health", "Status.Ok", 1),
					bar("Armor", "Status.Police", 2),
					bar("Stamina", "Accent.Sunset", 3),
				},
			}),
		},
	})

	make("Frame", {
		Name = "BottomRight",
		Parent = gui,
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.new(1, -20, 1, -20),
		Size = UDim2.fromOffset(240, 200),
		List = { Padding = 8, VAlign = Enum.VerticalAlignment.Bottom, HAlign = Enum.HorizontalAlignment.Right },
		Children = {
			glass("Vehicle", {
				LayoutOrder = 1,
				Visible = false,
				Size = UDim2.fromOffset(220, 120),
				Padding = 10,
				Children = {
					label("Speed", {
						Text = "0",
						Size = UDim2.new(0.6, 0, 0, 44),
						TextSize = 42,
						Tokens = { TextColor3 = "Text.Primary", FontFace = "Display" },
					}),
					label("Unit", {
						Text = "MPH",
						Position = UDim2.new(0.6, 0, 0, 18),
						Size = UDim2.new(0.4, 0, 0, 20),
						Tokens = { TextColor3 = "Text.Secondary", FontFace = "Title", TextSize = "Caption" },
					}),
					make("Frame", {
						Name = "Bars",
						Position = UDim2.fromOffset(0, 52),
						Size = UDim2.new(1, 0, 0, 30),
						List = { Padding = 4 },
						Children = {
							bar("Fuel", "Accent.Sunset", 1),
							bar("Nitro", "Accent.Cyan", 2),
							bar("Health", "Status.Ok", 3),
						},
					}),
					label("Radio", {
						Text = "",
						Position = UDim2.fromOffset(0, 86),
						Size = UDim2.new(1, 0, 0, 16),
						Tokens = { TextColor3 = "Accent.Pink", TextSize = "Caption" },
					}),
				},
			}),
			glass("Weapon", {
				LayoutOrder = 2,
				Size = UDim2.fromOffset(220, 56),
				Padding = 10,
				Children = {
					label("WeaponName", {
						Text = "Unarmed",
						Size = UDim2.new(1, 0, 0, 18),
						Tokens = { TextColor3 = "Text.Secondary", FontFace = "Title", TextSize = "Caption" },
					}),
					label("Ammo", {
						Text = "",
						Position = UDim2.fromOffset(0, 16),
						Size = UDim2.new(1, 0, 0, 22),
						TextSize = 22,
						Tokens = { TextColor3 = "Text.Primary", FontFace = "Mono" },
					}),
				},
			}),
		},
	})

	glass("Wallet", {
		Parent = gui,
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -20, 0, 20),
		Size = UDim2.fromOffset(200, 96),
		Padding = 10,
		List = { Padding = 2, HAlign = Enum.HorizontalAlignment.Right },
		Children = {
			label("Cash", {
				LayoutOrder = 1,
				Text = "$0",
				Size = UDim2.new(1, 0, 0, 24),
				TextSize = 22,
				TextXAlignment = Enum.TextXAlignment.Right,
				Tokens = { TextColor3 = "Money.Clean", FontFace = "Display" },
			}),
			label("Dirty", {
				LayoutOrder = 2,
				Text = "",
				Size = UDim2.new(1, 0, 0, 18),
				TextXAlignment = Enum.TextXAlignment.Right,
				Tokens = { TextColor3 = "Money.Dirty", FontFace = "Title" },
			}),
			label("Duffel", {
				LayoutOrder = 3,
				Text = "",
				Size = UDim2.new(1, 0, 0, 16),
				TextXAlignment = Enum.TextXAlignment.Right,
				Tokens = { TextColor3 = "Accent.Sunset", TextSize = "Caption" },
			}),
			label("Clock", {
				LayoutOrder = 4,
				Text = "",
				Size = UDim2.new(1, 0, 0, 16),
				TextXAlignment = Enum.TextXAlignment.Right,
				Tokens = { TextColor3 = "Text.Secondary", FontFace = "Mono", TextSize = "Caption" },
			}),
		},
	})

	make("Frame", {
		Name = "Toasts",
		Parent = gui,
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -20, 0, 128),
		Size = UDim2.fromOffset(300, 300),
		List = { Padding = 6, HAlign = Enum.HorizontalAlignment.Right },
	})

	local templates = Instance.new("Folder")
	templates.Name = "Templates"
	templates.Parent = gui
	glass("Toast", {
		Parent = templates,
		Size = UDim2.fromOffset(300, 44),
		Padding = 10,
		Children = {
			make("Frame", {
				Name = "Accent",
				Position = UDim2.fromOffset(-10, -10),
				Size = UDim2.new(0, 3, 1, 20),
				BackgroundTransparency = 0,
				Tokens = { BackgroundColor3 = "Accent.Cyan" },
			}),
			label("Text", {
				Size = UDim2.fromScale(1, 1),
				TextWrapped = true,
				Text = "",
				Tokens = { TextColor3 = "Text.Primary", TextSize = "Body" },
			}),
		},
	})

	label("Banner", {
		Parent = gui,
		Visible = false,
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 90),
		Size = UDim2.fromOffset(700, 48),
		TextXAlignment = Enum.TextXAlignment.Center,
		Text = "",
		Tokens = { TextColor3 = "Text.Primary", FontFace = "Display", TextSize = "Display" },
		Children = {
			label("Subtitle", {
				AnchorPoint = Vector2.new(0.5, 0),
				Position = UDim2.fromScale(0.5, 1),
				Size = UDim2.new(1, 0, 0, 22),
				TextXAlignment = Enum.TextXAlignment.Center,
				Text = "",
				Tokens = { TextColor3 = "Accent.Cyan", FontFace = "Title", TextSize = "Title" },
			}),
		},
	})

	glass("Objective", {
		Parent = gui,
		Visible = false,
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.new(0, 20, 0.42, 0),
		Size = UDim2.fromOffset(280, 92),
		Padding = 12,
		Children = {
			make("Frame", {
				Name = "Accent",
				Position = UDim2.fromOffset(-12, -12),
				Size = UDim2.new(0, 3, 1, 24),
				BackgroundTransparency = 0,
				Tokens = { BackgroundColor3 = "Accent.Pink" },
			}),
			label("Title", {
				Size = UDim2.new(1, 0, 0, 20),
				Text = "",
				Tokens = { TextColor3 = "Accent.Pink", FontFace = "Title", TextSize = "Caption" },
			}),
			label("Body", {
				Position = UDim2.fromOffset(0, 20),
				Size = UDim2.new(1, 0, 0, 40),
				TextWrapped = true,
				TextYAlignment = Enum.TextYAlignment.Top,
				Text = "",
				Tokens = { TextColor3 = "Text.Primary", FontFace = "Body", TextSize = "Body" },
			}),
			label("Timer", {
				AnchorPoint = Vector2.new(1, 0),
				Position = UDim2.fromScale(1, 0),
				Size = UDim2.fromOffset(80, 20),
				TextXAlignment = Enum.TextXAlignment.Right,
				Text = "",
				Tokens = { TextColor3 = "Text.Secondary", FontFace = "Mono", TextSize = "Body" },
			}),
		},
	})

	glass("Race", {
		Parent = gui,
		Visible = false,
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 20),
		Size = UDim2.fromOffset(360, 56),
		Padding = 10,
		List = { Direction = Enum.FillDirection.Horizontal, Padding = 18, HAlign = Enum.HorizontalAlignment.Center },
		Children = {
			label("Position", {
				LayoutOrder = 1,
				Size = UDim2.fromOffset(80, 36),
				Text = "1/1",
				TextSize = 26,
				Tokens = { TextColor3 = "Accent.Cyan", FontFace = "Display" },
			}),
			label("Lap", {
				LayoutOrder = 2,
				Size = UDim2.fromOffset(100, 36),
				Text = "",
				Tokens = { TextColor3 = "Text.Primary", FontFace = "Title" },
			}),
			label("Time", {
				LayoutOrder = 3,
				Size = UDim2.fromOffset(110, 36),
				Text = "0:00.000",
				Tokens = { TextColor3 = "Text.Primary", FontFace = "Mono", TextSize = "Title" },
			}),
		},
	})

	local touchButtons = {}
	for index, name in { "Sprint", "Jump", "Fire", "Reload", "Nitro", "Horn", "Lights", "Phone" } do
		table.insert(
			touchButtons,
			button(name, name, {
				LayoutOrder = index,
				Size = UDim2.fromOffset(64, 64),
				Corner = "Pill",
				Tokens = { BackgroundColor3 = "Surface.Glass", TextColor3 = "Text.Primary", TextSize = "Caption" },
			})
		)
	end
	make("Frame", {
		Name = "Touch",
		Parent = gui,
		Visible = false,
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.new(1, -20, 1, -240),
		Size = UDim2.fromOffset(150, 300),
		Children = {
			make("UIGridLayout", {
				CellSize = UDim2.fromOffset(64, 64),
				CellPadding = UDim2.fromOffset(8, 8),
				SortOrder = Enum.SortOrder.LayoutOrder,
			}),
			table.unpack(touchButtons),
		},
	})

	ThemeApply.ApplyTree(gui)
	return gui
end

-- ── Overlay (fullscreen states, team select, results) ─────────────────
function Builder.BuildOverlay(): ScreenGui
	local gui = screen("Overlay", 20)

	make("Frame", {
		Name = "Fullscreen",
		Parent = gui,
		Visible = false,
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 0.45,
		Tokens = { BackgroundColor3 = "Surface.Solid" },
		Children = {
			label("Title", {
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = UDim2.fromScale(0.5, 0.45),
				Size = UDim2.fromOffset(800, 90),
				TextSize = 84,
				TextXAlignment = Enum.TextXAlignment.Center,
				Text = "",
				Tokens = { TextColor3 = "Status.Danger", FontFace = "Display" },
			}),
			label("Subtitle", {
				AnchorPoint = Vector2.new(0.5, 0),
				Position = UDim2.fromScale(0.5, 0.53),
				Size = UDim2.fromOffset(800, 30),
				TextXAlignment = Enum.TextXAlignment.Center,
				Text = "",
				Tokens = { TextColor3 = "Text.Secondary", FontFace = "Title", TextSize = "Title" },
			}),
		},
	})

	glass("TeamSelect", {
		Parent = gui,
		Visible = false,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(520, 260),
		Padding = 20,
		Corner = "Large",
		Children = {
			label("Title", {
				Size = UDim2.new(1, 0, 0, 40),
				TextXAlignment = Enum.TextXAlignment.Center,
				Text = "Choose your side",
				Tokens = { TextColor3 = "Text.Primary", FontFace = "Display", TextSize = "Title" },
			}),
			button("Criminal", "CRIMINAL", {
				Position = UDim2.fromOffset(0, 70),
				Size = UDim2.new(0.5, -8, 0, 130),
				TextSize = 26,
				Tokens = { BackgroundColor3 = "Surface.GlassHi", TextColor3 = "Accent.Pink", FontFace = "Display" },
				Stroke = "Accent.Pink",
			}),
			button("Police", "POLICE", {
				AnchorPoint = Vector2.new(1, 0),
				Position = UDim2.new(1, 0, 0, 70),
				Size = UDim2.new(0.5, -8, 0, 130),
				TextSize = 26,
				Tokens = { BackgroundColor3 = "Surface.GlassHi", TextColor3 = "Status.Police", FontFace = "Display" },
				Stroke = "Status.Police",
			}),
		},
	})

	glass("Results", {
		Parent = gui,
		Visible = false,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(420, 360),
		Padding = 16,
		Corner = "Large",
		Children = {
			label("Title", {
				Size = UDim2.new(1, 0, 0, 32),
				TextXAlignment = Enum.TextXAlignment.Center,
				Text = "Results",
				Tokens = { TextColor3 = "Text.Primary", FontFace = "Display", TextSize = "Title" },
			}),
			make("ScrollingFrame", {
				Name = "List",
				Position = UDim2.fromOffset(0, 40),
				Size = UDim2.new(1, 0, 1, -90),
				AutomaticCanvasSize = Enum.AutomaticSize.Y,
				CanvasSize = UDim2.new(),
				ScrollBarThickness = 3,
				List = { Padding = 4 },
			}),
			button("Close", "Close", {
				AnchorPoint = Vector2.new(0.5, 1),
				Position = UDim2.fromScale(0.5, 1),
				Size = UDim2.fromOffset(160, 36),
			}),
		},
	})

	ThemeApply.ApplyTree(gui)
	return gui
end


-- ── Menu (shops, dealer, fence, job board, ...) ──────────────────────
function Builder.BuildMenu(): ScreenGui
	local gui = screen("Menu", 15)

	local panel = glass("Panel", {
		Parent = gui,
		Visible = false,
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -24, 0.5, 0),
		Size = UDim2.fromOffset(380, 540),
		Padding = 16,
		Corner = "Large",
	})
	label("Title", {
		Parent = panel,
		Size = UDim2.new(1, -40, 0, 28),
		Text = "",
		Tokens = { TextColor3 = "Text.Primary", FontFace = "Display", TextSize = "Title" },
	})
	label("Subtitle", {
		Parent = panel,
		Position = UDim2.fromOffset(0, 28),
		Size = UDim2.new(1, 0, 0, 18),
		Text = "",
		Tokens = { TextColor3 = "Text.Secondary", FontFace = "Body", TextSize = "Caption" },
	})
	button("Close", "✕", {
		Parent = panel,
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.fromScale(1, 0),
		Size = UDim2.fromOffset(30, 30),
		Corner = "Pill",
	})
	make("Frame", {
		Name = "Input",
		Parent = panel,
		Visible = false,
		Position = UDim2.fromOffset(0, 54),
		Size = UDim2.new(1, 0, 0, 36),
		Children = {
			make("TextBox", {
				Name = "Box",
				Size = UDim2.new(1, -96, 1, 0),
				PlaceholderText = "",
				Text = "",
				ClearTextOnFocus = false,
				BackgroundTransparency = 0,
				Tokens = { BackgroundColor3 = "Surface.GlassHi", TextColor3 = "Text.Primary" },
				Corner = "Small",
				Padding = 8,
			}),
			button("Submit", "OK", {
				AnchorPoint = Vector2.new(1, 0),
				Position = UDim2.fromScale(1, 0),
				Size = UDim2.new(0, 88, 1, 0),
				Tokens = { BackgroundColor3 = "Accent.Pink", TextColor3 = "Text.Primary", FontFace = "Title" },
			}),
		},
	})
	make("ScrollingFrame", {
		Name = "List",
		Parent = panel,
		Position = UDim2.fromOffset(0, 98),
		Size = UDim2.new(1, 0, 1, -98),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		CanvasSize = UDim2.new(),
		ScrollBarThickness = 3,
		List = { Padding = 6 },
	})

	local templates = Instance.new("Folder")
	templates.Name = "Templates"
	templates.Parent = gui
	button("Row", "", {
		Parent = templates,
		Size = UDim2.new(1, -6, 0, 52),
		TextXAlignment = Enum.TextXAlignment.Left,
		Padding = 10,
		Children = {
			label("Label", {
				Size = UDim2.fromScale(0.62, 0.55),
				Text = "",
				TextTruncate = Enum.TextTruncate.AtEnd,
				Tokens = { TextColor3 = "Text.Primary", FontFace = "Title", TextSize = "Body" },
			}),
			label("Caption", {
				Position = UDim2.fromScale(0, 0.55),
				Size = UDim2.fromScale(0.62, 0.45),
				Text = "",
				TextTruncate = Enum.TextTruncate.AtEnd,
				Tokens = { TextColor3 = "Text.Secondary", FontFace = "Body", TextSize = "Caption" },
			}),
			label("Detail", {
				AnchorPoint = Vector2.new(1, 0),
				Position = UDim2.fromScale(1, 0),
				Size = UDim2.fromScale(0.38, 1),
				TextXAlignment = Enum.TextXAlignment.Right,
				Text = "",
				Tokens = { TextColor3 = "Money.Clean", FontFace = "Mono", TextSize = "Body" },
			}),
		},
	})

	ThemeApply.ApplyTree(gui)
	return gui
end

-- Minigame: centred glass panel used by heist hacks / timing locks.
function Builder.BuildMinigame(): ScreenGui
	local gui = screen("Minigame", 20)
	local panel = glass("Panel", {
		Parent = gui,
		Visible = false,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(420, 260),
		Padding = 18,
		Corner = "Large",
	})
	label("Title", {
		Parent = panel,
		Size = UDim2.new(1, 0, 0, 26),
		Text = "",
		Tokens = { TextColor3 = "Text.Primary", FontFace = "Display", TextSize = "Title" },
	})
	label("Prompt", {
		Parent = panel,
		Position = UDim2.fromOffset(0, 30),
		Size = UDim2.new(1, 0, 0, 20),
		Text = "",
		Tokens = { TextColor3 = "Text.Secondary", FontFace = "Body", TextSize = "Caption" },
	})
	label("Display", {
		Parent = panel,
		Position = UDim2.fromOffset(0, 60),
		Size = UDim2.new(1, 0, 0, 60),
		Text = "",
		TextXAlignment = Enum.TextXAlignment.Center,
		Tokens = { TextColor3 = "Accent.Cyan", FontFace = "Mono", TextSize = "Display" },
	})
	make("Frame", {
		Name = "Track",
		Parent = panel,
		Visible = false,
		Position = UDim2.fromOffset(0, 136),
		Size = UDim2.new(1, 0, 0, 18),
		BackgroundTransparency = 0,
		Tokens = { BackgroundColor3 = "Surface.GlassHi" },
		Corner = "Pill",
		Children = {
			make("Frame", {
				Name = "Zone",
				Size = UDim2.fromScale(0.2, 1),
				BackgroundTransparency = 0.2,
				Tokens = { BackgroundColor3 = "Status.Ok" },
				Corner = "Pill",
			}),
			make("Frame", {
				Name = "Needle",
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = UDim2.fromScale(0, 0.5),
				Size = UDim2.new(0, 4, 1, 10),
				BackgroundTransparency = 0,
				Tokens = { BackgroundColor3 = "Accent.Pink" },
			}),
		},
	})
	make("Frame", {
		Name = "Input",
		Parent = panel,
		Visible = false,
		Position = UDim2.fromOffset(0, 136),
		Size = UDim2.new(1, 0, 0, 40),
		Children = {
			make("TextBox", {
				Name = "Box",
				Size = UDim2.new(1, -96, 1, 0),
				PlaceholderText = "Enter code",
				Text = "",
				ClearTextOnFocus = true,
				BackgroundTransparency = 0,
				Tokens = { BackgroundColor3 = "Surface.GlassHi", TextColor3 = "Text.Primary", FontFace = "Mono" },
				Corner = "Small",
				Padding = 8,
			}),
			button("Submit", "ENTER", {
				AnchorPoint = Vector2.new(1, 0),
				Position = UDim2.fromScale(1, 0),
				Size = UDim2.new(0, 88, 1, 0),
				Tokens = { BackgroundColor3 = "Accent.Pink", TextColor3 = "Text.Primary", FontFace = "Title" },
			}),
		},
	})
	label("Timer", {
		Parent = panel,
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.fromScale(0, 1),
		Size = UDim2.new(1, 0, 0, 20),
		Text = "",
		Tokens = { TextColor3 = "Text.Secondary", FontFace = "Mono", TextSize = "Caption" },
	})
	ThemeApply.ApplyTree(gui)
	return gui
end

-- ── Smartphone ───────────────────────────────────────────────────────
-- Apps shown on the home screen (order = layout). PhoneController binds behaviour by name.
Builder.PhoneApps = {
	{ Id = "Map", Glyph = "⌖", Label = "Map/GPS", Token = "Accent.Cyan" },
	{ Id = "Jobs", Glyph = "▣", Label = "Jobs", Token = "Status.Ok" },
	{ Id = "Heists", Glyph = "◆", Label = "Heists", Token = "Accent.Pink" },
	{ Id = "Plans", Glyph = "✎", Label = "Plans", Token = "Accent.Violet" },
	{ Id = "Garage", Glyph = "⛟", Label = "Garage", Token = "Accent.Sunset" },
	{ Id = "Bank", Glyph = "$", Label = "Bank", Token = "Money.Clean" },
	{ Id = "Crew", Glyph = "✦", Label = "Crew", Token = "Accent.Violet" },
	{ Id = "Radio", Glyph = "♪", Label = "Radio", Token = "Accent.Cyan" },
	{ Id = "Races", Glyph = "⚑", Label = "Races", Token = "Status.Warn" },
	{ Id = "Police", Glyph = "✪", Label = "Police", Token = "Status.Police" },
	{ Id = "Business", Glyph = "▤", Label = "Business", Token = "Money.Dirty" },
	{ Id = "Profile", Glyph = "☺", Label = "Profile", Token = "Accent.Pink" },
	{ Id = "News", Glyph = "☰", Label = "News", Token = "Status.Warn" },
	{ Id = "Home", Glyph = "⌂", Label = "Home", Token = "Accent.Sunset" },
	{ Id = "Pass", Glyph = "✚", Label = "Pass", Token = "Money.Clean" },
	{ Id = "Social", Glyph = "☍", Label = "Social", Token = "Accent.Pink" },
	{ Id = "Fines", Glyph = "⚖", Label = "Fines", Token = "Status.Police" },
	{ Id = "Camera", Glyph = "◎", Label = "Camera", Token = "Accent.Cyan" },
	{ Id = "Store", Glyph = "★", Label = "Store", Token = "Accent.Sunset" },
	{ Id = "Settings", Glyph = "⚙", Label = "Settings", Token = "Text.Secondary" },
}

function Builder.BuildPhone(): ScreenGui
	local gui = screen("Phone", 18)
	local device = glass("Device", {
		Parent = gui,
		Visible = false,
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.new(1, -24, 1, -24),
		Size = UDim2.fromOffset(300, 580),
		Corner = "Large",
		Padding = 12,
	})
	make("Frame", {
		Name = "StatusBar",
		Parent = device,
		Size = UDim2.new(1, 0, 0, 20),
		Children = {
			label("Clock", {
				Size = UDim2.fromScale(0.5, 1),
				Text = "09:00",
				Tokens = { TextColor3 = "Text.Primary", FontFace = "Mono", TextSize = "Caption" },
			}),
			label("Signal", {
				AnchorPoint = Vector2.new(1, 0),
				Position = UDim2.fromScale(1, 0),
				Size = UDim2.fromScale(0.5, 1),
				Text = "HEAT ▮▮▮",
				TextXAlignment = Enum.TextXAlignment.Right,
				Tokens = { TextColor3 = "Text.Secondary", FontFace = "Mono", TextSize = "Caption" },
			}),
		},
	})
	local home = make("ScrollingFrame", {
		Name = "Home",
		Parent = device,
		Position = UDim2.fromOffset(0, 32),
		Size = UDim2.new(1, 0, 1, -32),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 3,
		ScrollingDirection = Enum.ScrollingDirection.Y,
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		CanvasSize = UDim2.new(),
	})
	local grid = Instance.new("UIGridLayout")
	grid.CellSize = UDim2.fromOffset(84, 88)
	grid.CellPadding = UDim2.fromOffset(6, 6)
	grid.SortOrder = Enum.SortOrder.LayoutOrder
	grid.HorizontalAlignment = Enum.HorizontalAlignment.Center
	grid.Parent = home
	for index, app in Builder.PhoneApps do
		button(app.Id, "", {
			Parent = home,
			LayoutOrder = index,
			Size = UDim2.fromOffset(84, 88),
			BackgroundTransparency = 1,
			Stroke = false,
			Children = {
				label("Glyph", {
					AnchorPoint = Vector2.new(0.5, 0),
					Position = UDim2.fromScale(0.5, 0),
					Size = UDim2.fromOffset(60, 60),
					Text = app.Glyph,
					TextXAlignment = Enum.TextXAlignment.Center,
					BackgroundTransparency = 0.1,
					Tokens = { BackgroundColor3 = "Surface.GlassHi", TextColor3 = app.Token, FontFace = "Display", TextSize = "Display" },
					Corner = "Large",
				}),
				label("Label", {
					Position = UDim2.fromOffset(0, 64),
					Size = UDim2.new(1, 0, 0, 20),
					Text = app.Label,
					TextXAlignment = Enum.TextXAlignment.Center,
					Tokens = { TextColor3 = "Text.Primary", FontFace = "Body", TextSize = "Caption" },
				}),
			},
		})
	end
	local view = make("Frame", {
		Name = "AppView",
		Parent = device,
		Visible = false,
		Position = UDim2.fromOffset(0, 32),
		Size = UDim2.new(1, 0, 1, -32),
	})
	button("Back", "‹", {
		Parent = view,
		Size = UDim2.fromOffset(30, 30),
		Corner = "Pill",
	})
	label("Title", {
		Parent = view,
		Position = UDim2.fromOffset(40, 0),
		Size = UDim2.new(1, -40, 0, 30),
		Text = "",
		Tokens = { TextColor3 = "Text.Primary", FontFace = "Display", TextSize = "Title" },
	})
	label("Subtitle", {
		Parent = view,
		Position = UDim2.fromOffset(0, 34),
		Size = UDim2.new(1, 0, 0, 34),
		Text = "",
		TextWrapped = true,
		TextYAlignment = Enum.TextYAlignment.Top,
		Tokens = { TextColor3 = "Text.Secondary", FontFace = "Body", TextSize = "Caption" },
	})
	make("Frame", {
		Name = "Input",
		Parent = view,
		Visible = false,
		Position = UDim2.fromOffset(0, 72),
		Size = UDim2.new(1, 0, 0, 34),
		Children = {
			make("TextBox", {
				Name = "Box",
				Size = UDim2.new(1, -80, 1, 0),
				PlaceholderText = "",
				Text = "",
				ClearTextOnFocus = false,
				BackgroundTransparency = 0,
				Tokens = { BackgroundColor3 = "Surface.GlassHi", TextColor3 = "Text.Primary" },
				Corner = "Small",
				Padding = 8,
			}),
			button("Submit", "OK", {
				AnchorPoint = Vector2.new(1, 0),
				Position = UDim2.fromScale(1, 0),
				Size = UDim2.new(0, 72, 1, 0),
				Tokens = { BackgroundColor3 = "Accent.Pink", TextColor3 = "Text.Primary", FontFace = "Title" },
			}),
		},
	})
	make("ScrollingFrame", {
		Name = "List",
		Parent = view,
		Position = UDim2.fromOffset(0, 112),
		Size = UDim2.new(1, 0, 1, -112),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		CanvasSize = UDim2.new(),
		ScrollBarThickness = 3,
		List = { Padding = 6 },
	})
	local templates = Instance.new("Folder")
	templates.Name = "Templates"
	templates.Parent = gui
	button("Row", "", {
		Parent = templates,
		Size = UDim2.new(1, -6, 0, 50),
		TextXAlignment = Enum.TextXAlignment.Left,
		Padding = 8,
		Children = {
			label("Label", {
				Size = UDim2.fromScale(0.64, 0.55),
				Text = "",
				TextTruncate = Enum.TextTruncate.AtEnd,
				Tokens = { TextColor3 = "Text.Primary", FontFace = "Title", TextSize = "Body" },
			}),
			label("Caption", {
				Position = UDim2.fromScale(0, 0.55),
				Size = UDim2.fromScale(0.64, 0.45),
				Text = "",
				TextTruncate = Enum.TextTruncate.AtEnd,
				Tokens = { TextColor3 = "Text.Secondary", FontFace = "Body", TextSize = "Caption" },
			}),
			label("Detail", {
				AnchorPoint = Vector2.new(1, 0),
				Position = UDim2.fromScale(1, 0),
				Size = UDim2.fromScale(0.36, 1),
				TextXAlignment = Enum.TextXAlignment.Right,
				Text = "",
				Tokens = { TextColor3 = "Money.Clean", FontFace = "Mono", TextSize = "Caption" },
			}),
		},
	})
	ThemeApply.ApplyTree(gui)
	return gui
end

-- ── Coach (tutorial + challenge tracker, Phase 17) ───────────────────
function Builder.BuildCoach(): ScreenGui
	local gui = screen("Coach", 8)
	glass("Card", {
		Parent = gui,
		Visible = false,
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -16, 0.45, 0),
		Size = UDim2.fromOffset(300, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		Padding = 12,
		List = { Padding = 6 },
		Children = {
			label("Header", {
				LayoutOrder = 1,
				Size = UDim2.new(1, 0, 0, 16),
				Text = "TUTORIAL",
				TextScaled = true,
				TextXAlignment = Enum.TextXAlignment.Left,
				Tokens = { TextColor3 = "Accent.Cyan" },
			}),
			label("Title", {
				LayoutOrder = 2,
				Size = UDim2.new(1, 0, 0, 24),
				Text = "",
				TextScaled = true,
				TextXAlignment = Enum.TextXAlignment.Left,
			}),
			label("Body", {
				LayoutOrder = 3,
				Size = UDim2.fromScale(1, 0),
				AutomaticSize = Enum.AutomaticSize.Y,
				Text = "",
				TextWrapped = true,
				TextSize = 15,
				TextXAlignment = Enum.TextXAlignment.Left,
				Tokens = { TextColor3 = "Text.Secondary" },
			}),
			bar("Progress", "Accent.Cyan", 4),
			button("Skip", "Skip tutorial", {
				LayoutOrder = 5,
				Size = UDim2.new(1, 0, 0, 28),
				TextSize = 14,
			}),
		},
	})
	glass("Tracker", {
		Parent = gui,
		Visible = false,
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -16, 0.62, 0),
		Size = UDim2.fromOffset(300, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		Padding = 10,
		List = { Padding = 4 },
		Children = {
			label("Header", {
				LayoutOrder = 0,
				Size = UDim2.new(1, 0, 0, 16),
				Text = "CHALLENGES",
				TextScaled = true,
				TextXAlignment = Enum.TextXAlignment.Left,
				Tokens = { TextColor3 = "Accent.Sunset" },
			}),
			label("Lines", {
				LayoutOrder = 1,
				Size = UDim2.fromScale(1, 0),
				AutomaticSize = Enum.AutomaticSize.Y,
				Text = "",
				TextWrapped = true,
				TextSize = 14,
				TextXAlignment = Enum.TextXAlignment.Left,
				Tokens = { TextColor3 = "Text.Secondary" },
			}),
		},
	})
	ThemeApply.ApplyTree(gui)
	return gui
end

-- Builders registered per screen.
Builder.Screens = {
	HUD = Builder.BuildHud,
	Overlay = Builder.BuildOverlay,
	Menu = Builder.BuildMenu,
	Minigame = Builder.BuildMinigame,
	Phone = Builder.BuildPhone,
	Coach = Builder.BuildCoach,
} :: { [string]: () -> ScreenGui }

-- Idempotent: replaces any existing screen with the same name under `parent`.
function Builder.BuildAll(parent: Instance)
	for name, build in Builder.Screens do
		local existing = parent:FindFirstChild(name)
		if existing then
			existing:Destroy()
		end
		build().Parent = parent
	end
end

return Builder
