use super::super::{
    blur::{self, blur},
    stage::{self, corners, rect},
};
use super::{Decoded, Draw, Job, Media, Pixmap, PixmapData, STORE, frame, playback_tick, prepare, submit};
use gpui::RenderImage;
use safer_ffi::prelude::*;
use std::sync::Arc;

pub(super) struct Soft {
    shape: blur::Shape,
    tick: i64,
    pixels: Pixmap,
    images: Vec<SoftImage>,
}

struct SoftImage {
    look: (u32, u8),
    image: Arc<RenderImage>,
    used: bool,
}

impl Media {
    fn awaits_reduced(&mut self, generation: u64, id: u32) -> bool {
        let Some(pixels) = self.pixels.as_mut().filter(|p| self.reduced.is_none() && p.width.max(p.height) > blur::SOURCE_SIDE) else { return false };
        if !self.reducing && let Some(image) = pixels.neutral() {
            self.reducing = true;
            submit(Job::Reduce(generation, id, self.tick, image, (pixels.width, pixels.height)));
        }
        true
    }

    fn soften(&mut self, shape: blur::Shape, look: (u32, u8)) -> Option<Arc<RenderImage>> {
        let index = match self.soft.iter().position(|soft| soft.shape == shape && soft.tick == self.tick) {
            Some(index) => index,
            None => {
                let pixels = self.reduced.as_ref().or(self.pixels.as_ref())?;
                let (source, swapped) = match &pixels.data {
                    PixmapData::Rgba(bytes) => (bytes.as_slice(), false),
                    PixmapData::Shared(image) => (image.as_bytes(0)?, true),
                };
                let mut made = blur(source.as_chunks::<4>().0, (pixels.width, pixels.height), true, shape)?;
                if swapped {
                    for pixel in made.pixels.as_chunks_mut::<4>().0 {
                        pixel.swap(0, 2);
                    }
                }
                let pixels = Pixmap::from_rgba(made.width, made.height, made.pixels);
                self.soft.push(Soft { shape, tick: self.tick, pixels, images: Vec::new() });
                self.soft.len() - 1
            }
        };
        let soft = &mut self.soft[index];
        if let Some(known) = soft.images.iter_mut().find(|known| known.look == look) {
            known.used = true;
            return Some(known.image.clone());
        }
        let image = prepare(&mut soft.pixels, look.0, look.1)?;
        soft.images.push(SoftImage { look, image: image.clone(), used: true });
        Some(image)
    }

    pub(super) fn retire_soft(&mut self, retired: &mut Vec<Arc<RenderImage>>) {
        self.soft.retain_mut(|soft| {
            let mut keep = 0;
            let len = soft.images.len();
            for index in 0..len {
                if soft.images[index].used {
                    soft.images[index].used = false;
                    if keep != index {
                        soft.images.swap(keep, index);
                    }
                    keep += 1;
                }
            }
            for known in soft.images.drain(keep..) {
                retired.push(known.image);
            }
            !soft.images.is_empty()
        });
    }
}

pub(super) fn decoded(media: u64, seconds: f64, softens: bool) -> Option<Decoded> {
    let pixels = frame(media, seconds)?;
    let reduced = match &pixels.data {
        PixmapData::Rgba(bytes) if softens && pixels.width.max(pixels.height) > blur::SOURCE_SIDE => {
            let (width, height, small) = blur::reduce(bytes.as_chunks::<4>().0, (pixels.width, pixels.height), true);
            Some(Pixmap::from_rgba(width, height, small))
        }
        _ => None,
    };
    Some(Decoded { pixels, reduced })
}

pub(super) fn reduced(image: &RenderImage, size: (u32, u32)) -> Option<Pixmap> {
    let (width, height, mut small) = blur::reduce(image.as_bytes(0)?.as_chunks::<4>().0, size, true);
    for pixel in small.as_chunks_mut::<4>().0 {
        pixel.swap(0, 2);
    }
    Some(Pixmap::from_rgba(width, height, small))
}

