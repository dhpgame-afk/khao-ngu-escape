--!strict
-- Monkeys: ลิงและรังลิง (ฝั่งเซิร์ฟเวอร์ตัดสินทุกอย่าง)
-- - รัง 4 รัง อ่านตำแหน่งจาก workspace.MapMarkers.Nest1..Nest4
-- - กองหินรัง (Workspace.MapObjects.MonkeyNests.MonkeyNest1..4): ลิงโผล่จากกองหิน · ถูกระเบิดแตก → รังนั้นเกิดลิงไม่ได้
-- - AI ทั้งหมดอัปเดตในลูปเดียวเป็นรอบ (AiTickSeconds) ไม่ใช้ลูปต่อตัว เพื่อไม่หน่วงมือถือ
-- - ลิงที่ไกลผู้เล่นทุกคนเกิน SleepDistance จะหยุดคิด

local CollectionService = game:GetService("CollectionService")
local Debris = game:GetService("Debris")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Config = require(ReplicatedStorage.Shared.Config)
local PlayerData = require(script.Parent.PlayerData)
local PlayerHealth = require(script.Parent.PlayerHealth)
local MC = Config.Monkey
local PC = MC.Pile
local RaidCfg = Config.Rocket

type Pile = {
	parent: Instance, -- ที่ที่กองหินอยู่ (ไว้วางกองหินใหม่ตอนเริ่มภารกิจ)
	template: Instance, -- สำเนาสภาพสมบูรณ์ (ไม่อยู่ในฉาก)
	instance: Instance, -- กองหินที่อยู่ในฉากตอนนี้
	parts: { BasePart },
	center: Vector3,
	radius: number, -- รัศมีกองหินแนวราบ (ไว้คำนวณจุดที่ลิงโผล่)
}

type Nest = {
	index: number,
	position: Vector3,
	aliveBase: number, -- ลิงปกติที่ยังมีชีวิต
	reinforcedTotal: number, -- ลิงที่เรียกเพิ่มไปแล้วรวม
	reinforceCalls: number, -- จำนวนครั้งที่เรียกพวกแล้ว
	attacked: boolean, -- ผู้เล่นเริ่มโจมตีรังแล้ว
	alert: boolean, -- รังตื่นตัว (เห็นไกลขึ้น)
	locked: boolean, -- เรียกพวกไม่ได้อีก (ฆ่าลิงปกติหมดก่อนครบ 10 วิแรก)
	nextReinforceAt: number,
	pile: Pile?, -- กองหินของรัง (nil = ไม่พบ ใช้พฤติกรรมเดิม)
	broken: boolean, -- กองหินแตกแล้ว: รังนี้เกิดลิงไม่ได้จนเริ่มภารกิจใหม่
	blastHits: number, -- ถูกระเบิดไปแล้วกี่ครั้ง
}

type MonkeyRec = {
	model: Model,
	humanoid: Humanoid,
	root: BasePart,
	nest: Nest,
	isReinforcement: boolean,
	hp: number,
	dead: boolean,
	mode: string, -- "idle" | "return"
	speed: number,
	lastAttack: number,
	angle: number,
	waypoint: Vector3?,
	waypointUntil: number,
	asleep: boolean,
	lastPos: Vector3,
	raidPoint: Vector3?, -- ลิงบุกช่วงบั้งไฟ: จุดรวมพล (ฐานบั้งไฟ) · nil = ลิงรังปกติ
}

local Monkeys = {}

local nests: { Nest } = {}
local records: { [Model]: MonkeyRec } = {} -- เฉพาะลิงที่ยังมีชีวิต
local corpses: { [Model]: boolean } = {}
local aliveCount = 0
local missionKills: { [Player]: number } = {} -- สถิติรอบภารกิจนี้ (หน้าสรุปผล) · เริ่มใหม่ตอนยิงหนังสติ๊กเริ่มภารกิจ
local missionKillMoney: { [Player]: number } = {} -- เงินจากฆ่าลิงรอบนี้ที่ "รอจ่ายตอนจบภารกิจ" (ยังไม่เข้ากระเป๋า · ไม่เซฟ · ผู้เล่นออก = หายทั้งก้อน)
local started = false
local monkeyFolder: Folder? = nil
local rayParams = RaycastParams.new()
rayParams.FilterType = Enum.RaycastFilterType.Exclude

local rng = Random.new()

