-- Client-only effects: abilities, Awakening, kicks, tackles, goals and sprint dust. Purely
-- cosmetic: everything here is created under the camera (never replicated) and cleans itself
-- up. Particle textures are ones that ship with Roblox, so nothing needs uploading.
-- The "Reduced effects" setting cuts particle counts and turns off flashes and camera shake.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local AbilityConfig = require(Shared.Config.AbilityConfig)
local ProgressionConfig = require(Shared.Config.ProgressionConfig)

local GameConfig = require(Shared.Config.GameConfig)
local AnimationConfig = require(Shared.Config.AnimationConfig)
local PerformanceConfig = require(Shared.Config.PerformanceConfig)

local Remotes = ReplicatedStorage:WaitForChild("Remotes")
local AbilityRemote = Remotes:WaitForChild("AbilityRemote")
local BallRemote = Remotes:WaitForChild("BallRemote")
local MatchRemote = Remotes:WaitForChild("MatchRemote")

local SPARK_TEXTURE = "rbxasset://textures/particles/sparkles_main.dds"
local SMOKE_TEXTURE = "rbxasset://textures/particles/smoke_main.dds"
local WHITE = Color3.fromRGB(255, 255, 255)
local DUST = Color3.fromRGB(200, 210, 190)
local SPRINT_DUST_INTERVAL = 0.12

local localPlayer = Players.LocalPlayer

local VfxController = {}

local context

local function effectsFolder(): Instance
	return Workspace.CurrentCamera
end

local function rootOf(player: Player?): BasePart?
	local character = player and player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	return root :: BasePart?
end

