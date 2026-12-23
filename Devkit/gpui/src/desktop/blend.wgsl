struct Params {
    bounds: vec4f,
    radii: vec4f,
    look: vec4f,
    line: vec4f,
    ats: array<vec4f, 4>,
    colors: array<vec4f, 16>,
}

@group(0) @binding(0) var frame: texture_2d<f32>;
@group(0) @binding(1) var<uniform> P: Params;

@vertex fn blend_vert(@builtin(vertex_index) i: u32) -> @builtin(position) vec4f {
    return vec4f(f32(i & 1u) * 4.0 - 1.0, 1.0 - f32(i >> 1u) * 4.0, 0.0, 1.0);
}

fn stop_at(i: u32) -> f32 {
    return P.ats[i / 4u][i % 4u];
}

fn paint_at(p: vec2f) -> vec4f {
    let count = u32(P.look.z);
    if (count < 2u) {
        return P.colors[0];
    }
    let t = 0.5 + dot(p - P.bounds.xy - P.bounds.zw * 0.5, P.line.xy) / max(P.line.z, 1e-6);
    var color = P.colors[0];
    for (var i = 1u; i < count; i++) {
        let low = stop_at(i - 1u);
        let high = stop_at(i);
        if (t > low) {
            let along = select(1.0, clamp((t - low) / (high - low), 0.0, 1.0), high > low);
            color = mix(P.colors[i - 1u], P.colors[i], along);
        }
    }
    return color;
}

fn cover(p: vec2f) -> f32 {
    let half_size = P.bounds.zw * 0.5;
    let q = p - P.bounds.xy - half_size;
    let radius = select(select(P.radii.w, P.radii.z, q.x > 0.0), select(P.radii.x, P.radii.y, q.x > 0.0), q.y < 0.0);
    let d = abs(q) - half_size + radius;
    return clamp(0.5 - (length(max(d, vec2f(0.0))) + min(max(d.x, d.y), 0.0) - radius), 0.0, 1.0);
}

fn decode(c: vec3f) -> vec3f {
    return select(pow((c + 0.055) / 1.055, vec3f(2.4)), c / 12.92, c <= vec3f(0.04045));
}

fn encode(c: vec3f) -> vec3f {
    return select(1.055 * pow(max(c, vec3f(0.0)), vec3f(1.0 / 2.4)) - 0.055, c * 12.92, c <= vec3f(0.0031308));
}

fn luminance(c: vec3f) -> f32 {
    return dot(c, vec3f(0.3, 0.59, 0.11));
}

fn range(c: vec3f) -> f32 {
    return max(c.x, max(c.y, c.z)) - min(c.x, min(c.y, c.z));
}

fn with_luminance(c: vec3f, to: f32) -> vec3f {
    var out = c + to - luminance(c);
    let l = luminance(out);
    let low = min(out.x, min(out.y, out.z));
    let high = max(out.x, max(out.y, out.z));
    if (low < 0.0) {
        out = l + (out - l) * l / max(l - low, 1e-6);
    }
    if (high > 1.0) {
        out = l + (out - l) * (1.0 - l) / max(high - l, 1e-6);
    }
    return out;
}

fn with_saturation(c: vec3f, to: f32) -> vec3f {
    let low = min(c.x, min(c.y, c.z));
    return (c - low) * to / max(range(c), 1e-6);
}

fn hard(b: vec3f, s: vec3f) -> vec3f {
    return select(1.0 - 2.0 * (1.0 - b) * (1.0 - s), 2.0 * b * s, s <= vec3f(0.5));
}

fn soft(b: vec3f, s: vec3f, image: bool) -> vec3f {
    if (!image) {
        return (1.0 - 2.0 * s) * b * b + 2.0 * b * s;
    }
    let curve = select(sqrt(b), ((16.0 * b - 12.0) * b + 4.0) * b, b <= vec3f(0.25));
    return select(b + (2.0 * s - 1.0) * (curve - b), b - (1.0 - 2.0 * s) * b * (1.0 - b), s <= vec3f(0.5));
}

fn mixed(mode: u32, b: vec3f, s: vec3f, image: bool) -> vec3f {
    let tiny = vec3f(1e-6);
    switch mode {
        case 1u: { return b * s; }
        case 2u: { return b + s - b * s; }
        case 3u: { return hard(s, b); }
        case 4u: { return min(b, s); }
        case 5u: { return max(b, s); }
        case 6u: { return select(min(vec3f(1.0), b / max(1.0 - s, tiny)), vec3f(0.0), b <= vec3f(0.0)); }
        case 7u: { return select(1.0 - (1.0 - b) / max(s, tiny), vec3f(1.0), b >= vec3f(1.0)); }
        case 8u: { return soft(b, s, image); }
        case 9u: { return hard(b, s); }
        case 10u: { return abs(b - s); }
        case 11u: { return b + s - 2.0 * b * s; }
        case 12u: { return with_luminance(with_saturation(s, range(b)), luminance(b)); }
        case 13u: { return with_luminance(with_saturation(b, range(s)), luminance(b)); }
        case 14u: { return with_luminance(s, luminance(b)); }
        case 15u: { return with_luminance(b, luminance(s)); }
        case 16u: { return b + s - 1.0; }
        case 17u: { return b + s; }
        case 18u: { return select(max(vec3f(0.0), s - b), max(vec3f(0.0), b - s), image); }
        case 19u: { return select(s / max(b, tiny), b / max(s, tiny), image); }
        default: { return s; }
    }
}

fn blended(pos: vec2f, color: vec4f) -> vec4f {
    return over(textureLoad(frame, vec2i(pos), 0), color, cover(pos));
}

fn over(below: vec4f, color: vec4f, area: f32) -> vec4f {
    let mode = u32(P.look.x);
    let image = P.look.y > 0.5;
    var base = clamp(below.rgb / max(below.a, 1e-6), vec3f(0.0), vec3f(1.0));
    var top = clamp(color.rgb, vec3f(0.0), vec3f(1.0));
    let opaque_base = below.a > 0.999;
    if (image) {
        base = decode(base);
        top = decode(top);
    }
    var out = mixed(mode, base, top, image);
    if (image) {
        let limit = select(vec3f(-1e6), vec3f(0.0), mode == 7u || mode == 16u);
        out = clamp(out, limit, vec3f(1.0));
    }
    if (mode == 16u && !image) {
        out = base + color.a * (top - 1.0);
    } else if (mode == 17u && !image) {
        out = base + color.a * top;
    } else if (opaque_base) {
        out = mix(base, out, color.a);
    }
    if (image) {
        out = encode(clamp(out, vec3f(0.0), vec3f(1.0)));
        top = encode(top);
    }
    out = clamp(out, vec3f(0.0), vec3f(1.0));
    if (opaque_base) {
        return vec4f(out, 1.0) * area;
    }
    return vec4f(top * (1.0 - below.a) + out * below.a, 1.0) * (color.a * area);
}

@fragment fn blend_frag(@builtin(position) pos: vec4f) -> @location(0) vec4f {
    return blended(pos.xy, paint_at(pos.xy));
}
