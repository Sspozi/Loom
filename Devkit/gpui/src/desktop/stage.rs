mod conic;
mod layer;
mod drawing;
pub(super) mod soft;

use super::{
    backdrop::Backdrop,
    blend::{Blend, MAX_STOPS, Pattern},
    glass::{Glass, loom_glass_supported},
    group::{self, Group},
    media, pointer, shader, text,
    turn::Turned,
    window::loom_host_redraw,
};
use gpui::{
    Background, BorderStyle, Bounds, BoxShadow, ContentMask, CornerCurve, Corners, Edges, FillOptions,
    FillRule, Hsla, LineCap, LineJoin, Path, PathBuilder, PathStyle, Pixels, Point, StrokeOptions, Window,
    fill, linear_color_stop, linear_gradient, point, px, quad, rgba, size,
};
use safer_ffi::prelude::*;
use std::{
    cell::RefCell,
    hash::{DefaultHasher, Hash, Hasher},
    mem::take,
    rc::Rc,
};
use text::finite;

const MAX_ITEMS: usize = 200_000;
const PATH_CACHE_ENTRIES: usize = 256;
const PATH_CACHE_STEPS: usize = 12;
const MITER_LIMIT: f32 = 4.;
const SPARE_ITEM_BUFFERS: usize = 2;
const SHRINK_ITEM_BYTES: usize = 16 * 1024;
const SHRINK_LOW_FRAMES: u8 = 64;
const MIN_SHRUNK_ITEMS: usize = 64;
const MAX_RETAINED_STOPS: usize = 64;
const SHRUNK_STOPS: usize = 8;

type Stop = (f32, Hsla);

#[derive_ReprC]
#[repr(C)]
#[derive(Clone, Copy, PartialEq)]
pub struct LoomSpeck {
    pub x: f32,
    pub y: f32,
    pub w: f32,
    pub h: f32,
    pub color: u32,
}

impl LoomSpeck {
    fn bounds(&self) -> Bounds<Pixels> {
        rect(self.x, self.y, self.w, self.h)
    }
}

#[derive(Clone, Copy, PartialEq)]
enum Fill {
    Solid(Hsla),
    Gradient { angle: f32, start: u32, len: u16 },
}

#[derive(Clone, Copy, PartialEq)]
enum Step {
    Move(f32, f32),
    Line(f32, f32),
    Cubic([f32; 6]),
    Close,
}

#[derive(PartialEq)]
enum Shape {
    Masked(Box<Shape>, std::sync::Arc<[Bounds<Pixels>]>),
    Quad(Bounds<Pixels>, Corners<Pixels>, Fill, Edges<Pixels>, Hsla),
    Specks(Box<[LoomSpeck]>),
    Shadow(Bounds<Pixels>, Corners<Pixels>, BoxShadow),
    Path(Outline, Fill),
    Text(u32, u32, f32, f32, f32, bool, f32, Option<Hsla>),
    Image(media::Draw),
    Glass(Glass),
    Blend(Blend, Bounds<Pixels>, Corners<Pixels>, Fill),
    Pattern(Box<Pattern>),
    Backdrop(Box<Backdrop>),
    Turned(Rc<Turned>),
    Group(Group, Bounds<Pixels>),
}

#[derive(Clone)]
struct Outline {
    path: Path,
    bounds: Bounds<Pixels>,
    area: Bounds<Pixels>,
    key: u64,
}

#[derive(Clone, Copy, PartialEq, Hash)]
enum PathStyleKey {
    Fill(bool),
    Stroke { width: u32, cap: u32, join: u32 },
}

struct CachedPath {
    style: PathStyleKey,
    steps: Vec<Step>,
    outline: Outline,
}

impl PartialEq for Outline {
    fn eq(&self, other: &Self) -> bool {
        self.key == other.key
    }
}

#[derive(PartialEq)]
struct Item {
    clip: Bounds<Pixels>,
    shape: Shape,
    curve: CornerCurve,
}

#[derive(Default)]
struct Frame {
    items: Vec<Item>,
    stops: Vec<Stop>,
}

#[derive(Default)]
struct Stage {
    conics: conic::Cache,
    drawings: drawing::Drawings,
    layers: soft::Layers,
    scale: f32,
    frame: Frame,
    spares: Vec<Frame>,
    oversized_cap: usize,
    low_frames: u8,
    clips: Vec<Bounds<Pixels>>,
    stops: Vec<Stop>,
    angle: f32,
    steps: Vec<Step>,
    dash: Vec<Pixels>,
    paths: Vec<Option<CachedPath>>,
    cursor: u32,
    blend: Option<Blend>,
    curve: CornerCurve,
    groups: Vec<(Bounds<Pixels>, usize)>,
    layering: layer::Open,
    text_scales: [Vec<f32>; 2],
    is_single: bool,
}

#[derive(Clone, Default)]
pub struct Scene {
    frame: Option<Rc<Frame>>,
    cursor: u32,
}

impl PartialEq for Scene {
    fn eq(&self, other: &Self) -> bool {
        self.cursor == other.cursor
            && match (&self.frame, &other.frame) {
                (Some(a), Some(b)) if Rc::ptr_eq(a, b) => true,
                _ => self.items() == other.items() && self.stops() == other.stops(),
            }
    }
}

impl Drop for Scene {
    fn drop(&mut self) {
        let Some(rc) = self.frame.take() else { return };
        let Ok(mut frame) = Rc::try_unwrap(rc) else { return };
        if frame.items.capacity() == 0 && frame.stops.capacity() == 0 {
            return;
        }
        frame.items.clear();
        frame.stops.clear();
        let _ = STAGE.try_with(|stage| {
            if let Ok(mut s) = stage.try_borrow_mut() {
                s.recycle(frame);
            }
        });
    }
}

thread_local! {
    static STAGE: RefCell<Stage> = RefCell::default();
}

fn oversized_items(capacity: usize) -> bool {
    capacity * size_of::<Item>() > SHRINK_ITEM_BYTES
}

fn oversized_stops(capacity: usize) -> bool {
    capacity * size_of::<Stop>() > SHRINK_ITEM_BYTES
}

pub fn begin(viewport: Bounds<Pixels>, scale: f32) {
    shader::begin();
    STAGE.with_borrow_mut(|s| {
        s.scale = scale;
        s.layers.begin();
        s.frame.items.clear();
        s.frame.stops.clear();
        if s.frame.items.capacity() == 0
            && let Some(best) = s
                .spares
                .iter()
                .enumerate()
                .max_by_key(|(_, spare)| spare.items.capacity())
                .map(|(index, _)| index)
        {
            s.frame = s.spares.swap_remove(best);
        }
        s.clips.clear();
        s.clips.push(viewport);
        s.stops.clear();
        s.angle = 0.;
        s.steps.clear();
        s.dash.clear();
        s.cursor = 0;
        s.blend = None;
        s.curve = CornerCurve::Circular;
        s.groups.clear();
        s.layering.clear();
        s.text_scales.swap(0, 1);
        s.text_scales[0].clear();
    });
}

pub fn expect_single_frame() {
    stage(|s| s.is_single = true);
}

pub fn end() -> Scene {
    STAGE.with_borrow_mut(|s| {
        s.is_single = false;
        let cap = s.frame.items.capacity();
        let used = s.frame.items.len();
        let stops_used = s.frame.stops.len();
        let local_peak = s.spares.iter().map(|f| f.items.capacity()).fold(cap, usize::max);
        if oversized_items(local_peak) {
            s.oversized_cap = s.oversized_cap.max(local_peak);
        }
        if oversized_items(s.oversized_cap) {
            if used <= s.oversized_cap / 4 {
                s.low_frames = s.low_frames.saturating_add(1);
                if s.low_frames >= SHRINK_LOW_FRAMES {
                    if oversized_items(cap) {
                        s.frame.items.shrink_to(used.max(MIN_SHRUNK_ITEMS));
                    }
                    if oversized_stops(s.frame.stops.capacity()) && stops_used <= s.frame.stops.capacity() / 4 {
                        s.frame.stops.shrink_to(stops_used.max(MIN_SHRUNK_ITEMS));
                    }
                    for spare in &mut s.spares {
                        if oversized_items(spare.items.capacity()) {
                            spare.items.shrink_to(MIN_SHRUNK_ITEMS);
                        }
                        if oversized_stops(spare.stops.capacity()) {
                            spare.stops.shrink_to(MIN_SHRUNK_ITEMS);
                        }
                    }
                    let clear_after = SHRINK_LOW_FRAMES + SPARE_ITEM_BUFFERS as u8;
                    if s.low_frames >= clear_after
                        && !oversized_items(s.frame.items.capacity())
                        && !s.spares.iter().any(|spare| oversized_items(spare.items.capacity()))
                    {
                        s.oversized_cap = 0;
                        s.low_frames = 0;
                    }
                }
            } else {
                s.low_frames = 0;
            }
        }
        let frame = (!s.frame.items.is_empty()).then(|| Rc::new(take(&mut s.frame)));
        Scene { frame, cursor: pointer::show(s.cursor) }
    })
}

