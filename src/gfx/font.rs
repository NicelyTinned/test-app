//! Built-in 8x8 bitmap font (public domain `font8x8`), baked into an atlas.
//!
//! Each glyph sits in a 10x10 cell with 1px of transparent padding so that
//! nearest-neighbour sampling at any scale never bleeds into neighbours.

use crate::assets::TextureData;
use font8x8::legacy::BASIC_LEGACY;

const CELL: usize = 10;
const COLS: usize = 16;
const ROWS: usize = 8;
pub const ATLAS_W: u32 = (COLS * CELL) as u32;
pub const ATLAS_H: u32 = (ROWS * CELL) as u32;

pub struct Font {
    pub uv: [[f32; 4]; 128],
    pub blank: [bool; 128],
}

impl Font {
    pub fn new() -> Self {
        let mut uv = [[0.0; 4]; 128];
        let mut blank = [false; 128];
        for c in 0..128usize {
            let (col, row) = (c % COLS, c / COLS);
            let x0 = (col * CELL + 1) as f32 / ATLAS_W as f32;
            let y0 = (row * CELL + 1) as f32 / ATLAS_H as f32;
            let x1 = (col * CELL + 9) as f32 / ATLAS_W as f32;
            let y1 = (row * CELL + 9) as f32 / ATLAS_H as f32;
            uv[c] = [x0, y0, x1, y1];
            blank[c] = BASIC_LEGACY[c].iter().all(|&r| r == 0);
        }
        Self { uv, blank }
    }
}

impl Default for Font {
    fn default() -> Self {
        Self::new()
    }
}

/// White glyphs on transparent, RGBA8. Tinted by the draw colour.
pub fn atlas() -> TextureData {
    let (w, h) = (ATLAS_W as usize, ATLAS_H as usize);
    let mut pixels = vec![0u8; w * h * 4];
    for c in 0..128usize {
        let (col, row) = (c % COLS, c / COLS);
        for (gy, bits) in BASIC_LEGACY[c].iter().enumerate() {
            for gx in 0..8usize {
                // font8x8: bit 0 is the left-most pixel of the row.
                if bits & (1 << gx) != 0 {
                    let px = col * CELL + 1 + gx;
                    let py = row * CELL + 1 + gy;
                    let i = (py * w + px) * 4;
                    pixels[i..i + 4].copy_from_slice(&[255, 255, 255, 255]);
                }
            }
        }
    }
    TextureData { width: ATLAS_W, height: ATLAS_H, nearest: true, pixels }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Renders 'A' as ASCII to prove bit order / UV layout are right.
    #[test]
    fn glyph_a_looks_like_an_a() {
        let t = atlas();
        let f = Font::new();
        let uv = f.uv[b'A' as usize];
        let (x0, y0) = ((uv[0] * ATLAS_W as f32).round() as usize, (uv[1] * ATLAS_H as f32).round() as usize);
        let mut rows = Vec::new();
        for y in 0..8 {
            let mut s = String::new();
            for x in 0..8 {
                let i = ((y0 + y) * ATLAS_W as usize + x0 + x) * 4 + 3;
                s.push(if t.pixels[i] > 0 { '#' } else { '.' });
            }
            rows.push(s);
        }
        // 'A' is left/right symmetric. A wrong bit order would mirror it,
        // but would still be symmetric, so also pin the exact glyph rows
        // of an asymmetric letter below.
        // (font8x8 glyphs use the left 6 of 8 columns.)
        for r in &rows {
            let used = &r[..6];
            let rev: String = used.chars().rev().collect();
            assert_eq!(used, rev, "A should be symmetric:\n{}", rows.join("\n"));
        }
        println!("{}", rows.join("\n"));
        // 'L' has its vertical stroke on the LEFT and the foot along the bottom.
        let ruv = f.uv[b'L' as usize];
        let (lx, ly) = ((ruv[0] * ATLAS_W as f32).round() as usize, (ruv[1] * ATLAS_H as f32).round() as usize);
        let lit = |x: usize, y: usize| t.pixels[((ly + y) * ATLAS_W as usize + lx + x) * 4 + 3] > 0;
        assert!(lit(1, 0) || lit(0, 0) || lit(2, 0), "L stroke must be at the left, top row");
        assert!(!lit(7, 0), "L must be empty at the top-right (bit order check)");
        assert!((0..8).any(|x| lit(x, 6)), "L foot on the bottom rows");
        assert!(f.blank[b' ' as usize]);
        assert!(!f.blank[b'A' as usize]);
    }
}
