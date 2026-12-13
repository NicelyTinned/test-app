//! Renders through the real wgpu pipeline and checks pixels.
//! Skips (passes) when the machine has no Vulkan/GL adapter.
//! Locally without a GPU: install `mesa-vulkan-drivers` (lavapipe).

use tiny_engine::{cli::render_offscreen, engine::Engine, vfs::Vfs};

const W: u32 = 160;
const H: u32 = 80;

fn px(img: &[u8], x: u32, y: u32) -> [u8; 4] {
    let i = ((y * W + x) * 4) as usize;
    [img[i], img[i + 1], img[i + 2], img[i + 3]]
}

fn near(a: [u8; 4], b: [u8; 4], tol: i32) -> bool {
    a.iter().zip(b).all(|(&x, y)| (i32::from(x) - i32::from(y)).abs() <= tol)
}

#[track_caller]
fn expect(img: &[u8], x: u32, y: u32, want: [u8; 4], tol: i32) {
    let got = px(img, x, y);
    assert!(near(got, want, tol), "pixel ({x},{y}) = {got:?}, expected {want:?} ±{tol}");
}

fn png2x2() -> Vec<u8> {
    let mut out = Vec::new();
    let mut e = png::Encoder::new(&mut out, 2, 2);
    e.set_color(png::ColorType::Rgba);
    e.set_depth(png::BitDepth::Eight);
    let px: [u8; 16] = [255, 0, 0, 255, 0, 255, 0, 255, 0, 0, 255, 255, 255, 255, 0, 255];
    e.write_header().unwrap().write_image_data(&px).unwrap();
    out
}

#[test]
fn pipeline_renders_expected_pixels() {
    let main = r##"
        local g = {}
        local tex
        function g.load() tex = gfx.image("q.png", "nearest") end
        function g.draw()
            gfx.clear(0x000000ff)
            -- opaque red, then 50% blue overlapping its lower-right corner
            gfx.rect(10, 10, 20, 20, 0xff0000ff)
            gfx.rect(20, 20, 20, 20, 0x0000ff80)
            -- circle and ring
            gfx.circle(60, 20, 10, 0x00ff00ff)
            gfx.ring(60, 55, 12, 4, 0xffffffff)
            -- rounded rect
            gfx.rrect(80, 5, 30, 30, 10, 0xffff00ff)
            -- 2x2 nearest texture, then a sub-rect (top-right quadrant = green)
            gfx.sprite(tex, 100, 45, 20, 20)
            gfx.sprite(tex, 130, 45, 20, 20, 0xffffffff, 0, 0.5, 0, 1, 0.5)
            -- rotated 90deg: a horizontal 20x4 bar becomes vertical
            gfx.rect(120, 8, 20, 4, 0xff00ffff, math.pi / 2)
            -- text
            gfx.text("HI", 4, 62, 16, 0xffffffff)
            -- camera: world (1000,1000) at screen centre, 2x zoom
            gfx.camera(1000, 1000, 2)
            gfx.rect(1000, 1000, 5, 5, 0x00ffffff)
            gfx.camera_reset()
        end
        return g"##;
    let mut e = Engine::new(Vfs::memory([("main.luau", main.as_bytes().to_vec()), ("q.png", png2x2())]));
    e.set_window(W as f32, H as f32, 1.0);
    e.start();
    e.frame(1.0 / 60.0);
    assert_eq!(e.script_error(), None);

    let img = match render_offscreen(&e, W, H) {
        Ok(i) => i,
        Err(err) => {
            eprintln!("SKIPPED (no GPU adapter): {err}");
            return;
        }
    };
    assert_eq!(img.len(), (W * H * 4) as usize);

    // clear + rect edges (pixel-exact, no AA on axis-aligned quads)
    expect(&img, 2, 2, [0, 0, 0, 255], 0);
    expect(&img, 12, 12, [255, 0, 0, 255], 0);
    expect(&img, 9, 15, [0, 0, 0, 255], 0);
    expect(&img, 30, 15, [0, 0, 0, 255], 0);
    // straight-alpha blend of 50% blue over red / over black
    expect(&img, 25, 25, [127, 0, 128, 255], 2);
    expect(&img, 35, 35, [0, 0, 128, 255], 2);
    // circle: inside is solid, bounding-box corner is empty, edge is anti-aliased
    expect(&img, 60, 20, [0, 255, 0, 255], 0);
    expect(&img, 51, 11, [0, 0, 0, 255], 0);
    expect(&img, 69, 20, [0, 255, 0, 255], 20); // just inside the right edge (AA)
    expect(&img, 70, 20, [0, 0, 0, 255], 0); // just outside it
    let aa = px(&img, 67, 13); // near the 45-degree boundary
    assert!(aa[1] > 20 && aa[1] < 235, "expected anti-aliased boundary pixel, got {aa:?}");
    // ring: hole in the middle, solid band at radius ~10
    expect(&img, 60, 55, [0, 0, 0, 255], 0);
    expect(&img, 60 + 10, 55, [255, 255, 255, 255], 8);
    // rounded rect: corner cut away, centre and straight edge filled
    expect(&img, 80, 5, [0, 0, 0, 255], 0);
    expect(&img, 95, 20, [255, 255, 0, 255], 0);
    expect(&img, 95, 6, [255, 255, 0, 255], 0);
    // texture quadrants (nearest) and sub-rect UVs
    expect(&img, 105, 50, [255, 0, 0, 255], 0);
    expect(&img, 115, 50, [0, 255, 0, 255], 0);
    expect(&img, 105, 60, [0, 0, 255, 255], 0);
    expect(&img, 115, 60, [255, 255, 0, 255], 0);
    expect(&img, 135, 50, [0, 255, 0, 255], 0);
    expect(&img, 145, 60, [0, 255, 0, 255], 0);
    // rotation: bar is now vertical around (130, 10)
    expect(&img, 130, 3, [255, 0, 255, 255], 0);
    expect(&img, 130, 17, [255, 0, 255, 255], 0);
    expect(&img, 122, 10, [0, 0, 0, 255], 0);
    // camera: 5x5 world rect at zoom 2 = 10x10 at the screen centre (80, 40)
    expect(&img, 85, 45, [0, 255, 255, 255], 0);
    expect(&img, 79, 39, [0, 0, 0, 255], 0);
    // text: some lit pixels in the string's box, none far outside it
    let mut lit = 0;
    for y in 62..78 {
        for x in 4..36 {
            if px(&img, x, y)[0] > 128 {
                lit += 1;
            }
        }
    }
    assert!(lit > 40, "text should light pixels, got {lit}");
    expect(&img, 50, 70, [0, 0, 0, 255], 0);
}

