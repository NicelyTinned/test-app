--!strict
-- Sprite sheets (a texture cut into a grid of equal frames) and animation.
--
--   local tex = gfx.image("hero.png", "nearest")
--   local sheet = Sheet.new(tex, 16, 16)          -- 16x16 frames
--   sheet:draw(frame, x, y, 64, 64)               -- frame index is 0-based
--   sheet:draw(sheet:frame_at(time.now(), 8, 0, 4), x, y)   -- stateless: 8 fps, frames 0..3
--   sheet:draw(frame, x, y, 64, 64, nil, nil, true)   -- 8th arg: mirror horizontally (9th: vertically)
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
	assert(fps > 0 and count > 0, "frame_at: fps and count must be positive")
	return first + math.floor(t * fps) % count
end

-- `flip_x` / `flip_y` mirror the frame (done by swapping UVs: free on the GPU).
-- The flip is applied before `rot`, so a mirrored sprite still rotates about its centre.
function Sheet.draw(
	self: Sheet, i: number, x: number, y: number, w: number?, h: number?,
	color: number?, rot: number?, flip_x: boolean?, flip_y: boolean?
)
	local u0, v0, u1, v1 = self:uv(i)
	if flip_x then u0, u1 = u1, u0 end
	if flip_y then v0, v1 = v1, v0 end
	gfx.sprite(self.tex, x, y, w or self.fw, h or self.fh, color, rot, u0, v0, u1, v1)
end

export type Anim = {
	frames: { number }, fps: number, loop: boolean, pingpong: boolean,
	time: number, frame: number, done: boolean, playing: boolean,
	update: (self: Anim, dt: number) -> (), reset: (self: Anim) -> (),
	play: (self: Anim) -> (), pause: (self: Anim) -> (), stop: (self: Anim) -> (),
	set_fps: (self: Anim, fps: number) -> (),
	draw: (self: Anim, sheet: Sheet, x: number, y: number, w: number?, h: number?, color: number?, rot: number?, flip_x: boolean?, flip_y: boolean?) -> (),
}

local Anim = {}
Anim.__index = Anim

function Sheet.anim(frames: { number }, fps: number, loop: boolean?, pingpong: boolean?): Anim
	assert(#frames > 0, "animation requires at least one frame")
	assert(fps > 0, "animation fps must be positive")
	local a: Anim = {
		frames = table.clone(frames), fps = fps, loop = loop ~= false, pingpong = pingpong == true,
		time = 0, frame = frames[1], done = false, playing = true,
	}
	return setmetatable(a :: any, Anim) :: any
end

function Anim.update(self: Anim, dt: number)
	if self.done or not self.playing then return end
	self.time += math.max(0, dt) * self.fps
	local n = #self.frames
	if self.pingpong and n > 1 then
		local span = n * 2 - 2
		local position = math.floor(self.time)
		if not self.loop and position >= span then
			position = span
			self.done = true
			self.playing = false
		elseif self.loop then
			self.time %= span
			position = math.floor(self.time)
		end
		local index = if position < n then position else span - position
		self.frame = self.frames[index + 1]
		return
	end
	local position = math.floor(self.time)
	if position >= n then
		if self.loop then
			self.time %= n
			position = math.floor(self.time)
		else
			position = n - 1
			self.done = true
			self.playing = false
		end
	end
	self.frame = self.frames[position + 1]
end

function Anim.reset(self: Anim)
	self.time = 0
	self.done = false
	self.playing = true
	self.frame = self.frames[1]
end

function Anim.play(self: Anim)
	if self.done then self:reset() else self.playing = true end
end

function Anim.pause(self: Anim) self.playing = false end
function Anim.stop(self: Anim)
	self.playing = false
	self.time = 0
	self.done = false
	self.frame = self.frames[1]
end
function Anim.set_fps(self: Anim, fps: number)
	assert(fps > 0, "animation fps must be positive")
	self.fps = fps
end
function Anim.draw(
	self: Anim, sheet: Sheet, x: number, y: number, w: number?, h: number?,
	color: number?, rot: number?, flip_x: boolean?, flip_y: boolean?
)
	sheet:draw(self.frame, x, y, w, h, color, rot, flip_x, flip_y)
end

return Sheet
