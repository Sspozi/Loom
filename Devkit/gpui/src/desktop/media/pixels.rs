use super::super::stage::{self, corners, rect};
use super::Draw;
use gpui::{BgraImage, ImageFrame, RenderImage};
use safer_ffi::prelude::*;
use std::{cell::RefCell, collections::HashMap, sync::Arc, time::Duration};

const MAX_BYTES: usize = 1 << 16;

/// Fast multiply-rotate hash over 8-byte words for app-produced pixel buffers.
/// Bucket lookups always verify exact `(width, opacity, bgra)` equality.
fn hash_key(width: u32, opacity: u8, bgra: &[u8]) -> u64 {
    const K: u64 = 0x517c_c1b7_2722_0a95;
    let mut h = ((u64::from(width) << 8) | u64::from(opacity)).wrapping_mul(K);
    let (words, tail) = bgra.as_chunks::<8>();
    for word in words {
        h = (h.rotate_left(5) ^ u64::from_le_bytes(*word)).wrapping_mul(K);
    }
    let mut last = [0; 8];
    last[..tail.len()].copy_from_slice(tail);
    h = (h.rotate_left(5) ^ u64::from_le_bytes(last) ^ (bgra.len() as u64) << 56).wrapping_mul(K);
    h ^ (h >> 32)
}

struct Held {
    width: u32,
    opacity: u8,
    /// `None` when `opacity == 255`, since `image.as_bytes(0)` holds the exact input bytes.
    source: Option<Box<[u8]>>,
    image: Arc<RenderImage>,
    painted: bool,
}

impl Held {
    fn matches(&self, width: u32, opacity: u8, bgra: &[u8]) -> bool {
        self.width == width
            && self.opacity == opacity
            && match &self.source {
                Some(source) => &**source == bgra,
                None => self.image.as_bytes(0) == Some(bgra),
            }
    }
}

#[derive(Default)]
struct Cache {
    buckets: HashMap<u64, Vec<Held>>,
}

impl Cache {
    fn clear(&mut self) {
        self.buckets.clear();
    }

    fn sweep(&mut self) -> Vec<Arc<RenderImage>> {
        let mut retired = Vec::new();
        self.buckets.retain(|_, bucket| {
            bucket.retain_mut(|entry| {
                if std::mem::take(&mut entry.painted) {
                    true
                } else {
                    retired.push(Arc::clone(&entry.image));
                    false
                }
            });
            !bucket.is_empty()
        });
        retired
    }

    fn get_or_insert(&mut self, width: u32, opacity: u8, bgra: &[u8]) -> Option<Arc<RenderImage>> {
        let hash = hash_key(width, opacity, bgra);
        if let Some(bucket) = self.buckets.get_mut(&hash)
            && let Some(entry) = bucket.iter_mut().find(|entry| entry.matches(width, opacity, bgra))
        {
            entry.painted = true;
            return Some(Arc::clone(&entry.image));
        }
        let row = width as usize * 4;
        let (source, pixels) = if opacity == 255 {
            (None, bgra.to_vec())
        } else {
            let mut faded = bgra.to_vec();
            for pixel in faded.as_chunks_mut::<4>().0 {
                pixel[3] = (u16::from(pixel[3]) * u16::from(opacity) / 255) as u8;
            }
            (Some(Box::<[u8]>::from(bgra)), faded)
        };
        let frame = BgraImage::from_bgra(width, (bgra.len() / row) as u32, pixels).ok()?;
        let image = Arc::new(RenderImage::from_frames([ImageFrame { image: frame, delay: Duration::ZERO }]));
        self.buckets
            .entry(hash)
            .or_default()
            .push(Held { width, opacity, source, image: Arc::clone(&image), painted: true });
        Some(image)
    }

    #[cfg(test)]
    fn len(&self) -> usize {
        self.buckets.values().map(Vec::len).sum()
    }
}

thread_local! {
    static HELD: RefCell<Cache> = RefCell::default();
}

pub fn reset() {
    HELD.with_borrow_mut(Cache::clear);
}

pub fn sweep() -> Vec<Arc<RenderImage>> {
    HELD.with_borrow_mut(Cache::sweep)
}

fn image(width: u32, opacity: u8, bgra: &[u8]) -> Option<Arc<RenderImage>> {
    let row = width as usize * 4;
    if row == 0 || bgra.is_empty() || bgra.len() > MAX_BYTES || !bgra.len().is_multiple_of(row) {
        return None;
    }
    HELD.with_borrow_mut(|held| held.get_or_insert(width, opacity, bgra))
}

