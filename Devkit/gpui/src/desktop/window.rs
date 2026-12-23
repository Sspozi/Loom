use super::{access, drops, field, glass, glide::{Glide, Momentum}, media, shield, stage, surface, text};
use gpui::{
    App, AppContext, Bounds, ClipboardItem, Context, FocusHandle, InteractiveElement, IntoElement,
    KeyDownEvent, Keystroke, Modifiers, MouseButton, MouseDownEvent, MouseExitEvent, MouseMoveEvent, MouseUpEvent,
    ParentElement, Render, ScrollDelta, ScrollEvent, Styled, Subscription, TaskExt, TitlebarOptions, Window, WindowBounds,
    WindowOptions, Pixels, canvas, div, px, size,
};
use futures::{StreamExt, channel::mpsc::UnboundedSender};
use safer_ffi::prelude::*;
use std::{
    cell::{Cell, RefCell},
    sync::Mutex,
    time::{Duration, Instant},
};

#[derive(Clone, Copy)]
struct Hooks {
    frame: extern "C" fn(f32, f32, f32, f64),
    input: Option<Input>,
}

#[derive(Clone, Copy)]
struct Input {
    mouse: extern "C" fn(u32, f32, f32, u32, u32, u32),
    scroll: extern "C" fn(f32, f32, f32, f32, bool),
    key: extern "C" fn(u32, u32, u32),
}

#[derive(Default)]
struct Pending {
    redraw: bool,
    quit: bool,
    paste: bool,
    paste_selection: bool,
    wake: Option<f64>,
    pace: Option<f64>,
    copy: Option<String>,
    selection: Option<String>,
    url: Option<String>,
    shield: Option<bool>,
    title: Option<String>,
    activate: bool,
    attention: bool,
    hide: bool,
}

#[derive(Default)]
struct Signals {
    waiting: bool,
    send: Option<UnboundedSender<()>>,
}

static SIGNALS: Mutex<Signals> = Mutex::new(Signals { waiting: false, send: None });

const EARLY: f64 = 0.004;

#[derive(Clone, Copy)]
enum GlideFrame {
    Cancelled,
    At(gpui::Point<Pixels>),
}

thread_local! {
    static ATTEND: Cell<Option<extern "C" fn()>> = const { Cell::new(None) };
    static IDENTITY: RefCell<Option<String>> = const { RefCell::new(None) };
    static PASTE: Cell<Option<extern "C" fn()>> = const { Cell::new(None) };
    static PRESENCE: Cell<Option<extern "C" fn(bool, bool)>> = const { Cell::new(None) };
    static SCROLL_CANCEL: Cell<Option<extern "C" fn()>> = const { Cell::new(None) };
    static LIFT: Cell<Option<extern "C" fn() -> bool>> = const { Cell::new(None) };
    static STEP: Cell<Option<extern "C" fn(f32, f32, f32, f32) -> bool>> = const { Cell::new(None) };
    static HOOKS: Cell<Option<Hooks>> = const { Cell::new(None) };
    static PENDING: RefCell<Pending> = RefCell::default();
    static GLIDE: RefCell<Glide> = RefCell::default();
    static GLIDE_FRAME: Cell<Option<GlideFrame>> = const { Cell::new(None) };
    static GLIDE_GENERATION: Cell<u64> = const { Cell::new(0) };
    static MOMENTUM: Cell<Momentum> = const { Cell::new(Momentum::Fingers) };
    #[cfg(test)]
    static TEST_TIME: Cell<Option<f64>> = const { Cell::new(None) };
    static ACTIVE: Cell<bool> = const { Cell::new(false) };
    static START: Instant = Instant::now();
    static SHOWN: RefCell<Option<Shown>> = const { RefCell::new(None) };
    static NEXT: RefCell<Option<Shown>> = const { RefCell::new(None) };
    static STAGING: Cell<bool> = const { Cell::new(false) };
    static GENERATION: Cell<u64> = const { Cell::new(0) };
    static STAGED_AT: Cell<f64> = const { Cell::new(0.) };
    static PACED: Cell<Option<f64>> = const { Cell::new(None) };
    static FOLLOWING: Cell<bool> = const { Cell::new(false) };
    #[cfg(feature = "capture")]
    static TICK: Cell<Option<extern "C" fn() -> f64>> = const { Cell::new(None) };
    #[cfg(feature = "capture")]
    static TICK_TIME: Cell<Option<f64>> = const { Cell::new(None) };
    #[cfg(feature = "capture")]
    static DUE: Cell<Option<f64>> = const { Cell::new(None) };
    #[cfg(feature = "capture")]
    static QUEUE: RefCell<Vec<Step>> = RefCell::default();
}

#[derive(Clone)]
struct Shown {
    window: gpui::AnyWindowHandle,
    bounds: Bounds<Pixels>,
    scale: f32,
    scene: stage::Scene,
}

fn stage_frame(bounds: Bounds<Pixels>, window: &mut Window, cx: &mut App) -> Option<stage::Scene> {
    media::sweep(cx, window);
    text::install(window.text_system().clone());
    glass::set_window_effects(window.supports_backdrop_effects());
    stage::begin(bounds, window.scale_factor());
    let (w, h) = (f32::from(bounds.size.width), f32::from(bounds.size.height));
    surface::set_visible(window.is_visible());
    ACTIVE.set(window.is_window_active());
    let drawn = surface::measure(w, h);
    if drawn {
        let time = now();
        STAGED_AT.set(time);
        PACED.set(None);
        #[cfg(feature = "capture")]
        DUE.set(None);
        access::begin(window, time);
        hooks(|hooks| (hooks.frame)(w, h, window.scale_factor(), time));
        stage::sweep(cx, window);
    }
    let scene = stage::end();
    drawn.then_some(scene)
}

fn request_frame(window: &mut Window) {
    #[cfg(feature = "capture")]
    DUE.set(Some(f64::MIN));
    queue_frame(window);
}

fn queue_frame(window: &mut Window) {
    if SHOWN.with_borrow(Option::is_none) {
        window.refresh();
    } else if !STAGING.replace(true) {
        window.on_next_frame(|window, cx| {
            STAGING.set(false);
            advance(window, cx);
        });
    }
}

fn follow(window: &mut Window) {
    if !FOLLOWING.replace(true) {
        window.on_next_frame(|window, cx| {
            FOLLOWING.set(false);
            match PACED.get() {
                Some(due) if now() < due => follow(window),
                Some(_) if !STAGING.get() && surface::request_redraw() => advance(window, cx),
                _ => {}
            }
        });
    }
}

#[cfg(feature = "capture")]
fn idles() -> bool {
    let Some(tick) = TICK.get() else { return false };
    let time = tick();
    TICK_TIME.set(Some(time));
    let asked = PENDING.with_borrow_mut(|p| std::mem::take(&mut p.redraw));
    !asked && DUE.get().is_none_or(|due| time < due)
}

fn advance(window: &mut Window, cx: &mut App) {
    #[cfg(feature = "capture")]
    if idles() {
        surface::unchanged();
        return settle(window, cx);
    }
    let Some(shown) = SHOWN.with_borrow(Option::clone)
        .filter(|s| s.window == window.window_handle() && s.scale == window.scale_factor())
    else {
        return window.refresh();
    };
    let Some(scene) = stage_frame(shown.bounds, window, cx) else { return };
    if scene == shown.scene && !field::moved() && !access::changed() {
        surface::unchanged();
        settle(window, cx);
    } else {
        NEXT.set(Some(Shown { scene, ..shown }));
        window.refresh();
    }
}

pub fn forget() {
    PENDING.take();
    GLIDE.with_borrow_mut(Glide::stop);
    GLIDE_FRAME.take();
    MOMENTUM.take();
    GLIDE_GENERATION.set(GLIDE_GENERATION.get().wrapping_add(1));
    GENERATION.set(GENERATION.get() + 1);
    SHOWN.set(None);
    NEXT.set(None);
    STAGING.set(false);
    PACED.set(None);
    FOLLOWING.set(false);
    #[cfg(feature = "capture")]
    {
        TICK.set(None);
        TICK_TIME.set(None);
        DUE.set(None);
    }
}

#[cfg(feature = "capture")]
enum Step {
    Input(gpui::PlatformInput),
    Text(u32, String, Option<std::ops::Range<usize>>),
}

fn now() -> f64 {
    #[cfg(test)]
    if let Some(time) = TEST_TIME.get() {
        return time;
    }
    #[cfg(feature = "capture")]
    if let Some(time) = TICK_TIME.get() {
        return time;
    }
    START.with(|s| s.elapsed().as_secs_f64())
}

fn hooks(f: impl FnOnce(Hooks)) {
    if let Some(hooks) = HOOKS.get() {
        f(hooks);
    }
}

fn input(f: impl FnOnce(Input)) {
    if let Some(input) = HOOKS.get().and_then(|h| h.input) {
        f(input);
    }
}

fn secondary(m: Modifiers) -> bool {
    if cfg!(target_os = "macos") { m.platform } else { m.control }
}

fn mask(m: Modifiers) -> u32 {
    u32::from(m.shift) | u32::from(m.control) << 1 | u32::from(m.alt) << 2 | u32::from(m.platform) << 3 | u32::from(secondary(m)) << 4
}

fn button(b: MouseButton) -> u32 {
    match b {
        MouseButton::Left => 0,
        MouseButton::Right => 1,
        MouseButton::Middle => 2,
        MouseButton::Navigate(_) => 3,
    }
}

fn paste(cx: &mut App) {
    if let Some(paste) = PASTE.get() {
        paste();
    } else if let Some(text) = cx.read_from_clipboard().and_then(|item| item.text()) {
        field::paste(&text);
    }
}

#[cfg(target_os = "linux")]
fn select(text: String, cx: &App) {
    cx.write_to_primary(ClipboardItem::new_string(text));
}

#[cfg(not(target_os = "linux"))]
fn select(_: String, _: &App) {}

