-- Bots: AI players that fill every formation slot no player holds.
--
-- With the default settings each team always has 11 on the pitch: players first, bots for
-- the rest. A bot leaves within half a second of a player taking its slot and comes back
-- if they go. The bot in the goalkeeper slot is a goalkeeper; the others are outfield.
--
-- A bot is a server-owned R15 character: Roblox's standard blocky rig, cloned from one
-- template and coloured as a kit. The server plays its idle and run animations; kicks,
-- tackles, stumbles and dives are the same procedural poses players use, played on each
-- client (AnimationController) from the Action events, which carry the bot's model name.
-- If the rig cannot be created (no network), bots fall back to a plain block figure.
--
-- This service only decides where
-- it runs and when it wants to pass, shoot or tackle (BotBrain and KeeperBrain hold the
-- maths). BallService applies the rules, with the same reach, speeds and tackle range as
-- for players.
--
-- Outfield bots, in order of priority:
--   with the ball      shoot if in range; pass if pressed or after a few seconds; else dribble
--   nearest to it      the closest bots on a team go to a loose ball or press the carrier
--   everyone else      hold the team shape, which slides with the ball
--
-- Bots earn nothing and are credited with nothing (no XP, EGO, stats, goals or assists).
-- Tuning: BalanceConfig.Bots and BalanceConfig.GoalkeeperBot.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local GameConfig = require(Shared.Config.GameConfig)
local BalanceConfig = require(Shared.Config.BalanceConfig)
local AnimationConfig = require(Shared.Config.AnimationConfig)
local BallMath = require(Shared.Util.BallMath)
local BotBrain = require(Shared.Util.BotBrain)
local KeeperBrain = require(Shared.Util.KeeperBrain)

local BOTS = BalanceConfig.Bots
local BOT = BalanceConfig.GoalkeeperBot -- keeper-only numbers
local KEEPER = BalanceConfig.Goalkeeper
local PASS = BalanceConfig.Pass
local SHOT = BalanceConfig.Shot
local PITCH = GameConfig.Pitch
local BOT_ANIMATIONS = AnimationConfig.Bots
local BallRemote = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("BallRemote")
local SYNC_SECONDS = 0.5
local HIP_HEIGHT = 2 -- block figure only
local TEMPLATE_TIMEOUT_SECONDS = 12

local BotService = {}

type Bot = {
	-- Read and written by BallService (its BotKeeper type).
	model: Model,
	root: BasePart,
	humanoid: Humanoid,
	teamName: string,
	side: number,
	keeper: boolean,
	diveUntil: number,
	noCatchUntil: number,
	stunnedUntil: number,
	-- Private.
	idleTrack: AnimationTrack?,
	runTrack: AnimationTrack?,
	running: boolean,
	key: string,
	slotIndex: number,
	home: Vector3, -- formation spot, flat
	nextThinkAt: number,
	hadBall: boolean,
	gotBallAt: number,
	tackleReadyAt: number,
	-- Keeper only.
	diveReadyAt: number,
	boostUntil: number,
	threatSince: number?,
	throwAt: number?,
}

local services
local bots: { [string]: Bot } = {}
local folder: Folder? = nil
local sinceSync = SYNC_SECONDS
-- The R15 rig every bot is cloned from. "Loading" until Roblox returns it.
local template: Model? = nil
local templateState = "Loading"
local templateRequestedAt = 0
local rng = Random.new()

local function now(): number
	return Workspace:GetServerTimeNow()
end

-- Building the figure ------------------------------------------------------------------------

local function bodyPart(model: Model, root: BasePart, name: string, size: Vector3, offset: Vector3, color: Color3): Part
	local part = Instance.new("Part")
	part.Name = name
	part.Size = size
	part.Color = color
	part.Material = Enum.Material.SmoothPlastic
	part.CanCollide = false
	part.CanTouch = false
	part.CanQuery = false
	part.Massless = true
	part.CFrame = root.CFrame * CFrame.new(offset)
	local weld = Instance.new("WeldConstraint")
	weld.Part0 = root
	weld.Part1 = part
	weld.Parent = part
	part.Parent = model
	return part
