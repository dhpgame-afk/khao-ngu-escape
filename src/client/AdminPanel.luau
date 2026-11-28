--!strict
-- AdminPanel: แผงแอดมิน/GM บนจอ (มือถือเป็นหลัก) — client "โง่": ส่งแค่คำสั่ง + ค่า แล้วโชว์ผลที่เซิร์ฟเวอร์ตอบ
-- - ปุ่ม "แอดมิน" โผล่เฉพาะเมื่อเซิร์ฟเวอร์ส่งบทบาทมา (remote AdminState เฉพาะตัว) · สิทธิ์จริงเซิร์ฟเวอร์ตรวจซ้ำทุกคำสั่ง
-- - แท็บ: ผู้เล่น (ดู/แก้ ส่งของ วาร์ป เตะ แบน) · ปลดแบน · จัดการแอดมิน (เฉพาะเจ้าของ)
-- - ปุ่มทุกอันสูง ≥ 44px · กรอบหลักใช้ Scale + UIAspectRatioConstraint · หลบ safe area (ScreenInsets = DeviceSafeInsets)
-- - DisplayOrder 12: เหนือ HUD เกม (10) แต่ใต้เมนูหลัก (LobbyUI ขึ้นเป็น 30 ตอนเมนูเปิด)

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.Shared.Config)

local AdminCfg = Config.Admin

local FONT = Enum.Font.GothamBold
local DARK = Color3.fromRGB(25, 28, 33)
local PANEL = Color3.fromRGB(38, 42, 50)
local ROW = Color3.fromRGB(58, 64, 76)
local ROW_SELECTED = Color3.fromRGB(70, 110, 170)
local WHITE = Color3.fromRGB(255, 255, 255)
local ACCENT = Color3.fromRGB(230, 160, 40)
local GOOD = Color3.fromRGB(120, 220, 130)
local BAD = Color3.fromRGB(255, 130, 120)
local DANGER = Color3.fromRGB(170, 60, 55)

local MIN_TAP = 44 -- ปุ่มต้องสูงอย่างน้อยเท่านี้ (พิกเซล) ให้แตะง่ายบนมือถือ
local ROW_HEIGHT = 48

local AdminPanel = {}

-- ===== ตัวช่วยสร้าง UI =====

local function corner(parent: Instance, radius: number)
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, radius)
	c.Parent = parent
end

local function label(parent: Instance, text: string, size: UDim2, position: UDim2, textSize: number): TextLabel
	local l = Instance.new("TextLabel")
	l.BackgroundTransparency = 1
	l.Font = FONT
	l.Text = text
	l.TextColor3 = WHITE
	l.TextSize = textSize
	l.TextWrapped = true
	l.TextXAlignment = Enum.TextXAlignment.Left
	l.Size = size
	l.Position = position
	l.Parent = parent
	return l
end

local function button(
	parent: Instance,
	text: string,
	size: UDim2,
	position: UDim2,
	color: Color3,
	onClick: () -> ()
): TextButton
	local b = Instance.new("TextButton")
	b.AutoButtonColor = true
	b.BackgroundColor3 = color
	b.Font = FONT
	b.Text = text
	b.TextColor3 = WHITE
	b.TextScaled = true
	b.Size = size
	b.Position = position
	b.Parent = parent
	corner(b, 8)
	local limit = Instance.new("UITextSizeConstraint")
	limit.MaxTextSize = 22
	limit.MinTextSize = 10
	limit.Parent = b
	local pad = Instance.new("UIPadding")
	pad.PaddingLeft = UDim.new(0, 6)
	pad.PaddingRight = UDim.new(0, 6)
	pad.PaddingTop = UDim.new(0, 4)
	pad.PaddingBottom = UDim.new(0, 4)
	pad.Parent = b
	b.Activated:Connect(onClick)
	return b
end

local function scrollList(parent: Instance, size: UDim2, position: UDim2): ScrollingFrame
	local frame = Instance.new("ScrollingFrame")
	frame.BackgroundColor3 = PANEL
	frame.BackgroundTransparency = 0.2
	frame.BorderSizePixel = 0
	frame.ScrollBarThickness = 6
	frame.AutomaticCanvasSize = Enum.AutomaticSize.Y
	frame.CanvasSize = UDim2.new()
	frame.Size = size
	frame.Position = position
	frame.Parent = parent
	corner(frame, 8)
	local layout = Instance.new("UIListLayout")
	layout.Padding = UDim.new(0, 6)
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Parent = frame
	local pad = Instance.new("UIPadding")
	pad.PaddingLeft = UDim.new(0, 6)
	pad.PaddingRight = UDim.new(0, 10)
	pad.PaddingTop = UDim.new(0, 6)
	pad.PaddingBottom = UDim.new(0, 6)
	pad.Parent = frame
	return frame
