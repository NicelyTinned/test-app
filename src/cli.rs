//! Desktop command line: windowed run, headless run, benchmark, screenshot.

use crate::{
    engine::Engine,
    gfx::renderer,
    platform,
    storage::{Storage, default_desktop_dir},
    vfs::Vfs,
};
use std::{path::PathBuf, time::Instant};

const HELP: &str = "\
tiny-engine [OPTIONS]

  --game <DIR>        Load scripts from DIR instead of the embedded game (F5 reloads)
  --headless          Run without a window (no GPU needed unless --screenshot)
  --frames <N>        Headless: number of frames to simulate (default 60)
  --size <WxH>        Headless: logical size (default 960x540)
  --screenshot <PNG>  Headless: render the last frame to a PNG (needs a GPU/lavapipe)
  --bench             Headless: print timing statistics
  --save-dir <DIR>    Where storage.* keeps save files (default: per-user data dir; headless: memory)
  -h, --help
";

struct Args {
    game: Option<PathBuf>,
    headless: bool,
    frames: u32,
    size: (u32, u32),
    screenshot: Option<PathBuf>,
    bench: bool,
    save_dir: Option<PathBuf>,
}

fn parse(args: &[String]) -> Result<Args, String> {
    let mut a = Args { game: None, headless: false, frames: 60, size: (960, 540), screenshot: None, bench: false, save_dir: None };
    let mut it = args.iter();
    while let Some(arg) = it.next() {
        let mut val = |name: &str| it.next().cloned().ok_or(format!("{name} needs a value"));
        match arg.as_str() {
            "--game" => a.game = Some(PathBuf::from(val("--game")?)),
            "--headless" => a.headless = true,
            "--frames" => a.frames = val("--frames")?.parse().map_err(|_| "bad --frames")?,
            "--size" => {
                let v = val("--size")?;
                let (w, h) = v.split_once('x').ok_or("--size must look like 960x540")?;
                a.size = (w.parse().map_err(|_| "bad width")?, h.parse().map_err(|_| "bad height")?);
            }
            "--screenshot" => a.screenshot = Some(PathBuf::from(val("--screenshot")?)),
            "--bench" => a.bench = true,
            "--save-dir" => a.save_dir = Some(PathBuf::from(val("--save-dir")?)),
            "-h" | "--help" => return Err(HELP.into()),
            other => return Err(format!("unknown argument '{other}'\n\n{HELP}")),
        }
    }
    Ok(a)
}

pub fn main(args: Vec<String>) -> i32 {
    let a = match parse(&args) {
        Ok(a) => a,
        Err(msg) => {
            eprintln!("{msg}");
            return 2;
        }
    };
    let vfs = match &a.game {
        Some(dir) => Vfs::Dir(dir.clone()),
        None => Vfs::embedded(),
    };
    let storage = match (&a.save_dir, a.headless) {
        (Some(dir), _) => Storage::with_dir(dir),
        (None, false) => {
            let app = a.game.as_ref().and_then(|g| g.file_name()).map(|n| n.to_string_lossy().into_owned());
            match default_desktop_dir(app.as_deref().unwrap_or("game")) {
                Some(dir) => Storage::with_dir(dir),
                None => Storage::in_memory(),
            }
        }
        (None, true) => Storage::in_memory(),
    };
    let engine = Engine::with_storage(vfs, storage);

    if a.headless {
        return headless(engine, &a);
    }
    let event_loop = match winit::event_loop::EventLoop::new() {
        Ok(e) => e,
        Err(e) => {
            eprintln!("cannot create window system event loop: {e}\n(use --headless on machines without a display)");
            return 1;
        }
    };
    match platform::run(event_loop, engine) {
        Ok(()) => 0,
        Err(e) => {
            eprintln!("error: {e}");
            1
        }
    }
}

fn headless(mut engine: Engine, a: &Args) -> i32 {
    engine.set_window(a.size.0 as f32, a.size.1 as f32, 1.0);
    engine.start();
    let dt = 1.0 / 60.0;
    let mut times = Vec::with_capacity(a.frames as usize);
    let (mut inst_max, mut batch_max) = (0usize, 0usize);
    for _ in 0..a.frames {
        let t = Instant::now();
        engine.frame(dt);
        times.push(t.elapsed().as_secs_f64() * 1000.0);
        let d = engine.shared().draw.borrow();
        inst_max = inst_max.max(d.instances.len());
        batch_max = batch_max.max(d.batches.len());
    }
    if let Some(e) = engine.error() {
        eprintln!("script error:\n{e}");
    }
    if a.bench || engine.error().is_some() {
        times.sort_by(|x, y| x.partial_cmp(y).unwrap());
        let n = times.len().max(1);
        let avg = times.iter().sum::<f64>() / n as f64;
        println!(
            "frames={} avg={:.3}ms p50={:.3}ms p99={:.3}ms max={:.3}ms | max instances={} max batches={} lua mem={:.1}KiB",
            a.frames,
            avg,
            times.get(n / 2).copied().unwrap_or(0.0),
            times.get(n * 99 / 100).copied().unwrap_or(0.0),
            times.last().copied().unwrap_or(0.0),
            inst_max,
            batch_max,
            engine.script().memory_used() as f64 / 1024.0
        );
    }
    if let Some(path) = &a.screenshot {
        let rgba = match render_offscreen(&engine, a.size.0, a.size.1) {
            Ok(i) => i,
            Err(e) => {
                eprintln!("screenshot failed: {e}");
                return 1;
            }
        };
        let file = std::fs::File::create(path).expect("create screenshot file");
        let mut enc = png::Encoder::new(std::io::BufWriter::new(file), a.size.0, a.size.1);
        enc.set_color(png::ColorType::Rgba);
        enc.set_depth(png::BitDepth::Eight);
        enc.write_header().and_then(|mut w| w.write_image_data(&rgba)).expect("write png");
        println!("wrote {}", path.display());
    }
    if engine.error().is_some() { 1 } else { 0 }
}

thread_local! {
    /// (engine id, renderer). Textures are uploaded to a renderer exactly once,
    /// so repeated screenshots of one engine must reuse its renderer.
    static OFFSCREEN: std::cell::RefCell<Option<(u64, renderer::Renderer)>> = const { std::cell::RefCell::new(None) };
}

/// Renders the engine's most recent frame on the GPU (software Vulkan is fine)
/// and returns tightly packed RGBA8. `Err` when no adapter is available.
/// Keeps one renderer per engine per thread so textures persist across calls.
pub fn render_offscreen(engine: &Engine, width: u32, height: u32) -> Result<Vec<u8>, String> {
    let shared = engine.shared();
    OFFSCREEN.with(|cell| {
        let mut slot = cell.borrow_mut();
        if slot.as_ref().map(|(id, _)| *id) != Some(shared.id) {
            *slot = Some((shared.id, renderer::headless_renderer()?));
        }
        let r = &mut slot.as_mut().unwrap().1;
        r.upload_pending(&mut shared.assets.borrow_mut());
        Ok(r.render_to_rgba(&shared.draw.borrow(), &shared.shaders.borrow(), width, height))
    })
}
