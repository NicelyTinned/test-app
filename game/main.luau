--!strict

engine.config({
    resolution = { 960, 540 },
})

local Assets = require("@engine/assets")
local Sheet = require("@engine/sheet")
local Collision = require("@engine/collision")
local InputMap = require("@engine/input_map")

local SCREEN_W = 960
local SCREEN_H = 540

-- Sprite frame sizes
local IDLE_W = 32
local IDLE_H = 36

local MOVE_W = 41
local MOVE_H = 34

-- Character display size
local DRAW_W = 64
local DRAW_H = 64

-- Physics
local WALK_SPEED = 230
local GRAVITY = 1700
local MAX_FALL_SPEED = 950

local WALK_FPS = 10
local IDLE_FPS = 5

-- Joystick
local JOY_X = 112
local JOY_Y = 438
local JOY_RADIUS = 72
local JOY_TRAVEL = 39
local JOY_DEADZONE = 0.18

-- Assets
local assets = Assets.new()

local sprites = {
    idle_left = assets:sheet(
        "spr/player_idle_left.png",
        IDLE_W,
        IDLE_H,
        "nearest"
    ),

    idle_right = assets:sheet(
        "spr/player_idle_right.png",
        IDLE_W,
        IDLE_H,
        "nearest"
    ),

    move_left = assets:sheet(
        "spr/player_move_left.png",
        MOVE_W,
        MOVE_H,
        "nearest"
    ),

    move_right = assets:sheet(
        "spr/player_move_right.png",
        MOVE_W,
        MOVE_H,
        "nearest"
    ),
}

-- Create looping animations from all frames in each sheet
local function make_animation(sheet, fps)
    local frames = table.create(sheet.count)

    for i = 0, sheet.count - 1 do
        frames[i + 1] = i
    end

    return Sheet.anim(frames, fps, true)
end

local animations = {
    idle_left = make_animation(sprites.idle_left, IDLE_FPS),
    idle_right = make_animation(sprites.idle_right, IDLE_FPS),

    move_left = make_animation(sprites.move_left, WALK_FPS),
    move_right = make_animation(sprites.move_right, WALK_FPS),
}

-- Keyboard controls
local keys = InputMap.new()

keys:bind("left", { "a", "left" })
keys:bind("right", { "d", "right" })

-- Platforms
local platforms = {
    { x = 0, y = 350, w = 260, h = 22, solid = true },
    { x = 295, y = 392, w = 225, h = 22, solid = true },
    { x = 555, y = 434, w = 225, h = 22, solid = true },

    { x = 0, y = 506, w = SCREEN_W, h = 34, solid = true },

    -- Invisible side boundaries
    { x = -24, y = -200, w = 24, h = 900, solid = true },
    { x = SCREEN_W, y = -200, w = 24, h = 900, solid = true },
}

-- Player
local PLAYER_W = 27
local PLAYER_H = 44

local player = {
    x = 72,
    y = 350 - PLAYER_H,

    w = PLAYER_W,
    h = PLAYER_H,

    vx = 0,
    vy = 0,

    grounded = false,
    facing = "right",
}

local active_animation_key = "idle_right"
local active_animation = animations[active_animation_key]

local joystick_pointer = nil
local joystick_axis = 0

local function clamp(value, low, high)
    return math.max(low, math.min(high, value))
end

local function point_in_joystick(px, py)
    local dx = px - JOY_X
    local dy = py - JOY_Y

    return dx * dx + dy * dy <= (JOY_RADIUS * 1.35) ^ 2
end