#[cfg(target_os = "linux")]
fn selected(cx: &App) -> Option<String> {
    cx.read_from_primary()?.text()
}

#[cfg(not(target_os = "linux"))]
fn selected(_: &App) -> Option<String> {
    None
}

pub fn settle(window: &mut Window, cx: &mut App) {
    if PENDING.with_borrow_mut(|p| std::mem::take(&mut p.paste)) {
        paste(cx);
    }
    if PENDING.with_borrow_mut(|p| std::mem::take(&mut p.paste_selection)) {
        if let Some(text) = selected(cx) {
            field::paste(&text);
        }
    }
    field::attend(window, cx);
    let pending = PENDING.take();
    if let Some(text) = pending.copy {
        cx.write_to_clipboard(ClipboardItem::new_string(text));
    }
    if let Some(text) = pending.selection {
        select(text, cx);
    }
    if let Some(url) = pending.url {
        cx.open_url(&url);
    }
    if let Some(wanted) = pending.shield {
        shield::settle(window, cx, wanted);
    }
    if let Some(title) = pending.title {
        window.set_window_title(&title);
    }
    if pending.hide {
        window.minimize_window();
    }
    if pending.activate {
        window.activate_window();
    }
    if pending.attention {
        window.request_attention();
    }
    if pending.quit {
        cx.quit();
    }
    if pending.redraw && surface::request_redraw() {
        request_frame(window);
    }
    let delay = pending.wake.into_iter().chain(access::next_update(now())).reduce(f64::min);
    let paced = pending.pace.map(|pace| STAGED_AT.get() + pace - EARLY);
    #[cfg(feature = "capture")]
    if TICK.get().is_some() {
        let woken = delay.map(|delay| if delay <= 0.02 { f64::MIN } else { now() + delay });
        DUE.set(DUE.get().into_iter().chain(paced).chain(woken).reduce(f64::min));
        return queue_frame(window);
    }
    if paced.is_some() {
        PACED.set(paced);
        follow(window);
    }
    let Some(delay) = delay else { return };
    let generation = GENERATION.get() + 1;
    GENERATION.set(generation);
    if delay <= 0.02 {
        if surface::request_redraw() {
            request_frame(window);
        }
        return;
    }
    window
        .spawn(cx, async move |cx| {
            cx.background_executor().timer(Duration::from_secs_f64(delay.min(3600.))).await;
            if GENERATION.get() == generation && surface::request_redraw() {
                let _ = cx.update(|window, _| request_frame(window));
            }
        })
        .detach();
}

pub struct Screen {
    focus: FocusHandle,
    _visibility: Subscription,
    _activation: Subscription,
}

impl Drop for Screen {
    fn drop(&mut self) {
        surface::closed();
    }
}

const NAMED: [&str; 50] = [
    "enter", "backspace", "delete", "left", "right", "up", "down", "home", "end", "tab", "escape", "pageup", "pagedown", "a",
    "c", "x", "z", "space", "b", "d", "e", "f", "g", "h", "i", "j", "k", "l", "m", "n", "o", "p", "q", "r", "s", "t", "u", "w",
    "y", "0", "1", "2", "3", "4", "5", "6", "7", "8", "9", "menu",
];

fn code(key: &str, modifiers: Modifiers) -> Option<u32> {
    let at = NAMED.iter().position(|n| *n == key)?;
    let sent = match at {
        0..13 => true,
        13..17 => secondary(modifiers),
        17 => !modifiers.alt && !field::active(),
        49 => true,
        _ => cfg!(not(target_os = "macos")) && secondary(modifiers) && !modifiers.alt,
    };
    sent.then_some(at as u32)
}

fn typed(stroke: &Keystroke) -> Option<&str> {
    let held = stroke.modifiers.control || stroke.modifiers.platform || stroke.modifiers.function;
    let text = stroke.key_char.as_deref().filter(|_| !held && !field::active())?;
    (!text.is_empty() && !text.chars().any(char::is_control)).then_some(text)
}

fn canonical(stroke: &Keystroke) -> (&str, Modifiers) {
    let (control, shift) = (Modifiers::control(), Modifiers::shift());
    match stroke.key.as_str() {
        _ if cfg!(target_os = "macos") => (&stroke.key, stroke.modifiers),
        "y" if stroke.modifiers == control && field::active() => ("z", Modifiers::control_shift()),
        "insert" if stroke.modifiers == control => ("c", control),
        "insert" if stroke.modifiers == shift => ("v", control),
        "delete" if stroke.modifiers == shift && field::active() => ("x", control),
        "f10" if stroke.modifiers == shift => ("menu", Modifiers::none()),
        key => (key, stroke.modifiers),
    }
}

impl Render for Screen {
    fn render(&mut self, _: &mut Window, cx: &mut Context<Self>) -> impl IntoElement {
        drops::accept(div())
            .size_full()
            .track_focus(&self.focus)
            .on_key_down(cx.listener(|_, event: &KeyDownEvent, window, cx| {
                GLIDE.with_borrow_mut(Glide::stop);
                let (key, modifiers) = canonical(&event.keystroke);
                if event.prefer_character_input {
                    return;
                }
                if secondary(modifiers) && key == "v" {
                    paste(cx);
                } else if let Some(code) = code(key, modifiers) {
                    input(|h| (h.key)(0, code, mask(modifiers) | u32::from(event.is_held) << 5));
                } else if let Some(text) = typed(&event.keystroke) {
                    field::type_without_field(text);
                } else {
                    return;
                }
                cx.stop_propagation();
                settle(window, cx);
            }))
            .child(
                access::Described(field::track(div().size_full()).child(
                canvas(
                    |bounds, window, cx| {
                        let handle = window.window_handle();
                        let scale = window.scale_factor();
                        let matches = |s: &Shown| s.window == handle && s.bounds == bounds && s.scale == scale;
                        let next = NEXT.take().filter(|n| window.is_visible() && matches(n));
                        let staged = next.map(|n| n.scene).or_else(|| {
                            stage::expect_single_frame();
                            stage_frame(bounds, window, cx)
                        });
                        let Some(scene) = staged else {
                            if !window.is_visible() {
                                return SHOWN.with_borrow(Option::clone).filter(matches).map(|s| s.scene).unwrap_or_default();
                            }
                            SHOWN.set(None);
                            return stage::Scene::default();
                        };
                        surface::painted(scene.len());
                        SHOWN.set(Some(Shown { window: handle, bounds, scale, scene: scene.clone() }));
                        scene
                    },
                    |_, scene, window, cx| {
                        scene.paint(window);
                        listen(window);
                        drops::listen(window);
                        field::install(window, cx);
                        window.defer(cx, settle);
                    },
                )
                .size_full(),
                )),
            )
    }
}

fn glide(position: gpui::Point<Pixels>, window: &mut Window) {
    if GLIDE_FRAME.replace(Some(GlideFrame::At(position))).is_some() {
        return;
    }
    let generation = GLIDE_GENERATION.get();
    window.on_next_frame(move |window, cx| {
        if GLIDE_GENERATION.get() != generation {
            return;
        }
        let Some(GlideFrame::At(position)) = GLIDE_FRAME.take() else { return };
        let (x, y) = (position.x.into(), position.y.into());
        let Some((dx, dy)) = GLIDE.with_borrow_mut(|g| g.step(now())) else {
            if let Some(step) = STEP.get() {
                step(x, y, 0., 0.);
                settle(window, cx);
            }
            return;
        };
        if dx == 0. && dy == 0. {
            return glide(position, window);
        }
        let moves = step(x, y, dx, dy);
        settle(window, cx);
        if moves {
            glide(position, window);
        } else {
            GLIDE.with_borrow_mut(Glide::stop);
        }
    });
}

fn step(x: f32, y: f32, dx: f32, dy: f32) -> bool {
    STEP.get().map_or_else(
        || {
            input(|h| (h.scroll)(x, y, dx, dy, true));
            true
        },
        |step| step(x, y, dx, dy),
    )
}

