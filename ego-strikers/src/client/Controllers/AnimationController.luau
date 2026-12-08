-- Action animations for every character: kick, pass, tackle slide, stumble, celebration,
-- Awakening and the goalkeeper's dive. A keeper holding the ball keeps their arms out in
-- front for as long as they hold it. Each client animates all characters locally from replicated events, so nothing
-- extra is sent and nothing here affects gameplay.
--
-- Two ways to play an action (see AnimationConfig):
--   * AssetId set: the uploaded animation plays through the character's Animator.
--   * AssetId empty: a procedural pose. Joint offsets are blended over whatever the default
--     Animate script is playing by writing Motor6D.Transform in RunService.Stepped, which
--     runs after the Animator has written its pose for the frame. R15 rigs only.
--
-- Angle convention for R15 joints (degrees, about the joint's own axes):
--   X+ swings a limb forward, X- backward. Z+ lifts a right limb out to the side, Z- a left one.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local AnimationConfig = require(Shared.Config.AnimationConfig)

local Remotes = ReplicatedStorage:WaitForChild("Remotes")
local BallRemote = Remotes:WaitForChild("BallRemote")
local AbilityRemote = Remotes:WaitForChild("AbilityRemote")
local MatchRemote = Remotes:WaitForChild("MatchRemote")

local AnimationController = {}

type Pose = { [string]: CFrame }
type Active = { name: string, startedAt: number, seconds: number }

local rng = Random.new()
local active: { [Model]: Active } = {}
-- motors[character][jointName] = Motor6D (weak keys: characters are dropped when destroyed)
local motors: { [Model]: { [string]: Motor6D } } = setmetatable({}, { __mode = "k" }) :: any
local tracks: { [Model]: { [string]: AnimationTrack } } = setmetatable({}, { __mode = "k" }) :: any

local function rot(x: number, y: number?, z: number?): CFrame
	return CFrame.Angles(math.rad(x), math.rad(y or 0), math.rad(z or 0))
end

-- 0 → 1 → 0 between a and b, peaking at the middle.
local function bump(t: number, a: number, b: number): number
	if t <= a or t >= b then
		return 0
	end
	return math.sin((t - a) / (b - a) * math.pi)
end

-- 0 before a, 1 after b, smooth in between.
local function ramp(t: number, a: number, b: number): number
	local x = math.clamp((t - a) / (b - a), 0, 1)
	return x * x * (3 - 2 * x)
end

-- Poses: t runs 0..1 over the action. Return offsets only for the joints the action uses.
local poses: { [string]: (number) -> Pose } = {}

local function kickPose(t: number, swing: number, lean: number): Pose
	local windUp = bump(t, 0, 0.45)
	local strike = ramp(t, 0.3, 0.5) * (1 - ramp(t, 0.7, 1))
	return {
		RightHip = rot(-45 * windUp + swing * strike, 0, 0),
		RightKnee = rot(-70 * windUp * (1 - strike), 0, 0),
		Waist = rot(lean * strike - 6 * windUp, -15 * strike, 0),
		LeftShoulder = rot(50 * strike, 0, -20 * strike),
		RightShoulder = rot(-40 * strike, 0, 25 * strike),
	}
end

function poses.Kick(t: number): Pose
	return kickPose(t, 80, 10)
end

function poses.PowerKick(t: number): Pose
	return kickPose(t, 105, 18)
end

function poses.Pass(t: number): Pose
	local strike = bump(t, 0.1, 0.9)
	return {
		RightHip = rot(45 * strike, -35 * strike, 0),
		RightKnee = rot(-15 * strike, 0, 0),
		Waist = rot(-5 * strike, -10 * strike, 0),
		LeftShoulder = rot(20 * strike, 0, -15 * strike),
	}
end

function poses.Tackle(t: number): Pose
	local slide = ramp(t, 0, 0.2) * (1 - ramp(t, 0.75, 1))
	return {
		-- Drop the hips and lean back, lead leg straight out, trailing leg tucked.
		Root = CFrame.new(0, -1.2 * slide, 0) * rot(38 * slide, 0, 0),
		RightHip = rot(50 * slide, 0, 0),
		LeftHip = rot(15 * slide, 0, 0),
		LeftKnee = rot(-85 * slide, 0, 0),
		RightShoulder = rot(-50 * slide, 0, 30 * slide),
		LeftShoulder = rot(-50 * slide, 0, -30 * slide),
	}
end

function poses.Stumble(t: number): Pose
	local fall = bump(t, 0, 1)
	local flail = math.sin(t * math.pi * 5) * fall
	return {
		Waist = rot(-35 * fall, 12 * flail, 0),
		Neck = rot(-15 * fall, 0, 0),
		RightShoulder = rot(30 * flail, 0, 70 * fall),
		LeftShoulder = rot(-30 * flail, 0, -70 * fall),
		Root = rot(-10 * fall, 0, 8 * flail),
	}
end

function poses.Celebrate(t: number): Pose
	local up = ramp(t, 0, 0.12) * (1 - ramp(t, 0.88, 1))
	local wave = math.sin(t * math.pi * 10)
	local hop = math.abs(math.sin(t * math.pi * 5)) * up
	return {
		RightShoulder = rot(165 * up, 0, (15 + 12 * wave) * up),
		LeftShoulder = rot(165 * up, 0, (-15 + 12 * wave) * up),
		Waist = rot(8 * up, 0, 0),
		Neck = rot(15 * up, 0, 0),
		Root = CFrame.new(0, 0.7 * hop, 0),
		RightKnee = rot(-25 * hop, 0, 0),
		LeftKnee = rot(-25 * hop, 0, 0),
	}
end

function poses.Awaken(t: number): Pose
	local hold = ramp(t, 0, 0.25) * (1 - ramp(t, 0.8, 1))
	local shake = math.sin(t * math.pi * 24) * hold
	return {
		RightShoulder = rot(-15 * hold, 0, 75 * hold + 3 * shake),
		LeftShoulder = rot(-15 * hold, 0, -75 * hold - 3 * shake),
		Waist = rot(16 * hold, 0, 0),
		Neck = rot(22 * hold, 0, 0),
		RightHip = rot(0, 0, 10 * hold),
		LeftHip = rot(0, 0, -10 * hold),
	}
end

function poses.Dive(t: number): Pose
	local stretch = ramp(t, 0, 0.2) * (1 - ramp(t, 0.8, 1))
	return {
		-- Body tips over sideways and drops, both arms reach overhead.
		Root = CFrame.new(0, -1.4 * stretch, 0) * rot(0, 0, 70 * stretch),
		RightShoulder = rot(170 * stretch, 0, 10 * stretch),
		LeftShoulder = rot(170 * stretch, 0, -10 * stretch),
		Waist = rot(0, 0, 10 * stretch),
		RightHip = rot(0, 0, 15 * stretch),
		LeftKnee = rot(-30 * stretch, 0, 0),
	}
end

function poses.Header(t: number): Pose
	local back = bump(t, 0, 0.5)
	local snap = ramp(t, 0.35, 0.55) * (1 - ramp(t, 0.75, 1))
	return {
		-- Lean back, then snap the head and chest forward through the ball.
		Waist = rot(14 * back - 32 * snap, 0, 0),
		Neck = rot(12 * back - 30 * snap, 0, 0),
		RightShoulder = rot(-35 * snap, 0, 35 * back),
		LeftShoulder = rot(-35 * snap, 0, -35 * back),
	}
end

-- Held for as long as a keeper has the ball in their hands.
local HOLD_POSE: Pose = {
	RightShoulder = rot(80, 0, -18),
	LeftShoulder = rot(80, 0, 18),
}

local function motorFor(character: Model, jointName: string): Motor6D?
	local cache = motors[character]
	if not cache then
		cache = {}
		motors[character] = cache
	end
	local motor = cache[jointName]
	if motor and motor.Parent then
		return motor
	end
	local found = character:FindFirstChild(jointName, true)
	if found and found:IsA("Motor6D") then
		cache[jointName] = found
		return found
	end
	return nil
end

local function playAsset(character: Model, name: string, assetId: string): boolean
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	local animator = humanoid and humanoid:FindFirstChildOfClass("Animator")
	if not animator then
		return false
	end
	local cache = tracks[character]
	if not cache then
		cache = {}
		tracks[character] = cache
	end
	local track = cache[name]
	if not track then
		local animation = Instance.new("Animation")
		animation.AnimationId = assetId
		local ok, loaded = pcall(function()
			return animator:LoadAnimation(animation)
		end)
		if not ok then
			return false
		end
		track = loaded
		track.Priority = Enum.AnimationPriority.Action
		track.Looped = false
		cache[name] = track
	end
	track:Play(0.08)
	return true
end

-- A bot's character, from the model name the server sends with its actions.
local function botCharacter(name: any): Model?
	local folder = Workspace:FindFirstChild("Bots")
	local model = if folder and type(name) == "string" and name ~= "" then folder:FindFirstChild(name) else nil
	return if model and model:IsA("Model") then model else nil
end

-- Play an action on a player's character. Safe to call for anyone, any time.
function AnimationController.Play(player: Player?, name: string)
	AnimationController.PlayOn(player and player.Character, name)
end

-- Play an action on any R15 character (a player's or a bot's).
function AnimationController.PlayOn(character: Model?, name: string)
	local config = AnimationConfig.Actions[name]
	if not character or not config then
		return
	end
	if config.AssetId ~= "" and playAsset(character, name, config.AssetId) then
		active[character] = nil
		return
	end
	if poses[name] then
		active[character] = { name = name, startedAt = os.clock(), seconds = config.Seconds }
	end
end

local function holdingKeeper(): Model?
	local ball = Workspace:FindFirstChild("Ball")
	if not ball or ball:GetAttribute("HandHeld") ~= true then
		return nil
	end
	local player = Players:GetPlayerByUserId(ball:GetAttribute("CarrierUserId") or 0)
	return if player then player.Character else botCharacter(ball:GetAttribute("CarrierBot"))
end

local function step()
	local now = os.clock()
	local keeper = holdingKeeper()
	if keeper and not active[keeper] then
		for jointName, offset in HOLD_POSE do
			local motor = motorFor(keeper, jointName)
			if motor then
				motor.Transform = offset
			end
		end
	end
	for character, action in active do
		local t = (now - action.startedAt) / action.seconds
		if t >= 1 or character.Parent == nil then
			active[character] = nil
			continue
		end
		local blend = AnimationConfig.BlendFraction
		local weight = math.min(ramp(t, 0, blend), 1 - ramp(t, 1 - blend, 1))
		for jointName, offset in poses[action.name](t) do
			local motor = motorFor(character, jointName)
			if motor then
				motor.Transform = motor.Transform:Lerp(offset, weight)
			end
		end
	end
end

function AnimationController.Start(_ctx)
	RunService.Stepped:Connect(step)

	BallRemote.OnClientEvent:Connect(function(kind: string, action: any, userId: any, data: any)
		if kind ~= "Action" or type(userId) ~= "number" or type(data) ~= "table" then
			return
		end
		-- The actor is a player (userId) or a bot (userId 0 and a model name).
		local player = Players:GetPlayerByUserId(userId)
		local character = if player then player.Character else botCharacter(data.botName)
		if action == "Kick" then
			local power = if type(data.power) == "number" then data.power else 0.5
			if data.kind == "Header" then
				AnimationController.PlayOn(character, "Header")
			elseif data.kind == "Pass" then
				AnimationController.PlayOn(character, "Pass")
			elseif power >= AnimationConfig.PowerKickThreshold then
				AnimationController.PlayOn(character, "PowerKick")
			else
				AnimationController.PlayOn(character, "Kick")
			end
		elseif action == "Dive" then
			AnimationController.PlayOn(character, "Dive")
		elseif action == "Save" and data.parry then
			AnimationController.PlayOn(character, "Dive")
		elseif action == "Tackle" then
			AnimationController.PlayOn(character, "Tackle")
			if data.success and type(data.victim) == "number" then
				AnimationController.Play(Players:GetPlayerByUserId(data.victim), "Stumble")
			elseif data.success then
				AnimationController.PlayOn(botCharacter(data.victimBotName), "Stumble")
			end
		end
	end)
	AbilityRemote.OnClientEvent:Connect(function(kind: string, userId: any, _ultimateId: any, data: any)
		if kind == "Awakening" and type(userId) == "number" then
			AnimationController.Play(Players:GetPlayerByUserId(userId), "Awaken")
			if type(data) == "table" then
				AnimationController.PlayOn(botCharacter(data.botName), "Awaken")
			end
		end
	end)
	MatchRemote.OnClientEvent:Connect(function(kind: string, data: any)
		if kind ~= "Goal" or type(data) ~= "table" then
			return
		end
		if type(data.scorerUserId) == "number" then
			AnimationController.Play(Players:GetPlayerByUserId(data.scorerUserId), "Celebrate")
		end
		-- Bots: the scorer celebrates at once, and its bot teammates join in a moment later.
		local scorerBot = botCharacter(data.scorerBot)
		AnimationController.PlayOn(scorerBot, "Celebrate")
		local spread = AnimationConfig.Bots.TeamCelebrationSpreadSeconds
		local folder = Workspace:FindFirstChild("Bots")
		if folder and spread > 0 and not data.practice and not data.ownGoalBy then
			for _, model in folder:GetChildren() do
				if model ~= scorerBot and model:IsA("Model") and model:GetAttribute("Team") == data.scoringTeam then
					task.delay(rng:NextNumber(0.1, spread), function()
						AnimationController.PlayOn(model, "Celebrate")
					end)
				end
			end
		end
	end)
end

return AnimationController
