use super::{Shape, Stop, corners, media, rect, soft, stage};
use gpui::{BgraImage, ImageFrame, RenderImage};
use safer_ffi::prelude::*;
use std::{collections::HashMap, sync::Arc, time::Duration};
use tiny_skia::{
    Color, FillRule, LinearGradient, Mask, Paint, Pixmap, PixmapPaint, Point, RadialGradient, Shader, SpreadMode, Transform,
};

const MAX_SIDE: u32 = 4096;
const MAX_PIXELS: usize = 1 << 23;
const MAX_GROUP_PIXELS: usize = 1 << 25;

#[derive_ReprC]
#[repr(C)]
#[derive(Clone, Copy, Default)]
pub struct LoomMatrix {
    a: f32,
    b: f32,
    c: f32,
    d: f32,
    tx: f32,
    ty: f32,
}

#[derive_ReprC]
#[repr(C)]
#[derive(Clone, Copy, Default)]
pub struct LoomShade {
    matrix: LoomMatrix,
    from_x: f32,
    from_y: f32,
    from_radius: f32,
    to_x: f32,
    to_y: f32,
    to_radius: f32,
    spread: u32,
    radial: bool,
}

#[derive_ReprC]
#[repr(C)]
#[derive(Clone, Copy, Default)]
pub struct LoomStroke {
    width: f32,
    miter: f32,
    offset: f32,
    cap: u32,
    join: u32,
}

impl From<LoomMatrix> for Transform {
    fn from(m: LoomMatrix) -> Self {
        Transform::from_row(m.a, m.b, m.c, m.d, m.tx, m.ty)
    }
}

impl LoomShade {
    fn shader(self, stops: &[Stop]) -> Option<Shader<'static>> {
        let last = Shader::SolidColor(soft::skia(stops.last()?.1));
        let from = Point::from_xy(self.from_x, self.from_y);
        let to = Point::from_xy(self.to_x, self.to_y);
        let stops = stops.iter().map(|&(at, color)| tiny_skia::GradientStop::new(at, soft::skia(color))).collect();
        let mode = [SpreadMode::Pad, SpreadMode::Reflect, SpreadMode::Repeat][self.spread.min(2) as usize];
        if self.radial {
            if self.to_radius <= 0. {
                return Some(last);
            }
            return RadialGradient::new(from, self.from_radius.max(0.), to, self.to_radius, stops, mode, self.matrix.into());
        }
        if from == to { Some(last) } else { LinearGradient::new(from, to, stops, mode, self.matrix.into()) }
    }
}

struct Group {
    map: Pixmap,
    mask: Option<Mask>,
    opacity: f32,
}

pub(super) struct Drawing {
    map: Pixmap,
    groups: Vec<Option<Group>>,
    matrix: Transform,
    clip: Option<Mask>,
    shade: Option<LoomShade>,
}

impl Drawing {
    fn new(width: u32, height: u32) -> Option<Self> {
        if width.max(height) > MAX_SIDE || width as usize * height as usize > MAX_PIXELS {
            return None;
        }
        Some(Self { map: Pixmap::new(width, height)?, groups: Vec::new(), matrix: Transform::identity(), clip: None, shade: None })
    }

    fn map(&mut self) -> &mut Pixmap {
        self.groups.iter_mut().rev().flatten().next().map_or(&mut self.map, |group| &mut group.map)
    }

    fn clip(&mut self, path: &tiny_skia::Path, rule: FillRule) {
        if self.clip.is_none() {
            self.clip = Mask::new(self.map.width(), self.map.height());
        }
        if let Some(clip) = &mut self.clip {
            clip.fill_path(path, rule, true, self.matrix);
        }
    }

    fn open(&mut self, opacity: f32, clipped: bool) {
        let (width, height) = (self.map.width(), self.map.height());
        let mask = self.clip.take().or_else(|| if clipped { Mask::new(width, height) } else { None });
        let held = self.groups.iter().flatten().count() + 1;
        let fits = held * width as usize * height as usize <= MAX_GROUP_PIXELS;
        let map = if fits { Pixmap::new(width, height) } else { None };
        self.groups.push(map.map(|map| Group { map, mask, opacity: opacity.clamp(0., 1.) }));
    }

    fn close(&mut self) {
        let Some(Some(group)) = self.groups.pop() else { return };
        let paint = PixmapPaint { opacity: group.opacity, ..PixmapPaint::default() };
        self.map().draw_pixmap(0, 0, group.map.as_ref(), &paint, Transform::identity(), group.mask.as_ref());
    }

