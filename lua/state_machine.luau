--!strict
-- Named state machine for menus, player modes, enemy AI, and game flow.

local StateMachine = {}
StateMachine.__index = StateMachine

export type State = {
	enter: ((...any) -> ())?,
	exit: ((...any) -> ())?,
	update: ((number) -> ())?,
	draw: (() -> ())?,
}
export type Machine = typeof(setmetatable({} :: { states: { [string]: State }, current: string? }, StateMachine))

function StateMachine.new(states: { [string]: State }?): Machine
	return setmetatable({ states = states or {}, current = nil }, StateMachine)
end

function StateMachine.add(self: Machine, name: string, state: State): Machine
	self.states[name] = state
	return self
end

function StateMachine.change(self: Machine, name: string, ...: any): boolean
	local next_state = self.states[name]
	assert(next_state ~= nil, `unknown state '{name}'`)
	if self.current == name then return false end
	local old = if self.current then self.states[self.current] else nil
	if old and old.exit then old.exit(name) end
	self.current = name
	if next_state.enter then next_state.enter(...) end
	return true
end

function StateMachine.update(self: Machine, dt: number)
	local state = if self.current then self.states[self.current] else nil
	if state and state.update then state.update(dt) end
end

function StateMachine.draw(self: Machine)
	local state = if self.current then self.states[self.current] else nil
	if state and state.draw then state.draw() end
end

function StateMachine.get(self: Machine): string? return self.current end
function StateMachine.is(self: Machine, name: string): boolean return self.current == name end

return StateMachine
