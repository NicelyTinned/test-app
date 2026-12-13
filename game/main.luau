--!strict
-- Demo game for tiny-engine: bouncing balls, an animated sprite, touch UI.
-- Tap/click and hold to spawn balls. Buttons switch the draw path so you can
-- compare per-call shapes, per-call sprites and the buffer fast path.

local Scene = require("@engine/scene")
local Timers = require("@engine/timer")
local Tween = require("@engine/tween")
local Sheet = require("@engine/sheet")

engine.config({ title = "tiny-engine demo", width = 960, height = 540 })

local world = Scene.new()
local timers = Timers.new()
local tweens = Tween.new()

local W, H = 960, 540
local slime_tex, slime_sheet
local slime = { x = 0, y = 0, scale = 4, anim = Sheet.anim({ 0, 1, 2, 3 }, 6) }

local MODES = { "circles", "sprites", "batch" }
local mode = 1
local spawning: { x: number, y: number }? = nil
local toast = { text = "", alpha = 0 }

-- Reused every frame by the batch path: no per-frame allocation.
local BATCH_STRIDE = 40
local batch_buf = buffer.create(BATCH_STRIDE * 64)

type Button = { x: number, y: number, w: number, h: number, label: string, on_tap: () -> () }
local buttons: { Button } = {}

local function say(text: string)
	toast.text = text
	toast.alpha = 1
	tweens:to(toast, { alpha = 0 }, 1.2, "in_quad")
end

local function spawn_ball(x: number, y: number)
	local r = 3 + math.random() * 5
	world:spawn({
		x = x,
		y = y,
		vx = (math.random() - 0.5) * 400,
		vy = -math.random() * 300,
		r = r,
		color = gfx.hsv(math.random(), 0.65, 1),
		tags = { "ball" },
		update = function(self, dt)
			self.vy += 900 * dt
			self.x += self.vx * dt
			self.y += self.vy * dt
			if self.y > H - self.r then
				self.y = H - self.r
				self.vy = -self.vy * 0.82
			end
			if self.x < self.r then
				self.x = self.r
				self.vx = -self.vx
			elseif self.x > W - self.r then
				self.x = W - self.r
				self.vx = -self.vx
			end
		end,
		draw = function(self)
			if mode == 1 then
				gfx.circle(self.x, self.y, self.r, self.color)
			elseif mode == 2 then
				gfx.sprite(slime_tex, self.x - self.r, self.y - self.r, self.r * 2, self.r * 2, self.color, 0, 0, 0, 0.25, 1)
			end
		end,
	})
end

local function layout()
	W, H = gfx.size()
	local bw, bh, gap = 120, 36, 8
	local x = 10
	for _, b in buttons do
		b.w, b.h = bw, bh
		b.x, b.y = x, H - bh - 10
		x += bw + gap
	end
	slime.x, slime.y = W * 0.5 - 32, H * 0.5 - 32
end

local function draw_batch()
	local balls = world:tagged("ball")
	local n = #balls
	if buffer.len(batch_buf) < n * BATCH_STRIDE then
		batch_buf = buffer.create(math.max(n, 2 * buffer.len(batch_buf) // BATCH_STRIDE) * BATCH_STRIDE)
	end
	local count = 0
	local buf = batch_buf
	for i = 1, n do
		local b = balls[i]
		if not b.dead then
			local off = count * BATCH_STRIDE
			local r = b.r
			buffer.writef32(buf, off, b.x - r)
			buffer.writef32(buf, off + 4, b.y - r)
			buffer.writef32(buf, off + 8, r * 2)
			buffer.writef32(buf, off + 12, r * 2)
			buffer.writef32(buf, off + 16, 0)
			buffer.writef32(buf, off + 20, 0)
			buffer.writef32(buf, off + 24, 0)
			buffer.writef32(buf, off + 28, 0.25)
			buffer.writef32(buf, off + 32, 1)
			buffer.writeu32(buf, off + 36, b.color)
			count += 1
		end
	end
	gfx.batch(slime_tex, buf, count)
end

local function button(label: string, on_tap: () -> ())
	table.insert(buttons, { x = 0, y = 0, w = 0, h = 0, label = label, on_tap = on_tap })
end

local game = {}

function game.load()
	local tex = gfx.image("slime.png", "nearest")
	slime_tex = tex
	slime_sheet = Sheet.new(tex, 16, 16)
	gfx.clear(0x14161cff)

	button("+1000", function()
		for _ = 1, 1000 do
			spawn_ball(math.random() * W, math.random() * H * 0.5)
		end
		say("spawned 1000")
	end)
	button("clear", function()
		world:clear()
		say("cleared")
	end)
	button("mode", function()
		mode = mode % #MODES + 1
		say("draw mode: " .. MODES[mode])
	end)
	layout()
	say("tap to spawn")
end

function game.resize()
	layout()
end

function game.pointer(phase: string, _id: number, x: number, y: number)
	if phase == "down" then
		for _, b in buttons do
			if x >= b.x and x <= b.x + b.w and y >= b.y and y <= b.y + b.h then
				b.on_tap()
				return
			end
		end
		spawning = { x = x, y = y }
	elseif phase == "move" then
		if spawning then
			spawning.x, spawning.y = x, y
		end
	else
		spawning = nil
	end
end

function game.key(name: string, down: boolean)
	if down and name == "escape" then
		engine.quit()
	elseif down and name == "m" then
		mode = mode % #MODES + 1
	end
end

function game.update(dt: number)
	if spawning then
		for _ = 1, 8 do
			spawn_ball(spawning.x + (math.random() - 0.5) * 12, spawning.y)
		end
	end
	world:update(dt)
	timers:update(dt)
	tweens:update(dt)
	slime.anim:update(dt)
	slime.x = W * 0.5 - 32 + math.sin(time.now() * 0.8) * (W * 0.3)
end

function game.draw()
	-- Sky gradient from a few translucent bands (no textures needed).
	for i = 0, 5 do
		gfx.rect(0, i * H / 6, W, H / 6 + 1, gfx.rgba(30 + i * 6, 34 + i * 7, 60 + i * 10))
	end
	gfx.ring(W - 60, 60, 36, 6, 0xffd24aff)

	if mode == 3 then
		draw_batch()
	else
		world:draw()
	end

	slime_sheet:draw(slime.anim.frame, slime.x, slime.y + 40, 64, 64)
	gfx.line(10, H - 56, W - 10, H - 56, 2, 0xffffff30)

	for _, b in buttons do
		gfx.rrect(b.x, b.y, b.w, b.h, 8, 0x3a4260ff)
		local tw, th = gfx.measure(b.label, 16)
		gfx.text(b.label, b.x + (b.w - tw) / 2, b.y + (b.h - th) / 2, 16, 0xffffffff)
	end

	local inst, batches, culled = gfx.stats()
	gfx.text(
		string.format(
			"%d fps | %d balls | %s | %d quads, %d batches | lua %.0f KiB",
			time.fps(),
			world:count(),
			MODES[mode],
			inst,
			batches,
			collectgarbage("count")
		),
		10,
		10,
		8,
		0xffffffff
	)
	if toast.alpha > 0.01 then
		local tw = gfx.measure(toast.text, 24)
		gfx.text(toast.text, (W - tw) / 2, 50, 24, gfx.rgba(255, 255, 255, toast.alpha * 255))
	end
end

return game
