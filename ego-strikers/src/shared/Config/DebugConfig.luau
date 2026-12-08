-- Development switches. Nothing here should be on in a live game except where noted.

local DebugConfig = {
	-- Run the unit tests in src/server/Tests each time the server starts in Studio.
	-- They never run on live servers, whatever this is set to.
	RunTestsInStudio = true,
}

return table.freeze(DebugConfig)
