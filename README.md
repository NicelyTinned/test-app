# tiny-engine

A small, fast 2D game engine for Android and desktop. **You write the game in
[Luau](https://luau.org/)**; the engine (Rust, wgpu, winit) gives you a window,
a batched renderer, input and a frame loop. It is deliberately not an ECS:
entities are plain Luau tables.

```
game/            your game (Luau + PNGs), compiled into the app
  main.luau      entry point: returns a table of hooks
lua/             the engine's Luau standard library  ->  require("@engine/...")
src/             the Rust runtime (Luau VM, draw list, wgpu renderer, window glue)
tests/           Rust integration tests + Luau test scripts
```

## Quick start

```lua
-- game/main.luau
engine.config({ title = "my game", width = 960, height = 540 })

local game = {}
local x = 0

function game.update(dt) x += 120 * dt end

function game.draw()
	gfx.clear(0x14161cff)
	gfx.circle(x % 960, 270, 20, 0xffd24aff)
	gfx.text("hello", 10, 10, 16)
end

return game
```

```sh
cargo run -- --game game     # desktop, scripts read from disk, F5 reloads
cargo run                    # desktop, embedded game
```

Android: push to `main`/`master` (or run the *Build Android APK* workflow); the
APK is uploaded as the `tiny-engine-apk` artifact.

## Hooks

`main.luau` returns a table; every hook is optional.

| hook | called |
|---|---|
| `load()` | once, after the window exists |
| `update(dt)` | every frame |
| `fixed_update(dt)` | at `fixed_dt` (default 1/60 s), 0..8 times per frame |
| `draw()` | every frame, after `update` |
| `pointer(phase, id, x, y)` | `"down" "move" "up" "cancel"`; mouse is id 0, touches are 1+ |
| `key(name, down)` | keyboard (desktop) |
| `resize(w, h)` | window size changed |

Coordinates are **logical points** (physical pixels / DPI scale), origin
top-left, y down. Colours are `0xRRGGBBAA` numbers.

A script error never crashes the app: it is logged and shown full-screen
(on desktop, fix the file and press **F5**).

## API

**`gfx`**

| | |
|---|---|
| `clear(color)` | background colour |
| `size() -> w, h` / `scale() -> dpi` | logical window size / DPI scale |
| `rect(x, y, w, h, color?, rot?)` | `rot` radians, clockwise, about the centre |
| `rrect(x, y, w, h, radius, color?)` | anti-aliased rounded rect |
| `circle(cx, cy, r, color?)` / `ring(cx, cy, r, thickness, color?)` | anti-aliased |
| `line(x1, y1, x2, y2, thickness?, color?)` | |
| `image(path, filter?) -> tex, w, h` | PNG; `"nearest"` or `"linear"` (default); cached |
| `texture_size(tex) -> w, h` | |
| `sprite(tex, x, y, w, h, color?, rot?, u0?, v0?, u1?, v1?)` | `color` tints; UVs are 0..1 |
| `batch(tex, buffer, count)` | fast path, see below |
| `text(str, x, y, size?, color?)` / `measure(str, size?) -> w, h` | built-in 8x8 font, `\n` supported |
| `camera(x, y, zoom?)` / `camera_reset()` | world point `x,y` at screen centre |
| `screen_to_world(x, y)` | under the current camera |
| `rgba(r, g, b, a?)` / `hsv(h, s, v, a?)` | build colours (0-255 / 0-1) |
| `stats() -> quads, batches, culled` | this frame so far |

Text is sharpest at sizes that are multiples of 8 (nearest-neighbour scaling).
Off-screen draws are culled natively; consecutive draws with the same texture
become one GPU draw call, so group by texture to keep batches low.

**`input`**: `pointer_count()`, `pointer(i) -> x, y, id` (1-based),
`pressed() -> x, y, id` (a pointer that went down this frame),
`key(name)`, `key_pressed(name)`, `key_released(name)`. Key names are
lowercase: `"a"`..`"z"`, `"0"`..`"9"`, `"left" "right" "up" "down" "space"
"enter" "escape" "tab" "backspace" "shift" "ctrl" "alt" "f1"`...

**`time`**: `now()`, `delta()`, `frame()`, `fps()`.
**`engine`**: `quit()`, `platform`, `version`, `config{title,width,height,vsync,fixed_dt}`
(call it at the top level of `main.luau`).
**`log`**: `info/warn/error(...)`. `print` goes to the platform log (logcat on Android).
`math.lerp(a, b, t)` is added to Luau's `math`.

**Library (`require("@engine/...")`)**: `scene` (spawn/despawn, layers, tags,
safe to modify during update), `timer` (`after`, `every`, `cancel`), `tween`
(`to` with easings in `Tween.ease`), `sheet` (sprite sheets and animation).
Your own modules: `require("path/to/module")` resolves to `module.luau` or
`module/init.luau` under `game/`.

### Things worth knowing

* Globals are **read-only** after startup (Luau sandbox). Use `local`s and
  module tables. This is also what enables Luau's fast builtin calls.
* Errors raised by engine functions reach `pcall` as error objects: use
  `tostring(err)` to get the message.
* `gfx.batch` reads sprites from a Luau `buffer`, 40 bytes each: `f32 x, y, w,
  h, rot, u0, v0, u1, v1` then `u32 color`. See `game/main.luau`.

## Performance

Measured on an x86_64 desktop-class core, release build, 20,000 sprites per
frame including their movement logic (`cargo test --release --test bench --
--ignored --nocapture`):

| path | interpreter | JIT |
|---|---|---|
| `gfx.sprite` per call | 4.2 ms | 2.7 ms |
| `gfx.batch` from a buffer | 3.8 ms | 0.6 ms |
| `Scene` with per-entity methods | 5.8 ms | 3.8 ms |

Luau's native code generation (JIT) is on for 64-bit targets (x86_64, aarch64)
and off for 32-bit ARM, which runs the interpreter; there `gfx.batch` is no
faster than per-call. Set `TINY_ENGINE_NOJIT=1` on desktop to disable it.
These are desktop numbers: **phone numbers are untested**.

Design: each sprite is one 48-byte instance; the GPU expands it to a quad from
a single instanced draw per texture run. Camera transform and culling happen
natively. Steady-state frames do no allocation in the draw path.

## Tests

```sh
cargo test                                   # unit + engine + Luau scripts + GPU pixels
cargo run -- --headless --frames 600 --bench # run the game with no window
cargo run -- --headless --screenshot out.png # render one frame on the GPU
```

GPU tests run through wgpu and skip when no adapter exists. On a machine
without a GPU, install software Vulkan: `apt install mesa-vulkan-drivers`.

## Android notes

* Luau is C++, so the APK must bundle `libc++_shared.so`
  (`include_cplusplus_shared = true`); CI verifies it is in the APK.
* The surface is destroyed/recreated on suspend/resume; the GPU device and all
  textures survive.
* Scripts and PNGs are embedded in the library at build time (`build.rs`).
* Not yet: audio, text input, safe-area insets, asset hot reload on device.
