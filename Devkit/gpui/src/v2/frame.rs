use super::*;
use list::{List, Run};
use gpui::{
    AtlasKey, AtlasTile, CornerCurve, FontId, GlyphId, Hsla, ImageId, Pixels, PlatformAtlas,
    RenderGlyphParams, RenderImageParams, rgba,
};
use std::{
    borrow::Cow,
    cell::{Cell, RefCell},
    ops::Range,
    rc::Rc,
};

pub(super) const KEEP: u32 = 32;

pub(super) fn word(bytes: &[u8], i: usize) -> u32 {
    u32::from_le_bytes(bytes[i..i + 4].try_into().unwrap())
}

fn wide(bytes: &[u8], i: usize) -> u64 {
    u64::from_le_bytes(bytes[i..i + 8].try_into().unwrap())
}

pub(super) fn scalar(bytes: &[u8], i: usize) -> f32 {
    f32::from_bits(word(bytes, i))
}

pub(super) fn floats<const N: usize>(bytes: &[u8], i: usize) -> [f32; N] {
    std::array::from_fn(|j| scalar(bytes, i + 4 * j))
}

fn check_floats(bytes: &[u8]) -> Result<()> {
    ensure!(
        bytes
            .as_chunks::<4>()
            .0
            .iter()
            .all(|f| u32::from_le_bytes(*f) & 0x7fff_ffff <= 1e9_f32.to_bits()),
        "invalid geometry"
    );
    Ok(())
}

#[derive(Clone, Debug, PartialEq)]
pub(super) struct Kept {
    pub full: [usize; 2],
    pub x: Range<usize>,
    pub y: Range<usize>,
}

fn filled(block: &[[u8; 4]; 32]) -> bool {
    block
        .as_flattened()
        .as_chunks::<8>()
        .0
        .iter()
        .fold(0, |bits, pair| bits | u64::from_ne_bytes(*pair))
        != 0
}

fn first_filled(row: &[[u8; 4]]) -> Option<usize> {
    let (blocks, _) = row.as_chunks::<32>();
    let start = blocks.iter().position(filled).unwrap_or(blocks.len()) * 32;
    Some(start + row[start..].iter().position(|p| *p != [0; 4])?)
}

fn last_filled(row: &[[u8; 4]]) -> Option<usize> {
    let (_, blocks) = row.as_rchunks::<32>();
    let end = row.len() - blocks.iter().rev().position(filled).unwrap_or(blocks.len()) * 32;
    row[..end].iter().rposition(|p| *p != [0; 4])
}

impl Kept {
    fn of(w: usize, h: usize, stride: usize, bgra: &[u8]) -> Option<Self> {
        let mut rows = bgra
            .chunks_exact(stride)
            .map(|bytes| bytes[..w * 4].as_chunks::<4>().0)
            .enumerate();
        let (top, first, mut left) =
            rows.find_map(|(i, row)| first_filled(row).map(|x| (i, row, x)))?;
        let mut right = left + 1;
        if let Some(last) = last_filled(&first[right..]) {
            right += last + 1;
        }
        let mut bottom = top;
        if let Some((i, row, last)) = rows
            .by_ref()
            .rev()
            .find_map(|(i, row)| last_filled(row).map(|x| (i, row, x)))
        {
            bottom = i;
            right = right.max(last + 1);
            left = left.min(last);
            if left != 0 {
                left = first_filled(&row[..left]).unwrap_or(left);
            }
        }
        let y = top.saturating_sub(1)..(bottom + 2).min(h);
        let x = loop {
            let x = left.saturating_sub(1)..(right + 1).min(w);
            if x.len() * y.len() * 8 > w * h * 7 {
                return None;
            }
            if left == 0 && right == w {
                break x;
            }
            let Some((_, row)) = rows.next() else { break x };
            if left != 0 {
                left = first_filled(&row[..left]).unwrap_or(left);
            }
            if right != w {
                right += last_filled(&row[right..]).map_or(0, |last| last + 1);
            }
        };
        Some(Self { full: [w, h], x, y })
    }
}

pub(super) struct Texture {
    atlas: Rc<dyn PlatformAtlas>,
    key: AtlasKey,
    pub tile: AtlasTile,
    pub kept: Option<Kept>,
}