-- ระบบอื่นตั้งให้ (Mission): คืน true = ผู้เล่นคนนี้ไม่ใช่เป้าของลิงบุก (เช่น มัดตัวอยู่บนบั้งไฟ) · ใช้ตัวกรองแทน require เพื่อกัน require วนกัน
local raidTargetExcluded: (Player) -> boolean = function(_player: Player): boolean
	return false
end

function Monkeys.setRaidTargetExcluded(filter: (Player) -> boolean)
	raidTargetExcluded = filter
end

-- ===== เครื่องมือย่อย =====

-- ลิงตีได้ทั้งคนปกติและคนที่ล้ม (ไม่รวมคนตาย)
local function isPlayerTargetable(player: Player): boolean
	local ok, state = pcall(PlayerHealth.getState, player)
	return ok and (state == "Alive" or state == "Downed")
end

local function groundY(x: number, z: number, refY: number): number
	local hit = Workspace:Raycast(Vector3.new(x, refY + 300, z), Vector3.new(0, -900, 0), rayParams)
	if hit ~= nil then
		return hit.Position.Y
	end
	return refY
end

local function horizontalDistance(a: Vector3, b: Vector3): number
	local dx, dz = a.X - b.X, a.Z - b.Z
	return math.sqrt(dx * dx + dz * dz)
end

-- ===== สร้างตัวลิง (จาก Part ง่าย ๆ ยังไม่มีโมเดลจริง) =====
local BODY_COLOR = Color3.fromRGB(121, 85, 58)
local FACE_COLOR = Color3.fromRGB(205, 164, 128)

local function makePart(name: string, size: Vector3, color: Color3, collide: boolean): Part
	local part = Instance.new("Part")
	part.Name = name
	part.Size = size
	part.Color = color
	part.Material = Enum.Material.SmoothPlastic
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	part.CanCollide = collide
	part.CanTouch = false -- ไม่ต้องใช้ Touched ประหยัดเครื่อง
	part.CanQuery = true -- ต้องให้ raycast ยิงโดนได้
	part.Massless = not collide
	return part
end

local function weld(a: BasePart, b: BasePart)
	local w = Instance.new("WeldConstraint")
	w.Part0 = a
	w.Part1 = b
	w.Parent = b
end

local function buildMonkey(cf: CFrame): (Model, Humanoid, BasePart)
	local model = Instance.new("Model")
	model.Name = "Monkey"

	local root = makePart("HumanoidRootPart", Vector3.new(2, 2, 1.2), BODY_COLOR, true)
	root.CFrame = cf
	root.Parent = model

	-- หัว (ด้านหน้าคือ -Z) และหาง
	local head = makePart("Head", Vector3.new(1.4, 1.2, 1.2), FACE_COLOR, false)
	head.CFrame = cf * CFrame.new(0, 1.5, -0.3)
	head.Parent = model
	weld(root, head)

	local tail = makePart("Tail", Vector3.new(0.3, 0.3, 2), BODY_COLOR, false)
	tail.CFrame = cf * CFrame.new(0, -0.3, 1.6)
	tail.Parent = model
	weld(root, tail)

	local humanoid = Instance.new("Humanoid")
	humanoid.RigType = Enum.HumanoidRigType.R15 -- ให้ HipHeight ใช้งานได้
	humanoid.HipHeight = 1.5
	humanoid.MaxHealth = MC.MaxHealth
	humanoid.Health = MC.MaxHealth
	humanoid.WalkSpeed = MC.WalkSpeed
	humanoid.BreakJointsOnDeath = false
	humanoid.RequiresNeck = false
	humanoid.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None
	humanoid.HealthDisplayType = Enum.HumanoidHealthDisplayType.AlwaysOff
	humanoid.Parent = model

	model.PrimaryPart = root
	return model, humanoid, root
end

local function setSpeed(rec: MonkeyRec, speed: number)
	if rec.speed ~= speed then
		rec.speed = speed
		rec.humanoid.WalkSpeed = speed
	end
end

-- ===== เกิด / ตาย =====

local function removeRecord(rec: MonkeyRec)
	-- เรียกซ้ำได้ปลอดภัย: นับลดครั้งเดียว
	if records[rec.model] == nil then
		return
	end
	records[rec.model] = nil
	aliveCount -= 1
	if not rec.isReinforcement then
		rec.nest.aliveBase -= 1
	end
end

-- ===== กองหินรัง =====