    fn paint(&mut self, color: u32, stops: &[Stop]) -> Option<Paint<'static>> {
        let [r, g, b, a] = color.to_be_bytes();
        let shader = match self.shade.take() {
            Some(shade) => {
                let mut shader = shade.shader(stops)?;
                shader.apply_opacity(f32::from(a) / 255.);
                shader
            }
            None => Shader::SolidColor(Color::from_rgba8(r, g, b, a)),
        };
        Some(Paint { shader, anti_alias: true, ..Paint::default() })
    }

    fn finish(mut self, tint: u32) -> Option<Arc<RenderImage>> {
        while !self.groups.is_empty() {
            self.close();
        }
        if tint & 0xff > 0 {
            return tinted_bitmap(self.map.width(), self.map.height(), self.map.take(), tint);
        }
        let (width, height) = (self.map.width(), self.map.height());
        soft::bitmap(width, height, self.map.take())
    }
}

fn tinted_bitmap(width: u32, height: u32, mut pixels: Vec<u8>, tint: u32) -> Option<Arc<RenderImage>> {
    let [r, g, b, a] = tint.to_be_bytes().map(u32::from);
    let data = pixels.as_chunks_mut::<4>().0;
    let ink = |cover: u8| {
        let alpha = a * u32::from(cover);
        let mut color = [r, g, b, 255].map(|channel| ((channel * alpha + 32512) / 65025) as u8);
        gpui::swap_rgba_pa_to_bgra(&mut color);
        color
    };
    let inks: [[u8; 4]; 256] = std::array::from_fn(|cover| ink(cover as u8));
    for pixel in data {
        *pixel = inks[usize::from(pixel[3])];
    }
    let image = BgraImage::from_bgra(width, height, pixels).ok()?;
    Some(Arc::new(RenderImage::from_frames([ImageFrame { image, delay: Duration::ZERO }])))
}

struct Held {
    whole: Arc<RenderImage>,
    faded: Option<(u8, Arc<RenderImage>)>,
    retired: Vec<Arc<RenderImage>>,
    painted: bool,
}

#[derive(Default)]
pub(super) struct Drawings {
    open: Option<Drawing>,
    held: HashMap<u64, Held>,
}

impl Drawings {
    fn image(&mut self, key: u64, opacity: u8) -> Option<Arc<RenderImage>> {
        let held = self.held.get_mut(&key)?;
        held.painted = true;
        if opacity == 255 {
            return Some(held.whole.clone());
        }
        if let Some((known, image)) = &held.faded
            && *known == opacity
        {
            return Some(image.clone());
        }
        let size = held.whole.size(0);
        let mut pixels = held.whole.as_bytes(0)?.to_vec();
        for pixel in pixels.as_chunks_mut::<4>().0 {
            pixel[3] = ((u16::from(pixel[3]) * u16::from(opacity) + 127) / 255) as u8;
        }
        let image = BgraImage::from_bgra(u32::try_from(size.width.0).ok()?, u32::try_from(size.height.0).ok()?, pixels).ok()?;
        let image = Arc::new(RenderImage::from_frames([ImageFrame { image, delay: Duration::ZERO }]));
        held.retired.extend(held.faded.replace((opacity, image.clone())).map(|(_, old)| old));
        Some(image)
    }

    pub(super) fn sweep(&mut self, mut retire: impl FnMut(Arc<RenderImage>)) {
        self.open = None;
        for held in self.held.values_mut() {
            held.retired.drain(..).for_each(&mut retire);
        }
        for (_, held) in self.held.extract_if(|_, held| !std::mem::take(&mut held.painted)) {
            retire(held.whole);
            if let Some((_, faded)) = held.faded {
                retire(faded);
            }
        }
    }
}

#[ffi_export]
pub fn loom_drawing_begin(width: u32, height: u32) -> bool {
    stage(|s| {
        s.drawings.open = Drawing::new(width, height);
        s.drawings.open.is_some()
    })
}

fn drawing(body: impl FnOnce(&mut Drawing)) {
    stage(|s| {
        if let Some(open) = &mut s.drawings.open {
            body(open);
        }
    });
}

#[ffi_export]
pub fn loom_drawing_place(matrix: LoomMatrix) {
    drawing(|open| open.matrix = matrix.into());
}

#[ffi_export]
pub fn loom_drawing_shade(shade: LoomShade) {
    drawing(|open| open.shade = Some(shade));
}