#[test]
fn shipped_demo_renders_something() {
    let mut e = Engine::new(Vfs::embedded());
    e.set_window(W as f32, H as f32, 1.0);
    e.start();
    for _ in 0..30 {
        e.frame(1.0 / 60.0);
    }
    let Ok(img) = render_offscreen(&e, W, H) else {
        eprintln!("SKIPPED (no GPU adapter)");
        return;
    };
    let bg = px(&img, 0, H - 1); // bottom bar region is darker than clear; just check variety
    let distinct: std::collections::HashSet<[u8; 4]> = (0..W * H).map(|i| px(&img, i % W, i / W)).collect();
    assert!(distinct.len() > 8, "demo frame should have many colours (bg {bg:?})");
}

/// Stress the instanced path: spawn thousands of balls in the real demo, in
/// every draw mode, render on the GPU and write the result for inspection.
#[test]
fn demo_with_thousands_of_balls_renders_in_every_mode() {
    use tiny_engine::input::Phase;
    let (w, h) = (960u32, 540u32);
    let mut e = Engine::new(Vfs::embedded());
    e.set_window(w as f32, h as f32, 1.0);
    e.start();
    for _ in 0..3 {
        // "+1000" button (bottom-left)
        e.pointer_event(Phase::Down, 0, 60.0, 520.0);
        e.pointer_event(Phase::Up, 0, 60.0, 520.0);
    }
    for mode in 1..=3 {
        for _ in 0..40 {
            e.frame(1.0 / 60.0);
        }
        assert_eq!(e.script_error(), None);
        let quads = e.shared().draw.borrow().instances.len();
        assert!(quads > 3000, "mode {mode}: expected >3000 quads, got {quads}");
        let Ok(img) = render_offscreen(&e, w, h) else {
            eprintln!("SKIPPED (no GPU adapter)");
            return;
        };
        let distinct: std::collections::HashSet<[u8; 4]> =
            (0..w * h).step_by(7).map(|i| px_w(&img, w, i % w, i / w)).collect();
        assert!(distinct.len() > 200, "mode {mode}: balls should add many colours, got {}", distinct.len());
        let out = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join(format!("target/demo-mode{mode}.png"));
        let mut enc = png::Encoder::new(std::fs::File::create(out).unwrap(), w, h);
        enc.set_color(png::ColorType::Rgba);
        enc.set_depth(png::BitDepth::Eight);
        enc.write_header().unwrap().write_image_data(&img).unwrap();
        // next mode
        e.key_event("m", true);
        e.key_event("m", false);
    }
}

fn px_w(img: &[u8], w: u32, x: u32, y: u32) -> [u8; 4] {
    let i = ((y * w + x) * 4) as usize;
    [img[i], img[i + 1], img[i + 2], img[i + 3]]
}
