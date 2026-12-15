local Kit = require("@engine")
return {
	update = function()
		local g = Kit.Game.new()
		local log = {}
		g:define("ball", {
			w = 10, h = 10,
			create = function(self) table.insert(log, "create") end,
			step = function(self, dt) self.x += self.vx * dt end,
			destroy = function(self) table.insert(log, "destroy") end,
		})
		local a = g:instance_create("ball", 0, 0, { vx = 100 })
		assert(log[1] == "create" and a.object_type == "ball" and a.id == 1)
		g:update(0.5)
		assert(a.x == 50, a.x)
		local b = g:instance_create("ball", 100, 0, { vx = 0 })
		g:update(0)
		assert(g.world:count("ball") == 2 and g.world:count() == 2)
		assert(g.world:instance_nearest(90, 0, "ball") == b)
		assert(g.world:find("ball") ~= nil and g.world:instance_exists("ball") and not g.world:instance_exists("ghost"))
		assert(g.world:instance_position(105, 5, "ball") == b)        -- only b covers this point
		assert(g.world:instance_position(-50, -50, "ball") == nil)
		assert(g.world:instance_place(a, 100, 0, "ball") == b, "a would overlap b if moved there")
		assert(g.world:instance_place(a, 500, 0, "ball") == nil, "no overlap elsewhere")
		a.x = 100

		g:instance_destroy(a)
		g:update(0)
		assert(g.world:count("ball") == 1 and log[#log] == "destroy", "destroy event ran once")
		g:instance_destroy(a)                        -- double destroy: harmless
		g:update(0)
		assert(select("#", table.unpack(log)) == 3)

		-- instance overrides win over the definition; unknown objects fail clearly
		local c = g:instance_create("ball", 0, 0, { vx = 0, step = function(self) self.stepped = true end })
		g:update(0)
		assert(c.stepped == true)
		local ok, err = pcall(g.instance_create, g, "ghost")
		assert(not ok and string.find(tostring(err), "unknown object 'ghost'"), tostring(err))

		-- pause, time scale
		b.vx = 100
		local x0 = b.x
		g:pause(); g:update(1); assert(b.x == x0, "paused"); g:resume()
		g:set_time_scale(0.5); g:update(1); assert(math.abs(b.x - (x0 + 50)) < 1e-9, b.x)
		assert(not pcall(g.set_time_scale, g, -1) and not pcall(g.set_time_scale, g, math.huge))
		g:set_time_scale(1)

		-- alarms, repeating alarms, tweens and rooms through the Game facade
		local fired, ticks = 0, 0
		g:alarm(0.1, function() fired += 1 end)
		local every = g:every(0.25, function() ticks += 1 end)
		local o = { v = 0 }
		g:tween(o, { v = 10 }, 0.5, "linear")
		for _ = 1, 8 do g:update(0.125) end                -- exactly 1 second
		assert(fired == 1 and ticks == 4 and o.v == 10, `{fired} {ticks} {o.v}`)
		g.timers:cancel(every)

		local entered = {}
		g:room_register("menu", { create = function(...) table.insert(entered, "menu") end })
		g:room_register("play", { create = function(level) table.insert(entered, "play:" .. tostring(level)) end,
			destroy = function() table.insert(entered, "play-gone") end })
		g:room_goto("play", 3); g:update(0)
		g:room_goto("menu"); g:update(0)
		assert(table.concat(entered, ",") == "play:3,play-gone,menu", table.concat(entered, ","))
		assert(g.rooms:current_name() == "menu")

		-- draw path: the default drawing of instances with w/h records quads
		local before = gfx.stats()
		g:draw()
		assert(gfx.stats() > before, "instances with a size draw themselves")
		gfx.camera_reset()

		-- emitters are updated and drawn by the game
		local em = Kit.Particles.new({ life = 1, size = 4 })
		g:add_emitter(em)
		em:emit(0, 0, 5)
		g:update(0.1)
		assert(em:count() == 5)
		g:remove_emitter(em)
		g:update(5)
		assert(em:count() == 5, "removed emitters are no longer updated")
	end,
}