#[ffi_export]
pub fn loom_image_blur(
    id: u32,
    time: f64,
    x: f32,
    y: f32,
    w: f32,
    h: f32,
    ix: f32,
    iy: f32,
    iw: f32,
    ih: f32,
    vx: f32,
    vy: f32,
    vw: f32,
    vh: f32,
    a: f32,
    b: f32,
    c: f32,
    d: f32,
    sigma: f32,
    tint: u32,
    opacity: f32,
) -> bool {
    let Some(shape) = blur::Shape::new([w, h], [ix - x, iy - y, iw, ih], sigma) else { return false };
    let look = (if tint & 0xff == 0 { 0 } else { tint }, (opacity.clamp(0., 1.) * 255.).round() as u8);
    let soft = STORE.with_borrow_mut(|s| {
        let index = id.wrapping_sub(1);
        let media = s.items.get_mut(index as usize)?;
        if media.handle == 0 && media.pixels.is_none() {
            return None;
        }
        media.softens = true;
        let tick = playback_tick(time, media.duration);
        if media.needs(tick) {
            media.wanted = Some(tick);
            submit(Job::Frame(s.generation, index, media.handle, tick, true));
        }
        if media.awaits_reduced(s.generation, index) { None } else { media.soften(shape, look) }
    });
    let Some(data) = soft else { return false };
    let reach = blur::REACH * sigma;
    let image = rect(x - reach, y - reach, w + 2. * reach, h + 2. * reach);
    stage::image(Draw { bounds: rect(vx, vy, vw, vh), image, radii: corners(a, b, c, d), data });
    true
}

#[cfg(test)]
mod tests {
    use super::super::{loom_image_paint, open_path, reset, tests::{exclusive, wait_until}};
    use super::*;
    use loom_media::{loom_media_close, loom_media_open_path};

    fn soften_one(pixels: Vec<u8>, shared: bool) -> Vec<u8> {
        let mut pixels = Pixmap::from_rgba(1, 1, pixels);
        if shared {
            pixels.neutral().unwrap();
        }
        let mut media = Media { pixels: Some(pixels), ..Media::default() };
        let shape = blur::Shape::new([100., 100.], [0., 0., 100., 100.], 10.).unwrap();
        let image = media.soften(shape, (0, 255)).unwrap();
        let middle = image.as_bytes(0).unwrap().len() / 8 + image.size(0).width.0 as usize / 2;
        image.as_bytes(0).unwrap().as_chunks::<4>().0[middle].to_vec()
    }

    #[test]
    fn a_blur_keeps_channels_and_alpha_from_both_kinds_of_pixels() {
        for shared in [false, true] {
            assert_eq!(soften_one(vec![200, 100, 50, 255], shared), [50, 100, 200, 255]);
            let faded = soften_one(vec![100, 50, 25, 128], shared);
            for (found, expected) in faded.iter().zip([25_u8, 50, 100, 128]) {
                assert!(found.abs_diff(expected) <= 2, "{faded:?}");
            }
        }
    }

    #[test]
    fn blurred_copies_are_reused_and_dropped_when_unused() {
        let mut media = Media { pixels: Some(Pixmap::from_rgba(1, 1, vec![200, 100, 50, 255])), ..Media::default() };
        let shape = |sigma| blur::Shape::new([100., 100.], [0., 0., 100., 100.], sigma).unwrap();
        let mut retired = Vec::new();
        let (large, small) = (media.soften(shape(10.), (0, 255)).unwrap(), media.soften(shape(5.), (0, 255)).unwrap());
        media.retire_soft(&mut retired);
        assert!(retired.is_empty());
        assert!(Arc::ptr_eq(&large, &media.soften(shape(10.), (0, 255)).unwrap()));
        assert!(Arc::ptr_eq(&small, &media.soften(shape(5.), (0, 255)).unwrap()));
        let faded = media.soften(shape(5.), (0, 100)).unwrap();
        assert!(!Arc::ptr_eq(&small, &faded));
        assert_eq!(media.soft.len(), 2);
        media.retire_soft(&mut retired);
        assert!(Arc::ptr_eq(&faded, &media.soften(shape(5.), (0, 100)).unwrap()));
        media.retire_soft(&mut retired);
        assert_eq!((media.soft.len(), retired.len()), (1, 2));
        media.tick = 1;
        assert!(!Arc::ptr_eq(&faded, &media.soften(shape(5.), (0, 100)).unwrap()));
        media.retire_soft(&mut retired);
        media.retire_soft(&mut retired);
        assert!(media.soft.is_empty() && retired.len() == 4);
    }

