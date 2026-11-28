local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local SoundService = game:GetService("SoundService")

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")
local remotes = RS:WaitForChild("Remotes")
local boardRemote = remotes:WaitForChild("BoardRocket")
local noticeRemote = remotes:WaitForChild("SurvivalNotice")
local audioFolder = RS:FindFirstChild("AgentAudio")

local gui = Instance.new("ScreenGui")
gui.Name = "SurvivalUi"
gui.ResetOnSpawn = false
gui.ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets
gui.Parent = playerGui

local function addStroke(parent, thickness)
	local s = Instance.new("UIStroke")
	s.ApplyStrokeMode = Enum.ApplyStrokeMode.Contextual
	s.Thickness = thickness or 2
	s.Color = Color3.fromRGB(40, 25, 20)
	s.Parent = parent
	return s
end

local function addCorner(parent, radius)
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, radius)
	c.Parent = parent
end

local function addLimit(parent, minX, minY, maxX, maxY)
	local c = Instance.new("UISizeConstraint")
	c.MinSize = Vector2.new(minX, minY)
	c.MaxSize = Vector2.new(maxX, maxY)
	c.Parent = parent
end

local function newLabel(name, font)
	local l = Instance.new("TextLabel")
	l.Name = name
	l.BackgroundTransparency = 1
	l.Font = font or Enum.Font.GothamBold
	l.TextScaled = true
	l.TextColor3 = Color3.new(1, 1, 1)
	l.Text = ""
	l.Parent = gui
	return l
end

-- Sound helper (one-shots through the SFX group, clone per trigger)
local lastPlayed = {}
local function playSfx(name)
	local now = os.clock()
	if lastPlayed[name] and now - lastPlayed[name] < 0.4 then
		return
	end
	lastPlayed[name] = now
	if not audioFolder then
		audioFolder = RS:FindFirstChild("AgentAudio")
	end
	local template = audioFolder and audioFolder:FindFirstChild(name)
	if not template or not template:IsA("Sound") then
		return
	end
	local clip = template:Clone()
	local group = SoundService:FindFirstChild("SFX")
	if group and group:IsA("SoundGroup") then
		clip.SoundGroup = group
	end
	clip.Volume = 0.5
	clip.Parent = SoundService
	clip.Ended:Connect(function()
		clip:Destroy()
	end)
	clip:Play()
	task.delay(8, function()
		if clip.Parent then
			clip:Destroy()
		end
	end)
end

-- Objective banner (top-left, under Roblox menu zone is outside safe insets)
local objective = newLabel("Objective")
objective.AnchorPoint = Vector2.new(0, 0)
objective.Position = UDim2.new(0, 12, 0, 8)
objective.Size = UDim2.new(0.3, 0, 0.09, 0)
objective.BackgroundTransparency = 0.25
objective.BackgroundColor3 = Color3.fromRGB(60, 40, 30)
objective.TextXAlignment = Enum.TextXAlignment.Left
addCorner(objective, 10)
addLimit(objective, 150, 34, 340, 56)
addStroke(objective, 1.5)
local opad = Instance.new("UIPadding")
opad.PaddingLeft = UDim.new(0, 8)
opad.PaddingRight = UDim.new(0, 8)
opad.PaddingTop = UDim.new(0, 3)
opad.PaddingBottom = UDim.new(0, 3)
opad.Parent = objective

-- Countdown panel
local timerFrame = Instance.new("Frame")
timerFrame.Name = "Countdown"
timerFrame.AnchorPoint = Vector2.new(0.5, 0)
timerFrame.Position = UDim2.new(0.5, 0, 0.1, 0)
timerFrame.Size = UDim2.new(0.3, 0, 0.17, 0)
timerFrame.BackgroundColor3 = Color3.fromRGB(35, 40, 70)
timerFrame.BackgroundTransparency = 0.15
timerFrame.Visible = false
timerFrame.Parent = gui
addCorner(timerFrame, 14)
addLimit(timerFrame, 150, 70, 320, 120)
local timerStroke = addStroke(timerFrame, 2)
local timerScale = Instance.new("UIScale")
timerScale.Parent = timerFrame

local timeText = Instance.new("TextLabel")
timeText.Name = "Time"
timeText.BackgroundTransparency = 1
timeText.Size = UDim2.new(1, 0, 0.62, 0)
timeText.Font = Enum.Font.FredokaOne
timeText.TextScaled = true
timeText.TextColor3 = Color3.new(1, 1, 1)
timeText.Text = "60"
timeText.Parent = timerFrame
addStroke(timeText, 2)