fn listen(window: &mut Window) {
    super::pinch::listen(window);
    super::idle::listen(window);
    window.on_mouse_event(|e: &MouseMoveEvent, phase, window, cx| {
        if phase.bubble() && !cx.has_active_drag() {
            let held = e.pressed_button.map_or(0, |b| button(b) + 1);
            input(|h| (h.mouse)(0, e.position.x.into(), e.position.y.into(), held, 0, mask(e.modifiers)));
            settle(window, cx);
        }
    });
    window.on_mouse_event(|e: &MouseDownEvent, phase, window, cx| {
        if phase.bubble() {
            GLIDE.with_borrow_mut(Glide::stop);
            let clicks = e.click_count as u32;
            input(|h| (h.mouse)(1, e.position.x.into(), e.position.y.into(), button(e.button), clicks, mask(e.modifiers)));
            settle(window, cx);
            window.prevent_default();
        }
    });
    window.on_mouse_event(|e: &MouseUpEvent, phase, window, cx| {
        if phase.bubble() && !cx.has_active_drag() {
            let clicks = e.click_count as u32;
            input(|h| (h.mouse)(2, e.position.x.into(), e.position.y.into(), button(e.button), clicks, mask(e.modifiers)));
            settle(window, cx);
        }
    });
    window.on_mouse_event(|e: &MouseExitEvent, phase, window, cx| {
        if phase.bubble() {
            input(|h| (h.mouse)(3, e.position.x.into(), e.position.y.into(), 0, 0, 0));
            settle(window, cx);
        }
    });
    window.on_mouse_event(|e: &ScrollEvent, phase, window, cx| {
        if phase.bubble() {
            if e.touch_phase == gpui::TouchPhase::Cancelled {
                GLIDE.with_borrow_mut(Glide::stop);
                GLIDE_FRAME.update(|frame| frame.map(|_| GlideFrame::Cancelled));
                MOMENTUM.take();
                if let Some(cancel) = SCROLL_CANCEL.get() {
                    cancel();
                    settle(window, cx);
                }
                return;
            }
            let unit = match e.delta {
                ScrollDelta::Pixels(d) => super::scroll::ScrollUnit::Pixels { dx: d.x.into(), dy: d.y.into() },
                ScrollDelta::Lines(d) => super::scroll::ScrollUnit::Lines { dx: d.x, dy: d.y },
            };
            let normalized = super::scroll::normalize(unit, super::scroll::DEFAULT_LINE_HEIGHT_PX);
            let momentum = MOMENTUM.take();
            if cfg!(target_os = "macos") && normalized.precise && e.touch_phase == gpui::TouchPhase::Moved && momentum.continues(now()) {
                let (x, y) = (e.position.x.into(), e.position.y.into());
                MOMENTUM.set(momentum.next(normalized.is_zero(), now(), || step(x, y, normalized.dx, normalized.dy)));
                return settle(window, cx);
            }
            if !normalized.is_zero() {
                GLIDE_FRAME.update(|frame| frame.map(|_| GlideFrame::Cancelled));
                input(|h| (h.scroll)(e.position.x.into(), e.position.y.into(), normalized.dx, normalized.dy, normalized.precise));
                settle(window, cx);
            }
            let lifted = normalized.precise && e.touch_phase == gpui::TouchPhase::Ended;
            if lifted {
                let taken = LIFT.get().is_some_and(|lift| lift());
                if taken {
                    GLIDE.with_borrow_mut(Glide::stop);
                }
                MOMENTUM.set(Momentum::lifted(taken, now()));
                settle(window, cx);
            }
            if cfg!(target_os = "linux") {
                let starts = GLIDE.with_borrow_mut(|g| {
                    if !normalized.precise {
                        g.stop();
                    } else if !normalized.is_zero() {
                        g.track(normalized.dx, normalized.dy, now());
                    }
                    !g.is_moving() && e.touch_phase == gpui::TouchPhase::Ended && g.lift(now())
                });
                if starts {
                    glide(e.position, window);
                }
            }
        }
    });
}

#[cfg(target_os = "linux")]
pub fn load_fonts(cx: &mut App) {
    let fonts: [&'static [u8]; 4] = [
        include_bytes!("../../fonts/IBMPlexSans-Regular.ttf"),
        include_bytes!("../../fonts/IBMPlexSans-Italic.ttf"),
        include_bytes!("../../fonts/IBMPlexSans-SemiBold.ttf"),
        include_bytes!("../../fonts/IBMPlexSans-SemiBoldItalic.ttf"),
    ];
    if let Err(e) = cx.text_system().add_fonts(fonts.into_iter().map(Into::into).collect()) {
        eprintln!("Loom fonts: {e}");
    }
}

#[cfg(target_os = "macos")]
pub fn load_fonts(cx: &mut App) {
    cx.set_font_smoothing(false);
}

#[cfg(not(any(target_os = "linux", target_os = "macos")))]
pub fn load_fonts(_: &mut App) {}

fn report_presence(window: &Window) {
    if let Some(changed) = PRESENCE.get() {
        changed(window.is_window_active(), window.is_visible());
    }
}

pub fn screen_view(window: &mut Window, cx: &mut Context<Screen>) -> Screen {
    surface::opened();
    surface::set_visible(window.is_visible());
    if let Some(id) = IDENTITY.take() {
        window.set_app_id(&id);
    }
    let focus = cx.focus_handle();
    field::start(&focus);
    window.focus(&focus, cx);
    let visibility = window.observe_window_visibility(|visibility, window, _| {
        surface::set_visible(visibility.is_visible());
        report_presence(window);
        if visibility.is_visible() {
            window.refresh();
        }
    });
    let activation = cx.observe_window_activation(window, |_, window, _| {
        report_presence(window);
        window.refresh();
    });
    report_presence(window);
    Screen { focus, _visibility: visibility, _activation: activation }
}

fn signals() -> futures::channel::mpsc::UnboundedReceiver<()> {
    let (send, receive) = futures::channel::mpsc::unbounded();
    if let Ok(mut signals) = SIGNALS.lock() {
        if signals.waiting {
            let _ = send.unbounded_send(());
        }
        signals.send = Some(send);
    }
    receive
}

fn attend() {
    if let Ok(mut signals) = SIGNALS.lock() {
        signals.waiting = false;
    }
    if let Some(work) = ATTEND.get() {
        work();
    }
}

#[ffi_export]
pub fn loom_host_identify(id: char_p::Ref<'_>) {
    IDENTITY.set(Some(id.to_str().to_owned()));
}

#[ffi_export]
pub fn loom_host_title(text: char_p::Ref<'_>) {
    PENDING.with_borrow_mut(|p| p.title = Some(text.to_str().to_owned()));
}

#[ffi_export]
pub fn loom_host_attend(work: extern "C" fn()) {
    ATTEND.set(Some(work));
}

#[ffi_export]
pub fn loom_host_signal() {
    let Ok(mut signals) = SIGNALS.lock() else { return };
    if !std::mem::replace(&mut signals.waiting, true) {
        if let Some(send) = &signals.send {
            let _ = send.unbounded_send(());
        }
    }
}

pub fn screen(window: &mut Window, cx: &mut App) -> gpui::Entity<Screen> {
    cx.new(|cx| screen_view(window, cx))
}

#[ffi_export]
pub fn loom_host_run(
    title: char_p::Ref<'_>,
    width: f32,
    height: f32,
    frame: extern "C" fn(f32, f32, f32, f64),
    mouse: extern "C" fn(u32, f32, f32, u32, u32, u32),
    scroll: extern "C" fn(f32, f32, f32, f32, bool),
    key: extern "C" fn(u32, u32, u32),
) -> bool {
    HOOKS.set(Some(Hooks { frame, input: Some(Input { mouse, scroll, key }) }));
    #[cfg(target_os = "windows")]
    super::trace::install();
    let title = title.to_str().to_owned();
    let extent = size(px(width.clamp(100., 8192.)), px(height.clamp(100., 8192.)));
    std::panic::catch_unwind(|| {
        let app = gpui_platform::application().with_quit_mode(gpui::QuitMode::LastWindowClosed);
        app.run(move |cx: &mut App| {
            load_fonts(cx);
            #[cfg(target_os = "windows")]
            super::displays::watch(cx);
            #[cfg(target_os = "windows")]
            super::notify_icon::watch(cx);
            #[cfg(target_os = "windows")]
            super::taskbar::watch(cx);
            #[cfg(target_os = "windows")]
            super::workspace::watch(cx);
            #[cfg(target_os = "linux")]
            super::monitors::watch(cx);
            #[cfg(target_os = "linux")]
            super::keyboard::watch(cx);
            super::idle::watch(cx);
            let options = WindowOptions {
                window_bounds: Some(WindowBounds::Windowed(Bounds::centered(None, extent, cx))),
                titlebar: Some(TitlebarOptions { title: Some(title.into()), ..Default::default() }),
                ..Default::default()
            };
            let window = cx.open_window(options, screen);
            let mut ready = futures::stream::select(media::notify().map(|_| false), signals().map(|_| true));
            cx.spawn(async move |cx| {
                let window = window.await?;
                #[cfg(target_os = "linux")]
                cx.spawn(async move |cx| super::parent::name(window.into(), cx).await).detach();
                while let Some(signalled) = ready.next().await {
                    if signalled {
                        attend();
                    }
                    window.update(cx, |_, window, cx| {
                        if signalled {
                            settle(window, cx);
                        } else if surface::request_redraw() {
                            request_frame(window);
                        }
                    })?;
                }
                gpui::Result::<()>::Ok(())
            })
            .detach_and_log_err(cx);
            cx.activate(true);
        });
    })
    .is_ok()
}

#[cfg(feature = "capture")]
thread_local! {
    static CUT: std::cell::Cell<Option<[u32; 4]>> = const { std::cell::Cell::new(None) };
}

#[cfg(feature = "capture")]
#[ffi_export]
pub fn loom_host_cut(x: u32, y: u32, width: u32, height: u32) {
    CUT.set(Some([x, y, width, height]));
}

#[cfg(feature = "capture")]
#[ffi_export]
pub fn loom_host_capture(
    path: char_p::Ref<'_>,
    width: f32,
    height: f32,
    scale: f32,
    frame: extern "C" fn(f32, f32, f32, f64),
    mouse: extern "C" fn(u32, f32, f32, u32, u32, u32),
    scroll: extern "C" fn(f32, f32, f32, f32, bool),
    key: extern "C" fn(u32, u32, u32),
    step: extern "C" fn(u32) -> bool,
) -> bool {
    HOOKS.set(Some(Hooks { frame, input: Some(Input { mouse, scroll, key }) }));
    CUT.set(None);
    let result = (|| -> gpui::Result<()> {
        let mut cx = gpui::HeadlessAppContext::with_platform(
            gpui_platform::current_text_system(),
            std::sync::Arc::new(()),
            gpui_platform::current_headless_renderer,
        );
        cx.update(load_fonts);
        let extent = size(px(width.clamp(16., 8192.)), px(height.clamp(16., 8192.)));
        let window: gpui::AnyWindowHandle = cx.open_window(extent, screen)?.into();
        cx.simulate_window_scale_factor_change(window, scale.clamp(1., 4.));
        let draw = |cx: &mut gpui::HeadlessAppContext| -> gpui::Result<()> {
            for _ in 0..16 {
                cx.update_window(window, |_, window, cx| {
                    window.refresh();
                    window.draw(cx).clear(cx);
                })?;
                if !media::wait() {
                    break;
                }
            }
            Ok(())
        };
        draw(&mut cx)?;
        for index in 0.. {
            if !step(index) {
                break;
            }
            for step in QUEUE.take() {
                cx.update_window(window, |_, window, cx| match step {
                    Step::Input(gpui::PlatformInput::KeyDown(event)) => {
                        window.dispatch_keystroke(event.keystroke, cx);
                    }
                    Step::Input(event) => {
                        window.dispatch_event(event, cx);
                    }
                    Step::Text(kind, text, selected) => field::replay(kind, &text, selected, window, cx),
                })?;
                draw(&mut cx)?;
            }
            draw(&mut cx)?;
        }
        let image = cx.capture_screenshot(window)?;
        let extent = image.size();
        let mut pixels = image.into_bytes();
        for p in pixels.chunks_exact_mut(4) {
            p.swap(0, 2);
        }
        let (width, height) = (extent.width.0 as u32, extent.height.0 as u32);
        let Some([x, y, w, h]) = CUT.take() else {
            image::save_buffer(path.to_str(), &pixels, width, height, image::ColorType::Rgba8)?;
            return Ok(());
        };
        if w > 0 && h > 0 {
            let whole = image::RgbaImage::from_raw(width, height, pixels).ok_or_else(|| std::io::Error::other("a frame without all of its pixels"))?;
            image::imageops::crop_imm(&whole, x, y, w, h).to_image().save(path.to_str())?;
        }
        Ok(())
    })();
    surface::recycle();
    if let Err(e) = &result {
        eprintln!("Loom capture: {e:#}");
    }
    result.is_ok()
}

