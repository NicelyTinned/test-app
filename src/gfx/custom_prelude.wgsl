
// ---- engine-provided header for custom shaders ----
struct Params { v: array<vec4<f32>, 4> };
@group(2) @binding(0) var<uniform> params: Params;

// Per-fragment information passed to `effect`.
struct Frag {
    uv: vec2<f32>,      // texture coordinate
    local: vec2<f32>,   // 0..1 across the sprite quad
    color: vec4<f32>,   // vertex (tint) colour
    pos: vec2<f32>,     // fragment position in view units
    size: vec2<f32>,    // sprite size in view units
    time: f32,          // seconds since start
};
// ---- your code starts on the next line ----
