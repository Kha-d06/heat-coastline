--!strict
--[[
	Token-bucket rate limiter keyed by player. Used on every client -> server endpoint.
		local limiter = RateLimiter.new(5, 1) -- 5 requests burst, 1/s refill
		if not limiter:Allow(player) then return end
]]

export type RateLimiter = {
	Allow: (self: RateLimiter, key: any) -> boolean,
	Reset: (self: RateLimiter, key: any) -> (),
}

local RateLimiter = {}

function RateLimiter.new(burst: number, refillPerSecond: number): RateLimiter
	local buckets: { [any]: { Tokens: number, At: number } } = {}

	local limiter: RateLimiter = {
		Allow = function(_self: RateLimiter, key: any): boolean
			local now = os.clock()
			local bucket = buckets[key]
			if not bucket then
				bucket = { Tokens = burst, At = now }
				buckets[key] = bucket
			end
			bucket.Tokens = math.min(burst, bucket.Tokens + (now - bucket.At) * refillPerSecond)
			bucket.At = now
			if bucket.Tokens >= 1 then
				bucket.Tokens -= 1
				return true
			end
			return false
		end,
		Reset = function(_self: RateLimiter, key: any)
			buckets[key] = nil
		end,
	}
	return limiter
end

return RateLimiter
