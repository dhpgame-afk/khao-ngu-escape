-- Checkpoint: แจกชุดรัดข้อต่อ (harness kit) ให้ผู้เล่นที่วางตะกร้าอาหารบนโต๊ะกุฏิ
-- ห้องนักบิน (PassengerPod) ถูกลบออกแล้ว: ผู้เล่นยืนในวงกลมรอบบั้งไฟแทนการนั่งที่นั่ง (ดูโมดูล Rocket / Mission)
local Players = game:GetService('Players')
local SS = game:GetService('ServerStorage')
local Mission = require(script.Parent.Mission)
local Checkpoint = {}
local function kitTemplate()
 local folder = SS:FindFirstChild('AgentArt')
 return folder and folder:FindFirstChild('LaunchHarnessKit')
end
function Checkpoint.available()
 local t = kitTemplate()
 return t ~= nil and (t:IsA('Model') or t:IsA('BasePart'))
end
function Checkpoint.grant(player)
 -- แจกซ้ำได้เมื่อชุดหายไปตามตัวละคร (เช่น เกิดใหม่) แต่ยังไม่มีชุดติดตัว
 local existing = player.Character and player.Character:FindFirstChild('CarriedLaunchHarnessKit')
 if player:GetAttribute('HasHarnessKit') and existing then return false end
 local t = kitTemplate()
 local c = player.Character
 local root = c and c:FindFirstChild('HumanoidRootPart')
 if not t or not root then return false end
 local copy = t:Clone()
 copy.Name = 'CarriedLaunchHarnessKit'
 local parts = {}
 if copy:IsA('BasePart') then table.insert(parts, copy) end
 for _, d in copy:GetDescendants() do if d:IsA('BasePart') then table.insert(parts, d) end end
 if #parts == 0 then copy:Destroy() return false end
 for _, p in parts do p.Anchored = false p.CanCollide = false p.CanTouch = false p.Massless = true end
 copy.Parent = c
 if copy:IsA('Model') then copy:PivotTo(root.CFrame * CFrame.new(0, 0, 1.4)) else copy.CFrame = root.CFrame * CFrame.new(0, 0, 1.4) end
 local main = parts[1]
 for _, p in parts do if p ~= main then local w = Instance.new('WeldConstraint') w.Part0 = main w.Part1 = p w.Parent = main end end
 local w = Instance.new('WeldConstraint') w.Part0 = root w.Part1 = main w.Parent = main
 player:SetAttribute('HasHarnessKit', true)
 return true
end
-- เกิดใหม่ขณะถือชุดอยู่: ชุดหายไปพร้อมตัวละครเดิม → แจกชุดใหม่ให้ตัวละครใหม่
local function onCharacterAdded(player, character)
 if not player:GetAttribute('HasHarnessKit') then return end
 if character:FindFirstChild('CarriedLaunchHarnessKit') then return end
 task.spawn(function()
  character:WaitForChild('HumanoidRootPart', 10)
  if player.Parent == Players and player:GetAttribute('HasHarnessKit') and not character:FindFirstChild('CarriedLaunchHarnessKit') then
   Checkpoint.grant(player)
  end
 end)
end

function Checkpoint.init()
 local cottage = workspace:WaitForChild('CottageCharacters')
 local rewards = cottage:WaitForChild('KeeperRewards')
 local display = rewards:WaitForChild('LaunchHarnessKit')
 local anchor = display:FindFirstChild('HarnessPickupAnchor', true)
 if anchor and anchor:IsA('Attachment') then
  local prompt = anchor:WaitForChild('CollectHarnessPrompt')
  prompt.Triggered:Connect(function(player)
   local notice = game:GetService('ReplicatedStorage'):WaitForChild('Remotes'):WaitForChild('ExchangeNotice')
   if player:GetAttribute('HarnessAvailable') ~= true or player:GetAttribute('HasHarnessKit') == true then
    notice:FireClient(player, 'Deliver the food basket to receive a harness.', false)
    return
   end
   local c = player.Character
   local root = c and c:FindFirstChild('HumanoidRootPart')
   local humanoid = c and c:FindFirstChildOfClass('Humanoid')
   if not root or not humanoid or humanoid.Health <= 0 or not Mission.canInteract(player) then
    notice:FireClient(player, 'Stand up and return to the mission to collect your harness.', false)
    return
   end
   if (root.Position - anchor.WorldPosition).Magnitude > 12 then
    notice:FireClient(player, 'Move closer to the harness beside the keeper.', false)
    return
   end
   -- No yield between checking the entitlement and consuming it.
   player:SetAttribute('HarnessAvailable', false)
   if not Checkpoint.grant(player) then
    player:SetAttribute('HarnessAvailable', true)
    notice:FireClient(player, 'Could not collect the harness. Please try again.', false)
   end
  end)
 else
  warn('[Checkpoint] Harness pickup anchor is missing')
 end
 local function setup(player)
  player.CharacterAdded:Connect(function(c)
   onCharacterAdded(player, c)
  end)
  if player.Character then
   onCharacterAdded(player, player.Character)
  end
 end
 Players.PlayerAdded:Connect(setup)
 for _, player in Players:GetPlayers() do
  setup(player)
 end

 -- กลับห้องรอ (จบภารกิจ): ล้างชุดของทุกคน ไม่ให้สถานะติดไปภารกิจถัดไป
 Mission.PhaseChanged:Connect(function(newPhase)
  if newPhase ~= 'Lobby' then return end
  for _, player in Players:GetPlayers() do
   player:SetAttribute('HarnessAvailable', false)
   player:SetAttribute('HarnessDelivered', false)
   if player:GetAttribute('HasHarnessKit') then
    player:SetAttribute('HasHarnessKit', false)
   end
   local c = player.Character
   local kit = c and c:FindFirstChild('CarriedLaunchHarnessKit')
   if kit then
    kit:Destroy()
   end
  end
 end)
end
return Checkpoint