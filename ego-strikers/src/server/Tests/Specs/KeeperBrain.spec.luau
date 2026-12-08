local ReplicatedStorage = game:GetService("ReplicatedStorage")
local KeeperBrain = require(ReplicatedStorage:WaitForChild("Shared").Util.KeeperBrain)

local PITCH = { Length = 200, GoalWidth = 24 }
local TUNING = {
	RestOut = 8,
	CloseRange = 60,
	CloseOutFraction = 0.3,
	MinOut = 4,
	MaxOut = 15,
	LineMargin = 2,
	ThreatSpeed = 20,
	ThreatSeconds = 1.5,
	ThreatMargin = 4,
}

return function(t)
	t.test("homePosition: ball far away, straight ahead", function()
		-- Side 1 defends the goal at x = 100. Ball at the centre spot.
		t.nearVector(KeeperBrain.homePosition(Vector3.zero, 1, PITCH, TUNING), Vector3.new(92, 0, 0))
		t.nearVector(KeeperBrain.homePosition(Vector3.zero, -1, PITCH, TUNING), Vector3.new(-92, 0, 0))
	end)

	t.test("homePosition: comes out as the ball gets close", function()
		-- 40 studs out: 40 * 0.3 = 12 off the line.
		t.nearVector(KeeperBrain.homePosition(Vector3.new(60, 3, 0), 1, PITCH, TUNING), Vector3.new(88, 0, 0))
		-- 5 studs out: 1.5 is under MinOut, so 4.
		t.nearVector(KeeperBrain.homePosition(Vector3.new(95, 0, 0), 1, PITCH, TUNING), Vector3.new(96, 0, 0))
	end)

	t.test("homePosition: stays between the posts and in front of the line", function()
		-- Ball in the corner, level with the goal line.
		local point = KeeperBrain.homePosition(Vector3.new(100, 0, 50), 1, PITCH, TUNING)
		t.near(point.X, 98) -- LineMargin
		t.near(point.Z, 11) -- GoalWidth / 2 - 1
	end)

	t.test("shotIntercept: a shot on target", function()
		-- From x = 40 at 60 studs/s towards the keeper at x = 90, drifting +6/s in Z.
		local z, seconds = KeeperBrain.shotIntercept(Vector3.new(40, 2, 0), Vector3.new(60, 0, 6), 90, 1, PITCH, TUNING)
		t.near(seconds, 50 / 60, 1e-4)
		t.near(z, 5, 1e-4)
	end)

	t.test("shotIntercept: not a threat", function()
		local intercept = KeeperBrain.shotIntercept
		t.equal(intercept(Vector3.new(40, 0, 0), Vector3.new(10, 0, 0), 90, 1, PITCH, TUNING), nil) -- too slow
		t.equal(intercept(Vector3.new(40, 0, 0), Vector3.new(-60, 0, 0), 90, 1, PITCH, TUNING), nil) -- going away
		t.equal(intercept(Vector3.new(-80, 0, 0), Vector3.new(60, 0, 0), 90, 1, PITCH, TUNING), nil) -- too far
		t.equal(intercept(Vector3.new(40, 0, 0), Vector3.new(60, 0, 40), 90, 1, PITCH, TUNING), nil) -- wide
	end)

	t.test("shotIntercept: mirrored for the other end, and past the keeper", function()
		local z, seconds = KeeperBrain.shotIntercept(Vector3.new(-40, 0, 0), Vector3.new(-50, 0, -5), -90, -1, PITCH, TUNING)
		t.near(seconds, 1)
		t.near(z, -5)
		-- Ball already behind the keeper (x = 95, keeper at 90): judged at the goal line.
		local _, late = KeeperBrain.shotIntercept(Vector3.new(95, 0, 0), Vector3.new(50, 0, 0), 90, 1, PITCH, TUNING)
		t.near(late, 0.1)
	end)

	t.test("chooseThrowTarget prefers space, skips marked and distant players", function()
		local origin = Vector3.new(90, 0, 0)
		local marked = { position = Vector3.new(60, 0, 0), velocity = Vector3.zero }
		local open = { position = Vector3.new(50, 0, 30), velocity = Vector3.zero }
		local far = { position = Vector3.new(-90, 0, 0), velocity = Vector3.zero }
		local opponents = { Vector3.new(62, 0, 0) }
		t.equal(KeeperBrain.chooseThrowTarget(origin, 1, { marked, open, far }, opponents, 120, 10), open)
		t.equal(KeeperBrain.chooseThrowTarget(origin, 1, { marked, far }, opponents, 120, 10), nil)
		t.equal(KeeperBrain.chooseThrowTarget(origin, 1, {}, opponents, 120, 10), nil)
	end)
end
