--!nonstrict
--[[
	LobbyClient: เมนูหลักของเกม (StarterGui.LobbyUI ที่เจ้าของทำใน Studio)
	- เปิดเกมมาเจอเมนูหลักก่อน: เริ่มเกม / ตั้งค่า / ชวนเพื่อน / ออก
	- "เริ่มเกม" = ปิดเมนู แล้วเข้าห้องรอของเกม (ร้านปืน · แลกขนม · เลือกจุดลง · พร้อม — อยู่ใน LobbyUi.luau ของ Client)
	  ไม่ได้ส่งอะไรไปเซิร์ฟเวอร์ เพราะการเริ่มภารกิจเป็นของ Mission (หัวห้อง + ทุกคนกดพร้อม)
	- ผูกปุ่มเมนู/ตั้งค่า/ปิด · ชื่อผู้เล่น · รายชื่อในห้องรอ · สถานะห้องรอ
	- เอฟเฟกต์ UI แบบง่าย (สเกลเปิด-ปิด) และเสียงคลิก
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config"))

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")
local screenGui = playerGui:WaitForChild("LobbyUI")

local remotes = ReplicatedStorage:WaitForChild("LobbyRemotes", 10)
local LobbyStatus = remotes and remotes:FindFirstChild("LobbyStatus")
local PlayerAction = remotes and remotes:FindFirstChild("PlayerAction")

-- DisplayOrder: ปกติอยู่ใต้หน้าจอของเกม (HUD = 10, ห้องรอ = 2) · เปิดเมนู/ตั้งค่าอยู่ = ขึ้นบนสุด (เมนูมาก่อนห้องรอ)
local ORDER_NORMAL = 0
local ORDER_ON_TOP = 30

local hud = screenGui:WaitForChild("HUD")
local mainMenu = screenGui:WaitForChild("MainMenu")
local playerList = screenGui:WaitForChild("PlayerList")
local statusBoard = screenGui:WaitForChild("StatusBoard")
local settingsPage = screenGui:WaitForChild("Settings")

local menuButton = hud:FindFirstChild("TopBar") and hud.TopBar:FindFirstChild("MenuButton")
local playerNameLabel = hud:FindFirstChild("TopBar") and hud.TopBar:FindFirstChild("PlayerName")
local gameTitleLabel = hud:FindFirstChild("TopBar") and hud.TopBar:FindFirstChild("GameTitle")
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
	sound.Ended:Connect(function()
		sound:Destroy()
	end)
end

local function popIn(frame)
	if not frame then
		return
	end
	frame.Visible = true
	frame.Size = UDim2.fromOffset(0, 0)
	frame.AnchorPoint = Vector2.new(0.5, 0.5)
	frame.Position = UDim2.fromScale(0.5, 0.5)
	local tween = TweenService:Create(frame, TweenInfo.new(0.25, Enum.EasingStyle.Back, Enum.EasingDirection.Out), {
		Size = UDim2.fromOffset(360, 440),
	})
	tween:Play()
end

local function popOut(frame, dimmer)
	if not frame then
		return
	end
	local tween = TweenService:Create(frame, TweenInfo.new(0.15, Enum.EasingStyle.Back, Enum.EasingDirection.In), {
		Size = UDim2.fromOffset(0, 0),
	})
	tween:Play()
	tween.Completed:Connect(function()
		frame.Visible = false
		if dimmer then
			dimmer.Visible = false
		end
		-- คืนขนาดเดิมสำหรับครั้งถัดไป
		frame.Size = UDim2.fromOffset(360, 440)
	end)
end

-- ============ ชื่อเกม ============
-- ข้อความ "ป่าบ้านนอก" ฝังอยู่ใน StarterGui ของเพลซ (ไม่ได้มาจาก Rojo) → ตั้งทับตอนรันจาก Config ที่เดียว
if gameTitleLabel and gameTitleLabel:IsA("TextLabel") then
	gameTitleLabel.Text = Config.GameTitle
end

-- กันพลาด: ข้อความ "ป่าบ้านนอก" ที่เหลือที่ไหนก็ตามใน LobbyUI (ข้อความเก่าจากผู้ช่วย AI ใน Studio) → ใช้ชื่อเกมจริงแทน
for _, descendant in screenGui:GetDescendants() do
	if
		(descendant:IsA("TextLabel") or descendant:IsA("TextButton"))
		and string.find(descendant.Text, "ป่าบ้านนอก", 1, true)
	then
		descendant.Text = string.gsub(descendant.Text, "ป่าบ้านนอก", Config.GameTitle)
	end
end

-- แถบสีน้ำตาลด้านบนจอ (HUD.TopBar: ชื่อเกม + ชื่อผู้เล่น) เจ้าของไม่ต้องการ → ซ่อนแถบและป้ายทั้งหมด
-- เหลือไว้เฉพาะปุ่มเมนู (MenuButton) เพราะเป็นทางเดียวที่เปิดเมนูหลัก/ตั้งค่าซ้ำได้
local topBar = hud:FindFirstChild("TopBar")
if topBar and topBar:IsA("GuiObject") then
	topBar.BackgroundTransparency = 1
	topBar.BorderSizePixel = 0
	for _, child in topBar:GetChildren() do
		if child == menuButton then
			continue
		end
		if child:IsA("GuiObject") then
			child.Visible = false
		elseif child:IsA("UIStroke") or child:IsA("UIGradient") then
			child.Enabled = false
		end
	end
end

-- ============ ขนาดบนจอเล็ก ============
-- กระดานเมนูกว้าง 360 × สูง 440 พิกเซล (ตามที่เจ้าของทำ) ล้นจอมือถือแนวนอน → ย่อทั้งกระดานด้วย UIScale ให้พอดีจอ
local BOARD_WIDTH, BOARD_HEIGHT = 360, 440
local function fitBoardToScreen(board)
	if not board then
		return
	end
	local scale = board:FindFirstChildOfClass("UIScale")
	if not scale then
		scale = Instance.new("UIScale")
		scale.Parent = board
	end
	local function update()
		local camera = workspace.CurrentCamera
		if not camera then
			return
		end
		local viewport = camera.ViewportSize
		scale.Scale = math.clamp(math.min(viewport.X * 0.9 / BOARD_WIDTH, viewport.Y * 0.85 / BOARD_HEIGHT, 1), 0.4, 1)
	end
	update()
	local camera = workspace.CurrentCamera
	if camera then
		camera:GetPropertyChangedSignal("ViewportSize"):Connect(update)
	end
end

-- ============ เปิด/ปิดหน้า ============
local function setOnTop(onTop)
	screenGui.DisplayOrder = if onTop then ORDER_ON_TOP else ORDER_NORMAL
end

local function openMainMenu()
	setOnTop(true)
	if menuDimmer then
		menuDimmer.Visible = true
	end
	if menuBoard then
		popIn(menuBoard)
	end
end

local function closeMainMenu()
	if menuBoard then
		popOut(menuBoard, menuDimmer)
	end
	setOnTop(false)
end

local function openSettings()
	setOnTop(true)
	if settingsDimmer then
		settingsDimmer.Visible = true
	end
	if settingsBoard then
		popIn(settingsBoard)
	end
end

local function closeSettings()
	if settingsBoard then
		popOut(settingsBoard, settingsDimmer)
	end
	setOnTop(false)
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
						-- เข้าห้องรอของเกม (ร้าน/แลกขนม/เลือกจุดลง/พร้อม) · เริ่มภารกิจจริงผ่านปุ่มพร้อมของ Mission
						closeMainMenu()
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
						-- เซิร์ฟเวอร์ตรวจแล้วเตะผู้เล่นคนนี้ออกจากเกม (ข้อมูลเซฟตอนออกตามปกติ)
						if PlayerAction then
							PlayerAction:FireServer("Quit")
						end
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
	playerNameLabel.Text = player.DisplayName
end

fitBoardToScreen(menuBoard)
fitBoardToScreen(settingsBoard)
-- เปิดเกมมา เมนูหลักเปิดอยู่แล้ว (Visible ในเพลซ) → ให้ขึ้นบนสุดจนกว่าจะกดเริ่มเกม
if menuBoard and menuBoard.Visible then
	setOnTop(true)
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
	if not playerScroll then
		return
	end
	for _, child in playerScroll:GetChildren() do
		if child:IsA("Frame") then
			child:Destroy()
		end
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

local function applySettingsToUI()
	local volumeRow = settingsBoard and settingsBoard:FindFirstChild("VolumeRow")
	local slider = volumeRow and volumeRow:FindFirstChild("VolumeSlider")
	local fill = slider and slider:FindFirstChild("Fill")
	local knob = slider and slider:FindFirstChild("Knob")
	local valueLabel = volumeRow and volumeRow:FindFirstChild("VolumeValue")
	if fill then
		fill.Size = UDim2.fromScale(currentSettings.volume, 1)
	end
	if knob then
		knob.Position = UDim2.new(currentSettings.volume, -11, 0.5, -11)
	end
	if valueLabel then
		valueLabel.Text = math.floor(currentSettings.volume * 100 + 0.5) .. "%"
	end

	local hideRow = settingsBoard and settingsBoard:FindFirstChild("HideUIRow")
	local toggle = hideRow and hideRow:FindFirstChild("Toggle")
	local toggleKnob = toggle and toggle:FindFirstChild("Knob")
	if toggle then
		toggle.BackgroundColor3 = currentSettings.hideUI and Color3.fromRGB(74, 130, 64) or Color3.fromRGB(86, 58, 36)
	end
	if toggleKnob then
		toggleKnob.Position = currentSettings.hideUI and UDim2.fromOffset(36, 2) or UDim2.fromOffset(2, 2)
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
			if
				input.UserInputType == Enum.UserInputType.MouseButton1
				or input.UserInputType == Enum.UserInputType.Touch
			then
				dragging = true
				setFromX(input.Position.X)
			end
		end)
		game:GetService("UserInputService").InputChanged:Connect(function(input)
			if
				dragging
				and (
					input.UserInputType == Enum.UserInputType.MouseMovement
					or input.UserInputType == Enum.UserInputType.Touch
				)
			then
				setFromX(input.Position.X)
			end
		end)
		game:GetService("UserInputService").InputEnded:Connect(function(input)
			if
				input.UserInputType == Enum.UserInputType.MouseButton1
				or input.UserInputType == Enum.UserInputType.Touch
			then
				if dragging then
					dragging = false
					queueSave(false) -- ปล่อยสไลเดอร์แล้ว: ส่งค่าสุดท้าย
				end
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
			queueSave(false)
		end)
	end

	local saveButton = settingsBoard:FindFirstChild("SaveButton")
	if saveButton then
		saveButton.MouseButton1Click:Connect(function()
			playClickSound()
			queueSave(true)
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
		if type(saved.volume) == "number" then
			currentSettings.volume = saved.volume
		end
		if type(saved.hideUI) == "boolean" then
			currentSettings.hideUI = saved.hideUI
		end
	end
end
applySettingsToUI()
setHiddenUI()

print("[LobbyClient] พร้อมทำงาน")
