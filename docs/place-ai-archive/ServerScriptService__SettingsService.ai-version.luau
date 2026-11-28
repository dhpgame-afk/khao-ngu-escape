--[[
	SettingsService: บันทึก/โหลดค่าตั้งค่าผู้เล่น (DataStore)
	- GetSettings (RemoteFunction): ไคลเอนต์ขอค่าที่เซฟไว้
	- SaveSettings (RemoteEvent): ไคลเอนต์ส่งค่ามาบันทึก
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local DataStoreService = game:GetService("DataStoreService")

local remotes = ReplicatedStorage:FindFirstChild("LobbyRemotes")
if not remotes then return end
local GetSettings = remotes:FindFirstChild("GetSettings")
local SaveSettings = remotes:FindFirstChild("SaveSettings")

local dataStore
pcall(function()
	dataStore = DataStoreService:GetDataStore("LobbySettings_V1")
end)

local DEFAULT_SETTINGS = {
	volume = 0.7,
	hideUI = false,
}

-- ไคลเอนต์ขอค่าตั้งค่า
if GetSettings then
	GetSettings.OnServerInvoke = function(player)
		if not dataStore then return DEFAULT_SETTINGS end
		local ok, result = pcall(function()
			return dataStore:GetAsync("player_" .. player.UserId)
		end)
		if ok and type(result) == "table" then
			-- เติมค่า default สำหรับ key ที่หายไป
			for key, value in DEFAULT_SETTINGS do
				if result[key] == nil then result[key] = value end
			end
			return result
		end
		return DEFAULT_SETTINGS
	end
end

-- ไคลเอนต์บันทึกค่าตั้งค่า
if SaveSettings then
	SaveSettings.OnServerEvent:Connect(function(player, settingsTable)
		if type(settingsTable) ~= "table" then return end
		-- ตรวจค่าให้ปลอดภัยก่อนเซฟ
		local clean = {}
		if type(settingsTable.volume) == "number" then
			clean.volume = math.clamp(settingsTable.volume, 0, 1)
		end
		if type(settingsTable.hideUI) == "boolean" then
			clean.hideUI = settingsTable.hideUI
		end
		for key, value in DEFAULT_SETTINGS do
			if clean[key] == nil then clean[key] = value end
		end
		if dataStore then
			pcall(function()
				dataStore:SetAsync("player_" .. player.UserId, clean)
			end)
		end
	end)
end