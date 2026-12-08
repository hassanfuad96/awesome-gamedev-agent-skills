-- Development switches. Nothing here should be on in a live game except where noted.

local DebugConfig = {
	-- Run the unit tests in src/server/Tests each time the server starts in Studio.
	-- They never run on live servers, whatever this is set to.
	RunTestsInStudio = true,

	-- In Studio only: put the first player on each team in the goalkeeper slot, so the
	-- goalkeeper rules can be tried alone. Normally the keeper slot is the last to fill.
	StudioPlayAsGoalkeeper = false,
}

return table.freeze(DebugConfig)
