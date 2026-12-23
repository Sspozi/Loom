use super::{Job, LottieImage, Media, Pixmap, STORE, submit};
use safer_ffi::prelude::*;

fn copy_premultiplied(pixels: &Pixmap, out: &mut [u8]) -> bool {
    if out.is_empty() || out.len() != crate::budget::pixmap_bytes(pixels.width, pixels.height) {
        return false;
    }
    let bytes = pixels.bytes();
    if bytes.len() != out.len() {
        return false;
    }
    out.copy_from_slice(bytes);
    true
}

#[ffi_export]
pub fn loom_image_read(id: u32, mut bgra: c_slice::Mut<'_, u8>) -> bool {
    STORE.with_borrow_mut(|s| {
        let index = id.wrapping_sub(1);
        let Some(media) = s.items.get_mut(index as usize) else { return false };
        if let Some(pixels) = &media.pixels {
            return copy_premultiplied(pixels, &mut bgra);
        }
        if media.handle != 0 && media.wanted.is_none() && !media.failed {
            media.wanted = Some(0);
            submit(Job::Frame(media.request(s.generation, index), media.handle, 0, media.softens));
        }
        false
    })
}

fn image_from_bgra(bgra: &[u8], width: u32) -> Option<Media> {
    let row = width as usize * 4;
    if row == 0 || bgra.is_empty() || !bgra.len().is_multiple_of(row) {
        return None;
    }
    let height = u32::try_from(bgra.len() / row).ok()?;
    let pixels = Pixmap::from_bgra(width, height, bgra.to_vec())?;
    Some(Media { size: (width, height), pixels: Some(pixels), ..Media::default() })
}

#[ffi_export]
pub fn loom_image_from(bgra: c_slice::Ref<'_, u8>, width: u32) -> u32 {
    let Some(media) = image_from_bgra(&bgra, width) else { return 0 };
    STORE.with_borrow_mut(|s| {
        s.items.push(media);
        s.items.len() as u32
    })
}

#[ffi_export]
pub fn loom_image_lottie_sample(image: LottieImage, bgra: c_slice::Ref<'_, u8>, width: u32) -> u32 {
    if image.ticket == 0 { return 0; }
    STORE.with_borrow_mut(|s| {
        let index = image.id.wrapping_sub(1);
        if !s.items.get(index as usize).is_some_and(|media| media.ticket == image.ticket) { return 0; }
        let Some(mut media) = image_from_bgra(&bgra, width) else { return 0 };
        media.ticket = image.ticket;
        let sample = s.place(media);
        s.samples.entry(index).or_default().push(sample);
        sample + 1
    })
}

#[cfg(test)]
mod tests {
    use super::super::{loom_image_height, loom_image_paint, loom_image_state, loom_image_width, open_path, reset, tests::{exclusive, wait_until}};
    use super::*;
    use crate::desktop::stage;

    const PIXELS: [u8; 16] = [50, 100, 200, 255, 20, 40, 80, 128, 0, 0, 0, 0, 1, 2, 3, 255];

    fn read(id: u32, len: usize) -> Option<Vec<u8>> {
        let mut out = vec![0; len];
        loom_image_read(id, out.as_mut_slice().into()).then_some(out)
    }

    #[test]
    fn a_picture_from_pixels_is_read_back_before_and_after_it_is_painted() {
        let _guard = exclusive();
        reset();
        let id = loom_image_from((&PIXELS[..]).into(), 2);
        assert_eq!((loom_image_state(id), loom_image_width(id), loom_image_height(id)), (1, 2, 2));
        assert_eq!(read(id, 16).unwrap(), PIXELS);
        assert!(loom_image_paint(id, 3., 0., 0., 2., 2., 0., 0., 2., 2., 0., 0., 0., 0., 0, 1.));
        assert_eq!(read(id, 16).unwrap(), PIXELS);
        reset();
        stage::reset();
    }

    #[test]
    fn wrong_sizes_and_unknown_pictures_are_refused() {
        let _guard = exclusive();
        reset();
        assert_eq!([loom_image_from((&PIXELS[..]).into(), 0), loom_image_from((&PIXELS[..]).into(), 3), loom_image_from((&PIXELS[..0]).into(), 2)], [0; 3]);
        let id = loom_image_from((&PIXELS[..]).into(), 4);
        assert!(read(id, 12).is_none() && read(id, 0).is_none() && read(id + 1, 16).is_none() && read(0, 16).is_none());
        reset();
    }

    #[test]
    fn reading_a_file_decodes_it_first() {
        let _guard = exclusive();
        reset();
        let path = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("../media/fixtures/sample.png");
        let id = open_path(&path.to_string_lossy());
        assert!(read(id, 16).is_none());
        wait_until(|| loom_image_state(id) == 1);
        let len = loom_image_width(id) as usize * loom_image_height(id) as usize * 4;
        wait_until(|| read(id, len).is_some());
        reset();
    }
}
