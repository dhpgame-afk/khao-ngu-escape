--!strict
-- Pose: ท่าทางตัวละครด้วยโค้ด (ไม่ใช้ animation asset) · ทุกคนในเกมเห็นท่าของกันและกัน
--   1) ถือปืน/ประทัด/ไม้กวด → ตัวหันตามทิศกล้องตลอด (เล็งแบบเกมยิงปืน) เฉพาะตัวละครของเราเอง
--   2) ถือปืน → แขนขวายกชี้ตามมุมก้ม/เงยของกล้อง · กดเล็ง = สองมือ (แขนซ้ายเอื้อมมาประคองหน้าปืน)
--   3) ถือประทัด → แขนขวายกชู + ท่าขว้างสั้น ๆ ตอนขว้าง
-- ที่มาของข้อมูล: เซิร์ฟเวอร์ตั้ง Attribute บนตัวละคร (ผ่านการตรวจแล้ว) — PoseKind ("Gun"/"Firecracker"/"Broom"/"") · Aiming · AimPitch · HeldItem
--   PoseKind = "" แต่ HeldItem ไม่ว่าง (ห้องรอ/ถือของ/โทร/ล้ม?) = ท่า "ถือต่ำ": ยกแขนขวาครึ่งหนึ่ง ปากปืน/ประทัดชี้ไปข้างหน้า-ลง ไม่หันตามกล้อง ไม่เล็ง
-- ตัวละครของเราใช้มุมกล้องสดเอง (ลื่นกว่ารอ Attribute กลับมา) แล้วส่งมุม/สถานะเล็งให้เซิร์ฟเวอร์ผ่าน remote CombatPose (จำกัดความถี่)
-- แขนขยับโดยแก้ C0 ของข้อต่อไหล่ (Motor6D) ฝั่ง client ล้วน ๆ — ไม่ replicate · ทุกเครื่องคำนวณท่าเองจาก Attribute เดียวกัน

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Config = require(ReplicatedStorage.Shared.Config)

local PoseCfg = Config.Pose
local RENDER_STEP_NAME = "KhaoNguPoseFacing"
local REMOTE_WAIT_SECONDS = 10
local SWEEP_INTERVAL_SECONDS = 1 -- กวาดลบสถานะของตัวละครที่หายไปทุกกี่วินาที

local Pose = {}

type ArmState = {
	motor: Motor6D,
	baseC0: CFrame, -- C0 เดิมของข้อต่อ (ก่อนเราแก้)
	angle: number, -- องศาที่ยกอยู่ตอนนี้ (นุ่มนวลเข้าหาเป้าหมาย)
	yaw: number, -- องศาที่หมุนเข้า/ออกตอนนี้
	modified: boolean, -- เราเขียน C0 ทับอยู่ไหม (ต้องคืนค่าเมื่อเลิก)
}

type CharState = {
	right: ArmState?,
	left: ArmState?,
	pitch: number, -- มุมก้ม/เงยที่ใช้แสดง (นุ่มนวล)
	throwStart: number?, -- os.clock ตอนเริ่มท่าขว้าง
}

export type Api = {
	setAiming: (aiming: boolean) -> (), -- Controls บอกว่าผู้เล่นกดเล็งอยู่ (ใช้กับตัวละครของเราเอง)
	playThrow: (character: Model) -> (), -- เล่นท่าขว้างประทัด
}

-- เก็บสถานะต่อตัวละคร · ค่าในตารางอ้างถึง Motor6D ของตัวละครจึงไม่หลุดจากความจำเอง → ต้องลบทิ้งเมื่อตัวละครหาย (ดู sweepStates)
local states: { [Model]: CharState } = {}

-- ===== ตัวช่วยหาข้อต่อไหล่ (รองรับ R15 และ R6) =====

local function findShoulder(character: Model, right: boolean): Motor6D?
	local sideName = if right then "Right" else "Left"
	local upperArm = character:FindFirstChild(sideName .. "UpperArm") -- R15
	if upperArm ~= nil then
		local motor = upperArm:FindFirstChild(sideName .. "Shoulder")
		if motor ~= nil and motor:IsA("Motor6D") then
			return motor
		end
	end
	local torso = character:FindFirstChild("Torso") -- R6
	if torso ~= nil then
		local motor = torso:FindFirstChild(sideName .. " Shoulder")
		if motor ~= nil and motor:IsA("Motor6D") then
			return motor
		end
	end
	return nil
