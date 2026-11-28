--!strict
-- Combat: ระบบอาวุธฝั่งเซิร์ฟเวอร์ (ปืน BB / ประทัด / ไม้กวด)
-- หลักการ: client ส่งแค่ "ทิศที่เล็ง" (unit vector) — เซิร์ฟเวอร์ raycast เอง คิดความเสียหายเอง นับกระสุนเอง
-- ไม่ใช้ Tool ของ Roblox (ปุ่มบนมือถือจะชนกัน) — ช่องอาวุธ 1 = ปืน, 2 = ประทัด, 3 = ไม้กวด

local CollectionService = game:GetService("CollectionService")
local Debris = game:GetService("Debris")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Config = require(ReplicatedStorage.Shared.Config)
local Remotes = require(script.Parent.Remotes)
local RateLimit = require(script.Parent.RateLimit)
local PlayerHealth = require(script.Parent.PlayerHealth)
local PlayerData = require(script.Parent.PlayerData)
local Monkeys = require(script.Parent.Monkeys)

local CombatCfg = Config.Combat

local SLOT_GUN = 1
local SLOT_FIRECRACKER = 2
local SLOT_BROOM = 3
local MONKEY_TAG = "Monkey"
local CRATE_TAG = "AmmoCrate" -- กล่องไม้เติมประทัด (โดนความเสียหายครบ 50 = ประทัดในกล่องระเบิดตาม)

type Loadout = {
	character: Model,
	slot: number,
	gunId: string?,
	ammo: { [string]: number }, -- กระสุนในแม็กของปืนแต่ละกระบอก (ไม่มี key = เต็มแม็ก)
	firecrackers: number,
	reloadEndsAt: number, -- os.clock ที่เปลี่ยนแม็กเสร็จ (0 = ไม่ได้เปลี่ยนอยู่)
	reloadToken: number, -- เพิ่มทุกครั้งที่ยกเลิก/เริ่มเปลี่ยนแม็ก (กัน task.delay เก่ามาทำงานซ้ำ)
	lastFire: number,
	lastThrow: number,
	lastSwing: number,
	carrying: boolean, -- ถือของ (ตะกร้า/ถุงเงิน/ขนม): ยิงแบบไม่เล็ง เปลี่ยนแม็กไม่ได้
	aiming: boolean, -- กดเล็งอยู่ (client ส่งมา เซิร์ฟเวอร์ตรวจแล้ว) → กระสุนกระจายน้อยลง · เคลียร์เมื่อไม่ได้ถือปืน/ล้ม/ตาย/ถือของ
}

type TargetEntry = {
	monkey: Model?,
	player: Player?,
	position: Vector3,
}

local Combat = {}

local loadouts: { [Player]: Loadout } = {}
local stateEvent: RemoteEvent? = nil
local fxEvent: RemoteEvent? = nil
local firecrackersLeft: { [Player]: number } = {} -- ประทัดที่เหลือต่อผู้เล่น (ต่อเซิร์ฟเวอร์ ไม่เซฟ) เกิดใหม่ไม่เติมคืน
local weaponsLocked: { [Player]: boolean } = {} -- ล็อกอาวุธ (ตอนอยู่ห้องรอ/ถูกยิงหนังสติ๊ก) · Mission เป็นคนตั้ง
local calling: { [Player]: boolean } = {} -- กำลังโทรเรียกเพื่อน: ยิง ขว้าง ฟาดไม่ได้ · Rescue เป็นคนตั้ง

-- ===== ตัวช่วยตรวจค่าจาก client =====

local function isFiniteNumber(n: any): boolean
	return type(n) == "number" and n == n and n > -math.huge and n < math.huge
end

-- ตรวจว่าเป็น Vector3 จริง ไม่ NaN/inf และความยาวเป็น 1 (±ค่าคลาดเคลื่อน) แล้วคืนตัวที่ normalize
local function sanitizeDirection(value: any): Vector3?
	if typeof(value) ~= "Vector3" then
		return nil
	end
	local v = value :: Vector3
	if not (isFiniteNumber(v.X) and isFiniteNumber(v.Y) and isFiniteNumber(v.Z)) then
		return nil
	end
	local mag = v.Magnitude
	if math.abs(mag - 1) > 0.02 then
		return nil
	end
	return v.Unit
end

local function headPosition(character: Model): Vector3?
	local head = character:FindFirstChild("Head")
	if head ~= nil and head:IsA("BasePart") then
		return head.Position
	end
	return nil
end

local function rootPart(character: Model): BasePart?
	local root = character:FindFirstChild("HumanoidRootPart")
	if root ~= nil and root:IsA("BasePart") then
		return root
	end
	return nil
end

-- ===== ปืน / สถานะอาวุธ =====

-- ปืนที่ดีที่สุดที่ผู้เล่นมี (ราคาสูงสุด) — ชุดถัดไปจะมีเลือกปืนในห้องรอ
local function bestOwnedGunId(player: Player): string?
	local bestId: string? = nil
	local bestPrice = -1
	for id, def in Config.Guns do
		if PlayerData.hasGun(player, id) and def.price > bestPrice then
			bestId = id
			bestPrice = def.price
		end
	end
	return bestId
end

-- คืนนิยามปืนที่ถืออยู่ (ถ้ายังไม่เลือกหรือไม่มีแล้ว เลือกปืนที่ดีที่สุดที่มีให้)
local function currentGun(player: Player, loadout: Loadout): Config.GunDef?
	local id = loadout.gunId
	if id == nil or not PlayerData.hasGun(player, id) then
		id = bestOwnedGunId(player)
		loadout.gunId = id
	end
	if id == nil then
		return nil
	end
	return Config.Guns[id]
end

local function ammoOf(loadout: Loadout, gun: Config.GunDef): number
	local ammo = loadout.ammo[gun.id]
	if ammo == nil then
		return gun.magSize
	end
	return ammo
end

-- ปืนในมือ/ประทัดในมือ/ท่าทาง: นิยามจริงอยู่หลัง pushState (ส่วนภาพ) จึงประกาศล่วงหน้าให้เรียกได้
local syncGun: (player: Player, loadout: Loadout, gun: Config.GunDef?) -> ()
local syncFirecracker: (player: Player, loadout: Loadout) -> ()
local syncPose: (player: Player, loadout: Loadout) -> ()

local function pushState(player: Player, loadout: Loadout)
	local event = stateEvent
	if event == nil or player.Parent ~= Players then
		return
	end
	local gun = currentGun(player, loadout)
	local reloadEnds = 0
	if loadout.reloadEndsAt ~= 0 then
		reloadEnds = Workspace:GetServerTimeNow() + (loadout.reloadEndsAt - os.clock())
	end
	event:FireClient(player, {
		slot = loadout.slot,
		gunId = if gun ~= nil then gun.id else nil,
		ammo = if gun ~= nil then ammoOf(loadout, gun) else 0,
		magSize = if gun ~= nil then gun.magSize else 0,
		firecrackers = loadout.firecrackers,
		reloadEndsAt = reloadEnds, -- เวลาเซิร์ฟเวอร์ (GetServerTimeNow) · 0 = ไม่ได้เปลี่ยนแม็ก
		carrying = loadout.carrying,
	})
	-- ปืนในมือตรงกับช่อง/รุ่นปืนล่าสุดทุกครั้งที่ส่งสถานะ (เปลี่ยนช่อง/เปลี่ยนรุ่น/เกิดใหม่ ก็ผ่านจุดนี้)
	syncGun(player, loadout, gun)
	syncFirecracker(player, loadout)
	syncPose(player, loadout)
end

local function cancelReload(loadout: Loadout)
	loadout.reloadToken += 1
	loadout.reloadEndsAt = 0
end

