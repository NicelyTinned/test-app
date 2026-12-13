--!strict
-- CPU particle emitter drawn with existing gfx primitives. No audio/compute/GPU simulation.

local Color = require("@engine/color")

local Particles = {}
Particles.__index = Particles

export type Particle = {
	x: number, y: number, vx: number, vy: number,
	life: number, max_life: number, size: number, size_end: number,
	color: number, color_end: number, gravity: number, drag: number,
	rotation: number, spin: number, shape: string,
}

export type Options = {
	min_speed: number?, max_speed: number?, angle: number?, spread: number?,
	life: number?, life_variance: number?, size: number?, size_end: number?,
	color: number?, color_end: number?, gravity: number?, drag: number?,
	shape: string?, rotation: number?, spin: number?,
}

export type Emitter = typeof(setmetatable({} :: { particles: { Particle }, defaults: Options, max_particles: number }, Particles))

function Particles.new(defaults: Options?, max_particles: number?): Emitter
	return setmetatable({ particles = {}, defaults = defaults or {}, max_particles = max_particles or 2000 }, Particles)
end

local function pick(options: any, defaults: any, key: string, fallback: any): any
	local value = options[key]
	if value == nil then value = defaults[key] end
	if value == nil then value = fallback end
	return value
end

function Particles.emit(self: Emitter, x: number, y: number, count: number?, options: Options?)
	local opts = options or {}
	local d = self.defaults
	local n = math.max(0, math.floor(count or 1))
	local particles = self.particles
	for _ = 1, n do
		if #particles >= self.max_particles then break end
		local angle = math.rad(pick(opts, d, "angle", -90) + (math.random() * 2 - 1) * pick(opts, d, "spread", 180))
		local speed = pick(opts, d, "min_speed", 30)
		local max_speed = pick(opts, d, "max_speed", speed)
		speed = speed + math.random() * (max_speed - speed)
		local base_life = pick(opts, d, "life", 0.6)
		local variance = pick(opts, d, "life_variance", 0)
		local life = math.max(0.01, base_life + (math.random() * 2 - 1) * variance)
		particles[#particles + 1] = {
			x = x, y = y, vx = math.cos(angle) * speed, vy = math.sin(angle) * speed,
			life = life, max_life = life,
			size = pick(opts, d, "size", 4), size_end = pick(opts, d, "size_end", 0),
			color = pick(opts, d, "color", Color.WHITE), color_end = pick(opts, d, "color_end", Color.TRANSPARENT),
			gravity = pick(opts, d, "gravity", 0), drag = pick(opts, d, "drag", 0),
			rotation = pick(opts, d, "rotation", 0), spin = pick(opts, d, "spin", 0),
			shape = pick(opts, d, "shape", "circle"),
		}
	end
end

function Particles.burst(self: Emitter, x: number, y: number, count: number?, options: Options?)
	self:emit(x, y, count or 12, options)
end

function Particles.update(self: Emitter, dt: number)
	local list, write = self.particles, 0
	for i = 1, #list do
		local p = list[i]
		p.life -= dt
		if p.life > 0 then
			p.vy += p.gravity * dt
			local drag = math.max(0, 1 - p.drag * dt)
			p.vx *= drag
			p.vy *= drag
			p.x += p.vx * dt
			p.y += p.vy * dt
			p.rotation += p.spin * dt
			write += 1
			list[write] = p
		end
	end
	for i = write + 1, #list do list[i] = nil end
end

function Particles.draw(self: Emitter)
	for _, p in self.particles do
		local t = 1 - p.life / p.max_life
		local size = p.size + (p.size_end - p.size) * t
		local color = Color.lerp(p.color, p.color_end, t)
		if p.shape == "rect" then
			gfx.rect(p.x - size * 0.5, p.y - size * 0.5, size, size, color, p.rotation)
		else
			gfx.circle(p.x, p.y, math.max(0, size * 0.5), color)
		end
	end
end

function Particles.clear(self: Emitter)
	table.clear(self.particles)
end

function Particles.count(self: Emitter): number return #self.particles end

return Particles
