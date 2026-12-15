--!strict

engine.config({
    resolution = { 960, 540 },
})

local Sheet = require("@engine/sheet")
local Collision = require("@engine/collision")
local InputMap = require("@engine/input_map")
local Camera = require("@engine/camera")
local Particles = require("@engine/particles")

-- ============================================================
-- DISPLAY + WORLD
-- ============================================================

local W, H = 960, 540
local MAP_W, MAP_H = 4400, 2200

-- Sprite frame sizes. Only right-facing sheets are needed;
-- Sheet:draw(..., flip_x) mirrors them when facing left.
local IDLE_W, IDLE_H = 34, 36
local MOVE_W, MOVE_H = 41, 34
local FALL_W, FALL_H = 38, 46
local RISE_W, RISE_H = 48, 37
local SPRITE_SCALE = 2

local IDLE_FPS = 5
local MOVE_FPS = 10
local FALL_FPS = 7
local RISE_FPS = 7

local LANDING_FRAME_W, LANDING_FRAME_H = 40, 40
local LANDING_FRAME_COUNT = 6
local LANDING_FPS = 16
local LANDING_EFFECT_SCALE = 2

-- ============================================================
-- MOVEMENT TUNING
-- ============================================================

local WALK_SPEED = 500
local GRAVITY = 1700
local MAX_FALL_SPEED = 1250

local JUMP_SPEED = 650
local JUMP_HOLD_TIME = 0.27
local JUMP_HOLD_GRAVITY = 0.43
local SHORT_JUMP_CUT = 235

-- Downshift converts the current horizontal speed into downward speed.
local DOWNSHIFT_MULTIPLIER = 1.5
local DOWNSHIFT_STICK_THRESHOLD = 0.52

-- ============================================================
-- SCREEN-SPACE CONTROLS
-- ============================================================

local JOY_X, JOY_Y = 105, 434
local JOY_RADIUS = 62
local JOY_TRAVEL = 36
local JOY_DEADZONE = 0.16

local JUMP_X, JUMP_Y = 850, 434
local JUMP_RADIUS = 57

-- ============================================================
-- HELPERS
-- ============================================================

local function clamp(value: number, low: number, high: number): number
    return math.max(low, math.min(high, value))
end

local function make_frames(count: number): { number }
    local frames = {}
    for i = 0, count - 1 do
        table.insert(frames, i)
    end
    return frames
end

local function inside_circle(x: number, y: number, cx: number, cy: number, radius: number): boolean
    local dx, dy = x - cx, y - cy
    return dx * dx + dy * dy <= radius * radius
end

-- ============================================================
-- INPUT MAP
-- ============================================================

local keys = InputMap.new()
keys:bind("left", { "a", "left" })
keys:bind("right", { "d", "right" })
keys:bind("jump", { "space", "w", "up" })
keys:bind("down", { "s", "down" })

local joystick_pointer_id: number? = nil
local jump_pointer_id: number? = nil
local joystick_x = 0
local joystick_y = 0
local jump_pressed_this_frame = false
local jump_held_now = false
local jump_was_held = false

local function update_joystick(x: number, y: number)
    local dx = (x - JOY_X) / JOY_TRAVEL
    local dy = (y - JOY_Y) / JOY_TRAVEL
    local length = math.sqrt(dx * dx + dy * dy)

    if length > 1 then
        dx /= length
        dy /= length
    end

    if math.sqrt(dx * dx + dy * dy) < JOY_DEADZONE then
        dx, dy = 0, 0
    end

    joystick_x = clamp(dx, -1, 1)
    joystick_y = clamp(dy, -1, 1)
end

local function reset_joystick()
    joystick_x = 0
    joystick_y = 0
end

-- ============================================================
-- PLAYER
-- ============================================================

local PLAYER_W, PLAYER_H = 28, 46
local START_GROUND_Y = 1900

local player = {
    x = 115,
    y = START_GROUND_Y - PLAYER_H,
    w = PLAYER_W,
    h = PLAYER_H,
    vx = 0,
    vy = 0,
    grounded = true,
    facing_left = false,
    downshift_used = false,
    jump_hold_time = 0,
}

-- ============================================================
-- LARGE ROOM / PLATFORM LAYOUT
-- ============================================================