#[cfg(feature = "capture")]
#[ffi_export]
pub fn loom_host_send_mouse(kind: u32, x: f32, y: f32, secondary: bool, clicks: u32) {
    let position = gpui::point(px(x), px(y));
    let button = if secondary { MouseButton::Right } else { MouseButton::Left };
    let modifiers = Modifiers::default();
    let click_count = clicks as usize;
    let event = match kind {
        0 | 3 => gpui::PlatformInput::MouseMove(MouseMoveEvent { position, pressed_button: (kind == 3).then_some(button), modifiers }),
        1 => gpui::PlatformInput::MouseDown(MouseDownEvent { button, position, modifiers, click_count, first_mouse: false }),
        _ => gpui::PlatformInput::MouseUp(MouseUpEvent { button, position, modifiers, click_count }),
    };
    QUEUE.with_borrow_mut(|q| q.push(Step::Input(event)));
}

#[cfg(feature = "capture")]
#[ffi_export]
pub fn loom_host_send_files(x: f32, y: f32, paths: char_p::Ref<'_>, released: bool) {
    let position = gpui::point(px(x), px(y));
    let paths = gpui::ExternalPaths(paths.to_str().split('\n').map(Into::into).collect());
    let last = if released { gpui::FileDropEvent::Submit { position } } else { gpui::FileDropEvent::Exited };
    QUEUE.with_borrow_mut(|q| {
        for event in [gpui::FileDropEvent::Entered { position, paths }, gpui::FileDropEvent::Pending { position }, last] {
            q.push(Step::Input(gpui::PlatformInput::FileDrop(event)));
        }
    });
}

#[cfg(feature = "capture")]
#[ffi_export]
pub fn loom_host_send_text(kind: u32, text: char_p::Ref<'_>, start: u32, end: u32) {
    let step = Step::Text(kind, text.to_str().to_owned(), field::range(start, end));
    QUEUE.with_borrow_mut(|q| q.push(step));
}

#[cfg(feature = "capture")]
#[ffi_export]
pub fn loom_host_send_scroll(x: f32, y: f32, dx: f32, dy: f32) {
    let event = ScrollEvent {
        position: gpui::point(px(x), px(y)),
        delta: ScrollDelta::Pixels(gpui::point(px(dx), px(dy))),
        ..Default::default()
    };
    QUEUE.with_borrow_mut(|q| q.push(Step::Input(gpui::PlatformInput::Scroll(event))));
}

#[cfg(feature = "capture")]
#[ffi_export]
pub fn loom_host_send_swipe(x: f32, y: f32, dx: f32) {
    loom_host_send_scroll(x, y, dx, 0.);
    let lift = ScrollEvent {
        position: gpui::point(px(x), px(y)),
        delta: ScrollDelta::Pixels(gpui::Point::default()),
        touch_phase: gpui::TouchPhase::Ended,
        ..Default::default()
    };
    QUEUE.with_borrow_mut(|q| q.push(Step::Input(gpui::PlatformInput::Scroll(lift))));
}

#[cfg(feature = "capture")]
#[ffi_export]
pub fn loom_host_send_pinch(x: f32, y: f32, scale: f32) {
    let position = gpui::point(px(x), px(y));
    let steps = [(gpui::TouchPhase::Started, 0.), (gpui::TouchPhase::Moved, scale - 1.), (gpui::TouchPhase::Ended, 0.)];
    QUEUE.with_borrow_mut(|q| {
        for (phase, delta) in steps {
            q.push(Step::Input(gpui::PlatformInput::Pinch(gpui::PinchEvent { position, delta, phase, ..Default::default() })));
        }
    });
}

#[cfg(all(feature = "capture", target_os = "macos"))]
const HOST: gpui::OperatingSystem = gpui::OperatingSystem::Mac;
#[cfg(all(feature = "capture", target_os = "windows"))]
const HOST: gpui::OperatingSystem = gpui::OperatingSystem::Windows;
#[cfg(all(feature = "capture", not(any(target_os = "macos", target_os = "windows"))))]
const HOST: gpui::OperatingSystem = gpui::OperatingSystem::Linux;

#[cfg(feature = "capture")]
#[ffi_export]
pub fn loom_host_send_key(text: char_p::Ref<'_>, typed: bool) -> bool {
    let text = text.to_str();
    let keystroke = if typed {
        Ok(gpui::Keystroke { modifiers: Modifiers::default(), key: text.to_lowercase(), key_char: Some(text.to_owned()) })
    } else {
        gpui::Keystroke::parse_with_os(text, HOST)
    };
    let Ok(keystroke) = keystroke else { return false };
    let event = KeyDownEvent { keystroke, is_held: false, prefer_character_input: false };
    QUEUE.with_borrow_mut(|q| q.push(Step::Input(gpui::PlatformInput::KeyDown(event))));
    true
}

#[cfg(feature = "capture")]
pub fn install_hooks(
    frame: extern "C" fn(f32, f32, f32, f64),
    mouse: extern "C" fn(u32, f32, f32, u32, u32, u32),
    scroll: extern "C" fn(f32, f32, f32, f32, bool),
    key: extern "C" fn(u32, u32, u32),
) {
    HOOKS.set(Some(Hooks { frame, input: Some(Input { mouse, scroll, key }) }));
}

#[cfg(feature = "capture")]
pub fn request_redraw() {
    let _ = surface::request_redraw();
}

#[cfg(feature = "capture")]
pub fn paint_probe(width: f32, height: f32) {
    let radius = width.min(height) * 0.28;
    super::stage::loom_quad(0., 0., width, height, 0., 0., 0., 0., 0x1b1f2a, 0., 0);
    super::stage::loom_quad(
        width * 0.5 - radius,
        height * 0.5 - radius,
        radius * 2.,
        radius * 2.,
        radius,
        radius,
        radius,
        radius,
        0xf4a12a,
        0.,
        0,
    );
}

#[cfg(feature = "capture")]
pub fn retain_probe_text() {
    text::loom_text_begin();
    text::loom_text_span(
        c"Loom".into(),
        c"IBM Plex Sans".into(),
        16.,
        400.,
        0,
        0xffffffff,
        0.,
        0.,
    );
    text::loom_text_line(0, u32::MAX, false, 0, 0);
    let _ = text::loom_text_end();
}

#[ffi_export]
pub fn loom_host_redraw() {
    PENDING.with_borrow_mut(|p| p.redraw = true);
}

#[cfg(not(feature = "capture"))]
#[ffi_export]
pub fn loom_host_lifecycle() -> bool {
    false
}

#[ffi_export]
pub fn loom_host_active() -> bool {
    ACTIVE.get()
}

#[ffi_export]
pub fn loom_host_presence(changed: extern "C" fn(bool, bool)) {
    PRESENCE.set(Some(changed));
}

#[ffi_export]
pub fn loom_host_activate() {
    PENDING.with_borrow_mut(|p| (p.activate, p.hide) = (true, false));
    loom_host_signal();
}

#[ffi_export]
pub fn loom_host_hide() {
    PENDING.with_borrow_mut(|p| (p.activate, p.hide) = (false, true));
    loom_host_signal();
}

#[ffi_export]
pub fn loom_host_attention() {
    PENDING.with_borrow_mut(|p| p.attention = true);
    loom_host_signal();
}

#[ffi_export]
pub fn loom_host_wake(seconds: f64) {
    if seconds.is_finite() {
        PENDING.with_borrow_mut(|p| p.wake = Some(p.wake.map_or(seconds, |w| w.min(seconds)).max(0.)));
    }
}

#[ffi_export]
pub fn loom_host_pace(seconds: f64) {
    if seconds.is_finite() {
        PENDING.with_borrow_mut(|p| p.pace = Some(p.pace.map_or(seconds, |pace| pace.min(seconds)).max(0.)));
    }
}

#[cfg(feature = "capture")]
#[ffi_export]
pub fn loom_host_on_tick(tick: extern "C" fn() -> f64) {
    TICK.set(Some(tick));
}

#[ffi_export]
pub fn loom_host_on_paste(paste: extern "C" fn()) {
    PASTE.set(Some(paste));
}

#[ffi_export]
pub fn loom_host_on_glide(step: extern "C" fn(f32, f32, f32, f32) -> bool) {
    STEP.set(Some(step));
}

#[ffi_export]
pub fn loom_host_on_lift(lift: extern "C" fn() -> bool) {
    LIFT.set(Some(lift));
}

#[ffi_export]
pub fn loom_host_on_scroll_cancel(cancel: extern "C" fn()) {
    SCROLL_CANCEL.set(Some(cancel));
}