pub fn reset() {
    group::reset();
    STAGE.with_borrow_mut(|s| *s = Stage::default());
}

pub fn sweep(cx: &mut gpui::App, window: &mut Window) {
    stage(|s| {
        s.conics.sweep(|data| cx.drop_image(data, Some(window)));
        s.drawings.sweep(|data| cx.drop_image(data, Some(window)));
        s.layers.sweep(|data| cx.drop_image(data, Some(window)));
    });
}

impl Scene {
    fn items(&self) -> &[Item] {
        self.frame.as_deref().map_or(&[], |f| f.items.as_slice())
    }

    fn stops(&self) -> &[Stop] {
        self.frame.as_deref().map_or(&[], |f| f.stops.as_slice())
    }

    pub fn len(&self) -> u32 {
        self.items().len() as u32
    }
}

pub fn rect(x: f32, y: f32, w: f32, h: f32) -> Bounds<Pixels> {
    Bounds::new(point(px(finite(x)), px(finite(y))), size(px(finite(w).max(0.)), px(finite(h).max(0.))))
}

pub fn corners(a: f32, b: f32, c: f32, d: f32) -> Corners<Pixels> {
    let r = |v| px(finite(v).max(0.));
    Corners { top_left: r(a), top_right: r(b), bottom_right: r(c), bottom_left: r(d) }
}

impl Stage {
    fn visible_clip(&self, bounds: Option<Bounds<Pixels>>) -> Option<Bounds<Pixels>> {
        let &clip = self.clips.last()?;
        if self.frame.items.len() >= MAX_ITEMS || clip.is_empty() || bounds.is_some_and(|b| !b.intersects(&clip)) {
            return None;
        }
        Some(clip)
    }

    fn zooms(&mut self, scale: f32) -> bool {
        if scale == 1. {
            return false;
        }
        let [now, before] = &mut self.text_scales;
        now.push(scale);
        !self.is_single && before.get(now.len() - 1) != Some(&scale)
    }

    fn push(&mut self, bounds: Option<Bounds<Pixels>>, shape: Shape) {
        let curve = take(&mut self.curve);
        let Some(clip) = self.visible_clip(bounds) else { return };
        self.frame.items.push(Item { clip, shape, curve });
    }

    fn recycle(&mut self, mut frame: Frame) {
        if self.low_frames >= SHRINK_LOW_FRAMES {
            if oversized_items(frame.items.capacity()) {
                frame.items.shrink_to(MIN_SHRUNK_ITEMS);
            }
            if oversized_stops(frame.stops.capacity()) {
                frame.stops.shrink_to(MIN_SHRUNK_ITEMS);
            }
        } else if oversized_items(frame.items.capacity()) {
            self.oversized_cap = self.oversized_cap.max(frame.items.capacity());
        }
        if self.frame.items.capacity() == 0 && self.frame.stops.capacity() == 0 {
            self.frame = frame;
            return;
        }
        if self.frame.items.is_empty() && frame.items.capacity() > self.frame.items.capacity() {
            std::mem::swap(&mut self.frame, &mut frame);
        }
        if self.spares.len() < SPARE_ITEM_BUFFERS {
            self.spares.push(frame);
        } else if let Some(smallest) = self.spares.iter_mut().min_by_key(|spare| spare.items.capacity())
            && frame.items.capacity() > smallest.items.capacity()
        {
            *smallest = frame;
        }
    }

    fn clear_stops(&mut self, count: usize) {
        self.stops.clear();
        if self.stops.capacity() > MAX_RETAINED_STOPS && count <= SHRUNK_STOPS {
            self.stops.shrink_to(SHRUNK_STOPS);
        }
    }

    fn fill(&mut self, color: u32) -> Fill {
        let count = self.stops.len();
        let fill = match self.stops.as_slice() {
            [] => Fill::Solid(rgba(color).into()),
            [(_, color)] => Fill::Solid(*color),
            stops => {
                let start = self.frame.stops.len() as u32;
                let len = stops.len() as u16;
                self.frame.stops.extend_from_slice(stops);
                Fill::Gradient { angle: self.angle, start, len }
            }
        };
        self.clear_stops(count);
        fill
    }
}

fn two(angle: f32, a: Stop, b: Stop) -> Background {
    linear_gradient(angle, linear_color_stop(a.1, a.0), linear_color_stop(b.1, b.0))
}

fn each_layer(
    quad: Option<(Bounds<Pixels>, Corners<Pixels>)>,
    angle: f32,
    stops: &[Stop],
    mut f: impl FnMut(Option<Bounds<Pixels>>, Stop, Stop, bool),
) {
    let many = stops.len() > 2;
    let opaque = many && stops.iter().all(|stop| stop.1.a >= 1.);
    let angle_from_x_axis = angle % 360. - 90.;
    let axis_aligned = angle_from_x_axis % 90. == 0.;
    if many
        && let Some((bounds, radii)) = quad
        && (axis_aligned || !opaque || radii != Corners::default())
        && strip(bounds, angle, 0., 1.).is_some()
    {
        let last = stops.len() - 2;
        for (i, pair) in stops.windows(2).enumerate() {
            let from = if i == 0 { 0. } else { pair[0].0 };
            let to = if i == last { 1. } else { pair[1].0 };
            if let Some(mask) = strip(bounds, angle, from, to) {
                f(Some(mask), pair[0], pair[1], true);
            }
        }
        return;
    }
    if opaque {
        let last = stops.len() - 2;
        for (i, pair) in stops.windows(2).enumerate() {
            let from = if i == 0 { pair[0].1 } else { Hsla { a: 0., ..pair[1].1 } };
            f(None, (pair[0].0, from), pair[1], i == last);
        }
        return;
    }
    f(None, stops[0], stops[stops.len() - 1], true);
}

#[cfg(test)]
fn layers(
    quad: Option<(Bounds<Pixels>, Corners<Pixels>)>,
    angle: f32,
    stops: &[Stop],
) -> Vec<(Option<Bounds<Pixels>>, Stop, Stop)> {
    let mut out = Vec::new();
    each_layer(quad, angle, stops, |mask, from, to, _| out.push((mask, from, to)));
    out
}

const QUAD_CELLS: f32 = 1024.;
const PATH_CELLS: f32 = 128.;

fn needs_cells(bounds: Bounds<Pixels>, quad: bool, angle: f32, stops: &[Stop]) -> bool {
    stops.len() > 2 && !(quad && strip(bounds, angle, 0., 1.).is_some()) && stops.iter().any(|stop| stop.1.a < 1.)
}