local function canAct(player: Player): Loadout?
	if weaponsLocked[player] then
		return nil -- ห้องรอ/กำลังบินจากหนังสติ๊ก: ยิง ขว้าง ฟาด เปลี่ยนแม็กไม่ได้
	end
	if calling[player] then
		return nil -- กำลังโทรเรียกเพื่อน: ยิง ขว้าง ฟาด เปลี่ยนแม็กไม่ได้
	end
	local loadout = loadouts[player]
	if loadout == nil or loadout.character ~= player.Character then
		return nil
	end
	if PlayerHealth.getState(player) ~= "Alive" then
		return nil
	end
	-- ต้องมีหัวและตัว (ไม่งั้นไม่มีต้นกระสุน) · ส่วน "หัวห่างตัวเกินปกติ" เป็นตัวกันโกง เปิดเมื่อ Config.AntiCheat.Enabled เท่านั้น
	local head = headPosition(loadout.character)
	local root = rootPart(loadout.character)
	if
		head == nil
		or root == nil
		or (Config.AntiCheat.Enabled and (head - root.Position).Magnitude > Config.AntiCheat.MaxHeadOffset)
	then
		if Config.Debug.AntiCheat then
			warn(
				"[AntiCheat] หัวห่างตัวผิดปกติ ปฏิเสธการกระทำ:",
				player.Name
			)
		end
		return nil
	end
	return loadout
end

-- ===== ภาพไม้กวดในมือ =====
-- สร้าง/ลบที่เซิร์ฟเวอร์ ทุกคนจึงเห็นตรงกัน · เป็นภาพล้วน ๆ ไม่ชน ไม่หนัก ไม่ถูก raycast (ไม่กระทบการคิดโดน)

local BROOM_FOLDER_NAME = "HeldBroom"
local GUN_FOLDER_NAME = "HeldGun"
local HOLSTER_FOLDER_NAME = "HolsterGuns" -- ปืนที่เหน็บ/สะพายบนตัว (ภาพล้วน ๆ)
local FIRECRACKER_FOLDER_NAME = "HeldFirecracker" -- ประทัดในมือขวา (ภาพล้วน ๆ)

-- พิมพ์ดีบักฟาดไม้กวด (เปิด/ปิดที่ Config.Debug.BroomSwing)
local function debugBroom(message: string)
	if Config.Debug.BroomSwing then
		print("[BroomSwing][server] " .. message)
	end
end

local function removeBroom(character: Model)
	local existing = character:FindFirstChild(BROOM_FOLDER_NAME)
	if existing ~= nil then
		existing:Destroy()
	end
end

local function makeVisualPart(name: string, size: Vector3, color: Color3, material: Enum.Material): Part
	local part = Instance.new("Part")
	part.Name = name
	part.Size = size
	part.Color = color
	part.Material = material
	part.Massless = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	return part
end

local function attachBroom(character: Model)
	if character:FindFirstChild(BROOM_FOLDER_NAME) ~= nil then
		return
	end
	-- R15 = RightHand · R6 = Right Arm
	local hand = character:FindFirstChild("RightHand")
	local gripOffset = Config.Broom.GripOffsetR15
	if hand == nil then
		hand = character:FindFirstChild("Right Arm")
		gripOffset = Config.Broom.GripOffsetR6
	end
	if hand == nil or not hand:IsA("BasePart") then
		return
	end

	local broomCfg = Config.Broom
	local folder = Instance.new("Folder")
	folder.Name = BROOM_FOLDER_NAME

	local length = broomCfg.HandleLength
	local handle = makeVisualPart(
		"Handle",
		Vector3.new(broomCfg.HandleThickness, length, broomCfg.HandleThickness),
		broomCfg.HandleColor,
		Enum.Material.Wood
	)
	-- วางด้ามให้จุดจับ (วัดจากปลายบน) ตรงกับมือ แล้วเอียงด้ามไปข้างหน้า (ดู GripTiltDegrees)
	-- ปลายล่างของด้าม (แกน -Y) คือด้านหัวไม้กวด
	local gripOnHandle = CFrame.new(0, length / 2 - broomCfg.GripFromTop, 0)
	local handWeld = Instance.new("Weld")
	handWeld.Name = "HandWeld"
	handWeld.Part0 = hand
	handWeld.Part1 = handle
	handWeld.C0 = CFrame.new(gripOffset) * CFrame.Angles(math.rad(broomCfg.GripTiltDegrees), 0, 0)
	handWeld.C1 = gripOnHandle
	handle.CFrame = hand.CFrame * handWeld.C0 * gripOnHandle:Inverse()
	handWeld.Parent = handle

	-- หัวไม้กวดรูปพัด = ส่วนคอแคบ (บน) + ชายฟางบานกว้าง (ล่าง) ต่อที่ปลายล่างของด้าม ซ้อนกันเล็กน้อยให้ดูแน่น
	local headSize = broomCfg.BristleSize
	local neckHeight = headSize.Y * broomCfg.NeckHeightFraction
	local skirtHeight = headSize.Y - neckHeight
	local headTopY = -(length / 2) + 0.3 -- ขอบบนของหัวไม้กวด (พิกัดบนด้าม)

	local function addHeadPart(name: string, size: Vector3, centerY: number, color: Color3)
		local part = makeVisualPart(name, size, color, Enum.Material.Fabric)
		local weld = Instance.new("Weld")
		weld.Name = name .. "Weld"
		weld.Part0 = handle
		weld.Part1 = part
		weld.C0 = CFrame.new(0, centerY, 0)
		part.CFrame = handle.CFrame * weld.C0
		weld.Parent = part
		part.Parent = folder
	end
	addHeadPart(
		"BroomNeck",
		Vector3.new(headSize.X * broomCfg.NeckWidthFraction, neckHeight, headSize.Z * 0.9),
		headTopY - neckHeight / 2,
		broomCfg.NeckColor
	)
	addHeadPart(
		"Bristles",
		Vector3.new(headSize.X, skirtHeight, headSize.Z),
		headTopY - neckHeight - skirtHeight / 2,
		broomCfg.BristleColor
	)

	handle.Parent = folder
	folder.Parent = character
end

-- ให้ไม้กวดในมือตรงกับสถานะ: ถืออยู่เมื่อเลือกช่อง 3 และสถานะปกติเท่านั้น (ล้ม/ตาย/ช่องอื่น = ลบ)
local function syncBroom(player: Player, loadout: Loadout)
	local character = loadout.character
	if character.Parent == nil then
		return
	end
	local wantBroom = loadout.slot == SLOT_BROOM and PlayerHealth.getState(player) == "Alive"
	if wantBroom then
		attachBroom(character)
	else
		removeBroom(character)
	end
end

-- ===== ภาพปืนในมือ =====
-- สร้าง/ลบที่เซิร์ฟเวอร์ ทุกคนจึงเห็นตรงกัน · เป็นภาพล้วน ๆ ไม่ชน ไม่หนัก ไม่ถูก raycast (ไม่กระทบการคิดโดน)

local function removeGun(character: Model)
	local existing = character:FindFirstChild(GUN_FOLDER_NAME)
	if existing ~= nil then
		existing:Destroy()
	end
end

