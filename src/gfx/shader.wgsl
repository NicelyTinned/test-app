// One instanced quad per sprite. Kind 0 = textured quad, 1 = ellipse/ring
// (analytic AA), 2 = rounded rect (SDF AA).

struct Globals { view: vec2<f32>, pad: vec2<f32> };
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

@fragment
fn fs_main(in: VOut) -> @location(0) vec4<f32> {
    // Derivatives and sampling must happen in uniform control flow, so
    // everything is computed up front and selected afterwards.
    let t = textureSample(tex, samp, in.uv);

    let e = length((in.local - vec2<f32>(0.5)) * 2.0);
    let aa_e = max(fwidth(e), 1e-5);
    var cov_e = clamp(0.5 - (e - 1.0) / aa_e, 0.0, 1.0);
    if (in.param > 0.0) {
        cov_e = cov_e * clamp(0.5 + (e - in.param) / aa_e, 0.0, 1.0);
    }

    let half = abs(in.size) * 0.5;
    let r = min(in.param, min(half.x, half.y));
    let q = abs((in.local - vec2<f32>(0.5)) * in.size) - (half - vec2<f32>(r));
    let d = length(max(q, vec2<f32>(0.0))) + min(max(q.x, q.y), 0.0) - r;
    let aa_r = max(fwidth(d), 1e-5);
    let cov_r = clamp(0.5 - d / aa_r, 0.0, 1.0);

    var out = in.color * t;
    if (in.kind == 1u) {
        out.a = out.a * cov_e;
    } else if (in.kind == 2u) {
        out.a = out.a * cov_r;
    }
    return out;
}
