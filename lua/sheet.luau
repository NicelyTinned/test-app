--!strict
-- Sprite sheets (a texture cut into a grid of equal frames) and animation.
--
--   local tex = gfx.image("hero.png", "nearest")
--   local sheet = Sheet.new(tex, 16, 16)          -- 16x16 frames
--   sheet:draw(frame, x, y, 64, 64)               -- frame index is 0-based
--   sheet:draw(sheet:frame_at(time.now(), 8, 0, 4), x, y)   -- stateless: 8 fps, frames 0..3
--   local walk = Sheet.anim({ 0, 1, 2, 3 }, 8)    -- stateful: update(dt), .frame

local Sheet = {}
Sheet.__index = Sheet

export type Sheet = typeof(setmetatable(
	{} :: { tex: number, fw: number, fh: number, cols: number, rows: number, count: number, tw: number, th: number },
	Sheet
))

function Sheet.new(tex: number, frame_w: number, frame_h: number): Sheet
	assert(frame_w > 0 and frame_h > 0, "frame size must be positive")
	local tw, th = gfx.texture_size(tex)
	local cols = tw // frame_w
	local rows = th // frame_h
	if cols < 1 or rows < 1 then
		error(`frame {frame_w}x{frame_h} does not fit in a {tw}x{th} texture`, 2)
	end
	return setmetatable(
		{ tex = tex, tw = tw, th = th, fw = frame_w, fh = frame_h, cols = cols, rows = rows, count = cols * rows },
		Sheet
	)
end

-- UV rectangle (u0, v0, u1, v1) of 0-based frame `i`. Indices wrap.
function Sheet.uv(self: Sheet, i: number): (number, number, number, number)
	i %= self.count
	local col = i % self.cols
	local row = i // self.cols
	return col * self.fw / self.tw, row * self.fh / self.th, (col + 1) * self.fw / self.tw, (row + 1) * self.fh / self.th
end

-- Looping frame number at `t` seconds: `count` frames starting at `first`.
function Sheet.frame_at(_self: Sheet, t: number, fps: number, first: number, count: number): number
	return first + math.floor(t * fps) % count
end

function Sheet.draw(self: Sheet, i: number, x: number, y: number, w: number?, h: number?, color: number?, rot: number?)
	local u0, v0, u1, v1 = self:uv(i)
	gfx.sprite(self.tex, x, y, w or self.fw, h or self.fh, color, rot, u0, v0, u1, v1)
end

export type Anim = { frames: { number }, fps: number, loop: boolean, time: number, frame: number, done: boolean }

local Anim = {}
Anim.__index = Anim

function Sheet.anim(frames: { number }, fps: number, loop: boolean?): Anim
	local a: Anim = { frames = frames, fps = fps, loop = loop ~= false, time = 0, frame = frames[1], done = false }
	return setmetatable(a :: any, Anim) :: any
end

function Anim.update(self: Anim, dt: number)
	if self.done then
		return
	end
	self.time += dt * self.fps
	local n = #self.frames
	local i = math.floor(self.time)
	if i >= n then
		if self.loop then
			self.time %= n
			i = math.floor(self.time)
		else
			i = n - 1
			self.done = true
		end
	end
	self.frame = self.frames[i + 1]
end

function Anim.reset(self: Anim)
	self.time = 0
	self.done = false
	self.frame = self.frames[1]
end

return Sheet
