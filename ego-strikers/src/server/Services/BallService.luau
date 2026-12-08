-- The football. Server-owned physics, one possession owner at a time.
--
-- States:
--   Free  - physics ball, rolling with drag; any eligible player in range collects it.
--   Held  - an AlignPosition keeps it in front of the carrier (dribbling). No collision.
--   Dead  - after a goal or between phases; no pickups, no scoring, until Reset().
--
-- Pass, shoot and tackle requests arrive on BallRemote and are validated here.
-- Clients only send intent (an action and an aim direction); the server decides the result.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local GameConfig = require(Shared.Config.GameConfig)
local BalanceConfig = require(Shared.Config.BalanceConfig)
local BallMath = require(Shared.Util.BallMath)

local BallRemote = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("BallRemote")

local BALL = BalanceConfig.Ball
local SHOT = BalanceConfig.Shot
local PASS = BalanceConfig.Pass
local TACKLE = BalanceConfig.Tackle
local PITCH = GameConfig.Pitch
local RADIUS = BALL.Diameter / 2
local TOUCH_HISTORY_SIZE = 8

local BallService = {}

export type Touch = { player: Player, teamName: string?, time: number }

local services
local ball: Part
local align: AlignPosition
local carrier: Player? = nil
local live = false
local playEnabled = false
local rng = Random.new()

local touchHistory: { Touch } = {}
local kickImmunityUntil: { [Player]: number } = {}
local noPickupUntil: { [Player]: number } = {}
local chargeStartedAt: { [Player]: number } = {}
local tackleReadyAt: { [Player]: number } = {}

local function now(): number
	return Workspace:GetServerTimeNow()
end

local function teamName(player: Player): string?
	return if player.Team then player.Team.Name else nil
end

local function recordTouch(player: Player)
	table.insert(touchHistory, { player = player, teamName = teamName(player), time = now() })
	if #touchHistory > TOUCH_HISTORY_SIZE then
		table.remove(touchHistory, 1)
	end
end

local function createBall(): Part
	local part = Instance.new("Part")
	part.Name = "Ball"
	part.Shape = Enum.PartType.Ball
	part.Size = Vector3.one * BALL.Diameter
	part.Color = Color3.fromRGB(245, 248, 255)
	part.Material = Enum.Material.SmoothPlastic
	part.CustomPhysicalProperties = PhysicalProperties.new(BALL.Density, BALL.Friction, BALL.Elasticity, 1, 1)
	part.CanTouch = false -- goals and pickups use server checks, not .Touched
	part:SetAttribute("CarrierUserId", 0)

	local attachment = Instance.new("Attachment")
	attachment.Name = "HoldAttachment"
	attachment.Parent = part

	local alignPosition = Instance.new("AlignPosition")
	alignPosition.Name = "Hold"
	alignPosition.Mode = Enum.PositionAlignmentMode.OneAttachment
	alignPosition.Attachment0 = attachment
	alignPosition.ApplyAtCenterOfMass = true
	alignPosition.MaxForce = math.huge
	alignPosition.MaxVelocity = math.huge
	alignPosition.Responsiveness = BALL.DribbleResponsiveness
	alignPosition.Enabled = false
	alignPosition.Parent = part
	align = alignPosition

	-- Speed trail: only visible when the ball moves fast.
	local trailTop = Instance.new("Attachment")
	trailTop.Name = "TrailTop"
	trailTop.Position = Vector3.new(0, RADIUS * 0.6, 0)
	trailTop.Parent = part
	local trailBottom = Instance.new("Attachment")
	trailBottom.Name = "TrailBottom"
	trailBottom.Position = Vector3.new(0, -RADIUS * 0.6, 0)
	trailBottom.Parent = part
	local trail = Instance.new("Trail")
	trail.Attachment0 = trailTop
	trail.Attachment1 = trailBottom
	trail.Lifetime = 0.25
	trail.MinLength = 0.5
	trail.FaceCamera = true
	trail.LightEmission = 1
	trail.Color = ColorSequence.new(Color3.fromRGB(120, 200, 255))
	trail.Transparency = NumberSequence.new(0.3, 1)
	trail.Parent = part

	part.Parent = Workspace
	part:SetNetworkOwner(nil) -- server simulates the ball; see README "Networking"
	return part
