//! The Luau-facing API: `gfx`, `input`, `time`, `engine`, `log` and a few
//! `math` extras. Hot functions take positional numbers (no tables) and
//! borrow shared state exactly once per call.

use crate::{
    gfx::draw::{FULL_UV, measure_text},
    input::InputState,
    shared::Shared,
};
use mlua::{Buffer, Lua, MultiValue, Table, Value, Variadic};
use std::{cell::RefCell, io::Read, rc::Rc};

const WHITE: u32 = 0xffffffff;

#[inline]
fn col(c: Option<f64>) -> u32 {
    match c {
        Some(v) => v as u32, // saturating cast; 0xRRGGBBAA fits u32 exactly
        None => WHITE,
    }
}

pub fn install(lua: &Lua, sh: &Rc<Shared>) -> mlua::Result<()> {
    let g = lua.globals();
    g.set("gfx", gfx(lua, sh)?)?;
    g.set("input", input(lua, sh)?)?;
    g.set("time", time(lua, sh)?)?;
    g.set("engine", engine(lua, sh)?)?;
    install_log(lua)?;
    extend_math(lua)?;
    Ok(())
}

fn gfx(lua: &Lua, sh: &Rc<Shared>) -> mlua::Result<Table> {
    let t = lua.create_table()?;

    // ---- state ---------------------------------------------------------
    let s = sh.clone();
    t.set("clear", lua.create_function(move |_, c: f64| {
        s.draw.borrow_mut().clear = c as u32;
        Ok(())
    })?)?;

    let s = sh.clone();
    t.set("size", lua.create_function(move |_, ()| {
        let w = s.window.get();
        Ok((w.width, w.height))
    })?)?;

    let s = sh.clone();
    t.set("scale", lua.create_function(move |_, ()| Ok(s.window.get().scale))?)?;

    let s = sh.clone();
    t.set("camera", lua.create_function(move |_, (x, y, zoom): (f32, f32, Option<f32>)| {
        s.draw.borrow_mut().set_camera(x, y, zoom.unwrap_or(1.0));
        Ok(())
    })?)?;

    let s = sh.clone();
    t.set("camera_reset", lua.create_function(move |_, ()| {
        s.draw.borrow_mut().reset_camera();
        Ok(())
    })?)?;

    let s = sh.clone();
    t.set("screen_to_world", lua.create_function(move |_, (x, y): (f32, f32)| {
        Ok(s.draw.borrow().screen_to_world(x, y))
    })?)?;

    // ---- shapes --------------------------------------------------------
    let s = sh.clone();
    t.set("rect", lua.create_function(
        move |_, (x, y, w, h, c, rot): (f32, f32, f32, f32, Option<f64>, Option<f32>)| {
            s.draw.borrow_mut().rect(x, y, w, h, col(c), rot.unwrap_or(0.0));
            Ok(())
        },
    )?)?;

    let s = sh.clone();
    t.set("rrect", lua.create_function(
        move |_, (x, y, w, h, r, c): (f32, f32, f32, f32, f32, Option<f64>)| {
            s.draw.borrow_mut().round_rect(x, y, w, h, r, col(c));
            Ok(())
        },
    )?)?;

    let s = sh.clone();
    t.set("circle", lua.create_function(move |_, (x, y, r, c): (f32, f32, f32, Option<f64>)| {
        s.draw.borrow_mut().circle(x, y, r, col(c));
        Ok(())
    })?)?;

    let s = sh.clone();
    t.set("ring", lua.create_function(move |_, (x, y, r, th, c): (f32, f32, f32, f32, Option<f64>)| {
        s.draw.borrow_mut().ring(x, y, r, th, col(c));
        Ok(())
    })?)?;

    let s = sh.clone();
    t.set("line", lua.create_function(
        move |_, (x1, y1, x2, y2, th, c): (f32, f32, f32, f32, Option<f32>, Option<f64>)| {
            s.draw.borrow_mut().line(x1, y1, x2, y2, th.unwrap_or(1.0), col(c));
            Ok(())
        },
    )?)?;

    // ---- images --------------------------------------------------------
    let s = sh.clone();
    t.set("image", lua.create_function(move |_, (path, filter): (String, Option<String>)| {
        let nearest = match filter.as_deref() {
            None | Some("linear") => false,
            Some("nearest") => true,
            Some(other) => return Err(mlua::Error::runtime(format!("gfx.image: unknown filter '{other}' (use \"nearest\" or \"linear\")"))),
        };
        let r = s.assets.borrow_mut().load_image(&s.vfs, &path, nearest);
        r.map_err(|e| mlua::Error::runtime(format!("gfx.image: {e}")))
    })?)?;

    let s = sh.clone();
    t.set("texture_size", lua.create_function(move |_, tex: u32| {
        s.assets.borrow().size(tex).ok_or_else(|| mlua::Error::runtime(format!("gfx.texture_size: unknown texture {tex}")))
    })?)?;

    let s = sh.clone();
    t.set("sprite", lua.create_function(
        move |_, (tex, x, y, w, h, c, rot, u0, v0, u1, v1): (u32, f32, f32, f32, f32, Option<f64>, Option<f32>, Option<f32>, Option<f32>, Option<f32>, Option<f32>)| {
            let uv = match (u0, v0, u1, v1) {
                (Some(a), Some(b), Some(c2), Some(d)) => [a, b, c2, d],
                _ => FULL_UV,
            };
            s.draw.borrow_mut().sprite(tex, x, y, w, h, col(c), rot.unwrap_or(0.0), uv);
            Ok(())
        },
    )?)?;

    // Fast path: many sprites in one call, read from a Luau `buffer`.
    // Layout per sprite (40 bytes, little-endian):
    //   f32 x, y, w, h, rot, u0, v0, u1, v1 ; u32 colour (0xRRGGBBAA)
    let s = sh.clone();
    let scratch: RefCell<Vec<u8>> = RefCell::new(Vec::new());
    t.set("batch", lua.create_function(move |_, (tex, buf, count): (u32, Buffer, usize)| {
        const STRIDE: usize = 40;
        let need = count.checked_mul(STRIDE).ok_or_else(|| mlua::Error::runtime("gfx.batch: count too large"))?;
        if buf.len() < need {
            return Err(mlua::Error::runtime(format!(
                "gfx.batch: buffer holds {} bytes but {count} sprites need {need}", buf.len()
            )));
        }
        let mut bytes = scratch.borrow_mut();
        bytes.resize(need, 0);
        buf.cursor().read_exact(&mut bytes).map_err(mlua::Error::external)?;
        let mut d = s.draw.borrow_mut();
        let f = |c: &[u8], i: usize| f32::from_le_bytes([c[i], c[i + 1], c[i + 2], c[i + 3]]);
        for c in bytes.chunks_exact(STRIDE) {
            let color = u32::from_le_bytes([c[36], c[37], c[38], c[39]]);
            d.sprite(tex, f(c, 0), f(c, 4), f(c, 8), f(c, 12), color, f(c, 16), [f(c, 20), f(c, 24), f(c, 28), f(c, 32)]);
        }
        Ok(())
    })?)?;

    // ---- text ----------------------------------------------------------
    let s = sh.clone();
    t.set("text", lua.create_function(
        move |_, (text, x, y, size, c): (mlua::LuaString, f32, f32, Option<f32>, Option<f64>)| {
            let text = text.to_str()?;
            s.draw.borrow_mut().text(&text, x, y, size.unwrap_or(16.0), col(c));
            Ok(())
        },
    )?)?;

    t.set("measure", lua.create_function(|_, (text, size): (mlua::LuaString, Option<f32>)| {
        let text = text.to_str()?;
        Ok(measure_text(&text, size.unwrap_or(16.0)))
    })?)?;

    // ---- colour helpers --------------------------------------------------
    t.set("rgba", lua.create_function(|_, (r, g, b, a): (f64, f64, f64, Option<f64>)| {
        let q = |v: f64| v.clamp(0.0, 255.0).round() as u32;
        Ok(((q(r) << 24) | (q(g) << 16) | (q(b) << 8) | q(a.unwrap_or(255.0))) as f64)
    })?)?;

    t.set("hsv", lua.create_function(|_, (h, s, v, a): (f64, f64, f64, Option<f64>)| {
        let h = h.rem_euclid(1.0) * 6.0;
        let (s, v) = (s.clamp(0.0, 1.0), v.clamp(0.0, 1.0));
        let (i, f) = (h.floor(), h - h.floor());
        let (p, q, t) = (v * (1.0 - s), v * (1.0 - s * f), v * (1.0 - s * (1.0 - f)));
        let (r, g, b) = match i as u32 % 6 {
            0 => (v, t, p),
            1 => (q, v, p),
            2 => (p, v, t),
            3 => (p, q, v),
            4 => (t, p, v),
            _ => (v, p, q),
        };
        let c = |x: f64| (x * 255.0).round() as u32;
        Ok(((c(r) << 24) | (c(g) << 16) | (c(b) << 8) | (a.unwrap_or(1.0).clamp(0.0, 1.0) * 255.0).round() as u32) as f64)
    })?)?;

    // ---- stats ---------------------------------------------------------
    let s = sh.clone();
    t.set("stats", lua.create_function(move |_, ()| {
        let d = s.draw.borrow();
        Ok((d.instances.len(), d.batches.len(), d.culled))
    })?)?;

    Ok(t)
}

