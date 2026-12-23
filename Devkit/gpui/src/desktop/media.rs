use super::stage::{self, corners, rect};
use futures::channel::mpsc::{UnboundedReceiver, UnboundedSender, unbounded};
use gpui::{App, BgraImage, Bounds, Corners, ImageFrame, Pixels, RenderImage, Window};
use loom_media::{MAX_LOTTIE_JSON_BYTES, STICKER_REST, loom_media_close, loom_media_duration, loom_media_frame_at, loom_media_frame_count, loom_media_frame_index, loom_media_frame_start, loom_media_height, loom_media_open_lottie_json, loom_media_open_path, loom_media_rest, loom_media_take_still, loom_media_width};
use safer_ffi::prelude::*;
use std::{
    cell::RefCell,
    collections::{HashMap, HashSet},
    sync::{
        Arc, Condvar, LazyLock, Mutex,
        atomic::{AtomicBool, AtomicU64, Ordering},
        mpsc::{Receiver, RecvTimeoutError, Sender, channel},
    },
    time::Duration,
};

mod hosted;
mod pattern;
mod pixels;
mod soft;
mod still;
use soft::{Soft, decoded, reduced};

const WORKERS: usize = 4;
const TICK: f64 = 1. / 60.;

struct Pixmap {
    width: u32,
    height: u32,
    image: Arc<RenderImage>,
}

fn red_and_blue_swapped(pixel: [u8; 4]) -> [u8; 4] {
    let pixel = u32::from_le_bytes(pixel);
    (pixel & 0xff00_ff00 | pixel.rotate_left(16) & 0x00ff_00ff).to_le_bytes()
}

fn swap_red_blue(bytes: &[u8]) -> Vec<u8> {
    bytes.as_chunks().0.iter().map(|&pixel| red_and_blue_swapped(pixel)).collect::<Vec<_>>().into_flattened()
}

impl Pixmap {
    fn from_bgra(width: u32, height: u32, bytes: Vec<u8>) -> Option<Self> {
        let image = BgraImage::keep_premultiplied(width, height, bytes).ok()?;
        Some(Self { width, height, image: Arc::new(RenderImage::from_frames([ImageFrame { image, delay: Duration::ZERO }])) })
    }

    fn from_rgba(width: u32, height: u32, mut bytes: Vec<u8>) -> Option<Self> {
        for pixel in bytes.as_chunks_mut::<4>().0 {
            *pixel = red_and_blue_swapped(*pixel);
        }
        Self::from_bgra(width, height, bytes)
    }

    fn bytes(&self) -> &[u8] {
        self.image.as_bytes(0).unwrap_or_default()
    }
}

struct Decoded {
    pixels: Pixmap,
    reduced: Option<Pixmap>,
}

#[derive(Clone, Copy)]
struct Request {
    generation: u64,
    id: u32,
    ticket: u64,
}

type PendingLottie = Arc<Mutex<Option<Vec<u8>>>>;

enum OpenInput {
    Path(String),
    Lottie(PendingLottie),
}

impl OpenInput {
    fn open(self) -> Option<u64> {
        match self {
            Self::Path(path) => Some(loom_media_open_path(path.as_bytes().into())),
            Self::Lottie(pending) => {
                let json = pending.lock().ok()?.take()?;
                Some(loom_media_open_lottie_json(&json))
            }
        }
    }
}

enum Job {
    Open(Request, OpenInput),
    Frame(Request, u64, i64, bool),
    Reduce(Request, i64, Arc<RenderImage>, (u32, u32)),
}

enum Done {
    Opened(Request, u64),
    Frame(Request, i64, Option<Decoded>),
    Reduced(Request, i64, Option<Pixmap>),
}

struct Pool {
    opens: Mutex<Sender<Job>>,
    frames: [Mutex<Sender<Job>>; WORKERS],
    done: Mutex<(usize, Vec<Done>)>,
    changed: Condvar,
    notify: Mutex<Option<UnboundedSender<()>>>,
}

static POOL: LazyLock<Pool> = LazyLock::new(|| {
    let (opens, receive) = channel();
    let receive = Arc::new(Mutex::new(receive));
    let frames = std::array::from_fn(|_| {
        let receive = receive.clone();
        std::thread::spawn(move || work(|| receive.lock().ok()?.recv().ok()));
        let (send, receive) = channel();
        std::thread::spawn(move || work(|| next_frame(&receive)));
        Mutex::new(send)
    });
    Pool { opens: Mutex::new(opens), frames, done: Mutex::default(), changed: Condvar::new(), notify: Mutex::new(None) }
});

static FAILED: AtomicBool = AtomicBool::new(false);
static GENERATION: AtomicU64 = AtomicU64::new(0);

fn next_frame(jobs: &Receiver<Job>) -> Option<Job> {
    while loom_media_rest() {
        match jobs.recv_timeout(STICKER_REST) {
            Err(RecvTimeoutError::Timeout) => {}
            job => return job.ok(),
        }
    }
    jobs.recv().ok()
}

fn work(mut next: impl FnMut() -> Option<Job>) {
    while let Some(job) = next() {
        let mut done = match job {
            Job::Open(request, input) => {
                if request.generation == GENERATION.load(Ordering::Acquire) {
                    input.open().map(|handle| Done::Opened(request, handle))
                } else {
                    None
                }
            }
            Job::Frame(request, media, tick, softens) => (request.generation == GENERATION.load(Ordering::Acquire))
                .then(|| Done::Frame(request, tick, decoded(media, tick as f64 * TICK, softens))),
            Job::Reduce(request, tick, image, size) => (request.generation == GENERATION.load(Ordering::Acquire))
                .then(|| Done::Reduced(request, tick, reduced(&image, size))),
        };
        let mut stale_handle = 0;
        if let Ok(mut state) = POOL.done.lock() {
            state.0 -= 1;
            if let Some(result) = done.take() {
                let current = GENERATION.load(Ordering::Acquire);
                match result {
                    Done::Opened(request, handle) if request.generation != current => stale_handle = handle,
                    Done::Frame(request, ..) | Done::Reduced(request, ..) if request.generation != current => {}
                    result => state.1.push(result),
                }
            }
        }
        if stale_handle != 0 {
            loom_media_close(stale_handle);
        }
        POOL.changed.notify_all();
        if let Ok(notify) = POOL.notify.lock()
            && let Some(notify) = notify.as_ref()
        {
            let _ = notify.unbounded_send(());
        }
    }
}

