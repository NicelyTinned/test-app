
// ---- engine-provided footer for custom shaders ----
@fragment
fn fs_custom(in: VOut) -> @location(0) vec4<f32> {
    let t = textureSample(tex, samp, in.uv);
    var f: Frag;
    f.uv = in.uv;
    f.local = in.local;
    f.color = in.color;
    f.pos = in.clip.xy / g.scale;
    f.size = abs(in.size);
    f.time = g.time;
    return effect(in.color * t, f);
}
