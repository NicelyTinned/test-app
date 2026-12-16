--!strict

engine.config({
    title = "Bloomfall",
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
local SPRITE_SCALE = 2

local IDLE_W, IDLE_H = 34, 36
local MOVE_W, MOVE_H = 41, 34
local FALL_W, FALL_H = 38, 46
local RISE_W, RISE_H = 48, 37
local LANDING_FRAME_W, LANDING_FRAME_H = 40, 40
local LANDING_FRAME_COUNT = 6
local LANDING_FPS = 16

local IDLE_FPS = 5
local MOVE_FPS = 10
local FALL_FPS = 7
local RISE_FPS = 7

-- ============================================================
-- MOVEMENT + COMBAT TUNING
-- ============================================================

local WALK_SPEED = 500
local GROUND_ACCEL = 4200
local GRAVITY = 1700
local MAX_FALL_SPEED = 1250
local JUMP_SPEED = 650
local JUMP_HOLD_TIME = 0.27
local JUMP_HOLD_GRAVITY = 0.43
local SHORT_JUMP_CUT = 235

local HIT_KNOCKBACK_X = 475
local HIT_KNOCKBACK_Y = 590
local HIT_LOCK_TIME = 0.36
local STUN_SLIDE_TIME = 0.30
local INVINCIBILITY_FAILSAFE = 2.7

local GROUND_SLASH_FPS = 15
local AIR_SLASH_FPS = 21
local SLASH_COOLDOWN = 0.18
local SLASH_RANGE = 142

-- ============================================================
-- SCREEN-SPACE CONTROLS
-- ============================================================

local JOY_X, JOY_Y = 105, 434
local JOY_RADIUS = 62
local JOY_TRAVEL = 36
local JOY_DEADZONE = 0.16

local JUMP_X, JUMP_Y = 850, 434
local JUMP_RADIUS = 57
local SLASH_X, SLASH_Y = 710, 434
local SLASH_RADIUS = 52

-- ============================================================
-- HELPERS
-- ============================================================

local function clamp(value: number, low: number, high: number): number
    return math.max(low, math.min(high, value))
end

local function sign(value: number): number
    if value < 0 then return -1 end
    if value > 0 then return 1 end
    return 0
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

local function overlaps(ax: number, ay: number, aw: number, ah: number, bx: number, by: number, bw: number, bh: number): boolean
    return ax < bx + bw and ax + aw > bx and ay < by + bh and ay + ah > by
end

-- ============================================================
-- INPUT MAP
-- ============================================================

local keys = InputMap.new()
keys:bind("left", { "a", "left" })
keys:bind("right", { "d", "right" })
keys:bind("jump", { "space", "w", "up" })
keys:bind("slash", { "x", "j", "z" })

local joystick_pointer_id: number? = nil
local jump_pointer_id: number? = nil
local slash_pointer_id: number? = nil
local joystick_x = 0
local joystick_y = 0
local jump_pressed_this_frame = false
local slash_pressed_this_frame = false
local jump_held_now = false
local jump_was_held = false
local slash_held_now = false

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

local player: any = {
    x = 115,
    y = START_GROUND_Y - PLAYER_H,
    w = PLAYER_W,
    h = PLAYER_H,
    vx = 0,
    vy = 0,
    grounded = true,
    facing_left = false,
    jump_hold_time = 0,
    jump_animation_active = false,

    hitstun = 0,
    invincible = false,
    invincible_timer = 0,
    invincible_clock = 0,
    knockback_air_pose = false,
    stun_slide = 0,
    landing_idle = 0,

    attack_state = nil,
    attack_hit_registered = false,
    attack_combo_next = 1,
    slash_cooldown = 0,

    hp = 6,
    max_hp = 6,
}

-- ============================================================
-- LARGE ROOM / PLATFORM LAYOUT
-- ============================================================

local ARENA_LEFT = 3740
local ARENA_FLOOR = 355

local platforms: { any } = {
    { x = 0, y = 1900, w = 470, h = 24, visible = true, map_visible = true, accent = 0x75e6c0ff },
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
    { x = ARENA_LEFT, y = ARENA_FLOOR, w = 660, h = 28, visible = true, map_visible = true, accent = 0xffc77aff },

    { x = 700,  y = 1905, w = 125, h = 18, visible = true, map_visible = true, accent = 0x759ff1ff },
    { x = 1190, y = 1740, w = 135, h = 18, visible = true, map_visible = true, accent = 0x759ff1ff },
    { x = 1745, y = 1510, w = 135, h = 18, visible = true, map_visible = true, accent = 0x759ff1ff },
    { x = 2300, y = 1280, w = 135, h = 18, visible = true, map_visible = true, accent = 0x759ff1ff },
    { x = 2860, y = 1050, w = 135, h = 18, visible = true, map_visible = true, accent = 0x759ff1ff },
    { x = 3420, y = 820,  w = 135, h = 18, visible = true, map_visible = true, accent = 0x759ff1ff },
    { x = 3980, y = 590,  w = 135, h = 18, visible = true, map_visible = true, accent = 0x759ff1ff },

    { x = 0, y = 2070, w = MAP_W, h = 180, visible = true, map_visible = false, accent = 0x75e6c0ff },
    { x = -80, y = -200, w = 80, h = MAP_H + 500, solid = true },
    { x = MAP_W, y = -200, w = 80, h = MAP_H + 500, solid = true },
}

for _, platform in platforms do
    platform.solid = true
end

-- ============================================================
-- SPRITES + ANIMATIONS
-- ============================================================

local sheets: { [string]: any } = {}
local animations: { [string]: any } = {}
local active_sheet: any = nil
local active_anim: any = nil
local animation_type = "idle"
local stars = {}
local boss_sheet: any = nil
local boss_anim: any = nil

local function load_sheet(kind: string, path: string, fw: number, fh: number)
    sheets[kind] = Sheet.new(gfx.image(path, "nearest"), fw, fh)
end

local function set_animation(kind: string)
    if animation_type == kind then return end
    animation_type = kind
    active_sheet = sheets[kind]
    active_anim = animations[kind]
    if active_anim ~= nil then
        active_anim:reset()
    end
end

local function restart_animation(kind: string)
    animation_type = kind
    active_sheet = sheets[kind]
    active_anim = animations[kind]
    if active_anim ~= nil then
        active_anim:reset()
    end
end

-- ============================================================
-- CAMERA
-- ============================================================

local camera
local camera_target = { x = 0, y = 0 }

local function update_camera_target()
    camera_target.x = clamp(player.x + player.w * 0.5, W * 0.5, MAP_W - W * 0.5)
    camera_target.y = clamp(player.y + player.h * 0.5, H * 0.5, MAP_H - H * 0.5)
end

-- ============================================================
-- VFX
-- ============================================================

local particles = Particles.new({}, 1200)
local shockwaves = {}
local run_dust_timer = 0
local landing_effect_active = false
local landing_effect_time = 0
local landing_effect_x = 0
local landing_effect_y = 0

local function add_shockwave(x: number, y: number, color: number, duration: number?, max_radius: number?)
    local life = duration or 0.30
    table.insert(shockwaves, {
        x = x, y = y, life = life, max_life = life,
        max_radius = max_radius or 58, color = color,
    })
end

local function burst_jump_dust()
    local x = player.x + player.w * 0.5
    local y = player.y + player.h
    particles:burst(x, y, 13, {
        angle = -90, spread = 125, min_speed = 55, max_speed = 155,
        life = 0.42, life_variance = 0.12, size = 6, size_end = 0,
        color = 0x8fffe0ff, color_end = 0x8fffe000,
        gravity = 420, drag = 1.4, shape = "rect",
    })
    add_shockwave(x, y - 3, 0x8fffe0ff, 0.24, 44)
end

local function burst_landing()
    local x = player.x + player.w * 0.5
    local y = player.y + player.h
    landing_effect_x = x
    landing_effect_y = y
    landing_effect_time = 0
    landing_effect_active = true

    particles:burst(x, y, 19, {
        angle = -90, spread = 145, min_speed = 65, max_speed = 205,
        life = 0.48, life_variance = 0.15, size = 7, size_end = 0,
        color = 0x94f2dbff, color_end = 0x94f2db00,
        gravity = 560, drag = 1.8, shape = "circle",
    })
    add_shockwave(x, y - 2, 0x93f4dcff, 0.34, 74)
end

local function burst_hit()
    local x = player.x + player.w * 0.5
    local y = player.y + player.h * 0.45
    particles:burst(x, y, 26, {
        angle = 0, spread = 180, min_speed = 95, max_speed = 270,
        life = 0.42, life_variance = 0.12, size = 7, size_end = 0,
        color = 0xff9bd6ff, color_end = 0xff9bd600,
        gravity = 260, drag = 1.1, shape = "rect",
    })
    add_shockwave(x, y, 0xff83d8ff, 0.30, 78)
    camera:shake(0.19, 6.2)
end

local function burst_slash()
    local cx = player.x + player.w * 0.5 + (if player.facing_left then -28 else 28)
    local cy = player.y + player.h * 0.45
    local dir = if player.facing_left then 180 else 0
    particles:burst(cx, cy, 11, {
        angle = dir, spread = 80, min_speed = 90, max_speed = 235,
        life = 0.23, life_variance = 0.08, size = 5, size_end = 0,
        color = 0xffb6eaff, color_end = 0xffb6ea00,
        gravity = 20, drag = 1.4, shape = "rect",
    })
    add_shockwave(cx, cy, 0xffa7e9ff, 0.18, 42)
end

local function burst_boss_hit(x: number, y: number)
    particles:burst(x, y, 25, {
        angle = -90, spread = 360, min_speed = 85, max_speed = 280,
        life = 0.38, life_variance = 0.12, size = 7, size_end = 0,
        color = 0xffd7f4ff, color_end = 0xff79d000,
        gravity = 120, drag = 1.3, shape = "circle",
    })
    add_shockwave(x, y, 0xffa7e9ff, 0.26, 78)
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
        if wave.life <= 0 then table.remove(shockwaves, i) end
    end
end

local function draw_shockwaves()
    for _, wave in shockwaves do
        local t = 1 - wave.life / wave.max_life
        local radius = 8 + wave.max_radius * t
        local alpha = math.floor(220 * (1 - t))
        local r = math.floor(wave.color / 16777216) % 256
        local g = math.floor(wave.color / 65536) % 256
        local b = math.floor(wave.color / 256) % 256
        gfx.ring(wave.x, wave.y, radius, 2.5, gfx.rgba(r, g, b, alpha))
    end
end

-- ============================================================
-- BOSS ENCOUNTER: THE BLOOM
-- ============================================================

local ARENA_CENTER = 4070
local boss: any = {
    x = ARENA_CENTER,
    y = 224,
    base_y = 224,
    active = false,
    defeated = false,
    started_once = false,
    hp = 480,
    max_hp = 480,
    phase = 1,
    time = 0,
    pattern_index = 0,
    attack_timer = 1.25,
    windup = 0,
    warning_pattern = 1,
    hit_flash = 0,
    defeat_timer = 0,
    projectiles = {},
}

local function calm_boss()
    if boss.defeated then return end
    boss.defeated = true
    boss.active = false
    boss.defeat_timer = 3.0
    boss.projectiles = {}
    camera:shake(0.85, 14)
    add_shockwave(boss.x, boss.y, 0xc4f5ffff, 1.0, 350)
    particles:burst(boss.x, boss.y, 115, {
        angle = -90, spread = 360, min_speed = 80, max_speed = 420,
        life = 1.25, life_variance = 0.42, size = 11, size_end = 0,
        color = 0xffb7efff, color_end = 0xff72b900,
        gravity = 115, drag = 0.85, shape = "circle",
    })
end

local function start_boss()
    if boss.started_once then return end
    boss.started_once = true
    boss.active = true
    boss.attack_timer = 1.0
    camera:shake(0.65, 11)
    add_shockwave(boss.x, boss.y, 0xff72c8ff, 0.8, 290)
    particles:burst(boss.x, boss.y, 58, {
        angle = -90, spread = 180, min_speed = 70, max_speed = 300,
        life = 0.9, life_variance = 0.25, size = 9, size_end = 0,
        color = 0xff83d8ff, color_end = 0xff83d800,
        gravity = 170, drag = 1.0, shape = "circle",
    })
end

local function spawn_boss_orb(x: number, y: number, vx: number, vy: number, radius: number?, hue: number?)
    table.insert(boss.projectiles, {
        x = x, y = y, vx = vx, vy = vy,
        life = 4.2, radius = radius or 11,
        hue = hue or 1,
        spin = math.random() * 8 - 4,
    })
end

local function spawn_boss_pattern(pattern: number)
    if boss.defeated then return end
    local sx, sy = boss.x, boss.y + 55
    local phase_two = boss.phase == 2

    if pattern == 1 then
        -- Aimed seed fan. The centre projectile tracks the player's current lane.
        local target_x = player.x + player.w * 0.5
        local target_y = player.y + player.h * 0.45
        local base = math.atan2(target_y - sy, target_x - sx)
        local count = if phase_two then 9 else 5
        local spread = if phase_two then 0.18 else 0.22
        local speed = if phase_two then 350 else 285
        for i = 1, count do
            local angle = base + (i - (count + 1) * 0.5) * spread
            spawn_boss_orb(sx, sy, math.cos(angle) * speed, math.sin(angle) * speed, if phase_two then 12 else 11, 1)
        end
    elseif pattern == 2 then
        -- Falling spores cover the arena in lanes, with gaps to run or jump through.
        local count = if phase_two then 9 else 6
        local target_x = player.x + player.w * 0.5
        local lane_gap = if phase_two then 67 else 88
        for i = 1, count do
            local offset = (i - (count + 1) * 0.5) * lane_gap
            local x = clamp(target_x + offset + math.random(-18, 18), ARENA_LEFT + 24, MAP_W - 24)
            local speed = if phase_two then 390 else 320
            spawn_boss_orb(x, -18 - math.random(0, 95), math.random(-38, 38), speed, 10, 2)
        end
    else
        -- Radial petal burst. Phase two adds a second, offset ring.
        local count = if phase_two then 14 else 10
        local speed = if phase_two then 300 else 245
        for i = 0, count - 1 do
            local a = (math.pi * 2 * i) / count + boss.time * 0.18
            spawn_boss_orb(sx, sy, math.cos(a) * speed, math.sin(a) * speed, 10, 3)
        end
        if phase_two then
            for i = 0, 7 do
                local a = (math.pi * 2 * i) / 8 - boss.time * 0.14
                spawn_boss_orb(sx, sy, math.cos(a) * 205, math.sin(a) * 205, 8, 2)
            end
        end
    end

    add_shockwave(sx, sy, if phase_two then 0xff78baff else 0xff80d8ff, 0.32, 76)
    camera:shake(0.13, 2.5)
end

local function damage_player(source_x: number)
    if player.invincible or player.hp <= 0 then return end

    local center_x = player.x + player.w * 0.5
    local away = sign(center_x - source_x)
    if away == 0 then away = if player.facing_left then 1 else -1 end

    -- Cancel every bit of the old velocity before applying clean knockback.
    player.vx = 0
    player.vy = 0
    player.vx = away * HIT_KNOCKBACK_X
    player.vy = -HIT_KNOCKBACK_Y
    player.grounded = false
    player.facing_left = away < 0
    player.jump_animation_active = false
    player.attack_state = nil
    player.attack_hit_registered = false
    player.hitstun = HIT_LOCK_TIME
    player.invincible = true
    player.invincible_timer = 0
    player.invincible_clock = 0
    player.knockback_air_pose = true
    player.stun_slide = 0
    player.landing_idle = 0
    player.hp = math.max(0, player.hp - 1)

    restart_animation("hit")
    burst_hit()

    if player.hp <= 0 then
        -- Arena checkpoint. The Bloom keeps its remaining health.
        player.hp = player.max_hp
        player.x = ARENA_LEFT + 78
        player.y = ARENA_FLOOR - player.h
        player.vx = 0
        player.vy = 0
        player.grounded = true
        player.invincible = true
        player.invincible_timer = 0
        player.knockback_air_pose = false
        player.hitstun = 0
        player.stun_slide = 0
        player.landing_idle = 0
        player.attack_state = nil
        restart_animation("idle")
    end
end

local function damage_boss(amount: number)
    if not boss.active or boss.defeated then return end
    boss.hp = math.max(0, boss.hp - amount)
    boss.hit_flash = 0.16
    burst_boss_hit(boss.x + math.random(-70, 70), boss.y + math.random(-55, 55))
    camera:shake(0.08, 2.4)
    if boss.hp <= 0 then calm_boss() end
end

local function try_slash_hit()
    if player.attack_state == nil or player.attack_hit_registered or not boss.active then return end
    if active_anim == nil then return end
    -- Only the active frames can connect, rather than the anticipation pose.
    if active_anim.frame == 0 then return end

    local center_x = player.x + player.w * 0.5
    local center_y = player.y + player.h * 0.48
    local reach = if player.attack_state == "slash_air" then SLASH_RANGE + 22 else SLASH_RANGE
    local hx = if player.facing_left then center_x - reach - 8 else center_x + 8
    local hy = center_y - 76
    local hw = reach
    local hh = 150

    local boss_left = boss.x - 142
    local boss_top = boss.y - 128
    local boss_w = 284
    local boss_h = 230

    if overlaps(hx, hy, hw, hh, boss_left, boss_top, boss_w, boss_h) then
        player.attack_hit_registered = true
        local damage = if player.attack_state == "slash_air" then 42 else if player.attack_state == "slash2" then 45 else 36
        damage_boss(damage)
    end
end

local function update_boss(dt: number)
    if not boss.started_once and player.x + player.w > ARENA_LEFT + 15 and player.y < 700 then
        start_boss()
    end

    boss.time += dt
    if boss_anim ~= nil then boss_anim:update(dt) end
    boss.x = ARENA_CENTER + math.sin(boss.time * 0.82) * 48
    boss.y = boss.base_y + math.sin(boss.time * 1.6) * 13
    if boss.hit_flash > 0 then boss.hit_flash = math.max(0, boss.hit_flash - dt) end

    if boss.defeated then
        boss.defeat_timer = math.max(0, boss.defeat_timer - dt)
        return
    end
    if not boss.active then return end

    if boss.hp <= boss.max_hp * 0.5 then boss.phase = 2 end

    if boss.windup > 0 then
        boss.windup = math.max(0, boss.windup - dt)
        if boss.windup <= 0 then
            spawn_boss_pattern(boss.warning_pattern)
            boss.attack_timer = if boss.phase == 1 then 1.48 else 0.94
        end
    else
        boss.attack_timer -= dt
        if boss.attack_timer <= 0 then
            boss.pattern_index = boss.pattern_index % 3 + 1
            boss.warning_pattern = boss.pattern_index
            boss.windup = if boss.phase == 1 then 0.58 else 0.42
        end
    end

    for i = #boss.projectiles, 1, -1 do
        local orb = boss.projectiles[i]
        orb.x += orb.vx * dt
        orb.y += orb.vy * dt
        orb.life -= dt
        orb.spin += dt * 6

        if orb.life <= 0 or orb.x < ARENA_LEFT - 160 or orb.x > MAP_W + 160 or orb.y < -150 or orb.y > MAP_H + 100 then
            table.remove(boss.projectiles, i)
        elseif overlaps(player.x, player.y, player.w, player.h, orb.x - orb.radius, orb.y - orb.radius, orb.radius * 2, orb.radius * 2) then
            damage_player(orb.x)
            table.remove(boss.projectiles, i)
        end
    end

    -- The flower's core and lower petals are hazardous on contact.
    if overlaps(player.x, player.y, player.w, player.h, boss.x - 115, 92, 230, 255) then
        damage_player(boss.x)
    end
end

-- ============================================================
-- ATTACK START
-- ============================================================

local function start_slash()
    if player.invincible or player.knockback_air_pose or player.stun_slide > 0 or player.hitstun > 0 then return end
    if player.slash_cooldown > 0 or player.attack_state ~= nil then return end

    player.landing_idle = 0
    player.jump_animation_active = false
    player.attack_hit_registered = false
    player.slash_cooldown = SLASH_COOLDOWN

    if not player.grounded then
        player.attack_state = "slash_air"
        restart_animation("slash_air")
    elseif player.attack_combo_next == 1 then
        player.attack_state = "slash1"
        player.attack_combo_next = 2
        restart_animation("slash1")
    else
        player.attack_state = "slash2"
        player.attack_combo_next = 1
        restart_animation("slash2")
    end

    burst_slash()
end

-- ============================================================
-- GAME LOAD
-- ============================================================

local game = {}

function game.load()
    load_sheet("idle", "spr/player_idle_right.png", IDLE_W, IDLE_H)
    load_sheet("move", "spr/player_move_right.png", MOVE_W, MOVE_H)
    load_sheet("fall", "spr/player_fall.png", FALL_W, FALL_H)
    load_sheet("rise", "spr/player_rise.png", RISE_W, RISE_H)
    load_sheet("hit", "spr/player_hit.png", 40, 50)
    load_sheet("stun_slide", "spr/player_stun_slide.png", 40, 50)
    load_sheet("landing_idle", "spr/player_landing_idle.png", 54, 33)
    load_sheet("slash1", "spr/player_slash_ground1.png", 99, 90)
    load_sheet("slash2", "spr/player_slash_ground2.png", 99, 90)
    load_sheet("slash_air", "spr/player_slash_air.png", 99, 90)

    animations.idle = Sheet.anim(make_frames(sheets.idle.count), IDLE_FPS)
    animations.move = Sheet.anim(make_frames(sheets.move.count), MOVE_FPS)
    animations.fall = Sheet.anim({ 0, 1, 2, 1 }, FALL_FPS)
    animations.rise = Sheet.anim({ 0, 1, 2 }, RISE_FPS)
    animations.hit = Sheet.anim({ 0 }, 1)
    animations.stun_slide = Sheet.anim({ 0 }, 1)
    animations.landing_idle = Sheet.anim({ 0, 1 }, 12, false)
    animations.slash1 = Sheet.anim({ 0, 1, 2 }, GROUND_SLASH_FPS, false)
    animations.slash2 = Sheet.anim({ 0, 1, 2 }, GROUND_SLASH_FPS, false)
    animations.slash_air = Sheet.anim(make_frames(7), AIR_SLASH_FPS, false)

    local landing_tex = gfx.image("spr/player_land.png", "nearest")
    sheets.landing_effect = Sheet.new(landing_tex, LANDING_FRAME_W, LANDING_FRAME_H)

    boss_sheet = Sheet.new(gfx.image("spr/boss_bloom.png", "nearest"), 128, 128)
    boss_anim = Sheet.anim({ 0, 1, 2, 1 }, 5)

    active_sheet = sheets.idle
    active_anim = animations.idle
    animation_type = "idle"

    camera = Camera.new(player.x + player.w * 0.5, player.y + player.h * 0.5, 1)
    camera:follow(camera_target, 7)
    update_camera_target()
    camera:set(camera_target.x, camera_target.y, 1)

    math.randomseed(82417)
    for i = 1, 145 do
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
        if jump_pointer_id == nil and inside_circle(x, y, JUMP_X, JUMP_Y, JUMP_RADIUS + 12) then
            jump_pointer_id = id
            jump_pressed_this_frame = true
            return
        end

        if slash_pointer_id == nil and inside_circle(x, y, SLASH_X, SLASH_Y, SLASH_RADIUS + 14) then
            slash_pointer_id = id
            slash_pressed_this_frame = true
            return
        end

        if joystick_pointer_id == nil and inside_circle(x, y, JOY_X, JOY_Y, JOY_RADIUS + 22) then
            joystick_pointer_id = id
            update_joystick(x, y)
        end
    elseif phase == "move" then
        if id == joystick_pointer_id then update_joystick(x, y) end
    elseif phase == "up" or phase == "cancel" then
        if id == joystick_pointer_id then
            joystick_pointer_id = nil
            reset_joystick()
        end
        if id == jump_pointer_id then jump_pointer_id = nil end
        if id == slash_pointer_id then slash_pointer_id = nil end
    end
end

-- ============================================================
-- UPDATE
-- ============================================================

function game.update(dt: number)
    dt = clamp(dt, 0, 1 / 30)

    local jump_held = jump_pointer_id ~= nil or keys:down("jump")
    local jump_pressed = jump_pressed_this_frame or keys:pressed("jump")
    local slash_pressed = slash_pressed_this_frame or keys:pressed("slash")
    jump_pressed_this_frame = false
    slash_pressed_this_frame = false
    jump_held_now = jump_held
    slash_held_now = slash_pointer_id ~= nil or keys:down("slash")

    local was_grounded = player.grounded
    local axis = keys:axis("left", "right")
    if axis == 0 then axis = joystick_x end

    player.hitstun = math.max(0, player.hitstun - dt)
    player.stun_slide = math.max(0, player.stun_slide - dt)
    player.landing_idle = math.max(0, player.landing_idle - dt)
    player.slash_cooldown = math.max(0, player.slash_cooldown - dt)

    if player.invincible then
        player.invincible_timer += dt
        player.invincible_clock += dt
        if player.invincible_timer >= INVINCIBILITY_FAILSAFE then
            player.invincible = false
        end
    end

    -- Jump rise belongs only to a player-initiated jump. A hit launch or any
    -- other upward motion uses the fall pose unless its own animation wins.
    if jump_pressed and player.grounded and player.hitstun <= 0 and player.stun_slide <= 0 and not player.knockback_air_pose then
        player.vy = -JUMP_SPEED
        player.grounded = false
        player.jump_hold_time = 0
        player.jump_animation_active = true
        player.attack_state = nil
        player.landing_idle = 0
        burst_jump_dust()
        camera:shake(0.10, 2.0)
    end

    if jump_was_held and not jump_held and player.vy < 0 and player.jump_animation_active then
        player.vy = math.max(player.vy, -SHORT_JUMP_CUT)
    end

    if slash_pressed then
        start_slash()
    end

    -- Stationary landing has a brief pose, interrupted by movement, jump or slash.
    if player.landing_idle > 0 and (math.abs(axis) > 0.05 or jump_pressed or slash_pressed) then
        player.landing_idle = 0
    end

    if player.stun_slide > 0 then
        player.vx *= math.max(0, 1 - 5.2 * dt)
    elseif player.knockback_air_pose then
        -- Keep the launch velocity intact until the knockback landing.
    elseif player.hitstun > 0 then
        -- The initial hit lock does not overwrite the knockback velocity.
    else
        if math.abs(axis) > 0.05 and player.attack_state == nil then
            player.facing_left = axis < 0
        end
        local target_vx = axis * WALK_SPEED
        local accel = if player.grounded then GROUND_ACCEL else GROUND_ACCEL * 0.62
        player.vx += clamp(target_vx - player.vx, -accel * dt, accel * dt)
    end

    if player.jump_animation_active and player.vy >= 0 then
        player.jump_animation_active = false
    end

    local gravity_scale = 1
    if jump_held and player.vy < 0 and player.jump_hold_time < JUMP_HOLD_TIME and player.hitstun <= 0 and not player.knockback_air_pose then
        gravity_scale = JUMP_HOLD_GRAVITY
        player.jump_hold_time = math.min(JUMP_HOLD_TIME, player.jump_hold_time + dt)
    end

    player.vy = math.min(player.vy + GRAVITY * gravity_scale * dt, MAX_FALL_SPEED)

    local vertical_speed_before_collision = player.vy
    local hit_x, hit_y = Collision.move_and_collide(player, player.vx * dt, player.vy * dt, platforms)
    if hit_x then player.vx = 0 end

    local landed = hit_y and vertical_speed_before_collision > 0 and not was_grounded
    if hit_y then
        if vertical_speed_before_collision > 0 then
            player.grounded = true
        else
            player.grounded = false
        end
        player.vy = 0
    else
        player.grounded = false
    end

    if landed then
        burst_landing()
        player.jump_animation_active = false
        if player.knockback_air_pose then
            -- Landing from a hit ends invulnerability and becomes a short skid.
            player.invincible = false
            player.invincible_timer = 0
            player.knockback_air_pose = false
            player.hitstun = STUN_SLIDE_TIME
            player.stun_slide = STUN_SLIDE_TIME
            player.vx *= 0.52
            player.landing_idle = 0
            player.attack_state = nil
            restart_animation("stun_slide")
        elseif math.abs(axis) <= 0.05 and player.attack_state == nil then
            player.landing_idle = 0.18
            restart_animation("landing_idle")
        end
        camera:shake(0.14, 3.0)
    end

    if player.grounded then
        player.jump_hold_time = 0
    end

    if player.grounded and math.abs(player.vx) > 40 and player.stun_slide <= 0 then
        run_dust_timer += dt
        if run_dust_timer >= 0.10 then
            run_dust_timer = 0
            particles:emit(player.x + player.w * 0.5, player.y + player.h - 2, 2, {
                angle = -90, spread = 115, min_speed = 25, max_speed = 75,
                life = 0.22, size = 4, size_end = 0,
                color = 0x8fffe0cc, color_end = 0x8fffe000,
                gravity = 300, drag = 2,
            })
        end
    else
        run_dust_timer = 0
    end

    -- Attack animation completion is explicit and returns to the appropriate
    -- movement pose. Rise remains reserved for the active jump arc.
    if player.attack_state ~= nil and active_anim ~= nil and active_anim.done then
        player.attack_state = nil
    end

    if player.knockback_air_pose and not player.grounded then
        set_animation("hit")
    elseif player.stun_slide > 0 and player.grounded then
        set_animation("stun_slide")
    elseif player.landing_idle > 0 and player.grounded then
        set_animation("landing_idle")
    elseif player.attack_state ~= nil then
        set_animation(player.attack_state)
    elseif not player.grounded then
        if player.jump_animation_active then
            set_animation("rise")
        else
            set_animation("fall")
        end
    elseif math.abs(player.vx) > 8 then
        set_animation("move")
    else
        set_animation("idle")
    end

    if active_anim ~= nil then active_anim:update(dt) end
    try_slash_hit()

    update_boss(dt)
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
    gfx.rect(0, 0, MAP_W, 520, 0x131d35ff)
    gfx.rect(0, 520, MAP_W, 560, 0x17213aff)
    gfx.rect(0, 1080, MAP_W, 560, 0x1a2940ff)
    gfx.rect(0, 1640, MAP_W, 560, 0x1c3045ff)

    for x = 0, MAP_W, 220 do gfx.line(x, 0, x, MAP_H, 1, 0x8ab4e00c) end
    for y = 0, MAP_H, 180 do gfx.line(0, y, MAP_W, y, 1, 0x8ab4e00c) end

    for _, star in stars do
        gfx.circle(star.x, star.y, star.r, gfx.rgba(150, 204, 255, star.alpha))
    end

    gfx.circle(980, 920, 210, 0x365a8018)
    gfx.circle(2480, 620, 250, 0x7b4d9b16)
    gfx.circle(3650, 300, 190, 0x3c9b8d16)

    if boss.started_once then
        gfx.rect(ARENA_LEFT, 0, MAP_W - ARENA_LEFT, MAP_H, if boss.phase == 1 then 0x260b231b else 0x35091a25)
        gfx.circle(boss.x, boss.y, 330, if boss.phase == 1 then 0xff4ca218 else 0x5f60ff24)
        gfx.circle(boss.x, boss.y, 225, if boss.phase == 1 then 0xff397c12 else 0x7d42ed20)
    end
end

-- ============================================================
-- PLATFORM DRAWING
-- ============================================================

local function draw_platforms()
    for _, p in platforms do
        if p.visible then
            gfx.rrect(p.x + 4, p.y + 7, p.w, p.h, 6, 0x080d19b0)
            gfx.rrect(p.x, p.y, p.w, p.h, 6, 0x33465fff)
            gfx.rrect(p.x + 3, p.y + 2, p.w - 6, 5, 2, p.accent or 0x75e6c0ff)
            if p.w > 120 then
                gfx.circle(p.x + 13, p.y + p.h * 0.62, 2, 0xb8f7e8ff)
                gfx.circle(p.x + p.w - 13, p.y + p.h * 0.62, 2, 0xb8f7e8ff)
            end
        end
    end
end

-- ============================================================
-- BOSS DRAWING
-- ============================================================

local function draw_boss()
    if not boss.started_once then return end
    local scale = if boss.defeated then 3.35 * (0.78 + 0.22 * clamp(boss.defeat_timer / 3.0, 0, 1)) else 3.65
    local size = 128 * scale
    local draw_x = boss.x - size * 0.5
    local draw_y = boss.y - size * 0.5

    if boss.hit_flash > 0 and math.floor(boss.hit_flash * 56) % 2 == 0 then
        gfx.circle(boss.x, boss.y, 190, 0xfff0d844)
    else
        gfx.circle(boss.x, boss.y, 177, if boss.phase == 1 then 0xff65bd28 else 0xff6b6bff)
    end

    -- Huge root tendrils behind the flower silhouette.
    local pulse = math.sin(boss.time * 2.2) * 16
    for i = -3, 3 do
        local root_x = boss.x + i * 27
        local sway = math.sin(boss.time * 1.8 + i * 0.7) * (18 + math.abs(i) * 5)
        gfx.line(root_x, boss.y + 105, root_x + sway, boss.y + 235 + pulse, 7, 0x164f45ff)
        gfx.line(root_x + sway, boss.y + 235 + pulse, root_x + sway * 0.7, boss.y + 292 + pulse, 4, 0x23735cff)
    end

    if boss.defeated then
        gfx.circle(boss.x, boss.y, 138, 0x97d9ffff)
    end
    boss_anim:draw(boss_sheet, draw_x, draw_y, size, size)

    if boss.active and boss.windup > 0 then
        local warning_t = 1 - boss.windup / (if boss.phase == 1 then 0.58 else 0.42)
        gfx.ring(boss.x, boss.y + 48, 50 + 64 * warning_t, 4, if boss.phase == 1 then 0xffb5edff else 0xffff83c9)
        gfx.ring(boss.x, boss.y + 48, 70 + 70 * warning_t, 1.5, 0xffffff99)
    end
end

local function draw_boss_projectiles()
    for _, orb in boss.projectiles do
        local color = if orb.hue == 2 then 0xffffca73 else if orb.hue == 3 then 0xffb27cff else if boss.phase == 1 then 0xff78d5ff else 0xffff79b8
        gfx.circle(orb.x, orb.y, orb.radius + 10, gfx.rgba(255, 105, 204, 45))
        gfx.circle(orb.x, orb.y, orb.radius, color)
        gfx.circle(orb.x - 3, orb.y - 3, math.max(2, orb.radius * 0.28), 0xfff6eaff)
        gfx.ring(orb.x, orb.y, orb.radius + 3, 1.6, 0xffffffff)
    end
end

-- ============================================================
-- PLAYER DRAWING
-- ============================================================

local function draw_player()
    local sheet_to_draw = active_sheet
    local alpha = 255
    if player.invincible then
        local flash_phase = math.floor(player.invincible_clock / 0.085) % 2
        if flash_phase == 0 then alpha = 86 end
    end

    if player.attack_state ~= nil then
        local attack_scale = 1.78
        local draw_w = 99 * attack_scale
        local draw_h = 90 * attack_scale
        local draw_x = player.x + player.w * 0.5 - draw_w * 0.5
        local draw_y = player.y + player.h * 0.5 - draw_h * 0.5
        local flip = player.facing_left
        active_anim:draw(sheet_to_draw, draw_x, draw_y, draw_w, draw_h, gfx.rgba(255, 255, 255, alpha), nil, flip)
        return
    end

    local draw_w = active_sheet.fw * SPRITE_SCALE
    local draw_h = active_sheet.fh * SPRITE_SCALE
    local draw_x = player.x + player.w * 0.5 - draw_w * 0.5
    local draw_y = player.y + player.h - draw_h
    if animation_type == "landing_idle" then draw_y += 5 end

    -- Hit and skid artwork face left; all other player strips face right.
    local flip = player.facing_left
    if animation_type == "hit" or animation_type == "stun_slide" then
        flip = not player.facing_left
    end

    active_anim:draw(sheet_to_draw, draw_x, draw_y, draw_w, draw_h, gfx.rgba(255, 255, 255, alpha), nil, flip)
end

local function draw_landing_effect()
    if not landing_effect_active then return end
    local frame = math.min(LANDING_FRAME_COUNT - 1, math.floor(landing_effect_time * LANDING_FPS))
    local size = LANDING_FRAME_W * 2
    local top = landing_effect_y - size
    sheets.landing_effect:draw(frame, landing_effect_x - size, top, size, size)
    sheets.landing_effect:draw(frame + LANDING_FRAME_COUNT, landing_effect_x, top, size, size)
end

-- ============================================================
-- MINIMAP
-- ============================================================

local MINI_PANEL_X, MINI_PANEL_Y = 738, 14
local MINI_PANEL_W, MINI_PANEL_H = 208, 124
local MINI_X, MINI_Y = 749, 39
local MINI_W, MINI_H = 186, 93

local function draw_minimap()
    gfx.rrect(MINI_PANEL_X, MINI_PANEL_Y, MINI_PANEL_W, MINI_PANEL_H, 10, 0x0b1224e8)
    gfx.text("ROOM MAP", MINI_PANEL_X + 12, MINI_PANEL_Y + 8, 10, 0xc8d9f0ff)
    gfx.rrect(MINI_X, MINI_Y, MINI_W, MINI_H, 4, 0x17253bff)

    for _, p in platforms do
        if p.map_visible then
            local x = MINI_X + (p.x / MAP_W) * MINI_W
            local y = MINI_Y + (p.y / MAP_H) * MINI_H
            local w = math.max(1, (p.w / MAP_W) * MINI_W)
            local h = math.max(1, (p.h / MAP_H) * MINI_H)
            gfx.rect(x, y, w, h, p.accent or 0x75e6c0ff)
        end
    end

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

    local px = MINI_X + ((player.x + player.w * 0.5) / MAP_W) * MINI_W
    local py = MINI_Y + ((player.y + player.h * 0.5) / MAP_H) * MINI_H
    gfx.circle(px, py, 3.5, 0xff8bcbff)
    gfx.ring(px, py, 6, 1.2, 0xffffffff)
    if boss.active then
        local bx = MINI_X + (boss.x / MAP_W) * MINI_W
        local by = MINI_Y + ((boss.y + 90) / MAP_H) * MINI_H
        gfx.circle(bx, by, 3.5, 0xffff79b8)
    end
end

-- ============================================================
-- TOUCH UI + HUD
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

local function draw_slash_button()
    local pressed = slash_held_now or player.attack_state ~= nil
    local fill = if pressed then 0xb95b9aff else 0x4d315dee
    local rim = if pressed then 0xffffc8f0 else 0xd19ee8dd
    gfx.circle(SLASH_X, SLASH_Y, SLASH_RADIUS, 0x091322d0)
    gfx.ring(SLASH_X, SLASH_Y, SLASH_RADIUS, 4, rim)
    gfx.circle(SLASH_X, SLASH_Y, 37, fill)
    gfx.ring(SLASH_X, SLASH_Y, 27, 2, 0xffe5f7ff)
    gfx.text("SLASH", SLASH_X - 23, SLASH_Y - 7, 11, 0xffffffff)
    gfx.text("X / J", SLASH_X - 15, SLASH_Y + 10, 8, 0xffe1f1ff)
end

local function draw_player_hp()
    gfx.rrect(16, 14, 220, 62, 9, 0x0b1224e8)
    gfx.text("PLAYER", 29, 24, 10, 0xaec5e5ff)
    for i = 1, player.max_hp do
        local x = 34 + (i - 1) * 32
        local col = if i <= player.hp then 0xff77baff else 0x45536bff
        gfx.circle(x, 53, 7.5, col)
        gfx.ring(x, 53, 9, 1, 0xc6e5ffff)
    end
end

local function draw_boss_hud()
    if not boss.started_once then return end
    gfx.rrect(260, 14, 444, 54, 9, 0x0b1022ed)
    local label = if boss.defeated then "THE BLOOM // DEFEATED" else if boss.phase == 1 then "THE BLOOM // AWAKENED" else "THE BLOOM // OVERGROWN"
    gfx.text(label, 278, 22, 12, 0xffd5ebff)
    gfx.rrect(278, 42, 408, 13, 4, 0x39253fff)
    local fraction = if boss.defeated then 0 else boss.hp / boss.max_hp
    gfx.rrect(280, 44, 404 * fraction, 9, 3, if boss.phase == 1 then 0x75d6aaff else 0xff75baff)
    if boss.defeated then gfx.text("THE GARDEN IS QUIET", 408, 78, 13, 0xd5f7e8ff) end
end

local function draw_hud()
    draw_player_hp()
    draw_minimap()
    draw_boss_hud()
    draw_joystick()
    draw_slash_button()
    draw_jump_button()
    gfx.text("A / D MOVE     SPACE JUMP     X / J SLASH", 278, 82, 10, 0xb4c7e0cc)
end

-- ============================================================
-- DRAW
-- ============================================================

function game.draw()
    gfx.clear(0x10172aff)
    camera:apply()
    draw_background_world()
    draw_platforms()
    draw_boss()
    draw_boss_projectiles()
    draw_shockwaves()
    draw_landing_effect()
    particles:draw()
    draw_player()
    camera:reset()
    draw_hud()
end

return game
