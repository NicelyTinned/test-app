--!strict

engine.config({
    resolution = { 960, 540 },
})

local Sheet = require("@engine/sheet")
local Collision = require("@engine/collision")
local InputMap = require("@engine/input_map")

-- ============================================
-- CONFIGURATION
-- ============================================

local W, H = 960, 540

local IDLE_W, IDLE_H = 34, 36
local MOVE_W, MOVE_H = 41, 34
local FALL_W, FALL_H = 38, 46
local RISE_W, RISE_H = 48, 37

local SPRITE_SCALE = 2

local IDLE_FPS = 5
local MOVE_FPS = 10
local FALL_FPS = 7
local RISE_FPS = 7

local WALK_SPEED = 240
local GRAVITY = 1600
local MAX_FALL_SPEED = 950

-- Joystick
local JOY_X = 105
local JOY_Y = 438
local JOY_RADIUS = 62
local JOY_TRAVEL = 36
local JOY_DEADZONE = 0.15

-- ============================================
-- HELPERS
-- ============================================

local function clamp(v, min_v, max_v)
    return math.max(min_v, math.min(max_v, v))
end

local function make_frames(count)
    local frames = {}

    for i = 0, count - 1 do
        table.insert(frames, i)
    end

    return frames
end

-- ============================================
-- INPUT
-- ============================================

local keys = InputMap.new()

keys:bind("left", { "a", "left" })
keys:bind("right", { "d", "right" })

local joystick_pointer_id = nil
local joystick_axis = 0

local function joystick_contains(x, y)
    local dx = x - JOY_X
    local dy = y - JOY_Y

    local radius = JOY_RADIUS + 24

    return dx * dx + dy * dy <= radius * radius
end

local function update_joystick(x)
    local axis = clamp(
        (x - JOY_X) / JOY_TRAVEL,
        -1,
        1
    )

    if math.abs(axis) < JOY_DEADZONE then
        axis = 0
    end

    joystick_axis = axis
end

-- ============================================
-- SPRITES
-- ============================================

local idle_sheet
local move_sheet
local fall_sheet
local rise_sheet

local idle_anim
local move_anim
local fall_anim
local rise_anim

local active_sheet
local active_anim

local animation_type = "idle"

-- ============================================
-- PLAYER
-- ============================================

local PLAYER_W = 28
local PLAYER_H = 46

local player = {
    x = 75,
    y = 350 - PLAYER_H,

    w = PLAYER_W,
    h = PLAYER_H,

    vx = 0,
    vy = 0,

    grounded = true,
    facing_left = false,
}

-- ============================================
-- LEVEL
-- ============================================

local platforms = {
    {
        x = 0,
        y = 350,
        w = 260,
        h = 22,
        solid = true,
        visible = true,
    },

    {
        x = 295,
        y = 392,
        w = 225,
        h = 22,
        solid = true,
        visible = true,
    },

    {
        x = 555,
        y = 434,
        w = 225,
        h = 22,
        solid = true,
        visible = true,
    },

    {
        x = 0,
        y = 506,
        w = W,
        h = 34,
        solid = true,
        visible = true,
    },

    -- Invisible boundaries
    {
        x = -40,
        y = -100,
        w = 40,
        h = 800,
        solid = true,
    },

    {
        x = W,
        y = -100,
        w = 40,
        h = 800,
        solid = true,
    },
}

-- ============================================
-- ANIMATION SWITCHING
-- ============================================

local function set_animation(kind)
    if animation_type == kind then
        return
    end

    animation_type = kind

    if kind == "idle" then
        active_sheet = idle_sheet
        active_anim = idle_anim

    elseif kind == "move" then
        active_sheet = move_sheet
        active_anim = move_anim

    elseif kind == "fall" then
        active_sheet = fall_sheet
        active_anim = fall_anim

    elseif kind == "rise" then
        active_sheet = rise_sheet
        active_anim = rise_anim
    end

    active_anim:reset()
end

-- ============================================
-- GAME
-- ============================================

local game = {}

function game.load()
    -- Load textures
    local idle_tex = gfx.image(
        "spr/player_idle_right.png",
        "nearest"
    )

    local move_tex = gfx.image(
        "spr/player_move_right.png",
        "nearest"
    )

    local fall_tex = gfx.image(
        "spr/player_fall.png",
        "nearest"
    )

    local rise_tex = gfx.image(
        "spr/player_rise.png",
        "nearest"
    )

    -- Create sprite sheets
    idle_sheet = Sheet.new(
        idle_tex,
        IDLE_W,
        IDLE_H
    )

    move_sheet = Sheet.new(
        move_tex,
        MOVE_W,
        MOVE_H
    )

    fall_sheet = Sheet.new(
        fall_tex,
        FALL_W,
        FALL_H
    )

    rise_sheet = Sheet.new(
        rise_tex,
        RISE_W,
        RISE_H
    )

    -- Create animations
    idle_anim = Sheet.anim(
        make_frames(idle_sheet.count),
        IDLE_FPS
    )

    move_anim = Sheet.anim(
        make_frames(move_sheet.count),
        MOVE_FPS
    )

    -- Falling animation
    fall_anim = Sheet.anim(
        { 0, 1, 2, 1 },
        FALL_FPS
    )

    -- Rising animation
    rise_anim = Sheet.anim(
        { 0, 1, 2 },
        RISE_FPS
    )

    active_sheet = idle_sheet
    active_anim = idle_anim
    animation_type = "idle"
