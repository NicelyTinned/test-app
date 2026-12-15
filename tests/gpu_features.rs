//! Pixel-level tests for the GPU-facing features: blend modes, scissor,
//! canvases, texture upload, mirroring, custom shaders, virtual resolution.
//! They render on whatever adapter wgpu finds (lavapipe in CI) and skip when
//! there is none.

use tiny_engine::{Engine, Vfs, cli::render_offscreen, input::Phase};

type Px = [u8; 4];

struct Shot {
    img: Vec<u8>,
    w: u32,
}

impl Shot {
    fn at(&self, x: u32, y: u32) -> Px {
        let i = ((y * self.w + x) * 4) as usize;
        [self.img[i], self.img[i + 1], self.img[i + 2], self.img[i + 3]]
    }

    #[track_caller]
    fn expect(&self, x: u32, y: u32, want: Px, tol: u8) {
        let got = self.at(x, y);
        let ok = got.iter().zip(want).all(|(a, b)| a.abs_diff(b) <= tol);
        assert!(ok, "pixel ({x},{y}): got {got:?}, want {want:?} (±{tol})");
    }
}

/// Runs `frames` frames of `main` in a `w`x`h` window and renders the result.
/// `None` means no GPU adapter (test is skipped).
fn shot(main: &str, w: u32, h: u32, frames: u32) -> Option<(Engine, Shot)> {
    shot_with(main, w, h, frames, false)
}

fn shot_with(main: &str, w: u32, h: u32, frames: u32, allow_error: bool) -> Option<(Engine, Shot)> {
    let mut e = Engine::new(Vfs::memory([("main.luau", main.as_bytes().to_vec())]));
    e.set_window(w as f32, h as f32, 1.0);
    e.start();
    for _ in 0..frames {
        e.frame(1.0 / 60.0);
    }
    if !allow_error {
        assert_eq!(e.script_error(), None, "script failed");
    }
    match render_offscreen(&e, w, h) {
        Ok(img) => Some((e, Shot { img, w })),
        Err(err) => {
            eprintln!("SKIPPED (no GPU adapter): {err}");
            None
        }
    }
}

macro_rules! shot_or_skip {
    ($main:expr, $w:expr, $h:expr, $frames:expr) => {
        match shot($main, $w, $h, $frames) {
            Some(s) => s,
            None => return,
        }
    };
}

#[test]
fn blend_modes() {
    let (_, s) = shot_or_skip!(
        r#"
        local game = {}
        function game.draw()
            gfx.clear(0x808080ff)
            gfx.rect(0, 0, 10, 10, 0x400000ff)
            gfx.blend("add");      gfx.rect(10, 0, 10, 10, 0x400000ff)
            gfx.blend("multiply"); gfx.rect(20, 0, 10, 10, 0x80ffffff)
            gfx.blend("multiply"); gfx.rect(30, 0, 10, 10, 0x20ffff80)
            gfx.blend("replace");  gfx.rect(40, 0, 10, 10, 0x00ff0080)
            gfx.blend("alpha");    gfx.rect(50, 0, 10, 10, 0xff000080)
        end
        return game
        "#,
        64,
        16,
        1
    );
    s.expect(5, 5, [0x40, 0, 0, 255], 1); // plain opaque
    s.expect(15, 5, [0xc0, 0x80, 0x80, 255], 2); // additive: 128 + 64
    s.expect(25, 5, [64, 128, 128, 255], 2); // multiply by 0.5 on red only
    // multiply at half alpha: src*dst + dst*(1-a) -> r: .125*.502+.251 = 80, g/b: 1*.502+.251 = 192
    s.expect(35, 5, [80, 192, 192, 255], 3);
    s.expect(45, 5, [0, 255, 0, 128], 1); // replace writes alpha too
    s.expect(55, 5, [191, 64, 64, 255], 2); // straight alpha
    s.expect(62, 12, [128, 128, 128, 255], 0); // untouched background
}

