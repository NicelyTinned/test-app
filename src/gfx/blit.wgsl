// Presents the virtual-resolution target onto the window.
struct Blit {
    dst: vec4<f32>,   // x0, y_top, x1, y_bottom in NDC
    uv: vec4<f32>,    // u0, v0, u1, v1
};
@group(0) @binding(0) var<uniform> b: Blit;
@group(0) @binding(1) var tex: texture_2d<f32>;
@group(0) @binding(2) var samp: sampler;

struct O {
    @builtin(position) p: vec4<f32>,
    @location(0) uv: vec2<f32>,
};

@vertex
fn vs(@builtin(vertex_index) i: u32) -> O {
    let c = vec2<f32>(f32(i & 1u), f32(i >> 1u));
    var o: O;
    o.p = vec4<f32>(mix(b.dst.x, b.dst.z, c.x), mix(b.dst.y, b.dst.w, c.y), 0.0, 1.0);
    o.uv = vec2<f32>(mix(b.uv.x, b.uv.z, c.x), mix(b.uv.y, b.uv.w, c.y));
    return o;
}

@fragment
fn fs(in: O) -> @location(0) vec4<f32> {
    let t = textureSample(tex, samp, in.uv);
    return vec4<f32>(t.rgb, 1.0);
}
