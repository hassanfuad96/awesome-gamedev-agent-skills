-- The football. Server-owned physics, one possession owner at a time.
--
-- States:
--   Free  - physics ball, rolling with drag; any eligible player in range collects it.
--   Held  - an AlignPosition keeps it in front of the carrier (dribbling). No collision.
--   Dead  - after a goal or between phases; no pickups, no scoring, until Reset().
--
-- Pass, shoot and tackle requests arrive on BallRemote and are validated here.
-- Clients only send intent (an action and an aim direction); the server decides the result.
-- Ability shots (Power Shot, Curve Shot) come in through KickFromCarrier from AbilityService.
--
-- Goalkeepers (the player in the "Goalkeeper" formation slot), inside their own penalty area:
--   * catch the ball with their hands, with a longer and higher reach; very fast shots are
--     parried away instead of held
--   * dive with the tackle button for extra reach
--   * cannot be tackled while holding the ball, but must release it within HoldSeconds
--   * pass = throw, shoot = punt
--   * may not handle a pass from a teammate (back-pass rule)
-- The ball's "HandHeld" attribute tells clients when it is in a keeper's hands.
--
-- Bots (BotService) are not players, so they are never the `carrier`. A bot with the ball
-- is the `botHolder` and CarrierUserId is 0. An outfield bot dribbles it at its feet and can
-- be tackled; a bot goalkeeper in its box holds it in its hands. Bots act through
-- BotKick and BotTackle, which apply the same limits as the player requests.
-- Bots earn nothing: a bot's touch is recorded with no player, so it is never a scorer.
--
-- EGO events detected here: completed pass, interception, beating a defender while
-- dribbling, shot on target and clean tackle (see AbilityConfig.Ego).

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
local KEEPER = BalanceConfig.Goalkeeper
local HEADER = BalanceConfig.Header
local PITCH = GameConfig.Pitch
local RADIUS = BALL.Diameter / 2
local TOUCH_HISTORY_SIZE = 8

local BallService = {}

-- botName is set (and player is nil) when a bot touched the ball.
export type Touch = { player: Player?, teamName: string?, time: number, botName: string? }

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
local headerReadyAt: { [Player]: number } = {}
local chargeStartedAt: { [Player]: number } = {}
local tackleReadyAt: { [Player]: number } = {}

-- Goalkeeper state.
local handHeld = false -- the carrier is a keeper holding the ball in their hands
local handHeldSince = 0
local diveUntil: { [Player]: number } = {}

-- A bot, as BotService describes it.
export type BotKeeper = {
	model: Model,
	root: BasePart,
	humanoid: Humanoid,
	teamName: string,
	side: number,
	keeper: boolean, -- uses hands in its own box
	diveUntil: number,
	noCatchUntil: number,
	stunnedUntil: number,
	pickupBonus: number, -- extra pickup reach (Predator Strike)
	tackleRangeMultiplier: number, -- Iron Territory
	immuneUntil: number, -- Quick Turn, Elastico or Phantom Run: tackles miss until then
	wrongFootSeconds: number?, -- how long a tackler who misses during it is stuck
}
local botHolder: BotKeeper? = nil

-- The most recent kick, for pass / interception / shot-on-target credit.
-- botName is set (and player is nil) when a bot kicked it.
type KickRecord = {
	player: Player?,
	botName: string?,
	teamName: string?,
	kind: string,
	time: number,
	onTargetAwarded: boolean,
}
local lastKick: KickRecord? = nil
local PASS_CREDIT_SECONDS = 4
local SHOT_CREDIT_SECONDS = 3

-- Curve Shot in flight.
type CurveState = { side: number, acceleration: number, endsAt: number }
local curve: CurveState? = nil

-- Opponents the carrier has gone past this possession (dribble credit).
local BEAT_CHALLENGE_RADIUS = 6
local BEAT_CLEAR_DISTANCE = 7
local challengers: { [Player]: boolean } = {}
local beaten: { [Player]: boolean } = {}

local function now(): number
	return Workspace:GetServerTimeNow()
end

local function teamName(player: Player): string?
	return if player.Team then player.Team.Name else nil
end

local function pushTouch(player: Player?, team: string?, botName: string?)
	table.insert(touchHistory, { player = player, teamName = team, time = now(), botName = botName })
	if #touchHistory > TOUCH_HISTORY_SIZE then
		table.remove(touchHistory, 1)
	end
end

local function recordTouch(player: Player)
	pushTouch(player, teamName(player))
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
	part:SetAttribute("ShotStyle", "")
	part:SetAttribute("HandHeld", false)
	part:SetAttribute("CarrierBot", "") -- the model name of a bot that has the ball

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

local function setHandHeld(held: boolean)
	if handHeld ~= held then
		handHeld = held
		handHeldSince = now()
		ball:SetAttribute("HandHeld", held)
	end
end

local function setCarrier(player: Player?)
	carrier = player
	setHandHeld(false)
	ball:SetAttribute("CarrierUserId", if player then player.UserId else 0)
	ball:SetAttribute("CarrierBot", "")
end

