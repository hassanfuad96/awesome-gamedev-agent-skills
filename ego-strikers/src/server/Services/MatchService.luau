-- Match flow for one server: teams, formation slots, phases, timer, score and kickoffs.
--
-- Phases (replicated as attributes on ReplicatedStorage.MatchState):
--   Waiting    warm-up; ball is playable, goals are practice only
--   Countdown  players frozen at formation slots before kickoff
--   Playing    clock runs
--   GoalScored celebration; clock paused, ball dead
--   Ended      results; then back to Waiting
--
-- The server's role (MatchmakingService.GetRole) changes when a match starts and what happens
-- after it:
--   Standalone  starts when GameConfig.MinPlayersToStart players are present; loops forever
--   Lobby       never starts: the pitch is a permanent warm-up while players queue
--   Match       starts when the matchmaker's roster has arrived; plays one match, then sends
--               everyone back to the lobby. Teams come from the roster, so a player who
--               disconnects and rejoins gets the same team and their match stats back.
--
-- Driven from Bootstrap's Heartbeat via Step(); no yielding loops.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Teams = game:GetService("Teams")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local GameConfig = require(Shared.Config.GameConfig)
local DebugConfig = require(Shared.Config.DebugConfig)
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
-- Match role: set once the single match on this server has begun.
local matchStarted = false
-- Leaderboard stat for each ledger event, used to restore stats on rejoin.
local EVENT_STATS = { Goal = "Goals", Assist = "Assists", Tackle = "Tackles" }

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

local function isGoalkeeperSlot(index: number): boolean
	local slot = GameConfig.Formation[index]
	return slot ~= nil and slot.Role == "Goalkeeper"
end

local function assignTeam(player: Player)
	-- The matchmaker's team if there is one; otherwise the team with fewer players (ties go
	-- to the first team).
	local chosen: string? = services.MatchmakingService.GetAssignedTeam(player)
	if chosen and (not slots[chosen] or countOn(chosen) >= GameConfig.TeamSize) then
		chosen = nil
	end
	if not chosen then
		for _, team in GameConfig.Teams do
			if countOn(team.Name) < GameConfig.TeamSize then
				if not chosen or countOn(team.Name) < countOn(chosen) then
					chosen = team.Name
				end
			end
		end
	end
	if not chosen then
		player.Neutral = true
		player.Team = nil -- both teams full: spectator
		player:SetAttribute("Goalkeeper", false)
		return
	end
	-- Slots fill in formation order. In Studio the debug switch tries the keeper slot first.
	local order = {}
	for index = 1, GameConfig.TeamSize do
		local isKeeperSlot = isGoalkeeperSlot(index)
		if isKeeperSlot and RunService:IsStudio() and DebugConfig.StudioPlayAsGoalkeeper then
			table.insert(order, 1, index)
		else
			table.insert(order, index)
		end
	end
	for _, index in order do
		if not slots[chosen][index] then
			slots[chosen][index] = player
			player:SetAttribute("Goalkeeper", isGoalkeeperSlot(index))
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
	-- Slots are fractions of the pitch; turn them into studs.
	local pitch = GameConfig.Pitch
	local depth = slot.Depth * pitch.Length / 2
	if index == 1 and teamName == kickoffTeam and slot.KickoffDepth then
		depth = slot.KickoffDepth
	end
	local floorPosition = BallMath.formationPosition(info.Side, depth, slot.Lateral * pitch.Width / 2, pitch.FloorY)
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
	services.BotService.PlaceAll()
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
		local name = if player:GetAttribute("Goalkeeper") then `GK {player.DisplayName}` else player.DisplayName
		label.Text = if type(number) == "number" then `#{number} {name}` else name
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

-- A player who rejoins mid-match gets their scoreboard numbers back from the match ledger.
local function restoreMatchStats(player: Player)
	local events = services.ProgressionService.GetMatchEvents(player)
	if not events then
		return
	end
	for event, statName in EVENT_STATS do
		local count = events[event]
		if count and count > 0 then
			services.PlayerService.AddStat(player, statName, count)
		end
	end
end