local waveText = Instance.new("TextLabel")
waveText.Name = "Wave"
waveText.BackgroundTransparency = 1
waveText.Position = UDim2.new(0, 0, 0.62, 0)
waveText.Size = UDim2.new(1, 0, 0.34, 0)
waveText.Font = Enum.Font.GothamBold
waveText.TextScaled = true
waveText.TextColor3 = Color3.fromRGB(255, 210, 120)
waveText.Text = ""
waveText.Parent = timerFrame
addStroke(waveText, 1.5)

-- Board button
local board = Instance.new("TextButton")
board.Name = "BoardButton"
board.AnchorPoint = Vector2.new(1, 1)
board.Position = UDim2.new(1, -16, 1, -230)
board.Size = UDim2.new(0.28, 0, 0.12, 0)
board.BackgroundColor3 = Color3.fromRGB(90, 160, 255)
board.Font = Enum.Font.FredokaOne
board.Text = "Board rocket"
board.TextScaled = true
board.TextColor3 = Color3.new(1, 1, 1)
board.AutoButtonColor = false
board.Visible = false
board.Parent = gui
addCorner(board, 14)
addLimit(board, 120, 48, 260, 70)
local bpad = Instance.new("UIPadding")
bpad.PaddingTop = UDim.new(0, 6)
bpad.PaddingBottom = UDim.new(0, 6)
bpad.PaddingLeft = UDim.new(0, 8)
bpad.PaddingRight = UDim.new(0, 8)
bpad.Parent = board
addStroke(board, 2)
local bscale = Instance.new("UIScale")
bscale.Parent = board

-- Toast
local toast = newLabel("Toast")
toast.AnchorPoint = Vector2.new(0.5, 0)
toast.Position = UDim2.new(0.5, 0, 0.3, 0)
toast.Size = UDim2.new(0.6, 0, 0.09, 0)
toast.BackgroundTransparency = 1
toast.TextTransparency = 1
toast.Visible = false
addCorner(toast, 14)
addLimit(toast, 220, 40, 560, 72)
local tstroke = addStroke(toast, 2)
tstroke.Transparency = 1
local tpad = Instance.new("UIPadding")
tpad.PaddingTop = UDim.new(0, 5)
tpad.PaddingBottom = UDim.new(0, 5)
tpad.PaddingLeft = UDim.new(0, 12)
tpad.PaddingRight = UDim.new(0, 12)
tpad.Parent = toast

-- Full-screen overlay for launch / retry
local overlay = Instance.new("Frame")
overlay.Name = "Overlay"
overlay.Size = UDim2.new(1, 0, 1, 0)
overlay.BackgroundColor3 = Color3.new(1, 1, 1)
overlay.BackgroundTransparency = 1
overlay.Visible = false
overlay.ZIndex = 10
overlay.Active = false
overlay.Parent = gui
local overlayText = Instance.new("TextLabel")
overlayText.BackgroundTransparency = 1
overlayText.AnchorPoint = Vector2.new(0.5, 0.5)
overlayText.Position = UDim2.new(0.5, 0, 0.5, 0)
overlayText.Size = UDim2.new(0.7, 0, 0.16, 0)
overlayText.Font = Enum.Font.FredokaOne
overlayText.TextScaled = true
overlayText.TextColor3 = Color3.new(1, 1, 1)
overlayText.TextTransparency = 1
overlayText.ZIndex = 11
overlayText.Parent = overlay
addLimit(overlayText, 240, 50, 700, 120)
local overlayStroke = addStroke(overlayText, 3)
overlayStroke.Transparency = 1

local toastToken = 0
local overlayToken = 0