#[test]
fn scissor_clip_applies_and_resets() {
    let (_, s) = shot_or_skip!(
        r#"
        local game = {}
        function game.draw()
            gfx.clear(0x000000ff)
            gfx.clip(10, 10, 20, 20)
            gfx.rect(0, 0, 100, 100, 0xffffffff)
            gfx.clip()
            gfx.rect(60, 60, 10, 10, 0x00ff00ff)
        end
        return game
        "#,
        80,
        80,
        1
    );
    s.expect(15, 15, [255, 255, 255, 255], 0);
    s.expect(29, 29, [255, 255, 255, 255], 0);
    s.expect(9, 15, [0, 0, 0, 255], 0);
    s.expect(30, 15, [0, 0, 0, 255], 0);
    s.expect(15, 30, [0, 0, 0, 255], 0);
    s.expect(65, 65, [0, 255, 0, 255], 0); // clip really was removed
}

#[test]
fn canvas_render_target_then_draw_as_sprite() {
    let (_, s) = shot_or_skip!(
        r#"
        local canvas
        local game = {}
        function game.load() canvas = gfx.canvas(16, 16, "nearest") end
        function game.draw()
            gfx.clear(0x202020ff)
            gfx.target(canvas, 0xff0000ff)              -- red canvas
            gfx.rect(4, 4, 8, 8, 0x00ff00ff)            -- green square inside it
            gfx.circle(1000, 1000, 5, 0xffffffff)       -- off-canvas: culled against 16x16
            gfx.target()                                -- back to the screen
            gfx.sprite(canvas, 100, 40, 64, 64)         -- 4x scale, nearest
            gfx.rect(0, 0, 8, 8, 0x0000ffff)            -- main pass continues, not cleared
        end
        return game
        "#,
        200,
        120,
        1
    );
    s.expect(100 + 2, 40 + 2, [255, 0, 0, 255], 0); // canvas red border
    s.expect(100 + 32, 40 + 32, [0, 255, 0, 255], 0); // canvas green centre
    s.expect(100 + 15 * 4, 40 + 15 * 4, [255, 0, 0, 255], 0);
    s.expect(100 + 3 * 4 + 1, 40 + 8 * 4, [255, 0, 0, 255], 0); // just outside green (x=3)
    s.expect(100 + 4 * 4, 40 + 8 * 4, [0, 255, 0, 255], 0); // nearest: exact texel edge
    s.expect(190, 110, [0x20, 0x20, 0x20, 255], 0); // untouched background survived the pass switch
    s.expect(3, 3, [0, 0, 255, 255], 0); // drawing back on the main pass works
}

#[test]
fn canvas_misuse_is_a_script_error_not_a_gpu_error() {
    for (body, want) in [
        ("local c = gfx.canvas(8, 8); gfx.target(c); gfx.sprite(c, 0, 0, 4, 4)", "into itself"),
        ("gfx.target(0)", "not a canvas"),
        ("gfx.canvas(0, 8)", "between 1 and"),
        ("gfx.canvas(100000, 8)", "between 1 and"),
        ("local t = gfx.texture(2, 2); gfx.target(t)", "not a canvas"),
    ] {
        let mut e = Engine::new(Vfs::memory([(
            "main.luau",
            format!("return {{ update = function() {body} end }}").into_bytes(),
        )]));
        e.set_window(32.0, 32.0, 1.0);
        e.start();
        e.frame(0.016);
        let err = e.script_error().unwrap_or_else(|| panic!("`{body}` should fail"));
        assert!(err.contains(want), "`{body}` -> {err}");
    }
}

