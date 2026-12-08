-- Anti-exploit thresholds. Characters are simulated by their own client (Roblox's default),
-- so the server cannot stop a cheater moving their character; it can only notice and undo it.
-- MovementGuardService does that with the numbers below.
--
-- These are starting values and have not been tuned against real players. Too strict and
-- players on poor connections get pulled back ("rubber-banding"); too loose and speed cheats
-- slip through. Tune Tolerance and SlackStuds first, using the strike warnings in the log.

local SecurityConfig = {
	Movement = table.freeze({
		Enabled = true,
		-- How often each character is checked.
		SampleSeconds = 0.2,
		-- Allowed speed = the WalkSpeed the server set, times this. Covers network jitter.
		Tolerance = 1.3,
		-- Distance a player may be "ahead" at any moment (lag bursts arrive in clumps).
		SlackStuds = 5,
		-- Movement allowance can be saved up for this long, at most.
		BufferSeconds = 0.6,
		-- The highest WalkSpeed of the last few moments is used, because the server may have
		-- just slowed the player and their client has not heard yet.
		SpeedMemorySeconds = 0.7,
		-- Extra distance for dashes and lunges is the burst's distance times this.
		BurstAllowance = 1.6,
		BurstMemorySeconds = 1.2,
		-- No checks for this long after the server itself moves a character (spawn, kickoff).
		TeleportGraceSeconds = 0.8,
		-- A jump lifts a character about 7 studs, so nobody should be far above the pitch.
		MaxHeightAboveFloor = 14,
		-- How far outside the pitch lines a character may stand (walls stop honest players).
		BoundsMargin = 8,

		-- Each correction is one strike. Strikes fade one at a time.
		StrikeDecaySeconds = 12,
		WarnEveryStrikes = 5,
		-- Kicking is off until the thresholds have been tuned with real players.
		KickEnabled = false,
		KickStrikes = 12,
		KickMessage = "Unusual movement was detected. Please rejoin.",
	}),

	Remotes = table.freeze({
		-- Rejected requests (over the rate limit, or malformed) allowed per minute before the
		-- player is removed. Honest clients produce close to none.
		KickEnabled = true,
		MaxRejectsPerMinute = 300,
		KickMessage = "Too many invalid requests. Please rejoin.",
	}),
}

return table.freeze(SecurityConfig)
