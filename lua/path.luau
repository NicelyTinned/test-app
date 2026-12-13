--!strict
-- Polyline path with normalized sampling and a simple distance-based follower.

local Path = {}
Path.__index = Path

export type Point = { x: number, y: number }
export type Path = typeof(setmetatable({} :: { points: { Point }, segments: { number }, total: number, closed: boolean }, Path))

function Path.new(points: { Point }, closed: boolean?): Path
	assert(#points >= 2, "path requires at least two points")
	local copy = table.create(#points)
	for i, p in points do copy[i] = { x = p.x, y = p.y } end
	local segments, total = {}, 0
	for i = 1, #copy - 1 do
		local a, b = copy[i], copy[i + 1]
		local dx, dy = b.x - a.x, b.y - a.y
		local length = math.sqrt(dx * dx + dy * dy)
		segments[i] = length
		total += length
	end
	if closed then
		local a, b = copy[#copy], copy[1]
		local dx, dy = b.x - a.x, b.y - a.y
		local length = math.sqrt(dx * dx + dy * dy)
		segments[#copy] = length
		total += length
	end
	return setmetatable({ points = copy, segments = segments, total = total, closed = closed == true }, Path)
end

function Path.sample(self: Path, t: number): (number, number, number)
	if self.total <= 0 then return self.points[1].x, self.points[1].y, 0 end
	local distance = math.max(0, math.min(1, t)) * self.total
	for i, length in self.segments do
		if distance <= length or i == #self.segments then
			local a = self.points[i]
			local b = self.points[if i == #self.points then 1 else i + 1]
			local k = if length > 0 then math.min(1, distance / length) else 0
			local dx, dy = b.x - a.x, b.y - a.y
			return a.x + dx * k, a.y + dy * k, math.deg(math.atan2(dy, dx))
		end
		distance -= length
	end
	local last = self.points[#self.points]
	return last.x, last.y, 0
end

function Path.follower(self: Path, speed: number, loop: boolean?): any
	assert(speed >= 0, "path follower speed must be non-negative")
	return { path = self, distance = 0, speed = speed, loop = loop == true, x = self.points[1].x, y = self.points[1].y, direction = 0, done = false }
end

function Path.update_follower(follower: any, dt: number)
	local path: Path = follower.path
	if follower.done then return end
	follower.distance += follower.speed * dt
	if follower.loop and path.total > 0 then
		follower.distance %= path.total
	elseif follower.distance >= path.total then
		follower.distance = path.total
		follower.done = true
	end
	local t = if path.total > 0 then follower.distance / path.total else 0
	follower.x, follower.y, follower.direction = path:sample(t)
end

return Path
