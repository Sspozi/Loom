#ifndef LOOM_HOST_H
#define LOOM_HOST_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __ANDROID__
void loom_android_log(const char *_Nonnull text);
void loom_android_ime_state(uint64_t session, uint32_t flags, int32_t limit, const char *_Nonnull text, int32_t sel_start, int32_t sel_end, int32_t comp_start, int32_t comp_end, uint64_t commits, uint64_t ack_seq, bool restart);
uint32_t loom_android_ime_text_len(void);
uint8_t loom_android_ime_text_byte(uint32_t index);
#endif

typedef struct {
    float x, y, w, h;
    bool found;
} LoomHostRect;

typedef struct {
    float x, y, w, h;
    uint32_t role, flags;
    double value, low, high;
} LoomAccessNode;

typedef struct {
    uint32_t start, length;
    float advance;
    bool rtl;
} LoomTextCluster;
typedef struct {
    float ascent, descent, cap_height;
} LoomTextFace;
typedef struct {
    float left, right, gap;
} LoomTextExtent;
uint32_t loom_text_shape(const char *_Nonnull text, const char *_Nonnull family, float size, float weight, uint32_t flags, float kern);
LoomTextCluster loom_text_cluster(uint32_t index);
uint32_t loom_text_breaks(const char *_Nonnull text);
uint32_t loom_text_break(uint32_t index);
void loom_text_features(uint32_t set, const char *_Nonnull tags);
LoomTextFace loom_text_face(const char *_Nonnull family, float size, float weight, uint32_t flags);
typedef struct {
    float left, right;
    uint32_t start, glyphs;
    bool backwards;
} LoomTextGlyph;
void loom_text_begin(void);
void loom_text_span(const char *_Nonnull text, const char *_Nonnull family, float size, float weight, uint32_t flags, uint32_t color, float gap, float kern);
void loom_text_attachment(const char *_Nonnull text, float size, float width, float gap);
void loom_text_base(const char *_Nonnull family, float size, float weight, uint32_t flags, uint32_t color);
void loom_text_line(uint32_t start, uint32_t end, bool truncated, uint32_t head, uint32_t tail);
uint32_t loom_text_end(void);
void loom_text_free(uint32_t id);
float loom_text_ascent(uint32_t id);
float loom_text_descent(uint32_t id);
float loom_text_line_width(uint32_t id, uint32_t line);
float loom_text_x(uint32_t id, uint32_t line, uint32_t byte);
LoomTextExtent loom_text_extent(uint32_t id, uint32_t line, uint32_t start, uint32_t end);
LoomTextGlyph loom_text_glyph(uint32_t id, uint32_t line, uint32_t byte);
uint32_t loom_text_byte(uint32_t id, uint32_t line, float x);
typedef struct {
    uint32_t id;
    uint32_t count;
} LoomTextPiece;

typedef struct {
    uint32_t line;
    float left;
    float right;
} LoomTextPass;

LoomTextPiece loom_text_piece(uint32_t id, uint32_t start, uint32_t end, bool token);
LoomTextPass loom_text_pass(uint32_t id, uint32_t index);
bool loom_text_right_to_left(uint32_t id, uint32_t line);
uint32_t loom_text_extents(uint32_t id, uint32_t line, uint32_t from, uint32_t to);
float loom_text_extent_edge(uint32_t id, uint32_t line, uint32_t from, uint32_t to, uint32_t index, bool end);
void loom_text_paint(uint32_t id, uint32_t line, float x, float baseline, float scale, float opacity, bool tinted, uint32_t color);