fn cells(bounds: Bounds<Pixels>, area: Bounds<Pixels>, scale: f32, angle: f32, stops: &[Stop], limit: f32) -> Vec<(Bounds<Pixels>, Stop, Stop)> {
    let mut reached = f32::NEG_INFINITY;
    let stops: Vec<Stop> = stops
        .iter()
        .map(|stop| {
            reached = reached.max(stop.0);
            (reached, stop.1)
        })
        .collect();
    let (sin, cos) = angle.to_radians().sin_cos();
    let (dx, dy) = (sin, -cos);
    let (width, height) = (f32::from(bounds.size.width) * scale, f32::from(bounds.size.height) * scale);
    let length = (dx * width).abs() + (dy * height).abs();
    if area.is_empty() {
        return Vec::new();
    }
    if length <= 0. {
        return vec![(area, stops[0], stops[1])];
    }
    let rows = dx.abs() >= dy.abs();
    let (main, cross) = if rows { (dx, dy) } else { (dy, dx) };
    let device = |from: Pixels, to: Pixels| ((f32::from(from) * scale).floor(), (f32::from(to) * scale).ceil());
    let (across, down) = (device(area.left(), area.right()), device(area.top(), area.bottom()));
    let ((left, right), (top, bottom)) = if rows { (across, down) } else { (down, across) };
    let center = bounds.center();
    let (x, y) = (f32::from(center.x) * scale, f32::from(center.y) * scale);
    let (middle, level) = if rows { (x, y) } else { (y, x) };
    let last = stops.len() - 2;
    let lit = stops.windows(2).filter(|pair| pair[0].1.a > 0. || pair[1].1.a > 0.).count();
    let step = ((bottom - top) * lit as f32 / limit).ceil().max(1.);
    let step = if cross.abs() < 1e-3 { bottom - top } else { step };
    let mut cells = Vec::new();
    let mut row = top;
    while row < bottom {
        let end = (row + step).min(bottom);
        let edge = |at: f32| {
            let along = (at - 0.5) * length - cross * ((row + end) / 2. - level);
            (middle + along / main).round().clamp(left, right)
        };
        for (i, pair) in stops.windows(2).enumerate() {
            if pair[0].1.a <= 0. && pair[1].1.a <= 0. {
                continue;
            }
            let (start, stop) = if main > 0. { (left, right) } else { (right, left) };
            let from = if i == 0 { start } else { edge(pair[0].0) };
            let to = if i == last { stop } else { edge(pair[1].0) };
            let (low, high) = (from.min(to), from.max(to));
            if high > low {
                let cell = |v: f32| px(v / scale);
                let bounds = if rows {
                    Bounds::new(point(cell(low), cell(row)), size(cell(high - low), cell(end - row)))
                } else {
                    Bounds::new(point(cell(row), cell(low)), size(cell(end - row), cell(high - low)))
                };
                cells.push((bounds, pair[0], pair[1]));
            }
        }
        row = end;
    }
    cells
}

impl Fill {
    fn paint(
        &self,
        stops: &[Stop],
        window: &mut Window,
        bounds: Bounds<Pixels>,
        area: Bounds<Pixels>,
        radii: Option<Corners<Pixels>>,
        draw: impl Fn(&mut Window, Background, bool),
    ) {
        match *self {
            Fill::Solid(color) => draw(window, color.into(), true),
            Fill::Gradient { angle, start, len } => {
                let slice = &stops[start as usize..start as usize + usize::from(len)];
                if let [a, b] = *slice {
                    draw(window, two(angle, a, b), true);
                    return;
                }
                if needs_cells(bounds, radii.is_some(), angle, slice) {
                    let limit = if radii.is_some() { QUAD_CELLS } else { PATH_CELLS };
                    let area = area.intersect(&window.content_mask().bounds);
                    for (mask, from, to) in cells(bounds, area, window.scale_factor(), angle, slice, limit) {
                        window.with_content_mask(Some(ContentMask { bounds: mask }), |window| {
                            draw(window, two(angle, from, to), false);
                        });
                    }
                    if radii.is_some() {
                        draw(window, rgba(0).into(), true);
                    }
                    return;
                }
                let scale = window.scale_factor();
                each_layer(radii.map(|radii| (bounds, radii)), angle, slice, |mask, from, to, bordered| {
                    let background = two(angle, from, to);
                    match mask.map(|mask| on_pixels(mask, scale)) {
                        Some(bounds) => window.with_content_mask(Some(ContentMask { bounds }), |window| {
                            draw(window, background, bordered);
                        }),
                        None => draw(window, background, bordered),
                    }
                });
            }
        }
    }
}

fn strip(bounds: Bounds<Pixels>, angle: f32, from: f32, to: f32) -> Option<Bounds<Pixels>> {
    let (from, to) = (from.clamp(0., 1.), to.clamp(0., 1.));
    let (o, s) = (bounds.origin, bounds.size);
    let vertical = |a: f32, b: f32| Bounds::new(point(o.x, o.y + s.height * a), size(s.width, s.height * (b - a)));
    let across = |a: f32, b: f32| Bounds::new(point(o.x + s.width * a, o.y), size(s.width * (b - a), s.height));
    match angle.rem_euclid(360.).round() as i32 % 360 {
        0 => Some(vertical(1. - to, 1. - from)),
        90 => Some(across(from, to)),
        180 => Some(vertical(from, to)),
        270 => Some(across(1. - to, 1. - from)),
        _ => None,
    }
}

fn on_pixels(bounds: Bounds<Pixels>, scale: f32) -> Bounds<Pixels> {
    let round = |at: Point<Pixels>| at.map(|v| px((f32::from(v) * scale).round() / scale));
    Bounds::from_corners(round(bounds.origin), round(bounds.bottom_right()))
}

impl Item {
    fn covers(&self, background: &Item) -> bool {
        let Shape::Quad(base, _, Fill::Solid(_), _, _) = &background.shape else { return false };
        let Shape::Quad(bounds, radii, Fill::Solid(color), edges, _) = &self.shape else { return false };
        color.a == 1. && self.clip == background.clip && bounds == base
            && *radii == Corners::default() && *edges == Edges::default()
    }
}

fn clip_run_end(items: &[Item], start: usize) -> usize {
    let clip = items[start].clip;
    let mut end = start + 1;
    while end < items.len() && items[end].clip == clip {
        end += 1;
    }
    end
}

impl Scene {
    pub fn paint(&self, window: &mut Window) {
        window.set_window_cursor_style(pointer::style(self.cursor));
        let all = self.items();
        let items = match all {
            [background, next, ..] if next.covers(background) => &all[1..],
            items => items,
        };
        let stops = self.stops();
        group::begin_frame();
        let mut last_text: Option<(u32, Rc<text::Block>)> = None;
        let mut i = 0;
        while i < items.len() {
            let end = clip_run_end(items, i);
            let clip = items[i].clip;
            let run = &items[i..end];
            window.with_content_mask(Some(ContentMask { bounds: clip }), |window| {
                for item in run {
                    match item.curve {
                        CornerCurve::Circular => item.shape.paint(stops, window, &mut last_text),
                        curve => window.with_corner_curve(curve, |window| item.shape.paint(stops, window, &mut last_text)),
                    }
                }
            });
            i = end;
        }
    }
}

impl Shape {
    fn paint(&self, stops: &[Stop], window: &mut Window, last_text: &mut Option<(u32, Rc<text::Block>)>) {
        match self {
            Shape::Masked(shape, bands) => {
                let clip = window.content_mask().bounds;
                for band in bands.iter().filter(|b| b.intersects(&clip)) {
                    window.with_content_mask(Some(ContentMask { bounds: *band }), |window| shape.paint(stops, window, last_text));
                }
            }
            Shape::Quad(bounds, radii, fill, edges, border) => {
                let bounds = &keep_thin(*bounds, window.scale_factor());
                let radii = radii.clamp_radii_for_quad_size(bounds.size);
                fill.paint(
                    stops,
                    window,
                    *bounds,
                    *bounds,
                    Some(radii),
                    |window, background, bordered| {
                        let edges = if bordered { *edges } else { Edges::default() };
                        window.paint_quad(quad(
                            *bounds,
                            radii,
                            background,
                            edges,
                            *border,
                            BorderStyle::Solid,
                        ));
                    },
                );
            }
            Shape::Specks(specks) => window.paint_layer(|window| {
                let scale = window.scale_factor();
                for speck in specks {
                    window.paint_quad(fill(keep_thin(speck.bounds(), scale), rgba(speck.color)));
                }
            }),
            Shape::Shadow(bounds, radii, shadow) => {
                let radii = radii.clamp_radii_for_quad_size(bounds.size);
                if shadow.inset {
                    window.paint_inset_shadows(*bounds, radii, std::slice::from_ref(shadow));
                } else {
                    window.paint_drop_shadows(*bounds, radii, std::slice::from_ref(shadow));
                }
            }
            Shape::Path(outline, fill) => {
                fill.paint(stops, window, outline.bounds, outline.area, None, |window, background, _| {
                    window.paint_path(outline.path.clone(), background);
                });
            }
            Shape::Text(id, line, x, baseline, scale, zooms, opacity, ink) => {
                if last_text.as_ref().is_none_or(|(cached_id, _)| *cached_id != *id) {
                    *last_text = text::block(*id).map(|block| (*id, block));
                }
                if let Some((_, block)) = last_text.as_ref() {
                    block.paint(*line as usize, *x, *baseline, *scale, *zooms, *opacity, *ink, window);
                }
            }
            Shape::Image(draw) => draw.paint(window),
            Shape::Glass(glass) => window.paint_backdrop_effect(glass.effect.clone()),
            Shape::Pattern(pattern) => pattern.paint(window),
            Shape::Backdrop(backdrop) => backdrop.paint(window),
            Shape::Turned(turned) => turned.paint(window),
            Shape::Group(group, bounds) => group.paint(*bounds, window),
            Shape::Blend(blend, bounds, radii, fill) => {
                let bounds = keep_thin(*bounds, window.scale_factor());
                let radii = radii.clamp_radii_for_quad_size(bounds.size);
                match *fill {
                    Fill::Solid(color) => blend.paint(bounds, radii, 0., &[(0., color)], window),
                    Fill::Gradient { angle, start, len } => {
                        let stops = &stops[start as usize..start as usize + usize::from(len)];
                        blend.paint(bounds, radii, angle, stops, window);
                    }
                }
            }
        }
    }
}

