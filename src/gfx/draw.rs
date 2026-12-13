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

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Batch {
    pub tex: u32,
    pub start: u32,
    pub count: u32,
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
    /// Clear colour, `0xRRGGBBAA`.
    pub clear: u32,
    pub culled: u32,
    pub dropped: u32,
    view: [f32; 2],
    cam: Option<Camera>,
    font: Font,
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
            clear: 0x14161cff,
            culled: 0,
            dropped: 0,
            view: [1.0, 1.0],
            cam: None,
            font: Font::new(),
        }
    }

    /// Starts a new frame. Keeps allocations, so steady state is alloc-free.
    pub fn begin_frame(&mut self, view_w: f32, view_h: f32) {
        self.instances.clear();
        self.batches.clear();
        self.view = [view_w.max(1.0), view_h.max(1.0)];
        self.cam = None;
        self.culled = 0;
        self.dropped = 0;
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
        match self.batches.last_mut() {
            Some(b) if b.tex == tex => b.count += 1,
            _ => self.batches.push(Batch { tex, start: idx, count: 1 }),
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
                Batch { tex: 0, start: 0, count: 2 },
                Batch { tex: 7, start: 2, count: 1 },
                Batch { tex: 0, start: 3, count: 1 }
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
}
