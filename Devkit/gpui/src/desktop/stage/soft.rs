use super::{Fill, PathStyleKey, Shape, Step, Stop, media, rect, stage};
use crate::desktop::{
    blur::{self, blur},
    text::{self, Mark},
};
use gpui::{BgraImage, Bounds, Corners, Hsla, ImageFrame, Pixels, RenderGlyphParams, RenderImage, Rgba, point, px};
use safer_ffi::prelude::*;
use std::{
    collections::HashMap,
    hash::{DefaultHasher, Hash, Hasher},
    sync::Arc,
    time::Duration,
};
use tiny_skia::{
    Color, FillRule, FilterQuality, GradientStop, IntSize, LineCap, LineJoin, LinearGradient, Mask, Paint, PathBuilder, Pattern, Pixmap, Point, Rect, Shader, SpreadMode,
    Stroke, StrokeDash, Transform,
};

const CELLS_PER_SIGMA: f32 = 4.;
const MAX_SIDE: f32 = 1024.;
const MAX_PARTS: usize = 4096;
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
}

struct Held {
    image: Arc<RenderImage>,
    pictures: Vec<Arc<RenderImage>>,
    painted: bool,
}

struct Source {
    image: Arc<RenderImage>,
    map: Pixmap,
    used: bool,
}

type Sources = HashMap<usize, Source>;

#[derive(Default)]
pub(super) struct Layers {
    open: Vec<usize>,
    drawn: Vec<Drawn>,
    held: HashMap<Vec<u32>, Held>,
    sources: Sources,
}

impl Layers {
    pub(super) fn begin(&mut self) {
        self.open.clear();
        self.drawn.clear();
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
        self.sources.retain(|_, source| std::mem::take(&mut source.used));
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
                Shape::Shadow(..) | Shape::Glass(_) | Shape::Blend(..) | Shape::Pattern(_) | Shape::Backdrop(_) => return None,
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
        self.bounds = if self.parts.is_empty() { seen } else { self.bounds.union(&seen) };
        self.parts.push((clip, part));
    }

    fn pictures(&self) -> Vec<Arc<RenderImage>> {
        self.parts.iter().filter_map(|(_, part)| if let Part::Picture(.., data) = part { Some(data.clone()) } else { None }).collect()
    }

    fn key(&self, resolution: f32, sigma: f32, drawn: &[Drawn]) -> Vec<u32> {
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

    fn draw(&self, resolution: f32, drawn: &[Drawn], sources: &mut Sources) -> Option<Pixmap> {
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
                    let (area, radii) = (edges(bounds), sides(radii));
                    let mut path = PathBuilder::new();
                    rounded(&mut path, area, radii);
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
                    let source = source(sources, data)?;
                    let area = edges(&bounds.intersect(image));
                    stamp(&mut map, source, edges(image), area, sides(radii), view, mask);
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

fn source<'a>(sources: &'a mut Sources, data: &Arc<RenderImage>) -> Option<&'a Pixmap> {
    let key = Arc::as_ptr(data) as usize;
    if !sources.contains_key(&key) {
        let size = data.size(0);
        let size = (u32::try_from(size.width.0).ok()?, u32::try_from(size.height.0).ok()?);
        let (width, height, mut small) = blur::reduce(data.as_bytes(0)?.as_chunks::<4>().0, size, false);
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
                *under = (over * 255. + f32::from(*under) * (1. - alpha)).round() as u8;
            }
        }
    }
}

fn soften(map: &Pixmap, size: [f32; 2], sigma: f32) -> Option<Arc<RenderImage>> {
    let shape = blur::Shape::new(size, [0., 0., size[0], size[1]], sigma)?;
    let mut soft = blur(map.data().as_chunks::<4>().0, (map.width(), map.height()), true, shape)?;
    for pixel in soft.pixels.as_chunks_mut::<4>().0 {
        pixel.swap(0, 2);
    }
    let image = BgraImage::from_premultiplied_bgra(soft.width, soft.height, soft.pixels).ok()?;
    Some(Arc::new(RenderImage::from_frames([ImageFrame { image, delay: Duration::ZERO }])))
}

#[ffi_export]
pub fn loom_blur_begin() {
    stage(|s| s.layers.open.push(s.frame.items.len()));
}

#[ffi_export]
pub fn loom_blur_end(sigma: f32) -> bool {
    stage(|s| {
        let Some(start) = s.layers.open.pop() else { return false };
        if !(sigma > 0. && sigma.is_finite()) || start >= s.frame.items.len() {
            return false;
        }
        let Some(group) = Group::gather(&s.frame.items[start..], start, &s.frame.stops, &s.layers.drawn) else { return false };
        let size = [group.bounds.size.width, group.bounds.size.height].map(f32::from);
        if group.parts.is_empty() || blur::Shape::new(size, [0., 0., size[0], size[1]], sigma).is_none() {
            return false;
        }
        let resolution = (CELLS_PER_SIGMA / sigma).min(s.scale.max(1.)).min(MAX_SIDE / size[0].max(size[1]));
        let key = group.key(resolution, sigma, &s.layers.drawn);
        let data = match s.layers.held.get_mut(&key) {
            Some(held) => {
                held.painted = true;
                held.image.clone()
            }
            None => {
                let Some(image) = group.draw(resolution, &s.layers.drawn, &mut s.layers.sources).and_then(|map| soften(&map, size, sigma)) else { return false };
                s.layers.held.insert(key, Held { image: image.clone(), pictures: group.pictures(), painted: true });
                image
            }
        };
        s.frame.items.truncate(start);
        s.layers.drawn.retain(|drawn| drawn.item < start);
        let place = group.bounds.dilate(px(blur::REACH * sigma));
        s.push(Some(place), Shape::Image(media::Draw::whole(place, data)));
        true
    })
}

#[cfg(test)]
mod tests {
    use super::super::{
        STAGE, begin, loom_blend, loom_clip_pop, loom_clip_push, loom_path_begin, loom_path_close, loom_path_fill, loom_path_line, loom_path_move, loom_quad,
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
        let kept = STAGE.with_borrow(|s| s.layers.held.values().map(|held| held.pictures.len()).sum::<usize>());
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
}
