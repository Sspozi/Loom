use super::{stage, text};
use gpui::{
    BackdropEffect, Font, FontWeight, Hsla, RenderGlyphParams, SUBPIXEL_VARIANTS_X, SharedString,
    TextRun, WindowTextSystem, black, font, point, px, white,
};
use safer_ffi::prelude::*;
use std::{
    borrow::Cow,
    cell::{Cell, RefCell},
    collections::{HashMap, VecDeque},
    rc::{Rc, Weak},
};

const MAX_LABEL: usize = 1 << 10;
const MAX_MASK_SIDE: i64 = 4096;
const MAX_PROGRAMS: usize = 32;
const MAX_PROGRAM_BYTES: usize = 4 << 20;
const MAX_MASK_SCRATCH: usize = 64 * 1024;
const MAX_GLYPH_SCRATCH: usize = 64;
const MAX_CACHED_GLYPHS: usize = 256;
const MAX_CACHED_GLYPH_BYTES: usize = 256 * 1024;

pub struct Glass {
    program: Rc<[u8]>,
    pub effect: Rc<BackdropEffect>,
}

impl PartialEq for Glass {
    fn eq(&self, other: &Self) -> bool {
        Rc::ptr_eq(&self.effect, &other.effect) || self.program == other.program
    }
}

struct CachedProgram {
    hash: u64,
    used: u64,
    program: Rc<[u8]>,
    effect: Rc<BackdropEffect>,
}

#[derive(Default)]
struct ProgramCache {
    entries: Vec<CachedProgram>,
    bytes: usize,
    tick: u64,
}

fn mix(state: u64, word: u64) -> u64 {
    (state ^ word)
        .wrapping_mul(0x9e37_79b9_7f4a_7c15)
        .rotate_left(27)
}

fn hash_program(bytes: &[u8]) -> u64 {
    let len = bytes.len();
    let mut h = mix(0x243f_6a88_85a3_08d3, len as u64);
    if len < 8 {
        let mut tail = [0u8; 8];
        tail[..len].copy_from_slice(bytes);
        return mix(h, u64::from_le_bytes(tail));
    }
    let last = len - 8;
    for slot in 0..8usize {
        let at = (last * slot) / 7;
        let word = u64::from_le_bytes(bytes[at..at + 8].try_into().unwrap_or_default());
        h = mix(h, word);
    }
    h
}

impl ProgramCache {
    fn resolve(&mut self, program: &[u8]) -> Option<Glass> {
        let hash = hash_program(program);
        if let Some(entry) = self
            .entries
            .iter_mut()
            .find(|entry| entry.hash == hash && &*entry.program == program)
        {
            self.tick += 1;
            entry.used = self.tick;
            return Some(Glass {
                program: entry.program.clone(),
                effect: entry.effect.clone(),
            });
        }
        let effect = Rc::new(crate::glass::decode(program)?);
        let program: Rc<[u8]> = Rc::from(program);
        let cost = program.len();
        if cost <= MAX_PROGRAM_BYTES {
            while (self.entries.len() >= MAX_PROGRAMS || self.bytes + cost > MAX_PROGRAM_BYTES)
                && !self.entries.is_empty()
            {
                let Some(oldest) = self
                    .entries
                    .iter()
                    .enumerate()
                    .min_by_key(|(_, entry)| entry.used)
                    .map(|(index, _)| index)
                else {
                    break;
                };
                let removed = self.entries.swap_remove(oldest);
                self.bytes -= removed.program.len();
            }
            self.tick += 1;
            self.bytes += cost;
            self.entries.push(CachedProgram {
                hash,
                used: self.tick,
                program: program.clone(),
                effect: effect.clone(),
            });
        }
        Some(Glass { program, effect })
    }
}

#[derive(Clone)]
struct GlyphCoverage {
    origin: [i64; 2],
    size: [i64; 2],
    coverage: Rc<[u8]>,
}

