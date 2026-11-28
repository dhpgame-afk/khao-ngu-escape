local Players = game:GetService('Players')
local CollectionService = game:GetService('CollectionService')
local player = Players.LocalPlayer

local function refresh(model)
 if not model:IsA('Model') then return end
 local available = player:GetAttribute('HarnessAvailable') == true and player:GetAttribute('HasHarnessKit') ~= true
 for _, item in model:GetDescendants() do
  if item:IsA('BasePart') then
   item.LocalTransparencyModifier = if available then 0 else 1
  elseif item:IsA('ProximityPrompt') and item.Name == 'CollectHarnessPrompt' then
   item.Enabled = available
  end
 end
end

local connected = {}
local function watch(model)
 if connected[model] or not model:IsA('Model') then return end
 connected[model] = true
 refresh(model)
 model.DescendantAdded:Connect(function() refresh(model) end)
 model.Destroying:Connect(function() connected[model] = nil end)
end
local function refreshAll()
 for _, model in CollectionService:GetTagged('HarnessPickup') do refresh(model) end
end
CollectionService:GetInstanceAddedSignal('HarnessPickup'):Connect(watch)
for _, model in CollectionService:GetTagged('HarnessPickup') do watch(model) end
player:GetAttributeChangedSignal('HarnessAvailable'):Connect(refreshAll)
player:GetAttributeChangedSignal('HasHarnessKit'):Connect(refreshAll)