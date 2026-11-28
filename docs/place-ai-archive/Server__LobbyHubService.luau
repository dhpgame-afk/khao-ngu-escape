local Players = game:GetService('Players')
local ReplicatedStorage = game:GetService('ReplicatedStorage')
local Config = require(ReplicatedStorage:WaitForChild('Shared'):WaitForChild('Config'))
local PlayerData = require(script.Parent:WaitForChild('PlayerData'))
local Combat = require(script.Parent:WaitForChild('Combat'))
local Mission = require(script.Parent:WaitForChild('Mission'))
local PlayerHealth = require(script.Parent:WaitForChild('PlayerHealth'))
local Hub = {}
local lastPurchase = {}

local function fail(message)
 return {ok = false, message = message}
end

local function buy(player, id)
 if type(id) ~= 'string' then return fail('Invalid item.') end
 local item = Config.Guns[id]
 if not item or type(item.price) ~= 'number' or item.price <= 0 or item.price % 1 ~= 0 then return fail('That item is not available in the shop.') end
 local now = os.clock()
 if lastPurchase[player] and now - lastPurchase[player] < Config.Shop.RequestCooldownSeconds then return fail('Please wait before buying again.') end
 lastPurchase[player] = now
 local data = PlayerData.get(player)
 if not data then return fail('Your inventory is still loading. Please try again.') end
 if not PlayerData.canTransact(player) then return fail('Your data cannot be saved right now. Please try again later.') end
 if PlayerData.hasGun(player, id) then return fail('You already own this weapon.') end
 if #data.ownedGuns >= Config.Shop.MaxGunsOwned then return fail('Your weapon inventory is full.') end
 if data.money < item.price then return fail('Not enough cash.') end
 -- These mutations do not yield; no other purchase can interleave.
 if not PlayerData.spendMoney(player, item.price) then return fail('Not enough cash.') end
 if not PlayerData.addGun(player, id) then
  PlayerData.addMoney(player, item.price)
  return fail('Purchase failed; your cash was returned.')
 end
 return {ok = true, message = 'Purchased ' .. item.displayName .. '.'}
end

function Hub.init()
 local remotes = ReplicatedStorage:WaitForChild('Remotes')
 local equip = remotes:WaitForChild('EquipWeapon')
 local buyItem = remotes:WaitForChild('BuyItem')
 local notice = remotes:WaitForChild('HubNotice')
 equip.OnServerEvent:Connect(function(player, id)
  if type(id) ~= 'string' or not Config.Guns[id] or not PlayerData.hasGun(player, id) then
   notice:FireClient(player, 'You can only equip a weapon you own.', false)
   return
  end
  if not Combat.selectForHub(player, id) then
   notice:FireClient(player, 'Your character is not ready to equip. Try again.', false)
   return
  end
  notice:FireClient(player, 'Equipped ' .. Config.Guns[id].displayName .. '.', true)
 end)
 buyItem.OnServerInvoke = function(player, id)
  local ok, result = pcall(buy, player, id)
  if not ok then warn('[LobbyHub] purchase failed:', result) return fail('Purchase failed. Please try again.') end
  return result
 end
 Players.PlayerRemoving:Connect(function(player) lastPurchase[player] = nil end)
 task.spawn(function()
  while true do
   for _, player in Players:GetPlayers() do
    local data = PlayerData.get(player)
    if data then
     player:SetAttribute('Cash', data.money)
     player:SetAttribute('OwnedWeapons', table.concat(data.ownedGuns, ','))
    end
    player:SetAttribute('TeamReady', Mission.isReadyForHub(player))
    player:SetAttribute('TeamAlive', PlayerHealth.getState(player) == 'Alive')
   end
   task.wait(0.5)
  end
 end)
end
return Hub