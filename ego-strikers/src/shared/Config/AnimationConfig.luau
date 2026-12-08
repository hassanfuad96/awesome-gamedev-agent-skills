-- Character action animations.
--
-- Each action has a length and an optional AssetId. With an empty AssetId the client plays a
-- procedural pose (code-driven joint rotations, R15 only) from AnimationController, so the
-- game has kicks, slides and celebrations before any animation is authored. When you upload a
-- real animation, put its id here ("rbxassetid://123") and the procedural pose is skipped.
-- Uploaded animations must be owned by the experience's owner, or they will not play.

local function action(seconds: number, assetId: string?)
	return table.freeze({ Seconds = seconds, AssetId = assetId or "" })
end

local AnimationConfig = {
	Actions = table.freeze({
		Kick = action(0.45),
		PowerKick = action(0.6),
		Pass = action(0.35),
		Tackle = action(0.6),
		Stumble = action(0.7),
		Celebrate = action(2.4),
		Awaken = action(1.1),
		Dive = action(0.7),
		Header = action(0.4),
	}),
	-- Bots are not players, so the server plays their idle and run animations itself. These
	-- are Roblox's standard R15 animations, which play in any experience. Replace them with
	-- your own ids if you like; an empty id means no animation.
	Bots = table.freeze({
		Idle = "rbxassetid://507766388",
		Run = "rbxassetid://507767714",
		RunAnimationSpeed = 16, -- the studs per second the run animation was made for
		MovingSpeed = 1.5, -- slower than this counts as standing
		-- When their team scores, every bot on it celebrates, each starting after a random
		-- delay up to this many seconds (the scorer starts at once). 0 = only the scorer.
		TeamCelebrationSpreadSeconds = 0.6,
	}),
	-- A kick with at least this power (0..1) uses PowerKick.
	PowerKickThreshold = 0.8,
	-- Share of the action spent blending in and out of the running animation.
	BlendFraction = 0.15,
}

return table.freeze(AnimationConfig)
