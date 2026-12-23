
@group(0) @binding(2) var picture: texture_2d<f32>;
@group(0) @binding(3) var smooth_edges: sampler;

@fragment fn pattern_frag(@builtin(position) pos: vec4f) -> @location(0) vec4f {
    let tile = P.ats[0];
    let at = (pos.xy - tile.xy) / tile.zw;
    if (at.x < 0.0 || at.x >= P.ats[1].x || at.y < 0.0 || at.y >= 1.0) {
        return vec4f(0.0);
    }
    let texel = textureSampleLevel(picture, smooth_edges, vec2f(fract(at.x), at.y), 0.0);
    return blended(pos.xy, vec4f(texel.rgb / max(texel.a, 1e-6), texel.a * P.ats[1].y));
}
