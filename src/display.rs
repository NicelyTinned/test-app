//! Virtual resolution: the game draws into an internal target of any size and
//! the engine scales it to the window when presenting.
//!
//! Everything here is pure maths (no GPU) so it is unit-tested and shared by
//! the renderer (where to draw the target) and the engine (mapping pointer
//! positions from the window back into game coordinates).

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ScaleMode {
    /// Keep aspect ratio; letterbox (bars) where the aspect differs.
    Fit,
    /// Like `Fit` but only whole-number scales (pixel-perfect). Falls back to
    /// `Fit` when the window is smaller than the virtual size.
    Integer,
    /// Fill the window, ignoring aspect ratio.
    Stretch,
    /// Keep aspect ratio and cover the window, cropping the overflow.
    Fill,
}

impl ScaleMode {
    pub fn parse(s: &str) -> Option<Self> {
        Some(match s {
            "fit" => Self::Fit,
            "integer" => Self::Integer,
            "stretch" => Self::Stretch,
            "fill" => Self::Fill,
            _ => return None,
        })
    }
}

/// How the finished frame is presented. Snapshotted into each frame's draw
/// list so a mid-frame change never mismatches the target it renders to.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Present {
    /// `None`: draw straight to the window at its native size.
    pub virtual_size: Option<(u32, u32)>,
    pub mode: ScaleMode,
    /// Nearest-neighbour when scaling the virtual target to the window.
    pub nearest: bool,
    /// Letterbox colour, `0xRRGGBBAA`.
    pub bars: u32,
}

impl Default for Present {
    fn default() -> Self {
        Self { virtual_size: None, mode: ScaleMode::Fit, nearest: false, bars: 0x000000ff }
    }
}

/// Where the virtual target lands in the window (window pixels), and which
/// part of it is visible (`uv`, only differs from the full 0..1 for `Fill`).
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct PresentRect {
    /// x, y, w, h in window pixels.
    pub dst: [f32; 4],
    /// u0, v0, u1, v1 of the virtual target that is shown.
    pub uv: [f32; 4],
}

pub fn present_rect(p: &Present, win_w: f32, win_h: f32) -> Option<PresentRect> {
    let (vw, vh) = p.virtual_size?;
    let (vw, vh) = (vw as f32, vh as f32);
    let (win_w, win_h) = (win_w.max(1.0), win_h.max(1.0));
    let fit = (win_w / vw).min(win_h / vh);
    let centered = |w: f32, h: f32| [(win_w - w) * 0.5, (win_h - h) * 0.5, w, h];
    Some(match p.mode {
        ScaleMode::Stretch => PresentRect { dst: [0.0, 0.0, win_w, win_h], uv: [0.0, 0.0, 1.0, 1.0] },
        ScaleMode::Fit => PresentRect { dst: centered(vw * fit, vh * fit), uv: [0.0, 0.0, 1.0, 1.0] },
        ScaleMode::Integer => {
            let s = if fit >= 1.0 { fit.floor() } else { fit };
            PresentRect { dst: centered(vw * s, vh * s), uv: [0.0, 0.0, 1.0, 1.0] }
        }
        ScaleMode::Fill => {
            let s = (win_w / vw).max(win_h / vh);
            // Visible fraction of the virtual target along each axis.
            let (fx, fy) = (win_w / (vw * s), win_h / (vh * s));
            PresentRect {
                dst: [0.0, 0.0, win_w, win_h],
                uv: [(1.0 - fx) * 0.5, (1.0 - fy) * 0.5, (1.0 + fx) * 0.5, (1.0 + fy) * 0.5],
            }
        }
    })
}

