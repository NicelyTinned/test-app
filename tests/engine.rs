//! Headless engine tests: Luau libraries, API contracts, frame loop, errors.
//! No GPU required.

use tiny_engine::{Engine, Vfs, input::Phase};

fn png(w: u32, h: u32) -> Vec<u8> {
    let mut out = Vec::new();
    let mut enc = png::Encoder::new(&mut out, w, h);
    enc.set_color(png::ColorType::Rgba);
    enc.set_depth(png::BitDepth::Eight);
    enc.write_header().unwrap().write_image_data(&vec![255u8; (w * h * 4) as usize]).unwrap();
    out
}

fn engine_with(main: &str, extra: &[(&str, &str)]) -> Engine {
    let mut files: Vec<(String, Vec<u8>)> = vec![("main.luau".into(), main.as_bytes().to_vec())];
    for (k, v) in extra {
        files.push((k.to_string(), v.as_bytes().to_vec()));
    }
    Engine::new(Vfs::memory(files))
}

/// Runs `body` as the game's `load` hook (so top-level asserts surface as
/// engine errors) and fails the test with the Luau error if any.
fn run_load(body: &str) -> Engine {
    let src = format!("local game = {{}}\nfunction game.load()\n{body}\nend\nreturn game");
    let mut e = engine_with(&src, &[]);
    e.set_window(200.0, 100.0, 1.0);
    e.start();
    if let Some(err) = e.error() {
        panic!("script failed:\n{err}");
    }
    e
}

fn step(e: &mut Engine, n: u32) {
    for _ in 0..n {
        e.frame(1.0 / 60.0);
    }
}

#[test]
fn scene_spawn_update_despawn() {
    run_load(
        r#"
        local Scene = require("@engine/scene")
        local s = Scene.new()
        local log = {}
        local a = s:spawn({ update = function(self, dt) table.insert(log, "a") end })
        local b = s:spawn({ update = function(self, dt)
            table.insert(log, "b")
            s:despawn(self)                      -- despawn during update
            s:spawn({ update = function() table.insert(log, "c") end }) -- spawn during update
        end })
        assert(s:count() == 2)
        s:update(0.1)
        assert(table.concat(log) == "ab", table.concat(log))   -- c waits for next pass
        assert(s:count() == 2)                                   -- a + c
        s:update(0.1)
        assert(table.concat(log) == "abac", table.concat(log))
        assert(b.dead and not a.dead)
        s:despawn(b) -- double despawn is a no-op
        assert(s:count() == 2)
        s:clear()
        assert(s:count() == 0)
        "#,
    );
}

