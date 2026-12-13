//! Embeds the Luau engine library (`lua/`) and the game (`game/`) into the
//! binary. Android has no plain filesystem for scripts, and embedding keeps
//! every platform on the same code path.

use std::{
    env, fs,
    path::{Path, PathBuf},
};

fn walk(dir: &Path, prefix: &str, out: &mut Vec<(String, PathBuf)>) {
    let Ok(read) = fs::read_dir(dir) else { return };
    let mut entries: Vec<_> = read.filter_map(Result::ok).collect();
    entries.sort_by_key(|e| e.file_name());
    for e in entries {
        let name = e.file_name().to_string_lossy().into_owned();
        if name.starts_with('.') {
            continue;
        }
        let key = if prefix.is_empty() { name } else { format!("{prefix}/{name}") };
        let path = e.path();
        if path.is_dir() {
            walk(&path, &key, out);
        } else {
            out.push((key, path));
        }
    }
}

fn emit(name: &str, files: &[(String, PathBuf)]) -> String {
    let mut s = format!("pub static {name}: &[(&str, &[u8])] = &[\n");
    for (key, path) in files {
        s.push_str(&format!("    ({key:?}, include_bytes!({:?}) as &[u8]),\n", path.to_string_lossy()));
    }
    s.push_str("];\n");
    s
}

fn main() {
    let root = PathBuf::from(env::var("CARGO_MANIFEST_DIR").unwrap());
    let mut engine = Vec::new();
    let mut game = Vec::new();
    walk(&root.join("lua"), "@engine", &mut engine);
    walk(&root.join("game"), "", &mut game);

    let out = PathBuf::from(env::var("OUT_DIR").unwrap()).join("embedded.rs");
    fs::write(out, format!("{}{}", emit("ENGINE_FILES", &engine), emit("GAME_FILES", &game))).unwrap();

    println!("cargo:rerun-if-changed=lua");
    println!("cargo:rerun-if-changed=game");
    println!("cargo:rerun-if-changed=build.rs");
}
