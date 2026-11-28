local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")
local remotes = RS:WaitForChild("Remotes")
local placeFood = remotes:WaitForChild("PlaceFood")
local noticeRemote = remotes:WaitForChild("ExchangeNotice")

local gui = Instance.new("ScreenGui")
gui.Name = "ExchangeUi"
gui.ResetOnSpawn = false
gui.ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets
gui.Parent = playerGui

local function stroke(parent, thickness)
	local s = Instance.new("UIStroke")
	s.ApplyStrokeMode = Enum.ApplyStrokeMode.Contextual
	s.Thickness = thickness or 2
	s.Color = Color3.fromRGB(70, 35, 20)
	s.Parent = parent
	return s
end

-- Place button (above the bottom-right action cluster, clear of thumbstick)
local button = Instance.new("TextButton")
button.Name = "PlaceButton"
button.AnchorPoint = Vector2.new(1, 1)
button.Position = UDim2.new(1, -16, 1, -230)
button.Size = UDim2.new(0.28, 0, 0.12, 0)
button.BackgroundColor3 = Color3.fromRGB(255, 170, 60)
button.Font = Enum.Font.FredokaOne
button.Text = "Place on table"
button.TextScaled = true
button.TextColor3 = Color3.new(1, 1, 1)
button.AutoButtonColor = false
button.Visible = false
button.Parent = gui
local bc = Instance.new("UICorner")
bc.CornerRadius = UDim.new(0, 14)
bc.Parent = button
local bsc = Instance.new("UISizeConstraint")
bsc.MinSize = Vector2.new(120, 48)
bsc.MaxSize = Vector2.new(260, 70)
bsc.Parent = button
local bpad = Instance.new("UIPadding")
bpad.PaddingTop = UDim.new(0, 6)
bpad.PaddingBottom = UDim.new(0, 6)
bpad.PaddingLeft = UDim.new(0, 8)
bpad.PaddingRight = UDim.new(0, 8)
bpad.Parent = button
local bstroke = stroke(button, 2)
local bscale = Instance.new("UIScale")
bscale.Parent = button

-- Held food chip
local held = Instance.new("TextLabel")
held.Name = "HeldChip"
held.AnchorPoint = Vector2.new(0.5, 0)
held.Position = UDim2.new(0.5, 0, 0, 8)
held.Size = UDim2.new(0.4, 0, 0.07, 0)
held.BackgroundColor3 = Color3.fromRGB(60, 40, 30)
held.BackgroundTransparency = 0.25
held.Font = Enum.Font.GothamBold
held.TextScaled = true
held.TextColor3 = Color3.new(1, 1, 1)
held.Visible = false
held.Parent = gui
local hc = Instance.new("UICorner")
hc.CornerRadius = UDim.new(0, 10)
hc.Parent = held
local hsc = Instance.new("UISizeConstraint")
hsc.MinSize = Vector2.new(160, 32)
hsc.MaxSize = Vector2.new(360, 48)
hsc.Parent = held
stroke(held, 1.5)

-- Candy counter
local candy = Instance.new("TextLabel")
candy.Name = "CandyCount"
candy.AnchorPoint = Vector2.new(1, 0)
candy.Position = UDim2.new(1, -12, 0, 8)
candy.Size = UDim2.new(0.18, 0, 0.07, 0)
candy.BackgroundColor3 = Color3.fromRGB(230, 80, 140)
candy.BackgroundTransparency = 0.1
candy.Font = Enum.Font.GothamBold
candy.TextScaled = true
candy.TextColor3 = Color3.new(1, 1, 1)
candy.Text = "🍬 0"
candy.Parent = gui
local cc = Instance.new("UICorner")
cc.CornerRadius = UDim.new(0, 10)
cc.Parent = candy
local csc = Instance.new("UISizeConstraint")
csc.MinSize = Vector2.new(80, 32)
csc.MaxSize = Vector2.new(160, 48)
csc.Parent = candy
stroke(candy, 1.5)

-- Toast
local toast = Instance.new("TextLabel")
toast.Name = "Toast"
toast.AnchorPoint = Vector2.new(0.5, 0)
toast.Position = UDim2.new(0.5, 0, 0.16, 0)
toast.Size = UDim2.new(0.6, 0, 0.1, 0)
toast.BackgroundColor3 = Color3.fromRGB(60, 40, 30)
toast.BackgroundTransparency = 1
toast.Font = Enum.Font.GothamBold
toast.TextScaled = true
toast.TextTransparency = 1
toast.TextColor3 = Color3.new(1, 1, 1)
toast.Visible = false
toast.Parent = gui
local tc = Instance.new("UICorner")
tc.CornerRadius = UDim.new(0, 14)
tc.Parent = toast
local tsc = Instance.new("UISizeConstraint")
tsc.MinSize = Vector2.new(220, 44)
tsc.MaxSize = Vector2.new(560, 80)
tsc.Parent = toast
local tpad = Instance.new("UIPadding")
tpad.PaddingTop = UDim.new(0, 6)
tpad.PaddingBottom = UDim.new(0, 6)
tpad.PaddingLeft = UDim.new(0, 12)
tpad.PaddingRight = UDim.new(0, 12)
tpad.Parent = toast
local tstroke = stroke(toast, 2)
tstroke.Transparency = 1

local toastToken = 0

local function showToast(message, success)
	toastToken += 1
	local token = toastToken
	toast.Text = tostring(message)
	toast.BackgroundColor3 = success and Color3.fromRGB(60, 150, 80) or Color3.fromRGB(170, 70, 60)
	toast.Visible = true
	local info = TweenInfo.new(0.25, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
	TweenService:Create(toast, info, { BackgroundTransparency = 0.1, TextTransparency = 0 }):Play()
	TweenService:Create(tstroke, info, { Transparency = 0 }):Play()
	task.delay(3, function()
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

local function updateHeld()
	local food = player:GetAttribute("HeldFood")
	local has = type(food) == "string" and food ~= ""
	held.Text = has and ("Carrying: " .. food) or ""
	held.Visible = has
	if has and not button.Visible then
		button.Visible = true
		bscale.Scale = 0.6
		TweenService:Create(bscale, TweenInfo.new(0.25, Enum.EasingStyle.Back), { Scale = 1 }):Play()
	elseif not has then
		button.Visible = false
	end
end

local function updateCandy()
	local n = player:GetAttribute("Candy") or 0
	candy.Text = "🍬 " .. tostring(n)
end

button.MouseEnter:Connect(function()
	TweenService:Create(bscale, TweenInfo.new(0.1), { Scale = 1.07 }):Play()
end)
button.MouseLeave:Connect(function()
	TweenService:Create(bscale, TweenInfo.new(0.1), { Scale = 1 }):Play()
end)
button.InputBegan:Connect(function(input)
	if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
		TweenService:Create(bscale, TweenInfo.new(0.06), { Scale = 0.92 }):Play()
	end
end)
button.Activated:Connect(function()
	TweenService:Create(bscale, TweenInfo.new(0.1), { Scale = 1 }):Play()
	placeFood:FireServer()
end)

noticeRemote.OnClientEvent:Connect(showToast)
player:GetAttributeChangedSignal("HeldFood"):Connect(updateHeld)
player:GetAttributeChangedSignal("Candy"):Connect(updateCandy)
updateHeld()
updateCandy()

if not UserInputService.TouchEnabled then
	showToast("Pick up the food basket, then press Place on the hut table", true)
end
