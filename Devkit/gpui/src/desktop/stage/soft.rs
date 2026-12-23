use super::{Fill, PathStyleKey, Shape, Step, Stop, corners, loom_glass_supported, media, rect, stage};
use crate::desktop::{
    blur::{self, blur},
    text::{self, Mark},
    blend::{Blend, Pattern as Mixed},
    turn::{MAX_CLIPS, Turned},
};
use gpui::{BgraImage, Bounds, Corners, EffectContents, EffectFormat, EffectImage, EffectTexture, Hsla, ImageFrame, Pixels, RenderGlyphParams, RenderImage, Rgba, SUBPIXEL_VARIANTS_X, point, px, rgba};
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
const MAX_PARTS: usize = 4096;
const MAX_TURNED_SIDE: f32 = 4096.;
const MAX_TURNED_AREA: f32 = 8_388_608.;
const MAX_COMPARED: usize = 32;
const BOUNDLESS: f32 = 65_536.;
const MIN_SIGMA: f32 = 0.25;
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

pub(super) type Round = (Bounds<Pixels>, [f32; 4]);

struct Capture {
    start: usize,
    outer: Option<(Vec<Bounds<Pixels>>, Vec<Round>)>,
    mask: Option<usize>,
}

struct Source {
    image: Arc<RenderImage>,
    map: Pixmap,
    used: bool,
}

#[derive(Default)]
struct Sources {
    pictures: HashMap<(usize, u32), Source>,
    shadows: HashMap<[u32; 8], (Pixmap, bool)>,
}

#[derive(Default)]
pub(super) struct Layers {
    open: Vec<Capture>,
    drawn: Vec<Drawn>,
    held: HashMap<Vec<u32>, Held<Arc<RenderImage>>>,
    turned: HashMap<Vec<u32>, Held<Rc<EffectImage>>>,
    sources: Sources,
    clips: Vec<Round>,
}

impl Layers {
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
        self.sources.pictures.retain(|_, source| std::mem::take(&mut source.used));
        self.sources.shadows.retain(|_, (_, used)| std::mem::take(used));
    }
}

fn channels(color: Hsla) -> [f32; 4] {
    let color = Rgba::from(color);
    [color.r, color.g, color.b, color.a].map(|v| v.clamp(0., 1.))
}

