struct Params {
    across: vec4f,
    down: vec4f,
    clips: array<vec4f, 8>,
}

@group(0) @binding(0) var<uniform> P: Params;
@group(0) @binding(1) var picture: texture_2d<f32>;
@group(0) @binding(2) var linear_sampler: sampler;

@vertex fn turn_vert(@builtin(vertex_index) i: u32) -> @builtin(position) vec4f {
    return vec4f(f32(i & 1u) * 4.0 - 1.0, 1.0 - f32(i >> 1u) * 4.0, 0.0, 1.0);
}

fn inside(p: vec2f, area: vec4f, radii: vec4f) -> f32 {
    let from_middle = p - (area.xy + area.zw) * 0.5;
    let sides = select(radii.xw, radii.yz, from_middle.x > 0.0);
    let radius = select(sides.x, sides.y, from_middle.y > 0.0);
    let q = abs(from_middle) - (area.zw - area.xy) * 0.5 + radius;
    return saturate(0.5 + radius - min(max(q.x, q.y), 0.0) - length(max(q, vec2f(0.0))));
}

@fragment fn turn_frag(@builtin(position) pos: vec4f) -> @location(0) vec4f {
    let p = vec3f(pos.xy, 1.0);
    let at = vec2f(dot(P.across.xyz, p), dot(P.down.xyz, p));
    if (any(at < vec2f(0.0)) || any(at > vec2f(1.0))) {
        return vec4f(0.0);
    }
    var shown = P.down.w;
    for (var i = 0u; i < u32(P.across.w); i++) {
        shown *= inside(pos.xy, P.clips[2u * i], P.clips[2u * i + 1u]);
    }
    return shown * textureSampleLevel(picture, linear_sampler, at, 0.0);
}
