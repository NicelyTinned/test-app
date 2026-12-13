//! A tiny virtual filesystem for game files.
//!
//! * `Embedded`: files compiled into the binary (what ships on Android).
//! * `Dir`: a directory on disk (desktop dev loop, enables F5 reload).
//! * `Memory`: in-memory files (tests).
//!
//! Engine library modules (`@engine/...`) always come from the embedded set
//! unless a `Memory` vfs overrides them.

use std::{collections::HashMap, path::PathBuf};

include!(concat!(env!("OUT_DIR"), "/embedded.rs"));

#[derive(Clone, Debug)]
pub enum Vfs {
    Embedded,
    Dir(PathBuf),
    Memory(HashMap<String, Vec<u8>>),
}

/// Normalises a virtual path: drops `.`/empty segments, rejects `..` and
/// backslashes so scripts can never escape the game directory.
pub fn clean(path: &str) -> Option<String> {
    if path.contains('\\') || path.contains('\0') {
        return None;
    }
    let mut out: Vec<&str> = Vec::new();
    for seg in path.split('/') {
        match seg {
            "" | "." => {}
            ".." => return None,
            s => out.push(s),
        }
    }
    if out.is_empty() { None } else { Some(out.join("/")) }
}

impl Vfs {
    pub fn embedded() -> Self {
        Vfs::Embedded
    }

    pub fn memory<I, K, V>(files: I) -> Self
    where
        I: IntoIterator<Item = (K, V)>,
        K: Into<String>,
        V: Into<Vec<u8>>,
    {
        Vfs::Memory(files.into_iter().map(|(k, v)| (k.into(), v.into())).collect())
    }

    /// True when files are read live from disk (so reloading is meaningful).
    pub fn is_dev(&self) -> bool {
        matches!(self, Vfs::Dir(_))
    }

    pub fn read(&self, path: &str) -> Option<Vec<u8>> {
        let path = clean(path)?;
        if path.starts_with("@engine/") {
            if let Vfs::Memory(m) = self {
                if let Some(v) = m.get(&path) {
                    return Some(v.clone());
                }
            }
            return lookup(ENGINE_FILES, &path);
        }
        match self {
            Vfs::Embedded => lookup(GAME_FILES, &path),
            Vfs::Dir(root) => std::fs::read(root.join(&path)).ok(),
            Vfs::Memory(m) => m.get(&path).cloned(),
        }
    }

    /// Resolves `require("name")` to `(path, source)`.
    /// Tries `name.luau`, `name.lua`, then `name/init.luau`.
    pub fn resolve_module(&self, name: &str) -> Option<(String, Vec<u8>)> {
        let name = clean(name)?;
        for candidate in [
            format!("{name}.luau"),
            format!("{name}.lua"),
            format!("{name}/init.luau"),
        ] {
            if let Some(src) = self.read(&candidate) {
                return Some((candidate, src));
            }
        }
        None
    }
}

fn lookup(table: &[(&str, &[u8])], path: &str) -> Option<Vec<u8>> {
    table.iter().find(|(k, _)| *k == path).map(|(_, v)| v.to_vec())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn clean_paths() {
        assert_eq!(clean("a/./b//c").as_deref(), Some("a/b/c"));
        assert_eq!(clean("../x"), None);
        assert_eq!(clean("a/../x"), None);
        assert_eq!(clean("a\\b"), None);
        assert_eq!(clean(""), None);
    }

    #[test]
    fn memory_resolves_modules() {
        let v = Vfs::memory([("a/init.luau", "return 1"), ("b.luau", "return 2")]);
        assert_eq!(v.resolve_module("b").unwrap().0, "b.luau");
        assert_eq!(v.resolve_module("a").unwrap().0, "a/init.luau");
        assert!(v.resolve_module("nope").is_none());
        assert!(v.resolve_module("../b").is_none());
    }
}
