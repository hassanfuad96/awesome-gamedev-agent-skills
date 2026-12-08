-- Bots: AI players that fill every formation slot no player holds.
--
-- With the default settings each team always has 11 on the pitch: players first, bots for
-- the rest. A bot leaves within half a second of a player taking its slot and comes back
-- if they go. The bot in the goalkeeper slot is a goalkeeper; the others are outfield.
--
-- A bot is a server-owned R15 character: Roblox's standard blocky rig, cloned from one
-- template and dressed by BotAppearance (kit, shirt number, face and hair; see KitConfig). The server plays its idle and run animations; kicks,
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
-- Outfield bots sprint on the players' stamina rules and use the players' abilities
-- (Lightning Dash, Quick Turn, Elastico, Power Shot, Curve Shot) with the same cooldowns
-- and costs, from a loadout set by formation role.
--
-- Outfield bots also have an EGO meter, filled by the same events, gains and caps as a
-- player's, and Awaken with the ultimate for their role. A bot with a full meter does not
-- fire at once: BotBrain.shouldAwaken waits for a moment the ultimate is good for.
--
-- Difficulty: BalanceConfig.BotDifficulty has levels (Easy, Normal, Hard, Legend) that
-- override the tuning. The level is the BotDifficulty attribute on MatchState. Players
-- vote for a level from the Settings menu (MatchRemote "VoteBotDifficulty").
--
-- Bots earn nothing and are credited with nothing (no XP, stats, goals or assists).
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
local BotAppearance = require(script.Parent.Parent:WaitForChild("Bots"):WaitForChild("BotAppearance"))

local BotDifficulty = require(Shared.Util.BotDifficulty)
local MatchState = ReplicatedStorage:WaitForChild("MatchState")
local MatchRemote = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("MatchRemote")
local CHOICE = BalanceConfig.BotDifficulty.Choice
-- Outfield and keeper tuning for the current difficulty level (see applyDifficulty).
local BOTS, BOT, difficulty =
	BotDifficulty.resolve(BalanceConfig.BotDifficulty, nil, BalanceConfig.Bots, BalanceConfig.GoalkeeperBot)
local KEEPER = BalanceConfig.Goalkeeper
local PASS = BalanceConfig.Pass
local SHOT = BalanceConfig.Shot
local HEADER = BalanceConfig.Header
local MOVEMENT = BalanceConfig.Movement
local STAMINA = BalanceConfig.Stamina
local AbilityConfig = require(Shared.Config.AbilityConfig)
local ABILITIES = AbilityConfig.Abilities
local ULTIMATES = AbilityConfig.Ultimates
local EGO = AbilityConfig.Ego
local EGO_WINDOW_SECONDS = 60
local AbilityRemote = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("AbilityRemote")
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
	immuneUntil: number,
	wrongFootSeconds: number?,
	pickupBonus: number,
	tackleRangeMultiplier: number,
	-- Private.
	label: string,
	ego: number,
	egoRecent: { [string]: { { time: number, amount: number } } },
	egoFullSince: number?,
	ultimate: string?,
	awakenedUntil: number,
	aura: { Instance },
	stamina: number,
	sprinting: boolean,
	lastSprintAt: number,
	burstUntil: number,
	burstSpeed: number,
	burstDirection: Vector3,
	loadout: { [string]: boolean },
	cooldowns: { [string]: number },
	retryAt: { [string]: number },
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
	headerReadyAt: number,
	jumpReadyAt: number,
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
	humanoid.WalkSpeed = MOVEMENT.WalkSpeed
	humanoid.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None
	humanoid.HealthDisplayType = Enum.HumanoidHealthDisplayType.AlwaysOff
	humanoid.UseJumpPower = false
	humanoid.JumpHeight = BalanceConfig.Bots.JumpHeight
	humanoid:SetStateEnabled(Enum.HumanoidStateType.Jumping, BalanceConfig.Bots.JumpEnabled)
	humanoid:SetStateEnabled(Enum.HumanoidStateType.FallingDown, false)
	humanoid:SetStateEnabled(Enum.HumanoidStateType.Ragdoll, false)
	humanoid:SetStateEnabled(Enum.HumanoidStateType.Climbing, false)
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
	labelText: string,
	look: BotAppearance.Look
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
	for _, part in model:GetChildren() do
		if part:IsA("BasePart") then
			part.CanTouch = false
		end
	end
	BotAppearance.apply(model, look)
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
local function buildBlockFigure(
	modelName: string,
	teamName: string,
	teamColor: Color3,
	cframe: CFrame,
	keeper: boolean,
	labelText: string,
	look: BotAppearance.Look
): (Model, BasePart, Humanoid)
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
	BotAppearance.apply(model, look)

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