end

-- ใช้กับท่าฟาดไม้กวด (Fx): ถ้าตอนนี้เราแก้ C0 อยู่ ให้ใช้ค่าเดิมก่อนแก้ ไม่งั้นท่าฟาดจะจำท่ายกปืนเป็นท่าตั้งต้นแล้วคืนค่าผิด
function Pose.baseC0(motor: Motor6D): CFrame
	for _, state in states do
		local right, left = state.right, state.left
		if right ~= nil and right.motor == motor and right.modified then
			return right.baseC0
		end
		if left ~= nil and left.motor == motor and left.modified then
			return left.baseC0
		end
	end
	return motor.C0
end

local function getState(character: Model): CharState
	local state = states[character]
	if state == nil then
		state = { right = nil, left = nil, pitch = 0, throwStart = nil }
		states[character] = state
	end
	return state
end

-- สร้าง/คืนข้อมูลแขน (ถ้าข้อต่อถูกสร้างใหม่ เช่นเกิดใหม่ → เริ่มใหม่)
local function ensureArm(character: Model, state: CharState, right: boolean): ArmState?
	local existing = if right then state.right else state.left
	if existing ~= nil and existing.motor.Parent ~= nil then
		return existing
	end
	local motor = findShoulder(character, right)
	if motor == nil then
		return nil
	end
	local arm: ArmState = { motor = motor, baseC0 = motor.C0, angle = 0, yaw = 0, modified = false }
	if right then
		state.right = arm
	else
		state.left = arm
	end
	return arm
end

local function restoreArm(arm: ArmState)
	if arm.modified then
		if arm.motor.Parent ~= nil then
			arm.motor.C0 = arm.baseC0
		end
		arm.modified = false
	end
	arm.angle = 0
	arm.yaw = 0
end

-- ขยับแขนเข้าหาท่าเป้าหมาย (alpha = ความเร็วเข้าหา) แล้วเขียน C0 · active = true คือยังมีท่าอยู่ (false = กำลังกลับท่าห้อยปกติ)
local function updateArm(arm: ArmState, targetAngle: number, targetYaw: number, active: boolean, alpha: number)
	arm.angle += (targetAngle - arm.angle) * alpha
	arm.yaw += (targetYaw - arm.yaw) * alpha
	if not active and math.abs(arm.angle) < 0.5 and math.abs(arm.yaw) < 0.5 then
		restoreArm(arm)
		return
	end
	local base = arm.baseC0
	-- หมุนรอบแกนของ "ลำตัว" ตรงจุดไหล่: ยกแขนรอบแกน X (บวก = ไปข้างหน้า) แล้วเบนเข้า/ออกรอบแกน Y
	-- ใช้ได้ทั้ง R15 และ R6 และทั้งแขนซ้าย/ขวา เพราะหมุนในกรอบลำตัวแล้วค่อยคูณด้วยการหมุนเดิมของข้อต่อ
	local rotation = CFrame.Angles(0, math.rad(arm.yaw), 0) * CFrame.Angles(math.rad(arm.angle), 0, 0)
	local desired = CFrame.new(base.Position) * rotation * base.Rotation
	-- Animate (ท่าเดิน/ท่ายืน) เขียน Transform ซ้อนบน C0 ทำให้แขนที่ยกไว้แกว่งตามจังหวะเดิน
	-- ชดเชยด้วย Transform ผกผัน: C0 * Transform = desired พอดี → แขนนิ่งอยู่ในท่าที่ต้องการ
	arm.motor.C0 = desired * arm.motor.Transform:Inverse()
	arm.modified = true
end

-- รูปคลื่นท่าขว้าง (องศาที่บวกเพิ่มกับมุมแขนขวา): ง้างขึ้น → สะบัดลง → กลับ
local function smoothstep(t: number): number
	return t * t * (3 - 2 * t)
end