fn frame(media: u64, seconds: f64) -> Option<Pixmap> {
    if let Some((width, height, bytes)) = loom_media_take_still(media) {
        return Pixmap::from_rgba(width, height, bytes);
    }
    let (width, height) = (loom_media_width(media), loom_media_height(media));
    let mut data = vec![0; width as usize * height as usize * 4];
    if !loom_media_frame_at(media, seconds, data.as_mut_slice().into()) {
        return None;
    }
    Pixmap::from_rgba(width, height, data)
}

fn submit(job: Job) {
    if let Ok(mut state) = POOL.done.lock() {
        state.0 += 1;
    }
    let jobs = match &job {
        Job::Open(..) => &POOL.opens,
        Job::Frame(request, ..) | Job::Reduce(request, ..) => &POOL.frames[request.id as usize % WORKERS],
    };
    if jobs.lock().is_ok_and(|jobs| jobs.send(job).is_err()) {
        FAILED.store(true, Ordering::Relaxed);
    }
}

pub fn notify() -> UnboundedReceiver<()> {
    let (send, receive) = unbounded();
    if let Ok(mut notify) = POOL.notify.lock() {
        *notify = Some(send);
    }
    receive
}

#[cfg(feature = "capture")]
pub fn wait() -> bool {
    let Ok(state) = POOL.done.lock() else { return false };
    let busy = state.0 > 0 || !state.1.is_empty();
    if FAILED.load(Ordering::Relaxed) || !busy {
        return false;
    }
    POOL.changed.wait_timeout_while(state, Duration::from_secs(20), |s| s.0 > 0).is_ok_and(|(_, late)| !late.timed_out())
}

#[derive(Default)]
struct Media {
    handle: u64,
    ticket: u64,
    failed: bool,
    duration: f64,
    frames: u32,
    size: (u32, u32),
    wanted: Option<i64>,
    tick: i64,
    pixels: Option<Pixmap>,
    prepared: HashMap<(u32, u8), Arc<RenderImage>>,
    used: HashSet<(u32, u8)>,
    painted: bool,
    idle: u32,
    softens: bool,
    reducing: bool,
    reduced: Option<Pixmap>,
    soft: Vec<Soft>,
    texture: Option<pattern::Texture>,
}

impl Media {
    fn request(&self, generation: u64, id: u32) -> Request {
        Request { generation, id, ticket: self.ticket }
    }

    fn needs(&self, tick: i64) -> bool {
        self.handle != hosted::HANDLE && self.wanted.is_none() && !self.failed && (self.pixels.is_none() || !self.shows(tick))
    }

    fn shows(&self, tick: i64) -> bool {
        let index = |tick: i64| loom_media_frame_index(self.handle, tick as f64 * TICK);
        self.tick == tick || index(self.tick) == index(tick)
    }
}

#[derive(Default)]
struct Store {
    generation: u64,
    last_ticket: u64,
    vacant: Vec<u32>,
    samples: HashMap<u32, Vec<u32>>,
    pending_lottie: HashMap<u32, PendingLottie>,
    items: Vec<Media>,
    paths: HashMap<String, u32>,
    retired: Vec<Arc<RenderImage>>,
}

impl Store {
    fn place(&mut self, media: Media) -> u32 {
        if let Some(id) = self.vacant.pop() {
            self.items[id as usize] = media;
            return id;
        }
        let id = self.items.len() as u32;
        self.items.push(media);
        id
    }

    fn release(&mut self, index: u32) {
        if let Some(pending) = self.pending_lottie.remove(&index)
            && let Ok(mut json) = pending.lock()
        {
            json.take();
        }
        let mut media = std::mem::take(&mut self.items[index as usize]);
        if media.handle != 0 {
            loom_media_close(media.handle);
        }
        self.retired.extend(media.prepared.drain().map(|(_, image)| image));
        media.retire_soft(&mut self.retired);
        self.vacant.push(index);
    }
}

thread_local! {
    static STORE: RefCell<Store> = RefCell::default();
}

pub struct Draw {
    pub bounds: Bounds<Pixels>,
    pub image: Bounds<Pixels>,
    pub radii: Corners<Pixels>,
    pub data: Arc<RenderImage>,
}

impl PartialEq for Draw {
    fn eq(&self, other: &Self) -> bool {
        self.bounds == other.bounds && self.image == other.image && self.radii == other.radii && Arc::ptr_eq(&self.data, &other.data)
    }
}

impl Draw {
    #[cfg(test)]
    pub fn data(&self) -> Arc<RenderImage> {
        Arc::clone(&self.data)
    }

    pub fn whole(bounds: Bounds<Pixels>, data: Arc<RenderImage>) -> Self {
        Self { bounds, image: bounds, radii: Corners::default(), data }
    }

    pub fn fitted(bounds: Bounds<Pixels>, radii: Corners<Pixels>, data: Arc<RenderImage>) -> Self {
        Self {
            bounds,
            image: bounds,
            radii,
            data,
        }
    }

    pub fn paint(&self, window: &mut Window) {
        if let Err(e) = window.paint_image(self.bounds, self.image, self.radii, self.data.clone(), 0, false) {
            eprintln!("Loom image: {e}");
        }
    }
}

pub fn count() -> u32 {
    STORE.with_borrow(|s| s.items.len() as u32)
}

