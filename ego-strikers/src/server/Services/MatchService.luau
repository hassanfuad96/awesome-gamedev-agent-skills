-- Match flow for one server: teams, formation slots, phases, timer, score and kickoffs.
--
-- Phases (replicated as attributes on ReplicatedStorage.MatchState):
--   Waiting    warm-up; ball is playable, goals are practice only
--   Countdown  players frozen at formation slots before kickoff
--   Playing    clock runs
--   GoalScored celebration; clock paused, ball dead
--   Ended      results; then back to Waiting
--
-- Driven from Bootstrap's Heartbeat via Step(); no yielding loops.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Teams = game:GetService("Teams")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local GameConfig = require(Shared.Config.GameConfig)
local BallMath = require(Shared.Util.BallMath)

local MatchRemote = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("MatchRemote")
local MatchState = ReplicatedStorage:WaitForChild("MatchState")

local MatchService = {}

local services
local phase = "Waiting"
local phaseEndsAt = 0
local matchRemaining = GameConfig.MatchSeconds
local kickoffTeam = GameConfig.Teams[1].Name
local scores: { [string]: number } = {}
local teamObjects: { [string]: Team } = {}
local teamInfo: { [string]: any } = {}
-- slots[teamName][slotIndex] = Player
local slots: { [string]: { [number]: Player } } = {}

local function now(): number
	return Workspace:GetServerTimeNow()
end

local function publish()
	MatchState:SetAttribute("Phase", phase)
	MatchState:SetAttribute("PhaseEndsAt", phaseEndsAt)
	MatchState:SetAttribute("MatchRemaining", matchRemaining)
	for name, score in scores do
		MatchState:SetAttribute(`Score{name}`, score)
	end
end

local function setPhase(newPhase: string, duration: number)
	phase = newPhase
	phaseEndsAt = now() + duration
	services.BallService.SetPlayEnabled(newPhase == "Waiting" or newPhase == "Playing")
	publish()
end

-- Teams and slots ---------------------------------------------------------------------------

local function slotOf(player: Player): (string?, number?)
	for teamName, teamSlots in slots do
		for index, occupant in teamSlots do
			if occupant == player then
				return teamName, index
			end
		end
	end
	return nil, nil
end

local function countOn(teamName: string): number
	local n = 0
	for _ in slots[teamName] do
		n += 1
	end
	return n
end

local function assignTeam(player: Player)
	-- Join the team with fewer players; ties go to the first team.
	local chosen: string? = nil
	for _, team in GameConfig.Teams do
		if countOn(team.Name) < GameConfig.TeamSize then
			if not chosen or countOn(team.Name) < countOn(chosen) then
				chosen = team.Name
			end
		end
	end
	if not chosen then
		player.Neutral = true
		player.Team = nil -- both teams full: spectator
		return
	end
	for index = 1, GameConfig.TeamSize do
		if not slots[chosen][index] then
			slots[chosen][index] = player
			break
		end
	end
	player.Neutral = false
	player.Team = teamObjects[chosen]
end

local function activePlayerCount(): number
	local n = 0
	for _, team in GameConfig.Teams do
		n += countOn(team.Name)
	end
	return n
end

