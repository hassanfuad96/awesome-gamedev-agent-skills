-- The movement-guard budget: what counts as legal movement and what gets corrected.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local MovementMath = require(ReplicatedStorage:WaitForChild("Shared").Util.MovementMath)

local PITCH = { Length = 140, Width = 84, FloorY = 0, GoalDepth = 7 }

return function(t)
	t.test("flatDistance ignores height", function()
		t.near(MovementMath.flatDistance(Vector3.zero, Vector3.new(3, 10, 4)), 5)
	end)

	t.test("insideBounds", function()
		t.truthy(MovementMath.insideBounds(Vector3.new(0, 3, 0), PITCH, 8, 14))
		t.truthy(MovementMath.insideBounds(Vector3.new(85, 3, 0), PITCH, 8, 14), "edge of goal + margin")
		t.falsy(MovementMath.insideBounds(Vector3.new(86, 3, 0), PITCH, 8, 14), "behind the goal")
		t.falsy(MovementMath.insideBounds(Vector3.new(0, 3, 51), PITCH, 8, 14), "over the side wall")
		t.falsy(MovementMath.insideBounds(Vector3.new(0, 15, 0), PITCH, 8, 14), "flying")
		t.falsy(MovementMath.insideBounds(Vector3.new(0, -9, 0), PITCH, 8, 14), "under the pitch")
	end)

	t.test("normal running is accepted and spends the budget", function()
		-- 20 studs/s for 0.2 s adds 4 to a budget of 5; moving 4 leaves 5.
		local ok, budget, burst = MovementMath.spend(5, 0, 4, 20, 0.2, 5, 0.5)
		t.truthy(ok)
		t.near(budget, 5)
		t.near(burst, 0)
	end)

	t.test("moving further than the budget is rejected and spends nothing", function()
		local ok, budget = MovementMath.spend(5, 0, 12, 20, 0.2, 5, 0.5)
		t.falsy(ok)
		t.near(budget, 9)
	end)

	t.test("a granted burst covers the shortfall", function()
		local ok, budget, burst = MovementMath.spend(5, 10, 12, 20, 0.2, 5, 0.5)
		t.truthy(ok)
		t.near(budget, 0)
		t.near(burst, 7)
	end)

	t.test("the budget cannot be saved up beyond the cap", function()
		-- Cap = slack 5 + 20 * 0.5 = 15, so a teleport of 16 studs fails even after standing still.
		local ok, budget = MovementMath.spend(100, 0, 16, 20, 0.2, 5, 0.5)
		t.falsy(ok)
		t.near(budget, 15)
	end)

	t.test("a frozen player only has the slack", function()
		t.truthy((MovementMath.spend(5, 0, 5, 0, 0.2, 5, 0.5)))
		t.falsy((MovementMath.spend(5, 0, 6, 0, 0.2, 5, 0.5)))
	end)
end
