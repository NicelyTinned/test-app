//! Runs every script in `tests/luau/` as a game's top-level chunk. A script
//! passes when it finishes without raising (use `assert`).

use tiny_engine::{Engine, Vfs};

fn png(w: u32, h: u32) -> Vec<u8> {
    let mut out = Vec::new();
    let mut enc = png::Encoder::new(&mut out, w, h);
    enc.set_color(png::ColorType::Rgba);
    enc.set_depth(png::BitDepth::Eight);
    enc.write_header().unwrap().write_image_data(&vec![255u8; (w * h * 4) as usize]).unwrap();
    out
}

#[test]
fn luau_scripts() {
    let dir = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("tests/luau");
    let mut ran = 0;
    let mut failures = Vec::new();
    for entry in std::fs::read_dir(&dir).unwrap() {
        let path = entry.unwrap().path();
        if path.extension().and_then(|e| e.to_str()) != Some("luau") {
            continue;
        }
        let src = std::fs::read_to_string(&path).unwrap();
        let main = src; // scripts return `{}` themselves, like a real main.luau
        let mut e = Engine::new(Vfs::memory([("main.luau", main.into_bytes()), ("t.png", png(64, 16))]));
        e.set_window(200.0, 100.0, 1.0);
        e.start();
        e.frame(1.0 / 60.0);
        if let Some(err) = e.script_error() {
            failures.push(format!("{}:\n{err}", path.display()));
        }
        ran += 1;
    }
    assert!(ran > 0, "no scripts found in {}", dir.display());
    assert!(failures.is_empty(), "{} of {ran} failed:\n{}", failures.len(), failures.join("\n"));
}
