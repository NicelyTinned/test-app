--!strict
-- Property tweens.
--
--   local tweens = Tween.new()
--   tweens:to(obj, { x = 100, y = 50 }, 0.5, "out_back", function() print("done") end)
--   Tween.ease.out_back(0.5)  -- the easing functions are plain (t) -> t functions
--   -- each frame: tweens:update(dt)

local Tween = {}
Tween.__index = Tween

local ease_fns: { [string]: (number) -> number } = {
	linear = function(t)
		return t
	end,
	in_sine = function(t)
		return 1 - math.cos((t * math.pi) / 2)
	end,
	out_sine = function(t)
		return math.sin((t * math.pi) / 2)
	end,
	in_out_sine = function(t)
		return -(math.cos(math.pi * t) - 1) / 2
	end,
	in_quad = function(t)
		return t * t
	end,
	out_quad = function(t)
		return 1 - (1 - t) * (1 - t)
	end,
	in_out_quad = function(t)
		return if t < 0.5 then 2 * t * t else 1 - (-2 * t + 2) ^ 2 / 2
	end,
	in_cubic = function(t)
		return t ^ 3
	end,
	out_cubic = function(t)
		return 1 - (1 - t) ^ 3
	end,
	in_quart = function(t)
		return t ^ 4
	end,
	out_quart = function(t)
		return 1 - (1 - t) ^ 4
	end,
	in_out_cubic = function(t)
		return if t < 0.5 then 4 * t * t * t else 1 - (-2 * t + 2) ^ 3 / 2
	end,
	out_back = function(t)
		local c1, c3 = 1.70158, 2.70158
		return 1 + c3 * (t - 1) ^ 3 + c1 * (t - 1) ^ 2
	end,
	out_elastic = function(t)
		if t == 0 or t == 1 then
			return t
		end
		return 2 ^ (-10 * t) * math.sin((t * 10 - 0.75) * (2 * math.pi) / 3) + 1
	end,
	out_bounce = function(t)
		local n1, d1 = 7.5625, 2.75
		if t < 1 / d1 then
			return n1 * t * t
		elseif t < 2 / d1 then
			t -= 1.5 / d1
			return n1 * t * t + 0.75
		elseif t < 2.5 / d1 then
			t -= 2.25 / d1
			return n1 * t * t + 0.9375
		end
		t -= 2.625 / d1
		return n1 * t * t + 0.984375
	end,
}
Tween.ease = ease_fns

export type Handle = {
	obj: { [any]: any },
	from: { [any]: number },
	to: { [any]: number },
	t: number,
	duration: number,
	ease: (number) -> number,
	on_done: (() -> ())?,
	alive: boolean,
}
export type Tween = typeof(setmetatable({} :: { _items: { Handle }, _added: { Handle } }, Tween))

function Tween.new(): Tween
	return setmetatable({ _items = {}, _added = {} }, Tween)
end

function Tween.to(
	self: Tween,
	obj: { [any]: any },
	props: { [any]: number },
	duration: number,
	ease: string?,
	on_done: (() -> ())?
): Handle
	local fn = ease_fns[ease or "linear"]
	if not fn then
		error(`unknown easing '{ease}'`, 2)
	end
	local from: { [any]: number } = {}
	for k, target in props do
		local current = obj[k]
		if type(current) ~= "number" or type(target) ~= "number" then
			error(`tween field '{k}' must be a number on both the object and the target`, 2)
		end
		from[k] = current
	end
	local h: Handle =
		{ obj = obj, from = from, to = props, t = 0, duration = duration, ease = fn, on_done = on_done, alive = true }
	self._added[#self._added + 1] = h
	return h
end

function Tween.cancel(_self: Tween, h: Handle)
	h.alive = false
end

function Tween.update(self: Tween, dt: number)
	local items, added = self._items, self._added
	for i = 1, #added do
		items[#items + 1] = added[i]
		added[i] = nil
	end
	local n = #items
	local w = 0
	for i = 1, n do
		local h = items[i]
		if h.alive then
			h.t += dt
			local a = if h.duration <= 0 then 1 else math.min(h.t / h.duration, 1)
			local k = h.ease(a)
			local obj, from = h.obj, h.from
			for key, target in h.to do
				local f = from[key]
				obj[key] = f + (target - f) * k
			end
			if a >= 1 then
				h.alive = false
				local done = h.on_done
				if done then
					done()
				end
			end
		end
		if h.alive then
			w += 1
			items[w] = h
		end
	end
	for i = w + 1, n do
		items[i] = nil
	end
end

return Tween
