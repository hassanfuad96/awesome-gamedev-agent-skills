-- Ball maths: dribble point, shots, passes, curve and formation. Own tuning tables throughout.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local BallMath = require(ReplicatedStorage:WaitForChild("Shared").Util.BallMath)

local FORWARD = Vector3.new(0, 0, -1)
local SHOT = {
	MinSpeed = 40,
	MaxSpeed = 100,
	MinLoft = 2,
	MaxLoft = 10,
	NeutralAimPitch = 0,
	MinAimPitch = -0.5,
	MaxAimPitch = 0.5,
	AimPitchLoftScale = 20,
	SweetSpotEnd = 0.8,
	BaseSpreadDeg = 0,
	OverchargeSpreadDeg = 10,
	OverchargeLoft = 6,
}
local PASS = { MinSpeed = 50, MaxSpeed = 82, SpeedPerStud = 0.55, Loft = 3, ConeDegrees = 45, MaxRange = 90, NoTargetSpeed = 58 }

local function candidate(name: string, position: Vector3)
	return { position = position, velocity = Vector3.zero, player = name }
end

return function(t)
	t.test("number and vector helpers", function()
		t.near(BallMath.lerp(0, 10, 0.5), 5)
		t.falsy(BallMath.isFiniteNumber(0 / 0))
		t.falsy(BallMath.isFiniteNumber(math.huge))
		t.truthy(BallMath.isFiniteNumber(1.5))
		t.falsy(BallMath.isFiniteVector(Vector3.new(0, 0 / 0, 0)))
		t.equal(BallMath.flatUnit(Vector3.new(0, 5, 0)), nil)
		t.nearVector(BallMath.flatUnit(Vector3.new(3, 9, 4)) :: Vector3, Vector3.new(0.6, 0, 0.8))
	end)

	t.test("groundY and dribblePoint", function()
		local root = CFrame.new(0, 5, 0) -- faces -Z
		local size = Vector3.new(2, 2, 1)
		local tuning = { DribbleDistance = 3, DribbleSpeedLead = 0.1 }
		t.near(BallMath.groundY(root, size, 2), 2)
		t.nearVector(BallMath.dribblePoint(root, size, 2, Vector3.zero, 1, tuning), Vector3.new(0, 3, -3))
		-- Running at 10 studs/s pushes the ball 1 stud further ahead.
		t.nearVector(BallMath.dribblePoint(root, size, 2, Vector3.new(10, 0, 0), 1, tuning), Vector3.new(0, 3, -4))
	end)

	t.test("rollingAngularVelocity", function()
		t.nearVector(BallMath.rollingAngularVelocity(Vector3.new(10, 0, 0), 2), Vector3.new(0, 0, -5))
	end)

	t.test("shotVelocity: half charge, no spread", function()
		t.nearVector(BallMath.shotVelocity(FORWARD, 0, 0.5, 0, SHOT), Vector3.new(0, 4, -70))
	end)

	t.test("shotVelocity: overcharge adds spread and height", function()
		local velocity = BallMath.shotVelocity(FORWARD, 0, 1, 1, SHOT)
		local flat = BallMath.flat(velocity)
		t.near(flat.Magnitude, 100, 1e-3)
		t.near(flat.Unit:Dot(FORWARD), math.cos(math.rad(10)), 1e-4, "10 degrees off the aim")
		t.near(velocity.Y, 16, 1e-3)
		-- Inside the sweet spot the same roll changes nothing.
		t.nearVector(BallMath.shotVelocity(FORWARD, 0, 0.5, 1, SHOT), Vector3.new(0, 4, -70))
	end)

	t.test("shotVelocity: camera pitch changes height and never goes below the floor", function()
		t.near(BallMath.shotVelocity(FORWARD, 0.3, 0.5, 0, SHOT).Y, 10, 1e-3)
		t.near(BallMath.shotVelocity(FORWARD, -1, 0.5, 0, SHOT).Y, 0, 1e-3)
	end)

	t.test("choosePassTarget picks the teammate in the cone", function()
		local ahead = candidate("ahead", Vector3.new(0, 0, -20))
		local wide = candidate("wide", Vector3.new(30, 0, -5))
		local far = candidate("far", Vector3.new(0, 0, -100))
		local slightlyOff = candidate("slightlyOff", Vector3.new(5, 0, -20))
		local best = BallMath.choosePassTarget(Vector3.zero, FORWARD, { wide, far, slightlyOff, ahead }, PASS)
		t.equal(best and best.player, "ahead")
		t.equal(BallMath.choosePassTarget(Vector3.zero, FORWARD, { wide, far }, PASS), nil)
	end)

	t.test("passVelocity to a standing teammate", function()
		local velocity = BallMath.passVelocity(Vector3.zero, Vector3.new(0, 0, -40), Vector3.zero, PASS)
		t.nearVector(velocity, Vector3.new(0, 3, -72)) -- 50 + 40 * 0.55
	end)

	t.test("passVelocity leads a running teammate", function()
		local velocity = BallMath.passVelocity(Vector3.zero, Vector3.new(0, 0, -40), Vector3.new(10, 0, 0), PASS)
		t.truthy(velocity.X > 0, "aimed ahead of the runner")
	end)

	t.test("curveShot and curveAcceleration", function()
		local tuning = { Speed = 100, LaunchAngleDeg = 10, MinBendDistance = 25, MaxBendDistance = 85, Loft = 5 }
		local velocity, side, acceleration = BallMath.curveShot(Vector3.zero, Vector3.xAxis, Vector3.new(50, 0, 0), tuning)
		t.near(BallMath.flat(velocity).Magnitude, 100, 1e-3)
		t.near(velocity.Y, 5)
		t.equal(side, 1)
		t.near(acceleration, 2 * 100 * 100 * math.tan(math.rad(10)) / 50, 1e-3)

		t.nearVector(BallMath.curveAcceleration(Vector3.new(0, 5, -10), 1, 4), Vector3.new(-4, 0, 0))
		t.nearVector(BallMath.curveAcceleration(Vector3.new(0, 5, 0), 1, 4), Vector3.zero)
	end)

	t.test("handHoldPoint is at chest height in front of the keeper", function()
		local root = CFrame.new(0, 5, 0) -- looks down -Z
		local point = BallMath.handHoldPoint(root, Vector3.new(2, 2, 1), 2, { HoldForward = 1.5, HoldHeight = 3 })
		t.nearVector(point, Vector3.new(0, 5, -1.5)) -- ground at y = 2, plus 3
	end)

	t.test("insidePenaltyArea", function()
		local pitch = { Length = 200, PenaltyDepth = 30, PenaltyWidth = 80 }
		-- The side 1 goal line is at x = 100, the side -1 goal line at x = -100.
		t.truthy(BallMath.insidePenaltyArea(Vector3.new(85, 0, 10), 1, pitch))
		t.truthy(BallMath.insidePenaltyArea(Vector3.new(70, 0, -40), 1, pitch), "the lines count as inside")
		t.falsy(BallMath.insidePenaltyArea(Vector3.new(69, 0, 0), 1, pitch), "too far up the pitch")
		t.falsy(BallMath.insidePenaltyArea(Vector3.new(85, 0, 41), 1, pitch), "too wide")
		t.falsy(BallMath.insidePenaltyArea(Vector3.new(85, 0, 0), -1, pitch), "that is the other team's box")
		t.truthy(BallMath.insidePenaltyArea(Vector3.new(-85, 0, 0), -1, pitch))
	end)

	t.test("formationPosition mirrors the two teams", function()
		t.nearVector(BallMath.formationPosition(-1, 14, -22, 0), Vector3.new(-14, 0, -22))
		t.nearVector(BallMath.formationPosition(1, 14, -22, 0), Vector3.new(14, 0, 22))
	end)
end