#[cfg(test)]
pub fn cpu_bytes() -> usize {
    STORE.with_borrow(|s| {
        s.items.iter().fold(0, |sum, media| {
            let Some(pixmap) = &media.pixels else { return sum };
            let copies = media.prepared.values().filter(|image| {
                !Arc::ptr_eq(&pixmap.image, image)
            }).count();
            sum + crate::budget::pixmap_bytes(pixmap.width, pixmap.height) * (1 + copies)
        })
    })
}

pub fn reset() {
    pixels::reset();
    let next = GENERATION.fetch_add(1, Ordering::AcqRel) + 1;
    STORE.with_borrow_mut(|s| {
        s.generation = next;
        for media in s.items.drain(..) {
            if !matches!(media.handle, 0 | hosted::HANDLE) {
                loom_media_close(media.handle);
            }
        }
        s.vacant.clear();
        s.samples.clear();
        for pending in s.pending_lottie.drain().map(|(_, pending)| pending) {
            if let Ok(mut json) = pending.lock() { json.take(); }
        }
        s.paths.clear();
        s.retired.clear();
    });
    let stale = POOL.done.lock().map(|mut s| std::mem::take(&mut s.1)).unwrap_or_default();
    for result in stale {
        if let Done::Opened(_, handle) = result
            && handle != 0
        {
            loom_media_close(handle);
        }
    }
}

pub fn retire(image: Arc<RenderImage>) {
    STORE.with_borrow_mut(|s| s.retired.push(image));
}

fn apply(done: Vec<Done>) -> Vec<Arc<RenderImage>> {
    STORE.with_borrow_mut(|s| {
        for result in done {
            match result {
                Done::Opened(request, handle) => {
                    if request.generation != s.generation {
                        if handle != 0 {
                            loom_media_close(handle);
                        }
                        continue;
                    }
                    let Some(media) = s.items.get_mut(request.id as usize).filter(|media| media.ticket == request.ticket) else {
                        if handle != 0 {
                            loom_media_close(handle);
                        }
                        continue;
                    };
                    s.pending_lottie.remove(&request.id);
                    if media.handle != 0 && media.handle != handle {
                        loom_media_close(media.handle);
                    }
                    media.handle = handle;
                    media.failed = handle == 0;
                    media.duration = loom_media_duration(handle);
                    media.frames = loom_media_frame_count(handle);
                    media.size = (loom_media_width(handle), loom_media_height(handle));
                }
                Done::Reduced(request, tick, reduced) => {
                    if request.generation == s.generation
                        && let Some(media) = s.items.get_mut(request.id as usize)
                        && media.ticket == request.ticket
                        && media.tick == tick
                        && media.reducing
                    {
                        media.reduced = reduced;
                        media.reducing = false;
                    }
                }
                Done::Frame(request, tick, decoded) => {
                    if request.generation != s.generation {
                        continue;
                    }
                    let Some(media) = s.items.get_mut(request.id as usize).filter(|media| media.ticket == request.ticket) else { continue };
                    media.wanted = None;
                    media.tick = tick;
                    if let Some(Decoded { pixels, reduced }) = decoded {
                        media.pixels = Some(pixels);
                        media.reduced = reduced;
                        media.reducing = false;
                        s.retired.extend(media.prepared.drain().map(|(_, image)| image));
                        media.used.clear();
                    } else {
                        media.failed = media.pixels.is_none();
                    }
                }
            }
        }
        std::mem::take(&mut s.retired)
    })
}

fn retire_idle(store: &mut Store) {
    for media in &mut store.items {
        if media.painted {
            media.idle = 0;
            store.retired.extend(
                media
                    .prepared
                    .extract_if(|key, _| !media.used.contains(key))
                    .map(|(_, image)| image),
            );
        } else {
            media.idle = media.idle.saturating_add(1);
            if media.idle >= crate::budget::PREPARED_IDLE_SWEEPS {
                store
                    .retired
                    .extend(media.prepared.drain().map(|(_, image)| image));
            }
        }
        media.used.clear();
        media.painted = false;
        media.retire_soft(&mut store.retired);
        media.retire_texture();
    }
}

pub fn sweep(cx: &mut App, window: &mut Window) {
    let done = POOL.done.lock().map(|mut s| std::mem::take(&mut s.1)).unwrap_or_default();
    let mut retired = apply(done);
    STORE.with_borrow_mut(|s| {
        retire_idle(s);
        retired.extend(std::mem::take(&mut s.retired));
    });
    retired.extend(pixels::sweep());
    for image in retired {
        cx.drop_image(image, Some(window));
    }
}

fn prepare(pixels: &Pixmap, tint: u32, opacity: u8) -> Option<Arc<RenderImage>> {
    let [tr, tg, tb, ta] = tint.to_be_bytes();
    if ta == 0 && opacity == 255 {
        return Some(Arc::clone(&pixels.image));
    }
    let strength = u32::from(opacity) * if ta > 0 { u32::from(ta) } else { 255 } / 255;
    let source = pixels.bytes();
    let data = if ta > 0 {
        let tinted: [[u8; 4]; 256] = std::array::from_fn(|alpha| {
            let alpha = alpha as u32;
            let channel = |color| (u32::from(color) * alpha / 255 * strength / 255) as u8;
            [channel(tb), channel(tg), channel(tr), (alpha * strength / 255) as u8]
        });
        source.as_chunks::<4>().0.iter().map(|p| tinted[usize::from(p[3])]).collect::<Vec<_>>().into_flattened()
    } else {
        let mut data = source.to_vec();
        for channel in &mut data {
            *channel = (u32::from(*channel) * strength / 255) as u8;
        }
        data
    };
    let image = BgraImage::keep_premultiplied(pixels.width, pixels.height, data).ok()?;
    Some(Arc::new(RenderImage::from_frames([ImageFrame { image, delay: Duration::ZERO }])))
}

fn open_path(path: &str) -> u32 {
    STORE.with_borrow_mut(|s| {
        if let Some(id) = s.paths.get(path) {
            return id + 1;
        }
        let id = s.items.len() as u32;
        s.items.push(Media::default());
        s.paths.insert(path.to_owned(), id);
        submit(Job::Open(Request { generation: s.generation, id, ticket: 0 }, OpenInput::Path(path.to_owned())));
        id + 1
    })
}