-- ประกอบชิ้นส่วนปืน (ตัวปืน/ด้าม/ลำกล้อง/ซอง) ใส่ใน folder · ใช้ร่วมกันทั้งปืนในมือและปืนที่เหน็บ/สะพายบนตัว
-- anchor = ชิ้นส่วนของตัวละครที่ปืนเชื่อมอยู่ · anchorOffset = CFrame ของ "จุดจับบนตัวปืน" เทียบกับ anchor
local function buildGunParts(def: Config.GunVisualDef, folder: Folder, anchor: BasePart, anchorOffset: CFrame)
	-- จุดจับบนตัวปืน = ตอนบนของด้าม
	local handWeld = Instance.new("Weld")
	handWeld.Name = "HandWeld"
	handWeld.Part0 = anchor
	handWeld.Part1 = nil -- ใส่ตอนสร้าง Body เสร็จ
	handWeld.C0 = anchorOffset
	handWeld.C1 = CFrame.new(0, -(def.BodySize.Y / 2 + def.GripSize.Y * 0.15), def.BodySize.Z / 2 - def.GripSize.Z / 2)

	local body = makeVisualPart("Body", def.BodySize, def.BodyColor, Enum.Material.Metal)
	body.CFrame = anchor.CFrame * handWeld.C0 * handWeld.C1:Inverse()
	handWeld.Part1 = body
	handWeld.Parent = body

	-- ด้ามปืน: ห้อยลงจากด้านล่าง-หลังของตัวปืน
	local grip = makeVisualPart("Grip", def.GripSize, def.GripColor, Enum.Material.Wood)
	local gripWeld = Instance.new("Weld")
	gripWeld.Name = "GripWeld"
	gripWeld.Part0 = body
	gripWeld.Part1 = grip
	gripWeld.C0 =
		CFrame.new(0, -(def.BodySize.Y / 2 + def.GripSize.Y / 2 - 0.1), def.BodySize.Z / 2 - def.GripSize.Z / 2)
	grip.CFrame = body.CFrame * gripWeld.C0
	gripWeld.Parent = grip

	-- ลำกอก: ยื่นไปข้างหน้าจากตัวปืน (ซ้อนกันนิดให้ดูแน่น)
	local barrel = makeVisualPart(
		"Barrel",
		Vector3.new(def.BarrelThickness, def.BarrelThickness, def.BarrelLength),
		def.BarrelColor,
		Enum.Material.Metal
	)
	local barrelWeld = Instance.new("Weld")
	barrelWeld.Name = "BarrelWeld"
	barrelWeld.Part0 = body
	barrelWeld.Part1 = barrel
	barrelWeld.C0 = CFrame.new(0, 0, -(def.BodySize.Z / 2 + def.BarrelLength / 2 - 0.15))
	barrel.CFrame = body.CFrame * barrelWeld.C0
	barrelWeld.Parent = barrel

	-- ซองกระสุน (ถ้ารุ่นนั้นมี): ห้อยใต้ตัวปืน ด้านหน้าด้าม
	if def.MagazineSize ~= nil then
		local mag =
			makeVisualPart("Magazine", def.MagazineSize, def.MagazineColor or def.BodyColor, Enum.Material.Metal)
		local magWeld = Instance.new("Weld")
		magWeld.Name = "MagazineWeld"
		magWeld.Part0 = body
		magWeld.Part1 = mag
		magWeld.C0 = CFrame.new(0, -(def.BodySize.Y / 2 + def.MagazineSize.Y / 2 - 0.1), -def.BodySize.Z * 0.15)
		mag.CFrame = body.CFrame * magWeld.C0
		magWeld.Parent = mag
		mag.Parent = folder
	end

	grip.Parent = folder
	barrel.Parent = folder
	body.Parent = folder
end

-- ภาพปืน: ตัวปืน (Body) เชื่อมกับมือขวา · ด้ามห้อยลงด้านหลัง (-Y / +Z) · ลำกลอกยื่นไปข้างหน้า (-Z)
-- รูปทรง/สีของแต่ละรุ่นอ่านจาก Config.GunVisual.Guns
local function attachGun(character: Model, gunId: string)
	local visuals = Config.GunVisual
	local def = visuals.Guns[gunId]
	if def == nil then
		return
	end
	removeGun(character) -- เปลี่ยนรุ่นปืน = สร้างใหม่ให้ตรงรุ่น
	local hand = character:FindFirstChild("RightHand") -- R15
	local gripOffset = visuals.GripOffsetR15
	if hand == nil then
		hand = character:FindFirstChild("Right Arm") -- R6
		gripOffset = visuals.GripOffsetR6
	end
	if hand == nil or not hand:IsA("BasePart") then
		return
	end

	local folder = Instance.new("Folder")
	folder.Name = GUN_FOLDER_NAME
	folder:SetAttribute("GunId", gunId)
	-- ปากลำกล้องชี้ไปตามแนวแขน (หมุน -90 องศารอบแกน X ของมือ เหมือนการจับ Tool มาตรฐานของ Roblox):
	-- แขนห้อย = ปากชี้ลง · Pose.luau ยกแขนขนานพื้น = ปากชี้ไปข้างหน้า · HeldTiltDegrees เอียงปากขึ้นจากแนวแขน
	buildGunParts(
		def,
		folder,
		hand,
		CFrame.new(gripOffset) * CFrame.Angles(math.rad(-90 + visuals.HeldTiltDegrees), 0, 0)
	)
	folder.Parent = character
end

-- ===== ปืนที่เหน็บ/สะพายบนตัว (ภาพล้วน ๆ) =====
-- โชว์ปืนที่ผู้เล่น "มี" แต่ไม่ได้ถืออยู่ในมือ: ปืนพกเหน็บเอว · ปืนยาวสะพายหลังไขว้กัน
-- ตำแหน่ง/มุมอ่านจาก Config.GunVisual.Holster · ทุกคนเห็นตรงกัน (สร้างที่เซิร์ฟเวอร์) · ไม่กระทบการคิดโดน

-- ชิ้นส่วนที่ปืนเหน็บเกาะ: "Waist" = เอว (R15 LowerTorso) · "Back" = หลัง (R15 UpperTorso) · R6 ใช้ Torso ทั้งคู่
local function findHolsterAnchor(character: Model, anchorName: string): (BasePart?, boolean)
	local anchor = if anchorName == "Waist"
		then character:FindFirstChild("LowerTorso")
		else character:FindFirstChild("UpperTorso")
	if anchor ~= nil and anchor:IsA("BasePart") then
		return anchor, false
	end
	local torso = character:FindFirstChild("Torso") -- R6
	if torso ~= nil and torso:IsA("BasePart") then
		return torso, true
	end
	return nil, false
end

local function attachHolster(holsterRoot: Folder, character: Model, gunId: string)
	local visuals = Config.GunVisual
	local def = visuals.Guns[gunId]
	local placement = visuals.Holster.Guns[gunId]
	if def == nil or placement == nil then
		return
	end
	local anchor, isR6 = findHolsterAnchor(character, placement.Anchor)
	if anchor == nil then
		return
	end
	local offset = placement.Offset
	if isR6 then
		offset += visuals.Holster.R6Shift[placement.Anchor] or Vector3.zero
	end
	local folder = Instance.new("Folder")
	folder.Name = gunId
	-- หมุนปากลำกล้อง: Pitch รอบแกน X (ลบ = ปากชี้ลง · บวก = ชี้ขึ้น) แล้วเอียงในระนาบลำตัวด้วย Roll รอบแกน Z
	local rotation = CFrame.Angles(0, 0, math.rad(placement.RollDegrees))
		* CFrame.Angles(math.rad(placement.PitchDegrees), 0, 0)
	buildGunParts(def, folder, anchor, CFrame.new(offset) * rotation)
	folder.Parent = holsterRoot
end

