--!strict
-- UIHelpers: the parts every game's screens are built from, and the behavior their interface needs on every
-- device. It never sets a color, font, transparency or text size, or places anything on the screen: the game's
-- StyleSheet styles everything it makes, and the layout stays the agent's. Installed as ReplicatedStorage.UIHelpers by the ui-helpers skill's
-- init program before each ui task.
--
--   local H = require(ReplicatedStorage:WaitForChild("UIHelpers"))
--   local sheet = H.sheet("GameStyle", tokens)   parented first; H.screen and H.topBar link to it by default
--   H.rule(sheetOrRule, ".Panel", props, priority?)   H.pad(rule, "$PadMd")
--   H.screen(name, displayOrder?, insets?, sheet?)   H.new(class, name, parent?, tags?, props?)
--   H.list(parent, horizontal?, gap?)   H.label(parent, name, text, { tag, order, wrap })
--   local b, hint, word = H.button(parent, name, { text, icon, filled, tag, order, height, key, gamepad, onPress })
--   local chip, value = H.chip(parent, name, { icon, filled, text, tag, order })
--   H.overlapsTouch(obj)   H.keepClearOfTouch(obj, function(over) end)
--   H.inputMode()                      "Touch" | "Gamepad" | "KeyboardMouse"
--   H.onInputChanged(fn)               fn(mode) when the player switches input
--   H.consoleScale(root)               a UIScale of 1.5 on root on a TV (a large display with a gamepad or touch)
--   H.setCore(Enum.CoreGuiType.Health, false)   retried until Roblox's interface has loaded
--   local d = H.dialog(panel, { scrim = scrimButton, first = primaryButton, onClose = fn, onBack = fn, freeze = true })
--   d.open() d.close() d.toggle() d.isOpen()
--   H.shortcut(button, { key = Enum.KeyCode.B, gamepad = Enum.KeyCode.DPadDown, hint = hintLabel }, fn)
--   local bar = H.itemBar(frame, slotTemplate)   one clone of slotTemplate per Tool, equipped slot tagged Equipped
--   bar.setCount(tool, "7 / 8")
--   H.topBarRow(row, underBar, { keep = { settingsButton }, right = rightGroup })   parts that don't fit move under it
--   local strip = H.topBar(sheet, underBar)   the strip made ready: strip.row, readouts 1-49, buttons 51-99;
--                                             what doesn't fit moves under the bar, readouts left, buttons right
--   H.touchZones()                     the thumbstick's, Jump's and action slots' screen rectangles
--   H.icon("gear", 24, parent, filled)  a Builder Icons label that never truncates to "..."

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local StarterGui = game:GetService("StarterGui")
local UserInputService = game:GetService("UserInputService")

local H = {}

-- The sheet H.sheet made last; H.screen and H.topBar link to it when they aren't given one.
local currentSheet: StyleSheet? = nil

local ICON_FONT = "rbxasset://LuaPackages/Packages/_Index/BuilderIcons/BuilderIcons/BuilderIcons.json"

local player = Players.LocalPlayer

-- Input Action System contexts for the UI, beside Roblox's own (CharacterContext 150, VehicleContext 200) in the
-- player's scripts. UIShortcuts holds every screen button's key and gamepad button and the item bar's keys. It
-- sinks, so a press the interface handles never also fires a gameplay action, but each shortcut's action is
-- enabled only while its button is reachable (a disabled action sinks nothing), so a key whose button is hidden
-- or covered still reaches gameplay. UIDialog holds Back (gamepad B), sinks it so B never reaches gameplay, and is
-- enabled only while a dialog is open.
local inputFolder = Instance.new("Folder")
inputFolder.Name = "UIHelpersInput"
local shortcutContext = Instance.new("InputContext")
shortcutContext.Name = "UIShortcuts"
shortcutContext.Priority = 300
shortcutContext.Sink = true
shortcutContext.Parent = inputFolder
local dialogContext = Instance.new("InputContext")
dialogContext.Name = "UIDialog"
dialogContext.Priority = 400
dialogContext.Sink = true
dialogContext.Enabled = false
dialogContext.Parent = inputFolder
inputFolder.Parent = player:WaitForChild("PlayerScripts")

local function inputAction(context: InputContext, name: string, codes: { Enum.KeyCode? }): InputAction
	local action = Instance.new("InputAction")
	action.Name = name
	action.Type = Enum.InputActionType.Bool
	for i, code in codes do
		if code then
			local binding = Instance.new("InputBinding")
			binding.Name = "Binding" .. i
			binding.KeyCode = code
			binding.Parent = action
		end
	end
	action.Parent = context
	return action
end

-- Input -------------------------------------------------------------------------------------------------

local function detect(): string
	local ok, preferred = pcall(function()
		return (UserInputService :: any).PreferredInput
	end)
	if ok and typeof(preferred) == "EnumItem" then
		if preferred.Name == "Gamepad" or preferred.Name == "MicroGamepad" then
			return "Gamepad"
		elseif preferred.Name == "Touch" then
			return "Touch"
		end
		return "KeyboardMouse"
	end
	local last = UserInputService:GetLastInputType()
	if last.Name:match("^Gamepad") then
		return "Gamepad"
	elseif last == Enum.UserInputType.Touch then
		return "Touch"
	end
	if UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled then
		return "Touch"
	end
	return "KeyboardMouse"
end

local mode = detect()
local listeners: { (string) -> () } = {}

local function refreshMode()
	local now = detect()
	if now ~= mode then
		mode = now
		for _, fn in listeners do
			task.spawn(fn, mode)
		end
	end
end
pcall(function()
	(UserInputService :: any):GetPropertyChangedSignal("PreferredInput"):Connect(refreshMode)
end)
UserInputService.LastInputTypeChanged:Connect(refreshMode)

function H.inputMode(): string
	return mode
end

function H.onInputChanged(fn: (string) -> ())
	table.insert(listeners, fn)
end

-- Console scale -------------------------------------------------------------------------------------------

