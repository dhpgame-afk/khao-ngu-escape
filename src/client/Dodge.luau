--!strict
-- Dodge: กระโจนหลบ — แตะปุ่มกระโดด (หรือกด Space) 2 ครั้งติดกัน = พุ่งไปทางที่กำลังเดิน (ยืนนิ่ง = ทางที่หันหน้า)
-- ฝั่ง client ล้วน ๆ (ฟิสิกส์ตัวละครของตัวเองเป็นของ client · ไม่มี remote · ปิดระบบกันโกงตามที่เจ้าของสั่ง)
-- แตะครั้งแรก = กระโดดตามปกติ (ไม่ขัด) · แตะครั้งที่ 2 = พุ่งทันที และยังปล่อยให้กระโดดต่อได้ตามปกติ (กลายเป็นกระโจนข้ามอากาศ)
-- พุ่งด้วย LinearVelocity โหมดระนาบ (XZ) → บังคับเฉพาะแนวนอน แรงโน้มถ่วง/แรงกระโดดยังทำงานตามเดิม

local Debris = game:GetService("Debris")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Config = require(ReplicatedStorage.Shared.Config)
local Fx = require(script.Parent.Fx)
local Movement = require(script.Parent.Movement)

local Dodge = {}

export type Api = {
	-- เรียกทุกครั้งที่ผู้เล่นแตะปุ่มกระโดดบนจอ (คีย์บอร์ด Space ดักเองในโมดูลนี้)
	onJumpTap: () -> (),
}