void loom_clip_push(float x, float y, float w, float h);
void loom_clip_pop(void);
void loom_smooth_corners(bool on);
bool loom_group_begin(float x, float y, float w, float h, bool clears);
void loom_group_next(void);
void loom_group_end(uint32_t kind, float opacity);
void loom_gradient(float angle);
void loom_gradient_stop(float at, uint32_t color);
#ifndef __ANDROID__
typedef struct {
    float cx, cy;
    float a, b, c, d, tx, ty;
    float width, height;
    float tl, tr, br, bl;
    float clip_tl, clip_tr, clip_br, clip_bl;
    bool transformed;
} LoomConic;
bool loom_conic(float x, float y, float w, float h, LoomConic fill);
#endif
void loom_blend(uint32_t mode, bool linear);
typedef struct { float x, y, w, h; uint32_t color; } LoomSpeck;
typedef struct { const LoomSpeck *_Nonnull data; size_t length; } LoomSpecks;
void loom_specks(LoomSpecks specks);
static inline void loom_specks_paint(const LoomSpeck *_Nonnull specks, size_t count) {
    loom_specks((LoomSpecks){specks, count});
}
void loom_quad(float x, float y, float w, float h, float tl, float tr, float br, float bl, uint32_t color, float border, uint32_t border_color);
void loom_shadow(float x, float y, float w, float h, float tl, float tr, float br, float bl, float dx, float dy, float blur, float spread, bool inset, uint32_t color);
void loom_path_begin(void);
void loom_path_move(float x, float y);
void loom_path_line(float x, float y);
void loom_path_cubic(float ax, float ay, float bx, float by, float x, float y);
void loom_path_close(void);
void loom_path_dash(float length);
void loom_path_fill(uint32_t color, bool even_odd);
void loom_path_stroke(uint32_t color, float width, uint32_t cap, uint32_t join);
typedef struct { float a, b, c, d, tx, ty; } LoomMatrix;
typedef struct {
    LoomMatrix matrix;
    float from_x, from_y, from_radius, to_x, to_y, to_radius;
    uint32_t spread;
    bool radial;
} LoomShade;
typedef struct { float width, miter, offset; uint32_t cap, join; } LoomStroke;
bool loom_drawing_begin(uint32_t width, uint32_t height);
void loom_drawing_place(LoomMatrix matrix);
void loom_drawing_shade(LoomShade shade);
void loom_drawing_clip(bool even_odd);
void loom_drawing_open_group(float opacity, bool clipped);
void loom_drawing_close_group(void);
void loom_drawing_fill(uint32_t color, bool even_odd);
void loom_drawing_stroke(uint32_t color, LoomStroke stroke);
bool loom_drawing_end(uint64_t key, uint32_t tint);
bool loom_drawing_paint(uint64_t key, float x, float y, float w, float h, float ix, float iy, float iw, float ih, float tl, float tr, float br, float bl, float opacity);
void loom_cursor(uint32_t kind);
void loom_cursor_ask(uint32_t kind);
void loom_cursor_hold(uint32_t kind);
void loom_cursor_release(void);
void loom_cursor_visible(bool visible);
enum {
    LOOM_CURSOR_ARROW = 0,
    LOOM_CURSOR_POINTING_HAND,
    LOOM_CURSOR_I_BEAM,
    LOOM_CURSOR_RESIZE_LEFT_RIGHT,
    LOOM_CURSOR_RESIZE_UP_DOWN,
    LOOM_CURSOR_OPEN_HAND,
    LOOM_CURSOR_CLOSED_HAND,
    LOOM_CURSOR_CROSSHAIR,
    LOOM_CURSOR_NOT_ALLOWED,
    LOOM_CURSOR_DRAG_COPY,
    LOOM_CURSOR_CONTEXTUAL_MENU,
    LOOM_CURSOR_RESIZE_NWSE,
    LOOM_CURSOR_RESIZE_NESW,
    LOOM_CURSOR_RESIZE_LEFT,
    LOOM_CURSOR_RESIZE_RIGHT,
    LOOM_CURSOR_RESIZE_UP,
    LOOM_CURSOR_RESIZE_DOWN,
    LOOM_CURSOR_I_BEAM_VERTICAL,
    LOOM_CURSOR_DRAG_LINK,
};

typedef struct { const uint8_t *_Nonnull data; size_t length; } LoomGlassProgram;
typedef struct { uint8_t *_Nonnull data; size_t length; } LoomMaskBuffer;
typedef struct {
    int32_t x, y;
    uint32_t width, height;
    float advance;
} LoomLabelMask;
bool loom_glass_supported(void);
bool loom_glass(LoomGlassProgram program);
LoomLabelMask loom_label_mask(const char *_Nonnull text, const char *_Nonnull family, float size, float weight, float scale, float x, float y, bool light);
bool loom_label_mask_read(LoomMaskBuffer pixels);
static inline bool loom_glass_paint(const uint8_t *_Nonnull data, size_t length) {
    return length >= 32 && loom_glass((LoomGlassProgram){data, length});
}
static inline bool loom_label_mask_copy(uint8_t *_Nonnull data, size_t length) {
    return length > 0 && loom_label_mask_read((LoomMaskBuffer){data, length});
}

