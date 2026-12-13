--!strict
-- Camera controller over the existing gfx.camera(x, y, zoom) binding.
-- x/y are passed through unchanged; their exact interpretation belongs to DrawState.

local Camera = {}
Camera.__index = Camera

export type Camera = typeof(setmetatable({} :: {
	x: number, y: number, zoom: number,
	target: any?, smoothing: number,
	_shake_time: number, _shake_duration: number, _shake_strength: number,
	_shake_x: number, _shake_y: number,
}, Camera))

function Camera.new(x: number?, y: number?, zoom: number?): Camera
	assert((zoom or 1) > 0, "camera zoom must be positive")
	return setmetatable({
		x = x or 0, y = y or 0, zoom = zoom or 1,
		target = nil, smoothing = 0,
		_shake_time = 0, _shake_duration = 0, _shake_strength = 0,
		_shake_x = 0, _shake_y = 0,
	}, Camera)
end

function Camera.set(self: Camera, x: number, y: number, zoom: number?): Camera
	self.x, self.y = x, y
	if zoom ~= nil then
		assert(zoom > 0, "camera zoom must be positive")
		self.zoom = zoom
	end
	return self
end

function Camera.follow(self: Camera, target: any?, smoothing: number?): Camera
	self.target = target
	self.smoothing = math.max(0, smoothing or 0)
	return self
end

function Camera.shake(self: Camera, duration: number, strength: number): Camera
	self._shake_duration = math.max(0, duration)
	self._shake_time = self._shake_duration
	self._shake_strength = math.max(0, strength)
	return self
end

function Camera.update(self: Camera, dt: number)
	if self.target then
		local target = self.target
		local tx, ty = target.x or self.x, target.y or self.y
		local k = if self.smoothing <= 0 then 1 else 1 - math.exp(-self.smoothing * dt)
		self.x += (tx - self.x) * k
		self.y += (ty - self.y) * k
	end
	if self._shake_time > 0 then
		self._shake_time = math.max(0, self._shake_time - dt)
		local fade = if self._shake_duration > 0 then self._shake_time / self._shake_duration else 0
		local strength = self._shake_strength * fade
		self._shake_x = (math.random() * 2 - 1) * strength
		self._shake_y = (math.random() * 2 - 1) * strength
	else
		self._shake_x, self._shake_y = 0, 0
	end
end

function Camera.apply(self: Camera)
	gfx.camera(self.x + self._shake_x, self.y + self._shake_y, self.zoom)
end

function Camera.reset(_self: Camera)
	gfx.camera_reset()
end

function Camera.screen_to_world(_self: Camera, x: number, y: number): (number, number)
	return gfx.screen_to_world(x, y)
end

return Camera
