--!strict
-- A deliberately small "scene": a flat list of plain tables with optional
-- `update(self, dt)` / `draw(self)` callbacks. Not an ECS: entities are just
-- tables, behaviour lives in methods or metatables (classes), your choice.
--
--   local Scene = require("@engine/scene")
--   local world = Scene.new()
--   local e = world:spawn({ x = 10, y = 20, layer = 1, tags = { "enemy" },
--       update = function(self, dt) self.x += 50 * dt end,
--       draw = function(self) gfx.circle(self.x, self.y, 8, 0xff0000ff) end })
--   world:despawn(e)
--
-- Recognised fields: update, draw, layer (draw order, default 0), tags
-- ({string}), on_despawn(self, scene). `dead` is set by despawn.
-- Spawning/despawning during update or draw is safe: spawns appear after the
-- current pass; dead entities are skipped immediately and removed afterwards.

export type Entity = { [any]: any }

local Scene = {}
Scene.__index = Scene

export type Scene = typeof(setmetatable(
	{} :: {
		_list: { Entity },
		_pending: { Entity },
		_tags: { [string]: { Entity } },
		_seq: number,
		_dead: number,
		_max_layer: number,
		_unsorted: boolean,
	},
	Scene
))

function Scene.new(): Scene
	return setmetatable({
		_list = {},
		_pending = {},
		_tags = {},
		_seq = 0,
		_dead = 0,
		_max_layer = -math.huge,
		_unsorted = false,
	}, Scene)
end

function Scene.spawn(self: Scene, e: Entity?): Entity
	local ent: Entity = e or {}
	self._seq += 1
	ent._seq = self._seq
	ent.dead = false
	ent.layer = ent.layer or 0
	local pending = self._pending
	pending[#pending + 1] = ent
	return ent
end

function Scene.despawn(self: Scene, e: Entity)
	if e.dead then
		return
	end
	e.dead = true
	self._dead += 1
	local f = e.on_despawn
	if f then
		f(e, self)
	end
end

function Scene._flush(self: Scene)
	local pending = self._pending
	local n = #pending
	if n == 0 then
		return
	end
	local list, tags = self._list, self._tags
	for i = 1, n do
		local e = pending[i]
		list[#list + 1] = e
		if e.layer < self._max_layer then
			self._unsorted = true
		else
			self._max_layer = e.layer
		end
		local t = e.tags
		if t then
			for j = 1, #t do
				local name = t[j]
				local bucket = tags[name]
				if not bucket then
					bucket = {}
					tags[name] = bucket
				end
				bucket[#bucket + 1] = e
			end
		end
		pending[i] = nil
	end
end

local function compact(list: { Entity })
	local n = #list
	local w = 0
	for i = 1, n do
		local e = list[i]
		if not e.dead then
			w += 1
			list[w] = e
		end
	end
	for i = w + 1, n do
		list[i] = nil
	end
end

function Scene._compact(self: Scene)
	compact(self._list)
	for _, bucket in self._tags do
		compact(bucket)
	end
	self._dead = 0
end

function Scene.update(self: Scene, dt: number)
	self:_flush()
	local list = self._list
	for i = 1, #list do
		local e = list[i]
		if not e.dead then
			local f = e.update
			if f then
				f(e, dt)
			end
		end
	end
	if self._dead > 0 then
		self:_compact()
	end
	self:_flush()
end

local function by_layer(a: Entity, b: Entity): boolean
	if a.layer ~= b.layer then
		return a.layer < b.layer
	end
	return a._seq < b._seq
end

-- Call after changing `layer` of live entities.
function Scene.reorder(self: Scene)
	self._unsorted = true
end

function Scene.draw(self: Scene)
	self:_flush()
	local list = self._list
	if self._unsorted then
		if self._dead > 0 then
			self:_compact()
		end
		table.sort(list, by_layer)
		self._unsorted = false
		self._max_layer = if #list > 0 then list[#list].layer else -math.huge
	end
	for i = 1, #list do
		local e = list[i]
		if not e.dead then
			local f = e.draw
			if f then
				f(e)
			end
		end
	end
end

-- Live entities with `tag`. The array is owned by the scene: read-only, and
-- may briefly contain entities with `dead == true`; skip those.
local EMPTY: { Entity } = {}
function Scene.tagged(self: Scene, tag: string): { Entity }
	self:_flush()
	return self._tags[tag] or EMPTY
end

function Scene.each(self: Scene, tag: string, fn: (Entity) -> ())
	for _, e in self:tagged(tag) do
		if not e.dead then
			fn(e)
		end
	end
end

function Scene.count(self: Scene): number
	return #self._list - self._dead + #self._pending
end

function Scene.clear(self: Scene)
	self:_flush()
	for _, e in self._list do
		self:despawn(e)
	end
	self:_compact()
end

return Scene
