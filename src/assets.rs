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

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum TexKind {
    /// Immutable, decoded from a file (or built in).
    Image,
    /// Render target that can also be drawn as a sprite.
    Canvas,
    /// Empty texture updated from the CPU with `update_texture`.
    Dynamic,
}

/// Ordered GPU work produced by scripts; the renderer applies it before
/// drawing the frame.
pub enum TexOp {
    Upload { id: u32, data: TextureData },
    Create { id: u32, width: u32, height: u32, nearest: bool, render_target: bool },
    Update { id: u32, x: u32, y: u32, width: u32, height: u32, bytes: Vec<u8> },
}

pub struct Assets {
    infos: Vec<(u32, u32, TexKind)>,
    by_path: HashMap<(String, bool), u32>,
    pending: Vec<TexOp>,
    /// Largest texture side the GPU supports (set by the platform layer).
    pub max_size: u32,
}

impl Default for Assets {
    fn default() -> Self {
        Self::new()
    }
}

impl Assets {
    pub fn new() -> Self {
        let mut a = Self { infos: Vec::new(), by_path: HashMap::new(), pending: Vec::new(), max_size: 4096 };
        let white = a.register(TextureData { width: 1, height: 1, nearest: true, pixels: vec![255; 4] });
        let font = a.register(font::atlas());
        debug_assert_eq!((white, font), (TEX_WHITE, TEX_FONT));
        a
    }

    fn register(&mut self, data: TextureData) -> u32 {
        let id = self.infos.len() as u32;
        self.infos.push((data.width, data.height, TexKind::Image));
        self.pending.push(TexOp::Upload { id, data });
        id
    }

    pub fn size(&self, id: u32) -> Option<(u32, u32)> {
        self.infos.get(id as usize).map(|&(w, h, _)| (w, h))
    }

    pub fn kind(&self, id: u32) -> Option<TexKind> {
        self.infos.get(id as usize).map(|&(_, _, k)| k)
    }

    fn check_size(&self, w: u32, h: u32) -> Result<(), String> {
        if w == 0 || h == 0 || w > self.max_size || h > self.max_size {
            return Err(format!("size {w}x{h} must be between 1 and {} on each side", self.max_size));
        }
        Ok(())
    }

    fn create(&mut self, w: u32, h: u32, nearest: bool, kind: TexKind) -> Result<u32, String> {
        self.check_size(w, h)?;
        let id = self.infos.len() as u32;
        self.infos.push((w, h, kind));
        self.pending.push(TexOp::Create { id, width: w, height: h, nearest, render_target: kind == TexKind::Canvas });
        Ok(id)
    }

    /// A render target that can also be sampled like any other texture.
    pub fn create_canvas(&mut self, w: u32, h: u32, nearest: bool) -> Result<u32, String> {
        self.create(w, h, nearest, TexKind::Canvas)
    }

    /// An empty texture whose pixels you upload with [`Assets::update_texture`].
    pub fn create_texture(&mut self, w: u32, h: u32, nearest: bool) -> Result<u32, String> {
        self.create(w, h, nearest, TexKind::Dynamic)
    }

    /// Queues an RGBA8 upload of the `w` x `h` rectangle at `(x, y)`.
    pub fn update_texture(&mut self, id: u32, x: u32, y: u32, w: u32, h: u32, bytes: Vec<u8>) -> Result<(), String> {
        let (tw, th, kind) = *self.infos.get(id as usize).ok_or_else(|| format!("unknown texture {id}"))?;
        if kind != TexKind::Dynamic {
            return Err("only textures made with gfx.texture() can be updated".into());
        }
        if w == 0 || h == 0 || x.checked_add(w).is_none_or(|e| e > tw) || y.checked_add(h).is_none_or(|e| e > th) {
            return Err(format!("rectangle {w}x{h} at ({x}, {y}) does not fit in the {tw}x{th} texture"));
        }
        let need = w as usize * h as usize * 4;
        if bytes.len() != need {
            return Err(format!("expected {need} bytes of RGBA8 for {w}x{h}, got {}", bytes.len()));
        }
        self.pending.push(TexOp::Update { id, x, y, width: w, height: h, bytes });
        Ok(())
    }

    /// Loads (or returns the cached) PNG at `path`.
    pub fn load_image(&mut self, vfs: &Vfs, path: &str, nearest: bool) -> Result<(u32, u32, u32), String> {
        let key = (path.to_string(), nearest);
        if let Some(&id) = self.by_path.get(&key) {
            let (w, h) = self.size(id).unwrap();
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
    pub fn take_pending(&mut self) -> Vec<TexOp> {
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

    #[test]
    fn canvases_and_dynamic_textures() {
        let mut a = Assets::new();
        a.take_pending();
        let c = a.create_canvas(64, 32, true).unwrap();
        let t = a.create_texture(4, 2, false).unwrap();
        assert_eq!((a.size(c), a.kind(c)), (Some((64, 32)), Some(TexKind::Canvas)));
        assert_eq!(a.kind(t), Some(TexKind::Dynamic));
        assert!(a.create_canvas(0, 8, true).is_err());
        assert!(a.create_canvas(a.max_size + 1, 8, true).is_err());
        // update validation
        assert!(a.update_texture(t, 0, 0, 4, 2, vec![0; 32]).is_ok());
        assert!(a.update_texture(t, 2, 1, 2, 1, vec![0; 8]).is_ok());
        assert!(a.update_texture(t, 3, 0, 2, 1, vec![0; 8]).is_err(), "overflows the right edge");
        assert!(a.update_texture(t, 0, 0, 4, 2, vec![0; 31]).is_err(), "wrong byte count");
        assert!(a.update_texture(c, 0, 0, 1, 1, vec![0; 4]).is_err(), "canvases are GPU-only");
        assert!(a.update_texture(999, 0, 0, 1, 1, vec![0; 4]).is_err());
        assert!(a.update_texture(t, u32::MAX, 0, 2, 1, vec![0; 8]).is_err(), "no overflow");
        let ops = a.take_pending();
        assert!(matches!(ops[0], TexOp::Create { render_target: true, .. }));
        assert!(matches!(ops[1], TexOp::Create { render_target: false, .. }));
        assert_eq!(ops.len(), 4, "2 creates + 2 valid updates, in call order");
    }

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
