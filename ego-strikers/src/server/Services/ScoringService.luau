-- Server-side goal detection. A goal counts when the whole ball has crossed the goal line,
-- between the posts and under the bar, while the ball is live. The ball is marked dead in
-- the same frame, so one goal can never be processed twice.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local GameConfig = require(Shared.Config.GameConfig)

local PITCH = GameConfig.Pitch

local ScoringService = {}

local services

export type GoalInfo = {
	scoringTeam: string,
	concedingTeam: string,
	scorer: Player?,
	assist: Player?,
	ownGoalBy: Player?,
}

local function otherTeam(name: string): string
	for _, team in GameConfig.Teams do
		if team.Name ~= name then
			return team.Name
		end
	end
	return name
end

-- Scorer = last toucher if on the scoring team, otherwise an own goal.
-- Assist = the touch before that, by a different scoring-team player, with no opponent
-- touch in between, inside the assist window.
function ScoringService.ResolveCredit(touches, scoringTeam: string, goalTime: number)
	local last = touches[#touches]
	if not last then
		return nil, nil, nil
	end
	if last.teamName ~= scoringTeam then
		return nil, nil, last.player
	end
	local scorer = last.player
	if not scorer then
		return nil, nil, nil -- a bot scored: the goal counts, nobody is credited
	end
	local assist = nil
	for i = #touches - 1, 1, -1 do
		local touch = touches[i]
		if touch.teamName ~= scoringTeam then
			break
		end
		if goalTime - touch.time > GameConfig.AssistWindowSeconds then
			break
		end
		if touch.player ~= scorer then
			assist = touch.player
			break
		end
	end
	return scorer, assist, nil
end

function ScoringService.Init(allServices)
	services = allServices
end

function ScoringService.Start() end

function ScoringService.Step(_dt: number)
	local ballService = services.BallService
	if not ballService.IsLive() or ballService.IsHandHeld() then
		return -- a keeper standing on the line with the ball in their hands is not a goal
	end

	local position = ballService.GetBall().Position
	local radius = ballService.GetRadius()
	local insidePosts = math.abs(position.Z) < PITCH.GoalWidth / 2
	local underBar = position.Y < PITCH.FloorY + PITCH.GoalHeight
	if not insidePosts or not underBar then
		return
	end

	for _, team in GameConfig.Teams do
		-- Fully past this team's goal line?
		if team.Side * position.X > PITCH.Length / 2 + radius then
			ballService.MarkDead()
			local scoringTeam = otherTeam(team.Name)
			local now = Workspace:GetServerTimeNow()
			local touches = ballService.GetTouchHistory()
			local scorer, assist, ownGoalBy = ScoringService.ResolveCredit(touches, scoringTeam, now)
			-- A bot's goal has no credited scorer, but clients still show who it was.
			local last = touches[#touches]
			local scorerBot = if last and not last.player and last.teamName == scoringTeam then last.botName else nil
			if scorerBot then
				services.BotService.Report(scorerBot, "Goal") -- EGO only; before the phase changes
			end
			services.MatchService.OnGoal({
				scorerBot = scorerBot,
				scoringTeam = scoringTeam,
				concedingTeam = team.Name,
				scorer = scorer,
				assist = assist,
				ownGoalBy = ownGoalBy,
			})
			return
		end
	end
end

return ScoringService
