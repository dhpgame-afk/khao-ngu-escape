--!strict
-- Movement: ความเร็วเคลื่อนที่แบบขั้นบันได (ย่อง / เดิน / วิ่ง) ตามระยะที่ลากจอยสติ๊กซ้าย — วาดเป็นวงกลมซ้อนรอบจอยสติ๊ก
--
-- ใครเป็นเจ้าของ WalkSpeed:
--   · ฟิสิกส์ตัวละครเป็นของ client เจ้าของตัวละคร (ปิดระบบกันโกงแล้ว) → client เขียน humanoid.WalkSpeed ของตัวเองทุกเฟรมตอนสถานะ "ปกติ"
--     การเขียนจาก client ไม่ถูกส่งขึ้นเซิร์ฟเวอร์ (FilteringEnabled) จึงไม่ชนกับเซิร์ฟเวอร์ที่ยังเห็น WalkSpeed ตั้งต้น 16
--   · เซิร์ฟเวอร์ยังตั้ง WalkSpeed เองเฉพาะตอนเปลี่ยนสถานะ (ล้ม = คลาน · ชุบ/ปลดมัด = ค่าตั้งต้น · มัดบั้งไฟ = 0) ค่านี้ส่งลงมาทับของเรา
--     และเราไม่แตะตอนล้ม (คงความเร็วคลาน) / ตรึงตัว (Anchored: มัดบั้งไฟ/บินหนังสติ๊ก) / ตาย
--
-- วิธีให้ความเร็วจริง = ความเร็วของระดับ:
--   Humanoid คูณความเร็วเดินด้วยขนาดของเวกเตอร์เดิน (จอยสติ๊กลากครึ่งทาง = ครึ่งความเร็ว) → ตั้ง WalkSpeed = ความเร็วระดับ ÷ ขนาดเวกเตอร์
--   ผลคูณจึงเท่ากับความเร็วของระดับพอดี (ขนาดเวกเตอร์อ่านจาก ControlModule:GetMoveVector() ของ PlayerModule — เป็นตัวเลขต่อเนื่อง 0..1)
--   ไม่เขียนทับทิศ/เวกเตอร์เดินของ Roblox เลย (ปล่อยให้ Roblox คิดทิศตามกล้องเอง) · ขนาดเวกเตอร์ < วงแรก = WalkSpeed 0 (ยืนนิ่ง)
-- คอม: ไม่มีวงจอยสติ๊ก — เดิน = ค่าตั้งต้น · กดค้าง Shift = วิ่ง · กดค้าง Ctrl/C = ย่อง · จอยเกม (gamepad) ใช้ขนาดแกนซ้ายเหมือนจอยสติ๊กมือถือ (ไม่วาดวง)
-- วงกลมบนมือถือ: อ่านตำแหน่งจอยสติ๊กของ Roblox (TouchGui > ThumbstickStart ของ DynamicThumbstick ซึ่งย้ายตามที่นิ้วแตะ) แล้ววางวงซ้อนทับ

