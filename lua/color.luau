--!strict
-- Packed 0xRRGGBBAA colors, matching gfx.rgba / gfx.hsv.

local Color = {}
Color.WHITE = 0xffffffff
Color.BLACK = 0x000000ff
Color.RED = 0xff0000ff
Color.GREEN = 0x00ff00ff
Color.BLUE = 0x0000ffff
Color.YELLOW = 0xffff00ff
Color.CYAN = 0x00ffffff
Color.MAGENTA = 0xff00ffff
Color.TRANSPARENT = 0x00000000

local function byte(v: number): number
	return math.floor(math.max(0, math.min(255, v)) + 0.5)
end

function Color.rgba(r: number, g: number, b: number, a: number?): number
	return ((byte(r) * 0x1000000) + (byte(g) * 0x10000) + (byte(b) * 0x100) + byte(a or 255))
end

function Color.rgb(r: number, g: number, b: number): number
	return Color.rgba(r, g, b, 255)
end

function Color.hsv(h: number, s: number, v: number, a: number?): number
	local hh = (h % 1) * 6
	local ss, vv = math.max(0, math.min(1, s)), math.max(0, math.min(1, v))
	local i, f = math.floor(hh), hh - math.floor(hh)
	local p, q, t = vv * (1 - ss), vv * (1 - ss * f), vv * (1 - ss * (1 - f))
	local r, g, b
	if i % 6 == 0 then r, g, b = vv, t, p
	elseif i % 6 == 1 then r, g, b = q, vv, p
	elseif i % 6 == 2 then r, g, b = p, vv, t
	elseif i % 6 == 3 then r, g, b = p, q, vv
	elseif i % 6 == 4 then r, g, b = t, p, vv
	else r, g, b = vv, p, q end
	return Color.rgba(r * 255, g * 255, b * 255, (a == nil and 1 or math.max(0, math.min(1, a))) * 255)
end

function Color.unpack(c: number): (number, number, number, number)
	local n = math.floor(c) % 0x100000000
	return math.floor(n / 0x1000000) % 256, math.floor(n / 0x10000) % 256, math.floor(n / 0x100) % 256, n % 256
end

function Color.with_alpha(c: number, alpha: number): number
	local r, g, b = Color.unpack(c)
	return Color.rgba(r, g, b, alpha <= 1 and alpha * 255 or alpha)
end

function Color.lerp(a: number, b: number, t: number): number
	local ar, ag, ab, aa = Color.unpack(a)
	local br, bg, bb, ba = Color.unpack(b)
	local k = math.max(0, math.min(1, t))
	return Color.rgba(ar + (br - ar) * k, ag + (bg - ag) * k, ab + (bb - ab) * k, aa + (ba - aa) * k)
end

return Color