fn skia(color: Hsla) -> Color {
    let [r, g, b, a] = channels(color);
    Color::from_rgba(r, g, b, a).unwrap_or(Color::TRANSPARENT)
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

impl Part {
    fn area(&self) -> Bounds<Pixels> {
        match self {
            Part::Quad(bounds, ..) | Part::Path(_, bounds, _) => *bounds,
            Part::Glyph { origin: [x, y], params, .. } => {
                let side = f32::from(params.font_size);
                rect(*x, y - side, side, 1.3 * side)
            }
            Part::Shadow(shape, _, sigma, _) => shape.dilate(px(blur::REACH * sigma)),
            Part::Picture(bounds, image, ..) => bounds.intersect(image),
            Part::Turned(turned) => turned.bounds(),
        }
    }

    fn is_bordered(&self) -> bool {
        matches!(self, Part::Quad(_, _, ink, border, color) if *border > 0. && color.a > 0. && !matches!(ink, Ink::Solid(ink) if ink.a == 0.))
    }
}

struct Group {
    parts: Vec<(Bounds<Pixels>, Part)>,
    bounds: Bounds<Pixels>,
    overlaps: bool,
    mask: Option<Box<Group>>,
}

fn edge(v: f32, resolution: f32) -> f32 {
    super::snapped(px(v), resolution) / resolution
}

fn on_pixels(bounds: &Bounds<Pixels>, resolution: f32) -> Bounds<Pixels> {
    let [l, t, r, b] = edges(&super::keep_thin(*bounds, resolution)).map(|v| edge(v, resolution));
    rect(l, t, r - l, b - t)
}

fn grid(v: f32) -> u32 {
    (v * GRID).round() as i32 as u32
}

impl Group {
    fn gather(items: &[super::Item], start: usize, stops: &[Stop], drawn: &[Drawn]) -> Option<Self> {
        let mut group = Self { parts: Vec::new(), bounds: Bounds::default(), overlaps: false, mask: None };
        let mut areas: Vec<Bounds<Pixels>> = Vec::new();
        for (index, item) in items.iter().enumerate() {
            let first = group.parts.len();
            match &item.shape {
                Shape::Quad(bounds, radii, fill, border, color) => {
                    let part = Part::Quad(*bounds, *radii, Ink::new(*fill, stops), f32::from(border.top), *color);
                    group.add(item.clip, *bounds, part);
                }
                Shape::Path(outline, fill) => {
                    let index = drawn.iter().position(|d| d.item == start + index)?;
                    group.add(item.clip, outline.area, Part::Path(index, outline.bounds, Ink::new(*fill, stops)));
                }
                Shape::Text(id, line, x, baseline, scale, opacity, ink) => {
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
                Shape::Shadow(..) | Shape::Glass(_) | Shape::Blend(..) | Shape::Pattern(_) | Shape::Backdrop(_) => return None,
            }
            if group.parts.len() > MAX_PARTS {
                return None;
            }
            if !group.overlaps
                && let Some(area) = group.parts[first..].iter().map(|(clip, part)| part.area().intersect(clip)).reduce(|a, b| a.union(&b))
            {
                group.overlaps = areas.len() > MAX_COMPARED || areas.iter().any(|other| other.intersects(&area)) || group.parts[first..].iter().any(|(_, part)| part.is_bordered());
                areas.push(area);
            }
        }
        Some(group)
    }

    fn add(&mut self, clip: Bounds<Pixels>, bounds: Bounds<Pixels>, part: Part) {
        let seen = bounds.intersect(&clip);
        if seen.is_empty() {
            return;
        }
        self.bounds = if self.parts.is_empty() { seen } else { self.bounds.union(&seen) };
        self.parts.push((clip, part));
    }

    fn pictures(&self) -> Pictures {
        let mut pictures = self.mask.as_ref().map_or_else(Pictures::default, |mask| mask.pictures());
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
                    let (bounds, border) = if detailed && *border > 0. {
                        (&on_pixels(bounds, resolution), &(((border * resolution - 0.5).ceil().max(1.)) / resolution))
                    } else if detailed {
                        (&on_pixels(bounds, resolution), border)
                    } else {
                        (bounds, border)
                    };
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
                    let mut path = PathBuilder::new();
                    for step in &drawn.steps {
                        match *step {
                            Step::Move(x, y) => path.move_to(x, y),
                            Step::Line(x, y) => path.line_to(x, y),
                            Step::Cubic([ax, ay, bx, by, x, y]) => path.cubic_to(ax, ay, bx, by, x, y),
                            Step::Close => path.close(),
                        }
                    }
                    let (Some(path), Some(paint)) = (path.finish(), ink.paint(bounds)) else { continue };
                    match drawn.style {
                        PathStyleKey::Fill(even_odd) => {
                            map.fill_path(&path, &paint, if even_odd { FillRule::EvenOdd } else { FillRule::Winding }, view, mask);
                        }
                        PathStyleKey::Stroke { width, cap, join } => {
                            let dash = if drawn.dash.len() % 2 == 0 { drawn.dash.clone() } else { drawn.dash.repeat(2) };
                            let stroke = Stroke {
                                width: f32::from_bits(width),
                                miter_limit: super::MITER_LIMIT,
                                line_cap: [LineCap::Butt, LineCap::Round, LineCap::Square][cap.min(2) as usize],
                                line_join: [LineJoin::Miter, LineJoin::Round, LineJoin::Bevel][join.min(2) as usize],
                                dash: StrokeDash::new(dash, 0.),
                            };
                            map.stroke_path(&path, &paint, &stroke, view, mask);
                        }
                    }
                }
                Part::Shadow(bounds, radii, sigma, color) => {
                    let area = edges(bounds);
                    let Some((soft, place)) = shadow(&mut sources.shadows, area, sides(radii), *sigma, resolution) else {
                        let mut path = PathBuilder::new();
                        rounded(&mut path, area, sides(radii));
                        if let (Some(path), Some(paint)) = (path.finish(), Ink::Solid(*color).paint(bounds)) {
                            map.fill_path(&path, &paint, FillRule::Winding, view, mask);
                        }
                        continue;
                    };
                    let place = [place[0] - left, place[1] - top, place[2] - left, place[3] - top].map(|v| v * resolution);
                    spread(&mut map, soft, place, channels(*color), mask);
                }
                Part::Picture(bounds, image, radii, data) => {
                    let [bounds, image] = if detailed { [bounds, image].map(|b| on_pixels(b, resolution)) } else { [*bounds, *image] };
                    let side = f32::from(image.size.width.max(image.size.height)) * resolution;
                    let most = if detailed { (side as u32).clamp(blur::SOURCE_SIDE, MAX_TURNED_SIDE as u32).next_power_of_two() } else { blur::SOURCE_SIDE };
                    let source = source(sources, data, most)?;
                    let area = edges(&bounds.intersect(&image));
                    stamp(&mut map, source, edges(&image), area, sides(radii), view, mask);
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
                    let steps = if detailed { SUBPIXEL_VARIANTS_X } else { 1 };
                    let across = (super::snapped(px((origin[0] - left) * resolution), f32::from(steps))) as i32;
                    let subpixel_variant = point(across.rem_euclid(i32::from(steps)) as u8, 0);
                    let params = RenderGlyphParams { scale_factor: resolution, subpixel_variant, ..params.clone() };
                    let (bounds, coverage) = text::system()?.glyph_coverage(&params, *color).ok()?;
                    let x = across.div_euclid(i32::from(steps)) + bounds.origin.x.0;
                    let y = super::snapped(px(origin[1] - top), resolution) as i32 + bounds.origin.y.0;
                    cover(&mut map, [x, y], bounds.size.width.0, &coverage, channels(*color), mask);
                }
            }
        }
        Some(map)
    }
}

