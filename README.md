# tiny-engine

A small, fast 2D game engine for Android and desktop. **You write the game in
[Luau](https://luau.org/)**; the engine (Rust, wgpu, winit) gives you a window,
a batched renderer, GPU-level tools, input, storage and a frame loop. It is
deliberately not an ECS: entities are plain Luau tables.

```
game/            your game (Luau, PNGs, data), compiled into the app
  main.luau      entry point: returns a table of hooks
lua/             the engine's Luau library -> require("@engine/...")  (gamekit, json, postfx, ...)
src/             the Rust runtime (Luau VM, draw list, wgpu renderer, window glue)
tests/           Rust integration tests (incl. pixel-exact GPU tests) + Luau test scripts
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
| `resize(w, h)` | window size changed (not called while a virtual resolution is active) |

Coordinates are **game units**: logical points (physical pixels / DPI scale),
or the virtual resolution if you set one. Origin top-left, y down. Colours are
`0xRRGGBBAA` numbers.

A script error never crashes the app: it is logged and shown full-screen (on
desktop, fix the file and press **F5**).

## Drawing: `gfx`

| | |
|---|---|
| `clear(color)` | background colour |
| `size() -> w, h` | size of the area you draw into (virtual size if set) |
| `scale() -> n` | window pixels per game unit: DPI scale, or the present scale under a virtual resolution (below 1 = downscaled) |
| `rect(x, y, w, h, color?, rot?)` | `rot` radians, clockwise, about the centre |
| `rrect(x, y, w, h, radius, color?)` | anti-aliased rounded rect |
| `circle(cx, cy, r, color?)` / `ring(cx, cy, r, thickness, color?)` | anti-aliased |
| `line(x1, y1, x2, y2, thickness?, color?)` | |
| `image(path, filter?) -> tex, w, h` | PNG; `"nearest"` or `"linear"` (default); cached |
| `texture_size(tex) -> w, h` | |
| `sprite(tex, x, y, w, h, color?, rot?, u0?, v0?, u1?, v1?)` | `color` tints. **Swap `u0`/`u1` (or `v0`/`v1`) to mirror**; `Sheet:draw` does this for you |
| `batch(tex, buffer, count)` | many sprites from a `buffer`, see below |
| `text(str, x, y, size?, color?)` / `measure(str, size?) -> w, h` | built-in 8x8 font, `\n` supported |
| `camera(x, y, zoom?)` / `camera_reset()` | world point `x,y` at the centre of the target |
| `screen_to_world(x, y)` | under the current camera |
| `rgba(r, g, b, a?)` / `hsv(h, s, v, a?)` | build colours (0-255 / 0-1) |
| `stats() -> quads, batches, culled` | this frame so far |

Text is sharpest at sizes that are multiples of 8. Off-screen draws are culled
natively; consecutive draws with the same texture **and GPU state** become one
draw call.

### Virtual resolution (render at any size, fit any screen)

```lua
engine.config({ resolution = { 320, 180 }, scale_mode = "integer" })  -- at startup
gfx.resolution(640, 360, "fit", "linear")                             -- or any time
gfx.resolution_reset()                                                 -- back to native
gfx.bars(0x000000ff)                                                   -- letterbox colour
```

The game draws into an internal target of exactly that size; each frame it is
scaled into the window. `gfx.size()` returns the virtual size and **pointer and
mouse positions are mapped into it automatically** (also through letterbox bars
and HiDPI). Modes: `"fit"` (keep aspect, bars), `"integer"` (whole-number
scales for pixel art; falls back to fit when the window is smaller),
`"stretch"`, `"fill"` (keep aspect, crop). Smaller windows downscale. Filter
defaults to nearest for `integer`, linear otherwise. A change takes effect on
the next frame.

### Canvases (render targets) and the software framebuffer

```lua
local canvas = gfx.canvas(160, 90, "nearest")   -- a texture you can draw INTO
gfx.target(canvas, 0x000000ff)                  -- draw into it (clears to this colour; nil = keep contents)
gfx.rect(10, 10, 50, 50, 0xff0000ff)            -- coordinates are canvas pixels
gfx.target()                                    -- back to the screen
gfx.sprite(canvas, 0, 0, 640, 360)              -- use it like any texture
```

Switching target starts a fresh state (camera, clip, blend and shader reset).
Drawing a canvas into itself is an error. At most 64 render passes per frame (the main surface counts as one).

For CPU-side drawing (raycasters, emulators, procedural images):

```lua
local tex = gfx.texture(160, 90)                  -- empty, updatable, nearest by default
gfx.update_texture(tex, buf, x?, y?, w?, h?)      -- RGBA8 rows from a Luau buffer
```

`require("@engine/framebuffer")` wraps this with `clear/set/get/rect/line/present`
and dirty-tracking. Texture updates are applied before the frame's draws.

### GPU state: blend, clip, custom shaders

```lua
gfx.blend("add")            -- "alpha" (default) | "add" | "multiply" | "replace"
gfx.clip(x, y, w, h)        -- scissor, in target units (not moved by the camera); gfx.clip() removes it

local wobble = gfx.shader([[
fn effect(c: vec4<f32>, f: Frag) -> vec4<f32> {
    return vec4<f32>(c.rgb * params.v[0].x, c.a);
}]])
gfx.use_shader(wobble)      -- gfx.use_shader() returns to the built-in shader
gfx.uniform(0, 0.5)         -- params.v[0] = (0.5, 0, 0, 0); slots 0..3, each a vec4
gfx.sprite(...)
```

A custom shader is a WGSL fragment function `effect(c, f)` where `c` is the
sampled texture colour times the tint and `f` holds `uv`, `local` (0..1 across
the sprite), `color`, `pos` (fragment position in target units), `size` and
`time`. Also visible: `tex`, `samp`, `g.time/g.view/g.scale`. The vertex stage
is fixed. Shaders are **validated on the CPU when created**, so mistakes are
ordinary Luau errors with your own line numbers. Parameters are captured per
draw: the same shader with different `gfx.uniform` values in one frame works.

`require("@engine/postfx")` ships ready-made effects over a canvas:
`grayscale invert sepia tint vignette scanlines pixelate wave`.

```lua
local fx = PostFX.new(320, 180)
fx:begin(0x000000ff)                      -- draw your world into the canvas
...
fx:finish("scanlines", { strength = 0.4 }, 0, 0, W, H)
```

## Other APIs

**`input`**: `pointer_count()`, `pointer(i) -> x, y, id` (1-based),
`pressed() -> x, y, id`, `mouse() -> x, y` (hover, desktop), `wheel() -> dx, dy`
(per frame), `key(name)`, `key_pressed(name)`, `key_released(name)`.

**`storage`** (save games): `get(key) -> string?`, `set(key, string)`,
`delete(key)`, `keys()`. Keys are `[A-Za-z0-9_.-]` (max 64), values up to 4 MiB,
binary-safe. Writes are atomic. Saved under the app's private data directory on
Android and the per-user data directory on desktop (`--save-dir` overrides).
Pair with `require("@engine/json")`: `storage.set("save", Json.encode(state))`.

**`engine`**: `quit()`, `platform`, `version`, `read(path) -> string?` /
`exists(path)` (files in your `game/` folder), `config{title, width, height,
vsync, fixed_dt, resolution, scale_mode, filter, bars}` (call at the top level of
`main.luau`). **`time`**: `now() delta() frame() fps()`. **`log`**:
`info/warn/error`; `print` goes to the platform log (logcat on Android).

### Gamekit (`require("@engine")` or `require("@engine/<module>")`)

| module | |
|---|---|
| `game` / `world` | object model: `Game.new()`, `define` objects, `instance_create/destroy`, `instance_place/position/nearest`, time scale, pause, alarms |
| `scene` `rooms` `state_machine` | plain-table entities; rooms with create/destroy; simple state machines |
| `camera` `tilemap` `particles` `path` | camera with follow/shake, tile grids, particle emitters, polylines and followers |
| `collision` `vec2` `mathx` `color` | rect/circle tests and swept `move_and_collide`; math helpers |
| `draw` `ui` `debug` `assets` `input_map` | shape helpers, buttons/panels/bars, overlay, cached images/sheets, action bindings |
| `sheet` `tween` `timer` | sprite sheets and animation (`flip_x`/`flip_y`, pingpong), tweens, timers |
| `json` `framebuffer` `postfx` | JSON, software framebuffer, canvas post effects |

### Things worth knowing

* Globals are **read-only** after startup (Luau sandbox). Use `local`s and
  module tables. This also enables Luau's fast builtin calls.
* Errors raised by engine functions reach `pcall` as error objects: use
  `tostring(err)`.
* `gfx.batch` reads sprites from a Luau `buffer`, 40 bytes each: `f32 x, y, w,
  h, rot, u0, v0, u1, v1` then `u32 color`. See `game/main.luau`.
* Everything you draw is *recorded* and executed after `draw()` returns. So
  there is no read-back of the GPU: you cannot read canvas pixels in Lua.
* Not supported: audio, text input/IME, gamepads, safe-area insets, premultiplied
  or screen blending, custom vertex shaders, more than 4 shader vec4s.
* Downscaling a virtual resolution by more than ~2x aliases (no mipmaps).

## Performance

Measured on one shared x86_64 core, release build, 20,000 sprites per frame
including movement logic (`cargo test --release --test bench -- --ignored
--nocapture`). **Run-to-run noise on that machine is about ±30%**, so these are
ranges:

| path | interpreter | JIT |
|---|---|---|
| `gfx.sprite` per call | 4 - 7 ms | 2.7 - 3.2 ms |
| `gfx.batch` from a buffer | 4 - 6 ms | 0.75 - 1.0 ms |
| `Scene` with per-entity methods | 6 - 9 ms | 4.5 - 5.5 ms |

Luau's JIT is on for 64-bit targets (x86_64, aarch64) and off for 32-bit ARM,
where `gfx.batch` is no faster than per-call. `TINY_ENGINE_NOJIT=1` disables it
on desktop. **Phone numbers are untested.**

Design: each sprite is a 48-byte instance, expanded to a quad on the GPU, one
instanced draw per run of identical texture and state. Camera transform,
culling and state interning are native. Per-draw GPU state (blend, shader,
parameters, clip) is interned per frame, so the per-sprite path stays two
integer compares.

## Tests

```sh
cargo test                                   # unit + engine + gamekit + Luau scripts + GPU pixels
cargo run -- --headless --frames 600 --bench # run the game with no window
cargo run -- --headless --screenshot out.png # render one frame on the GPU
```

GPU tests render through wgpu and compare exact pixels (blend modes, scissor,
canvases, shaders, every virtual-resolution mode, the shipped demo driven by
real clicks). They skip when no adapter exists; on a machine without a GPU
install software Vulkan: `apt install mesa-vulkan-drivers`.

## Android notes

* Luau is C++, so the APK must bundle `libc++_shared.so`
  (`include_cplusplus_shared = true`); CI verifies it is in the APK.
* The surface is destroyed/recreated on suspend/resume; the GPU device,
  textures and canvases survive.
* Scripts and PNGs are embedded in the library at build time (`build.rs`).
* **The Android build is not verified here** (no NDK in the authoring
  environment): the code is type-checked for desktop and the dependency
  features are verified for the Android targets, but nothing has run on a device.
