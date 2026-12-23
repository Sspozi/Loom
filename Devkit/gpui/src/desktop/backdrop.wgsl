struct Params {
    bounds: vec4f,
    radii: vec4f,
    look: vec4f,
    pass_size: vec4f,
    tint: vec4f,
    tone: vec4f,
    darken: vec4f,
    levels: array<vec4f, 8>,
}

@group(0) @binding(0) var source: texture_2d<f32>;
@group(0) @binding(1) var<uniform> P: Params;
@group(0) @binding(2) var linear_sampler: sampler;

@vertex fn backdrop_vert(@builtin(vertex_index) i: u32) -> @builtin(position) vec4f {
    return vec4f(f32(i & 1u) * 4.0 - 1.0, 1.0 - f32(i >> 1u) * 4.0, 0.0, 1.0);
}

@fragment fn backdrop_shrink(@builtin(position) pos: vec4f) -> @location(0) vec4f {
    let step = P.pass_size.x;
    let taps = max(1, i32(step * 0.5 + 0.5));
    let part = step / f32(taps);
    let low = P.bounds.xy + 0.5;
    let high = P.bounds.xy + P.bounds.zw - 0.5;
    let start = P.bounds.xy + (pos.xy - 0.5) * step;
    let size = vec2f(textureDimensions(source));
    var sum = vec4f(0.0);
    for (var y = 0; y < taps; y++) {
        for (var x = 0; x < taps; x++) {
            let at = clamp(start + (vec2f(f32(x), f32(y)) + 0.5) * part, low, high);
            sum += textureSampleLevel(source, linear_sampler, at / size, 0.0);
        }
    }
    return sum / f32(taps * taps);
}

@fragment fn backdrop_blur(@builtin(position) pos: vec4f) -> @location(0) vec4f {
    let sigma = P.look.x / P.pass_size.x;
    let last = vec2i(textureDimensions(source)) - 1;
    let at = vec2i(pos.xy);
    let along = vec2i(P.pass_size.yz);
    let reach = i32(ceil(sigma * 3.0));
    var sum = textureLoad(source, at, 0);
    var total = 1.0;
    for (var i = 1; i <= reach; i++) {
        let weight = exp(-f32(i * i) / (2.0 * sigma * sigma));
        let before = textureLoad(source, clamp(at - along * i, vec2i(0), last), 0);
        let after = textureLoad(source, clamp(at + along * i, vec2i(0), last), 0);
        sum += (before + after) * weight;
        total += 2.0 * weight;
    }
    return sum / total;
}

fn cover(p: vec2f) -> f32 {
    let half_size = P.bounds.zw * 0.5;
    let q = p - P.bounds.xy - half_size;
    let radius = select(select(P.radii.w, P.radii.z, q.x > 0.0), select(P.radii.x, P.radii.y, q.x > 0.0), q.y < 0.0);
    let d = abs(q) - half_size + radius;
    return clamp(0.5 - (length(max(d, vec2f(0.0))) + min(max(d.x, d.y), 0.0) - radius), 0.0, 1.0);
}

fn level(p: vec2f) -> f32 {
    let edge = P.look.w;
    if (edge == 0.0) {
        return 1.0;
    }
    let y = p.y - P.bounds.y;
    let left = select(y, P.bounds.w - y, edge > 0.0);
    let t = clamp(1.0 - left / abs(edge), 0.0, 1.0) * 31.0;
    let i = min(u32(t), 30u);
    let low = P.levels[i / 4u][i % 4u];
    let high = P.levels[(i + 1u) / 4u][(i + 1u) % 4u];
    return mix(low, high, t - f32(i));
}

@fragment fn backdrop_frag(@builtin(position) pos: vec4f) -> @location(0) vec4f {
    let at = (pos.xy - P.bounds.xy) / P.pass_size.x / vec2f(textureDimensions(source));
    let below = textureSampleLevel(source, linear_sampler, at, 0.0);
    var color = below.rgb / max(below.a, 1e-6);
    color = mix(vec3f(dot(color, vec3f(0.2126, 0.7152, 0.0722))), color, P.look.y) + P.look.z;
    color = clamp(color, vec3f(0.0), vec3f(1.0));
    color = mix(color, P.tone.rgb, P.tone.a);
    color = mix(color, min(color, P.darken.rgb), P.darken.a);
    color = mix(color, P.tint.rgb, P.tint.a);
    return vec4f(color, 1.0) * (cover(pos.xy) * level(pos.xy) * P.pass_size.w);
}