-- ให้ปืนบนตัวตรงกับที่ผู้เล่นมี: ทุกกระบอกที่มี ยกเว้นกระบอกที่ถืออยู่ในมือ (heldGunId) · ยังมีชีวิตเท่านั้น
local function syncHolsters(player: Player, loadout: Loadout, heldGunId: string?)
	local character = loadout.character
	if character.Parent == nil then
		return
	end
	local want: { [string]: boolean } = {}
	if PlayerHealth.getState(player) == "Alive" then
		for gunId in Config.GunVisual.Holster.Guns do
			if gunId ~= heldGunId and PlayerData.hasGun(player, gunId) then
				want[gunId] = true
			end
		end
	end
	local existing = character:FindFirstChild(HOLSTER_FOLDER_NAME)
	if next(want) == nil then
		if existing ~= nil then
			existing:Destroy()
		end
		return
	end
	local root: Folder
	if existing ~= nil and existing:IsA("Folder") then
		root = existing
	else
		if existing ~= nil then
			existing:Destroy()
		end
		root = Instance.new("Folder")
		root.Name = HOLSTER_FOLDER_NAME
		root.Parent = character
	end
	for _, child in root:GetChildren() do
		if want[child.Name] then
			want[child.Name] = nil -- มีอยู่แล้ว ไม่ต้องสร้างซ้ำ
		else
			child:Destroy()
		end
	end
	for gunId in want do
		attachHolster(root, character, gunId)
	end
end

-- ให้ปืนในมือตรงกับสถานะ: ถืออยู่เมื่อเลือกช่องปืนและยังมีชีวิต (ล้ม/ตาย/ช่องอื่น = ลบ · เปลี่ยนรุ่นปืน = สร้างใหม่)
-- แล้วอัปเดตปืนบนตัวให้เป็นกระบอกที่เหลือ
syncGun = function(player: Player, loadout: Loadout, gun: Config.GunDef?)
	local character = loadout.character
	if character.Parent == nil then
		return
	end
	local wantGun = gun ~= nil and loadout.slot == SLOT_GUN and PlayerHealth.getState(player) == "Alive"
	local folder = character:FindFirstChild(GUN_FOLDER_NAME)
	if gun == nil or not wantGun then
		if folder ~= nil then
			removeGun(character)
		end
		syncHolsters(player, loadout, nil)
		return
	end
	local currentId = if folder ~= nil then folder:GetAttribute("GunId") else nil
	if folder == nil or currentId ~= gun.id then
		attachGun(character, gun.id)
	end
	syncHolsters(player, loadout, gun.id)
end

-- ===== ภาพประทัดในมือ =====
-- โชว์ตอนเลือกช่องประทัด (ช่อง 2) และยังมีประทัดเหลือ · สร้าง/ลบที่เซิร์ฟเวอร์ ทุกคนเห็นตรงกัน · ภาพล้วน ๆ ไม่กระทบการคิดโดน
-- แท่งประทัดชี้ไปตามแนวแขนเหมือนปืน (หมุน -90 องศารอบแกน X ของมือ) แล้วเอียงขึ้นตาม Config.Firecracker.HeldTiltDegrees

local function removeFirecracker(character: Model)
	local existing = character:FindFirstChild(FIRECRACKER_FOLDER_NAME)
	if existing ~= nil then
		existing:Destroy()
	end
end

local function attachFirecracker(character: Model)
	if character:FindFirstChild(FIRECRACKER_FOLDER_NAME) ~= nil then
		return
	end
	local visuals = Config.GunVisual
	local hand = character:FindFirstChild("RightHand") -- R15
	local gripOffset = visuals.GripOffsetR15
	if hand == nil then
		hand = character:FindFirstChild("Right Arm") -- R6
		gripOffset = visuals.GripOffsetR6
	end
	if hand == nil or not hand:IsA("BasePart") then
		return
	end
	local fc = Config.Firecracker
	local folder = Instance.new("Folder")
	folder.Name = FIRECRACKER_FOLDER_NAME

	local stick = makeVisualPart("Handle", fc.HeldStickSize, fc.HeldStickColor, Enum.Material.SmoothPlastic)
	-- จุดจับอยู่ที่ 1/4 ของแท่งจากด้านท้าย ให้แท่งยื่นไปข้างหน้ามือเป็นส่วนใหญ่
	local gripOnStick = CFrame.new(0, 0, fc.HeldStickSize.Z * 0.25)
	local handWeld = Instance.new("Weld")
	handWeld.Name = "HandWeld"
	handWeld.Part0 = hand
	handWeld.Part1 = stick
	handWeld.C0 = CFrame.new(gripOffset) * CFrame.Angles(math.rad(-90 + fc.HeldTiltDegrees), 0, 0)
	handWeld.C1 = gripOnStick
	stick.CFrame = hand.CFrame * handWeld.C0 * gripOnStick:Inverse()
	handWeld.Parent = stick

	-- สายชนวนที่ปลายแท่ง (ด้านหน้า = -Z)
	local fuse = makeVisualPart("Fuse", fc.HeldFuseSize, fc.HeldFuseColor, Enum.Material.SmoothPlastic)
	local fuseWeld = Instance.new("Weld")
	fuseWeld.Name = "FuseWeld"
	fuseWeld.Part0 = stick
	fuseWeld.Part1 = fuse
	fuseWeld.C0 = CFrame.new(0, 0, -(fc.HeldStickSize.Z / 2 + fc.HeldFuseSize.Z / 2 - 0.05))
	fuse.CFrame = stick.CFrame * fuseWeld.C0
	fuseWeld.Parent = fuse

	fuse.Parent = folder
	stick.Parent = folder
	folder.Parent = character
end

-- ประทัดในมือตรงกับสถานะ: ถืออยู่เมื่อเลือกช่อง 2 + ยังมีประทัด + ยังมีชีวิต (หมด/ล้ม/ตาย/ช่องอื่น = ลบ)
syncFirecracker = function(player: Player, loadout: Loadout)
	local character = loadout.character
	if character.Parent == nil then
		return
	end
	local want = loadout.slot == SLOT_FIRECRACKER
		and loadout.firecrackers > 0
		and PlayerHealth.getState(player) == "Alive"
	if want then
		attachFirecracker(character)
	else
		removeFirecracker(character)
	end
end

-- ===== ท่าทาง (ให้ทุกคนเห็น) =====
-- ตั้ง Attribute บนตัวละคร แล้ว Pose.luau ฝั่ง client ทุกเครื่องขยับแขนตามเอง:
--   PoseKind = "Gun" / "Firecracker" / "Broom" / "" (ห้องรอ ล้ม ตาย ถือของ โทรเรียกเพื่อน = "" ไม่หันตามกล้อง ไม่เล็ง)
--   HeldItem = "Gun" / "Firecracker" / "" ของที่อยู่ในมือจริง · PoseKind "" แต่มี HeldItem = ท่าถือต่ำ (แขนยกครึ่งหนึ่ง ปากปืนชี้ไปข้างหน้า-ลง)
--   Aiming = กดเล็งอยู่ (ถือปืนเท่านั้น) · AimPitch = มุมก้ม/เงย (องศา) มาจาก client ผ่าน CombatPose (ตรวจ+จำกัดความถี่แล้ว)
syncPose = function(player: Player, loadout: Loadout)
	local character = loadout.character
	if character.Parent == nil then
		return
	end
	local alive = PlayerHealth.getState(player) == "Alive"
	-- HeldItem = มีปืน/ประทัดอยู่ในมือจริง (ตรงกับภาพที่ syncGun/syncFirecracker สร้าง) · ใช้ทำท่า "ถือต่ำ" ตอน PoseKind เป็น ""
	local heldItem = ""
	if alive then
		if loadout.slot == SLOT_GUN then
			heldItem = "Gun"
		elseif loadout.slot == SLOT_FIRECRACKER and loadout.firecrackers > 0 then
			heldItem = "Firecracker"
		end
	end
	if character:GetAttribute("HeldItem") ~= heldItem then
		character:SetAttribute("HeldItem", heldItem)
	end
	local usable = alive and not weaponsLocked[player] and not calling[player] and not loadout.carrying
	local kind = ""
	if usable then
		if loadout.slot == SLOT_GUN then
			kind = "Gun"
		elseif loadout.slot == SLOT_FIRECRACKER and loadout.firecrackers > 0 then
			kind = "Firecracker"
		elseif loadout.slot == SLOT_BROOM then
			kind = "Broom"
		end
	end
	if kind ~= "Gun" then
		loadout.aiming = false -- เล็งได้เฉพาะตอนถือปืนที่ใช้งานได้
	end
	if character:GetAttribute("PoseKind") ~= kind then
		character:SetAttribute("PoseKind", kind)
	end
	if character:GetAttribute("Aiming") ~= loadout.aiming then
		character:SetAttribute("Aiming", loadout.aiming)
	end