#[ffi_export]
pub fn loom_image_open(path: char_p::Ref<'_>) -> u32 {
    open_path(path.to_str())
}

#[ffi_export]
pub fn loom_image_lottie_limit() -> usize {
    MAX_LOTTIE_JSON_BYTES
}

#[derive_ReprC]
#[repr(C)]
#[derive(Clone, Copy, Default)]
pub struct LottieImage {
    pub id: u32,
    pub ticket: u64,
}

#[ffi_export]
pub fn loom_image_open_lottie(json: Option<safer_ffi::slice::Ref<'_, u8>>) -> LottieImage {
    let Some(json) = json.filter(|data| !data.is_empty() && data.len() <= MAX_LOTTIE_JSON_BYTES) else { return LottieImage::default() };
    STORE.with_borrow_mut(|s| {
        let Some(ticket) = s.last_ticket.checked_add(1) else { return LottieImage::default() };
        s.last_ticket = ticket;
        let id = s.place(Media { ticket, ..Media::default() });
        let request = Request { generation: s.generation, id, ticket };
        let pending = Arc::new(Mutex::new(Some(json.to_vec())));
        s.pending_lottie.insert(id, Arc::clone(&pending));
        submit(Job::Open(request, OpenInput::Lottie(pending)));
        LottieImage { id: id + 1, ticket }
    })
}

#[ffi_export]
pub fn loom_image_lottie_exists(image: LottieImage) -> bool {
    image.ticket != 0 && read(image.id, |media| media.ticket == image.ticket)
}

#[ffi_export]
pub fn loom_image_close_lottie(image: LottieImage) {
    if image.ticket == 0 { return }
    STORE.with_borrow_mut(|s| {
        let index = image.id.wrapping_sub(1);
        if !s.items.get(index as usize).is_some_and(|media| media.ticket == image.ticket) { return }
        if let Some(samples) = s.samples.remove(&index) {
            for sample in samples { s.release(sample); }
        }
        s.release(index);
    });
}

fn read<T: Default>(id: u32, f: impl FnOnce(&Media) -> T) -> T {
    STORE.with_borrow(|s| s.items.get(id.wrapping_sub(1) as usize).map_or_else(T::default, f))
}

#[ffi_export]
pub fn loom_image_state(id: u32) -> u32 {
    read(id, |m| if m.failed { 2 } else { u32::from(m.handle != 0 || m.pixels.is_some()) })
}

#[ffi_export]
pub fn loom_image_width(id: u32) -> u32 {
    read(id, |m| m.size.0)
}

#[ffi_export]
pub fn loom_image_height(id: u32) -> u32 {
    read(id, |m| m.size.1)
}

#[ffi_export]
pub fn loom_image_duration(id: u32) -> f64 {
    read(id, |m| m.duration)
}

#[ffi_export]
pub fn loom_image_frame_count(id: u32) -> u32 {
    read(id, |m| m.frames)
}

#[ffi_export]
pub fn loom_image_frame_start(id: u32, index: u32) -> f64 {
    read(id, |m| loom_media_frame_start(m.handle, index))
}

fn playback_tick(time: f64, duration: f64) -> i64 {
    if !time.is_finite() || time <= 0. || duration <= 0. {
        return 0;
    }
    if time == (time / duration).round() * duration {
        return 0;
    }
    let position = time % duration;
    let loop_start = time - position;
    let nearest = (position / TICK).round();
    let boundary = nearest * TICK;
    nearest as i64 - i64::from(boundary >= duration || time < loop_start + boundary)
}

#[ffi_export]
pub fn loom_image_paint(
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
    a: f32,
    b: f32,
    c: f32,
    d: f32,
    tint: u32,
    opacity: f32,
) -> bool {
    let data = STORE.with_borrow_mut(|s| {
        let index = id.wrapping_sub(1);
        let media = s.items.get_mut(index as usize)?;
        if media.handle == 0 && media.pixels.is_none() {
            return None;
        }
        let tick = playback_tick(time, media.duration);
        if media.needs(tick) {
            media.wanted = Some(tick);
            submit(Job::Frame(media.request(s.generation, index), media.handle, tick, media.softens));
        }
        media.painted = true;
        media.idle = 0;
        let tint = if tint & 0xff == 0 { 0 } else { tint };
        let key = (tint, (opacity.clamp(0., 1.) * 255.).round() as u8);
        media.used.insert(key);
        if let Some(image) = media.prepared.get(&key) {
            return Some(image.clone());
        }
        let pixels = media.pixels.as_ref()?;
        let image = prepare(pixels, tint, key.1)?;
        if media.prepared.len() >= crate::budget::PREPARED_COPY_CAP {
            let neutral = media.prepared.remove(&(0, 255));
            s.retired.extend(media.prepared.drain().map(|(_, image)| image));
            if let Some(neutral) = neutral {
                media.prepared.insert((0, 255), neutral);
            }
        }
        media.prepared.insert(key, image.clone());
        Some(image)
    });
    let Some(data) = data else { return false };
    stage::image(Draw { bounds: rect(x, y, w, h), image: rect(ix, iy, iw, ih), radii: corners(a, b, c, d), data });
    true
}

#[cfg(test)]
pub mod tests {
    use super::*;
    use gpui::RenderImage;
    use loom_media::loom_media_open_bytes;
    use std::{thread, time::Duration};

    const SAMPLE_PNG: &[u8] = include_bytes!("../../../media/fixtures/sample.png");
    static TEST_LOCK: Mutex<()> = Mutex::new(());

