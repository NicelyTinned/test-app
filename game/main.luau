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
local MAP_W, MAP_H = 2500, 1050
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

local HIT_KNOCKBACK_X = 400
local HIT_KNOCKBACK_Y = 520
local HIT_LOCK_TIME = 0.36
local STUN_SLIDE_TIME = 0.30
local INVINCIBILITY_FAILSAFE = 2.7

local GROUND_SLASH_FPS = 15
local AIR_SLASH_FPS = 21
local SLASH_COOLDOWN = 0.18
local SLASH_RANGE = 190

-- Lives, health and recovery windows.
local MAX_LIVES = 3
local PLAYER_MAX_HP = 100
-- One-knob difficulty: multiplies every hit the player takes (1.0 = as tuned,
-- 1.5 = harder, 0.7 = easier). Per-attack values live in spawn_boss_pattern.
local DAMAGE_SCALE = 1.0
local POST_HIT_GRACE = 0.9      -- extra i-frames after landing from a knockback
local RESPAWN_GRACE = 2.0       -- i-frames after losing a life
local RESTART_DELAY = 1.2       -- stops button-mashing from skipping the end screen

-- Jump pads: a launch far above a normal jump. Slashing while pad-launched
-- is a CRIT on the boss.
local PAD_LAUNCH_SPEED = 1150
local PAD_COOLDOWN = 0.35
local CRIT_MULTIPLIER = 1.6

-- Falling "Healing Brush" drops.
local HEAL_AMOUNT = 30
local HEAL_RADIUS = 17
local HEAL_FALL_SPEED = 150
local HEAL_GROUND_LIFE = 14
local HEAL_INTERVAL = 16
local HEAL_LOW_HP_INTERVAL = 6

-- Camera. The boss fight is framed much closer than before (was 0.40).
local BOSS_ZOOM = 0.82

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

local function with_alpha(color: number, alpha: number): number
    return math.floor(color / 256) * 256 + clamp(math.floor(alpha), 0, 255)
end