end

-- ============================================
-- TOUCH JOYSTICK
-- ============================================

function game.pointer(
    phase: string,
    id: number,
    x: number,
    y: number
)
    if phase == "down" then
        if joystick_pointer_id == nil
            and joystick_contains(x, y) then

            joystick_pointer_id = id
            update_joystick(x)
        end

    elseif phase == "move" then
        if id == joystick_pointer_id then
            update_joystick(x)
        end

    elseif phase == "up" or phase == "cancel" then
        if id == joystick_pointer_id then
            joystick_pointer_id = nil
            joystick_axis = 0
        end
    end
end

-- ============================================
-- UPDATE
-- ============================================

function game.update(dt: number)
    dt = clamp(dt, 0, 1 / 30)

    -- Get movement input
    local axis = keys:axis("left", "right")

    if axis == 0 then
        axis = joystick_axis
    end

    -- Facing direction
    if axis < -0.05 then
        player.facing_left = true
    elseif axis > 0.05 then
        player.facing_left = false
    end

    -- Horizontal movement
    player.vx = axis * WALK_SPEED

    -- Gravity
    player.vy = math.min(
        player.vy + GRAVITY * dt,
        MAX_FALL_SPEED
    )

    -- Collision
    local hit_x, hit_y = Collision.move_and_collide(
        player,
        player.vx * dt,
        player.vy * dt,
        platforms
    )

    if hit_x then
        player.vx = 0
    end

    if hit_y then
        player.grounded = player.vy > 0
        player.vy = 0
    else
        player.grounded = false
    end

    -- Animation selection
    local moving = math.abs(axis) > 0.05

    if not player.grounded then
        if player.vy < 0 then
            set_animation("rise")
        else
            set_animation("fall")
        end

    elseif moving then
        set_animation("move")

    else
        set_animation("idle")
    end

    -- Update animation
    active_anim:update(dt)
end

-- ============================================
-- BACKGROUND
-- ============================================

local function draw_background()
    gfx.clear(0x17243aff)

    gfx.circle(
        790, 90, 36,
        0xffd78aff
    )

    gfx.circle(
        150, 310, 115,
        0x243b59ff
    )

    gfx.circle(
        390, 320, 140,
        0x203653ff
    )

    gfx.circle(
        730, 325, 155,
        0x1e314eff
    )

    gfx.text(
        "EXPLORE THE WORLD",
        24, 22, 16,
        0xf1f5ffff
    )
end

-- ============================================
-- PLATFORMS
-- ============================================

local function draw_platforms()
    for _, p in platforms do
        if p.visible then
            gfx.rrect(
                p.x,
                p.y + 5,
                p.w,
                p.h,
                5,
                0x17243aff
            )

            gfx.rrect(
                p.x,
                p.y,
                p.w,
                p.h,
                5,
                0x344b63ff
            )

            gfx.rect(
                p.x + 3,
                p.y + 2,
                p.w - 6,
                4,
                0x72d6b0ff
            )
        end
    end
end

-- ============================================
-- PLAYER DRAWING
-- ============================================

local function draw_player()
    local draw_w = active_sheet.fw * SPRITE_SCALE
    local draw_h = active_sheet.fh * SPRITE_SCALE

    -- Center sprite horizontally
    local draw_x =
        player.x + player.w * 0.5 - draw_w * 0.5

    -- Align sprite feet with collision box
    local draw_y =
        player.y + player.h - draw_h

    -- Mirror when facing left
    active_anim:draw(
        active_sheet,
        draw_x,
        draw_y,
        draw_w,
        draw_h,
        nil,
        nil,
        player.facing_left
    )
end

-- ============================================
-- JOYSTICK DRAWING
-- ============================================

local function draw_joystick()
    local knob_x =
        JOY_X + joystick_axis * JOY_TRAVEL

    gfx.circle(
        JOY_X,
        JOY_Y,
        JOY_RADIUS,
        0x111927bb
    )

    gfx.ring(
        JOY_X,
        JOY_Y,
        JOY_RADIUS,
        4,
        0x8aa4c6aa
    )

    gfx.text(
        "<",
        JOY_X - 43,
        JOY_Y - 7,
        16,
        0xdce8f7ff
    )

    gfx.text(
        ">",
        JOY_X + 34,
        JOY_Y - 7,
        16,
        0xdce8f7ff
    )

    gfx.circle(
        knob_x,
        JOY_Y,
        20,
        0x8bd9c8ff
    )

    gfx.circle(
        knob_x - 5,
        JOY_Y - 6,
        6,
        0xdfffffff
    )

    gfx.text(
        "MOVE",
        JOY_X - 16,
        JOY_Y + 76,
        11,
        0xb9c8dcff
    )
end

-- ============================================
-- DRAW
-- ============================================

function game.draw()
    draw_background()
    draw_platforms()
    draw_player()
    draw_joystick()

    gfx.text(
        "A / D OR ARROW KEYS",
        720,
        490,
        12,
        0xb9c8dcff
    )
end

return game