local function throwOffsetDegrees(startClock: number, now: number): number?
	local t = (now - startClock) / PoseCfg.ThrowSeconds
	if t >= 1 then
		return nil
	end
	local windupEnd = PoseCfg.ThrowWindupFraction
	local strikeEnd = PoseCfg.ThrowStrikeEndFraction
	if t < windupEnd then
		return PoseCfg.ThrowWindupDegrees * smoothstep(t / windupEnd)
	elseif t < strikeEnd then
		local k = smoothstep((t - windupEnd) / (strikeEnd - windupEnd))
		return PoseCfg.ThrowWindupDegrees + (PoseCfg.ThrowStrikeDegrees - PoseCfg.ThrowWindupDegrees) * k
	end
	local k = smoothstep((t - strikeEnd) / (1 - strikeEnd))
	return PoseCfg.ThrowStrikeDegrees * (1 - k)
end

-- ===== สถานะของตัวละครเราเอง (ตั้งใน renderUpdate · ใช้ใน armUpdate) =====
local localAimingRequested = false -- ผู้เล่นกดเล็งอยู่ไหม (Controls บอก)
local localPitch = 0 -- มุมก้ม/เงยจากกล้องสด (องศา · บวก = เงย)

local function readKind(character: Model): string
	local kind = character:GetAttribute("PoseKind")
	if type(kind) == "string" then
		return kind
	end
	return ""
end

local function isAliveState(character: Model): boolean
	local value = character:GetAttribute("State")
	return value == nil or value == "Alive"
end

-- อัปเดตแขนของตัวละครหนึ่งตัวต่อเฟรม (ทุกคน)
local function updateCharacter(player: Player, character: Model, dt: number, now: number)
	local state = getState(character)
	local isLocal = player == Players.LocalPlayer
	local alive = isAliveState(character)
	local kind = if alive then readKind(character) else ""
	-- ถือต่ำ: มีของในมือ (เซิร์ฟเวอร์ตั้ง HeldItem) แต่ใช้ท่าเต็มไม่ได้ในตอนนี้ (ห้องรอ/ถือของ/โทรเรียกเพื่อน)
	local heldItem = character:GetAttribute("HeldItem")
	local lowReady = alive and kind == "" and (heldItem == "Gun" or heldItem == "Firecracker")
	local aiming: boolean
	local pitchTarget: number
	if isLocal then
		aiming = localAimingRequested and kind == "Gun"
		pitchTarget = localPitch
	else
		aiming = character:GetAttribute("Aiming") == true and kind == "Gun"
		local replicated = character:GetAttribute("AimPitch")
		pitchTarget = if type(replicated) == "number" then replicated else 0
	end
	local alpha = 1 - math.exp(-PoseCfg.SmoothRate * dt)
	state.pitch += (pitchTarget - state.pitch) * alpha

	local right = ensureArm(character, state, true)
	local left = ensureArm(character, state, false)
	if right == nil and left == nil then
		return
	end

	-- ท่าขว้างประทัดเล่นตามเวลาของมันเสมอ ไม่ขึ้นกับว่าตอนนี้ถือช่องไหน (ลูกสุดท้ายแล้วสลับกลับไปปืน / ขว้างด้วยปุ่ม G จากช่องปืน)
	local throwDegrees = 0
	local throwStart = state.throwStart
	if throwStart ~= nil then
		local offset = throwOffsetDegrees(throwStart, now)
		if offset == nil then
			state.throwStart = nil
		else
			throwDegrees = offset
		end
	end

	if kind == "Broom" then
		-- ไม้กวด: แขนปล่อยให้ท่าฟาดของ Fx คุม (คืนค่าทันที ไม่ให้ซ้อนกับท่าฟาด)
		if right ~= nil then
			restoreArm(right)
		end
		if left ~= nil then
			restoreArm(left)
		end
		return
	end

	local rightAngle = 0
	local rightYaw = 0
	local rightActive = false
	local leftAngle = 0
	local leftYaw = 0
	local leftActive = false
	if kind == "Gun" then
		rightActive = true
		rightAngle = PoseCfg.GunArmBaseDegrees + state.pitch * PoseCfg.GunArmPitchFactor
		rightYaw = PoseCfg.GunHipRightYawDegrees
		if aiming then
			rightYaw = PoseCfg.AimRightYawDegrees
			leftActive = true
			leftAngle = rightAngle + PoseCfg.AimLeftExtraDegrees
			leftYaw = PoseCfg.AimLeftYawDegrees
		end
	elseif kind == "Firecracker" then
		rightActive = true
		rightAngle = PoseCfg.FirecrackerArmBaseDegrees + state.pitch * PoseCfg.FirecrackerArmPitchFactor
	elseif lowReady then
		rightActive = true
		rightAngle = PoseCfg.LowReadyArmDegrees
	end
	if throwDegrees ~= 0 then
		rightActive = true
		rightAngle += throwDegrees
	end

	if right ~= nil then
		updateArm(right, rightAngle, rightYaw, rightActive, alpha)
	end
	if left ~= nil then
		updateArm(left, leftAngle, leftYaw, leftActive, alpha)
	end