-- The abilities a bot in this formation role carries (BalanceConfig.Bots.Loadouts).
local function loadoutFor(role: string, keeper: boolean): { [string]: boolean }
	local loadout = {}
	if keeper then
		return loadout
	end
	for word, ids in BOTS.Loadouts do
		if string.find(role, word, 1, true) then
			for _, id in ids do
				loadout[id] = true
			end
		end
	end
	return loadout
end

-- The ultimate a bot in this formation role Awakens with (BalanceConfig.Bots.Ultimates).
local function ultimateFor(role: string, keeper: boolean): string?
	if keeper or not BOTS.EgoEnabled then
		return nil
	end
	for word, id in BOTS.Ultimates do
		if string.find(role, word, 1, true) and ULTIMATES[id] then
			return id
		end
	end
	return nil
end

local function spawnBot(team, index: number)
	local slot = GameConfig.Formation[index]
	local keeper = isKeeperSlot(index)
	local key = `{team.Name}:{index}`
	local slotCFrame = services.MatchService.GetSlotCFrame(team.Name, index)
	local floor = slotCFrame.Rotation + Vector3.new(slotCFrame.Position.X, PITCH.FloorY, slotCFrame.Position.Z)
	local look = BotAppearance.lookFor(team.Name, index, keeper)
	local labelText = if keeper then "GK BOT" else `BOT {look.number}`
	local modelName = `Bot_{team.Name}_{index}`
	local model: Model?, root: BasePart?, humanoid: Humanoid? = nil, nil, nil
	local idleTrack: AnimationTrack?, runTrack: AnimationTrack? = nil, nil
	if template then
		model, root, humanoid, idleTrack, runTrack =
			buildCharacter(template, modelName, team.Name, team.Color.Color, floor, keeper, labelText, look)
	end
	if not model or not root or not humanoid then
		model, root, humanoid = buildBlockFigure(modelName, team.Name, team.Color.Color, floor, keeper, labelText, look)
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
		immuneUntil = 0,
		wrongFootSeconds = nil,
		pickupBonus = 0,
		tackleRangeMultiplier = 1,
		label = labelText,
		ego = 0,
		egoRecent = {},
		egoFullSince = nil,
		ultimate = ultimateFor(slot.Role, keeper),
		awakenedUntil = 0,
		aura = {},
		stamina = STAMINA.Max,
		sprinting = false,
		lastSprintAt = 0,
		burstUntil = 0,
		burstSpeed = 0,
		burstDirection = Vector3.zero,
		loadout = loadoutFor(slot.Role, keeper),
		cooldowns = {},
		retryAt = {},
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
		headerReadyAt = 0,
		jumpReadyAt = 0,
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

-- Switch to another difficulty level. Loadouts and ultimates are chosen when a bot is made,
-- so every bot is replaced; sync() brings them straight back on the new settings.
local function applyDifficulty(name: string)
	BOTS, BOT, difficulty =
		BotDifficulty.resolve(BalanceConfig.BotDifficulty, name, BalanceConfig.Bots, BalanceConfig.GoalkeeperBot)
	local keys = {}
	for key in bots do
		table.insert(keys, key)
	end
	for _, key in keys do
		removeBot(key)
	end
	print(`[BotService] Bot difficulty: {difficulty}`)
end

-- The BotDifficulty attribute on MatchState is the switch: the server sets it to change
-- level, and clients read it. Anything that is not a level name is put back.
local function checkDifficulty()
	local wanted = MatchState:GetAttribute("BotDifficulty")
	if wanted == difficulty then
		return
	end
	if BotDifficulty.isLevel(BalanceConfig.BotDifficulty, wanted) then
		applyDifficulty(wanted)
	else
		MatchState:SetAttribute("BotDifficulty", difficulty)
	end
end