end

-- ===== หาเป้า / ทำความเสียหาย =====

-- เดินขึ้นจากชิ้นส่วนที่ raycast โดน หาว่าเป็นตัวลิง (Model ติด tag) หรือตัวละครผู้เล่น
local function resolveHit(inst: Instance): (Model?, Player?)
	local current: Instance? = inst
	while current ~= nil and current ~= Workspace do
		if current:IsA("Model") then
			if CollectionService:HasTag(current, MONKEY_TAG) then
				return current, nil
			end
			local owner = Players:GetPlayerFromCharacter(current)
			if owner ~= nil then
				return nil, owner
			end
		end
		current = current.Parent
	end
	return nil, nil
end

local function damageMonkey(model: Model, amount: number, attacker: Player)
	local ok, err = pcall(function()
		Monkeys.damageMonkey(model, amount, attacker)
	end)
	if not ok then
		warn("[Combat] damageMonkey error:", err)
	end
end

-- กล่องประทัด: ประกาศล่วงหน้า (นิยามจริงอยู่ส่วนประทัด เพราะเรียก explodeFirecracker ซึ่งก็เรียกกลับ)
local damageCrate: (crate: BasePart, amount: number, attacker: Player) -> ()

-- เดินขึ้นจากชิ้นที่โดน: อยู่ใต้กล่องไม้เติมประทัด (แอตทริบิวต์ AmmoCrate) ไหม
local function crateFromHit(inst: Instance): BasePart?
	local current: Instance? = inst
	while current ~= nil and current ~= Workspace do
		if current:IsA("BasePart") and current:GetAttribute("AmmoCrate") == true then
			return current
		end
		current = current.Parent
	end
	return nil
end

local function applyHit(inst: Instance, amount: number, attacker: Player)
	local crate = crateFromHit(inst)
	if crate ~= nil then
		damageCrate(crate, amount, attacker)
		return
	end
	local monkey, victim = resolveHit(inst)
	if monkey ~= nil then
		damageMonkey(monkey, amount, attacker)
	elseif victim ~= nil and victim ~= attacker then
		PlayerHealth.damageFromPlayer(victim, amount, attacker)
	end
end

-- รวมเป้าที่โดนวงได้ทั้งหมด (ลิง + ผู้เล่นอื่น) · includeSelf = true นับผู้โจมตีเองเป็นเป้าด้วย (ใช้กับประทัดเท่านั้น)
local function gatherTargets(attacker: Player, includeSelf: boolean): { TargetEntry }
	local list: { TargetEntry } = {}
	for _, inst in CollectionService:GetTagged(MONKEY_TAG) do
		if inst:IsA("Model") and inst:IsDescendantOf(Workspace) then
			table.insert(list, { monkey = inst, player = nil, position = inst:GetPivot().Position })
		end
	end
	for _, other in Players:GetPlayers() do
		if (includeSelf or other ~= attacker) and other.Character ~= nil then
			local root = rootPart(other.Character)
			if root ~= nil then
				table.insert(list, { monkey = nil, player = other, position = root.Position })
			end
		end
	end
	return list
end

local function damageEntry(entry: TargetEntry, amount: number, attacker: Player)
	if entry.monkey ~= nil then
		damageMonkey(entry.monkey, amount, attacker)
	elseif entry.player ~= nil then
		PlayerHealth.damageFromPlayer(entry.player, amount, attacker)
	end
end

-- ===== ยิงปืน =====

-- สุ่มเบนทิศภายในกรวยครึ่งมุม spreadDegrees (สุ่มที่เซิร์ฟเวอร์เท่านั้น)
local function spreadDirection(dir: Vector3, spreadDegrees: number): Vector3
	if spreadDegrees <= 0 then
		return dir
	end
	local roll = math.random() * math.pi * 2
	local pitch = math.rad(spreadDegrees) * math.sqrt(math.random())
	local cf = CFrame.lookAt(Vector3.zero, dir) * CFrame.Angles(0, 0, roll) * CFrame.Angles(pitch, 0, 0)
	return cf.LookVector
end

local function onFire(player: Player, rawDir: any)
	if not RateLimit.allow(player, "Fire", CombatCfg.ActionMinIntervalSeconds) then
		return
	end
	local dir = sanitizeDirection(rawDir)
	if dir == nil then
		return
	end
	local loadout = canAct(player)
	if loadout == nil or loadout.slot ~= SLOT_GUN or loadout.reloadEndsAt ~= 0 then
		return
	end
	local gun = currentGun(player, loadout)
	if gun == nil then
		return
	end
	local now = os.clock()
	if now - loadout.lastFire < (1 / gun.fireRate) * CombatCfg.FireRateTolerance then
		return
	end
	local ammo = ammoOf(loadout, gun)
	if ammo <= 0 then
		return
	end
	local origin = headPosition(loadout.character)
	if origin == nil then
		return
	end

	loadout.lastFire = now
	loadout.ammo[gun.id] = ammo - 1

	-- ศูนย์กระสุน: ลูกซอง = กรวยกระจายของมันเอง (กดเล็งแล้วแคบลงตามตัวคูณ) · ปืนพก/ปืนกล = ยิงสะโพกกระจาย 6 องศา เล็งแล้ว 1 องศา
	-- (ตัวเลขทั้งหมดอยู่ใน Config.Combat) · ถือของ = ยิงแบบไม่เล็ง บวกศูนย์กว้างเพิ่ม
	local spread: number
	if gun.pellets > 1 then
		spread = CombatCfg.ShotgunSpreadDegrees
		if loadout.aiming then
			spread *= CombatCfg.ShotgunAimSpreadMultiplier
		end
	else
		spread = if loadout.aiming then CombatCfg.AimSpreadDegrees else CombatCfg.HipSpreadDegrees
	end
	if loadout.carrying then
		spread += CombatCfg.CarrySpreadDegrees -- ถือของ = ยิงแบบไม่เล็ง ศูนย์กว้าง
	end

	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { loadout.character }

	local ends: { Vector3 } = {}
	for _ = 1, gun.pellets do
		local pelletDir = spreadDirection(dir, spread)
		local result = Workspace:Raycast(origin, pelletDir * CombatCfg.MaxRange, params)
		if result ~= nil then
			table.insert(ends, result.Position)
			applyHit(result.Instance, gun.damagePerPellet, player)
		else
			table.insert(ends, origin + pelletDir * CombatCfg.MaxRange)
		end
	end

	local fx = fxEvent
	if fx ~= nil then
		fx:FireAllClients(origin, ends)
	end
	pushState(player, loadout)
end

-- ===== เปลี่ยนแม็ก =====

local function onReload(player: Player)
	if not RateLimit.allow(player, "Reload", CombatCfg.MenuMinIntervalSeconds) then
		return
	end
	local loadout = canAct(player)
	if loadout == nil or loadout.slot ~= SLOT_GUN or loadout.carrying or loadout.reloadEndsAt ~= 0 then
		return -- ถือของอยู่เปลี่ยนแม็กไม่ได้
	end
	local gun = currentGun(player, loadout)
	if gun == nil or ammoOf(loadout, gun) >= gun.magSize then
		return
	end
	cancelReload(loadout)
	local token = loadout.reloadToken
	loadout.reloadEndsAt = os.clock() + CombatCfg.ReloadSeconds
	pushState(player, loadout)

	task.delay(CombatCfg.ReloadSeconds, function()
		if loadouts[player] ~= loadout or loadout.reloadToken ~= token then
			return
		end
		loadout.reloadEndsAt = 0
		if PlayerHealth.getState(player) == "Alive" and loadout.gunId == gun.id then
			loadout.ammo[gun.id] = gun.magSize -- กระสุนสำรองไม่จำกัด
		end
		pushState(player, loadout)
	end)
