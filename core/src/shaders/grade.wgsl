// Single-pass OpenCam v2 WGSL compute shader: geometry, color grading, sharpen, vignette,
// focus peaking, and overexposure zebra. Runs natively on Vulkan, Metal, and DX12.

struct Uniforms {
    dims: vec4<u32>,       // (in_w, in_h, out_w, out_h)
    grade_a: vec4<f32>,    // (exposure, contrast, saturation, warmth)
    grade_b: vec4<f32>,    // (tint, sharpen, vignette, distortion)
    scopes: vec4<f32>,     // (peaking, zebra, mirror, rotation_turns)
}

@group(0) @binding(0) var<storage, read> src: array<u32>;
@group(0) @binding(1) var<storage, read_write> dst: array<u32>;
@group(0) @binding(2) var<uniform> u: Uniforms;

fn load_px(x: i32, y: i32) -> vec4<f32> {
    let w = i32(u.dims.x);
    let h = i32(u.dims.y);
    let cx = clamp(x, 0, w - 1);
    let cy = clamp(y, 0, h - 1);
    return unpack4x8unorm(src[u32(cy * w + cx)]);
}

fn sample_bilinear(uv: vec2<f32>) -> vec4<f32> {
    let fx = uv.x * f32(u.dims.x) - 0.5;
    let fy = uv.y * f32(u.dims.y) - 0.5;
    let x0 = i32(floor(fx));
    let y0 = i32(floor(fy));
    let tx = fx - f32(x0);
    let ty = fy - f32(y0);
    let c00 = load_px(x0, y0);
    let c10 = load_px(x0 + 1, y0);
    let c01 = load_px(x0, y0 + 1);
    let c11 = load_px(x0 + 1, y0 + 1);
    return mix(mix(c00, c10, tx), mix(c01, c11, tx), ty);
}

fn luma(c: vec3<f32>) -> f32 {
    return dot(c, vec3<f32>(0.2126, 0.7152, 0.0722));
}

@compute @workgroup_size(8, 8, 1)
fn main(@builtin(global_invocation_id) gid: vec3<u32>) {
    let out_w = u.dims.z;
    let out_h = u.dims.w;
    if gid.x >= out_w || gid.y >= out_h {
        return;
    }

    var uv = (vec2<f32>(f32(gid.x) + 0.5, f32(gid.y) + 0.5)) / vec2<f32>(f32(out_w), f32(out_h));

    // Mirror before rotation for intuitive self-view framing.
    if u.scopes.z > 0.5 {
        uv.x = 1.0 - uv.x;
    }

    // Quarter-turn clockwise rotation.
    let rot = i32(round(u.scopes.w)) & 3;
    if rot == 1 {
        uv = vec2<f32>(uv.y, 1.0 - uv.x);
    } else if rot == 2 {
        uv = vec2<f32>(1.0 - uv.x, 1.0 - uv.y);
    } else if rot == 3 {
        uv = vec2<f32>(1.0 - uv.y, uv.x);
    }

    // Radial barrel / pincushion lens distortion.
    let k = u.grade_b.w;
    if abs(k) > 0.001 {
        let centered = uv - vec2<f32>(0.5, 0.5);
        let r2 = dot(centered, centered);
        uv = vec2<f32>(0.5, 0.5) + centered * (1.0 + k * r2);
    }

    if uv.x < 0.0 || uv.x > 1.0 || uv.y < 0.0 || uv.y > 1.0 {
        dst[gid.y * out_w + gid.x] = pack4x8unorm(vec4<f32>(0.02, 0.02, 0.02, 1.0));
        return;
    }

    var rgba = sample_bilinear(uv);
    var rgb = rgba.rgb;

    // Unsharp mask (5-tap cross) when sharpen > 0 or focus peaking is active.
    let sharpen = u.grade_b.y;
    let peaking = u.scopes.x;
    var edge = 0.0;
    if sharpen > 0.001 || peaking > 0.001 {
        let step = vec2<f32>(1.0 / f32(u.dims.x), 1.0 / f32(u.dims.y));
        let blur = (
            sample_bilinear(uv + vec2<f32>(step.x, 0.0)).rgb +
            sample_bilinear(uv - vec2<f32>(step.x, 0.0)).rgb +
            sample_bilinear(uv + vec2<f32>(0.0, step.y)).rgb +
            sample_bilinear(uv - vec2<f32>(0.0, step.y)).rgb
        ) * 0.25;
        let detail = rgb - blur;
        rgb = rgb + detail * (sharpen * 1.4);
        edge = abs(luma(detail)) * 6.0;
    }

    // Exposure (EV stops).
    rgb = rgb * exp2(u.grade_a.x);

    // Warmth & tint white-balance offsets.
    let warmth = u.grade_a.w * 0.14;
    let tint = u.grade_b.x * 0.10;
    rgb = vec3<f32>(
        rgb.r * (1.0 + warmth),
        rgb.g * (1.0 - tint),
        rgb.b * (1.0 - warmth + tint * 0.5),
    );

    // Contrast around perceptual midpoint.
    rgb = (rgb - vec3<f32>(0.5)) * u.grade_a.y + vec3<f32>(0.5);

    // Saturation.
    let y = luma(rgb);
    rgb = mix(vec3<f32>(y), rgb, u.grade_a.z);

    // Smooth radial vignette.
    let vig = u.grade_b.z;
    if vig > 0.001 {
        let d = distance(uv, vec2<f32>(0.5, 0.5)) * 1.4142;
        let falloff = clamp(1.0 - vig * d * d * 0.85, 0.15, 1.0);
        rgb = rgb * falloff;
    }

    rgb = clamp(rgb, vec3<f32>(0.0), vec3<f32>(1.0));

    // Focus peaking overlay (crisp cyan-mint edge highlight).
    if peaking > 0.001 && edge > (0.36 - peaking * 0.18) {
        rgb = mix(rgb, vec3<f32>(0.22, 0.96, 0.78), clamp(edge, 0.0, 0.85));
    }

    // Overexposure zebra diagonal stripes.
    let zebra = u.scopes.y;
    if zebra > 0.01 && luma(rgb) >= zebra {
        let stripe = ((gid.x + gid.y) / 6u) & 1u;
        if stripe == 0u {
            rgb = mix(rgb, vec3<f32>(1.0, 0.28, 0.22), 0.7);
        }
    }

    dst[gid.y * out_w + gid.x] = pack4x8unorm(vec4<f32>(rgb, 1.0));
}
