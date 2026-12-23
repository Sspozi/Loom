use super::{Group as Layer, Fill, PathStyleKey, Shape, Step, Stop, corners, loom_glass_supported, media, rect, stage};
use crate::desktop::{
    blur::{self, blur},
    shade::{Content, Kind, Shade},
    shader,
    text::{self, Mark, finite},
    turn::{MAX_CLIPS, Turned},
};
use gpui::{BgraImage, Bounds, Corners, EffectContents, EffectFormat, EffectImage, EffectTexture, Hsla, ImageFrame, Pixels, RenderGlyphParams, RenderImage, Rgba, point, px, rgba};
use safer_ffi::prelude::*;
use std::{
    collections::HashMap,
    hash::{DefaultHasher, Hash, Hasher},
    rc::Rc,
    sync::Arc,
    time::Duration,
};
use tiny_skia::{
    Color, FillRule, FilterQuality, GradientStop, IntSize, LineCap, LineJoin, LinearGradient, Mask, Paint, PathBuilder, Pattern, Pixmap, PixmapRef, Point, Rect, Shader, SpreadMode,
    Stroke, StrokeDash, Transform,
};

const CELLS_PER_SIGMA: f32 = 4.;
const MAX_SIDE: f32 = 1024.;
const MIN_SIGMA: f32 = 0.25;
const MAX_PARTS: usize = 4096;
const MAX_TURNED_SIDE: f32 = 4096.;
const MAX_TURNED_AREA: f32 = 8_388_608.;
const BOUNDLESS: f32 = 65_536.;
const FAR: f32 = 1e5;
const STILL_AREA: f32 = 4. * MAX_SIDE * MAX_SIDE;
const MOVING_AREA: f32 = MAX_SIDE * MAX_SIDE / 2.;
const KAPPA: f32 = 0.552_284_8;
const GRID: f32 = 64.;

pub(super) struct Drawn {
    item: usize,
    style: PathStyleKey,
    steps: Vec<Step>,
    dash: Vec<f32>,
}

#[derive(Clone)]
enum Ink {
    Solid(Hsla),
    Gradient(f32, Vec<Stop>),
}

enum Part {
    Quad(Bounds<Pixels>, Corners<Pixels>, Ink, f32, Hsla),
    Path(usize, Bounds<Pixels>, Ink),
    Glyph { origin: [f32; 2], params: RenderGlyphParams, color: Hsla },
    Shadow(Bounds<Pixels>, Corners<Pixels>, f32, Hsla),
    Picture(Bounds<Pixels>, Bounds<Pixels>, Corners<Pixels>, Arc<RenderImage>),
    Turned(Rc<Turned>),
    Layer(Layer, Bounds<Pixels>),
}

#[derive(Default)]
struct Pictures {
    flat: Vec<Arc<RenderImage>>,
    turned: Vec<Rc<Turned>>,
}

struct Held<T> {
    image: T,
    pictures: Pictures,
    painted: bool,
}

struct Capture {
    start: usize,
    outer: Option<Vec<Bounds<Pixels>>>,
}

struct Source {
    image: Arc<RenderImage>,
    map: Pixmap,
    used: bool,
}

type Sources = HashMap<(usize, u32), Source>;

struct Canvas {
    map: Pixmap,
    pictures: Pictures,
    used: bool,
}

#[derive(Default)]
pub(super) struct Layers {
    open: Vec<Capture>,
    drawn: Vec<Drawn>,
    held: HashMap<Vec<u32>, Held<Arc<RenderImage>>>,
    turned: HashMap<Vec<u32>, Held<Rc<EffectImage>>>,
    canvases: HashMap<Vec<u32>, Canvas>,
    sources: Sources,
    clips: Vec<(Bounds<Pixels>, [f32; 4])>,
    passes: Vec<f32>,
}

impl Layers {
    pub(super) fn shift(&mut self, start: usize) {
        for drawn in self.drawn.iter_mut().filter(|drawn| drawn.item >= start) {
            drawn.item += 1;
        }
    }

    pub(super) fn forget(&mut self, start: usize) {
        self.drawn.retain(|drawn| drawn.item < start);
    }

    pub(super) fn begin(&mut self) {
        self.open.clear();
        self.drawn.clear();
        self.clips.clear();
    }

    pub(super) fn record(&mut self, item: usize, style: PathStyleKey, steps: &[Step], dash: &[Pixels]) {
        if !self.open.is_empty() {
            self.drawn.push(Drawn { item, style, steps: steps.to_vec(), dash: dash.iter().map(|d| f32::from(*d)).collect() });
        }
    }

    pub(super) fn sweep(&mut self, mut retire: impl FnMut(Arc<RenderImage>)) {
        for (_, held) in self.held.extract_if(|_, held| !std::mem::take(&mut held.painted)) {
            retire(held.image);
        }
        self.turned.retain(|_, held| std::mem::take(&mut held.painted));
        self.canvases.retain(|_, canvas| std::mem::take(&mut canvas.used));
        self.sources.retain(|_, source| std::mem::take(&mut source.used));
    }
}

fn channels(color: Hsla) -> [f32; 4] {
    let color = Rgba::from(color);
    [color.r, color.g, color.b, color.a].map(|v| v.clamp(0., 1.))
}

pub(super) fn skia(color: Hsla) -> Color {
    let [r, g, b, a] = channels(color);
    Color::from_rgba(r, g, b, a).unwrap_or(Color::TRANSPARENT)
}

pub(super) fn rule(even_odd: bool) -> FillRule {
    if even_odd { FillRule::EvenOdd } else { FillRule::Winding }
}

pub(super) fn outline(steps: &[Step]) -> Option<tiny_skia::Path> {
    let mut path = PathBuilder::new();
    for step in steps {
        match *step {
            Step::Move(x, y) => path.move_to(x, y),
            Step::Line(x, y) => path.line_to(x, y),
            Step::Cubic([ax, ay, bx, by, x, y]) => path.cubic_to(ax, ay, bx, by, x, y),
            Step::Close => path.close(),
        }
    }
    path.finish()
}

pub(super) fn stroke(width: f32, cap: u32, join: u32, dash: &[f32], offset: f32) -> Stroke {
    Stroke {
        width,
        miter_limit: super::MITER_LIMIT,
        line_cap: [LineCap::Butt, LineCap::Round, LineCap::Square][cap.min(2) as usize],
        line_join: [LineJoin::Miter, LineJoin::Round, LineJoin::Bevel][join.min(2) as usize],
        dash: StrokeDash::new(if dash.len() % 2 == 0 { dash.to_vec() } else { dash.repeat(2) }, offset),
    }
}

fn edges(b: &Bounds<Pixels>) -> [f32; 4] {
    [b.left(), b.top(), b.right(), b.bottom()].map(f32::from)
}

fn rounded(path: &mut PathBuilder, [l, t, r, b]: [f32; 4], radii: [f32; 4]) {
    let most = (r - l).min(b - t) / 2.;
    let [tl, tr, br, bl] = radii.map(|v| v.clamp(0., most.max(0.)));
    let k = 1. - KAPPA;
    path.move_to(l + tl, t);
    path.line_to(r - tr, t);
    path.cubic_to(r - tr * k, t, r, t + tr * k, r, t + tr);
    path.line_to(r, b - br);
    path.cubic_to(r, b - br * k, r - br * k, b, r - br, b);
    path.line_to(l + bl, b);
    path.cubic_to(l + bl * k, b, l, b - bl * k, l, b - bl);
    path.line_to(l, t + tl);
    path.cubic_to(l, t + tl * k, l + tl * k, t, l + tl, t);
    path.close();
}

fn sides(radii: &Corners<Pixels>) -> [f32; 4] {
    [radii.top_left, radii.top_right, radii.bottom_right, radii.bottom_left].map(f32::from)
}

impl Ink {
    fn new(fill: Fill, stops: &[Stop]) -> Self {
        match fill {
            Fill::Solid(color) => Ink::Solid(color),
            Fill::Gradient { angle, start, len } => Ink::Gradient(angle, stops[start as usize..start as usize + usize::from(len)].to_vec()),
        }
    }

    fn paint(&self, bounds: &Bounds<Pixels>) -> Option<Paint<'static>> {
        let shader = match self {
            Ink::Solid(color) => Shader::SolidColor(skia(*color)),
            Ink::Gradient(angle, stops) => {
                let (first, last) = (stops.first()?, stops.last()?);
                let span = last.0 - first.0;
                let [l, t, r, b] = edges(bounds);
                let (sin, cos) = angle.to_radians().sin_cos();
                let length = ((r - l) * sin).abs() + ((b - t) * cos).abs();
                let at = |v: f32| Point::from_xy((l + r) / 2. + sin * (v - 0.5) * length, (t + b) / 2. - cos * (v - 0.5) * length);
                if span <= 0. || length <= 0. {
                    Shader::SolidColor(skia(last.1))
                } else {
                    let stops = stops.iter().map(|(v, color)| GradientStop::new((v - first.0) / span, skia(*color))).collect();
                    LinearGradient::new(at(first.0), at(last.0), stops, SpreadMode::Pad, Transform::identity())?
                }
            }
        };
        Some(Paint { shader, anti_alias: true, ..Paint::default() })
    }

    fn sign(&self, key: &mut Vec<u32>) {
        match self {
            Ink::Solid(color) => key.extend([0, u32::from(Rgba::from(*color))]),
            Ink::Gradient(angle, stops) => {
                key.extend([1, angle.to_bits(), stops.len() as u32]);
                key.extend(stops.iter().flat_map(|(at, color)| [at.to_bits(), u32::from(Rgba::from(*color))]));
            }
        }
    }
}

struct Group {
    parts: Vec<(Bounds<Pixels>, Part)>,
    bounds: Bounds<Pixels>,
}

fn grid(v: f32) -> u32 {
    (v * GRID).round() as i32 as u32
}

impl Group {
    fn gather(items: &[super::Item], start: usize, stops: &[Stop], drawn: &[Drawn]) -> Option<Self> {
        let mut group = Self { parts: Vec::new(), bounds: Bounds::default() };
        for (index, item) in items.iter().enumerate() {
            match &item.shape {
                Shape::Quad(bounds, radii, fill, border, color) => {
                    let part = Part::Quad(*bounds, *radii, Ink::new(*fill, stops), f32::from(border.top), *color);
                    group.add(item.clip, *bounds, part);
                }
                Shape::Specks(specks) => {
                    for speck in specks {
                        let (bounds, color) = (speck.bounds(), gpui::rgba(speck.color).into());
                        group.add(item.clip, bounds, Part::Quad(bounds, Corners::default(), Ink::Solid(color), 0., color));
                    }
                }
                Shape::Path(outline, fill) => {
                    let index = drawn.iter().position(|d| d.item == start + index)?;
                    group.add(item.clip, outline.area, Part::Path(index, outline.bounds, Ink::new(*fill, stops)));
                }
                Shape::Text(id, line, x, baseline, scale, _, opacity, ink) => {
                    for mark in text::block(*id)?.marks(*line as usize, *x, *baseline, *scale, *opacity, *ink)? {
                        match mark {
                            Mark::Rect(bounds, color) => {
                                group.add(item.clip, bounds, Part::Quad(bounds, Corners::default(), Ink::Solid(color), 0., color));
                            }
                            Mark::Glyph { origin, font_id, glyph_id, size, color } => {
                                let params = RenderGlyphParams {
                                    font_id,
                                    glyph_id,
                                    font_size: size,
                                    subpixel_variant: point(0, 0),
                                    scale_factor: 1.,
                                    is_emoji: false,
                                    subpixel_rendering: false,
                                    dilation: 0,
                                };
                                let (side, [x, y]) = (f32::from(size), origin);
                                group.add(item.clip, rect(x - side, y - 1.5 * side, 3. * side, 2.5 * side), Part::Glyph { origin, params, color });
                            }
                        }
                    }
                }
                Shape::Shadow(bounds, radii, shadow) if !shadow.inset => {
                    let (shape, sigma) = ((*bounds + shadow.offset).dilate(shadow.spread_radius), f32::from(shadow.blur_radius));
                    group.add(item.clip, shape.dilate(px(blur::REACH * sigma)), Part::Shadow(shape, *radii, sigma, shadow.color));
                }
                Shape::Image(draw) => {
                    group.add(item.clip, draw.bounds.intersect(&draw.image), Part::Picture(draw.bounds, draw.image, draw.radii, draw.data.clone()));
                }
                Shape::Turned(turned) => group.add(item.clip, turned.bounds(), Part::Turned(Rc::clone(turned))),
                Shape::Masked(..) | Shape::Shadow(..) | Shape::Glass(_) | Shape::Blend(..) | Shape::Pattern(_) | Shape::Backdrop(_) => return None,
                Shape::Group(Layer::Mix(..), _) => return None,
                Shape::Group(layer, bounds) => group.parts.push((item.clip, Part::Layer(*layer, *bounds))),
            }
            if group.parts.len() > MAX_PARTS {
                return None;
            }
        }
        Some(group)
    }

