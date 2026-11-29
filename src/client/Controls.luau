--!strict
-- Controls: ต่อปุ่มบนจอ/คีย์บอร์ด/เมาส์ เข้ากับคำขอไปเซิร์ฟเวอร์ + อัปเดต HUD ทุกเฟรม
-- client ส่งแค่ "ทิศที่เล็ง" กับคำขอ — เซิร์ฟเวอร์ตัดสินว่าโดนไหม/กระสุนพอไหม/ชุบได้ไหม
-- ปุ่มบนจอ = ทางหลัก (มือถือ) · คีย์บอร์ด: Shift วิ่ง · Ctrl/C ย่อง (ดู Movement.luau) · คลิกซ้ายยิง · คลิกขวาเล็ง · R เปลี่ยนแม็ก · 1/2/3 สลับช่อง · G ขว้างประทัด (บนจอไม่มีปุ่มขว้างแยก: เลือกช่อง 2 แล้วกดปุ่มยิง)
--   E = ปุ่มตามสถานการณ์ (กดค้างชุบ / ถวายอาหาร / หยิบของ / จุดชนวนบั้งไฟ / มัดตัวขึ้นบั้งไฟ) · F กินขนม · Q วางของ (สองปุ่มหลังอยู่ใน MissionHud)
-- ปุ่มตามสถานการณ์ (hud.context) มีปุ่มเดียว เลือกทีละอย่างตามลำดับ: ชุบเพื่อน > ถวายอาหาร > หยิบของ > จุดชนวน/มัดตัวบั้งไฟ

local CollectionService = game:GetService("CollectionService")
local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local Config = require(ReplicatedStorage.Shared.Config)
local Hud = require(script.Parent.Hud)
local Dodge = require(script.Parent.Dodge)
local Fx = require(script.Parent.Fx)
local MissionHud = require(script.Parent.MissionHud)
local Movement = require(script.Parent.Movement)
local Pose = require(script.Parent.Pose)

local SLOT_GUN = 1
local SLOT_FIRECRACKER = 2
local SLOT_BROOM = 3
local JUMP_RENDER_STEP_NAME = "KhaoNguJump"
local CLIENT_INTERVAL_MARGIN = 1.05 -- ส่งช้ากว่าเพดานของเซิร์ฟเวอร์นิดหน่อย กันคำขอถูกทิ้งเพราะเน็ตกระตุก

type CombatState = {
	slot: number,
	gunId: string?,
	ammo: number,
	magSize: number,
	firecrackers: number,
	reloadEndsAt: number,
	carrying: boolean,
}

local Controls = {}

