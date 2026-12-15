//! WGSL sources: the built-in sprite shader and user "effect" shaders.
//!
//! A custom shader is a WGSL snippet that defines
//!
//! ```wgsl
//! fn effect(c: vec4<f32>, f: Frag) -> vec4<f32>
//! ```
//!
//! `c` is the sampled texture colour times the sprite tint. The engine adds the
//! vertex stage, bindings (`tex`, `samp`, `params.v[0..4]`, `g.time`) and the
//! `Frag` struct. Snippets are validated on the CPU with naga when they are
//! created, so mistakes become ordinary script errors with line numbers
//! instead of GPU validation failures later.

const COMMON: &str = include_str!("common.wgsl");
const BUILTIN_FS: &str = include_str!("builtin_fs.wgsl");
const CUSTOM_PRELUDE: &str = include_str!("custom_prelude.wgsl");
const CUSTOM_FS: &str = include_str!("custom_fs.wgsl");
pub const BLIT: &str = include_str!("blit.wgsl");

pub const MAX_SHADERS: usize = 64;
pub const MAX_SOURCE_BYTES: usize = 64 * 1024;

pub fn builtin_source() -> String {
    format!("{COMMON}\n{BUILTIN_FS}")
}

#[derive(Default)]
pub struct Shaders {
    /// User snippets; shader id `n` is `sources[n - 1]` (0 is the built-in).
    sources: Vec<String>,
}

impl Shaders {
    pub fn len(&self) -> usize {
        self.sources.len()
    }

    pub fn is_empty(&self) -> bool {
        self.sources.is_empty()
    }

    /// Validates and registers a snippet, returning its id (>= 1).
    pub fn compile(&mut self, user: &str) -> Result<u32, String> {
        if self.sources.len() >= MAX_SHADERS {
            return Err(format!("too many shaders (limit {MAX_SHADERS})"));
        }
        if user.len() > MAX_SOURCE_BYTES {
            return Err(format!("shader source is {} bytes (limit {MAX_SOURCE_BYTES})", user.len()));
        }
        let (full, line_offset) = assemble(user);
        validate(&full, line_offset)?;
        self.sources.push(user.to_string());
        Ok(self.sources.len() as u32)
    }

    /// Complete WGSL for shader `id` (>= 1).
    pub fn full_source(&self, id: u32) -> Option<String> {
        let user = self.sources.get((id as usize).checked_sub(1)?)?;
        Some(assemble(user).0)
    }
}

/// Returns the full module text and how many lines precede the user's code.
fn assemble(user: &str) -> (String, usize) {
    // The prelude ends with a newline, so line 1 of `user` is `offset + 1`.
    let head = format!("{COMMON}\n{CUSTOM_PRELUDE}");
    debug_assert!(head.ends_with('\n'));
    let offset = head.lines().count();
    (format!("{head}{user}\n{CUSTOM_FS}"), offset)
}

fn validate(full: &str, line_offset: usize) -> Result<(), String> {
    use naga::{front::wgsl, valid};
    let module = wgsl::parse_str(full).map_err(|e| {
        let line = e.location(full).map(|l| l.line_number as usize);
        describe(e.message().to_string(), line, line_offset)
    })?;
    valid::Validator::new(valid::ValidationFlags::all(), valid::Capabilities::empty())
        .validate(&module)
        .map_err(|e| {
            let line = e.spans().next().map(|(span, _)| span.location(full).line_number as usize);
            describe(format!("{}", e.as_inner()), line, line_offset)
        })?;
    Ok(())
}

fn describe(msg: String, line: Option<usize>, offset: usize) -> String {
    match line {
        Some(l) if l > offset => format!("shader error at line {}: {msg}", l - offset),
        Some(_) => format!("shader error in the engine-provided code around `effect` (check its signature): {msg}"),
        None => format!("shader error: {msg}"),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn accepts_a_valid_effect() {
        let mut s = Shaders::default();
        let id = s
            .compile("fn effect(c: vec4<f32>, f: Frag) -> vec4<f32> { return vec4<f32>(c.rgb * params.v[0].x, c.a); }")
            .unwrap();
        assert_eq!(id, 1);
        assert!(s.full_source(1).unwrap().contains("fn effect"));
        assert!(s.full_source(0).is_none() && s.full_source(2).is_none());
    }

    #[test]
    fn builtin_source_validates() {
        validate(&builtin_source(), 0).unwrap();
        validate(BLIT, 0).unwrap();
    }

    #[test]
    fn syntax_errors_report_the_users_line_number() {
        let mut s = Shaders::default();
        let src = "// comment\n\nfn effect(c: vec4<f32>, f: Frag) -> vec4<f32> {\n  return c +;\n}";
        let e = s.compile(src).unwrap_err();
        assert!(e.contains("line 4"), "{e}");
        assert!(s.is_empty(), "failed shaders are not registered");
    }

    #[test]
    fn type_errors_are_caught() {
        let mut s = Shaders::default();
        let e = s.compile("fn effect(c: vec4<f32>, f: Frag) -> vec4<f32> {\n  return 1.0;\n}").unwrap_err();
        assert!(e.contains("shader error"), "{e}");
        let e = s.compile("fn effect(c: vec4<f32>, f: Frag) -> vec4<f32> { return c * missing; }").unwrap_err();
        assert!(e.contains("line 1") && e.contains("missing"), "{e}");
    }

    #[test]
    fn missing_or_wrong_effect_signature_is_reported() {
        let mut s = Shaders::default();
        assert!(s.compile("fn other() {}").is_err());
        assert!(s.compile("fn effect(c: f32) -> f32 { return c; }").is_err());
    }

    #[test]
    fn limits() {
        let mut s = Shaders::default();
        assert!(s.compile(&" ".repeat(MAX_SOURCE_BYTES + 1)).is_err());
    }
}
