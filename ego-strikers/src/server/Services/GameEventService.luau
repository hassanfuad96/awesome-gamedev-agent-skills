-- One place where validated gameplay events are reported. Events only count while the match
-- clock is running. Each event feeds:
--   * the match ledger (ProgressionService): stats, rating, XP and coins
--   * the EGO meter (EgoService): gains, with per-minute caps
--
-- Events: "Goal", "Assist", "Pass", "Interception", "Tackle", "Dribble", "ShotOnTarget".

local GameEventService = {}

local services

function GameEventService.Init(allServices)
	services = allServices
end

function GameEventService.Start() end

function GameEventService.Report(player: Player, event: string)
	if player.Parent == nil or services.MatchService.GetPhase() ~= "Playing" then
		return
	end
	services.ProgressionService.RecordEvent(player, event)
	services.EgoService.AddGain(player, event)
end

return GameEventService
