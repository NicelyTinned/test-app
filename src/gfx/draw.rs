//! CPU-side draw recording.
//!
//! Scripts call into this while a frame is being built. Everything is a
//! single 48-byte [`Instance`] (one quad); consecutive instances that share a
//! texture are merged into one [`Batch`], which becomes one GPU draw call.
//! Camera transform and off-screen culling happen here, in native code, so the
//! GPU only ever sees what is visible and the shader stays trivial.
//!
//! Colours are `0xRRGGBBAA` everywhere in the public API.

use super::font::Font;
use crate::display::Present;

pub const TEX_WHITE: u32 = 0;
pub const TEX_FONT: u32 = 1;

pub const KIND_QUAD: u32 = 0;
pub const KIND_ELLIPSE: u32 = 1;
pub const KIND_ROUND_RECT: u32 = 2;

/// Hard cap per frame (48 MiB of instance data); extra draws are dropped.
pub const MAX_INSTANCES: usize = 1 << 20;

pub const FULL_UV: [f32; 4] = [0.0, 0.0, 1.0, 1.0];

#[repr(C)]
#[derive(Clone, Copy, Debug, PartialEq, bytemuck::Pod, bytemuck::Zeroable)]
pub struct Instance {
    /// Top-left of the (unrotated) quad, in logical screen points.
    pub pos: [f32; 2],
    pub size: [f32; 2],
    /// u0, v0, u1, v1
    pub uv: [f32; 4],
    /// RGBA bytes in memory order (what the GPU reads as Unorm8x4).
    pub color: u32,
    /// Radians, clockwise, about the quad centre.
    pub rot: f32,
    pub kind: u32,
    /// Kind specific: ring hole ratio (ellipse) or corner radius (round rect).
    pub param: f32,
}

/// Pass target meaning "the main surface" (the window, or the virtual target).
pub const TARGET_MAIN: u32 = u32::MAX;

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
#[repr(u8)]
pub enum Blend {
    /// Straight alpha (default).
    Alpha,
    /// Additive light: `dst + src * alpha`.
    Add,
    /// Darken/tint: `dst * src` (alpha blends towards no change).
    Multiply,
    /// Overwrite the target, alpha included.
    Replace,
}

impl Blend {
    pub fn parse(s: &str) -> Option<Self> {
        Some(match s {
            "alpha" => Self::Alpha,
            "add" => Self::Add,
            "multiply" => Self::Multiply,
            "replace" => Self::Replace,
            _ => return None,
        })
    }
}

/// GPU state shared by a run of draws. Interned per frame, so a [`Batch`]
/// only stores a small id and the per-sprite hot path stays two compares.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct State {
    pub blend: Blend,
    /// 0 = built-in shader, otherwise a custom shader id.
    pub shader: u32,
    /// Index into [`DrawList::uniforms`] (entry 0 is all zeros).
    pub uniform: u32,
    /// Scissor rectangle `x, y, w, h` in view units (not affected by the camera).
    pub clip: Option<[f32; 4]>,
}

const DEFAULT_STATE: State = State { blend: Blend::Alpha, shader: 0, uniform: 0, clip: None };

pub const MAX_STATES: usize = 1024;
pub const MAX_UNIFORMS: usize = 4096;
pub const MAX_PASSES: usize = 64;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Batch {
    pub tex: u32,
    pub state: u32,
    pub start: u32,
    pub count: u32,
}

/// A render pass: draws into `target` (a canvas texture id, or
/// [`TARGET_MAIN`]). Its batches are `batches[batch_start..next.batch_start]`.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Pass {
    pub target: u32,
    /// View size in points (canvas pixels for canvases).
    pub size: [f32; 2],
    /// `None` keeps the target's contents. The first (main) pass is always
    /// cleared with [`DrawList::clear`].
    pub clear: Option<u32>,
    pub batch_start: u32,
}

#[derive(Clone, Copy, Debug)]
struct Camera {
    x: f32,
    y: f32,
    zoom: f32,
}

