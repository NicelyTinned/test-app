--!strict

engine.config({
    title = "Photoshop Flowery: Bloomfall",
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
local MAP_W, MAP_H = 1320, 660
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
-- Forgiving platforming: grace period after leaving a ledge and buffered input
-- shortly before touching down. Both values are seconds.
local COYOTE_TIME = 0.12
local JUMP_BUFFER_TIME = 0.14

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

local JOY_X, JOY_Y = 105, 475
local JOY_RADIUS = 50
local JOY_TRAVEL = 29
local JOY_DEADZONE = 0.16

local JUMP_X, JUMP_Y = 858, 475
local JUMP_RADIUS = 48
local SLASH_X, SLASH_Y = 740, 475
local SLASH_RADIUS = 45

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
local START_GROUND_Y = 520

local player: any = {
    x = 220,
    y = START_GROUND_Y - PLAYER_H,
    w = PLAYER_W,
    h = PLAYER_H,
    vx = 0,
    vy = 0,
    grounded = true,
    facing_left = false,
    jump_hold_time = 0,
    jump_animation_active = false,
    coyote_timer = COYOTE_TIME,
    jump_buffer_timer = 0,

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

local ARENA_LEFT = 180
local ARENA_FLOOR = 520

-- A broad combat floor with scattered cover, not a climb-to-the-boss staircase.
-- Highest top is y=445, only 75 units above the floor. A full held jump reaches
-- about 209 units; after the short-jump cut, this ledge needs only ~0.13s of hold.
local platforms: { any } = {
    { x = 0, y = ARENA_FLOOR, w = MAP_W, h = 140, visible = true, map_visible = true, kind = "floor", accent = 0x67d9c4ff },
    { x = 320, y = 466, w = 112, h = 54, visible = true, map_visible = true, kind = "cover", accent = 0x759ff1ff },
    { x = 580, y = 445, w = 148, h = 18, visible = true, map_visible = true, kind = "ledge", accent = 0xffca79ff },
    { x = 825, y = 450, w = 136, h = 70, visible = true, map_visible = true, kind = "cover", accent = 0x9b83e8ff },
    { x = 1080, y = 470, w = 92, h = 50, visible = true, map_visible = true, kind = "cover", accent = 0x759ff1ff },
    { x = -80, y = -200, w = 80, h = MAP_H + 500, visible = false, map_visible = false },
    { x = MAP_W, y = -200, w = 80, h = MAP_H + 500, visible = false, map_visible = false },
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
local boss_camera_focus = false
local boss_focus_x = 0

local function update_camera_target()
    if boss_camera_focus then
        local half_view = W / (2 * 0.82)
        camera_target.x = clamp((player.x + player.w * 0.5 + boss_focus_x) * 0.5 + 24, half_view, MAP_W - half_view)
        camera_target.y = 270
    else
        camera_target.x = clamp(player.x + player.w * 0.5, W * 0.5, MAP_W - W * 0.5)
        camera_target.y = clamp(player.y + player.h * 0.5, H * 0.5, MAP_H - H * 0.5)
    end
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
-- BOSS ENCOUNTER: PHOTOSHOP FLOWERY
-- ============================================================

local ARENA_CENTER = 1000
local boss: any = {
    x = ARENA_CENTER,
    y = 245,
    base_y = 245,
    active = false,
    defeated = false,
    started_once = false,
    hp = 1000,
    max_hp = 1000,
    phase = 1,
    time = 0,
    pattern_index = 0,
    attack_timer = 1.4,
    windup = 0,
    warning_pattern = 1,
    hit_flash = 0,
    defeat_timer = 0,
    phase_transition_timer = 0,
    projectiles = {},
    beam = nil,
}

local function calm_boss()
    if boss.defeated then return end
    boss.defeated = true
    boss.active = false
    boss.defeat_timer = 3.2
    boss.projectiles = {}
    boss.beam = nil
    camera:shake(0.9, 16)
    add_shockwave(boss.x, boss.y - 65, 0xffd1f0ff, 1.1, 430)
    particles:burst(boss.x, boss.y - 35, 150, {
        angle = -90, spread = 360, min_speed = 90, max_speed = 470,
        life = 1.35, life_variance = 0.45, size = 12, size_end = 0,
        color = 0xffb7efff, color_end = 0xff72b900,
        gravity = 125, drag = 0.82, shape = "circle",
    })
end

local function start_boss()
    if boss.started_once then return end
    boss.started_once = true
    boss.active = true
    boss_camera_focus = true
    boss_focus_x = boss.x
    boss.attack_timer = 1.25
    camera:shake(0.8, 13)
    add_shockwave(boss.x, boss.y - 70, 0xffff8cdb, 1.0, 390)
    particles:burst(boss.x, boss.y - 55, 76, {
        angle = -90, spread = 180, min_speed = 80, max_speed = 350,
        life = 1.0, life_variance = 0.28, size = 10, size_end = 0,
        color = 0xffff84c9, color_end = 0xff7fd8ff,
        gravity = 150, drag = 0.95, shape = "circle",
    })
end

local function spawn_boss_orb(x: number, y: number, vx: number, vy: number, radius: number?, hue: number?, kind: string?)
    table.insert(boss.projectiles, {
        x = x, y = y, vx = vx, vy = vy,
        life = 4.6, radius = radius or 11,
        hue = hue or 1,
        kind = kind or "petal",
        spin = math.random() * 8 - 4,
    })
end

local function spawn_boss_pattern(pattern: number)
    if boss.defeated then return end
    local sx, sy = boss.x - 4, boss.y - 72
    local phase_two = boss.phase == 2

    if pattern == 1 then
        -- Camera-flash fan: the CRT eye locks on, then fires a spread of image shards.
        local target_x = player.x + player.w * 0.5
        local target_y = player.y + player.h * 0.45
        local base = math.atan2(target_y - sy, target_x - sx)
        local count = if phase_two then 9 else 5
        local spread = if phase_two then 0.17 else 0.21
        local speed = if phase_two then 405 else 325
        for i = 1, count do
            local angle = base + (i - (count + 1) * 0.5) * spread
            spawn_boss_orb(sx, sy, math.cos(angle) * speed, math.sin(angle) * speed, if phase_two then 13 else 11, 1, "camera")
        end
    elseif pattern == 2 then
        -- Full-width scanline. The warning is visible long enough to jump over it.
        boss.beam = {
            y = ARENA_FLOOR - 30,
            state = "warning",
            timer = if phase_two then 0.42 else 0.62,
            duration = if phase_two then 0.42 else 0.32,
            hit = false,
        }
    elseif pattern == 3 then
        -- The flower throws a rotating radial crown of petals; phase two adds a second ring.
        local count = if phase_two then 18 else 12
        local speed = if phase_two then 345 else 270
        for i = 0, count - 1 do
            local a = (math.pi * 2 * i) / count + boss.time * 0.22
            spawn_boss_orb(sx, sy, math.cos(a) * speed, math.sin(a) * speed, 11, 3, "petal")
        end
        if phase_two then
            for i = 0, 9 do
                local a = (math.pi * 2 * i) / 10 - boss.time * 0.18
                spawn_boss_orb(sx, sy, math.cos(a) * 225, math.sin(a) * 225, 8, 2, "petal")
            end
        end
    else
        -- Falling photo cards arrive in staggered lanes; gaps stay open for movement.
        local count = if phase_two then 8 else 5
        local target_x = player.x + player.w * 0.5
        local lane_gap = if phase_two then 100 else 132
        for i = 1, count do
            local offset = (i - (count + 1) * 0.5) * lane_gap
            local x = clamp(target_x + offset + math.random(-22, 22), ARENA_LEFT + 24, MAP_W - 24)
            local speed = if phase_two then 505 else 415
            spawn_boss_orb(x, -32 - math.random(0, 100), math.random(-28, 28), speed, if phase_two then 13 else 11, 2, "shard")
        end
    end

    add_shockwave(sx, sy, if phase_two then 0xffff76cd else 0xff80d8ff, 0.30, 92)
    camera:shake(0.15, if phase_two then 3.3 else 2.6)
end

local function damage_player(source_x: number)
    if player.invincible or player.hp <= 0 then return end

    local center_x = player.x + player.w * 0.5
    local away = sign(center_x - source_x)
    if away == 0 then away = if player.facing_left then 1 else -1 end

    -- Cancel all current movement before applying the hit launch.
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
        -- Arena checkpoint. The boss keeps its current health and phase.
        player.hp = player.max_hp
        player.x = ARENA_LEFT + 155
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
    boss.hit_flash = 0.18
    burst_boss_hit(boss.x + math.random(-115, 115), boss.y + math.random(-90, 105))
    camera:shake(0.09, 2.8)
    if boss.hp <= 0 then calm_boss() end
end

local function try_slash_hit()
    if player.attack_state == nil or player.attack_hit_registered or not boss.active then return end
    if active_anim == nil then return end
    -- Only the active swing frames can connect, not the anticipation pose.
    if active_anim.frame == 0 then return end

    local center_x = player.x + player.w * 0.5
    local center_y = player.y + player.h * 0.48
    local reach = if player.attack_state == "slash_air" then SLASH_RANGE + 24 else SLASH_RANGE
    local hx = if player.facing_left then center_x - reach - 8 else center_x + 8
    local hy = center_y - 76
    local hw = reach
    local hh = 150

    -- Broad lower-petal hitbox matches the large visible boss art.
    local boss_left = boss.x - 210
    local boss_top = boss.y + 45
    local boss_w = 420
    local boss_h = 265

    if overlaps(hx, hy, hw, hh, boss_left, boss_top, boss_w, boss_h) then
        player.attack_hit_registered = true
        local damage = if player.attack_state == "slash_air" then 48 else if player.attack_state == "slash2" then 46 else 38
        damage_boss(damage)
    end
end

local function update_boss(dt: number)
    if not boss.started_once and player.x + player.w > ARENA_LEFT + 180 then
        start_boss()
    end

    boss.time += dt
    if boss_anim ~= nil then boss_anim:update(dt) end
    boss.x = ARENA_CENTER + math.sin(boss.time * 0.76) * 22
    boss.y = boss.base_y + math.sin(boss.time * 1.55) * 11
    boss_focus_x = boss.x
    if boss.hit_flash > 0 then boss.hit_flash = math.max(0, boss.hit_flash - dt) end

    if boss.defeated then
        boss.defeat_timer = math.max(0, boss.defeat_timer - dt)
        return
    end
    if not boss.active then return end

    if boss.hp <= boss.max_hp * 0.5 and boss.phase == 1 then
        boss.phase = 2
        boss.phase_transition_timer = 1.25
        boss.windup = 0
        boss.beam = nil
        boss.projectiles = {}
        boss.attack_timer = 1.15
        camera:shake(0.7, 12)
        add_shockwave(boss.x, boss.y - 70, 0xffff67cc, 0.8, 330)
        particles:burst(boss.x, boss.y - 70, 70, {
            angle = -90, spread = 360, min_speed = 100, max_speed = 330,
            life = 0.85, life_variance = 0.25, size = 10, size_end = 0,
            color = 0xffff62d0, color_end = 0xff947cff,
            gravity = 100, drag = 0.9, shape = "circle",
        })
    end

    if boss.phase_transition_timer > 0 then
        boss.phase_transition_timer = math.max(0, boss.phase_transition_timer - dt)
    elseif boss.windup > 0 then
        boss.windup = math.max(0, boss.windup - dt)
        if boss.windup <= 0 then
            spawn_boss_pattern(boss.warning_pattern)
            boss.attack_timer = if boss.phase == 1 then 1.42 else 0.92
        end
    else
        boss.attack_timer -= dt
        if boss.attack_timer <= 0 then
            boss.pattern_index = boss.pattern_index % 4 + 1
            boss.warning_pattern = boss.pattern_index
            boss.windup = if boss.phase == 1 then 0.66 else 0.46
        end
    end

    if boss.beam ~= nil then
        local beam = boss.beam
        beam.timer -= dt
        if beam.timer <= 0 then
            if beam.state == "warning" then
                beam.state = "active"
                beam.timer = beam.duration
                beam.hit = false
                camera:shake(0.12, 3.1)
            else
                boss.beam = nil
            end
        elseif beam.state == "active" and not beam.hit then
            if player.y < beam.y + 14 and player.y + player.h > beam.y - 14
                and player.x + player.w > ARENA_LEFT and player.x < MAP_W then
                beam.hit = true
                damage_player(boss.x)
            end
        end
    end

    for i = #boss.projectiles, 1, -1 do
        local orb = boss.projectiles[i]
        orb.x += orb.vx * dt
        orb.y += orb.vy * dt
        orb.life -= dt
        orb.spin += dt * (if orb.kind == "shard" then 4.2 else 6.5)

        if orb.life <= 0 or orb.x < ARENA_LEFT - 160 or orb.x > MAP_W + 160 or orb.y < -180 or orb.y > MAP_H + 100 then
            table.remove(boss.projectiles, i)
        elseif overlaps(player.x, player.y, player.w, player.h, orb.x - orb.radius, orb.y - orb.radius, orb.radius * 2, orb.radius * 2) then
            damage_player(orb.x)
            table.remove(boss.projectiles, i)
        end
    end

    -- The roots are dangerous at floor level; the CRT and petals remain slashable.
    if overlaps(player.x, player.y, player.w, player.h, boss.x - 128, ARENA_FLOOR - 165, 256, 165) then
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

    boss_sheet = Sheet.new(gfx.image("spr/photoshop_flowery.png", "linear"), 512, 512)
    boss_anim = Sheet.anim({ 0, 1, 2, 1 }, 3.4)

    active_sheet = sheets.idle
    active_anim = animations.idle
    animation_type = "idle"

    camera = Camera.new(player.x + player.w * 0.5, player.y + player.h * 0.5, 1)
    camera:follow(camera_target, 7)
    update_camera_target()
    camera:set(camera_target.x, camera_target.y, 1)

    math.randomseed(82417)
    for i = 1, 92 do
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

    -- Remember a fresh jump press briefly so an early press is honored on
    -- the first frame after landing. Refresh coyote time while grounded;
    -- it then counts down after walking/falling off any platform.
    if jump_pressed then
        player.jump_buffer_timer = JUMP_BUFFER_TIME
    else
        player.jump_buffer_timer = math.max(0, player.jump_buffer_timer - dt)
    end
    if player.grounded then
        player.coyote_timer = COYOTE_TIME
    else
        player.coyote_timer = math.max(0, player.coyote_timer - dt)
    end
    -- Do not queue a jump through hitstun or the stunned landing skid.
    if player.hitstun > 0 or player.stun_slide > 0 or player.knockback_air_pose then
        player.jump_buffer_timer = 0
    end

    if player.invincible then
        player.invincible_timer += dt
        player.invincible_clock += dt
        if player.invincible_timer >= INVINCIBILITY_FAILSAFE then
            player.invincible = false
        end
    end

    -- A buffered press can start a jump while grounded or during the coyote
    -- window just after leaving a ledge. Consume it exactly once on launch.
    -- A hit launch or any other upward motion still uses the fall pose unless
    -- its own animation wins.
    local can_start_jump = player.jump_buffer_timer > 0
        and (player.grounded or player.coyote_timer > 0)
        and player.hitstun <= 0
        and player.stun_slide <= 0
        and not player.knockback_air_pose
    if can_start_jump then
        player.jump_buffer_timer = 0
        player.coyote_timer = 0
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
    local target_zoom = if boss_camera_focus then 0.82 else 1
    camera.zoom += (target_zoom - camera.zoom) * math.min(1, dt * 3.2)
    camera:update(dt)
    jump_was_held = jump_held
end

-- ============================================================
-- WORLD BACKGROUND
-- ============================================================

local function draw_background_world()
    gfx.rect(0, 0, MAP_W, MAP_H, 0x090d1bff)
    gfx.rect(0, 0, MAP_W, 220, 0x111329ff)
    gfx.rect(0, 220, MAP_W, 190, 0x19152eff)
    gfx.rect(0, 410, MAP_W, 110, 0x241a36ff)

    for x = 0, MAP_W, 88 do gfx.line(x, 0, x, ARENA_FLOOR, 1, 0x8e83c012) end
    for y = 24, ARENA_FLOOR, 64 do gfx.line(0, y, MAP_W, y, 1, 0x9c8ce00d) end

    for _, star in stars do
        gfx.circle(star.x, star.y, star.r, gfx.rgba(180, 190, 255, star.alpha))
    end

    -- Distant silhouettes and the arena's low, wide sightline.
    gfx.rect(0, 365, 120, 155, 0x17162dff)
    gfx.rect(120, 400, 95, 120, 0x1c1835ff)
    gfx.rect(1180, 382, 140, 138, 0x17162dff)
    gfx.rect(1090, 420, 90, 100, 0x1c1835ff)
    gfx.circle(320, 165, 170, 0x4b3f8b16)
    gfx.circle(760, 110, 210, 0xff478b12)

    if boss.started_once then
        local pulse = 1 + math.sin(boss.time * 2.2) * 0.04
        gfx.circle(boss.x, boss.y - 66, 275 * pulse, if boss.phase == 1 then 0xff3d8c2a else 0xff9d268e)
        gfx.circle(boss.x, boss.y - 66, 195 * pulse, if boss.phase == 1 then 0xa44d2618 else 0xff45a51c)
        if boss.phase == 2 then
            for i = 0, 5 do
                local gx = (i * 257 + math.floor(boss.time * 60) * 13) % MAP_W
                gfx.rect(gx, 0, 2 + (i % 3), ARENA_FLOOR, 0x5d9fd11a)
            end
        end
    end

    -- Scuffed lane markings break up the otherwise flat combat floor.
    for i = 0, 8 do
        local x = 70 + i * 145
        gfx.line(x, 500, x + 52, 500, 2, 0xd7d2b52a)
        gfx.circle(x + 20, 515, 2, 0xffe0bc48)
    end
end

-- ============================================================
-- PLATFORM DRAWING
-- ============================================================

local function draw_platforms()
    for _, p in platforms do
        if p.visible then
            if p.kind == "floor" then
                gfx.rect(p.x, p.y + 8, p.w, p.h, 0x101322ff)
                gfx.rect(p.x, p.y, p.w, 11, 0x4b596fff)
                gfx.rect(p.x, p.y + 2, p.w, 4, p.accent or 0x67d9c4ff)
                for x = p.x + 30, p.x + p.w - 20, 92 do
                    gfx.line(x, p.y + 15, x + 32, p.y + p.h - 10, 1, 0x8fa0b21b)
                    gfx.rect(x + 14, p.y + 24, 2, 2, 0xd3d4c3aa)
                end
            else
                gfx.rrect(p.x + 4, p.y + 7, p.w, p.h, 6, 0x070b18d0)
                gfx.rrect(p.x, p.y, p.w, p.h, 5, if p.kind == "cover" then 0x35435eff else 0x46506bff)
                gfx.rrect(p.x + 3, p.y + 2, p.w - 6, 5, 2, p.accent or 0x75e6c0ff)
                gfx.line(p.x + 8, p.y + p.h - 9, p.x + p.w - 8, p.y + p.h - 9, 1, 0xb6c0d033)
                if p.kind == "cover" then
                    gfx.rect(p.x + 12, p.y + 15, 3, 3, 0xffd8c7aa)
                    gfx.rect(p.x + p.w - 20, p.y + p.h - 17, 4, 2, 0xffd8c7aa)
                end
            end
        end
    end
end

-- ============================================================
-- BOSS DRAWING
-- ============================================================

local function draw_boss()
    if not boss.started_once then return end

    local defeat_scale = if boss.defeated then 0.72 + 0.28 * clamp(boss.defeat_timer / 3.2, 0, 1) else 1
    local pulse = 1 + math.sin(boss.time * 2.35) * 0.014
    local size = 445 * defeat_scale * pulse
    local rotation = math.sin(boss.time * 1.05) * 0.022
    local draw_x = boss.x - size * 0.5
    local draw_y = boss.y - size * 0.5
    local tint = if boss.hit_flash > 0 and math.floor(boss.hit_flash * 58) % 2 == 0 then 0xffffffff else 0xfff5f1ff

    -- A soft halo and root tendrils connect the floating flower to the battlefield.
    gfx.circle(boss.x, boss.y - 70, 205 * pulse, if boss.phase == 1 then 0xff8c4f20 else 0xd02b3818)
    gfx.circle(boss.x, boss.y - 70, 138 * pulse, 0xf65c1914)
    local roots_y = boss.y + size * 0.41
    for i = -4, 4 do
        local root_x = boss.x + i * 42
        local sway = math.sin(boss.time * 1.7 + i * 0.73) * (10 + math.abs(i) * 2)
        local elbow_x = root_x + sway
        local tip_x = elbow_x + math.sin(boss.time * 1.2 + i) * 7
        gfx.line(root_x, roots_y, elbow_x, roots_y + 34, 8, 0x174e43ff)
        gfx.line(elbow_x, roots_y + 34, tip_x, ARENA_FLOOR - 4, 5, 0x26745cff)
        gfx.circle(tip_x, ARENA_FLOOR - 4, 2.5, 0x62b78aff)
    end
    boss_anim:draw(boss_sheet, draw_x, draw_y, size, size, tint, rotation)

    if boss.active then
        -- Selection/crop handles and a CRT target bracket: the arena is being edited live.
        local left, top = boss.x - 214, boss.y - 244
        local right, bottom = boss.x + 214, boss.y + 244
        local c = if boss.phase == 1 then 0xa7f4ffff else 0xff78dfff
        gfx.line(left, top, left + 42, top, 2, c)
        gfx.line(left, top, left, top + 42, 2, c)
        gfx.line(right - 42, top, right, top, 2, c)
        gfx.line(right, top, right, top + 42, 2, c)
        gfx.line(left, bottom - 42, left, bottom, 2, c)
        gfx.line(left, bottom, left + 42, bottom, 2, c)
        gfx.line(right - 42, bottom, right, bottom, 2, c)
        gfx.line(right, bottom - 42, right, bottom, 2, c)
        for _, pt in { { left, top }, { right, top }, { left, bottom }, { right, bottom } } do
            gfx.rrect(pt[1] - 4, pt[2] - 4, 8, 8, 1, 0xf8fbffff)
        end

        local core_x, core_y = boss.x, boss.y - 72
        local reticle = if boss.windup > 0 then 83 + math.sin(boss.time * 18) * 9 else 69 + math.sin(boss.time * 3) * 4
        gfx.ring(core_x, core_y, reticle, 2.2, if boss.phase == 1 then 0xffb1eaff else 0xffff8cdd)
        gfx.line(core_x - reticle - 12, core_y, core_x - reticle + 9, core_y, 2, 0xffffffff)
        gfx.line(core_x + reticle - 9, core_y, core_x + reticle + 12, core_y, 2, 0xffffffff)
        gfx.line(core_x, core_y - reticle - 12, core_x, core_y - reticle + 9, 2, 0xffffffff)
        gfx.line(core_x, core_y + reticle - 9, core_x, core_y + reticle + 12, 2, 0xffffffff)

        -- Small floating camera panels, deliberately derived from the one boss image.
        gfx.rrect(boss.x - 302, boss.y - 154, 78, 48, 5, 0xd80b1427)
        gfx.rrect(boss.x - 297, boss.y - 149, 68, 31, 2, 0x9c344cff)
        gfx.text("CAM 01", boss.x - 290, boss.y - 142, 8, 0xf3f7ffff)
        gfx.rrect(boss.x + 220, boss.y + 82, 72, 45, 5, 0xd80b1427)
        gfx.rect(boss.x + 228, boss.y + 90, 56, 2, 0xff79c8ff)
        gfx.rect(boss.x + 228, boss.y + 98, 35, 2, 0x91d9ffff)
        gfx.text("LAYER 07", boss.x + 228, boss.y + 108, 8, 0xe5edffff)

        if boss.phase == 2 then
            -- Corrupted scanline slices flicker across the flower in its second phase.
            for i = 0, 10 do
                local gy = boss.y - 188 + i * 34
                local gx = boss.x - 170 + ((i * 41 + math.floor(boss.time * 78)) % 220)
                gfx.rect(gx, gy, 42 + (i % 3) * 19, 2, 0xff70c977)
            end
        end

        if boss.windup > 0 then
            local warning_t = 1 - boss.windup / (if boss.phase == 1 then 0.66 else 0.46)
            gfx.ring(core_x, core_y, 96 + 85 * warning_t, 3, if boss.phase == 1 then 0xffffb5e8 else 0xffff5bc9)
            if boss.warning_pattern == 2 then
                gfx.line(ARENA_LEFT, ARENA_FLOOR - 30, MAP_W, ARENA_FLOOR - 30, 2 + warning_t * 2, 0xff6bbd99)
            elseif boss.warning_pattern == 4 then
                local target = player.x + player.w * 0.5
                for i = -2, 2 do
                    local x = clamp(target + i * 132, ARENA_LEFT + 24, MAP_W - 24)
                    gfx.line(x, 0, x, ARENA_FLOOR, 1.5, 0xff77c855)
                end
            end
        end
    end

    if boss.phase_transition_timer > 0 then
        gfx.rrect(boss.x - 185, boss.y + 195, 370, 38, 7, 0xe20c1028)
        gfx.text("IMAGE CORRUPTED // REBUILDING", boss.x - 145, boss.y + 208, 10, 0xffff8bdb)
    end
    if boss.defeated then
        gfx.ring(boss.x, boss.y - 70, 175 + (3.2 - boss.defeat_timer) * 75, 4, 0x9cddffff)
    end
end

local function draw_boss_projectiles()
    if boss.beam ~= nil then
        local beam = boss.beam
        if beam.state == "warning" then
            gfx.line(ARENA_LEFT, beam.y, MAP_W, beam.y, 3, 0xff6dbd99)
            for x = ARENA_LEFT, MAP_W, 28 do
                gfx.rect(x, beam.y - 5, 12, 10, 0xff89d855)
            end
        else
            gfx.rect(ARENA_LEFT, beam.y - 15, MAP_W - ARENA_LEFT, 30, 0xf452a455)
            gfx.rect(ARENA_LEFT, beam.y - 4, MAP_W - ARENA_LEFT, 8, 0xffe5ffff)
            gfx.line(ARENA_LEFT, beam.y - 20, MAP_W, beam.y - 20, 2, 0xffb6eaff)
        end
    end

    for _, orb in boss.projectiles do
        local color = if orb.hue == 2 then 0xffffca73 else if orb.hue == 3 then 0xffb27cff else if boss.phase == 1 then 0xff78d5ff else 0xffff79b8
        if orb.kind == "shard" or orb.kind == "camera" then
            local w = if orb.kind == "camera" then orb.radius * 2.2 else orb.radius * 1.65
            local h = if orb.kind == "camera" then orb.radius * 1.15 else orb.radius * 2.0
            gfx.rect(orb.x - w * 0.5 - 5, orb.y - h * 0.5 - 5, w + 10, h + 10, 0xff80d055, orb.spin)
            gfx.rect(orb.x - w * 0.5, orb.y - h * 0.5, w, h, color, orb.spin)
            gfx.line(orb.x - w * 0.3, orb.y, orb.x + w * 0.3, orb.y, 2, 0xffffffff)
        else
            gfx.circle(orb.x, orb.y, orb.radius + 10, gfx.rgba(255, 105, 204, 45))
            gfx.circle(orb.x, orb.y, orb.radius, color)
            gfx.circle(orb.x - 3, orb.y - 3, math.max(2, orb.radius * 0.28), 0xfff6eaff)
            gfx.ring(orb.x, orb.y, orb.radius + 3, 1.6, 0xffffffff)
        end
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
    gfx.text("BATTLEFIELD", MINI_PANEL_X + 12, MINI_PANEL_Y + 8, 10, 0xc8d9f0ff)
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
    gfx.text("MOVE", JOY_X - 16, JOY_Y + 54, 10, 0xc4d2e7ff)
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
    local label = if boss.defeated then "PHOTOSHOP FLOWERY // DELETED" else if boss.phase == 1 then "PHOTOSHOP FLOWERY // EDITING" else "PHOTOSHOP FLOWERY // CORRUPTED"
    gfx.text(label, 278, 22, 12, 0xffd5ebff)
    gfx.rrect(278, 42, 408, 13, 4, 0x39253fff)
    local fraction = if boss.defeated then 0 else boss.hp / boss.max_hp
    gfx.rrect(280, 44, 404 * fraction, 9, 3, if boss.phase == 1 then 0xb34b9dff else 0xff4e8fff)
    if boss.defeated then gfx.text("THE IMAGE HAS BEEN ERASED", 386, 78, 13, 0xffc6f5ff) end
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
