-- UIKit: a library for building client interfaces from LocalScripts.
--
--   local UI = require(game:GetService("ReplicatedStorage"):WaitForChild("UIKit"))
--
-- It provides themed screens, panels, labels, and buttons with hover and press feedback; progress bars;
-- tweens and fades that include UIStrokes; modals that free the mouse while they show; toasts; controls
-- hints hidden on touch screens; and helpers for game state and remotes.
--
-- Every function that takes `props` sets the instance's properties from that table, with shorthand
-- values and a few extra keys that add child objects (see "Props" below).
--
-- Game state is read from attributes: shared values on ReplicatedStorage.GameState, per-player values on
-- the local player, with per-player defaults on ReplicatedStorage.GameState.PlayerDefaults. Remotes are
-- looked up in ReplicatedStorage.Remotes.
--
-- Mistakes never stop the interface from building: an unknown property, a bad color, or a missing remote
-- warns with a "UIKit:" prefix and is skipped.
--
-- This ModuleScript is installed automatically, and replaced when a new version of UIKit (a different
-- UIKitVersion attribute) is installed, so edits made to it directly in the place may be overwritten.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local UI = {}

local ICON_FAMILY = "rbxasset://LuaPackages/Packages/_Index/BuilderIcons/BuilderIcons/BuilderIcons.json"
local GLYPHS = {}
for _, name in ipairs({
	"trophy", "flag", "triangle-exclamation", "clock", "heart", "star", "crown", "check", "x",
	"lock-closed", "gear", "arrow-rotate-right", "play-large", "pause-large", "chevron-large-left",
	"chevron-large-right", "sword", "shield-check", "diamond", "flame", "lightning-bolt", "key",
	"gift-box", "person", "speaker", "speaker-slash", "robux",
}) do
	GLYPHS[name] = true
end

local function note(message)
	warn("UIKit: " .. message)
end

-- Values ---------------------------------------------------------------------------------------------

-- UI.color("#rrggbb" or {r, g, b}) -> Color3, with channels from 0 to 255. Any other value is returned
-- as it is.
local function color(c)
	if type(c) == "string" and c:sub(1, 1) == "#" then
		local ok, value = pcall(Color3.fromHex, c)
		if ok then
			return value
		end
		note("bad color " .. c)
		return Color3.new(1, 1, 1)
	end
	if type(c) == "table" and c[1] ~= nil then
		return Color3.fromRGB(c[1], c[2] or 0, c[3] or 0)
	end
	return c
end
UI.color = color

local function udim2(v)
	if type(v) == "table" and #v == 4 then
		return UDim2.new(v[1], v[2], v[3], v[4])
	end
	return v
end

local function font(f, weight)
	if type(f) == "string" then
		if f:find("/") then
			return Font.new(f, weight or Enum.FontWeight.Bold)
		end
		return Font.new("rbxasset://fonts/families/" .. f .. ".json", weight or Enum.FontWeight.Bold)
	end
	if typeof(f) == "EnumItem" then
		return Font.fromEnum(f)
	end
	return f
end

-- Converts a shorthand to the type the property already holds: "#hex" or {r,g,b} for a Color3,
-- {xs,xo,ys,yo} for a UDim2, {x,y} for a Vector2, a number of pixels for a UDim, an item name for an
-- enum, and a family name or rbxasset:// path for a Font.
local function coerce(current, v)
	local kind = typeof(current)
	if kind == "Color3" then
		return color(v)
	elseif kind == "UDim2" then
		return udim2(v)
	elseif kind == "Vector2" and type(v) == "table" then
		return Vector2.new(v[1] or 0, v[2] or 0)
	elseif kind == "UDim" and type(v) == "number" then
		return UDim.new(0, v)
	elseif kind == "EnumItem" and type(v) == "string" then
		return current.EnumType[v]
	elseif kind == "Font" then
		return font(v)
	end
	return v
end

-- Theme ----------------------------------------------------------------------------------------------

local theme = {
	Font = font("BuilderSans"),
	TitleFont = font("FredokaOne"),
	TextSize = 18,
	Text = Color3.fromRGB(248, 246, 240),
	Muted = Color3.fromRGB(180, 180, 190),
	Stroke = Color3.fromRGB(16, 16, 22),
	Panel = Color3.fromRGB(24, 26, 34),
	PanelAlpha = 0.15,
	Edge = Color3.fromRGB(255, 255, 255),
	Accent = Color3.fromRGB(255, 184, 48),
	AccentText = Color3.fromRGB(24, 18, 8),
	Good = Color3.fromRGB(90, 200, 110),
	Bad = Color3.fromRGB(230, 70, 70),
	Corner = 12,
	Gap = 8,
	Pad = 10,
	Dim = 0.45,
	ToastAt = UDim2.new(0.5, 0, 0, 96),
}
local function setTheme(k, v)
	if k == "Font" or k == "TitleFont" then
		theme[k] = font(v)
	elseif typeof(theme[k]) == "Color3" then
		theme[k] = color(v)
	else
		theme[k] = udim2(v)
	end
