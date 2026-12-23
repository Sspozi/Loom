use super::{Shape, Stop, corners, keep_thin, media, rect, snapped, stage};
use crate::gradient::{self, interpolate};
use gpui::{ImageFrame, RenderImage, Rgba};
use safer_ffi::prelude::*;
use std::{collections::HashMap, f32::consts::TAU, sync::Arc, time::Duration};

const MAX_SIDE: f32 = 2048.;
const MAX_IMAGE_PIXELS: u32 = 1 << 20;
const FRAME_PIXELS: u32 = 4 << 20;
const FRAME_IMAGES: usize = 128;

#[derive_ReprC]
#[repr(C)]
#[derive(Clone, Copy, Default)]
pub struct LoomConic {
    cx: f32,
    cy: f32,
    a: f32,
    b: f32,
    c: f32,
    d: f32,
    tx: f32,
    ty: f32,
    width: f32,
    height: f32,
    tl: f32,
    tr: f32,
    br: f32,
    bl: f32,
    clip_tl: f32,
    clip_tr: f32,
    clip_br: f32,
    clip_bl: f32,
    transformed: bool,
}

fn dimensions(w: f32, h: f32) -> Option<[u32; 2]> {
    if !(w > 0. && h > 0. && w.is_finite() && h.is_finite()) {
        return None;
    }
    let scale = 1_f32
        .min(MAX_SIDE / w.max(h))
        .min((MAX_IMAGE_PIXELS as f32 / (w * h)).sqrt());
    Some([w, h].map(|side| (side * scale).floor().max(1.) as u32))
}

#[derive(Eq, Hash, PartialEq)]
struct Key {
    size: [u32; 2],
    geometry: [u32; 15],
    transformed: bool,
    stops: Vec<(u32, u32)>,
}

impl LoomConic {
    fn key(self, size: [u32; 2], angle: f32, stops: &[Stop]) -> Key {
        let geometry = [
            self.cx,
            self.cy,
            angle,
            self.a,
            self.b,
            self.c,
            self.d,
            self.tx,
            self.ty,
            self.width,
            self.height,
            self.tl,
            self.tr,
            self.br,
            self.bl,
        ]
        .map(f32::to_bits);
        let mut previous = 0_f32;
        let stops = stops
            .iter()
            .map(|&(at, color)| {
                previous = at.clamp(previous, 1.);
                (previous.to_bits(), u32::from(Rgba::from(color)))
            })
            .collect();
        Key {
            size,
            geometry,
            transformed: self.transformed,
            stops,
        }
    }

    fn coverage(self, u: f32, v: f32, dx: f32, dy: f32) -> f32 {
        let r = match (u < 0.5, v < 0.5) {
            (true, true) => self.tl,
            (false, true) => self.tr,
            (false, false) => self.br,
            (true, false) => self.bl,
        };
        let x = ((u - 0.5).abs() - 0.5) * self.width + r;
        let y = ((v - 0.5).abs() - 0.5) * self.height + r;
        let distance = if x > 0. && y > 0. {
            let length = x.hypot(y);
            (length - r) * length / (x * dx).hypot(y * dy)
        } else if x > y {
            (x - r) / dx
        } else {
            (y - r) / dy
        };
        (0.5 - distance).clamp(0., 1.)
    }

    fn raster(self, key: &Key, angle: f32) -> Option<Arc<RenderImage>> {
        let [width, height] = key.size;
        let stops: Vec<_> = key
            .stops
            .iter()
            .map(|&(at, color)| gradient::Stop {
                location: f32::from_bits(at),
                color: color.to_be_bytes().map(f32::from),
            })
            .collect();
        let data = match stops.as_slice() {
            [lo, hi] if lo.location == 0. && hi.location == 1. => {
                let lo = lo.color;
                let delta = std::array::from_fn::<_, 4, _>(|i| hi.color[i] - lo[i]);
                self.raster_pixels(key.size, angle, |t| {
                    if t.is_nan() { lo } else { std::array::from_fn(|i| lo[i] + t * delta[i]) }
                })
            }
            _ => self.raster_pixels(key.size, angle, |t| interpolate(&stops, t)),
        };
        let frame = ImageFrame::from_bgra(width, height, data, Duration::ZERO).ok()?;
        Some(Arc::new(RenderImage::from_frames([frame])))
    }

