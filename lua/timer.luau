--!strict
-- Delayed and repeating callbacks.
--
--   local timers = Timers.new()
--   timers:after(2, function() print("two seconds") end)
--   local h = timers:every(0.5, function(h) ... end)
--   timers:cancel(h)
--   -- each frame: timers:update(dt)

local Timers = {}
Timers.__index = Timers

export type Handle = { t: number, every: number?, fn: (Handle) -> (), alive: boolean }
export type Timers = typeof(setmetatable({} :: { _items: { Handle }, _added: { Handle } }, Timers))

function Timers.new(): Timers
	return setmetatable({ _items = {}, _added = {} }, Timers)
end

local function add(self: Timers, t: number, every: number?, fn: (Handle) -> ()): Handle
	local h: Handle = { t = t, every = every, fn = fn, alive = true }
	self._added[#self._added + 1] = h
	return h
end

function Timers.after(self: Timers, delay: number, fn: (Handle) -> ()): Handle
	return add(self, delay, nil, fn)
end

function Timers.every(self: Timers, interval: number, fn: (Handle) -> ()): Handle
	assert(interval > 0, "interval must be > 0")
	return add(self, interval, interval, fn)
end

function Timers.cancel(_self: Timers, h: Handle)
	h.alive = false
end

function Timers.clear(self: Timers)
	for _, h in self._items do
		h.alive = false
	end
	for _, h in self._added do
		h.alive = false
	end
end

function Timers.update(self: Timers, dt: number)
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
			h.t -= dt
			local guard = 0
			while h.alive and h.t <= 0 do
				h.fn(h)
				local every = h.every
				if every and h.alive then
					h.t += every
					guard += 1
					if guard >= 8 then -- huge dt: don't fire a storm
						h.t = every
						break
					end
				else
					h.alive = false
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

return Timers