-- True if this player is a goalkeeper standing in their own penalty area.
local function isKeeperInOwnBox(player: Player, root: BasePart): boolean
	if not services.MatchService.IsGoalkeeper(player) then
		return false
	end
	local side = services.MatchService.GetTeamSide(player)
	return side ~= nil and BallMath.insidePenaltyArea(root.Position, side, PITCH)
end

local function creditPossessionChange(player: Player)
	local record = lastKick
	lastKick = nil
	if not record or record.player == player or now() - record.time > PASS_CREDIT_SECONDS then
		return
	end
	local receiverTeam = teamName(player)
	if receiverTeam == nil or record.teamName == nil then
		return
	end
	if receiverTeam == record.teamName then
		if record.kind == "Pass" and record.player and record.player.Parent ~= nil then
			services.GameEventService.Report(record.player, "Pass")
		elseif record.kind == "Pass" and record.botName then
			services.BotService.Report(record.botName, "Pass") -- a bot's pass to a player
		end
	else
		services.GameEventService.Report(player, "Interception")
	end
end

local function gainPossession(player: Player)
	creditPossessionChange(player)
	curve = nil
	ball:SetAttribute("ShotStyle", "")
	table.clear(challengers)
	table.clear(beaten)
	setCarrier(player)
	ball.CanCollide = false
	align.Position = ball.Position
	align.Enabled = true
	ball.AssemblyLinearVelocity = Vector3.zero
	recordTouch(player)
end

local function release()
	if not carrier and not botHolder then
		return
	end
	botHolder = nil
	setCarrier(nil)
	align.Enabled = false
	ball.CanCollide = true
	local safe = clampInsideArena(ball.Position)
	if (safe - ball.Position).Magnitude > 0.01 then
		ball.CFrame = CFrame.new(safe)
	end
end

-- Launch the ball from the carrier's feet on the side they are kicking towards.
-- kind: "Pass" or "Shot" (for EGO credit). style: visual style replicated to clients.
local function onGrass(position: Vector3): Vector3
	return Vector3.new(position.X, PITCH.FloorY + RADIUS, position.Z)
end

local function kick(player: Player, root: BasePart, humanoid: Humanoid, velocity: Vector3, kind: string, style: string?)
	local direction = BallMath.flatUnit(velocity) or BallMath.flatUnit(root.CFrame.LookVector) or Vector3.zAxis
	local facing = CFrame.lookAt(root.Position, root.Position + direction)
	local start = BallMath.dribblePoint(facing, root.Size, humanoid.HipHeight, Vector3.zero, RADIUS, BALL)
	if not handHeld then
		start = onGrass(start) -- kicked from the ground even if the kicker is in the air
	end
	release()
	ball.CFrame = CFrame.new(clampInsideArena(start))
	ball.AssemblyLinearVelocity = velocity
	ball.AssemblyAngularVelocity = BallMath.rollingAngularVelocity(velocity, RADIUS)
	kickImmunityUntil[player] = now() + BALL.KickerImmunitySeconds
	curve = nil
	ball:SetAttribute("ShotStyle", style or "")
	lastKick = { player = player, teamName = teamName(player), kind = kind, time = now(), onTargetAwarded = false }
	-- Presentation only (animation, sound, sparks). power is 0..1 of the hardest normal shot.
	BallRemote:FireAllClients("Action", "Kick", player.UserId, {
		kind = kind,
		power = math.clamp(velocity.Magnitude / SHOT.MaxSpeed, 0, 1),
	})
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
	-- Bots on the same team can receive passes too.
	for _, bot in services.BotService.GetBots() do
		if bot.teamName == player.Team.Name and bot.model.Parent ~= nil then
			table.insert(candidates, { position = bot.root.Position, velocity = bot.root.AssemblyLinearVelocity })
		end
	end
	return candidates
end

-- Request handlers ---------------------------------------------------------------------------