-- Player choice -------------------------------------------------------------------------------

local votes: { [Player]: string } = {}
local lastWinner: string? = nil -- the last vote result acted on

-- The level the players on this server want right now.
local function votedLevel(): string
	if CHOICE.PrivateServerOwnerDecides and game.PrivateServerOwnerId ~= 0 then
		local owner = Players:GetPlayerByUserId(game.PrivateServerOwnerId)
		if owner and votes[owner] then
			return votes[owner]
		end
	end
	local list = {}
	for _, vote in votes do
		table.insert(list, vote)
	end
	return BotDifficulty.tally(BalanceConfig.BotDifficulty, list, difficulty)
end

-- Act on the vote. A new result is applied between matches, or at once for a lone player;
-- until then it is published as BotDifficultyNext so the menu can show it.
local function checkVotes()
	if not CHOICE.Enabled or next(votes) == nil then
		if MatchState:GetAttribute("BotDifficultyNext") ~= "" then
			MatchState:SetAttribute("BotDifficultyNext", "")
		end
		return
	end
	local winner = votedLevel()
	if winner == difficulty then
		lastWinner = winner
		MatchState:SetAttribute("BotDifficultyNext", "")
		return
	end
	if winner == lastWinner and MatchState:GetAttribute("BotDifficultyNext") == "" then
		return -- already acted on; the level was changed again some other way
	end
	local phase = services.MatchService.GetPhase()
	local betweenMatches = phase == "Waiting" or phase == "Ended"
	local alone = CHOICE.ImmediateWhenAlone and #Players:GetPlayers() <= 1
	if betweenMatches or alone then
		lastWinner = winner
		MatchState:SetAttribute("BotDifficultyNext", "")
		MatchState:SetAttribute("BotDifficulty", winner) -- checkDifficulty applies it
	else
		MatchState:SetAttribute("BotDifficultyNext", winner)
	end
end

local function onMatchRemote(player: Player, action: unknown, payload: unknown)
	if not services.AntiExploitService.Allow(player, "MatchRemote") then
		return
	end
	if action ~= "VoteBotDifficulty" then
		services.AntiExploitService.Reject(player, "unknown MatchRemote action")
		return
	end
	if not CHOICE.Enabled then
		return
	end
	if payload == "" then
		votes[player] = nil -- withdraw
		player:SetAttribute("BotDifficultyVote", "")
	elseif BotDifficulty.isLevel(BalanceConfig.BotDifficulty, payload) then
		votes[player] = payload :: string
		player:SetAttribute("BotDifficultyVote", payload)
	else
		services.AntiExploitService.Reject(player, "unknown bot difficulty")
	end
end

local function sync()
	checkVotes()
	checkDifficulty()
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

-- Sprinting and abilities --------------------------------------------------------------------

-- EGO and Awakening ---------------------------------------------------------------------------

local function isAwakenedWith(bot: Bot, ultimateId: string): boolean
	return bot.ultimate == ultimateId and bot.awakenedUntil > now()
end

local function publishEgo(bot: Bot)
	bot.model:SetAttribute("Ego", math.floor(bot.ego + 0.5))
	bot.model:SetAttribute("AwakeningEndsAt", if bot.awakenedUntil > now() then bot.awakenedUntil else 0)
end

-- The same rules as EgoService: the gain table, per-minute caps, only while the clock
-- runs, and nothing during an Awakening.
local function addEgo(bot: Bot, event: string)
	local gain = EGO.Gains[event]
	if not bot.ultimate or not gain or bot.awakenedUntil > now() then
		return
	end
	if services.MatchService.GetPhase() ~= "Playing" then
		return
	end
	local t = now()
	local cap = EGO.MaxGainPerMinute[event]
	if cap then
		local kept = {}
		local total = 0
		for _, record in bot.egoRecent[event] or {} do
			if t - record.time < EGO_WINDOW_SECONDS then
				total += record.amount
				table.insert(kept, record)
			end
		end
		gain = math.min(gain, cap - total)
		if gain <= 0 then
			bot.egoRecent[event] = kept
			return
		end
		table.insert(kept, { time = t, amount = gain })
		bot.egoRecent[event] = kept
	end
	bot.ego = math.min(EGO.MeterMax, bot.ego + gain)
	if bot.ego >= EGO.MeterMax and not bot.egoFullSince then
		bot.egoFullSince = t
	end
	publishEgo(bot)
