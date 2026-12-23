#include "loom_host.h"

#ifdef __ANDROID__
void loom_specks(LoomSpecks specks) {
    for (size_t i = 0; i < specks.length; i++) {
        LoomSpeck speck = specks.data[i];
        loom_quad(speck.x, speck.y, speck.w, speck.h, 0, 0, 0, 0, speck.color, 0, 0);
    }
}
void loom_shadow(float x, float y, float w, float h, float tl, float tr, float br, float bl, float dx, float dy, float blur, float spread, bool inset, uint32_t color) { }
void loom_cursor(uint32_t kind) { }
void loom_smooth_corners(bool on) { }
bool loom_group_begin(float x, float y, float w, float h, bool clears) { return false; }
void loom_group_next(void) { }
void loom_group_end(uint32_t kind, float opacity) { }
void loom_blend(uint32_t mode, bool linear) { }
bool loom_glass_supported(void) { return 0; }
bool loom_glass(LoomGlassProgram program) { return 0; }
LoomLabelMask loom_label_mask(const char *_Nonnull text, const char *_Nonnull family, float size, float weight, float scale, float x, float y, bool light) { return (LoomLabelMask){0}; }
bool loom_label_mask_read(LoomMaskBuffer pixels) { return 0; }
void loom_shader_argument(float x, float y, float z, float w) { }
bool loom_shader_paint(uint32_t kind, float time, float x, float y, float w, float h, float ix, float iy, float iw, float ih, float tl, float tr, float br, float bl, float opacity) { return 1; }
uint32_t loom_image_open(const char *_Nonnull path) { return 0; }
uint32_t loom_image_state(uint32_t id) { return 0; }
uint32_t loom_image_width(uint32_t id) { return 0; }
uint32_t loom_image_height(uint32_t id) { return 0; }
uint32_t loom_image_frame_count(uint32_t id) { return 0; }
double loom_image_frame_start(uint32_t id, uint32_t index) { return 0; }
double loom_image_duration(uint32_t id) { return 0; }
bool loom_image_read(uint32_t id, LoomMaskBuffer bgra) { return 0; }
uint32_t loom_image_from(LoomPixels bgra, uint32_t width) { return 0; }
bool loom_image_paint(uint32_t id, double time, float x, float y, float w, float h, float ix, float iy, float iw, float ih, float tl, float tr, float br, float bl, uint32_t tint, float opacity) { return 0; }
bool loom_image_blur(uint32_t id, double time, float x, float y, float w, float h, float ix, float iy, float iw, float ih, float vx, float vy, float vw, float vh, float tl, float tr, float br, float bl, float sigma, uint32_t tint, float opacity) { return 0; }
bool loom_pattern_paint(uint32_t id, uint32_t mode, bool linear, float x, float y, float w, float h, float tx, float ty, float tw, float th, uint32_t columns, float tl, float tr, float br, float bl, float opacity) { return 0; }
bool loom_backdrop(float x, float y, float w, float h, float tl, float tr, float br, float bl, LoomBackdrop look, LoomLevels levels) { return 0; }
void loom_blur_begin(void) { }
bool loom_blur_end(float sigma) { return 0; }
void loom_round_begin(void) { }
void loom_round_end(float x, float y, float w, float h, float tl, float tr, float br, float bl, bool smooth) { }
bool loom_fade_begin(void) { return 0; }
bool loom_fade_end(float opacity) { return 0; }
bool loom_mix_end(uint32_t mode, bool linear, float opacity) { return 0; }
void loom_shade_begin(void) { }
bool loom_shade_end(float dx, float dy, float sigma, uint32_t color) { return 0; }
bool loom_turn_begin(void) { return 0; }
void loom_turn_clip(float x, float y, float w, float h, float tl, float tr, float br, float bl) { }
bool loom_turn_end(float a, float b, float c, float d, float tx, float ty, float opacity) { return 0; }
void loom_reveal_begin(void) { }
bool loom_reveal_end(float w, float h, float radius, bool inverted, float a, float b, float c, float d, float x, float y) { return 0; }
void loom_bend_begin(void) { }
bool loom_bend_end(float height, float fade, float above, LoomBendValues geometry, LoomBendValues alphas) { return 0; }
void loom_effect_begin(float x, float y, float w, float h, float reach) { }
void loom_effect_pass(float across, float down, uint32_t flags, float x, float y, float w, float h) { }
bool loom_effect_end(uint32_t kind, float time, float x, float y, float w, float h, float across, float down, LoomBendValues starts, uint32_t columns) { return 0; }
bool loom_pixels_paint(LoomPixels bgra, uint32_t width, float x, float y, float w, float h, float ix, float iy, float iw, float ih, float tl, float tr, float br, float bl, float opacity) { return 0; }
bool loom_drawing_begin(uint32_t width, uint32_t height) { return 0; }
void loom_drawing_place(LoomMatrix matrix) { }
void loom_drawing_shade(LoomShade shade) { }
void loom_drawing_clip(bool even_odd) { }
void loom_drawing_open_group(float opacity, bool clipped) { }
void loom_drawing_close_group(void) { }
void loom_drawing_fill(uint32_t color, bool even_odd) { }
void loom_drawing_stroke(uint32_t color, LoomStroke stroke) { }
bool loom_drawing_end(uint64_t key, uint32_t tint) { return 0; }
bool loom_drawing_paint(uint64_t key, float x, float y, float w, float h, float ix, float iy, float iw, float ih, float tl, float tr, float br, float bl, float opacity) { return 0; }
void loom_host_field(uint32_t session, const char *_Nonnull text, bool secure, uint32_t anchor, uint32_t caret, uint32_t marked_start, uint32_t marked_end, float x, float y, float w, float h) { }
void loom_host_copy(const char *_Nonnull text) { }
void loom_host_open_url(const char *_Nonnull url) { }
bool loom_access_active(void) { return 0; }
void loom_access_node(uint64_t id, uint32_t part, LoomAccessNode node, const char *_Nonnull label, const char *_Nonnull value, const char *_Nonnull help) { }
void loom_access_action(const char *_Nonnull name) { }
#endif