local platforms = {
    -- Start ledge
    {
        x = 0, y = 1900, w = 470, h = 24,
        visible = true, map_visible = true, accent = 0x75e6c0ff,
    },

    -- Long ascending route. Each jump is reachable with a held jump.
    { x = 540,  y = 1785, w = 190, h = 22, visible = true, map_visible = true, accent = 0x75e6c0ff },
    { x = 810,  y = 1675, w = 190, h = 22, visible = true, map_visible = true, accent = 0x75e6c0ff },
    { x = 1080, y = 1565, w = 190, h = 22, visible = true, map_visible = true, accent = 0x75e6c0ff },
    { x = 1350, y = 1455, w = 190, h = 22, visible = true, map_visible = true, accent = 0x75e6c0ff },
    { x = 1620, y = 1345, w = 190, h = 22, visible = true, map_visible = true, accent = 0x75e6c0ff },
    { x = 1890, y = 1235, w = 190, h = 22, visible = true, map_visible = true, accent = 0x75e6c0ff },
    { x = 2160, y = 1125, w = 190, h = 22, visible = true, map_visible = true, accent = 0x75e6c0ff },
    { x = 2430, y = 1015, w = 190, h = 22, visible = true, map_visible = true, accent = 0x75e6c0ff },
    { x = 2700, y = 905,  w = 190, h = 22, visible = true, map_visible = true, accent = 0x75e6c0ff },
    { x = 2970, y = 795,  w = 190, h = 22, visible = true, map_visible = true, accent = 0x75e6c0ff },
    { x = 3240, y = 685,  w = 190, h = 22, visible = true, map_visible = true, accent = 0x75e6c0ff },
    { x = 3510, y = 575,  w = 190, h = 22, visible = true, map_visible = true, accent = 0x75e6c0ff },
    { x = 3780, y = 465,  w = 190, h = 22, visible = true, map_visible = true, accent = 0x75e6c0ff },
    { x = 4050, y = 355,  w = 260, h = 22, visible = true, map_visible = true, accent = 0xffc77aff },

    -- Optional side ledges / alternate routes
    { x = 700,  y = 1905, w = 125, h = 18, visible = true, map_visible = true, accent = 0x759ff1ff },
    { x = 1190, y = 1740, w = 135, h = 18, visible = true, map_visible = true, accent = 0x759ff1ff },
    { x = 1745, y = 1510, w = 135, h = 18, visible = true, map_visible = true, accent = 0x759ff1ff },
    { x = 2300, y = 1280, w = 135, h = 18, visible = true, map_visible = true, accent = 0x759ff1ff },
    { x = 2860, y = 1050, w = 135, h = 18, visible = true, map_visible = true, accent = 0x759ff1ff },
    { x = 3420, y = 820,  w = 135, h = 18, visible = true, map_visible = true, accent = 0x759ff1ff },
    { x = 3980, y = 590,  w = 135, h = 18, visible = true, map_visible = true, accent = 0x759ff1ff },

    -- Catch floor at the bottom of the room
    {
        x = 0, y = 2070, w = MAP_W, h = 180,
        visible = true, map_visible = false, accent = 0x75e6c0ff,
    },

    -- Invisible side boundaries
    { x = -80, y = -200, w = 80, h = MAP_H + 500, solid = true },
    { x = MAP_W, y = -200, w = 80, h = MAP_H + 500, solid = true },
}

-- Collision treats every platform as solid unless solid=false.
for _, platform in platforms do
    platform.solid = true
end

-- ============================================================
-- SPRITES + ANIMATIONS
-- ============================================================

local idle_sheet
local move_sheet
local fall_sheet
local rise_sheet
local landing_sheet

local idle_anim
local move_anim
local fall_anim
local rise_anim

local active_sheet
local active_anim
local animation_type = "idle"
local stars = {}

local function set_animation(kind: string)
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
    elseif kind == "rise" then
        active_sheet = rise_sheet
        active_anim = rise_anim
    else
        active_sheet = fall_sheet
        active_anim = fall_anim
    end

    active_anim:reset()
end

-- ============================================================
-- CAMERA
-- ============================================================

local camera
local camera_target = { x = 0, y = 0 }

local function update_camera_target()
    camera_target.x = clamp(
        player.x + player.w * 0.5,
        W * 0.5,
        MAP_W - W * 0.5
    )

    camera_target.y = clamp(
        player.y + player.h * 0.5,
        H * 0.5,
        MAP_H - H * 0.5
    )