pub struct DrawList {
    pub instances: Vec<Instance>,
    pub batches: Vec<Batch>,
    pub passes: Vec<Pass>,
    pub states: Vec<State>,
    /// Custom-shader parameters: 4 x vec4 per entry. Entry 0 is zeros.
    pub uniforms: Vec<[f32; 16]>,
    pub present: Present,
    /// Seconds since start, exposed to shaders as `g.time`.
    pub time: f32,
    /// Clear colour, `0xRRGGBBAA`.
    pub clear: u32,
    pub culled: u32,
    pub dropped: u32,
    view: [f32; 2],
    main_view: [f32; 2],
    cam: Option<Camera>,
    font: Font,
    state_id: u32,
    /// `instances.len()` when the current state was created; lets setters edit
    /// a state in place while nothing has been drawn with it yet.
    state_birth: usize,
    pass_first_batch: usize,
    cur_target: u32,
}

impl Default for DrawList {
    fn default() -> Self {
        Self::new()
    }
}

impl DrawList {
    pub fn new() -> Self {
        Self {
            instances: Vec::with_capacity(4096),
            batches: Vec::with_capacity(16),
            passes: Vec::with_capacity(4),
            states: vec![DEFAULT_STATE],
            uniforms: vec![[0.0; 16]],
            present: Present::default(),
            time: 0.0,
            clear: 0x14161cff,
            culled: 0,
            dropped: 0,
            view: [1.0, 1.0],
            main_view: [1.0, 1.0],
            cam: None,
            font: Font::new(),
            state_id: 0,
            state_birth: usize::MAX,
            pass_first_batch: 0,
            cur_target: TARGET_MAIN,
        }
    }

    /// Starts a new frame. Keeps allocations, so steady state is alloc-free.
    pub fn begin_frame(&mut self, view_w: f32, view_h: f32) {
        self.instances.clear();
        self.batches.clear();
        self.passes.clear();
        self.states.clear();
        self.states.push(DEFAULT_STATE);
        self.uniforms.clear();
        self.uniforms.push([0.0; 16]);
        self.state_id = 0;
        self.state_birth = usize::MAX;
        self.pass_first_batch = 0;
        self.cur_target = TARGET_MAIN;
        self.view = [view_w.max(1.0), view_h.max(1.0)];
        self.main_view = self.view;
        self.passes.push(Pass { target: TARGET_MAIN, size: self.view, clear: Some(self.clear), batch_start: 0 });
        self.cam = None;
        self.culled = 0;
        self.dropped = 0;
    }

    pub fn set_present(&mut self, present: Present) {
        self.present = present;
    }

    /// The texture id currently drawn into, or [`TARGET_MAIN`].
    pub fn current_target(&self) -> u32 {
        self.cur_target
    }