void loom_shader_argument(float x, float y, float z, float w);
bool loom_shader_paint(uint32_t kind, float time, float x, float y, float w, float h, float ix, float iy, float iw, float ih, float tl, float tr, float br, float bl, float opacity);

uint32_t loom_image_open(const char *_Nonnull path);
typedef struct { const uint8_t *_Nonnull data; size_t length; } LoomImageBytes;
typedef struct { uint32_t id; uint64_t ticket; } LoomLottieImage;
size_t loom_image_lottie_limit(void);
LoomLottieImage loom_image_open_lottie(LoomImageBytes json);
bool loom_image_lottie_exists(LoomLottieImage image);
void loom_image_close_lottie(LoomLottieImage image);
static inline LoomLottieImage loom_image_load_lottie(const uint8_t *_Nonnull data, size_t length) {
    if (length == 0) return (LoomLottieImage){0, 0};
    return loom_image_open_lottie((LoomImageBytes){data, length});
}
uint32_t loom_image_create(void);
bool loom_image_push(uint32_t id, uint32_t width, uint32_t height, LoomImageBytes rgba);
static inline bool loom_image_show(uint32_t id, uint32_t width, uint32_t height, const uint8_t *_Nonnull rgba, size_t length) {
    return loom_image_push(id, width, height, (LoomImageBytes){rgba, length});
}
void loom_image_close(uint32_t id);
uint32_t loom_image_state(uint32_t id);
uint32_t loom_image_width(uint32_t id);
uint32_t loom_image_height(uint32_t id);
double loom_image_frame_start(uint32_t id, uint32_t index);
double loom_image_duration(uint32_t id);
uint32_t loom_image_frame_count(uint32_t id);
bool loom_image_read(uint32_t id, LoomMaskBuffer bgra);
static inline bool loom_image_copy(uint32_t id, uint8_t *_Nonnull data, size_t length) {
    return length > 0 && loom_image_read(id, (LoomMaskBuffer){data, length});
}
bool loom_image_paint(uint32_t id, double time, float x, float y, float w, float h, float ix, float iy, float iw, float ih, float tl, float tr, float br, float bl, uint32_t tint, float opacity);
bool loom_image_blur(uint32_t id, double time, float x, float y, float w, float h, float ix, float iy, float iw, float ih, float vx, float vy, float vw, float vh, float tl, float tr, float br, float bl, float sigma, uint32_t tint, float opacity);
typedef struct { const uint8_t *_Nonnull data; size_t length; } LoomPixels;
uint32_t loom_image_from(LoomPixels bgra, uint32_t width);
uint32_t loom_image_lottie_sample(LoomLottieImage image, LoomPixels bgra, uint32_t width);
static inline uint32_t loom_image_lottie_sample_made(LoomLottieImage image, const uint8_t *_Nonnull data, size_t length, uint32_t width) {
    return length > 0 ? loom_image_lottie_sample(image, (LoomPixels){data, length}, width) : 0;
}
static inline uint32_t loom_image_made(const uint8_t *_Nonnull data, size_t length, uint32_t width) {
    return length > 0 ? loom_image_from((LoomPixels){data, length}, width) : 0;
}
bool loom_pattern_paint(uint32_t id, uint32_t mode, bool linear, float x, float y, float w, float h, float tx, float ty, float tw, float th, uint32_t columns, float tl, float tr, float br, float bl, float opacity);
typedef struct { float blur, saturation, brightness, edge, opacity; uint32_t tone, darken, tint; } LoomBackdrop;
typedef struct { const float *_Nonnull data; size_t length; } LoomLevels;
bool loom_backdrop(float x, float y, float w, float h, float tl, float tr, float br, float bl, LoomBackdrop look, LoomLevels levels);
static inline bool loom_backdrop_paint(float x, float y, float w, float h, float tl, float tr, float br, float bl, LoomBackdrop look, const float *_Nonnull levels, size_t count) {
    return loom_backdrop(x, y, w, h, tl, tr, br, bl, look, (LoomLevels){levels, count});
}
void loom_blur_begin(void);
bool loom_blur_end(float sigma);
void loom_round_begin(void);
void loom_round_end(float x, float y, float w, float h, float tl, float tr, float br, float bl, bool smooth);
bool loom_fade_begin(void);
bool loom_fade_end(float opacity);
bool loom_mix_end(uint32_t mode, bool linear, float opacity);
void loom_shade_begin(void);
bool loom_shade_end(float dx, float dy, float sigma, uint32_t color);
bool loom_turn_begin(void);
void loom_turn_clip(float x, float y, float w, float h, float tl, float tr, float br, float bl);
bool loom_turn_end(float a, float b, float c, float d, float tx, float ty, float opacity);
typedef struct { const float *_Nonnull data; size_t length; } LoomBendValues;
void loom_reveal_begin(void);
bool loom_reveal_end(float w, float h, float radius, bool inverted, float a, float b, float c, float d, float x, float y);
void loom_bend_begin(void);
bool loom_bend_end(float height, float fade, float above, LoomBendValues geometry, LoomBendValues alphas);
static inline bool loom_bend_finish(float height, float fade, float above, const float *_Nonnull geometry, size_t count, const float *_Nonnull alphas, size_t stops) {
    return loom_bend_end(height, fade, above, (LoomBendValues){geometry, count}, (LoomBendValues){alphas, stops});
}
void loom_effect_begin(float x, float y, float w, float h, float reach);
void loom_effect_pass(float across, float down, uint32_t flags, float x, float y, float w, float h);
bool loom_effect_end(uint32_t kind, float time, float x, float y, float w, float h, float across, float down, LoomBendValues starts, uint32_t columns);
static inline bool loom_effect_finish(uint32_t kind, float time, float x, float y, float w, float h, float across, float down, const float *_Nonnull starts, size_t count, uint32_t columns) {
    return loom_effect_end(kind, time, x, y, w, h, across, down, (LoomBendValues){starts, count}, columns);
}
bool loom_pixels_paint(LoomPixels bgra, uint32_t width, float x, float y, float w, float h, float ix, float iy, float iw, float ih, float tl, float tr, float br, float bl, float opacity);
static inline bool loom_pixels_draw(const uint8_t *_Nonnull data, size_t length, uint32_t width, float x, float y, float w, float h, float ix, float iy, float iw, float ih, float tl, float tr, float br, float bl, float opacity) {
    return length > 0 && loom_pixels_paint((LoomPixels){data, length}, width, x, y, w, h, ix, iy, iw, ih, tl, tr, br, bl, opacity);
}