    fn raster_pixels(self, size: [u32; 2], angle: f32, colors: impl Fn(f32) -> [f32; 4]) -> Vec<u8> {
        let [width, height] = size;
        let (w, h) = (width as f32, height as f32);
        let dx = (self.a / w).hypot(self.c / h) * self.width;
        let dy = (self.b / w).hypot(self.d / h) * self.height;
        let mut data = Vec::with_capacity((width * height * 4) as usize);
        for y in 0..height {
            let sy = (y as f32 + 0.5) / h;
            for x in 0..width {
                let sx = (x as f32 + 0.5) / w;
                let u = self.a * sx + self.c * sy + self.tx;
                let v = self.b * sx + self.d * sy + self.ty;
                let direction = f64::from(v - self.cy).atan2(f64::from(u - self.cx)) as f32;
                let t = (direction - angle).rem_euclid(TAU) / TAU;
                let [r, g, b, a] = colors(t);
                let cover = if self.transformed {
                    self.coverage(u, v, dx, dy)
                } else {
                    1.
                };
                data.extend_from_slice(&[b, g, r, a * cover].map(|c| c.round() as u8));
            }
        }
        data
    }
}

#[derive(Default)]
pub(super) struct Cache {
    current: HashMap<Key, Arc<RenderImage>>,
    previous: HashMap<Key, Arc<RenderImage>>,
    pixels: u32,
}

impl Cache {
    fn get(
        &mut self,
        fill: LoomConic,
        size: [u32; 2],
        angle: f32,
        stops: &[Stop],
    ) -> Option<Arc<RenderImage>> {
        let key = fill.key(size, angle, stops);
        if let Some(image) = self.current.get(&key) {
            return Some(image.clone());
        }
        let pixels = size[0] * size[1];
        if self.current.len() >= FRAME_IMAGES || self.pixels + pixels > FRAME_PIXELS {
            return None;
        }
        let image = self
            .previous
            .remove(&key)
            .or_else(|| fill.raster(&key, angle))?;
        self.current.insert(key, image.clone());
        self.pixels += pixels;
        Some(image)
    }

    pub(super) fn holds(&self, data: &Arc<RenderImage>) -> bool {
        self.current.values().any(|image| Arc::ptr_eq(image, data))
    }

    pub(super) fn sweep(&mut self, mut retire: impl FnMut(Arc<RenderImage>)) {
        for (_, image) in self.previous.drain() {
            retire(image);
        }
        std::mem::swap(&mut self.previous, &mut self.current);
        self.pixels = 0;
    }
}

