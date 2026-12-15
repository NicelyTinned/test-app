local Kit = require("@engine")
local Cam, Col, Path = Kit.Camera, Kit.Collision, Kit.Path
local function near(a: number, b: number): boolean
	return math.abs(a - b) < 1e-4
end
return {
	update = function()
		-- Camera: the view is 200x100 here, so the screen centre is (100, 50).
		local cam = Cam.new(30, 40, 2)
		cam:apply()
		local wx, wy = cam:screen_to_world(100, 50)
		assert(near(wx, 30) and near(wy, 40), "camera centre")
		wx, wy = cam:screen_to_world(0, 0)
		assert(near(wx, -20) and near(wy, 15), `{wx},{wy}`)
		cam:reset()
		assert(select(1, gfx.screen_to_world(5, 6)) == 5)
		assert(not pcall(Cam.new, 0, 0, 0) and not pcall(cam.set, cam, 0, 0, -1))

		local target = { x = 200, y = 100 }
		cam:follow(target, 0); cam:update(0.016)
		assert(cam.x == 200 and cam.y == 100, "no smoothing: snaps")
		cam:set(0, 0, 1):follow(target, 4)
		cam:update(0.1)
		assert(cam.x > 0 and cam.x < 200, "smoothing: partway")
		for _ = 1, 100 do cam:update(0.1) end
		assert(near(cam.x, 200) and near(cam.y, 100), "smoothing converges")
		cam:follow(nil)

		cam:shake(0.2, 10)
		cam:update(0.05)
		assert(cam._shake_x ~= 0 or cam._shake_y ~= 0, "shaking")
		assert(math.abs(cam._shake_x) <= 10 and math.abs(cam._shake_y) <= 10)
		cam:update(1)
		assert(cam._shake_x == 0 and cam._shake_y == 0, "shake ends")

		-- Collision queries
		local r = { x = 0, y = 0, w = 10, h = 10 }
		assert(Col.point_rect(10, 10, r) and Col.point_rect(0, 0, r) and not Col.point_rect(10.1, 5, r))
		assert(Col.rect_rect(r, { x = 5, y = 5, w = 10, h = 10 }))
		assert(not Col.rect_rect(r, { x = 10, y = 0, w = 5, h = 5 }), "touching edges do not overlap")
		assert(Col.circle_circle({ x = 0, y = 0, r = 5 }, { x = 8, y = 0, r = 3 }), "tangent counts")
		assert(not Col.circle_circle({ x = 0, y = 0, r = 5 }, { x = 9, y = 0, r = 3 }))
		assert(Col.circle_rect({ x = 15, y = 5, r = 5 }, r) and not Col.circle_rect({ x = 16, y = 5, r = 5 }, r))
		assert(Col.circle_rect({ x = 5, y = 5, r = 1 }, r), "centre inside the rect")
		assert(Col.point_circle(3, 4, { x = 0, y = 0, r = 5 }) and not Col.point_circle(4, 4, { x = 0, y = 0, r = 5 }))
		assert(Col.rect_contains(r, { x = 1, y = 1, w = 2, h = 2 }) and not Col.rect_contains(r, { x = 9, y = 9, w = 2, h = 2 }))
		local cx, cy = Col.rect_center(r); assert(cx == 5 and cy == 5)
		local u = Col.rect_union(r, { x = 20, y = -5, w = 5, h = 5 })
		assert(u.x == 0 and u.y == -5 and u.w == 25 and u.h == 15)
		local e = Col.rect_expand(r, 2); assert(e.x == -2 and e.w == 14)

		-- move_and_collide: axis-separated, stops flush against solids
		local wall = { x = 20, y = 0, w = 10, h = 100 }
		local floor = { x = 0, y = 50, w = 100, h = 10 }
		local ghost = { x = 5, y = 0, w = 100, h = 100, solid = false }
		local player = { x = 0, y = 0, w = 10, h = 10 }
		local hx, hy, cx2 = Col.move_and_collide(player, 30, 0, { wall, floor, ghost, player })
		assert(hx and not hy and player.x == 10 and cx2 == wall, `x={player.x}`)
		hx, hy = Col.move_and_collide(player, 0, 100, { wall, floor })
		assert(hy and not hx and player.y == 40, `y={player.y}`)
		hx, hy = Col.move_and_collide(player, -5, -5, { wall, floor })
		assert(not hx and not hy and player.x == 5 and player.y == 35)
		local p2 = { x = 45, y = 0, w = 10, h = 10 }
		Col.move_and_collide(p2, -100, 0, { { x = 0, y = 0, w = 40, h = 10 } })
		assert(p2.x == 40, "moving left stops at the solid's right edge")

		-- Regression: fast movers must not tunnel through thin walls, and stop at the NEAREST solid.
		local bullet = { x = 0, y = 0, w = 2, h = 2 }
		local thin = { x = 100, y = -10, w = 1, h = 30 }
		local near_wall = { x = 50, y = -10, w = 1, h = 30 }
		local hit = Col.move_and_collide(bullet, 1000, 0, { thin, near_wall })      -- list order must not matter
		assert(hit and bullet.x == 48, `bullet.x = {bullet.x}`)
		local _, _, c = Col.move_and_collide({ x = 0, y = 0, w = 2, h = 2 }, 1000, 0, { near_wall, thin })
		assert(c == near_wall)
		local faller = { x = 0, y = 0, w = 4, h = 4 }
		local _, hy = Col.move_and_collide(faller, 0, 5000, { { x = -5, y = 200, w = 20, h = 1 } })
		assert(hy and faller.y == 196, `faller.y = {faller.y}`)
		local up = { x = 0, y = 300, w = 4, h = 4 }
		Col.move_and_collide(up, 0, -5000, { { x = -5, y = 100, w = 20, h = 1 } })
		assert(up.y == 101, `up.y = {up.y}`)
		-- a wall beside the path does not block it
		local free = { x = 0, y = 0, w = 2, h = 2 }
		local fx = Col.move_and_collide(free, 500, 0, { { x = 100, y = 50, w = 5, h = 5 } })
		assert(not fx and free.x == 500)
		-- starting embedded still pushes out in the direction of travel
		local stuck = { x = 18, y = 0, w = 10, h = 10 }
		Col.move_and_collide(stuck, 1, 0, { { x = 20, y = 0, w = 10, h = 10 } })
		assert(stuck.x == 10, `stuck.x = {stuck.x}`)

		-- Path
		local p = Path.new({ { x = 0, y = 0 }, { x = 10, y = 0 }, { x = 10, y = 10 } })
		assert(p.total == 20 and #p.points == 3)
		local x, y, dir = p:sample(0.25); assert(near(x, 5) and near(y, 0) and near(dir, 0))
		x, y, dir = p:sample(0.75); assert(near(x, 10) and near(y, 5) and near(dir, 90))
		x, y = p:sample(1); assert(near(x, 10) and near(y, 10))
		x, y = p:sample(-5); assert(x == 0 and y == 0, "clamped")
		local closed = Path.new({ { x = 0, y = 0 }, { x = 10, y = 0 }, { x = 10, y = 10 }, { x = 0, y = 10 } }, true)
		assert(closed.total == 40)
		x, y = closed:sample(0.875); assert(near(x, 0) and near(y, 5), `{x},{y}`)
		assert(not pcall(Path.new, { { x = 0, y = 0 } }))
		local f = p:follower(10)
		Path.update_follower(f, 0.5); assert(near(f.x, 5) and not f.done)
		Path.update_follower(f, 5); assert(f.done and near(f.x, 10) and near(f.y, 10))
		local lf = p:follower(10, true)
		Path.update_follower(lf, 2.5); assert(not lf.done and near(lf.distance, 5), "loops past the end")
	end,
}