-- canDodge: ตัวตัดสินจากภายนอก (Controls) เช่น ถือของอยู่ = หลบไม่ได้
function Dodge.start(canDodge: () -> boolean): Api
	local player = Players.LocalPlayer
	local cfg = Config.Dodge

	local lastTapClock = -math.huge -- เวลาแตะกระโดดครั้งก่อน (ใช้จับแตะ 2 ครั้ง)
	local lastDodgeClock = -math.huge -- เวลาเริ่มพุ่งครั้งก่อน (ใช้คูลดาวน์)
	local activeVelocity: LinearVelocity? = nil
	local activeAttachment: Attachment? = nil
	local stopClock = 0
	local stepConnection: RBXScriptConnection? = nil
	local activeRoot: BasePart? = nil
	local activeHumanoid: Humanoid? = nil

	local function stopDash()
		-- จบพุ่ง: จำกัดความเร็วแนวนอนไม่เกินความเร็วของระดับที่เดินอยู่ (ไม่ใช้ WalkSpeed ตรง ๆ เพราะถูกขยายชดเชยตอนลากจอยสติ๊กไม่สุด) (ทิศเดิม คง Y) กันลื่นไกลตอนพุ่งกลางอากาศ
		local root, humanoid = activeRoot, activeHumanoid
		activeRoot, activeHumanoid = nil, nil
		if root ~= nil and humanoid ~= nil and root.Parent ~= nil and not root.Anchored then
			local v = root.AssemblyLinearVelocity
			local horizontal = Vector3.new(v.X, 0, v.Z)
			local limit = Movement.currentSpeed()
			if horizontal.Magnitude > limit then
				local clamped = horizontal.Unit * limit
				root.AssemblyLinearVelocity = Vector3.new(clamped.X, v.Y, clamped.Z)
			end
		end
		if stepConnection ~= nil then
			stepConnection:Disconnect()
			stepConnection = nil
		end
		if activeVelocity ~= nil then
			activeVelocity:Destroy()
			activeVelocity = nil
		end
		if activeAttachment ~= nil then
			activeAttachment:Destroy()
			activeAttachment = nil
		end
	end

	-- ทิศพุ่งแนวนอน: ใช้ MoveDirection ตอนกำลังเดิน (ไม่ใช่ทิศที่หัน เพราะ Pose หันตามกล้องตอนถืออาวุธ) · ยืนนิ่ง = ทิศที่หันหน้า
	local function pickDirection(root: BasePart, humanoid: Humanoid): Vector3?
		local move = humanoid.MoveDirection
		local flatMove = Vector3.new(move.X, 0, move.Z)
		if flatMove.Magnitude >= cfg.MinMoveMagnitude then
			return flatMove.Unit
		end
		local look = root.CFrame.LookVector
		local flatLook = Vector3.new(look.X, 0, look.Z)
		if flatLook.Magnitude > 0.01 then
			return flatLook.Unit
		end
		return nil
	end

	-- คืน true ถ้าพุ่งสำเร็จ
	local function tryDodge(): boolean
		local character = player.Character
		if character == nil then
			return false
		end
		local humanoid = character:FindFirstChildOfClass("Humanoid")
		local root = character:FindFirstChild("HumanoidRootPart")
		if humanoid == nil or root == nil or not root:IsA("BasePart") then
			return false
		end
		-- เงื่อนไข: มีชีวิตปกติ · ไม่ถูกตรึง (มัดบั้งไฟ/บินหนังสติ๊ก = Anchored) · ไม่ถือของ · ไม่นั่ง
		local stateName = character:GetAttribute("State")
		if stateName ~= nil and stateName ~= "Alive" then
			return false
		end
		if humanoid.Health <= 0 or root.Anchored or humanoid.Sit or not canDodge() then
			return false
		end
		if os.clock() - lastDodgeClock < cfg.CooldownSeconds then
			return false
		end
		local direction = pickDirection(root, humanoid)
		if direction == nil then
			return false
		end

		stopDash() -- กันซ้อน (ปกติคูลดาวน์กันไว้แล้ว)
		lastDodgeClock = os.clock()
		lastTapClock = -math.huge -- แตะที่ 3 ไม่นับต่อเนื่อง

		local attachment = Instance.new("Attachment")
		attachment.Name = "DodgeAttachment"
		attachment.Parent = root
		local velocity = Instance.new("LinearVelocity")
		velocity.Name = "DodgeVelocity"
		velocity.Attachment0 = attachment
		velocity.RelativeTo = Enum.ActuatorRelativeTo.World
		velocity.VelocityConstraintMode = Enum.VelocityConstraintMode.Plane
		velocity.PrimaryTangentAxis = Vector3.xAxis
		velocity.SecondaryTangentAxis = Vector3.zAxis
		velocity.PlaneVelocity = Vector2.new(direction.X, direction.Z) * cfg.Speed
		velocity.ForceLimitMode = Enum.ForceLimitMode.Magnitude
		velocity.MaxForce = root.AssemblyMass * cfg.Speed * cfg.ForceMultiplier
		velocity.Parent = root
		activeAttachment = attachment
		activeVelocity = velocity
		-- ผูกตัวแปรที่ผ่านการเช็ก nil แล้วไว้ใน local ใหม่ ให้ closure ด้านล่างอ่านชนิดถูกต้องใน strict mode
		local rootPart: BasePart = root
		local humanoidInstance: Humanoid = humanoid
		activeRoot = rootPart
		activeHumanoid = humanoidInstance

		-- กระชากทันทีหนึ่งครั้ง (แนวนอนเท่านั้น คงความเร็วแนวตั้งเดิม) ให้ออกตัวเร็วไม่รอให้แรงสะสม
		local current = root.AssemblyLinearVelocity
		root.AssemblyLinearVelocity = Vector3.new(direction.X * cfg.Speed, current.Y, direction.Z * cfg.Speed)

		if humanoid.FloorMaterial ~= Enum.Material.Air then -- ฝุ่นเฉพาะตอนอยู่บนพื้น
			Fx.dust(root.Position - Vector3.new(0, humanoid.HipHeight + root.Size.Y / 2 - 0.2, 0))
		end

		-- เลิกพุ่งเมื่อครบเวลา หรือถูกตรึง/ล้ม/ตาย/ถือของระหว่างพุ่ง
		stopClock = os.clock() + cfg.Seconds
		stepConnection = RunService.Heartbeat:Connect(function()
			local liveState = character:GetAttribute("State")
			if
				os.clock() >= stopClock
				or rootPart.Parent == nil
				or rootPart.Anchored
				or humanoidInstance.Health <= 0
				or (liveState ~= nil and liveState ~= "Alive")
			then
				stopDash()
			end
		end)
		Debris:AddItem(velocity, cfg.Seconds + 0.5) -- กันค้างถ้า Heartbeat หลุด
		Debris:AddItem(attachment, cfg.Seconds + 0.5)
		return true
	end

	local function onJumpTap()
		local now = os.clock()
		local gap = now - lastTapClock
		if gap < cfg.MinTapGapSeconds then
			return -- อินพุตซ้ำในเฟรมเดียวกัน (เช่นปุ่มจอ + Space) ไม่นับเป็นแตะที่ 2
		end
		if gap <= cfg.DoubleTapWindowSeconds and tryDodge() then
			return -- พุ่งสำเร็จ (tryDodge รีเซ็ต lastTapClock เองแล้ว)
		end
		lastTapClock = now -- แตะแรก หรือแตะที่ 2 ถูกปฏิเสธ → นับเป็นแตะแรกของคู่ใหม่
	end

	-- คอม: Space ดักตรง ๆ จาก InputBegan (ไม่สนใจ gameProcessed เพราะระบบควบคุมของ Roblox อาจกินปุ่มนี้) · ไม่แตะตอนพิมพ์แชต
	-- InputBegan ยิงตอนกดครั้งแรกเท่านั้น (ถือค้างไม่ซ้ำ) และไม่ขวางการกระโดดปกติ
	UserInputService.InputBegan:Connect(function(input: InputObject)
		if input.UserInputType == Enum.UserInputType.Keyboard and input.KeyCode == Enum.KeyCode.Space then
			if UserInputService:GetFocusedTextBox() == nil then
				onJumpTap()
			end
		end
	end)

	-- ตัวละครเกิดใหม่ = ล้างสถานะพุ่งค้าง
	player.CharacterRemoving:Connect(stopDash)

	return { onJumpTap = onJumpTap }
end

return Dodge