local function collectPileParts(inst: Instance): { BasePart }
	local parts: { BasePart } = {}
	if inst:IsA("BasePart") then
		table.insert(parts, inst)
	end
	for _, d in inst:GetDescendants() do
		if d:IsA("BasePart") then
			table.insert(parts, d)
		end
	end
	return parts
end

local pileFolderWaited = false -- รอโฟลเดอร์ MapObjects ครั้งเดียว (ไม่รอซ้ำทุกรัง)

local function findPileInstance(index: number): Instance?
	local mapFolder = Workspace:FindFirstChild(Config.Map.ObjectsFolderName)
	if mapFolder == nil and not pileFolderWaited then
		pileFolderWaited = true
		mapFolder = Workspace:WaitForChild(Config.Map.ObjectsFolderName, 5)
	end
	if mapFolder == nil then
		return nil
	end
	local name = PC.NamePrefix .. index
	local group = mapFolder:FindFirstChild(PC.FolderName)
	local found = if group ~= nil then group:FindFirstChild(name) else nil
	if found == nil then
		found = mapFolder:FindFirstChild(name)
	end
	return found
end

-- ผูกกองหินกับรัง: ยึดก้อนหินให้นิ่ง (ไม่ไหลตามเนิน) แล้วเก็บสำเนาไว้วางใหม่ตอนเริ่มภารกิจ
local function bindPile(nest: Nest, inst: Instance)
	local parent = inst.Parent
	local parts = collectPileParts(inst)
	if parent == nil or #parts == 0 then
		warn(
			"[Monkeys] กองหินของรัง "
				.. nest.index
				.. " ไม่มี Part ข้างใน — ใช้พฤติกรรมเดิม"
		)
		return
	end
	local sum = Vector3.zero
	for _, part in parts do
		part.Anchored = true
		sum += part.Position
	end
	local center = sum / #parts
	local radius = 0
	for _, part in parts do
		radius = math.max(radius, horizontalDistance(part.Position, center) + math.max(part.Size.X, part.Size.Z) / 2)
	end
	nest.pile = {
		parent = parent,
		template = inst:Clone(),
		instance = inst,
		parts = parts,
		center = center,
		radius = radius,
	}
end

-- จุดที่ลิงโผล่: วงแหวนรอบกองหิน (nil = รังนี้ไม่มีกองหิน)
local function pileSpawnPoint(nest: Nest): Vector3?
	local pile = nest.pile
	if pile == nil then
		return nil
	end
	local a = rng:NextNumber(0, math.pi * 2)
	local r = pile.radius + rng:NextNumber(PC.SpawnRingMin, PC.SpawnRingMax)
	return Vector3.new(pile.center.X + math.cos(a) * r, nest.position.Y, pile.center.Z + math.sin(a) * r)
end

-- กองหินแตก: ปลดเชื่อม ปล่อยก้อนหินกระเด็น แล้วให้หายไปเอง
local function breakPile(nest: Nest)
	if nest.broken then
		return
	end
	nest.broken = true
	local pile = nest.pile
	if pile == nil then
		return
	end
	for _, d in pile.instance:GetDescendants() do
		if d:IsA("WeldConstraint") then
			d:Destroy()
		end
	end
	for _, part in pile.parts do
		if part.Parent ~= nil then
			local a = rng:NextNumber(0, math.pi * 2)
			part.Anchored = false
			part.AssemblyLinearVelocity =
				Vector3.new(math.cos(a) * PC.ScatterSpeed, PC.ScatterUp, math.sin(a) * PC.ScatterSpeed)
			part.AssemblyAngularVelocity =
				Vector3.new(rng:NextNumber(-8, 8), rng:NextNumber(-8, 8), rng:NextNumber(-8, 8))
			pcall(function()
				part:SetNetworkOwner(nil)
			end)
			Debris:AddItem(part, PC.DebrisSeconds)
		end
	end
end

-- เริ่มภารกิจใหม่: ล้างเศษหิน วางกองหินสมบูรณ์กลับมา รังเกิดลิงได้อีก
local function restorePile(nest: Nest)
	local wasBroken = nest.broken
	nest.broken = false
	nest.blastHits = 0
	local pile = nest.pile
	if pile == nil or not wasBroken then
		return
	end
	pile.instance:Destroy()
	local fresh = pile.template:Clone()
	fresh.Parent = pile.parent
	pile.instance = fresh
	pile.parts = collectPileParts(fresh)
end