    /// Starts a new pass drawing into canvas `target` (`size` in pixels), or
    /// back into the main surface with `None`. Camera, clip, blend and shader
    /// are reset. `clear` keeps the previous contents when `None`.
    pub fn set_target(&mut self, target: Option<(u32, u32, u32)>, clear: Option<u32>) -> Result<(), &'static str> {
        if self.passes.len() >= MAX_PASSES {
            return Err("too many render target switches in one frame");
        }
        let (id, size) = match target {
            Some((id, w, h)) => (id, [w as f32, h as f32]),
            None => (TARGET_MAIN, self.main_view),
        };
        self.cur_target = id;
        self.view = size;
        self.cam = None;
        self.state_id = 0; // default state, already referenced: never edit in place
        self.state_birth = usize::MAX;
        self.pass_first_batch = self.batches.len();
        self.passes.push(Pass { target: id, size, clear, batch_start: self.batches.len() as u32 });
        Ok(())
    }

    fn intern(&mut self, s: State) -> Result<(), &'static str> {
        if self.states[self.state_id as usize] == s {
            return Ok(());
        }
        // Nothing drawn since this state became current: edit it in place.
        if self.state_birth == self.instances.len() && self.state_id as usize == self.states.len() - 1 {
            self.states[self.state_id as usize] = s;
            return Ok(());
        }
        if let Some(i) = self.states.iter().position(|x| *x == s) {
            self.state_id = i as u32;
            self.state_birth = usize::MAX;
            return Ok(());
        }
        if self.states.len() >= MAX_STATES {
            return Err("too many GPU state changes in one frame");
        }
        self.states.push(s);
        self.state_id = self.states.len() as u32 - 1;
        self.state_birth = self.instances.len();
        Ok(())
    }

    pub fn state(&self) -> State {
        self.states[self.state_id as usize]
    }

    pub fn set_blend(&mut self, blend: Blend) -> Result<(), &'static str> {
        self.intern(State { blend, ..self.state() })
    }

    pub fn set_shader(&mut self, shader: u32) -> Result<(), &'static str> {
        self.intern(State { shader, ..self.state() })
    }

    /// Scissor rectangle in view units; `None` removes it.
    pub fn set_clip(&mut self, clip: Option<[f32; 4]>) -> Result<(), &'static str> {
        self.intern(State { clip, ..self.state() })
    }

    /// Sets one vec4 of the custom-shader parameters (`slot` 0..4).
    pub fn set_uniform(&mut self, slot: usize, v: [f32; 4]) -> Result<(), &'static str> {
        let cur = self.state();
        let mut values = self.uniforms[cur.uniform as usize];
        values[slot * 4..slot * 4 + 4].copy_from_slice(&v);
        if values == self.uniforms[cur.uniform as usize] {
            return Ok(());
        }
        // Edit this state's own (unused so far) entry in place when possible.
        let own = self.state_birth == self.instances.len()
            && self.state_id as usize == self.states.len() - 1
            && cur.uniform != 0
            && cur.uniform as usize == self.uniforms.len() - 1;
        if own {
            self.uniforms[cur.uniform as usize] = values;
            return Ok(());
        }
        if self.uniforms.len() >= MAX_UNIFORMS {
            return Err("too many shader parameter changes in one frame");
        }
        self.uniforms.push(values);
        self.intern(State { uniform: self.uniforms.len() as u32 - 1, ..cur })
    }

    /// Updates the logical view size without starting a frame (so draws made
    /// from `load()` are culled against the real window, not a 1x1 default).
    pub fn set_view(&mut self, w: f32, h: f32) {
        self.view = [w.max(1.0), h.max(1.0)];
    }

    pub fn view(&self) -> (f32, f32) {
        (self.view[0], self.view[1])
    }

    /// World point `(x, y)` appears at the screen centre, scaled by `zoom`.
    pub fn set_camera(&mut self, x: f32, y: f32, zoom: f32) {
        let zoom = if zoom.is_finite() && zoom > 0.0 { zoom } else { 1.0 };
        self.cam = Some(Camera { x, y, zoom });
    }

    pub fn reset_camera(&mut self) {
        self.cam = None;
    }

    /// Converts a screen point to world space under the current camera.
    pub fn screen_to_world(&self, sx: f32, sy: f32) -> (f32, f32) {
        match self.cam {
            None => (sx, sy),
            Some(c) => ((sx - self.view[0] * 0.5) / c.zoom + c.x, (sy - self.view[1] * 0.5) / c.zoom + c.y),
        }
    }

    /// The one primitive everything else is built from.
    #[inline]
    #[allow(clippy::too_many_arguments)]
    pub fn quad(&mut self, tex: u32, x: f32, y: f32, w: f32, h: f32, rot: f32, color: u32, uv: [f32; 4], kind: u32, param: f32) {
        if color & 0xff == 0 {
            return; // fully transparent
        }
        if !(x.is_finite() && y.is_finite() && w.is_finite() && h.is_finite() && rot.is_finite()) {
            return;
        }
        let (mut x, mut y, mut w, mut h, mut param) = (x, y, w, h, param);
        if let Some(c) = self.cam {
            x = (x - c.x) * c.zoom + self.view[0] * 0.5;
            y = (y - c.y) * c.zoom + self.view[1] * 0.5;
            w *= c.zoom;
            h *= c.zoom;
            if kind == KIND_ROUND_RECT {
                param *= c.zoom;
            }
        }
        // Cull. Rotated quads use their bounding circle (conservative).
        let (x0, x1) = if w < 0.0 { (x + w, x) } else { (x, x + w) };
        let (y0, y1) = if h < 0.0 { (y + h, y) } else { (y, y + h) };
        let off = if rot == 0.0 {
            x1 < 0.0 || y1 < 0.0 || x0 > self.view[0] || y0 > self.view[1]
        } else {
            let cx = (x0 + x1) * 0.5;
            let cy = (y0 + y1) * 0.5;
            let r = 0.5 * ((x1 - x0) * (x1 - x0) + (y1 - y0) * (y1 - y0)).sqrt();
            cx + r < 0.0 || cy + r < 0.0 || cx - r > self.view[0] || cy - r > self.view[1]
        };
        if off {
            self.culled += 1;
            return;
        }
        if self.instances.len() >= MAX_INSTANCES {
            self.dropped += 1;
            return;
        }
        let idx = self.instances.len() as u32;
        self.instances.push(Instance {
            pos: [x, y],
            size: [w, h],
            uv,
            // 0xRRGGBBAA -> bytes [R, G, B, A] in memory (little-endian u32)
            color: color.swap_bytes(),
            rot,
            kind,
            param,
        });
        let (state, in_pass) = (self.state_id, self.batches.len() > self.pass_first_batch);
        match self.batches.last_mut() {
            Some(b) if in_pass && b.tex == tex && b.state == state => b.count += 1,
            _ => self.batches.push(Batch { tex, state, start: idx, count: 1 }),
        }
    }

    pub fn rect(&mut self, x: f32, y: f32, w: f32, h: f32, color: u32, rot: f32) {
        self.quad(TEX_WHITE, x, y, w, h, rot, color, FULL_UV, KIND_QUAD, 0.0);
    }

    pub fn round_rect(&mut self, x: f32, y: f32, w: f32, h: f32, radius: f32, color: u32) {
        self.quad(TEX_WHITE, x, y, w, h, 0.0, color, FULL_UV, KIND_ROUND_RECT, radius.max(0.0));
    }

    pub fn circle(&mut self, cx: f32, cy: f32, r: f32, color: u32) {
        self.quad(TEX_WHITE, cx - r, cy - r, r * 2.0, r * 2.0, 0.0, color, FULL_UV, KIND_ELLIPSE, 0.0);
    }

    pub fn ring(&mut self, cx: f32, cy: f32, r: f32, thickness: f32, color: u32) {
        let hole = if r > 0.0 { ((r - thickness) / r).clamp(0.0, 0.999) } else { 0.0 };
        self.quad(TEX_WHITE, cx - r, cy - r, r * 2.0, r * 2.0, 0.0, color, FULL_UV, KIND_ELLIPSE, hole);
    }

    pub fn line(&mut self, x1: f32, y1: f32, x2: f32, y2: f32, thickness: f32, color: u32) {
        let (dx, dy) = (x2 - x1, y2 - y1);
        let len = (dx * dx + dy * dy).sqrt();
        let (mx, my) = ((x1 + x2) * 0.5, (y1 + y2) * 0.5);
        self.quad(TEX_WHITE, mx - len * 0.5, my - thickness * 0.5, len, thickness, dy.atan2(dx), color, FULL_UV, KIND_QUAD, 0.0);
    }

    #[allow(clippy::too_many_arguments)]
    pub fn sprite(&mut self, tex: u32, x: f32, y: f32, w: f32, h: f32, color: u32, rot: f32, uv: [f32; 4]) {
        self.quad(tex, x, y, w, h, rot, color, uv, KIND_QUAD, 0.0);
    }

    /// Monospace bitmap text. `size` is the glyph cell size in points.
    pub fn text(&mut self, s: &str, x: f32, y: f32, size: f32, color: u32) {
        let (mut cx, mut cy) = (x, y);
        for ch in s.chars() {
            match ch {
                '\n' => {
                    cx = x;
                    cy += size * LINE_HEIGHT;
                    continue;
                }
                '\t' => {
                    cx += size * 4.0;
                    continue;
                }
                _ => {}
            }
            let code = if (ch as u32) < 128 { ch as usize } else { b'?' as usize };
            if !self.font.blank[code] {
                let uv = self.font.uv[code];
                self.quad(TEX_FONT, cx, cy, size, size, 0.0, color, uv, KIND_QUAD, 0.0);
            }
            cx += size;
        }
    }
}