end

local function endAwakening(bot: Bot)
	if bot.awakenedUntil == 0 then
		return
	end
	bot.awakenedUntil = 0
	bot.pickupBonus = 0
	bot.tackleRangeMultiplier = 1
	if bot.ultimate == "PhantomRun" then
		bot.immuneUntil = 0
	end
	for _, instance in bot.aura do
		instance:Destroy()
	end
	table.clear(bot.aura)
	publishEgo(bot)
end

-- Spend the full meter. The glow is made on the server so every client sees it.
local function awaken(bot: Bot, t: number)
	local id = bot.ultimate
	local ultimate = id and ULTIMATES[id]
	if not id or not ultimate or bot.ego < EGO.MeterMax then
		return
	end
	bot.ego = 0
	bot.egoFullSince = nil
	bot.awakenedUntil = t + EGO.AwakeningSeconds
	if id == "PredatorStrike" then
		bot.pickupBonus = ultimate.Params.PickupRadiusBonus
	elseif id == "PhantomRun" then
		bot.immuneUntil = bot.awakenedUntil -- cannot be tackled
		bot.wrongFootSeconds = nil
	elseif id == "IronTerritory" then
		bot.tackleRangeMultiplier = ultimate.Params.TackleRangeMultiplier
	end

	local highlight = Instance.new("Highlight")
	highlight.Name = "AwakeningGlow"
	highlight.FillColor = ultimate.Color
	highlight.FillTransparency = 0.55
	highlight.OutlineColor = ultimate.Color
	highlight.DepthMode = Enum.HighlightDepthMode.Occluded
	highlight.Parent = bot.model
	local light = Instance.new("PointLight")
	light.Name = "AwakeningLight"
	light.Color = ultimate.Color
	light.Brightness = 3
	light.Range = if id == "IronTerritory" then ultimate.Params.AuraRadius else 12
	light.Parent = bot.root
	table.insert(bot.aura, highlight)
	table.insert(bot.aura, light)

	publishEgo(bot)
	AbilityRemote:FireAllClients("Awakening", 0, id, { botName = bot.model.Name, label = bot.label, team = bot.teamName })
end

-- Is an Awakened opponent's Iron Territory (a bot's or a player's) slowing this spot?
local function inOpposingIronTerritory(teamName: string, position: Vector3): boolean
	return BotService.IsIronTerritoryNear(teamName, position)
		or services.AbilityService.IsIronTerritoryNear(teamName, position)
end

-- The speed to move at. Starts or keeps a sprint if the bot wants one and has the stamina.
local function paceFor(bot: Bot, wantSprint: boolean, carrying: boolean): number
	local phantom = isAwakenedWith(bot, "PhantomRun")
	local canSprint = BOTS.SprintEnabled and (phantom or bot.sprinting or bot.stamina >= STAMINA.MinToStartSprint)
	bot.sprinting = wantSprint and canSprint and (phantom or bot.stamina > 0)
	local speed = (if bot.sprinting then MOVEMENT.SprintSpeed else MOVEMENT.WalkSpeed) * BOTS.SpeedMultiplier
	if phantom then
		return speed * ULTIMATES.PhantomRun.Params.SpeedMultiplier -- and no slowdown with the ball
	end
	if carrying then
		speed *= MOVEMENT.CarrySpeedMultiplier
		if inOpposingIronTerritory(bot.teamName, bot.root.Position) then
			speed *= ULTIMATES.IronTerritory.Params.AuraSlowMultiplier
		end
	end
	return speed
end

-- With a full meter, Awaken if this is a good moment for the bot's ultimate.
local function considerAwakening(bot: Bot, t: number, holding: boolean, state: string, presser: boolean, ballPosition: Vector3)
	if not bot.ultimate or bot.ego < EGO.MeterMax or bot.awakenedUntil > t then
		return
	end
	if services.MatchService.GetPhase() ~= "Playing" then
		return
	end
	local position = bot.root.Position
	local pressure = math.huge
	if holding then
		local _, opponents = everyoneElse(bot)
		for _, opponent in opponents do
			pressure = math.min(pressure, BallMath.flat(opponent - position).Magnitude)
		end
	end
	local goal = Vector3.new(-bot.side * PITCH.Length / 2, 0, 0)
	local situation = {
		holding = holding,
		state = state,
		presser = presser,
		distanceToGoal = BallMath.flat(goal - position).Magnitude,
		distanceToBall = BallMath.flat(ballPosition - position).Magnitude,
		pressure = pressure,
		fullSeconds = t - (bot.egoFullSince or t),
	}
	if BotBrain.shouldAwaken(bot.ultimate, situation, BOTS) then
		awaken(bot, t)
	end
