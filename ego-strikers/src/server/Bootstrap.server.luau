-- Server entry point. Loads services, wires them together, then drives one ordered
-- simulation step per Heartbeat so systems never race each other.

local RunService = game:GetService("RunService")

local servicesFolder = script.Parent:WaitForChild("Services")

local services = {
	AntiExploitService = require(servicesFolder.AntiExploitService),
	StadiumService = require(servicesFolder.StadiumService),
	PlayerService = require(servicesFolder.PlayerService),
	BallService = require(servicesFolder.BallService),
	EgoService = require(servicesFolder.EgoService),
	AbilityService = require(servicesFolder.AbilityService),
	ScoringService = require(servicesFolder.ScoringService),
	MatchService = require(servicesFolder.MatchService),
}

-- Init: store references only. Start: create Instances and connect events.
local START_ORDER = {
	"AntiExploitService",
	"StadiumService",
	"PlayerService",
	"BallService",
	"EgoService",
	"AbilityService",
	"ScoringService",
	"MatchService",
}

for _, name in START_ORDER do
	services[name].Init(services)
end
for _, name in START_ORDER do
	services[name].Start()
end

RunService.Heartbeat:Connect(function(dt: number)
	services.MatchService.Step(dt)
	services.AbilityService.Step(dt)
	services.PlayerService.Step(dt)
	services.BallService.Step(dt)
	services.ScoringService.Step(dt)
end)