type GlyphKey = (RenderGlyphParams, bool);

#[derive(Clone)]
struct CachedGlyph {
    used: u64,
    glyph: Option<GlyphCoverage>,
}

#[derive(Default)]
struct LabelScratch {
    system: Weak<WindowTextSystem>,
    family: Option<SharedString>,
    glyph_cache: HashMap<GlyphKey, CachedGlyph>,
    glyph_order: VecDeque<(u64, GlyphKey)>,
    glyph_bytes: usize,
    glyph_tick: u64,
    glyphs: Vec<Glyph>,
    mask: Vec<u8>,
}

impl LabelScratch {
    fn bind_system(&mut self, system: &Rc<WindowTextSystem>) {
        let same = self
            .system
            .upgrade()
            .is_some_and(|known| Rc::ptr_eq(&known, system));
        if !same {
            self.glyph_cache.clear();
            self.glyph_order.clear();
            self.glyph_bytes = 0;
            self.glyph_tick = 0;
            self.system = Rc::downgrade(system);
        }
    }

    fn compact_glyph_order(&mut self) {
        if self.glyph_order.len() <= MAX_CACHED_GLYPHS * 4 {
            return;
        }
        let cache = &self.glyph_cache;
        self.glyph_order
            .retain(|(used, key)| cache.get(key).is_some_and(|entry| entry.used == *used));
    }

    fn shared_family(&mut self, family: &str) -> SharedString {
        if let Some(cached) = &self.family
            && cached.as_ref() == family
        {
            return cached.clone();
        }
        let shared = SharedString::from(family);
        self.family = Some(shared.clone());
        shared
    }

    fn resolve_glyph(
        &mut self,
        system: &WindowTextSystem,
        params: RenderGlyphParams,
        light: bool,
        color: Hsla,
    ) -> Option<GlyphCoverage> {
        let key = (params, light);
        if let Some(cached) = self.glyph_cache.get_mut(&key) {
            self.glyph_tick += 1;
            cached.used = self.glyph_tick;
            let result = cached.glyph.clone();
            self.glyph_order.push_back((self.glyph_tick, key));
            self.compact_glyph_order();
            return result;
        }
        let decoded = system
            .glyph_coverage(&key.0, color)
            .ok()
            .and_then(|(bounds, coverage)| {
                let size = [bounds.size.width.0, bounds.size.height.0].map(i64::from);
                (size[0] > 0 && size[1] > 0 && coverage.len() as i64 == size[0] * size[1]).then(
                    || GlyphCoverage {
                        origin: [i64::from(bounds.origin.x.0), i64::from(bounds.origin.y.0)],
                        size,
                        coverage: coverage.into(),
                    },
                )
            });
        let cost = decoded.as_ref().map_or(0, |g| g.coverage.len());
        if cost <= MAX_CACHED_GLYPH_BYTES {
            while (self.glyph_cache.len() >= MAX_CACHED_GLYPHS
                || self.glyph_bytes + cost > MAX_CACHED_GLYPH_BYTES)
                && !self.glyph_cache.is_empty()
            {
                let Some((used, oldest)) = self.glyph_order.pop_front() else {
                    break;
                };
                if !self
                    .glyph_cache
                    .get(&oldest)
                    .is_some_and(|entry| entry.used == used)
                {
                    continue;
                }
                if let Some(removed) = self.glyph_cache.remove(&oldest)
                    && let Some(glyph) = removed.glyph
                {
                    self.glyph_bytes -= glyph.coverage.len();
                }
            }
            self.glyph_tick += 1;
            self.glyph_bytes += cost;
            self.glyph_order.push_back((self.glyph_tick, key.clone()));
            self.glyph_cache.insert(
                key,
                CachedGlyph {
                    used: self.glyph_tick,
                    glyph: decoded.clone(),
                },
            );
            self.compact_glyph_order();
        }
        decoded
    }
}

