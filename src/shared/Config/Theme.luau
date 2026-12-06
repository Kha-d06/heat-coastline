--!strict
-- UI design tokens: dark glassmorphism + Solara neon accents.
-- UI instances reference tokens by attribute (Token_<Property> = "<Token>") so the
-- ThemeController can re-skin everything at runtime.

local rgb = Color3.fromRGB

local Colors: { [string]: Color3 } = {
	["Surface.Glass"] = rgb(14, 14, 24),
	["Surface.GlassHi"] = rgb(30, 30, 46),
	["Surface.Solid"] = rgb(10, 10, 16),
	["Stroke.Hairline"] = rgb(255, 255, 255),
	["Text.Primary"] = rgb(244, 244, 250),
	["Text.Secondary"] = rgb(166, 168, 190),
	["Text.Muted"] = rgb(110, 112, 135),
	["Accent.Pink"] = rgb(255, 61, 165),
	["Accent.Cyan"] = rgb(0, 229, 255),
	["Accent.Sunset"] = rgb(255, 140, 66),
	["Accent.Violet"] = rgb(150, 92, 255),
	["Status.Danger"] = rgb(255, 72, 88),
	["Status.Warn"] = rgb(255, 196, 64),
	["Status.Ok"] = rgb(64, 230, 140),
	["Status.Police"] = rgb(60, 140, 255),
	["Money.Clean"] = rgb(108, 240, 150),
	["Money.Dirty"] = rgb(255, 176, 72),
}

local Transparency: { [string]: number } = {
	["Surface.Glass"] = 0.28,
	["Surface.GlassHi"] = 0.18,
	["Surface.Solid"] = 0,
	["Stroke.Hairline"] = 0.82,
}

local Fonts: { [string]: Font } = {
	Display = Font.new("rbxasset://fonts/families/GothamSSm.json", Enum.FontWeight.Bold),
	Title = Font.new("rbxasset://fonts/families/GothamSSm.json", Enum.FontWeight.SemiBold),
	Body = Font.new("rbxasset://fonts/families/GothamSSm.json", Enum.FontWeight.Medium),
	Mono = Font.new("rbxasset://fonts/families/RobotoMono.json", Enum.FontWeight.Medium),
}

local TextSize: { [string]: number } = {
	Display = 34,
	Title = 20,
	Body = 15,
	Caption = 12,
}

local Radius: { [string]: UDim } = {
	Small = UDim.new(0, 6),
	Medium = UDim.new(0, 10),
	Large = UDim.new(0, 16),
	Pill = UDim.new(1, 0),
}

local Motion = {
	Snappy = TweenInfo.new(0.16, Enum.EasingStyle.Quint, Enum.EasingDirection.Out),
	Smooth = TweenInfo.new(0.32, Enum.EasingStyle.Quint, Enum.EasingDirection.Out),
	Slow = TweenInfo.new(0.6, Enum.EasingStyle.Quint, Enum.EasingDirection.InOut),
	Bouncy = TweenInfo.new(0.42, Enum.EasingStyle.Back, Enum.EasingDirection.Out),
}

return table.freeze({
	Colors = table.freeze(Colors),
	Transparency = table.freeze(Transparency),
	Fonts = table.freeze(Fonts),
	TextSize = table.freeze(TextSize),
	Radius = table.freeze(Radius),
	Motion = table.freeze(Motion),
	Sounds = table.freeze({
		Hover = "rbxasset://sounds/electronicpingshort.wav",
		Click = "rbxasset://sounds/switch.wav",
	}),
})
