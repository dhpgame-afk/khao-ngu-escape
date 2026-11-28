--!strict
-- SettingsService: ตั้งค่าของเมนูหลัก (ระดับเสียง / ซ่อนแถบ HUD)
-- - GetSettings (RemoteFunction): client ขอค่าที่เซฟไว้ · SaveSettings (RemoteEvent): client ส่งค่ามาบันทึก
-- - เก็บใน PlayerData.settings (DataStore ตัวเดียวกับเงิน/ปืน/ขนม: pcall + UpdateAsync + แยก _studio อยู่ใน PlayerData แล้ว)
--   เดิมสคริปต์ของผู้ช่วย AI ใช้ DataStore แยก "LobbySettings_V1" + SetAsync ไม่ตรวจความถี่ → ยกเลิก รวมที่เดียว
-- - ค่าที่ client ส่งมาถูกตรวจชนิด/ช่วงใน PlayerData.sanitizeSettings เสมอ

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config"))
local Server = script.Parent:WaitForChild("Server")
local PlayerData = require(Server:WaitForChild("PlayerData"))
local RateLimit = require(Server:WaitForChild("RateLimit"))
local Remotes = require(Server:WaitForChild("Remotes"))

local SettingsCfg = Config.Settings

local getSettings = Remotes.lobbyRemote("RemoteFunction", "GetSettings") :: RemoteFunction
local saveSettings = Remotes.lobbyRemote("RemoteEvent", "SaveSettings") :: RemoteEvent

-- จำกัดจำนวนคำขอที่รออยู่พร้อมกันต่อคน (ปกติ client ขอ 2 ครั้งตอนเข้าเกม: เมนูหลัก + จอบนกำแพง) กันสแปมสร้างเธรดรอเป็นร้อย
local MAX_WAITING_PER_PLAYER = 3
local waiting: { [Player]: number } = {}

-- ขอค่าตั้งค่า: ข้อมูลผู้เล่นอาจยังโหลดไม่เสร็จตอนเข้าเกมใหม่ ๆ → รอได้ไม่เกิน GetWaitSeconds (ไม่ค้างตลอดไป)
getSettings.OnServerInvoke = function(player: Player): any
	local count = waiting[player] or 0
	if count >= MAX_WAITING_PER_PLAYER then
		return PlayerData.getSettings(player)
	end
	waiting[player] = count + 1
	local deadline = os.clock() + SettingsCfg.GetWaitSeconds
	while PlayerData.get(player) == nil and player.Parent == Players and os.clock() < deadline do
		task.wait(0.25)
	end
	waiting[player] = math.max((waiting[player] or 1) - 1, 0)
	return PlayerData.getSettings(player)
end

saveSettings.OnServerEvent:Connect(function(player: Player, settings: any)
	if not RateLimit.allow(player, "SaveSettings", SettingsCfg.SaveMinIntervalSeconds) then
		return
	end
	PlayerData.setSettings(player, settings)
end)

Players.PlayerRemoving:Connect(function(player: Player)
	waiting[player] = nil
end)