#[test]
fn software_framebuffer_texture_upload_and_partial_update() {
    let (_, s) = shot_or_skip!(
        r#"
        local tex
        local game = {}
        local function px(b, i, r, g, bl, a)
            buffer.writeu8(b, i * 4, r); buffer.writeu8(b, i * 4 + 1, g)
            buffer.writeu8(b, i * 4 + 2, bl); buffer.writeu8(b, i * 4 + 3, a)
        end
        function game.load()
            tex = gfx.texture(2, 2, "nearest")
            local b = buffer.create(16)
            px(b, 0, 255, 0, 0, 255); px(b, 1, 0, 255, 0, 255)
            px(b, 2, 0, 0, 255, 255); px(b, 3, 255, 255, 255, 255)
            gfx.update_texture(tex, b)
        end
        function game.update()
            if time.frame() == 2 then            -- partial update: bottom-right becomes black
                local one = buffer.create(4)
                px(one, 0, 0, 0, 0, 255)
                gfx.update_texture(tex, one, 1, 1, 1, 1)
            end
        end
        function game.draw()
            gfx.clear(0x101010ff)
            gfx.sprite(tex, 0, 0, 20, 20)
        end
        return game
        "#,
        24,
        24,
        2
    );
    s.expect(5, 5, [255, 0, 0, 255], 0);
    s.expect(15, 5, [0, 255, 0, 255], 0);
    s.expect(5, 15, [0, 0, 255, 255], 0);
    s.expect(15, 15, [0, 0, 0, 255], 0);
    s.expect(22, 22, [0x10, 0x10, 0x10, 255], 0);
}

#[test]
fn texture_upload_validation() {
    let mut e = Engine::new(Vfs::memory([(
        "main.luau",
        r#"return { load = function()
            local t = gfx.texture(4, 4)
            assert(not pcall(gfx.update_texture, t, buffer.create(10)))               -- too small
            assert(not pcall(gfx.update_texture, t, buffer.create(64), 2, 2, 4, 4))   -- off the edge
            assert(not pcall(gfx.update_texture, 999, buffer.create(64)))
            assert(not pcall(gfx.update_texture, gfx.image("x.png"), buffer.create(64)))
            gfx.update_texture(t, buffer.create(64))
            gfx.update_texture(t, buffer.create(8), 1, 1, 2, 1)
            gfx.update_texture(t, buffer.create(8), 2, 3)   -- w/h default to the remaining area: 2x1
        end }"#
            .as_bytes()
            .to_vec(),
    ), ("x.png", png(1, 1))]));
    e.set_window(32.0, 32.0, 1.0);
    e.start();
    assert_eq!(e.script_error(), None);
}

#[test]
fn mirror_sprites_horizontally_and_vertically() {
    let (_, s) = shot_or_skip!(
        r#"
        local Sheet = require("@engine/sheet")
        local game = {}
        local function make(w, h, cols)
            local t = gfx.texture(w, h, "nearest")
            local b = buffer.create(w * h * 4)
            for i = 0, w * h - 1 do
                local c = cols[i + 1]
                for k = 1, 4 do buffer.writeu8(b, i * 4 + k - 1, c[k]) end
            end
            gfx.update_texture(t, b)
            return t
        end
        local R, B = { 255, 0, 0, 255 }, { 0, 0, 255, 255 }
        local wide, tall
        function game.load()
            wide = Sheet.new(make(2, 1, { R, B }), 2, 1)   -- left red, right blue
            tall = Sheet.new(make(1, 2, { R, B }), 1, 2)   -- top red, bottom blue
        end
        function game.draw()
            gfx.clear(0x000000ff)
            wide:draw(0, 0, 0, 20, 10)                         -- normal
            wide:draw(0, 20, 0, 20, 10, nil, nil, true)        -- flip_x
            tall:draw(0, 0, 20, 10, 20)                        -- normal
            tall:draw(0, 10, 20, 10, 20, nil, nil, false, true) -- flip_y
            wide:draw(0, 20, 20, 20, 10, nil, nil, true, false) -- explicit false is "no flip" for y
        end
        return game
        "#,
        48,
        48,
        1
    );
    s.expect(5, 5, [255, 0, 0, 255], 0);
    s.expect(15, 5, [0, 0, 255, 255], 0);
    s.expect(25, 5, [0, 0, 255, 255], 0); // flipped: blue on the left
    s.expect(35, 5, [255, 0, 0, 255], 0);
    s.expect(5, 25, [255, 0, 0, 255], 0);
    s.expect(5, 35, [0, 0, 255, 255], 0);
    s.expect(15, 25, [0, 0, 255, 255], 0); // flipped vertically: blue on top
    s.expect(15, 35, [255, 0, 0, 255], 0);
    s.expect(25, 25, [0, 0, 255, 255], 0);
}