local function text_center(text: string, cx: number, y: number, size: number, color: number)
    gfx.text(text, cx - #text * size * 0.32, y, size, color)
end

local function rect_hits_circle(rx: number, ry: number, rw: number, rh: number, cx: number, cy: number, r: number): boolean
    local qx = clamp(cx, rx, rx + rw)
    local qy = clamp(cy, ry, ry + rh)
    local dx, dy = cx - qx, cy - qy
    return dx * dx + dy * dy <= r * r
end

-- ============================================================
-- INPUT MAP
-- ============================================================

local keys = InputMap.new()
keys:bind("left", { "a", "left" })
keys:bind("right", { "d", "right" })
keys:bind("jump", { "space", "w", "up" })
keys:bind("slash", { "x", "j", "z" })
keys:bind("restart", { "r" })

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
local START_GROUND_Y = 860

local player: any = {
    x = 250,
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

    hp = PLAYER_MAX_HP,
    max_hp = PLAYER_MAX_HP,

    dead = false,
    pad_launch = false,
}

-- Everything about the current run lives in one table (keeps the file well
-- under Luau's 200-local limit and makes restarting a single reset).
local run: any = {
    state = "playing", -- "playing" | "gameover" | "victory"
    state_time = 0,
    clock = 0,
    lives = MAX_LIVES,
    zoom_kick = 0,
    banner = nil,
    pickups = {},
    popups = {},
    pickup_timer = 10,
    clear_hazards = false,
    tap = false,
}

local function show_banner(title: string, sub: string, duration: number, color: number)
    run.banner = { title = title, sub = sub, timer = duration, max = duration, color = color }
end

-- Damage uses a compact centre box, not the transparent sprite silhouette.
-- Movement/platform collision still uses the full body rectangle above.
local function player_hurtbox(): (number, number, number, number)
    local width, height = 14, 14
    return player.x + player.w * 0.5 - width * 0.5,
        player.y + player.h * 0.5 - height * 0.5, width, height
end

local function hurtbox_overlaps(x: number, y: number, w: number, h: number): boolean
    local hx, hy, hw, hh = player_hurtbox()
    return overlaps(hx, hy, hw, hh, x, y, w, h)
end

local function hurtbox_in_circle(cx: number, cy: number, radius: number): boolean
    local hx, hy, hw, hh = player_hurtbox()
    local qx = clamp(cx, hx, hx + hw)
    local qy = clamp(cy, hy, hy + hh)
    local dx, dy = cx - qx, cy - qy
    return dx * dx + dy * dy <= radius * radius
end

-- ============================================================
-- LARGE ROOM / PLATFORM LAYOUT
-- ============================================================

local ARENA_LEFT = 90
local ARENA_FLOOR = 860

-- A larger open battlefield with low cover. Highest top is 790, only 70 units
-- above the floor, well below the maximum held-jump apex (~209 units).
local platforms: { any } = {
    { x = 0, y = ARENA_FLOOR, w = MAP_W, h = 190, visible = true, map_visible = true, kind = "floor", accent = 0x67d9c4ff },
    { x = 430, y = 812, w = 130, h = 48, visible = true, map_visible = true, kind = "cover", accent = 0x759ff1ff },
    { x = 760, y = 790, w = 160, h = 18, visible = true, map_visible = true, kind = "ledge", accent = 0xffca79ff },
    { x = 1110, y = 815, w = 145, h = 45, visible = true, map_visible = true, kind = "cover", accent = 0x9b83e8ff },
    { x = 1530, y = 800, w = 170, h = 60, visible = true, map_visible = true, kind = "cover", accent = 0x759ff1ff },
    { x = 1880, y = 818, w = 130, h = 42, visible = true, map_visible = true, kind = "cover", accent = 0x9b83e8ff },
    { x = -80, y = -300, w = 80, h = MAP_H + 600, visible = false, map_visible = false },
    { x = MAP_W, y = -300, w = 80, h = MAP_H + 600, visible = false, map_visible = false },
}

for _, platform in platforms do
    platform.solid = true
end

-- Jump pads sit on the floor between the cover blocks. They are triggers, not
-- solids, so they are deliberately NOT in the platforms list.
local pads: { any } = {}
for _, px in { 640, 1350, 2140 } do
    table.insert(pads, { x = px, y = ARENA_FLOOR - 14, w = 76, h = 14, cooldown = 0, squish = 0 })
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
local boss_core_sheet: any = nil
local boss_claw_sheet: any = nil
local boss_nuke_sheet: any = nil
local boss_vines_sheet: any = nil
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
        -- Close framing: lean toward the player (with a little look-ahead in
        -- the facing direction) but keep the boss in view, and keep the floor
        -- and the core both on screen.
        local half_view = W / (2 * BOSS_ZOOM)
        local lead = if player.facing_left then -70 else 70
        local px = player.x + player.w * 0.5 + lead
        local want = px * 0.72 + boss_focus_x * 0.28
        -- Keep the boss core in frame when both fit, but the PLAYER always wins:
        -- never let the camera leave them off-screen.
        want = clamp(want, boss_focus_x - (half_view - 130), boss_focus_x + (half_view - 130))
        local pcx = player.x + player.w * 0.5
        want = clamp(want, pcx - (half_view - 110), pcx + (half_view - 110))
        camera_target.x = clamp(want, half_view, MAP_W - half_view)
        local py = player.y + player.h * 0.5
        camera_target.y = clamp(600 + (py - 837) * 0.5, 540, 620)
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

local ARENA_CENTER = 1430
local boss: any = {
    x = ARENA_CENTER,
    y = 445,
    base_y = 445,
    active = false,
    defeated = false,
    started_once = false,
    hp = 2200,
    max_hp = 2200,
    phase = 1,
    time = 0,
    pattern_index = 0,
    attack_timer = 1.9,
    windup = 0,
    warning_pattern = 1,
    hit_flash = 0,
    defeat_timer = 0,
    phase_transition_timer = 0,
    projectiles = {},
    hazards = {},
    sweep = nil,
}

-- ============================================================
-- POPUPS, JUMP PADS, HEALING DROPS
-- ============================================================

local function add_popup(x: number, y: number, text: string, color: number, size: number)
    table.insert(run.popups, { x = x, y = y, text = text, color = color, size = size, life = 0.85, max_life = 0.85 })
end

local function update_popups(dt: number)
    for i = #run.popups, 1, -1 do
        local popup = run.popups[i]
        popup.life -= dt
        popup.y -= 55 * dt
        if popup.life <= 0 then table.remove(run.popups, i) end
    end
    if run.banner ~= nil then
        run.banner.timer -= dt
        if run.banner.timer <= 0 then run.banner = nil end
    end
end

local function launch_from_pad(pad: any)
    local cx = pad.x + pad.w * 0.5
    player.vy = -PAD_LAUNCH_SPEED
    player.grounded = false
    player.pad_launch = true
    player.jump_animation_active = true
    player.jump_hold_time = JUMP_HOLD_TIME -- no extra hold-gravity on top of the launch
    player.coyote_timer = 0
    player.jump_buffer_timer = 0
    player.landing_idle = 0
    player.attack_state = nil
    player.attack_hit_registered = false

    pad.cooldown = PAD_COOLDOWN
    pad.squish = 1
    particles:burst(cx, pad.y, 26, {
        angle = -90, spread = 55, min_speed = 150, max_speed = 400,
        life = 0.45, life_variance = 0.12, size = 7, size_end = 0,
        color = 0x6df0ffff, color_end = 0x6df0ff00,
        gravity = 220, drag = 1.2, shape = "circle",
    })
    add_shockwave(cx, pad.y, 0x6df0ffff, 0.32, 90)
    camera:shake(0.12, 3.0)
    run.zoom_kick = math.min(0.14, run.zoom_kick + 0.03)
end

local function update_pads(dt: number)
    for _, pad in pads do
        pad.cooldown = math.max(0, pad.cooldown - dt)
        pad.squish = math.max(0, pad.squish - dt * 4)
        if pad.cooldown <= 0 and player.hitstun <= 0 and not player.knockback_air_pose
            and overlaps(player.x, player.y + player.h - 14, player.w, 18, pad.x, pad.y, pad.w, pad.h) then
            launch_from_pad(pad)
        end
    end

    -- Short cyan trail while pad-launched so the CRIT window is readable.
    if player.pad_launch and not player.grounded then
        particles:emit(player.x + player.w * 0.5, player.y + player.h * 0.5, 1, {
            angle = 90, spread = 40, min_speed = 10, max_speed = 40,
            life = 0.3, size = 6, size_end = 0,
            color = 0x6df0ffaa, color_end = 0x6df0ff00,
            gravity = 0, drag = 2,
        })
    end
end

local function spawn_heal_drop()
    local view_top = camera.y - H / (2 * camera.zoom) - 60
    local px = player.x + player.w * 0.5
    -- Land somewhere within the visible width, but not right on the player:
    -- grabbing it should be a small decision, not a freebie.
    local offset = math.random(140, 480) * (if math.random() < 0.5 then -1 else 1)
    local x = clamp(px + offset, ARENA_LEFT + 80, MAP_W - 80)
    table.insert(run.pickups, {
        x = x, base_x = x, y = view_top, t = 0,
        phase = math.random() * 6.28, state = "fall", life = HEAL_GROUND_LIFE,
    })
end

local function update_pickups(dt: number)
    if boss.active and not boss.defeated then
        run.pickup_timer -= dt
        -- Rubber-band: a struggling player gets help sooner.
        if player.hp < player.max_hp * 0.4 and run.pickup_timer > HEAL_LOW_HP_INTERVAL then
            run.pickup_timer = HEAL_LOW_HP_INTERVAL
        end
        if run.pickup_timer <= 0 then
            if #run.pickups < 2 then spawn_heal_drop() end
            run.pickup_timer = HEAL_INTERVAL
        end
    end

    for i = #run.pickups, 1, -1 do
        local item = run.pickups[i]
        item.t += dt
        local remove = false

        if item.state == "fall" then
            local prev_y = item.y
            item.y += HEAL_FALL_SPEED * dt
            item.x = item.base_x + math.sin(item.t * 2.4 + item.phase) * 22
            for _, plat in platforms do
                if plat.visible and item.x >= plat.x - 6 and item.x <= plat.x + plat.w + 6
                    and prev_y + HEAL_RADIUS <= plat.y + 2 and item.y + HEAL_RADIUS >= plat.y then
                    item.y = plat.y - HEAL_RADIUS
                    item.state = "ground"
                    item.life = HEAL_GROUND_LIFE
                    particles:burst(item.x, plat.y - 4, 10, {
                        angle = -90, spread = 120, min_speed = 40, max_speed = 120,
                        life = 0.35, size = 5, size_end = 0,
                        color = 0x8fffd0ff, color_end = 0x8fffd000,
                        gravity = 300, drag = 1.5, shape = "circle",
                    })
                    break
                end
            end
        else
            item.life -= dt
            if item.life <= 0 then remove = true end
        end

        -- Only collectable when it would actually heal, so a full-health
        -- player can leave it for later (until it times out).
        if not remove and player.hp < player.max_hp
            and rect_hits_circle(player.x, player.y, player.w, player.h, item.x, item.y, HEAL_RADIUS + 8) then
            local healed = math.min(HEAL_AMOUNT, player.max_hp - player.hp)
            player.hp += healed
            add_popup(item.x, item.y - 24, "+" .. tostring(healed) .. " HP", 0x8fffc8ff, 18)
            add_shockwave(item.x, item.y, 0x8fffc8ff, 0.4, 80)
            particles:burst(item.x, item.y, 22, {
                angle = -90, spread = 360, min_speed = 60, max_speed = 200,
                life = 0.5, size = 6, size_end = 0,
                color = 0x8fffc8ff, color_end = 0x8fffc800,
                gravity = -60, drag = 1.2, shape = "circle",
            })
            remove = true
        end

        if remove then table.remove(run.pickups, i) end
    end
end

local function calm_boss()
    if boss.defeated then return end
    boss.defeated = true
    boss.active = false
    boss.defeat_timer = 3.2
    boss.projectiles = {}
    boss.hazards = {}
    boss.sweep = nil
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
    boss.attack_timer = 1.6
    run.pickup_timer = 10
    run.zoom_kick = 0.08
    show_banner("PHOTOSHOP FLOWERY", "Launch off the jump pads, then slash the core for CRITS", 3.6, 0xffb1eaff)
    camera:shake(0.8, 13)
    add_shockwave(boss.x, boss.y - 70, 0xffff8cdb, 1.0, 390)
    particles:burst(boss.x, boss.y - 55, 76, {
        angle = -90, spread = 180, min_speed = 80, max_speed = 350,
        life = 1.0, life_variance = 0.28, size = 10, size_end = 0,
        color = 0xffff84c9, color_end = 0xff7fd8ff,
        gravity = 150, drag = 0.95, shape = "circle",
    })
end

local function spawn_boss_orb(x: number, y: number, vx: number, vy: number, radius: number, kind: string, damage: number)
    table.insert(boss.projectiles, {
        x = x, y = y, vx = vx, vy = vy, life = 5.0,
        radius = radius, kind = kind, damage = damage,
        spin = math.random() * 8 - 4,
    })
end

local function respawn_player()
    player.x = ARENA_LEFT + 145
    player.y = ARENA_FLOOR - player.h
    player.vx, player.vy = 0, 0
    player.grounded = true
    player.hp = player.max_hp
    player.invincible = true
    player.invincible_timer = INVINCIBILITY_FAILSAFE - RESPAWN_GRACE
    player.invincible_clock = 0
    player.knockback_air_pose = false
    player.hitstun = 0
    player.stun_slide = 0
    player.landing_idle = 0
    player.attack_state = nil
    player.attack_hit_registered = false
    player.pad_launch = false
    player.jump_animation_active = false
    player.jump_buffer_timer = 0
    restart_animation("idle")

    local x = player.x + player.w * 0.5
    local y = player.y + player.h * 0.5
    add_shockwave(x, y, 0x8fffe0ff, 0.5, 130)
    particles:burst(x, y, 30, {
        angle = -90, spread = 360, min_speed = 70, max_speed = 230,
        life = 0.6, size = 7, size_end = 0,
        color = 0x8fffe0ff, color_end = 0x8fffe000,
        gravity = -40, drag = 1.2, shape = "circle",
    })
end

local function lose_life()
    local x = player.x + player.w * 0.5
    local y = player.y + player.h * 0.5
    run.lives = math.max(0, run.lives - 1)
    run.zoom_kick = 0.12
    -- Hazards are cleared by game.update AFTER the boss update. Replacing the
    -- tables here would pull them out from under the loops that call us.
    run.clear_hazards = true
    camera:shake(0.5, 9)
    add_shockwave(x, y, 0xff83d8ff, 0.7, 220)
    particles:burst(x, y, 70, {
        angle = -90, spread = 360, min_speed = 90, max_speed = 360,
        life = 0.9, life_variance = 0.3, size = 9, size_end = 0,
        color = 0xff9bd6ff, color_end = 0xff9bd600,
        gravity = 200, drag = 0.9, shape = "circle",
    })

    if run.lives <= 0 then
        player.dead = true
        player.vx, player.vy = 0, 0
        run.state = "gameover"
        run.state_time = 0
        run.banner = nil
        return
    end

    respawn_player()
    local sub = if run.lives == 1 then "1 LIFE LEFT" else tostring(run.lives) .. " LIVES LEFT"
    show_banner("LIFE LOST", sub, 2.4, 0xff8fb2ff)
end

local function damage_player(amount: number, source_x: number)
    if run.state ~= "playing" or player.invincible or player.hp <= 0 then return end

    amount = math.max(1, math.floor(amount * DAMAGE_SCALE + 0.5))
    player.hp = math.max(0, player.hp - amount)
    if player.hp <= 0 then
        lose_life()
        return
    end

    local center_x = player.x + player.w * 0.5
    local away = sign(center_x - source_x)
    if away == 0 then away = if player.facing_left then 1 else -1 end

    -- Cancel current movement, then apply a readable knockback launch.
    player.vx = away * HIT_KNOCKBACK_X
    player.vy = -HIT_KNOCKBACK_Y
    player.grounded = false
    player.facing_left = away < 0
    player.jump_animation_active = false
    player.pad_launch = false
    player.attack_state = nil
    player.attack_hit_registered = false
    player.hitstun = HIT_LOCK_TIME
    player.invincible = true
    player.invincible_timer = 0
    player.invincible_clock = 0
    player.knockback_air_pose = true
    player.stun_slide = 0
    player.landing_idle = 0

    add_popup(center_x, player.y - 8, "-" .. tostring(amount), 0xff9aa8ff, 17)
    run.zoom_kick = math.min(0.14, run.zoom_kick + 0.05)
    restart_animation("hit")
    burst_hit()
end

local function damage_boss(amount: number, crit: boolean, hit_x: number, hit_y: number)
    if not boss.active or boss.defeated then return end
    boss.hp = math.max(0, boss.hp - amount)
    boss.hit_flash = 0.18
    burst_boss_hit(hit_x, hit_y)
    camera:shake(0.09, 3.2)
    run.zoom_kick = math.min(0.14, run.zoom_kick + 0.015)

    if crit then
        add_shockwave(hit_x, hit_y, 0xffe27aff, 0.38, 130)
        particles:burst(hit_x, hit_y, 30, {
            angle = -90, spread = 360, min_speed = 120, max_speed = 360,
            life = 0.5, size = 8, size_end = 0,
            color = 0xffe27aff, color_end = 0xffa03000,
            gravity = 160, drag = 1.2, shape = "circle",
        })
        camera:shake(0.16, 5.0)
        run.zoom_kick = math.min(0.14, run.zoom_kick + 0.04)
        add_popup(hit_x, hit_y - 30, "CRIT " .. tostring(amount), 0xffe27aff, 24)
    else
        add_popup(hit_x, hit_y - 30, tostring(amount), 0xffffffff, 17)
    end

    if boss.hp <= 0 then calm_boss() end
end

local function try_slash_hit()
    if player.attack_state == nil or player.attack_hit_registered or not boss.active then return end
    if active_anim == nil or active_anim.frame == 0 then return end

    local center_x = player.x + player.w * 0.5
    local center_y = player.y + player.h * 0.48
    local reach = if player.attack_state == "slash_air" then SLASH_RANGE + 35 else SLASH_RANGE
    local hx = if player.facing_left then center_x - reach - 12 else center_x + 12
    local hy = center_y - 170
    local hw = reach
    local hh = 245

    -- The vulnerable region is the central CRT/flesh core; the giant visual
    -- claws are not free bonus hitboxes.
    local boss_left = boss.x - 355
    local boss_top = boss.y - 315
    local boss_w = 710
    local boss_h = 600

    if overlaps(hx, hy, hw, hh, boss_left, boss_top, boss_w, boss_h) then
        player.attack_hit_registered = true
        local damage = if player.attack_state == "slash_air" then 48 else if player.attack_state == "slash2" then 46 else 38
        -- Pad-launched slashes land on the exposed core: bonus damage.
        local crit = player.pad_launch and not player.grounded
        if crit then damage = math.floor(damage * CRIT_MULTIPLIER) end
        damage_boss(damage, crit, hx + hw * 0.5, center_y - 40)
    end
end

local function warn_boss_pattern(pattern: number)
    boss.warning_pattern = pattern
    boss.windup = if boss.phase == 1 then 1.12 else 0.86
    boss.warn_xs = {}
    local target = clamp(player.x + player.w * 0.5, ARENA_LEFT + 100, MAP_W - 100)
    if pattern == 1 then
        local offsets = if boss.phase == 1 then { -170, 160 } else { -330, -110, 110, 330 }
        for _, offset in offsets do table.insert(boss.warn_xs, clamp(target + offset, ARENA_LEFT + 90, MAP_W - 90)) end
    elseif pattern == 2 then
        local offsets = if boss.phase == 1 then { -205, 0, 205 } else { -420, -210, 0, 210, 420 }
        for _, offset in offsets do table.insert(boss.warn_xs, clamp(target + offset, ARENA_LEFT + 70, MAP_W - 70)) end
    end
    add_shockwave(boss.x, boss.y - 90, if boss.phase == 1 then 0xffa9edff else 0xffff79ce, 0.24, 110)
end

local function spawn_boss_pattern(pattern: number)
    if boss.defeated then return end
    local target_x = clamp(player.x + player.w * 0.5, ARENA_LEFT + 80, MAP_W - 80)
    local phase_two = boss.phase == 2

    if pattern == 1 then
        -- Falling photo-nukes: floor markers appear before bombs land and detonate.
        local lanes = if phase_two then { -330, -110, 110, 330 } else { -175, 175 }
        for i, offset in lanes do
            local x = clamp(target_x + offset + math.random(-24, 24), ARENA_LEFT + 80, MAP_W - 80)
            table.insert(boss.projectiles, {
                x = x, y = -125 - (i - 1) * 95, vx = math.random(-14, 14), vy = if phase_two then 510 else 430,
                life = 6.5, radius = 22, kind = "nuke", stage = "fall", damage = if phase_two then 20 else 16,
                blast_radius = if phase_two then 166 else 142, blast_timer = 0, hit = false,
            })
        end
    elseif pattern == 2 then
        -- Delayed vine spam. The tell stays visible while roots are still harmless.
        for i, x in boss.warn_xs do
            table.insert(boss.hazards, {
                kind = "vine", x = x, width = if phase_two then 122 else 110,
                height = if phase_two then 208 else 184,
                state = "warning", timer = 0.92 + (i - 1) * 0.13,
                active_time = if phase_two then 0.56 else 0.48,
                damage = if phase_two then 11 else 9, hit = false,
            })
        end
    elseif pattern == 3 then
        -- A huge claw sweeps across the floor after a long horizontal tell.
        local from_right = player.x < MAP_W * 0.58
        boss.sweep = {
            x = if from_right then MAP_W + 260 else ARENA_LEFT - 260,
            y = ARENA_FLOOR - 230,
            vx = if from_right then -760 else 760,
            state = "warning", timer = if phase_two then 0.74 else 0.94,
            active_time = 4.0, damage = if phase_two then 15 else 13,
            hit = false,
        }
    elseif pattern == 4 then
        -- CRT eye salvo: angled shots converge toward the player's last position.
        local tx, ty = target_x, player.y + player.h * 0.46
        local count = if phase_two then 7 else 5
        local speed = if phase_two then 490 else 420
        for eye = -1, 1, 2 do
            local sx = boss.x + eye * 135
            local sy = boss.y - 105
            local base = math.atan2(ty - sy, tx - sx)
            for i = 1, count do
                local spread = (i - (count + 1) * 0.5) * (if phase_two then 0.105 else 0.13)
                local angle = base + spread
                spawn_boss_orb(sx, sy, math.cos(angle) * speed, math.sin(angle) * speed, 15, "eye", if phase_two then 6 else 5)
            end
        end
    else
        -- Gapped radial petal bloom: a rotating fan with lanes to run through.
        local count = if phase_two then 20 else 14
        local speed = if phase_two then 345 else 285
        local gap_angle = boss.time * 0.23
        for i = 0, count - 1 do
            local angle = (math.pi * 2 * i) / count + gap_angle
            if i % 5 ~= 0 then
                spawn_boss_orb(boss.x, boss.y + 10, math.cos(angle) * speed, math.sin(angle) * speed, 12, "petal", if phase_two then 5 else 4)
            end
        end
    end

    camera:shake(0.16, if phase_two then 4.2 else 3.0)
end

local function update_boss(dt: number)
    if not boss.started_once and player.x + player.w > ARENA_LEFT + 355 then
        start_boss()
    end

    boss.time += dt
    if boss_anim ~= nil then boss_anim:update(dt) end
    -- Flowery is not stationary: it drifts across the arena and changes height.
    boss.x = ARENA_CENTER + math.sin(boss.time * 0.52) * 130 + math.sin(boss.time * 1.11) * 28
    boss.y = boss.base_y + math.sin(boss.time * 1.38) * 27 + math.sin(boss.time * 0.63) * 18
    boss_focus_x = boss.x
    if boss.hit_flash > 0 then boss.hit_flash = math.max(0, boss.hit_flash - dt) end

    if boss.defeated then
        boss.defeat_timer = math.max(0, boss.defeat_timer - dt)
        return
    end
    if not boss.active then return end

    if boss.hp <= boss.max_hp * 0.52 and boss.phase == 1 then
        boss.phase = 2
        boss.phase_transition_timer = 1.65
        boss.windup = 0
        boss.projectiles = {}
        boss.hazards = {}
        boss.sweep = nil
        boss.attack_timer = 1.5
        spawn_heal_drop()
        run.zoom_kick = 0.1
        camera:shake(0.9, 16)
        add_shockwave(boss.x, boss.y - 90, 0xffff67cc, 1.0, 430)
        particles:burst(boss.x, boss.y - 90, 100, {
            angle = -90, spread = 360, min_speed = 120, max_speed = 400,
            life = 1.0, life_variance = 0.32, size = 12, size_end = 0,
            color = 0xffff62d0, color_end = 0xff8d79ff,
            gravity = 100, drag = 0.9, shape = "circle",
        })
    end

    if boss.phase_transition_timer > 0 then
        boss.phase_transition_timer = math.max(0, boss.phase_transition_timer - dt)
    elseif boss.windup > 0 then
        boss.windup = math.max(0, boss.windup - dt)
        if boss.windup <= 0 then
            spawn_boss_pattern(boss.warning_pattern)
            boss.attack_timer = if boss.phase == 1 then 1.9 else 1.4
        end
    else
        boss.attack_timer -= dt
        if boss.attack_timer <= 0 then
            boss.pattern_index = boss.pattern_index % 5 + 1
            warn_boss_pattern(boss.pattern_index)
        end
    end

    -- Projectiles: bombs fall and then detonate; eye shots and petals use the
    -- small player hurtbox rather than the full sprite rectangle.
    for i = #boss.projectiles, 1, -1 do
        local shot = boss.projectiles[i]
        if shot.kind == "nuke" then
            if shot.stage == "fall" then
                shot.x += shot.vx * dt
                shot.y += shot.vy * dt
                shot.life -= dt
                if shot.y >= ARENA_FLOOR - 76 then
                    shot.y = ARENA_FLOOR - 76
                    shot.stage = "blast"
                    shot.blast_timer = 0.62
                    shot.hit = false
                    add_shockwave(shot.x, ARENA_FLOOR - 8, 0xffffd26b, 0.52, shot.blast_radius)
                    particles:burst(shot.x, ARENA_FLOOR - 6, 34, {
                        angle = -90, spread = 150, min_speed = 100, max_speed = 310,
                        life = 0.55, life_variance = 0.15, size = 10, size_end = 0,
                        color = 0xfff1a85b, color_end = 0xf15f4200,
                        gravity = 390, drag = 1.1, shape = "circle",
                    })
                    camera:shake(0.22, 5.0)
                end
            else
                shot.blast_timer -= dt
                if not shot.hit and hurtbox_in_circle(shot.x, ARENA_FLOOR - 24, shot.blast_radius) then
                    shot.hit = true
                    damage_player(shot.damage, shot.x)
                end
                if shot.blast_timer <= 0 then table.remove(boss.projectiles, i) end
            end
        else
            shot.x += shot.vx * dt
            shot.y += shot.vy * dt
            shot.life -= dt
            shot.spin += dt * 5.5
            if shot.life <= 0 or shot.x < ARENA_LEFT - 220 or shot.x > MAP_W + 220 or shot.y < -300 or shot.y > MAP_H + 160 then
                table.remove(boss.projectiles, i)
            elseif hurtbox_overlaps(shot.x - shot.radius, shot.y - shot.radius, shot.radius * 2, shot.radius * 2) then
                damage_player(shot.damage, shot.x)
                table.remove(boss.projectiles, i)
            end
        end
    end

    -- Vines only become dangerous after their visible warning delay.
    for i = #boss.hazards, 1, -1 do
        local hazard = boss.hazards[i]
        hazard.timer -= dt
        if hazard.timer <= 0 then
            if hazard.state == "warning" then
                hazard.state = "active"
                hazard.timer = hazard.active_time
                hazard.hit = false
                particles:burst(hazard.x, ARENA_FLOOR - 8, 24, {
                    angle = -90, spread = 70, min_speed = 90, max_speed = 240,
                    life = 0.42, size = 8, size_end = 0,
                    color = 0xffa5ec68, color_end = 0x9e438200,
                    gravity = 330, drag = 1.2,
                })
                camera:shake(0.11, 2.5)
            else
                table.remove(boss.hazards, i)
            end
        elseif hazard.state == "active" and not hazard.hit then
            local vx = hazard.x - hazard.width * 0.5
            if hurtbox_overlaps(vx, ARENA_FLOOR - hazard.height, hazard.width, hazard.height) then
                hazard.hit = true
                damage_player(hazard.damage, hazard.x)
            end
        end
    end

    -- One traveling claw with a distinct windup and a narrow damaging centre.
    if boss.sweep ~= nil then
        local sweep = boss.sweep
        if sweep.state == "warning" then
            sweep.timer -= dt
            if sweep.timer <= 0 then
                sweep.state = "active"
                camera:shake(0.18, 4.5)
            end
        else
            sweep.x += sweep.vx * dt
            sweep.active_time -= dt
            if not sweep.hit and hurtbox_overlaps(sweep.x - 108, sweep.y + 58, 216, 156) then
                sweep.hit = true
                damage_player(sweep.damage, sweep.x)
            end
            if sweep.active_time <= 0 or sweep.x < ARENA_LEFT - 600 or sweep.x > MAP_W + 600 then
                boss.sweep = nil
            end
        end
    end
end

-- ============================================================
-- ATTACK START
-- ============================================================

local function start_slash()
    if player.knockback_air_pose or player.stun_slide > 0 or player.hitstun > 0 then return end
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
-- RESTART
-- ============================================================

local function reset_game()
    player.x = 250
    player.y = START_GROUND_Y - PLAYER_H
    player.vx, player.vy = 0, 0
    player.grounded = true
    player.facing_left = false
    player.jump_hold_time = 0
    player.jump_animation_active = false
    player.coyote_timer = COYOTE_TIME
    player.jump_buffer_timer = 0
    player.hitstun = 0
    player.invincible = false
    player.invincible_timer = 0
    player.invincible_clock = 0
    player.knockback_air_pose = false
    player.stun_slide = 0
    player.landing_idle = 0
    player.attack_state = nil
    player.attack_hit_registered = false
    player.attack_combo_next = 1
    player.slash_cooldown = 0
    player.hp = PLAYER_MAX_HP
    player.max_hp = PLAYER_MAX_HP
    player.dead = false
    player.pad_launch = false

    boss.x = ARENA_CENTER
    boss.y = boss.base_y
    boss.active = false
    boss.defeated = false
    boss.started_once = false
    boss.hp = boss.max_hp
    boss.phase = 1
    boss.time = 0
    boss.pattern_index = 0
    boss.attack_timer = 1.9
    boss.windup = 0
    boss.warning_pattern = 1
    boss.warn_xs = {}
    boss.hit_flash = 0
    boss.defeat_timer = 0
    boss.phase_transition_timer = 0
    boss.projectiles = {}
    boss.hazards = {}
    boss.sweep = nil

    run.state = "playing"
    run.state_time = 0
    run.lives = MAX_LIVES
    run.zoom_kick = 0
    run.banner = nil
    run.pickups = {}
    run.popups = {}
    run.pickup_timer = 10
    run.clear_hazards = false
    run.tap = false

    for _, pad in pads do
        pad.cooldown = 0
        pad.squish = 0
    end
    table.clear(shockwaves)

    boss_camera_focus = false
    boss_focus_x = ARENA_CENTER
    restart_animation("idle")
    update_camera_target()
    camera:set(camera_target.x, camera_target.y, 1)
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

    boss_core_sheet = Sheet.new(gfx.image("spr/flowery_core.png", "linear"), 672, 672)
    boss_claw_sheet = Sheet.new(gfx.image("spr/flowery_claw.png", "linear"), 572, 614)
    boss_nuke_sheet = Sheet.new(gfx.image("spr/flowery_nuke.png", "linear"), 367, 467)
    boss_vines_sheet = Sheet.new(gfx.image("spr/flowery_vines.png", "linear"), 596, 510)
    boss_anim = Sheet.anim({ 0, 1, 2, 1 }, 2.8)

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
        run.tap = true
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

    run.clock += dt

    -- Game over / victory: gameplay is frozen, effects keep playing, and any
    -- jump, slash, R or tap starts a fresh run after a short delay.
    if run.state ~= "playing" then
        run.state_time += dt
        update_popups(dt)
        update_vfx(dt)
        update_camera_target()
        local end_zoom = if run.state == "gameover" then 1.0 else BOSS_ZOOM
        camera.zoom += (end_zoom - camera.zoom) * math.min(1, dt * 3.0)
        camera:update(dt)
        local restart_pressed = jump_pressed or slash_pressed or keys:pressed("restart") or run.tap
        run.tap = false
        jump_was_held = jump_held
        if run.state_time > RESTART_DELAY and restart_pressed then reset_game() end
        return
    end
    run.tap = false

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

    if jump_was_held and not jump_held and player.vy < 0 and player.jump_animation_active and not player.pad_launch then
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
        player.pad_launch = false
        if player.knockback_air_pose then
            -- Landing from a hit ends invulnerability and becomes a short skid.
            player.invincible = true
            player.invincible_timer = INVINCIBILITY_FAILSAFE - POST_HIT_GRACE
            player.invincible_clock = 0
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
        player.pad_launch = false
    end

    update_pads(dt)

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

    if run.clear_hazards then
        run.clear_hazards = false
        boss.projectiles = {}
        boss.hazards = {}
        boss.sweep = nil
        if boss.windup > 0 then boss.windup = 0 end
        boss.attack_timer = math.max(boss.attack_timer, 2.0)
    end

    update_pickups(dt)
    update_popups(dt)

    if boss.defeated and boss.defeat_timer <= 0 and run.state == "playing" then
        run.state = "victory"
        run.state_time = 0
    end

    update_vfx(dt)
    update_camera_target()
    run.zoom_kick *= math.max(0, 1 - dt * 5)
    local target_zoom = if boss_camera_focus then BOSS_ZOOM + run.zoom_kick else 1
    camera.zoom += (target_zoom - camera.zoom) * math.min(1, dt * 4.5)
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
    gfx.circle(540, 250, 270, 0x4b3f8b16)
    gfx.circle(1660, 180, 330, 0xff478b12)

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
    for i = 0, 14 do
        local x = 55 + i * 145
        gfx.line(x, ARENA_FLOOR - 23, x + 52, ARENA_FLOOR - 23, 2, 0xd7d2b52a)
        gfx.circle(x + 20, ARENA_FLOOR - 7, 2, 0xffe0bc48)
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
    local pulse = 1 + math.sin(boss.time * 2.15) * 0.012
    local body_size = 860 * defeat_scale * pulse
    local tint = if boss.hit_flash > 0 and math.floor(boss.hit_flash * 68) % 2 == 0 then 0xffffc5d9 else 0xfff6f0ff

    -- A root mass sits behind the body, with independently moving giant claws.
    local roots_size_w, roots_size_h = 640 * defeat_scale, 548 * defeat_scale
    if boss_vines_sheet ~= nil then
        boss_vines_sheet:draw(0, boss.x - roots_size_w * 0.5, boss.y + 155, roots_size_w, roots_size_h, 0xd2e6bfff)
    end

    local sway = math.sin(boss.time * 1.8) * 0.22 + math.sin(boss.time * 0.73) * 0.10
    if boss_claw_sheet ~= nil then
        boss_claw_sheet:draw(0, boss.x - 860, boss.y - 285, 575, 620, 0xffe2e9d9, -sway, true)
        boss_claw_sheet:draw(0, boss.x + 285, boss.y - 285, 575, 620, 0xffe2e9d9, sway, false)
    end

    gfx.circle(boss.x, boss.y - 70, 390 * pulse, if boss.phase == 1 then 0xff8c4f24 else 0xd02b3818)
    gfx.circle(boss.x, boss.y - 70, 280 * pulse, 0x885c1915)
    if boss_core_sheet ~= nil and boss_anim ~= nil then
        boss_anim:draw(boss_core_sheet, boss.x - body_size * 0.5, boss.y - body_size * 0.5, body_size, body_size, tint)
    end

    -- Animated hanging roots connect the monster to the floor of the arena.
    local roots_y = boss.y + 275
    for i = -5, 5 do
        local root_x = boss.x + i * 46
        local sway_x = math.sin(boss.time * 1.65 + i * 0.7) * (18 + math.abs(i) * 3)
        local elbow_x = root_x + sway_x
        gfx.line(root_x, roots_y, elbow_x, roots_y + 46, 11, 0x244e3aff)
        gfx.line(elbow_x, roots_y + 46, elbow_x + math.sin(boss.time + i) * 12, ARENA_FLOOR - 4, 6, 0x39734fff)
    end

    if boss.active then
        local core_x, core_y = boss.x, boss.y - 105
        local reticle = if boss.windup > 0 then 126 + math.sin(boss.time * 17) * 14 else 100 + math.sin(boss.time * 3) * 7
        gfx.ring(core_x, core_y, reticle, 3, if boss.phase == 1 then 0xffb1eaff else 0xffff8cdd)
        gfx.line(core_x - reticle - 22, core_y, core_x - reticle + 14, core_y, 3, 0xffffffff)
        gfx.line(core_x + reticle - 14, core_y, core_x + reticle + 22, core_y, 3, 0xffffffff)
        gfx.line(core_x, core_y - reticle - 22, core_x, core_y - reticle + 14, 3, 0xffffffff)
        gfx.line(core_x, core_y + reticle - 14, core_x, core_y + reticle + 22, 3, 0xffffffff)

        -- Floating camera UI panels are scaled up to match the boss's visual footprint.
        gfx.rrect(boss.x - 545, boss.y - 225, 132, 72, 8, 0xd80b1427)
        gfx.rrect(boss.x - 535, boss.y - 215, 112, 45, 3, 0x9c344cff)
        gfx.text("CAM 01 // REC", boss.x - 526, boss.y - 204, 12, 0xf3f7ffff)
        gfx.rrect(boss.x + 405, boss.y + 95, 122, 68, 8, 0xd80b1427)
        gfx.rect(boss.x + 419, boss.y + 109, 92, 3, 0xff79c8ff)
        gfx.rect(boss.x + 419, boss.y + 121, 61, 3, 0x91d9ffff)
        gfx.text("LAYER 07", boss.x + 419, boss.y + 137, 11, 0xe5edffff)

        if boss.phase == 2 then
            for i = 0, 17 do
                local gy = boss.y - 330 + i * 38
                local gx = boss.x - 330 + ((i * 59 + math.floor(boss.time * 90)) % 660)
                gfx.rect(gx, gy, 52 + (i % 3) * 26, 3, 0xff70c977)
            end
            if math.floor(boss.time * 13) % 3 == 0 then
                gfx.rect(boss.x - 390, boss.y - 10, 780, 5, 0x99ff68ca)
            end
        end

        if boss.windup > 0 then
            local warning_t = 1 - boss.windup / (if boss.phase == 1 then 1.12 else 0.86)
            gfx.ring(core_x, core_y, 145 + 110 * warning_t, 4, if boss.phase == 1 then 0xffffb5e8 else 0xffff5bc9)
            if boss.warning_pattern == 1 then
                for _, x in boss.warn_xs do
                    gfx.ring(x, ARENA_FLOOR - 4, 28 + warning_t * 30, 3, 0xffd36cff)
                    gfx.line(x, 0, x, ARENA_FLOOR, 1.5, 0x88ffda75)
                end
            elseif boss.warning_pattern == 2 then
                for _, x in boss.warn_xs do
                    gfx.rrect(x - 58, ARENA_FLOOR - 10, 116, 8, 3, 0xb1a9ef45)
                    gfx.ring(x, ARENA_FLOOR - 6, 30 + warning_t * 16, 2.5, 0xffbaff62)
                end
            elseif boss.warning_pattern == 3 then
                gfx.rect(ARENA_LEFT, ARENA_FLOOR - 150, MAP_W - ARENA_LEFT, 4, 0xffb15aff)
                gfx.text("INCOMING CLAW SWEEP", boss.x - 84, ARENA_FLOOR - 190, 12, 0xffffd9b1)
            elseif boss.warning_pattern == 4 then
                gfx.line(boss.x - 135, boss.y - 105, player.x + player.w * 0.5, player.y + player.h * 0.5, 3, 0xff72aaff)
                gfx.line(boss.x + 135, boss.y - 105, player.x + player.w * 0.5, player.y + player.h * 0.5, 3, 0xff72aaff)
            else
                gfx.ring(boss.x, boss.y + 10, 120 + warning_t * 200, 3, 0xffff8fd8)
            end
        end
    end

    if boss.phase_transition_timer > 0 then
        gfx.rrect(boss.x - 260, boss.y + 325, 520, 52, 10, 0xe20c1028)
        gfx.text("IMAGE CORRUPTED // REBUILDING", boss.x - 194, boss.y + 343, 14, 0xffff8bdb)
    end
    if boss.defeated then
        gfx.ring(boss.x, boss.y - 70, 260 + (3.2 - boss.defeat_timer) * 95, 5, 0x9cddffff)
    end
end

local function draw_boss_projectiles()
    -- Telegraphs and eruptions are separate states; warning shapes are never damaging.
    for _, hazard in boss.hazards do
        if hazard.state == "warning" then
            gfx.rrect(hazard.x - hazard.width * 0.5, ARENA_FLOOR - 12, hazard.width, 10, 4, 0x9e9ebc35)
            gfx.ring(hazard.x, ARENA_FLOOR - 6, 26 + math.sin(boss.time * 13) * 5, 3, 0xffc8fa6b)
        else
            if boss_vines_sheet ~= nil then
                local w, h = hazard.width * 1.9, hazard.height * 1.45
                boss_vines_sheet:draw(0, hazard.x - w * 0.5, ARENA_FLOOR - h + 32, w, h, 0xffd6edff)
            end
            gfx.rect(hazard.x - hazard.width * 0.44, ARENA_FLOOR - hazard.height, hazard.width * 0.88, hazard.height, 0x253a9b2e)
        end
    end

    if boss.sweep ~= nil then
        local sweep = boss.sweep
        if sweep.state == "warning" then
            for x = ARENA_LEFT, MAP_W, 36 do gfx.rect(x, ARENA_FLOOR - 152, 18, 5, 0xffffbd62) end
        elseif boss_claw_sheet ~= nil then
            boss_claw_sheet:draw(0, sweep.x - 220, ARENA_FLOOR - 610, 500, 560, 0xe5efcfff, 0.0, sweep.vx > 0)
            gfx.ring(sweep.x, ARENA_FLOOR - 145, 145, 2.5, 0xffb66eff)
        end
    end

    for _, shot in boss.projectiles do
        if shot.kind == "nuke" then
            if shot.stage == "fall" then
                gfx.ring(shot.x, ARENA_FLOOR - 5, 28 + math.sin(boss.time * 11) * 4, 2.5, 0xffc15aff)
                if boss_nuke_sheet ~= nil then
                    boss_nuke_sheet:draw(0, shot.x - 56, shot.y - 66, 112, 142, 0xffffffff, 0.0)
                end
                gfx.circle(shot.x, shot.y - 8, 5, 0xfff1baff)
            else
                local t = clamp(shot.blast_timer / 0.62, 0, 1)
                gfx.circle(shot.x, ARENA_FLOOR - 22, shot.blast_radius * (1.08 - t * 0.08), gfx.rgba(255, 112, 40, math.floor(115 * t)))
                gfx.ring(shot.x, ARENA_FLOOR - 22, shot.blast_radius * (0.52 + (1 - t) * 0.48), 5, 0xffffd26b)
                gfx.ring(shot.x, ARENA_FLOOR - 22, shot.blast_radius * (0.75 + (1 - t) * 0.25), 2, 0xfffff1c4)
            end
        else
            local color = if shot.kind == "eye" then 0xffff765e else if boss.phase == 1 then 0xff91e6ff else 0xffff74b8
            if shot.kind == "eye" then
                gfx.circle(shot.x, shot.y, shot.radius + 12, gfx.rgba(255, 95, 80, 45))
                gfx.circle(shot.x, shot.y, shot.radius, color)
                gfx.circle(shot.x - 4, shot.y - 4, 4, 0xffffffff)
                gfx.ring(shot.x, shot.y, shot.radius + 4, 2, 0xffffcfb5)
            else
                gfx.circle(shot.x, shot.y, shot.radius + 9, gfx.rgba(255, 100, 190, 42))
                gfx.circle(shot.x, shot.y, shot.radius, color)
                gfx.ring(shot.x, shot.y, shot.radius + 3, 1.8, 0xffffffff)
            end
        end
    end
end

-- ============================================================
-- PADS, PICKUPS, POPUPS (world space)
-- ============================================================

local function draw_pads()
    for _, pad in pads do
        local cx = pad.x + pad.w * 0.5
        local press = pad.squish * 6
        local pulse = 0.5 + 0.5 * math.sin(run.clock * 4)
        gfx.circle(cx, pad.y + 4, 46 + pulse * 6, 0x6df0ff16)
        gfx.rrect(pad.x - 3, pad.y + 6, pad.w + 6, 11, 4, 0x24364fff)
        gfx.rrect(pad.x + 3, pad.y + 2 + press, pad.w - 6, 8, 4, 0x6df0ffff)
        gfx.rrect(pad.x + 8, pad.y + 3 + press, pad.w - 16, 2, 1, 0xe8ffffcc)
        -- Rising chevrons advertise the launch.
        for k = 0, 2 do
            local t = (run.clock * 1.6 + k / 3) % 1
            local y = pad.y - 8 - t * 54
            local col = with_alpha(0x9ff8ffff, 210 * (1 - t))
            gfx.line(cx - 13, y + 9, cx, y, 3, col)
            gfx.line(cx, y, cx + 13, y + 9, 3, col)
        end
    end
end

local function draw_pickups()
    for _, item in run.pickups do
        local blinking = item.state == "ground" and item.life < 3 and math.floor(item.life * 8) % 2 == 0
        if not blinking then
            local bob = if item.state == "ground" then math.sin(item.t * 3) * 3 else 0
            local y = item.y + bob
            if item.state == "ground" then
                gfx.rect(item.x - 2, y - 280, 4, 262, 0x7dffc216)
            else
                -- balloon + string while it drifts down
                gfx.line(item.x, y - 22, item.x, y - 4, 1.5, 0xd8fff0aa)
                gfx.circle(item.x, y - 48, 25, 0x8ff5d0cc)
                gfx.ring(item.x, y - 48, 25, 2, 0xe8fff4ff)
            end
            gfx.circle(item.x, y, HEAL_RADIUS + 18, 0x6dffc030)
            gfx.circle(item.x, y, HEAL_RADIUS, 0x2fcf94ff)
            gfx.ring(item.x, y, HEAL_RADIUS, 2.5, 0xffffffff)
            gfx.rect(item.x - 8, y - 3, 16, 6, 0xffffffff)
            gfx.rect(item.x - 3, y - 8, 6, 16, 0xffffffff)
            if item.state == "ground" then
                text_center("HEALING BRUSH", item.x, y - 42, 13, 0xc8ffe6ff)
            end
        end
    end
end

local function draw_popups()
    for _, popup in run.popups do
        local alpha = 255 * clamp(popup.life / 0.3, 0, 1)
        local size = math.floor(popup.size / camera.zoom + 0.5)
        text_center(popup.text, popup.x, popup.y, size, with_alpha(popup.color, alpha))
    end
end

-- ============================================================
-- PLAYER DRAWING
-- ============================================================

local function draw_player()
    if player.dead then return end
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

    local view_world_w = W / camera.zoom
    local view_world_h = H / camera.zoom
    local view_x = MINI_X + ((camera.x - view_world_w * 0.5) / MAP_W) * MINI_W
    local view_y = MINI_Y + ((camera.y - view_world_h * 0.5) / MAP_H) * MINI_H
    local view_w = (view_world_w / MAP_W) * MINI_W
    local view_h = (view_world_h / MAP_H) * MINI_H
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

local HEART_ROWS = {
    "0110110",
    "1111111",
    "1111111",
    "0111110",
    "0011100",
    "0001000",
}

local function draw_heart(x: number, y: number, cell: number, color: number)
    for row = 1, #HEART_ROWS do
        local line = HEART_ROWS[row]
        for col = 1, 7 do
            if string.sub(line, col, col) == "1" then
                gfx.rect(x + (col - 1) * cell, y + (row - 1) * cell, cell, cell, color)
            end
        end
    end
end

local function draw_player_hp()
    gfx.rrect(16, 14, 246, 74, 10, 0x0b1224ed)
    gfx.text("PLAYER // VITALS", 30, 23, 10, 0xaec5e5ff)
    gfx.text(tostring(math.floor(player.hp)) .. " / " .. tostring(player.max_hp), 177, 22, 12, 0xffeaf7ff)
    gfx.rrect(30, 45, 218, 16, 5, 0x39253fff)
    local fraction = clamp(player.hp / player.max_hp, 0, 1)
    if fraction > 0 then gfx.rrect(32, 47, 214 * fraction, 12, 4, if fraction > 0.35 then 0x67d5aaff else 0xff705fff) end
    gfx.text("LIVES", 30, 68, 10, 0x9fb5d5ff)
    for i = 1, MAX_LIVES do
        draw_heart(74 + (i - 1) * 24, 65, 2.4, if i <= run.lives then 0xff5f8fff else 0x3a2c44ff)
    end
end

local function draw_boss_hud()
    if not boss.started_once then return end
    gfx.rrect(280, 14, 420, 54, 9, 0x0b1022ed)
    local label = if boss.defeated then "PHOTOSHOP FLOWERY // DELETED" else if boss.phase == 1 then "PHOTOSHOP FLOWERY // EDITING" else "PHOTOSHOP FLOWERY // CORRUPTED"
    gfx.text(label, 298, 22, 12, 0xffd5ebff)
    gfx.rrect(298, 42, 384, 13, 4, 0x39253fff)
    local fraction = if boss.defeated then 0 else clamp(boss.hp / boss.max_hp, 0, 1)
    if fraction > 0 then gfx.rrect(300, 44, 380 * fraction, 9, 3, if boss.phase == 1 then 0xb34b9dff else 0xff4e8fff) end
    if boss.defeated then gfx.text("THE IMAGE HAS BEEN ERASED", 375, 78, 13, 0xffc6f5ff) end
end

-- Off-screen warning: with the closer camera the claw sweep can start beyond
-- the edge of the screen, so point at it while it is still coming.
local function draw_sweep_indicator()
    local sweep = boss.sweep
    if sweep == nil then return end
    local sx = (sweep.x - camera.x) * camera.zoom + W * 0.5
    local coming = (sx > W and sweep.vx < 0) or (sx < 0 and sweep.vx > 0)
    if not coming then return end

    local sy = clamp((ARENA_FLOOR - 150 - camera.y) * camera.zoom + H * 0.5, 190, H - 130)
    local dir = if sweep.vx < 0 then -1 else 1
    local ex = if sx > W then W - 34 else 34
    local pulse = 0.55 + 0.45 * math.sin(run.clock * 14)
    local col = with_alpha(0xff7a3dff, 255 * pulse)
    gfx.rrect(ex - 28, sy - 40, 56, 80, 10, with_alpha(0x0b1022ff, 200))
    gfx.line(ex - dir * 9, sy - 18, ex + dir * 9, sy, 4, col)
    gfx.line(ex + dir * 9, sy, ex - dir * 9, sy + 18, 4, col)
    text_center("CLAW", ex, sy + 24, 10, col)
end

local function draw_banner()
    local banner = run.banner
    if banner == nil then return end
    local age = banner.max - banner.timer
    local alpha = 255
    if age < 0.25 then
        alpha = 255 * age / 0.25
    elseif banner.timer < 0.5 then
        alpha = 255 * banner.timer / 0.5
    end
    gfx.rrect(230, 98, 500, 76, 12, with_alpha(0x0b1022ff, alpha * 0.86))
    text_center(banner.title, 480, 106, 26, with_alpha(banner.color, alpha))
    text_center(banner.sub, 480, 142, 12, with_alpha(0xd6e4ffff, alpha))
end

local function draw_end_overlay()
    if run.state == "playing" then return end
    local over = run.state == "gameover"
    local fade = clamp(run.state_time / 0.8, 0, 1)

    gfx.rect(0, 0, W, H, with_alpha(if over then 0x16050cff else 0x05141aff, 200 * fade))
    text_center(if over then "GAME OVER" else "IMAGE DELETED", 480, 170, 56,
        with_alpha(if over then 0xff6f8fff else 0x9ff5d0ff, 255 * fade))

    local sub: string
    if over then
        local pct = math.ceil(clamp(boss.hp / boss.max_hp, 0, 1) * 100)
        sub = "Photoshop Flowery still has " .. tostring(pct) .. "% of its health left"
    else
        sub = "Flowery erased with " .. tostring(run.lives) .. (if run.lives == 1 then " life" else " lives") .. " to spare"
    end
    text_center(sub, 480, 250, 15, with_alpha(0xe6eeffff, 255 * fade))

    for i = 1, MAX_LIVES do
        draw_heart(480 - 36 + (i - 1) * 26 - 3, 285, 3, with_alpha(if i <= run.lives then 0xff5f8fff else 0x4a3a55ff, 255 * fade))
    end

    if run.state_time > RESTART_DELAY and math.floor(run.clock * 2.2) % 2 == 0 then
        text_center(if over then "PRESS R, SPACE OR TAP TO TRY AGAIN" else "PRESS R, SPACE OR TAP TO PLAY AGAIN", 480, 345, 16, 0xffffffff)
    end
end

local function draw_hud()
    draw_player_hp()
    draw_minimap()
    draw_boss_hud()
    draw_joystick()
    draw_slash_button()
    draw_jump_button()
    gfx.text("A / D MOVE     SPACE JUMP     X / J SLASH", 278, 82, 10, 0xb4c7e0cc)
    draw_sweep_indicator()
    draw_banner()
end

-- ============================================================
-- DRAW
-- ============================================================

function game.draw()
    gfx.clear(0x10172aff)
    camera:apply()
    draw_background_world()
    draw_platforms()
    draw_pads()
    draw_boss()
    draw_pickups()
    draw_boss_projectiles()
    draw_shockwaves()
    draw_landing_effect()
    particles:draw()
    draw_player()
    draw_popups()
    camera:reset()
    draw_hud()
    draw_end_overlay()
end

return game
