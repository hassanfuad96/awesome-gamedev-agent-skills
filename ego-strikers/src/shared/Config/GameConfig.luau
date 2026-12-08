-- Match rules, pitch layout and team setup. Shared by server and client.
-- Values here describe the game's structure; feel/tuning numbers live in BalanceConfig.

local function freezeList(list)
	for _, entry in list do
		table.freeze(entry)
	end
	return table.freeze(list)
end

-- Pitch sizes in studs. 1 stud is roughly 0.28 m, and a Roblox character is about 1.5 m
-- tall on that scale, so "Full" is a real 105 x 68 m football pitch with a real-size goal.
-- Length is along X, Width along Z. PenaltyDepth / PenaltyWidth are the painted box only
-- (there are no penalty rules yet).
local PITCH_SIZES = {
	-- 400 x 260 studs (112 x 73 m): a touch larger than a real pitch, with a slightly
	-- oversized goal so long shots have a fair chance. The 11-a-side default.
	Match = { Length = 400, Width = 260, GoalWidth = 28, GoalHeight = 10, CenterCircleRadius = 35, PenaltyDepth = 62, PenaltyWidth = 152 },
	-- 1500 x 1500 studs (about 420 x 420 m): an enormous square field, four times the
	-- length of a real pitch. A sprint from goal to goal takes close to a minute.
	Mega = { Length = 1500, Width = 1500, GoalWidth = 40, GoalHeight = 12, CenterCircleRadius = 90, PenaltyDepth = 160, PenaltyWidth = 500 },
	-- 100 x 100 studs (28 x 28 m): a small square arena. Very crowded with 11 a side;
	-- lower TeamSize to 3-5 for room to play.
	Square = { Length = 100, Width = 100, GoalWidth = 24, GoalHeight = 9, CenterCircleRadius = 9, PenaltyDepth = 16, PenaltyWidth = 44 },
	-- 40% longer and wider than a real pitch (about 146 x 94 m), with a bigger goal to
	-- match. Lots of room for long passes, dashes and counter-attacks.
	Grand = { Length = 520, Width = 336, GoalWidth = 30, GoalHeight = 10, CenterCircleRadius = 46, PenaltyDepth = 82, PenaltyWidth = 200 },
	-- 105 x 68 m. Built for 11 a side: with 5 a side there is a lot of open grass.
	Full = { Length = 375, Width = 243, GoalWidth = 26, GoalHeight = 9, CenterCircleRadius = 33, PenaltyDepth = 59, PenaltyWidth = 144 },
	-- 60 x 40 m, a 7-a-side pitch. A good fit for 5 a side with room to run.
	SevenASide = { Length = 214, Width = 143, GoalWidth = 24, GoalHeight = 9, CenterCircleRadius = 21, PenaltyDepth = 36, PenaltyWidth = 90 },
	-- 39 x 23.5 m, the original arena. Fast and crowded.
	Futsal = { Length = 140, Width = 84, GoalWidth = 24, GoalHeight = 9, CenterCircleRadius = 12, PenaltyDepth = 20, PenaltyWidth = 40 },
}

-- Change this one line to change the pitch. Everything else (walls, goals, markings, spawn
-- positions, goal detection, movement bounds) follows from it.
local PITCH_SIZE = "Match"

local size = PITCH_SIZES[PITCH_SIZE]

local GameConfig = {
	-- Players per team. Needs at least this many Formation slots below.
	TeamSize = 11,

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

	PitchSize = PITCH_SIZE,
	Pitch = table.freeze({
		Length = size.Length, -- along X
		Width = size.Width, -- along Z
		FloorY = 0,
		WallHeight = 6,
		BarrierHeight = 45, -- invisible walls keep high balls in the arena
		GoalWidth = size.GoalWidth,
		GoalHeight = size.GoalHeight,
		GoalDepth = 7,
		CenterCircleRadius = size.CenterCircleRadius,
		PenaltyDepth = size.PenaltyDepth,
		PenaltyWidth = size.PenaltyWidth,
	}),

	-- Formation slots as fractions of the pitch, so they fit any pitch size.
	-- Depth: 0 = halfway line, 1 = the team's own goal line.
	-- Lateral: -1 = left touchline, 1 = right, seen from the team's attacking direction.
	-- KickoffDepth is in studs: the striker of the team kicking off stands on the centre spot.
	--
	-- A 4-4-2. Slots are filled in this order as players join, so the order is chosen to keep
	-- a small match sensible: attack, midfield and defence fill up evenly, and the goalkeeper
	-- slot is last (nobody is stuck in goal in a 3 v 3). There are no goalkeeper rules yet;
	-- the keeper is an outfield player who starts on the goal line.
	Formation = freezeList({
		{ Role = "Striker", Depth = 0.2, Lateral = 0, KickoffDepth = 3.5 },
		{ Role = "Centre Midfielder", Depth = 0.45, Lateral = -0.22 },
		{ Role = "Left Midfielder", Depth = 0.45, Lateral = -0.7 },
		{ Role = "Right Midfielder", Depth = 0.45, Lateral = 0.7 },
		{ Role = "Centre Back", Depth = 0.78, Lateral = -0.22 },
		{ Role = "Striker", Depth = 0.24, Lateral = 0.3 },
		{ Role = "Centre Midfielder", Depth = 0.45, Lateral = 0.22 },
		{ Role = "Left Back", Depth = 0.72, Lateral = -0.7 },
		{ Role = "Right Back", Depth = 0.72, Lateral = 0.7 },
		{ Role = "Centre Back", Depth = 0.78, Lateral = 0.22 },
		{ Role = "Goalkeeper", Depth = 0.97, Lateral = 0 },
	}),
}

return table.freeze(GameConfig)
