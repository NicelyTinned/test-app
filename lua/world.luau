--!strict
-- GameMaker-style object definitions + instances, implemented on top of Scene.
-- Define reusable object behaviors, then create instances with per-instance overrides.

local Scene = require("@engine/scene")
local Collision = require("@engine/collision")

local World = {}
World.__index = World

export type Definition = { [string]: any }
export type World = typeof(setmetatable({} :: { scene: any, definitions: { [string]: Definition }, _next_id: number }, World))

local LIFECYCLE = { create = true, step = true, update = true, draw = true, destroy = true, on_despawn = true }

function World.new(): World
	return setmetatable({ scene = Scene.new(), definitions = {}, _next_id = 0 }, World)
end

function World.define(self: World, name: string, definition: Definition): World
	assert(name ~= "", "object name cannot be empty")
	self.definitions[name] = definition
	return self
end

function World.undefine(self: World, name: string)
	self.definitions[name] = nil
end

local function default_draw(instance: any)
	if instance.visible == false then return end
	local alpha_color = instance.color or 0xffffffff
	if instance.sheet then
		instance.sheet:draw(
			instance.frame or 0, instance.x, instance.y, instance.w, instance.h,
			alpha_color, instance.rotation or 0, instance.flip_x, instance.flip_y
		)
	elseif instance.texture then
		local u0, u1 = if instance.flip_x then 1 else 0, if instance.flip_x then 0 else 1
		local v0, v1 = if instance.flip_y then 1 else 0, if instance.flip_y then 0 else 1
		gfx.sprite(instance.texture, instance.x, instance.y, instance.w or 16, instance.h or 16, alpha_color, instance.rotation or 0, u0, v0, u1, v1)
	elseif instance.radius then
		gfx.circle(instance.x, instance.y, instance.radius, alpha_color)
	elseif instance.w and instance.h then
		gfx.rect(instance.x, instance.y, instance.w, instance.h, alpha_color, instance.rotation or 0)
	end
end

function World.create(self: World, name: string, x: number?, y: number?, properties: { [string]: any }?): any
	local definition = self.definitions[name]
	assert(definition ~= nil, `world.create: unknown object '{name}'`)
	self._next_id += 1
	local instance: any = { id = self._next_id, object_type = name, x = x or 0, y = y or 0, visible = true, active = true }
	for key, value in definition do
		if not LIFECYCLE[key] then instance[key] = value end
	end
	if properties then
		for key, value in properties do instance[key] = value end
	end
	instance.update = function(entity: any, dt: number)
		if entity.active == false then return end
		local step = entity.step or definition.step or definition.update
		if step then step(entity, dt, self) end
	end
	instance.draw = function(entity: any)
		if entity.visible == false then return end
		local draw_fn = entity.draw_event or definition.draw
		if draw_fn then draw_fn(entity, self) else default_draw(entity) end
	end
	local user_despawn = properties and properties.on_despawn or definition.on_despawn
	instance.on_despawn = function(entity: any, scene: any)
		local destroy_fn = entity.destroy_event or definition.destroy
		if destroy_fn then destroy_fn(entity, self) end
		if user_despawn then user_despawn(entity, scene) end
	end
	self.scene:spawn(instance)
	local create_fn = instance.create_event or definition.create
	if create_fn then create_fn(instance, self) end
	return instance
end

function World.destroy(self: World, instance: any)
	self.scene:despawn(instance)
end

function World.update(self: World, dt: number)
	self.scene:update(dt)
end

function World.draw(self: World)
	self.scene:draw()
end

function World.each(self: World, tag: string, fn: (any) -> ())
	self.scene:each(tag, fn)
end

function World.all(self: World, object_type: string?): { any }
	self.scene:_flush()
	local out = {}
	for _, instance in self.scene._list do
		if not instance.dead and (object_type == nil or instance.object_type == object_type) then
			out[#out + 1] = instance
		end
	end
	return out
end

function World.find(self: World, object_type: string): any?
	for _, instance in self:all(object_type) do return instance end
	return nil
end

function World.instance_exists(self: World, object_type: string?): boolean
	return self:count(object_type) > 0
end

function World.instance_nearest(self: World, x: number, y: number, object_type: string?): any?
	local best, best_d2 = nil, math.huge
	for _, instance in self:all(object_type) do
		local cx = instance.x + (instance.w or 0) * 0.5
		local cy = instance.y + (instance.h or 0) * 0.5
		local dx, dy = cx - x, cy - y
		local d2 = dx * dx + dy * dy
		if d2 < best_d2 then best, best_d2 = instance, d2 end
	end
	return best
end

function World.instance_position(self: World, x: number, y: number, object_type: string?): any?
	for _, instance in self:all(object_type) do
		if instance.radius then
			if Collision.point_circle(x, y, { x = instance.x, y = instance.y, r = instance.radius }) then return instance end
		elseif instance.w and instance.h then
			if Collision.point_rect(x, y, instance) then return instance end
		elseif instance.x == x and instance.y == y then
			return instance
		end
	end
	return nil
end

function World.instance_place(self: World, instance: any, x: number, y: number, object_type: string?): any?
	local rect = { x = x, y = y, w = instance.w or 0, h = instance.h or 0 }
	for _, other in self:all(object_type) do
		if other ~= instance and other.w and other.h and Collision.rect_rect(rect, other) then return other end
	end
	return nil
end

function World.count(self: World, object_type: string?): number
	return #self:all(object_type)
end

function World.tagged(self: World, tag: string): { any }
	return self.scene:tagged(tag)
end

function World.clear(self: World)
	self.scene:clear()
end

return World
