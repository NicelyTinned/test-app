//! Texture bookkeeping. Decoding happens immediately (so scripts get sizes
//! back synchronously); GPU upload is deferred until the renderer drains
//! [`Assets::take_pending`]. This keeps scripts GPU-agnostic and headless-safe.

use crate::{gfx::draw::{TEX_FONT, TEX_WHITE}, gfx::font, vfs::Vfs};
use std::{collections::HashMap, io::Cursor};

pub struct TextureData {
    pub width: u32,
    pub height: u32,
    /// Nearest-neighbour sampling (pixel art) instead of bilinear.
    pub nearest: bool,
    /// RGBA8, straight alpha.
    pub pixels: Vec<u8>,
}

pub struct Assets {
    sizes: Vec<(u32, u32)>,
    by_path: HashMap<(String, bool), u32>,
    pending: Vec<(u32, TextureData)>,
}

impl Default for Assets {
    fn default() -> Self {
        Self::new()
    }
}

impl Assets {
    pub fn new() -> Self {
        let mut a = Self { sizes: Vec::new(), by_path: HashMap::new(), pending: Vec::new() };
        let white = a.register(TextureData { width: 1, height: 1, nearest: true, pixels: vec![255; 4] });
        let font = a.register(font::atlas());
        debug_assert_eq!((white, font), (TEX_WHITE, TEX_FONT));
        a
    }

    fn register(&mut self, data: TextureData) -> u32 {
        let id = self.sizes.len() as u32;
        self.sizes.push((data.width, data.height));
        self.pending.push((id, data));
        id
    }

    pub fn size(&self, id: u32) -> Option<(u32, u32)> {
        self.sizes.get(id as usize).copied()
    }

    /// Loads (or returns the cached) PNG at `path`.
    pub fn load_image(&mut self, vfs: &Vfs, path: &str, nearest: bool) -> Result<(u32, u32, u32), String> {
        let key = (path.to_string(), nearest);
        if let Some(&id) = self.by_path.get(&key) {
            let (w, h) = self.sizes[id as usize];
            return Ok((id, w, h));
        }
        let bytes = vfs.read(path).ok_or_else(|| format!("image not found: {path}"))?;
        let mut data = decode_png(&bytes).map_err(|e| format!("{path}: {e}"))?;
        data.nearest = nearest;
        let (w, h) = (data.width, data.height);
        let id = self.register(data);
        self.by_path.insert(key, id);
        Ok((id, w, h))
    }

    /// Textures decoded since the last call, ready for GPU upload.
    pub fn take_pending(&mut self) -> Vec<(u32, TextureData)> {
        std::mem::take(&mut self.pending)
    }
}

pub fn decode_png(bytes: &[u8]) -> Result<TextureData, String> {
    let mut decoder = png::Decoder::new(Cursor::new(bytes));
    decoder.set_transformations(png::Transformations::EXPAND | png::Transformations::STRIP_16);
    let mut reader = decoder.read_info().map_err(|e| e.to_string())?;
    let size = reader.output_buffer_size().ok_or("image too large")?;
    let mut buf = vec![0u8; size];
    let info = reader.next_frame(&mut buf).map_err(|e| e.to_string())?;
    let buf = &buf[..info.buffer_size()];
    let pixels = match info.color_type {
        png::ColorType::Rgba => buf.to_vec(),
        png::ColorType::Rgb => buf.chunks_exact(3).flat_map(|p| [p[0], p[1], p[2], 255]).collect(),
        png::ColorType::Grayscale => buf.iter().flat_map(|&g| [g, g, g, 255]).collect(),
        png::ColorType::GrayscaleAlpha => buf.chunks_exact(2).flat_map(|p| [p[0], p[0], p[0], p[1]]).collect(),
        png::ColorType::Indexed => return Err("unexpected indexed output".into()),
    };
    Ok(TextureData { width: info.width, height: info.height, nearest: false, pixels })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn encode(w: u32, h: u32, ct: png::ColorType, data: &[u8]) -> Vec<u8> {
        let mut out = Vec::new();
        let mut enc = png::Encoder::new(&mut out, w, h);
        enc.set_color(ct);
        enc.set_depth(png::BitDepth::Eight);
        enc.write_header().unwrap().write_image_data(data).unwrap();
        out
    }

    #[test]
    fn decodes_color_types_to_rgba() {
        let rgb = decode_png(&encode(1, 1, png::ColorType::Rgb, &[1, 2, 3])).unwrap();
        assert_eq!(rgb.pixels, vec![1, 2, 3, 255]);
        let ga = decode_png(&encode(1, 1, png::ColorType::GrayscaleAlpha, &[9, 128])).unwrap();
        assert_eq!(ga.pixels, vec![9, 9, 9, 128]);
        let g = decode_png(&encode(2, 1, png::ColorType::Grayscale, &[0, 255])).unwrap();
        assert_eq!(g.pixels, vec![0, 0, 0, 255, 255, 255, 255, 255]);
    }

    #[test]
    fn caches_by_path_and_filter() {
        let png = encode(2, 2, png::ColorType::Rgba, &[255; 16]);
        let vfs = Vfs::memory([("a.png", png)]);
        let mut a = Assets::new();
        let (id1, w, h) = a.load_image(&vfs, "a.png", true).unwrap();
        let (id2, ..) = a.load_image(&vfs, "a.png", true).unwrap();
        let (id3, ..) = a.load_image(&vfs, "a.png", false).unwrap();
        assert_eq!((w, h), (2, 2));
        assert_eq!(id1, id2);
        assert_ne!(id1, id3);
        assert!(a.load_image(&vfs, "missing.png", true).is_err());
        // white + font + 2 loaded
        assert_eq!(a.take_pending().len(), 4);
        assert!(a.take_pending().is_empty());
    }
}