fn source<'a>(sources: &'a mut Sources, data: &Arc<RenderImage>, most: u32) -> Option<&'a Pixmap> {
    let key = (Arc::as_ptr(data) as usize, most);
    let sources = &mut sources.pictures;
    if !sources.contains_key(&key) {
        let size = data.size(0);
        let size = (u32::try_from(size.width.0).ok()?, u32::try_from(size.height.0).ok()?);
        let (width, height, mut small) = blur::reduce_to(most, data.as_bytes(0)?.as_chunks::<4>().0, size, false);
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

fn shadow(shadows: &mut HashMap<[u32; 8], (Pixmap, bool)>, [l, t, r, b]: [f32; 4], radii: [f32; 4], sigma: f32, resolution: f32) -> Option<(&Pixmap, [f32; 4])> {
    let size = [r - l, b - t];
    let shape = blur::Shape::new(size, [0., 0., size[0], size[1]], sigma)?;
    let resolution = resolution.min(CELLS_PER_SIGMA / sigma).min(MAX_SIDE / size[0].max(size[1]));
    let [tl, tr, br, bl] = radii.map(f32::to_bits);
    let key = [grid(size[0]), grid(size[1]), sigma.to_bits(), resolution.to_bits(), tl, tr, br, bl];
    if !shadows.contains_key(&key) {
        let mut map = Pixmap::new((size[0] * resolution).ceil().max(1.) as u32, (size[1] * resolution).ceil().max(1.) as u32)?;
        let mut path = PathBuilder::new();
        rounded(&mut path, [0., 0., size[0], size[1]], radii);
        let paint = Paint { shader: Shader::SolidColor(Color::BLACK), anti_alias: true, ..Paint::default() };
        let view = Transform::from_scale(map.width() as f32 / size[0], map.height() as f32 / size[1]);
        map.fill_path(&path.finish()?, &paint, FillRule::Winding, view, None);
        let soft = blur(map.data().as_chunks::<4>().0, (map.width(), map.height()), true, shape)?;
        shadows.insert(key, (Pixmap::from_vec(soft.pixels, IntSize::from_wh(soft.width, soft.height)?)?, true));
    }
    let (soft, used) = shadows.get_mut(&key)?;
    *used = true;
    let reach = blur::REACH * sigma;
    Some((soft, [l - reach, t - reach, r + reach, b + reach]))
}

fn share(value: u8, part: u8) -> u8 {
    ((u32::from(value) * u32::from(part) + 127) / 255) as u8
}

fn spread(map: &mut Pixmap, soft: &Pixmap, [l, t, r, b]: [f32; 4], [red, green, blue, opacity]: [f32; 4], mask: Option<&Mask>) {
    let (width, height) = (map.width() as usize, map.height() as usize);
    let (columns, rows) = (soft.width() as usize, soft.height() as usize);
    let within = |low: f32, high: f32, side: usize| (low.round().max(0.) as usize).min(side)..(high.round().max(0.) as usize).min(side);
    let near = |at: usize, low: f32, high: f32, count: usize| {
        let v = ((at as f32 + 0.5 - low) / (high - low) * count as f32 - 0.5).clamp(0., count as f32 - 1.);
        (v as usize, (v as usize + 1).min(count - 1), v.fract())
    };
    let across: Vec<_> = within(l, r, width).map(|x| near(x, l, r, columns)).collect();
    let start = within(l, r, width).start;
    let source = soft.data().as_chunks::<4>().0;
    let pixels = map.data_mut().as_chunks_mut::<4>().0;
    let mut line = vec![0.; columns];
    let mut last = vec![-1.; columns];
    let mut alphas = vec![0; across.len()];
    let inks: Vec<[u8; 4]> = (0..=255).map(|alpha| [red, green, blue, 1.].map(|v| (v * alpha as f32).round() as u8)).collect();
    for y in within(t, b, height) {
        let (above, below, down) = near(y, t, b, rows);
        for (x, alpha) in line.iter_mut().enumerate() {
            *alpha = mix(f32::from(source[above * columns + x][3]), f32::from(source[below * columns + x][3]), down) * opacity;
        }
        let row = y * width + start;
        if mask.is_some() || line != last {
            for (alpha, (a, b, t)) in alphas.iter_mut().zip(&across) {
                *alpha = (mix(line[*a], line[*b], *t) + 0.5) as u8;
            }
            last.copy_from_slice(&line);
        }
        if let Some(mask) = mask {
            for (alpha, part) in alphas.iter_mut().zip(&mask.data()[row..]) {
                *alpha = share(*alpha, *part);
            }
        }
        for (under, alpha) in pixels[row..].iter_mut().zip(&alphas) {
            let over = inks[usize::from(*alpha)];
            *under = if *under == [0; 4] { over } else { [0, 1, 2, 3].map(|i| over[i] + share(under[i], 255 - over[3])) };
        }
    }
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
                *under = (over * 255. + f32::from(*under) * (1. - alpha)).round() as u8;
            }
        }
    }
}

