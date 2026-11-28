--!strict
-- Admin: แผงแอดมิน/GM (ฝั่งเซิร์ฟเวอร์) — เจ้าของสั่ง 2026-11-28: ไม่ใช้ระบบกันโกง ให้แอดมินจัดการแทน
-- สิทธิ์:
--   - เจ้าของเกม = เจ้าของ experience (กลุ่ม = เจ้าของกลุ่ม หรือ rank 255) · ใน Studio ผู้เล่นทดสอบเป็นเจ้าของ
--   - แอดมิน = UserId ใน Config.Admin.PresetAdminUserIds + รายชื่อที่เจ้าของแต่งตั้งในเกม (เซฟใน DataStore แยก Admins_v1)
--   - เจ้าของแต่งตั้ง/ถอดแอดมินได้ · แอดมินแต่งตั้งใครไม่ได้ · เจ้าของถูกเตะ/แบน/ถอดไม่ได้
-- ทุกคำสั่งตรวจสิทธิ์ที่เซิร์ฟเวอร์ใหม่ทุกครั้ง (client ซ่อน/โชว์ปุ่มได้อย่างเดียว ไม่ได้เป็นตัวตัดสิน)
-- remote: AdminState (server → เจ้าตัว: บทบาทของตัวเอง) · AdminCommand (RemoteFunction: client → server คำสั่ง + ค่า → ผลลัพธ์)
-- บันทึกการกระทำ: print ฝั่งเซิร์ฟเวอร์ (ใคร ทำอะไร กับใคร)