end

-- ============================================================
-- VFX
-- ============================================================

local particles = Particles.new({}, 900)
local shockwaves = {}
local run_dust_timer = 0
local dive_trail_timer = 0
local landing_effect_active = false
local landing_effect_time = 0
local landing_effect_x = 0
local landing_effect_y = 0

local function add_shockwave(x: number, y: number, color: number, duration: number?, max_radius: number?)
    local life = duration or 0.30
    table.insert(shockwaves, {
        x = x,
        y = y,
        life = life,
        max_life = life,
        max_radius = max_radius or 58,
        color = color,
    })
end

local function burst_jump_dust()
    local x = player.x + player.w * 0.5
    local y = player.y + player.h

    particles:burst(x, y, 13, {
        angle = -90,
        spread = 125,
        min_speed = 55,
        max_speed = 155,
        life = 0.42,
        life_variance = 0.12,
        size = 6,
        size_end = 0,
        color = 0x8fffe0ff,
        color_end = 0x8fffe000,
        gravity = 420,
        drag = 1.4,
        shape = "rect",
    })

    add_shockwave(x, y - 3, 0x8fffe0ff, 0.24, 44)
end

local function burst_landing()
    local x = player.x + player.w * 0.5
    local y = player.y + player.h

    -- Two mirrored sprite bursts meet exactly at the player's foot position.
    landing_effect_x = x
    landing_effect_y = y
    landing_effect_time = 0
    landing_effect_active = true

    particles:burst(x, y, 19, {
        angle = -90,
        spread = 145,
        min_speed = 65,
        max_speed = 205,
        life = 0.48,
        life_variance = 0.15,
        size = 7,
        size_end = 0,
        color = 0x94f2dbff,
        color_end = 0x94f2db00,
        gravity = 560,
        drag = 1.8,
        shape = "circle",
    })

    add_shockwave(x, y - 2, 0x93f4dcff, 0.34, 74)
end

local function burst_downshift()
    local x = player.x + player.w * 0.5
    local y = player.y + player.h * 0.35

    particles:burst(x, y, 25, {
        angle = -90,
        spread = 42,
        min_speed = 110,
        max_speed = 285,
        life = 0.50,
        life_variance = 0.14,
        size = 7,
        size_end = 0,
        color = 0xff83d8ff,
        color_end = 0xff83d800,
        gravity = 180,
        drag = 0.8,
        shape = "rect",
    })

    particles:burst(x, y, 12, {
        angle = 90,
        spread = 150,
        min_speed = 55,
        max_speed = 180,
        life = 0.32,
        life_variance = 0.08,
        size = 5,
        size_end = 0,
        color = 0xffd18aff,
        color_end = 0xffd18a00,
        gravity = 0,
        drag = 1.5,
    })

    add_shockwave(x, y, 0xff83d8ff, 0.28, 92)
    camera:shake(0.22, 5.5)
end

local function update_vfx(dt: number)
    particles:update(dt)

    if landing_effect_active then
        landing_effect_time += dt
        if landing_effect_time >= LANDING_FRAME_COUNT / LANDING_FPS then
            landing_effect_active = false
        end
    end

    for i = #shockwaves, 1, -1 do
        local wave = shockwaves[i]
        wave.life -= dt
        if wave.life <= 0 then
            table.remove(shockwaves, i)
        end
    end
end

local function draw_shockwaves()
    for _, wave in shockwaves do
        local t = 1 - wave.life / wave.max_life
        local radius = 8 + wave.max_radius * t
        local alpha = math.floor(220 * (1 - t))
        local r, g, b =
            math.floor(wave.color / 16777216) % 256,
            math.floor(wave.color / 65536) % 256,
            math.floor(wave.color / 256) % 256

        gfx.ring(
            wave.x,
            wave.y,
            radius,
            2.5,
            gfx.rgba(r, g, b, alpha)
        )
    end
end

-- ============================================================
-- GAME LOAD
-- ============================================================

local game = {}

