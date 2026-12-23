use super::super::stage::{self, corners, rect};
use super::Draw;
use gpui::{BgraImage, ImageFrame, RenderImage};
use safer_ffi::prelude::*;
use std::{cell::RefCell, collections::HashMap, sync::Arc, time::Duration};

const MAX_BYTES: usize = 1 << 16;

type Key = (u32, u8, Vec<u8>);

struct Held {
    image: Arc<RenderImage>,
    painted: bool,
}

thread_local! {
    static HELD: RefCell<HashMap<Key, Held>> = RefCell::default();
}

pub fn reset() {
    HELD.with_borrow_mut(HashMap::clear);
}

pub fn sweep() -> Vec<Arc<RenderImage>> {
    HELD.with_borrow_mut(|held| {
        held.extract_if(|_, h| !std::mem::take(&mut h.painted)).map(|(_, h)| h.image).collect()
    })
}

fn image(width: u32, opacity: u8, bgra: &[u8]) -> Option<Arc<RenderImage>> {
    let row = width as usize * 4;
    if row == 0 || bgra.is_empty() || bgra.len() > MAX_BYTES || !bgra.len().is_multiple_of(row) {
        return None;
    }
    HELD.with_borrow_mut(|held| {
        let key = (width, opacity, bgra.to_vec());
        if let Some(h) = held.get_mut(&key) {
            h.painted = true;
            return Some(Arc::clone(&h.image));
        }
        let mut faded = bgra.to_vec();
        for pixel in faded.as_chunks_mut::<4>().0 {
            pixel[3] = (u16::from(pixel[3]) * u16::from(opacity) / 255) as u8;
        }
        let frame = BgraImage::from_bgra(width, (bgra.len() / row) as u32, faded).ok()?;
        let image = Arc::new(RenderImage::from_frames([ImageFrame { image: frame, delay: Duration::ZERO }]));
        held.insert(key, Held { image: Arc::clone(&image), painted: true });
        Some(image)
    })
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
        assert_eq!(HELD.with_borrow(HashMap::len), 0);
    }

    #[test]
    fn changing_pixels_every_frame_keeps_two_images_at_most() {
        let _guard = exclusive();
        reset();
        for step in 0..100 {
            sweep();
            image(1, 255, &[step, 0, 0, 255]).unwrap();
            assert!(HELD.with_borrow(HashMap::len) <= 2);
        }
        reset();
    }

    #[test]
    fn opacity_scales_alpha_and_keeps_the_colors() {
        let _guard = exclusive();
        reset();
        assert_eq!(image(1, 128, &[200, 100, 0, 255]).unwrap().as_bytes(0).unwrap(), &[200, 100, 0, 128]);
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
        assert_eq!(HELD.with_borrow(HashMap::len), 0);
    }
}
