-- Server entry point. Loads services, wires them together, then drives one ordered
-- simulation step per Heartbeat so systems never race each other.
--
-- Each step is timed. The average cost per frame is published once a second as the
-- "ServerStepMs" attribute on ReplicatedStorage.MatchState (shown in the client's stats
-- overlay), and a warning names the slowest service if the budget is exceeded for long.
-- Steps also appear by name in the MicroProfiler.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local PerformanceConfig = require(ReplicatedStorage:WaitForChild("Shared").Config.PerformanceConfig)
local MatchState = ReplicatedStorage:WaitForChild("MatchState")

local servicesFolder = script.Parent:WaitForChild("Services")

local services = {
	AntiExploitService = require(servicesFolder.AntiExploitService),
	MovementGuardService = require(servicesFolder.MovementGuardService),
	MatchmakingService = require(servicesFolder.MatchmakingService),
	StadiumService = require(servicesFolder.StadiumService),
	DataService = require(servicesFolder.DataService),
	LeaderboardService = require(servicesFolder.LeaderboardService),
	ProgressionService = require(servicesFolder.ProgressionService),
	GameEventService = require(servicesFolder.GameEventService),
	PlayerService = require(servicesFolder.PlayerService),
	BallService = require(servicesFolder.BallService),
	EgoService = require(servicesFolder.EgoService),
	AbilityService = require(servicesFolder.AbilityService),
	ScoringService = require(servicesFolder.ScoringService),
	MatchService = require(servicesFolder.MatchService),
	KeeperBotService = require(servicesFolder.KeeperBotService),
}

-- Init: store references only. Start: create Instances and connect events.
local START_ORDER = {
	"AntiExploitService",
	"MovementGuardService",
	-- Before MatchService, which asks it for the server's role and each player's team.
	"MatchmakingService",
	"StadiumService",
	"PlayerService",
	"BallService",
	"EgoService",
	"AbilityService",
	"ScoringService",
	"MatchService",
	"KeeperBotService",
	"GameEventService",
	"LeaderboardService",
	-- After AbilityService, so a loaded profile can apply its saved loadout.
	"ProgressionService",
	"DataService",
}

for _, name in START_ORDER do
	services[name].Init(services)
end
for _, name in START_ORDER do
	services[name].Start()
end

local STEP_ORDER = {
	"MatchService",
	"AbilityService",
	"ProgressionService",
	"PlayerService",
	"MovementGuardService",
	-- Before BallService, so a bot's dive counts in the same step's catch check.
	"KeeperBotService",
	"BallService",
	"ScoringService",
}

local BUDGET = PerformanceConfig.Server
local stepSeconds: { [string]: number } = {}
for _, name in STEP_ORDER do
	stepSeconds[name] = 0
end
local frames = 0
local windowSeconds = 0
local secondsOverBudget = 0

local function reportTimings()
	local total, slowestName, slowest = 0, "", 0
	for name, seconds in stepSeconds do
		total += seconds
		if seconds > slowest then
			slowestName, slowest = name, seconds
		end
		stepSeconds[name] = 0
	end
	local averageMs = total / math.max(frames, 1) * 1000
	local shown = math.floor(averageMs * 100 + 0.5) / 100
	if MatchState:GetAttribute("ServerStepMs") ~= shown then
		MatchState:SetAttribute("ServerStepMs", shown)
	end
	if averageMs > BUDGET.StepBudgetMs then
		secondsOverBudget += windowSeconds
		if secondsOverBudget >= BUDGET.WarnAfterSeconds then
			secondsOverBudget = 0
			local slowestMs = slowest / math.max(frames, 1) * 1000
			warn(
				string.format(
					"[Performance] service steps average %.2f ms per frame (budget %.1f); slowest: %s at %.2f ms",
					averageMs,
					BUDGET.StepBudgetMs,
					slowestName,
					slowestMs
				)
			)
		end
	else
		secondsOverBudget = 0
	end
	frames = 0
	windowSeconds = 0
end

RunService.Heartbeat:Connect(function(dt: number)
	for _, name in STEP_ORDER do
		debug.profilebegin(name)
		local startedAt = os.clock()
		services[name].Step(dt)
		stepSeconds[name] += os.clock() - startedAt
		debug.profileend()
	end
	frames += 1
	windowSeconds += dt
	if windowSeconds >= 1 then
		reportTimings()
	end
end)