end

-- แถวสูง ROW_HEIGHT พิกเซล กว้างเต็ม (ใช้ซ้อนปุ่ม/ช่องกรอกด้วยตำแหน่งแบบ Scale)
local function row(parent: Instance, order: number): Frame
	local f = Instance.new("Frame")
	f.BackgroundTransparency = 1
	f.Size = UDim2.new(1, 0, 0, ROW_HEIGHT)
	f.LayoutOrder = order
	f.Parent = parent
	return f
end

local function sectionTitle(parent: Instance, text: string, order: number)
	local l = label(parent, text, UDim2.new(1, 0, 0, 28), UDim2.new(), 20)
	l.TextColor3 = ACCENT
	l.LayoutOrder = order
end

-- ช่องกรอกตัวเลข (รับเฉพาะ 0–9)
local function numberBox(parent: Instance, initial: number, size: UDim2, position: UDim2): TextBox
	local box = Instance.new("TextBox")
	box.BackgroundColor3 = DARK
	box.Font = FONT
	box.TextColor3 = WHITE
	box.TextSize = 20
	box.ClearTextOnFocus = false
	box.Text = tostring(initial)
	box.PlaceholderText = "0"
	box.Size = size
	box.Position = position
	box.Parent = parent
	corner(box, 8)
	box:GetPropertyChangedSignal("Text"):Connect(function()
		local digits = string.gsub(box.Text, "%D", "")
		if #digits > 12 then
			digits = string.sub(digits, 1, 12)
		end
		if digits ~= box.Text then
			box.Text = digits
		end
	end)
	return box
end

local function readNumber(box: TextBox): number
	return tonumber(box.Text) or 0
end

-- ===== ตัวแผง =====