-- raidPoint ไม่ว่าง = ลิงบุก (ไม่นับโควตาเรียกพวกของรัง) · คืน true ถ้าเกิดจริง (เพดาน MaxTotal เต็ม = false)
local function spawnMonkey(nest: Nest, isReinforcement: boolean, x: number, z: number, raidPoint: Vector3?): boolean
	local folder = monkeyFolder
	if folder == nil or aliveCount >= MC.MaxTotal or nest.broken then
		return false
	end
	-- มีกองหิน: ลิงโผล่จากวงรอบกองหิน (ไม่ว่าจะเกิดตอนเริ่มภารกิจ ถูกเรียกพวก หรือบุก)
	local pilePoint = pileSpawnPoint(nest)
	if pilePoint ~= nil then
		x, z = pilePoint.X, pilePoint.Z
	end
	local y = groundY(x, z, nest.position.Y) + 3
	local angle = rng:NextNumber(0, math.pi * 2)
	local model, humanoid, root = buildMonkey(CFrame.new(x, y, z) * CFrame.Angles(0, angle, 0))
	model:SetAttribute("NestIndex", nest.index)

	local rec: MonkeyRec = {
		model = model,
		humanoid = humanoid,
		root = root,
		nest = nest,
		isReinforcement = isReinforcement,
		hp = MC.MaxHealth,
		dead = false,
		mode = "idle",
		speed = MC.WalkSpeed,
		lastAttack = 0,
		angle = angle,
		waypoint = nil,
		waypointUntil = 0,
		asleep = false,
		lastPos = root.Position,
		raidPoint = raidPoint,
	}
	records[model] = rec
	aliveCount += 1
	if raidPoint ~= nil then
		-- ลิงบุกไม่นับเป็นลิงปกติ/ลิงเรียกพวกของรัง (ผู้เรียกส่ง isReinforcement = true กัน removeRecord ไปลดจำนวนลิงปกติ)
		assert(isReinforcement, "ลิงบุกต้องส่ง isReinforcement = true")
	elseif isReinforcement then
		nest.reinforcedTotal += 1
	else
		nest.aliveBase += 1
	end

	model.Parent = folder
	CollectionService:AddTag(model, "Monkey")
	if pilePoint ~= nil then
		humanoid.Jump = true -- กระโดดออกจากกองหิน
	end
	-- ให้เซิร์ฟเวอร์คุมฟิสิกส์ ไม่ให้ client คนไหนเป็นเจ้าของ (กันโกง)
	pcall(function()
		root:SetNetworkOwner(nil)
	end)

	-- ถ้าโมเดลถูกลบจากที่อื่น (เช่น ตกนอกแมพ) ให้ล้างข้อมูลด้วย ไม่นับเป็นฆ่า
	model.Destroying:Connect(function()
		removeRecord(rec)
		corpses[model] = nil
	end)
	return true
end

local function sinkCorpse(model: Model)
	task.delay(MC.CorpseSinkDelaySeconds, function()
		if model.Parent == nil or not corpses[model] then
			return
		end
		local steps = math.max(1, math.floor(MC.SinkSeconds / 0.1))
		local stepDrop = MC.SinkDepth / steps
		for _ = 1, steps do
			if model.Parent == nil then
				return
			end
			model:PivotTo(model:GetPivot() - Vector3.new(0, stepDrop, 0))
			task.wait(0.1)
		end
		corpses[model] = nil
		model:Destroy()
	end)
end

local function killMonkey(rec: MonkeyRec, attacker: Player?)
	-- ตั้ง dead ก่อนทำอย่างอื่น กันนับตาย/ให้เงินซ้ำ
	if rec.dead then
		return
	end
	rec.dead = true
	removeRecord(rec)

	local nest = rec.nest
	-- ฆ่าลิงปกติทั้งรังก่อนครบเวลาครั้งแรก → เรียกพวกไม่ได้อีก
	if nest.attacked and nest.reinforceCalls == 0 and nest.aliveBase <= 0 then
		nest.locked = true
	end

	if attacker ~= nil and attacker.Parent == Players then
		-- เงินจากลิง "ไม่จ่ายสด" — จดสะสมไว้ในสถานะภารกิจ (ไม่เซฟ) แล้ว Settlement จ่ายตอนจบภารกิจ
		-- กันเข้า-ฟาร์ม-ออกซ้ำ (security-auditor M2)
		missionKillMoney[attacker] = (missionKillMoney[attacker] or 0) + MC.MoneyPerKill
		PlayerData.addStat(attacker, "monkeysKilled", 1)
		missionKills[attacker] = (missionKills[attacker] or 0) + 1
	end

	-- ล้มนิ่ง ไม่มีเลือด ไม่มีการทำลายร่าง
	rec.model:SetAttribute("Dead", true)
	rec.humanoid:MoveTo(rec.root.Position)
	rec.humanoid.WalkSpeed = 0
	for _, part in rec.model:GetDescendants() do
		if part:IsA("BasePart") then
			part.Anchored = true
			part.CanCollide = false
			part.CanQuery = false -- ซากไม่บังกระสุน
		end
	end
	rec.model:PivotTo(rec.model:GetPivot() * CFrame.Angles(0, 0, math.pi / 2))
	corpses[rec.model] = true
	sinkCorpse(rec.model)