function H.consoleScale(root: GuiObject): UIScale
	local scale = root:FindFirstChild("ConsoleScale") :: UIScale?
	if not scale then
		local s = Instance.new("UIScale")
		s.Name = "ConsoleScale"
		s.Parent = root
		scale = s
	end
	local s = scale :: UIScale
	-- A TV across the room: a large display played with a gamepad or touch, as Roblox's own interface decides
	-- it (TenFootInterface is being retired). Display size alone would also scale a desktop on a big monitor.
	local function update()
		local large = (GuiService :: any).ViewportDisplaySize == Enum.DisplaySize.Large
		s.Scale = if large and mode ~= "KeyboardMouse" then 1.5 else 1
	end
	update()
	pcall(function()
		(GuiService :: any):GetPropertyChangedSignal("ViewportDisplaySize"):Connect(update)
	end)
	table.insert(listeners, update)
	return s
end

-- Roblox's own interface ----------------------------------------------------------------------------------

-- SetCoreGuiEnabled errors until Roblox's interface has loaded; keep trying for a while.
function H.setCore(kind: Enum.CoreGuiType, enabled: boolean)
	task.spawn(function()
		for _ = 1, 40 do
			if pcall(StarterGui.SetCoreGuiEnabled, StarterGui, kind, enabled) then
				return
			end
			task.wait(0.25)
		end
	end)
end

-- Dialogs -------------------------------------------------------------------------------------------------

export type Dialog = {
	open: () -> (),
	close: () -> (),
	toggle: () -> (),
	isOpen: () -> boolean,
	panel: GuiObject,
	back: () -> (),
}

type DialogOptions = {
	scrim: GuiButton?,
	first: GuiObject?,
	onOpen: (() -> ())?,
	onClose: (() -> ())?,
	onBack: (() -> ())?,
	freeze: boolean?,
	stack: boolean?,
}

local openDialogs: { Dialog } = {}
local frozen: { WalkSpeed: number, JumpHeight: number, JumpPower: number }? = nil

local function humanoid(): Humanoid?
	local character = player.Character
	return character and character:FindFirstChildOfClass("Humanoid") or nil
end

local function setFrozen(on: boolean)
	local hum = humanoid()
	if on and not frozen and hum then
		frozen = { WalkSpeed = hum.WalkSpeed, JumpHeight = hum.JumpHeight, JumpPower = hum.JumpPower }
		hum.WalkSpeed, hum.JumpHeight, hum.JumpPower = 0, 0, 0
	elseif not on and frozen then
		if hum then
			hum.WalkSpeed, hum.JumpHeight, hum.JumpPower = frozen.WalkSpeed, frozen.JumpHeight, frozen.JumpPower
		end
		frozen = nil
	end
end

local function guiOf(obj: Instance): LayerCollector?
	return obj:FindFirstAncestorWhichIsA("LayerCollector")
end

-- Whether `obj` is drawn: it and every GuiObject above it visible, up to an enabled ScreenGui.
local function onScreen(obj: GuiObject): boolean
	local node: Instance? = obj
	while node and not node:IsA("LayerCollector") do
		if node:IsA("GuiObject") and not node.Visible then
			return false
		end
		node = node.Parent
	end
	local g = node :: LayerCollector?
	return g ~= nil and not (g:IsA("ScreenGui") and not g.Enabled)
end

local function firstSelectable(root: Instance): GuiObject?
	local best: GuiObject? = nil
	for _, d in root:GetDescendants() do
		if d:IsA("GuiButton") and d.Selectable and d.Interactable and onScreen(d) then
			if not best or d.AbsolutePosition.Y < best.AbsolutePosition.Y
				or (d.AbsolutePosition.Y == best.AbsolutePosition.Y and d.AbsolutePosition.X < best.AbsolutePosition.X) then
				best = d
			end
		end
	end
	return best
end

