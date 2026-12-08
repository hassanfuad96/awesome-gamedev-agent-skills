-- Token bucket keyed by any value (usually a Player). Pure: pass the clock in.

local RateLimiter = {}
RateLimiter.__index = RateLimiter

function RateLimiter.new(capacity: number, refillPerSecond: number)
	return setmetatable({
		capacity = capacity,
		refill = refillPerSecond,
		buckets = {},
	}, RateLimiter)
end

function RateLimiter:consume(key: any, cost: number, now: number): boolean
	local bucket = self.buckets[key]
	if not bucket then
		bucket = { tokens = self.capacity, updatedAt = now }
		self.buckets[key] = bucket
	end
	bucket.tokens = math.min(self.capacity, bucket.tokens + (now - bucket.updatedAt) * self.refill)
	bucket.updatedAt = now
	if bucket.tokens < cost then
		return false
	end
	bucket.tokens -= cost
	return true
end

function RateLimiter:forget(key: any)
	self.buckets[key] = nil
end

return RateLimiter
