// Built-in fragment stage. Kind 0 = textured quad, 1 = ellipse/ring (analytic AA),
// 2 = rounded rect (SDF AA).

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
