-- Ball presentation on the client.
--
-- The real ball is simulated by the server, so the dribbler would see it trail behind by
-- their ping. While the local player is the carrier, the real ball is hidden locally and a
-- client-only proxy is drawn at the predicted dribble point with no latency. On release the
-- proxy blends into the real ball. Also draws a possession ring under whoever has the ball.
-- When a goalkeeper has the ball in their hands (the ball's HandHeld attribute), the proxy is
-- drawn at chest height instead of at the feet.

local Players = game:GetService("Players")
local Teams = game:GetService("Teams")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local AbilityConfig = require(Shared.Config.AbilityConfig)
local BalanceConfig = require(Shared.Config.BalanceConfig)
local BallMath = require(Shared.Util.BallMath)

local BALL = BalanceConfig.Ball
local FLOOR_Y = require(Shared.Config.GameConfig).Pitch.FloorY
local RADIUS = BALL.Diameter / 2
local BLEND_SECONDS = 0.12
local KEEPER = BalanceConfig.Goalkeeper

local localPlayer = Players.LocalPlayer

local BallController = {}

local ball: BasePart? = nil
local proxy: BasePart
local ring: BasePart
local blendUntil = 0
local shownStyle: string? = nil

-- Trail colour per shot style (set on the ball by the server's ShotStyle attribute).
local DEFAULT_TRAIL = Color3.fromRGB(120, 200, 255)
local STYLE_COLORS = {
	PowerShot = AbilityConfig.Abilities.PowerShot.Color,
	CurveShot = AbilityConfig.Abilities.CurveShot.Color,
	Vision = AbilityConfig.Abilities.FieldVision.Color,
	Predator = AbilityConfig.Ultimates.PredatorStrike.Color,
}

-- Local-only change to the replicated trail: other clients do the same from the attribute.
local function updateTrail(realBall: BasePart)
	local style = realBall:GetAttribute("ShotStyle")
	if style == shownStyle then
		return
	end
	shownStyle = style
	local trail = realBall:FindFirstChildOfClass("Trail")
	if trail then
		local color = STYLE_COLORS[style] or DEFAULT_TRAIL
		trail.Color = ColorSequence.new(color)
		trail.Lifetime = if STYLE_COLORS[style] then 0.5 else 0.25
	end
end

local function makeProxy(): BasePart
	local part = Instance.new("Part")
	part.Name = "BallProxy"
	part.Shape = Enum.PartType.Ball
	part.Size = Vector3.one * BALL.Diameter
	part.Color = Color3.fromRGB(245, 248, 255)
	part.Material = Enum.Material.SmoothPlastic
	part.Anchored = true
	part.CanCollide = false
	part.CanTouch = false
	part.CanQuery = false
	part.Transparency = 1
	part.Parent = Workspace.CurrentCamera -- client-only, never replicated
	return part
end

local function makeRing(): BasePart
	local part = Instance.new("Part")
	part.Name = "PossessionRing"
	part.Shape = Enum.PartType.Cylinder
	part.Size = Vector3.new(0.1, 6, 6)
	part.Material = Enum.Material.Neon
	part.Anchored = true
	part.CanCollide = false
	part.CanTouch = false
	part.CanQuery = false
	part.CastShadow = false
	part.Transparency = 1
	part.Parent = Workspace.CurrentCamera
	return part
end

local function carrierPlayer(): Player?
	if not ball then
		return nil
	end
	local userId = ball:GetAttribute("CarrierUserId")
	if type(userId) ~= "number" or userId == 0 then
		return nil
	end
	return Players:GetPlayerByUserId(userId)
end

function BallController.GetBall(): BasePart?
	return ball
end

-- True while a goalkeeper (anyone's) is holding the ball in their hands.
function BallController.IsHandHeld(): boolean
	return ball ~= nil and ball:GetAttribute("HandHeld") == true
end

function BallController.LocalPlayerHasBall(): boolean
	return carrierPlayer() == localPlayer
end

-- Where the ball appears for the local player (proxy while dribbling).
function BallController.GetVisualBallPosition(): Vector3?
	if BallController.LocalPlayerHasBall() then
		return proxy.Position
	end
	return if ball then ball.Position else nil
end

local function characterParts(player: Player): (BasePart?, Humanoid?)
	local character = player.Character
	if not character then
		return nil, nil
	end
	local root = character:FindFirstChild("HumanoidRootPart")
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if not root or not humanoid then
		return nil, nil
	end
	return root :: BasePart, humanoid
end

local function onRender(dt: number)
	if not ball or ball.Parent == nil then
		ball = Workspace:FindFirstChild("Ball") :: BasePart?
		if not ball then
			return
		end
	end
	local realBall = ball :: BasePart
	updateTrail(realBall)
	local carrier = carrierPlayer()
	local now = os.clock()

	if carrier == localPlayer then
		local root, humanoid = characterParts(localPlayer)
		if root and humanoid then
			local inHands = realBall:GetAttribute("HandHeld") == true
			local target = if inHands
				then BallMath.handHoldPoint(root.CFrame, root.Size, humanoid.HipHeight, KEEPER)
				else BallMath.dribblePoint(root.CFrame, root.Size, humanoid.HipHeight, root.AssemblyLinearVelocity, RADIUS, BALL)
			if not inHands then
				-- The ball stays on the grass when you jump.
				target = Vector3.new(target.X, FLOOR_Y + RADIUS, target.Z)
			end
			local spin = proxy.CFrame.Rotation
			local roll = BallMath.rollingAngularVelocity(root.AssemblyLinearVelocity, RADIUS) * dt
			if not inHands and roll.Magnitude > 1e-5 then
				spin = CFrame.fromAxisAngle(roll.Unit, roll.Magnitude) * spin
			end
			proxy.CFrame = CFrame.new(target) * spin
			proxy.Transparency = 0
			realBall.LocalTransparencyModifier = 1
			blendUntil = now + BLEND_SECONDS
		end
	elseif now < blendUntil then
		-- Just released: slide the proxy onto the real ball, then hand over.
		local alpha = 1 - (blendUntil - now) / BLEND_SECONDS
		proxy.CFrame = proxy.CFrame:Lerp(realBall.CFrame, math.clamp(alpha, 0, 1))
		proxy.Transparency = 0
		realBall.LocalTransparencyModifier = 1
	else
		proxy.Transparency = 1
		realBall.LocalTransparencyModifier = 0
	end

	-- Possession ring under the carrier (a player or a bot), in their team colour.
	local root, humanoid = nil, nil
	local ringColor = Color3.new(1, 1, 1)
	if carrier then
		root, humanoid = characterParts(carrier)
		if carrier.Team then
			ringColor = carrier.Team.TeamColor.Color
		end
	else
		local botName = realBall:GetAttribute("CarrierBot")
		local folder = Workspace:FindFirstChild("Bots")
		local bot = if folder and type(botName) == "string" and botName ~= "" then folder:FindFirstChild(botName) else nil
		if bot then
			local botRoot = bot:FindFirstChild("HumanoidRootPart")
			root = if botRoot and botRoot:IsA("BasePart") then botRoot else nil
			humanoid = bot:FindFirstChildOfClass("Humanoid")
			local team = Teams:FindFirstChild(bot:GetAttribute("Team") or "")
			if team and team:IsA("Team") then
				ringColor = team.TeamColor.Color
			end
		end
	end
	if root and humanoid then
		local feetY = BallMath.groundY(root.CFrame, root.Size, humanoid.HipHeight)
		ring.CFrame = CFrame.new(root.Position.X, feetY + 0.06, root.Position.Z) * CFrame.Angles(0, 0, math.rad(90))
		ring.Color = ringColor
		ring.Transparency = 0.55
	else
		ring.Transparency = 1
	end
end

function BallController.Start(_context)
	proxy = makeProxy()
	ring = makeRing()
	task.spawn(function()
		ball = Workspace:WaitForChild("Ball") :: BasePart
	end)
	RunService.RenderStepped:Connect(onRender)
end

return BallController
