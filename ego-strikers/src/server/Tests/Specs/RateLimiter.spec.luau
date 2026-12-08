local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RateLimiter = require(ReplicatedStorage:WaitForChild("Shared").Util.RateLimiter)

return function(t)
	t.test("allows up to capacity, then refuses", function()
		local limiter = RateLimiter.new(3, 1)
		t.truthy(limiter:consume("a", 1, 0))
		t.truthy(limiter:consume("a", 1, 0))
		t.truthy(limiter:consume("a", 1, 0))
		t.falsy(limiter:consume("a", 1, 0))
	end)

	t.test("refills over time, up to capacity", function()
		local limiter = RateLimiter.new(3, 1)
		for _ = 1, 3 do
			limiter:consume("a", 1, 0)
		end
		t.truthy(limiter:consume("a", 1, 2), "2 tokens after 2 seconds")
		t.truthy(limiter:consume("a", 1, 2))
		t.falsy(limiter:consume("a", 1, 2))
		-- A long wait never gives more than capacity.
		t.truthy(limiter:consume("a", 3, 1000))
		t.falsy(limiter:consume("a", 1, 1000))
	end)

	t.test("keys are independent and can be forgotten", function()
		local limiter = RateLimiter.new(1, 0)
		t.truthy(limiter:consume("a", 1, 0))
		t.truthy(limiter:consume("b", 1, 0))
		t.falsy(limiter:consume("a", 1, 0))
		limiter:forget("a")
		t.truthy(limiter:consume("a", 1, 0))
	end)

	t.test("a cost above capacity is never allowed", function()
		local limiter = RateLimiter.new(2, 10)
		t.falsy(limiter:consume("a", 3, 100))
	end)
end