pub fn snapped(edge: Pixels, scale: f32) -> f32 {
    let edge = f32::from(edge) * scale;
    (edge.abs() - 0.5).ceil().copysign(edge)
}

fn keep_thin(bounds: Bounds<Pixels>, scale: f32) -> Bounds<Pixels> {
    let axis = |start: Pixels, length: Pixels| {
        let thin = (0.49..1.).contains(&(f32::from(length) * scale));
        if !thin || snapped(start, scale) != snapped(start + length, scale) {
            return (start, length);
        }
        (px((f32::from(start) * scale).floor() / scale), px(1. / scale))
    };
    let (x, width) = axis(bounds.origin.x, bounds.size.width);
    let (y, height) = axis(bounds.origin.y, bounds.size.height);
    Bounds::new(point(x, y), size(width, height))
}

fn stage<T>(f: impl FnOnce(&mut Stage) -> T) -> T {
    STAGE.with_borrow_mut(f)
}

pub fn image(draw: media::Draw) {
    stage(|s| s.push(Some(draw.bounds), Shape::Image(draw)));
}

pub fn backdrop(backdrop: Backdrop) {
    stage(|s| s.push(Some(backdrop.bounds), Shape::Backdrop(Box::new(backdrop))));
}

pub fn pattern(pattern: Pattern) {
    stage(|s| s.push(Some(pattern.bounds), Shape::Pattern(Box::new(pattern))));
}

pub fn glass(glass: Glass) {
    stage(|s| s.push(None, Shape::Glass(glass)));
}

#[ffi_export]
pub fn loom_clip_push(x: f32, y: f32, w: f32, h: f32) {
    stage(|s| {
        let clip = rect(x, y, w, h);
        let clip = s.clips.last().map_or(clip, |c| c.intersect(&clip));
        s.clips.push(clip);
    });
}

#[ffi_export]
pub fn loom_clip_pop() {
    stage(|s| {
        if s.clips.len() > 1 {
            s.clips.pop();
        }
    });
}

#[ffi_export]
pub fn loom_gradient(angle: f32) {
    stage(|s| {
        s.angle = finite(angle);
        s.stops.clear();
    });
}

#[ffi_export]
pub fn loom_gradient_stop(at: f32, color: u32) {
    stage(|s| {
        if s.stops.len() < 256 {
            s.stops.push((finite(at), rgba(color).into()));
        }
    });
}

#[ffi_export]
pub fn loom_blend(mode: u32, linear: bool) {
    stage(|s| s.blend = Blend::new(mode, linear));
}

#[ffi_export]
pub fn loom_smooth_corners(on: bool) {
    stage(|s| s.curve = if on { CornerCurve::Continuous } else { CornerCurve::Circular });
}

#[ffi_export]
pub fn loom_group_begin(x: f32, y: f32, w: f32, h: f32, clears: bool) -> bool {
    stage(|s| {
        let bounds = rect(x, y, w, h);
        let Some(clip) = s.visible_clip(Some(bounds)).filter(|_| loom_glass_supported() && s.groups.len() < group::MAX_DEPTH) else { return false };
        let bounds = bounds.intersect(&clip);
        s.clips.push(bounds);
        s.groups.push((bounds, 1));
        s.frame.items.push(Item { clip: bounds, shape: Shape::Group(Group::Keep { clears }, bounds), curve: CornerCurve::Circular });
        true
    })
}

#[ffi_export]
pub fn loom_group_next() {
    stage(|s| {
        let Some((bounds, kept)) = s.groups.last_mut() else { return };
        *kept += 1;
        let bounds = *bounds;
        s.frame.items.push(Item { clip: bounds, shape: Shape::Group(Group::Keep { clears: true }, bounds), curve: CornerCurve::Circular });
    });
}

#[ffi_export]
pub fn loom_group_end(kind: u32, opacity: f32) {
    stage(|s| {
        let Some(group) = Group::finish(kind, finite(opacity).clamp(0., 1.)) else { return };
        let Some((bounds, kept)) = s.groups.last_mut().filter(|(_, kept)| *kept >= group.reads()) else { return };
        *kept -= group.reads();
        let (bounds, is_done) = (*bounds, *kept == 0);
        if is_done {
            s.groups.pop();
            s.clips.pop();
        }
        s.frame.items.push(Item { clip: bounds, shape: Shape::Group(group, bounds), curve: CornerCurve::Circular });
    });
}

#[ffi_export]
pub fn loom_specks(specks: c_slice::Ref<'_, LoomSpeck>) {
    stage(|s| {
        let Some(clip) = s.visible_clip(None) else { return };
        let held: usize = s.frame.items.iter().map(|item| if let Shape::Specks(specks) = &item.shape { specks.len() } else { 0 }).sum();
        let specks: Box<[_]> = specks.iter().filter(|speck| speck.bounds().intersects(&clip)).take(MAX_ITEMS.saturating_sub(held)).copied().collect();
        if !specks.is_empty() {
            s.push(None, Shape::Specks(specks));
        }
    });
}

#[ffi_export]
pub fn loom_quad(x: f32, y: f32, w: f32, h: f32, a: f32, b: f32, c: f32, d: f32, color: u32, border: f32, border_color: u32) {
    stage(|s| {
        let bounds = rect(x, y, w, h);
        let curve = take(&mut s.curve);
        let blend = take(&mut s.blend).filter(|_| s.stops.len() <= MAX_STOPS && loom_glass_supported());
        let Some(clip) = s.visible_clip(Some(bounds)) else {
            s.clear_stops(s.stops.len());
            return;
        };
        let fill = s.fill(color);
        let edges = Edges::all(px(finite(border).max(0.)));
        let radii = corners(a, b, c, d);
        let fill = match blend {
            Some(blend) => {
                s.frame.items.push(Item { clip, shape: Shape::Blend(blend, bounds, radii, fill), curve });
                if edges == Edges::default() {
                    return;
                }
                Fill::Solid(rgba(0).into())
            }
            None => fill,
        };
        let shape = Shape::Quad(bounds, radii, fill, edges, rgba(border_color).into());
        s.frame.items.push(Item { clip, shape, curve });
    });
}

#[ffi_export]
pub fn loom_shadow(x: f32, y: f32, w: f32, h: f32, a: f32, b: f32, c: f32, d: f32, dx: f32, dy: f32, blur: f32, spread: f32, inset: bool, color: u32) {
    let shadow = BoxShadow {
        color: rgba(color).into(),
        offset: point(px(finite(dx)), px(finite(dy))),
        blur_radius: px(finite(blur).max(0.)),
        spread_radius: px(finite(spread)),
        inset,
    };
    stage(|s| s.push(None, Shape::Shadow(rect(x, y, w, h), corners(a, b, c, d), shadow)));
}

#[ffi_export]
pub fn loom_path_begin() {
    stage(|s| {
        s.steps.clear();
        s.dash.clear();
    });
}

fn step(step: Step) {
    stage(|s| {
        if s.steps.len() < 1 << 20 {
            s.steps.push(step);
        }
    });
}

#[ffi_export]
pub fn loom_path_move(x: f32, y: f32) {
    step(Step::Move(finite(x), finite(y)));
}

#[ffi_export]
pub fn loom_path_line(x: f32, y: f32) {
    step(Step::Line(finite(x), finite(y)));
}

#[ffi_export]
pub fn loom_path_cubic(ax: f32, ay: f32, bx: f32, by: f32, x: f32, y: f32) {
    step(Step::Cubic([ax, ay, bx, by, x, y].map(finite)));
}

#[ffi_export]
pub fn loom_path_close() {
    step(Step::Close);
}