#[ffi_export]
pub fn loom_pixels_paint(
    bgra: c_slice::Ref<'_, u8>,
    width: u32,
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
    let Some(data) = image(width, (opacity.clamp(0., 1.) * 255.).round() as u8, bgra.as_slice()) else { return false };
    stage::image(Draw { bounds: rect(x, y, w, h), image: rect(ix, iy, iw, ih), radii: corners(a, b, c, d), data });
    true
}

#[cfg(test)]
mod tests {
    use super::{super::tests::exclusive, *};

    #[test]
    fn equal_pixels_share_one_image_until_a_frame_without_them() {
        let _guard = exclusive();
        reset();
        let bgra = [10, 20, 30, 255, 40, 50, 60, 255];
        let first = image(2, 255, &bgra).unwrap();
        assert!(Arc::ptr_eq(&first, &image(2, 255, &bgra).unwrap()));
        assert_eq!(first.as_bytes(0).unwrap(), &bgra);
        assert!(sweep().is_empty());
        assert!(Arc::ptr_eq(&first, &image(2, 255, &bgra).unwrap()));
        assert!(sweep().is_empty());
        let retired = sweep();
        assert_eq!(retired.len(), 1);
        assert!(Arc::ptr_eq(&first, &retired[0]));
        assert_eq!(HELD.with_borrow(Cache::len), 0);
    }

    #[test]
    fn changing_pixels_every_frame_keeps_two_images_at_most() {
        let _guard = exclusive();
        reset();
        for step in 0..100 {
            sweep();
            image(1, 255, &[step, 0, 0, 255]).unwrap();
            assert!(HELD.with_borrow(Cache::len) <= 2);
        }
        reset();
    }

    #[test]
    fn opacity_scales_alpha_and_keeps_the_colors() {
        let _guard = exclusive();
        reset();
        assert_eq!(image(1, 128, &[200, 100, 0, 255]).unwrap().as_bytes(0).unwrap(), &[200, 100, 0, 128]);
        assert_eq!(image(1, 128, &[200, 100, 0, 255]).unwrap().as_bytes(0).unwrap(), &[200, 100, 0, 128]);
        reset();
    }

    #[test]
    fn opaque_entries_reuse_image_bytes_and_buckets_distinguish_entries() {
        let _guard = exclusive();
        reset();
        let first_bgra = [1, 2, 3, 255];
        let second_bgra = [4, 5, 6, 255];
        let opaque = image(1, 255, &first_bgra).unwrap();
        let faded = image(1, 128, &first_bgra).unwrap();
        HELD.with_borrow(|cache| {
            let entries: Vec<_> = cache.buckets.values().flatten().collect();
            assert_eq!(entries.len(), 2);
            assert!(entries.iter().any(|entry| entry.opacity == 255 && entry.source.is_none()));
            assert!(entries.iter().any(|entry| entry.opacity == 128 && entry.source.as_deref() == Some(&first_bgra[..])));
        });
        assert!(Arc::ptr_eq(&opaque, &image(1, 255, &first_bgra).unwrap()));
        assert!(Arc::ptr_eq(&faded, &image(1, 128, &first_bgra).unwrap()));

        // Force two entries into the same bucket to confirm exact matching and partial sweep.
        HELD.with_borrow_mut(|cache| {
            let hash = hash_key(1, 255, &first_bgra);
            let other = BgraImage::from_bgra(1, 1, second_bgra.to_vec()).unwrap();
            let other_image = Arc::new(RenderImage::from_frames([ImageFrame { image: other, delay: Duration::ZERO }]));
            cache.buckets.entry(hash).or_default().push(Held {
                width: 1,
                opacity: 255,
                source: None,
                image: other_image,
                painted: false,
            });
            assert_eq!(cache.buckets[&hash].len(), 2);
            let retired = cache.sweep();
            assert_eq!(retired.len(), 1);
            assert_eq!(retired[0].as_bytes(0), Some(&second_bgra[..]));
            assert_eq!(cache.buckets[&hash].len(), 1);
            assert!(cache.buckets[&hash][0].matches(1, 255, &first_bgra));
        });
        reset();
    }

    #[test]
    fn a_size_that_does_not_match_the_bytes_is_refused() {
        let _guard = exclusive();
        reset();
        assert!(image(0, 255, &[0; 4]).is_none());
        assert!(image(1, 255, &[]).is_none());
        assert!(image(2, 255, &[0; 12]).is_none());
        assert!(image(128, 255, &vec![0; MAX_BYTES + 512]).is_none());
        assert_eq!(HELD.with_borrow(Cache::len), 0);
    }
}