end

-- ===== ประทัด =====

-- count = จำนวนประทัดที่ระเบิดพร้อมกัน (ปกติ 1 ลูก · กล่องไม้ = ตามสต็อกในกล่อง)
-- ยิ่งหลายลูก ยิ่งแรง (ความเสียหายคูณตามจำนวน) และวงระเบิดกว้างขึ้นเล็กน้อย
local function explodeFirecracker(position: Vector3, attacker: Player, count: number)
	local n = if count >= 1 then count else 1
	local radius = Config.Firecracker.Radius + (n - 1) * 2
	local damage = Config.Firecracker.AreaDamage * n
	-- ภาพวงระเบิด: Explosion ไม่ทำลายอะไร (BlastPressure 0) ไม่มีเลือด
	local ex = Instance.new("Explosion")
	ex.Position = position
	ex.BlastRadius = radius
	ex.BlastPressure = 0
	ex.DestroyJointRadiusPercent = 0
	ex.ExplosionType = Enum.ExplosionType.NoCraters
	ex.Parent = Workspace

	-- ประทัดโดนผู้ขว้างเองได้ ความเสียหายเท่ากัน · HP หมดจากประทัดตัวเอง → ล้ม (ไม่ใช่ตาย)
	for _, entry in gatherTargets(attacker, true) do
		if (entry.position - position).Magnitude <= radius then
			damageEntry(entry, damage, attacker)
		end
	end

	-- กองหินรังที่อยู่ในวงระเบิด: นับ 1 ครั้ง ครบตามที่ตั้งไว้ = กองหินแตก (รังนั้นเกิดลิงไม่ได้)
	local ok, err = pcall(function()
		Monkeys.breakNestsInBlast(position, radius)
	end)
	if not ok then
		warn(
			"[Combat] ทำลายกองหินรังด้วยระเบิดล้มเหลว:",
			err
		)
	end

	-- กล่องไม้เติมประทัดในวงระเบิด: รับความเสียหายเต็ม ๆ · หมด = ประทัดในกล่องระเบิดตาม (ลูกโซ่ได้)
	for _, crate in CollectionService:GetTagged(CRATE_TAG) do
		if crate:IsA("BasePart") and crate.Parent ~= nil then
			if (crate.Position - position).Magnitude <= radius then
				damageCrate(crate, damage, attacker)
			end
		end
	end
end

-- กระจายประทัดที่เหลือจากกล่องที่แตก: พุ่งออกเป็นทิศทางกระจายรอบตัว (แบ่งเท่า ๆ ทั้งวง) แล้วระเบิดใน 0.5 วินาที
local SCATTER_FUSE_SECONDS = 0.5
local function scatterFirecrackers(position: Vector3, count: number, attacker: Player)
	for i = 1, count do
		local angle = ((i - 1) / count) * math.pi * 2
		local dir = Vector3.new(math.cos(angle), 0, math.sin(angle))
		local part = Instance.new("Part")
		part.Name = "Firecracker"
		part.Size = Vector3.new(0.5, 0.5, 1.2)
		part.Color = Color3.fromRGB(210, 40, 40)
		part.Material = Enum.Material.SmoothPlastic
		part.CanQuery = false -- ไม่ให้กระสุนชน
		part.CanTouch = false
		local launch = (dir + Vector3.new(0, 0.5, 0)).Unit
		local start = position + Vector3.new(0, 1, 0) -- ยกขึ้นเล็กน้อยไม่ให้จมพื้นตอนเกิด
		part.CFrame = CFrame.lookAt(start, start + launch)
		part.AssemblyLinearVelocity = launch * Config.Firecracker.ThrowSpeed
		part.Parent = Workspace
		pcall(function()
			part:SetNetworkOwner(nil)
		end)
		task.delay(SCATTER_FUSE_SECONDS, function()
			if part.Parent == nil then
				return
			end
			local pos = part.Position
			part:Destroy()
			explodeFirecracker(pos, attacker, 1)
		end)
		Debris:AddItem(part, SCATTER_FUSE_SECONDS + 1)
	end
end

-- กล่องไม้เติมประทัดโดนความเสียหาย (ยิง/ระเบิด): สะสมจนหมด 50 = ประทัดในกล่องระเบิดตาม
-- การระเบิดของกล่องใช้กลไกเดียวกับประทัด (วงระเบิด ทำความเสียหาย ทำลายกองหินรัง และลูกโซ่ไปกล่องข้าง ๆ)
damageCrate = function(crate: BasePart, amount: number, attacker: Player)
	if crate.Parent == nil or crate:GetAttribute("CrateExploding") == true then
		return
	end
	local health = crate:GetAttribute("CrateHealth")
	if type(health) ~= "number" then
		health = 50
	end
	health -= amount
	if health > 0 then
		crate:SetAttribute("CrateHealth", health)
		return
	end
	-- ประทัดคงเหลือในกล่อง ณ ตอนแตก: ลูกแรกระเบิดที่กล่องเพื่อกระจายที่เหลือออกเป็นทิศทาง · หมดสต็อก = แตกเฉย ๆ ไม่ระเบิด
	local stock = crate:GetAttribute("CrateStock")
	local count = if type(stock) == "number" then math.floor(stock) else 1
	crate:SetAttribute("CrateExploding", true) -- กันระเบิดซ้ำกล่องเดิม (ลูกโซ่)
	local position = crate.Position
	crate:Destroy()
	if count >= 1 then
		explodeFirecracker(position, attacker, 1) -- ลูกแรก: ระเบิดที่กล่อง กระจายที่เหลือออก
		if count > 1 then
			-- ตัวอย่าง: เหลือ 5 ลูก → ลูกแรกระเบิดที่กล่อง ที่เหลือ 4 ลูกพุ่งออก 4 ทิศ ระเบิดใน 0.5 วินาที
			scatterFirecrackers(position, count - 1, attacker)
		end
	end
end

local function onThrow(player: Player, rawDir: any)
	if not RateLimit.allow(player, "Throw", CombatCfg.ActionMinIntervalSeconds) then
		return
	end
	local dir = sanitizeDirection(rawDir)
	if dir == nil then
		return
	end
	local loadout = canAct(player)
	if loadout == nil or loadout.firecrackers <= 0 then
		return
	end
	local now = os.clock()
	if now - loadout.lastThrow < Config.Firecracker.ThrowCooldownSeconds then
		return
	end
	local origin = headPosition(loadout.character)
	if origin == nil then
		return
	end
	loadout.lastThrow = now
	loadout.firecrackers -= 1
	firecrackersLeft[player] = loadout.firecrackers
	-- ประทัดหมด → สลับกลับไปถือปืนเอง (ปุ่มยิงจะได้ไม่ค้างอยู่ช่องที่ใช้ไม่ได้) · pushState ด้านล่างลบภาพประทัดและส่งช่องใหม่ให้ client
	if loadout.firecrackers <= 0 and loadout.slot == SLOT_FIRECRACKER then
		loadout.slot = SLOT_GUN
		loadout.aiming = false
	end

	-- บอกทุกคน (ยกเว้นผู้ขว้างที่เล่นท่าเองทันทีแล้ว) ให้เล่นท่าขว้าง — ภาพล้วน ๆ
	local fx = fxEvent
	if fx ~= nil then
		local message = { kind = "throw", character = loadout.character }
		for _, other in Players:GetPlayers() do
			if other ~= player then
				fx:FireClient(other, message)
			end
		end
	end

	-- ชิ้นประทัดจริงอยู่ที่เซิร์ฟเวอร์ (เซิร์ฟเวอร์เป็นเจ้าของฟิสิกส์)
	local part = Instance.new("Part")
	part.Name = "Firecracker"
	part.Size = Vector3.new(0.5, 0.5, 1.2)
	part.Color = Color3.fromRGB(210, 40, 40)
	part.Material = Enum.Material.SmoothPlastic
	part.CanQuery = false -- ไม่ให้กระสุนชน
	part.CanTouch = false
	local launch = (dir + Vector3.new(0, 0.25, 0)).Unit
	part.CFrame = CFrame.lookAt(origin + dir * 2.5, origin + dir * 2.5 + launch)
	part.AssemblyLinearVelocity = launch * Config.Firecracker.ThrowSpeed
	part.Parent = Workspace
	pcall(function()
		part:SetNetworkOwner(nil)
	end)

	task.delay(Config.Firecracker.FuseSeconds, function()
		if part.Parent == nil then
			return
		end
		local position = part.Position
		part:Destroy()
		explodeFirecracker(position, player, 1)
	end)
	Debris:AddItem(part, Config.Firecracker.FuseSeconds + 1)

	pushState(player, loadout)
