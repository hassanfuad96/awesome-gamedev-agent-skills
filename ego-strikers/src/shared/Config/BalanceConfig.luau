-- Gameplay feel and balance numbers. Starting values for playtesting, not final.
-- Speeds are studs/second; Roblox gravity is 196.2 studs/s^2.

local BalanceConfig = {
	Movement = table.freeze({
		WalkSpeed = 18,
		SprintSpeed = 26,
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
		Density = 0.35,
		Friction = 0.35,
		Elasticity = 0.55,
		GroundDragPerSecond = 0.9, -- exponential decay of rolling speed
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

	Pass = table.freeze({
		MinSpeed = 50,
		MaxSpeed = 82,
		SpeedPerStud = 0.55,
		Loft = 3,
		ConeDegrees = 45, -- teammates inside this cone around the aim can be targeted
		MaxRange = 90,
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

	Network = table.freeze({
		-- Token bucket per player per remote.
		BucketCapacity = 12,
		RefillPerSecond = 8,
	}),
}

return table.freeze(BalanceConfig)