const LINE_HEIGHT: f32 = 1.25;

/// Size of `s` rendered with [`DrawList::text`].
pub fn measure_text(s: &str, size: f32) -> (f32, f32) {
    let mut lines = 0usize;
    let mut widest = 0usize;
    for line in s.split('\n') {
        lines += 1;
        let cells: usize = line.chars().map(|c| if c == '\t' { 4 } else { 1 }).sum();
        widest = widest.max(cells);
    }
    let lines = lines.max(1);
    (widest as f32 * size, (lines - 1) as f32 * size * LINE_HEIGHT + size)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn dl() -> DrawList {
        let mut d = DrawList::new();
        d.begin_frame(200.0, 100.0);
        d
    }

    #[test]
    fn instance_is_48_bytes() {
        assert_eq!(std::mem::size_of::<Instance>(), 48);
    }

    #[test]
    fn batches_merge_by_texture() {
        let mut d = dl();
        d.rect(0.0, 0.0, 10.0, 10.0, 0xffffffff, 0.0);
        d.rect(20.0, 0.0, 10.0, 10.0, 0xffffffff, 0.0);
        d.sprite(7, 0.0, 0.0, 5.0, 5.0, 0xffffffff, 0.0, FULL_UV);
        d.rect(0.0, 0.0, 1.0, 1.0, 0xffffffff, 0.0);
        assert_eq!(d.instances.len(), 4);
        assert_eq!(
            d.batches,
            vec![
                Batch { tex: 0, state: 0, start: 0, count: 2 },
                Batch { tex: 7, state: 0, start: 2, count: 1 },
                Batch { tex: 0, state: 0, start: 3, count: 1 }
            ]
        );
    }

    #[test]
    fn culls_offscreen_and_transparent() {
        let mut d = dl();
        d.rect(300.0, 0.0, 10.0, 10.0, 0xffffffff, 0.0); // right of view
        d.rect(-50.0, 0.0, 10.0, 10.0, 0xffffffff, 0.0); // left of view
        d.rect(0.0, 0.0, 10.0, 10.0, 0xffffff00, 0.0); // alpha 0
        d.rect(-5.0, -5.0, 10.0, 10.0, 0xffffffff, 0.0); // partially visible
        assert_eq!(d.instances.len(), 1);
        assert_eq!(d.culled, 2);
    }

    #[test]
    fn rotated_quads_are_not_culled_by_aabb() {
        let mut d = dl();
        // A long thin quad centred in view, rotated: must stay visible.
        d.rect(-400.0, 49.0, 1000.0, 2.0, 0xffffffff, 0.7);
        assert_eq!(d.instances.len(), 1);
    }

    #[test]
    fn colour_byte_order() {
        let mut d = dl();
        d.rect(0.0, 0.0, 10.0, 10.0, 0x11223344, 0.0);
        assert_eq!(d.instances[0].color.to_le_bytes(), [0x11, 0x22, 0x33, 0x44]);
    }

    #[test]
    fn camera_transform() {
        let mut d = dl();
        d.set_camera(1000.0, 1000.0, 2.0);
        // World point at the camera centre lands at screen centre (100, 50).
        d.rect(1000.0, 1000.0, 5.0, 5.0, 0xffffffff, 0.0);
        let i = d.instances[0];
        assert_eq!(i.pos, [100.0, 50.0]);
        assert_eq!(i.size, [10.0, 10.0]);
        assert_eq!(d.screen_to_world(100.0, 50.0), (1000.0, 1000.0));
        d.reset_camera();
        assert_eq!(d.screen_to_world(3.0, 4.0), (3.0, 4.0));
    }

    #[test]
    fn non_finite_is_dropped() {
        let mut d = dl();
        d.rect(f32::NAN, 0.0, 10.0, 10.0, 0xffffffff, 0.0);
        d.rect(0.0, 0.0, f32::INFINITY, 10.0, 0xffffffff, 0.0);
        assert!(d.instances.is_empty());
    }

    #[test]
    fn text_skips_blanks_and_measures() {
        let mut d = dl();
        d.text("a b", 0.0, 0.0, 8.0, 0xffffffff);
        assert_eq!(d.instances.len(), 2);
        assert_eq!(d.batches.len(), 1);
        assert_eq!(d.batches[0].tex, TEX_FONT);
        assert_eq!(measure_text("abc\nde", 8.0), (24.0, 18.0));
    }

    #[test]
    fn ring_hole_ratio() {
        let mut d = dl();
        d.ring(50.0, 50.0, 20.0, 5.0, 0xffffffff);
        assert!((d.instances[0].param - 0.75).abs() < 1e-6);
    }

    #[test]
    fn state_changes_split_batches_and_dedupe() {
        let mut d = dl();
        d.rect(0.0, 0.0, 5.0, 5.0, 0xffffffff, 0.0);
        d.set_blend(Blend::Add).unwrap();
        d.rect(0.0, 0.0, 5.0, 5.0, 0xffffffff, 0.0);
        d.rect(1.0, 0.0, 5.0, 5.0, 0xffffffff, 0.0); // same state: merges
        d.set_blend(Blend::Alpha).unwrap(); // back to the default state id
        d.rect(2.0, 0.0, 5.0, 5.0, 0xffffffff, 0.0);
        assert_eq!(d.batches.len(), 3);
        assert_eq!(d.batches[0].state, d.batches[2].state, "default state is reused");
        assert_ne!(d.batches[0].state, d.batches[1].state);
        assert_eq!(d.states.len(), 2);
    }

    #[test]
    fn state_set_before_drawing_is_edited_in_place() {
        let mut d = dl();
        // Many changes with no draw in between must not grow the state table.
        for i in 0..200 {
            d.set_clip(Some([0.0, 0.0, i as f32 + 1.0, 10.0])).unwrap();
            d.set_uniform(0, [i as f32, 0.0, 0.0, 0.0]).unwrap();
        }
        assert!(d.states.len() <= 2, "states = {}", d.states.len());
        assert!(d.uniforms.len() <= 2, "uniforms = {}", d.uniforms.len());
        d.set_shader(3).unwrap();
        d.rect(0.0, 0.0, 5.0, 5.0, 0xffffffff, 0.0);
        let st = d.states[d.batches[0].state as usize];
        assert_eq!(st.shader, 3);
        assert_eq!(st.clip, Some([0.0, 0.0, 200.0, 10.0]));
        assert_eq!(d.uniforms[st.uniform as usize][0], 199.0);
        // A later change must not rewrite the state the first batch already uses.
        d.set_uniform(0, [7.0, 0.0, 0.0, 0.0]).unwrap();
        d.rect(0.0, 0.0, 5.0, 5.0, 0xffffffff, 0.0);
        assert_eq!(d.batches.len(), 2);
        let first = d.states[d.batches[0].state as usize];
        assert_eq!(d.uniforms[first.uniform as usize][0], 199.0);
    }

    #[test]
    fn state_table_is_capped() {
        let mut d = dl();
        let mut hit = false;
        for i in 0..(MAX_STATES + 10) {
            d.rect(0.0, 0.0, 1.0, 1.0, 0xffffffff, 0.0);
            if d.set_clip(Some([i as f32, 0.0, 1.0, 1.0])).is_err() {
                hit = true;
                break;
            }
        }
        assert!(hit, "runaway state changes must be reported, not grow forever");
    }

    #[test]
    fn passes_split_batches_and_reset_state() {
        let mut d = dl();
        d.set_camera(500.0, 500.0, 2.0);
        d.rect(0.0, 0.0, 5.0, 5.0, 0xffffffff, 0.0); // camera: culled
        d.set_blend(Blend::Add).unwrap();
        d.rect(0.0, 0.0, 5.0, 5.0, 0xffffffff, 0.0); // still under the far-away camera: culled
        d.reset_camera();
        d.rect(0.0, 0.0, 5.0, 5.0, 0xffffffff, 0.0);
        d.set_target(Some((9, 64, 32)), Some(0x112233ff)).unwrap();
        assert_eq!(d.current_target(), 9);
        assert_eq!(d.view(), (64.0, 32.0));
        d.rect(0.0, 0.0, 5.0, 5.0, 0xffffffff, 0.0); // new pass: blend was reset to the default
        d.rect(100.0, 0.0, 5.0, 5.0, 0xffffffff, 0.0); // outside the 64x32 canvas: culled
        d.set_target(None, None).unwrap();
        assert_eq!(d.view(), (200.0, 100.0));
        d.rect(0.0, 0.0, 5.0, 5.0, 0xffffffff, 0.0);
        assert_eq!(d.passes.len(), 3);
        assert_eq!(d.passes[1].clear, Some(0x112233ff));
        assert_eq!(d.passes[2].clear, None);
        assert_eq!(d.passes[2].target, TARGET_MAIN);
        // Blend (Add) persisted across the camera reset; each later pass starts its
        // own batch even though tex (and, for pass 2, state) match the previous one.
        let b = &d.batches;
        assert_eq!(b.len(), 3, "{b:?}");
        assert_eq!(b[0].count, 1);
        assert_eq!(d.states[b[0].state as usize].blend, Blend::Add);
        assert_eq!(d.states[b[1].state as usize].blend, Blend::Alpha);
        assert_eq!(d.passes[1].batch_start, 1);
        assert_eq!(d.passes[2].batch_start, 2);
    }
}