#[ffi_export]
pub fn loom_path_dash(length: f32) {
    stage(|s| {
        if s.dash.len() < 32 {
            s.dash.push(px(finite(length).max(0.01)));
        }
    });
}

fn extent(steps: &[Step], spread: f32) -> Bounds<Pixels> {
    let (mut low, mut high, mut from) = ([f32::INFINITY; 2], [f32::NEG_INFINITY; 2], [0.; 2]);
    let mut reach = |axis: usize, v: f32| {
        low[axis] = low[axis].min(v);
        high[axis] = high[axis].max(v);
    };
    for step in steps {
        let to = match *step {
            Step::Move(x, y) | Step::Line(x, y) => [x, y],
            Step::Cubic([ax, ay, bx, by, x, y]) => {
                for (axis, (a, b, end)) in [(ax, bx, x), (ay, by, y)].into_iter().enumerate() {
                    let start = from[axis];
                    let (p, q, r) = (end - 3. * b + 3. * a - start, 2. * (b - 2. * a + start), a - start);
                    let root = (q * q - 4. * p * r).max(0.).sqrt();
                    let sum = -(q + root.copysign(q));
                    for t in [sum / (2. * p), 2. * r / sum].into_iter().filter(|t| *t > 0. && *t < 1.) {
                        let u = 1. - t;
                        reach(axis, u * u * u * start + 3. * u * u * t * a + 3. * u * t * t * b + t * t * t * end);
                    }
                }
                [x, y]
            }
            Step::Close => continue,
        };
        reach(0, to[0]);
        reach(1, to[1]);
        from = to;
    }
    rect(low[0] - spread, low[1] - spread, high[0] - low[0] + 2. * spread, high[1] - low[1] + 2. * spread)
}

fn build(s: &mut Stage, style: PathStyleKey, builder: impl FnOnce(&[Pixels]) -> PathBuilder) -> Option<Outline> {
    if s.steps.is_empty() {
        return None;
    }
    let mut key = DefaultHasher::new();
    style.hash(&mut key);
    if let PathStyleKey::Stroke { .. } = style {
        for dash in &s.dash {
            f32::from(*dash).to_bits().hash(&mut key);
        }
    }
    for step in &s.steps {
        let (kind, values) = match *step {
            Step::Move(x, y) => (0u8, [x, y, 0., 0., 0., 0.]),
            Step::Line(x, y) => (1, [x, y, 0., 0., 0., 0.]),
            Step::Cubic(values) => (2, values),
            Step::Close => (3, [0.; 6]),
        };
        (kind, values.map(f32::to_bits)).hash(&mut key);
    }
    let key = key.finish();
    let slot = (s.dash.is_empty() && s.steps.len() <= PATH_CACHE_STEPS)
        .then_some(key as usize % PATH_CACHE_ENTRIES);
    if let Some(cached) = slot.and_then(|i| s.paths.get(i)).and_then(Option::as_ref)
        && cached.outline.key == key && cached.style == style && cached.steps == s.steps
    {
        return Some(cached.outline.clone());
    }
    let mut path = builder(&s.dash);
    let at = |x: f32, y: f32| point(px(x), px(y));
    let mut open = false;
    for step in &s.steps {
        match *step {
            Step::Move(x, y) => {
                path.move_to(at(x, y));
                open = true;
            }
            _ if !open => return None,
            Step::Line(x, y) => path.line_to(at(x, y)),
            Step::Cubic([ax, ay, bx, by, x, y]) => path.cubic_bezier_to(at(x, y), at(ax, ay), at(bx, by)),
            Step::Close => path.close(),
        }
    }
    let path = open.then(|| path.build().ok()).flatten()?;
    let width = if let PathStyleKey::Stroke { width, .. } = style { f32::from_bits(width) } else { 0. };
    let bounds = extent(&s.steps, width / 2.);
    let outline = Outline { path, bounds, area: bounds.dilate(px(MITER_LIMIT * width / 2. + 1.)), key };
    if let Some(slot) = slot {
        if s.paths.is_empty() {
            s.paths.resize_with(PATH_CACHE_ENTRIES, || None);
        }
        s.paths[slot] = Some(CachedPath { style, steps: s.steps.clone(), outline: outline.clone() });
    }
    Some(outline)
}

#[ffi_export]
pub fn loom_path_fill(color: u32, even_odd: bool) {
    stage(|s| {
        if s.visible_clip(None).is_none() {
            s.clear_stops(s.stops.len());
            return;
        }
        let fill_rule = if even_odd { FillRule::EvenOdd } else { FillRule::NonZero };
        let style = PathStyleKey::Fill(even_odd);
        let path = build(s, style, |_| {
            PathBuilder::fill().with_style(PathStyle::Fill(FillOptions { fill_rule }))
        });
        if let Some(path) = path {
            let fill = s.fill(color);
            s.layers.record(s.frame.items.len(), style, &s.steps, &s.dash);
            s.push(None, Shape::Path(path, fill));
        } else {
            s.clear_stops(s.stops.len());
        }
    });
}

#[ffi_export]
pub fn loom_path_stroke(color: u32, width: f32, cap: u32, join: u32) {
    stage(|s| {
        if s.visible_clip(None).is_none() {
            s.clear_stops(s.stops.len());
            return;
        }
        let options = StrokeOptions {
            line_width: finite(width).max(0.),
            line_cap: [LineCap::Butt, LineCap::Round, LineCap::Square][cap.min(2) as usize],
            line_join: [LineJoin::Miter, LineJoin::Round, LineJoin::Bevel][join.min(2) as usize],
            ..Default::default()
        };
        let style = PathStyleKey::Stroke { width: options.line_width.to_bits(), cap, join };
        let path = (options.line_width > 0.).then(|| build(s, style, |dash| {
            let builder = PathBuilder::stroke(px(options.line_width)).with_style(PathStyle::Stroke(options));
            if dash.is_empty() { builder } else { builder.dash_array(dash) }
        })).flatten();
        if let Some(path) = path {
            let fill = s.fill(color);
            s.layers.record(s.frame.items.len(), style, &s.steps, &s.dash);
            s.push(None, Shape::Path(path, fill));
        } else {
            s.clear_stops(s.stops.len());
        }
    });
}

#[ffi_export]
pub fn loom_text_paint(id: u32, line: u32, x: f32, baseline: f32, scale: f32, opacity: f32, tinted: bool, color: u32) {
    let (scale, ink) = (finite(scale), tinted.then(|| rgba(color).into()));
    let zooms = stage(|s| {
        let zooms = s.zooms(scale);
        s.push(None, Shape::Text(id, line, finite(x), finite(baseline), scale, zooms, finite(opacity), ink));
        zooms
    });
    if zooms {
        loom_host_redraw();
    }
}

#[ffi_export]
pub fn loom_cursor(kind: u32) {
    stage(|s| s.cursor = kind);
}

#[cfg(test)]
mod tests {
    use super::*;

    const SCALES: [f32; 8] = [1., 1.1, 1.25, 4. / 3., 1.5, 1.75, 1.8, 2.];

    #[test]
    fn reuses_paths_only_with_the_same_geometry_and_style() {
        let mut stage = Stage {
            steps: vec![Step::Move(0., 0.), Step::Line(4., 0.), Step::Line(4., 4.), Step::Close],
            ..Stage::default()
        };
        let fill = PathStyleKey::Fill(false);
        assert!(build(&mut stage, fill, |_| PathBuilder::fill()).is_some());
        assert!(build(&mut stage, fill, |_| panic!("identical path was built twice")).is_some());

        let mut rebuilt = 0;
        let mut fill_builder = |_: &[Pixels]| {
            rebuilt += 1;
            PathBuilder::fill()
        };
        assert!(build(&mut stage, PathStyleKey::Fill(true), &mut fill_builder).is_some());
        stage.steps[1] = Step::Line(5., 0.);
        assert!(build(&mut stage, fill, &mut fill_builder).is_some());
        assert_eq!(rebuilt, 2);
    }

