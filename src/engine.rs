//! The engine core: owns the script VM and drives one frame at a time.
//! It knows nothing about windows or GPUs, so it runs identically on
//! Android, desktop and headless (tests, benchmarks, CI).

use crate::{
    config::Config,
    display,
    input::{InputEvent, Phase},
    script::Script,
    shared::{Shared, TimeInfo, WindowInfo},
    storage::Storage,
    vfs::Vfs,
};
use std::rc::Rc;

/// Longest frame step we will simulate; protects against huge `dt` after the
/// app was suspended or a debugger pause.
const MAX_FRAME_DT: f32 = 0.1;
const MAX_FIXED_STEPS: u32 = 8;

pub struct Engine {
    shared: Rc<Shared>,
    script: Script,
    started: bool,
    accumulator: f32,
    fps_time: f32,
    fps_frames: u32,
    scratch_events: Vec<InputEvent>,
}

impl Engine {
    /// Boots the VM and runs `main.luau` top-level code (which may call
    /// `engine.config`). `game.load` runs later, in [`Engine::start`].
    pub fn new(vfs: Vfs) -> Self {
        Self::with_storage(vfs, Storage::in_memory())
    }

    /// Like [`Engine::new`] with a save-game store (persistent when it has a
    /// directory). Storage is available to the game's top-level code.
    pub fn with_storage(vfs: Vfs, storage: Storage) -> Self {
        let shared = Rc::new(Shared::new(vfs, storage));
        let script = Script::boot(&shared);
        Self {
            shared,
            script,
            started: false,
            accumulator: 0.0,
            fps_time: 0.0,
            fps_frames: 0,
            scratch_events: Vec::new(),
        }
    }

    pub fn shared(&self) -> &Rc<Shared> {
        &self.shared
    }

    pub fn config(&self) -> Config {
        self.shared.config.borrow().clone()
    }

    pub fn script(&self) -> &Script {
        &self.script
    }

    pub fn error(&self) -> Option<&str> {
        self.script.error()
    }

    /// Alias of [`Engine::error`]: the current script error, if any.
    pub fn script_error(&self) -> Option<&str> {
        self.script.error()
    }

    pub fn should_quit(&self) -> bool {
        self.shared.quit.get()
    }

    /// Size of the area scripts draw into: the virtual resolution when one is
    /// set, otherwise the window in logical points.
    pub fn view_size(&self) -> (f32, f32) {
        match self.shared.display.get().virtual_size {
            Some((w, h)) => (w as f32, h as f32),
            None => {
                let w = self.shared.window.get();
                (w.width, w.height)
            }
        }
    }

    /// Sets the logical window size (points) and DPI scale.
    pub fn set_window(&mut self, width: f32, height: f32, scale: f32) {
        let old = self.shared.window.get();
        let (width, height, scale) = (width.max(1.0), height.max(1.0), scale.max(0.1));
        let new = WindowInfo {
            width,
            height,
            scale,
            phys_width: (width * scale).round().max(1.0),
            phys_height: (height * scale).round().max(1.0),
        };
        self.shared.window.set(new);
        let (vw, vh) = self.view_size();
        self.shared.draw.borrow_mut().set_view(vw, vh);
        let virtual_mode = self.shared.display.get().virtual_size.is_some();
        if self.started && !virtual_mode && (old.width != new.width || old.height != new.height) {
            self.script.call_resize(new.width, new.height);
        }
    }

    /// Window position (logical points) -> game coordinates.
    fn to_view(&self, x: f32, y: f32) -> (f32, f32) {
        let d = self.shared.display.get();
        if d.virtual_size.is_none() {
            return (x, y);
        }
        let w = self.shared.window.get();
        display::window_to_virtual(&d, w.phys_width, w.phys_height, x * w.scale, y * w.scale)
    }

    /// Calls `game.load()`. Call once the window size is known.
    pub fn start(&mut self) {
        if !self.started {
            self.started = true;
            self.script.call_load();
        }
    }

    /// Discards the VM and restarts the game (textures are kept).
    pub fn reload(&mut self) {
        log::info!("reloading scripts");
        self.shared.input.borrow_mut().events.clear();
        self.script = Script::boot(&self.shared);
        self.accumulator = 0.0;
        self.started = false;
        self.start();
    }

