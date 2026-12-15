// Shared by the built-in shader and custom shaders: bindings, vertex input /
// output and the vertex stage. One instanced quad per sprite.

struct Globals {
    view: vec2<f32>,   // target size in view units
    scale: f32,        // target pixels per view unit
    time: f32,         // seconds since start
};
@group(0) @binding(0) var<uniform> g: Globals;
@group(1) @binding(0) var tex: texture_2d<f32>;
@group(1) @binding(1) var samp: sampler;

struct VIn {
    @builtin(vertex_index) vi: u32,
    @location(0) pos: vec2<f32>,
    @location(1) size: vec2<f32>,
    @location(2) uv: vec4<f32>,
    @location(3) color: vec4<f32>,
    @location(4) rot: f32,
    @location(5) kind: u32,
    @location(6) param: f32,
};

struct VOut {
    @builtin(position) clip: vec4<f32>,
    @location(0) uv: vec2<f32>,
    @location(1) color: vec4<f32>,
    @location(2) local: vec2<f32>,
    @location(3) @interpolate(flat) size: vec2<f32>,
    @location(4) @interpolate(flat) kind: u32,
    @location(5) @interpolate(flat) param: f32,
};

@vertex
fn vs_main(in: VIn) -> VOut {
    // Triangle strip: (0,0) (1,0) (0,1) (1,1)
    let corner = vec2<f32>(f32(in.vi & 1u), f32(in.vi >> 1u));
    let center = in.pos + in.size * 0.5;
    let p = (corner - vec2<f32>(0.5)) * in.size;
    let c = cos(in.rot);
    let s = sin(in.rot);
    let w = center + vec2<f32>(p.x * c - p.y * s, p.x * s + p.y * c);

    var o: VOut;
    o.clip = vec4<f32>(w.x / g.view.x * 2.0 - 1.0, 1.0 - w.y / g.view.y * 2.0, 0.0, 1.0);
    o.uv = mix(in.uv.xy, in.uv.zw, corner);
    o.color = in.color;
    o.local = corner;
    o.size = in.size;
    o.kind = in.kind;
    o.param = in.param;
    return o;
}
