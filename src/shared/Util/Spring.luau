--!strict
-- Critically-damped-ish scalar spring for camera/UI juice.

export type Spring = {
	Position: number,
	Velocity: number,
	Target: number,
	Speed: number,
	Damping: number,
	Step: (self: Spring, dt: number) -> number,
	Impulse: (self: Spring, velocity: number) -> (),
}

local Spring = {}

function Spring.new(initial: number, speed: number?, damping: number?): Spring
	local spring: Spring
	spring = {
		Position = initial,
		Velocity = 0,
		Target = initial,
		Speed = speed or 12,
		Damping = damping or 1,
		Step = function(self: Spring, dt: number): number
			local step = math.min(dt, 1 / 30)
			local k = self.Speed * self.Speed
			local c = 2 * self.Damping * self.Speed
			local acceleration = k * (self.Target - self.Position) - c * self.Velocity
			self.Velocity += acceleration * step
			self.Position += self.Velocity * step
			return self.Position
		end,
		Impulse = function(self: Spring, velocity: number)
			self.Velocity += velocity
		end,
	}
	return spring
end

return Spring