end

local function nameTag(head: BasePart, teamColor: Color3, labelText: string)
	local billboard = Instance.new("BillboardGui")
	billboard.Name = "TeamMarker"
	billboard.Size = UDim2.fromOffset(140, 34)
	billboard.StudsOffset = Vector3.new(0, 2.6, 0)
	billboard.MaxDistance = 140
	billboard.Adornee = head
	local label = Instance.new("TextLabel")
	label.Size = UDim2.fromScale(1, 1)
	label.BackgroundTransparency = 1
	label.Font = Enum.Font.GothamBold
	label.TextScaled = true
	label.TextColor3 = teamColor
	label.TextStrokeTransparency = 0.3
	label.Text = labelText
	label.Parent = billboard
	billboard.Parent = head
end

local function setUpHumanoid(humanoid: Humanoid)
	humanoid.BreakJointsOnDeath = false
	humanoid.WalkSpeed = BOTS.RunSpeed
	humanoid.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None
	humanoid.HealthDisplayType = Enum.HumanoidHealthDisplayType.AlwaysOff
	humanoid:SetStateEnabled(Enum.HumanoidStateType.Jumping, false)
	humanoid:SetStateEnabled(Enum.HumanoidStateType.FallingDown, false)
	humanoid:SetStateEnabled(Enum.HumanoidStateType.Ragdoll, false)
	humanoid:SetStateEnabled(Enum.HumanoidStateType.Climbing, false)
end

-- Kit colours for each R15 part. Keepers wear a different shirt and white gloves.
local SKIN = Color3.fromRGB(235, 200, 170)
local SHORTS = Color3.fromRGB(35, 38, 48)
local BOOTS = Color3.fromRGB(20, 20, 24)

local function kitColors(teamColor: Color3, keeper: boolean): { [string]: Color3 }
	local shirt = if keeper then teamColor:Lerp(Color3.fromRGB(255, 220, 60), 0.55) else teamColor
	local hands = if keeper then Color3.fromRGB(255, 255, 255) else SKIN
	local socks = teamColor:Lerp(Color3.new(1, 1, 1), 0.35)
	return {
		Head = SKIN,
		UpperTorso = shirt,
		LowerTorso = SHORTS,
		LeftUpperArm = shirt,
		RightUpperArm = shirt,
		LeftLowerArm = if keeper then shirt else SKIN,
		RightLowerArm = if keeper then shirt else SKIN,
		LeftHand = hands,
		RightHand = hands,
		LeftUpperLeg = SHORTS,
		RightUpperLeg = SHORTS,
		LeftLowerLeg = socks,
		RightLowerLeg = socks,
		LeftFoot = BOOTS,
		RightFoot = BOOTS,
	}
end

local function loadTrack(animator: Animator, id: string, priority: Enum.AnimationPriority): AnimationTrack?
	if id == "" then
		return nil
	end
	local animation = Instance.new("Animation")
	animation.AnimationId = id
	local ok, track = pcall(function()
		return animator:LoadAnimation(animation)
	end)
	if not ok then
		return nil
	end
	track.Priority = priority
	track.Looped = true
	return track
end

