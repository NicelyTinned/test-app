//! Script + draw-recording cost per frame (no GPU). Run with:
//!   cargo test --release --test bench -- --ignored --nocapture
//! Debug builds are meaningless for this: use --release.

use std::time::Instant;
use tiny_engine::{engine::Engine, vfs::Vfs};

const N: usize = 20_000;

fn script(mode: &str) -> String {
    format!(
        r##"
local Scene = require("@engine/scene")
local MODE = "{mode}"
local N = {N}
local g = {{}}
local xs, ys, vxs, vys, cols = {{}}, {{}}, {{}}, {{}}, {{}}
local tex
local buf = buffer.create(40 * N)
local scene = Scene.new()
local Ent = {{}}
Ent.__index = Ent
function Ent:update(dt)
	local x, y = self.x + self.vx * dt, self.y + self.vy * dt
	if x < 0 or x > 960 then self.vx = -self.vx end
	if y < 0 or y > 540 then self.vy = -self.vy end
	self.x, self.y = x, y
end
function Ent:draw() gfx.sprite(tex, self.x, self.y, 8, 8, self.c, 0, 0, 0, 1, 1) end

function g.load()
	tex = gfx.image("s.png")
	for i = 1, N do
		xs[i], ys[i] = math.random() * 960, math.random() * 540
		vxs[i], vys[i] = (math.random() - 0.5) * 200, (math.random() - 0.5) * 200
		cols[i] = 0xffffffff
		if MODE == "scene" then
			scene:spawn(setmetatable({{ x = xs[i], y = ys[i], vx = vxs[i], vy = vys[i], c = 0xffffffff }}, Ent))
		end
	end
end

function g.update(dt)
	if MODE == "scene" then
		scene:update(dt)
		return
	end
	for i = 1, N do
		local x, y = xs[i] + vxs[i] * dt, ys[i] + vys[i] * dt
		if x < 0 or x > 960 then vxs[i] = -vxs[i] end
		if y < 0 or y > 540 then vys[i] = -vys[i] end
		xs[i], ys[i] = x, y
	end
end

function g.draw()
	if MODE == "call" then
		for i = 1, N do gfx.sprite(tex, xs[i], ys[i], 8, 8, cols[i], 0, 0, 0, 1, 1) end
	elseif MODE == "batch" then
		local o = 0
		for i = 1, N do
			buffer.writef32(buf, o, xs[i])
			buffer.writef32(buf, o + 4, ys[i])
			buffer.writef32(buf, o + 8, 8)
			buffer.writef32(buf, o + 12, 8)
			buffer.writef32(buf, o + 16, 0)
			buffer.writef32(buf, o + 20, 0)
			buffer.writef32(buf, o + 24, 0)
			buffer.writef32(buf, o + 28, 1)
			buffer.writef32(buf, o + 32, 1)
			buffer.writeu32(buf, o + 36, cols[i])
			o += 40
		end
		gfx.batch(tex, buf, N)
	else
		scene:draw()
	end
end
return g
"##
    )
}

fn png1() -> Vec<u8> {
    let mut out = Vec::new();
    let mut e = png::Encoder::new(&mut out, 1, 1);
    e.set_color(png::ColorType::Rgba);
    e.set_depth(png::BitDepth::Eight);
    e.write_header().unwrap().write_image_data(&[255; 4]).unwrap();
    out
}

fn run(mode: &str) -> (f64, usize) {
    let mut e = Engine::new(Vfs::memory([("main.luau", script(mode).into_bytes()), ("s.png", png1())]));
    e.set_window(960.0, 540.0, 1.0);
    e.start();
    for _ in 0..60 {
        e.frame(1.0 / 60.0);
    }
    let frames = 300;
    let t = Instant::now();
    for _ in 0..frames {
        e.frame(1.0 / 60.0);
    }
    let ms = t.elapsed().as_secs_f64() * 1e3 / frames as f64;
    assert_eq!(e.script_error(), None);
    let n = e.shared().draw.borrow().instances.len();
    (ms, n)
}

#[test]
#[ignore]
fn bench_draw_paths() {
    println!("\n{N} sprites/frame, ms per frame (update + draw recording), JIT = Luau native codegen");
    for (label, nojit) in [("interpreter", true), ("JIT", false)] {
        // SAFETY: single-threaded test binary section; read once at VM boot.
        unsafe {
            if nojit { std::env::set_var("TINY_ENGINE_NOJIT", "1") } else { std::env::remove_var("TINY_ENGINE_NOJIT") }
        }
        for mode in ["call", "batch", "scene"] {
            let (ms, n) = run(mode);
            println!("  {label:<12} {mode:<6} {ms:7.3} ms   ({n} instances, {:.0} ns/sprite)", ms * 1e6 / N as f64);
        }
    }
}