#[test]
fn custom_shader_params_are_per_draw_and_state_switches_back() {
    let (_, s) = shot_or_skip!(
        r#"
        local tint, ramp
        local game = {}
        function game.load()
            tint = gfx.shader([[
                fn effect(c: vec4<f32>, f: Frag) -> vec4<f32> {
                    return vec4<f32>(params.v[0].xyz, c.a);
                }
            ]])
            ramp = gfx.shader([[
                fn effect(c: vec4<f32>, f: Frag) -> vec4<f32> {
                    return vec4<f32>(f.local.x, 0.0, 0.0, 1.0);
                }
            ]])
        end
        function game.draw()
            gfx.clear(0x000000ff)
            gfx.use_shader(tint)
            gfx.uniform(0, 1, 0, 0); gfx.rect(0, 0, 10, 10)    -- same shader, different params
            gfx.uniform(0, 0, 0, 1); gfx.rect(10, 0, 10, 10)   -- in the same frame
            gfx.use_shader()
            gfx.rect(20, 0, 10, 10, 0x00ff00ff)                -- built-in again
            gfx.use_shader(ramp)
            gfx.rect(30, 0, 40, 10)
        end
        return game
        "#,
        80,
        16,
        1
    );
    s.expect(5, 5, [255, 0, 0, 255], 0);
    s.expect(15, 5, [0, 0, 255, 255], 0);
    s.expect(25, 5, [0, 255, 0, 255], 0);
    s.expect(31, 5, [10, 0, 0, 255], 2); // (31.5 - 30) / 40
    s.expect(68, 5, [245, 0, 0, 255], 2);
}

#[test]
fn custom_shader_sees_texture_time_and_position() {
    let (_, s) = shot_or_skip!(
        r#"
        local game = {}
        local fx, tex
        function game.load()
            tex = gfx.texture(1, 1, "nearest")
            local b = buffer.create(4)
            buffer.writeu8(b, 0, 255); buffer.writeu8(b, 3, 255)   -- opaque red
            gfx.update_texture(tex, b)
            fx = gfx.shader([[
                fn effect(c: vec4<f32>, f: Frag) -> vec4<f32> {
                    let grey = (c.r + c.g + c.b) / 3.0;       // texture colour arrives in `c`
                    return vec4<f32>(grey, f.time * 20.0, f.pos.x / 100.0, 1.0);
                }
            ]])
        end
        function game.draw()
            gfx.clear(0x000000ff)
            gfx.use_shader(fx)
            gfx.sprite(tex, 50, 0, 20, 10)
        end
        return game
        "#,
        100,
        10,
        3
    );
    // grey = 1/3, time = 3 frames * 1/60 * 20 = 1.0, pos.x = 60 / 100
    s.expect(60, 5, [85, 255, 153, 255], 3);
}