-- A real R15 character cloned from the template. `cframe` is on the floor.
local function buildCharacter(
	source: Model,
	modelName: string,
	teamName: string,
	teamColor: Color3,
	cframe: CFrame,
	keeper: boolean,
	labelText: string
): (Model?, BasePart?, Humanoid?, AnimationTrack?, AnimationTrack?)
	local model = source:Clone()
	local root = model:FindFirstChild("HumanoidRootPart")
	local humanoid = model:FindFirstChildOfClass("Humanoid")
	local head = model:FindFirstChild("Head")
	if not root or not root:IsA("BasePart") or not humanoid or not head or not head:IsA("BasePart") then
		model:Destroy()
		return nil, nil, nil, nil, nil
	end
	model.Name = modelName
	model.PrimaryPart = root
	for name, color in kitColors(teamColor, keeper) do
		local part = model:FindFirstChild(name)
		if part and part:IsA("BasePart") then
			part.Color = color
			part.Material = Enum.Material.SmoothPlastic
			part.CanTouch = false
		end
	end
	root.CanTouch = false
	setUpHumanoid(humanoid)
	nameTag(head, teamColor, labelText)

	model:SetAttribute("Label", labelText)
	model:SetAttribute("Bot", true)
	model:SetAttribute("Goalkeeper", keeper)
	model:SetAttribute("Team", teamName)
	model.Parent = folder :: Folder
	local height = humanoid.HipHeight + root.Size.Y / 2
	model:PivotTo(cframe + Vector3.new(0, height, 0))
	root:SetNetworkOwner(nil) -- the server moves the bot

	local animator = humanoid:FindFirstChildOfClass("Animator")
	if not animator then
		animator = Instance.new("Animator")
		animator.Parent = humanoid
	end
	local idle = loadTrack(animator :: Animator, BOT_ANIMATIONS.Idle, Enum.AnimationPriority.Idle)
	local run = loadTrack(animator :: Animator, BOT_ANIMATIONS.Run, Enum.AnimationPriority.Movement)
	if idle then
		idle:Play()
	end
	return model, root, humanoid, idle, run
end

-- Fallback when the R15 rig is not available: a figure made of blocks, with no animation.
local function buildBlockFigure(modelName: string, teamName: string, teamColor: Color3, cframe: CFrame, keeper: boolean, labelText: string): (Model, BasePart, Humanoid)
	cframe += Vector3.new(0, HIP_HEIGHT + 1, 0)
	local model = Instance.new("Model")
	model.Name = modelName

	local root = Instance.new("Part")
	root.Name = "HumanoidRootPart"
	root.Size = Vector3.new(2, 2, 1)
	root.Transparency = 1
	root.CanTouch = false
	root.CFrame = cframe
	root.Parent = model
	model.PrimaryPart = root

	-- Keepers wear a different shirt and gloves.
	local kit = if keeper then teamColor:Lerp(Color3.fromRGB(255, 220, 60), 0.55) else teamColor
	local skin = Color3.fromRGB(235, 200, 170)
	local dark = Color3.fromRGB(35, 38, 48)
	local glove = if keeper then Color3.fromRGB(255, 255, 255) else skin
	bodyPart(model, root, "Torso", Vector3.new(2, 2, 1), Vector3.zero, kit)
	local head = bodyPart(model, root, "Head", Vector3.new(1.2, 1.2, 1.2), Vector3.new(0, 1.6, 0), skin)
	bodyPart(model, root, "LeftArm", Vector3.new(0.9, 1.9, 0.9), Vector3.new(-1.5, 0, 0), kit)
	bodyPart(model, root, "RightArm", Vector3.new(0.9, 1.9, 0.9), Vector3.new(1.5, 0, 0), kit)
	bodyPart(model, root, "LeftGlove", Vector3.new(1.1, 0.7, 1.1), Vector3.new(-1.5, -1.2, 0), glove)
	bodyPart(model, root, "RightGlove", Vector3.new(1.1, 0.7, 1.1), Vector3.new(1.5, -1.2, 0), glove)
	bodyPart(model, root, "LeftLeg", Vector3.new(0.9, 2, 0.9), Vector3.new(-0.5, -2, 0), dark)
	bodyPart(model, root, "RightLeg", Vector3.new(0.9, 2, 0.9), Vector3.new(0.5, -2, 0), dark)

	local humanoid = Instance.new("Humanoid")
	humanoid.RigType = Enum.HumanoidRigType.R15
	humanoid.HipHeight = HIP_HEIGHT
	humanoid.RequiresNeck = false
	setUpHumanoid(humanoid)
	humanoid.Parent = model
	nameTag(head, teamColor, labelText)

	model:SetAttribute("Label", labelText)
	model:SetAttribute("Bot", true)
	model:SetAttribute("Goalkeeper", keeper)
	model:SetAttribute("Team", teamName)
	model.Parent = folder :: Folder
	root:SetNetworkOwner(nil) -- the server moves the bot
	return model, root, humanoid