thread_local! {
    static WINDOW_EFFECTS: Cell<Option<bool>> = const { Cell::new(None) };
    static PROGRAMS: RefCell<ProgramCache> = RefCell::default();
    static SCRATCH: RefCell<LabelScratch> = RefCell::default();
}

pub fn reset() {
    crate::glass::reset();
    WINDOW_EFFECTS.set(None);
    PROGRAMS.with_borrow_mut(|cache| *cache = ProgramCache::default());
    SCRATCH.with_borrow_mut(|scratch| *scratch = LabelScratch::default());
}

#[ffi_export]
pub fn loom_glass(program: c_slice::Ref<'_, u8>) -> bool {
    let Some(glass) = PROGRAMS.with_borrow_mut(|cache| cache.resolve(&program)) else {
        eprintln!("Loom glass: rejected a program of {} bytes", program.len());
        return false;
    };
    stage::glass(glass);
    true
}

pub fn set_window_effects(supported: bool) {
    WINDOW_EFFECTS.set(Some(supported));
}

#[ffi_export]
pub fn loom_glass_supported() -> bool {
    WINDOW_EFFECTS
        .get()
        .unwrap_or(cfg!(not(target_os = "windows")))
}

#[derive_ReprC]
#[repr(C)]
#[derive(Clone, Copy, Default, Debug, PartialEq)]
pub struct LoomLabelMask {
    pub x: i32,
    pub y: i32,
    pub width: u32,
    pub height: u32,
    pub advance: f32,
}

struct Glyph {
    origin: [i64; 2],
    size: [i64; 2],
    coverage: Rc<[u8]>,
}

struct Label<'a> {
    text: &'a str,
    face: Font,
    size: f32,
    scale: f32,
    origin: [f32; 2],
    light: bool,
}

fn clean_line(text: &str) -> Cow<'_, str> {
    if text.bytes().any(|b| matches!(b, b'\n' | b'\r')) {
        Cow::Owned(text.replace(['\n', '\r'], " "))
    } else {
        Cow::Borrowed(text)
    }
}

fn reset_mask_buffer(mask: &mut Vec<u8>, needed: usize) {
    mask.clear();
    if mask.capacity() > MAX_MASK_SCRATCH && needed <= mask.capacity() / 4 {
        mask.shrink_to(needed);
    }
}

fn compose_into(glyphs: &[Glyph], mask: &mut Vec<u8>) -> Option<([i64; 2], [i64; 2])> {
    let low = [0, 1].map(|axis| glyphs.iter().map(|glyph| glyph.origin[axis]).min());
    let high = [0, 1].map(|axis| {
        glyphs
            .iter()
            .map(|glyph| glyph.origin[axis] + glyph.size[axis])
            .max()
    });
    let (Some(low_x), Some(low_y), Some(high_x), Some(high_y)) =
        (low[0], low[1], high[0], high[1])
    else {
        reset_mask_buffer(mask, 0);
        return None;
    };
    let low = [low_x, low_y];
    let extent = [high_x - low[0], high_y - low[1]];
    if extent.iter().any(|side| *side > MAX_MASK_SIDE) {
        reset_mask_buffer(mask, 0);
        return None;
    }
    let [width, height] = extent;
    let needed = (width * height) as usize;
    reset_mask_buffer(mask, needed);
    mask.resize(needed, 0);
    for glyph in glyphs {
        for (row, source) in glyph
            .coverage
            .chunks_exact(glyph.size[0] as usize)
            .enumerate()
        {
            let start = ((glyph.origin[1] - low[1] + row as i64) * width + glyph.origin[0] - low[0])
                as usize;
            for (under, &over) in mask[start..].iter_mut().zip(source) {
                let [a, b] = [u32::from(over), u32::from(*under)];
                *under = (a + (b * (255 - a) + 127) / 255) as u8;
            }
        }
    }
    Some((low, extent))
}

