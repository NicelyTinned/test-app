//! Tiny persistent key-value store for save games.
//!
//! One file per key (`<dir>/<key>.sav`), written atomically (temp file +
//! rename) so a crash or a killed app never leaves a half-written save. With
//! no directory (headless tests, tools) it falls back to memory.

use std::{
    collections::BTreeMap,
    fs,
    path::{Path, PathBuf},
};

pub const MAX_VALUE_BYTES: usize = 4 * 1024 * 1024;
pub const MAX_KEY_LEN: usize = 64;

#[derive(Default)]
pub struct Storage {
    dir: Option<PathBuf>,
    mem: BTreeMap<String, Vec<u8>>,
}

pub fn valid_key(key: &str) -> bool {
    !key.is_empty()
        && key.len() <= MAX_KEY_LEN
        && !key.starts_with('.')
        && key.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'_' || b == b'-' || b == b'.')
}

impl Storage {
    pub fn in_memory() -> Self {
        Self::default()
    }

    pub fn with_dir(dir: impl Into<PathBuf>) -> Self {
        Self { dir: Some(dir.into()), mem: BTreeMap::new() }
    }

    pub fn dir(&self) -> Option<&Path> {
        self.dir.as_deref()
    }

    fn path(&self, dir: &Path, key: &str) -> PathBuf {
        dir.join(format!("{key}.sav"))
    }

    fn check_key(key: &str) -> Result<(), String> {
        if valid_key(key) {
            Ok(())
        } else {
            Err(format!("invalid storage key '{key}': use 1-{MAX_KEY_LEN} letters, digits, '_', '-' or '.' (not starting with '.')"))
        }
    }

    pub fn get(&self, key: &str) -> Result<Option<Vec<u8>>, String> {
        Self::check_key(key)?;
        match &self.dir {
            None => Ok(self.mem.get(key).cloned()),
            Some(dir) => match fs::read(self.path(dir, key)) {
                Ok(v) => Ok(Some(v)),
                Err(e) if e.kind() == std::io::ErrorKind::NotFound => Ok(None),
                Err(e) => Err(format!("storage read '{key}': {e}")),
            },
        }
    }

    pub fn set(&mut self, key: &str, value: &[u8]) -> Result<(), String> {
        Self::check_key(key)?;
        if value.len() > MAX_VALUE_BYTES {
            return Err(format!("storage value for '{key}' is {} bytes (limit {MAX_VALUE_BYTES})", value.len()));
        }
        match &self.dir {
            None => {
                self.mem.insert(key.to_string(), value.to_vec());
                Ok(())
            }
            Some(dir) => {
                fs::create_dir_all(dir).map_err(|e| format!("storage dir: {e}"))?;
                let target = self.path(dir, key);
                let tmp = dir.join(format!("{key}.sav.tmp"));
                fs::write(&tmp, value).map_err(|e| format!("storage write '{key}': {e}"))?;
                fs::rename(&tmp, &target).map_err(|e| format!("storage commit '{key}': {e}"))
            }
        }
    }

    pub fn delete(&mut self, key: &str) -> Result<(), String> {
        Self::check_key(key)?;
        match &self.dir {
            None => {
                self.mem.remove(key);
                Ok(())
            }
            Some(dir) => match fs::remove_file(self.path(dir, key)) {
                Ok(()) => Ok(()),
                Err(e) if e.kind() == std::io::ErrorKind::NotFound => Ok(()),
                Err(e) => Err(format!("storage delete '{key}': {e}")),
            },
        }
    }

    pub fn keys(&self) -> Result<Vec<String>, String> {
        match &self.dir {
            None => Ok(self.mem.keys().cloned().collect()),
            Some(dir) => {
                let read = match fs::read_dir(dir) {
                    Ok(r) => r,
                    Err(e) if e.kind() == std::io::ErrorKind::NotFound => return Ok(Vec::new()),
                    Err(e) => return Err(format!("storage list: {e}")),
                };
                let mut keys: Vec<String> = read
                    .filter_map(Result::ok)
                    .filter_map(|e| e.file_name().into_string().ok())
                    .filter_map(|n| n.strip_suffix(".sav").map(str::to_string))
                    .filter(|k| valid_key(k))
                    .collect();
                keys.sort();
                Ok(keys)
            }
        }
    }
}

/// Per-user data directory for desktop builds, without extra dependencies.
pub fn default_desktop_dir(app: &str) -> Option<PathBuf> {
    let var = |k: &str| std::env::var_os(k).filter(|v| !v.is_empty()).map(PathBuf::from);
    let base = if cfg!(windows) {
        var("APPDATA")?
    } else if cfg!(target_os = "macos") {
        var("HOME")?.join("Library/Application Support")
    } else {
        var("XDG_DATA_HOME").or_else(|| var("HOME").map(|h| h.join(".local/share")))?
    };
    let app: String = app.chars().map(|c| if c.is_ascii_alphanumeric() || c == '-' || c == '_' { c } else { '_' }).collect();
    Some(base.join("tiny-engine").join(app))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn tmp(name: &str) -> PathBuf {
        let d = std::env::temp_dir().join(format!("tiny-engine-test-{name}-{}", std::process::id()));
        let _ = fs::remove_dir_all(&d);
        d
    }

    #[test]
    fn keys_are_validated() {
        for ok in ["a", "save-1", "my.game_2"] {
            assert!(valid_key(ok), "{ok}");
        }
        for bad in ["", ".hidden", "a/b", "..", "a b", "ü", &"x".repeat(65)] {
            assert!(!valid_key(bad), "{bad}");
        }
        assert!(Storage::in_memory().get("../x").is_err());
    }

    #[test]
    fn memory_round_trip() {
        let mut s = Storage::in_memory();
        assert_eq!(s.get("a").unwrap(), None);
        s.set("a", b"hello").unwrap();
        s.set("b", b"").unwrap();
        assert_eq!(s.get("a").unwrap().unwrap(), b"hello");
        assert_eq!(s.keys().unwrap(), vec!["a", "b"]);
        s.delete("a").unwrap();
        s.delete("a").unwrap(); // idempotent
        assert_eq!(s.get("a").unwrap(), None);
    }

    #[test]
    fn disk_round_trip_persists_and_is_atomic() {
        let dir = tmp("disk");
        {
            let mut s = Storage::with_dir(&dir);
            assert_eq!(s.keys().unwrap(), Vec::<String>::new(), "missing dir is just empty");
            s.set("slot1", b"\x00binary\xff").unwrap();
            s.set("slot1", b"v2").unwrap(); // overwrite
            s.set("opts", b"x").unwrap();
        }
        let mut s = Storage::with_dir(&dir); // "new run"
        assert_eq!(s.get("slot1").unwrap().unwrap(), b"v2");
        assert_eq!(s.keys().unwrap(), vec!["opts", "slot1"]);
        assert!(fs::read_dir(&dir).unwrap().all(|e| !e.unwrap().file_name().to_string_lossy().ends_with(".tmp")));
        s.delete("slot1").unwrap();
        assert_eq!(s.get("slot1").unwrap(), None);
        // Stray non-save files are ignored by keys().
        fs::write(dir.join("notes.txt"), b"x").unwrap();
        assert_eq!(s.keys().unwrap(), vec!["opts"]);
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn size_limit() {
        let mut s = Storage::in_memory();
        assert!(s.set("big", &vec![0; MAX_VALUE_BYTES + 1]).is_err());
        assert!(s.set("ok", &vec![0; MAX_VALUE_BYTES]).is_ok());
    }
}
