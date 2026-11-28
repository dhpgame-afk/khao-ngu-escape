--!strict
-- Hud: สร้างหน้าจอขณะเล่น (มือถือเป็นหลัก) — ใช้ Scale ทั้งหมด + UIAspectRatioConstraint ให้ปุ่มกลม
-- โมดูลนี้ "วาด" อย่างเดียว ไม่ส่งคำขอไปเซิร์ฟเวอร์ (Controls.luau เป็นคนต่อสาย)

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.Shared.Config)

local Hud = {}

export type Refs = {
	gui: ScreenGui,
	fire: TextButton,
	aim: TextButton,
	reload: TextButton,
	context: TextButton,
	jump: TextButton, -- ปุ่มกระโดดของเรา (อยู่นอก CombatRoot เพื่อให้เห็นในห้องรอด้วย)
	eat: TextButton, -- กินขนม (โผล่เฉพาะช่วงภารกิจเมื่อมีขนม)
	drop: TextButton, -- วางของที่ถืออยู่ (โผล่เมื่อถือของ)
	slots: { TextButton },
	crosshair: Frame,
	setHealth: (hp: number, maxHp: number) -> (),
	setMoney: (money: number) -> (),
	setAmmoText: (text: string) -> (),
	setSlotLabels: (labels: { string }, selected: number) -> (),
	setJumpVisible: (visible: boolean) -> (), -- โหมดปรับปุ่มบังคับให้เห็นอยู่ ไม่ถูกตัวนี้ซ่อน
	setAimActive: (active: boolean) -> (),
	setContext: (visible: boolean, text: string) -> (),
	setProgress: (fraction: number?, text: string) -> (),
	setOverlay: (kind: string, secondsLeft: number) -> (),
	setDownedHealth: (fraction: number?) -> (),
	setTempHealth: (temp: number, maxTemp: number) -> (), -- เลือดชั่วคราวจากขนม (0 = ซ่อน)
	setEat: (visible: boolean, text: string) -> (),
	setDrop: (visible: boolean) -> (),
	setObjective: (text: string?) -> (), -- เป้าหมายภารกิจ (nil = ซ่อน)
	showBanner: (text: string, seconds: number) -> (), -- ข้อความใหญ่กลางจอชั่วคราว
	setCombatVisible: (visible: boolean) -> (), -- ซ่อน/แสดง HUD ขณะเล่นทั้งหมด (ห้องรอซ่อน)
	refreshVisibility: () -> (), -- ใช้ค่าแสดง/ซ่อนล่าสุดของ CombatRoot / ปุ่มตามสถานการณ์ / กินขนม / วางของ (ButtonSettings เรียกตอนออกจากโหมดปรับปุ่ม)
}

local FONT = Enum.Font.GothamBold
local DARK = Color3.fromRGB(25, 28, 33)
local WHITE = Color3.fromRGB(255, 255, 255)
-- แถวบนสุด (เลือด/เงิน) ต้องอยู่ใต้แถบปุ่มของ Roblox (โลโก้/เมนู/แชต) เพราะ IgnoreGuiInset = true
-- ทำให้ y=0 คือขอบจอจริง · จอแนวนอนบนมือถือแถบนี้สูง ~12% ของจอ
local TOP_ROW_Y = 0.13