#[cfg(test)]
fn compose(glyphs: &[Glyph]) -> Option<([i64; 2], [i64; 2], Vec<u8>)> {
    let mut mask = Vec::new();
    let (low, extent) = compose_into(glyphs, &mut mask)?;
    Some((low, extent, mask))
}

fn rasterize(system: &WindowTextSystem, label: Label, scratch: &mut LabelScratch) -> LoomLabelMask {
    let line = clean_line(label.text);
    let color: Hsla = if label.light { white() } else { black() };
    let run = TextRun {
        len: line.len(),
        font: label.face,
        color,
        background_color: None,
        underline: None,
        strikethrough: None,
    };
    let shaped = system.layout_line(line, px(label.size), &[run], None);
    let advance = f32::from(shaped.width);
    let variants = f32::from(SUBPIXEL_VARIANTS_X);
    scratch.glyphs.clear();
    for run in &shaped.runs {
        for glyph in run.glyphs.iter() {
            let x = ((label.origin[0] + f32::from(glyph.position.x)) * label.scale * variants)
                .round()
                / variants;
            let y = ((label.origin[1] + f32::from(glyph.position.y)) * label.scale).round();
            let params = RenderGlyphParams {
                font_id: run.font_id,
                glyph_id: glyph.id,
                font_size: shaped.font_size,
                subpixel_variant: point(((x - x.floor()) * variants) as u8, 0),
                scale_factor: label.scale,
                is_emoji: false,
                subpixel_rendering: false,
                dilation: 0,
            };
            let Some(resolved) = scratch.resolve_glyph(system, params, label.light, color) else {
                continue;
            };
            scratch.glyphs.push(Glyph {
                origin: [
                    x.floor() as i64 + resolved.origin[0],
                    y as i64 + resolved.origin[1],
                ],
                size: resolved.size,
                coverage: resolved.coverage,
            });
        }
    }
    let glyph_count = scratch.glyphs.len();
    let composed = compose_into(&scratch.glyphs, &mut scratch.mask);
    scratch.glyphs.clear();
    if scratch.glyphs.capacity() > MAX_GLYPH_SCRATCH
        && glyph_count <= scratch.glyphs.capacity() / 4
    {
        scratch.glyphs.shrink_to(glyph_count);
    }
    let mut mask = LoomLabelMask {
        advance,
        ..Default::default()
    };
    if let Some((low, extent)) = composed {
        mask.x = low[0] as i32;
        mask.y = low[1] as i32;
        mask.width = extent[0] as u32;
        mask.height = extent[1] as u32;
    }
    mask
}

#[ffi_export]
pub fn loom_label_mask(
    text: char_p::Ref<'_>,
    family: char_p::Ref<'_>,
    size: f32,
    weight: f32,
    scale: f32,
    x: f32,
    y: f32,
    light: bool,
) -> LoomLabelMask {
    let text = text.to_str();
    let system = text::system();
    SCRATCH.with_borrow_mut(|scratch| match system {
        Some(system) if text.len() <= MAX_LABEL && !text.is_empty() => {
            scratch.bind_system(&system);
            let mut face = font(scratch.shared_family(family.to_str()));
            face.weight = FontWeight(text::finite(weight).clamp(100., 900.));
            let label = Label {
                text,
                face,
                size: text::finite(size).clamp(1., 400.),
                scale: text::finite(scale).clamp(0.5, 8.),
                origin: [text::finite(x), text::finite(y)],
                light,
            };
            rasterize(&system, label, scratch)
        }
        _ => {
            reset_mask_buffer(&mut scratch.mask, 0);
            LoomLabelMask::default()
        }
    })
}

#[ffi_export]
pub fn loom_label_mask_read(mut pixels: c_slice::Mut<'_, u8>) -> bool {
    SCRATCH.with_borrow(|scratch| {
        let mask = &scratch.mask;
        let fits = !mask.is_empty() && mask.len() == pixels.len();
        if fits {
            pixels.copy_from_slice(mask);
        }
        fits
    })
}