-- A header: the shoot or pass button with a loose ball in the air by the player's head.
-- Returns true if the ball was headed.
local function tryHeader(player: Player, aim: Vector3, asPass: boolean): boolean
	if not HEADER.Enabled or not live or not playEnabled or not player.Team then
		return false
	end
	if carrier ~= nil or botHolder ~= nil or handHeld then
		return false
	end
	local t = now()
	if t < (headerReadyAt[player] or 0) then
		return false
	end
	local root, humanoid = services.PlayerService.GetCharacterParts(player)
	if not root or not humanoid then
		return false
	end
	local ballPosition = ball.Position
	local feetY = BallMath.groundY(root.CFrame, root.Size, humanoid.HipHeight)
	if ballPosition.Y - feetY < HEADER.MinBallHeight then
		return false
	end
	local head = root.Position + Vector3.new(0, HEADER.HeadHeight, 0)
	if (ballPosition - head).Magnitude > HEADER.Reach then
		return false
	end
	headerReadyAt[player] = t + HEADER.CooldownSeconds

	local aimFlat = BallMath.flatUnit(aim) or BallMath.flatUnit(root.CFrame.LookVector) or Vector3.new(0, 0, -1)
	local velocity
	if asPass then
		local tuning = table.clone(PASS)
		tuning.MinSpeed *= HEADER.PassSpeedMultiplier
		tuning.MaxSpeed *= HEADER.PassSpeedMultiplier
		tuning.Loft = HEADER.PassLoft
		local target = BallMath.choosePassTarget(ballPosition, aimFlat, teammatesOf(player), tuning)
		if target then
			velocity = BallMath.passVelocity(ballPosition, target.position, target.velocity, tuning)
		else
			velocity = aimFlat * PASS.NoTargetSpeed * HEADER.PassSpeedMultiplier + Vector3.new(0, HEADER.PassLoft, 0)
		end
	else
		local speed = HEADER.ShotSpeed
		if humanoid.FloorMaterial == Enum.Material.Air then
			speed *= HEADER.JumpSpeedBonus
		end
		velocity = aimFlat * speed + Vector3.new(0, HEADER.ShotLoft + math.clamp(aim.Y, -1, 1) * HEADER.AimLoft, 0)
	end

	ball.AssemblyLinearVelocity = velocity
	ball.AssemblyAngularVelocity = BallMath.rollingAngularVelocity(velocity, RADIUS)
	kickImmunityUntil[player] = t + BALL.KickerImmunitySeconds
	curve = nil
	ball:SetAttribute("ShotStyle", "")
	recordTouch(player)
	lastKick = {
		player = player,
		teamName = teamName(player),
		kind = if asPass then "Pass" else "Shot",
		time = t,
		onTargetAwarded = false,
	}
	BallRemote:FireAllClients("Action", "Kick", player.UserId, {
		kind = "Header",
		power = math.clamp(velocity.Magnitude / SHOT.MaxSpeed, 0, 1),
	})
	return true
end

local function onChargeStart(player: Player)
	if carrier == player then
		chargeStartedAt[player] = now()
	end
end

local function onShoot(player: Player, aim: Vector3)
	local startedAt = chargeStartedAt[player]
	chargeStartedAt[player] = nil
	if carrier ~= player then
		tryHeader(player, aim, false)
		return
	end
	if not live or not playEnabled then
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
	local speedMultiplier, spreadMultiplier = services.AbilityService.GetShotModifiers(player)
	local roll = rng:NextNumber(-1, 1) * spreadMultiplier
	local velocity = BallMath.shotVelocity(aimFlat, aim.Y, charge, roll, SHOT)
	velocity = Vector3.new(velocity.X * speedMultiplier, velocity.Y, velocity.Z * speedMultiplier)
	if handHeld then
		-- From the hands a shot is a punt: longer and much higher. It counts as a pass.
		local m = KEEPER.PuntSpeedMultiplier
		velocity = Vector3.new(velocity.X * m, velocity.Y + KEEPER.PuntLoft, velocity.Z * m)
		kick(player, root, humanoid, velocity, "Pass", nil)
		return
	end
	kick(player, root, humanoid, velocity, "Shot", if speedMultiplier > 1 then "Predator" else nil)
end

local function onPass(player: Player, aim: Vector3)
	if carrier ~= player then
		tryHeader(player, aim, true)
		return
	end
	if not live or not playEnabled then
		return
	end
	local root, humanoid = services.PlayerService.GetCharacterParts(player)
	if not root or not humanoid then
		return
	end
	local aimFlat = BallMath.flatUnit(aim) or BallMath.flatUnit(root.CFrame.LookVector) or Vector3.new(0, 0, -1)
	-- Field Vision widens the cone, adds pace and leads runners further.
	local tuning = PASS
	local lead = 0
	local vision = services.AbilityService.GetPassModifiers(player)
	if vision then
		local boosted = table.clone(PASS)
		boosted.ConeDegrees = vision.coneDegrees
		boosted.MinSpeed *= vision.speedMultiplier
		boosted.MaxSpeed *= vision.speedMultiplier
		boosted.NoTargetSpeed *= vision.speedMultiplier
		tuning = boosted
		lead = vision.lead
	end
	if handHeld then
		-- From the hands a pass is a throw: faster, further and over heads.
		local throw = table.clone(tuning)
		throw.MinSpeed *= KEEPER.ThrowSpeedMultiplier
		throw.MaxSpeed *= KEEPER.ThrowSpeedMultiplier
		throw.NoTargetSpeed *= KEEPER.ThrowSpeedMultiplier
		throw.MaxRange *= KEEPER.ThrowRangeMultiplier
		throw.Loft = KEEPER.ThrowLoft
		tuning = throw
	end
	local target = BallMath.choosePassTarget(ball.Position, aimFlat, teammatesOf(player), tuning)
	local velocity
	if target then
		local runDirection = BallMath.flatUnit(target.velocity)
		local aimPoint = if runDirection then target.position + runDirection * lead else target.position
		velocity = BallMath.passVelocity(ball.Position, aimPoint, target.velocity, tuning)
	else
		velocity = aimFlat * tuning.NoTargetSpeed + Vector3.new(0, tuning.Loft, 0)
	end
	kick(player, root, humanoid, velocity, "Pass", if vision then "Vision" else nil)
end