    pub fn exclusive() -> std::sync::MutexGuard<'static, ()> {
        TEST_LOCK.lock().unwrap_or_else(|e| e.into_inner())
    }

    fn fixture(name: &str) -> String {
        std::path::Path::new(env!("CARGO_MANIFEST_DIR"))
            .join("../media/fixtures")
            .join(name)
            .to_string_lossy()
            .into_owned()
    }

    fn drain() {
        let done = POOL
            .done
            .lock()
            .map(|mut s| std::mem::take(&mut s.1))
            .unwrap_or_default();
        let _ = apply(done);
    }

    pub fn wait_until(mut ready: impl FnMut() -> bool) {
        for _ in 0..200 {
            drain();
            if ready() {
                return;
            }
            thread::sleep(Duration::from_millis(10));
        }
        panic!("media job timed out");
    }

    fn dummy_image(width: u32, height: u32) -> Arc<RenderImage> {
        let pixels = vec![0; crate::budget::pixmap_bytes(width, height)];
        let image = BgraImage::from_bgra(width, height, pixels).unwrap();
        Arc::new(RenderImage::from_frames([ImageFrame {
            image,
            delay: Duration::ZERO,
        }]))
    }

    fn open_sample() -> u64 {
        let handle = loom_media_open_bytes(SAMPLE_PNG.into());
        assert_ne!(handle, 0);
        assert!(loom_media_width(handle) > 0);
        handle
    }

    #[test]
    fn reset_closes_open_and_pending_handles() {
        let _guard = exclusive();
        reset();
        let generation = STORE.with_borrow(|s| s.generation);
        let active = open_sample();
        let queued = open_sample();
        STORE.with_borrow_mut(|s| {
            s.items.push(Media::default());
        });
        apply(vec![Done::Opened(Request { generation, id: 0, ticket: 0 }, active)]);
        assert_eq!(loom_image_width(1), loom_media_width(active));
        if let Ok(mut done) = POOL.done.lock() {
            done.1.push(Done::Opened(Request { generation, id: 1, ticket: 0 }, queued));
        }
        reset();
        assert_eq!(count(), 0);
        assert_eq!(loom_media_width(active), 0);
        assert_eq!(loom_media_width(queued), 0);
    }

    #[test]
    fn stale_completions_do_not_overwrite_new_session_and_close_handles() {
        let _guard = exclusive();
        reset();
        let old_generation = STORE.with_borrow(|s| s.generation);
        let stale_handle = open_sample();
        reset();
        let new_generation = STORE.with_borrow(|s| s.generation);
        assert_ne!(old_generation, new_generation);
        let current_handle = open_sample();
        STORE.with_borrow_mut(|s| {
            let mut media = Media::default();
            media.wanted = Some(3);
            s.items.push(media);
        });
        apply(vec![
            Done::Opened(Request { generation: new_generation, id: 0, ticket: 0 }, current_handle),
            Done::Opened(Request { generation: old_generation, id: 0, ticket: 0 }, stale_handle),
            Done::Frame(
                Request { generation: old_generation, id: 0, ticket: 0 },
                99,
                Some(Decoded { pixels: Pixmap::from_rgba(1, 1, vec![255; 4]).unwrap(), reduced: None }),
            ),
        ]);
        assert_eq!(loom_media_width(stale_handle), 0);
        assert_eq!(loom_media_width(current_handle), 64);
        STORE.with_borrow(|s| {
            let media = &s.items[0];
            assert_eq!(media.handle, current_handle);
            assert_eq!(media.wanted, Some(3));
            assert_eq!(media.tick, 0);
            assert!(media.pixels.is_none());
        });
        reset();
        assert_eq!(loom_media_width(current_handle), 0);
    }

    #[test]
    fn released_lottie_ticket_cannot_replace_the_reused_slot() {
        let _guard = exclusive();
        reset();
        let stale_handle = open_sample();
        let current_handle = open_sample();
        let generation = STORE.with_borrow_mut(|s| {
            s.items.push(Media { ticket: 1, ..Media::default() });
            s.generation
        });
        let stale = LottieImage { id: 1, ticket: 1 };
        loom_image_close_lottie(stale);
        STORE.with_borrow_mut(|s| {
            assert_eq!(s.vacant.pop(), Some(0));
            s.items[0] = Media { ticket: 2, ..Media::default() };
        });
        assert!(!loom_image_lottie_exists(stale));
        loom_image_close_lottie(stale);
        apply(vec![
            Done::Opened(Request { generation, id: 0, ticket: 2 }, current_handle),
            Done::Opened(Request { generation, id: 0, ticket: 1 }, stale_handle),
            Done::Frame(
                Request { generation, id: 0, ticket: 1 },
                99,
                Some(Decoded { pixels: Pixmap::from_bgra(1, 1, vec![255; 4]).unwrap(), reduced: None }),
            ),
        ]);
        assert_eq!(loom_media_width(stale_handle), 0);
        assert!(loom_media_width(current_handle) > 0);
        STORE.with_borrow(|s| {
            let media = &s.items[0];
            assert_eq!(media.handle, current_handle);
            assert!(media.pixels.is_none());
        });
        loom_image_close_lottie(LottieImage { id: 1, ticket: 2 });
        assert_eq!(loom_media_width(current_handle), 0);
        reset();
    }

    #[test]
    fn closing_or_resetting_a_lottie_drops_queued_json_before_it_opens() {
        let _guard = exclusive();
        reset();
        let queued = |ticket| {
            let pending = Arc::new(Mutex::new(Some(vec![b'{'])));
            let id = STORE.with_borrow_mut(|s| {
                let index = s.place(Media { ticket, ..Media::default() });
                s.pending_lottie.insert(index, Arc::clone(&pending));
                index + 1
            });
            (LottieImage { id, ticket }, OpenInput::Lottie(pending))
        };
        let (closed, cancelled) = queued(1);
        loom_image_close_lottie(closed);
        let (reopened, pending) = queued(2);
        assert_eq!(closed.id, reopened.id);
        assert!(cancelled.open().is_none());
        assert_eq!(pending.open(), Some(0));

        let (_, cancelled_by_reset) = queued(3);
        reset();
        assert!(cancelled_by_reset.open().is_none());
    }

    #[test]
    fn closing_a_registered_lottie_releases_its_sampled_images() {
        let _guard = exclusive();
        reset();
        let image = LottieImage { id: 1, ticket: 1 };
        STORE.with_borrow_mut(|s| {
            assert_eq!(s.place(Media { ticket: 1, ..Media::default() }), 0);
        });
        let pixels = [0, 0, 255, 255];
        let sample = still::loom_image_lottie_sample(image, pixels.as_slice().into(), 1);
        assert_ne!(sample, 0);
        assert_eq!(loom_image_width(sample), 1);
        loom_image_close_lottie(image);
        assert_eq!(loom_image_width(sample), 0);
        assert_eq!(still::loom_image_lottie_sample(image, pixels.as_slice().into(), 1), 0);
        STORE.with_borrow(|s| assert_eq!(s.vacant, vec![sample - 1, image.id - 1]));
        reset();
    }

    #[test]
    fn playback_ticks_do_not_advance_before_the_boundary() {
        for start in [0., 1., 2., 60.] {
            for tick in 1..60 {
                let time = start + tick as f64 * TICK;
                assert_eq!(playback_tick(time.next_down(), 1.), tick - 1);
                assert_eq!(playback_tick(time, 1.), tick);
            }
        }
        assert_eq!(playback_tick(4.5_f64.next_down(), 0.9), 53);
        assert_eq!(playback_tick(4.5, 0.9), 0);
        assert_eq!(playback_tick(1., 0.), 0);
        for time in [-1., 0., f64::NAN, f64::INFINITY, f64::NEG_INFINITY] {
            assert_eq!(playback_tick(time, 1.), 0);
        }
    }

    #[test]
    fn looping_gif_changes_frames_at_the_same_tick_on_each_pass() {
        let _guard = exclusive();
        reset();
        let id = open_path(&fixture("sample.gif"));
        wait_until(|| loom_image_state(id) == 1);
        assert_eq!(loom_image_frame_count(id), 4);
        let handle = read(id, |media| media.handle);
        for (time, expected_tick) in [(0.3, 18), (2.299999, 17), (2.3, 18), (3., 0)] {
            loom_image_paint(id, time, 0., 0., 64., 48., 0., 0., 64., 48., 0., 0., 0., 0., 0, 1.);
            wait_until(|| read(id, |media| media.wanted.is_none()));
            let expected = frame(handle, loom_media::loom_media_clock(handle, time, true)).unwrap();
            let actual = read(id, |media| {
                let same_frame = media.pixels.as_ref().map(Pixmap::bytes) == Some(expected.bytes());
                (media.tick, same_frame)
            });
            assert_eq!(actual, (expected_tick, true), "time {time}");
        }
        reset();
        stage::reset();
    }

    #[test]
    fn reset_closes_decoded_media_and_releases_cpu_copies() {
        let _guard = exclusive();
        reset();
        let id = open_path(&fixture("sample.png"));
        assert_ne!(id, 0);
        wait_until(|| loom_image_state(id) == 1);
        assert_eq!(loom_image_frame_count(id), 1);
        STORE.with_borrow_mut(|s| {
            let media = &s.items[0];
            submit(Job::Frame(media.request(s.generation, 0), media.handle, 0, false));
        });
        wait_until(|| STORE.with_borrow(|s| s.items[0].pixels.is_some()));
        let decoded = cpu_bytes();
        assert!(decoded > 0);
        STORE.with_borrow_mut(|s| {
            let media = &mut s.items[0];
            let (w, h) = media.size;
            media.prepared.insert((0, 255), dummy_image(w, h));
            media.prepared.insert((1, 255), dummy_image(w, h));
        });
        assert_eq!(cpu_bytes(), decoded * 3);
        reset();
        assert_eq!(count(), 0);
        assert_eq!(cpu_bytes(), 0);
        assert_eq!(loom_image_state(id), 0);
    }

    fn paint_at(id: u32, time: f64) -> bool {
        loom_image_paint(id, time, 0., 0., 64., 48., 0., 0., 64., 48., 0., 0., 0., 0., 0, 1.)
    }

    #[test]
    fn a_painted_still_is_held_once_and_never_decoded_again() {
        let _guard = exclusive();
        reset();
        let id = open_path(&fixture("sample.png"));
        wait_until(|| paint_at(id, 0.));
        let handle = STORE.with_borrow(|s| s.items[0].handle);
        assert_eq!(loom_media_width(handle), 0);
        for step in 0..500 {
            assert!(paint_at(id, step as f64 * 0.7), "step {step}");
            for _ in 0..step % 4 {
                STORE.with_borrow_mut(retire_idle);
            }
            assert!(STORE.with_borrow(|s| s.items[0].wanted.is_none()));
            assert_eq!(cpu_bytes(), crate::budget::pixmap_bytes(64, 48));
        }
        assert_eq!((loom_image_state(id), loom_image_width(id), loom_image_height(id)), (1, 64, 48));
        reset();
        assert_eq!((count(), cpu_bytes()), (0, 0));
    }

    #[test]
    fn a_slow_animation_asks_for_a_picture_only_when_it_changes() {
        let _guard = exclusive();
        reset();
        let id = open_path(&fixture("sample.gif"));
        wait_until(|| paint_at(id, 0.));
        let handle = STORE.with_borrow(|s| s.items[0].handle);
        let mut asked = Vec::new();
        for tick in 0..120 {
            let time = f64::from(tick) * TICK;
            assert!(paint_at(id, time));
            if STORE.with_borrow(|s| s.items[0].wanted.is_some()) {
                asked.push(tick);
                wait_until(|| STORE.with_borrow(|s| s.items[0].wanted.is_none()));
                assert!(paint_at(id, time));
            }
            let expected = frame(handle, loom_media::loom_media_clock(handle, time, true)).unwrap();
            STORE.with_borrow(|s| assert_eq!(s.items[0].pixels.as_ref().unwrap().bytes(), expected.bytes(), "tick {tick}"));
        }
        assert_eq!(asked, [6, 18, 36, 60, 66, 78, 96]);
        reset();
    }

    #[test]
    fn a_waiting_worker_releases_its_stickers() {
        let handle = loom_media_open_path(fixture("plane.tgs").as_bytes().into());
        for tick in 0..2 {
            assert!(frame(handle, f64::from(tick) * TICK).is_some());
        }
        assert!(loom_media_rest());
        let (send, receive) = channel();
        thread::spawn(move || {
            thread::sleep(STICKER_REST * 5 / 2);
            send.send(Job::Frame(Request { generation: 0, id: 0, ticket: 0 }, handle, 2, false))
        });
        assert!(next_frame(&receive).is_some());
        assert!(!loom_media_rest());
        loom_media_close(handle);
    }

    #[test]
    fn a_painted_animation_keeps_its_decoder() {
        let _guard = exclusive();
        reset();
        let id = open_path(&fixture("sample.gif"));
        wait_until(|| paint_at(id, 0.));
        let shown = || STORE.with_borrow(|s| s.items[0].tick);
        wait_until(|| paint_at(id, 0.5) && shown() == playback_tick(0.5, 1.));
        let handle = STORE.with_borrow(|s| s.items[0].handle);
        assert_ne!(loom_media_width(handle), 0);
        reset();
        assert_eq!(loom_media_width(handle), 0);
    }

    #[test]
    fn opaque_paint_reuses_decoded_pixels_and_caches_one_neutral_key() {
        let _guard = exclusive();
        reset();
        let handle = open_sample();
        STORE.with_borrow_mut(|s| {
            s.items.push(Media {
                handle,
                pixels: Pixmap::from_rgba(1, 1, vec![96, 48, 16, 255]),
                ..Media::default()
            });
        });
        for tint in [0, 0x12345600] {
            assert!(loom_image_paint(1, 0., 0., 0., 1., 1., 0., 0., 1., 1., 0., 0., 0., 0., tint, 1.));
        }
        STORE.with_borrow_mut(|s| {
            let media = &mut s.items[0];
            let pixels = media.pixels.as_ref().unwrap();
            let painted = &media.prepared[&(0, 255)];
            assert!(Arc::ptr_eq(&pixels.image, painted));
            assert_eq!(painted.as_bytes(0).unwrap(), [16, 48, 96, 255]);
            assert_eq!(media.prepared.len(), 1);
            assert_eq!(prepare(pixels, 0, 128).unwrap().as_bytes(0).unwrap(), [8, 24, 48, 128]);
            assert_eq!(prepare(pixels, 0x123456ff, 255).unwrap().as_bytes(0).unwrap(), [86, 52, 18, 255]);
        });
        assert_eq!(cpu_bytes(), 4);
        STORE.with_borrow_mut(|s| {
            let media = &mut s.items[0];
            for opacity in 0..crate::budget::PREPARED_COPY_CAP - 1 {
                media.prepared.insert((0, opacity as u8), dummy_image(1, 1));
            }
        });
        assert!(loom_image_paint(1, 0., 0., 0., 1., 1., 0., 0., 1., 1., 0., 0., 0., 0., 0, 0.53));
        STORE.with_borrow(|s| {
            let cache = &s.items[0].prepared;
            assert_eq!(cache.len(), 2);
            assert!(!s.retired.iter().any(|retired| Arc::ptr_eq(retired, &cache[&(0, 255)])));
        });
        reset();
    }

    #[test]
    fn neutral_translucent_frame_retains_only_the_decoded_buffer() {
        let _guard = exclusive();
        reset();
        let bytes = vec![50, 25, 11, 101, 0, 0, 0, 0];
        let buffer = bytes.as_ptr();
        let pixels = Pixmap::from_rgba(2, 1, bytes).unwrap();
        let neutral = prepare(&pixels, 0, 255).unwrap();
        assert_eq!(neutral.as_bytes(0).unwrap().as_ptr(), buffer);
        assert_eq!(neutral.as_bytes(0).unwrap(), [11, 25, 50, 101, 0, 0, 0, 0]);
        STORE.with_borrow_mut(|s| {
            s.items.push(Media {
                pixels: Some(pixels),
                prepared: HashMap::from([((0, 255), neutral.clone())]),
                ..Media::default()
            });
        });
        assert_eq!(cpu_bytes(), 8);
        STORE.with_borrow_mut(|s| {
            retire_idle(s);
            assert!(s.items[0].prepared.is_empty());
            let pixels = s.items[0].pixels.as_ref().unwrap();
            assert!(Arc::ptr_eq(&neutral, &prepare(pixels, 0, 255).unwrap()));
        });
        reset();
    }

    #[test]
    fn decoded_pixels_swap_only_red_and_blue_at_every_length() {
        for width in 1..=67_u32 {
            let rgba: Vec<u8> = (0..width * 4).map(|i| (i * 37 % 251) as u8).collect();
            let bgra: Vec<u8> = rgba.as_chunks::<4>().0.iter().flat_map(|&[r, g, b, a]| [b, g, r, a]).collect();
            assert_eq!(Pixmap::from_rgba(width, 1, rgba).unwrap().bytes(), bgra);
        }
        assert!(Pixmap::from_rgba(2, 1, vec![0; 4]).is_none());
    }

    #[test]
    fn a_faded_copy_scales_every_premultiplied_channel_and_leaves_the_original() {
        let mut bytes = Vec::new();
        for a in 0..=u8::MAX {
            for c in 0..=a {
                bytes.extend_from_slice(&[c, a - c, c / 2, a]);
            }
        }
        let width = u32::try_from(bytes.len() / 4).unwrap();
        let pixels = Pixmap::from_rgba(width, 1, bytes).unwrap();
        let neutral = prepare(&pixels, 0, 255).unwrap();
        for opacity in [0, 1, 17, 128, 254] {
            let expected: Vec<u8> = neutral.as_bytes(0).unwrap().iter().map(|&channel| (u32::from(channel) * u32::from(opacity) / 255) as u8).collect();
            assert_eq!(prepare(&pixels, 0, opacity).unwrap().as_bytes(0).unwrap(), expected);
        }
        assert!(Arc::ptr_eq(&neutral, &prepare(&pixels, 0, 255).unwrap()));
    }

    #[test]
    fn translucent_preparations_preserve_premultiplied_rounding() {
        let pixels = Pixmap::from_rgba(1, 1, vec![50, 25, 11, 101]).unwrap();
        let neutral = prepare(&pixels, 0, 255).unwrap();
        let faded = prepare(&pixels, 0, 17).unwrap();
        assert_eq!(neutral.as_bytes(0).unwrap(), [11, 25, 50, 101]);
        assert_eq!(faded.as_bytes(0).unwrap(), [0, 1, 3, 6]);
    }

    #[test]
    fn idle_media_drops_prepared_images_after_one_sweep() {
        let _guard = exclusive();
        reset();
        STORE.with_borrow_mut(|s| {
            s.items.push(Media {
                pixels: Pixmap::from_rgba(8, 8, vec![0; 8 * 8 * 4]),
                prepared: HashMap::from([
                    ((0, 255), dummy_image(8, 8)),
                    ((0, 128), dummy_image(8, 8)),
                ]),
                used: HashSet::from([(0, 255), (0, 128)]),
                painted: true,
                ..Media::default()
            });
        });
        assert_eq!(cpu_bytes(), 3 * 8 * 8 * 4);
        STORE.with_borrow_mut(retire_idle);
        assert_eq!(cpu_bytes(), 3 * 8 * 8 * 4);
        STORE.with_borrow_mut(retire_idle);
        assert_eq!(cpu_bytes(), 8 * 8 * 4);
        STORE.with_borrow(|s| assert!(s.items[0].prepared.is_empty()));
        reset();
    }

    #[test]
    fn fading_image_keeps_prepared_copies_bounded_across_frames() {
        let _guard = exclusive();
        reset();
        let id = open_path(&fixture("sample.png"));
        assert_ne!(id, 0);
        wait_until(|| loom_image_state(id) == 1);
        let width = 512;
        let height = 512;
        let pixmap = crate::budget::pixmap_bytes(width, height);
        STORE.with_borrow_mut(|s| {
            let media = &mut s.items[0];
            media.size = (width, height);
            media.tick = 0;
            media.pixels = Pixmap::from_rgba(width, height, vec![255; pixmap]);
        });
        let mut peak_copies = 0;
        let mut peak_bytes = 0;
        for step in 0..64 {
            let opacity = 1. - step as f32 / 63.;
            assert!(loom_image_paint(
                id,
                0.,
                0.,
                0.,
                width as f32,
                height as f32,
                0.,
                0.,
                width as f32,
                height as f32,
                0.,
                0.,
                0.,
                0.,
                0,
                opacity,
            ));
            let copies = STORE.with_borrow(|s| s.items[0].prepared.len());
            peak_copies = peak_copies.max(copies);
            peak_bytes = peak_bytes.max(cpu_bytes());
            assert!(copies <= crate::budget::PREPARED_COPY_CAP);
            STORE.with_borrow_mut(retire_idle);
            let retained = STORE.with_borrow(|s| s.items[0].prepared.len());
            assert!(retained <= 1);
            assert_eq!(cpu_bytes(), if step == 0 { pixmap } else { pixmap * 2 });
        }
        assert!(peak_copies <= crate::budget::PREPARED_COPY_CAP);
        assert!(peak_bytes <= pixmap * (1 + crate::budget::PREPARED_COPY_CAP));
        STORE.with_borrow_mut(|s| {
            s.items[0].prepared.clear();
            s.items[0].used.clear();
        });
        for step in 0..40 {
            let opacity = step as f32 / 255.;
            assert!(loom_image_paint(
                id,
                0.,
                0.,
                0.,
                width as f32,
                height as f32,
                0.,
                0.,
                width as f32,
                height as f32,
                0.,
                0.,
                0.,
                0.,
                0,
                opacity,
            ));
            assert!(STORE.with_borrow(|s| s.items[0].prepared.len()) <= crate::budget::PREPARED_COPY_CAP);
        }
        reset();
    }

    #[test]
    fn retire_idle_moves_unused_prepared_variants_to_retired_and_keeps_used_ones() {
        let kept_a = dummy_image(2, 2);
        let kept_b = dummy_image(2, 2);
        let stale_a = dummy_image(2, 2);
        let stale_b = dummy_image(2, 2);
        let stale_a_ptr = Arc::as_ptr(&stale_a);
        let stale_b_ptr = Arc::as_ptr(&stale_b);
        let mut store = Store::default();
        store.items.push(Media {
            prepared: HashMap::from([
                ((0, 255), Arc::clone(&kept_a)),
                ((0x3390ecff, 255), Arc::clone(&kept_b)),
                ((0, 128), stale_a),
                ((0xff0000ff, 64), stale_b),
            ]),
            used: HashSet::from([(0, 255), (0x3390ecff, 255)]),
            painted: true,
            idle: 5,
            ..Media::default()
        });
        retire_idle(&mut store);
        let media = &store.items[0];
        assert_eq!(media.idle, 0);
        assert!(!media.painted);
        assert!(media.used.is_empty());
        assert_eq!(media.prepared.len(), 2);
        assert!(Arc::ptr_eq(&media.prepared[&(0, 255)], &kept_a));
        assert!(Arc::ptr_eq(&media.prepared[&(0x3390ecff, 255)], &kept_b));
        assert_eq!(store.retired.len(), 2);
        assert!(store.retired.iter().all(|img| Arc::strong_count(img) == 1));
        let mut retired_ptrs: Vec<_> = store.retired.iter().map(Arc::as_ptr).collect();
        let mut expected_ptrs = vec![stale_a_ptr, stale_b_ptr];
        retired_ptrs.sort();
        expected_ptrs.sort();
        assert_eq!(retired_ptrs, expected_ptrs);
    }
}