end

-- Keep a released ball inside the arena (a held ball has no collision and can clip walls).
local function clampInsideArena(position: Vector3): Vector3
	local margin = RADIUS + 0.3
	local hx, hz = PITCH.Length / 2, PITCH.Width / 2
	local z = math.clamp(position.Z, -hz + margin, hz - margin)
	local maxX = hx - margin
	if math.abs(z) < PITCH.GoalWidth / 2 - margin then
		maxX = hx + PITCH.GoalDepth - margin -- inside the goal mouth
	end
	local x = math.clamp(position.X, -maxX, maxX)
	local y = math.max(position.Y, PITCH.FloorY + RADIUS)
	return Vector3.new(x, y, z)
end

local function setCarrier(player: Player?)
	carrier = player
	ball:SetAttribute("CarrierUserId", if player then player.UserId else 0)
end

local function gainPossession(player: Player)
	setCarrier(player)
	ball.CanCollide = false
	align.Position = ball.Position
	align.Enabled = true
	ball.AssemblyLinearVelocity = Vector3.zero
	recordTouch(player)
end

local function release()
	if not carrier then
		return
	end
	setCarrier(nil)
	align.Enabled = false
	ball.CanCollide = true
	local safe = clampInsideArena(ball.Position)
	if (safe - ball.Position).Magnitude > 0.01 then
		ball.CFrame = CFrame.new(safe)
	end
end

-- Launch the ball from the carrier's feet on the side they are kicking towards.
local function kick(player: Player, root: BasePart, humanoid: Humanoid, velocity: Vector3)
	local direction = BallMath.flatUnit(velocity) or BallMath.flatUnit(root.CFrame.LookVector) or Vector3.zAxis
	local facing = CFrame.lookAt(root.Position, root.Position + direction)
	local start = BallMath.dribblePoint(facing, root.Size, humanoid.HipHeight, Vector3.zero, RADIUS, BALL)
	release()
	ball.CFrame = CFrame.new(clampInsideArena(start))
	ball.AssemblyLinearVelocity = velocity
	ball.AssemblyAngularVelocity = BallMath.rollingAngularVelocity(velocity, RADIUS)
	kickImmunityUntil[player] = now() + BALL.KickerImmunitySeconds
end

local function teammatesOf(player: Player)
	local candidates = {}
	if not player.Team then
		return candidates
	end
	for _, other in Players:GetPlayers() do
		if other ~= player and other.Team == player.Team then
			local root = services.PlayerService.GetCharacterParts(other)
			if root then
				table.insert(candidates, {
					position = root.Position,
					velocity = root.AssemblyLinearVelocity,
					player = other,
				})
			end
		end
	end
	return candidates
end

-- Request handlers ---------------------------------------------------------------------------

local function onChargeStart(player: Player)
	if carrier == player then
		chargeStartedAt[player] = now()
	end
end

local function onShoot(player: Player, aim: Vector3)
	local startedAt = chargeStartedAt[player]
	chargeStartedAt[player] = nil
	if carrier ~= player or not live or not playEnabled then
		return
	end
	local root, humanoid = services.PlayerService.GetCharacterParts(player)
	if not root or not humanoid then
		return
	end

	-- The server measures the charge from its own clock; the client never reports power.
	local charge = SHOT.QuickShotCharge
	if startedAt then
		local held = now() - startedAt
		if held <= SHOT.ChargeTimeoutSeconds then
			charge = math.clamp(held / SHOT.MaxChargeSeconds, SHOT.QuickShotCharge, 1)
		end
	end

	local aimFlat = BallMath.flatUnit(aim) or BallMath.flatUnit(root.CFrame.LookVector) or Vector3.new(0, 0, -1)
	local velocity = BallMath.shotVelocity(aimFlat, aim.Y, charge, rng:NextNumber(-1, 1), SHOT)
	kick(player, root, humanoid, velocity)