    fn add(&mut self, clip: Bounds<Pixels>, bounds: Bounds<Pixels>, part: Part) {
        let seen = bounds.intersect(&clip);
        if seen.is_empty() {
            return;
        }
        self.bounds = if self.bounds.is_empty() { seen } else { self.bounds.union(&seen) };
        self.parts.push((clip, part));
    }

    fn pictures(&self) -> Pictures {
        let mut pictures = Pictures::default();
        for (_, part) in &self.parts {
            match part {
                Part::Picture(.., data) => pictures.flat.push(Arc::clone(data)),
                Part::Turned(turned) => pictures.turned.push(Rc::clone(turned)),
                _ => {}
            }
        }
        pictures
    }

    fn is_plain(&self, conics: &super::conic::Cache) -> bool {
        self.parts.iter().all(|(clip, part)| {
            *clip == boundless()
                && match part {
                    Part::Quad(..) | Part::Path(..) => true,
                    Part::Picture(.., data) => conics.holds(data),
                    _ => false,
                }
        })
    }

    fn key(&self, resolution: f32, sigma: f32, drawn: &[Drawn]) -> Vec<u32> {
        let grid = |v: f32| if sigma == 0. { v.to_bits() } else { grid(v) };
        let [left, top, right, bottom] = edges(&self.bounds);
        let place = |b: &Bounds<Pixels>, key: &mut Vec<u32>| {
            let [l, t, r, b] = edges(b);
            key.extend([l - left, t - top, r - left, b - top].map(grid));
        };
        let mut key = vec![resolution.to_bits(), sigma.to_bits(), grid(right - left), grid(bottom - top)];
        for (clip, part) in &self.parts {
            place(&clip.intersect(&self.bounds), &mut key);
            match part {
                Part::Quad(bounds, radii, ink, border, color) => {
                    key.push(2);
                    place(bounds, &mut key);
                    key.extend(sides(radii).map(f32::to_bits));
                    key.extend([border.to_bits(), u32::from(Rgba::from(*color))]);
                    ink.sign(&mut key);
                }
                Part::Path(index, bounds, ink) => {
                    let drawn = &drawn[*index];
                    let (kind, width) = match drawn.style {
                        PathStyleKey::Fill(even_odd) => (u32::from(even_odd), 0),
                        PathStyleKey::Stroke { width, cap, join } => (2 + cap * 4 + join * 16, width),
                    };
                    key.extend([3, kind, width, drawn.dash.len() as u32]);
                    key.extend(drawn.dash.iter().map(|v| v.to_bits()));
                    place(bounds, &mut key);
                    key.push(drawn.steps.len() as u32);
                    for step in &drawn.steps {
                        match *step {
                            Step::Move(x, y) => key.extend([0, grid(x - left), grid(y - top)]),
                            Step::Line(x, y) => key.extend([1, grid(x - left), grid(y - top)]),
                            Step::Cubic([ax, ay, bx, by, x, y]) => {
                                key.extend([2, grid(ax - left), grid(ay - top), grid(bx - left), grid(by - top), grid(x - left), grid(y - top)]);
                            }
                            Step::Close => key.push(3),
                        }
                    }
                    ink.sign(&mut key);
                }
                Part::Shadow(bounds, radii, sigma, color) => {
                    key.push(5);
                    place(bounds, &mut key);
                    key.extend(sides(radii).map(f32::to_bits));
                    key.extend([sigma.to_bits(), u32::from(Rgba::from(*color))]);
                }
                Part::Picture(bounds, image, radii, data) => {
                    let address = Arc::as_ptr(data) as usize as u64;
                    key.extend([6, address as u32, (address >> 32) as u32]);
                    place(bounds, &mut key);
                    place(image, &mut key);
                    key.extend(sides(radii).map(f32::to_bits));
                }
                Part::Layer(layer, bounds) => {
                    let (kind, opacity) = match layer {
                        Layer::Keep { clears } => (u32::from(*clears), 0.),
                        Layer::Mask => (2, 0.),
                        Layer::Over(opacity) => (3, *opacity),
                        Layer::Erase => (4, 0.),
                        Layer::Outside | Layer::Mix(..) => (5, 0.),
                    };
                    key.extend([8, kind, opacity.to_bits()]);
                    place(bounds, &mut key);
                }
                Part::Turned(turned) => {
                    let (address, t) = (Rc::as_ptr(&turned.picture) as usize as u64, turned.place);
                    key.extend([7, address as u32, (address >> 32) as u32]);
                    key.extend([t.sx, t.kx, t.ky, t.sy, t.tx - left, t.ty - top].map(f32::to_bits));
                    key.extend([turned.opacity.to_bits(), turned.clips.len() as u32]);
                    for (clip, radii) in &turned.clips {
                        place(clip, &mut key);
                        key.extend(radii.map(f32::to_bits));
                    }
                }
                Part::Glyph { origin, params, color } => {
                    let mut hash = DefaultHasher::new();
                    (params.font_id, params.glyph_id).hash(&mut hash);
                    let hash = hash.finish();
                    key.extend([4, hash as u32, (hash >> 32) as u32, f32::from(params.font_size).to_bits()]);
                    key.extend([grid(origin[0] - left), grid(origin[1] - top), u32::from(Rgba::from(*color))]);
                }
            }
        }
        key
    }

    fn draw(&self, resolution: f32, drawn: &[Drawn], sources: &mut Sources, detailed: bool) -> Option<Pixmap> {
        let [left, top, right, bottom] = edges(&self.bounds);
        let size = [right - left, bottom - top].map(|side| (side * resolution).ceil().max(1.) as u32);
        let mut map = Pixmap::new(size[0], size[1])?;
        let view = Transform::from_row(resolution, 0., 0., resolution, -left * resolution, -top * resolution);
        let mut mask: Option<(Bounds<Pixels>, Mask)> = None;
        let mut kept: Vec<Pixmap> = Vec::new();
        for (clip, part) in &self.parts {
            let whole = self.bounds.intersect(clip) == self.bounds;
            if !whole && mask.as_ref().is_none_or(|(known, _)| known != clip) {
                let [l, t, r, b] = edges(&clip.intersect(&self.bounds));
                let mut made = Mask::new(size[0], size[1])?;
                made.fill_path(&PathBuilder::from_rect(Rect::from_ltrb(l, t, r, b)?), FillRule::Winding, true, view);
                mask = Some((*clip, made));
            }
            let mask = mask.as_ref().filter(|_| !whole).map(|(_, mask)| mask);
            match part {
                Part::Quad(bounds, radii, ink, border, color) => {
                    let (area, radii) = (edges(bounds), sides(radii));
                    let under = if *border > 0. && color.a == 1. { border / 2. } else { 0. };
                    let mut path = PathBuilder::new();
                    rounded(&mut path, [area[0] + under, area[1] + under, area[2] - under, area[3] - under], radii.map(|v| (v - under).max(0.)));
                    if let (Some(path), Some(paint)) = (path.finish(), ink.paint(bounds)) {
                        map.fill_path(&path, &paint, FillRule::Winding, view, mask);
                    }
                    if *border > 0. {
                        let [l, t, r, b] = area;
                        let mut path = PathBuilder::new();
                        rounded(&mut path, area, radii);
                        if r - l > 2. * border && b - t > 2. * border {
                            rounded(&mut path, [l + border, t + border, r - border, b - border], radii.map(|v| (v - border).max(0.)));
                        }
                        if let (Some(path), Some(paint)) = (path.finish(), Ink::Solid(*color).paint(bounds)) {
                            map.fill_path(&path, &paint, FillRule::EvenOdd, view, mask);
                        }
                    }
                }
                Part::Path(index, bounds, ink) => {
                    let drawn = &drawn[*index];
                    let (Some(path), Some(paint)) = (outline(&drawn.steps), ink.paint(bounds)) else { continue };
                    match drawn.style {
                        PathStyleKey::Fill(even_odd) => map.fill_path(&path, &paint, rule(even_odd), view, mask),
                        PathStyleKey::Stroke { width, cap, join } => {
                            map.stroke_path(&path, &paint, &stroke(f32::from_bits(width), cap, join, &drawn.dash, 0.), view, mask);
                        }
                    }
                }
                Part::Shadow(bounds, radii, sigma, color) => {
                    let area = edges(bounds);
                    let Some((map_of_shadow, place)) = shadow(area, sides(radii), *sigma, *color, resolution) else {
                        let mut path = PathBuilder::new();
                        rounded(&mut path, area, sides(radii));
                        if let (Some(path), Some(paint)) = (path.finish(), Ink::Solid(*color).paint(bounds)) {
                            map.fill_path(&path, &paint, FillRule::Winding, view, mask);
                        }
                        continue;
                    };
                    stamp(&mut map, &map_of_shadow, place, place, [0.; 4], view, mask);
                }
                Part::Picture(bounds, image, radii, data) => {
                    let side = f32::from(image.size.width.max(image.size.height)) * resolution;
                    let most = if detailed { (side as u32).clamp(blur::SOURCE_SIDE, MAX_TURNED_SIDE as u32).next_power_of_two() } else { blur::SOURCE_SIDE };
                    let source = source(sources, data, most)?;
                    let area = edges(&bounds.intersect(image));
                    stamp(&mut map, source, edges(image), area, sides(radii), view, mask);
                }
                Part::Layer(Layer::Keep { clears }, _) => {
                    kept.push(map.clone());
                    if *clears {
                        map.fill(Color::TRANSPARENT);
                    }
                }
                Part::Layer(layer, _) => {
                    let first = kept.len().checked_sub(layer.reads())?;
                    let images: Vec<Pixmap> = kept.drain(first..).collect();
                    combine(&mut map, *layer, &images);
                }
                Part::Turned(turned) => {
                    let (EffectContents::Pixels(pixels), [width, height]) = (&turned.picture.contents, turned.picture.texture.size) else { return None };
                    let shader = Pattern::new(PixmapRef::from_bytes(pixels, width, height)?, SpreadMode::Pad, FilterQuality::Bilinear, turned.opacity, turned.place);
                    let paint = Paint { shader, anti_alias: true, ..Paint::default() };
                    let path = PathBuilder::from_rect(Rect::from_xywh(0., 0., width as f32, height as f32)?).transform(turned.place)?;
                    let mut rounds: Option<Mask> = None;
                    for (clip, radii) in &turned.clips {
                        let mut path = PathBuilder::new();
                        rounded(&mut path, edges(clip), *radii);
                        let path = path.finish()?;
                        if let Some(mask) = &mut rounds {
                            mask.intersect_path(&path, FillRule::Winding, true, view);
                        } else if let Some(mask) = mask {
                            rounds.insert(mask.clone()).intersect_path(&path, FillRule::Winding, true, view);
                        } else {
                            rounds.insert(Mask::new(size[0], size[1])?).fill_path(&path, FillRule::Winding, true, view);
                        }
                    }
                    map.fill_path(&path, &paint, FillRule::Winding, view, rounds.as_ref().or(mask));
                }
                Part::Glyph { origin, params, color } => {
                    let params = RenderGlyphParams { scale_factor: resolution, ..params.clone() };
                    let (bounds, coverage) = text::system()?.glyph_coverage(&params, *color).ok()?;
                    let x = ((origin[0] - left) * resolution).round() as i32 + bounds.origin.x.0;
                    let y = ((origin[1] - top) * resolution).round() as i32 + bounds.origin.y.0;
                    cover(&mut map, [x, y], bounds.size.width.0, &coverage, channels(*color), mask);
                }
            }
        }
        Some(map)
    }
}

