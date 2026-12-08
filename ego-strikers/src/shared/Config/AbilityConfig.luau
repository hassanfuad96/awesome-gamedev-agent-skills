-- Abilities, ultimates, loadout rules and EGO values. Shared by server and client.
-- The server reads every number here; the client reads them for prediction and display.
-- Numbers are first drafts for playtesting.

local function freezeDeep(t)
	for _, v in t do
		if type(v) == "table" and not table.isfrozen(v) then
			freezeDeep(v)
		end
	end
	return table.freeze(t)
end

local AbilityConfig = {
	-- Which categories each slot accepts, and the PC key / gamepad button for it.
	Slots = {
		{ Slot = 1, Label = "Movement", Categories = { "Movement" }, Key = "Q" },
		{ Slot = 2, Label = "Dribbling", Categories = { "Dribbling" }, Key = "Z" },
		{ Slot = 3, Label = "Shooting", Categories = { "Shooting" }, Key = "X" },
		{ Slot = 4, Label = "Vision / Defence", Categories = { "Vision", "Defence" }, Key = "V" },
	},
	UltimateKey = "G",

	-- Total Power a loadout may spend across slots 1-4. With the six launch abilities every
	-- combination fits; the budget starts to bite as stronger abilities are added.
	MaxBuildPower = 10,

	-- Swapping an ability puts that slot on this cooldown, so swaps cannot reset cooldowns.
	EquipCooldownSeconds = 3,

	DefaultLoadout = {
		Slots = { "QuickTurn", "Elastico", "PowerShot", "FieldVision" },
		Ultimate = "PredatorStrike",
	},

	Abilities = {
		LightningDash = {
			Name = "Lightning Dash",
			Short = "DASH",
			Category = "Movement",
			Description = "Explosive burst in your running direction. Keeps the ball.",
			Color = Color3.fromRGB(90, 200, 255),
			Power = 3,
			CooldownSeconds = 6,
			StaminaCost = 15,
			RequiresBall = false,
			Predicted = true, -- the client moves at once; the server checks cost and cooldown
			Params = { Speed = 72, Seconds = 0.22 },
		},
		QuickTurn = {
			Name = "Quick Turn",
			Short = "TURN",
			Category = "Movement",
			Description = "Snap to face where you aim and burst away. Briefly untackleable.",
			Color = Color3.fromRGB(120, 255, 200),
			Power = 2,
			CooldownSeconds = 4,
			StaminaCost = 8,
			RequiresBall = false,
			Predicted = true,
			Params = { Speed = 40, Seconds = 0.14, ImmunitySeconds = 0.3 },
		},
		Elastico = {
			Name = "Elastico",
			Short = "ELASTICO",
			Category = "Dribbling",
			Description = "Feint and sidestep. Tackles during the move miss and wrong-foot the defender.",
			Color = Color3.fromRGB(255, 220, 90),
			Power = 2,
			CooldownSeconds = 7,
			StaminaCost = 12,
			RequiresBall = true,
			Predicted = true,
			Params = {
				SideSpeed = 42,
				Seconds = 0.2,
				ImmunitySeconds = 0.55,
				WrongFootSeconds = 1.1,
				BeatRadius = 9, -- an opponent this close makes it count as a dribble
			},
		},
		PowerShot = {
			Name = "Power Shot",
			Short = "POWER",
			Category = "Shooting",
			Description = "Instant rocket along your aim. Very fast, almost no spread.",
			Color = Color3.fromRGB(255, 80, 60),
			Power = 3,
			CooldownSeconds = 10,
			StaminaCost = 10,
			RequiresBall = true,
			Predicted = false,
			Params = { Speed = 165, SpreadDeg = 0.4, MinLoft = 5, LoftScale = 55 },
		},
		CurveShot = {
			Name = "Curve Shot",
			Short = "CURVE",
			Category = "Shooting",
			Description = "Starts wide and bends back onto your aim by the time it reaches goal.",
			Color = Color3.fromRGB(200, 110, 255),
			Power = 3,
			CooldownSeconds = 10,
			StaminaCost = 10,
			RequiresBall = true,
			Predicted = false,
			Params = {
				Speed = 118,
				LaunchAngleDeg = 14,
				MinBendDistance = 25,
				MaxBendDistance = 85,
				Loft = 10,
				CurveSeconds = 1.6,
			},
		},
		FieldVision = {
			Name = "Field Vision",
			Short = "VISION",
			Category = "Vision",
			Description = "See every player through walls. Passes get a wider cone, more pace and lead.",
			Color = Color3.fromRGB(140, 255, 120),
			Power = 2,
			CooldownSeconds = 12,
			StaminaCost = 0,
			RequiresBall = false,
			Predicted = false,
			Params = { Seconds = 5, PassConeDegrees = 70, PassSpeedMultiplier = 1.15, ThroughBallLead = 6 },
		},
	},

	-- One ultimate is equipped; it is active for the whole Awakening.
	Ultimates = {
		PredatorStrike = {
			Name = "Predator Strike",
			Description = "Shots fly 30% faster with no spread, and you collect loose balls from further away.",
			Color = Color3.fromRGB(255, 70, 70),
			Params = { ShotSpeedMultiplier = 1.3, SpreadMultiplier = 0, PickupRadiusBonus = 1.5 },
		},
		PhantomRun = {
			Name = "Phantom Run",
			Description = "35% faster, sprinting is free, carrying the ball does not slow you, and you cannot be tackled.",
			Color = Color3.fromRGB(110, 220, 255),
			Params = { SpeedMultiplier = 1.35 },
		},
		IronTerritory = {
			Name = "Iron Territory",
			Description = "Tackles reach 60% further and recover almost instantly. Opposing carriers near you slow down.",
			Color = Color3.fromRGB(255, 190, 60),
			Params = {
				TackleRangeMultiplier = 1.6,
				TackleCooldownSeconds = 0.35,
				AuraRadius = 12,
				AuraSlowMultiplier = 0.8,
			},
		},
	},

	Ego = {
		MeterMax = 100,
		AwakeningSeconds = 8,
		-- Awarded by the server from validated events only, and only while the clock runs.
		Gains = {
			Dribble = 5, -- beat an opponent while carrying, or an Elastico next to one
			Pass = 3, -- a teammate collects your pass
			Interception = 6, -- collect a pass or shot kicked by an opponent
			Tackle = 5, -- clean tackle
			Save = 8, -- goalkeeper catches or parries an opponent's shot
			ShotOnTarget = 5, -- shot reaches the goal mouth (post, bar or net)
			Assist = 12,
			Goal = 20,
		},
		-- Most EGO a player can earn from one event type in any 60 seconds.
		MaxGainPerMinute = {
			Dribble = 20,
			Pass = 15,
			Interception = 30,
			Tackle = 25,
			Save = 40,
			ShotOnTarget = 20,
		},
	},
}

return freezeDeep(AbilityConfig)