end

-- ===== รังและการเรียกพวก =====

local function processNests(now: number)
	for _, nest in nests do
		if nest.attacked and not nest.locked and not nest.broken and nest.reinforcedTotal < MC.ReinforceMaxPerNest then
			if now >= nest.nextReinforceAt then
				nest.nextReinforceAt = now + MC.ReinforceIntervalSeconds
				nest.reinforceCalls += 1
				local count = math.min(MC.ReinforceCount, MC.ReinforceMaxPerNest - nest.reinforcedTotal)
				for _ = 1, count do
					-- เกิดที่ขอบรัง
					local a = rng:NextNumber(0, math.pi * 2)
					local r = MC.NestWanderRadius + 5
					spawnMonkey(nest, true, nest.position.X + math.cos(a) * r, nest.position.Z + math.sin(a) * r)
				end
			end
		end
	end
end

-- ===== AI =====

type PlayerInfo = { player: Player, pos: Vector3, alive: boolean }

local function collectPlayers(): { PlayerInfo }
	local list: { PlayerInfo } = {}
	for _, player in Players:GetPlayers() do
		local character = player.Character
		local hrp = character and character:FindFirstChild("HumanoidRootPart")
		if hrp ~= nil and hrp:IsA("BasePart") then
			table.insert(list, { player = player, pos = hrp.Position, alive = isPlayerTargetable(player) })
		end
	end
	return list
end

local function pickWaypoint(rec: MonkeyRec, now: number)
	local nest = rec.nest
	rec.angle += rng:NextNumber(0.5, 1.3)
	local radius = rng:NextNumber(10, MC.NestWanderRadius)
	rec.waypoint = nest.position + Vector3.new(math.cos(rec.angle) * radius, 0, math.sin(rec.angle) * radius)
	rec.waypointUntil = now + 8
	rec.humanoid:MoveTo(rec.waypoint :: Vector3)
end

-- ไล่/ตีเป้าหมาย (ใช้ร่วมกันทั้งลิงรังและลิงบุก)
local function chaseOrAttack(rec: MonkeyRec, target: PlayerInfo, targetDist: number, movedLittle: boolean, now: number)
	local pos = rec.root.Position
	if targetDist <= MC.AttackRange then
		rec.humanoid:MoveTo(pos) -- หยุดตี
		if now - rec.lastAttack >= MC.AttackIntervalSeconds then
			rec.lastAttack = now
			-- PlayerHealth ตรวจสถานะล่าสุดเอง (ถ้าเพิ่งชุบ/ตาย/ออกเกม/มัดตัวบนบั้งไฟ จะจัดการถูกต้องหรือไม่มีผล)
			local ok, err = pcall(PlayerHealth.damageFromMonkey, target.player, MC.AttackDamage)
			if not ok then
				warn("[Monkeys] damageFromMonkey error:", err)
			end
		end
	else
		setSpeed(rec, MC.ChaseSpeed)
		rec.humanoid:MoveTo(target.pos)
		if movedLittle then
			rec.humanoid.Jump = true -- ข้ามสิ่งกีดขวางเล็ก ๆ
		end
	end
end

-- ลิงบุก: ไล่ผู้เล่นที่ตีได้ซึ่งอยู่ใกล้จุดรวมพลที่สุด (ไม่สนระยะเห็น/ระยะผูกรัง) · ไม่มีใครอยู่ใกล้ → วิ่งไปรอที่จุดรวมพล
local function updateRaider(rec: MonkeyRec, raidPoint: Vector3, players: { PlayerInfo }, now: number)
	local pos = rec.root.Position
	local movedLittle = (pos - rec.lastPos).Magnitude < 0.2
	rec.lastPos = pos
	rec.asleep = false

	local target: PlayerInfo? = nil
	local targetDist = math.huge
	for _, info in players do
		if
			info.alive
			and horizontalDistance(info.pos, raidPoint) <= RaidCfg.RaidTargetRadius
			and not raidTargetExcluded(info.player)
		then
			local d = (info.pos - pos).Magnitude
			if d < targetDist then
				target = info
				targetDist = d
			end
		end
	end
	if target ~= nil then
		chaseOrAttack(rec, target, targetDist, movedLittle, now)
		return
	end
	setSpeed(rec, MC.ChaseSpeed)
	rec.humanoid:MoveTo(raidPoint)
	if movedLittle then
		rec.humanoid.Jump = true
	end