    /// Pointer event in window coordinates (logical points); mapped into game
    /// coordinates when a virtual resolution is active.
    pub fn pointer_event(&mut self, phase: Phase, id: u64, x: f32, y: f32) {
        let (x, y) = self.to_view(x, y);
        self.shared.input.borrow_mut().pointer_event(phase, id, x, y);
    }

    /// Mouse hover position in window coordinates (logical points).
    pub fn mouse_move(&mut self, x: f32, y: f32) {
        let p = self.to_view(x, y);
        self.shared.input.borrow_mut().mouse = p;
    }

    pub fn wheel(&mut self, dx: f32, dy: f32) {
        let mut i = self.shared.input.borrow_mut();
        i.wheel.0 += dx;
        i.wheel.1 += dy;
    }

    pub fn key_event(&mut self, name: &'static str, down: bool) {
        self.shared.input.borrow_mut().key_event(name, down);
    }

    /// Runs one frame: input events, fixed steps, `update`, then `draw`,
    /// recording into the shared [`crate::gfx::DrawList`].
    pub fn frame(&mut self, dt: f32) {
        let dt = if dt.is_finite() { dt.clamp(0.0, MAX_FRAME_DT) } else { 0.0 };
        let (view_w, view_h) = self.view_size();

        let t = self.shared.time.get();
        let (now, frame) = (t.now + dt as f64, t.frame + 1);
        self.fps_time += dt;
        self.fps_frames += 1;
        let mut fps = t.fps;
        if self.fps_time >= 0.5 {
            fps = self.fps_frames as f32 / self.fps_time;
            self.fps_time = 0.0;
            self.fps_frames = 0;
        }
        self.shared.time.set(TimeInfo { now, dt, frame, fps });

        {
            let mut d = self.shared.draw.borrow_mut();
            d.begin_frame(view_w, view_h);
            d.set_present(self.shared.display.get());
            d.time = now as f32;
        }

        // Swap the event queue out so no RefCell borrow is held during script calls.
        {
            let mut inp = self.shared.input.borrow_mut();
            std::mem::swap(&mut self.scratch_events, &mut inp.events);
        }
        let mut events = std::mem::take(&mut self.scratch_events);
        for ev in events.drain(..) {
            match ev {
                InputEvent::Pointer { phase, id, x, y } => self.script.call_pointer(phase, id, x, y),
                InputEvent::Key { name, down } => self.script.call_key(name, down),
            }
        }
        self.scratch_events = events;

        if self.script.has_fixed_update() {
            let step = self.shared.config.borrow().fixed_dt;
            self.accumulator += dt;
            let mut steps = 0;
            while self.accumulator >= step && steps < MAX_FIXED_STEPS {
                self.script.call_fixed_update(step);
                self.accumulator -= step;
                steps += 1;
            }
            if steps == MAX_FIXED_STEPS {
                self.accumulator = 0.0; // drop the backlog instead of spiralling
            }
        }
        self.script.call_update(dt);
        self.script.call_draw();

        if let Some(msg) = self.script.error() {
            draw_error_overlay(&self.shared, msg);
        }
        self.shared.input.borrow_mut().end_frame();
    }
}

/// Full-screen error report, readable on a phone, replacing the broken frame.
fn draw_error_overlay(shared: &Shared, msg: &str) {
    let mut d = shared.draw.borrow_mut();
    // Back to the main surface with default state, whatever the script left behind.
    let _ = d.set_target(None, None);
    d.reset_camera();
    let (vw, vh) = d.view();
    let win = crate::shared::WindowInfo { width: vw, height: vh, ..shared.window.get() };
    d.rect(0.0, 0.0, win.width, win.height, 0x300a0aff, 0.0);
    let size = if win.width < 600.0 { 10.0 } else { 14.0 };
    let margin = 12.0;
    d.text("SCRIPT ERROR", margin, margin, size * 1.5, 0xff6060ff);
    let cols = (((win.width - margin * 2.0) / size).floor() as usize).max(8);
    let mut y = margin + size * 3.0;
    for line in msg.lines() {
        let chars: Vec<char> = line.chars().collect();
        if chars.is_empty() {
            y += size * 1.25;
            continue;
        }
        for chunk in chars.chunks(cols) {
            if y > win.height {
                return;
            }
            let s: String = chunk.iter().collect();
            d.text(&s, margin, y, size, 0xffe0e0ff);
            y += size * 1.25;
        }
    }
}
