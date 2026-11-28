--[[
	ธีม "ป่าบ้านนอก" สำหรับ Lobby UI ทุกหน้า
	ใช้: local Theme = require(game.ReplicatedStorage.LobbyTheme)
]]

local LobbyTheme = {}

-- สีหลัก: ไม้ ใบไม้ ครีม
LobbyTheme.Colors = {
	WoodDark = Color3.fromRGB(86, 58, 36),      -- ไม้เข้ม
	Wood = Color3.fromRGB(139, 98, 62),        -- ไม้กลาง
	WoodLight = Color3.fromRGB(178, 133, 91),   -- ไม้อ่อน
	LeafDark = Color3.fromRGB(46, 94, 54),     -- ใบไม้เข้ม
	Leaf = Color3.fromRGB(74, 130, 64),        -- ใบไม้เขียว
	LeafLight = Color3.fromRGB(116, 168, 82),  -- ใบไม้อ่อน
	Cream = Color3.fromRGB(242, 230, 200),     -- ตัวอักษรครีม
	CreamDim = Color3.fromRGB(214, 196, 160),  -- ครีมหม่น
	Sun = Color3.fromRGB(240, 180, 60),         -- อาทิตย์อ่อน (ไฮไลต์)
}

-- ฟอนต์
LobbyTheme.Fonts = {
	Title = Enum.Font.FredokaOne,
	Body = Enum.Font.GothamMedium,
	Button = Enum.Font.FredokaOne,
}

-- ขนาดตัวอักษร
LobbyTheme.TextSizes = {
	Title = 32,
	Header = 24,
	Body = 18,
	Button = 20,
	Small = 14,
}

-- ค่า UI ทั่วไป
LobbyTheme.Layout = {
	CornerRadius = UDim.new(0, 12),
	StrokeThickness = 3,
	Padding = 12,
	ButtonSize = UDim2.fromOffset(240, 56),
}

-- เสียงคลิกปุ่ม (จะถูกใช้ในส่วนที่ 8)
LobbyTheme.Sounds = {
	Click = "rbxassetid://6895079853",
	Hover = "rbxassetid://6895079853",
}

return LobbyTheme