function game.load()
    -- Use only the right-facing idle/move artwork and mirror it in-game.
    local idle_tex = gfx.image("spr/player_idle_right.png", "nearest")
    local move_tex = gfx.image("spr/player_move_right.png", "nearest")
    local fall_tex = gfx.image("spr/player_fall.png", "nearest")
    local rise_tex = gfx.image("spr/player_rise.png", "nearest")
    local landing_tex = gfx.image("spr/player_land.png", "nearest")

    idle_sheet = Sheet.new(idle_tex, IDLE_W, IDLE_H)
    move_sheet = Sheet.new(move_tex, MOVE_W, MOVE_H)
    fall_sheet = Sheet.new(fall_tex, FALL_W, FALL_H)
    rise_sheet = Sheet.new(rise_tex, RISE_W, RISE_H)
    landing_sheet = Sheet.new(landing_tex, LANDING_FRAME_W, LANDING_FRAME_H)

    idle_anim = Sheet.anim(make_frames(idle_sheet.count), IDLE_FPS)
    move_anim = Sheet.anim(make_frames(move_sheet.count), MOVE_FPS)
    fall_anim = Sheet.anim({ 0, 1, 2, 1 }, FALL_FPS)
    rise_anim = Sheet.anim({ 0, 1, 2 }, RISE_FPS)

    active_sheet = idle_sheet
    active_anim = idle_anim
    animation_type = "idle"

    camera = Camera.new(
        player.x + player.w * 0.5,
        player.y + player.h * 0.5,
        1
    )
    camera:follow(camera_target, 7)
    update_camera_target()
    camera:set(camera_target.x, camera_target.y, 1)

    -- Scatter a deterministic-looking star field through the whole room.
    math.randomseed(82417)
    for i = 1, 115 do
        -- Kept in a separate global table below so draw() stays lightweight.
        stars[i] = {
            x = math.random() * MAP_W,
            y = math.random() * (MAP_H - 150),
            r = math.random(1, 2),
            alpha = math.random(75, 185),
        }
    end
end

-- ============================================================
-- TOUCH / MOUSE POINTER EVENTS
-- ============================================================

function game.pointer(phase: string, id: number, x: number, y: number)
    if phase == "down" then
        -- Test the jump button before the joystick.
        if jump_pointer_id == nil
            and inside_circle(x, y, JUMP_X, JUMP_Y, JUMP_RADIUS + 12) then

            jump_pointer_id = id
            jump_pressed_this_frame = true
            return
        end

        if joystick_pointer_id == nil
            and inside_circle(x, y, JOY_X, JOY_Y, JOY_RADIUS + 22) then

            joystick_pointer_id = id
            update_joystick(x, y)
        end

    elseif phase == "move" then
        if id == joystick_pointer_id then
            update_joystick(x, y)
        end

    elseif phase == "up" or phase == "cancel" then
        if id == joystick_pointer_id then
            joystick_pointer_id = nil
            reset_joystick()
        end

        if id == jump_pointer_id then
            jump_pointer_id = nil
        end
    end
end

-- ============================================================
-- UPDATE
-- ============================================================