end

local function updateMonkey(rec: MonkeyRec, players: { PlayerInfo }, now: number)
	local raidPoint = rec.raidPoint
	if raidPoint ~= nil then
		updateRaider(rec, raidPoint, players, now)
		return
	end
	local pos = rec.root.Position
	local nest = rec.nest

	-- หาผู้เล่นที่ใกล้สุด (ทุกคน) กับเป้าหมายที่ตีได้ (ปกติหรือล้ม ไม่รวมตาย) — เลือกคนที่ใกล้สุด
	local sight = if nest.alert then MC.AlertSightDistance else MC.SightDistance
	local nearestAny = math.huge
	local target: PlayerInfo? = nil
	local targetDist = math.huge
	for _, info in players do
		local d = (info.pos - pos).Magnitude
		if d < nearestAny then
			nearestAny = d
		end
		if
			info.alive
			and d <= sight
			and d < targetDist
			and (info.pos - nest.position).Magnitude <= MC.LeashDistance
		then
			target = info
			targetDist = d
		end
	end

	-- ไกลทุกคนมาก → หยุดคิด
	if nearestAny > MC.SleepDistance then
		if not rec.asleep then
			rec.asleep = true
			rec.humanoid:MoveTo(pos)
		end
		return
	end
	rec.asleep = false

	local movedLittle = (pos - rec.lastPos).Magnitude < 0.2
	rec.lastPos = pos

	-- ไกลรังเกิน → กลับรัง (ไม่สนผู้เล่นจนกว่าจะถึงรัศมีรัง)
	local nestDist = (pos - nest.position).Magnitude
	if nestDist > MC.LeashDistance then
		rec.mode = "return"
	end
	if rec.mode == "return" then
		if nestDist <= MC.NestWanderRadius then
			rec.mode = "idle"
			rec.waypoint = nil
		else
			setSpeed(rec, MC.ChaseSpeed)
			rec.humanoid:MoveTo(nest.position)
			if movedLittle then
				rec.humanoid.Jump = true
			end
			return
		end
	end

	if target ~= nil then
		chaseOrAttack(rec, target, targetDist, movedLittle, now)
		return
	end

	-- เดินวนรอบรัง
	setSpeed(rec, MC.WalkSpeed)
	local wp = rec.waypoint
	if wp == nil or now >= rec.waypointUntil or horizontalDistance(pos, wp) < 3 then
		pickWaypoint(rec, now)
	elseif movedLittle then
		rec.humanoid.Jump = true
	end
end

local function aiTick()
	local now = os.clock()
	processNests(now)

	if next(records) == nil then
		return
	end
	local players = collectPlayers()
	-- ถ่ายรายการก่อนวน เผื่อตารางเปลี่ยนระหว่างทาง
	local list: { MonkeyRec } = {}
	for _, rec in records do
		table.insert(list, rec)
	end
	for _, rec in list do
		if not rec.dead and rec.model.Parent ~= nil and rec.root.Parent ~= nil then
			local ok, err = pcall(updateMonkey, rec, players, now)
			if not ok then
				warn("[Monkeys] AI error:", err)
			end
		end
	end
end

-- ===== โหลดรัง / เริ่มระบบ =====

local function readMarkerPosition(inst: Instance): Vector3?
	if inst:IsA("BasePart") then
		return inst.Position
	elseif inst:IsA("Model") then
		return inst:GetPivot().Position
	end
	return nil
end

