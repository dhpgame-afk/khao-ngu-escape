--!strict
-- AmmoCrates: จุดเติมประทัด — กล่องไม้ (Workspace.MapObjects.AmmoCrates · แอตทริบิวต์ AmmoCrate)
-- ผู้เล่นที่ตัวละครปกติแตะกล่อง = เติมประทัดจากสต็อกในกล่อง (กล่องละไม่เกิน MAX_STOCK ลูก)
-- สต็อกหมด/กล่องแตก = เติมไม่ได้ จนกว่าจะเริ่มภารกิจใหม่ (ตอนยิงหนังสติ๊ก ระบบวางกล่องสภาพใหม่คืนทุกกล่อง) · มีคูลดาวน์ต่อคนกันสแปม

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")

local Server = script.Parent:WaitForChild("Server")
local Combat = require(Server:WaitForChild("Combat"))
local Mission = require(Server:WaitForChild("Mission"))

local COOLDOWN_SECONDS = 2
local MAX_STOCK = 8 -- ประทัดสูงสุดต่อกล่อง 8 ลูก
local lastRefill: { [Player]: number } = {}

-- สำเนากล่องสภาพใหม่ ไว้วางคืนตอนเริ่มภารกิจ (เก็บก่อนตั้งค่าสต็อก/สุขภาพ)
type CrateRecord = {
	template: BasePart,
	parent: Instance,
	current: BasePart?,
}
local records: { CrateRecord } = {}
local recordOf: { [Instance]: CrateRecord } = {}

local function setupCrate(crate: Instance)
	if not crate:IsA("BasePart") or crate:GetAttribute("AmmoCrate") ~= true then
		return
	end
	-- กล่องเดิมที่เจอครั้งแรก = เก็บแม่แบบสภาพใหม่ไว้ (กล่องที่ระบบวางคืนเองมีตัวบันทึกอยู่แล้ว ไม่เก็บซ้ำ)
	if recordOf[crate] == nil and crate:GetAttribute("CrateRestored") ~= true and crate.Parent ~= nil then
		local record: CrateRecord = { template = crate:Clone(), parent = crate.Parent, current = crate }
		table.insert(records, record)
		recordOf[crate] = record
	end
	if crate:GetAttribute("CrateConnected") == true then
		return
	end
	crate:SetAttribute("CrateConnected", true)
	-- สุขภาพกล่อง 50 หน่วย (โดนความเสียหายครบ = ประทัดในกล่องระเบิดตามสต็อกที่เหลือ · Combat อ่านค่านี้)
	CollectionService:AddTag(crate, "AmmoCrate")
	if crate:GetAttribute("CrateHealth") == nil then
		crate:SetAttribute("CrateHealth", 50)
	end
	-- สต็อกประทัดในกล่อง: เริ่มเต็ม MAX_STOCK ลูก · เติมให้ผู้เล่นแล้วลดลงตามจำนวนที่ให้
	if crate:GetAttribute("CrateStock") == nil then
		crate:SetAttribute("CrateStock", MAX_STOCK)
	end

	-- ป้ายตัวหนังสือบอกจำนวนประทัดในกล่อง ลอยเหนือกล่องไม่เกิน 2 หน่วย (กล่องสูง 4 ระยะ 2 = ชิดขอบบนพอดี)
	local billboard = crate:FindFirstChild("StockLabel")
	if billboard == nil or not billboard:IsA("BillboardGui") then
		billboard = Instance.new("BillboardGui")
		billboard.Name = "StockLabel"
		billboard.Size = UDim2.fromScale(4, 1.6)
		billboard.StudsOffset = Vector3.new(0, 2, 0)
		billboard.AlwaysOnTop = true
		billboard.MaxDistance = 80
		local label = Instance.new("TextLabel")
		label.Name = "Label"
		label.Size = UDim2.fromScale(1, 1)
		label.BackgroundTransparency = 1
		label.TextScaled = true
		label.Font = Enum.Font.GothamBold
		label.TextColor3 = Color3.fromRGB(255, 235, 130)
		label.TextStrokeTransparency = 0.2
		label.Parent = billboard
		billboard.Parent = crate
	end
	local label = billboard and billboard:FindFirstChild("Label")
	local function updateLabel()
		if label == nil or not label:IsA("TextLabel") then
			return
		end
		local stock = crate:GetAttribute("CrateStock")
		local n = if type(stock) == "number" then math.floor(stock) else 0
		if n <= 0 then
			label.Text = "ประทัดหมด"
			label.TextColor3 = Color3.fromRGB(255, 120, 120)
		else
			label.Text = "ประทัด " .. n .. "/" .. MAX_STOCK
			label.TextColor3 = Color3.fromRGB(255, 235, 130)
		end
	end
	crate:GetAttributeChangedSignal("CrateStock"):Connect(updateLabel)
	updateLabel()

	crate.Touched:Connect(function(otherPart: BasePart)
		local character = otherPart.Parent
		if character == nil then
			return
		end
		local humanoid = character:FindFirstChildOfClass("Humanoid")
		if humanoid == nil or humanoid.Health <= 0 then
			return
		end
		local player = Players:GetPlayerFromCharacter(character)
		if player == nil then
			return
		end
		local now = os.clock()
		if now - (lastRefill[player] or 0) < COOLDOWN_SECONDS then
			return
		end
		-- เติมจากสต็อกกล่อง: ได้เท่าไหร่สต็อกลดตาม · กล่องหมดหรือผู้เล่นถือครบ = ไม่เสียคูลดาวน์
		local ok, given = pcall(function()
			return Combat.refillFromCrate(player, crate)
		end)
		if not ok then
			warn("[AmmoCrates] เติมประทัดล้มเหลว:", given)
			return
		end
		if given > 0 then
			lastRefill[player] = now
		end
	end)
