-- AI goalkeepers for teams with no human in goal.
--
-- A team has a human keeper only when its last formation slot is filled, so any team with
-- fewer than a full side gets a bot. The bot leaves as soon as a human takes the slot and
-- comes back if they go.
--
-- A bot is a simple server-owned figure with a Humanoid. Each step it decides where to
-- stand (KeeperBrain) and walks there. It never touches the ball itself: BallService
-- decides when a bot catches or parries, using the same reach and speed limits as a human
-- keeper, and this service asks BallService to throw the ball back out.
--
-- Bots earn nothing and are credited with nothing (no XP, EGO, stats, goals or assists).
-- Tuning: BalanceConfig.GoalkeeperBot.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local GameConfig = require(Shared.Config.GameConfig)
local BalanceConfig = require(Shared.Config.BalanceConfig)
local BallMath = require(Shared.Util.BallMath)
local KeeperBrain = require(Shared.Util.KeeperBrain)

local BOT = BalanceConfig.GoalkeeperBot
local KEEPER = BalanceConfig.Goalkeeper
local PASS = BalanceConfig.Pass
local PITCH = GameConfig.Pitch
local SYNC_SECONDS = 0.5
local HIP_HEIGHT = 2

local KeeperBotService = {}

type Bot = {
	-- Read by BallService (its BotKeeper type).
	model: Model,
	root: BasePart,
	humanoid: Humanoid,
	teamName: string,
	side: number,
	diveUntil: number,
	noCatchUntil: number,
	-- Private.
	diveReadyAt: number,
	boostUntil: number,
	threatSince: number?,
	throwAt: number?,
}

local services
local bots: { [string]: Bot } = {}
local folder: Folder
local sinceSync = SYNC_SECONDS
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

local function buildModel(teamName: string, teamColor: Color3, position: Vector3, lookAt: Vector3): (Model, BasePart, Humanoid)
	local model = Instance.new("Model")
	model.Name = `{teamName}KeeperBot`

	local root = Instance.new("Part")
	root.Name = "HumanoidRootPart"
	root.Size = Vector3.new(2, 2, 1)
	root.Transparency = 1
	root.CanTouch = false
	root.CFrame = CFrame.lookAt(position, Vector3.new(lookAt.X, position.Y, lookAt.Z))
	root.Parent = model
	model.PrimaryPart = root

	local kit = teamColor:Lerp(Color3.fromRGB(255, 220, 60), 0.55) -- keepers wear a different shirt
	local skin = Color3.fromRGB(235, 200, 170)
	local dark = Color3.fromRGB(35, 38, 48)
	local glove = Color3.fromRGB(255, 255, 255)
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
	humanoid.BreakJointsOnDeath = false
	humanoid.WalkSpeed = BOT.WalkSpeed
	humanoid.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None
	humanoid:SetStateEnabled(Enum.HumanoidStateType.Jumping, false)
	humanoid:SetStateEnabled(Enum.HumanoidStateType.FallingDown, false)
	humanoid:SetStateEnabled(Enum.HumanoidStateType.Ragdoll, false)
	humanoid:SetStateEnabled(Enum.HumanoidStateType.Climbing, false)
	humanoid.Parent = model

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
	label.Text = "GK BOT"
	label.Parent = billboard
	billboard.Parent = head

	model:SetAttribute("KeeperBot", true)
	model:SetAttribute("Team", teamName)
	model.Parent = folder
	root:SetNetworkOwner(nil) -- the server moves the bot
	return model, root, humanoid
end

-- Spawning and removing ---------------------------------------------------------------------

local function restPosition(side: number): Vector3
	local home = KeeperBrain.homePosition(Vector3.zero, side, PITCH, BOT)
	return Vector3.new(home.X, PITCH.FloorY + HIP_HEIGHT + 1, home.Z)
end

local function spawnBot(team)
	local model, root, humanoid = buildModel(team.Name, team.Color.Color, restPosition(team.Side), Vector3.zero)
	bots[team.Name] = {
		model = model,
		root = root,
		humanoid = humanoid,
		teamName = team.Name,
		side = team.Side,
		diveUntil = 0,
		noCatchUntil = 0,
		diveReadyAt = 0,
		boostUntil = 0,
		threatSince = nil,
		throwAt = nil,
	}
end

local function removeBot(teamName: string)
	local bot = bots[teamName]
	if bot then
		bots[teamName] = nil
		bot.model:Destroy() -- BallService lets go of the ball when it sees the model is gone
	end
end

-- A team needs a bot when nobody human is in its goalkeeper slot.
local function needsBot(teamName: string): boolean
	if not BOT.Enabled then
		return false
	end
	local members = 0
	for _, player in Players:GetPlayers() do
		if player.Team and player.Team.Name == teamName then
			members += 1
			if player:GetAttribute("Goalkeeper") == true then
				return false
			end
		end
	end
	return members > 0 or BOT.FillEmptyTeams
end

local function sync()
	for _, team in GameConfig.Teams do
		local bot = bots[team.Name]
		if bot then
			local lost = bot.model.Parent == nil
				or bot.humanoid.Health <= 0
				or bot.root.Position.Y < PITCH.FloorY - 20
				or not BallMath.isFiniteVector(bot.root.Position)
			if lost then
				removeBot(team.Name)
				bot = nil
			end
		end
		local wanted = needsBot(team.Name)
		if wanted and not bot then
			spawnBot(team)
		elseif not wanted and bot then
			removeBot(team.Name)
		end
	end
end

-- Decisions ---------------------------------------------------------------------------------

local function throwBall(bot: Bot, ballPosition: Vector3)
	local teammates = {}
	local opponents = {}
	for _, player in Players:GetPlayers() do
		local root = services.PlayerService.GetCharacterParts(player)
		if not root or not player.Team then
			continue
		end
		if player.Team.Name == bot.teamName then
			table.insert(teammates, { position = root.Position, velocity = root.AssemblyLinearVelocity })
		else
			table.insert(opponents, root.Position)
		end
	end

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
	services.BallService.BotThrow(bot, velocity)
end

local function think(bot: Bot)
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
		local loose = ballService.GetCarrier() == nil and not ballService.IsHandHeld() and ballService.IsLive()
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

	if services.MatchService.IsMovementFrozen() then
		bot.humanoid:Move(Vector3.zero)
		return
	end
	if t < bot.boostUntil then
		speed = KEEPER.DiveSpeed
	end
	local offset = BallMath.flat(target - position)
	local distance = offset.Magnitude
	if distance <= BOT.ArriveDistance then
		bot.humanoid:Move(Vector3.zero)
	else
		-- Slow down on arrival so the bot does not shuffle back and forth.
		bot.humanoid.WalkSpeed = math.min(speed, math.max(distance * 8, 4))
		bot.humanoid:Move(offset / distance)
	end
end

-- Public API --------------------------------------------------------------------------------

function KeeperBotService.Init(allServices)
	services = allServices
end

function KeeperBotService.Start()
	folder = Instance.new("Folder")
	folder.Name = "KeeperBots"
	folder.Parent = Workspace
end

function KeeperBotService.Step(dt: number)
	sinceSync += dt
	if sinceSync >= SYNC_SECONDS then
		sinceSync = 0
		sync()
	end
	for _, bot in bots do
		if bot.model.Parent ~= nil then
			think(bot)
		end
	end
end

-- The AI goalkeepers on the pitch, by team name.
function KeeperBotService.GetBots(): { [string]: Bot }
	return bots
end

return KeeperBotService