#[test]
fn shader_compile_errors_become_script_errors() {
    let mut e = Engine::new(Vfs::memory([(
        "main.luau",
        r#"return { load = function()
            local ok, err = pcall(gfx.shader, "fn effect(c: vec4<f32>, f: Frag) -> vec4<f32> {\n return c +;\n}")
            assert(not ok)
            assert(string.find(tostring(err), "line 2", 1, true), tostring(err))
            assert(not pcall(gfx.use_shader, 77))
            assert(not pcall(gfx.uniform, 9, 1))
            assert(not pcall(gfx.blend, "nope"))
            assert(not pcall(gfx.clip, 1, 2))
        end }"#
            .as_bytes()
            .to_vec(),
    )]));
    e.set_window(32.0, 32.0, 1.0);
    e.start();
    assert_eq!(e.script_error(), None);
}

#[test]
fn virtual_resolution_integer_scale_letterboxes_pixel_perfectly() {
    let (_, s) = shot_or_skip!(
        r#"
        local game = {}
        function game.load()
            gfx.resolution(32, 18, "integer")
            local w, h = gfx.size()
            assert(w == 32 and h == 18, "gfx.size is the virtual size")
            assert(gfx.scale() == 3, gfx.scale())
        end
        function game.draw()
            gfx.clear(0x0000ffff)
            gfx.rect(0, 0, 16, 9, 0xff0000ff)
        end
        return game
        "#,
        100,
        60,
        1
    );
    // 32x18 at 3x = 96x54, centred in 100x60 -> origin (2, 3)
    s.expect(0, 0, [0, 0, 0, 255], 0); // letterbox bars
    s.expect(99, 59, [0, 0, 0, 255], 0);
    s.expect(1, 30, [0, 0, 0, 255], 0);
    s.expect(2, 3, [255, 0, 0, 255], 0);
    s.expect(49, 29, [255, 0, 0, 255], 0); // last red texel column/row
    s.expect(50, 29, [0, 0, 255, 255], 0); // nearest: crisp edge, no blur
    s.expect(49, 30, [0, 0, 255, 255], 0);
    s.expect(97, 56, [0, 0, 255, 255], 0);
    s.expect(98, 56, [0, 0, 0, 255], 0);
}

#[test]
fn virtual_resolution_downscales_to_fit_a_small_window() {
    let (_, s) = shot_or_skip!(
        r#"
        local game = {}
        function game.load()
            gfx.resolution(400, 225, "fit", "linear")
            assert(math.abs(gfx.scale() - 0.25) < 1e-4, gfx.scale())
        end
        function game.draw()
            gfx.clear(0x00ff00ff)
            gfx.rect(0, 0, 400, 225, 0xff0000ff)
        end
        return game
        "#,
        100,
        100,
        1
    );
    // 400x225 -> 100x56.25 centred vertically: bars above and below, solid red between.
    s.expect(50, 50, [255, 0, 0, 255], 1);
    s.expect(5, 50, [255, 0, 0, 255], 1);
    s.expect(50, 5, [0, 0, 0, 255], 0);
    s.expect(50, 95, [0, 0, 0, 255], 0);
}

#[test]
fn virtual_resolution_fill_crops_and_stretch_distorts_and_bars_are_configurable() {
    let main = |mode: &str, extra: &str| {
        format!(
            r#"
            {extra}
            local game = {{}}
            function game.load() gfx.resolution(100, 100, "{mode}", "nearest") end
            function game.draw()
                gfx.clear(0x000000ff)
                gfx.rect(0, 0, 50, 100, 0xff0000ff)
                gfx.rect(50, 0, 50, 100, 0x0000ffff)
            end
            return game
            "#
        )
    };
    // fill: 100x100 into 200x100 scales 2x and crops the top/bottom; no bars anywhere.
    if let Some((_, s)) = shot(&main("fill", ""), 200, 100, 1) {
        s.expect(0, 0, [255, 0, 0, 255], 0);
        s.expect(99, 99, [255, 0, 0, 255], 0);
        s.expect(100, 0, [0, 0, 255, 255], 0);
        s.expect(199, 99, [0, 0, 255, 255], 0);
    }
    // stretch: the halves keep their proportions in the window, ignoring aspect.
    if let Some((_, s)) = shot(&main("stretch", ""), 200, 50, 1) {
        s.expect(99, 25, [255, 0, 0, 255], 0);
        s.expect(100, 25, [0, 0, 255, 255], 0);
    }
    // fit with custom bar colour: pillarbox bars take the configured colour.
    if let Some((_, s)) = shot(&main("fit", "gfx.bars(0x00ff00ff)"), 200, 100, 1) {
        s.expect(10, 50, [0, 255, 0, 255], 0);
        s.expect(190, 50, [0, 255, 0, 255], 0);
        s.expect(60, 50, [255, 0, 0, 255], 0);
    }
}

