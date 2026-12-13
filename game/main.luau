--!strict
-- Simple touch-joystick platformer for the supplied @engine game kit.
-- Entry points: the host should call update(dt) and draw() each frame.

local Assets = require("@engine/assets")
local Sheet = require("@engine/sheet")
local Collision = require("@engine/collision")
local InputMap = require("@engine/input_map")

-- -----------------------------------------------------------------------------
-- CONFIG: edit these if your game window or sprite frame size is different.
-- Each PNG is a sprite sheet. Frames are cut from it in a regular grid.
-- -----------------------------------------------------------------------------
local SCREEN_W = 960
local SCREEN_H = 540

local FRAME_W = 32 -- Width of one frame inside each player PNG
local FRAME_H = 32 -- Height of one frame inside each player PNG
local DRAW_W = 64  -- On-screen character width
local DRAW_H = 64  -- On-screen character height

local WALK_SPEED = 230
local GRAVITY = 1700
local MAX_FALL_SPEED = 950
local WALK_FPS = 5
local IDLE_FPS = 3

-- Touch joystick position and reach (screen coordinates).
local JOY_X = 112
local JOY_Y = 438
local JOY_RADIUS = 72
local JOY_TRAVEL = 39
local JOY_DEADZONE = 0.18

-- -----------------------------------------------------------------------------
-- Assets: the bracketed names in your message mean four separate files:
-- player_idle_left.png, player_idle_right.png, player_move_left.png,
-- player_move_right.png.
-- -----------------------------------------------------------------------------
local assets = Assets.new()

local sprites: { [string]: any } = {
	idle_left = assets:sheet("spr/player_idle_left.png", FRAME_W, FRAME_H, "nearest"),
	idle_right = assets:sheet("spr/player_idle_right.png", FRAME_W, FRAME_H, "nearest"),
	move_left = assets:sheet("spr/player_move_left.png", FRAME_W, FRAME_H, "nearest"),
	move_right = assets:sheet("spr/player_move_right.png", FRAME_W, FRAME_H, "nearest"),
}

local function make_animation(sheet: any, fps: number): any
	local frames = table.create(sheet.count)
	for i = 0, sheet.count - 1 do
		frames[i + 1] = i -- The kit uses 0-based frame numbers.
	end
	return Sheet.anim(frames, fps, true)
end

local animations: { [string]: any } = {
	idle_left = make_animation(sprites.idle_left, IDLE_FPS),
	idle_right = make_animation(sprites.idle_right, IDLE_FPS),
	move_left = make_animation(sprites.move_left, WALK_FPS),
	move_right = make_animation(sprites.move_right, WALK_FPS),
}

-- Keyboard controls are included for desktop testing; touch joystick is primary.
local keys = InputMap.new()
keys:bind("left", { "a", "left" })
keys:bind("right", { "d", "right" })

-- Platforms are rectangles with top-left coordinates. The level descends from
-- left to right, so it remains playable without a jump button or jump sprites.
local platforms = {
	{ x = 0,   y = 350, w = 260, h = 22, solid = true },
	{ x = 295, y = 392, w = 225, h = 22, solid = true },
	{ x = 555, y = 434, w = 225, h = 22, solid = true },
	{ x = 0,   y = 506, w = SCREEN_W, h = 34, solid = true },
	-- Invisible side boundaries keep the player on this starter screen.
	{ x = -24, y = -200, w = 24, h = 900, solid = true },
	{ x = SCREEN_W, y = -200, w = 24, h = 900, solid = true },
}

local PLAYER_W = 27
local PLAYER_H = 44
local SPAWN_X = 72
local SPAWN_Y = 350 - PLAYER_H

local player: any = {
	x = SPAWN_X,
	y = SPAWN_Y,
	w = PLAYER_W,
	h = PLAYER_H,
	vx = 0,
	vy = 0,
	grounded = false,
	facing = "right",
}

local active_animation_key: string = "idle_right"
local active_animation: any = animations[active_animation_key]
local joystick_pointer: number? = nil
local joystick_axis = 0

local function clamp(value: number, low: number, high: number): number
	return math.max(low, math.min(high, value))
end

local function point_in_joystick(px: number, py: number): boolean
	local dx, dy = px - JOY_X, py - JOY_Y
	return dx * dx + dy * dy <= (JOY_RADIUS * 1.35) ^ 2
end