end

-- Spawning and removing ---------------------------------------------------------------------

local function isKeeperSlot(index: number): boolean
	local slot = GameConfig.Formation[index]
	return slot ~= nil and slot.Role == "Goalkeeper"
end

local function spawnBot(team, index: number)
	local slot = GameConfig.Formation[index]
	local keeper = isKeeperSlot(index)
	local key = `{team.Name}:{index}`
	local slotCFrame = services.MatchService.GetSlotCFrame(team.Name, index)
	local floor = slotCFrame.Rotation + Vector3.new(slotCFrame.Position.X, PITCH.FloorY, slotCFrame.Position.Z)
	local labelText = if keeper then "GK BOT" else `BOT {index}`
	local modelName = `Bot_{team.Name}_{index}`
	local model: Model?, root: BasePart?, humanoid: Humanoid? = nil, nil, nil
	local idleTrack: AnimationTrack?, runTrack: AnimationTrack? = nil, nil
	if template then
		model, root, humanoid, idleTrack, runTrack =
			buildCharacter(template, modelName, team.Name, team.Color.Color, floor, keeper, labelText)
	end
	if not model or not root or not humanoid then
		model, root, humanoid = buildBlockFigure(modelName, team.Name, team.Color.Color, floor, keeper, labelText)
	end
	local home = BallMath.formationPosition(team.Side, slot.Depth * PITCH.Length / 2, slot.Lateral * PITCH.Width / 2, 0)
	bots[key] = {
		model = model,
		root = root,
		humanoid = humanoid,
		teamName = team.Name,
		side = team.Side,
		keeper = keeper,
		diveUntil = 0,
		noCatchUntil = 0,
		stunnedUntil = 0,
		idleTrack = idleTrack,
		runTrack = runTrack,
		running = false,
		key = key,
		slotIndex = index,
		home = home,
		nextThinkAt = now() + rng:NextNumber(0, BOTS.ThinkSeconds), -- spread the thinking out
		hadBall = false,
		gotBallAt = 0,
		tackleReadyAt = 0,
		diveReadyAt = 0,
		boostUntil = 0,
		threatSince = nil,
		throwAt = nil,
	}
end

local function removeBot(key: string)
	local bot = bots[key]
	if bot then
		bots[key] = nil
		bot.model:Destroy() -- BallService lets go of the ball when it sees the model is gone
	end
end

local function teamHasPlayers(teamName: string): boolean
	for _, player in Players:GetPlayers() do
		if player.Team and player.Team.Name == teamName then
			return true
		end
	end
	return false
end

-- Should a bot stand in this slot right now?
local function wantsBot(teamName: string, index: number, outfieldSoFar: number): boolean
	if services.MatchService.IsSlotTaken(teamName, index) then
		return false
	end
	if isKeeperSlot(index) then
		return BOT.Enabled
	end
	return BOTS.Enabled and outfieldSoFar < BOTS.OutfieldPerTeam
end