fn combine(map: &mut Pixmap, layer: Layer, kept: &[Pixmap]) {
    let share = |v: u8, part: f32| f32::from(v) * part;
    let pixels = map.data_mut().as_chunks_mut::<4>().0;
    let first = kept[0].data().as_chunks::<4>().0;
    let second = kept.last().unwrap_or(&kept[0]).data().as_chunks::<4>().0;
    for ((drawn, first), second) in pixels.iter_mut().zip(first).zip(second) {
        let alpha = f32::from(drawn[3]) / 255.;
        *drawn = [0, 1, 2, 3].map(|i| {
            let v = match layer {
                Layer::Keep { .. } | Layer::Mix(..) => f32::from(drawn[i]),
                Layer::Mask => share(first[i], 1. - alpha) + share(second[i], alpha),
                Layer::Over(opacity) => share(drawn[i], opacity) + share(first[i], 1. - alpha * opacity),
                Layer::Erase => share(first[i], 1. - alpha),
                Layer::Outside => share(drawn[i], 1. - f32::from(first[3]) / 255.),
            };
            (v + 0.5) as u8
        });
    }
}

fn source<'a>(sources: &'a mut Sources, data: &Arc<RenderImage>, most: u32) -> Option<&'a Pixmap> {
    let key = (Arc::as_ptr(data) as usize, most);
    if !sources.contains_key(&key) {
        let size = data.size(0);
        let size = (u32::try_from(size.width.0).ok()?, u32::try_from(size.height.0).ok()?);
        let (width, height, mut small) = blur::reduce_to(most, data.as_bytes(0)?.as_chunks::<4>().0, size, data.is_premultiplied(0));
        for pixel in small.as_chunks_mut::<4>().0 {
            pixel.swap(0, 2);
            let alpha = pixel[3];
            for channel in &mut pixel[..3] {
                *channel = (*channel).min(alpha);
            }
        }
        let map = Pixmap::from_vec(small, IntSize::from_wh(width, height)?)?;
        sources.insert(key, Source { image: Arc::clone(data), map, used: true });
    }
    let source = sources.get_mut(&key)?;
    debug_assert!(Arc::ptr_eq(&source.image, data));
    source.used = true;
    Some(&source.map)
}

fn stamp(map: &mut Pixmap, picture: &Pixmap, [l, t, r, b]: [f32; 4], area: [f32; 4], radii: [f32; 4], view: Transform, mask: Option<&Mask>) {
    let (across, down) = ((r - l) / picture.width() as f32, (b - t) / picture.height() as f32);
    let mut path = PathBuilder::new();
    rounded(&mut path, area, radii);
    let Some(path) = path.finish() else { return };
    let place = Transform::from_row(across, 0., 0., down, l, t);
    let shader = Pattern::new(picture.as_ref(), SpreadMode::Pad, FilterQuality::Bilinear, 1., place);
    map.fill_path(&path, &Paint { shader, anti_alias: true, ..Paint::default() }, FillRule::Winding, view, mask);
}

fn shadow([l, t, r, b]: [f32; 4], radii: [f32; 4], sigma: f32, color: Hsla, resolution: f32) -> Option<(Pixmap, [f32; 4])> {
    let size = [r - l, b - t];
    let shape = blur::Shape::new(size, [0., 0., size[0], size[1]], sigma)?;
    let resolution = resolution.min(CELLS_PER_SIGMA / sigma).min(MAX_SIDE / size[0].max(size[1]));
    let mut map = Pixmap::new((size[0] * resolution).ceil().max(1.) as u32, (size[1] * resolution).ceil().max(1.) as u32)?;
    let mut path = PathBuilder::new();
    rounded(&mut path, [0., 0., size[0], size[1]], radii);
    let paint = Paint { shader: Shader::SolidColor(skia(color)), anti_alias: true, ..Paint::default() };
    let view = Transform::from_scale(map.width() as f32 / size[0], map.height() as f32 / size[1]);
    map.fill_path(&path.finish()?, &paint, FillRule::Winding, view, None);
    let soft = blur(map.data().as_chunks::<4>().0, (map.width(), map.height()), true, shape)?;
    let reach = blur::REACH * sigma;
    let map = Pixmap::from_vec(soft.pixels, IntSize::from_wh(soft.width, soft.height)?)?;
    Some((map, [l - reach, t - reach, r + reach, b + reach]))
}

fn cover(map: &mut Pixmap, [x, y]: [i32; 2], width: i32, coverage: &[u8], [r, g, b, a]: [f32; 4], mask: Option<&Mask>) {
    if width <= 0 {
        return;
    }
    let (columns, rows) = (map.width() as i32, map.height() as i32);
    let pixels = map.data_mut().as_chunks_mut::<4>().0;
    for (row, line) in coverage.chunks_exact(width as usize).enumerate() {
        let py = y + row as i32;
        if !(0..rows).contains(&py) {
            continue;
        }
        for (column, &part) in line.iter().enumerate() {
            let px = x + column as i32;
            if part == 0 || !(0..columns).contains(&px) {
                continue;
            }
            let index = (py * columns + px) as usize;
            let clip = mask.map_or(1., |mask| f32::from(mask.data()[index]) / 255.);
            let alpha = a * f32::from(part) / 255. * clip;
            for (under, over) in pixels[index].iter_mut().zip([r * alpha, g * alpha, b * alpha, alpha]) {
                *under = round_channel(over * 255. + f32::from(*under) * (1. - alpha));
            }
        }
    }
}

fn round_channel(value: f32) -> u8 {
    if value < 0.5 { 0 } else { (value + 0.5) as u8 }
}

pub(super) fn bitmap(width: u32, height: u32, mut pixels: Vec<u8>) -> Option<Arc<RenderImage>> {
    for pixel in pixels.as_chunks_mut::<4>().0 {
        pixel.swap(0, 2);
    }
    let image = BgraImage::from_premultiplied_bgra(width, height, pixels).ok()?;
    Some(Arc::new(RenderImage::from_frames([ImageFrame { image, delay: Duration::ZERO }])))
}

fn soften(map: &Pixmap, size: [f32; 2], sigma: f32) -> Option<Arc<RenderImage>> {
    let shape = blur::Shape::new(size, [0., 0., size[0], size[1]], sigma)?;
    let soft = blur(map.data().as_chunks::<4>().0, (map.width(), map.height()), true, shape)?;
    bitmap(soft.width, soft.height, soft.pixels)
}

struct Bend<'a> {
    source: Bounds<Pixels>,
    height: f32,
    fade: f32,
    above: f32,
    radii: [f32; 4],
    strips: &'a [[f32; 4]],
    alphas: &'a [f32],
}

fn mix(a: f32, b: f32, t: f32) -> f32 {
    a + (b - a) * t
}

impl Bend<'_> {
    fn valid(&self, scale: f32) -> bool {
        let [l, t, r, b] = edges(&self.source);
        let width = ((r - l) * scale).ceil();
        let height = ((b - t) * scale).ceil();
        if ![l, t, r, b, scale, width, height, self.height, self.fade, self.above].into_iter().all(f32::is_finite)
            || scale <= 0. || width < 1. || height < 1.
            || width > 8. * MAX_SIDE || height > MAX_SIDE || width * height > MAX_SIDE * MAX_SIDE
            || self.height <= 0. || self.height > b - t || self.fade <= 0. || self.fade > self.height
            || self.above < 0. || !(self.above * scale).is_finite()
            || self.strips.is_empty() || self.strips.len() > 256 || !(2..=256).contains(&self.alphas.len())
            || !self.alphas.iter().all(|v| (0. ..=1.).contains(v))
            || !self.radii.iter().all(|v| v.is_finite() && *v >= 0.)
        {
            return false;
        }
        let mut last = 0.;
        for &[top, a, bottom, b] in self.strips {
            if ![top, a, bottom, b].into_iter().all(f32::is_finite)
                || (top - last).abs() > 0.001 * self.height
                || bottom <= top || !(0.001..=16.).contains(&a) || !(0.001..=16.).contains(&b)
            {
                return false;
            }
            last = bottom;
        }
        last >= self.height
    }

    fn row(&self, y: f32) -> Option<[f32; 3]> {
        let (index, &[top, a, bottom, b]) = self.strips.iter().enumerate().find(|(_, strip)| y <= strip[2])?;
        let t = ((y - top) / (bottom - top)).clamp(0., 1.);
        let scale = mix(a, b, t);
        let source = (index as f32 + t * b / scale) * f32::from(self.source.size.height) / self.strips.len() as f32;
        let last = self.alphas.len() - 1;
        let at = ((y - self.height + self.fade) / self.fade).clamp(0., 1.) * last as f32;
        let i = (at as usize).min(last - 1);
        let alpha = mix(self.alphas[i], self.alphas[i + 1], at - i as f32);
        Some([source, scale, alpha])
    }

    fn sign(&self, key: &mut Vec<u32>) {
        key.extend([self.height, self.fade, self.above, f32::from(self.source.size.width), f32::from(self.source.size.height)].map(f32::to_bits));
        key.extend(self.radii.map(f32::to_bits));
        key.extend([self.strips.len() as u32, self.alphas.len() as u32]);
        key.extend(self.strips.iter().flatten().chain(self.alphas).map(|v| v.to_bits()));
    }

    fn draw(&self, map: &Pixmap, resolution: f32) -> Option<Arc<RenderImage>> {
        let width = map.width() as usize;
        let height = (self.height * resolution).ceil() as usize;
        let logical_width = f32::from(self.source.size.width);
        let output_x = width as f32 / logical_width;
        let output_y = height as f32 / self.height;
        let center = logical_width * resolution / 2.;
        let source = map.data().as_chunks::<4>().0;
        let mut pixels = vec![0u8; width.checked_mul(height)?.checked_mul(4)?];
        let mask = if self.radii.iter().any(|r| *r > 0.) {
            let mut path = PathBuilder::new();
            rounded(&mut path, [0., -self.above, f32::from(self.source.size.width), self.height], self.radii);
            let mut mask = Mask::new(width as u32, height as u32)?;
            mask.fill_path(&path.finish()?, FillRule::Winding, true, Transform::from_scale(output_x, output_y));
            Some(mask)
        } else {
            None
        };
        for (row, line) in pixels.chunks_exact_mut(width * 4).enumerate() {
            let y = ((row as f32 + 0.5) / output_y).min(self.height);
            let [from, scale, alpha] = self.row(y)?;
            let sy = (from * resolution - 0.5).clamp(0., map.height() as f32 - 1.);
            let y0 = sy as usize;
            let y1 = (y0 + 1).min(map.height() as usize - 1);
            let dy = sy - y0 as f32;
            let top_row = &source[y0 * width..(y0 + 1) * width];
            let bottom_row = &source[y1 * width..(y1 + 1) * width];
            let mask = mask.as_ref().map(|m| &m.data()[row * width..(row + 1) * width]);
            for (column, pixel) in line.as_chunks_mut::<4>().0.iter_mut().enumerate() {
                let x = (column as f32 + 0.5 - width as f32 / 2.) / output_x;
                let sx = center + x * resolution / scale - 0.5;
                if sx <= -1. || sx >= width as f32 {
                    continue;
                }
                let x0 = if sx < 0. { -1 } else { sx as i32 };
                let dx = sx - x0 as f32;
                let sample = |x: i32, row: &[[u8; 4]]| row.get(x as usize).copied().unwrap_or([0; 4]);
                let (a, b) = (sample(x0, top_row), sample(x0 + 1, top_row));
                let (c, d) = (sample(x0, bottom_row), sample(x0 + 1, bottom_row));
                let opacity = alpha * mask.map_or(1., |m| f32::from(m[column]) / 255.);
                for channel in 0..4 {
                    let top = mix(f32::from(a[channel]), f32::from(b[channel]), dx);
                    let bottom = mix(f32::from(c[channel]), f32::from(d[channel]), dx);
                    pixel[channel] = round_channel(mix(top, bottom, dy) * opacity);
                }
            }
        }
        bitmap(width as u32, height as u32, pixels)
    }
}