/// Maps a window position (pixels) to virtual-target coordinates. Positions in
/// the letterbox bars map outside `0..virtual_size`.
pub fn window_to_virtual(p: &Present, win_w: f32, win_h: f32, x: f32, y: f32) -> (f32, f32) {
    let Some(r) = present_rect(p, win_w, win_h) else { return (x, y) };
    let (vw, vh) = p.virtual_size.map(|(w, h)| (w as f32, h as f32)).unwrap();
    let u = r.uv[0] + (x - r.dst[0]) / r.dst[2] * (r.uv[2] - r.uv[0]);
    let v = r.uv[1] + (y - r.dst[1]) / r.dst[3] * (r.uv[3] - r.uv[1]);
    (u * vw, v * vh)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn p(mode: ScaleMode) -> Present {
        Present { virtual_size: Some((320, 180)), mode, nearest: true, bars: 0 }
    }

    fn close(a: [f32; 4], b: [f32; 4]) -> bool {
        a.iter().zip(b).all(|(x, y)| (x - y).abs() < 1e-3)
    }

    #[test]
    fn no_virtual_size_means_no_rect() {
        assert!(present_rect(&Present::default(), 100.0, 100.0).is_none());
        assert_eq!(window_to_virtual(&Present::default(), 100.0, 100.0, 7.0, 9.0), (7.0, 9.0));
    }

    #[test]
    fn fit_letterboxes() {
        // 16:9 content in a square window: full width, bars top and bottom.
        let r = present_rect(&p(ScaleMode::Fit), 800.0, 800.0).unwrap();
        assert!(close(r.dst, [0.0, 175.0, 800.0, 450.0]), "{:?}", r.dst);
        // Tall window narrower than content: pillarbox the other way.
        let r = present_rect(&p(ScaleMode::Fit), 160.0, 360.0).unwrap();
        assert!(close(r.dst, [0.0, 135.0, 160.0, 90.0]), "{:?}", r.dst);
    }

    #[test]
    fn fit_downscales_small_windows() {
        let r = present_rect(&p(ScaleMode::Fit), 160.0, 90.0).unwrap();
        assert!(close(r.dst, [0.0, 0.0, 160.0, 90.0]), "{:?}", r.dst);
    }

    #[test]
    fn integer_uses_whole_scales() {
        let r = present_rect(&p(ScaleMode::Integer), 1000.0, 700.0).unwrap();
        // fit = 3.125 -> 3x = 960x540, centred
        assert!(close(r.dst, [20.0, 80.0, 960.0, 540.0]), "{:?}", r.dst);
        // Smaller than the virtual size: cannot do <1x integer, falls back to fit.
        let r = present_rect(&p(ScaleMode::Integer), 160.0, 90.0).unwrap();
        assert!(close(r.dst, [0.0, 0.0, 160.0, 90.0]), "{:?}", r.dst);
    }

    #[test]
    fn stretch_ignores_aspect() {
        let r = present_rect(&p(ScaleMode::Stretch), 500.0, 100.0).unwrap();
        assert!(close(r.dst, [0.0, 0.0, 500.0, 100.0]));
        assert!(close(r.uv, [0.0, 0.0, 1.0, 1.0]));
    }

    #[test]
    fn fill_crops_instead_of_bars() {
        // Square window: scale so height fits, crop the sides.
        let r = present_rect(&p(ScaleMode::Fill), 900.0, 900.0).unwrap();
        assert!(close(r.dst, [0.0, 0.0, 900.0, 900.0]));
        // visible width fraction = 180/320 = 0.5625
        assert!(close(r.uv, [0.21875, 0.0, 0.78125, 1.0]), "{:?}", r.uv);
    }

    #[test]
    fn pointer_mapping_round_trips() {
        for mode in [ScaleMode::Fit, ScaleMode::Integer, ScaleMode::Stretch, ScaleMode::Fill] {
            let pr = p(mode);
            let (ww, wh) = (1000.0, 700.0);
            let r = present_rect(&pr, ww, wh).unwrap();
            // The window point at the centre of the shown region is the centre of the target
            // (for Fill, the visible region is centred too).
            let cx = r.dst[0] + r.dst[2] * 0.5;
            let cy = r.dst[1] + r.dst[3] * 0.5;
            let (vx, vy) = window_to_virtual(&pr, ww, wh, cx, cy);
            assert!((vx - 160.0).abs() < 1e-2 && (vy - 90.0).abs() < 1e-2, "{mode:?}: {vx},{vy}");
        }
        // Top-left of an integer-scaled rect is virtual (0,0); bottom-right is (320,180).
        let pr = p(ScaleMode::Integer);
        let r = present_rect(&pr, 1000.0, 700.0).unwrap();
        let (x0, y0) = window_to_virtual(&pr, 1000.0, 700.0, r.dst[0], r.dst[1]);
        let (x1, y1) = window_to_virtual(&pr, 1000.0, 700.0, r.dst[0] + r.dst[2], r.dst[1] + r.dst[3]);
        assert!(x0.abs() < 1e-3 && y0.abs() < 1e-3);
        assert!((x1 - 320.0).abs() < 1e-3 && (y1 - 180.0).abs() < 1e-3);
        // A point in the left bar maps to a negative virtual x.
        assert!(window_to_virtual(&pr, 1000.0, 700.0, 5.0, 300.0).0 < 0.0);
    }
}