-- Uses the kit's pointer list for a held touch. Once a touch starts on the
-- joystick it can be dragged left/right until that pointer disappears.
local function read_joystick(): number
	local count = input.pointer_count()

	if joystick_pointer ~= nil then
		if joystick_pointer <= count then
			local px, py = input.pointer(joystick_pointer)
			if px ~= nil and py ~= nil then
				local value = clamp((px - JOY_X) / JOY_TRAVEL, -1, 1)
				if math.abs(value) < JOY_DEADZONE then value = 0 end
				return value
			end
		end
		joystick_pointer = nil
	end

	for i = 1, count do
		local px, py = input.pointer(i)
		if px ~= nil and py ~= nil and point_in_joystick(px, py) then
			joystick_pointer = i
			local value = clamp((px - JOY_X) / JOY_TRAVEL, -1, 1)
			if math.abs(value) < JOY_DEADZONE then value = 0 end
			return value
		end
	end

	return 0
end

local function set_animation(key: string)
	if active_animation_key ~= key then
		active_animation_key = key
		active_animation = animations[key]
		active_animation:reset()
	end
end

function update(dt: number)
	-- Avoid a huge physics step if the app briefly stalls or is backgrounded.
	dt = clamp(dt, 0, 1 / 20)

	local keyboard_axis = keys:axis("left", "right")
	local touch_axis = read_joystick()
	local move_axis = if keyboard_axis ~= 0 then keyboard_axis else touch_axis
	joystick_axis = touch_axis

	if move_axis < -0.05 then
		player.facing = "left"
	elseif move_axis > 0.05 then
		player.facing = "right"
	end

	player.vx = move_axis * WALK_SPEED
	player.vy = math.min(player.vy + GRAVITY * dt, MAX_FALL_SPEED)

	local hit_x, hit_y = Collision.move_and_collide(
		player,
		player.vx * dt,
		player.vy * dt,
		platforms
	)

	if hit_x then player.vx = 0 end
	if hit_y then
		if player.vy > 0 then player.grounded = true end
		player.vy = 0
	else
		player.grounded = false
	end

	local moving = math.abs(move_axis) > 0.05
	local animation_key = if moving then "move_" .. player.facing else "idle_" .. player.facing
	set_animation(animation_key)
	active_animation:update(dt)
end

local function draw_background()
	gfx.rect(0, 0, SCREEN_W, SCREEN_H, 0x17243aff)

	-- Soft distant scenery.
	gfx.circle(790, 92, 34, 0xffd78aff)
	gfx.circle(150, 278, 105, 0x243b59ff)
	gfx.circle(380, 296, 130, 0x203653ff)
	gfx.circle(710, 300, 150, 0x1e314eff)

	gfx.text("TINY TRAIL", 28, 24, 20, 0xf1f5ffff)
	gfx.text("Explore the platforms", 30, 50, 12, 0xaabbd1ff)
end

local function draw_platforms()
	for _, p in platforms do
		-- Skip the two invisible side boundaries.
		if p.x >= 0 then
			gfx.rrect(p.x, p.y, p.w, p.h, 5, 0x344b63ff)
			gfx.rect(p.x + 3, p.y + 2, p.w - 6, 4, 0x72d6b0ff)
		end
	end
end

local function draw_player()
	local draw_x = player.x + player.w * 0.5 - DRAW_W * 0.5
	local draw_y = player.y + player.h - DRAW_H
	active_animation:draw(
		sprites[active_animation_key],
		draw_x,
		draw_y,
		DRAW_W,
		DRAW_H
	)
end

local function draw_joystick()
	-- Base, direction hints, and thumb knob.
	gfx.circle(JOY_X, JOY_Y, JOY_RADIUS, 0x101827a8)
	gfx.circle(JOY_X, JOY_Y, JOY_RADIUS - 5, 0x35465eaa)
	gfx.text("L", JOY_X - 52, JOY_Y - 7, 17, 0xdce8f7ff)
	gfx.text("R", JOY_X + 39, JOY_Y - 7, 17, 0xdce8f7ff)
	gfx.circle(JOY_X + joystick_axis * JOY_TRAVEL, JOY_Y, 22, 0x8bd9c8ff)
	gfx.circle(JOY_X + joystick_axis * JOY_TRAVEL - 5, JOY_Y - 6, 6, 0xdfffffff)
	gfx.text("MOVE", JOY_X - 20, JOY_Y + 83, 11, 0xb9c8dcff)
end

function draw()
	draw_background()
	draw_platforms()
	draw_player()

	-- Screen-space controls and hints are drawn after the level.
	draw_joystick()
	gfx.text("A / D or arrows also work", 690, 488, 12, 0xb9c8dcff)
	gfx.text("NO JUMP BUTTON YET", 690, 508, 12, 0x91a3bcff)
end

-- Supports hosts that load this file as a module as well as hosts that call
-- the conventional global update(dt) and draw() callbacks.
return {
	update = update,
	draw = draw,
}