end

-- Every frame: stamina drains while sprinting and comes back after a rest, as for players.
-- Also drives an ability's burst of speed, which is too short to leave to the think tick.
local function updateBody(bot: Bot, dt: number, t: number)
	if bot.awakenedUntil > 0 and t >= bot.awakenedUntil then
		endAwakening(bot)
	end
	local moving = BallMath.flat(bot.root.AssemblyLinearVelocity).Magnitude > 2
	local freeSprint = isAwakenedWith(bot, "PhantomRun") -- sprinting costs nothing
	if bot.sprinting and moving and not freeSprint then
		bot.stamina = math.max(0, bot.stamina - STAMINA.SprintDrainPerSecond * dt)
		bot.lastSprintAt = t
		if bot.stamina <= 0 then
			bot.sprinting = false
		end
	elseif t - bot.lastSprintAt >= STAMINA.RegenDelaySeconds then
		bot.stamina = math.min(STAMINA.Max, bot.stamina + STAMINA.RegenPerSecond * dt)
	end
	if t < bot.burstUntil then
		bot.humanoid.WalkSpeed = bot.burstSpeed
		bot.humanoid:Move(bot.burstDirection)
	elseif bot.burstSpeed > 0 then
		-- The burst just ended: back to normal pace, and rethink at once.
		bot.burstSpeed = 0
		bot.humanoid.WalkSpeed = MOVEMENT.WalkSpeed
		bot.nextThinkAt = t
	end
end

-- Uses an ability if the bot has it, it is off cooldown, there is stamina for it, and the
-- bot "decides" to (AbilityUseChance). Charges the cost and tells clients to show it.
local function tryAbility(bot: Bot, id: string, t: number): boolean
	local ability = ABILITIES[id]
	if not BOTS.AbilitiesEnabled or not ability or not bot.loadout[id] then
		return false
	end
	if services.MatchService.GetPhase() ~= "Playing" then
		return false -- like players: no abilities in the warm-up
	end
	if t < (bot.cooldowns[id] or 0) or t < (bot.retryAt[id] or 0) or bot.stamina < ability.StaminaCost then
		return false
	end
	if rng:NextNumber() >= BOTS.AbilityUseChance then
		bot.retryAt[id] = t + BOTS.AbilityRetrySeconds
		return false
	end
	bot.cooldowns[id] = t + ability.CooldownSeconds
	bot.stamina -= ability.StaminaCost
	bot.lastSprintAt = t
	AbilityRemote:FireAllClients("Fx", id, 0, { botName = bot.model.Name })
	return true
end

local function burst(bot: Bot, direction: Vector3, speed: number, seconds: number, t: number)
	bot.burstDirection = direction
	bot.burstSpeed = speed
	bot.burstUntil = t + seconds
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