#[ffi_export]
pub fn loom_host_paste() {
    PENDING.with_borrow_mut(|p| p.paste = true);
}

#[ffi_export]
pub fn loom_host_paste_selection() {
    PENDING.with_borrow_mut(|p| p.paste_selection = true);
}

#[ffi_export]
pub fn loom_host_select(text: char_p::Ref<'_>) {
    PENDING.with_borrow_mut(|p| p.selection = Some(text.to_str().to_owned()));
}

#[ffi_export]
pub fn loom_host_copy(text: char_p::Ref<'_>) {
    PENDING.with_borrow_mut(|p| p.copy = Some(text.to_str().to_owned()));
}

#[ffi_export]
pub fn loom_host_open_url(url: char_p::Ref<'_>) {
    let url = url.to_str();
    if url.starts_with("https://") || url.starts_with("http://") {
        PENDING.with_borrow_mut(|p| p.url = Some(url.to_owned()));
    }
}

#[ffi_export]
pub fn loom_host_shield(wanted: bool) {
    PENDING.with_borrow_mut(|p| p.shield = Some(wanted));
}

#[ffi_export]
pub fn loom_host_quit() {
    PENDING.with_borrow_mut(|p| p.quit = true);
}

#[cfg(all(test, feature = "capture"))]
mod tests {
    use super::*;
    use gpui::{TestAppContext, TestDispatcher};

    #[derive(Clone, Copy, Debug, PartialEq)]
    enum Received {
        Key(&'static str, u32),
        Paste,
    }

    thread_local! {
        static RECEIVED: RefCell<Vec<Received>> = RefCell::default();
    }

    extern "C" fn frame(_: f32, _: f32, _: f32, _: f64) {}
    extern "C" fn mouse(_: u32, _: f32, _: f32, _: u32, _: u32, _: u32) {}
    extern "C" fn scroll(_: f32, _: f32, _: f32, _: f32, _: bool) {}
    extern "C" fn key(_: u32, key: u32, modifiers: u32) {
        RECEIVED.with_borrow_mut(|r| r.push(Received::Key(NAMED[key as usize], modifiers)));
    }
    extern "C" fn paste() {
        RECEIVED.with_borrow_mut(|r| r.push(Received::Paste));
    }

