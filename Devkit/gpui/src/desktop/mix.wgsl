@group(0) @binding(2) var behind: texture_2d<f32>;

@fragment fn mix_frag(@builtin(position) pos: vec4f) -> @location(0) vec4f {
    let below = textureLoad(behind, vec2i(pos.xy - P.bounds.xy), 0);
    let drawn = textureLoad(frame, vec2i(pos.xy), 0);
    if (drawn.a <= 0.0) {
        return below;
    }
    let top = over(below, vec4f(drawn.rgb / drawn.a, drawn.a * P.look.w), 1.0);
    return top + below * (1.0 - top.a);
}
