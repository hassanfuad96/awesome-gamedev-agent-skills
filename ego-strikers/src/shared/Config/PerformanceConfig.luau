-- Performance budgets and the adaptive-effects thresholds.

local PerformanceConfig = {
	Server = table.freeze({
		-- Average time all service steps may take per frame (a 60 Hz frame is 16.7 ms).
		StepBudgetMs = 4,
		-- Warn in the log after the average has been over budget for this many seconds.
		WarnAfterSeconds = 5,
	}),

	Client = table.freeze({
		-- Below LowFps for LowSeconds, effects are reduced automatically (as if the player had
		-- turned on "Reduced effects"). They come back after HighFps for HighSeconds.
		LowFps = 28,
		LowSeconds = 4,
		HighFps = 45,
		HighSeconds = 8,
		-- Most particle bursts alive at once; more are skipped.
		MaxActiveBursts = 40,
		-- Sprint dust is skipped for players further than this from the camera.
		SprintDustMaxDistance = 110,
	}),
}

return table.freeze(PerformanceConfig)