local ContextActionService = game:GetService("ContextActionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Config = require(ReplicatedStorage.Shared.Config)

local MoveCfg = Config.Movement
local UiCfg = MoveCfg.Ui

local RENDER_STEP_NAME = "KhaoNguMoveTier"
local KEY_ACTION_NAME = "KhaoNguMoveTierKeys"
local MIN_MOVE_MAGNITUDE = 0.01 -- เวกเตอร์เดินสั้นกว่านี้ = ไม่ได้เดิน
local MIN_DIVISOR = 0.05 -- กันหารด้วยศูนย์
local PLAYER_MODULE_WAIT_SECONDS = 10
local FIND_STICK_INTERVAL_SECONDS = 0.5 -- ค้นหาวงจอยสติ๊กใหม่ถ้าอ้างอิงเดิมหาย
local CALIBRATE_MIN_MAGNITUDE = 0.3 -- ปรับรัศมีจากตำแหน่งปุ่มลากเฉพาะช่วงนี้ (ไม่ชนขอบวงตาย/ขอบสูงสุด)
local CALIBRATE_MAX_MAGNITUDE = 0.9
local CALIBRATE_BLEND = 0.2
local MIN_RADIUS_PIXELS = 8
local DEBUG_INTERVAL_SECONDS = 1

local Movement = {}

-- ความเร็วเป้าของระดับปัจจุบัน (ก่อนชดเชยขนาดเวกเตอร์) · Dodge ใช้หนีบความเร็วตอนจบพุ่ง แทน WalkSpeed ที่ถูกขยายไว้ชดเชย
local currentTierSpeed: number = Config.Player.WalkSpeed
function Movement.currentSpeed(): number
	return currentTierSpeed
end

type RingUi = {
	gui: ScreenGui,
	rings: { Frame },
	strokes: { UIStroke },
	labels: { TextLabel },
}

-- getContext: ถามสถานะจาก Controls → (กำลังเล็งปืน, กำลังถือของ)
function Movement.start(getContext: () -> (boolean, boolean))
	local player = Players.LocalPlayer
	local tierCount = #MoveCfg.Tiers
	local aimTierCount = #MoveCfg.AimSpeeds

	-- ===== คีย์บอร์ด (คอม) =====
	local heldKeys: { [Enum.KeyCode]: boolean } = {}
	local keyList: { Enum.KeyCode } = {}
	for _, key in MoveCfg.RunKeys do
		table.insert(keyList, key)
	end
	for _, key in MoveCfg.SneakKeys do
		table.insert(keyList, key)
	end
	-- ผูกที่ลำดับสูง: ดักปุ่มวิ่งไม่ให้ Shift Lock ของ Roblox เห็น (ปุ่มอื่นปล่อยผ่าน) · ไม่ทำงานตอนพิมพ์แชต
	ContextActionService:BindActionAtPriority(
		KEY_ACTION_NAME,
		function(_actionName: string, inputState: Enum.UserInputState, input: InputObject): Enum.ContextActionResult?
			heldKeys[input.KeyCode] = inputState == Enum.UserInputState.Begin
			if table.find(MoveCfg.RunKeys, input.KeyCode) ~= nil then
				return Enum.ContextActionResult.Sink
			end
			return Enum.ContextActionResult.Pass
		end,
		false,
		Enum.ContextActionPriority.High.Value,
		table.unpack(keyList)
	)
	local function clearKeys()
		table.clear(heldKeys) -- กันปุ่มค้าง (ปล่อยปุ่มตอนหน้าต่างเสียโฟกัส/กำลังพิมพ์ จะไม่มี event ปล่อย)
	end
	UserInputService.WindowFocusReleased:Connect(clearKeys)
	UserInputService.TextBoxFocused:Connect(clearKeys)

	local function anyHeld(keys: { Enum.KeyCode }): boolean
		for _, key in keys do
			if heldKeys[key] == true then
				return true
			end
		end
		return false
	end

	-- ===== โหมดอินพุต: นิ้ว/จอยเกม = ขนาดแกนต่อเนื่อง · คีย์บอร์ด = ตามปุ่ม =====
	local function isAnalogInput(inputType: Enum.UserInputType): boolean
		return inputType == Enum.UserInputType.Touch
			or (
				inputType.Value >= Enum.UserInputType.Gamepad1.Value
				and inputType.Value <= Enum.UserInputType.Gamepad8.Value
			)
	end
	local lastInputType = UserInputService:GetLastInputType()
	local analogMode = isAnalogInput(lastInputType)
	local touchMode = lastInputType == Enum.UserInputType.Touch
	UserInputService.LastInputTypeChanged:Connect(function(inputType: Enum.UserInputType)
		if inputType == Enum.UserInputType.Keyboard then
			analogMode = false
			touchMode = false
		elseif isAnalogInput(inputType) then
			analogMode = true
			touchMode = inputType == Enum.UserInputType.Touch
		end -- เมาส์/อื่น ๆ ไม่เปลี่ยนโหมด
	end)

	-- ===== ตัวอ่านเวกเตอร์เดินของ Roblox (PlayerModule) =====
	local controlModule: any = nil
	local controlReadFailures = 0
	task.spawn(function()
		local scripts = player:WaitForChild("PlayerScripts", PLAYER_MODULE_WAIT_SECONDS)
		local moduleScript = if scripts ~= nil
			then scripts:WaitForChild("PlayerModule", PLAYER_MODULE_WAIT_SECONDS)
			else nil
		if moduleScript == nil or not moduleScript:IsA("ModuleScript") then
			warn(
				"[Movement] ไม่พบ PlayerModule — ใช้ Humanoid.MoveDirection แทน (ความเร็วแบบขั้นบันไดอาจไม่แม่น)"
			)
			return
		end
		local ok, controls = pcall(function()
			return (require(moduleScript) :: any):GetControls()
		end)
		if ok and controls ~= nil then
			controlModule = controls
		else
			warn(
				"[Movement] อ่าน ControlModule ไม่ได้ — ใช้ Humanoid.MoveDirection แทน"
			)
		end
	end)

	-- ขนาดเวกเตอร์เดิน 0..1 (ความสูงของ Y ไม่นับ) · ถ้าอ่านจาก ControlModule ไม่ได้ใช้ MoveDirection ของ Humanoid
	local function readMoveMagnitude(humanoid: Humanoid): number
		local controls = controlModule
		if controls ~= nil and controlReadFailures < 3 then
			local ok, vector = pcall(function()
				return controls:GetMoveVector()
			end)
			if ok and typeof(vector) == "Vector3" then
				return math.min(Vector3.new(vector.X, 0, vector.Z).Magnitude, 1)
			end
			controlReadFailures += 1
		end
		return math.min(humanoid.MoveDirection.Magnitude, 1)
	end

	-- ระดับ 0..tierCount จากขนาดเวกเตอร์ (analog) · ระดับเดิมถูกถือไว้จนขนาดต่ำกว่าวงนั้นเกิน Hysteresis (กันกระโดดไปมาตรงขอบวง)
	local heldAnalogTier = 0
	local function tierFromMagnitude(magnitude: number): number
		local raw = 0
		for index, fraction in MoveCfg.RingFractions do
			if magnitude >= fraction then
				raw = index
			end
		end
		local held = math.min(heldAnalogTier, tierCount)
		while held > raw and magnitude < MoveCfg.RingFractions[held] - MoveCfg.Hysteresis do
			held -= 1
		end
		local tier = math.min(math.max(raw, held), tierCount)
		heldAnalogTier = tier
		return tier
	end

	-- ===== วงกลมรอบจอยสติ๊ก (มือถือ) =====
	local ringUi: RingUi? = nil
	local touchGui: ScreenGui? = nil
	local startImage: GuiObject? = nil
	local endImage: GuiObject? = nil
	local nextFindClock = 0
	local calibratedRadius: number? = nil
	local labelsUntilClock = 0
	local lastRingCenter = Vector2.new(-1, -1)
	local lastRingRadius = -1
	local lastShownTier = -1
	local lastCappedTier = -1
	local lastLabelsShown = false

	local function buildRingUi(): RingUi
		local gui = Instance.new("ScreenGui")
		gui.Name = "MoveTierRings"
		gui.ResetOnSpawn = false
		gui.DisplayOrder = 0
		gui.Enabled = false
		gui.Parent = player:WaitForChild("PlayerGui")

		local rings: { Frame } = {}
		local strokes: { UIStroke } = {}
		local labels: { TextLabel } = {}
		for index = 1, tierCount do
			local ring = Instance.new("Frame")
			ring.Name = "Ring" .. index
			ring.AnchorPoint = Vector2.new(0.5, 0.5)
			ring.BackgroundTransparency = 1
			ring.BorderSizePixel = 0
			ring.Active = false -- ห้ามกินการแตะ ให้ทะลุถึงจอยสติ๊กข้างใต้
			ring.Parent = gui
			local corner = Instance.new("UICorner")
			corner.CornerRadius = UDim.new(0.5, 0)
			corner.Parent = ring
			local stroke = Instance.new("UIStroke")
			stroke.Thickness = UiCfg.StrokeThickness
			stroke.Color = UiCfg.IdleColor
			stroke.Transparency = UiCfg.IdleTransparency
			stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
			stroke.Parent = ring
			table.insert(rings, ring)
			table.insert(strokes, stroke)

			local label = Instance.new("TextLabel")
			label.Name = "Label" .. index
			label.AnchorPoint = Vector2.new(0.5, 1)
			label.BackgroundTransparency = 1
			label.Size = UDim2.fromOffset(60, UiCfg.LabelTextSize + 4)
			label.Font = Enum.Font.GothamBold
			label.TextSize = UiCfg.LabelTextSize
			label.TextColor3 = UiCfg.IdleColor
			label.TextStrokeTransparency = 0.4
			label.Text = MoveCfg.Tiers[index].Name
			label.Visible = false
			label.Active = false
			label.Parent = gui
			table.insert(labels, label)
		end
		return { gui = gui, rings = rings, strokes = strokes, labels = labels }
	end

	-- หา ThumbstickStart (วงที่ย้ายตามนิ้ว) ใน TouchGui · ไม่มี (เช่นใช้จอยสติ๊กแบบอื่น) = ไม่วาดวง
	local function findStick()
		local playerGui = player:FindFirstChildOfClass("PlayerGui")
		local found = if playerGui ~= nil then playerGui:FindFirstChild("TouchGui") else nil
		if found == nil or not found:IsA("ScreenGui") then
			touchGui, startImage, endImage = nil, nil, nil
			return
		end
		touchGui = found
		startImage, endImage = nil, nil
		for _, descendant in found:GetDescendants() do
			if descendant.Name == "ThumbstickStart" and descendant:IsA("GuiObject") then
				startImage = descendant
			elseif descendant.Name == "ThumbstickEnd" and descendant:IsA("GuiObject") then
				endImage = descendant
			end
		end
	end

	local function setRingsVisible(visible: boolean)
		local ui = ringUi
		if ui ~= nil and ui.gui.Enabled ~= visible then
			ui.gui.Enabled = visible
		end
	end

	-- อัปเดตวง/ป้าย · tier = ระดับที่ลากอยู่ตอนนี้ (ก่อนจำกัด) · cappedTier = ระดับสูงสุดที่ใช้ได้ตอนนี้
	local function updateRings(magnitude: number, tier: number, cappedTier: number)
		if not UiCfg.Enabled or not touchMode then
			setRingsVisible(false)
			return
		end
		local now = os.clock()
		local start = startImage
		if start == nil or start.Parent == nil or touchGui == nil or touchGui.Parent == nil then
			if now < nextFindClock then
				setRingsVisible(false)
				return
			end
			nextFindClock = now + FIND_STICK_INTERVAL_SECONDS
			findStick()
			start = startImage
		end
		local tg = touchGui
		if start == nil or tg == nil or start.AbsoluteSize.X < 1 then
			setRingsVisible(false)
			return
		end
		-- โชว์วงเฉพาะตอนจอยสติ๊กใช้งานอยู่: กำลังลาก (ขนาดเวกเตอร์ > 0) หรือวงเริ่มต้นมองเห็นจริง (Visible และไม่โปร่งใสเต็ม)
		-- จอยสติ๊กแบบไดนามิกอาจซ่อนด้วยความโปร่งใสโดยยัง Visible = true จึงต้องเช็ก ImageTransparency ด้วย
		local stickShown = start.Visible
		if stickShown and (start:IsA("ImageLabel") or start:IsA("ImageButton")) then
			stickShown = start.ImageTransparency < 1
		end
		if magnitude <= MIN_MOVE_MAGNITUDE and not stickShown then
			setRingsVisible(false)
			return
		end
		if ringUi == nil then
			ringUi = buildRingUi()
		end
		local ui = ringUi
		if ui == nil then
			return
		end
		-- ใช้พิกัดชุดเดียวกับ TouchGui (inset เหมือนกัน) ตำแหน่งจึงตรงกันไม่ว่าเครื่องมีรอยบากหรือไม่
		if ui.gui.IgnoreGuiInset ~= tg.IgnoreGuiInset then
			ui.gui.IgnoreGuiInset = tg.IgnoreGuiInset
		end
		if ui.gui.ScreenInsets ~= tg.ScreenInsets then
			ui.gui.ScreenInsets = tg.ScreenInsets
		end

		local center = start.AbsolutePosition + start.AbsoluteSize / 2
		local radius = calibratedRadius or (start.AbsoluteSize.X / 2 * UiCfg.DefaultRadiusFraction)
		-- ปรับรัศมีเต็มความเร็วจากตำแหน่งปุ่มลากจริง: ระยะจากกลาง ÷ ขนาดเวกเตอร์ = รัศมีที่ขนาดเวกเตอร์ = 1 (ความสัมพันธ์เป็นเส้นตรงในจอยสติ๊กแบบไดนามิก)
		local knob = endImage
		if
			knob ~= nil
			and knob.Parent ~= nil
			and magnitude >= CALIBRATE_MIN_MAGNITUDE
			and magnitude <= CALIBRATE_MAX_MAGNITUDE
		then
			local knobCenter = knob.AbsolutePosition + knob.AbsoluteSize / 2
			local sample = (knobCenter - center).Magnitude / magnitude
			if sample > MIN_RADIUS_PIXELS then
				radius = radius + (sample - radius) * CALIBRATE_BLEND
				calibratedRadius = radius
			end
		end
		radius = math.max(radius, MIN_RADIUS_PIXELS)

		if (center - lastRingCenter).Magnitude >= 0.5 or math.abs(radius - lastRingRadius) >= 0.5 then
			lastRingCenter, lastRingRadius = center, radius
			for index, ring in ui.rings do
				local r = radius * MoveCfg.RingFractions[index]
				ring.Size = UDim2.fromOffset(r * 2, r * 2)
				ring.Position = UDim2.fromOffset(center.X, center.Y)
				ui.labels[index].Position = UDim2.fromOffset(center.X, center.Y - r + UiCfg.LabelTextSize * 0.4)
			end
		end

		-- ป้ายชื่อโชว์ตอนแตะอยู่ และค้างไว้ครู่หนึ่งหลังปล่อย
		if magnitude > MIN_MOVE_MAGNITUDE then
			labelsUntilClock = now + UiCfg.LabelHoldSeconds
		end
		local labelsShown = now < labelsUntilClock
		if tier ~= lastShownTier or cappedTier ~= lastCappedTier or labelsShown ~= lastLabelsShown then
			lastShownTier, lastCappedTier, lastLabelsShown = tier, cappedTier, labelsShown
			for index, stroke in ui.strokes do
				local usable = index <= cappedTier
				if not usable then
					stroke.Transparency = UiCfg.CappedTransparency
					stroke.Color = UiCfg.IdleColor
				elseif index <= tier then
					stroke.Transparency = UiCfg.ActiveTransparency
					stroke.Color = UiCfg.ActiveColor
				else
					stroke.Transparency = UiCfg.IdleTransparency
					stroke.Color = UiCfg.IdleColor
				end
				local label = ui.labels[index]
				label.Visible = labelsShown and usable
				label.TextColor3 = if index == math.min(tier, cappedTier) then UiCfg.ActiveColor else UiCfg.IdleColor
			end
		end
		setRingsVisible(true)
	end

	-- ===== ทุกเฟรม (หลัง ControlModule ที่ลำดับ Input) =====
	local lastDebugClock = 0
	RunService:BindToRenderStep(RENDER_STEP_NAME, Enum.RenderPriority.Input.Value + 1, function()
		local character = player.Character
		local humanoid = if character ~= nil then character:FindFirstChildOfClass("Humanoid") else nil
		local root = if character ~= nil then character:FindFirstChild("HumanoidRootPart") else nil
		if character == nil or humanoid == nil or root == nil or not root:IsA("BasePart") or humanoid.Health <= 0 then
			setRingsVisible(false)
			return
		end

		local stateName = character:GetAttribute("State")
		if stateName == "Downed" then
			-- ล้ม: ความเร็วคลานเป็นของเซิร์ฟเวอร์ · ย้ำกันกรณีค่าระดับของเราไปทับตอนสถานะเพิ่งเปลี่ยน (เซิร์ฟเวอร์ส่งทับครั้งเดียว)
			if humanoid.WalkSpeed ~= Config.Player.DownedWalkSpeed then
				humanoid.WalkSpeed = Config.Player.DownedWalkSpeed
			end
			setRingsVisible(false)
			return
		end
		if (stateName ~= nil and stateName ~= "Alive") or root.Anchored or humanoid.Sit then
			setRingsVisible(false) -- ตาย/มัดบั้งไฟ/บินหนังสติ๊ก/นั่ง: ไม่แตะ WalkSpeed
			return
		end

		local aiming, carrying = getContext()
		local maxTier = tierCount
		if carrying then
			maxTier = math.min(maxTier, MoveCfg.CarryMaxTier)
		end
		if aiming then
			maxTier = math.min(maxTier, aimTierCount)
		end

		local magnitude = readMoveMagnitude(humanoid)
		local moving = magnitude > MIN_MOVE_MAGNITUDE
		local tier: number -- ระดับที่ผู้เล่นต้องการ (ก่อนจำกัด)
		if not moving then
			tier = 0
			heldAnalogTier = 0
		elseif analogMode then
			tier = tierFromMagnitude(magnitude)
		elseif anyHeld(MoveCfg.SneakKeys) then
			tier = 1
		elseif anyHeld(MoveCfg.RunKeys) then
			tier = tierCount
		else
			tier = 2
		end
		local effectiveTier = math.min(tier, maxTier)

		local function speedOf(level: number): number
			if aiming then
				return MoveCfg.AimSpeeds[math.min(level, aimTierCount)]
			end
			return MoveCfg.Tiers[level].Speed
		end

		local targetSpeed: number
		if not moving then
			targetSpeed = speedOf(math.min(MoveCfg.IdleTier, maxTier)) -- ยืนนิ่ง
		elseif effectiveTier == 0 then
			if humanoid.FloorMaterial == Enum.Material.Air then
				-- กลางอากาศ: ไม่ตัดเป็น 0 (ไม่งั้นควบคุมทิศตอนลอยไม่ได้) · ใช้ความเร็วตอนยืนนิ่ง (ขนาดเวกเตอร์เล็กอยู่แล้วจึงขยับน้อย)
				targetSpeed = speedOf(math.min(MoveCfg.IdleTier, maxTier))
			else
				targetSpeed = 0 -- ลากไม่ถึงวงแรก = ไม่ขยับ
			end
		elseif analogMode then
			-- ขนาดเวกเตอร์ < 1 ทำให้ Humanoid เดินช้าลงตามสัดส่วน → ชดเชยด้วยการหาร ให้ผลคูณเท่าความเร็วของระดับ
			targetSpeed = speedOf(effectiveTier) / math.max(magnitude, MIN_DIVISOR)
		else
			targetSpeed = speedOf(effectiveTier) -- คีย์บอร์ดขนาดเวกเตอร์ = 1 อยู่แล้ว
		end
		if humanoid.WalkSpeed ~= targetSpeed then
			humanoid.WalkSpeed = targetSpeed
		end
		currentTierSpeed = speedOf(if effectiveTier > 0 then effectiveTier else math.min(MoveCfg.IdleTier, maxTier))

		updateRings(if analogMode then magnitude else 0, if analogMode then tier else 0, maxTier)

		if Config.Debug.MoveTier then
			local now = os.clock()
			if now - lastDebugClock >= DEBUG_INTERVAL_SECONDS and moving then
				lastDebugClock = now
				local v = root.AssemblyLinearVelocity
				print(
					string.format(
						"[Movement] mag=%.2f tier=%d/%d walkSpeed=%.1f จริง=%.1f stud/วิ (เป้า %.1f)",
						magnitude,
						tier,
						effectiveTier,
						humanoid.WalkSpeed,
						Vector3.new(v.X, 0, v.Z).Magnitude,
						if effectiveTier > 0 then speedOf(effectiveTier) else 0
					)
				)
			end
		end
	end)

	player.CharacterRemoving:Connect(function()
		setRingsVisible(false)
	end)
end

return Movement