local function onTackle(player: Player)
	local t = now()
	if t < (tackleReadyAt[player] or 0) then
		return
	end
	local root = services.PlayerService.GetCharacterParts(player)
	if not root then
		return
	end
	local canAct = live and playEnabled and not services.MatchService.IsMovementFrozen()

	-- A keeper in their own box dives instead of tackling.
	if carrier ~= player and isKeeperInOwnBox(player, root) then
		tackleReadyAt[player] = t + KEEPER.DiveCooldownSeconds
		if canAct then
			diveUntil[player] = t + KEEPER.DiveWindowSeconds
			services.MovementGuardService.GrantBurst(player, KEEPER.DiveSpeed * KEEPER.DiveSeconds)
			BallRemote:FireAllClients("Action", "Dive", player.UserId, {})
		end
		return
	end

	local rangeMultiplier, cooldownOverride = services.AbilityService.GetTackleModifiers(player)
	tackleReadyAt[player] = t + (cooldownOverride or TACKLE.CooldownSeconds)
	if not canAct then
		return
	end
	-- The client lunges on its own; allow that distance in the movement check.
	services.MovementGuardService.GrantBurst(player, TACKLE.LungeSpeed * TACKLE.LungeSeconds)

	local victim = carrier
	local success = false
	local wrongFootSeconds = nil
	local tackledUserId = nil

	-- An outfield bot with the ball at its feet can be tackled like a player.
	local botVictim = botHolder
	if botVictim and not handHeld and player.Team ~= nil and botVictim.teamName ~= player.Team.Name then
		local offset = BallMath.flat(botVictim.root.Position - root.Position)
		local distance = offset.Magnitude
		local look = BallMath.flatUnit(root.CFrame.LookVector) or Vector3.zAxis
		local facing = distance < 2 or look:Dot(offset / distance) >= TACKLE.FacingDot
		if distance <= TACKLE.Range * rangeMultiplier and facing and t < botVictim.immuneUntil then
			-- The bot is mid Quick Turn or Elastico: the tackle misses.
			services.PlayerService.ApplyRecovery(player, botVictim.wrongFootSeconds or TACKLE.WhiffRecoverySeconds)
			BallRemote:FireAllClients("Action", "Tackle", player.UserId, { success = false })
			return
		end
		if distance <= TACKLE.Range * rangeMultiplier and facing then
			botVictim.noCatchUntil = t + TACKLE.VictimNoPickupSeconds
			botVictim.stunnedUntil = t + TACKLE.VictimStumbleSeconds
			services.PlayerService.AddStat(player, "Tackles", 1)
			release()
			local toward = BallMath.flatUnit(root.Position - ball.Position) or Vector3.zAxis
			ball.AssemblyLinearVelocity = toward * TACKLE.PopSpeed + Vector3.new(0, TACKLE.PopLoft, 0)
			recordTouch(player)
			services.GameEventService.Report(player, "Tackle")
			lastKick = nil
			BallRemote:FireAllClients("Action", "Tackle", player.UserId, {
				success = true,
				victimBot = true,
				victimBotName = botVictim.model.Name,
			})
			return
		end
	end
	-- A keeper holding the ball in their hands cannot be tackled.
	if victim and victim ~= player and player.Team ~= nil and victim.Team ~= player.Team and not handHeld then
		local victimRoot = services.PlayerService.GetCharacterParts(victim)
		if victimRoot then
			local offset = BallMath.flat(victimRoot.Position - root.Position)
			local distance = offset.Magnitude
			local look = BallMath.flatUnit(root.CFrame.LookVector) or Vector3.zAxis
			local facing = distance < 2 or look:Dot(offset / distance) >= TACKLE.FacingDot
			success = distance <= TACKLE.Range * rangeMultiplier and facing
			if success and services.AbilityService.IsTackleImmune(victim) then
				success = false -- Quick Turn, Elastico or Phantom Run
				wrongFootSeconds = services.AbilityService.GetWrongFootSeconds(victim)
			end
		end
	end

	if success and victim then
		tackledUserId = victim.UserId
		noPickupUntil[victim] = t + TACKLE.VictimNoPickupSeconds
		services.PlayerService.ApplyRecovery(victim, TACKLE.VictimStumbleSeconds)
		services.PlayerService.AddStat(player, "Tackles", 1)
		release()
		-- Pop the ball loose towards the tackler.
		local toward = BallMath.flatUnit(root.Position - ball.Position) or Vector3.zAxis
		ball.AssemblyLinearVelocity = toward * TACKLE.PopSpeed + Vector3.new(0, TACKLE.PopLoft, 0)
		recordTouch(player)
		services.GameEventService.Report(player, "Tackle")
		lastKick = nil -- a won tackle is not an interception
	else
		services.PlayerService.ApplyRecovery(player, wrongFootSeconds or TACKLE.WhiffRecoverySeconds)
	end
	BallRemote:FireAllClients("Action", "Tackle", player.UserId, { success = success, victim = tackledUserId })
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
	if handHeld then
		if not isKeeperInOwnBox(player, root) then
			setHandHeld(false) -- carried out of the box: it goes to their feet
		elseif now() - handHeldSince >= KEEPER.HoldSeconds then
			-- Six-second rule: the ball is dropped in front of the keeper.
			local forward = BallMath.flatUnit(root.CFrame.LookVector) or Vector3.zAxis
			noPickupUntil[player] = now() + KEEPER.DropNoPickupSeconds
			release()
			ball.AssemblyLinearVelocity = forward * 14
			recordTouch(player)
			BallRemote:FireAllClients("Action", "HoldExpired", player.UserId, {})
			return
		end
	end
	if handHeld then
		align.Position = BallMath.handHoldPoint(root.CFrame, root.Size, humanoid.HipHeight, KEEPER)
		ball.AssemblyAngularVelocity = Vector3.zero
		return -- no dribble credit with the ball in your hands
	end
	local target = BallMath.dribblePoint(
		root.CFrame,
		root.Size,
		humanoid.HipHeight,
		root.AssemblyLinearVelocity,
		RADIUS,
		BALL
	)
	-- The ball stays on the grass when its carrier jumps.
	align.Position = onGrass(target)
	ball.AssemblyAngularVelocity = BallMath.rollingAngularVelocity(root.AssemblyLinearVelocity, RADIUS)

	-- Dribble credit: an opponent who closed you down and is now behind you, at a distance.
	local look = BallMath.flatUnit(root.CFrame.LookVector) or Vector3.zAxis
	for _, other in Players:GetPlayers() do
		if other == player or not other.Team or other.Team == player.Team or beaten[other] then
			continue
		end
		local otherRoot = services.PlayerService.GetCharacterParts(other)
		if not otherRoot then
			continue
		end
		local offset = BallMath.flat(otherRoot.Position - root.Position)
		local distance = offset.Magnitude
		if distance <= BEAT_CHALLENGE_RADIUS then
			challengers[other] = true
		elseif challengers[other] and distance >= BEAT_CLEAR_DISTANCE and look:Dot(offset / distance) < -0.2 then
			challengers[other] = nil
			beaten[other] = true
			services.GameEventService.Report(player, "Dribble")
		end
	end
