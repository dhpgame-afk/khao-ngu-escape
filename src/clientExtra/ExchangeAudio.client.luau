local ReplicatedStorage = game:GetService("ReplicatedStorage")
local SoundService = game:GetService("SoundService")
local TweenService = game:GetService("TweenService")
local Debris = game:GetService("Debris")
local notice = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("ExchangeNotice")
local last = 0
notice.OnClientEvent:Connect(function(_, success)
	if not success or os.clock() - last < 1 then
		return
	end
	last = os.clock()
	local folder = ReplicatedStorage:FindFirstChild("AgentAudio")
	local template = folder and folder:FindFirstChild("MissionCompleteChime")
	if not template or not template:IsA("Sound") then
		return
	end
	local sound = template:Clone()
	sound.Volume = 0.5
	sound.SoundGroup = SoundService:FindFirstChild("SFX")
	sound.Parent = SoundService
	local music = SoundService:FindFirstChild("Music")
	if music and music:IsA("SoundGroup") then
		TweenService:Create(music, TweenInfo.new(0.1), { Volume = 0.5 }):Play()
		task.delay(0.25, function()
			TweenService:Create(music, TweenInfo.new(0.25), { Volume = 1 }):Play()
		end)
	end
	sound:Play()
	Debris:AddItem(sound, math.max(sound.TimeLength + 1, 5))
end)