end

-- ===== ตัวละครของเราเอง: หันตามกล้อง + ส่งท่าทางให้เซิร์ฟเวอร์ =====

function Pose.start(): Api
	local player = Players.LocalPlayer
	-- รอ remote ไม่เกิน 10 วิ: ถ้าไม่มา (เซิร์ฟเวอร์ยังไม่พร้อม) ก็แค่ไม่ส่งท่าทาง ไม่ให้ client ค้างตอนเริ่ม
	local remotes = ReplicatedStorage:WaitForChild("Remotes", REMOTE_WAIT_SECONDS)
	local poseCandidate = if remotes ~= nil then remotes:WaitForChild("CombatPose", REMOTE_WAIT_SECONDS) else nil
	local poseRemote: RemoteEvent? = nil
	if poseCandidate ~= nil and poseCandidate:IsA("RemoteEvent") then
		poseRemote = poseCandidate
	else
		warn(
			"[Pose] ไม่พบ remote CombatPose — จะไม่ส่งมุมก้มเงย/สถานะเล็งให้เซิร์ฟเวอร์"
		)
	end

	local autoRotateOverridden = false -- โมดูลนี้เป็นคนปิด AutoRotate เอง (true → ต้องคืนค่า · ถ้าระบบอื่นปิดไว้ก่อน เช่น shift-lock = ไม่แตะ)
	local overriddenHumanoid: Humanoid? = nil
	local forceSend = true -- ต้องส่งสถานะเล็งทันทีรอบถัดไป (ตั้งเมื่อกลับมาถือปืน)
	local lastSentAiming = false
	local lastSentPitch = 0
	local lastSendClock = 0

	local function releaseAutoRotate()
		if autoRotateOverridden then
			local humanoid = overriddenHumanoid
			if humanoid ~= nil and humanoid.Parent ~= nil then
				humanoid.AutoRotate = true
			end
			autoRotateOverridden = false
			overriddenHumanoid = nil
		end
	end

	-- ทำงานหลังกล้องอัปเดตแล้ว (ลำดับสูงกว่า Camera) ตัวละครจึงหันตามทิศกล้องของเฟรมนี้พอดี
	local function renderUpdate()
		local character = player.Character
		local camera = Workspace.CurrentCamera
		local humanoid = if character ~= nil then character:FindFirstChildOfClass("Humanoid") else nil
		local root = if character ~= nil then character:FindFirstChild("HumanoidRootPart") else nil
		if
			character == nil
			or camera == nil
			or humanoid == nil
			or root == nil
			or not root:IsA("BasePart")
			or humanoid.Health <= 0
		then
			releaseAutoRotate()
			return
		end

		local look = camera.CFrame.LookVector
		localPitch = math.deg(math.asin(math.clamp(look.Y, -1, 1)))

		local kind = if isAliveState(character) then readKind(character) else ""

		-- หันตัวตามกล้อง: ไม่ทำตอนถูกตรึง (มัดบั้งไฟ/บินหนังสติ๊ก = Anchored) · ห้องรอ/ล้ม/ถือของ kind = "" → คืน AutoRotate
		if PoseCfg.FaceCamera and kind ~= "" and not root.Anchored then
			if overriddenHumanoid ~= humanoid then
				releaseAutoRotate()
			end
			-- ปิดเองเฉพาะตอนมันเป็น true (ถ้าปิดอยู่แล้วโดยระบบอื่น เช่น shift-lock บน PC จะไม่ยุ่งและไม่คืนค่าให้)
			if humanoid.AutoRotate then
				humanoid.AutoRotate = false
				autoRotateOverridden = true
				overriddenHumanoid = humanoid
			end
			local flat = Vector3.new(look.X, 0, look.Z)
			if flat.Magnitude > 0.05 then -- มองดิ่งขึ้น/ลงเกือบตรง = ไม่มีทิศแนวราบ คงทิศเดิม
				root.CFrame = CFrame.lookAt(root.Position, root.Position + flat)
			end
		else
			releaseAutoRotate()
		end

		-- ส่งมุมก้มเงย + สถานะเล็งให้เซิร์ฟเวอร์ (ให้คนอื่นเห็นท่า และให้เซิร์ฟเวอร์คิดการกระจายกระสุนตอนเล็ง)
		-- ส่งเฉพาะเมื่อเปลี่ยน (จำกัดความถี่) และส่งซ้ำทุก SendHeartbeatSeconds เผื่อค่าฝั่งเซิร์ฟเวอร์ถูกเคลียร์
		-- เซิร์ฟเวอร์เคลียร์สถานะเล็งทุกครั้งที่ไม่ได้ถือปืน → ออกจากท่าปืนแล้วต้องส่งใหม่ทันทีเมื่อกลับมา (forceSend)
		if kind ~= "Gun" then
			forceSend = true
		end
		local remote = poseRemote
		if remote ~= nil and (kind == "Gun" or kind == "Firecracker") then
			local aiming = localAimingRequested and kind == "Gun"
			local pitch = math.clamp(math.round(localPitch), -PoseCfg.MaxPitchDegrees, PoseCfg.MaxPitchDegrees)
			local now = os.clock()
			local sinceSend = now - lastSendClock
			local changed = aiming ~= lastSentAiming
				or math.abs(pitch - lastSentPitch) >= PoseCfg.SendPitchStepDegrees
				or forceSend
			-- ค่าเล็งที่เซิร์ฟเวอร์ยืนยัน (Attribute Aiming) ไม่ตรงกับที่เราต้องการ = คำขอเมื่อกี้อาจถูกทิ้ง → ส่งซ้ำทุก AimResendSeconds
			local aimMismatch = (character:GetAttribute("Aiming") == true) ~= aiming
			if
				(changed and sinceSend >= PoseCfg.SendMinIntervalSeconds)
				or (aimMismatch and sinceSend >= PoseCfg.AimResendSeconds)
				or sinceSend >= PoseCfg.SendHeartbeatSeconds
			then
				lastSendClock = now
				lastSentAiming = aiming
				lastSentPitch = pitch
				forceSend = false
				remote:FireServer(aiming, pitch)
			end
		end
	end

	RunService:BindToRenderStep(RENDER_STEP_NAME, Enum.RenderPriority.Camera.Value + 1, renderUpdate)

	-- แขน: ทำหลังระบบอนิเมชันอัปเดต (PreSimulation) เพื่อให้ชดเชย Transform ของท่าเดินได้ตรงเฟรม
	-- รายชื่อผู้เล่นเก็บไว้เอง ไม่เรียก GetPlayers() ทุกเฟรม · ลบสถานะของตัวละครที่ออกไป/ถูกทำลาย กันความจำรั่ว
	local playerList: { Player } = Players:GetPlayers()
	Players.PlayerAdded:Connect(function(added: Player)
		table.insert(playerList, added)
	end)
	Players.PlayerRemoving:Connect(function(leaving: Player)
		local index = table.find(playerList, leaving)
		if index ~= nil then
			table.remove(playerList, index)
		end
		local character = leaving.Character
		if character ~= nil then
			states[character] = nil
		end
	end)

	local sinceSweep = 0
	RunService.PreSimulation:Connect(function(dt: number)
		local now = os.clock()
		for _, other in playerList do
			local character = other.Character
			if character ~= nil and character.Parent ~= nil then
				updateCharacter(other, character, dt, now)
			end
		end
		sinceSweep += dt
		if sinceSweep >= SWEEP_INTERVAL_SECONDS then
			sinceSweep = 0
			for model in states do
				if model.Parent == nil then
					states[model] = nil -- ตัวละครเก่าที่ถูกถอดออกจากเกม (เกิดใหม่/ตาย)
				end
			end
		end
	end)

	player.CharacterRemoving:Connect(function(character: Model)
		releaseAutoRotate()
		states[character] = nil
	end)

	return {
		setAiming = function(aiming: boolean)
			localAimingRequested = aiming
		end,
		playThrow = function(character: Model)
			getState(character).throwStart = os.clock()
		end,
	}
end

return Pose
