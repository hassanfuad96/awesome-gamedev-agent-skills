local ReplicatedStorage = game:GetService("ReplicatedStorage")
local BotBrain = require(ReplicatedStorage:WaitForChild("Shared").Util.BotBrain)

local PITCH = { Length = 200, Width = 120, GoalWidth = 24 }
local SHAPE = { FollowX = 0.5, FollowZ = 0.25, AttackPush = 0.1, DefendDrop = 0.05, EdgeMargin = 5 }

return function(t)
	t.test("shapePosition slides with the ball", function()
		-- Side 1 defends x = 100 and attacks towards -x. Home is 40 studs into its own half.
		local home = Vector3.new(40, 0, 20)
		t.nearVector(BotBrain.shapePosition(home, 1, Vector3.zero, "Loose", PITCH, SHAPE), Vector3.new(40, 0, 15))
		t.nearVector(BotBrain.shapePosition(home, 1, Vector3.new(-60, 0, 20), "Loose", PITCH, SHAPE), Vector3.new(10, 0, 20))
	end)

	t.test("shapePosition steps up in attack and drops in defence", function()
		local home = Vector3.new(40, 0, 0)
		t.nearVector(BotBrain.shapePosition(home, 1, Vector3.zero, "Attack", PITCH, SHAPE), Vector3.new(20, 0, 0))
		t.nearVector(BotBrain.shapePosition(home, 1, Vector3.zero, "Defend", PITCH, SHAPE), Vector3.new(50, 0, 0))
		-- Mirrored for the other team.
		t.nearVector(BotBrain.shapePosition(-home, -1, Vector3.zero, "Attack", PITCH, SHAPE), Vector3.new(-20, 0, 0))
	end)

	t.test("shapePosition stays on the pitch", function()
		local point = BotBrain.shapePosition(Vector3.new(90, 0, 55), 1, Vector3.new(90, 0, 300), "Defend", PITCH, SHAPE)
		t.near(point.X, 95)
		t.near(point.Z, 55)
	end)

	t.test("canShoot", function()
		-- Side 1 attacks the goal at x = -100.
		t.truthy(BotBrain.canShoot(Vector3.new(-60, 0, 0), 1, PITCH, 60))
		t.falsy(BotBrain.canShoot(Vector3.new(-20, 0, 0), 1, PITCH, 60), "too far")
		t.falsy(BotBrain.canShoot(Vector3.new(-98, 0, 40), 1, PITCH, 60), "no angle from the corner")
		t.truthy(BotBrain.canShoot(Vector3.new(60, 0, 10), -1, PITCH, 60), "other team, other goal")
	end)

	t.test("dribbleDirection goes at goal and around a defender", function()
		local position = Vector3.new(0, 3, 0)
		t.nearVector(BotBrain.dribbleDirection(position, 1, PITCH, nil), Vector3.new(-1, 0, 0))
		-- A defender far away or behind changes nothing.
		t.nearVector(BotBrain.dribbleDirection(position, 1, PITCH, Vector3.new(-40, 0, 0)), Vector3.new(-1, 0, 0))
		t.nearVector(BotBrain.dribbleDirection(position, 1, PITCH, Vector3.new(6, 0, 0)), Vector3.new(-1, 0, 0))
		-- A defender ahead and slightly to +Z: bend towards -Z.
		local direction = BotBrain.dribbleDirection(position, 1, PITCH, Vector3.new(-6, 0, 1))
		t.truthy(direction.X < 0 and direction.Z < -0.3, "bends away")
		t.near(direction.Magnitude, 1, 1e-4)
	end)

	t.test("shouldAwaken waits for the right moment", function()
		local tuning = {
			ShootRange = 60,
			PredatorRangeFactor = 1.5,
			PhantomPressure = 12,
			PhantomChaseDistance = 20,
			IronRange = 30,
			AwakenForceAfterSeconds = 25,
		}
		local function situation(changes)
			local s = {
				holding = false,
				state = "Loose",
				presser = false,
				distanceToGoal = 150,
				distanceToBall = 60,
				pressure = 50,
				fullSeconds = 0,
			}
			for key, value in changes do
				s[key] = value
			end
			return s
		end
		local should = BotBrain.shouldAwaken

		t.falsy(should("PredatorStrike", situation({}), tuning))
		t.falsy(should("PredatorStrike", situation({ holding = true }), tuning), "too far from goal")
		t.truthy(should("PredatorStrike", situation({ holding = true, distanceToGoal = 85 }), tuning))
		t.falsy(should("PredatorStrike", situation({ distanceToGoal = 20 }), tuning), "no ball")

		t.truthy(should("PhantomRun", situation({ holding = true, pressure = 8 }), tuning))
		t.falsy(should("PhantomRun", situation({ holding = true, pressure = 30 }), tuning))
		t.truthy(should("PhantomRun", situation({ presser = true, distanceToBall = 35 }), tuning))
		t.falsy(should("PhantomRun", situation({ presser = true, distanceToBall = 5 }), tuning))

		t.truthy(should("IronTerritory", situation({ state = "Defend", distanceToBall = 20 }), tuning))
		t.falsy(should("IronTerritory", situation({ state = "Defend", distanceToBall = 80 }), tuning))
		t.falsy(should("IronTerritory", situation({ state = "Attack", distanceToBall = 5 }), tuning))

		-- Waited too long: use it when next involved, whatever the ultimate.
		t.truthy(should("IronTerritory", situation({ fullSeconds = 30, presser = true }), tuning))
		t.falsy(should("IronTerritory", situation({ fullSeconds = 30 }), tuning), "not involved")
		t.falsy(should("Unknown", situation({ holding = true }), tuning))
	end)

	t.test("nearestIndices", function()
		local positions = { Vector3.new(10, 0, 0), Vector3.new(2, 0, 0), Vector3.new(5, 0, 0) }
		local chosen = BotBrain.nearestIndices(Vector3.zero, positions, 2)
		t.truthy(chosen[2] and chosen[3])
		t.falsy(chosen[1])
		t.falsy(next(BotBrain.nearestIndices(Vector3.zero, {}, 2)))
	end)
end