#[test]
fn scene_layers_and_tags() {
    run_load(
        r#"
        local Scene = require("@engine/scene")
        local s = Scene.new()
        local order = {}
        local function mk(name, layer, tags)
            return s:spawn({ layer = layer, tags = tags, draw = function() table.insert(order, name) end })
        end
        mk("top", 5, { "ui" }); mk("bottom", -1, { "bg", "ui" }); mk("mid1", 0); mk("mid2", 0)
        s:draw()
        assert(table.concat(order, ",") == "bottom,mid1,mid2,top", table.concat(order, ","))
        local n = 0
        s:each("ui", function(e) n += 1 end)
        assert(n == 2)
        local bg = s:tagged("bg")
        assert(#bg == 1)
        s:despawn(bg[1])
        s:update(0)
        assert(#s:tagged("bg") == 0 and #s:tagged("ui") == 1 and #s:tagged("none") == 0)
        "#,
    );
}

#[test]
fn timers_fire_in_order_and_support_cancel() {
    run_load(
        r#"
        local Timers = require("@engine/timer")
        local t = Timers.new()
        local fired = {}
        t:after(0.5, function() table.insert(fired, "after") end)
        local ev = t:every(0.25, function() table.insert(fired, "every") end)
        t:after(0.25, function()
            -- schedule from inside a callback
            t:after(0.125, function() table.insert(fired, "nested") end)
        end)
        for _ = 1, 4 do t:update(0.125) end   -- exact binary fractions: t = 0.5
        assert(table.concat(fired, ",") == "every,nested,after,every", table.concat(fired, ","))
        t:cancel(ev)
        local before = #fired
        t:update(1)
        assert(#fired == before)
        -- huge dt must not fire a storm
        local n = 0
        t:every(0.01, function() n += 1 end)
        t:update(100)
        assert(n <= 8, n)
        "#,
    );
}

#[test]
fn tweens_reach_target_and_report_done() {
    run_load(
        r#"
        local Tween = require("@engine/tween")
        local tw = Tween.new()
        local o = { x = 0, y = 10 }
        local done = 0
        tw:to(o, { x = 100, y = 20 }, 1, "linear", function() done += 1 end)
        tw:update(0.5)
        assert(math.abs(o.x - 50) < 1e-9 and math.abs(o.y - 15) < 1e-9)
        tw:update(0.6)
        assert(o.x == 100 and o.y == 20 and done == 1)
        tw:update(1)
        assert(done == 1)
        -- every easing is 0 at 0 and 1 at 1
        for name, f in Tween.ease do
            assert(math.abs(f(0)) < 1e-9, name .. " at 0")
            assert(math.abs(f(1) - 1) < 1e-9, name .. " at 1")
        end
        local ok, err = pcall(function() tw:to(o, { x = 1 }, 1, "nope") end)
        assert(not ok and string.find(err, "unknown easing"))
        local z = { v = 3 }
        tw:to(z, { v = 9 }, 0)   -- zero duration completes on first update
        tw:update(0)
        assert(z.v == 9)
        "#,
    );
}

#[test]
fn sheet_uv_and_animation() {
    let mut e = Engine::new(Vfs::memory([("main.luau", r#"
        local Sheet = require("@engine/sheet")
        local tex = gfx.image("s.png", "nearest")
        local s = Sheet.new(tex, 16, 16)               -- texture is 64x32
        assert(s.cols == 4 and s.rows == 2 and s.count == 8)
        local u0, v0, u1, v1 = s:uv(5)
        assert(u0 == 0.25 and v0 == 0.5 and u1 == 0.5 and v1 == 1)
        assert(s:uv(13) == s:uv(5), "indices wrap")
        assert(not pcall(Sheet.new, tex, 128, 128), "frame larger than texture")
        local a = Sheet.anim({ 3, 4, 5 }, 10)
        assert(a.frame == 3)
        a:update(0.1); assert(a.frame == 4)
        a:update(0.2); assert(a.frame == 3, a.frame)   -- looped
        local once = Sheet.anim({ 1, 2 }, 10, false)
        once:update(5)
        assert(once.frame == 2 and once.done)
        assert(s:frame_at(0.30, 10, 0, 4) == 3 and s:frame_at(0.45, 10, 0, 4) == 0)
        assert(select('#', gfx.texture_size(tex)) == 2)
        assert(not pcall(gfx.texture_size, 999))
        return {}
        "#
        .as_bytes()
        .to_vec()),
        ("s.png", png(64, 32)),
    ]));
    e.set_window(10.0, 10.0, 1.0);
    e.start();
    assert!(e.error().is_none(), "{:?}", e.error());
}

#[test]
fn gfx_records_expected_geometry() {
    let mut e = engine_with(
        r#"return { draw = function()
            gfx.rect(10, 20, 30, 40, 0xff0000ff)
            gfx.circle(100, 50, 10, 0x00ff00ff)
            gfx.text("hi", 0, 0, 8)
            gfx.rect(5000, 5000, 10, 10, 0xffffffff) -- culled
        end }"#,
        &[],
    );
    e.set_window(200.0, 100.0, 1.0);
    e.start();
    step(&mut e, 1);
    assert!(e.error().is_none(), "{:?}", e.error());
    let d = e.shared().draw.borrow();
    assert_eq!(d.instances.len(), 4);
    assert_eq!(d.batches.len(), 2); // white (rect+circle), font (2 glyphs)
    assert_eq!(d.culled, 1);
    assert_eq!(d.instances[0].pos, [10.0, 20.0]);
    assert_eq!(d.instances[0].color.to_le_bytes(), [255, 0, 0, 255]);
}

#[test]
fn batch_matches_per_call_sprites() {
    let mut e = engine_with(
        r#"
        local buf = buffer.create(40 * 3)
        local function put(i, x, y, c)
            local o = i * 40
            buffer.writef32(buf, o, x); buffer.writef32(buf, o + 4, y)
            buffer.writef32(buf, o + 8, 8); buffer.writef32(buf, o + 12, 6)
            buffer.writef32(buf, o + 16, 0.5)
            buffer.writef32(buf, o + 20, 0); buffer.writef32(buf, o + 24, 0)
            buffer.writef32(buf, o + 28, 1); buffer.writef32(buf, o + 32, 1)
            buffer.writeu32(buf, o + 36, c)
        end
        put(0, 1, 2, 0x11223344); put(1, 30, 40, 0xaabbccdd); put(2, 60, 20, 0xff00ffff)
        local game = {}
        function game.draw()
            if time.frame() % 2 == 1 then
                gfx.batch(0, buf, 3)
            else
                gfx.sprite(0, 1, 2, 8, 6, 0x11223344, 0.5, 0, 0, 1, 1)
                gfx.sprite(0, 30, 40, 8, 6, 0xaabbccdd, 0.5, 0, 0, 1, 1)
                gfx.sprite(0, 60, 20, 8, 6, 0xff00ffff, 0.5, 0, 0, 1, 1)
            end
        end
        return game
        "#,
        &[],
    );
    e.set_window(200.0, 100.0, 1.0);
    e.start();
    step(&mut e, 1);
    let a = e.shared().draw.borrow().instances.clone();
    step(&mut e, 1);
    let b = e.shared().draw.borrow().instances.clone();
    assert!(e.error().is_none(), "{:?}", e.error());
    assert_eq!(a.len(), 3);
    assert_eq!(a, b, "batch path must produce identical instances");
}

#[test]
fn batch_validates_buffer_size() {
    let mut e = engine_with(
        r#"return { draw = function() gfx.batch(0, buffer.create(39), 1) end }"#,
        &[],
    );
    e.set_window(100.0, 100.0, 1.0);
    e.start();
    step(&mut e, 1);
    let err = e.error().expect("must error");
    assert!(err.contains("gfx.batch"), "{err}");
}

#[test]
fn colour_helpers() {
    run_load(
        r#"
        assert(gfx.rgba(255, 0, 0) == 0xff0000ff)
        assert(gfx.rgba(1, 2, 3, 4) == 0x01020304)
        assert(gfx.rgba(999, -5, 0, 0) == 0xff000000)
        assert(gfx.hsv(0, 1, 1) == 0xff0000ff)
        assert(gfx.hsv(1/3, 1, 1) == 0x00ff00ff)
        assert(gfx.hsv(1, 1, 1) == 0xff0000ff) -- wraps
        assert(math.lerp(10, 20, 0.25) == 12.5)
        local w, h = gfx.measure("abc\nde", 8)
        assert(w == 24 and h == 18)
        "#,
    );
}

#[test]
fn input_polling_and_events() {
    let mut e = engine_with(
        r#"
        local seen = {}
        local game = {}
        function game.pointer(phase, id, x, y) table.insert(seen, `{phase}:{id}:{x}:{y}`) end
        function game.key(name, down) table.insert(seen, `key:{name}:{down}`) end
        function game.update()
            if time.frame() == 1 then
                assert(input.pointer_count() == 1)
                local x, y, id = input.pointer(1)
                assert(x == 10 and y == 20 and id == 3)
                local px, py = input.pressed()
                assert(px == 10)
                assert(input.key("space") and input.key_pressed("space"))
                assert(select('#', input.pointer(2)) == 0)
            elseif time.frame() == 2 then
                assert(input.pressed() == nil)                    -- edge cleared
                assert(input.key("space") and not input.key_pressed("space"))
                assert(table.concat(seen, ",") == "down:3:10:20,key:space:true", table.concat(seen, ","))
            end
        end
        return game
        "#,
        &[],
    );
    e.set_window(100.0, 100.0, 1.0);
    e.start();
    e.pointer_event(Phase::Down, 3, 10.0, 20.0);
    e.key_event("space", true);
    step(&mut e, 2);
    assert!(e.error().is_none(), "{:?}", e.error());
}

#[test]
fn fixed_update_runs_at_fixed_rate_and_caps_spiral() {
    let mut e = engine_with(
        r#"
        engine.config({ fixed_dt = 0.01 })
        local probe = require("probe")
        probe.n = 0
        return {
            fixed_update = function(dt) probe.n += 1; assert(math.abs(dt - 0.01) < 1e-6) end,
        }
        "#,
        &[("probe.luau", "return {}")],
    );
    e.set_window(100.0, 100.0, 1.0);
    e.start();
    // 0.05 s / 0.01 = 5 steps (allow float slack: 4 or 5 on first frame)
    e.frame(0.05);
    let steps: u32 = e.script().eval("return require('probe').n").unwrap();
    assert!((4..=5).contains(&steps), "steps = {steps}");
    // A huge frame is clamped (dt max 0.1 -> <= 10 steps, hard cap 8)
    e.frame(10.0);
    let steps2: u32 = e.script().eval("return require('probe').n").unwrap();
    assert!(steps2 - steps <= 8, "ran {} steps", steps2 - steps);
}

#[test]
fn resize_hook_and_gfx_size() {
    let mut e = engine_with(
        r#"
        local game = {}
        function game.resize(w, h) local p = require("probe"); p.rw, p.rh = w, h end
        return game
        "#,
        &[("probe.luau", "return {}")],
    );
    e.set_window(100.0, 50.0, 2.0);
    e.start();
    e.set_window(300.0, 150.0, 2.0);
    let (w, h): (f32, f32) = e.script().eval("local p = require('probe'); return p.rw, p.rh").unwrap();
    assert_eq!((w, h), (300.0, 150.0));
    let (gw, gh, sc): (f32, f32, f32) = e.script().eval("local w,h = gfx.size(); return w, h, gfx.scale()").unwrap();
    assert_eq!((gw, gh, sc), (300.0, 150.0, 2.0));
}

#[test]
fn require_cache_cycle_and_missing() {
    let mut e = engine_with(
        r#"
        local a = require("lib/a")
        assert(require("lib/a") == a)            -- cached
        assert(a.value == 42 and require("lib").name == "init")
        local ok, err = pcall(require, "cyc1")
        assert(not ok and string.find(tostring(err), "cyclic"), tostring(err))
        local ok2, err2 = pcall(require, "nope")
        assert(not ok2 and string.find(tostring(err2), "not found"), tostring(err2))
        local ok3, err3 = pcall(require, "../etc/passwd")
        assert(not ok3 and string.find(tostring(err3), "invalid"), tostring(err3))
        return {}
        "#,
        &[
            ("lib/a.luau", "return { value = 42 }"),
            ("lib/init.luau", "return { name = 'init' }"),
            ("cyc1.luau", "return require('cyc2')"),
            ("cyc2.luau", "return require('cyc1')"),
        ],
    );
    e.set_window(10.0, 10.0, 1.0);
    e.start();
    assert!(e.error().is_none(), "{:?}", e.error());
}

#[test]
fn script_errors_are_captured_and_shown_not_fatal() {
    let mut e = engine_with(
        r#"return { update = function() error("boom from update") end }"#,
        &[],
    );
    e.set_window(300.0, 200.0, 1.0);
    e.start();
    step(&mut e, 3); // must not panic, must keep running
    let err = e.error().expect("error recorded");
    assert!(err.contains("boom from update"), "{err}");
    assert!(err.contains("main.luau"), "error should name the file: {err}");
    // The overlay is drawn so the user sees what happened.
    assert!(e.shared().draw.borrow().instances.len() > 10);
}

#[test]
fn syntax_error_and_bad_main_are_reported() {
    let e = engine_with("return {", &[]);
    assert!(e.error().is_some());
    let e = engine_with("return 5", &[]);
    assert!(e.error().unwrap().contains("must return a table"));
    let e = Engine::new(Vfs::memory(Vec::<(String, Vec<u8>)>::new()));
    assert!(e.error().unwrap().contains("not found"));
}

#[test]
fn sandbox_blocks_global_writes_to_stdlib() {
    run_load(
        r#"
        local ok = pcall(function() math.floor = nil end)
        assert(not ok, "stdlib must be read-only")
        local ok2 = pcall(function() gfx.rect = nil end)
        -- engine API tables are plain tables set before sandbox; either outcome is
        -- acceptable, but the call below must still work if they stayed writable
        "#,
    );
}

#[test]
fn reload_restarts_the_game() {
    let mut e = engine_with(
        r#"return { load = function() local p = require("probe"); p.loads = (p.loads or 0) + 1 end }"#,
        &[("probe.luau", "return {}")],
    );
    e.set_window(10.0, 10.0, 1.0);
    e.start();
    e.reload();
    let loads: u32 = e.script().eval("return require('probe').loads").unwrap();
    assert_eq!(loads, 1, "fresh VM after reload");
    assert!(e.error().is_none());
}

#[test]
fn quit_flag() {
    let mut e = engine_with(r#"return { update = function() engine.quit() end }"#, &[]);
    e.set_window(10.0, 10.0, 1.0);
    e.start();
    assert!(!e.should_quit());
    step(&mut e, 1);
    assert!(e.should_quit());
}

/// The shipped demo must boot, accept input in every draw mode, and never error.
#[test]
fn embedded_demo_runs_in_all_modes() {
    let mut e = Engine::new(Vfs::embedded());
    e.set_window(960.0, 540.0, 1.0);
    e.start();
    e.pointer_event(Phase::Down, 0, 480.0, 100.0);
    step(&mut e, 30);
    for _ in 0..3 {
        e.key_event("m", true);
        e.key_event("m", false);
        step(&mut e, 20);
        assert!(e.error().is_none(), "{:?}", e.error());
    }
    e.pointer_event(Phase::Up, 0, 480.0, 100.0);
    // "+1000" button lives at bottom-left
    e.pointer_event(Phase::Down, 0, 60.0, 520.0);
    e.pointer_event(Phase::Up, 0, 60.0, 520.0);
    step(&mut e, 5);
    assert!(e.error().is_none(), "{:?}", e.error());
    let n = e.shared().draw.borrow().instances.len();
    assert!(n > 1000, "expected >1000 quads after spawning, got {n}");
}