-- Touch joystick
local function read_joystick()
    local count = input.pointer_count()

    if joystick_pointer ~= nil then
        if joystick_pointer <= count then
            local px, py = input.pointer(joystick_pointer)

            if px ~= nil and py ~= nil then
                local value = clamp(
                    (px - JOY_X) / JOY_TRAVEL,
                    -1,
                    1
                )

                if math.abs(value) < JOY_DEADZONE then
                    value = 0
                end

                return value
            end
        end

        joystick_pointer = nil
    end

    for i = 1, count do
        local px, py = input.pointer(i)

        if px ~= nil and py ~= nil
            and point_in_joystick(px, py) then

            joystick_pointer = i

            local value = clamp(
                (px - JOY_X) / JOY_TRAVEL,
                -1,
                1
            )

            if math.abs(value) < JOY_DEADZONE then
                value = 0
            end

            return value
        end
    end

    return 0
end

-- Switch animation
local function set_animation(key)
    if active_animation_key ~= key then
        active_animation_key = key
        active_animation = animations[key]
        active_animation:reset()
    end
end

-- Update
function update(dt)
    dt = clamp(dt, 0, 1 / 20)

    local keyboard_axis = keys:axis("left", "right")
    local touch_axis = read_joystick()

    local move_axis =
        if keyboard_axis ~= 0 then keyboard_axis
        else touch_axis

    joystick_axis = touch_axis

    -- Facing direction
    if move_axis < -0.05 then
        player.facing = "left"
    elseif move_axis > 0.05 then
        player.facing = "right"
    end

    -- Horizontal movement
    player.vx = move_axis * WALK_SPEED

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
        if player.vy > 0 then
            player.grounded = true
        end

        player.vy = 0
    else
        player.grounded = false
    end

    -- Idle or moving animation
    local moving = math.abs(move_axis) > 0.05

    local animation_key =
        if moving then "move_" .. player.facing
        else "idle_" .. player.facing

    set_animation(animation_key)

    active_animation:update(dt)
end

-- Background
local function draw_background()
    gfx.rect(
        0,
        0,
        SCREEN_W,
        SCREEN_H,
        0x17243aff
    )

    gfx.circle(790, 92, 34, 0xffd78aff)

    gfx.circle(150, 278, 105, 0x243b59ff)
    gfx.circle(380, 296, 130, 0x203653ff)
    gfx.circle(710, 300, 150, 0x1e314eff)

    gfx.text(
        "Explore the platforms",
        30,
        24,
        16,
        0xf1f5ffff
    )
end

-- Platforms
local function draw_platforms()
    for _, p in platforms do
        if p.x >= 0 then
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

-- Player
local function draw_player()
    local draw_x =
        player.x + player.w * 0.5 - DRAW_W * 0.5

    local draw_y =
        player.y + player.h - DRAW_H

    active_animation:draw(
        sprites[active_animation_key],
        draw_x,
        draw_y,
        DRAW_W,
        DRAW_H
    )
end

-- Joystick
local function draw_joystick()
    gfx.circle(
        JOY_X,
        JOY_Y,
        JOY_RADIUS,
        0x101827a8
    )

    gfx.circle(
        JOY_X,
        JOY_Y,
        JOY_RADIUS - 5,
        0x35465eaa
    )

    gfx.text(
        "L",
        JOY_X - 52,
        JOY_Y - 7,
        17,
        0xdce8f7ff
    )

    gfx.text(
        "R",
        JOY_X + 39,
        JOY_Y - 7,
        17,
        0xdce8f7ff
    )

    gfx.circle(
        JOY_X + joystick_axis * JOY_TRAVEL,
        JOY_Y,
        22,
        0x8bd9c8ff
    )

    gfx.circle(
        JOY_X + joystick_axis * JOY_TRAVEL - 5,
        JOY_Y - 6,
        6,
        0xdfffffff
    )

    gfx.text(
        "MOVE",
        JOY_X - 20,
        JOY_Y + 83,
        11,
        0xb9c8dcff
    )
end

-- Draw
function draw()
    draw_background()
    draw_platforms()
    draw_player()
    draw_joystick()

    gfx.text(
        "A / D or arrows also work",
        690,
        488,
        12,
        0xb9c8dcff
    )
end

return {
    update = update,
    draw = draw,
}
