#![forbid(unsafe_code)]

mod frames;
mod process;
mod sound;
mod stickers;
mod video;

pub use sound::{SOUND_RATE, decode_sound};
pub use stickers::{STICKER_REST, loom_media_rest};

use flate2::read::GzDecoder;
use frames::Frames;
use image::{
    AnimationDecoder, ImageDecoder, ImageFormat, ImageReader, Limits, codecs::gif::GifDecoder,
};
use safer_ffi::{prelude::*, slice};
use std::{
    collections::HashMap,
    fs::File,
    io::{Cursor, Read},
    panic::{AssertUnwindSafe, catch_unwind},
    sync::{Arc, LazyLock, Mutex},
};
use tlottie::Composition;

const MAX_INPUT: usize = 32 << 20;
const MAX_INFO: usize = 128 << 10;
pub const MAX_LOTTIE_JSON_BYTES: usize = 4 << 20;
const MAX_EDGE: u32 = 8192;
const MAX_PIXELS: usize = 16 << 20;
const MAX_OUTPUT: usize = 256 << 20;
const MAX_FRAMES: usize = 600;
const SECOND: u64 = 1_000_000;
const MAX_DURATION: u64 = 300 * SECOND;

fn read_bounded(mut input: impl Read, limit: usize) -> Option<Vec<u8>> {
    let mut data = Vec::new();
    input
        .by_ref()
        .take(limit as u64)
        .read_to_end(&mut data)
        .ok()?;
    if data.len() == limit && input.read(&mut [0]).ok()? != 0 {
        return None;
    }
    Some(data)
}

#[derive(Clone, Copy)]
struct Size {
    width: u32,
    height: u32,
    bytes: usize,
}

impl Size {
    fn new(width: u32, height: u32) -> Option<Self> {
        if !(1..=MAX_EDGE).contains(&width) || !(1..=MAX_EDGE).contains(&height) {
            return None;
        }
        let pixels = width as usize * height as usize;
        (pixels <= MAX_PIXELS).then_some(Self {
            width,
            height,
            bytes: pixels * 4,
        })
    }
}

enum Source {
    Pixels(Vec<u8>),
    Frames(Frames),
    Sticker(Arc<Composition>),
    Clip(video::Clip),
}

fn premultiply(pixels: &mut [u8]) {
    for pixel in pixels.chunks_exact_mut(4) {
        let alpha = u16::from(pixel[3]);
        if alpha < 255 {
            for c in &mut pixel[..3] {
                *c = ((u16::from(*c) * alpha + 127) / 255) as u8;
            }
        }
    }
}

struct Media {
    size: Size,
    starts: Vec<u64>,
    duration: u64,
    source: Source,
}

impl Media {
    fn open(data: &[u8]) -> Option<Self> {
        if data.is_empty() || data.len() > MAX_INPUT {
            return None;
        }
        if data.starts_with(&[0x1f, 0x8b]) {
            return Self::sticker(data);
        }
        if data.starts_with(b"\x1aE\xdf\xa3") {
            return video::decode(data, "matroska", "libvpx-vp9");
        }
        if data.get(4..8) == Some(b"ftyp") {
            return video::decode(data, "mov", "h264");
        }
        let mut limits = Limits::default();
        limits.max_image_width = Some(MAX_EDGE);
        limits.max_image_height = Some(MAX_EDGE);
        limits.max_alloc = Some(128 << 20);
        let format = image::guess_format(data).ok()?;
        match format {
            ImageFormat::Gif => Self::gif(data, limits),
            ImageFormat::Png | ImageFormat::Jpeg | ImageFormat::WebP => {
                let mut reader = ImageReader::with_format(Cursor::new(data), format);
                reader.limits(limits);
                let mut decoder = reader.into_decoder().ok()?;
                let (width, height) = decoder.dimensions();
                let mut size = Size::new(width, height)?;
                let orientation = decoder
                    .orientation()
                    .unwrap_or(image::metadata::Orientation::NoTransforms);
                let mut image = image::DynamicImage::from_decoder(decoder).ok()?;
                image.apply_orientation(orientation);
                let pixels = image.into_rgba8();
                (size.width, size.height) = pixels.dimensions();
                Self::still(size, pixels.into_raw())
            }
            _ => None,
        }
    }