#[derive(Clone, Copy)]
struct Reveal {
    size: [f32; 2],
    radius: f32,
    inverted: bool,
    matrix: [f32; 6],
}

impl Reveal {
    fn bands(&self, clip: Bounds<Pixels>) -> Vec<Bounds<Pixels>> {
        let [left, top, right, bottom] = edges(&clip);
        let [w, h] = self.size;
        let [a, b, c, d, x, y] = self.matrix;
        let r = self.radius.clamp(0., w.min(h) / 2.);
        let mut polygon = Vec::with_capacity(37);
        for (corner, (cx, cy)) in [(w - r, h - r), (r, h - r), (r, r), (w - r, r)].into_iter().enumerate() {
            for i in 0..=8 {
                let angle = (corner * 8 + i) as f32 * std::f32::consts::PI / 16.;
                let (u, v) = (cx + r * angle.cos(), cy + r * angle.sin());
                polygon.push((x + a * u + c * v, y + b * u + d * v));
            }
        }
        polygon.push(polygon[0]);
        let mut ys = vec![top, bottom];
        ys.extend(polygon.iter().map(|p| p.1).filter(|v| top < *v && *v < bottom));
        if b != 0. || c != 0. {
            let low = polygon.iter().map(|p| p.1).fold(bottom, f32::min).max(top);
            let high = polygon.iter().map(|p| p.1).fold(top, f32::max).min(bottom);
            if high > low {
                ys.extend((1..32).map(|i| low + (high - low) * i as f32 / 32.));
            }
        }
        ys.sort_by(f32::total_cmp);
        ys.dedup();
        let mut bands = Vec::new();
        for pair in ys.windows(2) {
            let (lo, hi) = (pair[0], pair[1]);
            let mid = (lo + hi) / 2.;
            let mut add = |l: f32, r: f32| {
                if r > l { bands.push(rect(l, lo, r - l, hi - lo)); }
            };
            let (mut l, mut r) = (right, left);
            for edge in polygon.windows(2) {
                let ((x0, y0), (x1, y1)) = (edge[0], edge[1]);
                if (y0 <= mid) != (y1 <= mid) {
                    let x = x0 + (x1 - x0) * ((mid - y0) / (y1 - y0));
                    l = l.min(x);
                    r = r.max(x);
                }
            }
            if self.inverted {
                if l >= r { add(left, right); } else {
                    add(left, l);
                    add(r, right);
                }
            } else {
                add(l.max(left), r.min(right));
            }
        }
        bands
    }

    fn fallback(&self, s: &mut super::Stage, start: usize) {
        let Some(&clip) = s.clips.last() else { return };
        let bands: Arc<[_]> = self.bands(clip).into();
        let items = s.frame.items.split_off(start);
        for mut item in items {
            item.shape = match item.shape {
                Shape::Masked(shape, inner) => {
                    let shared: Vec<_> = bands.iter().flat_map(|a| inner.iter().map(move |b| a.intersect(b))).filter(|b| !b.is_empty()).collect();
                    Shape::Masked(shape, shared.into())
                }
                shape => Shape::Masked(Box::new(shape), bands.clone()),
            };
            s.frame.items.push(item);
        }
    }

    fn draw(&self, mut map: Pixmap, scale: f32) -> Option<Arc<RenderImage>> {
        let [a, b, c, d, x, y] = self.matrix.map(|v| v * scale);
        let mut path = PathBuilder::new();
        rounded(&mut path, [0., 0., self.size[0], self.size[1]], [self.radius; 4]);
        let mut mask = Mask::new(map.width(), map.height())?;
        mask.fill_path(&path.finish()?, FillRule::Winding, true, Transform::from_row(a, b, c, d, x, y));
        if self.inverted {
            mask.invert();
        }
        map.apply_mask(&mask);
        bitmap(map.width(), map.height(), map.take())
    }
}