local function showToast(message, success)
	toastToken += 1
	local token = toastToken
	toast.Text = tostring(message)
	toast.BackgroundColor3 = success and Color3.fromRGB(60, 150, 80) or Color3.fromRGB(170, 70, 60)
	toast.Visible = true
	local info = TweenInfo.new(0.25, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
	TweenService:Create(toast, info, { BackgroundTransparency = 0.1, TextTransparency = 0 }):Play()
	TweenService:Create(tstroke, info, { Transparency = 0 }):Play()
	task.delay(2.8, function()
		if token ~= toastToken then
			return
		end
		local out = TweenInfo.new(0.3)
		TweenService:Create(toast, out, { BackgroundTransparency = 1, TextTransparency = 1 }):Play()
		TweenService:Create(tstroke, out, { Transparency = 1 }):Play()
		task.delay(0.32, function()
			if token == toastToken then
				toast.Visible = false
			end
		end)
	end)
end

local function showOverlay(text, color, textColor)
	overlayToken += 1
	local token = overlayToken
	overlay.BackgroundColor3 = color
	overlayText.TextColor3 = textColor
	overlayText.Text = text
	overlay.Visible = true
	local inInfo = TweenInfo.new(0.6, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
	TweenService:Create(overlay, inInfo, { BackgroundTransparency = 0.35 }):Play()
	TweenService:Create(overlayText, inInfo, { TextTransparency = 0 }):Play()
	TweenService:Create(overlayStroke, inInfo, { Transparency = 0 }):Play()
end

local function hideOverlay()
	overlayToken += 1
	local token = overlayToken
	if not overlay.Visible then
		return
	end
	local outInfo = TweenInfo.new(0.5)
	TweenService:Create(overlay, outInfo, { BackgroundTransparency = 1 }):Play()
	TweenService:Create(overlayText, outInfo, { TextTransparency = 1 }):Play()
	TweenService:Create(overlayStroke, outInfo, { Transparency = 1 }):Play()
	task.delay(0.55, function()
		if token == overlayToken then
			overlay.Visible = false
		end
	end)
end

local function setTimerVisible(visible)
	if visible == timerFrame.Visible then
		return
	end
	if visible then
		timerFrame.Visible = true
		timerScale.Scale = 0.6
		TweenService:Create(timerScale, TweenInfo.new(0.3, Enum.EasingStyle.Back), { Scale = 1 }):Play()
	else
		local t = TweenService:Create(timerScale, TweenInfo.new(0.2), { Scale = 0.6 })
		t:Play()
		t.Completed:Connect(function()
			if player:GetAttribute("SurvivalPhase") ~= "Countdown" then
				timerFrame.Visible = false
			end
		end)
	end
end

local function updateObjective()
	local phase = player:GetAttribute("SurvivalPhase")
	local held = player:GetAttribute("HeldFood")
	if phase == "Countdown" then
		objective.Text = "Survive until launch!"
	elseif phase == "Launch" then
		objective.Text = "Launching..."
	elseif phase == "Failed" then
		objective.Text = "Try again"
	elseif player:GetAttribute("HasHarnessKit") == true then
		objective.Text = "Take the harness kit to the rocket"
	elseif player:GetAttribute("HarnessAvailable") == true then
		objective.Text = "Collect the harness by the keeper"
	elseif type(held) == "string" and held ~= "" then
		objective.Text = "Place the basket on the table"
	else
		objective.Text = "Bring the food basket to the cottage"
	end
end

local function updateBoard()
	local show = player:GetAttribute("HasHarnessKit") == true
		and player:GetAttribute("NearRocket") == true
		and player:GetAttribute("Boarded") ~= true
		and player:GetAttribute("SurvivalPhase") == "Idle"
	if show and not board.Visible then
		board.Visible = true
		bscale.Scale = 0.6
		TweenService:Create(bscale, TweenInfo.new(0.25, Enum.EasingStyle.Back), { Scale = 1 }):Play()
	elseif not show then
		board.Visible = false
	end
end

local lastBeepSecond = -1

local function updateTimer()
	local t = player:GetAttribute("SurvivalTime")
	if type(t) ~= "number" then
		t = 60
	end
	local secs = math.max(0, math.ceil(t))
	timeText.Text = tostring(secs)
	local urgent = secs <= 10
	timeText.TextColor3 = urgent and Color3.fromRGB(255, 120, 100) or Color3.new(1, 1, 1)
	if player:GetAttribute("SurvivalPhase") == "Countdown" and secs <= 5 and secs > 0 and secs ~= lastBeepSecond then
		lastBeepSecond = secs
		playSfx("CountdownBeep")
	end
end

local function updateWave()
	local i = player:GetAttribute("WaveIndex")
	local n = player:GetAttribute("WaveTotal")
	if type(i) ~= "number" then
		i = 0
	end
	if type(n) ~= "number" then
		n = 3
	end
	if i > 0 then
		waveText.Text = "Wave " .. i .. " of " .. n
	else
		waveText.Text = "Get ready..."
	end
end

local lastWave = 0
local function onWaveChanged()
	updateWave()
	local i = player:GetAttribute("WaveIndex")
	if type(i) == "number" and i > 0 and i ~= lastWave and player:GetAttribute("SurvivalPhase") == "Countdown" then
		showToast("Wave " .. i .. " incoming!", false)
		TweenService:Create(timerStroke, TweenInfo.new(0.15), { Color = Color3.fromRGB(255, 120, 100) }):Play()
		task.delay(0.4, function()
			TweenService:Create(timerStroke, TweenInfo.new(0.3), { Color = Color3.fromRGB(40, 25, 20) }):Play()
		end)
	end
	lastWave = type(i) == "number" and i or 0
end

local lastPhase = "Idle"
local function updatePhase()
	local phase = player:GetAttribute("SurvivalPhase")
	if type(phase) ~= "string" then
		phase = "Idle"
	end
	if phase == lastPhase then
		updateObjective()
		updateBoard()
		return
	end
	lastPhase = phase
	updateObjective()
	updateBoard()
	if phase == "Countdown" then
		lastBeepSecond = -1
		lastWave = 0
		hideOverlay()
		updateTimer()
		updateWave()
		setTimerVisible(true)
		playSfx("CountdownBeep")
		showToast("Countdown started - survive 60 seconds!", true)
	elseif phase == "Launch" then
		setTimerVisible(false)
		playSfx("RocketLaunchWhoosh")
		showOverlay("Safe launch! Returning to start...", Color3.fromRGB(255, 255, 255), Color3.fromRGB(40, 60, 120))
	elseif phase == "Failed" then
		setTimerVisible(false)
		showOverlay("Out of health - try again!", Color3.fromRGB(120, 30, 30), Color3.new(1, 1, 1))
	else
		setTimerVisible(false)
		hideOverlay()
	end
end

local function onHarnessAvailableChanged()
	updateObjective()
	if player:GetAttribute("HarnessAvailable") ~= true then
		return
	end
	showToast("Delivery complete! Collect the harness by the keeper.", true)
	local module = RS:FindFirstChild("GameAudio")
	local clips = RS:FindFirstChild("AgentAudio")
	local clip = clips and clips:FindFirstChild("RewardItemChime")
	if module and module:IsA("ModuleScript") and clip then
		local ok, audio = pcall(require, module)
		if ok and audio and type(audio.play) == "function" then
			audio.play(clip, { bus = "UI" })
		end
	end
end

local function onKitChanged()
	updateObjective()
	updateBoard()
	if player:GetAttribute("HasHarnessKit") == true then
		showToast("Harness collected! Take it to the rocket.", true)
	end
end

local function onBoardedChanged()
	updateBoard()
	if player:GetAttribute("Boarded") == true then
		playSfx("HarnessLatchClick")
		showToast("Seated - harness secured", true)
	end
end

board.MouseEnter:Connect(function()
	TweenService:Create(bscale, TweenInfo.new(0.1), { Scale = 1.07 }):Play()
end)
board.MouseLeave:Connect(function()
	TweenService:Create(bscale, TweenInfo.new(0.1), { Scale = 1 }):Play()
end)
board.InputBegan:Connect(function(input)
	if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
		TweenService:Create(bscale, TweenInfo.new(0.06), { Scale = 0.92 }):Play()
	end
end)
board.Activated:Connect(function()
	TweenService:Create(bscale, TweenInfo.new(0.1), { Scale = 1 }):Play()
	boardRemote:FireServer()
end)

noticeRemote.OnClientEvent:Connect(showToast)
player:GetAttributeChangedSignal("SurvivalPhase"):Connect(updatePhase)
player:GetAttributeChangedSignal("SurvivalTime"):Connect(updateTimer)
player:GetAttributeChangedSignal("WaveIndex"):Connect(onWaveChanged)
player:GetAttributeChangedSignal("WaveTotal"):Connect(updateWave)
player:GetAttributeChangedSignal("HasHarnessKit"):Connect(onKitChanged)
player:GetAttributeChangedSignal("HarnessAvailable"):Connect(onHarnessAvailableChanged)
player:GetAttributeChangedSignal("NearRocket"):Connect(updateBoard)
player:GetAttributeChangedSignal("Boarded"):Connect(onBoardedChanged)
player:GetAttributeChangedSignal("HeldFood"):Connect(updateObjective)

updateObjective()
updateBoard()
updateTimer()
updateWave()
updatePhase()