end

-- ===== ไม้กวด =====

local function onSwing(player: Player, rawDir: any)
	if not RateLimit.allow(player, "Swing", CombatCfg.ActionMinIntervalSeconds) then
		return
	end
	local dir = sanitizeDirection(rawDir)
	if dir == nil then
		return
	end
	local loadout = canAct(player)
	if loadout == nil or loadout.slot ~= SLOT_BROOM then
		debugBroom(player.Name .. " swing rejected: cannot act or slot is not broom")
		return
	end
	local now = os.clock()
	if now - loadout.lastSwing < Config.Broom.SwingCooldownSeconds then
		debugBroom(player.Name .. " swing rejected: cooldown")
		return
	end
	local root = rootPart(loadout.character)
	if root == nil then
		return
	end
	loadout.lastSwing = now
	debugBroom(player.Name .. " swing accepted (slot 3)")

	-- บอกทุกคน (ยกเว้นผู้ฟาด ที่เล่นท่าเองทันทีแล้ว) ให้เล่นท่าฟาด — ภาพล้วน ไม่เกี่ยวกับการคิดความเสียหายด้านล่าง
	local fx = fxEvent
	if fx ~= nil then
		local message = { kind = "swing", character = loadout.character }
		for _, other in Players:GetPlayers() do
			if other ~= player then
				fx:FireClient(other, message)
			end
		end
	end

	-- ฟาดเป็นรูปพัดหน้าตัว: อยู่ในระยะ + อยู่ในมุม (TODO: เช็คกำแพงกั้น)
	local origin = root.Position
	local minDot = math.cos(math.rad(Config.Broom.ArcHalfAngleDegrees))
	for _, entry in gatherTargets(player, false) do -- ไม้กวดไม่โดนตัวเอง
		local offset = entry.position - origin
		local dist = offset.Magnitude
		if dist <= Config.Broom.Range and (dist < 0.5 or offset.Unit:Dot(dir) >= minDot) then
			damageEntry(entry, Config.Broom.Damage, player)
		end
	end
end

-- ===== ท่าทางจาก client (มุมก้มเงย + กดเล็ง) =====

-- client ส่ง (aiming: boolean, pitch: number) ≈ 10 ครั้ง/วิ · เซิร์ฟเวอร์ตรวจชนิด/ช่วงค่า/ความถี่ แล้วเก็บเป็น Attribute ให้ทุกคนเห็นท่า
-- ค่าที่ client ส่งมากระทบแค่ท่าทางกับการกระจายกระสุนของตัวเอง (กดเล็งเมื่อไหร่ก็ได้อยู่แล้ว) ไม่ให้ประโยชน์อื่น
local function onPose(player: Player, rawAiming: any, rawPitch: any)
	if not RateLimit.allow(player, "Pose", CombatCfg.PoseMinIntervalSeconds) then
		return
	end
	if type(rawAiming) ~= "boolean" or not isFiniteNumber(rawPitch) then
		return
	end
	local loadout = loadouts[player]
	if loadout == nil or loadout.character ~= player.Character then
		return
	end
	local character = loadout.character
	local kind = character:GetAttribute("PoseKind")
	if kind ~= "Gun" and kind ~= "Firecracker" then
		return -- ไม่ได้ถืออาวุธที่มีท่า (หรือล้ม/ล็อก/ถือของ)
	end
	local maxPitch = Config.Pose.MaxPitchDegrees
	local pitch = math.clamp(math.round(rawPitch :: number), -maxPitch, maxPitch)
	if character:GetAttribute("AimPitch") ~= pitch then
		character:SetAttribute("AimPitch", pitch)
	end
	local aiming = rawAiming and kind == "Gun"
	loadout.aiming = aiming
	if character:GetAttribute("Aiming") ~= aiming then
		character:SetAttribute("Aiming", aiming)
	end
end

-- ===== เปลี่ยนช่อง / เปลี่ยนปืน =====

local function onSelectSlot(player: Player, rawSlot: any)
	if not RateLimit.allow(player, "SelectSlot", CombatCfg.MenuMinIntervalSeconds) then
		return
	end
	local loadout = loadouts[player]
	if loadout == nil or loadout.character ~= player.Character then
		return
	end
	-- ส่งอะไรมาก็ได้ ถ้าไม่ใช่ 1–3 ก็แค่ขอสถานะล่าสุด (ใช้ตอน client เพิ่งเริ่ม)
	if isFiniteNumber(rawSlot) and (rawSlot == SLOT_GUN or rawSlot == SLOT_FIRECRACKER or rawSlot == SLOT_BROOM) then
		-- ช่องประทัด: ไม่มีประทัดเหลือ = เลือกไม่ได้ (ค่าจริงถูกส่งกลับไปทับในจอด้านล่าง)
		if loadout.slot ~= rawSlot and not (rawSlot == SLOT_FIRECRACKER and loadout.firecrackers <= 0) then
			cancelReload(loadout)
			loadout.slot = rawSlot
			loadout.aiming = false -- เปลี่ยนช่อง = เลิกเล็ง (client ส่งสถานะเล็งมาใหม่เองถ้ายังกดเล็งอยู่)
		end
	end
	syncBroom(player, loadout)
	pushState(player, loadout)
end

local function onSelectGun(player: Player, gunId: any)
	if not RateLimit.allow(player, "SelectGun", CombatCfg.MenuMinIntervalSeconds) then
		return
	end
	local loadout = loadouts[player]
	if loadout == nil or loadout.character ~= player.Character then
		return
	end
	if type(gunId) ~= "string" or Config.Guns[gunId] == nil or not PlayerData.hasGun(player, gunId) then
		return
	end
	if loadout.gunId ~= gunId then
		cancelReload(loadout)
		loadout.gunId = gunId
	end
	if loadout.slot ~= SLOT_GUN then
		loadout.aiming = false
	end
	loadout.slot = SLOT_GUN
	syncBroom(player, loadout) -- เปลี่ยนไปถือปืน = เก็บไม้กวด
	pushState(player, loadout)
end

-- ===== เกิดใหม่ =====

