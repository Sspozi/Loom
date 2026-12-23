use super::{Media, Pixmap, STORE, swap_red_blue};
use safer_ffi::{prelude::*, slice};

pub const HANDLE: u64 = u64::MAX;
const MAX_SIDE: u32 = 2048;

fn hosted(items: &mut [Media], id: u32) -> Option<&mut Media> {
    items.get_mut(id.wrapping_sub(1) as usize).filter(|media| media.handle == HANDLE)
}

#[ffi_export]
pub fn loom_image_create() -> u32 {
    STORE.with_borrow_mut(|s| {
        let media = Media { handle: HANDLE, frames: 1, ..Media::default() };
        if let Some(index) = s.vacant.pop() {
            s.items[index as usize] = media;
            return index + 1;
        }
        s.items.push(media);
        s.items.len() as u32
    })
}

#[ffi_export]
pub fn loom_image_push(id: u32, width: u32, height: u32, rgba: Option<slice::Ref<'_, u8>>) -> bool {
    let Some(rgba) = rgba else { return false };
    let sides = 1..=MAX_SIDE;
    if !sides.contains(&width) || !sides.contains(&height) || rgba.len() != width as usize * height as usize * 4 {
        return false;
    }
    STORE.with_borrow_mut(|s| {
        let Some(media) = hosted(&mut s.items, id) else { return false };
        media.size = (width, height);
        media.pixels = Pixmap::from_bgra(width, height, swap_red_blue(&rgba));
        media.tick += 1;
        media.reduced = None;
        media.reducing = false;
        media.texture = None;
        media.used.clear();
        s.retired.extend(media.prepared.drain().map(|(_, image)| image));
        true
    })
}

#[ffi_export]
pub fn loom_image_close(id: u32) {
    STORE.with_borrow_mut(|s| {
        let Some(media) = hosted(&mut s.items, id) else { return };
        let mut media = std::mem::take(media);
        s.retired.extend(media.prepared.drain().map(|(_, image)| image));
        media.retire_soft(&mut s.retired);
        media.retire_soft(&mut s.retired);
        s.vacant.push(id - 1);
    });
}

#[cfg(test)]
mod tests {
    use super::{super::{loom_image_height, loom_image_state, loom_image_width, reset, tests::exclusive}, *};

    fn push(id: u32, width: u32, height: u32, rgba: &[u8]) -> bool {
        loom_image_push(id, width, height, Some(rgba.into()))
    }

    fn shown(id: u32) -> Option<Vec<u8>> {
        STORE.with_borrow_mut(|s| Some(s.items[id as usize - 1].pixels.as_ref()?.bytes().to_vec()))
    }

    #[test]
    fn host_frames_keep_premultiplied_channels_before_and_after_paint() {
        use super::super::{prepare, still::loom_image_read};
        let _guard = exclusive();
        reset();
        let id = loom_image_create();
        for count in [1, 3, 15, 16, 17, 127, 256] {
            let rgba: Vec<_> = (0..count).flat_map(|i| [i as u8, (i / 2) as u8, (i / 3) as u8, i as u8]).collect();
            let bgra: Vec<_> = (0..count).flat_map(|i| [(i / 3) as u8, (i / 2) as u8, i as u8, i as u8]).collect();
            assert!(push(id, count, 1, &rgba));
            let mut out = vec![0; rgba.len()];
            assert!(loom_image_read(id, out.as_mut_slice().into()));
            assert_eq!(out, bgra);
            STORE.with_borrow_mut(|s| {
                let pixels = s.items[id as usize - 1].pixels.as_ref().unwrap();
                let reference = Pixmap::from_rgba(count, 1, rgba).unwrap();
                for (tint, opacity) in [(0, 139), (0x78a9c8ac, 99), (0, 255), (0, 173)] {
                    let actual = prepare(pixels, tint, opacity).unwrap();
                    let expected = prepare(&reference, tint, opacity).unwrap();
                    assert_eq!(actual.as_bytes(0), expected.as_bytes(0));
                }
            });
            assert!(loom_image_read(id, out.as_mut_slice().into()));
            assert_eq!(out, bgra);
        }
        loom_image_close(id);
        reset();
    }

    #[test]
    fn a_host_picture_keeps_its_id_while_its_pixels_change() {
        let _guard = exclusive();
        reset();
        let id = loom_image_create();
        assert!(push(id, 1, 2, &[1, 2, 3, 255, 4, 5, 6, 255]));
        assert_eq!((loom_image_state(id), loom_image_width(id), loom_image_height(id)), (1, 1, 2));
        assert!(push(id, 2, 1, &[7, 8, 9, 255, 1, 1, 1, 255]));
        assert_eq!((loom_image_width(id), loom_image_height(id)), (2, 1));
        assert_eq!(shown(id).unwrap(), [9, 8, 7, 255, 1, 1, 1, 255]);
        STORE.with_borrow(|s| assert!(!s.items[0].needs(0)));
        reset();
    }

    #[test]
    fn a_closed_id_is_given_to_the_next_picture() {
        let _guard = exclusive();
        reset();
        let [first, second] = [0; 2].map(|_| loom_image_create());
        assert_ne!(first, second);
        assert!(push(first, 1, 1, &[0; 4]));
        loom_image_close(first);
        loom_image_close(first);
        assert!(!push(first, 1, 1, &[0; 4]));
        assert_eq!(loom_image_create(), first);
        assert!(shown(first).is_none());
        assert_eq!(loom_image_create(), 3);
        reset();
    }

    #[test]
    fn pixels_that_do_not_fill_the_size_are_refused() {
        let _guard = exclusive();
        reset();
        let id = loom_image_create();
        assert!(!push(id, 0, 1, &[]));
        assert!(!push(id, 2, 1, &[0; 4]));
        assert!(!push(id, MAX_SIDE + 1, 1, &[0; (MAX_SIDE as usize + 1) * 4]));
        assert!(!push(id + 1, 1, 1, &[0; 4]));
        reset();
    }
}