-- A dialog for a panel the agent built. The panel's ScreenGui (and the scrim's, when it has its own) are
-- enabled while it's open. The scrim dims the game, frees the mouse and, tapped, closes it; gamepad selection
-- stays in the panel; gamepad B closes it, or calls onBack. Opening one closes any other, unless opts.stack
-- (a confirm over a menu). Give each dialog's panel its own ScreenGui: it's enabled only while open.
function H.dialog(panel: GuiObject, opts: DialogOptions?): Dialog
	local o: DialogOptions = opts or {}
	local isOpen = false
	local openedAt = 0
	local previous: GuiObject? = nil
	local self: Dialog

	panel.SelectionGroup = true
	panel.SelectionBehaviorUp = Enum.SelectionBehavior.Stop
	panel.SelectionBehaviorDown = Enum.SelectionBehavior.Stop
	panel.SelectionBehaviorLeft = Enum.SelectionBehavior.Stop
	panel.SelectionBehaviorRight = Enum.SelectionBehavior.Stop

	-- The scrim always covers the whole screen, top bar included: its ScreenGui ignores the insets and it
	-- fills that ScreenGui, whatever the caller set.
	local scrim = o.scrim
	if scrim then
		scrim.Modal = true
		scrim.AutoButtonColor = false
		scrim.Selectable = false
		if scrim:IsA("TextButton") then
			scrim.Text = ""
		end
		local sg = guiOf(scrim)
		if sg and sg:IsA("ScreenGui") and sg ~= guiOf(panel) then
			sg.ScreenInsets = Enum.ScreenInsets.None
			sg.IgnoreGuiInset = true
		end
		local node: Instance? = scrim
		while node and node:IsA("GuiObject") do
			node.AnchorPoint = Vector2.zero
			node.Position = UDim2.new()
			node.Size = UDim2.fromScale(1, 1)
			node = node.Parent
		end
	end

	local function show(on: boolean)
		local g = guiOf(panel)
		if g and g:IsA("ScreenGui") then
			g.Enabled = on
		end
		panel.Visible = on
		if scrim then
			local sg = guiOf(scrim)
			if sg and sg:IsA("ScreenGui") and sg ~= g then
				sg.Enabled = on
			end
			scrim.Visible = on
		end
	end

	local function close()
		if not isOpen then
			return
		end
		isOpen = false
		show(false)
		local i = table.find(openDialogs, self)
		if i then
			table.remove(openDialogs, i)
		end
		dialogContext.Enabled = #openDialogs > 0
		if GuiService.SelectedObject and GuiService.SelectedObject:IsDescendantOf(panel) then
			GuiService.SelectedObject = if previous and previous:IsDescendantOf(game) then previous else nil
		end
		if #openDialogs == 0 then
			setFrozen(false)
		end
		if o.onClose then
			task.spawn(o.onClose)
		end
	end

	local function open()
		if isOpen then
			return
		end
		if not o.stack then
			for _, other in table.clone(openDialogs) do
				other.close()
			end
		end
		isOpen = true
		openedAt = os.clock()
		previous = GuiService.SelectedObject
		show(true)
		table.insert(openDialogs, self)
		if o.freeze ~= false then
			setFrozen(true)
		end
		dialogContext.Enabled = true
		if mode == "Gamepad" then
			task.defer(function()
				if isOpen then
					-- opts.first (the dialog's primary action) when it can take the selection, else the top-left button.
					local first = o.first
					local usable = first and first:IsA("GuiButton") and first.Selectable and first.Interactable
						and onScreen(first)
					GuiService.SelectedObject = if usable then first else firstSelectable(panel)
				end
			end)
		end
		if o.onOpen then
			task.spawn(o.onOpen)
		end
	end

	if scrim then
		scrim.Activated:Connect(function()
			if isOpen and os.clock() - openedAt > 0.25 and openDialogs[#openDialogs] == self then
				close()
			end
		end)
	end

	self = {
		open = open,
		close = close,
		toggle = function()
			if isOpen then close() else open() end
		end,
		isOpen = function()
			return isOpen
		end,
		panel = panel,
		back = function()
			if o.onBack then
				o.onBack()
			else
				close()
			end
		end,
	}
	show(false)
	return self
end

-- Gamepad B goes back in the top dialog only (UIDialog is enabled only while one is open).
inputAction(dialogContext, "Back", { Enum.KeyCode.ButtonB }).Pressed:Connect(function()
	local top = openDialogs[#openDialogs]
	if top then
		top.back()
	end
end)

function H.anyDialogOpen(): boolean
	return #openDialogs > 0
end

-- Top bar row --------------------------------------------------------------------------------------------

-- Keeps the top-bar strip's row from overflowing it. `row` is the agent's frame in a TopbarSafeInsets ScreenGui,
-- with a horizontal UIListLayout; `overflow` is the agent's frame just under the bar (with its own layout).
-- While the row's content is wider than the row, the part with the highest LayoutOrder not in opts.keep moves
-- to `overflow`; parts move back, in order, once they fit again. Checked when either size changes.
function H.topBarRow(row: GuiObject, overflow: GuiObject, opts: { keep: { GuiObject }?, right: GuiObject? }?)
	local keep = (opts and opts.keep) or {}
	-- Buttons (LayoutOrder above 50, right of the spacer) move to `right` when given, so they stay on the right
	-- under the bar instead of joining the readouts on the left.
	local right = opts and opts.right
	local layout = row:FindFirstChildWhichIsA("UIListLayout")
	-- The strip is always Roblox's top bar beside its buttons: the row's ScreenGui takes TopbarSafeInsets (set
	-- alone; IgnoreGuiInset is the old switch for the same property and would reset it), the row fills it, and
	-- without padding of its own it gets the padding that lines its parts up with Roblox's buttons.
	local gui = guiOf(row)
	if gui and gui:IsA("ScreenGui") then
		gui.ScreenInsets = Enum.ScreenInsets.TopbarSafeInsets
	end
	-- Padding the agent gave the row or a frame around it already lines the row up; only a strip with none
	-- gets the padding that lines its parts up with Roblox's buttons.
	local padded = false
	local node: Instance? = row
	while node and node:IsA("GuiObject") do
		if node:FindFirstChildWhichIsA("UIPadding") then
			padded = true
		end
		node = node.Parent
	end
	if not padded then
		local pad = Instance.new("UIPadding")
		pad.PaddingTop, pad.PaddingBottom = UDim.new(0, 12), UDim.new(0, 2)
		pad.PaddingLeft, pad.PaddingRight = UDim.new(0, 12), UDim.new(0, 12)
		pad.Parent = row
	end
	local moved: { GuiObject } = {}
	local busy, again = false, false
	local function width(): number
		local pad = row:FindFirstChildWhichIsA("UIPadding")
		local w = row.AbsoluteSize.X
		if pad then
			w -= pad.PaddingLeft.Offset + pad.PaddingRight.Offset + (pad.PaddingLeft.Scale + pad.PaddingRight.Scale) * row.AbsoluteSize.X
		end
		return w
	end
	local function parts(): { GuiObject }
		local list = {}
		for _, c in row:GetChildren() do
			-- A spacer that fills the row (a UIFlexItem) pushes settings to the right end; it never moves, and
			-- neither does a part marked KeepInTopBar (settings).
			if c:IsA("GuiObject") and c.Visible and not table.find(keep, c) and not c:FindFirstChildWhichIsA("UIFlexItem")
				and not c:GetAttribute("KeepInTopBar") then
				table.insert(list, c)
			end
		end
		table.sort(list, function(a, b)
			return a.LayoutOrder > b.LayoutOrder
		end)
		return list
	end
	local fit: () -> ()
	fit = function()
		if not layout or row.AbsoluteSize.X <= 0 then
			return
		end
		-- A rotation changes the size several times; one that lands mid-fit runs again after it, so the row
		-- always ends fitted to its final width.
		if busy then
			again = true
			return
		end
		busy = true
		-- Bring parts back first (lowest order first), then push out again while too wide.
		table.sort(moved, function(a, b)
			return a.LayoutOrder < b.LayoutOrder
		end)
		for _ = 1, #moved do
			local back = table.remove(moved, 1) :: GuiObject
			back.Parent = row
		end
		task.defer(function()
			for _ = 1, 20 do
				if layout.AbsoluteContentSize.X <= width() + 1 then
					break
				end
				local out = parts()[1]
				if not out then
					break
				end
				out.Parent = if right and out.LayoutOrder > 50 then right else overflow
				table.insert(moved, out)
				task.wait()
			end
			-- One more frame, so the layout's response to this fit's own moves lands while busy and is ignored.
			task.wait()
			busy = false
			if again then
				again = false
				fit()
			end
		end)
	end
	row:GetPropertyChangedSignal("AbsoluteSize"):Connect(fit)
	workspace.CurrentCamera:GetPropertyChangedSignal("ViewportSize"):Connect(fit)
	-- The content changing without the row resizing (a value that grows, a hint that appears, a part added or
	-- removed) refits too; while a fit is moving parts these are its own changes, so they are ignored.
	local function contentChanged()
		if not busy then
			fit()
		end
	end
	if layout then
		layout:GetPropertyChangedSignal("AbsoluteContentSize"):Connect(contentChanged)
	end
	row.ChildAdded:Connect(contentChanged)
	row.ChildRemoved:Connect(contentChanged)
	task.defer(fit)
end

-- The top-bar strip, made ready: a TopbarSafeInsets ScreenGui (linked to `sheet`), a row lined up with
-- Roblox's buttons, and a spacer at LayoutOrder 50 that pushes later parts to the screen's right edge. Put
-- readouts in `strip.row` with LayoutOrder 1-49 and buttons 51-99, settings last with
-- `settingsButton:SetAttribute("KeepInTopBar", true)`. With `underBar` (your frame at the top left of the HUD),
-- parts that don't fit move under the bar and back, as topBarRow does: readouts to `underBar`, buttons to a
-- right-aligned group at the same height on the right (`opts.underBarRight`, or one made here), so each keeps
-- its side.
local function rightGroup(underBar: GuiObject): GuiObject
	local gui = guiOf(underBar)
	local group = Instance.new("Frame")
	group.Name = "UnderBarRight"
	group.BackgroundTransparency = 1
	group.AnchorPoint = Vector2.new(1, 0)
	-- The right half under the bar, so its buttons wrap to a second line rather than growing left over the
	-- readouts in underBar.
	group.AutomaticSize = Enum.AutomaticSize.Y
	group.Size = UDim2.new(0.5, -18, 0, 0)
	local list = Instance.new("UIListLayout")
	list.FillDirection = Enum.FillDirection.Horizontal
	list.HorizontalAlignment = Enum.HorizontalAlignment.Right
	list.SortOrder = Enum.SortOrder.LayoutOrder
	list.Padding = UDim.new(0, 8)
	list.Wraps = true
	list.Parent = group
	local function place()
		if not gui then
			return
		end
		local top = underBar.AbsolutePosition.Y - (gui :: any).AbsolutePosition.Y
		group.Position = UDim2.new(1, -12, 0, top)
	end
	underBar:GetPropertyChangedSignal("AbsolutePosition"):Connect(place)
	group.Parent = gui or underBar.Parent
	place()
	return group
end

function H.topBar(sheet: StyleSheet?, underBar: GuiObject?, opts: { displayOrder: number?, underBarRight: GuiObject? }?)
	local gui = Instance.new("ScreenGui")
	gui.Name = "TopBar"
	gui.ResetOnSpawn = false
	gui.DisplayOrder = (opts and opts.displayOrder) or 5
	gui.ScreenInsets = Enum.ScreenInsets.TopbarSafeInsets
	local linked = sheet or currentSheet
	if linked then
		local link = Instance.new("StyleLink")
		link.StyleSheet = linked
		link.Parent = gui
	end
	local row = Instance.new("Frame")
	row.Name = "Row"
	row.Size = UDim2.fromScale(1, 1)
	row.BackgroundTransparency = 1
	row.Parent = gui
	local pad = Instance.new("UIPadding")
	pad.PaddingTop, pad.PaddingBottom = UDim.new(0, 12), UDim.new(0, 2)
	pad.PaddingLeft, pad.PaddingRight = UDim.new(0, 12), UDim.new(0, 12)
	pad.Parent = row
	local layout = Instance.new("UIListLayout")
	layout.FillDirection = Enum.FillDirection.Horizontal
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.VerticalAlignment = Enum.VerticalAlignment.Top
	layout.Padding = UDim.new(0, 8)
	layout.Parent = row
	local spacer = Instance.new("Frame")
	spacer.Name = "Spacer"
	spacer.BackgroundTransparency = 1
	spacer.Size = UDim2.fromOffset(0, 44)
	spacer.LayoutOrder = 50
	local flex = Instance.new("UIFlexItem")
	flex.FlexMode = Enum.UIFlexMode.Fill
	flex.Parent = spacer
	spacer.Parent = row
	gui.Parent = player:WaitForChild("PlayerGui")
	local right = nil
	if underBar then
		right = (opts and opts.underBarRight) or rightGroup(underBar)
		H.topBarRow(row, underBar, { right = right })
	end
	return { gui = gui, row = row, spacer = spacer, underBarRight = right }
end

-- Icons ---------------------------------------------------------------------------------------------------

-- A Builder Icons icon as a TextLabel tagged "Icon" (so the StyleSheet colors it): square, `size` px (24 by
-- default), never truncated or scaled; `filled` draws the filled glyph (Bold) instead of the outline (Regular).
-- A Builder Icons name is drawn as one glyph, but Roblox measures the word first, so a box narrower than the
-- word truncates it to "..." unless TextTruncate is None.
function H.icon(name: string, size: number?, parent: Instance?, filled: boolean?): TextLabel
	local px = size or 24
	local label = Instance.new("TextLabel")
	label.Name = "Icon"
	label.Text = name
	label.FontFace = Font.new(ICON_FONT, if filled then Enum.FontWeight.Bold else Enum.FontWeight.Regular)
	label.TextSize = px
	label.TextScaled = false
	label.TextTruncate = Enum.TextTruncate.None
	label.TextWrapped = false
	label.BackgroundTransparency = 1
	label.Size = UDim2.fromOffset(px, px)
	label:AddTag("Icon")
	if parent then
		label.Parent = parent
	end
	return label
end

-- Touch controls ------------------------------------------------------------------------------------------

-- Where the touch controls are right now (the thumbstick, Jump and the input action slots' buttons), as
-- screen rectangles { x, y, w, h, name }; empty without touch controls. Keep HUD parts out of them.
--
-- The dynamic thumbstick's frame is its whole activation area (about 40% of the screen's width by two thirds of
-- its height in landscape), not where the stick is, so it doesn't count. Its zone is its ring
-- (ThumbstickStart, which rests near the corner and moves to where the player touches) out to the screen's left
-- and bottom edges, with half a ring's room for the thumb beyond it. The full-size buttons inside the thumbstick
-- frames that capture touches (*UIModifier) and the stick's moving parts don't count either.
function H.touchZones(): { { x: number, y: number, w: number, h: number, name: string } }
	local zones = {}
	local touch = player:FindFirstChildOfClass("PlayerGui") and player.PlayerGui:FindFirstChild("TouchGui")
	if not touch then
		return zones
	end
	for _, d in touch:GetDescendants() do
		if not d:IsA("GuiObject") or d.AbsoluteSize.X <= 20 or d.AbsolutePosition.X < 0 or not onScreen(d) then
			continue
		end
		local name = d.Name
		if name == "ThumbstickStart" then
			local frame = d.Parent
			local p, s = d.AbsolutePosition, d.AbsoluteSize
			local room = s.X / 2
			local left, bottom = 0, p.Y + s.Y + room
			if frame and frame:IsA("GuiObject") then
				left = frame.AbsolutePosition.X
				bottom = frame.AbsolutePosition.Y + frame.AbsoluteSize.Y
			end
			local top = p.Y - room
			table.insert(zones, { x = left, y = top, w = p.X + s.X + room - left, h = bottom - top, name = "Thumbstick" })
		elseif name == "DynamicThumbstickFrame" or name:find("UIModifier") or name:find("^Thumbstick") then
			continue
		elseif d:IsA("GuiButton") or name:find("ThumbstickFrame") then
			table.insert(zones, { x = d.AbsolutePosition.X, y = d.AbsolutePosition.Y, w = d.AbsoluteSize.X, h = d.AbsoluteSize.Y, name = name })
		end
	end
	return zones
end

-- Shortcuts -----------------------------------------------------------------------------------------------

local KEY_NAMES: { [string]: string } = {
	One = "1", Two = "2", Three = "3", Four = "4", Five = "5", Six = "6", Seven = "7", Eight = "8", Nine = "9", Zero = "0",
	Return = "Enter", LeftShift = "Shift", Backspace = "Bksp",
}
-- Builder Icons glyph names for gamepad buttons, for a hint label in that font.
local PAD_GLYPHS: { [string]: string } = {
	ButtonA = "xbox-a", ButtonB = "xbox-b", ButtonX = "xbox-x", ButtonY = "xbox-y",
	ButtonL1 = "xbox-lb", ButtonR1 = "xbox-rb", ButtonL2 = "xbox-lt", ButtonR2 = "xbox-rt",
	ButtonSelect = "xbox-view", ButtonStart = "xbox-menu",
	DPadUp = "xbox-dpad-up", DPadDown = "xbox-dpad-down", DPadLeft = "xbox-dpad-left", DPadRight = "xbox-dpad-right",
}

local function reachable(button: GuiObject): boolean
	if not button:IsDescendantOf(player:FindFirstChildOfClass("PlayerGui") or game) then
		return false
	end
	-- A disabled button (Interactable false, the sheet's :NonInteractable state) takes no shortcut either.
	if not button.Interactable or not onScreen(button) then
		return false
	end
	local top = openDialogs[#openDialogs]
	if top and not button:IsDescendantOf(top.panel) then
		return false
	end
	return true
end

type ShortcutOptions = { key: Enum.KeyCode?, gamepad: Enum.KeyCode?, hint: TextLabel? }

-- Calls fn when the button is activated, or on its key or gamepad button while it's on screen and no dialog
-- covers it. A hint label shows the key with a keyboard and the gamepad button's glyph with a gamepad (an icon
-- of its own inside the hint, so the hint's font stays the sheet's), and hides on touch.
-- Every action in UIShortcuts with the test for when it applies (`live`) and when it's gone for good (`gone`).
local shortcuts: { { action: InputAction, live: () -> boolean, gone: () -> boolean } } = {}
local syncing = false

-- Keeps each action enabled only while it applies, so the sinking UIShortcuts context takes a key only for a
-- button the player can use, and every other key reaches gameplay.
local function syncShortcuts()
	for i = #shortcuts, 1, -1 do
		local entry = shortcuts[i]
		if entry.gone() then
			entry.action:Destroy()
			table.remove(shortcuts, i)
		else
			local on = entry.live()
			if entry.action.Enabled ~= on then
				entry.action.Enabled = on
			end
		end
	end
end

local function track(action: InputAction, live: () -> boolean, gone: () -> boolean)
	action.Enabled = live()
	table.insert(shortcuts, { action = action, live = live, gone = gone })
	if not syncing then
		syncing = true
		game:GetService("RunService").Heartbeat:Connect(syncShortcuts)
	end
end

function H.shortcut(button: GuiButton, opts: ShortcutOptions, fn: () -> ())
	button.Activated:Connect(fn)
	-- Gamepad A presses the selected button and is Jump, so it is never a shortcut: bound here, one press would
	-- run this button's action as well as the selected one's (or this one's twice).
	local gamepad = if opts.gamepad == Enum.KeyCode.ButtonA then nil else opts.gamepad
	local hint = opts.hint
	local glyph: TextLabel? = nil
	if hint and gamepad then
		glyph = H.icon(PAD_GLYPHS[gamepad.Name] or gamepad.Name, 18, hint, true)
	end
	local function showHint()
		if not hint then
			return
		end
		if mode == "KeyboardMouse" and opts.key then
			hint.Text = KEY_NAMES[opts.key.Name] or opts.key.Name
			if glyph then
				glyph.Visible = false
			end
			hint.Visible = true
		elseif mode == "Gamepad" and glyph then
			hint.Text = ""
			glyph.Visible = true
			hint.Visible = true
		else
			hint.Visible = false
		end
	end
	showHint()
	H.onInputChanged(showHint)
	-- The key and gamepad button as an InputAction in UIShortcuts; enabled only while the button is reachable.
	local action = inputAction(shortcutContext, button.Name .. "Shortcut", { opts.key, gamepad })
	action.Pressed:Connect(function()
		if reachable(button) then
			fn()
		end
	end)
	track(action, function()
		return reachable(button)
	end, function()
		return button.Parent == nil
	end)
end

-- Item bar ------------------------------------------------------------------------------------------------

export type ItemBar = {
	setCount: (tool: Tool, text: string?) -> (),
	slotFor: (tool: Tool) -> GuiObject?,
}

local NUMBER_KEYS = {
	Enum.KeyCode.One, Enum.KeyCode.Two, Enum.KeyCode.Three, Enum.KeyCode.Four, Enum.KeyCode.Five,
	Enum.KeyCode.Six, Enum.KeyCode.Seven, Enum.KeyCode.Eight, Enum.KeyCode.Nine, Enum.KeyCode.Zero,
}

-- The game's item bar for the player's Tools, replacing Roblox's backpack bar. `frame` is the agent's bar
-- (with its own layout); `template` is one styled slot (a GuiButton, parented anywhere or nowhere), cloned per
-- Tool. Children the template may have, filled in when present: "Key" (the number), "Name" (the tool's name),
-- "Icon" (an ImageLabel, the tool's TextureId), "Count" (set with setCount). The equipped slot is tagged
-- "Equipped" for the StyleSheet. Number keys equip, D-pad left and right step through them on a gamepad (LB and
-- RB are gameplay's: sprint and the secondary ability).
function H.itemBar(frame: GuiObject, template: GuiButton): ItemBar
	H.setCore(Enum.CoreGuiType.Backpack, false)
	template.Parent = nil
	local slots: { [Tool]: GuiButton } = {}
	local order: { Tool } = {}
	local counts: { [Tool]: string } = {}

	local function character(): Model?
		return player.Character
	end
	local function equipped(): Tool?
		local c = character()
		return c and c:FindFirstChildOfClass("Tool") or nil
	end
	local function toggle(tool: Tool)
		local hum = humanoid()
		if not hum then
			return
		end
		if equipped() == tool then
			hum:UnequipTools()
		else
			hum:EquipTool(tool)
		end
	end

	local function refresh()
		local backpack = player:FindFirstChildOfClass("Backpack")
		local present: { Tool } = {}
		for _, holder in { backpack, character() } do
			if holder then
				for _, t in holder:GetChildren() do
					if t:IsA("Tool") then
						table.insert(present, t)
					end
				end
			end
		end
		for tool, slot in slots do
			if not table.find(present, tool) then
				slot:Destroy()
				slots[tool] = nil
				local i = table.find(order, tool)
				if i then
					table.remove(order, i)
				end
			end
		end
		for _, tool in present do
			if not slots[tool] then
				table.insert(order, tool)
				local slot = template:Clone()
				slot.Activated:Connect(function()
					toggle(tool)
				end)
				slots[tool] = slot
			end
		end
		local now = equipped()
		for i, tool in order do
			local slot = slots[tool]
			slot.LayoutOrder = i
			slot.Name = "Slot" .. i
			local key = slot:FindFirstChild("Key")
			if key and key:IsA("TextLabel") then
				key.Text = if i <= 10 then tostring(i % 10) else ""
				key.Visible = mode == "KeyboardMouse"
			end
			local name = slot:FindFirstChild("Name")
			if name and name:IsA("TextLabel") then
				name.Text = tool.Name
			end
			local icon = slot:FindFirstChild("Icon")
			if icon and icon:IsA("ImageLabel") and tool.TextureId ~= "" then
				icon.Image = tool.TextureId
			end
			local count = slot:FindFirstChild("Count")
			if count and count:IsA("TextLabel") then
				count.Text = counts[tool] or ""
				count.Visible = counts[tool] ~= nil
			end
			if tool == now then
				slot:AddTag("Equipped")
			else
				slot:RemoveTag("Equipped")
			end
			slot.Parent = frame
		end
	end

	local function watch(holder: Instance?)
		if holder then
			holder.ChildAdded:Connect(function()
				task.defer(refresh)
			end)
			holder.ChildRemoved:Connect(function()
				task.defer(refresh)
			end)
		end
	end
	watch(player:FindFirstChildOfClass("Backpack") or player:WaitForChild("Backpack", 10))
	watch(player.Character)
	player.CharacterAdded:Connect(function(c)
		watch(c)
		local b = player:WaitForChild("Backpack", 10)
		watch(b)
		task.defer(refresh)
	end)
	H.onInputChanged(refresh)

	-- Number keys pick a slot; D-pad left and right step through them. InputActions in UIShortcuts, enabled only
	-- while no dialog is open and the bar has slots, so they sink nothing otherwise.
	local function barGone(): boolean
		return frame.Parent == nil
	end
	for i, code in NUMBER_KEYS do
		local slotAction = inputAction(shortcutContext, "ItemSlot" .. i, { code })
		slotAction.Pressed:Connect(function()
			if not H.anyDialogOpen() and order[i] then
				toggle(order[i])
			end
		end)
		track(slotAction, function()
			return not H.anyDialogOpen() and order[i] ~= nil
		end, barGone)
	end
	local function step(dir: number)
		if H.anyDialogOpen() or #order == 0 then
			return
		end
		local current = table.find(order, equipped() :: any) or 0
		local nextIndex = ((current - 1 + dir) % #order) + 1
		if current == 0 then
			nextIndex = if dir > 0 then 1 else #order
		end
		toggle(order[nextIndex])
	end
	local function canStep(): boolean
		return not H.anyDialogOpen() and #order > 0
	end
	local nextAction = inputAction(shortcutContext, "ItemNext", { Enum.KeyCode.DPadRight })
	nextAction.Pressed:Connect(function()
		step(1)
	end)
	track(nextAction, canStep, barGone)
	local previousAction = inputAction(shortcutContext, "ItemPrevious", { Enum.KeyCode.DPadLeft })
	previousAction.Pressed:Connect(function()
		step(-1)
	end)
	track(previousAction, canStep, barGone)
	refresh()

	return {
		setCount = function(tool: Tool, text: string?)
			counts[tool] = text
			refresh()
		end,
		slotFor = function(tool: Tool): GuiObject?
			return slots[tool]
		end,
	}
end

-- Building parts ------------------------------------------------------------------------------------------

-- The parts every screen is made of, with their structure (name, tags, layout, size to content) and nothing
-- the StyleSheet styles: a property set on an instance wins over the sheet, so these never set a color, font,
-- transparency or text size.

local function addTags(obj: Instance, tags: (string | { string })?)
	if typeof(tags) == "string" then
		obj:AddTag(tags)
	elseif typeof(tags) == "table" then
		for _, t in tags do
			obj:AddTag(t)
		end
	end
end

-- Instance.new with its name, tags (one or a list) and properties set, parented last.
function H.new(class: string, name: string, parent: Instance?, tags: (string | { string })?, props: { [string]: any }?): any
	local obj = Instance.new(class :: any)
	obj.Name = name
	addTags(obj, tags)
	if props then
		for k, v in props do
			(obj :: any)[k] = v
		end
	end
	if parent then
		obj.Parent = parent
	end
	return obj
end

-- The game's one StyleSheet, parented to ReplicatedStorage before any rule (a sheet with no parent styles
-- nothing), with each token set as an attribute that rules read as "$Name". Called again with the same name, it
-- returns that sheet with the tokens added, so screens already linked to it keep their look.
function H.sheet(name: string, tokens: { [string]: any }?): StyleSheet
	local rs = game:GetService("ReplicatedStorage")
	local sheet = currentSheet
	if not sheet or sheet.Name ~= name or sheet.Parent ~= rs then
		local old = rs:FindFirstChild(name)
		if old and old:IsA("StyleSheet") then
			old:Destroy()
		end
		sheet = Instance.new("StyleSheet")
		sheet.Name = name
		sheet.Parent = rs
	end
	local s = sheet :: StyleSheet
	for k, v in tokens or {} do
		s:SetAttribute(k, v)
	end
	currentSheet = s
	return s
end

-- A StyleRule under a sheet or another rule. A rule nested under a rule with a child (">") or state (":")
-- selector gets Priority 1 unless given one, so a general rule made after it can't undo it.
function H.rule(parent: Instance, selector: string, props: { [string]: any }, priority: number?): StyleRule
	local r = Instance.new("StyleRule")
	r.Selector = selector
	local nestedState = parent:IsA("StyleRule") and (selector:sub(1, 1) == ">" or selector:match("^:[^:]") ~= nil)
	r.Priority = priority or (if nestedState then 1 else 0)
	r.Parent = parent
	r:SetProperties(props)
	return r
end

-- A "::UIPadding" rule under `rule`, the same on every side: a number of px, a UDim, or a "$Token".
function H.pad(rule: StyleRule, amount: number | UDim | string): StyleRule
	local v: any = if typeof(amount) == "number" then UDim.new(0, amount) else amount
	return H.rule(rule, "::UIPadding", { PaddingTop = v, PaddingBottom = v, PaddingLeft = v, PaddingRight = v })
end

-- A UIListLayout in `parent`, sorted by LayoutOrder, `gap` px apart (8 by default); a horizontal one centers
-- its parts vertically.
function H.list(parent: Instance, horizontal: boolean?, gap: number?): UIListLayout
	local layout = Instance.new("UIListLayout")
	layout.Name = "List"
	layout.FillDirection = if horizontal then Enum.FillDirection.Horizontal else Enum.FillDirection.Vertical
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Padding = UDim.new(0, gap or 8)
	if horizontal then
		layout.VerticalAlignment = Enum.VerticalAlignment.Center
	end
	layout.Parent = parent
	return layout
end

-- A ScreenGui in the player's PlayerGui that survives respawn, inside `insets` (CoreUISafeInsets by default;
-- None for a scrim or a crosshair) and linked to `sheet` (the one H.sheet made by default).
function H.screen(name: string, displayOrder: number?, insets: Enum.ScreenInsets?, sheet: StyleSheet?): ScreenGui
	local gui = Instance.new("ScreenGui")
	gui.Name = name
	gui.ResetOnSpawn = false
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.DisplayOrder = displayOrder or 0
	gui.ScreenInsets = insets or Enum.ScreenInsets.CoreUISafeInsets
	local linked = sheet or currentSheet
	if linked then
		local link = Instance.new("StyleLink")
		link.StyleSheet = linked
		link.Parent = gui
	end
	gui.Parent = player:WaitForChild("PlayerGui")
	return gui
end

type LabelOptions = { tag: (string | { string })?, order: number?, wrap: number? }

-- A TextLabel sized to its text, tagged "Word" unless `opts.tag` says otherwise. `opts.wrap` is a width in px
-- past which the text wraps onto more lines instead of growing wider.
function H.label(parent: Instance?, name: string, text: string, opts: LabelOptions?): TextLabel
	local o: LabelOptions = opts or {}
	local label = H.new("TextLabel", name, nil, o.tag or "Word") :: TextLabel
	label.Text = text
	label.Size = UDim2.new()
	label.AutomaticSize = Enum.AutomaticSize.XY
	label.TextXAlignment = Enum.TextXAlignment.Left
	label.LayoutOrder = o.order or 0
	if o.wrap then
		label.TextWrapped = true
		local cap = Instance.new("UISizeConstraint")
		cap.MaxSize = Vector2.new(o.wrap, math.huge)
		cap.Parent = label
	end
	label.Parent = parent
	return label
end

type ButtonOptions = {
	text: string?,
	icon: string?,
	filled: boolean?,
	tag: (string | { string })?,
	order: number?,
	height: number?,
	key: Enum.KeyCode?,
	gamepad: Enum.KeyCode?,
	onPress: (() -> ())?,
}

-- A TextButton holding its icon, its word and a hint, side by side and as wide as they are (`height` px tall,
-- 48 by default, and never narrower than it is tall, so an icon alone is a square touch target), tagged `opts.tag` ("Button" by default). With `opts.key` or `opts.gamepad` it is wired with
-- H.shortcut and its hint shows the key; otherwise `opts.onPress` runs on a press and the hint stays hidden.
-- Returns the button, its hint and its word.
function H.button(parent: Instance?, name: string, opts: ButtonOptions): (TextButton, TextLabel, TextLabel?)
	local button = H.new("TextButton", name, nil, opts.tag or "Button") :: TextButton
	button.Text = ""
	button.Size = UDim2.fromOffset(0, opts.height or 48)
	button.AutomaticSize = Enum.AutomaticSize.X
	button.Selectable = true
	button.LayoutOrder = opts.order or 0
	local min = Instance.new("UISizeConstraint")
	min.MinSize = Vector2.new(opts.height or 48, opts.height or 48)
	min.Parent = button
	H.list(button, true, 8).HorizontalAlignment = Enum.HorizontalAlignment.Center
	if opts.icon then
		H.icon(opts.icon, 22, button, opts.filled).LayoutOrder = 1
	end
	local word = if opts.text and opts.text ~= "" then H.label(button, "Word", opts.text, { order = 2 }) else nil
	local hint = H.label(button, "Hint", "", { tag = "Hint", order = 3 })
	hint.Visible = false
	button.Parent = parent
	if opts.key or opts.gamepad then
		H.shortcut(button, { key = opts.key, gamepad = opts.gamepad, hint = hint }, opts.onPress or function() end)
	elseif opts.onPress then
		button.Activated:Connect(opts.onPress)
	end
	return button, hint, word
end

type ChipOptions = { icon: string?, filled: boolean?, text: string?, tag: (string | { string })?, order: number? }

-- A readout chip for the top-bar strip or the HUD: a frame 44 px tall (the height of Roblox's buttons) and as
-- wide as its icon and value, tagged `opts.tag` ("Chip" by default); the value is tagged "Value". Returns the
-- chip and its value label.
function H.chip(parent: Instance?, name: string, opts: ChipOptions): (Frame, TextLabel)
	local chip = H.new("Frame", name, nil, opts.tag or "Chip") :: Frame
	chip.Size = UDim2.fromOffset(0, 44)
	chip.AutomaticSize = Enum.AutomaticSize.X
	chip.LayoutOrder = opts.order or 0
	H.list(chip, true, 8)
	if opts.icon then
		H.icon(opts.icon, 22, chip, opts.filled).LayoutOrder = 1
	end
	local value = H.label(chip, "Value", opts.text or "", { tag = "Value", order = 2 })
	chip.Parent = parent
	return chip, value
end

local function coversTouch(p: Vector2, s: Vector2): boolean
	for _, z in H.touchZones() do
		if p.X < z.x + z.w and p.X + s.X > z.x and p.Y < z.y + z.h and p.Y + s.Y > z.y then
			return true
		end
	end
	return false
end

-- Whether `obj`'s rectangle covers any touch control on screen now (always false without touch controls). A
-- hidden part keeps its rectangle, so it reads the same hidden or shown.
function H.overlapsTouch(obj: GuiObject): boolean
	return coversTouch(obj.AbsolutePosition, obj.AbsoluteSize)
end

-- Calls onOverlap(true) when `obj` starts covering a touch control and onOverlap(false) when it stops, so the
-- HUD can hide, shrink or move that part. Once it overlaps, it is judged by the rectangle it had then, not the
-- one the callback gave it, so shrinking or moving it never makes it flip back and forth; it is measured afresh
-- when the screen turns or resizes (shown at full size first), and the touch controls are checked every second
-- while they're up, since they load and move on their own. Called once with the current state right away.
function H.keepClearOfTouch(obj: GuiObject, onOverlap: (boolean) -> ())
	local over: boolean? = nil
	local heldPosition, heldSize = Vector2.zero, Vector2.zero
	local function check()
		local p, s = obj.AbsolutePosition, obj.AbsoluteSize
		if over then
			p, s = heldPosition, heldSize
		end
		local now = coversTouch(p, s)
		if now ~= over then
			over = now
			if now then
				heldPosition, heldSize = obj.AbsolutePosition, obj.AbsoluteSize
			end
			task.spawn(onOverlap, now)
		end
	end
	local function remeasure()
		if over then
			over = false
			task.spawn(onOverlap, false)
		end
		task.defer(function()
			task.wait()
			check()
		end)
	end
	local function moved()
		if not over then
			check()
		end
	end
	obj:GetPropertyChangedSignal("AbsolutePosition"):Connect(moved)
	obj:GetPropertyChangedSignal("AbsoluteSize"):Connect(moved)
	workspace.CurrentCamera:GetPropertyChangedSignal("ViewportSize"):Connect(remeasure)
	H.onInputChanged(check)
	task.spawn(function()
		while obj.Parent do
			if mode == "Touch" or over then
				check()
			end
			task.wait(1)
		end
	end)
	task.defer(check)
end

return H
