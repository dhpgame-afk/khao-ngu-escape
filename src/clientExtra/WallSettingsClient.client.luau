--!nonstrict
--[[
	WallSettingsClient: จอตั้งค่าบนกำแพงห้องรอ (SurfaceGui)
	- ปุ่ม − / + ปรับระดับเสียง
	- ปุ่มซ่อน HUD
	- ปุ่มบันทึก (เซฟผ่าน DataStore เหมือนเดิม)
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")
local screenGui = playerGui:WaitForChild("LobbyUI")
local hud = screenGui:WaitForChild("HUD")

local remotes = ReplicatedStorage:WaitForChild("LobbyRemotes", 10)
local SaveSettings = remotes and remotes:FindFirstChild("SaveSettings")
local GetSettings = remotes and remotes:FindFirstChild("GetSettings")

-- รอจอตั้งค่าบนกำแพง
-- (ไม่เจอห้องรอ/จอตั้งค่าภายใน 15 วิ = ข้าม ไม่ค้างรอตลอดไป)
local lobbyModel = workspace:WaitForChild("Lobby", 15)
local settingsScreen = lobbyModel and lobbyModel:WaitForChild("SettingsScreen", 15)
local surface = settingsScreen and settingsScreen:WaitForChild("SettingsScreenSurface", 15)
if not surface then
	return
end

local volumeValue = surface:FindFirstChild("VolumeValue")
local hideBtn = surface:FindFirstChild("HideUIBtn")
local saveBtn = surface:FindFirstChild("SaveBtn")
local volDown = surface:FindFirstChild("VolDown")
local volUp = surface:FindFirstChild("VolUp")

local currentSettings = { volume = 0.7, hideUI = false }

-- ส่งค่าตั้งค่าไปเซิร์ฟเวอร์แบบ debounce: ขยับสไลเดอร์/กดปุ่มรัว ๆ แล้วส่ง "ค่าสุดท้าย" ครั้งเดียว (เซิร์ฟเวอร์จำกัดความถี่ ถ้าส่งถี่จะถูกทิ้ง)
local SAVE_DEBOUNCE_SECONDS = 0.7
local saveToken = 0
local function queueSave(immediate)
	saveToken += 1
	local token = saveToken
	task.delay(if immediate then 0 else SAVE_DEBOUNCE_SECONDS, function()
		if token == saveToken and SaveSettings then
			SaveSettings:FireServer(currentSettings)
		end
	end)
end

local function refreshUI()
	if volumeValue then
		volumeValue.Text = math.floor(currentSettings.volume * 100 + 0.5) .. "%"
	end
	if hideBtn then
		hideBtn.Text = currentSettings.hideUI and "🙈 ซ่อนแถบ HUD: เปิด"
			or "🙈 ซ่อนแถบ HUD: ปิด"
		hideBtn.BackgroundColor3 = currentSettings.hideUI and Color3.fromRGB(74, 130, 64)
			or Color3.fromRGB(178, 133, 91)
	end
	-- ซ่อน/แสดงแถบ HUD บนหัว
	hud.Visible = not currentSettings.hideUI
end

if volDown then
	volDown.MouseButton1Click:Connect(function()
		currentSettings.volume = math.max(0, currentSettings.volume - 0.1)
		refreshUI()
		queueSave(false)
	end)
end

if volUp then
	volUp.MouseButton1Click:Connect(function()
		currentSettings.volume = math.min(1, currentSettings.volume + 0.1)
		refreshUI()
		queueSave(false)
	end)
end

if hideBtn then
	hideBtn.MouseButton1Click:Connect(function()
		currentSettings.hideUI = not currentSettings.hideUI
		refreshUI()
		queueSave(false)
	end)
end

if saveBtn then
	saveBtn.MouseButton1Click:Connect(function()
		queueSave(true)
		saveBtn.Text = "✅ บันทึกแล้ว!"
		task.wait(1)
		saveBtn.Text = "💾 บันทึกการตั้งค่า"
	end)
end

-- โหลดค่าที่เซฟไว้ตอนเข้าเกม
if GetSettings then
	local ok, saved = pcall(function()
		return GetSettings:InvokeServer()
	end)
	if ok and type(saved) == "table" then
		if type(saved.volume) == "number" then
			currentSettings.volume = saved.volume
		end
		if type(saved.hideUI) == "boolean" then
			currentSettings.hideUI = saved.hideUI
		end
	end
end
refreshUI()

print("[WallSettingsClient] จอตั้งค่ากำแพงพร้อมทำงาน")