function game.update(dt: number)
    dt = clamp(dt, 0, 1 / 30)

    local jump_held = jump_pointer_id ~= nil or keys:down("jump")
    local jump_pressed = jump_pressed_this_frame or keys:pressed("jump")
    jump_pressed_this_frame = false
    jump_held_now = jump_held

    local was_grounded_before_jump = player.grounded

    -- Jump begins only on a fresh press while grounded.
    if jump_pressed and player.grounded then
        player.vy = -JUMP_SPEED
        player.grounded = false
        player.jump_hold_time = 0
        burst_jump_dust()
        camera:shake(0.10, 2.0)
    end

    -- Releasing jump early cuts upward speed for a shorter hop.
    if jump_was_held and not jump_held and player.vy < 0 then
        player.vy = math.max(player.vy, -SHORT_JUMP_CUT)
    end

    -- Read horizontal movement. Downshift locks it until landing.
    local axis = keys:axis("left", "right")
    if axis == 0 then
        axis = joystick_x
    end

    if player.downshift_used and not player.grounded then
        axis = 0
        player.vx = 0
    else
        if axis < -0.05 then
            player.facing_left = true
        elseif axis > 0.05 then
            player.facing_left = false
        end
        player.vx = axis * WALK_SPEED
    end

    -- Pulling down on the joystick or pressing S/Down triggers one downshift.
    local down_input = keys:down("down")
        or joystick_y >= DOWNSHIFT_STICK_THRESHOLD

    if not player.grounded and not player.downshift_used and down_input then
        local converted_speed = math.abs(player.vx) * DOWNSHIFT_MULTIPLIER
        player.vy = math.max(player.vy, converted_speed)
        player.vx = 0
        player.downshift_used = true
        player.jump_hold_time = JUMP_HOLD_TIME
        burst_downshift()
    end

    -- Holding jump reduces gravity only while rising, for a limited time.
    local gravity_scale = 1
    if jump_held and player.vy < 0 and player.jump_hold_time < JUMP_HOLD_TIME then
        gravity_scale = JUMP_HOLD_GRAVITY
        player.jump_hold_time = math.min(
            JUMP_HOLD_TIME,
            player.jump_hold_time + dt
        )
    end

    player.vy = math.min(
        player.vy + GRAVITY * gravity_scale * dt,
        MAX_FALL_SPEED
    )

    local vertical_speed_before_collision = player.vy

    local hit_x, hit_y = Collision.move_and_collide(
        player,
        player.vx * dt,
        player.vy * dt,
        platforms
    )

    if hit_x then
        player.vx = 0
    end

    local landed = hit_y
        and vertical_speed_before_collision > 0
        and not was_grounded_before_jump

    if hit_y then
        if vertical_speed_before_collision > 0 then
            player.grounded = true
        else
            -- Hitting the underside of a platform stops upward movement,
            -- but it does not count as landing.
            player.grounded = false
        end
        player.vy = 0
    else
        player.grounded = false
    end

    if landed then
        burst_landing()
        camera:shake(0.14, 3.0)
    end

    -- Landing restores the once-per-airtime downshift.
    if player.grounded then
        player.downshift_used = false
        player.jump_hold_time = 0
    end

    -- Small movement dust while running along a platform.
    if player.grounded and math.abs(player.vx) > 40 then
        run_dust_timer += dt
        if run_dust_timer >= 0.10 then
            run_dust_timer = 0
            particles:emit(
                player.x + player.w * 0.5,
                player.y + player.h - 2,
                2,
                {
                    angle = -90,
                    spread = 115,
                    min_speed = 25,
                    max_speed = 75,
                    life = 0.22,
                    size = 4,
                    size_end = 0,
                    color = 0x8fffe0cc,
                    color_end = 0x8fffe000,
                    gravity = 300,
                    drag = 2,
                }
            )
        end
    else
        run_dust_timer = 0
    end

    -- A short ribbon of particles trails above the player during the dive.
    if player.downshift_used and not player.grounded then
        dive_trail_timer += dt
        if dive_trail_timer >= 0.035 then
            dive_trail_timer = 0
            particles:emit(
                player.x + player.w * 0.5,
                player.y + 10,
                2,
                {
                    angle = -90,
                    spread = 22,
                    min_speed = 35,
                    max_speed = 105,
                    life = 0.24,
                    size = 5,
                    size_end = 0,
                    color = 0xff83d8dd,
                    color_end = 0xff83d800,
                    gravity = 0,
                    drag = 2.2,
                    shape = "rect",
                }
            )
        end
    else
        dive_trail_timer = 0
    end

    -- Pick animation based on vertical state first.
    if not player.grounded then
        if player.vy < -20 then
            set_animation("rise")
        else
            set_animation("fall")
        end
    elseif math.abs(player.vx) > 8 then
        set_animation("move")
    else
        set_animation("idle")
    end

    active_anim:update(dt)

    update_vfx(dt)

    update_camera_target()
    camera:update(dt)

    jump_was_held = jump_held
end

-- ============================================================
-- WORLD BACKGROUND
-- ============================================================

local function draw_background_world()
    gfx.rect(0, 0, MAP_W, MAP_H, 0x10172aff)

    -- Soft atmospheric bands make the room feel deeper as the camera moves.
    gfx.rect(0, 0, MAP_W, 520, 0x131d35ff)
    gfx.rect(0, 520, MAP_W, 560, 0x17213aff)
    gfx.rect(0, 1080, MAP_W, 560, 0x1a2940ff)
    gfx.rect(0, 1640, MAP_W, 560, 0x1c3045ff)

    -- Large faint grid lines for a subtle sci-fi room feel.
    for x = 0, MAP_W, 220 do
        gfx.line(x, 0, x, MAP_H, 1, 0x8ab4e00c)
    end
    for y = 0, MAP_H, 180 do
        gfx.line(0, y, MAP_W, y, 1, 0x8ab4e00c)
    end

    for _, star in stars do
        gfx.circle(
            star.x,
            star.y,
            star.r,
            gfx.rgba(150, 204, 255, star.alpha)
        )
    end

    -- Distant soft light wells.
    gfx.circle(980, 920, 210, 0x365a8018)
    gfx.circle(2480, 620, 250, 0x7b4d9b16)
    gfx.circle(3650, 300, 190, 0x3c9b8d16)