#[test]
fn virtual_resolution_can_be_configured_and_reset_from_engine_config() {
    let (_, s) = shot_or_skip!(
        r#"
        engine.config({ resolution = { 16, 9 }, scale_mode = "integer", bars = 0x112233ff })
        local game = {}
        function game.draw()
            gfx.clear(0xffffffff)
            if time.frame() >= 2 then gfx.resolution_reset() end
        end
        return game
        "#,
        48,
        27,
        1
    );
    // frame 1: virtual 16x9 at 3x fills 48x27 exactly -> all white, no bars visible
    s.expect(0, 0, [255, 255, 255, 255], 0);
    s.expect(47, 26, [255, 255, 255, 255], 0);
}

#[test]
fn pointer_input_is_mapped_into_virtual_coordinates() {
    let mut e = Engine::new(Vfs::memory([(
        "main.luau",
        r#"return { load = function() gfx.resolution(32, 18, "integer") end }"#.as_bytes().to_vec(),
    )]));
    e.set_window(100.0, 60.0, 1.0);
    e.start();
    // window (50,30) -> ((50-2)/3, (30-3)/3) = (16, 9)
    e.pointer_event(Phase::Down, 0, 50.0, 30.0);
    e.mouse_move(5.0, 3.0); // (5-2)/3 = 1, (3-3)/3 = 0
    e.frame(0.016);
    let (px, py) = {
        let i = e.shared().input.borrow();
        (i.pointers[0].x, i.pointers[0].y)
    };
    assert!((px - 16.0).abs() < 1e-3 && (py - 9.0).abs() < 1e-3, "({px}, {py})");
    let m = e.shared().input.borrow().mouse;
    assert!((m.0 - 1.0).abs() < 1e-3 && m.1.abs() < 1e-3, "{m:?}");
    // HiDPI: logical window 50x30 at scale 2 is the same 100x60 pixels.
    e.set_window(50.0, 30.0, 2.0);
    e.pointer_event(Phase::Move, 0, 25.0, 15.0);
    e.frame(0.016);
    let p = e.shared().input.borrow().pointers[0];
    assert!((p.x - 16.0).abs() < 1e-3 && (p.y - 9.0).abs() < 1e-3, "{p:?}");
}

#[test]
fn error_overlay_lands_on_the_screen_even_if_the_script_died_inside_a_canvas() {
    let Some((e, s)) = shot_with(
        r#"
        local c
        return {
            load = function() c = gfx.canvas(8, 8) end,
            draw = function()
                gfx.target(c, 0x00ff00ff)
                gfx.blend("add")
                error("died while drawing into a canvas")
            end,
        }
        "#,
        120,
        80,
        1,
        true,
    ) else {
        return;
    };
    assert!(e.script_error().unwrap().contains("died while drawing"));
    s.expect(100, 70, [0x30, 0x0a, 0x0a, 255], 0); // overlay background reached the main pass
}