fn input(lua: &Lua, sh: &Rc<Shared>) -> mlua::Result<Table> {
    let t = lua.create_table()?;

    let s = sh.clone();
    t.set("pointer_count", lua.create_function(move |_, ()| Ok(s.input.borrow().pointers.len()))?)?;

    // input.pointer(i) -> x, y, id   (1-based; nil when out of range)
    let s = sh.clone();
    t.set("pointer", lua.create_function(move |_, i: usize| {
        let inp = s.input.borrow();
        Ok(match i.checked_sub(1).and_then(|i| inp.pointers.get(i)) {
            Some(p) => MultiValue::from_iter([Value::Number(p.x as f64), Value::Number(p.y as f64), Value::Number(p.id as f64)]),
            None => MultiValue::new(),
        })
    })?)?;

    // input.pressed() -> x, y, id  of a pointer that went down this frame
    let s = sh.clone();
    t.set("pressed", lua.create_function(move |_, ()| {
        Ok(match s.input.borrow().pressed_pointer {
            Some(p) => MultiValue::from_iter([Value::Number(p.x as f64), Value::Number(p.y as f64), Value::Number(p.id as f64)]),
            None => MultiValue::new(),
        })
    })?)?;

    fn key_fn(lua: &Lua, sh: &Rc<Shared>, f: fn(&InputState, &str) -> bool) -> mlua::Result<mlua::Function> {
        let s = sh.clone();
        lua.create_function(move |_, name: mlua::LuaString| {
            let n = name.to_str()?;
            Ok(f(&s.input.borrow(), &n))
        })
    }
    t.set("key", key_fn(lua, sh, InputState::key_held)?)?;
    t.set("key_pressed", key_fn(lua, sh, InputState::key_just_pressed)?)?;
    t.set("key_released", key_fn(lua, sh, InputState::key_just_released)?)?;
    Ok(t)
}