end

local function updateBotHeld()
	local bot = botHolder :: BotKeeper
	if not playEnabled or bot.model.Parent == nil or bot.humanoid.Health <= 0 then
		release()
		return
	end
	if not handHeld then
		local velocity = bot.root.AssemblyLinearVelocity
		align.Position = BallMath.dribblePoint(bot.root.CFrame, bot.root.Size, bot.humanoid.HipHeight, velocity, RADIUS, BALL)
		ball.AssemblyAngularVelocity = BallMath.rollingAngularVelocity(velocity, RADIUS)
		return
	end
	align.Position = BallMath.handHoldPoint(bot.root.CFrame, bot.root.Size, bot.humanoid.HipHeight, KEEPER)
	ball.AssemblyAngularVelocity = Vector3.zero
end

-- Too hard to hold: push the ball away from goal and to one side.
local function parryAway(side: number, speed: number)
	local away = Vector3.new(-side, 0, 0)
	local lateral = Vector3.new(0, 0, if rng:NextNumber() < 0.5 then -1 else 1)
	local direction = (away + lateral * rng:NextNumber(0.4, 1)).Unit
	ball.AssemblyLinearVelocity = direction * speed * KEEPER.ParrySpeedKeep + Vector3.new(0, KEEPER.ParryLoft, 0)
	curve = nil
	ball:SetAttribute("ShotStyle", "")
	lastKick = nil
end

-- An outfield bot (or a bot keeper outside its box) collects the ball at its feet.
local function botGain(bot: BotKeeper)
	local record = lastKick
	lastKick = nil
	if record and now() - record.time <= PASS_CREDIT_SECONDS then
		local name = bot.model.Name
		if record.teamName ~= bot.teamName then
			services.BotService.Report(name, "Interception")
		elseif record.kind == "Pass" and record.player and record.player.Parent ~= nil then
			services.GameEventService.Report(record.player, "Pass") -- a player's pass to a bot counts
		elseif record.kind == "Pass" and record.botName and record.botName ~= name then
			services.BotService.Report(record.botName, "Pass")
		end
	end
	curve = nil
	ball:SetAttribute("ShotStyle", "")
	table.clear(challengers)
	table.clear(beaten)
	setCarrier(nil)
	botHolder = bot
	ball:SetAttribute("CarrierBot", bot.model.Name)
	ball.CanCollide = false
	align.Position = ball.Position
	align.Enabled = true
	ball.AssemblyLinearVelocity = Vector3.zero
	pushTouch(nil, bot.teamName, bot.model.Name)
end

