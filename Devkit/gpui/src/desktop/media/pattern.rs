use super::super::{
    blend::{Blend, Pattern},
    glass::loom_glass_supported,
    stage::{self, corners, rect},
};
use super::{Job, Media, Pixmap, PixmapData, STORE, submit};
use gpui::{EffectContents, EffectFormat, EffectImage, EffectTexture};
use safer_ffi::prelude::*;
use std::rc::Rc;

const MAX_SIDE: u32 = 8192;
const MAX_COLUMNS: u32 = 256;

pub(super) struct Texture {
    tick: i64,
    image: Rc<EffectImage>,
    painted: bool,
}

fn upload(pixels: &Pixmap) -> Option<Rc<EffectImage>> {
    if pixels.width.max(pixels.height) > MAX_SIDE {
        return None;
    }
    let bytes = match &pixels.data {
        PixmapData::Rgba(bytes) => bytes.clone(),
        PixmapData::Shared { image, .. } => {
            let mut bytes = image.as_bytes(0)?.to_vec();
            for pixel in bytes.as_chunks_mut::<4>().0 {
                let [b, g, r, a] = *pixel;
                let faded = |v: u8| ((u16::from(v) * u16::from(a) + 127) / 255) as u8;
                *pixel = [faded(r), faded(g), faded(b), a];
            }
            bytes
        }
    };
    let texture = EffectTexture { size: [pixels.width, pixels.height], format: EffectFormat::Rgba8Unorm, mip_levels: 1 };
    Some(Rc::new(EffectImage { texture, contents: EffectContents::Pixels(bytes) }))
}

impl Media {
    fn texture(&mut self) -> Option<Rc<EffectImage>> {
        let tick = self.tick;
        if self.texture.as_ref().is_none_or(|texture| texture.tick != tick) {
            let image = upload(self.pixels.as_ref()?)?;
            self.texture = Some(Texture { tick, image, painted: false });
        }
        let texture = self.texture.as_mut()?;
        texture.painted = true;
        Some(Rc::clone(&texture.image))
    }

    pub(super) fn retire_texture(&mut self) {
        if self.texture.as_mut().is_some_and(|texture| !std::mem::take(&mut texture.painted)) {
            self.texture = None;
        }
    }
}

#[ffi_export]
pub fn loom_pattern_paint(
    id: u32,
    mode: u32,
    linear: bool,
    x: f32,
    y: f32,
    w: f32,
    h: f32,
    tx: f32,
    ty: f32,
    tw: f32,
    th: f32,
    columns: u32,
    a: f32,
    b: f32,
    c: f32,
    d: f32,
    opacity: f32,
) -> bool {
    let Some(blend) = Blend::new(mode, linear).filter(|_| loom_glass_supported() && tw > 0. && th > 0.) else { return false };
    let picture = STORE.with_borrow_mut(|s| {
        let index = id.wrapping_sub(1);
        let media = s.items.get_mut(index as usize)?;
        if media.handle == 0 {
            return None;
        }
        if media.wanted.is_none() && !media.failed && media.pixels.is_none() {
            media.wanted = Some(0);
            submit(Job::Frame(s.generation, index, media.handle, 0, media.softens));
        }
        media.painted = true;
        media.idle = 0;
        media.texture()
    });
    let Some(picture) = picture else { return false };
    stage::pattern(Pattern {
        blend,
        bounds: rect(x, y, w, h),
        radii: corners(a, b, c, d),
        tile: rect(tx, ty, tw, th),
        columns: columns.clamp(1, MAX_COLUMNS),
        opacity: if opacity.is_finite() { opacity.clamp(0., 1.) } else { 0. },
        picture,
    });
    true
}

#[cfg(test)]
mod tests {
    use super::super::tests::exclusive;
    use super::*;

    fn bytes(image: &EffectImage) -> &[u8] {
        match &image.contents {
            EffectContents::Pixels(bytes) => bytes,
            EffectContents::Steps { .. } => unreachable!(),
        }
    }

    #[test]
    fn both_kinds_of_pixels_upload_the_same_texture() {
        let _guard = exclusive();
        let source = vec![100, 50, 0, 128, 0, 0, 0, 0, 10, 20, 30, 255, 0, 0, 0, 255];
        let mut shared = Pixmap::from_rgba(2, 2, source.clone());
        shared.neutral().unwrap();
        let uploaded = upload(&shared).unwrap();
        assert_eq!(uploaded.texture.size, [2, 2]);
        for (found, expected) in bytes(&uploaded).iter().zip(&source) {
            assert!(found.abs_diff(*expected) <= 1, "{:?}", bytes(&uploaded));
        }
        assert_eq!(bytes(&upload(&Pixmap::from_rgba(2, 2, source.clone())).unwrap()), source);
    }

    #[test]
    fn a_texture_is_kept_while_it_is_painted_and_replaced_with_its_frame() {
        let _guard = exclusive();
        let mut media = Media { pixels: Some(Pixmap::from_rgba(1, 1, vec![0, 0, 0, 255])), ..Media::default() };
        let first = media.texture().unwrap();
        media.retire_texture();
        assert!(Rc::ptr_eq(&first, &media.texture().unwrap()));
        media.tick = 3;
        assert!(!Rc::ptr_eq(&first, &media.texture().unwrap()));
        media.retire_texture();
        media.retire_texture();
        assert!(media.texture.is_none());
        assert!(Media::default().texture().is_none());
    }
}