impl Drop for Texture {
    fn drop(&mut self) {
        self.atlas.remove(&self.key);
    }
}

thread_local! {
    static NEXT_IMAGE: Cell<usize> = const { Cell::new(0) };
    static TIGHT: RefCell<Vec<u8>> = const { RefCell::new(Vec::new()) };
}

const TIGHT_KEPT: usize = 1 << 20;

/// Copies the wanted part of every row next to each other, into one buffer
/// that all uploads share, unless the rows already are.
fn with_tight<T>(
    bgra: &[u8],
    stride: usize,
    x: Range<usize>,
    y: Range<usize>,
    f: impl FnOnce(&[u8]) -> T,
) -> T {
    if x.len() * 4 == stride {
        return f(&bgra[y.start * stride..y.end * stride]);
    }
    TIGHT.with_borrow_mut(|tight| {
        tight.clear();
        let bytes = x.len() * 4 * y.len();
        if bytes > TIGHT_KEPT {
            tight.reserve_exact(bytes);
        }
        for row in bgra.chunks_exact(stride).take(y.end).skip(y.start) {
            tight.extend_from_slice(&row[x.start * 4..x.end * 4]);
        }
        let result = f(tight);
        if tight.capacity() > TIGHT_KEPT {
            *tight = Vec::new();
        }
        result
    })
}

impl Texture {
    fn upload(
        renderer: &MetalRenderer,
        size: Size<DevicePixels>,
        bgra: &[u8],
        kept: Option<Kept>,
    ) -> Result<Rc<Self>> {
        let key = AtlasKey::Image(RenderImageParams {
            image_id: ImageId(NEXT_IMAGE.replace(NEXT_IMAGE.get() + 1)),
            frame_index: 0,
        });
        let atlas = renderer.sprite_atlas().clone();
        let tile = atlas
            .get_or_insert_with(key.clone(), &mut || Ok(Some((size, Cow::Borrowed(bgra)))))?
            .context("no atlas tile")?;
        Ok(Rc::new(Self {
            atlas,
            key,
            tile,
            kept,
        }))
    }

    pub fn bgra(
        renderer: &MetalRenderer,
        w: u32,
        h: u32,
        stride: usize,
        bgra: &[u8],
    ) -> Result<Rc<Self>> {
        Self::part(renderer, w, h, stride, bgra, |_| None)
    }

    pub fn trimmed(
        renderer: &MetalRenderer,
        w: u32,
        h: u32,
        stride: usize,
        bgra: &[u8],
    ) -> Result<Rc<Self>> {
        Self::part(renderer, w, h, stride, bgra, |bgra| {
            Kept::of(w as usize, h as usize, stride, bgra)
        })
    }

    fn part(
        renderer: &MetalRenderer,
        w: u32,
        h: u32,
        stride: usize,
        bgra: &[u8],
        keep: impl FnOnce(&[u8]) -> Option<Kept>,
    ) -> Result<Rc<Self>> {
        dimensions(w, h)?;
        let row = w as usize * 4;
        ensure!(
            stride >= row && stride * h as usize == bgra.len(),
            "invalid image stride"
        );
        let kept = keep(bgra);
        let (x, y) = match &kept {
            Some(kept) => (kept.x.clone(), kept.y.clone()),
            None => (0..w as usize, 0..h as usize),
        };
        let size = dimensions(x.len() as u32, y.len() as u32)?;
        with_tight(bgra, stride, x, y, |bytes| Self::upload(renderer, size, bytes, kept))
    }

    fn coverage(renderer: &MetalRenderer, id: u64, w: u32, h: u32, mask: &[u8]) -> Result<Rc<Self>> {
        let size = dimensions(w, h)?;
        let len = w as usize * h as usize;
        ensure!(mask.len() == len.next_multiple_of(4), "invalid glyph size");
        let key = AtlasKey::Glyph(RenderGlyphParams {
            font_id: FontId((id >> 32) as usize),
            glyph_id: GlyphId(id as u32),
            font_size: Pixels::ZERO,
            subpixel_variant: Default::default(),
            scale_factor: 1.,
            is_emoji: false,
            subpixel_rendering: false,
            dilation: 0,
        });
        let atlas = renderer.sprite_atlas().clone();
        let kept = None;
        let tile = atlas
            .get_or_insert_with(key.clone(), &mut || {
                Ok(Some((size, Cow::Borrowed(&mask[..len]))))
            })?
            .context("no atlas tile")?;
        Ok(Rc::new(Self {
            atlas,
            key,
            tile,
            kept,
        }))
    }
}