end

local function onPass(player: Player, aim: Vector3)
	if carrier ~= player or not live or not playEnabled then
		return
	end
	local root, humanoid = services.PlayerService.GetCharacterParts(player)
	if not root or not humanoid then
		return
	end
	local aimFlat = BallMath.flatUnit(aim) or BallMath.flatUnit(root.CFrame.LookVector) or Vector3.new(0, 0, -1)
	local target = BallMath.choosePassTarget(ball.Position, aimFlat, teammatesOf(player), PASS)
	local velocity
	if target then
		velocity = BallMath.passVelocity(ball.Position, target.position, target.velocity, PASS)
	else
		velocity = aimFlat * PASS.NoTargetSpeed + Vector3.new(0, PASS.Loft, 0)
	end
	kick(player, root, humanoid, velocity)
end

local function onTackle(player: Player)
	local t = now()
	if t < (tackleReadyAt[player] or 0) then
		return
	end
	tackleReadyAt[player] = t + TACKLE.CooldownSeconds
	if not live or not playEnabled or services.MatchService.IsMovementFrozen() then
		return
	end

	local root = services.PlayerService.GetCharacterParts(player)
	if not root then
		return
	end

	local victim = carrier
	local success = false
	if victim and victim ~= player and player.Team ~= nil and victim.Team ~= player.Team then
		local victimRoot = services.PlayerService.GetCharacterParts(victim)
		if victimRoot then
			local offset = BallMath.flat(victimRoot.Position - root.Position)
			local distance = offset.Magnitude
			local look = BallMath.flatUnit(root.CFrame.LookVector) or Vector3.zAxis
			local facing = distance < 2 or look:Dot(offset / distance) >= TACKLE.FacingDot
			success = distance <= TACKLE.Range and facing
		end
	end

	if success and victim then
		noPickupUntil[victim] = t + TACKLE.VictimNoPickupSeconds
		services.PlayerService.ApplyRecovery(victim, TACKLE.VictimStumbleSeconds)
		services.PlayerService.AddStat(player, "Tackles", 1)
		release()
		-- Pop the ball loose towards the tackler.
		local toward = BallMath.flatUnit(root.Position - ball.Position) or Vector3.zAxis
		ball.AssemblyLinearVelocity = toward * TACKLE.PopSpeed + Vector3.new(0, TACKLE.PopLoft, 0)
		recordTouch(player)
	else
		services.PlayerService.ApplyRecovery(player, TACKLE.WhiffRecoverySeconds)
	end
end

local function onRemote(player: Player, action: unknown, payload: unknown)
	local anti = services.AntiExploitService
	if not anti.Allow(player, "BallRemote") then
		return
	end
	if action == "ChargeStart" then
		onChargeStart(player)
	elseif action == "Shoot" or action == "Pass" then
		local aim = anti.ReadDirection(player, payload)
		if not aim then
			return
		end
		if action == "Shoot" then
			onShoot(player, aim)
		else
			onPass(player, aim)
		end
	elseif action == "Tackle" then
		onTackle(player)
	else
		anti.Reject(player, "unknown BallRemote action")
	end
end

-- Per-frame ---------------------------------------------------------------------------------

local function updateHeld()
	local player = carrier :: Player
	local root, humanoid = services.PlayerService.GetCharacterParts(player)
	if not root or not humanoid or not playEnabled or player.Parent == nil then
		release()
		return
	end
	local target = BallMath.dribblePoint(
		root.CFrame,
		root.Size,
		humanoid.HipHeight,
		root.AssemblyLinearVelocity,
		RADIUS,
		BALL
	)
	align.Position = target
	ball.AssemblyAngularVelocity = BallMath.rollingAngularVelocity(root.AssemblyLinearVelocity, RADIUS)
end

