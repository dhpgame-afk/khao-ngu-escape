--[[
	LobbyClient: สคริปต์ไคลเอนต์หลักของ Lobby UI
	- ผูกปุ่มเมนู/ตั้งค่า/ปิด ให้ทำงานจริง
	- อัปเดตชื่อผู้เล่น, รายชื่อในห้องรอ, สถานะ+นับถอยหลัง
	- เอฟเฟกต์ UI แบบง่าย (สเกลเปิด-ปิด) และเสียงคลิก
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")
local screenGui = playerGui:WaitForChild("LobbyUI")

local remotes = ReplicatedStorage:FindFirstChild("LobbyRemotes")
local LobbyStatus = remotes and remotes:FindFirstChild("LobbyStatus")
local PlayerAction = remotes and remotes:FindFirstChild("PlayerAction")

local hud = screenGui:WaitForChild("HUD")
local mainMenu = screenGui:WaitForChild("MainMenu")
local playerList = screenGui:WaitForChild("PlayerList")
local statusBoard = screenGui:WaitForChild("StatusBoard")
local settingsPage = screenGui:WaitForChild("Settings")

local menuButton = hud:FindFirstChild("TopBar") and hud.TopBar:FindFirstChild("MenuButton")
local playerNameLabel = hud:FindFirstChild("TopBar") and hud.TopBar:FindFirstChild("PlayerName")
local menuBoard = mainMenu:FindFirstChild("Board")
local menuDimmer = mainMenu:FindFirstChild("Dimmer")
local settingsBoard = settingsPage:FindFirstChild("Board")
local settingsDimmer = settingsPage:FindFirstChild("Dimmer")
local statusText = statusBoard:FindFirstChild("Sign") and statusBoard.Sign:FindFirstChild("StatusText")
local countdownText = statusBoard:FindFirstChild("Sign") and statusBoard.Sign:FindFirstChild("CountdownText")
local playerListFrame = playerList:FindFirstChild("Frame")
local playerScroll = playerListFrame and playerListFrame:FindFirstChild("Scroll")
local countLabel = playerListFrame and playerListFrame:FindFirstChild("CountLabel")

-- ============ เอฟเฟกต์ UI (ส่วนที่ 8) ============
local function playClickSound()
	local sound = Instance.new("Sound")
	sound.SoundId = "rbxassetid://6895079853"
	sound.Volume = 0.5
	sound.Parent = screenGui
	sound:Play()
	sound.Ended:Connect(function() sound:Destroy() end)
end

local function popIn(frame)
	if not frame then return end
	frame.Visible = true
	frame.Size = UDim2.fromOffset(0, 0)
	frame.AnchorPoint = Vector2.new(0.5, 0.5)
	frame.Position = UDim2.fromScale(0.5, 0.5)
	local tween = TweenService:Create(frame, TweenInfo.new(0.25, Enum.EasingStyle.Back, Enum.EasingDirection.Out), {
		Size = UDim2.fromOffset(360, 440)
	})
	tween:Play()
end

local function popOut(frame, dimmer)
	if not frame then return end
	local tween = TweenService:Create(frame, TweenInfo.new(0.15, Enum.EasingStyle.Back, Enum.EasingDirection.In), {
		Size = UDim2.fromOffset(0, 0)
	})
	tween:Play()
	tween.Completed:Connect(function()
		frame.Visible = false
		if dimmer then dimmer.Visible = false end
		-- คืนขนาดเดิมสำหรับครั้งถัดไป
		frame.Size = UDim2.fromOffset(360, 440)
	end)
end

-- ============ เปิด/ปิดหน้า ============
local function openMainMenu()
	if menuDimmer then menuDimmer.Visible = true end
	if menuBoard then popIn(menuBoard) end
end

local function closeMainMenu()
	if menuBoard then popOut(menuBoard, menuDimmer) end
end

-- Only dismiss Start after the server confirms this player entered the mission.
local startRequested = false
local startSerial = 0
local startStateConnection
local function connectStartConfirmation()
	if startStateConnection then return true end
	local missionRemotes = ReplicatedStorage:WaitForChild("Remotes", 10)
	local missionState = missionRemotes and missionRemotes:WaitForChild("MissionState", 10)
	if not missionState or not missionState:IsA("RemoteEvent") then
		warn("Start: mission state is not available")
		return false
	end
	startStateConnection = missionState.OnClientEvent:Connect(function(snapshot)
		if not startRequested or type(snapshot) ~= "table" then return end
		if type(snapshot.startError) == "string" then
			startRequested = false
			if statusText then statusText.Text = snapshot.startError end
		elseif snapshot.phase == "InMission" and snapshot.inLobby == false then
			startRequested = false
			closeMainMenu()
		end
	end)
	return true
end

local function openSettings()
	if settingsDimmer then settingsDimmer.Visible = true end
	if settingsBoard then popIn(settingsBoard) end
end

local function closeSettings()
	if settingsBoard then popOut(settingsBoard, settingsDimmer) end
end

-- ============ ผูกปุ่ม ============
if menuButton then
	menuButton.MouseButton1Click:Connect(function()
		playClickSound()
		openMainMenu()
	end)
end

if menuBoard then
	local closeButton = menuBoard:FindFirstChild("Header") and menuBoard.Header:FindFirstChild("CloseButton")
	if closeButton then
		closeButton.MouseButton1Click:Connect(function()
			playClickSound()
			closeMainMenu()
		end)
	end

	local holder = menuBoard:FindFirstChild("ButtonHolder")
	if holder then
		for _, btn in holder:GetChildren() do
			if btn:IsA("TextButton") then
				btn.MouseButton1Click:Connect(function()
					playClickSound()
					if btn.Name == "⚙ ตั้งค่า" then
						closeMainMenu()
						task.wait(0.2)
						openSettings()
					elseif btn.Name == "▶ เริ่มเกม" then
					if startRequested then return end
					local lobbyRemotes = ReplicatedStorage:FindFirstChild("LobbyRemotes")
					local action = lobbyRemotes and lobbyRemotes:FindFirstChild("PlayerAction")
					if not action or not action:IsA("RemoteEvent") then
						warn("Start: player action is not available")
						return
					end
					if not connectStartConfirmation() then return end
					startSerial += 1
					local serial = startSerial
					startRequested = true
					action:FireServer("StartGame")
					task.delay(10, function()
						if startSerial == serial then startRequested = false end
					end)
				elseif btn.Name == "💌 ชวนเพื่อน" then
					-- เปิดหน้าต่างชวนเพื่อนของ Roblox
					local SocialService = game:GetService("SocialService")
					local ok, canInvite = pcall(function()
						return SocialService:CanGameInviteAsync(player)
					end)
					if ok and canInvite then
						SocialService:PromptGameInvite(player)
					end
				elseif btn.Name == "🚪 ออก" then
					if PlayerAction then PlayerAction:FireServer("Quit") end
				end
			end)
			end
		end
	end
end

if settingsBoard then
	local closeButton = settingsBoard:FindFirstChild("Header") and settingsBoard.Header:FindFirstChild("CloseButton")
	if closeButton then
		closeButton.MouseButton1Click:Connect(function()
			playClickSound()
			closeSettings()
		end)
	end
end

-- ============ ชื่อผู้เล่นบน HUD ============
if playerNameLabel then
	playerNameLabel.Text = player.Name
end

-- ============ รายชื่อผู้เล่นในห้องรอ ============
local function makePlayerEntry(otherPlayer)
	local entry = Instance.new("Frame")
	entry.Name = otherPlayer.Name
	entry.Size = UDim2.new(1, 0, 0, 32)
	entry.BackgroundColor3 = Color3.fromRGB(139, 98, 62)
	entry.BorderSizePixel = 0

	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 8)
	corner.Parent = entry

	local label = Instance.new("TextLabel")
	label.Size = UDim2.fromScale(1, 1)
	label.BackgroundTransparency = 1
	label.Text = "🌿 " .. otherPlayer.Name
	label.TextColor3 = Color3.fromRGB(242, 230, 200)
	label.Font = Enum.Font.GothamMedium
	label.TextSize = 14
	label.Parent = entry

	return entry
end

local function refreshPlayerList()
	if not playerScroll then return end
	for _, child in playerScroll:GetChildren() do
		if child:IsA("Frame") then child:Destroy() end
	end
	for _, otherPlayer in Players:GetPlayers() do
		makePlayerEntry(otherPlayer).Parent = playerScroll
	end
	if countLabel then
		countLabel.Text = "ผู้เล่น: " .. #Players:GetPlayers()
	end
end

Players.PlayerAdded:Connect(refreshPlayerList)
Players.PlayerRemoving:Connect(refreshPlayerList)
refreshPlayerList()

-- ============ สถานะห้องรอ + นับถอยหลัง ============
if LobbyStatus then
	LobbyStatus.OnClientEvent:Connect(function(statusTextValue, secondsLeft)
		if statusText then
			statusText.Text = statusTextValue or ""
		end
		if countdownText then
			countdownText.Text = secondsLeft and tostring(secondsLeft) or ""
		end
	end)
end

-- ============ หน้าตั้งค่า: slider / toggle / บันทึก / โหลด ============
local SaveSettings = remotes and remotes:FindFirstChild("SaveSettings")
local GetSettings = remotes and remotes:FindFirstChild("GetSettings")

local currentSettings = { volume = 0.7, hideUI = false }

local function applySettingsToUI()
	local volumeRow = settingsBoard and settingsBoard:FindFirstChild("VolumeRow")
	local slider = volumeRow and volumeRow:FindFirstChild("VolumeSlider")
	local fill = slider and slider:FindFirstChild("Fill")
	local knob = slider and slider:FindFirstChild("Knob")
	local valueLabel = volumeRow and volumeRow:FindFirstChild("VolumeValue")
	if fill then fill.Size = UDim2.fromScale(currentSettings.volume, 1) end
	if knob then knob.Position = UDim2.new(currentSettings.volume, -11, 0.5, -11) end
	if valueLabel then valueLabel.Text = math.floor(currentSettings.volume * 100 + 0.5) .. "%" end

	local hideRow = settingsBoard and settingsBoard:FindFirstChild("HideUIRow")
	local toggle = hideRow and hideRow:FindFirstChild("Toggle")
	local toggleKnob = toggle and toggle:FindFirstChild("Knob")
	if toggle then
		toggle.BackgroundColor3 = currentSettings.hideUI
			and Color3.fromRGB(74, 130, 64)
			or Color3.fromRGB(86, 58, 36)
	end
	if toggleKnob then
		toggleKnob.Position = currentSettings.hideUI
			and UDim2.fromOffset(36, 2)
			or UDim2.fromOffset(2, 2)
	end
end

local function setHiddenUI()
	-- ซ่อน/แสดงเฉพาะแถบ HUD (จอผู้เล่น/สถานะย้ายไปติดกำแพงห้องรอแล้ว)
	hud.Visible = not currentSettings.hideUI
end

if settingsBoard then
	local volumeRow = settingsBoard:FindFirstChild("VolumeRow")
	local slider = volumeRow and volumeRow:FindFirstChild("VolumeSlider")
	if slider then
		local dragging = false
		local function setFromX(x)
			local rel = math.clamp((x - slider.AbsolutePosition.X) / slider.AbsoluteSize.X, 0, 1)
			currentSettings.volume = rel
			applySettingsToUI()
		end
		slider.InputBegan:Connect(function(input)
			if input.UserInputType == Enum.UserInputType.MouseButton1
				or input.UserInputType == Enum.UserInputType.Touch then
				dragging = true
				setFromX(input.Position.X)
			end
		end)
		game:GetService("UserInputService").InputChanged:Connect(function(input)
			if dragging and (input.UserInputType == Enum.UserInputType.MouseMovement
				or input.UserInputType == Enum.UserInputType.Touch) then
				setFromX(input.Position.X)
			end
		end)
		game:GetService("UserInputService").InputEnded:Connect(function(input)
			if input.UserInputType == Enum.UserInputType.MouseButton1
				or input.UserInputType == Enum.UserInputType.Touch then
				dragging = false
			end
		end)
	end

	local hideRow = settingsBoard:FindFirstChild("HideUIRow")
	local toggle = hideRow and hideRow:FindFirstChild("Toggle")
	if toggle then
		toggle.MouseButton1Click:Connect(function()
			playClickSound()
			currentSettings.hideUI = not currentSettings.hideUI
			applySettingsToUI()
			setHiddenUI()
		end)
	end

	local saveButton = settingsBoard:FindFirstChild("SaveButton")
	if saveButton then
		saveButton.MouseButton1Click:Connect(function()
			playClickSound()
			if SaveSettings then
				SaveSettings:FireServer(currentSettings)
			end
		saveButton.Text = "✅ บันทึกแล้ว!"
			task.wait(1)
			saveButton.Text = "💾 บันทึกการตั้งค่า"
		end)
	end
end

-- โหลดค่าตั้งค่าที่เซฟไว้ตอนเข้าเกม
if GetSettings then
	local ok, saved = pcall(function()
		return GetSettings:InvokeServer()
	end)
	if ok and type(saved) == "table" then
		if type(saved.volume) == "number" then currentSettings.volume = saved.volume end
		if type(saved.hideUI) == "boolean" then currentSettings.hideUI = saved.hideUI end
	end
end
applySettingsToUI()
setHiddenUI()

print("[LobbyClient] พร้อมทำงาน")