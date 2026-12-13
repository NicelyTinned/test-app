--!strict
-- Named room/state manager. Rooms are Lua definitions with create/update/draw/destroy callbacks.
-- This provides room transitions, not editor-authored native room assets.

local Rooms = {}
Rooms.__index = Rooms

export type Definition = { create: ((...any) -> ())?, update: ((number) -> ())?, draw: (() -> ())?, destroy: (() -> ())? }
export type Manager = typeof(setmetatable({} :: { definitions: { [string]: Definition }, current: string?, pending: { name: string, args: { any } }? }, Rooms))

function Rooms.new(): Manager
	return setmetatable({ definitions = {}, current = nil, pending = nil }, Rooms)
end

function Rooms.register(self: Manager, name: string, definition: Definition): Manager
	assert(name ~= "", "room name cannot be empty")
	self.definitions[name] = definition
	return self
end

function Rooms.go_to(self: Manager, name: string, ...: any)
	assert(self.definitions[name] ~= nil, `rooms.go_to: unknown room '{name}'`)
	self.pending = { name = name, args = { ... } }
end

function Rooms._flush(self: Manager)
	local transition = self.pending
	if not transition then return end
	self.pending = nil
	if self.current == transition.name then return end
	local old = if self.current then self.definitions[self.current] else nil
	if old and old.destroy then old.destroy() end
	self.current = transition.name
	local next_room = self.definitions[transition.name]
	if next_room.create then next_room.create(table.unpack(transition.args)) end
end

function Rooms.update(self: Manager, dt: number)
	self:_flush()
	local current = if self.current then self.definitions[self.current] else nil
	if current and current.update then current.update(dt) end
	self:_flush()
end

function Rooms.draw(self: Manager)
	local current = if self.current then self.definitions[self.current] else nil
	if current and current.draw then current.draw() end
end

function Rooms.current_name(self: Manager): string? return self.current end

return Rooms
