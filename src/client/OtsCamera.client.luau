--!strict
-- OtsCamera: มุมมองกล้องข้ามหัวไหล่ (Over-the-Shoulder) ด้านขวา
-- หลักการ: เลื่อนจุดโฟกัสกล้อง (Humanoid.CameraOffset) ไปทางขวาของตัวละคร
-- ตัวเลขปรับแก้ได้ตามชอบ: X = ซ้าย/ขวา (บวก=ขวา), Y = สูง/ต่ำ (บวก=สูงขึ้น), Z = หน้า/หลัง
local Players = game:GetService("Players")

local SHOULDER_OFFSET = Vector3.new(2, 0.5, 0) -- ขวา 2 หน่วย ยกขึ้นเล็กน้อย

local player = Players.LocalPlayer

local function applyOffset(character: Model)
	local humanoid = character:WaitForChild("Humanoid", 10)
	if humanoid ~= nil and humanoid:IsA("Humanoid") then
		humanoid.CameraOffset = SHOULDER_OFFSET
	end
end

-- ตัวละครปัจจุบัน (กรณีสคริปต์รันช้ากว่าการเกิด)
if player.Character ~= nil then
	task.spawn(applyOffset, player.Character)
end

-- ทุกครั้งที่เกิดใหม่
player.CharacterAdded:Connect(function(character)
	applyOffset(character)
end)
