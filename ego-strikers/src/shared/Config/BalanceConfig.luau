-- Gameplay feel and balance numbers. Starting values for playtesting, not final.
-- Speeds are studs/second; Roblox gravity is 196.2 studs/s^2.

local BalanceConfig = {
	Movement = table.freeze({
		WalkSpeed = 21,
		SprintSpeed = 30,
		CarrySpeedMultiplier = 0.92, -- slightly slower while dribbling
		RecoverySpeedMultiplier = 0.45, -- after a missed tackle or being tackled
	}),

	Stamina = table.freeze({
		Max = 100,
		SprintDrainPerSecond = 22,
		RegenPerSecond = 14,
		RegenDelaySeconds = 0.8,
		MinToStartSprint = 10,
	}),

	Ball = table.freeze({
		Diameter = 2.2,
		Density = 0.5,
		Friction = 0.4,
		Elasticity = 0.65,
		GroundDragPerSecond = 0.72, -- exponential decay of rolling speed (lower = rolls further)
		AirDragPerSecond = 0.12,
		StopSpeed = 0.8,

		PickupRadius = 3.4,
		FastBallSpeed = 70, -- above this, the ball is harder to control
		FastBallPickupRadius = 2.3,
		PickupMaxHeight = 3.5, -- ball centre above the player's feet
		KickerImmunitySeconds = 0.35, -- kicker cannot re-collect their own kick at once

		DribbleDistance = 2.6,
		DribbleSpeedLead = 0.035, -- ball runs further ahead at speed
		DribbleResponsiveness = 60,
	}),

	Shot = table.freeze({
		MaxChargeSeconds = 1.1,
		QuickShotCharge = 0.2, -- minimum charge for a tap
		ChargeTimeoutSeconds = 3, -- a ChargeStart older than this is ignored

		MinSpeed = 62,
		MaxSpeed = 128,
		MinLoft = 4,
		MaxLoft = 40,

		-- Camera pitch adds or removes loft. Neutral is the default slightly-downward camera.
		NeutralAimPitch = -0.2,
		MinAimPitch = -0.15,
		MaxAimPitch = 0.45,
		AimPitchLoftScale = 60,

		-- Accuracy: charging past the sweet spot gains power but sprays the shot.
		SweetSpotEnd = 0.85,
		BaseSpreadDeg = 1.2,
		OverchargeSpreadDeg = 7,
		OverchargeLoft = 20,
	}),

	-- Headers. A loose ball in the air near a player's head can be headed with the shoot
	-- button (at goal, where the camera aims) or the pass button (to a teammate). Jump
	-- (Space / A / JUMP) to reach higher balls. Bots head and jump too (see Bots).
	Header = table.freeze({
		Enabled = true,
		HeadHeight = 2, -- head centre above the middle of the character
		Reach = 3.8, -- ball centre to head centre
		MinBallHeight = 3.6, -- ball centre above the feet; lower balls are played with the feet
		ShotSpeed = 74,
		JumpSpeedBonus = 1.15, -- a header in the air is harder
		ShotLoft = 2,
		AimLoft = 14, -- looking up or down with the camera lifts or drops the header
		PassSpeedMultiplier = 0.85,
		PassLoft = 8,
		CooldownSeconds = 0.5,
	}),

	Pass = table.freeze({
		MinSpeed = 50,
		MaxSpeed = 100,
		SpeedPerStud = 0.55,
		Loft = 3,
		ConeDegrees = 45, -- teammates inside this cone around the aim can be targeted
		MaxRange = 130,
		NoTargetSpeed = 58,
	}),

	Tackle = table.freeze({
		Range = 7.5, -- includes the lunge distance and some latency allowance
		FacingDot = 0.25,
		CooldownSeconds = 0.9,
		WhiffRecoverySeconds = 0.7,
		VictimStumbleSeconds = 0.5,
		VictimNoPickupSeconds = 0.6,
		PopSpeed = 22,
		PopLoft = 8,
		LungeSpeed = 34,
		LungeSeconds = 0.16,
	}),

	-- Goalkeeper rules. The keeper is whoever holds the "Goalkeeper" formation slot. All of
	-- this applies only inside their own penalty area; outside it they are an outfield player.
	Goalkeeper = table.freeze({
		-- Catching: how far the keeper reaches (flat distance) and how high (ball centre above
		-- their feet; the bar is 9 studs up).
		CatchRadius = 5.5,
		CatchMaxHeight = 10,
		-- Shots faster than this are pushed away (a parry) instead of held.
		CatchMaxSpeed = 95,
		ParrySpeedKeep = 0.4, -- share of the ball's speed left after a parry
		ParryLoft = 14,
		ParryNoCatchSeconds = 0.5, -- the keeper cannot re-catch their own parry at once

		-- Dive: the tackle button, used in the box without the ball.
		DiveSpeed = 46,
		DiveSeconds = 0.3,
		DiveReachBonus = 4.5, -- extra catch radius while diving
		DiveWindowSeconds = 0.55, -- how long the extra reach lasts
		DiveCooldownSeconds = 1.4,
		DiveLookAheadSeconds = 0.25, -- dives towards where the ball will be

		-- Ball in hands.
		HoldSeconds = 6, -- then the ball is dropped (the real six-second rule)
		HoldForward = 1.7, -- where the ball is held, in front of the chest
		HoldHeight = 3.1, -- above the feet
		DropNoPickupSeconds = 1.2, -- after a forced drop the keeper cannot pick it straight up

		-- Distribution from the hands: pass = throw, shoot = punt.
		ThrowSpeedMultiplier = 1.2,
		ThrowRangeMultiplier = 1.6,
		ThrowLoft = 12,
		PuntSpeedMultiplier = 1.2,
		PuntLoft = 26,

		-- A keeper may not handle a pass kicked to them by a teammate.
		BackPassRule = true,
	}),

	-- Bots fill the formation slots that no player holds, so every match is a full 11 v 11.
	-- A bot leaves as soon as a player takes its slot. Outfield bots use the same pickup,
	-- pass, shot and tackle numbers as players; these control how they move and decide.
	Bots = table.freeze({
		Enabled = true,
		FillEmptyTeams = true, -- give a team with no players a full side of bots (solo play)
		OutfieldPerTeam = 10, -- lower this for smaller sides or a lighter server (0 = keepers only)
		InLobby = false, -- no bots on the lobby server's warm-up pitch
		ThinkSeconds = 0.12, -- how often an outfield bot rethinks

		-- Sprinting. Bots move at the players' speeds (Movement) and spend the same stamina
		-- (Stamina): they sprint to chase, press and dribble, and walk when it runs out.
		SprintEnabled = true, -- false: bots only ever walk
		SpeedMultiplier = 1, -- on walking and sprinting speed (lowered on Easy)
		SprintToShapeDistance = 28, -- sprint back into position when further than this from it

		-- Abilities. Bots use the players' abilities with the same cooldowns, stamina costs
		-- and numbers (AbilityConfig). They have no EGO meter and never Awaken.
		AbilitiesEnabled = true,
		AbilityUseChance = 0.55, -- chance to use a ready ability when the moment comes
		AbilityRetrySeconds = 1.5, -- after deciding not to, how long before it considers again
		-- Loadout by formation role (matched by the word in the role's name). Bots can use
		-- LightningDash, QuickTurn, Elastico, PowerShot and CurveShot; goalkeepers have none.
		Loadouts = table.freeze({
			Striker = table.freeze({ "LightningDash", "Elastico", "PowerShot" }),
			Midfielder = table.freeze({ "QuickTurn", "Elastico", "CurveShot" }),
			Back = table.freeze({ "LightningDash", "QuickTurn" }),
		}),
		-- EGO and Awakening. Outfield bots fill an EGO meter from the same events, gains and
		-- per-minute caps as players (AbilityConfig.Ego) and Awaken for the same 8 seconds
		-- with the ultimate for their role. Goalkeepers have no meter.
		EgoEnabled = true,
		Ultimates = table.freeze({
			Striker = "PredatorStrike",
			Midfielder = "PhantomRun",
			Back = "IronTerritory",
		}),
		-- A bot with a full meter waits for a moment that suits its ultimate:
		PredatorRangeFactor = 1.4, -- Predator Strike: has the ball within ShootRange times this
		PhantomPressure = 12, -- Phantom Run: has the ball and an opponent is this close...
		PhantomChaseDistance = 20, -- ...or it is chasing a loose ball at least this far away
		IronRange = 30, -- Iron Territory: the other team has the ball within this distance
		AwakenForceAfterSeconds = 25, -- full for this long: use it the next time it is involved

		DashChaseMin = 14, -- dash to a loose ball that is between these distances away
		DashChaseMax = 45,
		DashFreeSpace = 16, -- with the ball, dash when no opponent is within this
		SkillRadius = 7, -- with the ball, Elastico or Quick Turn when an opponent is this close

		-- Team shape: each bot's formation spot slides with the ball.
		FollowX = 0.55, -- share of the ball's position along the pitch that the shape follows
		FollowZ = 0.25, -- and across it
		AttackPush = 0.1, -- extra push up the pitch when their team has the ball (share of length)
		DefendDrop = 0.05, -- drop back when the other team has it
		EdgeMargin = 5,

		-- Defending.
		Pressers = 2, -- how many bots per team go to the ball; the rest hold their shape
		TackleDistance = 5.5, -- tries a tackle inside this (the tackle range is 7.5)
		TackleCooldownSeconds = 1.6,
		TackleChance = 0.6, -- chance to commit each time it is in range and ready

		-- In the air. Outfield bots head a loose ball that reaches their head, and jump for
		-- one that is coming in too high (Header has the shared reach and speeds).
		HeadersEnabled = true,
		HeaderChance = 0.6, -- chance to win each header it could reach
		HeaderShootRange = 50, -- heads at goal inside this distance, otherwise to a teammate
		HeaderSpread = 0.2, -- sideways error on a headed shot (0 = on line)
		JumpEnabled = true,
		JumpHeight = 7.2,
		JumpLeadSeconds = 0.28, -- jumps when the ball will arrive in this long
		JumpMinBallHeight = 6.8, -- ball centre above the feet; lower balls need no jump
		JumpMaxBallHeight = 13.5,
		JumpCooldownSeconds = 1.2,

		-- On the ball.
		DecisionDelaySeconds = 0.45, -- after receiving, before it will pass or shoot
		ShootRange = 62,
		ShotChargeMin = 0.45,
		ShotChargeMax = 0.9,
		ShotSpread = 0.7, -- 0 = always on line, 1 = as wild as a player's worst
		PressureRadius = 9, -- an opponent this close makes it look for a pass
		MaxCarrySeconds = 3.5, -- then it passes if anyone is free
		PassRange = 120,
		PassMinSpace = 8,
		HumanPassBonus = 12, -- prefers passing to players over other bots
		ClearSpeed = 70, -- under pressure with nobody free
		ClearLoft = 16,
	}),

	-- Bot difficulty. Each level overrides some numbers in Bots (outfield) and GoalkeeperBot
	-- (keeper); anything a level does not mention keeps the value written in those tables,
	-- so Normal is simply "no changes". Level is what a server starts on. It can be changed
	-- while the game runs by setting the BotDifficulty attribute on ReplicatedStorage.
	-- MatchState from the server (see the README), which replaces the bots at once.
	BotDifficulty = table.freeze({
		Level = "Normal",
		Order = table.freeze({ "Easy", "Normal", "Hard", "Legend" }), -- easiest first
		-- Players choose the level in the Settings menu. Everyone on the server gets one
		-- vote; the most-voted level wins (BotDifficulty.tally has the tie rules).
		Choice = table.freeze({
			Enabled = true,
			-- On a private server, the owner's choice wins outright while they are there.
			PrivateServerOwnerDecides = true,
			-- A change waits for the end of the match, because it replaces every bot.
			-- A player who is alone on the server gets it at once.
			ImmediateWhenAlone = true,
		}),
		Levels = table.freeze({
			-- Slow to react, misses tackles and shots, no skill moves to speak of, never Awakens.
			Easy = table.freeze({
				Bots = table.freeze({
					SpeedMultiplier = 0.9,
					ThinkSeconds = 0.25,
					Pressers = 1,
					TackleChance = 0.35,
					HeaderChance = 0.3,
					TackleCooldownSeconds = 2.4,
					DecisionDelaySeconds = 0.8,
					ShootRange = 50,
					ShotChargeMax = 0.75,
					ShotSpread = 1,
					PassMinSpace = 12,
					AbilityUseChance = 0.2,
					EgoEnabled = false,
				}),
				Keeper = table.freeze({
					ReactionSeconds = 0.4,
					SprintSpeed = 23,
					DiveLeadSeconds = 0.3,
					CollectSpeed = 22,
				}),
			}),
			Normal = table.freeze({}),
			-- Quicker decisions, cleaner tackles and shots, uses its abilities most of the time.
			Hard = table.freeze({
				Bots = table.freeze({
					ThinkSeconds = 0.1,
					TackleChance = 0.8,
					HeaderChance = 0.8,
					TackleCooldownSeconds = 1.2,
					DecisionDelaySeconds = 0.3,
					ShootRange = 68,
					ShotChargeMin = 0.6,
					ShotChargeMax = 0.95,
					ShotSpread = 0.4,
					AbilityUseChance = 0.8,
					AbilityRetrySeconds = 1,
					AwakenForceAfterSeconds = 15,
				}),
				Keeper = table.freeze({
					ReactionSeconds = 0.14,
					SprintSpeed = 30,
					DiveLeadSeconds = 0.55,
				}),
			}),
			-- As sharp as the rules allow: three players to the ball, almost no mistakes.
			-- Bots never get more speed, reach or power than a player has.
			Legend = table.freeze({
				Bots = table.freeze({
					ThinkSeconds = 0.08,
					Pressers = 3,
					TackleChance = 0.95,
					HeaderChance = 0.95,
					TackleCooldownSeconds = 0.9,
					DecisionDelaySeconds = 0.2,
					ShootRange = 72,
					ShotChargeMin = 0.7,
					ShotChargeMax = 0.95,
					ShotSpread = 0.15,
					PassMinSpace = 6,
					AbilityUseChance = 1,
					AbilityRetrySeconds = 0.5,
					AwakenForceAfterSeconds = 8,
				}),
				Keeper = table.freeze({
					ReactionSeconds = 0.07,
					SprintSpeed = 30,
					DiveLeadSeconds = 0.6,
					CollectSpeed = 40,
				}),
			}),
		}),
	}),

	-- AI goalkeepers, for a team with no human in goal. They use the Goalkeeper numbers
	-- above for reach, parrying and diving; these control how they move and decide.
	-- To make them easier to beat: raise ReactionSeconds or lower SprintSpeed.
	GoalkeeperBot = table.freeze({
		Enabled = true,
		FillEmptyTeams = true, -- also guard the goal of a team with no players (solo practice)
		WalkSpeed = 19,
		SprintSpeed = 28, -- a little slower than a sprinting player (30)
		ReactionSeconds = 0.22, -- delay before reacting to a shot
		-- Positioning: studs off the goal line, on the line between goal and ball.
		RestOut = 8,
		CloseRange = 70, -- nearer than this, come out by CloseOutFraction of the distance
		CloseOutFraction = 0.25,
		MinOut = 4,
		MaxOut = 16,
		LineMargin = 2,
		ArriveDistance = 0.6,
		-- A ball moving at the goal faster than ThreatSpeed, arriving within ThreatSeconds
		-- and no more than ThreatMargin outside a post, is treated as a shot.
		ThreatSpeed = 18,
		ThreatSeconds = 1.6,
		ThreatMargin = 5,
		DiveLeadSeconds = 0.45, -- dive when the ball is this close and out of reach
		CollectSpeed = 32, -- run out to a loose ball in the box that is slower than this
		-- Distribution.
		HoldMinSeconds = 1.2,
		HoldMaxSeconds = 2.4,
		ThrowRange = 200,
		ThrowMinSpace = 12, -- only throw to a teammate with this much room
		ClearSpeed = 95, -- nobody free: kick it long
		ClearLoft = 34,
		NoCatchAfterReleaseSeconds = 1,
	}),

	Network = table.freeze({
		-- Token bucket per player per remote.
		BucketCapacity = 12,
		RefillPerSecond = 8,
	}),
}

return table.freeze(BalanceConfig)