local function shoot(bot: Bot, position: Vector3, t: number): boolean
	local ballService = services.BallService
	local halfMouth = PITCH.GoalWidth / 2 - 2.5
	local goalCentre = Vector3.new(-bot.side * PITCH.Length / 2, 0, 0)
	local aimPoint = goalCentre + Vector3.new(0, 0, rng:NextNumber(-halfMouth, halfMouth))
	local aim = BallMath.flatUnit(aimPoint - position) or Vector3.new(-bot.side, 0, 0)

	if tryAbility(bot, "PowerShot", t) then
		local params = ABILITIES.PowerShot.Params
		local velocity = BallMath.powerShotVelocity(aim, SHOT.NeutralAimPitch, SHOT.NeutralAimPitch, rng:NextNumber(-1, 1), params)
		return ballService.BotKick(bot, velocity, "Shot", { style = "PowerShot" })
	end
	if tryAbility(bot, "CurveShot", t) then
		local params = ABILITIES.CurveShot.Params
		local velocity, bendSide, acceleration = BallMath.curveShot(position, aim, goalCentre, params)
		return ballService.BotKick(bot, velocity, "Shot", {
			style = "CurveShot",
			curve = { side = bendSide, acceleration = acceleration, seconds = params.CurveSeconds },
		})
	end
	local charge = rng:NextNumber(BOTS.ShotChargeMin, BOTS.ShotChargeMax)
	local roll = rng:NextNumber(-1, 1) * BOTS.ShotSpread
	if isAwakenedWith(bot, "PredatorStrike") then
		-- Faster and dead straight, as for an Awakened player.
		local predator = ULTIMATES.PredatorStrike.Params
		local velocity = BallMath.shotVelocity(aim, SHOT.NeutralAimPitch, charge, roll * predator.SpreadMultiplier, SHOT)
		local m = predator.ShotSpeedMultiplier
		return ballService.BotKick(bot, Vector3.new(velocity.X * m, velocity.Y, velocity.Z * m), "Shot", { style = "Predator" })
	end
	return ballService.BotKick(bot, BallMath.shotVelocity(aim, SHOT.NeutralAimPitch, charge, roll, SHOT), "Shot")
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

	local inRange = BotBrain.canShoot(position, bot.side, PITCH, BOTS.ShootRange)
	local carried = t - bot.gotBallAt
	if carried >= BOTS.DecisionDelaySeconds then
		if inRange and shoot(bot, position, t) then
			return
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

	-- Skill moves. A defender right on top of the bot: Elastico (sidestep) or Quick Turn.
	-- Open grass ahead and too far out to shoot: Lightning Dash.
	if nearest and pressure <= BOTS.SkillRadius then
		if tryAbility(bot, "Elastico", t) then
			local params = ABILITIES.Elastico.Params
			local right = Vector3.new(-direction.Z, 0, direction.X)
			local away = if BallMath.flat(nearest - position):Dot(right) > 0 then -right else right
			burst(bot, (away + direction * 0.35).Unit, params.SideSpeed, params.Seconds, t)
			bot.immuneUntil = math.max(bot.immuneUntil, t + params.ImmunitySeconds)
			bot.wrongFootSeconds = params.WrongFootSeconds
			return
		elseif tryAbility(bot, "QuickTurn", t) then
			local params = ABILITIES.QuickTurn.Params
			burst(bot, direction, params.Speed, params.Seconds, t)
			bot.immuneUntil = math.max(bot.immuneUntil, t + params.ImmunitySeconds)
			bot.wrongFootSeconds = nil
			return
		end
	elseif pressure >= BOTS.DashFreeSpace and not inRange and tryAbility(bot, "LightningDash", t) then
		local params = ABILITIES.LightningDash.Params
		burst(bot, direction, params.Speed, params.Seconds, t)
		return
	end

	moveTowards(bot, position + direction * 12, paceFor(bot, true, true))
end