local DataStoreService = game:GetService("DataStoreService")
local GroupService = game:GetService("GroupService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Config = require(ReplicatedStorage.Shared.Config)
local Remotes = require(script.Parent.Remotes)
local RateLimit = require(script.Parent.RateLimit)
local PlayerData = require(script.Parent.PlayerData)
local PlayerHealth = require(script.Parent.PlayerHealth)
local Mission = require(script.Parent.Mission)
local Rocket = require(script.Parent.Rocket)
local Rescue = require(script.Parent.Rescue)
local AntiTeleport = require(script.Parent.AntiTeleport)

local AdminCfg = Config.Admin

type Role = "owner" | "admin"
type Result = { ok: boolean, message: string, data: any? }

local Admin = {}

local storedAdmins: { [number]: boolean } = {} -- แอดมินที่เจ้าของแต่งตั้ง (โหลดจาก DataStore)
local ownerCache: { [Player]: boolean } = {} -- เจ้าของเกมไหม (คิดตอนเข้าเกม)
local nameCache: { [number]: string } = {}
local lastListLoad = -math.huge
local listLoadOk = false
local stateRemote: RemoteEvent? = nil
local groupOwnerId: number? = nil

local function storeName(): string
	local name = AdminCfg.StoreName
	if RunService:IsStudio() then
		name ..= Config.Data.StudioStoreSuffix
	end
	return name
end

local function presetAdmins(): { [number]: boolean }
	local set: { [number]: boolean } = {}
	for _, userId in AdminCfg.PresetAdminUserIds do
		set[userId] = true
	end
	return set
end

-- ===== สิทธิ์ =====

local function computeIsOwner(player: Player): boolean
	if RunService:IsStudio() then
		return true -- ผู้เล่นทดสอบใน Studio เป็นเจ้าของ (เซิร์ฟเวอร์จริงไม่มีทางเข้าเงื่อนไขนี้)
	end
	if game.CreatorType == Enum.CreatorType.User then
		return player.UserId == game.CreatorId
	end
	-- experience ของกลุ่ม: เจ้าของกลุ่ม หรือ rank สูงสุด (255)
	if groupOwnerId == nil then
		local ok, info = pcall(function()
			return GroupService:GetGroupInfoAsync(game.CreatorId)
		end)
		if ok and type(info) == "table" and info.Owner ~= nil then
			groupOwnerId = info.Owner.Id
		end
	end
	if groupOwnerId ~= nil and player.UserId == groupOwnerId then
		return true
	end
	local okRank, rank = pcall(function()
		return player:GetRankInGroup(game.CreatorId)
	end)
	return okRank and rank == 255
end

local function roleOfUserId(userId: number): Role?
	if presetAdmins()[userId] or storedAdmins[userId] then
		return "admin"
	end
	return nil
end

-- บทบาทของผู้เล่นที่อยู่ในเซิร์ฟเวอร์ (nil = ไม่ใช่แอดมิน)
local function roleOf(player: Player): Role?
	if ownerCache[player] == true then
		return "owner"
	end
	return roleOfUserId(player.UserId)
end

local function pushRole(player: Player)
	local remote = stateRemote
	if remote == nil or player.Parent ~= Players then
		return
	end
	-- ส่งเฉพาะเจ้าตัว (ไม่ใช้ Attribute ที่ทุกคนเห็น) · ไม่ใช่แอดมิน = ส่งค่าว่าง ให้ client ซ่อนปุ่ม
	remote:FireClient(player, roleOf(player) or "")
end

-- ===== DataStore รายชื่อแอดมิน =====

local function getStore(): DataStore
	return DataStoreService:GetDataStore(storeName())
end

local function cleanUserIdList(raw: any): { number }
	local list: { number } = {}
	local seen: { [number]: boolean } = {}
	if type(raw) == "table" then
		for _, value in raw do
			if
				type(value) == "number"
				and value == value
				and value >= 1
				and value % 1 == 0
				and not seen[value]
				and #list < AdminCfg.MaxAdmins
			then
				seen[value] = true
				table.insert(list, value)
			end
		end
	end
	return list
end

-- โหลดรายชื่อ (ครอบ pcall + ลองซ้ำ) · อัปเดต storedAdmins
local function loadAdminList(): boolean
	for attempt = 1, AdminCfg.StoreRetries do
		local ok, result = pcall(function()
			return getStore():GetAsync(AdminCfg.StoreKey)
		end)
		if ok then
			local list = cleanUserIdList(if type(result) == "table" then result.userIds else nil)
			local set: { [number]: boolean } = {}
			for _, userId in list do
				set[userId] = true
			end
			storedAdmins = set
			listLoadOk = true
			return true
		end
		if attempt < AdminCfg.StoreRetries then
			task.wait(AdminCfg.StoreRetryDelaySeconds)
		end
	end
	warn("[Admin] โหลดรายชื่อแอดมินจาก DataStore ไม่สำเร็จ")
	return false
end

-- แก้รายชื่อด้วย UpdateAsync (อ่านค่าล่าสุดจาก DataStore แล้วแก้ ไม่ทับรายชื่อที่เซิร์ฟเวอร์อื่นเพิ่งเพิ่ม)
local function updateAdminList(change: (list: { number }) -> ()): boolean
	for attempt = 1, AdminCfg.StoreRetries do
		local newList: { number } = {}
		local ok, err = pcall(function()
			getStore():UpdateAsync(AdminCfg.StoreKey, function(old: any)
				local list = cleanUserIdList(if type(old) == "table" then old.userIds else nil)
				change(list)
				newList = cleanUserIdList(list)
				-- เกิน MaxAdmins แล้ว cleanUserIdList ตัดทิ้ง → ไม่เขียนทับ ให้ล้มเหลวแทน (ไม่ใช่แจ้งว่าสำเร็จ)
				if #list > AdminCfg.MaxAdmins then
					error("admin list full")
				end
				return { dataVersion = 1, userIds = newList }
			end)
		end)
		if ok then
			local set: { [number]: boolean } = {}
			for _, userId in newList do
				set[userId] = true
			end
			storedAdmins = set
			listLoadOk = true
			return true
		end
		warn(
			"[Admin] เซฟรายชื่อแอดมินพลาด (ครั้งที่",
			attempt,
			"):",
			err
		)
		if attempt < AdminCfg.StoreRetries then
			task.wait(AdminCfg.StoreRetryDelaySeconds)
		end
	end
	return false
end

-- ===== ตัวช่วย =====

local function fail(message: string): Result
	return { ok = false, message = message, data = nil }
end

local function success(message: string, data: any?): Result
	return { ok = true, message = message, data = data }
end

local function isUserId(value: any): boolean
	return type(value) == "number" and value == value and value >= 1 and value < 2 ^ 52 and value % 1 == 0
end

local function isCleanInt(value: any, minValue: number, maxValue: number): boolean
	return type(value) == "number" and value == value and value % 1 == 0 and value >= minValue and value <= maxValue
end

local function cleanReason(value: any, default: string): string
	if type(value) ~= "string" then
		return default
	end
	local trimmed = string.gsub(value, "^%s+", "")
	trimmed = string.gsub(trimmed, "%s+$", "")
	if #trimmed == 0 then
		return default
	end
	-- ตัดตามจำนวนตัวอักษร (UTF-8) ไม่ใช่ไบต์
	if utf8.len(trimmed) == nil then
		return default
	end
	local length = utf8.len(trimmed) :: number
	if length > AdminCfg.ReasonMaxChars then
		local cut = utf8.offset(trimmed, AdminCfg.ReasonMaxChars + 1)
		if cut ~= nil then
			trimmed = string.sub(trimmed, 1, cut - 1)
		end
	end
	return trimmed
end

local function nameOfUserId(userId: number): string
	local cached = nameCache[userId]
	if cached ~= nil then
		return cached
	end
	local online = Players:GetPlayerByUserId(userId)
	if online ~= nil then
		nameCache[userId] = online.Name
		return online.Name
	end
	local ok, name = pcall(function()
		return Players:GetNameFromUserIdAsync(userId)
	end)
	local resolved = if ok and type(name) == "string" then name else ("UserId " .. userId)
	nameCache[userId] = resolved
	return resolved
end

local function rootOf(player: Player): BasePart?
	local character = player.Character
	local root = if character ~= nil then character:FindFirstChild("HumanoidRootPart") else nil
	if root ~= nil and root:IsA("BasePart") then
		return root
	end
	return nil
end

local function describeRole(role: Role?): string
	if role == "owner" then
		return "เจ้าของ"
	elseif role == "admin" then
		return "แอดมิน"
	end
	return ""
end

local function log(actor: Player, action: string, detail: string)
	print(string.format("[Admin] %s (%d) %s %s", actor.Name, actor.UserId, action, detail))
end

-- ผู้เล่นเป้าหมายในเซิร์ฟเวอร์ (client ส่งมาแค่ UserId)
local function findTarget(userId: any): (Player?, string?)
	if not isUserId(userId) then
		return nil, "ค่า UserId ไม่ถูกต้อง"
	end
	local target = Players:GetPlayerByUserId(userId)
	if target == nil then
		return nil, "ไม่พบผู้เล่นคนนี้ในเซิร์ฟเวอร์"
	end
	return target, nil
end

-- ===== คำสั่ง =====

local function describeGuns(player: Player): { string }
	local list: { string } = {}
	for id in Config.Guns do
		if PlayerData.hasGun(player, id) then
			table.insert(list, id)
		end
	end
	table.sort(list)
	return list
end

local function cmdList(actor: Player): Result
	local rows: { { [string]: any } } = {}
	for _, player in Players:GetPlayers() do
		table.insert(rows, {
			userId = player.UserId,
			name = player.Name,
			displayName = player.DisplayName,
			role = describeRole(roleOf(player)),
			isSelf = player == actor,
		})
	end
	table.sort(rows, function(a, b)
		return (a.name :: string) < (b.name :: string)
	end)
	return success("ok", rows)
end

local function cmdInspect(args: { [string]: any }): Result
	local target, err = findTarget(args.userId)
	if target == nil then
		return fail(err or "ไม่พบผู้เล่น")
	end
	local data = PlayerData.get(target)
	if data == nil then
		return fail("ข้อมูลผู้เล่นยังโหลดไม่เสร็จ")
	end
	return success("ok", {
		userId = target.UserId,
		name = target.Name,
		displayName = target.DisplayName,
		role = describeRole(roleOf(target)),
		money = data.money,
		snacks = data.snacks,
		ownedGuns = describeGuns(target),
		saveable = PlayerData.canTransact(target),
		phase = Mission.getPhase(),
	})
end

local function cmdGive(actor: Player, args: { [string]: any }): Result
	local target, err = findTarget(args.userId)
	if target == nil then
		return fail(err or "ไม่พบผู้เล่น")
	end
	if PlayerData.get(target) == nil then
		return fail("ข้อมูลผู้เล่นยังโหลดไม่เสร็จ")
	end
	if not PlayerData.canTransact(target) then
		return fail(
			"เซฟข้อมูลผู้เล่นคนนี้ไม่ได้ในตอนนี้ — ยังส่งของให้ไม่ได้"
		)
	end
	local kind = args.kind
	if kind == "money" then
		if not isCleanInt(args.amount, 1, AdminCfg.MaxGiveMoney) then
			return fail(
				"จำนวนเงินต้องเป็นจำนวนเต็ม 1–"
					.. AdminCfg.MaxGiveMoney
			)
		end
		local amount = args.amount :: number
		if not PlayerData.addMoney(target, amount) then
			return fail("ส่งเงินไม่สำเร็จ")
		end
		log(actor, "give money", string.format("%d -> %s (%d)", amount, target.Name, target.UserId))
		return success("ส่งเงิน " .. amount .. " ให้ " .. target.DisplayName .. " แล้ว")
	elseif kind == "snacks" then
		if not isCleanInt(args.amount, 1, AdminCfg.MaxGiveSnacks) then
			return fail(
				"จำนวนขนมต้องเป็นจำนวนเต็ม 1–"
					.. AdminCfg.MaxGiveSnacks
			)
		end
		local amount = args.amount :: number
		local stored, bonusMoney = PlayerData.addSnacks(target, amount)
		log(actor, "give snacks", string.format("%d -> %s (%d)", amount, target.Name, target.UserId))
		if bonusMoney > 0 then
			return success(
				"ส่งขนม "
					.. stored
					.. " ห่อ (เต็มเพดาน ส่วนเกินแลกเป็นเงิน "
					.. bonusMoney
					.. ") ให้ "
					.. target.DisplayName
			)
		end
		return success(
			"ส่งขนม " .. stored .. " ห่อให้ " .. target.DisplayName .. " แล้ว"
		)
	elseif kind == "gun" then
		local gunId = args.gunId
		if type(gunId) ~= "string" or Config.Guns[gunId] == nil then
			return fail("รหัสปืนไม่ถูกต้อง")
		end
		if PlayerData.hasGun(target, gunId) then
			return fail(target.DisplayName .. " มีปืนกระบอกนี้อยู่แล้ว")
		end
		if not PlayerData.addGun(target, gunId) then
			return fail("ให้ปืนไม่สำเร็จ")
		end
		log(actor, "give gun", string.format("%s -> %s (%d)", gunId, target.Name, target.UserId))
		return success(
			"ให้ " .. Config.Guns[gunId].displayName .. " แก่ " .. target.DisplayName .. " แล้ว"
		)
	end
	return fail("ชนิดของที่ส่งไม่ถูกต้อง")
end

-- ตั้งค่าใหม่: ส่งเฉพาะฟิลด์ที่ต้องการแก้ (money / snacks / guns = รายชื่อรหัสปืนทั้งหมดที่ควรมี)
local function cmdSet(actor: Player, args: { [string]: any }): Result
	local target, err = findTarget(args.userId)
	if target == nil then
		return fail(err or "ไม่พบผู้เล่น")
	end
	local fields: { money: number?, snacks: number?, ownedGuns: { string }? } = {}
	local changed: { string } = {}
	if args.money ~= nil then
		if not isCleanInt(args.money, 0, AdminCfg.MaxSetMoney) then
			return fail(
				"ค่าเงินต้องเป็นจำนวนเต็ม 0–" .. AdminCfg.MaxSetMoney
			)
		end
		fields.money = args.money :: number
		table.insert(changed, "money=" .. tostring(args.money))
	end
	if args.snacks ~= nil then
		if not isCleanInt(args.snacks, 0, Config.Snacks.MaxStored) then
			return fail(
				"ค่าขนมต้องเป็นจำนวนเต็ม 0–" .. Config.Snacks.MaxStored
			)
		end
		fields.snacks = args.snacks :: number
		table.insert(changed, "snacks=" .. tostring(args.snacks))
	end
	if args.guns ~= nil then
		local guns = args.guns
		if type(guns) ~= "table" or #guns > 20 then
			return fail("รายการปืนไม่ถูกต้อง")
		end
		local list: { string } = {}
		for _, id in guns do
			if type(id) ~= "string" or Config.Guns[id] == nil then
				return fail("รหัสปืนไม่ถูกต้อง")
			end
			table.insert(list, id)
		end
		fields.ownedGuns = list
		table.insert(changed, "guns=" .. table.concat(list, ","))
	end
	if #changed == 0 then
		return fail("ไม่มีค่าที่จะแก้")
	end
	local problem = PlayerData.adminSet(target, fields)
	if problem ~= nil then
		return fail(problem)
	end
	log(actor, "set", string.format("%s on %s (%d)", table.concat(changed, " "), target.Name, target.UserId))
	return success("แก้ข้อมูลของ " .. target.DisplayName .. " แล้ว")
end

-- เป้าหมายเตะ/แบนต้องไม่ใช่เจ้าของ · แอดมินทำกับแอดมินด้วยกันไม่ได้ (เจ้าของทำได้) · ทำกับตัวเองไม่ได้
local function canPunish(actor: Player, targetUserId: number, targetPlayer: Player?): string?
	if targetUserId == actor.UserId then
		return "ทำกับตัวเองไม่ได้"
	end
	-- ยังตรวจไม่เสร็จว่าเป้าหมายเป็นเจ้าของไหม (เพิ่งเข้าเกม) → ปฏิเสธก่อน กันเตะ/แบนเจ้าของโดยพลาด
	if targetPlayer ~= nil and ownerCache[targetPlayer] == nil then
		return "รอสักครู่ แล้วลองใหม่"
	end
	local targetRole: Role?
	if targetPlayer ~= nil then
		targetRole = roleOf(targetPlayer)
	else
		targetRole = roleOfUserId(targetUserId)
	end
	if targetRole == "owner" then
		return "เตะ/แบนเจ้าของเกมไม่ได้"
	end
	if targetRole == "admin" and roleOf(actor) ~= "owner" then
		return "แอดมินเตะ/แบนแอดมินด้วยกันไม่ได้ (เฉพาะเจ้าของ)"
	end
	return nil
end

local function cmdKick(actor: Player, args: { [string]: any }): Result
	local target, err = findTarget(args.userId)
	if target == nil then
		return fail(err or "ไม่พบผู้เล่น")
	end
	local denied = canPunish(actor, target.UserId, target)
	if denied ~= nil then
		return fail(denied)
	end
	local reason = cleanReason(args.reason, AdminCfg.DefaultKickReason)
	log(actor, "kick", string.format("%s (%d) reason=%s", target.Name, target.UserId, reason))
	target:Kick(reason)
	return success("เตะ " .. target.DisplayName .. " แล้ว")
end

local function cmdBan(actor: Player, args: { [string]: any }): Result
	local target, err = findTarget(args.userId)
	if target == nil then
		return fail(err or "ไม่พบผู้เล่น")
	end
	local denied = canPunish(actor, target.UserId, target)
	if denied ~= nil then
		return fail(denied)
	end
	local durationKey = args.duration
	local seconds = if type(durationKey) == "string" then AdminCfg.BanDurations[durationKey] else nil
	if seconds == nil then
		return fail("ระยะเวลาแบนไม่ถูกต้อง")
	end
	local reason = cleanReason(args.reason, AdminCfg.DefaultBanReason)
	local targetName = target.Name
	local targetUserId = target.UserId
	local ok, banError = pcall(function()
		Players:BanAsync({
			UserIds = { targetUserId },
			ApplyToUniverse = true, -- แบนทั้ง experience (ทุกเพลซ)
			Duration = seconds, -- -1 = ถาวร
			DisplayReason = reason,
			PrivateReason = string.format("Admin %s (%d)", actor.Name, actor.UserId),
			ExcludeAltAccounts = false,
		})
	end)
	if not ok then
		warn("[Admin] BanAsync ล้มเหลว:", banError)
		return fail("แบนไม่สำเร็จ: " .. tostring(banError))
	end
	log(
		actor,
		"ban",
		string.format("%s (%d) duration=%s reason=%s", targetName, targetUserId, tostring(durationKey), reason)
	)
	-- BanAsync เตะผู้เล่นออกให้เอง · เผื่อยังอยู่ในเซิร์ฟเวอร์ ให้เตะซ้ำ
	if target.Parent == Players then
		target:Kick(reason)
	end
	return success("แบน " .. targetName .. " แล้ว")
end

local function cmdUnban(actor: Player, args: { [string]: any }): Result
	if not isUserId(args.userId) then
		return fail("UserId ไม่ถูกต้อง")
	end
	local userId = args.userId :: number
	local ok, err = pcall(function()
		Players:UnbanAsync({
			UserIds = { userId },
			ApplyToUniverse = true,
		})
	end)
	if not ok then
		warn("[Admin] UnbanAsync ล้มเหลว:", err)
		return fail("ปลดแบนไม่สำเร็จ: " .. tostring(err))
	end
	log(actor, "unban", tostring(userId))
	return success("ปลดแบน UserId " .. userId .. " แล้ว")
end

-- โซนของผู้เล่น: "map" = อยู่ในแมพ (ผู้ร่วมภารกิจ) · "lobby" = ห้องรอลอยฟ้า — ห้ามวาร์ปข้ามโซน
local function zoneOf(player: Player): string
	return if Mission.isInPlay(player) then "map" else "lobby"
end

-- เหตุที่ย้ายตัวละครของผู้เล่นคนนี้ไม่ได้ (nil = ย้ายได้)
local function whyCannotMove(player: Player): string?
	local root = rootOf(player)
	if root == nil then
		return player.DisplayName .. " ยังไม่มีตัวละคร"
	end
	if PlayerHealth.getState(player) == "Dead" then
		return player.DisplayName .. " ตายอยู่ (รอกลับเข้าแมพ)"
	end
	if Rocket.isTied(player) then
		return player.DisplayName .. " มัดตัวอยู่บนบั้งไฟ"
	end
	if Rescue.isBusy(player) then
		return player.DisplayName .. " กำลังกลับเข้าแมพ"
	end
	if root.Anchored then
		return player.DisplayName
			.. " กำลังบิน/ถูกตรึงอยู่ (หนังสติ๊กหรือบั้งไฟ)"
	end
	local phase = Mission.getPhase()
	if phase == "Launching" then
		return "กำลังยิงหนังสติ๊ก ย้ายคนไม่ได้ตอนนี้"
	end
	return nil
end

-- mover ย้ายไปอยู่ข้าง destination
local function teleportNear(mover: Player, destination: Player): string?
	local blocked = whyCannotMove(mover) or whyCannotMove(destination)
	if blocked ~= nil then
		return blocked
	end
	if zoneOf(mover) ~= zoneOf(destination) then
		return "ไปคนละโซน (ห้องรอ/ในแมพ) วาร์ปข้ามไม่ได้"
	end
	local moverCharacter = mover.Character
	local destinationRoot = rootOf(destination)
	if moverCharacter == nil or destinationRoot == nil then
		return "ย้ายไม่ได้ในตอนนี้"
	end
	AntiTeleport.reset(mover) -- ถ้าเปิด AntiTeleport ไว้ ไม่ให้ถูกดึงกลับ
	moverCharacter:PivotTo(CFrame.new(destinationRoot.Position + AdminCfg.TeleportOffset))
	return nil
end

local function cmdTeleport(actor: Player, args: { [string]: any }, bring: boolean): Result
	local target, err = findTarget(args.userId)
	if target == nil then
		return fail(err or "ไม่พบผู้เล่น")
	end
	if target == actor then
		return fail("เลือกผู้เล่นคนอื่น")
	end
	local problem = if bring then teleportNear(target, actor) else teleportNear(actor, target)
	if problem ~= nil then
		return fail(problem)
	end
	log(actor, if bring then "bring" else "goto", string.format("%s (%d)", target.Name, target.UserId))
	return success(
		if bring
			then "ดึง " .. target.DisplayName .. " มาหาแล้ว"
			else "วาร์ปไปหา " .. target.DisplayName .. " แล้ว"
	)
end

-- ===== จัดการแอดมิน (เจ้าของเท่านั้น) =====

-- รับ UserId หรือชื่อผู้ใช้ → UserId
local function resolveUserId(args: { [string]: any }): (number?, string?)
	if args.userId ~= nil then
		if isUserId(args.userId) then
			return args.userId :: number, nil
		end
		return nil, "UserId ไม่ถูกต้อง"
	end
	local name = args.name
	if type(name) ~= "string" then
		return nil, "ใส่ชื่อผู้ใช้หรือ UserId"
	end
	local asNumber = tonumber(name)
	if asNumber ~= nil and isUserId(asNumber) then
		return asNumber, nil
	end
	if string.match(name, "^[%w_]+$") == nil or #name < 3 or #name > 20 then
		return nil, "ชื่อผู้ใช้ไม่ถูกต้อง"
	end
	local online = Players:FindFirstChild(name)
	if online ~= nil and online:IsA("Player") then
		return online.UserId, nil
	end
	local ok, userId = pcall(function()
		return Players:GetUserIdFromNameAsync(name)
	end)
	if ok and isUserId(userId) then
		return userId :: number, nil
	end
	return nil, "ไม่พบผู้ใช้ชื่อนี้"
end

local function cmdListAdmins(): Result
	local rows: { { [string]: any } } = {}
	local preset = presetAdmins()
	for userId in preset do
		table.insert(rows, { userId = userId, name = nameOfUserId(userId), preset = true })
	end
	for userId in storedAdmins do
		if not preset[userId] then
			table.insert(rows, { userId = userId, name = nameOfUserId(userId), preset = false })
		end
	end
	table.sort(rows, function(a, b)
		return (a.name :: string) < (b.name :: string)
	end)
	return success("ok", rows)
end

local function cmdAddAdmin(actor: Player, args: { [string]: any }): Result
	local userId, err = resolveUserId(args)
	if userId == nil then
		return fail(err or "ไม่พบผู้ใช้")
	end
	local online = Players:GetPlayerByUserId(userId)
	if online ~= nil and ownerCache[online] == true then
		return fail("คนนี้เป็นเจ้าของเกมอยู่แล้ว")
	end
	if roleOfUserId(userId) ~= nil then
		return fail("คนนี้เป็นแอดมินอยู่แล้ว")
	end
	local count = 0
	for _ in storedAdmins do
		count += 1
	end
	if count >= AdminCfg.MaxAdmins then
		return fail(
			"แอดมินเต็มแล้ว (สูงสุด " .. AdminCfg.MaxAdmins .. " คน)"
		)
	end
	local saved = updateAdminList(function(list: { number })
		if table.find(list, userId) == nil then
			table.insert(list, userId)
		end
	end)
	if not saved then
		return fail(
			"บันทึกรายชื่อแอดมินไม่สำเร็จ ลองใหม่อีกครั้ง"
		)
	end
	log(actor, "addAdmin", tostring(userId))
	if online ~= nil then
		pushRole(online)
	end
	return success("แต่งตั้ง " .. nameOfUserId(userId) .. " เป็นแอดมินแล้ว")
end

local function cmdRemoveAdmin(actor: Player, args: { [string]: any }): Result
	if not isUserId(args.userId) then
		return fail("UserId ไม่ถูกต้อง")
	end
	local userId = args.userId :: number
	if presetAdmins()[userId] then
		return fail(
			"แอดมินคนนี้ตั้งไว้ใน Config ถอดในเกมไม่ได้"
		)
	end
	local online = Players:GetPlayerByUserId(userId)
	if online ~= nil and ownerCache[online] == true then
		return fail("ถอดเจ้าของเกมไม่ได้")
	end
	if not storedAdmins[userId] then
		return fail("คนนี้ไม่ได้เป็นแอดมิน")
	end
	local saved = updateAdminList(function(list: { number })
		local index = table.find(list, userId)
		if index ~= nil then
			table.remove(list, index)
		end
	end)
	if not saved then
		return fail(
			"บันทึกรายชื่อแอดมินไม่สำเร็จ ลองใหม่อีกครั้ง"
		)
	end
	log(actor, "removeAdmin", tostring(userId))
	if online ~= nil then
		pushRole(online)
	end
	return success("ถอด " .. nameOfUserId(userId) .. " ออกจากแอดมินแล้ว")
end

-- ===== ทางเข้าคำสั่งจาก client =====

-- คำสั่งอ่านข้อมูลล้วน ๆ ไม่จำกัดความถี่ (ไม่มีผลข้างเคียง ไม่แตะ DataStore)
local QUERY_COMMANDS: { [string]: boolean } = { list = true, inspect = true, listAdmins = true }

local function onCommand(player: Player, command: any, args: any): Result
	-- client ถามบทบาทของตัวเองตอนเริ่ม (ไม่ใช่แอดมิน = ค่าว่าง · ไม่ใช่การให้สิทธิ์) · รอคิดเจ้าของเสร็จก่อนตอบ (ไม่เกิน 10 วิ)
	if command == "role" then
		local waited = 0
		while ownerCache[player] == nil and player.Parent == Players and waited < 10 do
			task.wait(0.25)
			waited += 0.25
		end
		return success("ok", roleOf(player) or "")
	end
	local role = roleOf(player)
	if role == nil then
		warn(
			"[Admin] ผู้เล่นที่ไม่มีสิทธิ์พยายามสั่งแอดมิน:",
			player.Name,
			player.UserId
		)
		return fail("ไม่มีสิทธิ์")
	end
	if type(command) ~= "string" then
		return fail("คำสั่งไม่ถูกต้อง")
	end
	if
		QUERY_COMMANDS[command] ~= true
		and not RateLimit.allow(player, "AdminCommand", AdminCfg.CommandMinIntervalSeconds)
	then
		return fail("กดถี่เกินไป รอสักครู่")
	end
	local cleanArgs: { [string]: any } = if type(args) == "table" then args else {}

	if command == "list" then
		return cmdList(player)
	elseif command == "inspect" then
		return cmdInspect(cleanArgs)
	elseif command == "give" then
		return cmdGive(player, cleanArgs)
	elseif command == "set" then
		return cmdSet(player, cleanArgs)
	elseif command == "kick" then
		return cmdKick(player, cleanArgs)
	elseif command == "ban" then
		return cmdBan(player, cleanArgs)
	elseif command == "unban" then
		return cmdUnban(player, cleanArgs)
	elseif command == "goto" then
		return cmdTeleport(player, cleanArgs, false)
	elseif command == "bring" then
		return cmdTeleport(player, cleanArgs, true)
	end

	-- คำสั่งเฉพาะเจ้าของ
	if command == "listAdmins" or command == "addAdmin" or command == "removeAdmin" then
		if role ~= "owner" then
			warn(
				"[Admin] แอดมินพยายามจัดการแอดมิน:",
				player.Name,
				player.UserId
			)
			return fail("เฉพาะเจ้าของเกมเท่านั้น")
		end
		if command == "listAdmins" then
			return cmdListAdmins()
		elseif command == "addAdmin" then
			return cmdAddAdmin(player, cleanArgs)
		end
		return cmdRemoveAdmin(player, cleanArgs)
	end
	return fail("ไม่รู้จักคำสั่งนี้")
end

-- ===== เริ่มระบบ =====

local function setupPlayer(player: Player)
	task.spawn(function()
		ownerCache[player] = computeIsOwner(player)
		-- โหลดรายชื่อใหม่เมื่อมีคนเข้า (ไม่ถี่เกิน) เผื่อเจ้าของแต่งตั้งจากเซิร์ฟเวอร์อื่น
		if not listLoadOk or os.clock() - lastListLoad >= AdminCfg.ListReloadMinSeconds then
			lastListLoad = os.clock()
			loadAdminList()
		end
		pushRole(player)
	end)
end

function Admin.init()
	stateRemote = Remotes.remoteEvent("AdminState")
	local commandRemote = Remotes.remoteFunction("AdminCommand")
	commandRemote.OnServerInvoke = function(player: Player, command: any, args: any): any
		local ok, result = pcall(onCommand, player, command, args)
		if not ok then
			warn("[Admin] คำสั่งพัง:", result)
			return fail("เกิดข้อผิดพลาดฝั่งเซิร์ฟเวอร์")
		end
		return result
	end

	Players.PlayerAdded:Connect(setupPlayer)
	for _, player in Players:GetPlayers() do
		setupPlayer(player)
	end
	Players.PlayerRemoving:Connect(function(player: Player)
		ownerCache[player] = nil
	end)
end

-- (ให้ระบบอื่นถามได้ เช่น ตรวจว่าเป็นแอดมินไหม)
function Admin.isAdmin(player: Player): boolean
	return roleOf(player) ~= nil
end

return Admin