    #[test]
    #[cfg(feature = "capture")]
    fn a_large_picture_is_blurred_from_a_copy_the_worker_reduces() {
        let _guard = exclusive();
        reset();
        let bytes: Vec<u8> = (0..700 * 40).flat_map(|i| if i % 700 < 350 { [200, 100, 50, 255] } else { [0, 0, 80, 255] }).collect();
        let path = std::env::temp_dir().join(format!("loom-blur-{}.png", std::process::id()));
        image::save_buffer(&path, &bytes, 700, 40, image::ColorType::Rgba8).unwrap();
        let handle = loom_media_open_path(path.to_string_lossy().as_bytes().into());
        let small = decoded(handle, 0., true).unwrap().reduced.unwrap();
        loom_media_close(handle);
        assert_eq!((small.width, small.height), (512, 29));
        let PixmapData::Rgba(pixels) = &small.data else { panic!("reduced pixels") };
        assert_eq!((&pixels[..4], &pixels[511 * 4..512 * 4]), (&[200, 100, 50, 255][..], &[0, 0, 80, 255][..]));

        let id = open_path(&path.to_string_lossy());
        let sharp = || loom_image_paint(id, 0., 0., 0., 70., 4., 0., 0., 70., 4., 0., 0., 0., 0., 0, 1.);
        let soft = || loom_image_blur(id, 0., 0., 0., 70., 4., 0., 0., 70., 4., 0., 0., 70., 4., 0., 0., 0., 0., 4., 0, 1.);
        wait_until(sharp);
        let tick = STORE.with_borrow(|s| s.items[0].tick);
        assert!(!soft() && sharp());
        STORE.with_borrow(|s| assert!(s.items[0].reducing && s.items[0].wanted.is_none() && s.items[0].soft.is_empty()));
        wait_until(soft);
        STORE.with_borrow(|s| {
            let media = &s.items[0];
            assert_eq!((media.soft.len(), media.tick, media.reducing), (1, tick, false));
            let Some(PixmapData::Rgba(found)) = media.reduced.as_ref().map(|r| &r.data) else { panic!("reduced pixels") };
            assert_eq!(found, pixels);
        });
        reset();
        stage::reset();
        let _ = std::fs::remove_file(path);
    }

    #[test]
    fn retire_soft_preserves_order_and_capacity_without_reallocating() {
        let mut media = Media { pixels: Some(Pixmap::from_rgba(1, 1, vec![200, 100, 50, 255])), ..Media::default() };
        let shape = blur::Shape::new([100., 100.], [0., 0., 100., 100.], 10.).unwrap();
        let mut retired = Vec::new();
        let a = media.soften(shape, (0, 100)).unwrap();
        let b = media.soften(shape, (0, 150)).unwrap();
        let c = media.soften(shape, (0, 200)).unwrap();
        let d = media.soften(shape, (0, 255)).unwrap();
        let (ptr, cap) = (media.soft[0].images.as_ptr(), media.soft[0].images.capacity());
        media.soft[0].images[1].used = false;
        media.retire_soft(&mut retired);
        assert_eq!(media.soft[0].images.as_ptr(), ptr);
        assert_eq!(media.soft[0].images.capacity(), cap);
        assert_eq!(retired.len(), 1);
        assert!(Arc::ptr_eq(&retired[0], &b));
        let kept: Vec<_> = media.soft[0].images.iter().map(|known| known.image.clone()).collect();
        assert_eq!(kept.len(), 3);
        assert!(Arc::ptr_eq(&kept[0], &a));
        assert!(Arc::ptr_eq(&kept[1], &c));
        assert!(Arc::ptr_eq(&kept[2], &d));
        for _ in 0..8 {
            for known in &mut media.soft[0].images {
                known.used = true;
            }
            media.retire_soft(&mut retired);
            assert_eq!(media.soft[0].images.as_ptr(), ptr);
            assert_eq!(media.soft[0].images.capacity(), cap);
            assert_eq!(retired.len(), 1);
        }
    }
}