end

-- UI.theme holds the look the other functions start from. UI.theme.Accent reads one value,
-- UI.theme.Accent = "#ffcc00" sets one, and UI.theme{...} sets several at once. Set it before building
-- the interface: elements already made keep the values they were made with, except that a modal reads
-- Dim each time it shows and a toast reads Text each time it appears.
--
-- Keys: Font and TitleFont (a family name, an rbxasset:// path, or a Font); the colors Text, Muted,
-- Stroke (text outline), Panel, Edge (panel border), Accent (button fill), AccentText, Good, and Bad;
-- PanelAlpha (panel transparency), TextSize, Corner, Gap and Pad (pixels), Dim (the modal backdrop's
-- transparency), and ToastAt (a UDim2 where toasts appear).
UI.theme = setmetatable({}, {
	__index = theme,
	__newindex = function(_, k, v)
		setTheme(k, v)
	end,
	__call = function(self, values)
		for k, v in pairs(values) do
			setTheme(k, v)
		end
		return self
	end,
})

-- Tweens ---------------------------------------------------------------------------------------------

-- Standard TweenInfos: FAST (0.12 s), MED (0.3 s), and SLOW (0.6 s) ease out; POP (0.4 s) overshoots
-- and settles.
UI.FAST = TweenInfo.new(0.12, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
UI.MED = TweenInfo.new(0.3, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
UI.SLOW = TweenInfo.new(0.6, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
UI.POP = TweenInfo.new(0.4, Enum.EasingStyle.Back, Enum.EasingDirection.Out)

local function info(t, style, direction)
	if type(t) == "number" then
		return TweenInfo.new(t, style or Enum.EasingStyle.Quad, direction or Enum.EasingDirection.Out)
	end
	return t or UI.MED
end

-- UI.tween(obj, seconds or TweenInfo, props, style?, direction?) -> Tween, already playing. props take
-- the same shorthand values as UI.new. A number of seconds eases out with Quad unless style or direction
-- say otherwise; no time at all uses UI.MED.
function UI.tween(obj, t, props, style, direction)
	local goal = {}
	for k, v in pairs(props) do
		local ok, current = pcall(function()
			return obj[k]
		end)
		goal[k] = ok and coerce(current, v) or v
	end
	local tween = TweenService:Create(obj, info(t, style, direction), goal)
	tween:Play()
	return tween
end

local function scaleOf(obj)
	local s = obj:FindFirstChildWhichIsA("UIScale")
	if not s then
		s = Instance.new("UIScale")
		s.Parent = obj
	end
	return s
end

-- UI.pulse(obj, size?): a quick grow and settle, for a value that just changed.
function UI.pulse(obj, size)
	local s = scaleOf(obj)
	s.Scale = size or 1.18
	UI.tween(s, UI.POP, { Scale = 1 })
end

-- Instances ------------------------------------------------------------------------------------------

local function stroke(parent, spec, mode)
	local s = Instance.new("UIStroke")
	s.ApplyStrokeMode = mode
	s.Color = theme.Stroke
	s.Thickness = mode == Enum.ApplyStrokeMode.Border and 2 or 1.5
	if type(spec) == "number" then
		s.Thickness = spec
	elseif type(spec) == "table" and spec[1] ~= nil and type(spec[1]) ~= "number" then
		s.Color = color(spec[1])
		s.Thickness = spec[2] or s.Thickness
	elseif spec ~= true then
		s.Color = color(spec)
	end
	s.Name = mode == Enum.ApplyStrokeMode.Border and "Border" or "Outline"
	s.Parent = parent
	return s
end

local function align(value)
	local h = Enum.HorizontalAlignment.Center
	local v = Enum.VerticalAlignment.Center
	if value == "Start" then
		h, v = Enum.HorizontalAlignment.Left, Enum.VerticalAlignment.Top
	elseif value == "End" then
		h, v = Enum.HorizontalAlignment.Right, Enum.VerticalAlignment.Bottom
	end
	return h, v
end

-- Props ------------------------------------------------------------------------------------------------
--
-- Keys that are not properties. Each adds or configures a child:
--   Corner = px | true | "round"               a UICorner; true uses theme.Corner
--   Border = true | color | px | {color, px}   a UIStroke around the element's box, 2 px by default
--   Outline = true | color | px | {color, px}  a UIStroke around its text, 1.5 px by default
--   Pad = px | {top, right, bottom, left}      a UIPadding; shorter lists work as in CSS
--   List = "V" | "H"                           a UIListLayout sorted by LayoutOrder; Gap = px (default
--                                              theme.Gap) and Align = "Start" | "Center" | "End" set it
--   MinSize = {w, h}, MaxSize = {w, h}         a UISizeConstraint
--   Aspect = ratio                             a UIAspectRatioConstraint
--   Scale = n                                  a UIScale
--   TextMin = px, TextMax = px                 a UITextSizeConstraint, for TextScaled text
--   Gradient = {color1, color2, rotation?}     a UIGradient, rotated 90 degrees by default
--   Attr = {name = value}                      attributes on the element
-- Strokes default to theme.Stroke. Border = false or Outline = false leaves out a stroke that a function
-- such as UI.panel adds by default.
local DECOR = {
	Corner = function(x, v)
		local c = Instance.new("UICorner")
		c.CornerRadius = v == "round" and UDim.new(0.5, 0) or UDim.new(0, v == true and theme.Corner or v)
		c.Parent = x
	end,
	Border = function(x, v)
		if v then
			stroke(x, v, Enum.ApplyStrokeMode.Border)
		end
	end,
	Outline = function(x, v)
		if v then
			stroke(x, v, Enum.ApplyStrokeMode.Contextual)
		end
	end,
	Pad = function(x, v)
		local p = Instance.new("UIPadding")
		local t = type(v) == "table" and v or { v, v, v, v }
		p.PaddingTop = UDim.new(0, t[1])
		p.PaddingRight = UDim.new(0, t[2] or t[1])
		p.PaddingBottom = UDim.new(0, t[3] or t[1])
		p.PaddingLeft = UDim.new(0, t[4] or t[2] or t[1])
		p.Parent = x
	end,
	List = function(x, v, props)
		local l = Instance.new("UIListLayout")
		l.FillDirection = v == "H" and Enum.FillDirection.Horizontal or Enum.FillDirection.Vertical
		l.Padding = UDim.new(0, props.Gap or theme.Gap)
		l.SortOrder = Enum.SortOrder.LayoutOrder
		l.HorizontalAlignment, l.VerticalAlignment = align(props.Align)
		l.Parent = x
	end,
	Gap = function() end,
	Align = function() end,
	MinSize = function(x, v, props)
		local c = Instance.new("UISizeConstraint")
		c.MinSize = Vector2.new(v[1], v[2])
		local max = props.MaxSize
		c.MaxSize = max and Vector2.new(max[1], max[2]) or Vector2.new(math.huge, math.huge)
		c.Parent = x
	end,
	MaxSize = function(x, v, props)
		if not props.MinSize then
			local c = Instance.new("UISizeConstraint")
			c.MaxSize = Vector2.new(v[1], v[2])
			c.Parent = x
		end
	end,
	Aspect = function(x, v)
		local a = Instance.new("UIAspectRatioConstraint")
		a.AspectRatio = v
		a.Parent = x
	end,
	TextMin = function(x, v, props)
		local c = Instance.new("UITextSizeConstraint")
		c.MinTextSize = v
		c.MaxTextSize = props.TextMax or 100
		c.Parent = x
	end,
	TextMax = function(x, v, props)
		if not props.TextMin then
			local c = Instance.new("UITextSizeConstraint")
			c.MinTextSize = 16
			c.MaxTextSize = v
			c.Parent = x
		end
	end,
	Scale = function(x, v)
		scaleOf(x).Scale = v
	end,
	Gradient = function(x, v)
		local g = Instance.new("UIGradient")
		g.Color = ColorSequence.new(color(v[1]), color(v[2] or v[1]))
		g.Rotation = v[3] or 90
		g.Parent = x
	end,
	Attr = function(x, v)
		for k, value in pairs(v) do
			x:SetAttribute(k, value)
		end
	end,
}

local function apply(x, props)
	for k, v in pairs(props) do
		if type(k) == "string" and not DECOR[k] then
			local ok, current = pcall(function()
				return x[k]
			end)
			if not ok then
				note("no property " .. k .. " on " .. x.ClassName .. "; skipped")
			else
				local set, problem = pcall(function()
					x[k] = coerce(current, v)
				end)
				if not set then
					note(tostring(problem) .. "; skipped")
				end
			end
		end
	end
	for k, v in pairs(props) do
		if type(k) == "string" and DECOR[k] then
			local ok, problem = pcall(DECOR[k], x, v, props)
			if not ok then
				note(k .. ": " .. tostring(problem) .. "; skipped")
			end
		end
	end
	for _, child in ipairs(props) do
		if typeof(child) == "Instance" then
			child.Parent = x
		end
	end
	return x
end

-- UI.new(class, props?, parent?) -> Instance. props set properties, with the shorthand values and keys
-- above, and Instances in props' array part become children. Shorthands work only where UIKit reads
-- them: a property assigned directly needs a real value, such as UI.color("#ffcd48").
function UI.new(class, props, parent)
	local x = Instance.new(class)
	if x:IsA("GuiObject") then
		x.BorderSizePixel = 0
	end
	apply(x, props or {})
	if parent then
		x.Parent = parent
	end
	return x
end

-- UI.set(obj, props) -> obj: UI.new's props on an existing instance.
function UI.set(x, props)
	return apply(x, props)
end

local function with(defaults, props)
	local out = table.clone(defaults)
	for k, v in pairs(props or {}) do
		out[k] = v
	end
	for k, v in pairs(out) do
		if v == false and DECOR[k] then
			out[k] = nil
		end
	end
	return out
end

-- UI.screen(name, opts?) -> ScreenGui in the local player's PlayerGui, inside CoreUISafeInsets.
-- opts: Order (DisplayOrder), Center = true for a crosshair layer over the screen's true center.
function UI.screen(name, opts)
	opts = opts or {}
	local playerGui = Players.LocalPlayer:WaitForChild("PlayerGui")
	local old = playerGui:FindFirstChild(name)
	if old then
		old:Destroy()
	end
	local g = Instance.new("ScreenGui")
	g.Name = name
	g.ResetOnSpawn = false
	g.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	g.DisplayOrder = opts.Order or 0
	if opts.Center then
		g.ScreenInsets = Enum.ScreenInsets.None
		g.IgnoreGuiInset = true
	else
		g.ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets
	end
	g.Parent = playerGui
	return g
end

-- UI.layer(parent, name, props?) -> a transparent, full-size Frame to show and hide a screen's parts together.
function UI.layer(parent, name, props)
	return UI.new("Frame", with({ Name = name, Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1 }, props), parent)
end

-- UI.panel(parent, props?) -> Frame in the theme's panel color, with a corner and a border.
function UI.panel(parent, props)
	return UI.new("Frame", with({
		Name = "Panel",
		BackgroundColor3 = theme.Panel,
		BackgroundTransparency = theme.PanelAlpha,
		Corner = true,
		Border = { theme.Edge, 2 },
	}, props), parent)
end

-- UI.label(parent, text, props?) -> TextLabel in the theme font, outlined.
function UI.label(parent, text, props)
	return UI.new("TextLabel", with({
		Name = "Label",
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
		FontFace = theme.Font,
		TextSize = theme.TextSize,
		TextColor3 = theme.Text,
		Text = text or "",
		Outline = true,
	}, props), parent)
end

-- UI.title(parent, text, props?) -> UI.label in the title font, scaled to fit, 16 to 64 pixels.
function UI.title(parent, text, props)
	return UI.label(parent, text, with({
		Name = "Title",
		FontFace = theme.TitleFont,
		TextScaled = true,
		TextMin = 16,
		TextMax = 64,
		Outline = 2,
	}, props))
end

-- UI.icon(parent, glyph, props?) -> a Builder Icons glyph as a TextLabel, filled unless props.Filled is false.
function UI.icon(parent, glyph, props)
	if not GLYPHS[glyph] then
		note("unknown icon " .. tostring(glyph))
	end
	local own = table.clone(props or {})
	local filled = own.Filled ~= false
	own.Filled = nil
	return UI.new("TextLabel", with({
		Name = "Icon",
		BackgroundTransparency = 1,
		Size = UDim2.fromOffset(28, 28),
		FontFace = Font.new(ICON_FAMILY, filled and Enum.FontWeight.Bold or Enum.FontWeight.Regular),
		TextScaled = true,
		TextColor3 = theme.Text,
		Text = glyph,
		Outline = true,
	}, own), parent)
end

-- State UIKit keeps per instance. These tables hold their keys strongly and forget an instance when it is
-- destroyed: Roblox can collect an Instance's Lua reference while the instance lives and hand out a new one
-- later, so a weak-keyed table would silently lose entries and, with them, fades' original transparency.
local buttons, base, tokens, modals, touchHidden, shown = {}, {}, {}, {}, {}, {}
local REGISTRIES = { buttons, base, tokens, modals, touchHidden, shown }
local remembered = {}
local function remember(x)
	if remembered[x] then
		return
	end
	remembered[x] = true
	x.Destroying:Connect(function()
		remembered[x] = nil
		for _, registry in ipairs(REGISTRIES) do
			registry[x] = nil
		end
	end)
end

-- Buttons ----------------------------------------------------------------------------------------------

-- UI.button(parent, text, onClick, props?) -> TextButton with hover and press feedback, at least 44x44.
-- props.Icon puts a glyph before the text.
function UI.button(parent, text, onClick, props)
	props = props or {}
	local iconName = props.Icon
	local own = table.clone(props)
	own.Icon = nil
	local b = UI.new("TextButton", with({
		Name = (text or "Button"):gsub("%W", "") .. "Button",
		AutoButtonColor = false,
		Size = UDim2.fromOffset(180, 52),
		BackgroundColor3 = theme.Accent,
		FontFace = theme.TitleFont,
		TextSize = 22,
		TextColor3 = theme.AccentText,
		Text = text or "",
		Corner = true,
		Border = { theme.Stroke, 2 },
		MinSize = { 44, 44 },
	}, own), parent)
	if iconName then
		b.Text = ""
		local row = UI.new("Frame", { Name = "Content", BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1), List = "H", Gap = 6 }, b)
		UI.icon(row, iconName, { Size = UDim2.fromOffset(b.TextSize + 4, b.TextSize + 4), TextColor3 = b.TextColor3, Outline = false, LayoutOrder = 1 })
		local l = UI.label(row, text, { Name = "Text", Size = UDim2.fromScale(0, 1), AutomaticSize = Enum.AutomaticSize.X, FontFace = b.FontFace, TextSize = b.TextSize, TextColor3 = b.TextColor3, Outline = false, LayoutOrder = 2 })
		buttons[b] = { label = l }
	else
		buttons[b] = {}
	end
	remember(b)
	local state = buttons[b]
	local shine = UI.new("Frame", {
		Name = "Shine",
		BackgroundColor3 = Color3.new(1, 1, 1),
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
		ZIndex = b.ZIndex,
		Corner = true,
	}, b)
	shine:SetAttribute("UIKitFixed", true)
	local scale = scaleOf(b)
	-- The resting look, dimmed while disabled. Every mouse handler ends here, so none can undo the dim.
	local function idle()
		if state.disabled then
			shine.BackgroundColor3 = Color3.new(0, 0, 0)
			UI.tween(scale, UI.FAST, { Scale = 1 })
			UI.tween(shine, UI.FAST, { BackgroundTransparency = 0.5 })
			return
		end
		shine.BackgroundColor3 = Color3.new(1, 1, 1)
		UI.tween(scale, UI.FAST, { Scale = state.hover and 1.05 or 1 })
		UI.tween(shine, UI.FAST, { BackgroundTransparency = state.hover and 0.85 or 1 })
	end
	state.idle = idle
	b.MouseEnter:Connect(function()
		if state.disabled then
			return
		end
		state.hover = true
		idle()
	end)
	b.MouseLeave:Connect(function()
		state.hover = false
		idle()
	end)
	b.MouseButton1Down:Connect(function()
		if state.disabled then
			return
		end
		shine.BackgroundColor3 = Color3.new(0, 0, 0)
		UI.tween(scale, UI.FAST, { Scale = 0.94 })
		UI.tween(shine, UI.FAST, { BackgroundTransparency = 0.8 })
	end)
	b.MouseButton1Up:Connect(idle)
	b.Activated:Connect(function()
		if state.disabled or not onClick then
			return
		end
		local ok, problem = pcall(onClick, b)
		if not ok then
			note("button " .. b.Name .. ": " .. tostring(problem))
		end
	end)
	return b
end

-- UI.enable(button, on): a disabled button is dimmed and ignores clicks.
function UI.enable(b, on)
	local state = buttons[b]
	if not state then
		return
	end
	state.disabled = not on
	b.Active = on
	-- Through the button's own tweens, so one still running from a click cannot finish over the dim.
	state.idle()
end

-- UI.setText(button or label, text): also works on a button made with props.Icon.
function UI.setText(x, text)
	local state = buttons[x]
	if state and state.label then
		state.label.Text = text
	else
		x.Text = text
	end
end

-- UI.bar(parent, props?) -> Frame, set(fraction, text?). A fill bar that tweens to each value.
-- props: Fill (color), Lag = true for a trailing bar that shows what was lost, Text = true for a
-- centered label.
function UI.bar(parent, props)
	props = props or {}
	local fillColor = color(props.Fill or theme.Good)
	local own = table.clone(props)
	own.Fill, own.Lag, own.Text = nil, nil, nil
	local back = UI.new("Frame", with({
		Name = "Bar",
		Size = UDim2.new(1, 0, 0, 20),
		BackgroundColor3 = Color3.fromRGB(20, 20, 26),
		BackgroundTransparency = 0.2,
		ClipsDescendants = true,
		Corner = 8,
	}, own), parent)
	local corner = back:FindFirstChildWhichIsA("UICorner")
	local radius = corner and corner.CornerRadius.Offset or 0
	local lag
	if props.Lag then
		lag = UI.new("Frame", { Name = "Lag", Size = UDim2.fromScale(1, 1), BackgroundColor3 = Color3.new(1, 1, 1), BackgroundTransparency = 0.35, Corner = radius }, back)
	end
	local fill = UI.new("Frame", { Name = "Fill", Size = UDim2.fromScale(1, 1), BackgroundColor3 = fillColor, Corner = radius }, back)
	local text = props.Text and UI.label(back, "", { Name = "Text", ZIndex = fill.ZIndex + 1, TextSize = 16 })
	local function set(fraction, value)
		fraction = math.clamp(tonumber(fraction) or 0, 0, 1)
		UI.tween(fill, UI.MED, { Size = UDim2.fromScale(fraction, 1) })
		if lag then
			UI.tween(lag, TweenInfo.new(0.6, Enum.EasingStyle.Quad, Enum.EasingDirection.Out, 0, false, 0.25), { Size = UDim2.fromScale(fraction, 1) })
		end
		if text and value ~= nil then
			text.Text = tostring(value)
		end
	end
	return back, set
end

-- Showing and hiding -----------------------------------------------------------------------------------

local FADED = {
	TextLabel = { "TextTransparency", "BackgroundTransparency" },
	TextButton = { "TextTransparency", "BackgroundTransparency" },
	TextBox = { "TextTransparency", "BackgroundTransparency" },
	ImageLabel = { "ImageTransparency", "BackgroundTransparency" },
	ImageButton = { "ImageTransparency", "BackgroundTransparency" },
	Frame = { "BackgroundTransparency" },
	ScrollingFrame = { "BackgroundTransparency", "ScrollBarImageTransparency" },
	CanvasGroup = { "GroupTransparency" },
	UIStroke = { "Transparency" },
}

-- base holds each faded object's own transparency, read the first time UI.show or UI.hide meets it;
-- touchHidden the objects UI.hideOnTouch keeps hidden on touch screens; shown whether UI.show or UI.hide
-- last left each one shown.

local function touchOnly()
	return UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled
end

-- A ScreenGui has Enabled where every other GuiObject has Visible, so UI.show and UI.hide take either.
local function isVisible(x)
	if x:IsA("LayerCollector") then
		return x.Enabled
	end
	return x.Visible
end

local function setVisible(x, on)
	if x:IsA("LayerCollector") then
		x.Enabled = on
	else
		x.Visible = on
	end
end

local function capture(x)
	if base[x] or x:GetAttribute("UIKitFixed") then
		return
	end
	local list = FADED[x.ClassName]
	if not list then
		return
	end
	local values = {}
	for _, prop in ipairs(list) do
		values[prop] = x[prop]
	end
	base[x] = values
	remember(x)
end

local function fade(root, alpha, t)
	capture(root)
	for _, d in ipairs(root:GetDescendants()) do
		capture(d)
	end
	local last
	local function each(x)
		local values = base[x]
		if values then
			local goal = {}
			for prop, value in pairs(values) do
				goal[prop] = value + (1 - value) * alpha
			end
			if t == 0 then
				for prop, value in pairs(goal) do
					x[prop] = value
				end
			else
				last = UI.tween(x, t, goal)
			end
		end
	end
	each(root)
	for _, d in ipairs(root:GetDescendants()) do
		each(d)
	end
	return last
end

local mouse = { count = 0 }

-- UI.freeMouse(on): frees the mouse while any caller holds it free, and restores it after the last.
function UI.freeMouse(on)
	if on then
		mouse.count += 1
		if mouse.count == 1 then
			mouse.saved = UserInputService.MouseBehavior
			mouse.icon = UserInputService.MouseIconEnabled
			RunService:BindToRenderStep("UIKitFreeMouse", Enum.RenderPriority.Camera.Value + 1, function()
				UserInputService.MouseBehavior = Enum.MouseBehavior.Default
				UserInputService.MouseIconEnabled = true
			end)
		end
	elseif mouse.count > 0 then
		mouse.count -= 1
		if mouse.count == 0 then
			RunService:UnbindFromRenderStep("UIKitFreeMouse")
			UserInputService.MouseBehavior = mouse.saved or Enum.MouseBehavior.Default
			UserInputService.MouseIconEnabled = mouse.icon ~= false
		end
	end
end

-- UI.show(obj, seconds?) sets Visible and fades obj and everything in it in, back to the transparency each
-- part had the first time UI.show or UI.hide met it; a modal also pops in. UI.hide(obj, seconds?) fades it
-- all out, UIStrokes included, then sets Visible = false. 0 seconds is instant. A modal frees the mouse
-- while it shows.
function UI.show(x, t)
	t = t or 0.3
	remember(x)
	tokens[x] = (tokens[x] or 0) + 1
	shown[x] = true
	if touchHidden[x] and touchOnly() then
		return
	end
	local modal = modals[x]
	if modal and not modal.open then
		modal.open = true
		UI.freeMouse(true)
		modal.backdrop.Visible = true
		if t == 0 then
			modal.backdrop.BackgroundTransparency = theme.Dim
		else
			UI.tween(modal.backdrop, t, { BackgroundTransparency = theme.Dim })
		end
	end
	if not isVisible(x) then
		fade(x, 1, 0)
	end
	setVisible(x, true)
	if modal and t > 0 then
		local s = scaleOf(x)
		s.Scale = 0.85
		UI.tween(s, UI.POP, { Scale = 1 })
	end
	fade(x, 0, t)
end

function UI.hide(x, t)
	t = t or 0.3
	remember(x)
	tokens[x] = (tokens[x] or 0) + 1
	shown[x] = false
	local token = tokens[x]
	local modal = modals[x]
	if modal and modal.open then
		modal.open = false
		UI.freeMouse(false)
	end
	local function done()
		if tokens[x] == token then
			setVisible(x, false)
			if modal and not modal.open then
				modal.backdrop.Visible = false
			end
		end
	end
	if modal then
		if t == 0 then
			modal.backdrop.BackgroundTransparency = 1
		else
			UI.tween(modal.backdrop, t, { BackgroundTransparency = 1 })
		end
	end
	local last = fade(x, 1, t)
	if t == 0 or not last then
		done()
	else
		task.delay(t, done)
	end
end

-- UI.showFor(obj, seconds?, fadeIn?, fadeOut?): UI.show, then UI.hide after seconds (default 2.5), for a
-- banner or a brief message. Showing or hiding obj again in the meantime cancels the pending hide.
function UI.showFor(x, seconds, fadeIn, fadeOut)
	UI.show(x, fadeIn)
	local token = tokens[x]
	task.delay(seconds or 2.5, function()
		if tokens[x] == token then
			UI.hide(x, fadeOut)
		end
	end)
end

local modalScreen
-- UI.modal(name, props?) -> a centered panel over a dimmed screen, hidden until UI.show. Showing it frees
-- the mouse; hiding it restores the mouse and sets Visible = false, so it never blocks clicks.
function UI.modal(name, props)
	if not modalScreen or not modalScreen.Parent then
		modalScreen = UI.screen("UIKitModals", { Order = 20 })
		modalScreen.ScreenInsets = Enum.ScreenInsets.None
		modalScreen.IgnoreGuiInset = true
	end
	local backdrop = UI.new("Frame", {
		Name = name .. "Backdrop",
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Color3.new(0, 0, 0),
		BackgroundTransparency = 1,
		Active = true,
		Visible = false,
	}, modalScreen)
	backdrop:SetAttribute("UIKitFixed", true)
	local panel = UI.panel(backdrop, with({
		Name = name,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(0.5, 0.55),
		MinSize = { 280, 220 },
		MaxSize = { 520, 420 },
		BackgroundTransparency = 0.05,
		Pad = 18,
		List = "V",
		Gap = 12,
		Visible = false,
	}, props))
	modals[panel] = { backdrop = backdrop, open = false }
	remember(panel)
	return panel
end

-- Toasts and hints -------------------------------------------------------------------------------------

local toast, toastText
-- UI.toast(text, seconds?, color?): shows text briefly at theme.ToastAt; a new toast replaces the last.
function UI.toast(text, seconds, textColor)
	if type(text) ~= "string" or text == "" then
		return
	end
	if not toast or not toast.Parent then
		local screen = UI.screen("UIKitToast", { Order = 30 })
		toast = UI.panel(screen, {
			Name = "Toast",
			AnchorPoint = Vector2.new(0.5, 0),
			Position = theme.ToastAt,
			Size = UDim2.fromOffset(0, 44),
			AutomaticSize = Enum.AutomaticSize.X,
			MaxSize = { 560, 120 },
			Pad = { 6, 18 },
			Visible = false,
		})
		toastText = UI.label(toast, "", { Name = "Text", Size = UDim2.fromScale(0, 1), AutomaticSize = Enum.AutomaticSize.X, TextSize = 20 })
	end
	toastText.Text = text
	toastText.TextColor3 = textColor and color(textColor) or theme.Text
	UI.showFor(toast, seconds, 0.25, 0.35)
end

-- UI.hideOnTouch(obj) -> obj, kept hidden on a touch screen with no keyboard, even through UI.show.
function UI.hideOnTouch(x)
	touchHidden[x] = true
	remember(x)
	if shown[x] == nil then
		shown[x] = isVisible(x)
	end
	local function refresh()
		if touchOnly() then
			setVisible(x, false)
		elseif shown[x] and not isVisible(x) then
			-- Through UI.show, which also undoes a fade a UI.hide left behind.
			UI.show(x, 0)
		end
	end
	refresh()
	UserInputService.LastInputTypeChanged:Connect(refresh)
	return x
end

-- UI.hint(parent, text, props?) -> a muted label along the bottom of parent for a controls hint, such as
-- "WASD to move, Space to jump", hidden on touch screens.
function UI.hint(parent, text, props)
	local l = UI.label(parent, text, with({
		Name = "ControlsHint",
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -12),
		Size = UDim2.new(0.6, 0, 0, 24),
		TextSize = 16,
		TextColor3 = theme.Muted,
	}, props))
	return UI.hideOnTouch(l)
end

-- UI.touch() -> true on a touch screen with no keyboard.
UI.touch = touchOnly

-- State ------------------------------------------------------------------------------------------------

local player = Players.LocalPlayer
local gameState

local function stateFolder(wait)
	if gameState and gameState.Parent then
		return gameState
	end
	gameState = ReplicatedStorage:FindFirstChild("GameState")
	if not gameState and wait then
		gameState = ReplicatedStorage:WaitForChild("GameState", 30)
		if not gameState then
			note("ReplicatedStorage.GameState is missing; showing defaults")
		end
	end
	return gameState
end

-- UI.mine(name, default?): the local player's attribute, else its default in GameState.PlayerDefaults.
function UI.mine(name, default)
	local v = player:GetAttribute(name)
	if v ~= nil then
		return v
	end
	local folder = stateFolder(false)
	local defaults = folder and folder:FindFirstChild("PlayerDefaults")
	v = defaults and defaults:GetAttribute(name)
	if v ~= nil then
		return v
	end
	return default
end

-- UI.shared(name, default?): an attribute of ReplicatedStorage.GameState.
function UI.shared(name, default)
	local folder = stateFolder(false)
	local v = folder and folder:GetAttribute(name)
	if v == nil then
		return default
	end
	return v
end

local function watch(target, names, fn)
	if type(names) == "string" then
		names = { names }
	end
	local function call(name)
		local ok, problem = pcall(fn, name)
		if not ok then
			note("watch " .. tostring(name) .. ": " .. tostring(problem))
		end
	end
	for _, name in ipairs(names) do
		target:GetAttributeChangedSignal(name):Connect(function()
			call(name)
		end)
		call(name)
	end
end

-- UI.watch(names, fn): calls fn(name) now and whenever one of the local player's attributes changes.
function UI.watch(names, fn)
	watch(player, names, fn)
end

-- UI.watchShared(names, fn): calls fn(name) now and whenever one of GameState's attributes changes.
function UI.watchShared(names, fn)
	task.spawn(function()
		local folder = stateFolder(true)
		if folder then
			watch(folder, names, fn)
		else
			for _, name in ipairs(type(names) == "string" and { names } or names) do
				pcall(fn, name)
			end
		end
	end)
end

-- Remotes ----------------------------------------------------------------------------------------------

local function remote(name, wait)
	local folder = ReplicatedStorage:FindFirstChild("Remotes")
	if not folder and wait then
		folder = ReplicatedStorage:WaitForChild("Remotes", wait)
	end
	local r = folder and (folder:FindFirstChild(name) or (wait and folder:WaitForChild(name, wait)))
	if not r then
		note("remote " .. name .. " is missing")
	end
	return r
end

-- UI.remote(name) -> ReplicatedStorage.Remotes[name], waiting up to 10 seconds, or nil.
function UI.remote(name)
	return remote(name, 10)
end

-- UI.fire(name, ...): fires a RemoteEvent to the server. It never yields the caller.
function UI.fire(name, ...)
	local args = table.pack(...)
	task.spawn(function()
		local r = remote(name, 5)
		if r and r:IsA("RemoteEvent") then
			r:FireServer(table.unpack(args, 1, args.n))
		end
	end)
end

-- UI.invoke(name, ...) -> the server's answer from a RemoteFunction, or nil if it fails. Yields.
function UI.invoke(name, ...)
	local r = remote(name, 5)
	if not (r and r:IsA("RemoteFunction")) then
		return nil
	end
	local result = table.pack(pcall(r.InvokeServer, r, ...))
	if not result[1] then
		note("invoke " .. name .. ": " .. tostring(result[2]))
		return nil
	end
	return table.unpack(result, 2, result.n)
end

-- UI.on(name, fn): connects fn to a RemoteEvent the server fires at this client. It never yields the caller.
function UI.on(name, fn)
	task.spawn(function()
		local r = remote(name, 30)
		if r and r:IsA("RemoteEvent") then
			r.OnClientEvent:Connect(function(...)
				local ok, problem = pcall(fn, ...)
				if not ok then
					note("on " .. name .. ": " .. tostring(problem))
				end
			end)
		end
	end)
end

-- Formatting -------------------------------------------------------------------------------------------

-- UI.number(n) -> "12,345".
function UI.number(n)
	n = math.floor((tonumber(n) or 0) + 0.5)
	local s = tostring(math.abs(n)):reverse():gsub("(%d%d%d)", "%1,"):reverse()
	if s:sub(1, 1) == "," then
		s = s:sub(2)
	end
	return (n < 0 and "-" or "") .. s
end

-- UI.clock(seconds, decimals?) -> "1:05", or "1:05.32" with decimals = 2.
function UI.clock(seconds, decimals)
	seconds = math.max(0, tonumber(seconds) or 0)
	local m = math.floor(seconds / 60)
	local s = seconds - m * 60
	if decimals and decimals > 0 then
		return string.format("%d:%0" .. (decimals + 3) .. "." .. decimals .. "f", m, s)
	end
	return string.format("%d:%02d", m, math.floor(s))
end

return UI