end

-- เริ่มภารกิจใหม่: วางกล่องสภาพใหม่คืนทุกกล่อง (กล่องที่ยังอยู่ถูกแทนที่ · กล่องที่แตกไปแล้วกลับมา)
local function restoreCrates()
	for _, record in records do
		local old = record.current
		if old ~= nil then
			recordOf[old] = nil
			if old.Parent ~= nil then
				old:Destroy()
			end
		end
		if record.parent.Parent ~= nil then
			local fresh = record.template:Clone()
			fresh:SetAttribute("CrateRestored", true)
			record.current = fresh
			recordOf[fresh] = record
			fresh.Parent = record.parent -- DescendantAdded ผูกกล่องใหม่ให้เอง
		end
	end
end

Mission.PhaseChanged:Connect(function(newPhase: string)
	if newPhase == "Launching" then
		local ok, err = pcall(restoreCrates)
		if not ok then
			warn("[AmmoCrates] วางกล่องคืนไม่สำเร็จ:", err)
		end
	end
end)

local function setupFolder(folder: Instance)
	for _, child in folder:GetChildren() do
		setupCrate(child)
	end
	folder.DescendantAdded:Connect(setupCrate)
end

local mapObjects = workspace:FindFirstChild("MapObjects")
local crates = mapObjects and mapObjects:FindFirstChild("AmmoCrates")
if crates ~= nil then
	setupFolder(crates)
else
	warn(
		"[AmmoCrates] ไม่พบ Workspace.MapObjects.AmmoCrates — จะผูกกล่องที่เพิ่มเข้ามาภายหลัง"
	)
	-- เผื่อโฟลเดอร์ถูกสร้างภายหลัง
	if mapObjects ~= nil then
		mapObjects.DescendantAdded:Connect(function(descendant: Instance)
			if descendant.Name == "AmmoCrates" then
				setupFolder(descendant)
			end
		end)
	end
end

Players.PlayerRemoving:Connect(function(player: Player)
	lastRefill[player] = nil
end)
