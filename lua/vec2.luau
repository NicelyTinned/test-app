--!strict
-- Small allocation-friendly 2D vector type. Components are public x/y numbers.

export type Vec2 = {
	x: number,
	y: number,
	clone: (self: Vec2) -> Vec2,
	length: (self: Vec2) -> number,
	length_squared: (self: Vec2) -> number,
	normalized: (self: Vec2) -> Vec2,
	dot: (self: Vec2, other: Vec2) -> number,
	distance: (self: Vec2, other: Vec2) -> number,
	lerp: (self: Vec2, other: Vec2, t: number) -> Vec2,
	rotate: (self: Vec2, degrees: number) -> Vec2,
	unpack: (self: Vec2) -> (number, number),
}

local Vec2 = {}
local mt = {}
mt.__index = mt

function Vec2.new(x: number?, y: number?): Vec2
	return setmetatable({ x = x or 0, y = y or 0 }, mt) :: any
end

function Vec2.from_angle(degrees: number, length: number?): Vec2
	local r = math.rad(degrees)
	local n = length or 1
	return Vec2.new(math.cos(r) * n, math.sin(r) * n)
end

function Vec2.clone(v: Vec2): Vec2
	return Vec2.new(v.x, v.y)
end

function Vec2.zero(): Vec2 return Vec2.new(0, 0) end
function Vec2.one(): Vec2 return Vec2.new(1, 1) end

function mt:clone(): Vec2 return Vec2.clone(self) end
function mt:length(): number return math.sqrt(self.x * self.x + self.y * self.y) end
function mt:length_squared(): number return self.x * self.x + self.y * self.y end
function mt:normalized(): Vec2
	local n = self:length()
	if n == 0 then return Vec2.zero() end
	return Vec2.new(self.x / n, self.y / n)
end
function mt:dot(other: Vec2): number return self.x * other.x + self.y * other.y end
function mt:distance(other: Vec2): number
	local x, y = self.x - other.x, self.y - other.y
	return math.sqrt(x * x + y * y)
end
function mt:lerp(other: Vec2, t: number): Vec2
	return Vec2.new(self.x + (other.x - self.x) * t, self.y + (other.y - self.y) * t)
end
function mt:rotate(degrees: number): Vec2
	local r = math.rad(degrees)
	local c = math.cos(r)
	local s = math.sin(r)
	return Vec2.new(self.x * c - self.y * s, self.x * s + self.y * c)
end
function mt:unpack(): (number, number) return self.x, self.y end
function mt:__tostring(): string return `Vec2({self.x}, {self.y})` end

mt.__add = function(a: Vec2, b: Vec2) return Vec2.new(a.x + b.x, a.y + b.y) end
mt.__sub = function(a: Vec2, b: Vec2) return Vec2.new(a.x - b.x, a.y - b.y) end
mt.__unm = function(a: Vec2) return Vec2.new(-a.x, -a.y) end
mt.__mul = function(a: any, b: any)
	if type(a) == "number" then return Vec2.new(a * b.x, a * b.y) end
	if type(b) == "number" then return Vec2.new(a.x * b, a.y * b) end
	error("Vec2 multiplication expects a scalar", 2)
end
mt.__div = function(a: Vec2, b: number) return Vec2.new(a.x / b, a.y / b) end
mt.__eq = function(a: Vec2, b: Vec2) return a.x == b.x and a.y == b.y end

return Vec2