bool loom_host_run(const char *_Nonnull title, float width, float height,
                   void (*_Nonnull frame)(float width, float height, float scale, double time),
                   void (*_Nonnull mouse)(uint32_t kind, float x, float y, uint32_t button, uint32_t clicks, uint32_t modifiers),
                   void (*_Nonnull scroll)(float x, float y, float dx, float dy, bool precise),
                   void (*_Nonnull key)(uint32_t kind, uint32_t code, uint32_t modifiers));
void loom_host_identify(const char *_Nonnull id);
void loom_host_title(const char *_Nonnull text);
bool loom_host_capture(const char *_Nonnull path, float width, float height, float scale,
                       void (*_Nonnull frame)(float width, float height, float scale, double time),
                       void (*_Nonnull mouse)(uint32_t kind, float x, float y, uint32_t button, uint32_t clicks, uint32_t modifiers),
                       void (*_Nonnull scroll)(float x, float y, float dx, float dy, bool precise),
                       void (*_Nonnull key)(uint32_t kind, uint32_t code, uint32_t modifiers),
                       bool (*_Nonnull step)(uint32_t index));
void loom_host_text_input(void (*_Nonnull edit)(uint32_t kind, uint32_t session, uint32_t start, uint32_t end, const char *_Nonnull text, uint32_t selected_start, uint32_t selected_end),
                          LoomHostRect (*_Nonnull rect)(uint32_t session, uint32_t start, uint32_t end),
                          uint32_t (*_Nonnull index)(uint32_t session, float x, float y));