-- An AI goalkeeper reached the ball: parry it or hold it.
local function botSave(bot: BotKeeper, speed: number, kickRecord: KickRecord?, recentKick: boolean)
	local facedShot = recentKick
		and kickRecord ~= nil
		and kickRecord.kind == "Shot"
		and kickRecord.teamName ~= bot.teamName
	if facedShot and kickRecord and not kickRecord.onTargetAwarded then
		kickRecord.onTargetAwarded = true
		if kickRecord.player and kickRecord.player.Parent ~= nil then
			services.GameEventService.Report(kickRecord.player, "ShotOnTarget")
		elseif kickRecord.botName then
			services.BotService.Report(kickRecord.botName, "ShotOnTarget")
		end
	end
	if speed > KEEPER.CatchMaxSpeed then
		parryAway(bot.side, speed)
		bot.noCatchUntil = now() + KEEPER.ParryNoCatchSeconds
		BallRemote:FireAllClients("Action", "Save", 0, {
			parry = true,
			bot = true,
			team = bot.teamName,
			botName = bot.model.Name,
		})
		return
	end
	lastKick = nil
	curve = nil
	ball:SetAttribute("ShotStyle", "")
	table.clear(challengers)
	table.clear(beaten)
	pushTouch(nil, bot.teamName, bot.model.Name)
	setCarrier(nil)
	botHolder = bot
	ball:SetAttribute("CarrierBot", bot.model.Name)
	setHandHeld(true)
	ball.CanCollide = false
	align.Position = ball.Position
	align.Enabled = true
	ball.AssemblyLinearVelocity = Vector3.zero
	if facedShot then
		BallRemote:FireAllClients("Action", "Save", 0, {
			parry = false,
			bot = true,
			team = bot.teamName,
			botName = bot.model.Name,
		})
	end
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

	-- The latest kick, if it was an opponent's shot or a teammate's pass (keeper rules).
	local kickRecord = lastKick
	local recentKick = kickRecord ~= nil and t - kickRecord.time <= PASS_CREDIT_SECONDS

	local best: Player? = nil
	local bestScore = 1 -- distance as a share of that player's reach; under 1 is in reach
	local bestUsesHands = false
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
		-- A keeper in their own box uses their hands: more reach, and up to the bar.
		local reach = radius
		local maxHeight = BALL.PickupMaxHeight
		local hands = isKeeperInOwnBox(player, root)
		if hands and KEEPER.BackPassRule and recentKick and kickRecord then
			local fromTeammate = kickRecord.kind == "Pass"
				and kickRecord.player ~= player
				and kickRecord.teamName == teamName(player)
			if fromTeammate then
				hands = false -- back-pass: feet only
			end
		end
		if hands then
			reach = KEEPER.CatchRadius
			maxHeight = KEEPER.CatchMaxHeight
			if t < (diveUntil[player] or 0) then
				reach += KEEPER.DiveReachBonus
			end
		end

		local feetY = BallMath.groundY(root.CFrame, root.Size, humanoid.HipHeight)
		if ballPosition.Y - feetY > maxHeight then
			continue
		end
		local distance = BallMath.flat(ballPosition - root.Position).Magnitude
			- services.AbilityService.GetPickupBonus(player)
		local score = distance / reach
		if score < bestScore then
			best = player
			bestScore = score
			bestUsesHands = hands
		end
	end
	-- Bots. A bot keeper in its own box uses its hands (and takes back-passes too, because
	-- it cannot play with its feet); every other bot collects with its feet like a player.
	local bestBot: BotKeeper? = nil
	local bestBotUsesHands = false
	for _, bot in services.BotService.GetBots() do
		if t < bot.noCatchUntil or t < bot.stunnedUntil or bot.model.Parent == nil then
			continue
		end
		local hands = bot.keeper and BallMath.insidePenaltyArea(bot.root.Position, bot.side, PITCH)
		local reach = radius + bot.pickupBonus
		local maxHeight = BALL.PickupMaxHeight
		if hands then
			reach = KEEPER.CatchRadius + (if t < bot.diveUntil then KEEPER.DiveReachBonus else 0)
			maxHeight = KEEPER.CatchMaxHeight
		end
		local feetY = BallMath.groundY(bot.root.CFrame, bot.root.Size, bot.humanoid.HipHeight)
		if ballPosition.Y - feetY > maxHeight then
			continue
		end
		local score = BallMath.flat(ballPosition - bot.root.Position).Magnitude / reach
		if score < bestScore then
			bestBot = bot
			bestScore = score
			bestBotUsesHands = hands
		end
	end
	if bestBot then
		if bestBotUsesHands then
			botSave(bestBot, speed, kickRecord, recentKick)
		else
			botGain(bestBot)
		end
		return
	end

	if not best then
		return
	end
	if not bestUsesHands then
		gainPossession(best)
		return
	end

	-- Goalkeeper: a save if this was an opponent's shot.
	local keeper = best
	local facedShot = recentKick
		and kickRecord ~= nil
		and kickRecord.kind == "Shot"
		and kickRecord.teamName ~= teamName(keeper)
	if facedShot and kickRecord then
		if not kickRecord.onTargetAwarded then
			kickRecord.onTargetAwarded = true
			if kickRecord.player and kickRecord.player.Parent ~= nil then
				services.GameEventService.Report(kickRecord.player, "ShotOnTarget")
			elseif kickRecord.botName then
				services.BotService.Report(kickRecord.botName, "ShotOnTarget")
			end
		end
		services.GameEventService.Report(keeper, "Save")
	end

	if speed > KEEPER.CatchMaxSpeed then
		parryAway(services.MatchService.GetTeamSide(keeper) or 1, speed)
		recordTouch(keeper)
		kickImmunityUntil[keeper] = t + KEEPER.ParryNoCatchSeconds
		BallRemote:FireAllClients("Action", "Save", keeper.UserId, { parry = true })
		return
	end

	gainPossession(keeper)
	setHandHeld(true)
	if facedShot then
		BallRemote:FireAllClients("Action", "Save", keeper.UserId, { parry = false })
	end
end