local function sync()
	if templateState == "Loading" then
		if now() - templateRequestedAt < TEMPLATE_TIMEOUT_SECONDS then
			return -- wait for the character rig before spawning anyone
		end
		templateState = "Failed"
		warn("[BotService] The R15 rig did not load in time; bots will be block figures")
	end
	local allowed = BOTS.InLobby or services.MatchmakingService.GetRole() ~= "Lobby"
	for _, team in GameConfig.Teams do
		local teamAllowed = allowed and (BOTS.FillEmptyTeams or teamHasPlayers(team.Name))
		local outfield = 0
		for index = 1, GameConfig.TeamSize do
			local key = `{team.Name}:{index}`
			local bot = bots[key]
			if bot then
				local lost = bot.model.Parent == nil
					or bot.humanoid.Health <= 0
					or bot.root.Position.Y < PITCH.FloorY - 20
					or not BallMath.isFiniteVector(bot.root.Position)
				if lost then
					removeBot(key)
					bot = nil
				end
			end
			local wanted = teamAllowed and wantsBot(team.Name, index, outfield)
			if wanted and not isKeeperSlot(index) then
				outfield += 1
			end
			if wanted and not bot then
				spawnBot(team, index)
			elseif not wanted and bot then
				removeBot(key)
			end
		end
	end
end

-- Who is on the pitch ----------------------------------------------------------------------

-- Everyone except `bot`, split into its teammates (pass targets) and opponents (positions).
local function everyoneElse(bot: Bot)
	local teammates = {}
	local opponents = {}
	for _, player in Players:GetPlayers() do
		local root = services.PlayerService.GetCharacterParts(player)
		if not root or not player.Team then
			continue
		end
		if player.Team.Name == bot.teamName then
			table.insert(teammates, {
				position = root.Position,
				velocity = root.AssemblyLinearVelocity,
				bonus = BOTS.HumanPassBonus,
			})
		else
			table.insert(opponents, root.Position)
		end
	end
	for _, other in bots do
		if other == bot or other.model.Parent == nil then
			continue
		end
		if other.teamName == bot.teamName then
			if not other.keeper then -- never pass back to the bot keeper
				table.insert(teammates, { position = other.root.Position, velocity = other.root.AssemblyLinearVelocity })
			end
		else
			table.insert(opponents, other.root.Position)
		end
	end
	return teammates, opponents
end

-- Bots stand still for the kickoff countdown and while a goal is celebrated.
local function standingStill(): boolean
	return services.MatchService.IsMovementFrozen() or services.MatchService.GetPhase() == "GoalScored"
end

local function moveTowards(bot: Bot, target: Vector3, speed: number)
	local offset = BallMath.flat(target - bot.root.Position)
	local distance = offset.Magnitude
	if distance <= BOT.ArriveDistance then
		bot.humanoid:Move(Vector3.zero)
	else
		-- Slow down on arrival so the bot does not shuffle back and forth.
		bot.humanoid.WalkSpeed = math.min(speed, math.max(distance * 8, 4))
		bot.humanoid:Move(offset / distance)
	end
end

-- Goalkeeper decisions ---------------------------------------------------------------------

local function throwBall(bot: Bot, ballPosition: Vector3)
	local teammates, opponents = everyoneElse(bot)

	local target = KeeperBrain.chooseThrowTarget(ballPosition, bot.side, teammates, opponents, BOT.ThrowRange, BOT.ThrowMinSpace)
	local velocity
	if target then
		local tuning = table.clone(PASS)
		tuning.MinSpeed *= KEEPER.ThrowSpeedMultiplier
		tuning.MaxSpeed *= KEEPER.ThrowSpeedMultiplier
		tuning.Loft = KEEPER.ThrowLoft
		velocity = BallMath.passVelocity(ballPosition, target.position, target.velocity, tuning)
	else
		-- Nobody free: a long kick up the pitch, towards one side or the other.
		local direction = Vector3.new(-bot.side, 0, rng:NextNumber(-0.45, 0.45)).Unit
		velocity = direction * BOT.ClearSpeed + Vector3.new(0, BOT.ClearLoft, 0)
	end
	services.BallService.BotKick(bot, velocity, "Pass")
end