#[ffi_export]
pub fn loom_conic(x: f32, y: f32, w: f32, h: f32, fill: LoomConic) -> bool {
    stage(|s| {
        let bounds = keep_thin(rect(x, y, w, h), s.scale);
        let width = snapped(bounds.right(), s.scale) - snapped(bounds.left(), s.scale);
        let height = snapped(bounds.bottom(), s.scale) - snapped(bounds.top(), s.scale);
        let count = s.stops.len();
        let mut drawn = true;
        if s.visible_clip(Some(bounds)).is_some()
            && count > 0
            && let Some(size) = dimensions(width, height)
        {
            if let Some(data) = s.conics.get(fill, size, s.angle, &s.stops) {
                let radii = corners(fill.clip_tl, fill.clip_tr, fill.clip_br, fill.clip_bl);
                let draw =
                    media::Draw::fitted(bounds, radii.clamp_radii_for_quad_size(bounds.size), data);
                s.push(Some(bounds), Shape::Image(draw));
            } else {
                drawn = false;
            }
        }
        s.clear_stops(count);
        drawn
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::desktop::stage::{
        begin, end, loom_clip_push, loom_gradient, loom_gradient_stop, reset,
    };
    use gpui::rgba;
    use std::f32::consts::FRAC_PI_2;

    fn centered() -> LoomConic {
        LoomConic {
            cx: 0.5,
            cy: 0.5,
            a: 1.,
            d: 1.,
            width: 5.,
            height: 3.,
            ..Default::default()
        }
    }

    fn stops() -> [Stop; 2] {
        [(0., rgba(0xff000080).into()), (1., rgba(0x0000ff80).into())]
    }

    #[test]
    fn two_endpoint_gradients_match_general_interpolation() {
        let stops = [
            (0., rgba(0xff00177f).into()),
            (1., rgba(0x24f5b0d1).into()),
        ];
        for size in [[1, 1], [17, 15], [37, 19], [73, 61]] {
            let mut fill = centered();
            for transformed in [false, true] {
                fill.transformed = transformed;
                if transformed {
                    fill.a = -0.75;
                    fill.b = 0.25;
                    fill.c = 0.3;
                    fill.d = 0.85;
                    fill.tx = 0.9;
                    fill.tl = 3.;
                    fill.br = 5.;
                    fill.width = size[0] as f32;
                    fill.height = size[1] as f32;
                }
                for angle in [0., FRAC_PI_2, -FRAC_PI_2, TAU, -TAU, 27., f32::NAN] {
                    let key = fill.key(size, angle, &stops);
                    let colors: Vec<_> = key.stops.iter().map(|&(at, color)| gradient::Stop {
                        location: f32::from_bits(at),
                        color: color.to_be_bytes().map(f32::from),
                    }).collect();
                    let expected = fill.raster_pixels(size, angle, |t| interpolate(&colors, t));
                    let image = fill.raster(&key, angle).unwrap();
                    assert_eq!(image.as_bytes(0).unwrap(), expected);
                }
            }
        }
    }

    #[test]
    fn starts_on_the_right_and_turns_clockwise_in_unit_coordinates() {
        let mut cache = Cache::default();
        let image = cache.get(centered(), [5, 3], 0., &stops()).unwrap();
        let pixels = image.as_bytes(0).unwrap().as_chunks::<4>().0;
        assert_eq!(pixels[9], [0, 0, 255, 128]);
        assert_eq!(pixels[12], [64, 0, 191, 128]);
        assert_eq!(pixels[5], [128, 0, 128, 128]);
        assert_eq!(pixels[2], [191, 0, 64, 128]);
        assert_eq!(pixels[14], [28, 0, 227, 128]);
        assert!(pixels.iter().all(|p| p[3] == 128));
        let turned = cache.get(centered(), [5, 3], FRAC_PI_2, &stops()).unwrap();
        assert_eq!(&turned.as_bytes(0).unwrap()[48..52], &pixels[9]);
    }

    #[test]
    fn transformed_fill_keeps_its_own_corners_and_hard_stops() {
        let mut cache = Cache::default();
        let mut fill = centered();
        fill.a = -1.;
        fill.tx = 1.;
        fill.tl = 6.;
        fill.width = 15.;
        fill.height = 15.;
        fill.transformed = true;
        let [(a, red), (b, blue)] = stops();
        let stops = [(a, red), (0.5, red), (0.5, blue), (b, blue)];
        let image = cache.get(fill, [15, 15], 0., &stops).unwrap();
        let pixels = image.as_bytes(0).unwrap().as_chunks::<4>().0;
        assert_eq!(pixels[14][3], 0);
        assert_eq!(pixels[0], [255, 0, 0, 128]);
        assert_eq!(pixels[7 * 15], [0, 0, 255, 128]);
        assert_eq!(pixels[7 * 15 + 14], [255, 0, 0, 128]);
    }

    #[test]
    fn a_quarter_turn_keeps_the_parent_clip_in_screen_coordinates() {
        reset();
        let bounds = rect(0., 0., 100., 100.);
        begin(bounds, 1.);
        let mut fill = LoomConic {
            a: 0.,
            b: -1.,
            c: 1.,
            d: 0.,
            ty: 1.,
            width: 100.,
            height: 100.,
            transformed: true,
            ..centered()
        };
        for radius in [0., 24.] {
            fill.clip_tl = radius;
            fill.clip_tr = radius;
            fill.clip_br = radius;
            fill.clip_bl = radius;
            loom_gradient(0.);
            loom_gradient_stop(0., 0xff0000ff);
            loom_gradient_stop(1., 0x0000ffff);
            assert!(loom_conic(0., 0., 100., 100., fill));
        }
        let scene = end();
        stage(|s| {
            assert_eq!(s.conics.current.len(), 1);
            let data = s.conics.current.values().next().unwrap();
            assert_eq!(data.as_bytes(0).unwrap()[3], 255);
            let clip = corners(24., 24., 24., 24.);
            assert!(
                scene.items()[1].shape
                    == Shape::Image(media::Draw::fitted(bounds, clip, data.clone()))
            );
            assert!(scene.items()[0].shape != scene.items()[1].shape);
        });
        reset();
    }

    #[test]
    fn clipped_draws_keep_their_scale_and_only_live_tiles_are_retained() {
        let frame = |x: f32, scale| {
            begin(rect(0., 0., 80., 60.), scale);
            loom_clip_push(0., 0., 20., 10.);
            loom_gradient(0.);
            for (at, color) in stops() {
                loom_gradient_stop(at, u32::from(Rgba::from(color)));
            }
            assert!(loom_conic(x, 0., 40., 20., centered()));
            let scene = end();
            let mut dropped = 0;
            stage(|s| {
                assert!(s.stops.is_empty());
                s.conics.sweep(|_| dropped += 1);
            });
            (scene, dropped)
        };
        reset();
        let (first, _) = frame(0., 1.25);
        assert_eq!(first.len(), 1);
        assert_eq!(first.items()[0].clip, rect(0., 0., 20., 10.));
        stage(|s| assert_eq!(s.conics.previous.keys().next().unwrap().size, [50, 25]));
        assert!(frame(0., 1.25).0 == first);
        let (second, dropped) = frame(0., 2.);
        assert!(first != second);
        assert_eq!(dropped, 1);
        let (none, dropped) = frame(35., 2.);
        assert_eq!(none.len(), 0);
        assert_eq!(dropped, 1);
        drop(frame(0., 1.));
        let image = stage(|s| Arc::downgrade(s.conics.previous.values().next().unwrap()));
        reset();
        assert!(image.upgrade().is_none());
    }

    #[test]
    fn bounds_work_even_when_the_frame_contains_many_distinct_fills() {
        assert_eq!(dimensions(1e6, 1e6), Some([1024, 1024]));
        assert_eq!(dimensions(1e6, 1.), Some([2048, 1]));
        assert_eq!(dimensions(f32::INFINITY, 1.), None);
        assert_eq!(dimensions(1., 0.), None);
        let mut cache = Cache {
            pixels: FRAME_PIXELS - 15,
            ..Default::default()
        };
        let entry = |cache: &mut Cache, fill| cache.get(fill, [5, 3], 0., &stops());
        let first = entry(&mut cache, centered()).unwrap();
        assert!(Arc::ptr_eq(&first, &entry(&mut cache, centered()).unwrap()));
        assert!(
            entry(
                &mut cache,
                LoomConic {
                    cy: 0.,
                    ..centered()
                }
            )
            .is_none()
        );
        assert!(
            cache
                .get(centered(), [5, 3], 0., &[stops()[0]; 2])
                .is_none()
        );
    }
}