local function loadNests()
	nests = {}
	local markers = Workspace:WaitForChild(Config.Map.MarkersFolderName, 10)
	if markers == nil then
		warn(
			"[Monkeys] ไม่พบ workspace.MapMarkers — ยังไม่มีรังลิง (วาง Part ชื่อ Nest1..Nest4 ในโฟลเดอร์ MapMarkers)"
		)
		return
	end
	for i = 1, MC.NestCount do
		local marker = markers:WaitForChild("Nest" .. i, 3)
		local position = if marker ~= nil then readMarkerPosition(marker) else nil
		if position == nil then
			warn(
				"[Monkeys] ไม่พบจุดรัง Nest"
					.. i
					.. " ใน MapMarkers — ข้ามรังนี้"
			)
		else
			local nest: Nest = {
				index = i,
				position = position,
				aliveBase = 0,
				reinforcedTotal = 0,
				reinforceCalls = 0,
				attacked = false,
				alert = false,
				locked = false,
				nextReinforceAt = 0,
				pile = nil,
				broken = false,
				blastHits = 0,
			}
			table.insert(nests, nest)
			local pileInst = findPileInstance(i)
			if pileInst ~= nil then
				bindPile(nest, pileInst)
			else
				warn(
					"[Monkeys] ไม่พบกองหินของรัง "
						.. i
						.. " (MapObjects."
						.. PC.FolderName
						.. "."
						.. PC.NamePrefix
						.. i
						.. ") — ลิงเกิดรอบจุดรังแบบเดิม"
				)
			end
		end
	end
end

local function spawnBaseMonkeys()
	for _, nest in nests do
		for _ = 1, MC.NestBaseMax do
			local a = rng:NextNumber(0, math.pi * 2)
			local r = rng:NextNumber(5, MC.NestWanderRadius)
			spawnMonkey(nest, false, nest.position.X + math.cos(a) * r, nest.position.Z + math.sin(a) * r)
		end
	end
end

-- ล้างลิงทั้งหมด (ทั้งที่ยังมีชีวิตและซากที่กำลังจม)
local function clearAll()
	local toDestroy: { Model } = {}
	for model in records do
		table.insert(toDestroy, model)
	end
	for model in corpses do
		table.insert(toDestroy, model)
	end
	for _, model in toDestroy do
		model:Destroy()
	end
	records = {}
	corpses = {}
	aliveCount = 0
end

-- ===== ฟังก์ชันให้ระบบอื่นเรียก =====

-- ปืน/ประทัด/ไม้กวดโดนลิง — เซิร์ฟเวอร์ตรวจเองทุกอย่าง
function Monkeys.damageMonkey(model: Model, amount: number, attacker: Player?)
	if typeof(model) ~= "Instance" or not model:IsA("Model") then
		return
	end
	local rec = records[model]
	if rec == nil or rec.dead then
		return
	end
	if type(amount) ~= "number" or amount ~= amount or amount <= 0 or amount == math.huge then
		return
	end
	local owner: Player? = nil
	if typeof(attacker) == "Instance" and attacker:IsA("Player") and attacker.Parent == Players then
		owner = attacker
	end

	-- ผู้เล่นเริ่มโจมตีรังนี้ → เริ่มจับเวลาเรียกพวก
	-- (ลิงบุกช่วงบั้งไฟไม่นับ: ตีลิงบุกไม่ทำให้รังนั้นเริ่มเรียกพวกเพิ่ม)
	local nest = rec.nest
	if rec.raidPoint == nil then
		if not nest.attacked then
			nest.attacked = true
			nest.nextReinforceAt = os.clock() + MC.ReinforceIntervalSeconds
		end
		nest.alert = true
	end

	rec.hp -= amount
	if rec.hp <= 0 then
		killMonkey(rec, owner)
	end
end

-- ลิงบุกช่วงนับถอยหลังบั้งไฟ: เรียกลิง count ตัวจากรังที่ใกล้ position (ฐานบั้งไฟ) ที่สุด ให้ไล่ผู้เล่นแถวนั้นทันที
-- เคารพเพดาน MaxTotal (เต็มแล้วเกิดน้อยลง/ไม่เกิด) · คืนจำนวนที่เกิดจริง
function Monkeys.spawnRaid(position: Vector3, count: number): number
	if not started or #nests == 0 or type(count) ~= "number" or count < 1 then
		return 0
	end
	-- เลือกเฉพาะรังที่กองหินยังไม่แตก (รังที่แตกแล้วเกิดลิงไม่ได้) · แตกครบทุกรัง = ไม่มีลิงบุก
	local nearestOrNil: Nest? = nil
	local nearestDist = math.huge
	for _, nest in nests do
		if not nest.broken then
			local d = horizontalDistance(nest.position, position)
			if d < nearestDist then
				nearestOrNil = nest
				nearestDist = d
			end
		end
	end
	if nearestOrNil == nil then
		return 0
	end
	local nearest: Nest = nearestOrNil
	local spawned = 0
	for _ = 1, math.floor(count) do
		-- เกิดที่ขอบรัง (เหมือนลิงเรียกพวก)
		local a = rng:NextNumber(0, math.pi * 2)
		local r = MC.NestWanderRadius + 5
		if
			spawnMonkey(
				nearest,
				true,
				nearest.position.X + math.cos(a) * r,
				nearest.position.Z + math.sin(a) * r,
				position
			)
		then
			spawned += 1
		end
	end
	return spawned