void loom_host_field(uint32_t session, const char *_Nonnull text, bool secure, uint32_t anchor, uint32_t caret, uint32_t marked_start, uint32_t marked_end, float x, float y, float w, float h);
void loom_host_send_text(uint32_t kind, const char *_Nonnull text, uint32_t start, uint32_t end);
void loom_host_on_tick(double (*_Nonnull tick)(void));
void loom_host_cut(uint32_t x, uint32_t y, uint32_t width, uint32_t height);
void loom_host_send_mouse(uint32_t kind, float x, float y, bool secondary, uint32_t clicks);
void loom_host_send_scroll(float x, float y, float dx, float dy);
void loom_host_send_swipe(float x, float y, float dx);
void loom_host_send_pinch(float x, float y, float scale);
void loom_host_send_files(float x, float y, const char *_Nonnull paths, bool released);
bool loom_host_send_key(const char *_Nonnull text, bool typed);
void loom_host_access(void (*_Nonnull perform)(uint64_t id, uint32_t part, uint32_t action, double value, const char *_Nonnull text));
bool loom_access_active(void);
void loom_access_node(uint64_t id, uint32_t part, LoomAccessNode node, const char *_Nonnull label, const char *_Nonnull value, const char *_Nonnull help);
void loom_access_action(const char *_Nonnull name);
void loom_host_redraw(void);
bool loom_host_active(void);
void loom_host_presence(void (*_Nonnull changed)(bool active, bool visible));
void loom_host_activate(void);
void loom_host_hide(void);
void loom_host_attention(void);
void loom_host_wake(double seconds);
void loom_host_pace(double seconds);
void loom_host_shield(bool wanted);
#if defined(_WIN32) || (defined(__linux__) && !defined(__ANDROID__))
typedef struct { const float *_Nonnull data; size_t length; } LoomAudioSamples;
bool loom_audio_start(void (*_Nonnull fill)(uint32_t frames), void (*_Nonnull lost)(void));
void loom_audio_pause(void);
bool loom_audio_playing(void);
void loom_audio_push(LoomAudioSamples samples);
static inline void loom_audio_queue(const float *_Nonnull data, size_t length) {
    if (length > 0) { loom_audio_push((LoomAudioSamples){data, length}); }
}
typedef struct { const uint8_t *_Nonnull ptr; size_t len; } LoomSoundBytes;
bool loom_sound_audible(void);
uint32_t loom_sound_play(LoomSoundBytes bytes, float volume);
void loom_sound_volume(uint32_t id, float volume);
void loom_sound_stop(uint32_t id);
static inline uint32_t loom_play_bytes(const uint8_t *_Nonnull data, size_t length, float volume) {
    return loom_sound_play((LoomSoundBytes){data, length}, volume);
}
#endif

void loom_host_attend(void (*_Nonnull work)(void));
void loom_host_signal(void);
#ifdef _WIN32
#include <stddef.h>
typedef struct { uint8_t *_Nonnull data; size_t length; } LoomClipboardBuffer;
typedef struct { const uint8_t *_Nonnull data; size_t length; } LoomClipboardBytes;
typedef struct {
    int32_t left, top, right, bottom;
    int32_t work_left, work_top, work_right, work_bottom;
    uint32_t dpi, refresh;
    bool primary, active;
} LoomDisplay;
typedef struct {
    int32_t status, kind;
    double rate;
    int64_t position, end, minimum_seek, maximum_seek;
    bool next, previous;
} LoomTransport;
typedef struct { uint32_t connectivity, cost; bool known; } LoomNetwork;
typedef struct {
    uint32_t failure;
    double latitude, longitude, accuracy, altitude, altitude_accuracy, heading, speed;
    int64_t time;
} LoomPlace;
typedef struct { uint32_t accent; bool dark, animations, transparency, known; } LoomAppearance;
typedef struct {
    uint64_t handle;
    uint32_t process;
    bool enabled, visible, cloaked, tool, top_level, minimized, last_active;
} LoomProcessWindow;
bool loom_notify_icon_connect(void (*_Nonnull event)(uint32_t kind, uint32_t id, uint32_t code));
void loom_notify_icon_icon(const char *_Nonnull name);
void loom_notify_icon_tooltip(const char *_Nonnull text);
void loom_notify_icon_item(uint32_t depth, uint32_t command, uint32_t flags, const char *_Nonnull title);
bool loom_notify_icon_add(uint32_t id);
bool loom_notify_icon_modify(uint32_t id);
void loom_notify_icon_remove(uint32_t id);
bool loom_taskbar_badge(const char *_Nonnull text, const char *_Nonnull description);
void loom_taskbar_flash(uint32_t times);
void loom_workspace_observe(void (*_Nonnull sleeping)(bool sleeping));
bool loom_workspace_reveal(const char *_Nonnull folder, const char *_Nonnull paths);
bool loom_workspace_open(const char *_Nonnull path);
bool loom_workspace_visit(const char *_Nonnull link, const char *_Nonnull program);
void loom_workspace_program(const char *_Nonnull scheme, void (*_Nonnull found)(const char *_Nonnull program));
bool loom_workspace_recycle(uint32_t id, const char *_Nonnull paths, void (*_Nonnull event)(uint32_t id, uint32_t kind, const char *_Nonnull text));
void loom_input_observe(void (*_Nonnull received)(void));
int64_t loom_idle_last_input(void);
uint64_t loom_idle_ticks(void);
void loom_displays_observe(void (*_Nonnull changed)(void));
void loom_displays_list(void (*_Nonnull display)(const char *_Nonnull path, LoomDisplay display));
bool loom_dialog_show(uint32_t id, bool save, uint64_t owner, uint32_t options, const char *_Nonnull title, const char *_Nonnull button,
                      const char *_Nonnull folder, const char *_Nonnull name, const char *_Nonnull extension, const char *_Nonnull filters,
                      void (*_Nonnull event)(uint32_t id, uint32_t kind, const char *_Nonnull text));