local function applyDrag(dt: number)
	local velocity = ball.AssemblyLinearVelocity
	local grounded = ball.Position.Y <= PITCH.FloorY + RADIUS + 0.35 and math.abs(velocity.Y) < 4
	local k = if grounded then BALL.GroundDragPerSecond else BALL.AirDragPerSecond
	local decay = math.exp(-k * dt)
	local horizontal = BallMath.flat(velocity) * decay
	if grounded and horizontal.Magnitude < BALL.StopSpeed then
		horizontal = Vector3.zero
	end
	ball.AssemblyLinearVelocity = Vector3.new(horizontal.X, velocity.Y, horizontal.Z)
end

local function tryPickup()
	local t = now()
	local ballPosition = ball.Position
	local speed = ball.AssemblyLinearVelocity.Magnitude
	local radius = if speed > BALL.FastBallSpeed then BALL.FastBallPickupRadius else BALL.PickupRadius

	local best: Player? = nil
	local bestDistance = radius
	for _, player in Players:GetPlayers() do
		if not player.Team then
			continue -- spectators never touch the ball
		end
		if t < (kickImmunityUntil[player] or 0) or t < (noPickupUntil[player] or 0) then
			continue
		end
		local root, humanoid = services.PlayerService.GetCharacterParts(player)
		if not root or not humanoid then
			continue
		end
		local feetY = BallMath.groundY(root.CFrame, root.Size, humanoid.HipHeight)
		if ballPosition.Y - feetY > BALL.PickupMaxHeight then
			continue
		end
		local distance = BallMath.flat(ballPosition - root.Position).Magnitude
		if distance < bestDistance then
			best = player
			bestDistance = distance
		end
	end
	if best then
		gainPossession(best)
	end
end

local function rescueIfLost()
	local p = ball.Position
	local limitX = PITCH.Length / 2 + PITCH.GoalDepth + 6
	local limitZ = PITCH.Width / 2 + 6
	if p.Y < PITCH.FloorY - 10 or math.abs(p.X) > limitX or math.abs(p.Z) > limitZ or not BallMath.isFiniteVector(p) then
		warn("[BallService] Ball left the arena; resetting to centre")
		BallService.Reset()
	end
end

-- Public API --------------------------------------------------------------------------------

function BallService.Init(allServices)
	services = allServices
end

function BallService.Start()
	ball = createBall()
	BallService.Reset()
	BallRemote.OnServerEvent:Connect(onRemote)
	Players.PlayerRemoving:Connect(function(player)
		if carrier == player then
			release()
		end
		kickImmunityUntil[player] = nil
		noPickupUntil[player] = nil
		chargeStartedAt[player] = nil
		tackleReadyAt[player] = nil
	end)
end

function BallService.Step(dt: number)
	if carrier then
		updateHeld()
	else
		applyDrag(dt)
		if live and playEnabled then
			tryPickup()
		end
	end
	rescueIfLost()
end

-- Place the ball at the centre spot (or `position`), stopped and live.
function BallService.Reset(position: Vector3?)
	release()
	local spot = position or Vector3.new(0, PITCH.FloorY + RADIUS + 0.05, 0)
	ball.CFrame = CFrame.new(spot)
	ball.AssemblyLinearVelocity = Vector3.zero
	ball.AssemblyAngularVelocity = Vector3.zero
	table.clear(touchHistory)
	table.clear(chargeStartedAt)
	live = true
end

-- Stop the ball counting for anything until the next Reset (used after a goal).
function BallService.MarkDead()
	live = false
	release()
end

function BallService.IsLive(): boolean
	return live
end

-- Whether players may collect and kick the ball (set by MatchService per phase).
function BallService.SetPlayEnabled(enabled: boolean)
	playEnabled = enabled
	if not enabled then
		release()
	end
end

function BallService.GetBall(): Part
	return ball
end

function BallService.GetRadius(): number
	return RADIUS
end

function BallService.GetCarrier(): Player?
	return carrier
end

function BallService.GetTouchHistory(): { Touch }
	return table.clone(touchHistory)
end

return BallService