fn time(lua: &Lua, sh: &Rc<Shared>) -> mlua::Result<Table> {
    let t = lua.create_table()?;
    let s = sh.clone();
    t.set("now", lua.create_function(move |_, ()| Ok(s.time.get().now))?)?;
    let s = sh.clone();
    t.set("delta", lua.create_function(move |_, ()| Ok(s.time.get().dt))?)?;
    let s = sh.clone();
    t.set("frame", lua.create_function(move |_, ()| Ok(s.time.get().frame as f64))?)?;
    let s = sh.clone();
    t.set("fps", lua.create_function(move |_, ()| Ok(s.time.get().fps))?)?;
    Ok(t)
}

fn engine(lua: &Lua, sh: &Rc<Shared>) -> mlua::Result<Table> {
    let t = lua.create_table()?;
    t.set("version", env!("CARGO_PKG_VERSION"))?;
    t.set("platform", std::env::consts::OS)?;

    let s = sh.clone();
    t.set("quit", lua.create_function(move |_, ()| {
        s.quit.set(true);
        Ok(())
    })?)?;

    // engine.config { title=, width=, height=, vsync=, fixed_dt= }
    let s = sh.clone();
    t.set("config", lua.create_function(move |_, opts: Table| {
        let mut c = s.config.borrow_mut();
        if let Some(v) = opts.get::<Option<String>>("title")? { c.title = v; }
        if let Some(v) = opts.get::<Option<u32>>("width")? { c.width = v.clamp(64, 16384); }
        if let Some(v) = opts.get::<Option<u32>>("height")? { c.height = v.clamp(64, 16384); }
        if let Some(v) = opts.get::<Option<bool>>("vsync")? { c.vsync = v; }
        if let Some(v) = opts.get::<Option<f32>>("fixed_dt")? {
            if !(v.is_finite() && v > 0.0005) {
                return Err(mlua::Error::runtime("engine.config: fixed_dt must be > 0.0005"));
            }
            c.fixed_dt = v;
        }
        Ok(())
    })?)?;
    Ok(t)
}

fn format_args(args: &Variadic<Value>) -> mlua::Result<String> {
    let mut out = String::new();
    for (i, v) in args.iter().enumerate() {
        if i > 0 {
            out.push('\t');
        }
        match v {
            Value::String(s) => out.push_str(&s.to_str()?),
            other => out.push_str(&other.to_string()?),
        }
    }
    Ok(out)
}

fn install_log(lua: &Lua) -> mlua::Result<()> {
    let t = lua.create_table()?;
    t.set("info", lua.create_function(|_, a: Variadic<Value>| { log::info!(target: "luau", "{}", format_args(&a)?); Ok(()) })?)?;
    t.set("warn", lua.create_function(|_, a: Variadic<Value>| { log::warn!(target: "luau", "{}", format_args(&a)?); Ok(()) })?)?;
    t.set("error", lua.create_function(|_, a: Variadic<Value>| { log::error!(target: "luau", "{}", format_args(&a)?); Ok(()) })?)?;
    lua.globals().set("log", t)?;
    // Route print() to the platform log (stdout is invisible on Android).
    lua.globals().set("print", lua.create_function(|_, a: Variadic<Value>| { log::info!(target: "luau", "{}", format_args(&a)?); Ok(()) })?)?;
    Ok(())
}

fn extend_math(lua: &Lua) -> mlua::Result<()> {
    // Defined in Luau (not Rust) so the compiler can inline it in hot loops.
    lua.load("function math.lerp(a: number, b: number, t: number): number return a + (b - a) * t end")
        .set_name("=prelude")
        .exec()
}