    fn gif(data: &[u8], limits: Limits) -> Option<Self> {
        let mut gif = GifDecoder::new(Cursor::new(data)).ok()?;
        gif.set_limits(limits).ok()?;
        let (width, height) = gif.dimensions();
        let size = Size::new(width, height)?;
        let mut starts = Vec::new();
        let mut frames = Frames::new(size);
        let mut duration = 0;
        for frame in gif.into_frames() {
            if frames.full() {
                return None;
            }
            let frame = match frame {
                Ok(frame) => frame,
                Err(image::ImageError::IoError(error))
                    if error.kind() == std::io::ErrorKind::UnexpectedEof && !starts.is_empty() =>
                {
                    break;
                }
                Err(image::ImageError::Decoding(error))
                    if error.format_hint()
                        == image::error::ImageFormatHint::Exact(ImageFormat::Gif)
                        && std::error::Error::source(&error).is_some_and(|source| {
                            source.to_string() == "Unexpected End of File"
                        })
                        && !starts.is_empty() =>
                {
                    break;
                }
                Err(_) => return None,
            };
            let (num, den) = frame.delay().numer_denom_ms();
            starts.push(duration);
            duration += (u64::from(num) * 1000 / u64::from(den)).max(10_000);
            if duration > MAX_DURATION {
                return None;
            }
            frames.push(frame.into_buffer().into_raw())?;
        }
        Self::animation(starts, duration, frames)
    }

    fn still(size: Size, mut pixels: Vec<u8>) -> Option<Self> {
        if pixels.len() != size.bytes {
            return None;
        }
        premultiply(&mut pixels);
        Some(Self {
            size,
            starts: vec![0],
            duration: 0,
            source: Source::Pixels(pixels),
        })
    }

    fn animation(starts: Vec<u64>, duration: u64, frames: Frames) -> Option<Self> {
        if starts.is_empty()
            || starts.len() > MAX_FRAMES
            || duration > MAX_DURATION
            || starts.len() != frames.len()
        {
            return None;
        }
        Some(Self {
            size: frames.size,
            starts,
            duration,
            source: Source::Frames(frames.finish()),
        })
    }

    fn sticker(data: &[u8]) -> Option<Self> {
        Self::lottie(&read_bounded(GzDecoder::new(data), MAX_LOTTIE_JSON_BYTES)?)
    }

    fn lottie(json: &[u8]) -> Option<Self> {
        if json.len() > MAX_LOTTIE_JSON_BYTES {
            return None;
        }
        let limits = tlottie::Limits {
            max_input_bytes: MAX_LOTTIE_JSON_BYTES,
            max_dimension: 1024,
            ..Default::default()
        };
        let comp = Composition::parse(json, &limits).ok()?;
        let size = Size::new(comp.width, comp.height)?;
        let count = comp.frame_count();
        let rate = f64::from(comp.frame_rate);
        if count as usize > MAX_FRAMES || !(1.0..=240.0).contains(&rate) {
            return None;
        }
        let timestamp = |i: u32| (f64::from(i) * SECOND as f64 / rate).round() as u64;
        let duration = timestamp(count);
        if duration > MAX_DURATION {
            return None;
        }
        Some(Self {
            size,
            starts: (0..count).map(timestamp).collect(),
            duration,
            source: Source::Sticker(Arc::new(comp)),
        })
    }

    fn duration_seconds(&self) -> f64 {
        match &self.source {
            Source::Pixels(_) | Source::Frames(_) | Source::Clip(_) => {
                self.duration as f64 / SECOND as f64
            }
            Source::Sticker(comp) => self.starts.len() as f64 / f64::from(comp.frame_rate),
        }
    }

    fn index(&self, seconds: f64) -> Option<usize> {
        if !seconds.is_finite() {
            return None;
        }
        let time = (seconds * SECOND as f64).round() as u64;
        self.starts
            .partition_point(|&start| start <= time)
            .checked_sub(1)
    }

    fn render(&self, seconds: f64, out: &mut [u8]) -> Option<()> {
        let index = self.index(seconds)?;
        let out = out.get_mut(..self.size.bytes)?;
        match &self.source {
            Source::Pixels(pixels) => out.copy_from_slice(pixels),
            Source::Frames(frames) => frames.render(index, out),
            Source::Clip(clip) => clip.render(index, &self.starts, out)?,
            Source::Sticker(comp) => stickers::render(comp, index, self.size, out)?,
        }
        Some(())
    }
}

#[derive(Default)]
struct Registry {
    next: u64,
    items: HashMap<u64, Arc<Media>>,
}

static REGISTRY: LazyLock<Mutex<Registry>> = LazyLock::new(Default::default);

fn register(open: impl FnOnce() -> Option<Media>) -> u64 {
    catch_unwind(AssertUnwindSafe(|| {
        let media = Arc::new(open()?);
        let mut registry = REGISTRY.lock().ok()?;
        let id = registry.next.checked_add(1)?;
        registry.next = id;
        registry.items.insert(id, media);
        Some(id)
    }))
    .ok()
    .flatten()
    .unwrap_or(0)
}

