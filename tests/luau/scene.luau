local Scene = require("@engine/scene")

local log = {}
local function note(s) return function() table.insert(log, s) end end

-- spawn / update order / layer-sorted draw
local s = Scene.new()
local a = s:spawn({ update = note("a"), draw = note("da"), layer = 2 })
local b = s:spawn({ update = note("b"), draw = note("db"), layer = 1, tags = { "x" } })
assert(s:count() == 2)
s:update(0.1)
assert(table.concat(log) == "ab", table.concat(log))
log = {}
s:draw()
assert(table.concat(log) == "dbda", "layer order: " .. table.concat(log))

-- despawn from inside update, tag index compaction
local c = s:spawn({ tags = { "x" }, update = function(self) s:despawn(self) end })
s:update(0.1)
assert(s:count() == 2, "count after self-despawn")
assert(c.dead == true)
assert(#s:tagged("x") == 1, "tag index compacted")
assert(#s:tagged("nope") == 0)

-- on_despawn fires exactly once; double despawn is harmless
local fired = 0
local d = s:spawn({ on_despawn = function() fired += 1 end })
s:update(0.1)
s:despawn(d)
s:despawn(d)
assert(fired == 1 and s:count() == 2)

-- spawning during update takes effect next update
local ran = 0
s:spawn({ update = function()
	s:spawn({ update = function() ran += 1 end })
end })
s:update(0.1)
assert(ran == 0, "spawned entity must not run in the same update")
s:update(0.1)
assert(ran == 1, "spawned entity runs next update")

-- spawn then despawn before first flush never runs
local ghost_ran = false
local g = s:spawn({ update = function() ghost_ran = true end })
s:despawn(g)
s:update(0.1)
assert(not ghost_ran)

-- clear
s:clear()
assert(s:count() == 0 and #s._list == 0)

-- many entities, mass despawn keeps list dense
local big = Scene.new()
local es = {}
for i = 1, 1000 do es[i] = big:spawn({ i = i }) end
big:update(0)
for i = 1, 1000, 2 do big:despawn(es[i]) end
big:update(0)
assert(big:count() == 500 and #big._list == 500) -- compaction keeps the list dense
for i = 1, #big._list do assert(not big._list[i].dead) end
assert(big._list[501] == nil)

return {}