function AdminPanel.start()
	local player = Players.LocalPlayer
	local remotes = ReplicatedStorage:WaitForChild("Remotes")

	task.spawn(function()
		local stateRemote = remotes:WaitForChild("AdminState", 60) :: RemoteEvent?
		local commandRemote = remotes:WaitForChild("AdminCommand", 60) :: RemoteFunction?
		if stateRemote == nil or commandRemote == nil then
			return
		end
		local command: RemoteFunction = commandRemote

		local role = "" -- "" = ไม่ใช่แอดมิน · "owner" · "admin" (เซิร์ฟเวอร์เป็นคนบอก)
		local built = false
		local toggleButton: TextButton? = nil
		local panel: Frame? = nil
		local statusLabel: TextLabel? = nil
		local setTab: (name: string) -> () = function(_: string) end
		local tabButtons: { [string]: TextButton } = {}
		local currentTab = "players"
		local selectedUserId: number? = nil
		local busy = false

		local function isOwner(): boolean
			return role == "owner"
		end

		local function setStatus(text: string, ok: boolean)
			local l = statusLabel
			if l ~= nil then
				l.Text = text
				l.TextColor3 = if ok then GOOD else BAD
			end
		end

		-- ส่งคำสั่ง (กันกดซ้ำระหว่างรอ) แล้วเรียก onDone ด้วยผลลัพธ์ที่เซิร์ฟเวอร์ตอบ
		-- คำสั่งอ่านข้อมูล (list/inspect/listAdmins) ไม่ล็อก busy และไม่โชว์ข้อความสำเร็จ — เรียกซ้อนกับรีเฟรชอัตโนมัติได้
		local QUERY_COMMANDS: { [string]: boolean } = { list = true, inspect = true, listAdmins = true }
		local function run(name: string, args: { [string]: any }, onDone: (({ [string]: any }) -> ())?)
			local isQuery = QUERY_COMMANDS[name] == true
			if busy and not isQuery then
				return
			end
			if not isQuery then
				busy = true
			end
			task.spawn(function()
				local ok, result = pcall(function()
					return command:InvokeServer(name, args)
				end)
				if not isQuery then
					busy = false
				end
				if not ok or type(result) ~= "table" then
					setStatus("ติดต่อเซิร์ฟเวอร์ไม่ได้", false)
					return
				end
				local res = result :: { [string]: any }
				if type(res.message) == "string" and (not isQuery or res.ok ~= true) then
					setStatus(res.message, res.ok == true)
				end
				if onDone ~= nil then
					onDone(res)
				end
			end)
		end

		-- ===== ยืนยันก่อนทำคำสั่งหนัก (แบน) =====
		local confirmFrame: Frame? = nil
		local confirmText: TextLabel? = nil
		local confirmAction: (() -> ())? = nil
		local function askConfirm(message: string, action: () -> ())
			confirmAction = action
			local f = confirmFrame
			local t = confirmText
			if f ~= nil and t ~= nil then
				t.Text = message
				f.Visible = true
			end
		end

		-- ===== หน้า "ผู้เล่น" =====
		local refreshList: () -> () = function() end
		local refreshDetail: () -> () = function() end

		local function buildPlayersPage(page: Frame)
			local list = scrollList(page, UDim2.new(0.34, -4, 1, 0), UDim2.new())
			local detail = scrollList(page, UDim2.new(0.66, -4, 1, 0), UDim2.new(0.34, 4, 0, 0))

			-- รายชื่อผู้เล่น
			local listSignature = ""
			local rowButtons: { [number]: TextButton } = {}
			local function rebuildList(rows: { any })
				local signature = ""
				for _, r in rows do
					signature ..= tostring(r.userId) .. (r.role :: string) .. "|"
				end
				if signature ~= listSignature then
					listSignature = signature
					for _, b in rowButtons do
						b:Destroy()
					end
					table.clear(rowButtons)
					for index, r in rows do
						local userId = r.userId :: number
						local text = r.displayName :: string
						if (r.role :: string) ~= "" then
							text ..= " [" .. (r.role :: string) .. "]"
						end
						local b = button(list, text, UDim2.new(1, 0, 0, ROW_HEIGHT), UDim2.new(), ROW, function()
							selectedUserId = userId
							refreshList()
							refreshDetail()
						end)
						b.LayoutOrder = index
						rowButtons[userId] = b
					end
				end
				for userId, b in rowButtons do
					b.BackgroundColor3 = if userId == selectedUserId then ROW_SELECTED else ROW
				end
			end

			refreshList = function()
				run("list", {}, function(res)
					if res.ok == true and type(res.data) == "table" then
						local rows = res.data :: { any }
						-- ถ้าคนที่เลือกไว้ออกเกมไปแล้ว ยกเลิกการเลือก
						local found = false
						for _, r in rows do
							if r.userId == selectedUserId then
								found = true
							end
						end
						if not found then
							selectedUserId = nil
						end
						rebuildList(rows)
					end
				end)
			end

			-- รายละเอียด + คำสั่ง (สร้างครั้งเดียว แล้วอัปเดตข้อความ เพื่อไม่ล้างสิ่งที่กำลังพิมพ์)
			local order = 0
			local function nextOrder(): number
				order += 1
				return order
			end

			local info = label(
				detail,
				"แตะชื่อผู้เล่นทางซ้ายเพื่อเลือก",
				UDim2.fromScale(1, 0),
				UDim2.new(),
				18
			)
			info.AutomaticSize = Enum.AutomaticSize.Y
			info.LayoutOrder = nextOrder()

			local gunIds: { string } = {}
			for id, def in Config.Guns do
				if id ~= Config.DefaultGunId and def ~= nil then
					table.insert(gunIds, id)
				end
			end
			table.sort(gunIds, function(a, b)
				return Config.Guns[a].price < Config.Guns[b].price
			end)

			local ownedNow: { [string]: boolean } = {}
			local gunToggleButtons: { [string]: TextButton } = {}
			local function updateGunButtons()
				for id, b in gunToggleButtons do
					local name = Config.Guns[id].displayName
					b.Text = name
						.. (
							if ownedNow[id]
								then ": มี (แตะเพื่อเอาออก)"
								else ": ไม่มี (แตะเพื่อให้)"
						)
					b.BackgroundColor3 = if ownedNow[id] then Color3.fromRGB(60, 120, 70) else ROW
				end
			end

			refreshDetail = function()
				local userId = selectedUserId
				if userId == nil then
					info.Text =
						"แตะชื่อผู้เล่นทางซ้ายเพื่อเลือก"
					return
				end
				run("inspect", { userId = userId }, function(res)
					if res.ok ~= true or type(res.data) ~= "table" then
						info.Text = tostring(res.message)
						return
					end
					local d = res.data :: { [string]: any }
					local gunNames: { string } = {}
					table.clear(ownedNow)
					for _, id in d.ownedGuns :: { string } do
						ownedNow[id] = true
						table.insert(gunNames, Config.Guns[id].displayName)
					end
					local roleText = if (d.role :: string) ~= "" then " [" .. (d.role :: string) .. "]" else ""
					info.Text = string.format(
						"%s (@%s)%s\nเงิน: %d · ขนม: %d/%d\nปืน: %s%s",
						d.displayName :: string,
						d.name :: string,
						roleText,
						d.money :: number,
						d.snacks :: number,
						Config.Snacks.MaxStored,
						table.concat(gunNames, ", "),
						if d.saveable == true
							then ""
							else "\n(เซฟข้อมูลคนนี้ไม่ได้ตอนนี้ ส่งของ/แก้ค่าไม่ได้)"
					)
					updateGunButtons()
				end)
			end

			local function afterAction(res: { [string]: any })
				if res.ok == true then
					refreshDetail()
				end
			end

			-- ส่งของ
			sectionTitle(detail, "ส่งของให้ผู้เล่น", nextOrder())
			local function stepperRow(
				actionText: string,
				initial: number,
				step: number,
				maxValue: number,
				onSend: (value: number) -> ()
			): TextBox
				local r = row(detail, nextOrder())
				local box = numberBox(r, initial, UDim2.new(0.3, 0, 1, -4), UDim2.new(0.15, 4, 0, 2))
				button(r, "−", UDim2.new(0.14, 0, 1, -4), UDim2.fromOffset(0, 2), ROW, function()
					box.Text = tostring(math.max(readNumber(box) - step, 0))
				end)
				button(r, "+", UDim2.new(0.14, 0, 1, -4), UDim2.new(0.46, 4, 0, 2), ROW, function()
					box.Text = tostring(math.min(readNumber(box) + step, maxValue))
				end)
				button(
					r,
					actionText,
					UDim2.new(0.38, -4, 1, -4),
					UDim2.new(0.62, 4, 0, 2),
					Color3.fromRGB(60, 120, 70),
					function()
						onSend(readNumber(box))
					end
				)
				return box
			end

			stepperRow(
				"ส่งเงิน",
				AdminCfg.DefaultGiveMoney,
				AdminCfg.MoneyStep,
				AdminCfg.MaxGiveMoney,
				function(value)
					if selectedUserId == nil then
						setStatus("เลือกผู้เล่นก่อน", false)
						return
					end
					run("give", { userId = selectedUserId, kind = "money", amount = value }, afterAction)
				end
			)
			stepperRow("ส่งขนม", 1, 1, AdminCfg.MaxGiveSnacks, function(value)
				if selectedUserId == nil then
					setStatus("เลือกผู้เล่นก่อน", false)
					return
				end
				run("give", { userId = selectedUserId, kind = "snacks", amount = value }, afterAction)
			end)

			-- แก้ค่า (ตั้งค่าใหม่)
			sectionTitle(
				detail,
				"ตั้งค่าใหม่ (เช่น รีเซ็ตคนโกง)",
				nextOrder()
			)
			stepperRow("ตั้งเงิน", 0, AdminCfg.MoneyStep, AdminCfg.MaxSetMoney, function(value)
				if selectedUserId == nil then
					setStatus("เลือกผู้เล่นก่อน", false)
					return
				end
				run("set", { userId = selectedUserId, money = value }, afterAction)
			end)
			stepperRow("ตั้งขนม", 0, 1, Config.Snacks.MaxStored, function(value)
				if selectedUserId == nil then
					setStatus("เลือกผู้เล่นก่อน", false)
					return
				end
				run("set", { userId = selectedUserId, snacks = value }, afterAction)
			end)

			-- ปืน: แตะสลับมี/ไม่มี (ปืนพกฟรีมีเสมอ)
			sectionTitle(detail, "ปืน (แตะเพื่อให้/เอาออก)", nextOrder())
			for _, id in gunIds do
				local r = row(detail, nextOrder())
				local b = button(
					r,
					Config.Guns[id].displayName,
					UDim2.new(1, 0, 1, -4),
					UDim2.fromOffset(0, 2),
					ROW,
					function()
						if selectedUserId == nil then
							setStatus("เลือกผู้เล่นก่อน", false)
							return
						end
						local guns: { string } = {}
						for otherId in ownedNow do
							if otherId ~= id then
								table.insert(guns, otherId)
							end
						end
						if not ownedNow[id] then
							table.insert(guns, id)
						end
						run("set", { userId = selectedUserId, guns = guns }, afterAction)
					end
				)
				gunToggleButtons[id] = b
			end

			-- วาร์ป
			sectionTitle(detail, "วาร์ป", nextOrder())
			local warpRow = row(detail, nextOrder())
			button(warpRow, "ไปหาเขา", UDim2.new(0.5, -4, 1, -4), UDim2.fromOffset(0, 2), ROW, function()
				if selectedUserId == nil then
					setStatus("เลือกผู้เล่นก่อน", false)
					return
				end
				run("goto", { userId = selectedUserId }, nil)
			end)
			button(
				warpRow,
				"ดึงเขามาหา",
				UDim2.new(0.5, -4, 1, -4),
				UDim2.new(0.5, 4, 0, 2),
				ROW,
				function()
					if selectedUserId == nil then
						setStatus("เลือกผู้เล่นก่อน", false)
						return
					end
					run("bring", { userId = selectedUserId }, nil)
				end
			)

			-- เตะ / แบน
			sectionTitle(detail, "ลงโทษ", nextOrder())
			local reasonRow = row(detail, nextOrder())
			local reasonBox = Instance.new("TextBox")
			reasonBox.BackgroundColor3 = DARK
			reasonBox.Font = FONT
			reasonBox.TextColor3 = WHITE
			reasonBox.TextSize = 18
			reasonBox.ClearTextOnFocus = false
			reasonBox.Text = ""
			reasonBox.PlaceholderText = "เหตุผล (ไม่ใส่ก็ได้)"
			reasonBox.Size = UDim2.new(1, 0, 1, -4)
			reasonBox.Position = UDim2.fromOffset(0, 2)
			reasonBox.Parent = reasonRow
			corner(reasonBox, 8)
			reasonBox:GetPropertyChangedSignal("Text"):Connect(function()
				if
					utf8.len(reasonBox.Text) ~= nil
					and (utf8.len(reasonBox.Text) :: number) > AdminCfg.ReasonMaxChars
				then
					local cut = utf8.offset(reasonBox.Text, AdminCfg.ReasonMaxChars + 1)
					if cut ~= nil then
						reasonBox.Text = string.sub(reasonBox.Text, 1, cut - 1)
					end
				end
			end)

			local function punishRow(leftText: string, leftAction: () -> (), rightText: string, rightAction: () -> ())
				local r = row(detail, nextOrder())
				button(r, leftText, UDim2.new(0.5, -4, 1, -4), UDim2.fromOffset(0, 2), DANGER, leftAction)
				button(r, rightText, UDim2.new(0.5, -4, 1, -4), UDim2.new(0.5, 4, 0, 2), DANGER, rightAction)
			end
			local function requireSelected(): number?
				if selectedUserId == nil then
					setStatus("เลือกผู้เล่นก่อน", false)
				end
				return selectedUserId
			end
			local function banAction(durationKey: string, text: string): () -> ()
				return function()
					local userId = requireSelected()
					if userId == nil then
						return
					end
					askConfirm("ยืนยัน" .. text .. "ผู้เล่นคนนี้?", function()
						run("ban", { userId = userId, duration = durationKey, reason = reasonBox.Text }, function()
							refreshList()
						end)
					end)
				end
			end
			punishRow("เตะ", function()
				local userId = requireSelected()
				if userId == nil then
					return
				end
				run("kick", { userId = userId, reason = reasonBox.Text }, function()
					refreshList()
				end)
			end, "แบน 1 วัน", banAction("1d", "แบน 1 วัน"))
			punishRow(
				"แบน 7 วัน",
				banAction("7d", "แบน 7 วัน"),
				"แบนถาวร",
				banAction("perm", "แบนถาวร")
			)
		end

		-- ===== หน้า "ปลดแบน" =====
		local function buildUnbanPage(page: Frame)
			local box = scrollList(page, UDim2.fromScale(1, 1), UDim2.new())
			local text = label(
				box,
				"ใส่ UserId ของคนที่ถูกแบน แล้วกด ปลดแบน",
				UDim2.fromScale(1, 0),
				UDim2.new(),
				18
			)
			text.AutomaticSize = Enum.AutomaticSize.Y
			text.LayoutOrder = 1
			local r = row(box, 2)
			local idBox = numberBox(r, 0, UDim2.new(0.6, -4, 1, -4), UDim2.fromOffset(0, 2))
			idBox.Text = ""
			idBox.PlaceholderText = "UserId"
			button(
				r,
				"ปลดแบน",
				UDim2.new(0.4, -4, 1, -4),
				UDim2.new(0.6, 4, 0, 2),
				Color3.fromRGB(60, 120, 70),
				function()
					local userId = readNumber(idBox)
					if userId < 1 then
						setStatus("ใส่ UserId ก่อน", false)
						return
					end
					run("unban", { userId = userId }, nil)
				end
			)
		end

		-- ===== หน้า "จัดการแอดมิน" (เจ้าของ) =====
		local refreshAdmins: () -> () = function() end
		local function buildAdminsPage(page: Frame)
			local box = scrollList(page, UDim2.fromScale(1, 1), UDim2.new())
			local dynamic: { Instance } = {}
			local nameBox: TextBox? = nil

			local function addByArgs(args: { [string]: any })
				run("addAdmin", args, function()
					refreshAdmins()
				end)
			end

			refreshAdmins = function()
				run("listAdmins", {}, function(adminsRes)
					run("list", {}, function(playersRes)
						for _, inst in dynamic do
							inst:Destroy()
						end
						table.clear(dynamic)
						local order = 0
						local function add(inst: Instance)
							order += 1
							local anyInst: any = inst
							anyInst.LayoutOrder = order
							table.insert(dynamic, inst)
						end

						local t1 = label(
							box,
							"แต่งตั้งจากผู้เล่นในเซิร์ฟเวอร์ (แตะชื่อ)",
							UDim2.new(1, 0, 0, 28),
							UDim2.new(),
							20
						)
						t1.TextColor3 = ACCENT
						add(t1)
						local adminIds: { [number]: boolean } = {}
						if adminsRes.ok == true and type(adminsRes.data) == "table" then
							for _, a in adminsRes.data :: { any } do
								adminIds[a.userId :: number] = true
							end
						end
						if playersRes.ok == true and type(playersRes.data) == "table" then
							for _, p in playersRes.data :: { any } do
								if (p.role :: string) == "" and not adminIds[p.userId :: number] then
									local r = row(box, 0)
									button(
										r,
										"แต่งตั้ง " .. (p.displayName :: string),
										UDim2.new(1, 0, 1, -4),
										UDim2.fromOffset(0, 2),
										ROW,
										function()
											addByArgs({ userId = p.userId })
										end
									)
									add(r)
								end
							end
						end

						local t2 = label(
							box,
							"แต่งตั้งด้วยชื่อผู้ใช้ หรือ UserId",
							UDim2.new(1, 0, 0, 28),
							UDim2.new(),
							20
						)
						t2.TextColor3 = ACCENT
						add(t2)
						local inputRow = row(box, 0)
						local input = Instance.new("TextBox")
						input.BackgroundColor3 = DARK
						input.Font = FONT
						input.TextColor3 = WHITE
						input.TextSize = 18
						input.ClearTextOnFocus = false
						input.Text = if nameBox ~= nil then (nameBox :: TextBox).Text else ""
						input.PlaceholderText = "ชื่อผู้ใช้ / UserId"
						input.Size = UDim2.new(0.6, -4, 1, -4)
						input.Position = UDim2.fromOffset(0, 2)
						input.Parent = inputRow
						corner(input, 8)
						nameBox = input
						button(
							inputRow,
							"แต่งตั้ง",
							UDim2.new(0.4, -4, 1, -4),
							UDim2.new(0.6, 4, 0, 2),
							Color3.fromRGB(60, 120, 70),
							function()
								if #input.Text < 1 then
									setStatus(
										"ใส่ชื่อผู้ใช้หรือ UserId ก่อน",
										false
									)
									return
								end
								addByArgs({ name = input.Text })
							end
						)
						add(inputRow)

						local t3 = label(
							box,
							"แอดมินปัจจุบัน",
							UDim2.new(1, 0, 0, 28),
							UDim2.new(),
							20
						)
						t3.TextColor3 = ACCENT
						add(t3)
						if adminsRes.ok == true and type(adminsRes.data) == "table" then
							local admins = adminsRes.data :: { any }
							if #admins == 0 then
								local none =
									label(box, "(ยังไม่มี)", UDim2.new(1, 0, 0, 28), UDim2.new(), 18)
								add(none)
							end
							for _, a in admins do
								local r = row(box, 0)
								label(r, a.name :: string, UDim2.fromScale(0.62, 1), UDim2.fromOffset(4, 0), 18)
								if a.preset == true then
									label(
										r,
										"ตั้งไว้ใน Config",
										UDim2.new(0.38, -4, 1, 0),
										UDim2.fromScale(0.62, 0),
										14
									)
								else
									button(
										r,
										"ถอด",
										UDim2.new(0.34, -4, 1, -4),
										UDim2.new(0.66, 4, 0, 2),
										DANGER,
										function()
											run("removeAdmin", { userId = a.userId }, function()
												refreshAdmins()
											end)
										end
									)
								end
								add(r)
							end
						end
					end)
				end)
			end
		end

		-- ===== สร้างหน้าต่างทั้งหมด (ครั้งแรกที่รู้ว่าเป็นแอดมิน) =====
		local function build()
			built = true
			local g = Instance.new("ScreenGui")
			g.Name = "AdminPanel"
			g.ResetOnSpawn = false
			g.DisplayOrder = 12
			g.IgnoreGuiInset = false
			g.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets
			g.Parent = player:WaitForChild("PlayerGui")

			-- ปุ่มเปิด/ปิดแผง (ซ้ายกลางจอ ใต้ปุ่ม "ปรับปุ่ม" ไม่ชนปุ่มเกม)
			local toggle = Instance.new("TextButton")
			toggle.Name = "AdminToggle"
			toggle.AnchorPoint = Vector2.new(0.5, 0.5)
			toggle.Position = UDim2.fromScale(0.06, 0.46)
			toggle.Size = UDim2.fromScale(0.13, 0.13)
			toggle.BackgroundColor3 = DARK
			toggle.BackgroundTransparency = 0.25
			toggle.Font = FONT
			toggle.Text = "แอดมิน"
			toggle.TextColor3 = ACCENT
			toggle.TextScaled = true
			toggle.Parent = g
			corner(toggle, 12)
			local toggleLimit = Instance.new("UISizeConstraint")
			toggleLimit.MinSize = Vector2.new(MIN_TAP, MIN_TAP)
			toggleLimit.MaxSize = Vector2.new(90, 90)
			toggleLimit.Parent = toggle
			local toggleRatio = Instance.new("UIAspectRatioConstraint")
			toggleRatio.AspectRatio = 1
			toggleRatio.Parent = toggle
			local togglePad = Instance.new("UIPadding")
			togglePad.PaddingLeft = UDim.new(0.08, 0)
			togglePad.PaddingRight = UDim.new(0.08, 0)
			togglePad.PaddingTop = UDim.new(0.25, 0)
			togglePad.PaddingBottom = UDim.new(0.25, 0)
			togglePad.Parent = toggle
			toggleButton = toggle

			-- กรอบหลัก
			local p = Instance.new("Frame")
			p.Name = "Panel"
			p.AnchorPoint = Vector2.new(0.5, 0.5)
			p.Position = UDim2.fromScale(0.5, 0.5)
			p.Size = UDim2.fromScale(0.94, 0.9)
			p.BackgroundColor3 = DARK
			p.BackgroundTransparency = 0.05
			p.Visible = false
			p.Active = true -- กันนิ้วทะลุไปโดนปุ่มเกมด้านหลัง
			p.Parent = g
			corner(p, 12)
			local panelRatio = Instance.new("UIAspectRatioConstraint")
			panelRatio.AspectRatio = 1.7
			panelRatio.AspectType = Enum.AspectType.FitWithinMaxSize
			panelRatio.Parent = p
			local panelLimit = Instance.new("UISizeConstraint")
			panelLimit.MaxSize = Vector2.new(820, 520)
			panelLimit.Parent = p
			panel = p

			-- แถบหัว: ชื่อ + ปิด
			local titleLabel =
				label(p, "แผงแอดมิน", UDim2.new(1, -140, 0, MIN_TAP), UDim2.fromOffset(12, 0), 22)
			titleLabel.Name = "Title"
			titleLabel.TextYAlignment = Enum.TextYAlignment.Center
			button(p, "ปิด", UDim2.fromOffset(100, MIN_TAP - 6), UDim2.new(1, -108, 0, 3), DANGER, function()
				p.Visible = false
			end)

			-- แท็บ
			local tabs = Instance.new("Frame")
			tabs.BackgroundTransparency = 1
			tabs.Size = UDim2.new(1, -16, 0, MIN_TAP)
			tabs.Position = UDim2.fromOffset(8, MIN_TAP + 2)
			tabs.Parent = p

			-- พื้นที่เนื้อหา + แถบสถานะ
			local body = Instance.new("Frame")
			body.BackgroundTransparency = 1
			body.Size = UDim2.new(1, -16, 1, -(MIN_TAP * 2 + 2 + 36))
			body.Position = UDim2.fromOffset(8, MIN_TAP * 2 + 6)
			body.Parent = p

			local status = label(p, "", UDim2.new(1, -16, 0, 30), UDim2.new(0, 8, 1, -34), 16)
			status.TextYAlignment = Enum.TextYAlignment.Center
			statusLabel = status

			local pages: { [string]: Frame } = {}
			local function makePage(name: string): Frame
				local f = Instance.new("Frame")
				f.Name = name
				f.BackgroundTransparency = 1
				f.Size = UDim2.fromScale(1, 1)
				f.Visible = false
				f.Parent = body
				pages[name] = f
				return f
			end
			buildPlayersPage(makePage("players"))
			buildUnbanPage(makePage("unban"))
			buildAdminsPage(makePage("admins"))

			local tabDefs = {
				{ key = "players", text = "ผู้เล่น" },
				{ key = "unban", text = "ปลดแบน" },
				{ key = "admins", text = "จัดการแอดมิน" },
			}
			for index, def in tabDefs do
				local tb = button(
					tabs,
					def.text,
					UDim2.new(0.33, -4, 1, -4),
					UDim2.new((index - 1) * 0.335, 0, 0, 2),
					ROW,
					function()
						setTab(def.key)
					end
				)
				tabButtons[def.key] = tb
			end

			setTab = function(name: string)
				if name == "admins" and not isOwner() then
					return
				end
				currentTab = name
				for key, page in pages do
					page.Visible = key == name
				end
				for key, tb in tabButtons do
					tb.BackgroundColor3 = if key == name then ROW_SELECTED else ROW
				end
				if name == "players" then
					refreshList()
					refreshDetail()
				elseif name == "admins" then
					refreshAdmins()
				end
			end

			-- กล่องยืนยัน
			local cf = Instance.new("Frame")
			cf.AnchorPoint = Vector2.new(0.5, 0.5)
			cf.Position = UDim2.fromScale(0.5, 0.5)
			cf.Size = UDim2.fromScale(0.7, 0.5)
			cf.BackgroundColor3 = PANEL
			cf.Visible = false
			cf.Active = true
			cf.ZIndex = 20
			cf.Parent = p
			corner(cf, 12)
			local cText = label(cf, "", UDim2.new(1, -24, 1, -(MIN_TAP + 24)), UDim2.fromOffset(12, 8), 22)
			cText.ZIndex = 21
			cText.TextXAlignment = Enum.TextXAlignment.Center
			local yes = button(
				cf,
				"ยืนยัน",
				UDim2.new(0.5, -16, 0, MIN_TAP),
				UDim2.new(0, 10, 1, -(MIN_TAP + 8)),
				DANGER,
				function()
					cf.Visible = false
					local action = confirmAction
					confirmAction = nil
					if action ~= nil then
						action()
					end
				end
			)
			yes.ZIndex = 21
			local no = button(
				cf,
				"ยกเลิก",
				UDim2.new(0.5, -16, 0, MIN_TAP),
				UDim2.new(0.5, 6, 1, -(MIN_TAP + 8)),
				ROW,
				function()
					cf.Visible = false
					confirmAction = nil
				end
			)
			no.ZIndex = 21
			confirmFrame = cf
			confirmText = cText

			toggle.Activated:Connect(function()
				p.Visible = not p.Visible
				if p.Visible then
					tabButtons["admins"].Visible = isOwner()
					setTab(if currentTab == "admins" and not isOwner() then "players" else currentTab)
				end
			end)

			-- รีเฟรชรายชื่อ/รายละเอียดเป็นระยะตอนเปิดแผงที่หน้า "ผู้เล่น" (ผู้เล่นเข้า-ออก เงินเปลี่ยน)
			task.spawn(function()
				while g.Parent ~= nil do
					task.wait(AdminCfg.ListRefreshSeconds)
					if p.Visible and currentTab == "players" then
						refreshList()
						refreshDetail()
					end
				end
			end)
		end

		local function applyRole(newRole: string)
			role = newRole
			if role == "" then
				if panel ~= nil then
					(panel :: Frame).Visible = false
				end
				if toggleButton ~= nil then
					(toggleButton :: TextButton).Visible = false
				end
				return
			end
			if not built then
				build()
			end
			if toggleButton ~= nil then
				(toggleButton :: TextButton).Visible = true
			end
			local adminsTab = tabButtons["admins"]
			if adminsTab ~= nil then
				adminsTab.Visible = isOwner()
			end
			if not isOwner() and currentTab == "admins" then
				setTab("players")
			end
		end

		stateRemote.OnClientEvent:Connect(function(newRole: any)
			applyRole(if type(newRole) == "string" then newRole else "")
		end)
		-- ถามบทบาทตอนเริ่ม (กันพลาดอีเวนต์ที่เซิร์ฟเวอร์ยิงก่อน client ต่อสาย) · ไม่ใช่แอดมิน = ได้ค่าว่าง ปุ่มไม่โผล่
		local okRole, roleResult = pcall(function()
			return command:InvokeServer("role", {})
		end)
		if okRole and type(roleResult) == "table" and type((roleResult :: any).data) == "string" then
			applyRole((roleResult :: any).data)
		end
	end)
end

return AdminPanel