local function slotCFrame(teamName: string, index: number): CFrame
	local info = teamInfo[teamName]
	local slot = GameConfig.Formation[index] or GameConfig.Formation[#GameConfig.Formation]
	local depth = slot.Depth
	if index == 1 and teamName == kickoffTeam and slot.KickoffDepth then
		depth = slot.KickoffDepth
	end
	local floorPosition = BallMath.formationPosition(info.Side, depth, slot.Lateral, GameConfig.Pitch.FloorY)
	local position = floorPosition + Vector3.new(0, 3.5, 0) -- standing height for R15 and R6
	local facing = position + Vector3.new(-info.Side, 0, 0) -- towards the opponent goal
	return CFrame.lookAt(position, facing)
end

local function placeCharacter(player: Player)
	local teamName, index = slotOf(player)
	local character = player.Character
	if not teamName or not index or not character then
		return
	end
	local root = character:FindFirstChild("HumanoidRootPart")
	if root then
		character:PivotTo(slotCFrame(teamName, index))
		;(root :: BasePart).AssemblyLinearVelocity = Vector3.zero
		services.MovementGuardService.Reset(player) -- a server teleport is not a violation
	end
end

local function placeEveryone()
	for _, player in Players:GetPlayers() do
		placeCharacter(player)
	end
end

local function addTeamMarker(player: Player, character: Model)
	local head = character:WaitForChild("Head", 5)
	if not head or not player.Team then
		return
	end
	local old = head:FindFirstChild("TeamMarker")
	if old then
		old:Destroy()
	end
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
	label.TextColor3 = player.Team.TeamColor.Color
	label.TextStrokeTransparency = 0.3
	local function refreshLabel()
		local number = player:GetAttribute("ShirtNumber")
		label.Text = if type(number) == "number" then `#{number} {player.DisplayName}` else player.DisplayName
	end
	refreshLabel()
	label.Parent = billboard

	-- The number arrives when the profile loads, and can change in the shop.
	local connection = player:GetAttributeChangedSignal("ShirtNumber"):Connect(refreshLabel)
	billboard.Destroying:Once(function()
		connection:Disconnect()
	end)

	billboard.Parent = head
end

local function onCharacterAdded(player: Player, character: Model)
	-- Defer so the character is fully parented before we move it.
	task.defer(function()
		if player.Character ~= character then
			return
		end
		placeCharacter(player)
		addTeamMarker(player, character)
	end)
end

local function onPlayerAdded(player: Player)
	assignTeam(player)
	player.CharacterAdded:Connect(function(character)
		onCharacterAdded(player, character)
	end)
	if player.Character then
		onCharacterAdded(player, player.Character)
	end
end

local function onPlayerRemoving(player: Player)
	local teamName, index = slotOf(player)
	if teamName and index then
		slots[teamName][index] = nil
	end
end

-- Phase transitions -------------------------------------------------------------------------

local function startCountdown(seconds: number)
	services.BallService.Reset()
	placeEveryone()
	setPhase("Countdown", seconds)
end

local function startNewMatch()
	for name in scores do
		scores[name] = 0
	end
	matchRemaining = GameConfig.MatchSeconds
	kickoffTeam = GameConfig.Teams[1].Name
	services.ProgressionService.BeginMatch()
	for _, player in Players:GetPlayers() do
		services.PlayerService.ResetStats(player)
		services.PlayerService.ResetStamina(player)
		services.EgoService.Reset(player)
		services.AbilityService.ResetForMatch(player)
	end
	startCountdown(GameConfig.CountdownSeconds)
end

local function endMatch()
	matchRemaining = 0
	services.BallService.MarkDead()
	services.AbilityService.EndAllAwakenings()
	setPhase("Ended", GameConfig.ResultsSeconds)
	local results = {}
	for name, score in scores do
		results[name] = score
	end
	MatchRemote:FireAllClients("MatchEnded", results)
	-- Rewards once per player per match; each client gets its own "Rewards" summary.
	services.ProgressionService.FinishMatch(results)
end

-- Called by ScoringService. The ball is already dead, so this runs once per goal.
function MatchService.OnGoal(info)
	local scorerName = if info.scorer then info.scorer.DisplayName else nil
	local assistName = if info.assist then info.assist.DisplayName else nil
	local ownGoalName = if info.ownGoalBy then info.ownGoalBy.DisplayName else nil

	if phase ~= "Playing" then
		-- Warm-up goal: show it, count nothing, put the ball back.
		MatchRemote:FireAllClients("Goal", {
			scoringTeam = info.scoringTeam,
			scorer = scorerName,
			scorerUserId = if info.scorer then info.scorer.UserId else nil,
			assist = assistName,
			ownGoalBy = ownGoalName,
			practice = true,
		})
		task.delay(1.5, function()
			if phase == "Waiting" then
				services.BallService.Reset()
			end
		end)
		return
	end

	scores[info.scoringTeam] += 1
	if info.scorer then
		services.PlayerService.AddStat(info.scorer, "Goals", 1)
	end
	if info.assist then
		services.PlayerService.AddStat(info.assist, "Assists", 1)
	end
	-- EGO before the phase changes: gains only count while Playing.
	if info.scorer then
		services.GameEventService.Report(info.scorer, "Goal")
	end
	if info.assist then
		services.GameEventService.Report(info.assist, "Assist")
	end
	services.AbilityService.EndAllAwakenings()

	matchRemaining = math.max(0, phaseEndsAt - now()) -- clock stops during the celebration
	kickoffTeam = info.concedingTeam
	setPhase("GoalScored", GameConfig.GoalFreezeSeconds)
	MatchRemote:FireAllClients("Goal", {
		scoringTeam = info.scoringTeam,
		scorer = scorerName,
		scorerUserId = if info.scorer then info.scorer.UserId else nil,
		assist = assistName,
		ownGoalBy = ownGoalName,
		practice = false,
	})
end

function MatchService.IsMovementFrozen(): boolean
	return phase == "Countdown"
end

function MatchService.GetPhase(): string
	return phase
end

function MatchService.Init(allServices)
	services = allServices
end

function MatchService.Start()
	for _, team in GameConfig.Teams do
		local teamObject = Instance.new("Team")
		teamObject.Name = team.Name
		teamObject.TeamColor = team.Color
		teamObject.AutoAssignable = false
		teamObject.Parent = Teams
		teamObjects[team.Name] = teamObject
		teamInfo[team.Name] = team
		slots[team.Name] = {}
		scores[team.Name] = 0
	end

	Players.PlayerAdded:Connect(onPlayerAdded)
	for _, player in Players:GetPlayers() do
		task.spawn(onPlayerAdded, player)
	end
	Players.PlayerRemoving:Connect(onPlayerRemoving)

	setPhase("Waiting", 0)
end

function MatchService.Step(_dt: number)
	local t = now()
	local players = activePlayerCount()

	if phase == "Waiting" then
		if players >= GameConfig.MinPlayersToStart then
			startNewMatch()
		end
	elseif players == 0 then
		-- Everyone left mid-match: go back to waiting. Nobody is rewarded.
		services.ProgressionService.AbandonMatch()
		services.BallService.Reset()
		setPhase("Waiting", 0)
	elseif phase == "Countdown" then
		if t >= phaseEndsAt then
			setPhase("Playing", matchRemaining)
		end
	elseif phase == "Playing" then
		if t >= phaseEndsAt then
			endMatch()
		end
	elseif phase == "GoalScored" then
		if t >= phaseEndsAt then
			startCountdown(GameConfig.KickoffCountdownSeconds)
		end
	elseif phase == "Ended" then
		if t >= phaseEndsAt then
			services.BallService.Reset()
			setPhase("Waiting", 0)
		end
	end
end

return MatchService
