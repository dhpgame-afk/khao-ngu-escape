--!strict
-- ButtonSettings: เมนูปรับแต่งปุ่มบนหน้าจอ (ทำเพื่อมือถือเป็นหลัก)
-- กดปุ่ม "ปรับปุ่ม" → โหมดแก้ไข: ลากปุ่มย้ายตำแหน่ง · แตะเลือกปุ่มแล้วกด + / − ปรับขนาด · รีเซ็ตกลับค่าเดิม
-- ตำแหน่ง/ขนาดที่ตั้งไว้บันทึกผ่าน PlayerData (remote SaveUiLayout) และโหลดกลับจาก DataChanged/GetMyData

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.Shared.Config)
local Hud = require(script.Parent.Hud)

local ButtonSettings = {}

local remotes = ReplicatedStorage:WaitForChild("Remotes")
local saveLayoutEvent = remotes:WaitForChild("SaveUiLayout") :: RemoteEvent

local FONT = Enum.Font.GothamBold
local DARK = Color3.fromRGB(25, 28, 33)
local WHITE = Color3.fromRGB(255, 255, 255)
local ACCENT = Color3.fromRGB(230, 160, 40)

type Def = {
	label: string, -- ป้ายชื่อปุ่มในโหมดแก้ไข
	resizable: boolean, -- ปรับขนาดได้ไหม (แถบอาวุธย้ายได้อย่างเดียว)
}

-- ปุ่มที่ปรับตำแหน่งได้ทั้งหมด (ชื่อต้องตรงกับชื่อ Instance ของปุ่ม และตรงกับ Config.UiLayout.ButtonNames)
-- Map = ปุ่มแผนที่ (NavMap สร้างใน CombatRoot) · CallFriend = ปุ่มโทรเรียกเพื่อน (RescueUi สร้างใน CombatRoot · โชว์เฉพาะตอนมีเพื่อนตายรอ) · Jump = ปุ่มกระโดด (Hud สร้างนอก CombatRoot เพื่อให้เห็นในห้องรอ)
local DEFS: { [string]: Def } = {
	Fire = { label = "ยิง", resizable = true },
	Aim = { label = "เล็ง", resizable = true },
	Reload = { label = "เปลี่ยนแม็ก", resizable = true },
	Context = { label = "ตามสถานการณ์", resizable = true },
	Eat = { label = "กินขนม", resizable = true },
	Drop = { label = "วางของ", resizable = true },
	SlotBar = { label = "แถบอาวุธ 1·2·3", resizable = false },
	Map = { label = "แผนที่", resizable = true },
	Jump = { label = "กระโดด", resizable = true },
	CallFriend = { label = "โทรเรียกเพื่อน", resizable = true },
}

-- ค่าเริ่มต้นตาม Hud.create (ใช้กับปุ่มรีเซ็ต)
local DEFAULTS: { [string]: { x: number, y: number, s: number? } } = {
	Fire = { x = 0.76, y = 0.66, s = 0.26 },
	Aim = { x = 0.60, y = 0.80, s = 0.17 },
	Reload = { x = 0.62, y = 0.58, s = 0.17 },
	Context = { x = 0.92, y = 0.40, s = 0.17 },
	Eat = { x = 0.92, y = 0.25, s = 0.12 },
	Drop = { x = 0.92, y = 0.56, s = 0.13 },
	SlotBar = { x = 0.40, y = 0.98 },
	Map = { x = Config.NavMap.ButtonCenter.X, y = Config.NavMap.ButtonCenter.Y, s = Config.NavMap.ButtonSize },
	Jump = { x = Config.Hud.JumpButtonCenter.X, y = Config.Hud.JumpButtonCenter.Y, s = Config.Hud.JumpButtonSize },
	CallFriend = {
		x = Config.Hud.CallButtonCenter.X,
		y = Config.Hud.CallButtonCenter.Y,
		s = Config.Hud.CallButtonSize,
	},
}

local currentGui: ScreenGui? = nil
local editing = false

local function findButton(name: string): GuiObject?
	local gui = currentGui
	if gui == nil then
		return nil
	end
	-- ปุ่มส่วนใหญ่อยู่ใน CombatRoot · ปุ่มกระโดด (Jump) อยู่ตรงใต้ gui เพราะต้องเห็นในห้องรอที่ CombatRoot ถูกซ่อน
	local root = gui:FindFirstChild("CombatRoot")
	local inst = if root ~= nil then root:FindFirstChild(name) else nil
	if inst == nil then
		inst = gui:FindFirstChild(name)
	end
	if inst ~= nil and inst:IsA("GuiObject") then
		return inst
	end
	return nil
end

local function clamp01(v: number): number
	return math.clamp(v, 0.02, 0.98)
