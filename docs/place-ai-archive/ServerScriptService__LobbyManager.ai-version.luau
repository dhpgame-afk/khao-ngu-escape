--[[
	LobbyManager: สคริปต์เซิร์ฟเวอร์จัดการห้องรอ
	- อัปเดตสถานะห้องรอ + นับถอยหลัง ส่งไปทุกไคลเอนต์ผ่าน RemoteEvent
	- รับ action จากผู้เล่น (เช่น กดปุ่มเริ่มเกม)
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local remotes = ReplicatedStorage:FindFirstChild("LobbyRemotes")
if not remotes then return end
local LobbyStatus = remotes:FindFirstChild("LobbyStatus")
local PlayerAction = remotes:FindFirstChild("PlayerAction")

-- ค่าตั้งค่าห้องรอ (แก้ได้ตามต้องการ)
local MIN_PLAYERS = 1        -- จำนวนผู้เล่นขั้นต่ำเพื่อเริ่มนับถอยหลัง
local COUNTDOWN_TIME = 15    -- วินาทีนับถอยหลังก่อนเริ่มเกม
local ROUND_HOLD = 5        -- วินาทีแสดง "เริ่มเกม!" ก่อนวนกลับไปรอรอบใหม่

local function broadcast(statusText, secondsLeft)
	if LobbyStatus then
		LobbyStatus:FireAllClients(statusText, secondsLeft)
	end
	-- อัปเดตจอสถานะบนกำแพงห้องรอ (เซิร์ฟเวอร์อัปเดตเอง ทุกคนเห็นพร้อมกัน)
	local statusScreen = workspace:FindFirstChild("Lobby")
		and workspace.Lobby:FindFirstChild("StatusScreen")
	if statusScreen then
		local surface = statusScreen:FindFirstChild("StatusScreenSurface")
		if surface then
			local st = surface:FindFirstChild("StatusText")
			local cd = surface:FindFirstChild("CountdownText")
			if st then st.Text = statusText or "" end
			if cd then cd.Text = secondsLeft and tostring(secondsLeft) or "" end
		end
	end
end

-- อัปเดตรายชื่อผู้เล่นบนจอกำแพง
local function refreshWallPlayerList()
	local statusScreen = workspace:FindFirstChild("Lobby")
		and workspace.Lobby:FindFirstChild("StatusScreen")
	local surface = statusScreen and statusScreen:FindFirstChild("StatusScreenSurface")
	local scroll = surface and surface:FindFirstChild("PlayerScroll")
	local countLabel = surface and surface:FindFirstChild("CountLabel")
	if not scroll then return end
	for _, child in scroll:GetChildren() do
		if child:IsA("TextLabel") then child:Destroy() end
	end
	for _, otherPlayer in Players:GetPlayers() do
		local entry = Instance.new("TextLabel")
		entry.Size = UDim2.new(1, 0, 0, 70)
		entry.BackgroundTransparency = 0.3
		entry.BackgroundColor3 = Color3.fromRGB(139, 98, 62)
		entry.BorderSizePixel = 0
		entry.Text = "🌿 " .. otherPlayer.Name
		entry.TextColor3 = Color3.fromRGB(242, 230, 200)
		entry.Font = Enum.Font.GothamMedium
		entry.TextSize = 44
		entry.Parent = scroll
	end
	if countLabel then
		countLabel.Text = "ผู้เล่น: " .. #Players:GetPlayers()
	end
end

Players.PlayerAdded:Connect(refreshWallPlayerList)
Players.PlayerRemoving:Connect(refreshWallPlayerList)
refreshWallPlayerList()

-- ผู้เล่นกดปุ่ม "เริ่มเกม" บนเมนู (รองรับไว้ก่อน ยังไม่มีรอบเกมจริง)
PlayerAction.OnServerEvent:Connect(function(player, action)
	if action == "StartGame" then
		broadcast(player.Name .. " ต้องการเริ่มเกม!", nil)
	elseif action == "Quit" then
		-- ออกจากเกม (ไคลเอนต์จะจัดการฝั่งตัวเอง ที่นี่แค่ log)
		print(player.Name .. " กดออกจากเกม")
	end
end)

-- ลูปหลัก: รอผู้เล่น -> นับถอยหลัง -> แสดงเริ่มเกม -> วนซ้ำ
while true do
	-- รอผู้เล่น
	while #Players:GetPlayers() < MIN_PLAYERS do
		broadcast("กำลังรอผู้เล่น... (ต้องมีอย่างน้อย " .. MIN_PLAYERS .. " คน)", nil)
		task.wait(1)
	end

	-- นับถอยหลัง
	for i = COUNTDOWN_TIME, 1, -1 do
		broadcast("เริ่มเกมใน...", i)
		task.wait(1)
		-- ถ้าผู้เล่นหายระหว่างนับ ให้กลับไปรอใหม่
		if #Players:GetPlayers() < MIN_PLAYERS then
			break
		end
	end

	-- ถ้ายังมีผู้เล่นพอ แสดงว่าเริ่มเกม
	if #Players:GetPlayers() >= MIN_PLAYERS then
		broadcast("เริ่มเกม!", nil)
		task.wait(ROUND_HOLD)
	end
end