#[ffi_export]
pub fn loom_drawing_clip(even_odd: bool) {
    stage(|s| {
        if let Some(open) = &mut s.drawings.open
            && let Some(path) = soft::outline(&s.steps)
        {
            open.clip(&path, soft::rule(even_odd));
        }
    });
}

#[ffi_export]
pub fn loom_drawing_open_group(opacity: f32, clipped: bool) {
    drawing(|open| open.open(opacity, clipped));
}

#[ffi_export]
pub fn loom_drawing_close_group() {
    drawing(Drawing::close);
}

#[ffi_export]
pub fn loom_drawing_fill(color: u32, even_odd: bool) {
    stage(|s| {
        if let Some(open) = &mut s.drawings.open
            && let Some(paint) = open.paint(color, &s.stops)
            && let Some(path) = soft::outline(&s.steps)
        {
            let matrix = open.matrix;
            open.map().fill_path(&path, &paint, soft::rule(even_odd), matrix, None);
        }
        s.clear_stops(s.stops.len());
    });
}

#[ffi_export]
pub fn loom_drawing_stroke(color: u32, stroke: LoomStroke) {
    stage(|s| {
        if let Some(open) = &mut s.drawings.open
            && let Some(paint) = open.paint(color, &s.stops)
            && let Some(path) = soft::outline(&s.steps)
        {
            let dash: Vec<f32> = s.dash.iter().map(|length| f32::from(*length)).collect();
            let mut style = soft::stroke(stroke.width, stroke.cap, stroke.join, &dash, stroke.offset);
            style.miter_limit = stroke.miter;
            let matrix = open.matrix;
            open.map().stroke_path(&path, &paint, &style, matrix, None);
        }
        s.clear_stops(s.stops.len());
    });
}

#[ffi_export]
pub fn loom_drawing_end(key: u64, tint: u32) -> bool {
    stage(|s| {
        let Some(whole) = s.drawings.open.take().and_then(|open| open.finish(tint)) else { return false };
        s.drawings.held.insert(key, Held { whole, faded: None, retired: Vec::new(), painted: true });
        true
    })
}