local function applyCurve(dt: number)
	local active = curve
	if not active then
		return
	end
	if now() > active.endsAt then
		curve = nil
		return
	end
	local velocity = ball.AssemblyLinearVelocity
	ball.AssemblyLinearVelocity = velocity + BallMath.curveAcceleration(velocity, active.side, active.acceleration) * dt
end

-- A shot that reaches the attacked goal's mouth (net, post or bar) is on target.
local function checkShotOnTarget()
	local record = lastKick
	if not record or record.kind ~= "Shot" or record.onTargetAwarded or now() - record.time > SHOT_CREDIT_SECONDS then
		return
	end
	local attackedSide = nil
	for _, team in GameConfig.Teams do
		if record.teamName ~= nil and team.Name ~= record.teamName then
			attackedSide = team.Side
		end
	end
	if not attackedSide then
		return
	end
	local p = ball.Position
	local margin = 1.5
	if
		attackedSide * p.X > PITCH.Length / 2 - margin
		and math.abs(p.Z) < PITCH.GoalWidth / 2 + margin
		and p.Y < PITCH.FloorY + PITCH.GoalHeight + margin
	then
		record.onTargetAwarded = true
		if record.player and record.player.Parent ~= nil then
			services.GameEventService.Report(record.player, "ShotOnTarget")
		elseif record.botName then
			services.BotService.Report(record.botName, "ShotOnTarget")
		end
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
		headerReadyAt[player] = nil
		chargeStartedAt[player] = nil
		tackleReadyAt[player] = nil
		diveUntil[player] = nil
	end)
end

function BallService.Step(dt: number)
	if carrier then
		updateHeld()
	elseif botHolder then
		updateBotHeld()
	else
		applyDrag(dt)
		applyCurve(dt)
		checkShotOnTarget()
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
	lastKick = nil
	curve = nil
	ball:SetAttribute("ShotStyle", "")
	live = true
end

-- Stop the ball counting for anything until the next Reset (used after a goal).
function BallService.MarkDead()
	live = false
	release()
end

-- True while a goalkeeper is holding the ball in their hands.
function BallService.IsHandHeld(): boolean
	return handHeld
end

-- True while this bot has the ball (at its feet or, for a keeper, in its hands).
function BallService.IsBotHolding(bot: BotKeeper): boolean
	return botHolder == bot
end

-- Which team has the ball, and where that player or bot is. nil when the ball is loose.
function BallService.GetPossession(): (string?, BasePart?)
	if carrier then
		local root = services.PlayerService.GetCharacterParts(carrier)
		return teamName(carrier), root
	elseif botHolder then
		return botHolder.teamName, botHolder.root
	end
	return nil, nil
end

-- A bot kicks or throws the ball. kind: "Pass" or "Shot". Nobody earns credit for it, but
-- the kick is remembered so a keeper's save or an interception against it still counts.
-- opts (optional): { style: string?, curve: { side, acceleration, seconds }? } for ability shots.
function BallService.BotKick(bot: BotKeeper, velocity: Vector3, kind: string, opts: any?): boolean
	if botHolder ~= bot or not live or not playEnabled or not BallMath.isFiniteVector(velocity) then
		return false
	end
	local fromHands = handHeld
	local start = ball.Position
	if not fromHands then
		local direction = BallMath.flatUnit(velocity) or BallMath.flatUnit(bot.root.CFrame.LookVector) or Vector3.zAxis
		local facing = CFrame.lookAt(bot.root.Position, bot.root.Position + direction)
		start = BallMath.dribblePoint(facing, bot.root.Size, bot.humanoid.HipHeight, Vector3.zero, RADIUS, BALL)
	end
	release()
	ball.CFrame = CFrame.new(clampInsideArena(start))
	ball.AssemblyLinearVelocity = velocity
	ball.AssemblyAngularVelocity = BallMath.rollingAngularVelocity(velocity, RADIUS)
	bot.noCatchUntil = now()
		+ (if fromHands then BalanceConfig.GoalkeeperBot.NoCatchAfterReleaseSeconds else BALL.KickerImmunitySeconds)
	curve = nil
	ball:SetAttribute("ShotStyle", if opts and opts.style then opts.style else "")
	if opts and opts.curve then
		curve = {
			side = opts.curve.side,
			acceleration = opts.curve.acceleration,
			endsAt = now() + opts.curve.seconds,
		}
	end
	lastKick = {
		player = nil,
		botName = bot.model.Name,
		teamName = bot.teamName,
		kind = kind,
		time = now(),
		onTargetAwarded = false,
	}
	BallRemote:FireAllClients("Action", "Kick", 0, {
		botName = bot.model.Name,
		kind = kind,
		power = math.clamp(velocity.Magnitude / SHOT.MaxSpeed, 0, 1),
	})
	return true
end

-- True if a loose ball is in the air within heading reach of a character at `rootPosition`
-- whose feet are at `feetY`. The same test for players and bots.
local function inHeaderReach(rootPosition: Vector3, feetY: number): boolean
	local ballPosition = ball.Position
	if ballPosition.Y - feetY < HEADER.MinBallHeight then
		return false
	end
	local head = rootPosition + Vector3.new(0, HEADER.HeadHeight, 0)
	return (ballPosition - head).Magnitude <= HEADER.Reach