#[cfg(test)]
fn cached_program_totals() -> (usize, usize) {
    PROGRAMS.with_borrow(|cache| (cache.entries.len(), cache.bytes))
}

#[cfg(test)]
fn mask_ptr_and_cap() -> (usize, usize) {
    SCRATCH.with_borrow(|scratch| (scratch.mask.as_ptr() as usize, scratch.mask.capacity()))
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::desktop::surface;

    fn glyph(origin: [i64; 2], coverage: u8) -> Glyph {
        Glyph {
            origin,
            size: [2, 1],
            coverage: vec![coverage; 2].into(),
        }
    }

    fn sample_program(id: u32, byte: u8, pixel_side: u32) -> Vec<u8> {
        let mut out = Vec::new();
        let mut word = |v: u32| out.extend_from_slice(&v.to_le_bytes());
        word(0x4c47_4c31);
        for v in [0_f32, 0., 64., 64.] {
            word(v.to_bits());
        }
        for v in [0_u32, 1, 0] {
            word(v);
        }
        let len = (pixel_side as usize) * (pixel_side as usize) * 4;
        for v in [id, 0, pixel_side, pixel_side, 0, 1, 0, len as u32] {
            word(v);
        }
        out.resize(out.len() + len, byte);
        out
    }

    fn resolve_direct(bytes: &[u8]) -> Option<Glass> {
        PROGRAMS.with_borrow_mut(|cache| cache.resolve(bytes))
    }

    #[test]
    fn overlapping_glyphs_add_their_coverage() {
        let (low, extent, mask) = compose(&[glyph([-1, 3], 128), glyph([0, 3], 128)]).unwrap();
        assert_eq!((low, extent), ([-1, 3], [3, 1]));
        assert_eq!(mask, [128, 192, 128]);
        assert!(compose(&[]).is_none());
        assert!(compose(&[glyph([0, 0], 1), glyph([100_000, 0], 1)]).is_none());
    }

    #[test]
    fn a_window_without_effects_answers_that_glass_is_unsupported() {
        let _guard = crate::desktop::media::tests::exclusive();
        reset();
        assert_eq!(loom_glass_supported(), cfg!(not(target_os = "windows")));
        set_window_effects(false);
        assert!(!loom_glass_supported());
        set_window_effects(true);
        assert!(loom_glass_supported());
        reset();
    }

    #[test]
    fn the_last_surface_releases_glass_images_and_label_pixels() {
        use crate::desktop::surface;
        let _guard = crate::desktop::media::tests::exclusive();
        surface::opened();
        surface::opened();
        let image = Rc::downgrade(&crate::glass::tests::cached_image());
        SCRATCH.with_borrow_mut(|scratch| scratch.mask = vec![7, 9]);
        let mut pixels = [0; 2];
        surface::closed();
        assert!(image.upgrade().is_some());
        assert!(loom_label_mask_read((&mut pixels[..]).into()));
        surface::closed();
        assert!(image.upgrade().is_none());
        assert!(!loom_label_mask_read((&mut pixels[..]).into()));
    }

    #[test]
    fn mask_is_read_only_into_a_buffer_of_its_size() {
        let _guard = crate::desktop::media::tests::exclusive();
        SCRATCH.with_borrow_mut(|scratch| scratch.mask = vec![7, 9]);
        let mut small = [0u8; 1];
        assert!(!loom_label_mask_read((&mut small[..]).into()));
        let mut exact = [0u8; 2];
        assert!(loom_label_mask_read((&mut exact[..]).into()));
        assert_eq!(exact, [7, 9]);
        reset();
    }

    #[test]
    fn identical_programs_reuse_their_decoded_effect_and_modified_bytes_rebuild() {
        let _guard = crate::desktop::media::tests::exclusive();
        reset();
        let prog_a = sample_program(10, 0x2a, 8);
        let prog_b = sample_program(10, 0x2b, 8);

        let first = resolve_direct(&prog_a).unwrap();
        let second = resolve_direct(&prog_a).unwrap();
        assert!(Rc::ptr_eq(&first.effect, &second.effect));
        assert!(Rc::ptr_eq(&first.program, &second.program));
        assert!(first == second);
        assert_eq!(cached_program_totals(), (1, prog_a.len()));

        let modified = resolve_direct(&prog_b).unwrap();
        assert!(!Rc::ptr_eq(&first.effect, &modified.effect));
        assert!(first != modified);
        assert_eq!(cached_program_totals(), (2, prog_a.len() + prog_b.len()));

        assert!(!loom_glass(prog_a[..prog_a.len() - 1].into()));
        assert_eq!(cached_program_totals(), (2, prog_a.len() + prog_b.len()));
        reset();
    }

    #[test]
    fn decoded_program_cache_evicts_within_entry_and_byte_bounds_and_skips_oversized_programs() {
        let _guard = crate::desktop::media::tests::exclusive();
        reset();
        let kept_bytes = sample_program(1, 7, 4);
        let kept = resolve_direct(&kept_bytes).unwrap();
        for id in 2..=MAX_PROGRAMS as u32 {
            assert!(resolve_direct(&sample_program(id, (id & 0xff) as u8, 4)).is_some());
        }
        assert_eq!(cached_program_totals().0, MAX_PROGRAMS);

        let touched = resolve_direct(&kept_bytes).unwrap();
        assert!(Rc::ptr_eq(&kept.effect, &touched.effect));

        let oldest_bytes = sample_program(2, 2, 4);
        for id in 100..110 {
            assert!(resolve_direct(&sample_program(id, 1, 4)).is_some());
            assert_eq!(cached_program_totals().0, MAX_PROGRAMS);
            let again = resolve_direct(&kept_bytes).unwrap();
            assert!(Rc::ptr_eq(&kept.effect, &again.effect));
        }
        let rebuilt_oldest = resolve_direct(&oldest_bytes).unwrap();
        assert!(!Rc::ptr_eq(&kept.effect, &rebuilt_oldest.effect));

        reset();
        for id in 200..205 {
            assert!(resolve_direct(&sample_program(id, 3, 640)).is_some());
            assert!(cached_program_totals().1 <= MAX_PROGRAM_BYTES);
        }
        let before_huge = cached_program_totals();
        assert!(before_huge.0 >= 2);
        let huge = sample_program(999, 5, 1100);
        assert!(huge.len() > MAX_PROGRAM_BYTES);
        let huge_glass = resolve_direct(&huge).unwrap();
        let huge_again = resolve_direct(&huge).unwrap();
        assert!(!Rc::ptr_eq(&huge_glass.effect, &huge_again.effect));
        assert!(huge_glass == huge_again);
        assert_eq!(cached_program_totals(), before_huge);
        reset();
    }

    #[test]
    fn surface_recycle_clears_decoded_programs_image_cache_label_scratch_and_window_effects() {
        let _guard = crate::desktop::media::tests::exclusive();
        reset();
        set_window_effects(!cfg!(not(target_os = "windows")));
        assert!(loom_glass(sample_program(42, 9, 64).as_slice().into()));
        SCRATCH.with_borrow_mut(|scratch| {
            let _ = scratch.shared_family("IBM Plex Sans");
            scratch.mask = vec![1; 4096];
            scratch.glyphs.reserve(32);
        });
        assert!(crate::glass::cached_totals().0 > 0);
        assert!(crate::glass::cached_totals().1 > 0);
        assert!(cached_program_totals().0 > 0);
        assert!(mask_ptr_and_cap().1 >= 4096);

        surface::recycle();

        assert_eq!(crate::glass::cached_totals(), (0, 0));
        assert_eq!(cached_program_totals(), (0, 0));
        assert_eq!(loom_glass_supported(), cfg!(not(target_os = "windows")));
        SCRATCH.with_borrow(|scratch| {
            assert!(scratch.family.is_none());
            assert!(scratch.glyph_cache.is_empty());
            assert_eq!(scratch.glyph_bytes, 0);
            assert_eq!(scratch.mask.capacity(), 0);
            assert_eq!(scratch.glyphs.capacity(), 0);
        });
    }

    #[test]
    fn label_mask_borrows_clean_lines_replaces_breaks_and_reuses_or_shrinks_scratch() {
        let clean = "All Chats";
        match clean_line(clean) {
            Cow::Borrowed(borrowed) => assert_eq!(borrowed.as_ptr(), clean.as_ptr()),
            Cow::Owned(_) => panic!("allocated for clean text"),
        }
        assert_eq!(
            clean_line("First\nSecond\rThird\r\nFourth"),
            Cow::Owned::<str>("First Second Third  Fourth".into())
        );

        let mut mask = Vec::with_capacity(2048);
        let small_glyph = [Glyph {
            origin: [0, 0],
            size: [16, 16],
            coverage: vec![200; 256].into(),
        }];
        assert!(compose_into(&small_glyph, &mut mask).is_some());
        let ptr = mask.as_ptr();
        let cap = mask.capacity();
        assert!(compose_into(&small_glyph, &mut mask).is_some());
        assert_eq!(mask.as_ptr(), ptr);
        assert_eq!(mask.capacity(), cap);

        let large_glyph = [Glyph {
            origin: [0, 0],
            size: [400, 400],
            coverage: vec![100; 160_000].into(),
        }];
        assert!(compose_into(&large_glyph, &mut mask).is_some());
        let peak_cap = mask.capacity();
        assert!(peak_cap > MAX_MASK_SCRATCH);

        let medium_glyph = [Glyph {
            origin: [0, 0],
            size: [240, 240],
            coverage: vec![100; 57_600].into(),
        }];
        assert!(compose_into(&medium_glyph, &mut mask).is_some());
        assert_eq!(mask.capacity(), peak_cap);

        assert!(compose_into(&small_glyph, &mut mask).is_some());
        assert!(mask.capacity() <= MAX_MASK_SCRATCH);
    }

    #[cfg(feature = "capture")]
    #[test]
    fn label_mask_sanitizes_newlines_identically_to_spaces_and_reuses_mask_allocation() {
        use gpui::{AppContext, TestAppContext, TestDispatcher};

        let _guard = crate::desktop::media::tests::exclusive();
        reset();
        let mut cx = TestAppContext::build_with_text_system(
            TestDispatcher::new(0),
            None,
            gpui_platform::current_text_system(),
        );
        let handle = cx.open_window(
            gpui::size(px(320.), px(240.)),
            crate::desktop::window::screen_view,
        );
        cx.update_window(handle.into(), |_, window, _| {
            text::install(window.text_system().clone());
        })
        .unwrap();

        let with_breaks = loom_label_mask(
            c"Glass\nTab\rItem".into(),
            c"IBM Plex Sans".into(),
            14.,
            500.,
            2.,
            4.,
            24.,
            false,
        );
        let mut breaks_pixels = vec![0u8; (with_breaks.width * with_breaks.height) as usize];
        assert!(loom_label_mask_read((&mut breaks_pixels[..]).into()));
        let first_ptr = mask_ptr_and_cap().0;

        let with_spaces = loom_label_mask(
            c"Glass Tab Item".into(),
            c"IBM Plex Sans".into(),
            14.,
            500.,
            2.,
            4.,
            24.,
            false,
        );
        let mut spaces_pixels = vec![0u8; (with_spaces.width * with_spaces.height) as usize];
        assert!(loom_label_mask_read((&mut spaces_pixels[..]).into()));
        let second_ptr = mask_ptr_and_cap().0;

        assert_eq!(with_breaks, with_spaces);
        assert_eq!(breaks_pixels, spaces_pixels);
        assert_eq!(first_ptr, second_ptr);

        for px_size in 10..42 {
            let _ = loom_label_mask(
                c"ABCDEFGHIJKLMNOPQRSTUVWXYZ012345".into(),
                c"IBM Plex Sans".into(),
                px_size as f32,
                500.,
                2.,
                1.,
                24.,
                px_size % 2 == 0,
            );
            SCRATCH.with_borrow(|scratch| {
                assert!(scratch.glyph_cache.len() <= MAX_CACHED_GLYPHS);
                assert!(scratch.glyph_bytes <= MAX_CACHED_GLYPH_BYTES);
            });
        }
        drop(cx);
        surface::recycle();
    }
}

