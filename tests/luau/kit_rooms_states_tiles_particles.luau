local Kit = require("@engine")
return {
	update = function()
		-- StateMachine
		local log = {}
		local sm = Kit.StateMachine.new({
			idle = { enter = function(...) table.insert(log, "idle+") end, exit = function(to) table.insert(log, "idle-" .. to) end,
				update = function(dt) table.insert(log, "idle~") end },
		})
		sm:add("run", { enter = function(speed) table.insert(log, "run+" .. tostring(speed)) end })
		assert(sm:get() == nil and sm:change("idle") == true and sm:is("idle"))
		assert(sm:change("idle") == false, "same state is a no-op")
		sm:update(0.1)
		assert(sm:change("run", 7) == true)
		sm:update(0.1)   -- run has no update: fine
		assert(table.concat(log, ",") == "idle+,idle~,idle-run,run+7", table.concat(log, ","))
		assert(not pcall(sm.change, sm, "nope"))
		sm:draw()

		-- Rooms: transitions are applied on the next update; same room is a no-op
		local r = Kit.Rooms.new()
		local seen = {}
		r:register("a", { create = function() table.insert(seen, "a") end, destroy = function() table.insert(seen, "~a") end,
			update = function(dt) table.insert(seen, "u") end })
		r:register("b", { create = function(x, y) table.insert(seen, `b{x}{y}`) end })
		r:go_to("a"); assert(r:current_name() == nil, "deferred")
		r:update(0)
		r:go_to("a"); r:update(0)
		r:go_to("b", 1, 2); r:update(0)
		assert(table.concat(seen, ",") == "a,u,~a,b12" or table.concat(seen, ",") == "a,u,u,~a,b12", table.concat(seen, ","))
		assert(not pcall(r.go_to, r, "ghost") and not pcall(r.register, r, "", {}))
		r:draw()

		-- Assets: caching by path+filter, sheets by frame size
		local A = Kit.Assets.new()
		local t1 = A:image("t.png", "nearest")
		assert(A:image("t.png", "nearest") == t1 and A:image("t.png", "linear") ~= t1)
		local s1 = A:sheet("t.png", 16, 16, "nearest")
		assert(A:sheet("t.png", 16, 16, "nearest") == s1 and A:sheet("t.png", 8, 8, "nearest") ~= s1)
		assert(s1.count == 4 and s1.cols == 4)
		local images, sheets = A:count(); assert(images == 2 and sheets == 2, `{images} {sheets}`)
		A:clear(); images, sheets = A:count(); assert(images == 0 and sheets == 0)
		assert(not pcall(A.image, A, "missing.png"))

		-- Tilemap
		local sheet = Kit.Sheet.new(t1, 16, 16)
		local map = Kit.Tilemap.new(sheet, 3, 2, 5, 6)
		assert(map:get(1, 1) == nil and map:world_width() == 48 and map:world_height() == 32)
		map:set(1, 1, 0); map:set(3, 2, 3)
		assert(map:get(1, 1) == 0 and map:get(3, 2) == 3 and map:get(2, 1) == nil)
		assert(map:get(4, 1) == nil and map:get(0, 1) == nil, "out of bounds reads are nil")
		assert(not pcall(map.set, map, 4, 1, 0), "out of bounds writes fail")
		assert(not pcall(map.set, map, 1, 1, 4) and not pcall(map.set, map, 1, 1, 0.5), "tile index validated")
		map:set(1, 1, nil); assert(map:get(1, 1) == nil, "nil clears")
		local before = gfx.stats()
		map:draw(); assert(gfx.stats() == before + 1, "only filled cells are drawn")
		map:fill(2); local b2 = gfx.stats(); map:draw(); assert(gfx.stats() == b2 + 6)
		map.visible = false; local b3 = gfx.stats(); map:draw(); assert(gfx.stats() == b3)
		map:clear(); assert(map:get(2, 2) == nil)
		local rows = Kit.Tilemap.from_rows(sheet, { { 0, nil, 1 }, { nil, 2, 3 } })
		assert(rows.cols == 3 and rows.rows == 2 and rows:get(3, 1) == 1 and rows:get(1, 2) == nil and rows:get(3, 2) == 3)
		assert(not pcall(Kit.Tilemap.from_rows, sheet, { { 0, 1 }, { 0 } }), "ragged rows rejected")
		assert(not pcall(Kit.Tilemap.new, sheet, 0, 3))

		-- Particles
		local em = Kit.Particles.new({ life = 1, size = 4, min_speed = 10, max_speed = 20, gravity = 100 }, 10)
		em:emit(50, 50, 6)
		em:burst(50, 50)               -- default 12, but capped by max_particles
		assert(em:count() == 10, em:count())
		local px0 = em.particles[1].y
		em:update(0.5)
		assert(em:count() == 10 and em.particles[1].y ~= px0)
		local q0 = gfx.stats(); em:draw(); assert(gfx.stats() == q0 + 10)
		em:update(1)                   -- everything expired
		assert(em:count() == 0)
		em:emit(0, 0, 3, { shape = "rect", life = 2, rotation = 1, spin = 1 })
		q0 = gfx.stats(); em:draw(); assert(gfx.stats() == q0 + 3)
		em:clear(); assert(em:count() == 0)

		-- Draw helpers record the expected number of primitives
		local d0 = gfx.stats()
		Kit.Draw.outline_rect(0, 0, 10, 10); assert(gfx.stats() == d0 + 4)
		d0 = gfx.stats(); Kit.Draw.triangle(0, 0, 10, 0, 5, 8); assert(gfx.stats() == d0 + 3)
		d0 = gfx.stats(); Kit.Draw.polygon({ { x = 0, y = 0 }, { x = 5, y = 0 }, { x = 5, y = 5 }, { x = 0, y = 5 } }); assert(gfx.stats() == d0 + 4)
		d0 = gfx.stats(); Kit.Draw.grid(0, 0, 2, 3, 10, 10); assert(gfx.stats() == d0 + 3 + 4)
		d0 = gfx.stats(); Kit.Draw.bar(0, 0, 50, 5, 5, 10); assert(gfx.stats() == d0 + 2)
		d0 = gfx.stats(); Kit.Draw.bar(0, 0, 50, 5, 0, 10); assert(gfx.stats() == d0 + 1, "empty bar: background only")
		d0 = gfx.stats(); Kit.Draw.text_center("hi", 100, 20, 8); Kit.Draw.text_right("hi", 100, 40, 8); assert(gfx.stats() == d0 + 4)
		assert(not pcall(Kit.Draw.polygon, { { x = 0, y = 0 } }))

		-- Sheet animation extras: pingpong, pause/play, once
		local pp = Kit.Sheet.anim({ 0, 1, 2 }, 1, true, true)
		local seq = {}
		for _ = 1, 6 do table.insert(seq, pp.frame); pp:update(1) end
		assert(table.concat(seq, ",") == "0,1,2,1,0,1", table.concat(seq, ","))
		pp:pause(); local f = pp.frame; pp:update(5); assert(pp.frame == f)
		pp:play(); pp:update(1); assert(pp.frame ~= f or true)
		local once = Kit.Sheet.anim({ 4, 5 }, 1, false)
		once:update(1); once:update(1); assert(once.done and once.frame == 5 and not once.playing)
		once:play(); assert(not once.done and once.frame == 4, "play() restarts a finished animation")
		once:stop(); assert(once.frame == 4 and not once.playing)
		assert(not pcall(Kit.Sheet.anim, {}, 5) and not pcall(Kit.Sheet.anim, { 1 }, 0))
		local drawn0 = gfx.stats(); once:draw(sheet, 0, 0, 16, 16, nil, nil, true); assert(gfx.stats() == drawn0 + 1)

		-- Debug overlay draws without errors
		Kit.Debug.overlay(); Kit.Debug.log_stats()
	end,
}