end

-- ระเบิดตกที่ position รัศมี radius: กองหินรังที่อยู่ในวงระเบิดถูกนับ 1 ครั้ง ครบ HitsToBreak = แตก · คืนจำนวนกองหินที่แตกครั้งนี้
function Monkeys.breakNestsInBlast(position: Vector3, radius: number): number
	if not started or typeof(position) ~= "Vector3" or type(radius) ~= "number" or radius ~= radius or radius <= 0 then
		return 0
	end
	local brokenNow = 0
	for _, nest in nests do
		local pile = nest.pile
		if pile ~= nil and not nest.broken then
			local hit = false
			for _, part in pile.parts do
				local reach = radius + math.max(part.Size.X, part.Size.Y, part.Size.Z) / 2
				if part.Parent ~= nil and (part.Position - position).Magnitude <= reach then
					hit = true
					break
				end
			end
			if hit then
				nest.blastHits += 1
				if nest.blastHits >= PC.HitsToBreak then
					breakPile(nest)
					brokenNow += 1
				end
			end
		end
	end
	return brokenNow
end

-- สถิติรอบภารกิจนี้ (หน้าสรุปผล) · ฆ่ากี่ตัว / เงินจากการฆ่าที่รอจ่ายตอนจบ
function Monkeys.getMissionKills(player: Player): number
	return missionKills[player] or 0
end

-- เงินที่สะสมรอจ่าย (Settlement เป็นคนจ่าย)
function Monkeys.getMissionKillMoney(player: Player): number
	return missionKillMoney[player] or 0
end

-- Settlement เรียกหลังจ่ายแล้ว: ล้างยอดรอจ่ายของคนนี้ กันจ่ายซ้ำถ้ามีใครเรียก Settlement ซ้ำ
function Monkeys.clearMissionKillMoney(player: Player)
	missionKillMoney[player] = nil
end

function Monkeys.resetMissionStats()
	missionKills = {}
	missionKillMoney = {}
end

-- ให้ระบบภารกิจเรียกเมื่อเริ่มภารกิจใหม่: ล้างแล้วเกิดลิงรังละ NestBaseMax ตัวใหม่
function Monkeys.resetAll()
	if not started then
		return
	end
	clearAll()
	for _, nest in nests do
		nest.aliveBase = 0
		nest.reinforcedTotal = 0
		nest.reinforceCalls = 0
		nest.attacked = false
		nest.alert = false
		nest.locked = false
		nest.nextReinforceAt = 0
		restorePile(nest)
	end
	spawnBaseMonkeys()
end

function Monkeys.start()
	if started then
		return
	end
	-- ปิดระบบลิง (Config.Monkey.Enabled = false): ไม่โหลดรัง ไม่ spawn ไม่รัน AI
	-- started ยัง false ทำให้ resetAll / spawnRaid / damageMonkey กลายเป็น no-op ปลอดภัย
	if not MC.Enabled then
		return
	end
	started = true

	Players.PlayerRemoving:Connect(function(player: Player)
		missionKills[player] = nil
		missionKillMoney[player] = nil
	end)

	local existing = Workspace:FindFirstChild("Monkeys")
	local folder: Folder
	if existing ~= nil and existing:IsA("Folder") then
		folder = existing
	else
		folder = Instance.new("Folder")
		folder.Name = "Monkeys"
		folder.Parent = Workspace
	end
	monkeyFolder = folder
	rayParams.FilterDescendantsInstances = { folder }

	-- โหลดรังในเธรดแยก ไม่ให้บล็อกการเริ่มระบบอื่น
	task.spawn(function()
		loadNests()
		spawnBaseMonkeys()
		while true do
			task.wait(MC.AiTickSeconds)
			local ok, err = pcall(aiTick)
			if not ok then
				warn("[Monkeys] aiTick error:", err)
			end
		end
	end)
end

return Monkeys