#[cfg(all(test, feature = "capture"))]
mod capture_tests {
    use super::*;
    use std::ffi::CString;

    thread_local! {
        static LABEL: RefCell<(LoomLabelMask, Vec<u8>)> = RefCell::default();
        static ACCEPTED: RefCell<Vec<bool>> = RefCell::default();
    }

    extern "C" fn frame(_: f32, _: f32, scale: f32, _: f64) {
        stage::loom_quad(0., 0., 32., 64., 0., 0., 0., 0., 0xff0000ff, 0., 0);
        stage::loom_quad(32., 0., 32., 64., 0., 0., 0., 0., 0x0000ffff, 0., 0);
        stage::loom_clip_push(0., 0., 64., 32.);
        let program = crate::glass::tests::shift_program((64. * scale) as u32, 16. * scale);
        let accepted =
            [&program[..], &program[..program.len() - 1]].map(|bytes| loom_glass(bytes.into()));
        ACCEPTED.set(accepted.to_vec());
        stage::loom_clip_pop();
        stage::loom_quad(4., 4., 8., 8., 0., 0., 0., 0., 0x00ff00ff, 0., 0);
        let mask = loom_label_mask(
            c"Glass".into(),
            c"IBM Plex Sans".into(),
            13.,
            500.,
            scale,
            10.,
            40.,
            false,
        );
        let mut pixels = vec![0u8; (mask.width * mask.height) as usize];
        if !pixels.is_empty() {
            assert!(loom_label_mask_read((&mut pixels[..]).into()));
        }
        LABEL.set((mask, pixels));
    }
    extern "C" fn mouse(_: u32, _: f32, _: f32, _: u32, _: u32, _: u32) {}
    extern "C" fn scroll(_: f32, _: f32, _: f32, _: f32, _: bool) {}
    extern "C" fn key(_: u32, _: u32, _: u32) {}
    extern "C" fn step(_: u32) -> bool {
        false
    }

