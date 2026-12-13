local Timers = require("@engine/timer")
local Tween = require("@engine/tween")

-- timers
local T = Timers.new()
local once, every, cancelled = 0, 0, 0
T:after(0.5, function() once += 1 end)
T:every(0.25, function() every += 1 end)
local c = T:after(0.1, function() cancelled += 1 end)
T:cancel(c)
for _ = 1, 10 do T:update(0.1) end -- 1.0s total
assert(once == 1, "after fired once, got " .. once)
assert(every == 4, "every fired 4x in 1s, got " .. every)
assert(cancelled == 0)

-- timer created inside a callback
local nested = 0
local T2 = Timers.new()
T2:after(0.1, function() T2:after(0.1, function() nested += 1 end) end)
T2:update(0.1)
assert(nested == 0, "timer made inside a callback waits for the next update")
for _ = 1, 4 do T2:update(0.1) end
assert(nested == 1, "nested timer fired, got " .. nested)

-- every can cancel itself
local n = 0
local T3 = Timers.new()
T3:every(0.1, function(t) n += 1 if n == 3 then T3:cancel(t) end end)
for _ = 1, 20 do T3:update(0.1) end
assert(n == 3)

-- tweens
for name, f in Tween.ease do
	assert(math.abs(f(0)) < 1e-9 and math.abs(f(1) - 1) < 1e-9, "easing endpoints: " .. name)
end
local o = { x = 0, y = 10 }
local W = Tween.new()
local done = 0
W:to(o, { x = 100, y = 0 }, 1, "linear", function() done += 1 end)
W:update(0.5)
assert(math.abs(o.x - 50) < 1e-9 and math.abs(o.y - 5) < 1e-9, "midpoint " .. o.x)
assert(done == 0)
W:update(0.5)
assert(o.x == 100 and o.y == 0 and done == 1, "finished")
W:update(0.0)
W:update(1)
assert(done == 1, "on_done exactly once")

local chained = { v = 0 }
local C = Tween.new()
C:to(o, { x = 0 }, 0.1, "linear", function() C:to(chained, { v = 1 }, 0.1, "linear") end)
C:update(0.1)
assert(chained.v == 0, "chained tween waits for the next update")
C:update(0.1)
assert(chained.v == 1)

-- zero duration completes immediately; cancel stops
local z = { v = 0 }
W:to(z, { v = 5 }, 0, "linear")
W:update(0)
W:update(0)
assert(z.v == 5)
local k = { v = 0 }
local tw = W:to(k, { v = 5 }, 1, "linear")
W:update(0)
W:cancel(tw)
W:update(1)
assert(k.v < 5)

-- bad input fails loudly
assert(not pcall(W.to, W, o, { x = 1 }, 1, "bogus"))
assert(not pcall(W.to, W, { x = "str" }, { x = 1 }, 1))

return {}