local function thinkKeeper(bot: Bot)
	local t = now()
	local ballService = services.BallService
	local ball = ballService.GetBall()
	local ballPosition = ball.Position
	local ballVelocity = ball.AssemblyLinearVelocity
	local position = bot.root.Position

	local target = KeeperBrain.homePosition(ballPosition, bot.side, PITCH, BOT)
	local speed = BOT.WalkSpeed

	if ballService.IsBotHolding(bot) then
		bot.threatSince = nil
		if not bot.throwAt then
			bot.throwAt = t + rng:NextNumber(BOT.HoldMinSeconds, BOT.HoldMaxSeconds)
		elseif t >= bot.throwAt then
			bot.throwAt = nil
			throwBall(bot, ballPosition)
		end
		-- Walk a few steps out while looking for a throw (this also turns the bot up the pitch).
		local goal = KeeperBrain.goalCentre(bot.side, PITCH)
		target = goal + Vector3.new(-bot.side * BOT.MaxOut, 0, math.clamp(position.Z, -8, 8))
	else
		bot.throwAt = nil
		local loose = ballService.GetPossession() == nil and ballService.IsLive()
		local z, seconds = nil, nil
		if loose then
			z, seconds = KeeperBrain.shotIntercept(ballPosition, ballVelocity, position.X, bot.side, PITCH, BOT)
		end
		if z and seconds then
			bot.threatSince = bot.threatSince or t
			if t - bot.threatSince >= BOT.ReactionSeconds then
				-- Get across the goal to where the ball is going.
				local halfMouth = PITCH.GoalWidth / 2 + 1
				target = Vector3.new(position.X, 0, math.clamp(z, -halfMouth, halfMouth))
				speed = BOT.SprintSpeed
				local outOfReach = math.abs(z - position.Z) > KEEPER.CatchRadius
				if outOfReach and seconds <= BOT.DiveLeadSeconds and t >= bot.diveReadyAt then
					bot.diveUntil = t + KEEPER.DiveWindowSeconds
					bot.boostUntil = t + KEEPER.DiveSeconds
					bot.diveReadyAt = t + KEEPER.DiveCooldownSeconds
					BallRemote:FireAllClients("Action", "Dive", 0, { botName = bot.model.Name })
				end
			end
		else
			bot.threatSince = nil
			local slow = BallMath.flat(ballVelocity).Magnitude < BOT.CollectSpeed
			local low = ballPosition.Y - PITCH.FloorY <= KEEPER.CatchMaxHeight
			if loose and slow and low and BallMath.insidePenaltyArea(ballPosition, bot.side, PITCH) then
				target = ballPosition -- a loose ball in the box: go and pick it up
				speed = BOT.SprintSpeed
			end
		end
	end

	if standingStill() then
		bot.humanoid:Move(Vector3.zero)
		return
	end
	if t < bot.boostUntil then
		speed = KEEPER.DiveSpeed
	end
	moveTowards(bot, target, speed)
end

-- Outfield decisions -----------------------------------------------------------------------

-- For each team, the outfield bots that should go to the ball this tick.
local function choosePressers(ballPoint: Vector3): { [Bot]: boolean }
	local chosen: { [Bot]: boolean } = {}
	for _, team in GameConfig.Teams do
		local list = {}
		local positions = {}
		for _, bot in bots do
			if bot.teamName == team.Name and not bot.keeper and bot.model.Parent ~= nil then
				table.insert(list, bot)
				table.insert(positions, bot.root.Position)
			end
		end
		for index in BotBrain.nearestIndices(ballPoint, positions, BOTS.Pressers) do
			chosen[list[index]] = true
		end
	end
	return chosen
end