-- Headers and jumps, checked every frame because a ball in the air passes a head quickly.
-- With the ball at its head the bot heads it at goal (in range) or to a teammate; with a
-- ball about to arrive too high to reach standing, it jumps.
local function aerial(bot: Bot, t: number)
	if not BOTS.HeadersEnabled or not HEADER.Enabled or t < bot.stunnedUntil or standingStill() then
		return
	end
	local ballService = services.BallService
	if not ballService.IsLive() or ballService.GetPossession() ~= nil then
		return
	end
	local ball = ballService.GetBall()
	local ballPosition = ball.Position
	local rootPosition = bot.root.Position
	local feetY = rootPosition.Y - bot.root.Size.Y / 2 - bot.humanoid.HipHeight
	local height = ballPosition.Y - feetY
	if height < HEADER.MinBallHeight then
		return
	end

	local head = rootPosition + Vector3.new(0, HEADER.HeadHeight, 0)
	if (ballPosition - head).Magnitude <= HEADER.Reach then
		if t < bot.headerReadyAt or t < bot.noCatchUntil then
			return
		end
		bot.headerReadyAt = t + HEADER.CooldownSeconds
		if rng:NextNumber() >= BOTS.HeaderChance then
			return -- mistimed it
		end
		local goal = Vector3.new(-bot.side * PITCH.Length / 2, 0, 0)
		local toGoal = BallMath.flat(goal - rootPosition)
		local airborne = bot.humanoid.FloorMaterial == Enum.Material.Air
		if toGoal.Magnitude <= BOTS.HeaderShootRange then
			local halfMouth = PITCH.GoalWidth / 2 - 2.5
			local aimPoint = goal + Vector3.new(0, 0, rng:NextNumber(-halfMouth, halfMouth))
			local aim = BallMath.flatUnit(aimPoint - ballPosition) or Vector3.new(-bot.side, 0, 0)
			local side = Vector3.new(-aim.Z, 0, aim.X) * rng:NextNumber(-1, 1) * BOTS.HeaderSpread
			local speed = HEADER.ShotSpeed * (if airborne then HEADER.JumpSpeedBonus else 1)
			-- Headed down, as a striker would.
			ballService.BotHeader(bot, (aim + side).Unit * speed + Vector3.new(0, -HEADER.ShotLoft, 0), "Shot")
			return
		end
		local teammates, opponents = everyoneElse(bot)
		local target =
			KeeperBrain.chooseThrowTarget(rootPosition, bot.side, teammates, opponents, BOTS.PassRange, BOTS.PassMinSpace)
		if target then
			local tuning = table.clone(PASS)
			tuning.MinSpeed *= HEADER.PassSpeedMultiplier
			tuning.MaxSpeed *= HEADER.PassSpeedMultiplier
			tuning.Loft = HEADER.PassLoft
			ballService.BotHeader(bot, BallMath.passVelocity(ballPosition, target.position, target.velocity, tuning), "Pass")
		else
			-- Nobody free: head it on up the pitch.
			local direction = Vector3.new(-bot.side, 0, rng:NextNumber(-0.4, 0.4)).Unit
			local speed = PASS.NoTargetSpeed * HEADER.PassSpeedMultiplier
			ballService.BotHeader(bot, direction * speed + Vector3.new(0, HEADER.PassLoft, 0), "Pass")
		end
		return
	end

	-- Jump for a ball that will pass over the head in a moment.
	if not BOTS.JumpEnabled or t < bot.jumpReadyAt or bot.humanoid.FloorMaterial == Enum.Material.Air then
		return
	end
	local lead = BOTS.JumpLeadSeconds
	local velocity = ball.AssemblyLinearVelocity
	local future = ballPosition + velocity * lead - Vector3.new(0, 0.5 * workspace.Gravity * lead * lead, 0)
	local futureHeight = future.Y - feetY
	if futureHeight < BOTS.JumpMinBallHeight or futureHeight > BOTS.JumpMaxBallHeight then
		return
	end
	if BallMath.flat(future - rootPosition).Magnitude > HEADER.Reach then
		return
	end
	bot.jumpReadyAt = t + BOTS.JumpCooldownSeconds
	bot.humanoid.Jump = true
end