    #[test]
    fn a_text_zooms_only_while_its_scale_changes() {
        let frame = |scales: &[f32]| {
            begin(rect(0., 0., 100., 100.), 1.);
            for &scale in scales {
                loom_text_paint(1, 0, 0., 0., scale, 1., false, 0);
            }
            end().items().iter().map(|item| matches!(item.shape, Shape::Text(_, _, _, _, _, true, ..))).collect::<Vec<_>>()
        };
        reset();
        expect_single_frame();
        assert_eq!(frame(&[1., 0.9]), [false, false]);
        assert_eq!(frame(&[1., 0.9]), [false, false]);
        assert_eq!(frame(&[1., 0.8]), [false, true]);
        assert_eq!(frame(&[0.8, 0.8]), [false, true]);
        assert_eq!(frame(&[0.7, 0.8, 0.8]), [true, false, true]);
        assert_eq!(frame(&[0.6, 0.7, 0.8]), [true, true, false]);
        assert_eq!(frame(&[0.6, 0.7, 0.8]), [false, false, false]);
        assert_eq!(frame(&[1., 1., 0.8]), [false, false, true]);
        assert_eq!(frame(&[1., 1., 0.8]), [false, false, false]);
        expect_single_frame();
        assert_eq!(frame(&[0.5]), [false]);
        assert_eq!(frame(&[0.4]), [true]);
        reset();
    }

    #[test]
    fn half_point_lines_cover_one_pixel() {
        for scale in SCALES {
            for step in 0..16_000 {
                let at = step as f32 * 0.25;
                let line = keep_thin(rect(at, at, 100., 0.5), scale);
                assert_eq!(snapped(line.bottom(), scale) - snapped(line.top(), scale), 1., "at {at}, scale {scale}");
                assert_eq!((line.left(), line.right()), (px(at), px(at + 100.)));
                assert!((f32::from(line.top()) - at).abs() * scale < 1.01, "moved from {at} at scale {scale}");
            }
        }
    }

    #[test]
    fn a_divider_stays_above_the_background_of_the_next_row() {
        for scale in SCALES {
            for row in 1..4_000 {
                let next = px(row as f32);
                let line = keep_thin(rect(0., row as f32 - 0.5, 100., 0.5), scale);
                assert!(snapped(line.top(), scale) < snapped(next, scale), "covered at {row}, scale {scale}");
            }
        }
    }

    #[test]
    fn an_angle_just_below_zero_splits_colors_like_zero() {
        let bounds = rect(10., 20., 100., 40.);
        for (from, to) in [(0., 0.5), (0.5, 1.)] {
            assert_eq!(
                strip(bounds, -4.2632564e-14, from, to),
                strip(bounds, 0., from, to)
            );
        }
    }

    #[test]
    fn other_rectangles_stay_where_they_are() {
        for (width, height) in [(100., 40.), (100., 0.), (100., 0.1), (0., 0.), (1., 1.)] {
            let bounds = rect(10.3, 20.7, width, height);
            assert_eq!(keep_thin(bounds, 1.25), bounds);
        }
    }

    #[test]
    fn every_stop_of_a_gradient_without_an_axis_aligned_split_is_painted() {
        let stops: Vec<Stop> = [0xff0000ff_u32, 0xffff00ff, 0x0000ffff]
            .into_iter()
            .zip([0., 0.5, 1.])
            .map(|(color, at)| (at, rgba(color).into()))
            .collect();
        for (quad, angle) in [
            (
                Some((rect(0., 0., 200., 200.), Corners::all(px(20.)))),
                135.,
            ),
            (None, 135.),
            (Some((rect(0., 0., 1000., 10.), Corners::default())), -0.49),
            (Some((rect(0., 0., 10., 1000.), Corners::default())), 89.51),
        ] {
            let painted = layers(quad, angle, &stops);
            let clear = Hsla { a: 0., ..stops[2].1 };
            assert_eq!(
                painted,
                [(None, stops[0], stops[1]), (None, (0.5, clear), stops[2])],
                "angle {angle}"
            );
        }
    }

    #[test]
    fn axis_aligned_rounded_and_translucent_gradients_keep_their_masks() {
        let bounds = rect(0., 0., 1000., 10.);
        let stops = [
            (0., rgba(0xff0000ff).into()),
            (0.5, rgba(0xffff00ff).into()),
            (1., rgba(0x0000ffff).into()),
        ];
        let mut translucent = stops;
        translucent[1].1 = rgba(0xffff0080).into();
        for (angle, radii, stops) in [
            (0., Corners::default(), stops),
            (-4.2632564e-14, Corners::default(), stops),
            (-0.49, Corners::default(), translucent),
            (-0.49, corners(5., 0., 0., 0.), stops),
        ] {
            assert_eq!(
                layers(Some((bounds, radii)), angle, &stops),
                [
                    (Some(rect(0., 5., 1000., 5.)), stops[0], stops[1]),
                    (Some(rect(0., 0., 1000., 5.)), stops[1], stops[2]),
                ],
                "angle {angle}, radii {radii:?}"
            );
        }
        assert_eq!(
            layers(Some((bounds, Corners::default())), -0.49, &stops[..2]),
            [(None, stops[0], stops[1])]
        );
    }

    #[test]
    fn the_strips_of_a_gradient_meet_on_a_device_pixel() {
        let stops = [0x3390ec00_u32, 0x3390ec80, 0x3390ec00].into_iter().zip([0., 0.5, 1.]);
        let stops: Vec<Stop> = stops.map(|(color, at)| (at, rgba(color).into())).collect();
        for scale in [1., 1.25, 2.] {
            for x in [0., 0.1, 0.3, 0.7] {
                let bounds = rect(x, 4., 33.3, 10.);
                let strips = layers(Some((bounds, Corners::default())), 90., &stops);
                let [left, right] = [0, 1].map(|i| on_pixels(strips[i].0.unwrap(), scale));
                assert_eq!(left.right(), right.left());
                let edge = f32::from(left.right()) * scale;
                assert!((edge - edge.round()).abs() < 1e-3, "{edge}");
            }
        }
    }

    fn at(cells: &[(Bounds<Pixels>, Stop, Stop)], x: f32, y: f32) -> Vec<(f32, f32)> {
        cells
            .iter()
            .filter(|(bounds, ..)| bounds.contains(&point(px(x), px(y))))
            .map(|(_, from, to)| (from.0, to.0))
            .collect()
    }

    #[test]
    fn a_diagonal_gradient_with_a_clear_stop_covers_every_pixel_once() {
        let stops: Vec<Stop> = [0xffffff20_u32, 0xffffff80, 0xff000040, 0xffffff10]
            .into_iter()
            .zip([0., 0.38, 0.47, 1.])
            .map(|(color, at)| (at, rgba(color).into()))
            .collect();
        let bounds = rect(10., 20., 60., 40.);
        for scale in [1., 1.25, 2.] {
            for angle in [30., 45., 70., 125., 200., 250., 300., 343.] {
                assert!(needs_cells(bounds, true, angle, &stops));
                let cells = cells(bounds, bounds, scale, angle, &stops, QUAD_CELLS);
                let (sin, cos) = f32::to_radians(angle).sin_cos();
                let length = 60. * sin.abs() + 40. * cos.abs();
                for row in 0..(39. * scale) as i32 {
                    for column in 0..(59. * scale) as i32 {
                        let (x, y) = (((10. * scale).ceil() + column as f32 + 0.5) / scale, ((20. * scale).ceil() + row as f32 + 0.5) / scale);
                        let found = at(&cells, x, y);
                        assert_eq!(found.len(), 1, "{x}, {y} at {angle} and scale {scale}");
                        let place = 0.5 + ((x - 40.) * sin - (y - 40.) * cos) / length;
                        let slack = 1.1 / (length * scale);
                        assert!(place >= found[0].0 - slack && place <= found[0].1 + slack, "{place} in {found:?}");
                    }
                }
            }
        }
    }

    #[test]
    fn a_band_of_light_takes_only_its_own_cells() {
        let stops: Vec<Stop> = [0xffffff00_u32, 0xffffff00, 0xffffff1f, 0xffffff00, 0xffffff00]
            .into_iter()
            .zip([0., 0.38, 0.427, 0.473, 1.])
            .map(|(color, at)| (at, rgba(color).into()))
            .collect();
        let bounds = rect(-80., -80., 240., 240.);
        let seen = cells(bounds, rect(0., 0., 80., 80.), 2., 135., &stops, QUAD_CELLS);
        assert!(!seen.is_empty() && seen.len() <= 320);
        assert!(at(&seen, 20., 20.).len() == 1 && at(&seen, 70., 70.).is_empty());
        assert!(cells(bounds, rect(200., 0., 0., 10.), 2., 135., &stops, QUAD_CELLS).is_empty());
        assert!(!needs_cells(bounds, true, 90., &stops) && !needs_cells(bounds, true, 135., &stops[..2]));
        assert!(needs_cells(bounds, false, 90., &stops));
        assert_eq!(cells(bounds, bounds, 2., 90., &stops, PATH_CELLS).len(), 2);
        let large = rect(0., 0., 9000., 9000.);
        assert!(cells(large, large, 2., 135., &stops, QUAD_CELLS).len() <= 1024);
        assert!(cells(large, large, 2., 135., &stops, PATH_CELLS).len() <= 128);
    }