    #[test]
    fn a_shot_shows_glass_inside_its_clip_and_below_later_quads() {
        let _guard = crate::desktop::media::tests::exclusive();
        let path = std::env::temp_dir().join(format!("loom-glass-{}.png", std::process::id()));
        let target = CString::new(path.to_str().unwrap()).unwrap();
        let drawn = crate::desktop::window::loom_host_capture(
            target.as_c_str().into(),
            64.,
            64.,
            2.,
            frame,
            mouse,
            scroll,
            key,
            step,
        );
        assert!(drawn);
        let shot = image::open(&path).unwrap().to_rgba8();
        std::fs::remove_file(&path).unwrap();
        let pixel = |x: u32, y: u32| shot.get_pixel(x * 2, y * 2).0;
        assert_eq!(ACCEPTED.take(), [true, false]);
        assert_eq!(pixel(20, 20), [0, 0, 255, 255]);
        assert_eq!(pixel(20, 50), [255, 0, 0, 255]);
        assert_eq!(pixel(8, 8), [0, 255, 0, 255]);
        let (mask, pixels) = LABEL.take();
        assert!(
            mask.advance > 20. && mask.width > 40 && mask.height > 12,
            "{mask:?}"
        );
        assert!(
            (18..=24).contains(&mask.x) && (55..=72).contains(&mask.y),
            "{mask:?}"
        );
        assert!(pixels.contains(&255));
    }
}