local function tween(instance: Instance, seconds: number, goal: { [string]: any }, style: Enum.EasingStyle?)
	local info = TweenInfo.new(seconds, style or Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
	local t = TweenService:Create(instance, info, goal)
	t:Play()
	return t
end

local function effectPart(shape: Enum.PartType, color: Color3): Part
	local part = Instance.new("Part")
	part.Shape = shape
	part.Anchored = true
	part.CanCollide = false
	part.CanTouch = false
	part.CanQuery = false
	part.CastShadow = false
	part.Material = Enum.Material.Neon
	part.Color = color
	return part
end

-- Flat expanding ring on the ground.
local function groundRing(position: Vector3, color: Color3, fromDiameter: number, toDiameter: number, seconds: number)
	local part = effectPart(Enum.PartType.Cylinder, color)
	part.Size = Vector3.new(0.1, fromDiameter, fromDiameter)
	part.CFrame = CFrame.new(position) * CFrame.Angles(0, 0, math.rad(90))
	part.Transparency = 0.2
	part.Parent = effectsFolder()
	tween(part, seconds, { Size = Vector3.new(0.1, toDiameter, toDiameter), Transparency = 1 })
	task.delay(seconds, part.Destroy, part)
end

-- Expanding sphere.
local function shockwave(position: Vector3, color: Color3, toDiameter: number, seconds: number)
	local part = effectPart(Enum.PartType.Ball, color)
	part.Material = Enum.Material.ForceField
	part.Size = Vector3.one * 2
	part.CFrame = CFrame.new(position)
	part.Parent = effectsFolder()
	tween(part, seconds, { Size = Vector3.one * toDiameter, Transparency = 1 })
	task.delay(seconds, part.Destroy, part)
end

-- Temporary light trail on a character.
local function characterTrail(root: BasePart, color: Color3, seconds: number)
	local top = Instance.new("Attachment")
	top.Position = Vector3.new(0, 1.2, 0)
	local bottom = Instance.new("Attachment")
	bottom.Position = Vector3.new(0, -1.6, 0)
	local trail = Instance.new("Trail")
	trail.Attachment0 = top
	trail.Attachment1 = bottom
	trail.Color = ColorSequence.new(color)
	trail.LightEmission = 1
	trail.Lifetime = 0.3
	trail.Transparency = NumberSequence.new(0.2, 1)
	trail.FaceCamera = true
	-- Attachments must sit in the character to follow it; they are local-only all the same.
	top.Parent = root
	bottom.Parent = root
	trail.Parent = root
	task.delay(seconds + 0.3, function()
		trail:Destroy()
		top:Destroy()
		bottom:Destroy()
	end)
end

local function feetPosition(root: BasePart): Vector3
	return root.Position - Vector3.new(0, 2.9, 0)
end

-- Field Vision: outline everyone for the local player only.
local function fieldVision(seconds: number)
	local highlights = {}
	for _, player in Players:GetPlayers() do
		if player ~= localPlayer and player.Character then
			local teammate = player.Team ~= nil and player.Team == localPlayer.Team
			local highlight = Instance.new("Highlight")
			highlight.Adornee = player.Character
			highlight.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
			highlight.FillTransparency = 0.75
			highlight.OutlineColor = if teammate then Color3.fromRGB(140, 255, 120) else Color3.fromRGB(255, 80, 80)
			highlight.FillColor = highlight.OutlineColor
			highlight.Parent = effectsFolder()
			table.insert(highlights, highlight)
		end
	end
	task.delay(seconds, function()
		for _, highlight in highlights do
			highlight:Destroy()
		end
	end)
end

-- Ground aura that follows an Awakened player until their Awakening ends.
local function awakeningAura(player: Player, color: Color3, diameter: number)
	local ring = effectPart(Enum.PartType.Cylinder, color)
	ring.Size = Vector3.new(0.1, diameter, diameter)
	ring.Transparency = 0.7
	ring.Parent = effectsFolder()
	local startedAt = os.clock()
	local maxSeconds = AbilityConfig.Ego.AwakeningSeconds + 0.5
	local connection
	connection = RunService.RenderStepped:Connect(function()
		local root = rootOf(player)
		local age = os.clock() - startedAt
		-- The Awakened attribute may replicate after this event, so give it a moment.
		local ended = age > maxSeconds or (age > 1 and player:GetAttribute("Awakened") ~= true)
		if player.Parent == nil or ended or not root then
			connection:Disconnect()
			ring:Destroy()
			return
		end
		ring.CFrame = CFrame.new(feetPosition(root) + Vector3.new(0, 0.08, 0)) * CFrame.Angles(0, 0, math.rad(90))
		ring.Transparency = 0.65 + 0.1 * math.sin(os.clock() * 6)
	end)
end

-- Effects are reduced by the player's setting, or automatically while the frame rate is low.
local function reduced(): boolean
	return context.Settings.Get("reducedEffects") == true or context.Performance.IsLow()
end

local activeBursts = 0

-- Particle bursts alive right now (shown in the stats overlay).
function VfxController.GetActiveCount(): number
	return activeBursts
end

type Burst = {
	Texture: string,
	Color: Color3,
	Count: number,
	Speed: NumberRange,
	Lifetime: NumberRange,
	Size: number,
	Spread: number, -- degrees around straight up
	Gravity: number?, -- studs/s^2 downward
	Emission: number?, -- LightEmission 0..1
}

-- One-shot particle burst at a world position.
local function burst(position: Vector3, b: Burst)
	-- Budget: when many bursts are already alive, skip new ones instead of piling up.
	if activeBursts >= PerformanceConfig.Client.MaxActiveBursts then
		return
	end
	activeBursts += 1
	local count = if reduced() then math.ceil(b.Count * 0.4) else b.Count
	local attachment = Instance.new("Attachment")
	attachment.WorldPosition = position
	local emitter = Instance.new("ParticleEmitter")
	emitter.Enabled = false
	emitter.Texture = b.Texture
	emitter.Color = ColorSequence.new(b.Color)
	emitter.Speed = b.Speed
	emitter.Lifetime = b.Lifetime
	emitter.Size = NumberSequence.new(b.Size, b.Size * 0.3)
	emitter.Transparency = NumberSequence.new(0, 1)
	emitter.SpreadAngle = Vector2.new(b.Spread, b.Spread)
	emitter.EmissionDirection = Enum.NormalId.Top
	emitter.Acceleration = Vector3.new(0, -(b.Gravity or 0), 0)
	emitter.LightEmission = b.Emission or 0
	emitter.Rotation = NumberRange.new(0, 360)
	emitter.RotSpeed = NumberRange.new(-180, 180)
	emitter.Parent = attachment
	attachment.Parent = Workspace.Terrain
	emitter:Emit(count)
	task.delay(b.Lifetime.Max + 0.1, function()
		activeBursts -= 1
		attachment:Destroy()
	end)
end

local function sparks(position: Vector3, color: Color3, count: number, speed: number)
	burst(position, {
		Texture = SPARK_TEXTURE,
		Color = color,
		Count = count,
		Speed = NumberRange.new(speed * 0.4, speed),
		Lifetime = NumberRange.new(0.2, 0.45),
		Size = 0.9,
		Spread = 180,
		Gravity = 30,
		Emission = 1,
	})
end

local function dust(position: Vector3, count: number, size: number)
	burst(position, {
		Texture = SMOKE_TEXTURE,
		Color = DUST,
		Count = count,
		Speed = NumberRange.new(2, 6),
		Lifetime = NumberRange.new(0.4, 0.8),
		Size = size,
		Spread = 70,
	})
end

local function confetti(position: Vector3, color: Color3)
	burst(position, {
		Texture = SPARK_TEXTURE,
		Color = color,
		Count = 60,
		Speed = NumberRange.new(25, 45),
		Lifetime = NumberRange.new(1.2, 2),
		Size = 1.3,
		Spread = 35,
		Gravity = 45,
		Emission = 0.6,
	})
end

-- Sparkles that rise from an Awakened player until the Awakening ends.
local function awakeningSparkles(player: Player, root: BasePart, color: Color3)
	local emitter = Instance.new("ParticleEmitter")
	emitter.Texture = SPARK_TEXTURE
	emitter.Color = ColorSequence.new(color)
	emitter.Rate = if reduced() then 8 else 24
	emitter.Speed = NumberRange.new(4, 9)
	emitter.Lifetime = NumberRange.new(0.5, 0.9)
	emitter.Size = NumberSequence.new(0.8, 0.1)
	emitter.Transparency = NumberSequence.new(0, 1)
	emitter.SpreadAngle = Vector2.new(25, 25)
	emitter.EmissionDirection = Enum.NormalId.Top
	emitter.LightEmission = 1
	emitter.Parent = root
	task.spawn(function()
		local startedAt = os.clock()
		task.wait(1) -- the Awakened attribute may replicate after the event
		while
			emitter.Parent
			and player:GetAttribute("Awakened") == true
			and os.clock() - startedAt < AbilityConfig.Ego.AwakeningSeconds + 0.5
		do
			task.wait(0.2)
		end
		emitter.Enabled = false
		task.delay(1, emitter.Destroy, emitter)
	end)
end

local function teamColor(teamName: string): Color3
	for _, team in GameConfig.Teams do
		if team.Name == teamName then
			return team.Color.Color
		end
	end
	return WHITE
end

-- Football events -----------------------------------------------------------------------------

local function onAction(kind: string, userId: number, data: any)
	local player = Players:GetPlayerByUserId(userId)
	local root = rootOf(player)
	if type(data) ~= "table" then
		return
	end
	if not root then
		-- An AI goalkeeper: no player to look up, so draw at the ball.
		local ballPosition = context.Ball.GetVisualBallPosition()
		if kind == "Save" and data.bot and ballPosition then
			sparks(ballPosition, WHITE, if data.parry then 22 else 10, if data.parry then 30 else 14)
		end
		return
	end
	if kind == "Kick" then
		local power = if type(data.power) == "number" then data.power else 0.5
		local ballPosition = context.Ball.GetVisualBallPosition() or feetPosition(root)
		sparks(ballPosition, WHITE, math.floor(4 + power * 18), 12 + power * 22)
		if power >= AnimationConfig.PowerKickThreshold then
			dust(feetPosition(root), 6, 2.2)
			if player == localPlayer then
				context.Camera.Shake(0.35, 0.25)
			end
		end
	elseif kind == "Dive" then
		dust(feetPosition(root), 8, 2.4)
	elseif kind == "Save" then
		local ballPosition = context.Ball.GetVisualBallPosition() or root.Position
		sparks(ballPosition, WHITE, if data.parry then 22 else 10, if data.parry then 30 else 14)
		if data.parry and player == localPlayer then
			context.Camera.Shake(0.4, 0.25)
		end
	elseif kind == "Tackle" then
		dust(feetPosition(root), 10, 2.6)
		if data.success then
			local victim = if type(data.victim) == "number" then Players:GetPlayerByUserId(data.victim) else nil
			local victimRoot = rootOf(victim)
			sparks(if victimRoot then feetPosition(victimRoot) + Vector3.new(0, 1, 0) else root.Position, WHITE, 16, 26)
			if player == localPlayer or victim == localPlayer then
				context.Camera.Shake(0.5, 0.3)
			end
		end
	end
end

local function onGoal(data: any)
	if type(data) ~= "table" or type(data.scoringTeam) ~= "string" then
		return
	end
	local color = teamColor(data.scoringTeam)
	-- The goal that was scored in is the one the other team defends.
	local side = 1
	for _, team in GameConfig.Teams do
		if team.Name ~= data.scoringTeam then
			side = team.Side
		end
	end
	local pitch = GameConfig.Pitch
	local goalLine = Vector3.new(side * pitch.Length / 2, pitch.FloorY + 0.5, 0)
	for _, z in { -pitch.GoalWidth / 2, pitch.GoalWidth / 2 } do
		confetti(goalLine + Vector3.new(-side * 3, 0, z), color)
		confetti(goalLine + Vector3.new(-side * 3, 0, z), WHITE)
	end
	shockwave(goalLine + Vector3.new(side * pitch.GoalDepth / 2, pitch.GoalHeight / 2, 0), color, 40, 0.7)
	if not data.practice and not reduced() then
		context.HUD.Flash(color, 0.5)
		context.Camera.Shake(0.6, 0.5)
	end
end

-- Puffs of dust behind anyone sprinting at speed.
local function sprintDust()
	local elapsed = 0
	RunService.Heartbeat:Connect(function(dt: number)
		elapsed += dt
		if elapsed < SPRINT_DUST_INTERVAL then
			return
		end
		elapsed = 0
		if reduced() then
			return
		end
		local cameraPosition = Workspace.CurrentCamera.CFrame.Position
		local maxDistance = PerformanceConfig.Client.SprintDustMaxDistance
		for _, player in Players:GetPlayers() do
			local root = rootOf(player)
			if
				root
				and player:GetAttribute("Sprinting") == true
				and root.AssemblyLinearVelocity.Magnitude > 16
				and (root.Position - cameraPosition).Magnitude <= maxDistance
			then
				dust(feetPosition(root), 1, 1.6)
			end
		end
	end)
end

-- The player's chosen signature colour (a cosmetic), used for their character trails.
local function signatureColor(player: Player?, fallback: Color3): Color3
	local id = player and player:GetAttribute("SignatureColor")
	local entry = if type(id) == "string" then ProgressionConfig.Colors[id] else nil
	return if entry then entry.Color else fallback
end

-- Event handlers ------------------------------------------------------------------------------

local function onFx(abilityId: string, userId: number, data: any)
	local ability = AbilityConfig.Abilities[abilityId]
	local player = Players:GetPlayerByUserId(userId)
	local root = rootOf(player)
	if not root and type(data) == "table" and type(data.botName) == "string" then
		-- A bot used the ability: find its character by name.
		local folder = Workspace:FindFirstChild("Bots")
		local bot = folder and folder:FindFirstChild(data.botName)
		local botRoot = bot and bot:FindFirstChild("HumanoidRootPart")
		root = if botRoot and botRoot:IsA("BasePart") then botRoot else nil
	end
	if not ability or not root then
		return
	end
	local color = ability.Color
	if abilityId == "LightningDash" then
		characterTrail(root, signatureColor(player, color), ability.Params.Seconds)
		groundRing(feetPosition(root), color, 2, 10, 0.35)
	elseif abilityId == "QuickTurn" then
		groundRing(feetPosition(root), color, 2, 8, 0.3)
	elseif abilityId == "Elastico" then
		characterTrail(root, signatureColor(player, color), ability.Params.Seconds)
		groundRing(feetPosition(root), color, 3, 12, 0.4)
	elseif abilityId == "PowerShot" or abilityId == "CurveShot" then
		local ballPosition = context.Ball.GetVisualBallPosition() or root.Position
		shockwave(ballPosition, color, if abilityId == "PowerShot" then 14 else 9, 0.35)
		if player == localPlayer and abilityId == "PowerShot" then
			context.Camera.Punch(6, 0.25)
		end
	elseif abilityId == "FieldVision" then
		groundRing(feetPosition(root), color, 4, 40, 0.8)
		if player == localPlayer then
			fieldVision(if type(data) == "table" and type(data.seconds) == "number" then data.seconds else 5)
		end
	end
end

local function onAwakening(userId: number, ultimateId: string, data: any)
	local ultimate = AbilityConfig.Ultimates[ultimateId]
	local player = Players:GetPlayerByUserId(userId)
	local root = rootOf(player)
	if ultimate and not player and type(data) == "table" and type(data.botName) == "string" then
		-- A bot Awakened. Its glow is made by the server; add the burst and the banner.
		local folder = Workspace:FindFirstChild("Bots")
		local bot = folder and folder:FindFirstChild(data.botName)
		local botRoot = bot and bot:FindFirstChild("HumanoidRootPart")
		if botRoot and botRoot:IsA("BasePart") then
			shockwave(botRoot.Position, ultimate.Color, 24, 0.6)
			sparks(botRoot.Position, ultimate.Color, 40, 38)
			groundRing(feetPosition(botRoot), ultimate.Color, 4, 30, 0.7)
			local label = if type(data.label) == "string" then data.label else "BOT"
			context.HUD.ShowBanner(`{label} AWAKENS`, ultimate.Name, ultimate.Color, 1.6)
		end
		return
	end
	if not ultimate or not player or not root then
		return
	end
	shockwave(root.Position, ultimate.Color, 24, 0.6)
	sparks(root.Position, ultimate.Color, 40, 38)
	awakeningSparkles(player, root, ultimate.Color)
	groundRing(feetPosition(root), ultimate.Color, 4, 30, 0.7)
	local auraDiameter = if ultimateId == "IronTerritory" then ultimate.Params.AuraRadius * 2 else 7
	awakeningAura(player, ultimate.Color, auraDiameter)

	if player == localPlayer then
		context.Camera.Punch(14, 0.8)
		context.Camera.Shake(0.7, 0.6)
		if not reduced() then
			context.HUD.Flash(ultimate.Color, 0.45)
		end
		context.HUD.ShowBanner("EGO AWAKENING", ultimate.Name, ultimate.Color, 2)
	else
		context.HUD.ShowBanner(`{player.DisplayName} AWAKENS`, ultimate.Name, ultimate.Color, 1.6)
	end
end

function VfxController.Start(ctx)
	context = ctx
	AbilityRemote.OnClientEvent:Connect(function(kind: string, a: any, b: any, c: any)
		if kind == "Fx" then
			onFx(a, b, c)
		elseif kind == "Awakening" then
			onAwakening(a, b, c)
		end
	end)
	BallRemote.OnClientEvent:Connect(function(kind: string, action: any, userId: any, data: any)
		if kind == "Action" and type(userId) == "number" then
			onAction(action, userId, data)
		end
	end)
	MatchRemote.OnClientEvent:Connect(function(kind: string, data: any)
		if kind == "Goal" then
			onGoal(data)
		end
	end)
	sprintDust()
end

return VfxController