    #[test]
    fn the_extent_of_a_path_follows_its_curves() {
        let steps = [Step::Move(0., 0.), Step::Cubic([0., 40., 30., 40., 30., 0.]), Step::Line(10., -5.), Step::Close];
        assert_eq!(extent(&steps, 0.), rect(0., -5., 30., 35.));
        assert_eq!(extent(&steps, 2.), rect(-2., -7., 34., 39.));
        let shallow = [Step::Move(0., 53.3), Step::Cubic([0., 93.3, 40., 93.3, 40., 53.3])];
        let height = f32::from(extent(&shallow, 0.).size.height);
        assert!((height - 30.).abs() < 1e-3, "{height}");
    }

    #[test]
    fn cells_reach_miters_and_flat_paths() {
        let stops: Vec<Stop> = [0xffffff00_u32, 0xffffffff, 0xffffff00].into_iter().zip([0., 0.5, 1.]).map(|(color, at)| (at, rgba(color).into())).collect();
        let (bounds, area) = (rect(0., 0., 40., 40.), rect(-20., -20., 80., 80.));
        let found = cells(bounds, area, 1., 135., &stops, PATH_CELLS);
        for corner in [(-19.5, -19.5), (59.5, 59.5), (20., 20.)] {
            assert_eq!(at(&found, corner.0, corner.1).len(), 1, "{corner:?}");
        }
        assert_eq!(cells(rect(0., 0., 0., 0.), area, 1., 135., &stops, PATH_CELLS).len(), 1);
    }

    #[test]
    fn a_stop_never_comes_before_the_last_one() {
        let stops: Vec<Stop> = [0xff000080_u32, 0x00ff0080, 0x0000ff80, 0xffffff80].into_iter().zip([0., 0.6, 0.4, 1.]).map(|(color, at)| (at, rgba(color).into())).collect();
        let bounds = rect(0., 0., 50., 50.);
        let found = cells(bounds, bounds, 1., 45., &stops, QUAD_CELLS);
        for i in 0..2500 {
            let (x, y) = ((i % 50) as f32 + 0.5, (i / 50) as f32 + 0.5);
            assert_eq!(at(&found, x, y).len(), 1, "{x}, {y}");
        }
    }

    #[test]
    fn a_frame_holds_a_limited_number_of_specks() {
        let speck = LoomSpeck { x: 10., y: 10., w: 1., h: 1., color: 0xffffffff };
        let specks = vec![speck; MAX_ITEMS - 10];
        reset();
        for _ in 0..2 {
            begin(rect(0., 0., 100., 100.), 1.);
            loom_specks(specks.as_slice().into());
            loom_specks(specks.as_slice().into());
            loom_specks(specks.as_slice().into());
            let scene = end();
            let counts: Vec<_> = scene.items().iter().map(|item| if let Shape::Specks(specks) = &item.shape { specks.len() } else { 0 }).collect();
            assert_eq!(counts, [MAX_ITEMS - 10, 10]);
        }
        reset();
    }

    #[test]
    fn specks_outside_the_clip_are_left_out() {
        let speck = |x| LoomSpeck { x, y: 10., w: 1., h: 1., color: 0xffffffff };
        reset();
        begin(rect(0., 0., 100., 100.), 1.);
        loom_specks([speck(-5.), speck(50.), speck(120.)].as_slice().into());
        loom_specks([speck(-5.)].as_slice().into());
        let scene = end();
        let [item] = scene.items() else { panic!("{}", scene.len()) };
        let Shape::Specks(kept) = &item.shape else { panic!() };
        assert_eq!(kept.iter().map(|speck| speck.x).collect::<Vec<_>>(), [50.]);
    }

    fn stage_sample_frame(viewport: Bounds<Pixels>, quads: u32, gradients: u32) -> Scene {
        begin(viewport, 1.);
        for i in 0..quads {
            let y = (i % 600) as f32;
            loom_quad(4., y, 120., 18., 4., 4., 4., 4., 0x242f3dff, 0., 0);
        }
        for i in 0..gradients {
            let y = (i % 600) as f32;
            loom_gradient(135.);
            loom_gradient_stop(0., 0x3390ecff);
            loom_gradient_stop(1., 0x2b5278ff);
            loom_quad(140., y, 180., 24., 8., 8., 8., 8., 0, 1., 0x1e2c3aff);
        }
        end()
    }

    #[test]
    fn double_buffered_scenes_reuse_their_item_and_stop_buffers() {
        reset();
        let viewport = rect(0., 0., 800., 600.);
        let mut shown = Scene::default();
        let mut item_ptrs = Vec::new();
        let mut stop_ptrs = Vec::new();
        for _ in 0..8 {
            let next = stage_sample_frame(viewport, 240, 60);
            item_ptrs.push(next.items().as_ptr() as usize);
            stop_ptrs.push(next.stops().as_ptr() as usize);
            let active = next.clone();
            shown = next;
            drop(active);
        }
        assert_ne!(item_ptrs[0], item_ptrs[1]);
        assert_ne!(stop_ptrs[0], stop_ptrs[1]);
        for frame in 2..8 {
            assert_eq!(item_ptrs[frame], item_ptrs[frame % 2]);
            assert_eq!(stop_ptrs[frame], stop_ptrs[frame % 2]);
        }

        let extra_a = stage_sample_frame(viewport, 32, 4);
        let extra_b = stage_sample_frame(viewport, 32, 4);
        let extra_c = stage_sample_frame(viewport, 32, 4);
        drop(shown);
        drop(extra_a);
        drop(extra_b);
        drop(extra_c);
        STAGE.with_borrow(|s| {
            assert!(s.frame.items.capacity() >= 300);
            assert!(s.spares.len() <= SPARE_ITEM_BUFFERS);
        });

        reset();
        STAGE.with_borrow(|s| {
            assert_eq!(s.frame.items.capacity(), 0);
            assert_eq!(s.frame.stops.capacity(), 0);
            assert!(s.spares.is_empty());
            assert_eq!(s.stops.capacity(), 0);
            assert_eq!(s.low_frames, 0);
            assert_eq!(s.oversized_cap, 0);
        });
    }

    #[test]
    fn sustained_low_usage_shrinks_oversized_buffers_while_brief_dips_keep_capacity() {
        reset();
        let viewport = rect(0., 0., 800., 600.);
        let first = stage_sample_frame(viewport, 2_000, 200);
        let mut shown = stage_sample_frame(viewport, 2_000, 200);
        drop(first);
        let peak_cap = shown.frame.as_ref().unwrap().items.capacity();
        assert!(oversized_items(peak_cap));

        for _ in 0..usize::from(SHRINK_LOW_FRAMES - 1) {
            let next = stage_sample_frame(viewport, 8, 2);
            let active = next.clone();
            shown = next;
            drop(active);
        }
        assert_eq!(shown.frame.as_ref().unwrap().items.capacity(), peak_cap);

        let rebound = stage_sample_frame(viewport, 1_000, 100);
        shown = rebound;
        for _ in 0..usize::from(SHRINK_LOW_FRAMES - 1) {
            let next = stage_sample_frame(viewport, 8, 2);
            let active = next.clone();
            shown = next;
            drop(active);
        }
        assert_eq!(shown.frame.as_ref().unwrap().items.capacity(), peak_cap);

        for _ in 0..2 {
            let next = stage_sample_frame(viewport, 8, 2);
            let active = next.clone();
            shown = next;
            drop(active);
        }
        let shrunk_shown = shown.frame.as_ref().unwrap().items.capacity();
        assert!(shrunk_shown < peak_cap / 4, "shown capacity {shrunk_shown} vs peak {peak_cap}");
        assert!(!oversized_items(shrunk_shown));
        STAGE.with_borrow(|s| {
            assert!(!oversized_items(s.frame.items.capacity()));
            assert!(s.spares.iter().all(|spare| !oversized_items(spare.items.capacity())));
        });
        drop(shown);
        reset();
    }