end

-- ============================================================
-- PLATFORM DRAWING
-- ============================================================

local function draw_platforms()
    for _, p in platforms do
        if p.visible then
            gfx.rrect(
                p.x + 4,
                p.y + 7,
                p.w,
                p.h,
                6,
                0x080d19b0
            )

            gfx.rrect(
                p.x,
                p.y,
                p.w,
                p.h,
                6,
                0x33465fff
            )

            gfx.rrect(
                p.x + 3,
                p.y + 2,
                p.w - 6,
                5,
                2,
                p.accent or 0x75e6c0ff
            )

            -- Tiny inset lights on longer ledges.
            if p.w > 120 then
                gfx.circle(p.x + 13, p.y + p.h * 0.62, 2, 0xb8f7e8ff)
                gfx.circle(p.x + p.w - 13, p.y + p.h * 0.62, 2, 0xb8f7e8ff)
            end
        end
    end
end

-- ============================================================
-- PLAYER DRAWING
-- ============================================================

local function draw_player()
    local draw_w = active_sheet.fw * SPRITE_SCALE
    local draw_h = active_sheet.fh * SPRITE_SCALE

    local draw_x = player.x + player.w * 0.5 - draw_w * 0.5
    local draw_y = player.y + player.h - draw_h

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

-- ============================================================
-- LANDING SPRITESHEET EFFECT
-- ============================================================

local function draw_landing_effect()
    if not landing_effect_active then
        return
    end

    local frame = math.min(
        LANDING_FRAME_COUNT - 1,
        math.floor(landing_effect_time * LANDING_FPS)
    )

    local size = LANDING_FRAME_W * LANDING_EFFECT_SCALE
    local top = landing_effect_y - size

    -- Original plume sits to the left; its bottom-right corner is the impact point.
    landing_sheet:draw(
        frame,
        landing_effect_x - size,
        top,
        size,
        size
    )

    -- Mirrored copy sits to the right; its bottom-left corner shares the impact point.
    landing_sheet:draw(
        frame + LANDING_FRAME_COUNT,
        landing_effect_x,
        top,
        size,
        size
    )
end

-- ============================================================
-- MINIMAP
-- ============================================================

local MINI_PANEL_X, MINI_PANEL_Y = 738, 14
local MINI_PANEL_W, MINI_PANEL_H = 208, 124
local MINI_X, MINI_Y = 749, 39
local MINI_W, MINI_H = 186, 93

local function draw_minimap()
    gfx.rrect(
        MINI_PANEL_X,
        MINI_PANEL_Y,
        MINI_PANEL_W,
        MINI_PANEL_H,
        10,
        0x0b1224e8
    )

    gfx.text("ROOM MAP", MINI_PANEL_X + 12, MINI_PANEL_Y + 8, 10, 0xc8d9f0ff)

    gfx.rrect(MINI_X, MINI_Y, MINI_W, MINI_H, 4, 0x17253bff)

    -- Platforms
    for _, p in platforms do
        if p.map_visible then
            local x = MINI_X + (p.x / MAP_W) * MINI_W
            local y = MINI_Y + (p.y / MAP_H) * MINI_H
            local w = math.max(1, (p.w / MAP_W) * MINI_W)
            local h = math.max(1, (p.h / MAP_H) * MINI_H)
            gfx.rect(x, y, w, h, p.accent or 0x75e6c0ff)
        end
    end

    -- Current camera viewport, at the same 1x gameplay zoom.
    local view_x = MINI_X + ((camera.x - W * 0.5) / MAP_W) * MINI_W
    local view_y = MINI_Y + ((camera.y - H * 0.5) / MAP_H) * MINI_H
    local view_w = (W / MAP_W) * MINI_W
    local view_h = (H / MAP_H) * MINI_H

    local vx1 = clamp(view_x, MINI_X, MINI_X + MINI_W)
    local vy1 = clamp(view_y, MINI_Y, MINI_Y + MINI_H)
    local vx2 = clamp(view_x + view_w, MINI_X, MINI_X + MINI_W)
    local vy2 = clamp(view_y + view_h, MINI_Y, MINI_Y + MINI_H)

    gfx.line(vx1, vy1, vx2, vy1, 1.5, 0xffffffff)
    gfx.line(vx2, vy1, vx2, vy2, 1.5, 0xffffffff)
    gfx.line(vx2, vy2, vx1, vy2, 1.5, 0xffffffff)
    gfx.line(vx1, vy2, vx1, vy1, 1.5, 0xffffffff)

    -- Player marker
    local px = MINI_X + ((player.x + player.w * 0.5) / MAP_W) * MINI_W
    local py = MINI_Y + ((player.y + player.h * 0.5) / MAP_H) * MINI_H
    gfx.circle(px, py, 3.5, 0xff8bcbff)
    gfx.ring(px, py, 6, 1.2, 0xffffffff)
