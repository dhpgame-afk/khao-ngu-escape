--!strict
-- LobbyManager: จอสถานะบนกำแพงห้องรอ + รายชื่อผู้เล่น + ปุ่ม "ออก" ของเมนูหลัก
-- (เดิมเป็นสคริปต์ของผู้ช่วย AI ที่นับถอยหลังปลอม 15 วิวนไปเรื่อย ๆ — เปลี่ยนมาโชว์สถานะจริงจาก Mission แทน)
-- - เซิร์ฟเวอร์อัปเดตจอบนกำแพงเอง ทุกคนเห็นตรงกัน · client รับข้อความเดียวกันผ่าน LobbyStatus
-- - client ส่งได้แค่ action "Quit" (ตรวจชนิด + จำกัดความถี่) → เตะตัวเองออกจากเกม (ข้อมูลเซฟตอนออกตามปกติ)

local Players = game:GetService("Players")
local Workspace = game:GetService("Workspace")

local Server = script.Parent:WaitForChild("Server")
local Mission = require(Server:WaitForChild("Mission"))
local RateLimit = require(Server:WaitForChild("RateLimit"))
local Remotes = require(Server:WaitForChild("Remotes"))

local REFRESH_SECONDS = 1 -- ทบทวนสถานะห้องรอทุกกี่วินาที
local QUIT_MIN_INTERVAL_SECONDS = 2
local QUIT_MESSAGE = "ออกจากเกมแล้ว — แล้วพบกันใหม่!"

local lobbyStatus = Remotes.lobbyRemote("RemoteEvent", "LobbyStatus") :: RemoteEvent
local playerAction = Remotes.lobbyRemote("RemoteEvent", "PlayerAction") :: RemoteEvent

-- ข้อความสถานะจากช่วงภารกิจจริง (ห้องรอ → ยิงหนังสติ๊ก → ภารกิจ → บั้งไฟ → สรุปผล)
local function describeStatus(): (string, string)
	local phase, readyCount, total, secondsLeft = Mission.getLobbySummary()
	if phase == "Lobby" then
		if total == 0 then
			return "กำลังรอผู้เล่น...", ""
		end
		local text = "พร้อมแล้ว " .. readyCount .. "/" .. total .. " คน"
		if secondsLeft > 0 then
			return "ยิงหนังสติ๊กใน...", tostring(secondsLeft)
		end
		return text, ""
	elseif phase == "Launching" then
		return "กำลังยิงหนังสติ๊ก!", ""
	elseif phase == "InMission" then
		return "ภารกิจกำลังดำเนินอยู่", ""
	elseif phase == "Rocket" then
		return "บั้งไฟกำลังนับถอยหลัง!", ""
	end
	return "สรุปผลภารกิจ", ""
end

local function findStatusSurface(): Instance?
	local lobby = Workspace:FindFirstChild("Lobby")
	local screen = lobby and lobby:FindFirstChild("StatusScreen")
	return screen and screen:FindFirstChild("StatusScreenSurface")
end

local function setWallStatus(statusText: string, countdownText: string)
	local surface = findStatusSurface()
	if surface == nil then
		return
	end
	local statusLabel = surface:FindFirstChild("StatusText")
	local countdownLabel = surface:FindFirstChild("CountdownText")
	if statusLabel ~= nil and statusLabel:IsA("TextLabel") then
		statusLabel.Text = statusText
	end
	if countdownLabel ~= nil and countdownLabel:IsA("TextLabel") then
		countdownLabel.Text = countdownText
	end
end

-- รายชื่อผู้เล่นบนจอกำแพง
local function refreshWallPlayerList()
	local surface = findStatusSurface()
	local scroll = surface and surface:FindFirstChild("PlayerScroll")
	local countLabel = surface and surface:FindFirstChild("CountLabel")
	if scroll == nil then
		return
	end
	for _, child in scroll:GetChildren() do
		if child:IsA("TextLabel") then
			child:Destroy()
		end
	end
	for _, otherPlayer in Players:GetPlayers() do
		local entry = Instance.new("TextLabel")
		entry.Size = UDim2.new(1, 0, 0, 70)
		entry.BackgroundTransparency = 0.3
		entry.BackgroundColor3 = Color3.fromRGB(139, 98, 62)
		entry.BorderSizePixel = 0
		entry.Text = "🌿 " .. otherPlayer.DisplayName
		entry.TextColor3 = Color3.fromRGB(242, 230, 200)
		entry.Font = Enum.Font.GothamMedium
		entry.TextSize = 44
		entry.Parent = scroll
	end
	if countLabel ~= nil and countLabel:IsA("TextLabel") then
		countLabel.Text = "ผู้เล่น: " .. #Players:GetPlayers()
	end
end

Players.PlayerAdded:Connect(refreshWallPlayerList)
Players.PlayerRemoving:Connect(function()
	task.defer(refreshWallPlayerList) -- รอให้คนที่ออกหลุดจาก Players ก่อนนับ
end)
refreshWallPlayerList()

-- action จาก client: รับแค่ "Quit" เท่านั้น (ชนิดอื่น/ค่าแปลก = ทิ้ง)
playerAction.OnServerEvent:Connect(function(player: Player, action: any)
	if action ~= "Quit" then
		return
	end
	if not RateLimit.allow(player, "LobbyQuit", QUIT_MIN_INTERVAL_SECONDS) then
		return
	end
	player:Kick(QUIT_MESSAGE)
end)

-- ลูปหลัก: โชว์สถานะจริงบนกำแพง + ส่งให้ client (ส่งเฉพาะเมื่อข้อความเปลี่ยน) · ครอบ xpcall กันลูปตายเมื่อพังครั้งเดียว
local lastStatus = ""
local lastCountdown = ""
while true do
	local ok, err = xpcall(function()
		local statusText, countdownText = describeStatus()
		if statusText ~= lastStatus or countdownText ~= lastCountdown then
			lastStatus = statusText
			lastCountdown = countdownText
			setWallStatus(statusText, countdownText)
			lobbyStatus:FireAllClients(statusText, if countdownText ~= "" then tonumber(countdownText) else nil)
		end
	end, debug.traceback)
	if not ok then
		warn("[LobbyManager] อัปเดตสถานะห้องรอพลาด:", err)
	end
	task.wait(REFRESH_SECONDS)
end