local function onPlayerAdded(player: Player)
	local matchmaking = services.MatchmakingService
	-- On a match server, wait for the roster so the player gets the right team.
	matchmaking.WaitForRoster()
	if player.Parent == nil then
		return
	end
	if not matchmaking.IsExpected(player) then
		matchmaking.SendToLobby(player) -- not in this match, or the match is over
		return
	end
	assignTeam(player)
	if phase ~= "Waiting" then
		restoreMatchStats(player)
	end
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
	matchStarted = true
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
	services.BotService.ResetForMatch()
	startCountdown(GameConfig.CountdownSeconds)
end

local function endMatch()
	matchRemaining = 0
	services.BallService.MarkDead()
	services.AbilityService.EndAllAwakenings()
	services.BotService.EndAllAwakenings()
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
	if not scorerName and info.scorerBot then
		scorerName = services.BotService.GetLabel(info.scorerBot) -- shown, never rewarded
	end
	local assistName = if info.assist then info.assist.DisplayName else nil
	local ownGoalName = if info.ownGoalBy then info.ownGoalBy.DisplayName else nil

	if phase ~= "Playing" then
		-- Warm-up goal: show it, count nothing, put the ball back.
		MatchRemote:FireAllClients("Goal", {
			scoringTeam = info.scoringTeam,
			scorer = scorerName,
			scorerUserId = if info.scorer then info.scorer.UserId else nil,
			scorerBot = info.scorerBot,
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
	services.BotService.EndAllAwakenings()

	matchRemaining = math.max(0, phaseEndsAt - now()) -- clock stops during the celebration
	kickoffTeam = info.concedingTeam
	setPhase("GoalScored", GameConfig.GoalFreezeSeconds)
	MatchRemote:FireAllClients("Goal", {
		scoringTeam = info.scoringTeam,
		scorer = scorerName,
		scorerUserId = if info.scorer then info.scorer.UserId else nil,
		scorerBot = info.scorerBot,
		assist = assistName,
		ownGoalBy = ownGoalName,
		practice = false,
	})
end

function MatchService.IsMovementFrozen(): boolean
	return phase == "Countdown"
end

-- True for the player in their team's goalkeeper slot.
function MatchService.IsGoalkeeper(player: Player): boolean
	local _, index = slotOf(player)
	return index ~= nil and isGoalkeeperSlot(index)
end

-- Which end the player's team defends: -1 or 1, or nil for a spectator.
function MatchService.GetTeamSide(player: Player): number?
	local info = if player.Team then teamInfo[player.Team.Name] else nil
	return if info then info.Side else nil
end

-- Where the occupant of a formation slot lines up for the next kickoff.
function MatchService.GetSlotCFrame(teamName: string, index: number): CFrame
	return slotCFrame(teamName, index)
end

-- True if a player holds this formation slot.
function MatchService.IsSlotTaken(teamName: string, index: number): boolean
	return slots[teamName] ~= nil and slots[teamName][index] ~= nil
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

	local role = services.MatchmakingService.GetRole()

	if phase == "Waiting" then
		if role == "Standalone" then
			if players >= GameConfig.MinPlayersToStart then
				startNewMatch()
			end
		elseif role == "Match" and not matchStarted then
			local present = {}
			for _, teamSlots in slots do
				for _, player in teamSlots do
					table.insert(present, player.UserId)
				end
			end
			if services.MatchmakingService.IsReadyToStart(present) then
				startNewMatch()
			end
		end
		-- Lobby: stay in the warm-up. Matches are played on match servers.
	elseif players == 0 then
		-- Everyone left mid-match: go back to waiting. Nobody is rewarded.
		services.ProgressionService.AbandonMatch()
		services.BallService.Reset()
		setPhase("Waiting", 0)
		if role == "Match" then
			services.MatchmakingService.FinishMatch() -- nobody to rejoin for; clear the records
		end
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
			if role == "Match" then
				-- One match per match server: stay on the results and send everyone home.
				services.MatchmakingService.FinishMatch()
			else
				services.BallService.Reset()
				setPhase("Waiting", 0)
			end
		end
	end
end

return MatchService
