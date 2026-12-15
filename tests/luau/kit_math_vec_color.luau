local Kit = require("@engine")
local M, V, C = Kit.Mathx, Kit.Vec2, Kit.Color
local function near(a: number, b: number, eps: number?): boolean
	return math.abs(a - b) <= (eps or 1e-6)
end
return {
	update = function()
		-- Mathx
		assert(M.clamp(5, 0, 3) == 3 and M.clamp(-1, 0, 3) == 0 and M.clamp(2, 0, 3) == 2)
		assert(M.lerp(10, 20, 0.5) == 15 and M.inverse_lerp(10, 20, 15) == 0.5 and M.inverse_lerp(5, 5, 9) == 0)
		assert(M.remap(5, 0, 10, 100, 200) == 150)
		assert(M.sign(-3) == -1 and M.sign(0) == 0 and M.sign(9) == 1)
		assert(M.approach(0, 10, 3) == 3 and M.approach(9, 10, 3) == 10 and M.approach(10, 0, 3) == 7)
		assert(M.wrap(370, 0, 360) == 10 and M.wrap(-10, 0, 360) == 350)
		assert(not pcall(M.wrap, 1, 5, 5))
		assert(M.pingpong(3, 2) == 1 and M.pingpong(1, 2) == 1 and M.pingpong(4, 2) == 0)
		assert(near(M.distance(0, 0, 3, 4), 5) and M.distance_squared(0, 0, 3, 4) == 25)
		assert(near(M.point_direction(0, 0, 0, 1), 90) and near(M.point_direction(0, 0, -1, 0), 180))
		assert(near(M.lengthdir_x(10, 0), 10) and near(M.lengthdir_y(10, 90), 10))
		assert(M.angle_difference(350, 10) == 20 and M.angle_difference(10, 350) == -20)
		assert(M.approach_angle(350, 10, 5) == 355 and M.approach_angle(350, 10, 30) == 10)
		assert(M.round(7, 5) == 5 and M.round(8, 5) == 10 and M.round(2.4) == 2 and not pcall(M.round, 1, 0))
		assert(M.chance(1) and not M.chance(0) and M.chance(5) and not M.chance(-1))
		for _ = 1, 50 do
			local r = M.random_range(2, 3); assert(r >= 2 and r <= 3)
			local i = M.random_int(1, 3); assert(i >= 1 and i <= 3 and i % 1 == 0)
		end
		local x, y = M.move_towards(0, 0, 10, 0, 4); assert(x == 4 and y == 0)
		x, y = M.move_towards(0, 0, 3, 0, 4); assert(x == 3, "never overshoots")
		x, y = M.move_towards(5, 5, 5, 5, 1); assert(x == 5 and y == 5)

		-- Vec2
		local a, b = V.new(3, 4), V.new(1, 2)
		assert((a + b) == V.new(4, 6) and (a - b) == V.new(2, 2) and -a == V.new(-3, -4))
		assert(a * 2 == V.new(6, 8) and 2 * a == V.new(6, 8) and a / 2 == V.new(1.5, 2))
		assert(not pcall(function() return a * b end), "vector * vector is not defined")
		assert(a:length() == 5 and a:length_squared() == 25 and a:dot(b) == 11)
		assert(near(a:normalized():length(), 1) and V.zero():normalized() == V.zero())
		assert(near(a:distance(b), math.sqrt(8)) and a:lerp(b, 0.5) == V.new(2, 3))
		local r = V.new(1, 0):rotate(90); assert(near(r.x, 0) and near(r.y, 1))
		local fx, fy = V.from_angle(90, 2):unpack(); assert(near(fx, 0) and near(fy, 2))
		local c = a:clone(); c.x = 99; assert(a.x == 3, "clone is independent")
		assert(tostring(V.new(1, 2)) == "Vec2(1, 2)" and V.one() == V.new(1, 1))

		-- Color
		assert(C.rgba(255, 0, 0) == 0xff0000ff and C.rgb(1, 2, 3) == 0x010203ff)
		assert(C.rgba(999, -4, 0, 0) == 0xff000000, "channels clamp")
		local r1, g1, b1, a1 = C.unpack(0x11223344)
		assert(r1 == 0x11 and g1 == 0x22 and b1 == 0x33 and a1 == 0x44)
		assert(C.with_alpha(0xff0000ff, 0.5) == 0xff000080 and C.with_alpha(0xff0000ff, 128) == 0xff000080)
		assert(C.lerp(0x000000ff, 0xffffffff, 0.5) == 0x808080ff and C.lerp(0x000000ff, 0xffffffff, 2) == 0xffffffff)
		assert(C.hsv(0, 1, 1) == gfx.hsv(0, 1, 1) and C.hsv(1 / 3, 1, 1) == gfx.hsv(1 / 3, 1, 1))
		assert(C.hsv(0.55, 0.4, 0.9, 0.5) == gfx.hsv(0.55, 0.4, 0.9, 0.5))
		assert(C.WHITE == 0xffffffff and C.TRANSPARENT == 0)
	end,
}