pub(super) struct Glyph {
    pub mask: Rc<Texture>,
    pub x: f32,
    pub y: f32,
    pub color: Hsla,
}

type Table<T> = paint::Map<u64, (u64, Rc<T>)>;

#[derive(Default)]
pub(super) struct Resources {
    pub images: Table<Texture>,
    paths: Table<[u8]>,
    glyphs: Table<Texture>,
    texts: Table<[Glyph]>,
    uploads: usize,
    uploaded_bytes: usize,
}

struct Edits<T: ?Sized>(paint::Map<u64, Option<(u64, Rc<T>)>>);

impl<T: ?Sized> Default for Edits<T> {
    fn default() -> Self {
        Self(Default::default())
    }
}

impl<T: ?Sized> Edits<T> {
    fn get<'a>(&'a self, base: &'a Table<T>, id: u64) -> Option<&'a (u64, Rc<T>)> {
        match self.0.get(&id) {
            Some(edit) => edit.as_ref(),
            None => base.get(&id),
        }
    }

    fn lookup(&self, base: &Table<T>, p: &[u8]) -> Result<Rc<T>> {
        let (generation, value) = self.get(base, wide(p, 0)).context("missing resource")?;
        ensure!(*generation == wide(p, 8), "stale generation");
        Ok(value.clone())
    }

    fn replace(
        &mut self,
        base: &Table<T>,
        p: &[u8],
        create: impl FnOnce() -> Result<Rc<T>>,
    ) -> Result<()> {
        let (id, generation) = (wide(p, 0), wide(p, 8));
        ensure!(id != 0, "zero handle");
        if let Some((old, _)) = self.get(base, id) {
            ensure!(generation >= *old, "old registration");
            if generation == *old {
                return Ok(());
            }
        }
        self.0.insert(id, Some((generation, create()?)));
        Ok(())
    }

    fn release(&mut self, base: &Table<T>, p: &[u8]) {
        let id = wide(p, 0);
        if self.get(base, id).is_some_and(|(g, _)| *g == wide(p, 8)) {
            self.0.insert(id, None);
        }
    }

    fn apply(self, base: &mut Table<T>) {
        for (id, edit) in self.0 {
            match edit {
                Some(value) => base.insert(id, value),
                None => base.remove(&id),
            };
        }
    }
}

#[derive(Default)]
pub(super) struct Changes {
    images: Edits<Texture>,
    paths: Edits<[u8]>,
    glyphs: Edits<Texture>,
    texts: Edits<[Glyph]>,
    uploads: usize,
    uploaded_bytes: usize,
}

impl Changes {
    pub fn apply(self, resources: &mut Resources) {
        self.texts.apply(&mut resources.texts);
        self.images.apply(&mut resources.images);
        self.paths.apply(&mut resources.paths);
        self.glyphs.apply(&mut resources.glyphs);
        resources.uploads += self.uploads;
        resources.uploaded_bytes += self.uploaded_bytes;
    }
}

impl Resources {
    pub fn uploaded(&self) -> (usize, usize) {
        (self.uploads, self.uploaded_bytes)
    }

    pub fn atlas_bytes(&self, renderer: &MetalRenderer) -> usize {
        let textures: std::collections::HashSet<_> = self
            .images
            .values()
            .chain(self.glyphs.values())
            .map(|(_, image)| image.tile.texture_id)
            .collect();
        let atlas = renderer.sprite_atlas();
        textures.into_iter().map(|id| atlas.texture_bytes(id)).sum()
    }
}

#[derive(Clone, Copy)]
pub(super) struct Record<'a> {
    pub op: u32,
    pub p: &'a [u8],
    pub curve: CornerCurve,
    pub end: usize,
    pub split: usize,
    pub image: Option<&'a Rc<Texture>>,
    pub path: Option<&'a Rc<[u8]>>,
    pub text: Option<&'a Rc<[Glyph]>>,
}