local function formatTime(seconds: number): string
	local s = math.max(0, math.ceil(seconds))
	return string.format("%d:%02d", s // 60, s % 60)
end

local function addTextSize(label: GuiObject, maxSize: number)
	local constraint = Instance.new("UITextSizeConstraint")
	constraint.MaxTextSize = maxSize
	constraint.MinTextSize = 8
	constraint.Parent = label
end

local function makeLabel(parent: Instance, name: string, text: string, position: UDim2, size: UDim2): TextLabel
	local label = Instance.new("TextLabel")
	label.Name = name
	label.BackgroundTransparency = 1
	label.Position = position
	label.Size = size
	label.Font = FONT
	label.Text = text
	label.TextColor3 = WHITE
	label.TextStrokeTransparency = 0.5
	label.TextScaled = true
	label.Parent = parent
	addTextSize(label, 28)
	return label
end

-- ปุ่มวางตามสัดส่วนจอ: center = ตำแหน่งกึ่งกลาง (0–1), sizeScale = ขนาดเทียบจอ
-- ปุ่มกลม (aspect 1:1) ถ้า round=true
local function makeButton(
	parent: Instance,
	name: string,
	text: string,
	center: Vector2,
	sizeScale: number,
	round: boolean
): TextButton
	local button = Instance.new("TextButton")
	button.Name = name
	button.AnchorPoint = Vector2.new(0.5, 0.5)
	button.Position = UDim2.fromScale(center.X, center.Y)
	button.Size = UDim2.fromScale(sizeScale, sizeScale)
	button.BackgroundColor3 = DARK
	button.BackgroundTransparency = 0.3
	button.AutoButtonColor = false
	button.Font = FONT
	button.Text = text
	button.TextColor3 = WHITE
	button.TextScaled = true
	button.Active = true
	button.Parent = parent
	addTextSize(button, 26)

	local pad = Instance.new("UIPadding")
	pad.PaddingLeft = UDim.new(0.1, 0)
	pad.PaddingRight = UDim.new(0.1, 0)
	pad.PaddingTop = UDim.new(0.2, 0)
	pad.PaddingBottom = UDim.new(0.2, 0)
	pad.Parent = button

	local corner = Instance.new("UICorner")
	corner.CornerRadius = if round then UDim.new(0.5, 0) else UDim.new(0.2, 0)
	corner.Parent = button

	local stroke = Instance.new("UIStroke")
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border -- ขอบปุ่มเท่านั้น ไม่ให้ไปตีเส้นรอบตัวอักษร
	stroke.Color = WHITE
	stroke.Transparency = 0.5
	stroke.Thickness = 2
	stroke.Parent = button

	if round then
		local ratio = Instance.new("UIAspectRatioConstraint")
		ratio.AspectRatio = 1
		ratio.Parent = button
	end
	return button
end

-- แถบเตือนระบบบันทึกข้อมูลขัดข้อง: ค้างบนจอตลอด (ไม่มีปุ่มปิด) เหนือทุกหน้าจอ รวมห้องรอ · เรียกซ้ำเปลี่ยนข้อความได้
local warningLabel: TextLabel? = nil
function Hud.showDataWarning(text: string)
	if warningLabel == nil then
		local gui = Instance.new("ScreenGui")
		gui.Name = "DataWarning"
		gui.ResetOnSpawn = false
		gui.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets
		gui.IgnoreGuiInset = true
		gui.DisplayOrder = 10
		gui.Parent = Players.LocalPlayer:WaitForChild("PlayerGui")

		local back = Instance.new("Frame")
		back.Name = "Banner"
		back.Position = UDim2.fromScale(0.28, 0.005)
		back.Size = UDim2.fromScale(0.44, 0.1)
		back.BackgroundColor3 = Color3.fromRGB(150, 60, 30)
		back.BackgroundTransparency = 0.1
		back.BorderSizePixel = 0
		back.Parent = gui
		local corner = Instance.new("UICorner")
		corner.CornerRadius = UDim.new(0.2, 0)
		corner.Parent = back
		warningLabel = makeLabel(back, "Text", "", UDim2.fromScale(0.03, 0.08), UDim2.fromScale(0.94, 0.84))
		if warningLabel ~= nil then
			warningLabel.TextWrapped = true
			warningLabel.TextColor3 = Color3.fromRGB(255, 240, 200)
		end
	end
	if warningLabel ~= nil then
		warningLabel.Text = "ระบบบันทึกขัดข้อง — " .. text
	end
end

-- ให้โมดูลอื่นสร้างปุ่ม/ป้ายสไตล์เดียวกับ HUD (เช่น RescueUi)
Hud.makeButton = makeButton
Hud.makeLabel = makeLabel

function Hud.create(): Refs
	local playerGui = Players.LocalPlayer:WaitForChild("PlayerGui")

	local gui = Instance.new("ScreenGui")
	gui.Name = "Hud"
	gui.ResetOnSpawn = false
	gui.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets -- เลี่ยงรอยบาก/ขอบจอ
	gui.IgnoreGuiInset = true
	gui.Parent = playerGui

	-- แถบเลือด (บนซ้าย)
	local hpBack = Instance.new("Frame")
	hpBack.Name = "HealthBar"
	hpBack.Position = UDim2.fromScale(0.02, TOP_ROW_Y)
	hpBack.Size = UDim2.fromScale(0.28, 0.06)
	hpBack.BackgroundColor3 = DARK
	hpBack.BackgroundTransparency = 0.3
	hpBack.BorderSizePixel = 0
	hpBack.Parent = gui
	local hpCorner = Instance.new("UICorner")
	hpCorner.CornerRadius = UDim.new(0.3, 0)
	hpCorner.Parent = hpBack
	local hpFill = Instance.new("Frame")
	hpFill.Name = "Fill"
	hpFill.Size = UDim2.fromScale(1, 1)
	hpFill.BackgroundColor3 = Color3.fromRGB(80, 200, 100)
	hpFill.BorderSizePixel = 0
	hpFill.Parent = hpBack
	local hpFillCorner = Instance.new("UICorner")
	hpFillCorner.CornerRadius = UDim.new(0.3, 0)
	hpFillCorner.Parent = hpFill
	local hpText = makeLabel(hpBack, "Text", "เลือด 100", UDim2.fromScale(0, 0), UDim2.fromScale(1, 1))
	hpText.ZIndex = 2

	-- แถบเลือดชั่วคราว (ใต้แถบเลือด · สีฟ้า) · โผล่เฉพาะตอนกินขนมแล้ว
	local tempBack = Instance.new("Frame")
	tempBack.Name = "TempHealthBar"
	tempBack.Position = UDim2.fromScale(0.02, TOP_ROW_Y + 0.065)
	tempBack.Size = UDim2.fromScale(0.28, 0.025)
	tempBack.BackgroundColor3 = DARK
	tempBack.BackgroundTransparency = 0.3
	tempBack.BorderSizePixel = 0
	tempBack.Visible = false
	tempBack.Parent = gui
	local tempBackCorner = Instance.new("UICorner")
	tempBackCorner.CornerRadius = UDim.new(0.4, 0)
	tempBackCorner.Parent = tempBack
	local tempFill = Instance.new("Frame")
	tempFill.Name = "Fill"
	tempFill.Size = UDim2.fromScale(1, 1)
	tempFill.BackgroundColor3 = Color3.fromRGB(80, 170, 255)
	tempFill.BorderSizePixel = 0
	tempFill.Parent = tempBack
	local tempFillCorner = Instance.new("UICorner")
	tempFillCorner.CornerRadius = UDim.new(0.4, 0)
	tempFillCorner.Parent = tempFill

	-- เป้าหมายภารกิจ (บนกลาง · ระหว่างแถบเลือดกับเงิน)
	local objectiveLabel =
		makeLabel(gui, "Objective", "", UDim2.fromScale(0.33, TOP_ROW_Y), UDim2.fromScale(0.34, 0.10))
	objectiveLabel.TextWrapped = true
	objectiveLabel.TextColor3 = Color3.fromRGB(255, 235, 150)
	objectiveLabel.Visible = false

	-- ข้อความใหญ่กลางจอ (พระให้ของ ฯลฯ)
	local bannerBack = Instance.new("Frame")
	bannerBack.Name = "Banner"
	bannerBack.Position = UDim2.fromScale(0.15, 0.15) -- ใต้แถบบนสุดของ Roblox (0.13)
	bannerBack.Size = UDim2.fromScale(0.70, 0.09)
	bannerBack.BackgroundColor3 = DARK
	bannerBack.BackgroundTransparency = 0.25
	bannerBack.BorderSizePixel = 0
	bannerBack.Visible = false
	bannerBack.ZIndex = 5
	bannerBack.Parent = gui
	local bannerCorner = Instance.new("UICorner")
	bannerCorner.CornerRadius = UDim.new(0.2, 0)
	bannerCorner.Parent = bannerBack
	local bannerText = makeLabel(bannerBack, "Text", "", UDim2.fromScale(0.03, 0.1), UDim2.fromScale(0.94, 0.8))
	bannerText.TextColor3 = Color3.fromRGB(255, 235, 150)
	bannerText.ZIndex = 6

	-- เงิน (บนขวา)
	local moneyLabel =
		makeLabel(gui, "Money", "เงิน 0", UDim2.fromScale(0.70, TOP_ROW_Y), UDim2.fromScale(0.28, 0.06))
	moneyLabel.TextXAlignment = Enum.TextXAlignment.Right

	-- จุดเล็งกลางจอ (มือถือไม่มีเมาส์)
	local crosshair = Instance.new("Frame")
	crosshair.Name = "Crosshair"
	crosshair.AnchorPoint = Vector2.new(0.5, 0.5)
	crosshair.Position = UDim2.fromScale(0.5, 0.5)
	crosshair.Size = UDim2.fromScale(0.012, 0.012)
	crosshair.BackgroundColor3 = WHITE
	crosshair.BackgroundTransparency = 0.2
	crosshair.BorderSizePixel = 0
	crosshair.Parent = gui
	local chRatio = Instance.new("UIAspectRatioConstraint")
	chRatio.AspectRatio = 1
	chRatio.Parent = crosshair
	local chCorner = Instance.new("UICorner")
	chCorner.CornerRadius = UDim.new(0.5, 0)
	chCorner.Parent = crosshair

	-- ปุ่มฝั่งขวา (นิ้วโป้งขวา) — ขนาดเทียบความสูงจอ: ปุ่มเล็ก 0.17 (~68pt บนจอสูง 400pt) ปุ่มยิง 0.26
	-- ปุ่มกระโดดมาตรฐานของ Roblox ถูกซ่อน (Controls) แล้วใช้ปุ่มกระโดดของเราแทน (มุมขวาล่าง) — ปุ่มอื่นเลยอยู่ซ้าย/เหนือบริเวณนั้น
	local fire = makeButton(gui, "Fire", "ยิง", Vector2.new(0.76, 0.66), 0.26, true)
	fire.BackgroundColor3 = Color3.fromRGB(190, 60, 50)
	local aim = makeButton(gui, "Aim", "เล็ง", Vector2.new(0.60, 0.80), 0.17, true)
	local reload = makeButton(gui, "Reload", "เปลี่ยนแม็ก", Vector2.new(0.62, 0.58), 0.17, true)
	-- ปุ่มตามสถานการณ์ (หยิบ/ชุบ/มัดตัว/ถวาย) = ปุ่มเดียว กลางขวา
	local context = makeButton(gui, "Context", "", Vector2.new(0.92, 0.40), 0.17, true)
	context.BackgroundColor3 = Color3.fromRGB(230, 160, 40)
	context.Visible = false
	-- กินขนม (ใต้ป้ายเงิน ขวาบน) · วางของ (ใต้ปุ่มตามสถานการณ์) — ขนาดเล็กลง ไม่ชนปุ่มกระโดดของ Roblox (มุมขวาล่าง)
	local eat = makeButton(gui, "Eat", "กินขนม", Vector2.new(0.92, 0.25), 0.12, true)
	eat.BackgroundColor3 = Color3.fromRGB(60, 140, 210)
	eat.Visible = false
	local drop = makeButton(gui, "Drop", "วางของ", Vector2.new(0.92, 0.56), 0.13, true)
	drop.BackgroundColor3 = Color3.fromRGB(110, 110, 120)
	drop.Visible = false

	-- แถบเลือกอาวุธ (ล่างกลาง-ซ้าย)
	local slotBar = Instance.new("Frame")
	slotBar.Name = "SlotBar"
	slotBar.AnchorPoint = Vector2.new(0.5, 1)
	slotBar.Position = UDim2.fromScale(0.40, 0.98)
	slotBar.Size = UDim2.fromScale(0.30, 0.16)
	slotBar.BackgroundTransparency = 1
	slotBar.Parent = gui
	local layout = Instance.new("UIListLayout")
	layout.FillDirection = Enum.FillDirection.Horizontal
	layout.Padding = UDim.new(0.02, 0)
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Parent = slotBar
	local slots: { TextButton } = {}
	for i = 1, 3 do
		local b = Instance.new("TextButton")
		b.Name = "Slot" .. i
		b.LayoutOrder = i
		b.Size = UDim2.fromScale(0.32, 1)
		b.BackgroundColor3 = DARK
		b.BackgroundTransparency = 0.3
		b.AutoButtonColor = false
		b.Font = FONT
		b.Text = tostring(i)
		b.TextColor3 = WHITE
		b.TextScaled = true
		b.Parent = slotBar
		addTextSize(b, 22)
		local c = Instance.new("UICorner")
		c.CornerRadius = UDim.new(0.2, 0)
		c.Parent = b
		local p = Instance.new("UIPadding")
		p.PaddingLeft = UDim.new(0.06, 0)
		p.PaddingRight = UDim.new(0.06, 0)
		p.PaddingTop = UDim.new(0.2, 0)
		p.PaddingBottom = UDim.new(0.2, 0)
		p.Parent = b
		local s = Instance.new("UIStroke")
		s.Name = "Stroke"
		s.ApplyStrokeMode = Enum.ApplyStrokeMode.Border -- ขอบปุ่มเท่านั้น ไม่ให้บังตัวอักษร
		s.Color = WHITE
		s.Transparency = 0.6
		s.Thickness = 2
		s.Parent = b
		slots[i] = b
	end

	-- กระสุน/ประทัด (เหนือแถบอาวุธ)
	local ammoLabel = makeLabel(gui, "Ammo", "", UDim2.fromScale(0.25, 0.75), UDim2.fromScale(0.30, 0.06))

	-- แถบความคืบหน้า (ชุบเพื่อน) กลางจอ
	local progressBack = Instance.new("Frame")
	progressBack.Name = "Progress"
	progressBack.AnchorPoint = Vector2.new(0.5, 0.5)
	progressBack.Position = UDim2.fromScale(0.5, 0.64)
	progressBack.Size = UDim2.fromScale(0.30, 0.05)
	progressBack.BackgroundColor3 = DARK
	progressBack.BackgroundTransparency = 0.3
	progressBack.BorderSizePixel = 0
	progressBack.Visible = false
	progressBack.Parent = gui
	local pbCorner = Instance.new("UICorner")
	pbCorner.CornerRadius = UDim.new(0.4, 0)
	pbCorner.Parent = progressBack
	local progressFill = Instance.new("Frame")
	progressFill.Name = "Fill"
	progressFill.Size = UDim2.fromScale(0, 1)
	progressFill.BackgroundColor3 = Color3.fromRGB(230, 160, 40)
	progressFill.BorderSizePixel = 0
	progressFill.Parent = progressBack
	local pfCorner = Instance.new("UICorner")
	pfCorner.CornerRadius = UDim.new(0.4, 0)
	pfCorner.Parent = progressFill
	local progressText = makeLabel(progressBack, "Text", "", UDim2.fromScale(0, 0), UDim2.fromScale(1, 1))
	progressText.ZIndex = 2

	-- จอล้ม / จอตาย (ไม่มีภาพเลือด ใช้สีทึบโปร่งแสง)
	local overlay = Instance.new("Frame")
	overlay.Name = "Overlay"
	overlay.Size = UDim2.fromScale(1, 1)
	overlay.BorderSizePixel = 0
	overlay.Visible = false
	overlay.Active = false
	overlay.ZIndex = 0
	overlay.Parent = gui
	local overlayText = makeLabel(overlay, "Text", "", UDim2.fromScale(0.15, 0.18), UDim2.fromScale(0.70, 0.14))
	local overlayConstraint = overlayText:FindFirstChildOfClass("UITextSizeConstraint")
	if overlayConstraint ~= nil then
		overlayConstraint.MaxTextSize = 40 -- ใช้ตัวที่ makeLabel สร้างไว้ ไม่เพิ่มซ้ำ
	end

	-- แถบ "เลือดตอนล้ม" (ลิงตีลดได้) อยู่ใต้ข้อความในจอล้ม
	local downedBack = Instance.new("Frame")
	downedBack.Name = "DownedHealth"
	downedBack.AnchorPoint = Vector2.new(0.5, 0)
	downedBack.Position = UDim2.fromScale(0.5, 0.34)
	downedBack.Size = UDim2.fromScale(0.40, 0.04)
	downedBack.BackgroundColor3 = DARK
	downedBack.BackgroundTransparency = 0.3
	downedBack.BorderSizePixel = 0
	downedBack.Visible = false
	downedBack.Parent = overlay
	local dbCorner = Instance.new("UICorner")
	dbCorner.CornerRadius = UDim.new(0.4, 0)
	dbCorner.Parent = downedBack
	local downedFill = Instance.new("Frame")
	downedFill.Name = "Fill"
	downedFill.Size = UDim2.fromScale(1, 1)
	downedFill.BackgroundColor3 = Color3.fromRGB(220, 70, 60)
	downedFill.BorderSizePixel = 0
	downedFill.Parent = downedBack
	local dfCorner = Instance.new("UICorner")
	dfCorner.CornerRadius = UDim.new(0.4, 0)
	dfCorner.Parent = downedFill

	-- รวมทุกชิ้นของ HUD ขณะเล่นไว้ใน combatRoot เดียว เพื่อซ่อนทั้งชุดตอนอยู่ห้องรอได้ด้วยการสลับ Visible ที่เดียว
	-- (Controls ยังสลับ Visible ของแต่ละชิ้นเองได้ตามเดิม ไม่ชนกัน)
	local combatRoot = Instance.new("Frame")
	combatRoot.Name = "CombatRoot"
	combatRoot.Size = UDim2.fromScale(1, 1)
	combatRoot.BackgroundTransparency = 1
	combatRoot.BorderSizePixel = 0
	combatRoot.Active = false
	for _, child in gui:GetChildren() do
		child.Parent = combatRoot
	end
	combatRoot.Parent = gui

	-- ปุ่มกระโดด: อยู่นอก CombatRoot (ห้องรอซ่อน CombatRoot แต่ผู้เล่นยังต้องกระโดดได้)
	-- Controls ตัดสินว่าเมื่อไหร่โชว์ (มีตัวละครมีชีวิต + อุปกรณ์สัมผัส) · ปุ่มอยู่ใน gui เดียวกัน พิกัด Scale จึงตรงกับปุ่มอื่นทั้งหมด
	local jumpCfg = Config.Hud
	local jump = makeButton(gui, "Jump", jumpCfg.JumpButtonText, jumpCfg.JumpButtonCenter, jumpCfg.JumpButtonSize, true)
	jump.BackgroundColor3 = Color3.fromRGB(70, 110, 170)
	jump.Visible = false

	-- ===== ฟังก์ชันอัปเดต (cache ค่าเดิม เขียน property เฉพาะเมื่อเปลี่ยน) =====
	local cache: { [string]: any } = {}
	local bannerToken = 0
	local function isEditingButtons(): boolean
		return gui:GetAttribute("ButtonEditing") == true
	end
	-- ข้อความแถบเลือด: "เลือด 100" หรือ "เลือด 100 +250" เมื่อมีเลือดชั่วคราว
	local function refreshHealthText()
		local hp: number = cache.hp or 0
		local temp: number = cache.temp or 0
		hpText.Text = "เลือด " .. math.ceil(hp) .. (if temp > 0 then " +" .. math.ceil(temp) else "")
	end
	local refs: Refs = {
		gui = gui,
		fire = fire,
		aim = aim,
		reload = reload,
		context = context,
		jump = jump,
		eat = eat,
		drop = drop,
		slots = slots,
		crosshair = crosshair,
		setHealth = function(hp: number, maxHp: number)
			if hp == cache.hp and maxHp == cache.maxHp then
				return
			end
			cache.hp, cache.maxHp = hp, maxHp
			local fraction = math.clamp(hp / math.max(maxHp, 1), 0, 1)
			hpFill.Size = UDim2.fromScale(fraction, 1)
			hpFill.BackgroundColor3 = if fraction > 0.4
				then Color3.fromRGB(80, 200, 100)
				else Color3.fromRGB(220, 150, 40)
			refreshHealthText()
		end,
		setMoney = function(money: number)
			if money == cache.money then
				return
			end
			cache.money = money
			moneyLabel.Text = "เงิน " .. money
		end,
		setAmmoText = function(text: string)
			if text == cache.ammo then
				return
			end
			cache.ammo = text
			ammoLabel.Text = text
		end,
		setSlotLabels = function(labels: { string }, selected: number)
			local key = table.concat(labels, "|") .. "#" .. selected
			if key == cache.slotKey then
				return
			end
			cache.slotKey = key
			for i, b in slots do
				b.Text = labels[i] or tostring(i)
				local stroke = b:FindFirstChild("Stroke")
				if stroke ~= nil and stroke:IsA("UIStroke") then
					stroke.Transparency = if i == selected then 0 else 0.6
					stroke.Thickness = if i == selected then 4 else 2
				end
				b.BackgroundTransparency = if i == selected then 0.05 else 0.4
			end
		end,
		setJumpVisible = function(visible: boolean)
			if isEditingButtons() then
				return -- กำลังปรับปุ่ม: ButtonSettings บังคับให้เห็นอยู่ และจะคืนค่าเองตอนออก
			end
			if jump.Visible ~= visible then
				jump.Visible = visible
			end
		end,
		setAimActive = function(active: boolean)
			aim.BackgroundColor3 = if active then Color3.fromRGB(60, 120, 200) else DARK
		end,
		setContext = function(visible: boolean, text: string)
			if visible == cache.contextVisible and text == cache.contextText then
				return
			end
			cache.contextVisible, cache.contextText = visible, text
			if not isEditingButtons() then
				context.Visible = visible
			end
			context.Text = text
		end,
		setProgress = function(fraction: number?, text: string)
			if fraction == cache.progress and text == cache.progressText then
				return
			end
			cache.progress, cache.progressText = fraction, text
			if fraction == nil then
				progressBack.Visible = false
				return
			end
			progressBack.Visible = true
			progressFill.Size = UDim2.fromScale(math.clamp(fraction, 0, 1), 1)
			progressText.Text = text
		end,
		-- fraction = nil → ซ่อนแถบ (ไม่ได้ล้ม)
		setDownedHealth = function(fraction: number?)
			if fraction == cache.downedFraction then
				return
			end
			cache.downedFraction = fraction
			if fraction == nil then
				downedBack.Visible = false
				return
			end
			downedBack.Visible = true
			downedFill.Size = UDim2.fromScale(math.clamp(fraction, 0, 1), 1)
		end,
		setTempHealth = function(temp: number, maxTemp: number)
			if temp == cache.temp and maxTemp == cache.maxTemp then
				return
			end
			cache.temp, cache.maxTemp = temp, maxTemp
			tempBack.Visible = temp > 0
			tempFill.Size = UDim2.fromScale(math.clamp(temp / math.max(maxTemp, 1), 0, 1), 1)
			refreshHealthText()
		end,
		setEat = function(visible: boolean, text: string)
			if visible == cache.eatVisible and text == cache.eatText then
				return
			end
			cache.eatVisible, cache.eatText = visible, text
			if not isEditingButtons() then
				eat.Visible = visible
			end
			eat.Text = text
		end,
		setDrop = function(visible: boolean)
			if visible == cache.dropVisible then
				return
			end
			cache.dropVisible = visible
			if not isEditingButtons() then
				drop.Visible = visible
			end
		end,
		setObjective = function(text: string?)
			if text == cache.objective then
				return
			end
			cache.objective = text
			objectiveLabel.Visible = text ~= nil
			objectiveLabel.Text = text or ""
		end,
		showBanner = function(text: string, seconds: number)
			bannerToken += 1
			local myToken = bannerToken
			bannerText.Text = text
			bannerBack.Visible = true
			task.delay(seconds, function()
				if bannerToken == myToken then
					bannerBack.Visible = false
				end
			end)
		end,
		-- ระหว่างปรับปุ่ม ButtonSettings บังคับให้ทุกปุ่มเห็นอยู่ · เก็บค่าที่ควรเป็นไว้ใน cache แล้วใช้ตอนออก (refreshVisibility)
		-- ไม่ใช้ค่าที่จดไว้ตอนเข้าโหมด เพราะระหว่างปรับ สถานะเกม (ห้องรอ/ภารกิจ/ถือของ) อาจเปลี่ยนไปแล้ว
		setCombatVisible = function(visible: boolean)
			cache.combatVisible = visible
			if not isEditingButtons() then
				combatRoot.Visible = visible
			end
		end,
		refreshVisibility = function()
			combatRoot.Visible = cache.combatVisible ~= false
			context.Visible = cache.contextVisible == true
			eat.Visible = cache.eatVisible == true
			drop.Visible = cache.dropVisible == true
		end,
		setOverlay = function(kind: string, secondsLeft: number)
			local key = kind .. ":" .. math.max(0, math.ceil(secondsLeft))
			if key == cache.overlayKey then
				return
			end
			cache.overlayKey = key
			if kind == "Downed" then
				overlay.Visible = true
				overlay.BackgroundColor3 = Color3.fromRGB(150, 90, 30)
				overlay.BackgroundTransparency = 0.6
				overlayText.Text = "ล้มแล้ว — รอเพื่อนมาชุบ "
					.. formatTime(secondsLeft)
			elseif kind == "Dead" then
				overlay.Visible = true
				overlay.BackgroundColor3 = Color3.fromRGB(10, 10, 15)
				overlay.BackgroundTransparency = 0.35
				overlayText.Text = "คุณตายแล้ว — รอเพื่อนโทรเรียก หรือไปหนังสติ๊กใน "
					.. formatTime(secondsLeft)
			elseif kind == "DeadRespawn" then
				-- ตายนอกภารกิจ (เช่น ตกจากห้องรอ): เกิดใหม่เองในห้องรอ ไม่มีเพื่อนโทร/หนังสติ๊ก
				overlay.Visible = true
				overlay.BackgroundColor3 = Color3.fromRGB(10, 10, 15)
				overlay.BackgroundTransparency = 0.35
				overlayText.Text = "กำลังเกิดใหม่… " .. formatTime(secondsLeft)
			else
				overlay.Visible = false
			end
		end,
	}
	return refs
end

-- ปุ่มกดค้าง: onDown ตอนเริ่มแตะ/คลิก, onUp ตอนปล่อย (แม้นิ้วลากออกนอกปุ่มก็ถือว่าปล่อย)
function Hud.bindHold(button: GuiButton, onDown: () -> (), onUp: () -> ())
	button.InputBegan:Connect(function(input: InputObject)
		local t = input.UserInputType
		if t ~= Enum.UserInputType.Touch and t ~= Enum.UserInputType.MouseButton1 then
			return
		end
		onDown()
		local released = false
		local conn: RBXScriptConnection? = nil
		conn = input.Changed:Connect(function()
			if input.UserInputState == Enum.UserInputState.End and not released then
				released = true
				if conn ~= nil then
					conn:Disconnect()
				end
				onUp()
			end
		end)
	end)
end

return Hud