void loom_dialog_cancel(uint32_t id);
void loom_transport_observe(void (*_Nonnull event)(uint32_t kind, int64_t value));
bool loom_transport_show(LoomTransport state, uint32_t changes, const char *_Nonnull title, const char *_Nonnull artist);
void loom_transport_clear(void);
LoomNetwork loom_network_state(void);
void loom_network_observe(void (*_Nonnull changed)(void));
int32_t loom_capability_access(const char *_Nonnull name);
void loom_capability_request(uint32_t id, const char *_Nonnull name, void (*_Nonnull reply)(uint32_t id, int32_t status));
void loom_location_access(uint32_t id, void (*_Nonnull reply)(uint32_t id, int32_t status));
void loom_location_find(uint32_t id, uint32_t meters, int64_t age, int64_t timeout, void (*_Nonnull reply)(uint32_t id, LoomPlace place));
void loom_location_cancel(uint32_t id);
int64_t loom_process_start(uint32_t process);
void loom_process_name(uint32_t process, void (*_Nonnull found)(const char *_Nonnull name));
uint32_t loom_process_windows(uint32_t process);
LoomProcessWindow loom_process_window(uint32_t index);
LoomProcessWindow loom_process_foreground(void);
void loom_process_frame_title(uint64_t window, void (*_Nonnull found)(const char *_Nonnull title));
bool loom_process_restore(uint64_t window);
bool loom_process_focus(uint64_t window);
int64_t loom_protection_run(bool opens, LoomClipboardBytes data, LoomClipboardBytes entropy);
bool loom_protection_take(LoomClipboardBuffer bytes);
LoomAppearance loom_appearance_state(void);
void loom_appearance_observe(void (*_Nonnull changed)(void));
void loom_sound_beep(void);
bool loom_toasts_connect(const char *_Nonnull app, const char *_Nonnull name, const char *_Nonnull input, void (*_Nonnull activated)(const char *_Nonnull arguments, const char *_Nonnull typed));
uint32_t loom_toasts_setting(void);
bool loom_toasts_show(const char *_Nonnull xml, const char *_Nonnull tag, const char *_Nonnull group);
bool loom_toasts_list(const char *_Nonnull group, void (*_Nonnull shown)(const char *_Nonnull tag));
void loom_toasts_remove(const char *_Nonnull tag, const char *_Nonnull group);
void loom_toasts_clear(void);
size_t loom_clipboard_size(uint32_t kind);
bool loom_clipboard_read(uint32_t kind, LoomClipboardBuffer bytes);
bool loom_clipboard_write(uint32_t kind, LoomClipboardBytes bytes);
static inline bool loom_read_bytes(uint32_t kind, uint8_t *_Nonnull data, size_t length) {
    return loom_clipboard_read(kind, (LoomClipboardBuffer){data, length});
}
static inline int64_t loom_protect_bytes(bool opens, const uint8_t *_Nonnull data, size_t length, const uint8_t *_Nonnull entropy, size_t entropy_length) {
    return loom_protection_run(opens, (LoomClipboardBytes){data, length}, (LoomClipboardBytes){entropy, entropy_length});
}
static inline bool loom_take_protected(uint8_t *_Nonnull data, size_t length) {
    return loom_protection_take((LoomClipboardBuffer){data, length});
}
static inline bool loom_write_bytes(uint32_t kind, const uint8_t *_Nonnull data, size_t length) {
    return loom_clipboard_write(kind, (LoomClipboardBytes){data, length});
}
#endif
#if defined(__linux__) && !defined(__ANDROID__)
typedef struct { double value; bool known; } LoomReading;
typedef struct {
    double latitude, longitude, accuracy;
    LoomReading altitude, speed, heading;
    uint64_t seconds, microseconds;
    bool dated;
} LoomLocation;
typedef struct {
    double red, green, blue;
    uint32_t color_scheme;
    bool has_accent, reduced_motion;
} LoomPortalAppearance;
bool loom_portal_connect(void (*_Nonnull event)(uint32_t kind, uint32_t id, uint32_t code, const char *_Nonnull text),
                         void (*_Nonnull located)(const char *_Nonnull session, LoomLocation place));
