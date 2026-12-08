-- Matchmaking across servers. One place plays three roles (see MatchmakingService):
--   Lobby       a public server: free practice on the pitch, plus the match queue
--   Match       a reserved server created by the matchmaker: one match, then back to the lobby
--   Standalone  Studio, private (VIP) servers, or Enabled = false: a match starts in this
--               server as soon as GameConfig.MinPlayersToStart players are present
--
-- Times are seconds. The queue lives in MemoryStore, which is shared by every server of the
-- experience and forgets entries when they expire.

local GameConfig = require(script.Parent.GameConfig)

local MatchmakingConfig = {
	Enabled = true,

	-- A full match: both teams complete (22 players at 11 a side).
	FullSize = GameConfig.TeamSize * 2,
	-- If the longest-waiting player has queued for RelaxAfterSeconds, start with fewer.
	MinPlayers = 2,
	RelaxAfterSeconds = 30,
	-- Drop the newest player rather than start 3v2 (they stay at the front of the queue).
	RequireEvenTeams = true,

	-- How often each lobby server talks to the queue.
	TickSeconds = 4,
	-- Only one lobby server forms matches at a time. It holds this lock and renews it each tick.
	LeaderLockSeconds = 15,
	MaxMatchesPerTick = 3,
	-- A queue entry disappears this long after its server stops refreshing it (server crash).
	EntryTtlSeconds = 45,
	EntryRefreshSeconds = 15,
	-- A player is taken out of the queue after waiting this long.
	MaxQueueSeconds = 600,

	-- How long a player's "you have a match" record lasts: the window for rejoining. Must be
	-- longer than a whole match including goal celebrations.
	ActiveMatchTtlSeconds = 900,
	-- A match server waits this long after the first arrival for the rest of the roster.
	ArrivalTimeoutSeconds = 30,
	-- After the results screen, how often to retry sending players back to the lobby.
	ReturnRetrySeconds = 6,

	-- MemoryStore names. Change the suffix to start a fresh queue after a breaking change.
	Stores = table.freeze({
		Queue = "MM_Queue_v1",
		Lock = "MM_Lock_v1",
		Assignments = "MM_Assign_v1",
		Matches = "MM_Match_v1",
	}),
}

return table.freeze(MatchmakingConfig)
