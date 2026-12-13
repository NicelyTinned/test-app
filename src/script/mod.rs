//! The Luau host: VM setup, module loading and guarded hook calls.

mod api;

use crate::{input::Phase, shared::Shared};
use mlua::{Function, Lua, Value, chunk::Compiler};
use std::{cell::RefCell, collections::HashMap, rc::Rc};

#[derive(Default)]
struct Hooks {
    load: Option<Function>,
    update: Option<Function>,
    fixed_update: Option<Function>,
    draw: Option<Function>,
    pointer: Option<Function>,
    key: Option<Function>,
    resize: Option<Function>,
}

pub struct Script {
    lua: Lua,
    hooks: Hooks,
    error: Option<String>,
}

/// Turns a Luau error into something readable on a phone screen.
fn describe(e: &mlua::Error) -> String {
    let s = e.to_string();
    s.replace('\t', "  ")
}

impl Script {
    /// Creates the VM, installs the API and runs `main.luau`. Never fails:
    /// problems are stored and shown by the engine's error overlay.
    pub fn boot(shared: &Rc<Shared>) -> Script {
        let lua = Lua::new();
        let mut script = Script { lua, hooks: Hooks::default(), error: None };
        if let Err(e) = script.init(shared) {
            log::error!("script error: {e}");
            script.error = Some(describe(&e));
        }
        script
    }

    fn init(&mut self, shared: &Rc<Shared>) -> mlua::Result<()> {
        let lua = &self.lua;
        // Optimisation level 2 enables inlining and constant folding.
        // Debug level 1 keeps line info for error messages.
        lua.set_compiler(Compiler::new().set_optimization_level(2).set_debug_level(1).set_type_info_level(1));
        #[cfg(target_pointer_width = "64")]
        if std::env::var_os("TINY_ENGINE_NOJIT").is_some() {
            lua.enable_jit(false);
        }

        api::install(lua, shared)?;
        install_require(lua, shared)?;
        // Sandboxing makes the standard library read-only and enables Luau's
        // fast builtin-call path ("safeenv"), a big win for hot loops.
        lua.sandbox(true)?;

        let require: Function = lua.globals().get("require")?;
        let game: Value = require.call("main")?;
        let Value::Table(game) = game else {
            return Err(mlua::Error::runtime("main.luau must return a table of hooks (load/update/draw/...)"));
        };
        self.hooks = Hooks {
            load: game.get("load")?,
            update: game.get("update")?,
            fixed_update: game.get("fixed_update")?,
            draw: game.get("draw")?,
            pointer: game.get("pointer")?,
            key: game.get("key")?,
            resize: game.get("resize")?,
        };
        Ok(())
    }

    pub fn error(&self) -> Option<&str> {
        self.error.as_deref()
    }

    pub fn has_fixed_update(&self) -> bool {
        self.hooks.fixed_update.is_some()
    }

    fn record(&mut self, what: &str, r: mlua::Result<()>) {
        if let Err(e) = r {
            log::error!("script error in {what}: {e}");
            self.error = Some(describe(&e));
        }
    }

    pub fn call_load(&mut self) {
        if let (None, Some(f)) = (&self.error, &self.hooks.load) {
            let r = f.call::<()>(());
            self.record("load", r);
        }
    }

    pub fn call_update(&mut self, dt: f32) {
        if let (None, Some(f)) = (&self.error, &self.hooks.update) {
            let r = f.call::<()>(dt);
            self.record("update", r);
        }
    }

    pub fn call_fixed_update(&mut self, dt: f32) {
        if let (None, Some(f)) = (&self.error, &self.hooks.fixed_update) {
            let r = f.call::<()>(dt);
            self.record("fixed_update", r);
        }
    }

    pub fn call_draw(&mut self) {
        if let (None, Some(f)) = (&self.error, &self.hooks.draw) {
            let r = f.call::<()>(());
            self.record("draw", r);
        }
    }

    pub fn call_pointer(&mut self, phase: Phase, id: u64, x: f32, y: f32) {
        if let (None, Some(f)) = (&self.error, &self.hooks.pointer) {
            let r = f.call::<()>((phase.as_str(), id as f64, x, y));
            self.record("pointer", r);
        }
    }

    pub fn call_key(&mut self, name: &str, down: bool) {
        if let (None, Some(f)) = (&self.error, &self.hooks.key) {
            let r = f.call::<()>((name, down));
            self.record("key", r);
        }
    }

    pub fn call_resize(&mut self, w: f32, h: f32) {
        if let (None, Some(f)) = (&self.error, &self.hooks.resize) {
            let r = f.call::<()>((w, h));
            self.record("resize", r);
        }
    }

    /// Lua heap size in bytes (for stats).
    pub fn memory_used(&self) -> usize {
        self.lua.used_memory()
    }

    /// Runs a chunk of Luau for tests/tools. Not used by the game loop.
    pub fn eval<R: mlua::FromLuaMulti>(&self, src: &str) -> mlua::Result<R> {
        self.lua.load(src).set_name("=eval").eval()
    }
}

/// `require("path")`: resolves through the Vfs (`name.luau`, `name/init.luau`),
/// caches results, and detects cycles. `@engine/...` is the built-in library.
fn install_require(lua: &Lua, shared: &Rc<Shared>) -> mlua::Result<()> {
    enum Slot {
        Loading,
        Done(mlua::RegistryKey),
    }
    let cache: Rc<RefCell<HashMap<String, Slot>>> = Rc::new(RefCell::new(HashMap::new()));
    let sh = shared.clone();

    let require = lua.create_function(move |lua, name: String| {
        let key = crate::vfs::clean(&name).ok_or_else(|| mlua::Error::runtime(format!("invalid module name '{name}'")))?;
        match cache.borrow().get(&key) {
            Some(Slot::Done(k)) => return lua.registry_value::<Value>(k),
            Some(Slot::Loading) => return Err(mlua::Error::runtime(format!("cyclic require of '{key}'"))),
            None => {}
        }
        let (path, src) = sh
            .vfs
            .resolve_module(&key)
            .ok_or_else(|| mlua::Error::runtime(format!("module '{key}' not found")))?;
        cache.borrow_mut().insert(key.clone(), Slot::Loading);
        let result = (|| -> mlua::Result<Value> {
            let f = lua.load(src).set_name(format!("={path}")).into_function()?;
            let v: Value = f.call(())?;
            Ok(if v.is_nil() { Value::Boolean(true) } else { v })
        })();
        match result {
            Ok(v) => {
                let k = lua.create_registry_value(&v)?;
                cache.borrow_mut().insert(key, Slot::Done(k));
                Ok(v)
            }
            Err(e) => {
                cache.borrow_mut().remove(&key);
                Err(e)
            }
        }
    })?;
    lua.globals().set("require", require)?;
    Ok(())
}