fn bitmap(width: u32, height: u32, mut pixels: Vec<u8>) -> Option<Arc<RenderImage>> {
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
}

enum Effect<'a> {
    Blur(f32),
    Bend(Bend<'a>),
}

fn begin_layer(bend: bool) {
    stage(|s| {
        let outer = bend.then(|| (std::mem::take(&mut s.clips), std::mem::take(&mut s.rounds)));
        s.layers.open.push(Capture { start: s.frame.items.len(), outer, mask: None });
    });
}

fn paint_layer(s: &mut super::Stage, start: usize, effect: Effect<'_>) -> bool {
    if start >= s.frame.items.len() {
        return false;
    }
    let Some(mut group) = Group::gather(&s.frame.items[start..], start, &s.frame.stops, &s.layers.drawn) else { return false };
    if group.parts.is_empty() {
        return false;
    }
    let size = [group.bounds.size.width, group.bounds.size.height].map(f32::from);
    let (resolution, sigma, place) = match &effect {
        Effect::Blur(sigma) => {
            let sigma = *sigma;
            if blur::Shape::new(size, [0., 0., size[0], size[1]], sigma).is_none() {
                return false;
            }
            let resolution = (CELLS_PER_SIGMA / sigma).min(s.scale.max(1.)).min(MAX_SIDE / size[0].max(size[1]));
            (resolution, sigma, group.bounds.dilate(px(blur::REACH * sigma)))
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
    };
    let mut key = group.key(resolution, sigma, &s.layers.drawn);
    if let Effect::Bend(bend) = &effect {
        bend.sign(&mut key);
    }
    let data = match s.layers.held.get_mut(&key) {
        Some(held) => {
            held.painted = true;
            held.image.clone()
        }
        None => {
            let Some(map) = group.draw(resolution, &s.layers.drawn, &mut s.layers.sources, false) else { return false };
            let image = match &effect {
                Effect::Blur(sigma) => soften(&map, size, *sigma),
                Effect::Bend(bend) => bend.draw(&map, resolution),
            };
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

pub(super) fn round(x: f32, y: f32, w: f32, h: f32, [a, b, c, d]: [f32; 4]) -> Round {
    (rect(x, y, w, h), sides(&corners(a, b, c, d)))
}

fn cuts((clip, [tl, tr, br, bl]): &Round, area: &Bounds<Pixels>) -> bool {
    let [l, t, r, b] = edges(clip);
    [(l, t, *tl), (r - tr, t, *tr), (r - br, b - br, *br), (l, b - bl, *bl)].into_iter().any(|(x, y, side)| side > 0. && rect(x, y, side, side).intersects(area))
}

pub(super) fn cut(s: &mut super::Stage, style: Option<PathStyleKey>) {
    if s.rounds.is_empty() || !loom_glass_supported() {
        return;
    }
    let start = s.frame.items.len() - 1;
    let item = &s.frame.items[start];
    let area = match &item.shape {
        Shape::Path(outline, _) => outline.area,
        Shape::Text(id, line, x, baseline, scale, ..) => {
            let Some(area) = text::block(*id).and_then(|block| block.area(*line as usize, *x, *baseline, *scale)) else { return };
            area
        }
        Shape::Shadow(bounds, _, shadow) => (*bounds + shadow.offset).dilate(shadow.spread_radius + shadow.blur_radius * blur::REACH),
        Shape::Image(draw) => draw.bounds.intersect(&draw.image),
        _ => return,
    };
    let area = area.intersect(&item.clip);
    let clips: Vec<Round> = s.rounds.iter().filter(|round| cuts(round, &area)).copied().collect();
    if clips.is_empty() || clips.len() > MAX_CLIPS {
        return;
    }
    if s.layers.open.is_empty()
        && let Some(style) = style
    {
        s.layers.drawn.push(Drawn { item: start, style, steps: s.steps.clone(), dash: s.dash.iter().map(|d| f32::from(*d)).collect() });
    }
    let clip = std::mem::replace(&mut s.frame.items[start].clip, boundless());
    let group = Group::gather(&s.frame.items[start..], start, &s.frame.stops, &s.layers.drawn);
    s.frame.items[start].clip = clip;
    if group.is_some_and(|group| picture(s, start, group, Transform::identity(), clips, 1.)) || s.layers.open.is_empty() {
        s.layers.drawn.retain(|drawn| drawn.item < start);
    }
}

fn gather_masked(s: &super::Stage, start: usize, mask: Option<usize>) -> Option<Group> {
    let gather = |from: usize, to: usize| Group::gather(&s.frame.items[from..to], from, &s.frame.stops, &s.layers.drawn);
    let end = s.frame.items.len();
    let mut group = gather(start, mask.unwrap_or(end))?;
    if let Some(mask) = mask {
        group.mask = Some(Box::new(gather(mask, end)?));
    }
    Some(group)
}

fn turn_layer(s: &mut super::Stage, start: usize, mask: Option<usize>, t: Transform, clips: Vec<Round>, opacity: f32) -> bool {
    let Some(group) = gather_masked(s, start, mask) else { return false };
    let turns = !t.is_identity() && !group.is_plain(&s.conics);
    let fades = opacity < 1. && group.overlaps;
    let is_cut = t.is_identity() && clips.iter().any(|round| cuts(round, &group.bounds));
    (turns || fades || is_cut || mask.is_some()) && picture(s, start, group, t, clips, opacity)
}

fn picture(s: &mut super::Stage, start: usize, mut group: Group, t: Transform, clips: Vec<Round>, opacity: f32) -> bool {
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
    let mut key = group.key(scale, 0., &s.layers.drawn);
    if let Some(mask) = &mut group.mask {
        mask.bounds = group.bounds;
        key.push(9);
        key.extend(mask.key(scale, 0., &s.layers.drawn));
    }
    let picture = match s.layers.turned.get_mut(&key) {
        Some(held) => {
            held.painted = true;
            Rc::clone(&held.image)
        }
        None => {
            let Some(mut map) = group.draw(scale, &s.layers.drawn, &mut s.layers.sources, true) else { return false };
            if let Some(mask) = &group.mask {
                let Some(mask) = mask.draw(scale, &s.layers.drawn, &mut s.layers.sources, true) else { return false };
                for (pixel, part) in map.data_mut().as_chunks_mut::<4>().0.iter_mut().zip(mask.data().as_chunks::<4>().0) {
                    *pixel = pixel.map(|channel| share(channel, part[3]));
                }
            }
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
            capture.outer = Some((std::mem::replace(&mut s.clips, vec![boundless()]), s.rounds.clone()));
        }
    });
}

#[ffi_export]
pub fn loom_shade_end(dx: f32, dy: f32, sigma: f32, color: u32) -> bool {
    stage(|s| {
        if !matches!(s.layers.open.last(), Some(Capture { outer: Some(_), .. })) {
            return false;
        }
        let Some(Capture { start, outer: Some((clips, rounds)), .. }) = s.layers.open.pop() else { return false };
        (s.clips, s.rounds) = (clips, rounds);
        let valid = [dx, dy, sigma].into_iter().all(f32::is_finite) && start < s.frame.items.len();
        let shadow = if valid { shade(s, start, [dx, dy], sigma.max(MIN_SIGMA), rgba(color).into()) } else { None };
        let clip = s.clips.last().copied().unwrap_or_default();
        let mut content = s.frame.items.split_off(start.min(s.frame.items.len()));
        let mut drawn = s.layers.drawn.split_off(s.layers.drawn.iter().position(|drawn| drawn.item >= start).unwrap_or(s.layers.drawn.len()));
        let done = shadow.is_some();
        if let Some(draw) = shadow {
            s.push_cut(Some(draw.bounds), Shape::Image(draw), None);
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

#[ffi_export]
pub fn loom_mask_begin() {
    stage(|s| {
        let count = s.frame.items.len();
        if let Some(capture) = s.layers.open.last_mut() {
            capture.mask = Some(count);
        }
    });
}

fn end_layer(s: &mut super::Stage) -> Option<(usize, Option<usize>, Vec<Round>)> {
    if !matches!(s.layers.open.last(), Some(Capture { outer: Some(_), .. })) {
        return None;
    }
    let Capture { start, outer, mask } = s.layers.open.pop()?;
    (s.clips, s.rounds) = outer?;
    if mask.is_some_and(|mask| mask == start) {
        s.frame.items.truncate(start);
    }
    Some((start, mask, std::mem::take(&mut s.layers.clips)))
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
    stage(|s| s.layers.clips.push(round(x, y, w, h, [a, b, c, d])));
}

#[ffi_export]
pub fn loom_turn_end(a: f32, b: f32, c: f32, d: f32, tx: f32, ty: f32, opacity: f32) -> bool {
    stage(|s| {
        let Some((start, mask, clips)) = end_layer(s) else { return false };
        let t = Transform::from_row(a, b, c, d, tx, ty);
        let valid = t.is_finite() && opacity > 0. && opacity <= 1. && clips.len() <= MAX_CLIPS;
        let done = valid && (start >= s.frame.items.len() || turn_layer(s, start, mask, t, clips, opacity));
        s.frame.items.truncate(if done { s.frame.items.len() } else { start });
        s.layers.drawn.retain(|drawn| drawn.item < start);
        done
    })
}

fn mix_layer(s: &mut super::Stage, start: usize, mut mask: Option<usize>, clips: Vec<Round>, blend: Blend, opacity: f32) -> bool {
    let identity = Transform::identity();
    if !clips.is_empty() {
        let Some(group) = gather_masked(s, start, mask.take()) else { return false };
        let within = std::mem::replace(&mut s.clips, vec![boundless()]);
        let done = picture(s, start, group, identity, clips, 1.);
        s.clips = within;
        if !done {
            return false;
        }
        s.layers.drawn.retain(|drawn| drawn.item < start);
    }
    let Some(group) = gather_masked(s, start, mask) else { return false };
    if !picture(s, start, group, identity, Vec::new(), 1.) {
        return false;
    }
    if let Some(super::Item { shape: Shape::Turned(turned), .. }) = s.frame.items.get(start) {
        let (bounds, picture) = (turned.bounds(), Rc::clone(&turned.picture));
        s.frame.items.truncate(start);
        super::add_pattern(s, Mixed { blend, bounds, radii: Corners::default(), tile: bounds, columns: 1, opacity, picture });
    }
    true
}

#[ffi_export]
pub fn loom_mix_end(mode: u32, linear: bool, opacity: f32) -> bool {
    stage(|s| {
        let Some((start, mask, clips)) = end_layer(s) else { return false };
        let blend = Blend::new(mode, linear).filter(|_| opacity > 0. && opacity <= 1. && clips.len() <= MAX_CLIPS);
        let done = blend.is_some_and(|blend| start >= s.frame.items.len() || mix_layer(s, start, mask, clips, blend, opacity));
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
        let Some(Capture { start, outer: None, .. }) = s.layers.open.last() else { return false };
        let start = *start;
        s.layers.open.pop();
        sigma > 0. && sigma.is_finite() && paint_layer(s, start, Effect::Blur(sigma))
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
        let Some(Capture { start, outer: Some((clips, rounds)), .. }) = s.layers.open.pop() else { return false };
        s.rounds = rounds;
        let source = std::mem::replace(&mut s.clips, clips).first().copied();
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

#[cfg(test)]
mod tests {
    use super::super::{
        STAGE, begin, loom_blend, loom_clip_pop, loom_clip_push, loom_round_pop, loom_round_push, loom_path_begin, loom_path_close, loom_path_fill, loom_path_line, loom_path_move, loom_quad,
        loom_shadow, reset,
    };
    use super::*;
    use crate::desktop::media::tests::exclusive;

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
        loom_blend(1, false);
        square(10., 10.);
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
        let sources = || STAGE.with_borrow(|s| s.layers.sources.pictures.len());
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
        STAGE.with_borrow(|s| assert!(s.layers.turned.is_empty() && s.layers.sources.pictures.is_empty() && s.layers.sources.shadows.is_empty()));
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
    fn only_overlapping_parts_fade_as_one_picture_that_is_kept_while_it_fades() {
        let _guard = exclusive();
        reset();
        let fade = |second: f32, opacity: f32| {
            start();
            assert!(loom_turn_begin());
            square(10., 10.);
            square(second, 10.);
            loom_turn_end(1., 0., 0., 1., 0., 0., opacity)
        };
        assert!(!fade(50., 0.5) && !fade(30., 1.) && !fade(30., 0.) && !fade(30., f32::NAN) && !fade(30., 2.));
        assert_eq!((count(), turned().len()), (0, 0));
        assert!(fade(30., 0.5));
        let first = turned().pop().unwrap();
        sweep();
        assert!(fade(30., 0.25));
        let second = turned().pop().unwrap();
        assert!(Rc::ptr_eq(&first.picture, &second.picture) && *first != *second);
        assert_eq!((first.opacity, second.opacity), (0.5, 0.25));
        start();
        assert!(loom_turn_begin());
        loom_quad(10., 10., 40., 40., 0., 0., 0., 0., 0xff0000ff, 2., 0xffffffff);
        assert!(loom_turn_end(1., 0., 0., 1., 0., 0., 0.5));
        assert!(loom_turn_begin());
        assert!(fade_inside());
        square(20., 20.);
        assert!(loom_turn_end(1., 0., 0., 1., 0., 0., 0.5));
        let outer = turned().pop().unwrap();
        assert_eq!((texel(&outer, 25, 25), texel(&outer, 5, 5)), ([255, 0, 0, 255], [128, 0, 0, 128]));
        reset();
    }

    fn fade_inside() -> bool {
        assert!(loom_turn_begin());
        square(10., 10.);
        square(12., 12.);
        loom_turn_end(1., 0., 0., 1., 0., 0., 0.5)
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
        assert_eq!(STAGE.with_borrow(|s| s.layers.sources.pictures.values().map(|source| source.map.width()).collect::<Vec<_>>()), [1600]);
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

    #[test]
    fn a_soft_shadow_is_kept_while_the_content_changes() {
        let _guard = exclusive();
        reset();
        let frame = |x: f32| {
            start();
            assert!(loom_turn_begin());
            loom_shadow(100., 100., 80., 60., 8., 8., 8., 8., 0., 0., 6., 0., false, 0x0000ff80);
            square(x, 110.);
            assert!(loom_turn_end(1., 0., 0., 1., 0., 0., 0.5));
            sweep();
            let address = STAGE.with_borrow(|s| s.layers.sources.shadows.values().map(|(soft, _)| soft.data().as_ptr() as usize).collect::<Vec<_>>());
            (address, turned().pop().unwrap())
        };
        let (first, _) = frame(110.);
        let (second, picture) = frame(112.);
        assert_eq!((first.len(), &first), (1, &second));
        let [left, top] = [picture.place.tx, picture.place.ty];
        let pixel = |x: f32, y: f32| texel(&picture, (x - left) as u32, (y - top) as u32);
        assert_eq!((pixel(156., 130.), pixel(130., 130.)), ([0, 0, 128, 128], [255, 0, 0, 255]));
        let edge = pixel(100., 130.)[3];
        assert!((56..=74).contains(&edge), "{edge}");
        assert!(pixel(90., 130.)[3] < 10);
        start();
        sweep();
        STAGE.with_borrow(|s| assert!(s.layers.sources.shadows.is_empty()));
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
    fn only_what_reaches_a_round_corner_is_cut_and_a_scroll_does_not_draw_it_again() {
        let _guard = exclusive();
        reset();
        let frame = |y: f32| {
            start();
            loom_clip_push(100., 100., 100., 80.);
            loom_round_push(100., 100., 100., 80., 20., 0., 0., 0.);
            block(100., y, 60., 40.);
            block(130., 130., 20., 20.);
            loom_shadow(150., 150., 20., 20., 0., 0., 0., 0., 0., 0., 2., 0., false, 0x000000ff);
            loom_round_pop();
            loom_clip_pop();
            block(100., 100., 10., 10.);
            assert_eq!(count(), 4);
            STAGE.with_borrow(|s| assert!(s.rounds.is_empty() && s.layers.drawn.is_empty()));
            let [cut] = turned().try_into().unwrap_or_else(|_| panic!());
            sweep();
            cut
        };
        let (first, second) = (frame(100.), frame(90.));
        assert!(Rc::ptr_eq(&first.picture, &second.picture));
        assert_eq!((first.picture.texture.size, first.clips.clone()), ([64, 44], vec![(rect(100., 100., 100., 80.), [20., 0., 0., 0.])]));
        STAGE.with_borrow(|s| assert_eq!(s.frame.items[0].clip, rect(100., 100., 100., 80.)));
        reset();
    }

    #[test]
    fn round_clips_nest_and_do_not_reach_into_a_captured_view() {
        let _guard = exclusive();
        reset();
        start();
        loom_round_push(100., 100., 100., 80., 20., 20., 20., 20.);
        loom_round_push(100., 100., 60., 80., 10., 10., 10., 10.);
        block(90., 90., 200., 200.);
        assert_eq!(turned().pop().unwrap().clips.len(), 2);
        assert!(loom_turn_begin());
        block(100., 100., 30., 30.);
        assert_eq!(turned().len(), 1);
        loom_turn_clip(100., 100., 100., 80., 20., 20., 20., 20.);
        assert!(loom_turn_end(1., 0., 0., 1., 0., 0., 1.));
        assert_eq!((turned().len(), STAGE.with_borrow(|s| s.rounds.len())), (2, 2));
        assert!(loom_turn_begin());
        block(140., 130., 10., 10.);
        loom_turn_clip(100., 100., 100., 80., 20., 20., 20., 20.);
        assert!(!loom_turn_end(1., 0., 0., 1., 0., 0., 1.));
        loom_round_pop();
        loom_round_pop();
        loom_round_pop();
        reset();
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
    fn a_view_takes_the_alpha_of_its_mask_and_is_kept_while_it_moves() {
        let _guard = exclusive();
        reset();
        let frame = |x: f32, shade: u32| {
            start();
            assert!(loom_turn_begin());
            square(x, 100.);
            block(x + 40., 100., 20., 40.);
            loom_mask_begin();
            loom_quad(x + 10., 90., 20., 30., 0., 0., 0., 0., shade, 0., 0);
            block(x + 50., 100., 100., 40.);
            assert!(loom_turn_end(1., 0., 0., 1., 0., 0., 1.));
            assert_eq!(STAGE.with_borrow(|s| (s.frame.items.len(), s.layers.drawn.len())), (1, 0));
            sweep();
            turned().pop().unwrap()
        };
        let first = frame(100., 0x12345680);
        assert_eq!((first.bounds(), first.picture.texture.size), (rect(99., 98., 63., 44.), [63, 44]));
        let pixel = |x: u32, y: u32| texel(&first, x - 99, y - 98);
        assert_eq!([pixel(105, 110), pixel(115, 110), pixel(115, 130), pixel(145, 110), pixel(155, 110)], [[0; 4], [128, 0, 0, 128], [0; 4], [0; 4], [0, 255, 0, 255]]);
        assert!(Rc::ptr_eq(&first.picture, &frame(130., 0x12345680).picture));
        assert!(!Rc::ptr_eq(&first.picture, &frame(130., 0x12345640).picture));
        reset();
    }

    #[test]
    fn an_empty_mask_hides_and_a_mask_that_cannot_be_drawn_takes_everything_back() {
        let _guard = exclusive();
        reset();
        start();
        assert!(loom_turn_begin());
        square(100., 100.);
        loom_mask_begin();
        assert!(loom_turn_end(1., 0., 0., 1., 0., 0., 1.));
        assert_eq!(texel(&turned().pop().unwrap(), 20, 20), [0; 4]);
        assert!(loom_turn_begin());
        loom_mask_begin();
        square(100., 100.);
        assert!(loom_turn_end(1., 0., 0., 1., 0., 0., 1.));
        assert_eq!(count(), 1);
        assert!(loom_turn_begin());
        square(100., 100.);
        loom_mask_begin();
        loom_shadow(10., 10., 40., 40., 0., 0., 0., 0., 0., 2., 4., 0., true, 0x000000ff);
        assert!(!loom_turn_end(1., 0., 0., 1., 0., 0., 1.));
        assert_eq!((count(), STAGE.with_borrow(|s| s.clips.len())), (1, 1));
        reset();
    }
}