local function resetLoadout(player: Player, character: Model)
	-- เข้าเกมครั้งแรกเติมเต็ม · เกิดใหม่หลังตายใช้จำนวนที่เหลือ (ไม่ได้ประทัดคืน)
	local remaining = firecrackersLeft[player]
	if remaining == nil then
		remaining = Config.Firecracker.PerPlayer
		firecrackersLeft[player] = remaining
	end
	local loadout: Loadout = {
		character = character,
		slot = SLOT_GUN,
		gunId = nil,
		ammo = {},
		firecrackers = remaining,
		reloadEndsAt = 0,
		reloadToken = 0,
		lastFire = 0,
		lastThrow = 0,
		lastSwing = 0,
		carrying = false,
		aiming = false,
	}
	loadouts[player] = loadout
	removeBroom(character)
	removeGun(character)
	removeFirecracker(character)
	pushState(player, loadout)

	-- สถานะเปลี่ยน (ล้ม/ตาย/ชุบ) หรือตัวละครตาย → ให้อาวุธในมือตรงกับสถานะ
	local function resyncHeld()
		if loadouts[player] == loadout then
			syncBroom(player, loadout)
			syncGun(player, loadout, currentGun(player, loadout))
			syncFirecracker(player, loadout)
			syncPose(player, loadout)
		end
	end
	character:GetAttributeChangedSignal("State"):Connect(resyncHeld)
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if humanoid ~= nil then
		humanoid.Died:Connect(function()
			if loadouts[player] == loadout then
				removeBroom(character)
				removeGun(character)
				removeFirecracker(character)
				local holsters = character:FindFirstChild(HOLSTER_FOLDER_NAME)
				if holsters ~= nil then
					holsters:Destroy()
				end
			end
		end)
	end

	-- ข้อมูลผู้เล่น (ปืนที่มี) อาจยังโหลดไม่เสร็จ → รอแล้วเลือกปืนให้ใหม่
	task.spawn(function()
		for _ = 1, 60 do
			if loadouts[player] ~= loadout or PlayerData.get(player) ~= nil then
				break
			end
			task.wait(0.5)
		end
		if loadouts[player] == loadout then
			pushState(player, loadout)
		end
	end)
end

local function setupPlayer(player: Player)
	player.CharacterAdded:Connect(function(character: Model)
		resetLoadout(player, character)
	end)
	if player.Character ~= nil then
		resetLoadout(player, player.Character)
	end
end

-- ===== API ให้ระบบอื่น =====

-- ระบบถือของ (ชุดถัดไป) เรียกตรงนี้: ถือของ → ยิงแบบไม่เล็ง + เปลี่ยนแม็กไม่ได้
function Combat.setCarrying(player: Player, carrying: boolean)
	local loadout = loadouts[player]
	if loadout == nil then
		return
	end
	loadout.carrying = carrying
	if carrying then
		cancelReload(loadout)
	end
	pushState(player, loadout)
end

-- ล็อก/ปลดล็อกอาวุธของผู้เล่น (Mission เรียก: ห้องรอ = ล็อก · ลงพื้นในแมพแล้ว = ปลด)
function Combat.setLocked(player: Player, locked: boolean)
	weaponsLocked[player] = if locked then true else nil
	local loadout = loadouts[player]
	if loadout ~= nil then
		syncPose(player, loadout) -- ห้องรอ/บินอยู่ = ไม่มีท่าถือปืน · ปลดล็อก = กลับมามีท่า
	end
end

-- กำลังโทรเรียกเพื่อน (Rescue เรียก): ระหว่างโทรยิง ขว้าง ฟาด เปลี่ยนแม็กไม่ได้ · ไม่ใช้ setLocked เพราะ Mission ใช้ล็อกนั้นอยู่
function Combat.setCalling(player: Player, isCalling: boolean)
	calling[player] = if isCalling then true else nil
	local loadout = loadouts[player]
	if isCalling and loadout ~= nil then
		cancelReload(loadout)
		pushState(player, loadout)
	elseif loadout ~= nil then
		syncPose(player, loadout)
	end
end

-- ส่งสถานะอาวุธ (ปืนที่ถืออยู่ ฯลฯ) ให้เจ้าตัวอีกครั้ง — ให้ client ที่เพิ่งต่อสายได้ค่าล่าสุด (Mission เรียกตอนตอบ GetMissionState)
function Combat.resendState(player: Player)
	local loadout = loadouts[player]
	if loadout ~= nil then
		pushState(player, loadout)
	end
end

-- ระบบภารกิจเรียกตอนเริ่มภารกิจ: เติมประทัดให้ครบ (Mission.luau เรียกตอนยิงหนังสติ๊ก)
function Combat.refillFirecrackers(player: Player)
	firecrackersLeft[player] = Config.Firecracker.PerPlayer
	local loadout = loadouts[player]
	if loadout ~= nil then
		loadout.firecrackers = Config.Firecracker.PerPlayer
		pushState(player, loadout)
	end
end

-- เติมประทัดจากกล่องไม้: หยิบจากสต็อกกล่อง (ไม่เกินที่กล่องมี) คืนจำนวนที่เติมได้ (0 = กล่องหมด/ผู้เล่นเต็ม)
function Combat.refillFromCrate(player: Player, crate: BasePart): number
	local stock = crate:GetAttribute("CrateStock")
	if type(stock) ~= "number" or stock <= 0 or crate.Parent == nil then
		return 0
	end
	local loadout = loadouts[player]
	local current = if loadout ~= nil then loadout.firecrackers else (firecrackersLeft[player] or 0)
	local need = Config.Firecracker.PerPlayer - current
	if need <= 0 then
		return 0 -- ผู้เล่นถือครบแล้ว
	end
	local give = math.min(need, math.floor(stock))
	if give <= 0 then
		return 0
	end
	crate:SetAttribute("CrateStock", stock - give)
	firecrackersLeft[player] = current + give
	if loadout ~= nil then
		loadout.firecrackers = current + give
		pushState(player, loadout)
	end
	return give
end

function Combat.init()
	stateEvent = Remotes.remoteEvent("CombatState") -- server → เจ้าของ
	fxEvent = Remotes.remoteEvent("CombatFx") -- server → ทุกคน (เส้นกระสุน)

	Remotes.remoteEvent("CombatFire").OnServerEvent:Connect(onFire)
	Remotes.remoteEvent("CombatReload").OnServerEvent:Connect(onReload)
	Remotes.remoteEvent("CombatThrow").OnServerEvent:Connect(onThrow)
	Remotes.remoteEvent("CombatSwing").OnServerEvent:Connect(onSwing)
	Remotes.remoteEvent("CombatSelectSlot").OnServerEvent:Connect(onSelectSlot)
	Remotes.remoteEvent("CombatSelectGun").OnServerEvent:Connect(onSelectGun)
	Remotes.remoteEvent("CombatPose").OnServerEvent:Connect(onPose)

	Players.PlayerAdded:Connect(setupPlayer)
	for _, player in Players:GetPlayers() do
		setupPlayer(player)
	end
	-- ซื้อปืนใหม่/ข้อมูลโหลดเสร็จ → ปืนที่เหน็บ/สะพายบนตัวเปลี่ยนตาม
	PlayerData.OwnedGunsChanged:Connect(function(player: Player)
		local loadout = loadouts[player]
		if loadout ~= nil then
			-- ปืนที่ถืออยู่ถูกถอน (เช่นแอดมินเอาออก) → สลับไปปืนพก · ส่งสถานะใหม่ให้เจ้าตัว (HUD กระสุน/ปืน) แล้ว pushState ปรับภาพปืนให้เอง
			if
				loadout.gunId ~= nil
				and PlayerData.get(player) ~= nil
				and not PlayerData.hasGun(player, loadout.gunId)
			then
				cancelReload(loadout)
				loadout.gunId = Config.DefaultGunId
			end
			pushState(player, loadout)
		end
	end)
	Players.PlayerRemoving:Connect(function(player: Player)
		loadouts[player] = nil
		firecrackersLeft[player] = nil
		weaponsLocked[player] = nil
		calling[player] = nil
	end)
end

return Combat
