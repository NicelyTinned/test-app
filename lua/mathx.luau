--!strict
-- Practical math helpers for gameplay. Angles are degrees unless documented.

local Mathx = {}

function Mathx.clamp(v: number, lo: number, hi: number): number
	return math.max(lo, math.min(hi, v))
end

function Mathx.lerp(a: number, b: number, t: number): number
	return a + (b - a) * t
end

function Mathx.inverse_lerp(a: number, b: number, v: number): number
	if a == b then return 0 end
	return (v - a) / (b - a)
end

function Mathx.remap(v: number, in_a: number, in_b: number, out_a: number, out_b: number): number
	return Mathx.lerp(out_a, out_b, Mathx.inverse_lerp(in_a, in_b, v))
end

function Mathx.sign(v: number): number
	if v > 0 then return 1 end
	if v < 0 then return -1 end
	return 0
end

function Mathx.approach(value: number, target: number, amount: number): number
	if value < target then return math.min(value + amount, target) end
	return math.max(value - amount, target)
end

function Mathx.wrap(v: number, lo: number, hi: number): number
	local span = hi - lo
	assert(span > 0, "wrap: hi must be greater than lo")
	return (v - lo) % span + lo
end

function Mathx.pingpong(v: number, length: number): number
	assert(length > 0, "pingpong: length must be positive")	
	local p = v % (length * 2)
	return if p <= length then p else length * 2 - p
end

function Mathx.distance(x1: number, y1: number, x2: number, y2: number): number
	local dx, dy = x2 - x1, y2 - y1
	return math.sqrt(dx * dx + dy * dy)
end

function Mathx.distance_squared(x1: number, y1: number, x2: number, y2: number): number
	local dx, dy = x2 - x1, y2 - y1
	return dx * dx + dy * dy
end

function Mathx.point_direction(x1: number, y1: number, x2: number, y2: number): number
	return math.deg(math.atan2(y2 - y1, x2 - x1))
end

function Mathx.lengthdir_x(length: number, direction: number): number
	return math.cos(math.rad(direction)) * length
end

function Mathx.lengthdir_y(length: number, direction: number): number
	return math.sin(math.rad(direction)) * length
end

function Mathx.angle_difference(a: number, b: number): number
	return (b - a + 180) % 360 - 180
end

function Mathx.approach_angle(value: number, target: number, amount: number): number
	local d = Mathx.angle_difference(value, target)
	if math.abs(d) <= amount then return target end
	return value + Mathx.sign(d) * amount
end

function Mathx.round(v: number, step: number?): number
	local s = step or 1
	assert(s > 0, "round: step must be positive")	
	return math.floor(v / s + 0.5) * s
end

function Mathx.chance(probability: number): boolean
	return math.random() < Mathx.clamp(probability, 0, 1)
end

function Mathx.random_range(a: number, b: number): number
	return a + math.random() * (b - a)
end

function Mathx.random_int(a: number, b: number): number
	return math.random(math.floor(a), math.floor(b))
end

function Mathx.move_towards(x: number, y: number, tx: number, ty: number, max_distance: number): (number, number)
	local dx, dy = tx - x, ty - y
	local d2 = dx * dx + dy * dy
	if d2 == 0 or d2 <= max_distance * max_distance then return tx, ty end
	local k = max_distance / math.sqrt(d2)
	return x + dx * k, y + dy * k
end

return Mathx