local function carry(bot: Bot, t: number)
	local ballService = services.BallService
	local position = bot.root.Position
	local teammates, opponents = everyoneElse(bot)

	local nearest: Vector3? = nil
	local pressure = math.huge
	for _, opponent in opponents do
		local distance = BallMath.flat(opponent - position).Magnitude
		if distance < pressure then
			pressure = distance
			nearest = opponent
		end
	end

	local carried = t - bot.gotBallAt
	if carried >= BOTS.DecisionDelaySeconds then
		if BotBrain.canShoot(position, bot.side, PITCH, BOTS.ShootRange) then
			local halfMouth = PITCH.GoalWidth / 2 - 2.5
			local aimPoint = Vector3.new(-bot.side * PITCH.Length / 2, 0, rng:NextNumber(-halfMouth, halfMouth))
			local aim = BallMath.flatUnit(aimPoint - position) or Vector3.new(-bot.side, 0, 0)
			local charge = rng:NextNumber(BOTS.ShotChargeMin, BOTS.ShotChargeMax)
			local roll = rng:NextNumber(-1, 1) * BOTS.ShotSpread
			local velocity = BallMath.shotVelocity(aim, SHOT.NeutralAimPitch, charge, roll, SHOT)
			if ballService.BotKick(bot, velocity, "Shot") then
				return
			end
		end
		local pressed = pressure < BOTS.PressureRadius
		if pressed or carried > BOTS.MaxCarrySeconds then
			local target =
				KeeperBrain.chooseThrowTarget(position, bot.side, teammates, opponents, BOTS.PassRange, BOTS.PassMinSpace)
			if target then
				local ballPosition = ballService.GetBall().Position
				local velocity = BallMath.passVelocity(ballPosition, target.position, target.velocity, PASS)
				if ballService.BotKick(bot, velocity, "Pass") then
					return
				end
			elseif pressed and pressure < BOTS.PressureRadius * 0.5 and carried > 1 then
				-- Nobody free and about to be tackled: get rid of it up the pitch.
				local direction = Vector3.new(-bot.side, 0, rng:NextNumber(-0.5, 0.5)).Unit
				if ballService.BotKick(bot, direction * BOTS.ClearSpeed + Vector3.new(0, BOTS.ClearLoft, 0), "Pass") then
					return
				end
			end
		end
	end

	local direction = BotBrain.dribbleDirection(position, bot.side, PITCH, nearest)
	moveTowards(bot, position + direction * 12, BOTS.DribbleSpeed)
end

local function thinkOutfield(bot: Bot, t: number, pressers: { [Bot]: boolean })
	local ballService = services.BallService
	if t < bot.stunnedUntil or standingStill() then
		bot.humanoid:Move(Vector3.zero)
		return
	end

	local holding = ballService.IsBotHolding(bot)
	if holding and not bot.hadBall then
		bot.gotBallAt = t
	end
	bot.hadBall = holding
	if holding then
		carry(bot, t)
		return
	end

	local ball = ballService.GetBall()
	local ballPosition = ball.Position
	local owner, ownerRoot = ballService.GetPossession()
	local state = if owner == nil then "Loose" elseif owner == bot.teamName then "Attack" else "Defend"
	local shape = BotBrain.shapePosition(bot.home, bot.side, ballPosition, state, PITCH, BOTS)

	-- Nobody chases a ball that is dead, in a keeper's hands, or with their own team.
	local contest = ballService.IsLive() and not ballService.IsHandHeld() and state ~= "Attack"
	if not contest or not pressers[bot] then
		moveTowards(bot, shape, BOTS.RunSpeed)
		return
	end

	if state == "Loose" then
		-- Run to where the ball will be in a moment.
		moveTowards(bot, ballPosition + BallMath.flat(ball.AssemblyLinearVelocity) * 0.3, BOTS.ChaseSpeed)
		return
	end

	-- Press the carrier, and tackle when close enough.
	local targetPosition = if ownerRoot then ownerRoot.Position else ballPosition
	moveTowards(bot, targetPosition, BOTS.ChaseSpeed)
	local distance = BallMath.flat(targetPosition - bot.root.Position).Magnitude
	if distance <= BOTS.TackleDistance and t >= bot.tackleReadyAt then
		bot.tackleReadyAt = t + BOTS.TackleCooldownSeconds
		if rng:NextNumber() < BOTS.TackleChance then
			ballService.BotTackle(bot)
		end
	end