end

-- A bot heads a loose ball that is in the air by its head. kind: "Pass" or "Shot".
function BallService.BotHeader(bot: BotKeeper, velocity: Vector3, kind: string): boolean
	if not HEADER.Enabled or not live or not playEnabled or not BallMath.isFiniteVector(velocity) then
		return false
	end
	if carrier ~= nil or botHolder ~= nil or handHeld then
		return false
	end
	local feetY = BallMath.groundY(bot.root.CFrame, bot.root.Size, bot.humanoid.HipHeight)
	if not inHeaderReach(bot.root.Position, feetY) then
		return false
	end
	ball.AssemblyLinearVelocity = velocity
	ball.AssemblyAngularVelocity = BallMath.rollingAngularVelocity(velocity, RADIUS)
	bot.noCatchUntil = now() + BALL.KickerImmunitySeconds
	curve = nil
	ball:SetAttribute("ShotStyle", "")
	pushTouch(nil, bot.teamName, bot.model.Name)
	lastKick = {
		player = nil,
		botName = bot.model.Name,
		teamName = bot.teamName,
		kind = kind,
		time = now(),
		onTargetAwarded = false,
	}
	BallRemote:FireAllClients("Action", "Kick", 0, {
		botName = bot.model.Name,
		kind = "Header",
		power = math.clamp(velocity.Magnitude / SHOT.MaxSpeed, 0, 1),
	})
	return true
end

-- A bot tries to win the ball from whoever has it at their feet. Same range and facing
-- rules as a player's tackle. Returns true if it won the ball.
function BallService.BotTackle(bot: BotKeeper): boolean
	if not live or not playEnabled or handHeld or services.MatchService.IsMovementFrozen() then
		return false
	end
	local t = now()
	local victim = carrier
	local botVictim = botHolder
	local victimRoot: BasePart? = nil
	if victim and teamName(victim) ~= bot.teamName then
		victimRoot = services.PlayerService.GetCharacterParts(victim)
	elseif botVictim and botVictim ~= bot and botVictim.teamName ~= bot.teamName then
		victimRoot = botVictim.root
	end
	if not victimRoot then
		return false
	end
	local offset = BallMath.flat(victimRoot.Position - bot.root.Position)
	local distance = offset.Magnitude
	local look = BallMath.flatUnit(bot.root.CFrame.LookVector) or Vector3.zAxis
	local facing = distance < 2 or look:Dot(offset / distance) >= TACKLE.FacingDot
	local success = distance <= TACKLE.Range * bot.tackleRangeMultiplier and facing
	local wrongFootSeconds = nil
	if success and victim and services.AbilityService.IsTackleImmune(victim) then
		success = false
		wrongFootSeconds = services.AbilityService.GetWrongFootSeconds(victim)
	elseif success and not victim and botVictim and t < botVictim.immuneUntil then
		success = false
		wrongFootSeconds = botVictim.wrongFootSeconds
	end
	local tackledUserId = nil
	local tackledBotName = nil
	if success then
		if victim then
			tackledUserId = victim.UserId
			noPickupUntil[victim] = t + TACKLE.VictimNoPickupSeconds
			services.PlayerService.ApplyRecovery(victim, TACKLE.VictimStumbleSeconds)
		elseif botVictim then
			tackledBotName = botVictim.model.Name
			botVictim.noCatchUntil = t + TACKLE.VictimNoPickupSeconds
			botVictim.stunnedUntil = t + TACKLE.VictimStumbleSeconds
		end
		release()
		local toward = BallMath.flatUnit(bot.root.Position - ball.Position) or Vector3.zAxis
		ball.AssemblyLinearVelocity = toward * TACKLE.PopSpeed + Vector3.new(0, TACKLE.PopLoft, 0)
		pushTouch(nil, bot.teamName, bot.model.Name)
		lastKick = nil
		services.BotService.Report(bot.model.Name, "Tackle")
	else
		bot.stunnedUntil = t + (wrongFootSeconds or TACKLE.WhiffRecoverySeconds)
	end
	BallRemote:FireAllClients("Action", "Tackle", 0, {
		success = success,
		victim = tackledUserId,
		bot = true,
		botName = bot.model.Name,
		victimBot = success and tackledUserId == nil,
		victimBotName = tackledBotName,
	})
	return success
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

-- Ability kicks. opts: { kind: "Shot" | "Pass", style: string?, curve: {side, acceleration, seconds}? }
-- Returns false if the player is not the carrier or play is not allowed.
function BallService.KickFromCarrier(player: Player, velocity: Vector3, opts): boolean
	if carrier ~= player or handHeld or not live or not playEnabled or not BallMath.isFiniteVector(velocity) then
		return false
	end
	local root, humanoid = services.PlayerService.GetCharacterParts(player)
	if not root or not humanoid then
		return false
	end
	chargeStartedAt[player] = nil
	kick(player, root, humanoid, velocity, opts.kind, opts.style)
	if opts.curve then
		curve = {
			side = opts.curve.side,
			acceleration = opts.curve.acceleration,
			endsAt = now() + opts.curve.seconds,
		}
	end
	return true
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
