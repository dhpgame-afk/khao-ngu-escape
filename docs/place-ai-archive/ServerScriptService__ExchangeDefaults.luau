local Players = game:GetService("Players")
local state = game:GetService("ReplicatedStorage"):WaitForChild("GameState")
local defaults = state:WaitForChild("PlayerDefaults")
local function initialize(player)
    for name, value in pairs(defaults:GetAttributes()) do
        if player:GetAttribute(name) == nil then
            player:SetAttribute(name, value)
        end
    end
end
Players.PlayerAdded:Connect(initialize)
for _, player in ipairs(Players:GetPlayers()) do
    initialize(player)
end