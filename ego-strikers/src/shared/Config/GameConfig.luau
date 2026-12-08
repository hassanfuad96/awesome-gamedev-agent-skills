-- Match rules, pitch layout and team setup. Shared by server and client.
-- Values here describe the game's structure; feel/tuning numbers live in BalanceConfig.

local function freezeList(list)
	for _, entry in list do
		table.freeze(entry)
	end
	return table.freeze(list)
end

local GameConfig = {
	TeamSize = 5,

	-- Players needed before a match starts. 1 lets a single tester play in Studio;
	-- raise to 2+ (or 10 for full 5v5) for real sessions.
	MinPlayersToStart = 1,

	CountdownSeconds = 5,
	KickoffCountdownSeconds = 3,
	MatchSeconds = 300,
	GoalFreezeSeconds = 3,
	ResultsSeconds = 8,
	-- How long a teammate's touch still counts as the assist.
	AssistWindowSeconds = 12,

	-- Side: which half of the pitch the team defends (-1 = negative X, +1 = positive X).
	Teams = freezeList({
		{ Name = "Blue", Color = BrickColor.new("Electric blue"), Side = -1 },
		{ Name = "Red", Color = BrickColor.new("Really red"), Side = 1 },
	}),

	-- Studs. 1 stud is roughly 0.28 m, so this is a futsal-sized arena.
	Pitch = table.freeze({
		Length = 140, -- along X
		Width = 84, -- along Z
		FloorY = 0,
		WallHeight = 6,
		BarrierHeight = 45, -- invisible walls keep high balls in the arena
		GoalWidth = 24,
		GoalHeight = 9,
		GoalDepth = 7,
		CenterCircleRadius = 12,
	}),

	-- Formation slots, as distance from the halfway line into the team's own half (Depth)
	-- and lateral offset seen from the team's attacking direction (negative = left).
	Formation = freezeList({
		{ Role = "Striker", Depth = 14, Lateral = 0, KickoffDepth = 3.5 },
		{ Role = "Left Wing", Depth = 20, Lateral = -22 },
		{ Role = "Right Wing", Depth = 20, Lateral = 22 },
		{ Role = "Midfielder", Depth = 34, Lateral = 0 },
		{ Role = "Defender", Depth = 54, Lateral = 0 },
	}),
}

return table.freeze(GameConfig)
