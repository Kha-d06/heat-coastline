--!strict
--[[
	Resolves design tokens onto GUI instances. An instance opts in with attributes:
		Token_BackgroundColor3 = "Surface.Glass"   (also applies the token's transparency)
		Token_TextColor3       = "Text.Primary"
		Token_Color            = "Stroke.Hairline" (UIStroke)
		Token_FontFace         = "Title"
		Token_TextSize         = "Body"
	Shared by the UI builder (edit time) and ThemeController (runtime re-skin).
]]

local Theme = require(script.Parent.Parent.Config.Theme)

local ThemeApply = {}

local PREFIX = "Token_"

function ThemeApply.Apply(instance: Instance)
	for name, value in instance:GetAttributes() do
		if string.sub(name, 1, #PREFIX) == PREFIX and type(value) == "string" then
			local property = string.sub(name, #PREFIX + 1)
			local target = instance :: any
			if property == "FontFace" then
				local font = Theme.Fonts[value]
				if font then
					target.FontFace = font
				end
			elseif property == "TextSize" then
				local size = Theme.TextSize[value]
				if size then
					target.TextSize = size
				end
			else
				local color = Theme.Colors[value]
				if color then
					target[property] = color
					local transparency = Theme.Transparency[value]
					if transparency ~= nil then
						if property == "BackgroundColor3" then
							target.BackgroundTransparency = transparency
						elseif property == "Color" and instance:IsA("UIStroke") then
							target.Transparency = transparency
						end
					end
				end
			end
		end
	end
end

function ThemeApply.ApplyTree(root: Instance)
	ThemeApply.Apply(root)
	for _, descendant in root:GetDescendants() do
		ThemeApply.Apply(descendant)
	end
end

return ThemeApply
