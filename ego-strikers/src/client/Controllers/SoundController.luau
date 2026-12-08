-- All game audio. Sounds are local (each client plays its own from replicated events), grouped
-- into three SoundGroups whose volumes follow the settings menu. Sound ids and mix levels are
-- in AudioConfig; the ids there are stand-ins until real assets are uploaded.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local SoundService = game:GetService("SoundService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local AudioConfig = require(Shared.Config.AudioConfig)
local AnimationConfig = require(Shared.Config.AnimationConfig)
local AbilityConfig = require(Shared.Config.AbilityConfig)
local UiFx = require(script.Parent.Parent:WaitForChild("Util"):WaitForChild("UiFx"))

local Remotes = ReplicatedStorage:WaitForChild("Remotes")
local BallRemote = Remotes:WaitForChild("BallRemote")
local AbilityRemote = Remotes:WaitForChild("AbilityRemote")
local MatchRemote = Remotes:WaitForChild("MatchRemote")
local MatchState = ReplicatedStorage:WaitForChild("MatchState")

local localPlayer = Players.LocalPlayer

local GROUP_SETTING = { Sfx = "sfxVolume", Ui = "uiVolume", Crowd = "crowdVolume" }
local ABILITY_SOUNDS = {
	LightningDash = "Dash",
	QuickTurn = "Skill",
	Elastico = "Skill",
	FieldVision = "Vision",
}

local SoundController = {}

local groups: { [string]: SoundGroup } = {}
local rng = Random.new()

local function rootOf(userId: number): BasePart?
	local player = Players:GetPlayerByUserId(userId)
	local character = player and player.Character
	return character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
end

local function makeSound(name: string): (Sound?, any)
	local def = AudioConfig.Sounds[name]
	if not def or def.Id == "" then
		return nil, def
	end
	local sound = Instance.new("Sound")
	sound.Name = name
	sound.SoundId = def.Id
	sound.Volume = def.Volume
	sound.PlaybackSpeed = def.Speed
	sound.SoundGroup = groups[def.Group]
	return sound, def
end

-- Plays a sound from AudioConfig. position: where a spatial sound comes from (ignored for
-- non-spatial sounds; without it a spatial sound plays flat). volumeScale: 0..1 multiplier.
function SoundController.Play(name: string, position: Vector3?, volumeScale: number?)
	local sound, def = makeSound(name)
	if not sound then
		return
	end
	sound.Volume *= volumeScale or 1
	sound.PlaybackSpeed *= 1 + rng:NextNumber(-AudioConfig.PitchJitter, AudioConfig.PitchJitter)

	local holder: Instance = sound
	if def.Spatial and position then
		-- A sound only falls off with distance when it sits on a part or attachment.
		local attachment = Instance.new("Attachment")
		attachment.WorldPosition = position
		attachment.Parent = Workspace.Terrain
		sound.RollOffMode = Enum.RollOffMode.InverseTapered
		sound.RollOffMinDistance = AudioConfig.RollOffMin
		sound.RollOffMaxDistance = AudioConfig.RollOffMax
		sound.Parent = attachment
		holder = attachment
	else
		sound.Parent = SoundService
	end
	sound.Ended:Once(function()
		holder:Destroy()
	end)
	-- Safety net if the asset never loads (Ended would not fire).
	task.delay(12, function()
		if holder.Parent then
			holder:Destroy()
		end
	end)
	sound:Play()
end

local function ballPosition(): Vector3?
	local ball = Workspace:FindFirstChild("Ball")
	return if ball and ball:IsA("BasePart") then ball.Position else nil
end

local function onAction(kind: string, userId: number, data: any)
	if type(data) ~= "table" then
		return
	end
	local root = rootOf(userId)
	local position = if root then root.Position else ballPosition()
	if kind == "Kick" then
		local power = if type(data.power) == "number" then data.power else 0.5
		if power >= AnimationConfig.PowerKickThreshold then
			SoundController.Play("KickPower", position)
			SoundController.Play("KickHard", position)
		elseif data.kind == "Pass" or power < 0.45 then
			SoundController.Play("KickSoft", position)
		else
			SoundController.Play("KickHard", position, 0.5 + power * 0.5)
		end
	elseif kind == "Dive" then
		SoundController.Play("TackleSlide", position)
	elseif kind == "Save" then
		SoundController.Play(if data.parry then "KeeperParry" else "KeeperCatch", position)
	elseif kind == "Tackle" then
		SoundController.Play("TackleSlide", position)
		if data.success then
			SoundController.Play("TackleHit", position)
		end
	end
end

local function watchMatch()
	-- Countdown ticks and the kickoff whistle come from the replicated phase clock.
	local lastSecond = -1
	local lastPhase = MatchState:GetAttribute("Phase")
	RunService.Heartbeat:Connect(function()
		local phase = MatchState:GetAttribute("Phase")
		if phase == "Countdown" then
			local left = math.ceil((MatchState:GetAttribute("PhaseEndsAt") or 0) - Workspace:GetServerTimeNow())
			if left ~= lastSecond and left > 0 then
				lastSecond = left
				SoundController.Play("CountdownTick")
			end
		else
			lastSecond = -1
		end
		if phase ~= lastPhase then
			if phase == "Playing" and lastPhase == "Countdown" then
				SoundController.Play("Kickoff")
			end
			lastPhase = phase
		end
	end)
end

local function watchBall()
	-- Touches and bounces are read from the replicated ball; nothing extra is sent for them.
	local lastCarrier = 0
	local lastVelocityY = 0
	RunService.Heartbeat:Connect(function()
		local ball = Workspace:FindFirstChild("Ball")
		if not ball or not ball:IsA("BasePart") then
			return
		end
		local carrierId = ball:GetAttribute("CarrierUserId") or 0
		if carrierId ~= lastCarrier then
			if carrierId ~= 0 then
				SoundController.Play("BallTouch", ball.Position)
			end
			lastCarrier = carrierId
		end
		local velocityY = ball.AssemblyLinearVelocity.Y
		if carrierId == 0 and lastVelocityY < -12 and velocityY > 2 then
			SoundController.Play("BallBounce", ball.Position, math.clamp(-lastVelocityY / 60, 0.3, 1))
		end
		lastVelocityY = velocityY
	end)
end

local function watchEgo()
	local wasFull = false
	localPlayer:GetAttributeChangedSignal("Ego"):Connect(function()
		local full = (localPlayer:GetAttribute("Ego") or 0) >= AbilityConfig.Ego.MeterMax
		if full and not wasFull then
			SoundController.Play("EgoFull")
		end
		wasFull = full
	end)
end

function SoundController.Start(ctx)
	for groupName in GROUP_SETTING do
		local group = Instance.new("SoundGroup")
		group.Name = `EgoStrikers{groupName}`
		group.Parent = SoundService
		groups[groupName] = group
	end
	ctx.Settings.OnChanged(function(key: string)
		for groupName, settingKey in GROUP_SETTING do
			if settingKey == key then
				groups[groupName].Volume = ctx.Settings.GetVolume(key)
			end
		end
	end)

	UiFx.setClickHandler(function()
		SoundController.Play("UiClick")
	end)

	BallRemote.OnClientEvent:Connect(function(kind: string, a: any, b: any, c: any)
		if kind == "Action" and type(b) == "number" then
			onAction(a, b, c)
		end
	end)
	AbilityRemote.OnClientEvent:Connect(function(kind: string, a: any, b: any, c: any)
		if kind == "Fx" and type(b) == "number" then
			local name = ABILITY_SOUNDS[a]
			local root = rootOf(b)
			if not root and type(c) == "table" and type(c.botName) == "string" then
				local folder = Workspace:FindFirstChild("Bots")
				local bot = folder and folder:FindFirstChild(c.botName)
				root = bot and bot:FindFirstChild("HumanoidRootPart") :: BasePart?
			end
			if name and root then
				SoundController.Play(name, root.Position)
			end
		elseif kind == "Awakening" then
			SoundController.Play("Awakening")
			SoundController.Play("AwakeningBass")
		elseif kind == "EquipResult" and a == false then
			SoundController.Play("UiError")
		end
	end)
	MatchRemote.OnClientEvent:Connect(function(kind: string, data: any)
		if kind == "Goal" then
			SoundController.Play("Goal", nil, if type(data) == "table" and data.practice then 0.4 else 1)
		elseif kind == "MatchEnded" then
			SoundController.Play("FullTime")
		elseif kind == "Rewards" and type(data) == "table" and data.eligible then
			SoundController.Play("Rewards")
		end
	end)

	watchMatch()
	watchBall()
	watchEgo()

	local loop = makeSound("CrowdLoop")
	if loop then
		loop.Looped = true
		loop.Parent = SoundService
		loop:Play()
	end
end

return SoundController