impl<'a> Record<'a> {
    pub fn leaf(op: u32, p: &'a [u8]) -> Self {
        Self {
            op,
            p,
            curve: CornerCurve::Circular,
            end: 0,
            split: 0,
            image: None,
            path: None,
            text: None,
        }
    }
}

pub(super) fn opening(frame: &[u8]) -> Result<&[u8]> {
    ensure!(
        frame.len() >= 32 && word(frame, 0) == 1 && word(frame, 4) == 32,
        "invalid begin"
    );
    ensure!(
        word(frame, 8) == 2 && word(frame, 12) == 2,
        "unsupported version"
    );
    ensure!(f64::from_bits(wide(frame, 24)).is_finite(), "invalid time");
    Ok(&frame[32..])
}

fn split_corner_curve(op: u32, p: &[u8]) -> Result<(&[u8], Option<CornerCurve>)> {
    let curveless = match op {
        3 => 64,
        4 | 64 | 65 if p.len() >= 52 => 52 + 8 * word(p, 48) as usize,
        5 | 69 => 68,
        7 => 32,
        _ => return Ok((p, None)),
    };
    if p.len() != curveless + 4 {
        return Ok((p, None));
    }
    let curve = match word(p, curveless) {
        0 => CornerCurve::Circular,
        1 => CornerCurve::Continuous,
        curve => bail!("invalid corner curve {curve}"),
    };
    Ok((&p[..curveless], Some(curve)))
}

