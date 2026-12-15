--!strict
-- A software framebuffer: a CPU-side RGBA surface you draw into pixel by pixel
-- (raycasters, emulators, plasma effects, pixel-art tools) which is uploaded to
-- the GPU when presented. Colours are 0xRRGGBBAA, like the rest of the engine.
--
--   local fb = Framebuffer.new(160, 90)
--   fb:clear(0x000000ff)
--   fb:set(10, 10, 0xff0000ff)
--   fb:line(0, 0, 159, 89, 0xffffffff)
--   fb:present(0, 0, 640, 360)       -- uploads (if changed) and draws it scaled up
--
-- For maximum speed, write straight into `fb.buffer` with `buffer.writeu32` using
-- `Framebuffer.pack(color)` values, then call `fb:mark_dirty()`.

local Framebuffer = {}
Framebuffer.__index = Framebuffer

export type Framebuffer = typeof(setmetatable(
	{} :: { w: number, h: number, buffer: buffer, texture: number, _dirty: boolean },
	Framebuffer
))

-- 0xRRGGBBAA -> the little-endian u32 whose bytes are R, G, B, A in memory.
function Framebuffer.pack(color: number): number
	return bit32.byteswap(color)
end

function Framebuffer.unpack(raw: number): number
	return bit32.byteswap(raw)
end

function Framebuffer.new(w: number, h: number, filter: string?): Framebuffer
	assert(w >= 1 and h >= 1 and w % 1 == 0 and h % 1 == 0, "framebuffer size must be positive integers")
	return setmetatable({
		w = w,
		h = h,
		buffer = buffer.create(w * h * 4),
		texture = gfx.texture(w, h, filter or "nearest"),
		_dirty = true,
	}, Framebuffer)
end

function Framebuffer.mark_dirty(self: Framebuffer)
	self._dirty = true
end

function Framebuffer.clear(self: Framebuffer, color: number?)
	local raw = Framebuffer.pack(color or 0x000000ff)
	local buf = self.buffer
	for i = 0, self.w * self.h * 4 - 4, 4 do
		buffer.writeu32(buf, i, raw)
	end
	self._dirty = true
end

function Framebuffer.set(self: Framebuffer, x: number, y: number, color: number)
	x, y = math.floor(x), math.floor(y)
	if x < 0 or y < 0 or x >= self.w or y >= self.h then
		return
	end
	buffer.writeu32(self.buffer, (y * self.w + x) * 4, Framebuffer.pack(color))
	self._dirty = true
end

function Framebuffer.get(self: Framebuffer, x: number, y: number): number
	x, y = math.floor(x), math.floor(y)
	if x < 0 or y < 0 or x >= self.w or y >= self.h then
		return 0
	end
	return Framebuffer.unpack(buffer.readu32(self.buffer, (y * self.w + x) * 4))
end

function Framebuffer.rect(self: Framebuffer, x: number, y: number, w: number, h: number, color: number)
	local x0, y0 = math.max(0, math.floor(x)), math.max(0, math.floor(y))
	local x1, y1 = math.min(self.w, math.floor(x + w)), math.min(self.h, math.floor(y + h))
	local raw = Framebuffer.pack(color)
	local buf, stride = self.buffer, self.w
	for py = y0, y1 - 1 do
		local row = py * stride
		for px = x0, x1 - 1 do
			buffer.writeu32(buf, (row + px) * 4, raw)
		end
	end
	self._dirty = true
end

-- Bresenham line.
function Framebuffer.line(self: Framebuffer, x0: number, y0: number, x1: number, y1: number, color: number)
	x0, y0, x1, y1 = math.floor(x0), math.floor(y0), math.floor(x1), math.floor(y1)
	local dx, dy = math.abs(x1 - x0), -math.abs(y1 - y0)
	local sx = if x0 < x1 then 1 else -1
	local sy = if y0 < y1 then 1 else -1
	local err = dx + dy
	while true do
		self:set(x0, y0, color)
		if x0 == x1 and y0 == y1 then
			break
		end
		local e2 = 2 * err
		if e2 >= dy then
			err += dy
			x0 += sx
		end
		if e2 <= dx then
			err += dx
			y0 += sy
		end
	end
end

-- Uploads pending changes and draws the framebuffer scaled to (w, h).
function Framebuffer.present(self: Framebuffer, x: number, y: number, w: number?, h: number?, color: number?)
	if self._dirty then
		gfx.update_texture(self.texture, self.buffer)
		self._dirty = false
	end
	gfx.sprite(self.texture, x, y, w or self.w, h or self.h, color)
end

return Framebuffer