#[test]
fn postfx_effects_render_through_a_canvas() {
    let (_, s) = shot_or_skip!(
        r#"
        local PostFX = require("@engine/postfx")
        local fx
        local game = {}
        function game.load() fx = PostFX.new(8, 8, "nearest") end
        function game.draw()
            gfx.clear(0x000000ff)
            fx:begin(0xff0000ff); fx:finish("grayscale", nil, 0, 0, 16, 16)
            fx:begin(0xff0000ff); fx:finish("invert", {}, 16, 0, 16, 16)
            fx:begin(0xff0000ff); fx:finish("tint", { r = 0, g = 0, b = 1, amount = 1 }, 32, 0, 16, 16)
            fx:begin(0xffffffff); fx:finish("vignette", { strength = 1 }, 0, 16, 64, 64)
            fx:begin(0xff0000ff); fx:finish(nil, nil, 64, 0, 16, 16)           -- no effect: plain blit
        end
        return game
        "#,
        96,
        96,
        1
    );
    s.expect(8, 8, [76, 76, 76, 255], 2); // red -> luma 0.299
    s.expect(24, 8, [0, 255, 255, 255], 1); // inverted red
    s.expect(40, 8, [0, 0, 255, 255], 1); // fully tinted blue
    s.expect(72, 8, [255, 0, 0, 255], 0); // untouched
    s.expect(32, 48, [255, 255, 255, 255], 6); // vignette centre stays bright
    let corner = s.at(0, 16);
    assert!(corner[0] < 12, "vignette darkens the corners: {corner:?}");
}

#[test]
fn framebuffer_presents_and_reuploads_only_when_dirty() {
    let (_, s) = shot_or_skip!(
        r#"
        local FB = require("@engine/framebuffer")
        local fb
        local game = {}
        function game.load()
            fb = FB.new(4, 2)
            fb:clear(0x101010ff)
            fb:set(0, 0, 0xff0000ff); fb:set(3, 1, 0x00ff00ff)
        end
        function game.update()
            if time.frame() == 2 then fb:set(1, 0, 0x0000ffff) end   -- change after the first present
        end
        function game.draw()
            gfx.clear(0x000000ff)
            fb:present(0, 0, 32, 16)    -- 8x scale, nearest
        end
        return game
        "#,
        40,
        20,
        2
    );
    s.expect(4, 4, [255, 0, 0, 255], 0);
    s.expect(12, 4, [0, 0, 255, 255], 0); // the later change reached the GPU
    s.expect(28, 12, [0, 255, 0, 255], 0);
    s.expect(20, 4, [0x10, 0x10, 0x10, 255], 0);
    s.expect(36, 18, [0, 0, 0, 255], 0);
}

#[test]
fn canvas_inside_virtual_resolution_goes_through_every_pass() {
    let (_, s) = shot_or_skip!(
        r#"
        local canvas
        local game = {}
        function game.load()
            gfx.resolution(40, 24, "integer")
            canvas = gfx.canvas(8, 8, "nearest")
        end
        function game.draw()
            gfx.clear(0x0000ffff)
            gfx.target(canvas, 0xff0000ff)
            gfx.rect(2, 2, 4, 4, 0x00ff00ff)
            gfx.target()                       -- back to the VIRTUAL main target
            gfx.sprite(canvas, 10, 10, 16, 16) -- 2x inside the 40x24 game space
            gfx.text("A", 0, 0, 8, 0xffffffff)
        end
        return game
        "#,
        80,
        48,
        1
    );
    // game space is shown at exactly 2x, so game (x, y) is window (2x, 2y)
    s.expect(2 * 10 + 2, 2 * 10 + 2, [255, 0, 0, 255], 0); // canvas border
    s.expect(2 * 18, 2 * 18, [0, 255, 0, 255], 0); // canvas centre
    s.expect(2 * 30, 2 * 20, [0, 0, 255, 255], 0); // background
    // The glyph drawn on the main pass lands at the top-left, 2x scaled and crisp.
    let lit = (0..16).flat_map(|y| (0..16).map(move |x| (x, y))).filter(|&(x, y)| s.at(x, y) == [255, 255, 255, 255]).count();
    assert!(lit > 8, "text should be visible in the virtual target, lit = {lit}");
}