pub(super) fn read(
    parts: &[&[u8]],
    list: &List,
    next: &mut List,
    renderer: &MetalRenderer,
    resources: &Resources,
    changes: &mut Changes,
) -> Result<Vec<Run>> {
    ensure!(
        parts.iter().map(|part| part.len()).sum::<usize>() <= 1 << 28,
        "frame too large"
    );
    let mut parts = parts.iter().copied();
    let frame = parts.next().context("empty frame")?;
    let mut bytes = opening(frame)?;
    let mut runs = Vec::new();
    next.clear();
    next.sequence = wide(frame, 16);
    loop {
        if bytes.is_empty() {
            bytes = parts.next().context("missing end")?;
        }
        ensure!(bytes.len() >= 8, "invalid record header");
        let (op, len) = (word(bytes, 0), word(bytes, 4) as usize);
        if (op, len) == (2, 8) {
            ensure!(bytes.len() == 8 && parts.next().is_none(), "records after the end");
            break;
        }
        let fields = match op {
            13 => 36,
            17 | 22 => 32,
            _ => len,
        };
        ensure!(len >= fields && len >= 8, "invalid record size {len}");
        let raw = bytes.get(..fields).context("truncated record")?;
        let p = &raw[8..];
        let pixels = if bytes.len() == fields && len > fields {
            bytes = &[];
            parts.next().context("missing pixels")?
        } else {
            let pixels = bytes.get(fields..len).context("truncated record")?;
            bytes = &bytes[len..];
            pixels
        };
        ensure!(pixels.len() == len - fields, "invalid pixel count");
        let (p, curve) = split_corner_curve(op, p)?;
        let (mut image, mut path, mut text) = (None, None, None);
        match (op, p.len()) {
            (KEEP, 16) => {
                ensure!(list.sequence == wide(p, 0), "kept records of another frame");
                runs.push(next.keep(list, word(p, 8) as usize, word(p, 12) as usize)?);
                continue;
            }
            (3, 64) => {
                check_floats(&p[..32])?;
                check_floats(&p[36..40])?;
                check_floats(&p[44..60])?;
            }
            (4 | 64 | 65, len)
                if (68..=52 + 4096 * 8).contains(&len) && len == 52 + 8 * word(p, 48) as usize =>
            {
                check_floats(&p[..48])?;
                let mut last = f32::NEG_INFINITY;
                for stop in p[52..].as_chunks::<8>().0 {
                    let t = scalar(stop, 0);
                    ensure!(t.is_finite() && t >= last, "invalid stop");
                    last = t;
                }
            }
            (5, 68) => {
                check_floats(&p[16..])?;
                image = Some(changes.images.lookup(&resources.images, p)?);
            }
            (6, len) if len >= 60 && len == 60 + 4 * word(p, 56) as usize => {
                path = Some(changes.paths.lookup(&resources.paths, p)?);
            }
            (76, len) if len >= 36 && len == 36 + 8 * word(p, 32) as usize => {
                ensure!(word(p, 32) <= 128, "too many arcs");
                check_floats(&p[..24])?;
                check_floats(&p[36..])?;
            }
            (21, 44) => {
                check_floats(&p[16..])?;
                text = Some(changes.texts.lookup(&resources.texts, p)?);
            }
            (69, 68) => {
                check_floats(&p[..52])?;
                check_floats(&p[64..])?;
            }
            (70, 20) => {
                check_floats(&p[..12])?;
                ensure!((0. ..=512.).contains(&scalar(p, 8)), "invalid shadow");
            }
            (72, 8) => {
                ensure!(word(p, 0) <= 1, "invalid blend mode");
                check_floats(&p[4..])?;
            }
            (7, 32) | (9, 4) | (11, 24) => check_floats(p)?,
            (8 | 10 | 12 | 66..=68 | 71 | 73..=75, 0) => {}
            (13, 28) => {
                changes.uploads += 1;
                changes.uploaded_bytes += pixels.len();
                changes.images.replace(&resources.images, p, || {
                    Texture::trimmed(
                        renderer,
                        word(p, 16),
                        word(p, 20),
                        word(p, 24) as usize,
                        pixels,
                    )
                })?;
                continue;
            }
            (15, len)
                if (20..=20 + 28 * 100_000).contains(&len)
                    && len == 20 + 28 * word(p, 16) as usize =>
            {
                changes
                    .paths
                    .replace(&resources.paths, p, || Ok(Rc::from(&p[20..])))?;
                continue;
            }
            (17 | 22, 24) => {
                changes.uploads += 1;
                changes.uploaded_bytes += pixels.len();
                changes.glyphs.replace(&resources.glyphs, p, || {
                    let (w, h) = (word(p, 16), word(p, 20));
                    if op == 22 {
                        Texture::bgra(renderer, w, h, w as usize * 4, pixels)
                    } else {
                        Texture::coverage(renderer, wide(p, 0), w, h, pixels)
                    }
                })?;
                continue;
            }
            (19, len)
                if (20..=20 + 20 * 100_000).contains(&len)
                    && len == 20 + 20 * word(p, 16) as usize =>
            {
                let Changes { glyphs, texts, .. } = changes;
                texts.replace(&resources.texts, p, || {
                    p[20..]
                        .as_chunks::<20>()
                        .0
                        .iter()
                        .map(|spot| {
                            check_floats(&spot[8..16])?;
                            let (_, mask) = glyphs
                                .get(&resources.glyphs, wide(spot, 0))
                                .context("missing glyph")?;
                            Ok(Glyph {
                                mask: mask.clone(),
                                x: scalar(spot, 8),
                                y: scalar(spot, 12),
                                color: rgba(word(spot, 16)).into(),
                            })
                        })
                        .collect()
                })?;
                continue;
            }
            (14 | 16 | 18 | 20, 16) => {
                match op {
                    14 => changes.images.release(&resources.images, p),
                    16 => changes.paths.release(&resources.paths, p),
                    18 => changes.glyphs.release(&resources.glyphs, p),
                    _ => changes.texts.release(&resources.texts, p),
                }
                continue;
            }
            _ => bail!("invalid opcode {op} or record size {len}"),
        }
        next.push(op, raw, curve, image, path, text)?;
    }
    Ok(runs)
}

#[test]
fn large_cropped_upload_skips_padding_and_releases_scratch() {
    let stride = 2432;
    let x = 3..600;
    let y = 2..599;
    let source: Vec<u8> = (0..stride * 601).map(|n| (n % 251) as u8).collect();
    let row_bytes = x.len() * 4;
    assert!(row_bytes * y.len() > TIGHT_KEPT);
    with_tight(&source, stride, x.clone(), y.clone(), |bytes| {
        assert_eq!(bytes.len(), row_bytes * y.len());
        for (row, index) in bytes.chunks_exact(row_bytes).zip(y) {
            let start = index * stride + x.start * 4;
            assert_eq!(row, &source[start..start + row_bytes]);
        }
    });
    assert_eq!(TIGHT.with_borrow(Vec::capacity), 0);
}