fn get(id: u64) -> Option<Arc<Media>> {
    REGISTRY.lock().ok()?.items.get(&id).cloned()
}

pub fn loom_media_open_path(utf8: slice::Ref<'_, u8>) -> u64 {
    register(|| {
        if utf8.len() > 32_768 {
            return None;
        }
        let path = std::str::from_utf8(&utf8).ok()?;
        let file = File::open(path).ok()?;
        let meta = file.metadata().ok()?;
        if !meta.is_file() || meta.len() > MAX_INPUT as u64 {
            return None;
        }
        Media::open(&read_bounded(file, MAX_INPUT)?)
    })
}

pub fn loom_media_open_bytes(data: slice::Ref<'_, u8>) -> u64 {
    register(|| Media::open(&data))
}

pub fn loom_media_open_lottie_json(json: &[u8]) -> u64 {
    register(|| Media::lottie(json))
}

#[ffi_export]
pub fn loom_media_close(id: u64) {
    if let Ok(mut registry) = REGISTRY.lock() {
        registry.items.remove(&id);
    }
}

#[ffi_export]
pub fn loom_media_width(id: u64) -> u32 {
    get(id).map_or(0, |m| m.size.width)
}

#[ffi_export]
pub fn loom_media_height(id: u64) -> u32 {
    get(id).map_or(0, |m| m.size.height)
}

#[ffi_export]
pub fn loom_media_frame_count(id: u64) -> u32 {
    get(id).map_or(0, |m| m.starts.len() as u32)
}

#[ffi_export]
pub fn loom_media_frame_start(id: u64, index: u32) -> f64 {
    get(id)
        .and_then(|m| m.starts.get(index as usize).map(|start| *start as f64 / SECOND as f64))
        .unwrap_or(0.0)
}

#[ffi_export]
pub fn loom_media_duration(id: u64) -> f64 {
    get(id).map_or(0.0, |m| m.duration_seconds())
}

#[ffi_export]
pub fn loom_media_clock(id: u64, elapsed_seconds: f64, repeat: bool) -> f64 {
    let Some(media) = get(id) else {
        return 0.0;
    };
    if media.duration == 0 || !elapsed_seconds.is_finite() || elapsed_seconds <= 0.0 {
        return 0.0;
    }
    let duration = media.duration_seconds();
    if !repeat {
        return elapsed_seconds.min(duration);
    }
    let position = ((elapsed_seconds % duration) * SECOND as f64).round() as u64;
    (position % media.duration) as f64 / SECOND as f64
}

pub fn loom_media_frame_at(id: u64, seconds: f64, mut rgba: slice::Mut<'_, u8>) -> bool {
    catch_unwind(AssertUnwindSafe(|| get(id)?.render(seconds, &mut rgba)))
        .is_ok_and(|result| result.is_some())
}

pub fn loom_media_frame_index(id: u64, seconds: f64) -> Option<usize> {
    get(id)?.index(seconds)
}

pub fn loom_media_take_still(id: u64) -> Option<(u32, u32, Vec<u8>)> {
    let mut registry = REGISTRY.lock().ok()?;
    let still = registry
        .items
        .get(&id)
        .is_some_and(|m| matches!(m.source, Source::Pixels(_)));
    if !still {
        return None;
    }
    let media = registry.items.remove(&id)?;
    drop(registry);
    let Size { width, height, .. } = media.size;
    let pixels = match Arc::try_unwrap(media) {
        Ok(Media { source: Source::Pixels(pixels), .. }) => pixels,
        Ok(_) => return None,
        Err(shared) => match &shared.source {
            Source::Pixels(pixels) => pixels.clone(),
            Source::Frames(_) | Source::Sticker(_) | Source::Clip(_) => return None,
        },
    };
    Some((width, height, pixels))
}

#[ffi_export(rename = "loom_media_open_path")]
fn open_path(utf8: Option<slice::Ref<'_, u8>>) -> u64 {
    utf8.map_or(0, loom_media_open_path)
}

#[ffi_export(rename = "loom_media_open_bytes")]
fn open_bytes(data: Option<slice::Ref<'_, u8>>) -> u64 {
    data.map_or(0, loom_media_open_bytes)
}

#[ffi_export(rename = "loom_media_frame_at")]
fn frame_at(id: u64, seconds: f64, rgba: Option<slice::Mut<'_, u8>>) -> bool {
    rgba.is_some_and(|buffer| loom_media_frame_at(id, seconds, buffer))
}

#[cfg(test)]
mod malformed;
