--!strict
-- Named actions mapped onto the engine's keyboard polling API.
-- Pointer APIs are intentionally left in `input`: this module handles keys only.

local InputMap = {}
InputMap.__index = InputMap

export type InputMap = typeof(setmetatable({} :: { _binds: { [string]: { string } } }, InputMap))

function InputMap.new(): InputMap
	return setmetatable({ _binds = {} }, InputMap)
end

function InputMap.bind(self: InputMap, action: string, keys: string | { string }): InputMap
	local list = if type(keys) == "string" then { keys } else table.clone(keys :: { string })
	self._binds[action] = list
	return self
end

function InputMap.add(self: InputMap, action: string, key: string): InputMap
	local list = self._binds[action]
	if not list then list = {}; self._binds[action] = list end
	for _, existing in list do
		if existing == key then return self end
	end
	list[#list + 1] = key
	return self
end

function InputMap.unbind(self: InputMap, action: string, key: string?): InputMap
	if key == nil then
		self._binds[action] = nil
		return self
	end
	local list = self._binds[action]
	if list then
		for i = #list, 1, -1 do
			if list[i] == key then table.remove(list, i) end
		end
		if #list == 0 then self._binds[action] = nil end
	end
	return self
end

local function any_key(list: { string }?, query: (string) -> boolean): boolean
	if not list then return false end
	for _, key in list do
		if query(key) then return true end
	end
	return false
end

function InputMap.down(self: InputMap, action: string): boolean
	return any_key(self._binds[action], function(key) return input.key(key) end)
end

function InputMap.pressed(self: InputMap, action: string): boolean
	return any_key(self._binds[action], function(key) return input.key_pressed(key) end)
end

function InputMap.released(self: InputMap, action: string): boolean
	return any_key(self._binds[action], function(key) return input.key_released(key) end)
end

function InputMap.axis(self: InputMap, negative_action: string, positive_action: string): number
	return (if self:down(positive_action) then 1 else 0) - (if self:down(negative_action) then 1 else 0)
end

function InputMap.vector(self: InputMap, left: string, right: string, up: string, down: string): (number, number)
	local x, y = self:axis(left, right), self:axis(up, down)
	local n = math.sqrt(x * x + y * y)
	if n > 1 then x, y = x / n, y / n end
	return x, y
end

function InputMap.actions(self: InputMap): { string }
	local out = {}
	for name in self._binds do out[#out + 1] = name end
	table.sort(out)
	return out
end

return InputMap
