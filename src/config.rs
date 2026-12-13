/// Startup configuration. Scripts set it with `engine.config { ... }` at the
/// top level of `main.luau` (it runs before the window exists).
#[derive(Clone, Debug)]
pub struct Config {
    pub title: String,
    /// Desktop window size in logical points. Ignored on Android.
    pub width: u32,
    pub height: u32,
    pub vsync: bool,
    /// Fixed timestep for `fixed_update`, in seconds.
    pub fixed_dt: f32,
}

impl Default for Config {
    fn default() -> Self {
        Self { title: "tiny-engine".into(), width: 960, height: 540, vsync: true, fixed_dt: 1.0 / 60.0 }
    }
}