void loom_portal_text(const char *_Nonnull name, const char *_Nonnull text);
void loom_portal_flag(const char *_Nonnull name, bool on);
void loom_portal_path(const char *_Nonnull name, const char *_Nonnull path);
void loom_portal_filter(const char *_Nonnull name);
void loom_portal_rule(uint32_t kind, const char *_Nonnull pattern);
void loom_portal_send(uint32_t id, const char *_Nonnull member, const char *_Nonnull parent, const char *_Nonnull title);
void loom_portal_create_session(uint32_t id, const char *_Nonnull token, uint32_t accuracy);
void loom_portal_start_session(uint32_t id, const char *_Nonnull session, const char *_Nonnull token);
void loom_portal_inhibit(uint32_t id, const char *_Nonnull token, const char *_Nonnull reason);
void loom_portal_access_camera(uint32_t id, const char *_Nonnull token);
void loom_portal_appearance(uint32_t id, void (*_Nonnull appeared)(uint32_t id, bool found, LoomPortalAppearance appearance));
void loom_portal_create_shortcuts(uint32_t id, const char *_Nonnull token, const char *_Nonnull session);
void loom_portal_bind_shortcut(uint32_t id, const char *_Nonnull session, const char *_Nonnull shortcut, const char *_Nonnull description,
                               const char *_Nonnull trigger, const char *_Nonnull parent, const char *_Nonnull token);