enum Effect<'a> {
    Blur(f32),
    Bend(Bend<'a>),
    Reveal(Reveal),
    Shade(Shade<'a>, Bounds<Pixels>, Bounds<Pixels>),
}

fn paint_shade(shade: &Shade<'_>, view: &Bounds<Pixels>, region: &Bounds<Pixels>, map: &Pixmap) -> Option<Arc<RenderImage>> {
    let ([left, top, right, bottom], [l, t, r, b]) = (edges(view), edges(region));
    let across = map.width() as f32 / (r - l);
    let down = map.height() as f32 / (b - t);
    let content = Content {
        pixels: map.data().as_chunks::<4>().0,
        columns: map.width() as usize,
        rows: map.height() as usize,
        origin: [(left - l) * across, (top - t) * down],
        density: [(right - left) / shade.size[0] * across, (bottom - top) / shade.size[1] * down],
    };
    bitmap(map.width(), map.height(), shade.draw(&content)?)
}

fn begin_layer(bend: bool) {
    stage(|s| {
        let outer = bend.then(|| std::mem::take(&mut s.clips));
        s.layers.open.push(Capture { start: s.frame.items.len(), outer });
    });
}

fn paint_layer(s: &mut super::Stage, start: usize, mut effect: Effect<'_>) -> bool {
    if start >= s.frame.items.len() {
        return false;
    }
    let Some(mut group) = Group::gather(&s.frame.items[start..], start, &s.frame.stops, &s.layers.drawn) else { return false };
    if group.parts.is_empty() {
        return false;
    }
    let size = [group.bounds.size.width, group.bounds.size.height].map(f32::from);
    let (resolution, sigma, place) = match &mut effect {
        Effect::Blur(sigma) => {
            let sigma = *sigma;
            if blur::Shape::new(size, [0., 0., size[0], size[1]], sigma).is_none() {
                return false;
            }
            let resolution = (CELLS_PER_SIGMA / sigma).min(s.scale.max(1.)).min(MAX_SIDE / size[0].max(size[1]));
            (resolution, sigma, group.bounds.dilate(px(blur::REACH * sigma)))
        }
        Effect::Reveal(reveal) => {
            let [w, h] = size.map(|v| (v * s.scale).ceil());
            if !(w >= 1. && h >= 1. && w <= MAX_SIDE * 8. && h <= MAX_SIDE * 8. && w * h <= MAX_SIDE * MAX_SIDE * 4.) {
                return false;
            }
            let [left, top, ..] = edges(&group.bounds);
            reveal.matrix[4] -= left;
            reveal.matrix[5] -= top;
            (s.scale, 0., group.bounds)
        }
        Effect::Bend(bend) => {
            if !bend.valid(s.scale) {
                return false;
            }
            group.bounds = bend.source;
            let mut place = bend.source;
            place.size.height = px(bend.height);
            (s.scale, 0., place)
        }
        Effect::Shade(shade, view, region) => {
            group.bounds = *region;
            let [width, height] = [region.size.width, region.size.height].map(f32::from);
            let area = if shade.moves() { MOVING_AREA } else { STILL_AREA };
            let resolution = s.scale.min((area / (width * height)).sqrt()).min(MAX_TURNED_SIDE / width.max(height)).min(shade.finest() * shade.size[0] / f32::from(view.size.width));
            if !resolution.is_finite() || resolution <= 0. {
                return false;
            }
            (resolution, 0., *region)
        }
    };
    let mut key = group.key(resolution, sigma, &s.layers.drawn);
    let mut content = None;
    match &effect {
        Effect::Blur(_) => {}
        Effect::Bend(bend) => bend.sign(&mut key),
        Effect::Reveal(reveal) => {
            key.extend([u32::MAX, reveal.inverted as u32, reveal.radius.to_bits()]);
            key.extend(reveal.size.map(f32::to_bits));
            key.extend(reveal.matrix.map(f32::to_bits));
        }
        Effect::Shade(shade, view, region) => {
            content = Some(key.clone());
            key.extend(edges(view).into_iter().zip(edges(region)).map(|(a, b)| (a - b).to_bits()));
            shade.sign(&mut key);
        }
    }
    let data = match s.layers.held.get_mut(&key) {
        Some(held) => {
            held.painted = true;
            held.image.clone()
        }
        None => {
            let known = content.as_ref().and_then(|key| s.layers.canvases.remove(key)).map(|canvas| canvas.map);
            let Some(map) = known.or_else(|| group.draw(resolution, &s.layers.drawn, &mut s.layers.sources, content.is_some())) else { return false };
            let (image, map) = match &effect {
                Effect::Blur(sigma) => (soften(&map, size, *sigma), Some(map)),
                Effect::Bend(bend) => (bend.draw(&map, resolution), Some(map)),
                Effect::Reveal(reveal) => (reveal.draw(map, resolution), None),
                Effect::Shade(shade, view, region) => (paint_shade(shade, view, region, &map), Some(map)),
            };
            if let (Some(key), Some(map)) = (content, map) {
                s.layers.canvases.insert(key, Canvas { map, pictures: group.pictures(), used: true });
            }
            let Some(image) = image else { return false };
            s.layers.held.insert(key, Held { image: image.clone(), pictures: group.pictures(), painted: true });
            image
        }
    };
    s.frame.items.truncate(start);
    s.layers.drawn.retain(|drawn| drawn.item < start);
    s.push(Some(place), Shape::Image(media::Draw::whole(place, data)));
    true
}

fn boundless() -> Bounds<Pixels> {
    rect(-BOUNDLESS, -BOUNDLESS, 2. * BOUNDLESS, 2. * BOUNDLESS)
}

fn seen(t: Transform, clip: &Bounds<Pixels>) -> Option<Bounds<Pixels>> {
    let ([l, t, r, b], back) = (edges(clip), t.invert()?);
    let area = Rect::from_ltrb(l, t, r, b)?.transform(back)?;
    Some(rect(area.x(), area.y(), area.width(), area.height()))
}

fn shade(s: &mut super::Stage, start: usize, offset: [f32; 2], sigma: f32, color: Hsla) -> Option<media::Draw> {
    let group = Group::gather(&s.frame.items[start..], start, &s.frame.stops, &s.layers.drawn).filter(|group| !group.parts.is_empty())?;
    let size = [group.bounds.size.width, group.bounds.size.height].map(f32::from);
    let resolution = (CELLS_PER_SIGMA / sigma).min(s.scale.max(1.)).min(MAX_SIDE / size[0].max(size[1]));
    let mut key = group.key(resolution, sigma, &s.layers.drawn);
    key.extend([8, u32::from(Rgba::from(color))]);
    let data = if let Some(held) = s.layers.held.get_mut(&key) {
        held.painted = true;
        held.image.clone()
    } else {
        let shape = blur::Shape::new(size, [0., 0., size[0], size[1]], sigma)?;
        let map = group.draw(resolution, &s.layers.drawn, &mut s.layers.sources, false)?;
        let mut soft = blur(map.data().as_chunks::<4>().0, (map.width(), map.height()), true, shape)?;
        let [red, green, blue, opacity] = channels(color);
        for pixel in soft.pixels.as_chunks_mut::<4>().0 {
            let alpha = f32::from(pixel[3]) * opacity;
            *pixel = [red, green, blue, 1.].map(|v| (v * alpha).round() as u8);
        }
        let image = bitmap(soft.width, soft.height, soft.pixels)?;
        s.layers.held.insert(key, Held { image: image.clone(), pictures: group.pictures(), painted: true });
        image
    };
    let place = group.bounds.dilate(px(blur::REACH * sigma)) + point(px(offset[0]), px(offset[1]));
    Some(media::Draw::whole(place, data))
}

#[ffi_export]
pub fn loom_shade_begin() {
    begin_layer(false);
    stage(|s| {
        if let Some(capture) = s.layers.open.last_mut() {
            capture.outer = Some(std::mem::replace(&mut s.clips, vec![boundless()]));
        }
    });
}

#[ffi_export]
pub fn loom_shade_end(dx: f32, dy: f32, sigma: f32, color: u32) -> bool {
    stage(|s| {
        if !matches!(s.layers.open.last(), Some(Capture { outer: Some(_), .. })) {
            return false;
        }
        let Some(Capture { start, outer: Some(clips) }) = s.layers.open.pop() else { return false };
        s.clips = clips;
        let valid = [dx, dy, sigma].into_iter().all(f32::is_finite) && start < s.frame.items.len();
        let shadow = if valid { shade(s, start, [dx, dy], sigma.max(MIN_SIGMA), rgba(color).into()) } else { None };
        let clip = s.clips.last().copied().unwrap_or_default();
        let mut content = s.frame.items.split_off(start.min(s.frame.items.len()));
        let mut drawn = s.layers.drawn.split_off(s.layers.drawn.iter().position(|drawn| drawn.item >= start).unwrap_or(s.layers.drawn.len()));
        let done = shadow.is_some();
        if let Some(draw) = shadow {
            s.push(Some(draw.bounds), Shape::Image(draw));
        }
        let moved = s.frame.items.len() - start;
        for item in &mut content {
            item.clip = item.clip.intersect(&clip);
        }
        s.frame.items.append(&mut content);
        if !s.layers.open.is_empty() {
            drawn.iter_mut().for_each(|drawn| drawn.item += moved);
            s.layers.drawn.append(&mut drawn);
        }
        done
    })
}

fn turn_layer(s: &mut super::Stage, start: usize, t: Transform, clips: Vec<(Bounds<Pixels>, [f32; 4])>, opacity: f32) -> bool {
    let Some(mut group) = Group::gather(&s.frame.items[start..], start, &s.frame.stops, &s.layers.drawn) else { return false };
    if group.is_plain(&s.conics) {
        return false;
    }
    let scale = s.scale;
    let fits = |b: &Bounds<Pixels>| {
        let [w, h] = [b.size.width, b.size.height].map(|side| f32::from(side) * scale);
        w.max(h) <= MAX_TURNED_SIDE && w * h <= MAX_TURNED_AREA
    };
    if !fits(&group.bounds) {
        let Some(seen) = s.clips.last().and_then(|clip| seen(t, clip)) else { return false };
        group.bounds = group.bounds.intersect(&seen);
        if group.bounds.is_empty() || !fits(&group.bounds) {
            return false;
        }
    }
    let [left, top, right, bottom] = edges(&group.bounds);
    let [left, top] = [left, top].map(|v| ((v * scale).floor() - 1.) / scale);
    let [right, bottom] = [right, bottom].map(|v| ((v * scale).ceil() + 1.) / scale);
    group.bounds = rect(left, top, right - left, bottom - top);
    let key = group.key(scale, 0., &s.layers.drawn);
    let picture = match s.layers.turned.get_mut(&key) {
        Some(held) => {
            held.painted = true;
            Rc::clone(&held.image)
        }
        None => {
            let Some(map) = group.draw(scale, &s.layers.drawn, &mut s.layers.sources, true) else { return false };
            let texture = EffectTexture { size: [map.width(), map.height()], format: EffectFormat::Rgba8Unorm, mip_levels: 1 };
            let image = Rc::new(EffectImage { texture, contents: EffectContents::Pixels(map.take()) });
            s.layers.turned.insert(key, Held { image: Rc::clone(&image), pictures: group.pictures(), painted: true });
            image
        }
    };
    s.frame.items.truncate(start);
    let place = t.pre_translate(left, top).pre_scale(1. / scale, 1. / scale);
    let turned = Turned { place, picture, clips, opacity };
    s.push(Some(turned.bounds()), Shape::Turned(Rc::new(turned)));
    true
}

#[ffi_export]
pub fn loom_turn_begin() -> bool {
    if !loom_glass_supported() {
        return false;
    }
    begin_layer(true);
    stage(|s| s.clips.push(boundless()));
    true
}

#[ffi_export]
pub fn loom_turn_clip(x: f32, y: f32, w: f32, h: f32, a: f32, b: f32, c: f32, d: f32) {
    stage(|s| s.layers.clips.push((rect(x, y, w, h), sides(&corners(a, b, c, d)))));
}

#[ffi_export]
pub fn loom_turn_end(a: f32, b: f32, c: f32, d: f32, tx: f32, ty: f32, opacity: f32) -> bool {
    stage(|s| {
        if !matches!(s.layers.open.last(), Some(Capture { outer: Some(_), .. })) {
            return false;
        }
        let Some(Capture { start, outer: Some(outer) }) = s.layers.open.pop() else { return false };
        s.clips = outer;
        let t = Transform::from_row(a, b, c, d, tx, ty);
        let clips = std::mem::take(&mut s.layers.clips);
        let done = start >= s.frame.items.len() || t.is_finite() && opacity > 0. && opacity <= 1. && clips.len() <= MAX_CLIPS && turn_layer(s, start, t, clips, opacity);
        s.frame.items.truncate(if done { s.frame.items.len() } else { start });
        s.layers.drawn.retain(|drawn| drawn.item < start);
        done
    })
}

#[ffi_export]
pub fn loom_blur_begin() {
    begin_layer(false);
}

#[ffi_export]
pub fn loom_blur_end(sigma: f32) -> bool {
    stage(|s| {
        let Some(Capture { start, outer: None }) = s.layers.open.last() else { return false };
        let start = *start;
        s.layers.open.pop();
        sigma > 0. && sigma.is_finite() && paint_layer(s, start, Effect::Blur(sigma))
    })
}

#[ffi_export]
pub fn loom_reveal_begin() {
    begin_layer(false);
}

#[ffi_export]
pub fn loom_reveal_end(w: f32, h: f32, radius: f32, inverted: bool, a: f32, b: f32, c: f32, d: f32, x: f32, y: f32) -> bool {
    stage(|s| {
        let Some(Capture { start, outer: None }) = s.layers.open.last() else { return false };
        let start = *start;
        s.layers.open.pop();
        if start == s.frame.items.len() {
            return true;
        }
        let reveal = Reveal { size: [w, h], radius, inverted, matrix: [a, b, c, d, x, y] };
        if w > 0. && h > 0. && [w, h, radius, a, b, c, d, x, y].into_iter().all(f32::is_finite) {
            if !paint_layer(s, start, Effect::Reveal(reveal)) {
                reveal.fallback(s, start);
            }
            return true;
        }
        s.frame.items.truncate(start);
        s.layers.drawn.retain(|drawn| drawn.item < start);
        false
    })
}

#[ffi_export]
pub fn loom_bend_begin() {
    begin_layer(true);
}

#[ffi_export]
pub fn loom_bend_end(height: f32, fade: f32, above: f32, geometry: c_slice::Ref<'_, f32>, alphas: c_slice::Ref<'_, f32>) -> bool {
    stage(|s| {
        if !matches!(s.layers.open.last(), Some(Capture { outer: Some(_), .. })) {
            return false;
        }
        let Some(Capture { start, outer: Some(outer) }) = s.layers.open.pop() else { return false };
        let source = std::mem::replace(&mut s.clips, outer).first().copied();
        if height > 0.
            && let Some(source) = source
            && let Some((radii, rest)) = geometry.split_first_chunk::<4>()
            && let (strips, []) = rest.as_chunks::<4>()
        {
            let bend = Bend { source, height, fade, above, radii: *radii, strips, alphas: &alphas };
            if paint_layer(s, start, Effect::Bend(bend)) {
                return true;
            }
        }
        s.frame.items.truncate(start);
        s.layers.drawn.retain(|drawn| drawn.item < start);
        false
    })
}

#[ffi_export]
pub fn loom_effect_begin(x: f32, y: f32, w: f32, h: f32, reach: f32) {
    stage(|s| {
        let view = rect(x, y, w, h);
        let near = px(finite(reach).clamp(0., FAR));
        let seen = s.clips.last().map_or(view, |clip| view.intersect(&clip.dilate(near)));
        let scale = if s.scale > 0. { s.scale } else { 1. };
        let [l, t, r, b] = edges(&seen);
        let (left, top) = ((l * scale).floor() / scale, (t * scale).floor() / scale);
        let region = rect(left, top, (r * scale).ceil() / scale - left, (b * scale).ceil() / scale - top);
        let outer = std::mem::replace(&mut s.clips, vec![if seen.is_empty() { Bounds::default() } else { region }]);
        s.layers.open.push(Capture { start: s.frame.items.len(), outer: Some(outer) });
    });
}

#[ffi_export]
pub fn loom_effect_pass(across: f32, down: f32, flags: u32, x: f32, y: f32, w: f32, h: f32) {
    stage(|s| s.layers.passes.extend([across, down, flags as f32, x, y, w, h].map(finite)));
}

#[ffi_export]
pub fn loom_effect_end(kind: u32, time: f32, x: f32, y: f32, w: f32, h: f32, across: f32, down: f32, starts: c_slice::Ref<'_, f32>, columns: u32) -> bool {
    let arguments = shader::arguments();
    stage(|s| {
        let passes = std::mem::take(&mut s.layers.passes);
        if !matches!(s.layers.open.last(), Some(Capture { outer: Some(_), .. })) {
            return false;
        }
        let Some(Capture { start, outer: Some(outer) }) = s.layers.open.pop() else { return false };
        let region = std::mem::replace(&mut s.clips, outer).first().copied().unwrap_or_default();
        let shade = Kind::new(kind).map(|kind| Shade { kind, time: finite(time), size: [finite(across), finite(down)], arguments, starts: &starts, columns: columns as usize, passes: &passes });
        if let Some(shade) = shade
            && !region.is_empty()
            && paint_layer(s, start, Effect::Shade(shade, rect(x, y, w, h), region))
        {
            return true;
        }
        let clip = s.clips.last().copied().unwrap_or_default();
        for item in &mut s.frame.items[start..] {
            let seen = item.clip.intersect(&clip);
            item.clip = if seen.is_empty() { Bounds::default() } else { seen };
        }
        false
    })
}

#[cfg(test)]
mod tests {
    use super::super::{
        STAGE, begin, layer::{loom_fade_begin, loom_fade_end, loom_round_begin, loom_round_end}, loom_blend, loom_clip_pop, loom_clip_push, loom_path_begin, loom_path_close, loom_path_fill, loom_path_line, loom_path_move, loom_quad,
        loom_shadow, reset,
    };
    use super::*;
    use crate::desktop::media::tests::exclusive;

    #[test]
    fn channel_rounding_matches_at_every_half_boundary() {
        for channel in -1..=256 {
            let half = channel as f32 + 0.5;
            for offset in -32..=32 {
                let value = f32::from_bits(half.to_bits().wrapping_add_signed(offset));
                assert_eq!(round_channel(value), value.round() as u8);
            }
        }
        for value in [f32::NAN, f32::INFINITY, f32::NEG_INFINITY, f32::MAX, f32::MIN, 0., -0.] {
            assert_eq!(round_channel(value), value.round() as u8);
        }
    }

    fn start() {
        begin(rect(0., 0., 400., 400.), 1.);
    }

    fn square(x: f32, y: f32) {
        loom_quad(x, y, 40., 40., 0., 0., 0., 0., 0xff0000ff, 0., 0);
    }

    fn images() -> Vec<(Bounds<Pixels>, Arc<RenderImage>)> {
        STAGE.with_borrow(|s| {
            s.frame.items.iter().filter_map(|item| match &item.shape {
                Shape::Image(draw) => Some((draw.bounds, draw.data())),
                _ => None,
            }).collect()
        })
    }

    fn count() -> usize {
        STAGE.with_borrow(|s| s.frame.items.len())
    }

    fn held() -> usize {
        STAGE.with_borrow(|s| s.layers.held.len())
    }

    fn sweep() -> usize {
        let mut retired = 0;
        stage(|s| s.layers.sweep(|_| retired += 1));
        retired
    }

    fn turned() -> Vec<Rc<Turned>> {
        STAGE.with_borrow(|s| s.frame.items.iter().filter_map(|item| if let Shape::Turned(turned) = &item.shape { Some(Rc::clone(turned)) } else { None }).collect())
    }

    fn quarter(x: f32, y: f32) -> bool {
        loom_turn_end(0., 1., -1., 0., x, y, 1.)
    }

    fn texel(turned: &Turned, x: u32, y: u32) -> [u8; 4] {
        let EffectContents::Pixels(pixels) = &turned.picture.contents else { panic!() };
        pixels.as_chunks::<4>().0[(y * turned.picture.texture.size[0] + x) as usize]
    }

    fn at(image: &RenderImage, across: f32, down: f32) -> [u8; 4] {
        let size = image.size(0);
        let (w, h) = (size.width.0 as f32, size.height.0 as f32);
        image.as_bytes(0).unwrap().as_chunks::<4>().0[(h * down) as usize * size.width.0 as usize + (w * across) as usize]
    }

    #[test]
    fn reveal_tracks_the_local_mask_and_inverts_rounded_corners() {
        let _guard = exclusive();
        reset();
        let frame = |x: f32, shift: f32, inverted: bool| {
            start();
            loom_reveal_begin();
            square(x, 100.);
            assert!(loom_reveal_end(20., 20., 10., inverted, 1., 0., 0., 1., x + shift, 110.));
            images().pop().unwrap().1
        };
        let normal = frame(40., 10., false);
        assert_eq!(at(&normal, 0.5, 0.5)[3], 255);
        assert_eq!(at(&normal, 0.26, 0.26)[3], 0);
        assert!(Arc::ptr_eq(&normal, &frame(80., 10., false)));
        assert_eq!(at(&frame(80., 21., false), 0.5, 0.5)[3], 0);
        let inverse = frame(40., 10., true);
        assert_eq!(at(&inverse, 0.5, 0.5)[3], 0);
        assert_eq!(at(&inverse, 0.26, 0.26)[3], 255);
        reset();
    }

    #[test]
    fn nested_reveals_clip_an_unsupported_shadow_without_replaying_it() {
        let _guard = exclusive();
        reset();
        start();
        loom_reveal_begin();
        loom_reveal_begin();
        loom_shadow(0., 0., 40., 40., 0., 0., 0., 0., 0., 0., 3., 0., true, 0x000000ff);
        assert!(loom_reveal_end(20., 20., 10., true, 1., 0., 0., 1., 10., 10.));
        assert!(loom_reveal_end(30., 40., 0., false, 1., 0., 0., 1., 0., 0.));
        STAGE.with_borrow(|s| {
            assert_eq!(s.frame.items.len(), 1);
            let Shape::Masked(shape, bands) = &s.frame.items[0].shape else { panic!() };
            assert!(matches!(**shape, Shape::Shadow(..)));
            let coverage = |x, y| bands.iter().filter(|b| b.contains(&point(px(x), px(y)))).count();
            assert_eq!(coverage(5., 5.), 1);
            assert_eq!(coverage(11., 11.), 1);
            assert_eq!(coverage(20., 19.), 0);
            assert_eq!(coverage(35., 5.), 0);
            assert!(s.layers.open.is_empty());
        });
        reset();
    }

    #[test]
    fn fallback_bands_follow_a_rotated_diamond() {
        let reveal = Reveal { size: [10., 10.], radius: 0., inverted: false, matrix: [1., 1., -1., 1., 20., 10.] };
        let bands = reveal.bands(rect(0., 0., 40., 40.));
        let inside = |x, y| bands.iter().any(|b| b.contains(&point(px(x), px(y))));
        assert!(inside(20., 12.));
        assert!(inside(12., 20.));
        assert!(!inside(12., 12.));
        assert!(!inside(28., 28.));
    }

    #[test]
    fn reveal_rotates_the_mask_and_discards_failed_captures() {
        let _guard = exclusive();
        reset();
        start();
        loom_reveal_begin();
        square(0., 0.);
        assert!(loom_reveal_end(20., 10., 0., false, 0., 1., -1., 0., 20., 10.));
        let image = images().pop().unwrap().1;
        assert_eq!(at(&image, 0.375, 0.625)[3], 255);
        assert_eq!(at(&image, 0.625, 0.375)[3], 0);
        loom_reveal_begin();
        square(40., 40.);
        assert!(!loom_reveal_end(20., 10., f32::NAN, false, 1., 0., 0., 1., 0., 0.));
        assert_eq!(count(), 1);
        reset();
    }

    #[test]
    fn a_group_becomes_one_image_that_keeps_its_color_and_fades_out() {
        let _guard = exclusive();
        reset();
        start();
        square(0., 0.);
        loom_blur_begin();
        square(100., 100.);
        square(140., 100.);
        assert!(loom_blur_end(4.));
        assert_eq!(count(), 2);
        let (bounds, image) = images().pop().unwrap();
        assert_eq!(bounds, rect(88., 88., 104., 64.));
        assert_eq!(at(&image, 0.5, 0.5), [0, 0, 255, 255]);
        assert!(at(&image, 0.01, 0.5)[3] < 6);
        let edge = at(&image, 12. / 104., 0.5)[3];
        assert!((90..=165).contains(&edge), "{edge}");
        reset();
    }

    #[test]
    fn equal_groups_share_an_image_until_a_frame_without_them() {
        let _guard = exclusive();
        reset();
        let frame = |x: f32| {
            start();
            loom_blur_begin();
            square(x, 50.);
            assert!(loom_blur_end(3.));
            images().pop().unwrap().1
        };
        let first = frame(50.);
        assert_eq!(sweep(), 0);
        assert!(Arc::ptr_eq(&first, &frame(50.)));
        assert_eq!(sweep(), 0);
        assert!(Arc::ptr_eq(&first, &frame(180.)));
        assert_eq!((sweep(), held()), (0, 1));
        start();
        assert_eq!((sweep(), held()), (1, 0));
        reset();
    }

    #[test]
    fn a_group_that_cannot_be_blurred_stays_as_it_was() {
        let _guard = exclusive();
        reset();
        start();
        loom_blur_begin();
        square(10., 10.);
        loom_shadow(10., 10., 40., 40., 0., 0., 0., 0., 0., 2., 4., 0., true, 0x000000ff);
        assert!(!loom_blur_end(4.));
        assert_eq!((count(), images().len()), (2, 0));
        loom_blur_begin();
        let supported = crate::desktop::glass::loom_glass_supported();
        crate::desktop::glass::set_window_effects(true);
        loom_blend(1, false);
        square(10., 10.);
        crate::desktop::glass::set_window_effects(supported);
        assert!(!loom_blur_end(4.));
        assert_eq!((count(), images().len()), (3, 0));
        for sigma in [0., -1., f32::NAN, f32::INFINITY] {
            loom_blur_begin();
            square(10., 10.);
            assert!(!loom_blur_end(sigma));
        }
        loom_blur_begin();
        assert!(!loom_blur_end(4.));
        assert!(!loom_blur_end(4.));
        assert_eq!((count(), held()), (7, 0));
        reset();
    }

    #[test]
    fn paths_and_clips_are_drawn_into_the_group() {
        let _guard = exclusive();
        reset();
        start();
        loom_blur_begin();
        loom_clip_push(100., 100., 40., 80.);
        loom_path_begin();
        for (i, (x, y)) in [(100., 100.), (180., 100.), (180., 180.), (100., 180.)].into_iter().enumerate() {
            if i == 0 { loom_path_move(x, y) } else { loom_path_line(x, y) }
        }
        loom_path_close();
        loom_path_fill(0x00ff00ff, false);
        loom_clip_pop();
        assert!(loom_blur_end(2.));
        let (bounds, image) = images().pop().unwrap();
        assert_eq!(bounds, rect(94., 94., 52., 92.));
        assert_eq!(at(&image, 0.5, 0.5), [0, 255, 0, 255]);
        reset();
    }

    fn band<'a>(strips: &'a [[f32; 4]], alphas: &'a [f32]) -> Bend<'a> {
        Bend {
            source: rect(0., 0., 40., 20.),
            height: 20.,
            fade: 4.,
            above: 40.,
            radii: [0.; 4],
            strips,
            alphas,
        }
    }

    #[test]
    fn an_identity_strip_keeps_the_source_row_and_width() {
        let bend = band(&[[0., 1., 20., 1.]], &[1., 0.]);
        assert!(bend.valid(2.));
        for y in [0., 0.5, 6.25, 16.] {
            assert_eq!(bend.row(y), Some([y, 1., 1.]));
        }
    }

    #[test]
    fn a_compressed_strip_interpolates_in_perspective() {
        let mut bend = band(&[[0., 1., 10., 0.5]], &[1., 0.]);
        bend.height = 10.;
        assert!(bend.valid(2.));
        let [source, scale, alpha] = bend.row(5.).unwrap();
        assert!((source - 20. / 3.).abs() < 1e-5);
        assert_eq!((scale, alpha), (0.75, 1.));
        assert_eq!(bend.row(10.), Some([20., 0.5, 0.]));
    }

    #[test]
    fn the_fade_interpolates_the_supplied_mask() {
        let bend = band(&[[0., 1., 20., 1.]], &[1., 0.75, 0.]);
        for (y, alpha) in [(12., 1.), (16., 1.), (17., 0.875), (18., 0.75), (19., 0.375), (20., 0.)] {
            assert_eq!(bend.row(y).unwrap()[2], alpha);
        }
    }

    fn reference_bend(bend: &Bend<'_>, map: &Pixmap, resolution: f32) -> Option<Arc<RenderImage>> {
        let width = map.width() as usize;
        let height = (bend.height * resolution).ceil() as usize;
        let logical_width = f32::from(bend.source.size.width);
        let output_x = width as f32 / logical_width;
        let output_y = height as f32 / bend.height;
        let center = logical_width * resolution / 2.;
        let source = map.data().as_chunks::<4>().0;
        let mut pixels = vec![0u8; width.checked_mul(height)?.checked_mul(4)?];
        let mask = if bend.radii.iter().any(|r| *r > 0.) {
            let mut path = PathBuilder::new();
            rounded(&mut path, [0., -bend.above, f32::from(bend.source.size.width), bend.height], bend.radii);
            let mut mask = Mask::new(width as u32, height as u32)?;
            mask.fill_path(&path.finish()?, FillRule::Winding, true, Transform::from_scale(output_x, output_y));
            Some(mask)
        } else {
            None
        };
        for (row, line) in pixels.chunks_exact_mut(width * 4).enumerate() {
            let y = ((row as f32 + 0.5) / output_y).min(bend.height);
            let [from, scale, alpha] = bend.row(y)?;
            let sy = (from * resolution - 0.5).clamp(0., map.height() as f32 - 1.);
            let y0 = sy as usize;
            let y1 = (y0 + 1).min(map.height() as usize - 1);
            let dy = sy - y0 as f32;
            for (column, pixel) in line.as_chunks_mut::<4>().0.iter_mut().enumerate() {
                let x = (column as f32 + 0.5 - width as f32 / 2.) / output_x;
                let sx = center + x * resolution / scale - 0.5;
                if sx <= -1. || sx >= width as f32 {
                    continue;
                }
                let x0 = sx.floor() as i32;
                let dx = sx - x0 as f32;
                let sample = |x: i32, y: usize| {
                    if (0..width as i32).contains(&x) { source[y * width + x as usize] } else { [0; 4] }
                };
                let (a, b) = (sample(x0, y0), sample(x0 + 1, y0));
                let (c, d) = (sample(x0, y1), sample(x0 + 1, y1));
                let opacity = alpha * mask.as_ref().map_or(1., |m| f32::from(m.data()[row * width + column]) / 255.);
                for channel in 0..4 {
                    let top = mix(f32::from(a[channel]), f32::from(b[channel]), dx);
                    let bottom = mix(f32::from(c[channel]), f32::from(d[channel]), dx);
                    pixel[channel] = (mix(top, bottom, dy) * opacity).round() as u8;
                }
            }
        }
        bitmap(width as u32, height as u32, pixels)
    }

    #[test]
    fn sampled_bends_match_reference_pixels() {
        let profiles: [&[[f32; 4]]; 3] = [
            &[[0., 1., 21., 1.]],
            &[[0., 1., 7., 0.87], [7., 0.87, 14., 0.65], [14., 0.65, 21., 0.3]],
            &[[0., 0.5, 10., 1.], [10., 1., 21., 1.5]],
        ];
        let fades: [&[f32]; 3] = [&[1., 0.], &[0.3, 1., 0.25], &[0., 0.]];
        let mut rng = 43u32;
        for width in [3.25f32, 40., 127.5, 640.] {
            for resolution in [0.75f32, 1., 1.25, 2.] {
                let mut map = Pixmap::new((width * resolution).ceil() as u32, (30. * resolution).ceil() as u32).unwrap();
                for pixel in map.data_mut().as_chunks_mut::<4>().0 {
                    rng = rng.wrapping_mul(1664525).wrapping_add(1013904223);
                    let [r, g, b, a] = rng.to_le_bytes();
                    *pixel = [r.min(a), g.min(a), b.min(a), a];
                }
                for strips in profiles {
                    for alphas in fades {
                        for radii in [[0.; 4], [3., 5., 8., 4.]] {
                            let bend = Bend { source: rect(0., 0., width, 30.), height: 21., fade: 6., above: 40., radii, strips, alphas };
                            assert!(bend.valid(resolution));
                            let expected = reference_bend(&bend, &map, resolution).unwrap();
                            let actual = bend.draw(&map, resolution).unwrap();
                            assert_eq!(actual.as_bytes(0).unwrap(), expected.as_bytes(0).unwrap());
                        }
                    }
                }
            }
        }
    }

    #[test]
    fn a_fractional_scale_fades_to_the_center_of_the_last_row() {
        let mut bend = band(&[[0., 1., 21., 1.]], &[1., 0.]);
        bend.source = rect(0., 0., 40., 21.);
        bend.height = 21.;
        bend.fade = 6.;
        assert!(bend.valid(1.25));
        let mut map = Pixmap::new(50, 27).unwrap();
        map.fill(tiny_skia::Color::WHITE);
        let image = bend.draw(&map, 1.25).unwrap();
        let pixels = image.as_bytes(0).unwrap().as_chunks::<4>().0;
        assert_eq!(pixels.len(), 50 * 27);
        let last = 21. / 27. / 2. / 6. * 255.;
        assert!((f32::from(pixels[26 * 50 + 25][3]) - last).abs() <= 1.);
        assert_eq!(pixels[10 * 50 + 25][3], 255);
    }

    #[test]
    fn a_bend_can_sample_below_the_window_and_falls_back_inside_it() {
        let _guard = exclusive();
        reset();
        begin(rect(0., 0., 40., 40.), 1.);
        let geometry = [0., 0., 0., 0., 0., 1., 10., 1.];
        let alphas = [1., 0.];
        let capture = |sunken: bool| {
            loom_clip_push(0., 30., 40., 10.);
            loom_bend_begin();
            loom_clip_push(0., 30., 40., 20.);
            square(0., 40.);
            if sunken {
                loom_shadow(0., 30., 40., 20., 0., 0., 0., 0., 0., 2., 4., 0., true, 0x000000ff);
            }
            loom_clip_pop();
            let result = loom_bend_end(10., 2., 30., geometry.as_slice().into(), alphas.as_slice().into());
            loom_clip_pop();
            result
        };
        assert!(capture(false));
        let (bounds, image) = images().pop().unwrap();
        assert_eq!(bounds, rect(0., 30., 40., 10.));
        assert_eq!(at(&image, 0.5, 0.2)[3], 0);
        assert_eq!(at(&image, 0.5, 0.7), [0, 0, 255, 255]);
        begin(rect(0., 0., 40., 40.), 1.);
        assert!(!capture(true));
        assert!(images().is_empty());
        STAGE.with_borrow(|s| {
            assert_eq!(s.clips, [rect(0., 0., 40., 40.)]);
            assert!(s.frame.items.is_empty());
        });
        reset();
    }

    fn painted(width: u32, height: u32, bgra: [u8; 4]) -> Arc<RenderImage> {
        let image = BgraImage::from_bgra(width, height, bgra.repeat((width * height) as usize)).unwrap();
        Arc::new(RenderImage::from_frames([ImageFrame { image, delay: Duration::ZERO }]))
    }

    fn picture(data: &Arc<RenderImage>) {
        let (bounds, image) = (rect(100., 100., 40., 40.), rect(80., 100., 80., 40.));
        super::super::image(media::Draw { bounds, image, radii: Corners::default(), data: data.clone() });
    }

    #[test]
    fn a_picture_is_cropped_blurred_and_replaced_with_its_next_frame() {
        let _guard = exclusive();
        reset();
        let sources = || STAGE.with_borrow(|s| s.layers.sources.len());
        let frame = |data: &Arc<RenderImage>| {
            start();
            loom_blur_begin();
            square(140., 100.);
            picture(data);
            assert!(loom_blur_end(2.));
            images().pop().unwrap()
        };
        let green = painted(1000, 500, [0, 128, 0, 255]);
        let (bounds, first) = frame(&green);
        assert_eq!(bounds, rect(94., 94., 92., 52.));
        assert_eq!((at(&first, 0.25, 0.5), at(&first, 0.8, 0.5)), ([0, 128, 0, 255], [0, 0, 255, 255]));
        assert_eq!((sweep(), sources()), (0, 1));
        assert!(Arc::ptr_eq(&first, &frame(&green).1));
        let half = painted(10, 5, [200, 100, 0, 128]);
        let [b, g, r, a] = at(&frame(&half).1, 0.25, 0.5);
        assert!(b.abs_diff(200) < 3 && g.abs_diff(100) < 3 && r == 0 && a.abs_diff(128) < 2, "{b} {g} {r} {a}");
        let kept = STAGE.with_borrow(|s| s.layers.held.values().map(|held| held.pictures.flat.len()).sum::<usize>());
        assert_eq!((kept, Arc::strong_count(&half) > 1), (2, true));
        assert_eq!(sweep(), 0);
        start();
        assert_eq!((sweep(), sweep(), sources(), held()), (2, 0, 0, 0));
        assert_eq!((Arc::strong_count(&green), Arc::strong_count(&half)), (1, 1));
        reset();
    }

    #[test]
    fn a_shadow_lies_under_the_shape_and_reaches_further() {
        let _guard = exclusive();
        reset();
        start();
        loom_blur_begin();
        loom_shadow(100., 100., 40., 40., 0., 0., 0., 0., 0., 10., 4., 0., false, 0x0000ffff);
        square(100., 100.);
        assert!(loom_blur_end(1.));
        let (bounds, image) = images().pop().unwrap();
        assert_eq!(bounds, rect(85., 95., 70., 70.));
        assert_eq!(at(&image, 0.5, 0.4), [0, 0, 255, 255]);
        let [b, _, r, a] = at(&image, 0.5, 48. / 70.);
        assert!(b > 150 && r < 10 && a > 150, "{b} {r} {a}");
        reset();
    }

    #[test]
    fn a_large_blur_is_drawn_small() {
        let _guard = exclusive();
        reset();
        start();
        loom_blur_begin();
        loom_quad(0., 0., 400., 400., 0., 0., 0., 0., 0x3390ecff, 0., 0);
        assert!(loom_blur_end(40.));
        let size = images().pop().unwrap().1.size(0);
        assert!(size.width.0 <= 70 && size.height.0 <= 70, "{size:?}");
        reset();
    }

    #[test]
    fn a_turned_picture_keeps_its_pixels_and_moves_its_corners() {
        let _guard = exclusive();
        reset();
        let green = painted(10, 5, [0, 128, 0, 255]);
        let frame = |x: f32| {
            start();
            loom_clip_push(0., 0., 300., 300.);
            assert!(loom_turn_begin());
            picture(&green);
            assert!(quarter(x, 0.));
            loom_clip_pop();
            STAGE.with_borrow(|s| assert_eq!((s.clips.len(), s.frame.items[0].clip), (1, rect(0., 0., 300., 300.))));
            turned().pop().unwrap()
        };
        let first = frame(300.);
        assert_eq!((first.picture.texture.size, first.bounds()), ([42, 42], rect(159., 99., 42., 42.)));
        assert_eq!((texel(&first, 0, 20), texel(&first, 1, 1), texel(&first, 40, 40)), ([0; 4], [0, 128, 0, 255], [0, 128, 0, 255]));
        sweep();
        assert!(Rc::ptr_eq(&first.picture, &frame(280.).picture));
        sweep();
        start();
        sweep();
        STAGE.with_borrow(|s| assert!(s.layers.turned.is_empty() && s.layers.sources.is_empty()));
        reset();
    }

    #[test]
    fn plain_shapes_stay_exact_and_what_cannot_be_turned_is_taken_back() {
        let _guard = exclusive();
        reset();
        start();
        square(0., 0.);
        assert!(loom_turn_begin());
        square(100., 100.);
        assert!(!quarter(300., 0.));
        assert!(loom_turn_begin());
        picture(&painted(4, 4, [9; 4]));
        loom_shadow(10., 10., 40., 40., 0., 0., 0., 0., 0., 2., 4., 0., true, 0x000000ff);
        assert!(!quarter(300., 0.));
        assert!(loom_turn_begin());
        picture(&painted(4, 4, [9; 4]));
        assert!(!loom_turn_end(f32::NAN, 0., 0., 1., 0., 0., 1.));
        assert!(!quarter(0., 0.));
        assert_eq!((count(), STAGE.with_borrow(|s| s.clips.len())), (1, 1));
        assert!(loom_turn_begin());
        assert!(quarter(0., 0.));
        assert!(loom_turn_begin());
        loom_clip_push(100., 100., 20., 20.);
        square(100., 100.);
        loom_clip_pop();
        assert!(quarter(300., 0.));
        assert_eq!(turned().pop().unwrap().picture.texture.size, [22, 22]);
        reset();
    }

    #[test]
    fn only_the_seen_part_of_a_tall_view_is_drawn() {
        let _guard = exclusive();
        reset();
        let tall = |x: f32| {
            start();
            assert!(loom_turn_begin());
            loom_quad(0., -9000., 100., 18000., 0., 0., 0., 0., 0xff0000ff, 0., 0);
            picture(&painted(4, 4, [9; 4]));
            loom_turn_end(-1., 0., 0., 1., x, 0., 1.)
        };
        assert!(tall(200.));
        assert_eq!(turned().pop().unwrap().picture.texture.size, [142, 402]);
        assert!(!tall(-900.));
        reset();
    }

    #[test]
    fn a_large_picture_is_turned_in_detail_and_turns_nest() {
        let _guard = exclusive();
        reset();
        begin(rect(0., 0., 2000., 2000.), 1.);
        let fine = painted(1600, 1000, [0, 0, 200, 255]);
        assert!(loom_turn_begin());
        super::super::image(media::Draw::whole(rect(0., 0., 1600., 1000.), Arc::clone(&fine)));
        assert!(quarter(1200., 0.));
        assert_eq!(STAGE.with_borrow(|s| s.layers.sources.values().map(|source| source.map.width()).collect::<Vec<_>>()), [1600]);
        begin(rect(0., 0., 400., 400.), 1.);
        assert!(loom_turn_begin());
        assert!(loom_turn_begin());
        square(0., 0.);
        picture(&fine);
        assert!(quarter(200., 0.));
        assert!(loom_turn_end(-1., 0., 0., 1., 200., 0., 1.));
        let outer = turned().pop().unwrap();
        assert_eq!(turned().len(), 1);
        let [left, top] = [outer.place.tx, outer.place.ty];
        let pixel = |x: f32, y: f32| texel(&outer, (left - x) as u32, (y - top) as u32);
        assert_eq!((pixel(20., 20.), pixel(120., 120.), pixel(60., 60.)), ([255, 0, 0, 255], [200, 0, 0, 255], [0; 4]));
        reset();
    }

    fn block(x: f32, y: f32, w: f32, h: f32) {
        loom_path_begin();
        loom_path_move(x, y);
        for (x, y) in [(x + w, y), (x + w, y + h), (x, y + h)] {
            loom_path_line(x, y);
        }
        loom_path_close();
        loom_path_fill(0x00ff00ff, false);
    }

    #[test]
    fn a_shadow_takes_the_shape_of_the_content_and_moves_without_a_new_blur() {
        let _guard = exclusive();
        reset();
        let frame = |x: f32| {
            start();
            loom_clip_push(0., 0., 300., 300.);
            loom_shade_begin();
            block(x, 100., 20., 60.);
            block(x + 60., 100., 20., 60.);
            loom_clip_push(x, 100., 80., 10.);
            square(x, 100.);
            loom_clip_pop();
            assert!(loom_shade_end(0., 5., 2., 0x0000ff80));
            loom_clip_pop();
            assert_eq!(count(), 4);
            STAGE.with_borrow(|s| {
                assert!(matches!(s.frame.items[0].shape, Shape::Image(_)) && s.layers.drawn.is_empty() && s.clips.len() == 1);
                assert_eq!([1, 3].map(|i| s.frame.items[i].clip), [rect(0., 0., 300., 300.), rect(x, 100., 80., 10.)]);
            });
            sweep();
            images().pop().unwrap()
        };
        let (bounds, image) = frame(100.);
        assert_eq!(bounds, rect(93., 98., 94., 74.));
        let [b, g, r, a] = at(&image, 17. / 94., 0.7);
        assert!(b > 250 && g == 0 && r == 0 && a.abs_diff(128) < 3, "{b} {g} {r} {a}");
        assert_eq!(at(&image, 0.5, 0.7), [0; 4]);
        let (moved, same) = frame(140.);
        assert_eq!(moved, rect(133., 98., 94., 74.));
        assert!(Arc::ptr_eq(&image, &same));
        reset();
    }

    #[test]
    fn content_without_a_shadow_stays_and_a_captured_path_keeps_its_steps() {
        let _guard = exclusive();
        reset();
        start();
        assert!(!loom_shade_end(0., 0., 2., 0xff));
        loom_shade_begin();
        assert!(!loom_shade_end(0., 0., 2., 0xff));
        loom_shade_begin();
        square(10., 10.);
        assert!(!loom_shade_end(f32::NAN, 0., 2., 0xff));
        assert_eq!((count(), images().len()), (1, 0));
        loom_blur_begin();
        loom_shade_begin();
        block(100., 100., 40., 40.);
        assert!(loom_shade_end(60., 0., 0., 0x0000ffff));
        assert!(loom_blur_end(1.));
        let (bounds, image) = images().pop().unwrap();
        assert_eq!(count(), 2);
        let pixel = |x: f32, y: f32| at(&image, (x - f32::from(bounds.origin.x)) / f32::from(bounds.size.width), (y - f32::from(bounds.origin.y)) / f32::from(bounds.size.height));
        assert_eq!((pixel(120., 120.), pixel(180., 120.), pixel(150., 120.)), ([0, 255, 0, 255], [255, 0, 0, 255], [0; 4]));
        reset();
    }

    #[test]
    fn layers_inside_a_captured_view_are_drawn_like_on_the_screen() {
        let _guard = exclusive();
        reset();
        start();
        assert!(loom_turn_begin());
        loom_quad(100., 100., 40., 40., 0., 0., 0., 0., 0xffffffff, 0., 0);
        assert!(loom_fade_begin());
        square(100., 100.);
        loom_quad(110., 110., 20., 20., 0., 0., 0., 0., 0x0000ffff, 0., 0);
        assert!(loom_fade_end(0.5));
        loom_round_begin();
        block(150., 100., 40., 40.);
        loom_round_end(150., 100., 40., 40., 20., 0., 0., 0., false);
        assert!(loom_turn_end(-1., 0., 0., 1., 300., 0., 0.5));
        let turned = turned().pop().unwrap();
        let [w, _] = turned.picture.texture.size;
        let pixel = |x: u32, y: u32| texel(&turned, x + w - 192, y - 98);
        assert_eq!([pixel(105, 105), pixel(120, 120)], [[255, 128, 128, 255], [128, 128, 255, 255]]);
        assert_eq!([pixel(151, 101), pixel(170, 120), pixel(188, 101)], [[0; 4], [0, 255, 0, 255], [0, 255, 0, 255]]);
        assert_eq!(turned.opacity, 0.5);
        reset();
    }

    fn effect(kind: u32, time: f32, view: [f32; 4], given: &[[f32; 4]]) -> bool {
        let [x, y, w, h] = view;
        for v in given {
            shader::loom_shader_argument(v[0], v[1], v[2], v[3]);
        }
        loom_effect_end(kind, time, x, y, w, h, w, h, [].as_slice().into(), 0)
    }

    #[test]
    fn an_effect_replaces_the_content_of_its_view() {
        let _guard = exclusive();
        reset();
        start();
        square(0., 0.);
        loom_effect_begin(100., 100., 40., 40., 0.);
        square(80., 100.);
        square(120., 100.);
        assert!(effect(1, 0., [100., 100., 40., 40.], &[[0., 0., 1., 1.]]));
        assert_eq!(count(), 2);
        let (bounds, image) = images().pop().unwrap();
        assert_eq!(bounds, rect(100., 100., 40., 40.));
        assert_eq!((at(&image, 0.2, 0.5), at(&image, 0.9, 0.9)), ([255, 0, 0, 255], [255, 0, 0, 255]));
        STAGE.with_borrow(|s| assert_eq!(s.clips.len(), 1));
        reset();
    }

    #[test]
    fn an_effect_draws_only_what_its_clip_shows() {
        let _guard = exclusive();
        reset();
        start();
        loom_clip_push(110., 0., 10., 400.);
        loom_effect_begin(100., 100., 40., 40., 4.);
        square(100., 100.);
        assert!(effect(0, 0., [100., 100., 40., 40.], &[[1., 0., 0., 0.]]));
        loom_clip_pop();
        assert_eq!(images()[0].0, rect(106., 100., 18., 40.));
        STAGE.with_borrow(|s| assert_eq!(s.frame.items[0].clip, rect(110., 0., 10., 400.)));
        reset();
    }

    #[test]
    fn a_moving_effect_draws_its_content_once() {
        let _guard = exclusive();
        reset();
        let frame = |time: f32| {
            start();
            loom_effect_begin(100., 100., 40., 40., 4.);
            square(100., 100.);
            assert!(effect(4, time, [100., 100., 40., 40.], &[]));
            let known = STAGE.with_borrow(|s| s.layers.canvases.values().map(|canvas| canvas.map.data().as_ptr()).collect::<Vec<_>>());
            (known, images().pop().unwrap().1)
        };
        let (first, still) = frame(0.1);
        assert_eq!(first.len(), 1);
        sweep();
        let (second, moved) = frame(0.2);
        assert_eq!(first, second);
        assert!(!Arc::ptr_eq(&still, &moved));
        sweep();
        assert!(Arc::ptr_eq(&moved, &frame(0.2).1));
        sweep();
        start();
        sweep();
        assert_eq!((held(), STAGE.with_borrow(|s| s.layers.canvases.len())), (0, 0));
        reset();
    }

    #[test]
    fn a_content_shadow_takes_the_shape_of_the_effect() {
        let _guard = exclusive();
        reset();
        let wave = [[4., 0., 0., 0.], [1e6, 0., 0., 0.], [1., 0., 0., 0.]];
        let frame = |time: f32| {
            start();
            loom_clip_push(0., 0., 300., 300.);
            loom_shade_begin();
            loom_effect_begin(100., 100., 40., 40., 4.);
            square(100., 100.);
            assert!(effect(4, time, [100., 100., 40., 40.], &wave));
            assert!(loom_shade_end(60., 0., 0., 0x0000ffff));
            loom_clip_pop();
            sweep();
            STAGE.with_borrow(|s| assert!(s.frame.items.iter().all(|item| item.clip == rect(0., 0., 300., 300.)) && s.layers.open.is_empty()));
            let [(place, shadow), (view, shown)] = images().try_into().unwrap();
            assert_eq!(view, rect(100., 100., 40., 40.));
            let down = |y: f32| at(&shadow, (180. - f32::from(place.origin.x)) / f32::from(place.size.width), (y - f32::from(place.origin.y)) / f32::from(place.size.height));
            ([down(120.), down(138.)], [at(&shown, 0.5, 0.5), at(&shown, 0.5, 0.95)], shadow)
        };
        let (cast, shown, still) = frame(0.);
        assert_eq!((cast, shown), ([[255, 0, 0, 255]; 2], [[0, 0, 255, 255]; 2]));
        assert!(Arc::ptr_eq(&still, &frame(0.).2));
        let (cast, shown, _) = frame(std::f32::consts::FRAC_PI_2);
        assert_eq!((cast, shown), ([[255, 0, 0, 255], [0; 4]], [[0, 0, 255, 255], [0; 4]]));
        assert_eq!(held(), 2);
        reset();
    }

    #[test]
    fn content_that_cannot_be_captured_stays_as_it_was() {
        let _guard = exclusive();
        reset();
        start();
        loom_clip_push(0., 0., 120., 120.);
        loom_effect_begin(100., 100., 40., 40., 30.);
        loom_blend(1, false);
        square(100., 100.);
        assert!(!effect(1, 0., [100., 100., 40., 40.], &[]));
        STAGE.with_borrow(|s| assert_eq!(s.frame.items[0].clip, rect(100., 100., 20., 20.)));
        assert!(!effect(1, 0., [100., 100., 40., 40.], &[]));
        loom_blend(0, false);
        loom_effect_begin(100., 100., 40., 40., 0.);
        square(100., 100.);
        assert!(!effect(11, 0., [100., 100., 40., 40.], &[]));
        loom_effect_begin(300., 300., 40., 40., 0.);
        square(300., 300.);
        assert!(!effect(1, 0., [300., 300., 40., 40.], &[]));
        assert_eq!((count(), images().len(), held()), (2, 0, 0));
        STAGE.with_borrow(|s| assert_eq!(s.clips.len(), 2));
        reset();
    }

    #[test]
    fn a_picture_keeps_its_detail_under_an_effect() {
        let _guard = exclusive();
        reset();
        let stripes: Vec<u8> = (0..1024 * 1024).flat_map(|i| if i % 1024 % 2 == 0 { [0, 0, 255, 255] } else { [255, 0, 0, 255] }).collect();
        let image = BgraImage::from_premultiplied_bgra(1024, 1024, stripes).unwrap();
        let data = Arc::new(RenderImage::from_frames([ImageFrame { image, delay: Duration::ZERO }]));
        begin(rect(0., 0., 512., 512.), 2.);
        loom_effect_begin(0., 0., 512., 512., 0.);
        let whole = rect(0., 0., 512., 512.);
        super::super::image(media::Draw { bounds: whole, image: whole, radii: Corners::default(), data });
        assert!(effect(1, 0., [0., 0., 512., 512.], &[[0., 0., 0., 1.], [0.0001, 0., 0., 0.]]));
        let shown = images().pop().unwrap().1;
        assert_eq!(shown.size(0).width.0, 1024);
        assert_ne!(at(&shown, 0.25, 0.5), at(&shown, 0.251, 0.5));
        reset();
    }

    #[test]
    fn a_view_whose_first_part_is_a_layer_is_blurred_where_it_stands() {
        let _guard = exclusive();
        reset();
        let supported = loom_glass_supported();
        crate::desktop::glass::set_window_effects(true);
        let blurred = |faded: bool| {
            start();
            loom_blur_begin();
            assert!(!faded || loom_fade_begin());
            square(300., 300.);
            loom_quad(310., 310., 20., 20., 0., 0., 0., 0., 0x0000ffff, 0., 0);
            assert!(!faded || loom_fade_end(0.5));
            assert!(loom_blur_end(2.));
            images().pop().unwrap()
        };
        let ((plain, sharp), (place, image)) = (blurred(false), blurred(true));
        assert_eq!((place, image.size(0)), (plain, sharp.size(0)));
        assert!((127..=129).contains(&at(&image, 0.5, 0.5)[3]));
        crate::desktop::glass::set_window_effects(supported);
        reset();
    }
}
