--!strict
-- Optional central game coordinator. The host still calls game:update(dt)/game:draw().

local World = require("@engine/world")
local Timers = require("@engine/timer")
local Tweens = require("@engine/tween")
local Camera = require("@engine/camera")
local Rooms = require("@engine/rooms")

local Game = {}
Game.__index = Game

export type Game = typeof(setmetatable({} :: {
	world: any, timers: any, tweens: any, camera: any, rooms: any,
	paused: boolean, time_scale: number, camera_enabled: boolean,
	_emitters: { any }, on_update: ((number) -> ())?, on_draw_world: (() -> ())?, on_draw_ui: (() -> ())?,
}, Game))

function Game.new(): Game
	return setmetatable({
		world = World.new(), timers = Timers.new(), tweens = Tweens.new(),
		camera = Camera.new(), rooms = Rooms.new(),
		paused = false, time_scale = 1, camera_enabled = true,
		_emitters = {}, on_update = nil, on_draw_world = nil, on_draw_ui = nil,
	}, Game)
end

function Game.add_emitter(self: Game, emitter: any): any
	self._emitters[#self._emitters + 1] = emitter
	return emitter
end

function Game.remove_emitter(self: Game, emitter: any)
	for i = #self._emitters, 1, -1 do
		if self._emitters[i] == emitter then table.remove(self._emitters, i) end
	end
end

-- Convenience aliases for the common object/instance workflow.
function Game.define(self: Game, name: string, definition: any)
	self.world:define(name, definition)
	return self
end

function Game.instance_create(self: Game, name: string, x: number?, y: number?, properties: any?): any
	return self.world:create(name, x, y, properties)
end

function Game.instance_destroy(self: Game, instance: any)
	self.world:destroy(instance)
end

function Game.alarm(self: Game, delay: number, callback: (any) -> ()): any
	return self.timers:after(delay, callback)
end

function Game.every(self: Game, interval: number, callback: (any) -> ()): any
	return self.timers:every(interval, callback)
end

function Game.tween(self: Game, object: any, properties: any, duration: number, easing: string?, on_done: (() -> ())?): any
	return self.tweens:to(object, properties, duration, easing, on_done)
end

function Game.room_register(self: Game, name: string, definition: any)
	self.rooms:register(name, definition)
	return self
end

function Game.room_goto(self: Game, name: string, ...: any)
	self.rooms:go_to(name, ...)
end

function Game.update(self: Game, raw_dt: number)
	if self.paused then return end
	local dt = math.max(0, raw_dt) * math.max(0, self.time_scale)
	self.timers:update(dt)
	self.tweens:update(dt)
	self.world:update(dt)
	self.rooms:update(dt)
	for _, emitter in self._emitters do emitter:update(dt) end
	self.camera:update(dt)
	if self.on_update then self.on_update(dt) end
end

function Game.draw(self: Game)
	if self.camera_enabled then self.camera:apply() end
	self.world:draw()
	self.rooms:draw()
	if self.on_draw_world then self.on_draw_world() end
	for _, emitter in self._emitters do emitter:draw() end
	if self.camera_enabled then self.camera:reset() end
	if self.on_draw_ui then self.on_draw_ui() end
end

function Game.pause(self: Game) self.paused = true end
function Game.resume(self: Game) self.paused = false end
function Game.set_time_scale(self: Game, scale: number)
	assert(scale >= 0 and scale < math.huge, "time scale must be finite and non-negative")
	self.time_scale = scale
end

return Game