void loom_portal_close(const char *_Nonnull handle);
void loom_portal_close_session(const char *_Nonnull session);
bool loom_portal_open_uri(const char *_Nonnull uri);
bool loom_portal_open_file(const char *_Nonnull path, bool reveal);
bool loom_portal_show_items(const char *_Nonnull uris);
bool loom_notifications_connect(void (*_Nonnull event)(uint32_t kind, uint32_t id, uint32_t code, const char *_Nonnull text));
bool loom_notifications_capabilities(uint32_t id);
void loom_notifications_action(const char *_Nonnull name, const char *_Nonnull title);
void loom_notifications_text(const char *_Nonnull name, const char *_Nonnull text);
void loom_notifications_flag(const char *_Nonnull name, bool on);
bool loom_notifications_send(uint32_t id, uint32_t replaces, const char *_Nonnull summary, const char *_Nonnull body);
void loom_notifications_close(uint32_t id);
bool loom_player_connect(int64_t (*_Nonnull position)(void), void (*_Nonnull event)(uint32_t kind, int64_t value, const char *_Nonnull track));
void loom_player_artist(const char *_Nonnull name);
void loom_player_publish(const char *_Nonnull status, double rate, const char *_Nonnull track, int64_t length, const char *_Nonnull title, bool next, bool previous, bool seek);
bool loom_player_register(void);
void loom_player_seeked(int64_t position);
void loom_player_withdraw(void);
bool loom_tray_connect(void (*_Nonnull event)(uint32_t kind, int32_t id));
void loom_tray_separator(int32_t id, int32_t parent);
void loom_tray_command(int32_t id, int32_t parent, const char *_Nonnull label, bool checked, bool enabled);
void loom_tray_publish(const char *_Nonnull id, const char *_Nonnull title, const char *_Nonnull icon, const char *_Nonnull tooltip);
bool loom_tray_register(void);
void loom_tray_withdraw(void);
bool loom_launcher_connect(void (*_Nonnull restarted)(void));
bool loom_launcher_update(const char *_Nonnull uri, int64_t count);
typedef struct { uint32_t width, height, uri, modified; } LoomFilePicture;
typedef struct { uint8_t *_Nonnull data; size_t length; } LoomFileBuffer;
LoomFilePicture loom_file_picture(const char *_Nonnull path, uint32_t pixels);
bool loom_file_picture_read(LoomFileBuffer buffer);
static inline bool loom_file_picture_copy(uint8_t *_Nonnull data, size_t length) {
    return length > 0 && loom_file_picture_read((LoomFileBuffer){data, length});
}
void loom_file_icon_theme(void (*_Nonnull found)(const char *_Nonnull name));
bool loom_thumbnails_connect(void (*_Nonnull finished)(uint32_t id));
bool loom_thumbnails_queue(uint32_t id, const char *_Nonnull uri, const char *_Nonnull type, const char *_Nonnull flavor);
void loom_thumbnails_cancel(uint32_t id);
bool loom_previewer_connect(void (*_Nonnull changed)(bool visible));
bool loom_previewer_show(const char *_Nonnull uri);
typedef struct { double x, y, width, height; } LoomArea;
typedef struct {
    LoomArea bounds, work;
    double scale, refresh;
    bool primary;
} LoomMonitor;
bool loom_monitors_observe(void (*_Nonnull changed)(void));
void loom_monitors_list(void (*_Nonnull monitor)(const char *_Nonnull name, LoomMonitor monitor));
void loom_input_observe(void (*_Nonnull received)(void));
int64_t loom_idle_mutter(void);
int64_t loom_idle_screen_saver(void);
bool loom_programs_connect(void);
int32_t loom_programs_frontmost(void);
uint32_t loom_programs_window(int32_t process);
void loom_programs_activate(uint32_t window);
bool loom_keyboard_observe(void (*_Nonnull changed)(void));
void loom_keyboard_layouts(void (*_Nonnull found)(const char *_Nonnull layouts, const char *_Nonnull variants, int32_t selected));
typedef struct { const uint8_t *_Nonnull data; size_t length; } LoomSecretBytes;
typedef struct { uint8_t *_Nonnull data; size_t length; } LoomSecretBuffer;
void loom_secrets_argument(LoomSecretBytes bytes);
bool loom_secrets_call(uint32_t operation);
size_t loom_secrets_count(void);
size_t loom_secrets_size(size_t index);
bool loom_secrets_read(size_t index, LoomSecretBuffer bytes);
void loom_secrets_finish(void);
static inline void loom_secrets_give(const uint8_t *_Nonnull data, size_t length) {
    loom_secrets_argument((LoomSecretBytes){data, length});
}
static inline bool loom_secrets_take(size_t index, uint8_t *_Nonnull data, size_t length) {
    return loom_secrets_read(index, (LoomSecretBuffer){data, length});
}
#endif
void loom_host_on_drop(void (*_Nonnull path)(const char *_Nonnull path), void (*_Nonnull change)(uint32_t kind, float x, float y));
void loom_host_on_pinch(void (*_Nonnull change)(uint32_t kind, float x, float y, float magnification));
void loom_host_on_glide(bool (*_Nonnull step)(float x, float y, float dx, float dy));
void loom_host_on_lift(bool (*_Nonnull lift)(void));
void loom_host_on_scroll_cancel(void (*_Nonnull cancel)(void));
void loom_host_on_paste(void (*_Nonnull paste)(void));
void loom_host_paste(void);
void loom_host_copy(const char *_Nonnull text);
void loom_host_select(const char *_Nonnull text);
void loom_host_paste_selection(void);
void loom_host_open_url(const char *_Nonnull url);
void loom_host_quit(void);
bool loom_host_lifecycle(void);

#endif