function Controls.start(hud: Hud.Refs, missionHud: MissionHud.Api, pose: Pose.Api): { onData: (payload: any) -> () }
	local player = Players.LocalPlayer
	local remotes = ReplicatedStorage:WaitForChild("Remotes")
	local fireRemote = remotes:WaitForChild("CombatFire") :: RemoteEvent
	local reloadRemote = remotes:WaitForChild("CombatReload") :: RemoteEvent
	local throwRemote = remotes:WaitForChild("CombatThrow") :: RemoteEvent
	local swingRemote = remotes:WaitForChild("CombatSwing") :: RemoteEvent
	local selectSlotRemote = remotes:WaitForChild("CombatSelectSlot") :: RemoteEvent
	local selectGunRemote = remotes:WaitForChild("CombatSelectGun") :: RemoteEvent
	local stateRemote = remotes:WaitForChild("CombatState") :: RemoteEvent
	local fxRemote = remotes:WaitForChild("CombatFx") :: RemoteEvent
	local reviveRemote = remotes:WaitForChild("ReviveHold") :: RemoteEvent

	local combat: CombatState = {
		slot = SLOT_GUN,
		gunId = nil,
		ammo = 0,
		magSize = 0,
		firecrackers = 0,
		reloadEndsAt = 0,
		carrying = false,
	}
	local ownedGuns: { string } = {}

	local firing = false
	local aiming = false
	local reviveHeld = false
	local activeReviveTarget: number? = nil
	-- ปุ่มตามสถานการณ์ตอนนี้เป็นอะไร (อัปเดตทุกเฟรมใน RenderStepped): ชุบเพื่อน หรือ action อื่น (ถวาย/หยิบ)
	local contextIsRevive = false
	local contextOther: MissionHud.ContextAction? = nil
	local lastPrimaryClock = 0
	local usingTouch = UserInputService.TouchEnabled and not UserInputService.MouseEnabled

	-- ===== ตัวช่วยอ่านสถานะตัวเอง =====
	local function ownCharacter(): (Model?, Humanoid?)
		local character = player.Character
		if character == nil then
			return nil, nil
		end
		local humanoid = character:FindFirstChildOfClass("Humanoid")
		return character, humanoid
	end

	local function ownStateName(): string
		local character = player.Character
		if character == nil then
			return "Dead"
		end
		local value = character:GetAttribute("State")
		if type(value) == "string" then
			return value
		end
		return "Alive"
	end

	-- กำลังโทรเรียกเพื่อน (เซิร์ฟเวอร์ตั้ง Attribute "Calling" บนตัวละคร): ยิง ขว้าง ฟาดไม่ได้ — ไม่ส่งคำขอและไม่ลดกระสุนในจอเอง
	local function isCalling(): boolean
		local character = player.Character
		return character ~= nil and character:GetAttribute("Calling") == true
	end

	local function currentGunDef(): Config.GunDef?
		local id = combat.gunId
		if id == nil then
			return nil
		end
		return Config.Guns[id]
	end

	-- ===== เล็ง =====
	-- เล็งจากกลางจอ (มือถือ) หรือตำแหน่งเมาส์ (คอม) แล้วคิดทิศจาก "หัวตัวละคร" ไปยังจุดนั้น
	local function applyAimAssist(dir: Vector3, origin: Vector3): Vector3
		if not UserInputService.TouchEnabled then
			return dir
		end
		local bestAngle = math.rad(Config.Hud.AimAssistDegrees)
		local bestDir: Vector3? = nil
		for _, inst in CollectionService:GetTagged("Monkey") do
			if inst:IsA("Model") and inst:GetAttribute("Dead") ~= true then -- ข้ามซาก
				local toMonkey = inst:GetPivot().Position - origin
				local dist = toMonkey.Magnitude
				if dist > 0.5 and dist <= Config.Hud.AimAssistRange then
					local angle = math.acos(math.clamp(toMonkey.Unit:Dot(dir), -1, 1))
					if angle < bestAngle then
						bestAngle = angle
						bestDir = toMonkey.Unit
					end
				end
			end
		end
		if bestDir ~= nil then
			local blended = dir:Lerp(bestDir, Config.Hud.AimAssistStrength)
			if blended.Magnitude > 0.01 then
				return blended.Unit
			end
		end
		return dir
	end

	local function getAimDirection(): Vector3?
		local character = player.Character
		local camera = Workspace.CurrentCamera
		if character == nil or camera == nil then
			return nil
		end
		local head = character:FindFirstChild("Head")
		if head == nil or not head:IsA("BasePart") then
			return nil
		end
		local screenPoint: Vector2
		if usingTouch then
			-- ใช้กลางครอสแฮร์จริง (พิกัดเดียวกับ viewport เพราะ Hud ตั้ง IgnoreGuiInset = true)
			-- AbsolutePosition / GetMouseLocation / ViewportPointToRay ใช้ระบบพิกัดเดียวกัน (ไม่หัก GuiInset ซ้ำ)
			-- TODO(ต้องลองใน Studio ทั้งคอมและมือถือ): ถ้ากระสุนยังไม่ตรงจุดเล็งเมื่อเปิด OtsCamera (กล้องเลื่อนข้างไหล่)
			-- ให้แก้ที่ต้นเหตุนั้น (ยิง ray จากกล้องหาจุดเป้า แล้วยิงจากปืนไปจุดนั้น) ไม่ใช่ปรับพิกัดหน้าจอ
			local ch = hud.crosshair
			if ch.AbsoluteSize.X > 0 then
				screenPoint = ch.AbsolutePosition + ch.AbsoluteSize / 2
			else
				screenPoint = camera.ViewportSize / 2
			end
		else
			-- GetMouseLocation ใช้ได้กับ ViewportPointToRay ตรง ๆ (ทั้งคู่ไม่นับ GuiInset)
			screenPoint = UserInputService:GetMouseLocation()
		end
		local ray = camera:ViewportPointToRay(screenPoint.X, screenPoint.Y)
		local params = RaycastParams.new()
		params.FilterType = Enum.RaycastFilterType.Exclude
		params.FilterDescendantsInstances = { character }
		local reach = Config.Combat.MaxRange
		local hit = Workspace:Raycast(ray.Origin, ray.Direction * reach, params)
		local target = if hit ~= nil then hit.Position else ray.Origin + ray.Direction * reach
		local offset = target - head.Position
		local dir = if offset.Magnitude > 0.5 then offset.Unit else ray.Direction.Unit
		return applyAimAssist(dir, head.Position)
	end

	-- (ไม่มีการหันตัวตอนยิง/ขว้าง/ฟาดแล้ว: Pose.luau หันตัวตามกล้องตลอดเวลาที่ถืออาวุธ)

	local function setAiming(on: boolean)
		if on and (combat.carrying or ownStateName() ~= "Alive" or combat.slot ~= SLOT_GUN) then
			on = false -- ถือของ/ล้ม/ตาย/ไม่ได้ถือปืน เล็กไม่ได้ (กันซูมค้างตอนถือไม้กวด/ประทัด)
		end
		aiming = on
		hud.setAimActive(on)
		local camera = Workspace.CurrentCamera
		if camera ~= nil then
			local fov = if on then Config.Hud.AimFov else Config.Hud.NormalFov
			TweenService:Create(camera, TweenInfo.new(0.15), { FieldOfView = fov }):Play()
		end
	end

	-- ===== การกระทำ =====
	local function requestReload()
		if ownStateName() ~= "Alive" or combat.slot ~= SLOT_GUN or combat.carrying then
			return
		end
		if combat.reloadEndsAt ~= 0 or combat.ammo >= combat.magSize then
			return
		end
		reloadRemote:FireServer()
	end

	local function primaryInterval(): number
		if combat.slot == SLOT_GUN then
			local gun = currentGunDef()
			return if gun ~= nil then 1 / gun.fireRate else 0.3
		elseif combat.slot == SLOT_FIRECRACKER then
			return Config.Firecracker.ThrowCooldownSeconds
		end
		return Config.Broom.SwingCooldownSeconds
	end

	local function throwFirecracker()
		if ownStateName() ~= "Alive" or combat.firecrackers <= 0 or isCalling() then
			return
		end
		local dir = getAimDirection()
		if dir == nil then
			return
		end
		combat.firecrackers -= 1
		throwRemote:FireServer(dir)
		-- เล่นท่าขว้างของตัวเองทันที (ภาพล้วน ๆ) · เซิร์ฟเวอร์ส่งท่านี้ให้คนอื่นเอง
		local ownModel = player.Character
		if ownModel ~= nil then
			pose.playThrow(ownModel)
		end
	end

	-- ปุ่มยิงใหญ่: ทำตามช่องอาวุธที่เลือก (ปืน = ยิง · ประทัด = ขว้าง · ไม้กวด = ฟาด)
	local function tryPrimary()
		if ownStateName() ~= "Alive" or isCalling() then
			return
		end
		local now = os.clock()
		if now - lastPrimaryClock < primaryInterval() * CLIENT_INTERVAL_MARGIN then
			return
		end
		if combat.slot == SLOT_GUN then
			if combat.reloadEndsAt ~= 0 then
				return
			end
			if combat.ammo <= 0 then
				requestReload() -- แม็กหมด → เปลี่ยนให้เอง
				return
			end
			local dir = getAimDirection()
			if dir == nil then
				return
			end
			lastPrimaryClock = now
			combat.ammo -= 1
			fireRemote:FireServer(dir)
		elseif combat.slot == SLOT_FIRECRACKER then
			lastPrimaryClock = now
			throwFirecracker()
		else
			local dir = getAimDirection()
			if dir == nil then
				return
			end
			lastPrimaryClock = now
			-- เล่นท่าฟาดของตัวเองทันที (ภาพล้วน ๆ) · เซิร์ฟเวอร์ไม่ส่งซ้ำกลับมาให้เจ้าของ
			local ownModel = player.Character
			if ownModel ~= nil then
				Fx.broomSwing(ownModel)
			end
			swingRemote:FireServer(dir)
		end
	end

	local function selectSlot(slot: number)
		-- กดช่อง 1 ซ้ำ = วนไปปืนกระบอกถัดไปที่มี
		if slot == SLOT_GUN and combat.slot == SLOT_GUN and #ownedGuns > 1 then
			local sorted = table.clone(ownedGuns)
			table.sort(sorted, function(a: string, b: string)
				local ga, gb = Config.Guns[a], Config.Guns[b]
				local pa = if ga ~= nil then ga.price else 0
				local pb = if gb ~= nil then gb.price else 0
				return pa < pb
			end)
			local index = table.find(sorted, combat.gunId or "") or 0
			local nextId = sorted[(index % #sorted) + 1]
			selectGunRemote:FireServer(nextId)
			return
		end
		combat.slot = slot -- เปลี่ยนในจอทันที เซิร์ฟเวอร์จะส่งค่าจริงทับ
		if slot ~= SLOT_GUN then
			setAiming(false) -- ออกจากปืน = เลิกเล็ง/ซูม
		end
		selectSlotRemote:FireServer(slot)
	end

	-- ===== ชุบเพื่อน =====
	local function findReviveTarget(): Player?
		local character = player.Character
		local myRoot = if character ~= nil then character:FindFirstChild("HumanoidRootPart") else nil
		if myRoot == nil or not myRoot:IsA("BasePart") then
			return nil
		end
		local best: Player? = nil
		local bestDist = Config.Player.ReviveRange
		for _, other in Players:GetPlayers() do
			local otherChar = other.Character
			if other ~= player and otherChar ~= nil and otherChar:GetAttribute("State") == "Downed" then
				local otherRoot = otherChar:FindFirstChild("HumanoidRootPart")
				if otherRoot ~= nil and otherRoot:IsA("BasePart") then
					local dist = (otherRoot.Position - myRoot.Position).Magnitude
					if dist <= bestDist then
						bestDist = dist
						best = other
					end
				end
			end
		end
		return best
	end

	-- ===== ซ่อนปุ่มกระโดดมาตรฐานของ Roblox (ใช้ปุ่มกระโดดของเราแทน เพื่อให้ผู้เล่นย้าย/ปรับขนาดได้) =====
	-- ปุ่มอยู่ที่ PlayerGui.TouchGui.TouchControlFrame.JumpButton (มีเฉพาะอุปกรณ์สัมผัส) · ระบบควบคุมของ Roblox อาจสร้างใหม่หรือสั่งให้โชว์อีก
	-- (เช่นตอนเกิดใหม่/ค่ากระโดดเปลี่ยน) จึงต้องดักทั้งตอนปุ่มถูกสร้างและตอนมันถูกตั้ง Visible เป็น true
	local function hookDefaultJumpButton(inst: Instance)
		if inst.Name ~= "JumpButton" or not inst:IsA("GuiObject") then
			return
		end
		local button: GuiObject = inst
		button.Visible = false
		button:GetPropertyChangedSignal("Visible"):Connect(function()
			if button.Visible then
				button.Visible = false
			end
		end)
	end
	local function hookTouchGui(touchGui: Instance)
		for _, descendant in touchGui:GetDescendants() do
			hookDefaultJumpButton(descendant)
		end
		touchGui.DescendantAdded:Connect(hookDefaultJumpButton)
	end
	task.spawn(function()
		local playerGui = player:WaitForChild("PlayerGui")
		local existing = playerGui:FindFirstChild("TouchGui")
		if existing ~= nil then
			hookTouchGui(existing)
		end
		playerGui.ChildAdded:Connect(function(child: Instance)
			if child.Name == "TouchGui" then
				hookTouchGui(child)
			end
		end)
	end)

	-- ===== ต่อปุ่มบนจอ =====
	Hud.bindHold(hud.fire, function()
		firing = true
		tryPrimary()
	end, function()
		firing = false
	end)
	hud.aim.Activated:Connect(function()
		setAiming(not aiming)
	end)
	hud.reload.Activated:Connect(requestReload)
	-- ปุ่มกระโดดของเรา: แตะ = กระโดดครั้งเดียว · กดค้าง = กระโดดซ้ำเมื่อลงพื้น (เหมือนปุ่มเดิมของ Roblox)
	-- Humanoid.Jump ใช้ได้เฉพาะตอนที่เซิร์ฟเวอร์ยังให้กระโดดได้ (ล้ม/มัดบั้งไฟ = JumpHeight 0 จึงไม่กระโดด)
	-- สำคัญ: ระบบควบคุมของ Roblox (ControlModule ใน PlayerModule) ตั้ง humanoid.Jump ทุกเฟรมที่ลำดับ Input (100)
	-- จึงเขียนทับค่าที่ตั้งจากตัวจับการแตะ/Heartbeat · ต้องตั้งใน RenderStep ลำดับหลัง Input ถึงจะมีผล
	local jumpHeld = false
	local jumpTapPending = false -- แตะแล้วแต่ยังไม่ได้ส่งเข้า Humanoid (ให้แตะเร็ว ๆ ไม่หาย)
	-- กระโจนหลบ: แตะกระโดด 2 ครั้งติด (ปุ่มบนจอตรงนี้ · Space ของคอมดักในโมดูล Dodge เอง) · ถือของอยู่หลบไม่ได้
	local dodge = Dodge.start(function()
		-- ไม่หลบตอนถือของ · ตอนปรับปุ่มบนจอ · หรือตอนเมนู Roblox เปิดอยู่
		return not combat.carrying and hud.gui:GetAttribute("ButtonEditing") ~= true and not GuiService.MenuIsOpen
	end)
	Hud.bindHold(hud.jump, function()
		jumpHeld = true
		jumpTapPending = true
		dodge.onJumpTap() -- แตะแรกยังกระโดดปกติ · แตะที่ 2 ภายในเวลา = พุ่งหลบเพิ่ม
	end, function()
		jumpHeld = false
	end)
	RunService:BindToRenderStep(JUMP_RENDER_STEP_NAME, Enum.RenderPriority.Input.Value + 1, function()
		local tapped = jumpTapPending
		jumpTapPending = false
		if not (jumpHeld or tapped) then
			return
		end
		local _, humanoid = ownCharacter()
		if humanoid == nil or humanoid.Health <= 0 then
			return
		end
		humanoid.Jump = true
		-- แตะตอนยืนบนพื้น: สั่งสถานะกระโดดตรง ๆ ด้วย กันถูกตัวควบคุมของ Roblox ล้างค่า Jump ทับในเฟรมเดียวกัน
		if tapped and humanoid.FloorMaterial ~= Enum.Material.Air then
			humanoid:ChangeState(Enum.HumanoidStateType.Jumping)
		end
	end)
	-- ความเร็วเดินแบบขั้นบันได (ย่อง/เดิน/วิ่ง ตามจอยสติ๊ก) · ตอนเล็งเลือกได้แค่ย่อง/เดิน · ตอนถือของสูงสุดระดับเดิน
	Movement.start(function()
		return aiming, combat.carrying
	end)
	-- กดปุ่มตามสถานการณ์: ชุบ = กดค้าง · ถวาย/หยิบ = กดครั้งเดียว (ส่งเจตนาให้เซิร์ฟเวอร์ตรวจ)
	local function contextPressed()
		if contextIsRevive then
			reviveHeld = true
		elseif contextOther ~= nil then
			missionHud.activate(contextOther)
		end
	end
	Hud.bindHold(hud.context, contextPressed, function()
		reviveHeld = false
	end)
	for i, button in hud.slots do
		button.Activated:Connect(function()
			selectSlot(i)
		end)
	end

	-- ===== คีย์บอร์ด/เมาส์ (คอม) =====
	UserInputService.InputBegan:Connect(function(input: InputObject, processed: boolean)
		-- จำว่าอินพุตล่าสุดเป็นนิ้วหรือเมาส์ (ไว้เลือกว่าเล็งจากกลางจอหรือตำแหน่งเมาส์)
		if input.UserInputType == Enum.UserInputType.Touch then
			usingTouch = true
		elseif
			input.UserInputType == Enum.UserInputType.MouseButton1
			or input.UserInputType == Enum.UserInputType.Keyboard
		then
			usingTouch = false
		end
		if processed then
			return
		end
		local t = input.UserInputType
		if t == Enum.UserInputType.MouseButton1 then
			usingTouch = false
			firing = true
			tryPrimary()
		elseif t == Enum.UserInputType.MouseButton2 then
			usingTouch = false
			setAiming(true)
		elseif t == Enum.UserInputType.Keyboard then
			local key = input.KeyCode
			if key == Enum.KeyCode.R then
				requestReload()
			elseif key == Enum.KeyCode.One then
				selectSlot(SLOT_GUN)
			elseif key == Enum.KeyCode.Two then
				selectSlot(SLOT_FIRECRACKER)
			elseif key == Enum.KeyCode.Three then
				selectSlot(SLOT_BROOM)
			elseif key == Enum.KeyCode.G then
				throwFirecracker()
			elseif key == Enum.KeyCode.E then
				contextPressed()
			end
		end
	end)
	UserInputService.InputEnded:Connect(function(input: InputObject)
		local t = input.UserInputType
		if t == Enum.UserInputType.MouseButton1 then
			firing = false
		elseif t == Enum.UserInputType.MouseButton2 then
			setAiming(false)
		elseif t == Enum.UserInputType.Keyboard and input.KeyCode == Enum.KeyCode.E then
			reviveHeld = false
		end
	end)

	-- ===== รับข้อมูลจากเซิร์ฟเวอร์ =====
	stateRemote.OnClientEvent:Connect(function(payload: any)
		if type(payload) ~= "table" then
			return
		end
		if type(payload.slot) == "number" then
			combat.slot = payload.slot
		end
		combat.gunId = if type(payload.gunId) == "string" then payload.gunId else nil
		combat.ammo = if type(payload.ammo) == "number" then payload.ammo else 0
		combat.magSize = if type(payload.magSize) == "number" then payload.magSize else 0
		combat.firecrackers = if type(payload.firecrackers) == "number" then payload.firecrackers else 0
		combat.reloadEndsAt = if type(payload.reloadEndsAt) == "number" then payload.reloadEndsAt else 0
		combat.carrying = payload.carrying == true
		if combat.carrying or combat.slot ~= SLOT_GUN then
			setAiming(false) -- ถือของ หรือเซิร์ฟเวอร์สลับไปช่องอื่น (เช่นประทัดหมด) = เลิกเล็ง/ซูม
		end
	end)

	fxRemote.OnClientEvent:Connect(function(origin: any, ends: any)
		-- ข้อความแบบตาราง {kind = "swing"/"throw", character = ...} = ท่าฟาดไม้กวด/ท่าขว้างประทัดของผู้เล่นคนอื่น
		if type(origin) == "table" then
			local message = origin :: { [any]: any }
			local actor = message.character
			if typeof(actor) == "Instance" and actor:IsA("Model") and actor ~= player.Character then
				if message.kind == "swing" then
					Fx.broomSwing(actor)
				elseif message.kind == "throw" then
					pose.playThrow(actor)
				end
			end
			return
		end
		if typeof(origin) ~= "Vector3" or type(ends) ~= "table" then
			return
		end
		for _, endPoint in ends do
			if typeof(endPoint) == "Vector3" then
				Fx.tracer(origin, endPoint)
			end
		end
	end)

	-- ขอสถานะล่าสุดจากเซิร์ฟเวอร์ (ตอนเริ่ม และทุกครั้งที่เกิดใหม่) — ส่งค่าอะไรก็ได้ที่ไม่ใช่ 1–3 = ขอดูเฉย ๆ
	player.CharacterAdded:Connect(function()
		setAiming(false)
		task.wait(0.5)
		selectSlotRemote:FireServer(0)
	end)
	selectSlotRemote:FireServer(0)

	-- ===== วนอัปเดตทุกเฟรม =====
	local slotNames = { "ปืน", "ประทัด", "ไม้กวด" }

	RunService.Heartbeat:Connect(function()
		-- ยิงรัว: ปืนกลหรือไม้กวด กดค้างแล้วยิง/ฟาดซ้ำ
		if firing then
			local gun = currentGunDef()
			if (combat.slot == SLOT_GUN and gun ~= nil and gun.automatic) or combat.slot == SLOT_BROOM then
				tryPrimary()
			end
		end
	end)

	-- cache ค่าเดิม ไม่เขียน Text/property ซ้ำทุกเฟรม (ประหยัดเครื่องมือถือ)
	local lastHp, lastMaxHp = -1, -1
	local lastOverlayKey = ""
	local lastLabelKey = ""
	local lastAmmoKey = ""
	local lastCrosshair: boolean? = nil
	local lastProgress: number? = nil
	local lastProgressText = ""
	-- ตำแหน่ง crosshair บนจอ: คอม = ตามเมาส์ (จุดที่ใช้คำนวณทิศจริง) · มือถือ = กลางจอ
	local lastCrossX, lastCrossY = -1, -1
	local crosshairCentered = true

	RunService.RenderStepped:Connect(function()
		local character, humanoid = ownCharacter()
		local stateName = ownStateName()

		if humanoid ~= nil and (humanoid.Health ~= lastHp or humanoid.MaxHealth ~= lastMaxHp) then
			lastHp, lastMaxHp = humanoid.Health, humanoid.MaxHealth
			hud.setHealth(lastHp, lastMaxHp)
		end

		-- จอล้ม / ตาย (ยังไม่มีตัวละคร = ไม่ขึ้นจอ "ตายแล้ว")
		local remaining = 0
		if character ~= nil then
			local endsAt = character:GetAttribute("StateEndsAt")
			if type(endsAt) == "number" then
				remaining = endsAt - Workspace:GetServerTimeNow()
			end
		end
		local overlayKind = if character == nil then "Alive" else stateName
		if overlayKind == "Dead" and character ~= nil and character:GetAttribute("DeathKind") == "Respawn" then
			overlayKind = "DeadRespawn" -- ตายนอกภารกิจ: ข้อความ "กำลังเกิดใหม่"
		end
		local overlayKey = overlayKind .. ":" .. math.max(0, math.ceil(remaining))
		if overlayKey ~= lastOverlayKey then
			lastOverlayKey = overlayKey
			hud.setOverlay(overlayKind, remaining)
		end
		-- แถบเลือดตอนล้ม (แสดงเฉพาะตอนล้ม · Hud cache ค่าเดิมเอง)
		local downedFraction: number? = nil
		if stateName == "Downed" and character ~= nil then
			local dh = character:GetAttribute("DownedHealth")
			if type(dh) == "number" then
				downedFraction = dh / Config.Player.DownedHealth
			end
		end
		hud.setDownedHealth(downedFraction)
		if stateName ~= "Alive" and aiming then
			setAiming(false)
		end

		-- แถบอาวุธ + กระสุน
		local gun = currentGunDef()
		local gunName = if gun ~= nil then gun.displayName else slotNames[1]
		local labelKey = gunName .. "|" .. combat.firecrackers .. "|" .. combat.slot
		if labelKey ~= lastLabelKey then
			lastLabelKey = labelKey
			hud.setSlotLabels({ gunName, slotNames[2] .. " ×" .. combat.firecrackers, slotNames[3] }, combat.slot)
		end
		local ammoKey = combat.slot
			.. "|"
			.. combat.ammo
			.. "|"
			.. combat.magSize
			.. "|"
			.. combat.firecrackers
			.. "|"
			.. tostring(combat.reloadEndsAt ~= 0)
		if ammoKey ~= lastAmmoKey then
			lastAmmoKey = ammoKey
			local ammoText: string
			if combat.slot == SLOT_GUN then
				if combat.reloadEndsAt ~= 0 then
					ammoText = "กำลังเปลี่ยนแม็ก…"
				else
					ammoText = combat.ammo .. " / " .. combat.magSize
				end
				ammoText ..= "  ·  ประทัด ×" .. combat.firecrackers
			elseif combat.slot == SLOT_FIRECRACKER then
				ammoText = "ประทัด ×" .. combat.firecrackers
			else
				ammoText = "ไม้กวด ใช้ได้ไม่จำกัด"
			end
			hud.setAmmoText(ammoText)
		end
		-- บอก Pose ว่ากดเล็งอยู่ไหม (ท่าสองมือ + ส่งให้เซิร์ฟเวอร์ลดการกระจายกระสุน) · เล็กได้เฉพาะตอนถือปืน
		pose.setAiming(aiming and combat.slot == SLOT_GUN)
		-- ปุ่มกระโดดของเรา: โชว์เมื่อมีชีวิตปกติและเป็นอุปกรณ์สัมผัส (คอมใช้ Space) · ห้องรอก็โชว์
		hud.setJumpVisible(character ~= nil and stateName == "Alive" and UserInputService.TouchEnabled)
		local crosshairVisible = stateName == "Alive"
		if crosshairVisible ~= lastCrosshair then
			lastCrosshair = crosshairVisible
			hud.crosshair.Visible = crosshairVisible
		end

		-- crosshair ต้องอยู่ที่จุดเล็งจริง: คอมเล็งจากตำแหน่งเมาส์ → crosshair ตามเมาส์
		-- (ก่อนหน้านี้ crosshair ติดกลางจอแต่ยิงตามเมาส์ กระสุนเลยไม่ตรงจุดเล็ง)
		-- มือถือเล็งจากกลางจอ → crosshair อยู่กลางจอ
		-- gui ตั้ง IgnoreGuiInset = true พิกัด GUI จึงตรงกับ GetMouseLocation (ไม่ต้องหัก GuiInset)
		if usingTouch then
			if not crosshairCentered then
				crosshairCentered = true
				hud.crosshair.Position = UDim2.fromScale(0.5, 0.5)
			end
		else
			crosshairCentered = false
			local m = UserInputService:GetMouseLocation()
			local x, y = m.X, m.Y
			if math.abs(x - lastCrossX) >= 1 or math.abs(y - lastCrossY) >= 1 then
				lastCrossX, lastCrossY = x, y
				hud.crosshair.Position = UDim2.fromOffset(x, y)
			end
		end

		-- ปุ่มตามสถานการณ์ (ปุ่มเดียว): ชุบเพื่อนที่ล้มอยู่ใกล้ ๆ ก่อน · ไม่มี → ถวายอาหาร/หยิบของ (MissionHud ตัดสิน)
		-- ยกเว้นมัดตัวบนบั้งไฟอยู่: "แก้มัด" มาก่อนเสมอ (เซิร์ฟเวอร์ก็ไม่ให้คนที่มัดอยู่ชุบเพื่อนด้วย)
		local target = if stateName == "Alive" and not missionHud.isTied() then findReviveTarget() else nil
		contextIsRevive = target ~= nil
		contextOther = if target == nil and stateName == "Alive" then missionHud.getContext() else nil
		if contextIsRevive then
			hud.setContext(true, "กดค้างเพื่อชุบ")
		elseif contextOther ~= nil then
			hud.setContext(true, contextOther.text)
		else
			hud.setContext(false, "")
		end
		if reviveHeld and target ~= nil then
			if activeReviveTarget ~= target.UserId then
				activeReviveTarget = target.UserId
				reviveRemote:FireServer(target.UserId, true)
			end
		elseif activeReviveTarget ~= nil then
			reviveRemote:FireServer(activeReviveTarget, false)
			activeReviveTarget = nil
		end

		-- แถบความคืบหน้าการชุบ (ทั้งฝั่งคนชุบและคนถูกชุบ)
		local progress: number? = nil
		local progressText = ""
		if target ~= nil and target.Character ~= nil then
			local p = target.Character:GetAttribute("ReviveProgress")
			if type(p) == "number" and p > 0 then
				progress = p
				progressText = "กำลังชุบ…"
			end
		elseif stateName == "Downed" and character ~= nil then
			local p = character:GetAttribute("ReviveProgress")
			if type(p) == "number" and p > 0 then
				progress = p
				progressText = "เพื่อนกำลังชุบคุณ…"
			end
		end
		if progress ~= lastProgress or progressText ~= lastProgressText then
			lastProgress = progress
			lastProgressText = progressText
			hud.setProgress(progress, progressText)
		end
	end)

	return {
		onData = function(payload: any)
			if type(payload) ~= "table" then
				return
			end
			if type(payload.money) == "number" then
				hud.setMoney(payload.money)
			end
			if type(payload.ownedGuns) == "table" then
				local list: { string } = {}
				for _, id in payload.ownedGuns do
					if type(id) == "string" then
						table.insert(list, id)
					end
				end
				ownedGuns = list
			end
			if type(payload.message) == "string" then
				warn("[Client]", payload.message)
			end
		end,
	}
end

return Controls