    fn received(strokes: &[&'static str]) -> Vec<Vec<Received>> {
        pressed(strokes, false)
    }

    fn pressed(strokes: &[&'static str], is_held: bool) -> Vec<Vec<Received>> {
        let _guard = media::tests::exclusive();
        install_hooks(frame, mouse, scroll, key);
        PASTE.set(Some(paste));
        let mut cx = TestAppContext::build_with_text_system(TestDispatcher::new(0), None, gpui_platform::current_text_system());
        let handle = cx.open_window(size(px(480.), px(320.)), screen_view);
        cx.update_window(handle.into(), |_, window, cx| window.draw(cx).clear(cx)).unwrap();
        cx.run_until_parked();
        strokes
            .iter()
            .map(|stroke| {
                let event = KeyDownEvent { keystroke: Keystroke::parse(stroke).unwrap(), is_held, prefer_character_input: false };
                cx.update_window(handle.into(), |_, window, cx| window.dispatch_event(gpui::PlatformInput::KeyDown(event), cx)).unwrap();
                RECEIVED.take()
            })
            .collect()
    }

    #[test]
    fn a_moving_screen_is_described_ten_times_a_second_and_once_more_when_it_stops() {
        thread_local! {
            static DESCRIBED: RefCell<Vec<bool>> = RefCell::default();
            static MOVING: Cell<bool> = const { Cell::new(true) };
        }
        extern "C" fn animate(_: f32, _: f32, _: f32, _: f64) {
            DESCRIBED.with_borrow_mut(|d| d.push(access::loom_access_active()));
            if MOVING.get() {
                loom_host_redraw();
            }
        }

        let _guard = media::tests::exclusive();
        forget();
        surface::recycle();
        MOVING.set(true);
        install_hooks(animate, mouse, scroll, key);
        let mut cx = TestAppContext::build_with_text_system(TestDispatcher::new(0), None, gpui_platform::current_text_system());
        let handle = cx.open_window(size(px(480.), px(320.)), screen_view);
        let mut visual = gpui::VisualTestContext::from_window(handle.into(), &cx);
        visual.simulate_accessibility_activation();
        visual.update(|window, cx| {
            window.activate_window();
            window.draw(cx).clear(cx);
        });
        visual.run_until_parked();
        DESCRIBED.take();
        let show = |visual: &mut gpui::VisualTestContext, time: f64| {
            TEST_TIME.set(Some(time));
            visual.platform_window().simulate_frame_request(Default::default());
            visual.run_until_parked();
        };
        for frame in 0..25 {
            show(&mut visual, 10. + f64::from(frame) / 100.);
        }
        let described = DESCRIBED.take();
        assert_eq!((described.len(), described.iter().filter(|&&d| d).count()), (25, 3));

        MOVING.set(false);
        show(&mut visual, 10.25);
        TEST_TIME.set(Some(10.35));
        visual.executor().advance_clock(Duration::from_millis(100));
        visual.run_until_parked();
        show(&mut visual, 10.35);
        assert_eq!(DESCRIBED.take(), [false, true]);

        visual.executor().advance_clock(Duration::from_secs(1));
        visual.run_until_parked();
        show(&mut visual, 11.35);
        assert!(DESCRIBED.take().is_empty(), "a still screen wakes no more");

        TEST_TIME.set(None);
        drop(visual);
        drop(cx);
        forget();
        surface::recycle();
    }

    thread_local! {
        static PREPARED: Cell<u32> = const { Cell::new(0) };
        static FRAME_REDRAWS: Cell<bool> = const { Cell::new(false) };
        static MOUSE_REDRAWS: Cell<bool> = const { Cell::new(false) };
        static PACES: Cell<bool> = const { Cell::new(false) };
    }

    extern "C" fn animated_frame(_: f32, _: f32, _: f32, _: f64) {
        PREPARED.set(PREPARED.get() + 1);
        stage::loom_quad(PREPARED.get() as f32, 0., 10., 10., 0., 0., 0., 0., 0xff00_00ff, 0., 0);
        if FRAME_REDRAWS.get() {
            loom_host_redraw();
        }
        if PACES.get() {
            loom_host_pace(1. / 60.);
        } else {
            loom_host_wake(0.008);
        }
    }

    extern "C" fn animated_mouse(_: u32, _: f32, _: f32, _: u32, _: u32, _: u32) {
        if MOUSE_REDRAWS.get() {
            loom_host_redraw();
        }
    }

    struct Animated {
        frame_redraws: bool,
        mouse_redraws: Option<bool>,
        is_described: bool,
    }

    fn prepared_and_shown(animated: Animated) -> Vec<(u32, u32)> {
        let _guard = media::tests::exclusive();
        forget();
        surface::recycle();
        PREPARED.set(0);
        FRAME_REDRAWS.set(animated.frame_redraws);
        MOUSE_REDRAWS.set(animated.mouse_redraws == Some(true));
        TEST_TIME.set(Some(10.));
        install_hooks(animated_frame, animated_mouse, scroll, key);
        let mut cx = TestAppContext::build_with_text_system(TestDispatcher::new(0), None, gpui_platform::current_text_system());
        let handle = cx.open_window(size(px(480.), px(320.)), screen_view);
        let mut visual = gpui::VisualTestContext::from_window(handle.into(), &cx);
        if animated.is_described {
            visual.simulate_accessibility_activation();
        }
        visual.update(|window, cx| {
            window.activate_window();
            window.draw(cx).clear(cx);
        });
        visual.run_until_parked();
        let counts = (1..=6)
            .map(|frame| {
                let before = (PREPARED.get(), surface::snapshot().frames);
                if animated.mouse_redraws.is_some() {
                    let position = gpui::point(px(20. + frame as f32), px(40.));
                    let event = MouseMoveEvent { position, pressed_button: None, modifiers: Modifiers::default() };
                    visual.update(|window, cx| window.dispatch_event(gpui::PlatformInput::MouseMove(event), cx));
                }
                TEST_TIME.set(Some(10. + f64::from(frame) / 120.));
                visual.platform_window().simulate_frame_request(Default::default());
                visual.run_until_parked();
                (PREPARED.get() - before.0, surface::snapshot().frames - before.1)
            })
            .collect();
        TEST_TIME.set(None);
        drop(visual);
        drop(cx);
        forget();
        surface::recycle();
        counts
    }

    #[test]
    fn a_redraw_and_a_short_wake_prepare_one_frame() {
        let counts = prepared_and_shown(Animated { frame_redraws: true, mouse_redraws: None, is_described: false });
        assert_eq!(counts, [(1, 1); 6]);
    }

    #[test]
    fn a_pointer_redraw_between_animation_frames_prepares_no_second_frame() {
        let counts = prepared_and_shown(Animated { frame_redraws: false, mouse_redraws: Some(true), is_described: false });
        assert_eq!(counts, [(1, 1); 6]);
    }

    #[test]
    fn pointer_input_keeps_the_next_animation_frame_for_a_screen_reader() {
        let counts = prepared_and_shown(Animated { frame_redraws: false, mouse_redraws: Some(false), is_described: true });
        assert_eq!(counts, [(1, 1); 6]);
    }

    #[test]
    fn a_paced_picture_prepares_only_its_own_frames() {
        PACES.set(true);
        let counts = prepared_and_shown(Animated { frame_redraws: false, mouse_redraws: None, is_described: false });
        let touched = prepared_and_shown(Animated { frame_redraws: false, mouse_redraws: Some(true), is_described: false });
        PACES.set(false);
        assert_eq!(counts, [(0, 0), (1, 1), (0, 0), (1, 1), (0, 0), (1, 1)]);
        assert_eq!(touched, [(1, 1); 6]);
    }

    #[test]
    fn a_ticked_window_paints_only_when_a_frame_is_asked_for() {
        thread_local! {
            static TICKS: Cell<u32> = const { Cell::new(0) };
        }
        extern "C" fn tick() -> f64 {
            TICKS.set(TICKS.get() + 1);
            if TICKS.get() == 3 {
                loom_host_redraw();
            }
            f64::from(TICKS.get()) / 120.
        }
        extern "C" fn still(_: f32, _: f32, _: f32, _: f64) {
            PREPARED.set(PREPARED.get() + 1);
            stage::loom_quad(PREPARED.get() as f32, 0., 10., 10., 0., 0., 0., 0., 0xff00_00ff, 0., 0);
            if TICKS.get() == 3 {
                loom_host_pace(1. / 60.);
            }
        }
        let _guard = media::tests::exclusive();
        forget();
        surface::recycle();
        PREPARED.set(0);
        TICKS.set(0);
        install_hooks(still, mouse, scroll, key);
        loom_host_on_tick(tick);
        let mut cx = TestAppContext::build_with_text_system(TestDispatcher::new(0), None, gpui_platform::current_text_system());
        let handle = cx.open_window(size(px(480.), px(320.)), screen_view);
        let mut visual = gpui::VisualTestContext::from_window(handle.into(), &cx);
        visual.update(|window, cx| {
            window.activate_window();
            window.draw(cx).clear(cx);
        });
        visual.run_until_parked();
        let counts: Vec<u32> = (0..7)
            .map(|_| {
                let before = PREPARED.get();
                visual.platform_window().simulate_frame_request(Default::default());
                visual.run_until_parked();
                PREPARED.get() - before
            })
            .collect();
        drop(visual);
        drop(cx);
        forget();
        surface::recycle();
        assert_eq!((TICKS.get(), counts), (7, vec![0, 0, 1, 0, 1, 0, 0]));
    }

    #[test]
    fn a_text_is_staged_once_more_when_its_scale_stands_still() {
        thread_local! {
            static SCALE: Cell<f32> = const { Cell::new(1.) };
            static STAGED: Cell<u32> = const { Cell::new(0) };
        }
        extern "C" fn zoom(_: f32, _: f32, _: f32, _: f64) {
            STAGED.set(STAGED.get() + 1);
            stage::loom_text_paint(1, 0, 10., 30., SCALE.get(), 1., false, 0);
        }

        let _guard = media::tests::exclusive();
        forget();
        surface::recycle();
        install_hooks(zoom, mouse, scroll, key);
        let mut cx = TestAppContext::build_with_text_system(TestDispatcher::new(0), None, gpui_platform::current_text_system());
        let handle = cx.open_window(size(px(480.), px(320.)), screen_view);
        let mut visual = gpui::VisualTestContext::from_window(handle.into(), &cx);
        visual.update(|window, cx| {
            window.activate_window();
            window.draw(cx).clear(cx);
        });
        visual.run_until_parked();
        let staged = [1., 0.9, 0.9, 1.].map(|scale| {
            SCALE.set(scale);
            STAGED.set(0);
            visual.update(|window, _| request_frame(window));
            for _ in 0..5 {
                visual.platform_window().simulate_frame_request(Default::default());
                visual.run_until_parked();
            }
            STAGED.get()
        });
        assert_eq!(staged, [1, 2, 1, 1]);

        SCALE.set(0.8);
        STAGED.set(0);
        visual.update(|window, cx| {
            window.refresh();
            window.draw(cx).clear(cx);
        });
        for _ in 0..5 {
            visual.platform_window().simulate_frame_request(Default::default());
            visual.run_until_parked();
        }
        assert_eq!(STAGED.get(), 1, "a picture on its own is exact");

        drop(visual);
        drop(cx);
        forget();
        surface::recycle();
    }

    #[test]
    fn a_second_flick_before_the_next_frame_scrolls_only_at_its_own_position() {
        thread_local! {
            static SCROLLS: RefCell<Vec<(f32, bool)>> = RefCell::default();
        }
        extern "C" fn scrolled(x: f32, _: f32, _: f32, dy: f32, _: bool) {
            SCROLLS.with_borrow_mut(|events| events.push((x, dy > 0.)));
        }

        let _guard = media::tests::exclusive();
        install_hooks(frame, mouse, scrolled, key);
        let mut cx = TestAppContext::build_with_text_system(TestDispatcher::new(0), None, gpui_platform::current_text_system());
        let handle = cx.open_window(size(px(480.), px(320.)), screen_view);
        cx.update_window(handle.into(), |_, window, cx| {
            let time = now();
            for (x, dy, lift) in [(30., -10., time - 0.032), (350., 10., time - 0.016)] {
                GLIDE.with_borrow_mut(|g| {
                    g.track(0., dy, lift - 0.01);
                    g.track(0., dy, lift);
                    assert!(g.lift(lift));
                });
                glide(gpui::point(px(x), px(40.)), window);
            }
            window.simulate_next_frame(cx);
            assert_eq!(SCROLLS.take(), [(350., true)]);
            forget();
            window.simulate_next_frame(cx);
            assert!(SCROLLS.take().is_empty());
        })
        .unwrap();
    }

    #[cfg(target_os = "linux")]
    #[test]
    fn a_replacement_gesture_keeps_its_glide_when_the_old_frame_runs() {
        thread_local! {
            static OWNER: Cell<Option<f32>> = const { Cell::new(None) };
            static STEPS: RefCell<Vec<(f32, bool)>> = RefCell::default();
        }
        extern "C" fn scrolled(x: f32, _: f32, _: f32, _: f32, _: bool) {
            OWNER.set(Some(x));
        }
        extern "C" fn step(x: f32, _: f32, dx: f32, dy: f32) -> bool {
            let moves = dx != 0. || dy != 0.;
            STEPS.with_borrow_mut(|steps| steps.push((x, moves)));
            if moves {
                OWNER.get() == Some(x)
            } else {
                OWNER.set(None);
                false
            }
        }

        let _guard = media::tests::exclusive();
        install_hooks(frame, mouse, scrolled, key);
        loom_host_on_glide(step);
        let mut cx = TestAppContext::build_with_text_system(TestDispatcher::new(0), None, gpui_platform::current_text_system());
        let handle = cx.open_window(size(px(480.), px(320.)), screen_view);
        cx.update_window(handle.into(), |_, window, cx| window.draw(cx).clear(cx)).unwrap();
        cx.run_until_parked();

        let send = |window: &mut Window, cx: &mut App, dy, touch_phase| {
            let event = ScrollEvent {
                position: gpui::point(px(350.), px(40.)),
                delta: ScrollDelta::Pixels(gpui::point(px(0.), px(dy))),
                touch_phase,
                ..Default::default()
            };
            window.dispatch_event(gpui::PlatformInput::Scroll(event), cx);
        };
        cx.update_window(handle.into(), |_, window, cx| {
            for (time, frame_before_lift) in [(1., true), (12., false)] {
                TEST_TIME.set(Some(time));
                GLIDE.with_borrow_mut(|g| {
                    g.track(0., -40., time - 0.03);
                    g.track(0., -40., time - 0.02);
                    assert!(g.lift(time - 0.01));
                });
                OWNER.set(Some(30.));
                glide(gpui::point(px(30.), px(40.)), window);
                window.simulate_next_frame(cx);
                assert_eq!(STEPS.take(), [(30., true)]);

                send(window, cx, 40., gpui::TouchPhase::Moved);
                TEST_TIME.set(Some(time + 0.005));
                send(window, cx, 40., gpui::TouchPhase::Moved);
                if frame_before_lift {
                    assert_eq!(window.simulate_next_frame(cx), 1);
                }
                send(window, cx, 0., gpui::TouchPhase::Ended);
                TEST_TIME.set(Some(time + 0.021));
                assert_eq!(window.simulate_next_frame(cx), 1);
                assert_eq!(STEPS.take(), [(350., true)], "frame_before_lift={frame_before_lift}");
                assert_eq!(OWNER.get(), Some(350.));

                TEST_TIME.set(Some(time + 10.));
                window.simulate_next_frame(cx);
                assert_eq!(STEPS.take(), [(350., true)]);
                window.simulate_next_frame(cx);
                assert_eq!(STEPS.take(), [(350., false)]);
                assert_eq!(OWNER.get(), None);
                assert_eq!(window.simulate_next_frame(cx), 0);
            }
        })
        .unwrap();
        let next = cx.open_window(size(px(480.), px(320.)), screen_view);
        cx.update_window(handle.into(), |_, window, _| glide(gpui::point(px(30.), px(40.)), window)).unwrap();
        forget();
        cx.update_window(next.into(), |_, window, _| glide(gpui::point(px(350.), px(40.)), window)).unwrap();
        cx.update_window(handle.into(), |_, window, cx| window.simulate_next_frame(cx)).unwrap();
        assert!(STEPS.take().is_empty());
        cx.update_window(next.into(), |_, window, cx| window.simulate_next_frame(cx)).unwrap();
        assert_eq!(STEPS.take(), [(350., false)]);
        TEST_TIME.set(None);
        STEP.set(None);
        forget();
    }

    #[cfg(not(target_os = "macos"))]
    #[test]
    fn alternate_editing_shortcuts_reach_the_screen_as_the_usual_ones() {
        let usual = received(&["ctrl-shift-z", "ctrl-c", "ctrl-v", "ctrl-x"]);
        assert_eq!(usual, [[Received::Key("z", 19)], [Received::Key("c", 18)], [Received::Paste], [Received::Key("x", 18)]]);
        let keys = ["ctrl-y", "ctrl-insert", "shift-insert", "shift-delete"];
        assert_eq!(
            received(&keys),
            [[Received::Key("y", 18)], [Received::Key("c", 18)], [Received::Paste], [Received::Key("delete", 1)]]
        );
        field::loom_host_field(1, c"a".into(), false, 1, 1, u32::MAX, u32::MAX, 0., 0., 1., 16.);
        assert_eq!(received(&keys), usual);
        field::reset();
    }

    #[cfg(not(target_os = "macos"))]
    #[test]
    fn the_menu_key_and_shift_f10_reach_the_screen() {
        assert_eq!(received(&["menu", "shift-f10"]), [[Received::Key("menu", 0)], [Received::Key("menu", 0)]]);
        assert!(received(&["f10", "ctrl-f10", "alt-f10", "ctrl-shift-f10"]).iter().all(Vec::is_empty));
    }

    #[cfg(target_os = "macos")]
    #[test]
    fn alternate_editing_shortcuts_stay_off_on_macos() {
        assert_eq!(
            received(&["ctrl-y", "ctrl-insert", "shift-insert", "shift-delete"]),
            [vec![], vec![], vec![], vec![Received::Key("delete", 1)]]
        );
    }

    #[cfg(not(target_os = "macos"))]
    #[test]
    fn control_letters_and_digits_reach_the_screen() {
        assert_eq!(
            received(&["ctrl-f", "ctrl-shift-j", "ctrl-0", "ctrl-9"]),
            [[Received::Key("f", 18)], [Received::Key("j", 19)], [Received::Key("0", 18)], [Received::Key("9", 18)]]
        );
        assert!(received(&["f", "shift-f", "1", "alt-f", "ctrl-alt-f", "ctrl-alt-2", "ctrl-."]).iter().all(Vec::is_empty));
        assert!(NAMED.iter().enumerate().all(|(at, name)| NAMED.iter().position(|n| n == name) == Some(at)));
    }

    #[cfg(target_os = "macos")]
    #[test]
    fn command_letters_stay_with_the_window_on_macos() {
        assert!(received(&["cmd-f", "ctrl-f", "cmd-1"]).iter().all(Vec::is_empty));
    }

    #[test]
    fn space_reaches_the_screen_unless_a_field_or_the_window_menu_needs_it() {
        assert_eq!(received(&["space", "shift-space", "alt-space"]), [vec![Received::Key("space", 0)], vec![Received::Key("space", 1)], vec![]]);
        field::loom_host_field(1, c"a".into(), false, 1, 1, u32::MAX, u32::MAX, 0., 0., 1., 16.);
        assert_eq!(received(&["space", "left"]), [vec![], vec![Received::Key("left", 0)]]);
        field::reset();
    }

    #[test]
    fn a_glide_stopped_by_a_click_or_key_tells_the_screen_once() {
        thread_local! {
            static STEPS: RefCell<Vec<bool>> = RefCell::default();
        }
        extern "C" fn step(_: f32, _: f32, dx: f32, dy: f32) -> bool {
            STEPS.with_borrow_mut(|steps| steps.push(dx != 0. || dy != 0.));
            true
        }

        let _guard = media::tests::exclusive();
        install_hooks(frame, mouse, scroll, key);
        loom_host_on_glide(step);
        let mut cx = TestAppContext::build_with_text_system(TestDispatcher::new(0), None, gpui_platform::current_text_system());
        let handle = cx.open_window(size(px(480.), px(320.)), screen_view);
        cx.update_window(handle.into(), |_, window, cx| window.draw(cx).clear(cx)).unwrap();
        cx.run_until_parked();
        cx.update_window(handle.into(), |_, window, cx| {
            let position = gpui::point(px(30.), px(40.));
            let click = MouseDownEvent { button: MouseButton::Left, position, modifiers: Modifiers::default(), click_count: 1, first_mouse: false };
            let press = KeyDownEvent { keystroke: Keystroke::parse("down").unwrap(), is_held: false, prefer_character_input: false };
            for event in [gpui::PlatformInput::MouseDown(click), gpui::PlatformInput::KeyDown(press)] {
                let time = now();
                GLIDE.with_borrow_mut(|g| {
                    g.track(0., -40., time - 0.03);
                    g.track(0., -40., time - 0.02);
                    assert!(g.lift(time - 0.01));
                });
                glide(position, window);
                window.simulate_next_frame(cx);
                window.dispatch_event(event, cx);
                for _ in 0..3 {
                    window.simulate_next_frame(cx);
                }
                assert_eq!(STEPS.take(), [true, false]);
            }
        })
        .unwrap();
        STEP.set(None);
        forget();
    }

    #[test]
    fn a_glide_ends_when_the_screen_has_nothing_left_to_move() {
        thread_local! {
            static STEPS: Cell<u32> = const { Cell::new(0) };
        }
        extern "C" fn step(_: f32, _: f32, _: f32, _: f32) -> bool {
            STEPS.set(STEPS.get() + 1);
            STEPS.get() < 3
        }

        let _guard = media::tests::exclusive();
        install_hooks(frame, mouse, scroll, key);
        loom_host_on_glide(step);
        let mut cx = TestAppContext::build_with_text_system(TestDispatcher::new(0), None, gpui_platform::current_text_system());
        let handle = cx.open_window(size(px(480.), px(320.)), screen_view);
        cx.update_window(handle.into(), |_, window, cx| {
            let time = now();
            GLIDE.with_borrow_mut(|g| {
                g.track(0., -40., time - 0.02);
                g.track(0., -40., time - 0.01);
                assert!(g.lift(time));
            });
            glide(gpui::point(px(30.), px(40.)), window);
            for _ in 0..6 {
                window.simulate_next_frame(cx);
            }
        })
        .unwrap();
        STEP.set(None);
        assert_eq!(STEPS.get(), 3);
        assert!(!GLIDE.with_borrow(Glide::is_moving));
        forget();
    }

    #[cfg(target_os = "linux")]
    #[test]
    fn a_screen_that_takes_the_lift_stops_the_glide() {
        thread_local! {
            static LIFTS: Cell<u32> = const { Cell::new(0) };
        }
        extern "C" fn taken() -> bool {
            LIFTS.set(LIFTS.get() + 1);
            true
        }
        extern "C" fn left() -> bool {
            LIFTS.set(LIFTS.get() + 1);
            loom_host_redraw();
            false
        }
        let _guard = media::tests::exclusive();
        install_hooks(frame, mouse, scroll, key);
        let mut cx = TestAppContext::build_with_text_system(TestDispatcher::new(0), None, gpui_platform::current_text_system());
        let handle = cx.open_window(size(px(480.), px(320.)), screen_view);
        cx.update_window(handle.into(), |_, window, cx| window.draw(cx).clear(cx)).unwrap();
        cx.run_until_parked();
        for (hook, glides) in [(taken as extern "C" fn() -> bool, false), (left, true)] {
            loom_host_on_lift(hook);
            GLIDE.with_borrow_mut(Glide::stop);
            LIFTS.set(0);
            let mut send = |dx: f32, touch_phase| {
                let event = ScrollEvent {
                    position: gpui::point(px(50.), px(50.)),
                    delta: ScrollDelta::Pixels(gpui::point(px(dx), px(0.))),
                    touch_phase,
                    ..Default::default()
                };
                cx.update_window(handle.into(), |_, window, cx| window.dispatch_event(gpui::PlatformInput::Scroll(event), cx)).unwrap();
                std::thread::sleep(Duration::from_millis(5));
            };
            for _ in 0..4 {
                send(-40., gpui::TouchPhase::Moved);
            }
            assert_eq!(LIFTS.get(), 0);
            send(0., gpui::TouchPhase::Ended);
            assert_eq!(LIFTS.get(), 1);
            assert!(!PENDING.with_borrow(|p| p.redraw));
            assert_eq!(GLIDE.with_borrow(Glide::is_moving), glides);
        }
        LIFT.set(None);
        GLIDE.with_borrow_mut(Glide::stop);
    }

    #[cfg(target_os = "macos")]
    #[test]
    fn momentum_glides_until_the_screen_stops_it_or_fingers_return() {
        use gpui::TouchPhase::{Ended, Moved, Started};
        #[derive(Debug, PartialEq)]
        enum Got {
            Scroll(f32),
            Glide(f32),
        }
        thread_local! {
            static GOT: RefCell<Vec<Got>> = RefCell::default();
            static TAKES: Cell<bool> = const { Cell::new(false) };
        }
        extern "C" fn scrolled(_: f32, _: f32, _: f32, dy: f32, _: bool) {
            GOT.with_borrow_mut(|got| got.push(Got::Scroll(dy)));
        }
        extern "C" fn glided(_: f32, _: f32, _: f32, dy: f32) -> bool {
            GOT.with_borrow_mut(|got| got.push(Got::Glide(dy)));
            dy.abs() > 1.
        }
        extern "C" fn lifted() -> bool {
            TAKES.get()
        }
        let _guard = media::tests::exclusive();
        install_hooks(frame, mouse, scrolled, key);
        loom_host_on_lift(lifted);
        loom_host_on_glide(glided);
        let mut cx = TestAppContext::build_with_text_system(TestDispatcher::new(0), None, gpui_platform::current_text_system());
        let handle = cx.open_window(size(px(480.), px(320.)), screen_view);
        cx.update_window(handle.into(), |_, window, cx| window.draw(cx).clear(cx)).unwrap();
        cx.run_until_parked();
        let mut got = |takes: bool, events: &[(f64, f32, gpui::TouchPhase)]| {
            TAKES.set(takes);
            MOMENTUM.take();
            for (time, dy, touch_phase) in events {
                TEST_TIME.set(Some(*time));
                let event = ScrollEvent {
                    position: gpui::point(px(50.), px(50.)),
                    delta: ScrollDelta::Pixels(gpui::point(px(0.), px(*dy))),
                    touch_phase: *touch_phase,
                    ..Default::default()
                };
                cx.update_window(handle.into(), |_, window, cx| window.dispatch_event(gpui::PlatformInput::Scroll(event), cx)).unwrap();
            }
            GOT.take()
        };
        let flick = [(0., -9., Started), (0.01, -8., Moved), (0.02, 0., Ended)];
        let with = |events: &[(f64, f32, gpui::TouchPhase)]| [&flick[..], events].concat();
        let fingers = || vec![Got::Scroll(-9.), Got::Scroll(-8.)];
        let after = |events: Vec<Got>| fingers().into_iter().chain(events).collect::<Vec<_>>();
        assert_eq!(got(false, &with(&[(0.03, 0., Moved), (0.04, -7., Moved), (0.05, -6., Moved), (0.06, 0., Moved), (0.07, -5., Moved)])),
            after(vec![Got::Glide(-7.), Got::Glide(-6.), Got::Glide(0.)]));
        assert_eq!(got(false, &with(&[(0.03, -1., Moved), (0.04, -7., Moved)])), after(vec![Got::Glide(-1.)]));
        assert_eq!(got(true, &with(&[(0.03, -7., Moved), (0.2, -6., Moved), (0.4, -5., Moved)])), fingers());
        assert_eq!(got(true, &with(&[(0.03, -7., Moved), (0.04, -4., Started), (0.05, -3., Moved)])), after(vec![Got::Scroll(-4.), Got::Scroll(-3.)]));
        assert_eq!(got(false, &with(&[(0.5, -7., Moved)])), after(vec![Got::Scroll(-7.)]));
        TEST_TIME.set(None);
        LIFT.set(None);
        STEP.set(None);
        forget();
    }

    #[test]
    fn a_cancelled_scroll_reports_neither_a_delta_nor_a_lift() {
        use gpui::TouchPhase::{Cancelled, Ended, Moved};
        thread_local! {
            static EVENTS: RefCell<Vec<gpui::TouchPhase>> = RefCell::default();
        }
        extern "C" fn moved(_: f32, _: f32, _: f32, _: f32, _: bool) {
            EVENTS.with_borrow_mut(|events| events.push(Moved));
        }
        extern "C" fn cancelled() {
            EVENTS.with_borrow_mut(|events| events.push(Cancelled));
        }
        extern "C" fn lifted() -> bool {
            EVENTS.with_borrow_mut(|events| events.push(Ended));
            true
        }
        let _guard = media::tests::exclusive();
        install_hooks(frame, mouse, moved, key);
        loom_host_on_lift(lifted);
        loom_host_on_scroll_cancel(cancelled);
        let mut cx = TestAppContext::build_with_text_system(TestDispatcher::new(0), None, gpui_platform::current_text_system());
        let handle = cx.open_window(size(px(480.), px(320.)), screen_view);
        cx.update_window(handle.into(), |_, window, cx| window.draw(cx).clear(cx)).unwrap();
        cx.run_until_parked();
        for (dx, touch_phase) in [(60., Moved), (0., Cancelled), (30., Moved), (5., Cancelled), (-60., Moved), (0., Ended)] {
            let event = ScrollEvent {
                position: gpui::point(px(50.), px(50.)),
                delta: ScrollDelta::Pixels(gpui::point(px(dx), px(0.))),
                touch_phase,
                ..Default::default()
            };
            cx.update_window(handle.into(), |_, window, cx| window.dispatch_event(gpui::PlatformInput::Scroll(event), cx)).unwrap();
        }
        LIFT.set(None);
        SCROLL_CANCEL.set(None);
        assert_eq!(EVENTS.take(), [Moved, Cancelled, Moved, Cancelled, Moved, Ended]);
    }

    #[test]
    fn a_held_key_is_marked_as_repeated() {
        assert_eq!(pressed(&["down", "shift-down"], true), [[Received::Key("down", 32)], [Received::Key("down", 33)]]);
    }

    #[test]
    fn pointer_and_key_input_is_reported_before_the_screen_handles_it() {
        thread_local! {
            static COUNT: Cell<u32> = const { Cell::new(0) };
        }
        extern "C" fn count() {
            COUNT.set(COUNT.get() + 1);
        }
        let _guard = media::tests::exclusive();
        install_hooks(frame, mouse, scroll, key);
        super::super::idle::loom_input_observe(count);
        let mut cx = TestAppContext::build_with_text_system(TestDispatcher::new(0), None, gpui_platform::current_text_system());
        cx.update(super::super::idle::watch);
        let handle = cx.open_window(size(px(480.), px(320.)), screen_view);
        cx.update_window(handle.into(), |_, window, cx| window.draw(cx).clear(cx)).unwrap();
        cx.run_until_parked();
        let position = gpui::point(px(20.), px(20.));
        let mut reported = |input| {
            COUNT.set(0);
            cx.update_window(handle.into(), |_, window, cx| window.dispatch_event(input, cx)).unwrap();
            COUNT.get() > 0
        };
        let pressed = |stroke| gpui::PlatformInput::KeyDown(KeyDownEvent { keystroke: Keystroke::parse(stroke).unwrap(), is_held: false, prefer_character_input: false });
        assert!(reported(gpui::PlatformInput::MouseMove(MouseMoveEvent { position, pressed_button: None, modifiers: Modifiers::default() })));
        assert!(reported(gpui::PlatformInput::Scroll(ScrollEvent { position, ..Default::default() })));
        assert!(reported(pressed("down")));
        assert!(reported(pressed("q")));
        assert!(!reported(gpui::PlatformInput::MouseExited(MouseExitEvent { position, pressed_button: None, modifiers: Modifiers::default() })));
    }

    #[test]
    fn text_typed_without_a_field_has_no_session() {
        thread_local! {
            static TYPED: RefCell<Vec<(u32, u32)>> = RefCell::default();
        }
        extern "C" fn edited(kind: u32, session: u32, _: u32, _: u32, _: char_p::Raw, _: u32, _: u32) {
            TYPED.with_borrow_mut(|typed| typed.push((kind, session)));
        }
        extern "C" fn rect(_: u32, _: u32, _: u32) -> field::LoomHostRect {
            field::LoomHostRect::default()
        }
        extern "C" fn index(_: u32, _: f32, _: f32) -> u32 {
            0
        }
        let _guard = media::tests::exclusive();
        install_hooks(frame, mouse, scroll, key);
        field::reset();
        field::loom_host_text_input(edited, rect, index);
        let mut cx = TestAppContext::build_with_text_system(TestDispatcher::new(0), None, gpui_platform::current_text_system());
        let handle = cx.open_window(size(px(480.), px(320.)), screen_view);
        cx.update_window(handle.into(), |_, window, cx| window.draw(cx).clear(cx)).unwrap();
        cx.run_until_parked();
        let mut press = |key: &str, text: Option<&str>, modifiers| {
            let keystroke = Keystroke { modifiers, key: key.into(), key_char: text.map(Into::into) };
            let event = KeyDownEvent { keystroke, is_held: false, prefer_character_input: false };
            cx.update_window(handle.into(), |_, window, cx| window.dispatch_event(gpui::PlatformInput::KeyDown(event), cx)).unwrap();
            TYPED.take()
        };
        assert_eq!(press("d", Some("d"), Modifiers::default()), [(0, 0)]);
        assert_eq!(press("d", Some("D"), Modifiers::shift()), [(0, 0)]);
        assert!(press("d", Some("d"), Modifiers::control()).is_empty());
        assert!(press("tab", Some("\t"), Modifiers::default()).is_empty());
        assert!(press("f5", None, Modifiers::default()).is_empty());
        assert!(press("space", Some(" "), Modifiers::default()).is_empty());
        RECEIVED.take();
        field::reset();
    }

    #[test]
    fn shortcuts_with_other_modifiers_keep_their_meaning() {
        assert_eq!(
            received(&["delete", "insert", "ctrl-alt-y", "ctrl-shift-insert"]),
            [vec![Received::Key("delete", 0)], vec![], vec![], vec![]]
        );
    }

    #[test]
    fn the_title_follows_the_screen() {
        let mut cx = TestAppContext::build_with_text_system(TestDispatcher::new(0), None, gpui_platform::current_text_system());
        let handle = cx.open_window(size(px(480.), px(320.)), screen_view);
        loom_host_title(c"Settings".into());
        cx.update_window(handle.into(), |_, window, cx| settle(window, cx)).unwrap();
        let mut visual = gpui::VisualTestContext::from_window(handle.into(), &cx);
        assert_eq!(visual.window_title().as_deref(), Some("Settings"));
        visual.update(settle);
        assert_eq!(visual.window_title().as_deref(), Some("Settings"));
    }

    #[test]
    fn requests_reach_a_window_that_draws_no_frames() {
        thread_local! { static SEEN: RefCell<Vec<(bool, bool)>> = const { RefCell::new(Vec::new()) }; }
        extern "C" fn seen(active: bool, visible: bool) {
            SEEN.with_borrow_mut(|s| s.push((active, visible)));
        }
        loom_host_presence(seen);
        let mut cx = TestAppContext::build_with_text_system(TestDispatcher::new(0), None, gpui_platform::current_text_system());
        let handle = cx.open_window(size(px(480.), px(320.)), screen_view);
        cx.run_until_parked();
        let any = handle.into();
        SEEN.take();
        cx.simulate_window_visibility_change(any, gpui::WindowVisibility::Hidden);
        gpui::VisualTestContext::from_window(any, &cx).deactivate_window();
        assert_eq!(SEEN.take().last(), Some(&(false, false)));

        loom_host_hide();
        loom_host_activate();
        loom_host_attention();
        assert!(PENDING.with_borrow(|p| p.activate && p.attention && !p.hide && !p.redraw));
        cx.update_window(any, |_, window, cx| settle(window, cx)).unwrap();
        cx.run_until_parked();
        assert_eq!(SEEN.take(), [(true, false)]);
        assert!(PENDING.with_borrow(|p| !p.activate && !p.attention && !p.hide));
        cx.simulate_window_visibility_change(any, gpui::WindowVisibility::Visible);
        assert_eq!(SEEN.take(), [(true, true)]);
        PRESENCE.set(None);
    }
}
