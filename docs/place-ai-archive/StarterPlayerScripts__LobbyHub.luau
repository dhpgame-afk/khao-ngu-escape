local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UI = require(ReplicatedStorage:WaitForChild("UIKit"))

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

UI.theme{
	Text = "#f2e6c8",
	Panel = "#563a24",
	Edge = "#b2855b",
	Accent = "#4a8240",
	Stroke = "#2a1a10",
	TitleFont = "FredokaOne",
}

-- Catalog: fixed-price weapons already defined by the game's Config
local guns = {}
local okCfg, Config = pcall(function()
	return require(ReplicatedStorage:WaitForChild("Shared", 5):WaitForChild("Config", 5))
end)
if okCfg and type(Config) == "table" and type(Config.Guns) == "table" then
	for id, def in Config.Guns do
		table.insert(guns, {
			id = id,
			name = def.displayName or id,
			price = def.price or 0,
		})
	end
	table.sort(guns, function(a, b)
		if a.price == b.price then
			return a.id < b.id
		end
		return a.price < b.price
	end)
end

local function gunName(id)
	for _, g in guns do
		if g.id == id then
			return g.name
		end
	end
	return id
end

local function ownedSet()
	local set = {}
	local raw = UI.mine("OwnedWeapons", "BBPistol")
	if type(raw) == "string" then
		for id in string.gmatch(raw, "[^,]+") do
			set[id] = true
		end
	end
	return set
end

local function cash()
	local c = UI.mine("Cash", 0)
	if type(c) ~= "number" then
		return 0
	end
	return c
end

-- ===== Screen =====
local gui = UI.screen("LobbyHub", { Order = 20 })

local bar = UI.layer(gui, "HubButtons")
bar.AnchorPoint = Vector2.new(1, 0.5)
bar.Position = UDim2.new(1, -8, 0.42, 0)
bar.Size = UDim2.new(0, 96, 0, 150)
UI.set(bar, { List = "V", Gap = 8, Align = "End" })

local modal = UI.modal("LobbyHubPanel", { List = false })
UI.set(modal, {
	Size = { 0.86, 0, 0.8, 0 },
	MinSize = { 300, 260 },
	MaxSize = { 560, 430 },
})

local currentTab = "Team"
local tabButtons = {}
local rebuild

local title = UI.title(modal, "Team", {
	Position = { 0, 14, 0, 8 },
	Size = { 0.5, 0, 0, 36 },
	TextXAlignment = "Left",
})

local cashLabel = UI.label(modal, "", {
	Position = { 0.5, -50, 0, 8 },
	Size = { 0.5, -50, 0, 36 },
	TextXAlignment = "Right",
	TextSize = 20,
	TextColor3 = "#f0b43c",
})

local function hideHub()
	UI.hide(modal)
end

local closeBtn = UI.button(modal, "", hideHub, {
	Icon = "x",
	AnchorPoint = { 1, 0 },
	Position = { 1, -8, 0, 8 },
	Size = { 0, 40, 0, 40 },
})

local tabRow = UI.layer(modal, "Tabs")
tabRow.Position = UDim2.new(0, 12, 0, 54)
tabRow.Size = UDim2.new(1, -24, 0, 44)
UI.set(tabRow, { List = "H", Gap = 8 })

local scroll = UI.new("ScrollingFrame", {
	Name = "Content",
	Position = { 0, 12, 0, 106 },
	Size = { 1, -24, 1, -118 },
	BackgroundTransparency = 1,
	BorderSizePixel = 0,
	ScrollBarThickness = 6,
	CanvasSize = UDim2.new(0, 0, 0, 0),
	AutomaticCanvasSize = Enum.AutomaticSize.Y,
	List = "V",
	Gap = 8,
}, modal)

local function clearRows()
	for _, c in scroll:GetChildren() do
		if c:IsA("GuiObject") then
			c:Destroy()
		end
	end
end