    #[test]
    fn gradient_stop_scratch_reuses_small_capacity_and_shrinks_after_large_gradients() {
        reset();
        let viewport = rect(0., 0., 400., 300.);
        begin(viewport, 1.);
        loom_gradient(90.);
        loom_gradient_stop(0., 0xff0000ff);
        loom_gradient_stop(1., 0x0000ffff);
        loom_quad(0., 0., 100., 40., 0., 0., 0., 0., 0, 0., 0);
        let small_cap = STAGE.with_borrow(|s| s.stops.capacity());
        assert!((2..=MAX_RETAINED_STOPS).contains(&small_cap));

        loom_gradient(45.);
        for i in 0..120u32 {
            loom_gradient_stop(i as f32 / 119., 0xff0000ff);
        }
        loom_quad(0., 50., 100., 40., 0., 0., 0., 0., 0, 0., 0);
        assert!(STAGE.with_borrow(|s| s.stops.capacity() > MAX_RETAINED_STOPS));

        loom_gradient(90.);
        loom_gradient_stop(0., 0x00ff00ff);
        loom_gradient_stop(1., 0x0000ffff);
        loom_quad(0., 100., 100., 40., 0., 0., 0., 0., 0, 0., 0);
        let shrunk_cap = STAGE.with_borrow(|s| s.stops.capacity());
        assert!((2..=MAX_RETAINED_STOPS).contains(&shrunk_cap));
        let scene = end();
        assert_eq!(scene.len(), 3);
        assert_eq!(scene.stops().len(), 124);
        drop(scene);
        reset();
    }

    #[cfg(feature = "capture")]
    #[test]
    fn two_stop_and_multi_stop_gradients_paint_expected_quad_layers() {
        use gpui::{AppContext, Context, IntoElement, Render, Styled, canvas};

        type PaintedLayer = (Bounds<Pixels>, Background, bool);

        let stops = [
            (0., rgba(0xff0000ff).into()),
            (0.5, rgba(0xffff00ff).into()),
            (1., rgba(0x0000ffff).into()),
        ];
        let pair_stops = [
            (0., rgba(0x3390ecff).into()),
            (1., rgba(0x2b5278ff).into()),
        ];
        let calls: Rc<RefCell<Vec<PaintedLayer>>> = Rc::default();
        let recorded = Rc::clone(&calls);

        struct Probe {
            scene: Scene,
            calls: Rc<RefCell<Vec<PaintedLayer>>>,
        }
        impl Render for Probe {
            fn render(&mut self, _: &mut Window, _: &mut Context<Self>) -> impl IntoElement {
                let scene = self.scene.clone();
                let calls = Rc::clone(&self.calls);
                canvas(|_, _, _| {}, move |_, _, window, _| {
                    calls.borrow_mut().clear();
                    for item in scene.items() {
                        if let Shape::Quad(bounds, radii, fill, _, _) = &item.shape {
                            fill.paint(scene.stops(), window, *bounds, *bounds, Some(*radii), |w, bg, bordered| {
                                calls.borrow_mut().push((w.content_mask().bounds, bg, bordered));
                            });
                        }
                    }
                    scene.paint(window);
                })
                .size_full()
            }
        }

        reset();
        let viewport = rect(0., 0., 400., 300.);
        begin(viewport, 1.);
        loom_gradient(135.);
        loom_gradient_stop(0., 0x3390ecff);
        loom_gradient_stop(1., 0x2b5278ff);
        loom_quad(10., 20., 100., 40., 6., 6., 6., 6., 0, 2., 0xffffffff);

        loom_gradient(135.);
        loom_gradient_stop(0., 0xff0000ff);
        loom_gradient_stop(0.5, 0xffff00ff);
        loom_gradient_stop(1., 0x0000ffff);
        loom_quad(10., 80., 100., 40., 0., 0., 0., 0., 0, 2., 0xffffffff);

        loom_gradient(0.);
        loom_gradient_stop(0., 0xff0000ff);
        loom_gradient_stop(0.5, 0xffff00ff);
        loom_gradient_stop(1., 0x0000ffff);
        loom_quad(10., 140., 100., 40., 6., 6., 6., 6., 0, 2., 0xffffffff);
        let scene = end();

        let mut cx = gpui::TestAppContext::build_with_text_system(
            gpui::TestDispatcher::new(0),
            None,
            gpui_platform::current_text_system(),
        );
        let probe = scene.clone();
        let handle = cx.open_window(size(px(400.), px(300.)), |_, _| Probe { scene: probe, calls: recorded });
        let painted = cx
            .update_window(handle.into(), |_, window, cx| {
                window.refresh();
                window.draw(cx).clear(cx);
                window.painted_quads()
            })
            .unwrap();
        assert!(!painted.is_empty());

        let emitted = calls.take();
        let clear_third = Hsla { a: 0., ..stops[2].1 };
        assert_eq!(
            emitted,
            [
                (viewport, two(135., pair_stops[0], pair_stops[1]), true),
                (viewport, two(135., stops[0], stops[1]), false),
                (viewport, two(135., (0.5, clear_third), stops[2]), true),
                (rect(10., 160., 100., 20.), two(0., stops[0], stops[1]), true),
                (rect(10., 140., 100., 20.), two(0., stops[1], stops[2]), true),
            ]
        );
        drop(cx);
        drop(scene);
        reset();
    }
}

#[cfg(all(test, feature = "capture"))]
mod speck_tests {
    use super::*;
    use gpui::{AppContext, Context, HeadlessAppContext, IntoElement, Render, Styled, canvas};
    use std::sync::Arc;

    struct Shown(Scene);

    impl Render for Shown {
        fn render(&mut self, _: &mut Window, _: &mut Context<Self>) -> impl IntoElement {
            let scene = self.0.clone();
            canvas(|_, _, _| {}, move |_, _, window: &mut Window, _: &mut gpui::App| scene.paint(window)).size_full()
        }
    }

    fn pixels(record: impl FnOnce()) -> Vec<u8> {
        reset();
        begin(rect(0., 0., 80., 60.), 1.);
        loom_quad(0., 0., 80., 60., 0., 0., 0., 0., 0x1c2733ff, 0., 0);
        record();
        loom_quad(30., 6., 20., 12., 0., 0., 0., 0., 0x3390ec80, 0., 0);
        let scene = end();
        let mut cx = HeadlessAppContext::with_platform(
            gpui_platform::current_text_system(),
            Arc::new(()),
            gpui_platform::current_headless_renderer,
        );
        let window = cx.open_window(size(px(80.), px(60.)), |_, cx| cx.new(|_| Shown(scene))).unwrap();
        cx.update_window(window.into(), |_, window, cx| window.draw(cx).clear(cx)).unwrap();
        cx.capture_screenshot(window.into()).unwrap().into_bytes()
    }

    #[test]
    fn clip_run_end_groups_adjacent_equal_clips() {
        let a = rect(0., 0., 100., 100.);
        let b = rect(10., 10., 40., 40.);
        let make = |clip| Item {
            clip,
            shape: Shape::Quad(clip, Corners::default(), Fill::Solid(rgba(0xffffffff).into()), Edges::default(), rgba(0).into()),
            curve: CornerCurve::Circular,
        };
        let items = vec![make(a), make(a), make(b), make(b), make(b), make(a)];
        let mut runs = Vec::new();
        let mut i = 0;
        while i < items.len() {
            let end = clip_run_end(&items, i);
            runs.push((i..end, items[i].clip));
            i = end;
        }
        assert_eq!(runs, vec![(0..2, a), (2..5, b), (5..6, a)]);
    }

    #[test]
    fn specks_look_like_single_quads() {
        let specks: Vec<_> = (0..400u32).map(|i| {
            let at = |k: u32| (i * k % 977) as f32 / 977.;
            LoomSpeck { x: at(331) * 90. - 5., y: at(613) * 40., w: 0.4 + at(89), h: 0.4 + at(89), color: 0xffffff00 | (i * 7 % 256) }
        }).collect();
        let single = || for s in &specks {
            loom_quad(s.x, s.y, s.w, s.h, 0., 0., 0., 0., s.color, 0., 0);
        };
        let batch = || loom_specks(specks.as_slice().into());
        let faded = |record: &dyn Fn()| pixels(|| {
            let fades = layer::loom_fade_begin();
            record();
            assert!(!fades || layer::loom_fade_end(0.5));
        });
        let shown = pixels(single);
        assert_eq!(pixels(batch), shown);
        assert_ne!(pixels(|| {}), shown);
        assert_eq!(faded(&batch), faded(&single));
    }
}
