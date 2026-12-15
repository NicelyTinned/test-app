use crate::{
    assets::Assets, config::Config, display::Present, gfx::{DrawList, shaders::Shaders}, input::InputState,
    storage::Storage, vfs::Vfs,
};
use std::{
    cell::{Cell, RefCell},
    sync::atomic::{AtomicU64, Ordering},
};

static NEXT_ID: AtomicU64 = AtomicU64::new(1);

#[derive(Clone, Copy, Debug, Default)]
pub struct TimeInfo {
    pub now: f64,
    pub dt: f32,
    pub frame: u64,
    pub fps: f32,
}

/// Logical window size (points) and DPI scale. All script coordinates are in
/// logical points: physical pixels / scale.
#[derive(Clone, Copy, Debug)]
pub struct WindowInfo {
    pub width: f32,
    pub height: f32,
    pub scale: f32,
    /// Physical size in pixels (what the surface actually is).
    pub phys_width: f32,
    pub phys_height: f32,
}

/// State shared between the engine, the platform layer and Luau API closures.
/// Single-threaded by design (`Rc<Shared>`); borrows are never held across a
/// call into Luau.
pub struct Shared {
    /// Unique per engine instance (lets helpers cache per-engine GPU state).
    pub id: u64,
    pub draw: RefCell<DrawList>,
    pub input: RefCell<InputState>,
    pub assets: RefCell<Assets>,
    pub shaders: RefCell<Shaders>,
    pub storage: RefCell<Storage>,
    /// Requested presentation (virtual resolution). Each frame snapshots it.
    pub display: Cell<Present>,
    pub config: RefCell<Config>,
    pub vfs: Vfs,
    pub time: Cell<TimeInfo>,
    pub window: Cell<WindowInfo>,
    pub quit: Cell<bool>,
}

impl Shared {
    pub fn new(vfs: Vfs, storage: Storage) -> Self {
        Self {
            id: NEXT_ID.fetch_add(1, Ordering::Relaxed),
            draw: RefCell::new(DrawList::new()),
            input: RefCell::new(InputState::default()),
            assets: RefCell::new(Assets::new()),
            shaders: RefCell::new(Shaders::default()),
            storage: RefCell::new(storage),
            display: Cell::new(Present::default()),
            config: RefCell::new(Config::default()),
            vfs,
            time: Cell::new(TimeInfo::default()),
            window: Cell::new(WindowInfo { width: 960.0, height: 540.0, scale: 1.0, phys_width: 960.0, phys_height: 540.0 }),
            quit: Cell::new(false),
        }
    }
}