local function newRow(order, height)
	local row = UI.panel(scroll, {
		Size = { 1, -8, 0, height or 56 },
		LayoutOrder = order,
		BackgroundColor3 = "#8b623e",
	})
	return row
end

local function emptyNote(text)
	UI.label(scroll, text, {
		Size = { 1, 0, 0, 40 },
		TextSize = 18,
		TextColor3 = "#d6c4a0",
	})
end

-- ===== Tabs =====
local function renderTeam()
	clearRows()
	local list = Players:GetPlayers()
	table.sort(list, function(a, b)
		return a.Name < b.Name
	end)
	for i, p in list do
		local row = newRow(i, 56)
		local name = p.DisplayName
		if p == player then
			name = name .. " (you)"
		end
		UI.label(row, name, {
			Position = { 0, 12, 0, 4 },
			Size = { 0.55, 0, 0, 24 },
			TextXAlignment = "Left",
			TextSize = 18,
		})
		local alive = p:GetAttribute("TeamAlive")
		if alive == nil then
			alive = true
		end
		local ready = p:GetAttribute("TeamReady") == true
		local statusText = (alive and "Alive" or "Down") .. " · " .. (ready and "Ready" or "Not ready")
		UI.label(row, statusText, {
			Position = { 0, 12, 0, 28 },
			Size = { 0.55, 0, 0, 22 },
			TextXAlignment = "Left",
			TextSize = 16,
			TextColor3 = alive and (ready and "#9be37a" or "#f2e6c8") or "#ff8a7a",
		})
		local hum = p.Character and p.Character:FindFirstChildOfClass("Humanoid")
		if hum and hum.MaxHealth > 0 then
			local frac = math.clamp(hum.Health / hum.MaxHealth, 0, 1)
			local hb, setHb = UI.bar(row, {
				Position = { 0.58, 0, 0.5, -10 },
				Size = { 0.4, -8, 0, 20 },
				Fill = frac > 0.35 and "#74a852" or "#e05a4a",
				Text = true,
			})
			setHb(frac, "HP " .. math.floor(hum.Health))
		else
			UI.label(row, "HP -", {
				Position = { 0.58, 0, 0.5, -10 },
				Size = { 0.4, -8, 0, 20 },
				TextSize = 16,
				TextColor3 = "#d6c4a0",
			})
		end
	end
end

local function renderLoadout()
	clearRows()
	local owned = ownedSet()
	local equipped = UI.mine("EquippedWeapon", "BBPistol")
	local count = 0
	for i, g in guns do
		if owned[g.id] then
			count += 1
			local row = newRow(i, 56)
			local isOn = equipped == g.id
			UI.label(row, g.name, {
				Position = { 0, 12, 0, 0 },
				Size = { 0.55, 0, 1, 0 },
				TextXAlignment = "Left",
				TextSize = 20,
			})
			local b = UI.button(row, isOn and "Equipped" or "Equip", function()
				UI.fire("EquipWeapon", g.id)
			end, {
				AnchorPoint = { 1, 0.5 },
				Position = { 1, -8, 0.5, 0 },
				Size = { 0.38, 0, 0, 40 },
				MinSize = { 90, 44 },
			})
			UI.enable(b, not isOn)
		end
	end
	if count == 0 then
		emptyNote("No weapons owned yet. Visit the Shop!")
	end
end