local function thinkOutfield(bot: Bot, t: number, pressers: { [Bot]: boolean })
	local ballService = services.BallService
	if t < bot.stunnedUntil or standingStill() then
		bot.sprinting = false
		bot.burstUntil = 0
		bot.humanoid:Move(Vector3.zero)
		return
	end
	if t < bot.burstUntil then
		return -- mid dash or sidestep
	end

	local holding = ballService.IsBotHolding(bot)
	if holding and not bot.hadBall then
		bot.gotBallAt = t
	end
	bot.hadBall = holding

	local ball = ballService.GetBall()
	local ballPosition = ball.Position
	local owner, ownerRoot = ballService.GetPossession()
	local state = if owner == nil then "Loose" elseif owner == bot.teamName then "Attack" else "Defend"
	considerAwakening(bot, t, holding, state, pressers[bot] == true, ballPosition)
	if holding then
		carry(bot, t)
		return
	end
	local shape = BotBrain.shapePosition(bot.home, bot.side, ballPosition, state, PITCH, BOTS)

	-- Nobody chases a ball that is dead, in a keeper's hands, or with their own team.
	local contest = ballService.IsLive() and not ballService.IsHandHeld() and state ~= "Attack"
	if not contest or not pressers[bot] then
		-- Walk in shape; sprint only when badly out of position.
		local far = BallMath.flat(shape - bot.root.Position).Magnitude > BOTS.SprintToShapeDistance
		moveTowards(bot, shape, paceFor(bot, far, false))
		return
	end

	if state == "Loose" then
		-- Run to where the ball will be in a moment, with a dash if it is a long way off.
		local target = ballPosition + BallMath.flat(ball.AssemblyLinearVelocity) * 0.3
		local offset = BallMath.flat(target - bot.root.Position)
		local distance = offset.Magnitude
		if distance >= BOTS.DashChaseMin and distance <= BOTS.DashChaseMax and tryAbility(bot, "LightningDash", t) then
			local params = ABILITIES.LightningDash.Params
			burst(bot, offset / distance, params.Speed, params.Seconds, t)
			return
		end
		moveTowards(bot, target, paceFor(bot, true, false))
		return
	end

	-- Press the carrier, and tackle when close enough.
	local targetPosition = if ownerRoot then ownerRoot.Position else ballPosition
	moveTowards(bot, targetPosition, paceFor(bot, true, false))
	local distance = BallMath.flat(targetPosition - bot.root.Position).Magnitude
	local iron = isAwakenedWith(bot, "IronTerritory")
	local tackleDistance = BOTS.TackleDistance * bot.tackleRangeMultiplier
	if distance <= tackleDistance and t >= bot.tackleReadyAt then
		-- Iron Territory: longer reach and almost no wait between tackles.
		local cooldown = if iron then ULTIMATES.IronTerritory.Params.TackleCooldownSeconds else BOTS.TackleCooldownSeconds
		bot.tackleReadyAt = t + cooldown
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
	MatchState:SetAttribute("BotDifficulty", difficulty)
	MatchState:SetAttribute("BotDifficultyNext", "")
	MatchRemote.OnServerEvent:Connect(onMatchRemote)
	Players.PlayerRemoving:Connect(function(player)
		votes[player] = nil
	end)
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
		if not bot.keeper then
			updateBody(bot, dt, t)
			aerial(bot, t)
		end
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
		if not isAwakenedWith(bot, "PhantomRun") then
			bot.immuneUntil = 0
		end
		bot.burstUntil = 0
		bot.sprinting = false
		bot.stamina = STAMINA.Max
		bot.threatSince = nil
		bot.throwAt = nil
	end
end

-- A validated gameplay event by a bot ("Pass", "Tackle", "Goal", ...): fills its EGO meter.
-- BallService and ScoringService call this with the bot's model name.
function BotService.Report(modelName: string, event: string)
	if not BOTS.EgoEnabled then
		return
	end
	for _, bot in bots do
		if bot.model.Name == modelName then
			addEgo(bot, event)
			return
		end
	end
end

-- A new match: empty meters, full stamina, cooldowns cleared.
function BotService.ResetForMatch()
	for _, bot in bots do
		endAwakening(bot)
		bot.ego = 0
		bot.egoFullSince = nil
		table.clear(bot.egoRecent)
		table.clear(bot.cooldowns)
		table.clear(bot.retryAt)
		bot.stamina = STAMINA.Max
		publishEgo(bot)
	end
end

-- Called with AbilityService.EndAllAwakenings: after a goal and at full time.
function BotService.EndAllAwakenings()
	for _, bot in bots do
		endAwakening(bot)
	end
end

-- True if a bot on another team has Iron Territory active within its aura of `position`.
function BotService.IsIronTerritoryNear(teamName: string, position: Vector3): boolean
	local radius = ULTIMATES.IronTerritory.Params.AuraRadius
	for _, bot in bots do
		if bot.teamName ~= teamName and isAwakenedWith(bot, "IronTerritory") then
			if BallMath.flat(bot.root.Position - position).Magnitude <= radius then
				return true
			end
		end
	end
	return false
end

-- The difficulty level in use ("Easy", "Normal", ...).
function BotService.GetDifficulty(): string
	return difficulty
end

-- Change the difficulty level for this server. Returns false for an unknown level.
function BotService.SetDifficulty(name: string): boolean
	if not BotDifficulty.isLevel(BalanceConfig.BotDifficulty, name) then
		return false
	end
	MatchState:SetAttribute("BotDifficulty", name) -- picked up by the next sync
	return true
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