#[ffi_export]
pub fn loom_drawing_paint(
    key: u64,
    x: f32,
    y: f32,
    w: f32,
    h: f32,
    ix: f32,
    iy: f32,
    iw: f32,
    ih: f32,
    a: f32,
    b: f32,
    c: f32,
    d: f32,
    opacity: f32,
) -> bool {
    stage(|s| {
        let bounds = rect(x, y, w, h);
        if s.visible_clip(Some(bounds)).is_none() {
            return true;
        }
        let Some(data) = s.drawings.image(key, (opacity.clamp(0., 1.) * 255.).round() as u8) else { return false };
        s.push(Some(bounds), Shape::Image(media::Draw { bounds, image: rect(ix, iy, iw, ih), radii: corners(a, b, c, d), data }));
        true
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::desktop::stage::{
        begin, end, loom_gradient, loom_gradient_stop, loom_path_begin, loom_path_close, loom_path_line, loom_path_move, reset,
    };

    const RED: u32 = 0xff0000ff;
    const BLUE: u32 = 0x0000ffff;

    fn place(a: f32, d: f32) -> LoomMatrix {
        LoomMatrix { a, d, ..Default::default() }
    }

    fn path(points: &[(f32, f32)]) {
        loom_path_begin();
        for (index, &(x, y)) in points.iter().enumerate() {
            if index == 0 { loom_path_move(x, y) } else { loom_path_line(x, y) }
        }
    }

    fn area(x: f32, y: f32, w: f32, h: f32) {
        path(&[(x, y), (x + w, y), (x + w, y + h), (x, y + h)]);
        loom_path_close();
    }

    fn stops() {
        loom_gradient(0.);
        loom_gradient_stop(0., RED);
        loom_gradient_stop(1., BLUE);
    }

    fn picture(width: u32, height: u32, tint: u32, draw: impl FnOnce()) -> impl Fn(u32, u32) -> [u8; 4] {
        reset();
        begin(rect(0., 0., 100., 100.), 1.);
        assert!(loom_drawing_begin(width, height));
        draw();
        assert!(loom_drawing_end(1, tint));
        let pixels = stage(|s| s.drawings.image(1, 255).unwrap().as_bytes(0).unwrap().to_vec());
        reset();
        move |x, y| {
            let at = ((y * width + x) * 4) as usize;
            [pixels[at + 2], pixels[at + 1], pixels[at], pixels[at + 3]]
        }
    }

    fn near(found: [u8; 4], wanted: [u8; 4], by: u8) {
        assert!(found.iter().zip(wanted).all(|(a, b)| a.abs_diff(b) <= by), "{found:?} is not {wanted:?}");
    }

    #[test]
    fn a_radial_gradient_runs_from_its_focus_to_its_rim() {
        let at = picture(41, 41, 0, || {
            stops();
            loom_drawing_shade(LoomShade {
                matrix: place(41., 41.),
                from_x: 0.5,
                from_y: 0.5,
                to_x: 0.5,
                to_y: 0.5,
                to_radius: 0.5,
                radial: true,
                ..Default::default()
            });
            area(0., 0., 41., 41.);
            loom_drawing_fill(0xff, false);
        });
        near(at(20, 20), [255, 0, 0, 255], 8);
        near(at(30, 20), [131, 0, 124, 255], 8);
        near(at(20, 10), [131, 0, 124, 255], 8);
        near(at(0, 0), [0, 0, 255, 255], 0);
    }

    #[test]
    fn a_gradient_outside_its_ends_is_held_mirrored_or_repeated() {
        for (spread, wanted) in [(0, [0, 0, 255, 255]), (1, [191, 0, 64, 255]), (2, [64, 0, 191, 255])] {
            let at = picture(40, 2, 0, || {
                stops();
                loom_drawing_shade(LoomShade { matrix: place(1., 1.), to_x: 20., spread, ..Default::default() });
                area(0., 0., 40., 2.);
                loom_drawing_fill(0xff, false);
            });
            near(at(5, 1), [185, 0, 70, 255], 2);
            near(at(34, 1), wanted, 8);
        }
    }

    #[test]
    fn a_diagonal_gradient_in_a_wide_box_leans_with_the_box() {
        let at = picture(80, 20, 0, || {
            stops();
            loom_drawing_shade(LoomShade { matrix: place(80., 20.), to_x: 1., to_y: 1., ..Default::default() });
            area(0., 0., 80., 20.);
            loom_drawing_fill(0xff, false);
        });
        near(at(79, 0), [128, 0, 128, 255], 5);
        near(at(0, 19), [128, 0, 128, 255], 5);
    }

    #[test]
    fn a_gradient_without_length_shows_its_last_color() {
        for radial in [false, true] {
            let at = picture(4, 4, 0, || {
                stops();
                loom_drawing_shade(LoomShade { matrix: place(4., 4.), radial, ..Default::default() });
                area(0., 0., 4., 4.);
                loom_drawing_fill(0x80, false);
            });
            near(at(2, 2), [0, 0, 255, 128], 1);
        }
    }

    #[test]
    fn a_group_shows_what_lies_in_any_shape_of_its_clip() {
        let at = picture(30, 10, 0, || {
            for x in [0., 20.] {
                area(x, 0., 5., 10.);
                loom_drawing_clip(false);
            }
            loom_drawing_open_group(1., true);
            area(0., 0., 30., 5.);
            loom_drawing_fill(RED, false);
            loom_drawing_open_group(1., true);
            area(0., 0., 30., 10.);
            loom_drawing_fill(BLUE, false);
            loom_drawing_close_group();
            loom_drawing_close_group();
        });
        assert_eq!([at(2, 2), at(22, 2)], [[255, 0, 0, 255]; 2]);
        assert_eq!([at(10, 2), at(2, 7), at(28, 2)], [[0; 4]; 3]);
    }

    #[test]
    fn a_group_fades_as_one_picture() {
        let at = picture(30, 10, 0, || {
            loom_drawing_open_group(0.5, false);
            area(0., 0., 20., 10.);
            loom_drawing_fill(RED, false);
            area(10., 0., 20., 10.);
            loom_drawing_fill(RED, false);
            loom_drawing_close_group();
        });
        near(at(5, 5), [255, 0, 0, 128], 1);
        assert_eq!([at(15, 5), at(25, 5)], [at(5, 5); 2]);
    }

    #[test]
    fn a_stretched_stroke_is_wider_along_the_stretch() {
        let at = picture(80, 40, 0, || {
            loom_drawing_place(place(4., 1.));
            let line = LoomStroke { width: 2., miter: 4., ..Default::default() };
            path(&[(10., 0.), (10., 20.)]);
            loom_drawing_stroke(RED, line);
            path(&[(0., 30.), (20., 30.)]);
            loom_drawing_stroke(BLUE, line);
        });
        let across = (0..80).filter(|&x| at(x, 10)[3] == 255).count();
        let down = (0..40).filter(|&y| at(70, y)[3] == 255).count();
        assert_eq!([across, down], [8, 2]);
    }

    #[test]
    fn tinted_bitmaps_match_the_premultiplied_image_path() {
        for (width, height) in [(1, 1), (31, 1), (32, 1), (33, 1), (64, 16), (127, 64), (128, 64), (129, 64), (255, 128), (256, 128), (257, 128), (256, 256)] {
            let count = width * height;
            for tint in [0x3174d801_u32, 0x3174d87f, 0x3174d8fe, 0x3174d8ff, 0xffffff80, 0x000000ff] {
                for pattern in 0..7 {
                    let mut pixels = vec![0; count as usize * 4];
                    for (i, pixel) in pixels.as_chunks_mut::<4>().0.iter_mut().enumerate() {
                        pixel[3] = match pattern {
                            0 => 0,
                            1 => 255,
                            2 => i as u8,
                            3 => 127,
                            4 => if i / 16 % 2 == 0 { 0 } else { 255 },
                            5 => if i + 1 == count as usize { 127 } else { 255 },
                            _ => if i % 17 < 2 { (i * 13) as u8 } else { 0 },
                        };
                    }
                    let mut expected = pixels.clone();
                    let [r, g, b, a] = tint.to_be_bytes().map(u32::from);
                    for pixel in expected.as_chunks_mut::<4>().0 {
                        let alpha = a * u32::from(pixel[3]);
                        *pixel = [b, g, r, 255].map(|channel| ((channel * alpha + 32512) / 65025) as u8);
                    }
                    let expected = BgraImage::from_premultiplied_bgra(width, height, expected).unwrap();
                    let mut drawing = Drawing::new(width, height).unwrap();
                    drawing.map.data_mut().copy_from_slice(&pixels);
                    let actual = drawing.finish(tint).unwrap();
                    assert_eq!(actual.as_bytes(0).unwrap(), expected.as_bytes());
                }
            }
        }
    }

    #[test]
    fn a_tint_keeps_only_the_coverage() {
        let at = picture(20, 10, 0x00ff0080, || {
            area(0., 0., 10., 10.);
            loom_drawing_fill(RED, false);
            area(10., 0., 10., 10.);
            loom_drawing_fill(0x0000ff80, false);
        });
        near(at(5, 5), [0, 255, 0, 128], 1);
        near(at(15, 5), [0, 255, 0, 64], 1);
    }

    #[test]
    fn a_picture_is_drawn_once_faded_by_need_and_dropped_when_unseen() {
        let paint = |x: f32, opacity: f32| loom_drawing_paint(7, x, 0., 4., 4., x, 0., 4., 4., 0., 0., 0., 0., opacity);
        let sweep = || {
            let mut dropped = 0;
            stage(|s| s.drawings.sweep(|_| dropped += 1));
            dropped
        };
        reset();
        begin(rect(0., 0., 100., 100.), 1.);
        assert!(!paint(0., 1.));
        assert!(paint(200., 1.));
        assert!(loom_drawing_begin(4, 4));
        area(0., 0., 4., 4.);
        loom_drawing_fill(RED, false);
        assert!(loom_drawing_end(7, 0));
        assert!(paint(0., 1.) && paint(10., 1.) && paint(20., 0.5));
        let scene = end();
        let images: Vec<_> = scene.items().iter().filter_map(|item| if let Shape::Image(draw) = &item.shape { Some(draw.data.clone()) } else { None }).collect();
        assert_eq!(images.len(), 3);
        assert!(Arc::ptr_eq(&images[0], &images[1]));
        assert_eq!(images[2].as_bytes(0).unwrap()[..4], [0, 0, 255, 128]);
        assert_eq!(sweep(), 0);
        begin(rect(0., 0., 100., 100.), 1.);
        assert!(paint(0., 0.25));
        assert_eq!(sweep(), 1);
        assert_eq!(sweep(), 2);
        assert!(!paint(0., 1.));
        reset();
    }

    #[test]
    fn a_picture_has_a_largest_size() {
        reset();
        assert!(!loom_drawing_begin(MAX_SIDE + 1, 1));
        assert!(!loom_drawing_begin(MAX_SIDE, MAX_SIDE));
        assert!(!loom_drawing_begin(0, 4));
        assert!(!loom_drawing_end(3, 0));
    }
}