local busy = false
local function renderShop()
	clearRows()
	local owned = ownedSet()
	local balance = cash()
	local count = 0
	for i, g in guns do
		if g.price > 0 then
			count += 1
			local row = newRow(i, 56)
			UI.label(row, g.name, {
				Position = { 0, 12, 0, 4 },
				Size = { 0.55, 0, 0, 24 },
				TextXAlignment = "Left",
				TextSize = 19,
			})
			UI.label(row, "Price: " .. UI.number(g.price), {
				Position = { 0, 12, 0, 28 },
				Size = { 0.55, 0, 0, 22 },
				TextXAlignment = "Left",
				TextSize = 16,
				TextColor3 = "#f0b43c",
			})
			local label = "Buy"
			local can = balance >= g.price
			if owned[g.id] then
				label = "Owned"
				can = false
			end
			local b = UI.button(row, label, function()
				if busy then
					return
				end
				busy = true
				local result = UI.invoke("BuyItem", g.id)
				busy = false
				if type(result) == "table" then
					UI.toast(tostring(result.message or (result.ok and "Purchased!" or "Could not buy")), 2.5, result.ok and "#9be37a" or "#ff8a7a")
				else
					UI.toast("Could not buy. Try again.", 2.5, "#ff8a7a")
				end
				rebuild()
			end, {
				AnchorPoint = { 1, 0.5 },
				Position = { 1, -8, 0.5, 0 },
				Size = { 0.38, 0, 0, 40 },
				MinSize = { 90, 44 },
			})
			UI.enable(b, can)
			if not owned[g.id] and not can then
				UI.label(row, "Need " .. UI.number(g.price - balance) .. " more", {
					Position = { 1, -8, 1, -18 },
					AnchorPoint = { 1, 0 },
					Size = { 0.38, 0, 0, 14 },
					TextSize = 12,
					TextColor3 = "#ffb0a0",
					Visible = false,
				})
			end
		end
	end
	if count == 0 then
		emptyNote("Nothing for sale right now.")
	end
end

rebuild = function()
	title.Text = currentTab
	cashLabel.Visible = currentTab == "Shop"
	cashLabel.Text = "Cash: " .. UI.number(cash())
	for name, b in tabButtons do
		b.BackgroundTransparency = name == currentTab and 0 or 0.45
	end
	if currentTab == "Team" then
		renderTeam()
	elseif currentTab == "Loadout" then
		renderLoadout()
	else
		renderShop()
	end
end

local function openHub(tab)
	if modal.Visible and currentTab == tab then
		hideHub()
		return
	end
	currentTab = tab
	rebuild()
	if not modal.Visible then
		UI.show(modal)
	end
end

for i, name in { "Team", "Loadout", "Shop" } do
	local b = UI.button(tabRow, name, function()
		currentTab = name
		rebuild()
	end, { Size = { 0.32, 0, 1, 0 }, LayoutOrder = i, MinSize = { 80, 44 } })
	tabButtons[name] = b
end

for i, name in { "Team", "Loadout", "Shop" } do
	UI.button(bar, name, function()
		openHub(name)
	end, { Size = { 0, 92, 0, 44 }, LayoutOrder = i })
end

-- ===== Live updates =====
UI.watch({ "Cash", "OwnedWeapons", "EquippedWeapon" }, function()
	if modal.Visible then
		rebuild()
	end
end)

local function refreshTeamIfOpen()
	if modal.Visible and currentTab == "Team" then
		rebuild()
	end
end

Players.PlayerAdded:Connect(refreshTeamIfOpen)
Players.PlayerRemoving:Connect(function()
	task.defer(refreshTeamIfOpen)
end)

task.spawn(function()
	while true do
		task.wait(1)
		refreshTeamIfOpen()
	end
end)

UI.on("HubNotice", UI.toast)

-- Show the buttons only while the lobby HUD is visible
local function bindLobbyVisibility()
	local lobby = playerGui:WaitForChild("LobbyUI", 15)
	local hud = lobby and lobby:FindFirstChild("HUD")
	if not hud then
		return
	end
	local function sync()
		bar.Visible = hud.Visible and lobby.Enabled
		if not bar.Visible and modal.Visible then
			hideHub()
		end
	end
	hud:GetPropertyChangedSignal("Visible"):Connect(sync)
	lobby:GetPropertyChangedSignal("Enabled"):Connect(sync)
	sync()
end
task.spawn(bindLobbyVisibility)