end

-- Public API --------------------------------------------------------------------------------

function BotService.Init(allServices)
	services = allServices
end

function BotService.Start()
	local created = Instance.new("Folder")
	created.Name = "Bots"
	created.Parent = Workspace
	folder = created

	-- One web call for the rig; every bot is a clone of it.
	templateRequestedAt = now()
	task.spawn(function()
		local ok, result = pcall(function()
			return Players:CreateHumanoidModelFromDescription(Instance.new("HumanoidDescription"), Enum.HumanoidRigType.R15)
		end)
		if templateState ~= "Loading" then
			return -- gave up waiting
		end
		if ok and result and result:FindFirstChild("HumanoidRootPart") then
			for _, descendant in result:GetDescendants() do
				-- Player-only scripts and anything that would override the kit colours.
				if descendant:IsA("LuaSourceContainer") or descendant:IsA("BodyColors") then
					descendant:Destroy()
				end
			end
			template = result
			templateState = "Ready"
		else
			templateState = "Failed"
			warn(`[BotService] Could not create the R15 rig ({tostring(result)}); bots will be block figures`)
		end
	end)
end

-- Idle or run, at a pace that matches how fast the bot is moving.
local function animate(bot: Bot)
	local run = bot.runTrack
	if not run then
		return
	end
	local speed = BallMath.flat(bot.root.AssemblyLinearVelocity).Magnitude
	local moving = speed > BOT_ANIMATIONS.MovingSpeed
	if moving ~= bot.running then
		bot.running = moving
		if moving then
			run:Play(0.15)
		else
			run:Stop(0.2)
		end
	end
	if moving then
		run:AdjustSpeed(math.clamp(speed / BOT_ANIMATIONS.RunAnimationSpeed, 0.5, 3))
	end
end

function BotService.Step(dt: number)
	sinceSync += dt
	if sinceSync >= SYNC_SECONDS then
		sinceSync = 0
		sync()
	end

	local t = now()
	local pressers: { [Bot]: boolean }? = nil
	for _, bot in bots do
		if bot.model.Parent == nil then
			continue
		end
		animate(bot)
		if bot.keeper then
			thinkKeeper(bot) -- every frame: a keeper has to react quickly
		elseif t >= bot.nextThinkAt then
			bot.nextThinkAt = t + BOTS.ThinkSeconds
			if not pressers then
				local ball = services.BallService.GetBall()
				pressers = choosePressers(ball.Position + BallMath.flat(ball.AssemblyLinearVelocity) * 0.3)
			end
			thinkOutfield(bot, t, pressers)
		end
	end
end

-- Put every bot on its kickoff spot (MatchService calls this with the players).
function BotService.PlaceAll()
	for _, bot in bots do
		if bot.model.Parent == nil then
			continue
		end
		local cframe = services.MatchService.GetSlotCFrame(bot.teamName, bot.slotIndex)
		local height = PITCH.FloorY + bot.humanoid.HipHeight + bot.root.Size.Y / 2
		bot.root.CFrame = cframe.Rotation + Vector3.new(cframe.Position.X, height, cframe.Position.Z)
		bot.root.AssemblyLinearVelocity = Vector3.zero
		bot.humanoid:Move(Vector3.zero)
		bot.hadBall = false
		bot.stunnedUntil = 0
		bot.threatSince = nil
		bot.throwAt = nil
	end
end

-- The name shown for a bot ("BOT 7", "GK BOT"), from its model name.
function BotService.GetLabel(modelName: string): string
	local model = folder and folder:FindFirstChild(modelName)
	local label = model and model:GetAttribute("Label")
	return if type(label) == "string" then label else "Bot"
end

-- Every bot on the pitch, keyed by "Team:slot".
function BotService.GetBots(): { [string]: Bot }
	return bots
end

return BotService