/// Drives the shipped demo through its `res` and `fx` buttons with real pointer
/// events, rendering after each step. Covers layout in tiny virtual
/// resolutions, pointer mapping through the letterbox, and every effect.
#[test]
fn shipped_demo_resolution_and_effect_buttons_work_end_to_end() {
    use tiny_engine::input::Phase;
    let (w, h) = (1000u32, 600u32);
    let mut e = Engine::new(Vfs::embedded());
    e.set_window(w as f32, h as f32, 1.0);
    e.start();
    let click = |e: &mut Engine, x: f32, y: f32| {
        e.pointer_event(Phase::Down, 0, x, y);
        e.pointer_event(Phase::Up, 0, x, y);
        for _ in 0..3 {
            e.frame(1.0 / 60.0);
        }
        assert_eq!(e.script_error(), None, "after clicking ({x}, {y})");
    };
    for _ in 0..3 {
        e.frame(1.0 / 60.0);
    }

    // native layout (window 1000x600): buttons are 92 wide at x = 8 + i*98, y centre = 600 - 23
    click(&mut e, 8.0 + 3.0 * 98.0 + 46.0, 577.0); // "res" -> 320x180 integer
    assert_eq!(e.view_size(), (320.0, 180.0));
    // game space is shown at 3x (960x540) centred at (20, 30): the fx button now sits at
    // game (284, 157) -> window (20 + 284*3, 30 + 157*3)
    click(&mut e, 20.0 + 284.0 * 3.0, 30.0 + 157.0 * 3.0); // "fx" -> scanlines
    for _ in 0..30 {
        e.frame(1.0 / 60.0);
    }
    assert_eq!(e.script_error(), None);
    let Ok(img) = render_offscreen(&e, w, h) else {
        eprintln!("SKIPPED (no GPU adapter)");
        return;
    };
    save_png("demo-virtual-integer-fx.png", &img, w, h);
    let s = Shot { img, w };
    s.expect(5, 300, [0, 0, 0, 255], 0); // pillarbox bars
    s.expect(995, 300, [0, 0, 0, 255], 0);
    s.expect(500, 10, [0, 0, 0, 255], 0); // letterbox bar (600 - 540 = 60 -> 30 each)
    assert_ne!(s.at(500, 300), [0, 0, 0, 255], "game area is drawn");

    // cycle through the remaining effects and the 640x360 fit resolution
    for _ in 0..4 {
        click(&mut e, 20.0 + 284.0 * 3.0, 30.0 + 157.0 * 3.0); // fx
        for _ in 0..5 {
            e.frame(1.0 / 60.0);
        }
        assert!(render_offscreen(&e, w, h).is_ok());
    }
    click(&mut e, 20.0 + 222.0 * 3.0, 30.0 + 157.0 * 3.0); // "res" button (game x = 8 + 3*62 + 28) -> 640x360 fit
    assert_eq!(e.view_size(), (640.0, 360.0));
    for _ in 0..5 {
        e.frame(1.0 / 60.0);
    }
    assert_eq!(e.script_error(), None);
    assert!(render_offscreen(&e, w, h).is_ok());
}

fn save_png(name: &str, img: &[u8], w: u32, h: u32) {
    let path = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("target").join(name);
    let mut enc = png::Encoder::new(std::fs::File::create(path).unwrap(), w, h);
    enc.set_color(png::ColorType::Rgba);
    enc.set_depth(png::BitDepth::Eight);
    enc.write_header().unwrap().write_image_data(img).unwrap();
}

fn png(w: u32, h: u32) -> Vec<u8> {
    let mut out = Vec::new();
    let mut enc = png::Encoder::new(&mut out, w, h);
    enc.set_color(png::ColorType::Rgba);
    enc.set_depth(png::BitDepth::Eight);
    enc.write_header().unwrap().write_image_data(&vec![255u8; (w * h * 4) as usize]).unwrap();
    out
}