end

-- ============================================================
-- TOUCH UI
-- ============================================================

local function draw_joystick()
    local knob_x = JOY_X + joystick_x * JOY_TRAVEL
    local knob_y = JOY_Y + joystick_y * JOY_TRAVEL

    gfx.circle(JOY_X, JOY_Y, JOY_RADIUS, 0x0a1222c8)
    gfx.ring(JOY_X, JOY_Y, JOY_RADIUS, 4, 0x8aa4c6aa)
    gfx.ring(JOY_X, JOY_Y, JOY_RADIUS - 10, 1, 0x8aa4c633)

    gfx.line(JOY_X - 34, JOY_Y, JOY_X + 34, JOY_Y, 1, 0x9eb4d266)
    gfx.line(JOY_X, JOY_Y - 34, JOY_X, JOY_Y + 34, 1, 0x9eb4d266)

    gfx.circle(knob_x, knob_y, 21, 0x82d9c8ff)
    gfx.circle(knob_x - 5, knob_y - 6, 6, 0xe7fff8ff)

    gfx.text("MOVE", JOY_X - 16, JOY_Y + 75, 10, 0xc4d2e7ff)
    gfx.text("DOWN = DIVE", JOY_X - 39, JOY_Y + 89, 8, 0xffa5ddff)
end

local function draw_jump_button()
    local pressed = jump_held_now
    local fill = if pressed then 0x4aaf9aff else 0x263d58ee
    local rim = if pressed then 0xa3ffeaff else 0x9bb8d9dd

    gfx.circle(JUMP_X, JUMP_Y, JUMP_RADIUS, 0x091322d0)
    gfx.ring(JUMP_X, JUMP_Y, JUMP_RADIUS, 4, rim)
    gfx.circle(JUMP_X, JUMP_Y, 42, fill)
    gfx.ring(JUMP_X, JUMP_Y, 31, 2, 0xd5f7f0cc)

    gfx.text("JUMP", JUMP_X - 20, JUMP_Y - 8, 14, 0xffffffff)
    gfx.text("HOLD", JUMP_X - 16, JUMP_Y + 12, 9, 0xd6f2edff)
end

local function draw_hud()
    -- HUD panel
    gfx.rrect(16, 14, 218, 62, 9, 0x0b1224e8)
    gfx.text("AIR CONTROL", 29, 24, 10, 0xaec5e5ff)

    if player.downshift_used and not player.grounded then
        gfx.circle(33, 54, 4, 0xff83d8ff)
        gfx.text("DOWNSHIFT SPENT", 44, 47, 12, 0xffb4e8ff)
    else
        gfx.circle(33, 54, 4, 0x8fffe0ff)
        gfx.text("DOWNSHIFT READY", 44, 47, 12, 0x9ff5ddff)
    end

    draw_minimap()
    draw_joystick()
    draw_jump_button()

    gfx.text(
        "SPACE / W = JUMP     S / DOWN = DOWNSHIFT",
        315,
        514,
        10,
        0xb4c7e0cc
    )
end

-- ============================================================
-- DRAW
-- ============================================================

function game.draw()
    gfx.clear(0x10172aff)

    -- World pass: camera follows the player without zooming out.
    camera:apply()
    draw_background_world()
    draw_platforms()
    draw_shockwaves()
    draw_landing_effect()
    particles:draw()
    draw_player()
    camera:reset()

    -- Screen-space pass: UI stays fixed while the world scrolls.
    draw_hud()
end

return game