end

-- ใช้ตำแหน่ง/ขนาดที่เซฟไว้ (มาจาก payload ของ PlayerData)
local function applySavedLayout(payload: any)
	if editing or type(payload) ~= "table" then
		return
	end
	local layout = (payload :: { [string]: any }).uiLayout
	if type(layout) ~= "table" then
		return
	end
	for name, def in DEFS do
		local entry = (layout :: { [string]: any })[name]
		if type(entry) == "table" then
			local button = findButton(name)
			if button ~= nil then
				local e = entry :: { [string]: any }
				local x = e.x
				local y = e.y
				if type(x) == "number" and type(y) == "number" then
					button.Position = UDim2.fromScale(clamp01(x), clamp01(y))
				end
				if def.resizable then
					local s = e.s
					if type(s) == "number" then
						local size = math.clamp(s, 0.06, 0.45)
						button.Size = UDim2.fromScale(size, size)
					end
				end
			end
		end
	end
end

export type Api = {
	onData: (payload: any) -> (),
}

function ButtonSettings.start(hud: Hud.Refs): Api
	local gui = hud.gui
	currentGui = gui

	-- ===== ปุ่มเปิดเมนู (มุมซ้าย ใต้แถบเลือด) =====
	-- อยู่ใน CombatRoot (ซ่อนเองตอนอยู่ห้องรอ) และซ่อนตอนล้ม/ตายด้วย (ดู refreshGear ด้านล่าง)
	local gear = Instance.new("TextButton")
	gear.Name = "ButtonSettingsGear"
	gear.AnchorPoint = Vector2.new(0.5, 0.5)
	gear.Position = UDim2.fromScale(0.06, 0.28)
	gear.Size = UDim2.fromScale(0.14, 0.14) -- จอสูง 390px → ปุ่ม ≈ 55px (แตะง่าย ≥ 44px)
	gear.BackgroundColor3 = DARK
	gear.BackgroundTransparency = 0.3
	gear.AutoButtonColor = false
	gear.Font = FONT
	gear.Text = "ปรับปุ่ม"
	gear.TextColor3 = WHITE
	gear.TextScaled = true
	local combatRoot = gui:FindFirstChild("CombatRoot")
	gear.Parent = if combatRoot ~= nil then combatRoot else gui
	local gearCorner = Instance.new("UICorner")
	gearCorner.CornerRadius = UDim.new(0.5, 0)
	gearCorner.Parent = gear
	local gearRatio = Instance.new("UIAspectRatioConstraint")
	gearRatio.AspectRatio = 1
	gearRatio.Parent = gear

	-- ===== ฉากโหมดแก้ไข =====
	local editor = Instance.new("Frame")
	editor.Name = "ButtonEditor"
	editor.Size = UDim2.fromScale(1, 1)
	editor.BackgroundColor3 = Color3.fromRGB(0, 0, 0)
	editor.BackgroundTransparency = 0.55
	editor.BorderSizePixel = 0
	editor.Visible = false
	editor.Active = true -- บล็อกนิ้วทะลุไปกดปุ่มจริงที่ไม่มี handle คลุม
	editor.ZIndex = 8
	editor.Parent = gui

	-- แถบเครื่องมือบนจอ (คำแนะนำ + ปุ่มควบคุม)
	local bar = Instance.new("Frame")
	bar.AnchorPoint = Vector2.new(0.5, 0)
	bar.Position = UDim2.fromScale(0.5, 0.03)
	bar.Size = UDim2.fromScale(0.92, 0.26)
	bar.BackgroundColor3 = DARK
	bar.BackgroundTransparency = 0.1
	bar.BorderSizePixel = 0
	bar.ZIndex = 11
	bar.Parent = editor
	local barCorner = Instance.new("UICorner")
	barCorner.CornerRadius = UDim.new(0.15, 0)
	barCorner.Parent = bar
	-- แถบสูงอย่างน้อย 104px ให้ปุ่มในแถบ (สูง 46% ของแถบ ≈ 48px) แตะง่ายแม้จอสูงแค่ ~390px
	local barLimit = Instance.new("UISizeConstraint")
	barLimit.MinSize = Vector2.new(0, 104)
	barLimit.Parent = bar
	local info = Instance.new("TextLabel")
	info.Name = "Info"
	info.BackgroundTransparency = 1
	info.Position = UDim2.fromScale(0.02, 0.04)
	info.Size = UDim2.fromScale(0.96, 0.34)
	info.Font = FONT
	info.Text =
		"ลากปุ่มเพื่อย้าย · แตะปุ่มแล้วกด + / − เพื่อปรับขนาด"
	info.TextColor3 = WHITE
	info.TextScaled = true
	info.ZIndex = 12
	info.Parent = bar

	local refreshGear: () -> () = function() end -- กำหนดจริงท้ายฟังก์ชัน (ต้องเรียกได้ตอนออกจากโหมดแก้ไข)
	local selectedName: string? = nil
	local handles: { [string]: TextButton } = {}

	local function refreshSelection()
		for name, handle in handles do
			local stroke = handle:FindFirstChild("Stroke")
			if stroke ~= nil and stroke:IsA("UIStroke") then
				if name == selectedName then
					stroke.Color = ACCENT
					stroke.Transparency = 0
					stroke.Thickness = 4
				else
					stroke.Color = WHITE
					stroke.Transparency = 0.4
					stroke.Thickness = 2
				end
			end
		end
	end

	local function adjustSize(delta: number)
		local name = selectedName
		if name == nil then
			return
		end
		local def = DEFS[name]
		if def == nil or not def.resizable then
			return
		end
		local button = findButton(name)
		if button == nil then
			return
		end
		local s = math.clamp(button.Size.X.Scale + delta, 0.06, 0.45)
		button.Size = UDim2.fromScale(s, s)
		local handle = handles[name]
		if handle ~= nil then
			handle.Size = button.Size
		end
	end

	local function makeToolbarButton(text: string, posX: number): TextButton
		local b = Instance.new("TextButton")
		b.AnchorPoint = Vector2.new(0.5, 0.5)
		b.Position = UDim2.fromScale(posX, 0.72)
		b.Size = UDim2.fromScale(0.17, 0.46)
		b.BackgroundColor3 = DARK
		b.BackgroundTransparency = 0.15
		b.AutoButtonColor = false
		b.Font = FONT
		b.Text = text
		b.TextColor3 = WHITE
		b.TextScaled = true
		b.ZIndex = 12
		b.Parent = bar
		local c = Instance.new("UICorner")
		c.CornerRadius = UDim.new(0.3, 0)
		c.Parent = b
		return b
	end

	makeToolbarButton("−", 0.14).Activated:Connect(function()
		adjustSize(-0.01)
	end)
	makeToolbarButton("+", 0.32).Activated:Connect(function()
		adjustSize(0.01)
	end)

	-- handle ครอบปุ่มจริง: ลาก = ย้าย · แตะ = เลือก (ปุ่มจริงไม่โดนนิ้ว จึงไม่มีผลข้างเคียง)
	local function makeHandle(name: string, button: GuiObject)
		local def = DEFS[name]
		if def == nil then
			return
		end
		local handle = Instance.new("TextButton")
		handle.Name = "Handle_" .. name
		handle.AnchorPoint = button.AnchorPoint
		handle.Position = button.Position
		handle.Size = button.Size
		handle.BackgroundColor3 = DARK
		handle.BackgroundTransparency = 0.25
		handle.AutoButtonColor = false
		handle.Font = FONT
		handle.Text = def.label
		handle.TextColor3 = WHITE
		handle.TextScaled = true
		handle.ZIndex = 10
		handle.Parent = editor
		-- ให้ handle รูปทรงเดียวกับปุ่มจริง (ปุ่มกลมใช้อัตราส่วน 1:1) ไม่งั้นกลายเป็นสี่เหลี่ยมกว้างไม่ตรงปุ่ม
		local realRatio = button:FindFirstChildOfClass("UIAspectRatioConstraint")
		if realRatio ~= nil then
			local handleRatio = Instance.new("UIAspectRatioConstraint")
			handleRatio.AspectRatio = realRatio.AspectRatio
			handleRatio.Parent = handle
		end
		local c = Instance.new("UICorner")
		c.CornerRadius = UDim.new(0.3, 0)
		c.Parent = handle
		local s = Instance.new("UIStroke")
		s.Name = "Stroke"
		s.Color = WHITE
		s.Transparency = 0.4
		s.Thickness = 2
		s.Parent = handle
		handles[name] = handle

		handle.InputBegan:Connect(function(input: InputObject)
			local t = input.UserInputType
			if t ~= Enum.UserInputType.Touch and t ~= Enum.UserInputType.MouseButton1 then
				return
			end
			selectedName = name
			refreshSelection()
			local startPos = button.Position
			local startInput = input.Position
			local conn: RBXScriptConnection? = nil
			conn = input.Changed:Connect(function()
				if input.UserInputState == Enum.UserInputState.End then
					if conn ~= nil then
						conn:Disconnect()
					end
					return
				end
				if input.UserInputState ~= Enum.UserInputState.Change then
					return
				end
				local abs = gui.AbsoluteSize
				local delta = input.Position - startInput
				local x = clamp01(startPos.X.Scale + delta.X / math.max(abs.X, 1))
				local y = clamp01(startPos.Y.Scale + delta.Y / math.max(abs.Y, 1))
				local pos = UDim2.fromScale(x, y)
				button.Position = pos
				handle.Position = pos
			end)
		end)
	end

	local function exitEditor(save: boolean)
		if not editing then
			return
		end
		editing = false
		selectedName = nil
		for _, handle in handles do
			handle:Destroy()
		end
		table.clear(handles)
		-- ไม่คืนค่าแสดง/ซ่อนจากที่จดไว้ตอนเข้าโหมด (ระหว่างปรับ สถานะเกมอาจเปลี่ยน เช่นภารกิจเริ่ม/จบ จะได้ค่าเก่าผิด)
		-- แต่ปลดธง แล้วให้เจ้าของแต่ละปุ่มตัดสินใหม่: Hud.refreshVisibility (CombatRoot/ตามสถานการณ์/กินขนม/วางของ)
		-- NavMap (ปุ่มแผนที่ ฟังการเปลี่ยนธงนี้) และ Controls (ปุ่มกระโดด ตัดสินทุกเฟรม)
		gui:SetAttribute("ButtonEditing", nil)
		hud.refreshVisibility()
		editor.Visible = false
		refreshGear()
		if save then
			local layout: { [string]: any } = {}
			for name, def in DEFS do
				local button = findButton(name)
				if button ~= nil then
					local entry: { [string]: any } = {
						x = button.Position.X.Scale,
						y = button.Position.Y.Scale,
					}
					if def.resizable then
						entry.s = button.Size.X.Scale
					end
					layout[name] = entry
				end
			end
			saveLayoutEvent:FireServer(layout)
		end
	end

	local function enterEditor()
		if editing then
			return
		end
		editing = true
		-- ธงบอกโมดูลอื่น (NavMap = ปุ่มแผนที่ · Hud.setJumpVisible = ปุ่มกระโดด) ว่าอย่าไปซ่อนปุ่มระหว่างปรับ
		-- ปุ่มพวกนี้ปกติซ่อนเองตามสถานการณ์ (แผนที่ใช้ได้เฉพาะในภารกิจ) แต่ต้องเห็นตอนจัดตำแหน่งแม้อยู่ห้องรอ
		gui:SetAttribute("ButtonEditing", true)
		gear.Visible = false
		local root = gui:FindFirstChild("CombatRoot")
		if root ~= nil and root:IsA("GuiObject") then
			root.Visible = true -- แสดงปุ่มทั้งหมดให้จัดได้แม้กำลังอยู่ห้องรอ
		end
		for name in DEFS do
			local button = findButton(name)
			if button ~= nil then
				button.Visible = true -- ปุ่มที่ปกติซ่อนอยู่ก็ขึ้นมาให้จัดได้
				makeHandle(name, button)
			end
		end
		editor.Visible = true
		refreshSelection()
	end

	local function resetAll()
		for name, d in DEFAULTS do
			local button = findButton(name)
			if button ~= nil then
				button.Position = UDim2.fromScale(d.x, d.y)
				if d.s ~= nil then
					button.Size = UDim2.fromScale(d.s, d.s)
				end
				local handle = handles[name]
				if handle ~= nil then
					handle.Position = button.Position
					handle.Size = button.Size
				end
			end
		end
	end

	makeToolbarButton("รีเซ็ต", 0.58).Activated:Connect(resetAll)
	makeToolbarButton("เสร็จ", 0.85).Activated:Connect(function()
		exitEditor(true)
	end)

	gear.Activated:Connect(enterEditor)

	-- ปุ่มเฟืองโผล่เฉพาะตอนมีชีวิตปกติ (ล้ม/ตาย/ไม่มีตัวละคร = ซ่อน) และไม่ได้อยู่ในโหมดแก้ไข
	local player = Players.LocalPlayer
	refreshGear = function()
		local character = player.Character
		local state = if character ~= nil then character:GetAttribute("State") else nil
		gear.Visible = not editing and character ~= nil and (state == nil or state == "Alive")
	end
	local stateConnection: RBXScriptConnection? = nil
	local function watchCharacter(character: Model?)
		if stateConnection ~= nil then
			stateConnection:Disconnect()
			stateConnection = nil
		end
		if character ~= nil then
			stateConnection = character:GetAttributeChangedSignal("State"):Connect(refreshGear)
		end
		refreshGear()
	end
	player.CharacterAdded:Connect(watchCharacter)
	player.CharacterRemoving:Connect(function()
		watchCharacter(nil)
	end)
	watchCharacter(player.Character)

	return {
		onData = applySavedLayout,
	}
end

return ButtonSettings
