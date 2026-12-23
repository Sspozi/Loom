mod damage;
mod frame;
mod list;
mod paint;

use anyhow::{Context, Result, bail, ensure};
use damage::Damage;
use frame::{Changes, Resources, Texture};
use gpui::{DevicePixels, Scene, Size, size};
use gpui_renderer_metal::MetalRenderer;
use list::List;
use objc2_metal::MTLCommandBuffer;
use objc2_quartz_core::CAMetalLayer;
use safer_ffi::{layout::Opaque, prelude::*};
use std::{
    cell::RefCell,
    collections::HashMap,
    panic::AssertUnwindSafe,
    rc::Rc,
    sync::{
        Arc, Condvar, Mutex,
        atomic::{AtomicBool, AtomicU64, Ordering},
    },
    time::Duration,
};

fn dimensions(w: u32, h: u32) -> Result<Size<DevicePixels>> {
    ensure!(
        (1..=16384).contains(&w) && (1..=16384).contains(&h) && w * h <= 33_554_432,
        "invalid dimensions"
    );
    Ok(size(DevicePixels(w as i32), DevicePixels(h as i32)))
}

/// Whether the last frame handed to the display has left its queue.
#[derive(Default)]
struct Shown(Mutex<bool>, Condvar);

impl Shown {
    const LIMIT: Duration = Duration::from_millis(50);

    fn set(&self) {
        *self.0.lock().unwrap() = true;
        self.1.notify_all();
    }

    fn wait(&self) {
        let shown = self.0.lock().unwrap();
        drop(self.1.wait_timeout_while(shown, Self::LIMIT, |shown| !*shown));
    }
}

struct Surface {
    renderer: MetalRenderer,
    resize_frames: u8,
    shown: Option<Arc<Shown>>,
    viewport: Size<DevicePixels>,
    scale: f32,
    resources: Resources,
    cache: paint::Cache,
    scene: Scene,
    list: List,
    spare: List,
    painted: bool,
    pending: Damage,
    marks_damage: bool,
    meter: Arc<Meter>,
}

#[derive(Default)]
pub(super) struct Meter([AtomicU64; 6]);

#[derive(Clone, Copy)]
pub(super) enum Track {
    Frames,
    Parse,
    Paint,
    Draw,
    Wait,
    Gpu,
}

impl Meter {
    fn add(&self, track: Track, amount: u64) {
        self.0[track as usize].fetch_add(amount, Ordering::Relaxed);
    }

    fn seconds(&self, track: Track, seconds: f64) {
        self.add(track, (seconds * 1e9) as u64);
    }

    fn since(&self, track: Track, start: std::time::Instant) {
        self.add(track, start.elapsed().as_nanos() as u64);
    }
}

impl Surface {
    fn new(mut renderer: MetalRenderer, w: u32, h: u32, scale: f32) -> Result<Self> {
        renderer.update_transparency(true);
        let mut surface = Self {
            renderer,
            resize_frames: 0,
            shown: None,
            viewport: Default::default(),
            scale,
            resources: Default::default(),
            cache: Default::default(),
            scene: Scene::default(),
            list: List::default(),
            spare: List::default(),
            painted: false,
            pending: Damage::Full,
            marks_damage: std::env::var_os("LOOM_GPUI_DAMAGE").is_some_and(|v| v == "1"),
            meter: Default::default(),
        };
        surface.resize(w, h, scale)?;
        Ok(surface)
    }

    fn resize(&mut self, w: u32, h: u32, scale: f32) -> Result<()> {
        ensure!(
            scale.is_finite() && scale > 0. && scale <= 64.,
            "invalid scale"
        );
        let viewport = dimensions(w, h)?;
        if viewport != self.viewport
            && let Some(layer) = self.renderer.layer()
        {
            if self.viewport == Default::default() {
                layer.setMaximumDrawableCount(2);
            } else {
                if layer.maximumDrawableCount() != 3 {
                    layer.setMaximumDrawableCount(3);
                }
                self.resize_frames = 12;
            }
        }
        self.viewport = viewport;
        self.scale = scale;
        self.renderer.update_drawable_size(self.viewport);
        self.list.link(self.viewport, scale)?;
        self.painted = false;
        self.pending = Damage::Full;
        Ok(())
    }

    fn stage(&mut self, frame: &[&[u8]]) -> Result<()> {
        let mut changes = Changes::default();
        let start = std::time::Instant::now();
        let runs = frame::read(
            frame,
            &self.list,
            &mut self.spare,
            &self.renderer,
            &self.resources,
            &mut changes,
        )
        .inspect_err(|_| self.spare.clear())?;
        if self.spare.bytes() == self.list.bytes() {
            self.list.sequence = self.spare.sequence;
        } else {
            self.spare
                .link(self.viewport, self.scale)
                .inspect_err(|_| self.spare.clear())?;
            let damage = damage::between_changed(&self.list, &self.spare, &runs, self.viewport);
            std::mem::swap(&mut self.list, &mut self.spare);
            self.pending = self.pending.join(damage, self.viewport);
            self.painted = false;
        }
        self.meter.since(Track::Parse, start);
        self.spare.clear();
        // Cache keys name resources by handle and generation, so new or
        // released resources never alias cached work and need no reset.
        changes.apply(&mut self.resources);
        Ok(())
    }

    fn prepare(&mut self, frame: &[&[u8]]) -> Result<()> {
        self.stage(frame)?;
        if self.pending == Damage::None {
            self.cache.skip_paint();
            return Ok(());
        }
        if self.painted {
            return Ok(());
        }
        #[cfg(has_effects)]
        self.cache.clear_gradient_damage();
        let start = std::time::Instant::now();
        self.scene.clear();
        self.cache.begin(false);
        paint::paint(
            &mut self.renderer,
            &mut self.scene,
            &mut self.cache,
            self.viewport,
            self.scale,
            &self.list,
        )?;
        self.scene.finish();
        self.meter.since(Track::Paint, start);
        self.painted = true;
        #[cfg(has_effects)]
        {
            let placements = self.cache.gradient_damage();
            self.pending = damage::include(self.pending, placements, self.viewport);
        }
        Ok(())
    }

    fn draw_if_needed(&mut self) {
        if self.pending == Damage::None {
            return;
        }
        if self.resize_frames > 0 {
            self.resize_frames -= 1;
            if self.resize_frames == 0
                && let Some(layer) = self.renderer.layer()
            {
                layer.setMaximumDrawableCount(2);
                self.pending = Damage::Full;
            }
        }
        // A layer limited to two drawables still makes a third one, and keeps
        // it, when it is asked for the next before the last frame was shown.
        let limited = self
            .renderer
            .layer()
            .is_some_and(|layer| layer.maximumDrawableCount() == 2);
        if let Some(shown) = self.shown.take()
            && limited
        {
            shown.wait();
        }
        let shown = Arc::new(Shown::default());
        let shown_signal = shown.clone();
        let encoded = Arc::new(AtomicBool::new(false));
        let previous = self.renderer.observer.take();
        let forwarded = previous.clone();
        let encoded_flag = encoded.clone();
        let meter = self.meter.clone();
        self.renderer.observer = Some(Arc::new(move |event| {
            use gpui_renderer_metal::FrameEvent;
            match &event {
                FrameEvent::Encoded { waited, encoded } => {
                    encoded_flag.store(true, Ordering::Release);
                    meter.add(Track::Frames, 1);
                    meter.seconds(Track::Wait, *waited);
                    meter.seconds(Track::Draw, *encoded);
                }
                FrameEvent::Completed { started, ended } => {
                    meter.seconds(Track::Gpu, ended - started)
                }
                FrameEvent::Presented(_) => shown_signal.set(),
            }
            if let Some(observer) = &forwarded {
                observer(event);
            }
        }));
        if self.marks_damage {
            self.mark_damage();
        }
        self.renderer
            .draw_damaged(&self.scene, self.pending_bounds());
        self.renderer.observer = previous;
        self.pending = if encoded.load(Ordering::Acquire) {
            self.shown = Some(shown);
            Damage::None
        } else {
            Damage::Full
        };
    }

    fn mark_damage(&mut self) {
        let (area, color) = match self.pending {
            Damage::Rect(rect) => (rect, 0x00c853ff),
            Damage::None | Damage::Full => (
                gpui::Bounds::new(Default::default(), self.viewport),
                0xff1744ff,
            ),
        };
        let bounds = area.map(|v| gpui::ScaledPixels(v.0 as f32));
        let color = gpui::rgba(color);
        self.scene.insert_primitive(gpui::Quad {
            order: 0,
            corner_curve: Default::default(),
            bounds,
            content_mask: gpui::ContentMask { bounds },
            background: color.opacity(0.12).into(),
            border_color: color.into(),
            border_widths: gpui::Edges::all(gpui::ScaledPixels(2. * self.scale)),
            border_style: Default::default(),
            corner_radii: Default::default(),
        });
        self.scene.finish();
        self.painted = false;
        self.pending = Damage::Full;
    }

    fn pending_bounds(&self) -> Option<gpui::Bounds<DevicePixels>> {
        match self.pending {
            Damage::Rect(rect) => Some(rect),
            Damage::None | Damage::Full => None,
        }
    }

    fn read(&mut self, bytes: &[u8]) -> Result<Vec<u8>> {
        self.prepare(&[bytes])?;
        if self.pending != Damage::None {
            let damage = self.pending_bounds();
            let command_buffer =
                self.renderer
                    .render_scene_damaged(&self.scene, self.viewport, damage)?;
            command_buffer.waitUntilCompleted();
            self.pending = Damage::None;
        }
        Ok(self.renderer.read_headless_image()?.into_bytes())
    }
}

thread_local! {
    static SURFACES: RefCell<HashMap<u64, Surface>> = RefCell::new(HashMap::new());
}

fn guard<T: Default>(f: impl FnOnce() -> Result<T>) -> T {
    match std::panic::catch_unwind(AssertUnwindSafe(f)) {
        Ok(Ok(value)) => value,
        Ok(Err(err)) => {
            eprintln!("Loom GPUI v2: {err:#}");
            T::default()
        }
        Err(_) => T::default(),
    }
}

#[ffi_export]
pub fn loom_gpui_v2_attach(layer: &Opaque<CAMetalLayer>, w: u32, h: u32, scale: f32) -> u64 {
    static NEXT: AtomicU64 = AtomicU64::new(1);
    guard(|| {
        let renderer = MetalRenderer::from_layer(Default::default(), layer, true)?;
        let surface = Surface::new(renderer, w, h, scale)?;
        let id = NEXT.fetch_add(1, Ordering::Relaxed);
        SURFACES.with_borrow_mut(|surfaces| surfaces.insert(id, surface));
        Ok(id)
    })
}

fn with_surface(id: u64, f: impl FnOnce(&mut Surface) -> Result<()>) -> bool {
    guard(|| {
        SURFACES.with_borrow_mut(|surfaces| {
            f(surfaces.get_mut(&id).context("unknown surface")?)?;
            Ok(true)
        })
    })
}

#[ffi_export]
pub fn loom_gpui_v2_resize(id: u64, w: u32, h: u32, scale: f32) -> bool {
    with_surface(id, |surface| surface.resize(w, h, scale))
}

#[ffi_export]
pub fn loom_gpui_v2_destroy(id: u64) {
    guard(|| {
        SURFACES.with_borrow_mut(|surfaces| surfaces.remove(&id));
        Ok(())
    })
}

type Frame<'a> = c_slice::Ref<'a, c_slice::Ref<'a, u8>>;

fn parts<'a>(frame: &'a Frame<'a>) -> Vec<&'a [u8]> {
    frame.iter().map(|part| part.as_slice()).collect()
}

#[ffi_export]
pub fn loom_gpui_v2_stage(id: u64, frame: Frame<'_>) -> bool {
    with_surface(id, |surface| surface.stage(&parts(&frame)))
}

#[ffi_export]
pub fn loom_gpui_v2(id: u64, frame: Frame<'_>) -> bool {
    with_surface(id, |surface| {
        surface.prepare(&parts(&frame))?;
        surface.draw_if_needed();
        Ok(())
    })
}

#[ffi_export]
pub fn loom_gpui_v2_statistics(id: u64, mut out: c_slice::Mut<'_, f64>) -> bool {
    with_surface(id, |surface| {
        let meter = &surface.meter.0;
        let mut values = vec![meter[0].load(Ordering::Relaxed) as f64];
        values.extend(meter[1..].iter().map(|v| v.load(Ordering::Relaxed) as f64 / 1e6));
        let (uploads, bytes) = surface.resources.uploaded();
        values.extend([uploads as f64, bytes as f64]);
        let (layers, spare) = surface.cache.target_bytes();
        let atlas = surface.resources.atlas_bytes(&surface.renderer);
        values.extend([atlas, layers, spare].map(|bytes| bytes as f64 / 1048576.));
        ensure!(out.len() == values.len(), "invalid statistics buffer");
        out.copy_from_slice(&values);
        Ok(())
    })
}

fn headless(w: u32, h: u32, scale: f32, frame: &[u8]) -> Result<Vec<u8>> {
    Surface::new(
        MetalRenderer::new_headless(Default::default())?,
        w,
        h,
        scale,
    )?
    .read(frame)
}

#[ffi_export]
pub fn loom_gpui_v2_render(
    w: u32,
    h: u32,
    scale: f32,
    frame: c_slice::Ref<'_, u8>,
    mut output: c_slice::Mut<'_, u8>,
) -> bool {
    guard(|| {
        dimensions(w, h)?;
        ensure!(
            output.len() == (w * h * 4) as usize,
            "invalid output buffer"
        );
        let data = headless(w, h, scale, &frame)?;
        for (src, dst) in data
            .as_chunks::<4>()
            .0
            .iter()
            .zip(output.as_chunks_mut::<4>().0)
        {
            let a = src[3] as u16;
            for c in 0..3 {
                dst[c] = ((src[c] as u16 * a + 127) / 255) as u8;
            }
            dst[3] = src[3];
        }
        Ok(true)
    })
}

#[cfg(test)]
pub(crate) fn render_png(
    width: u32,
    height: u32,
    scale: f32,
    frame: &[u8],
    path: &std::path::Path,
) -> bool {
    guard(|| {
        let mut pixels = headless(width, height, scale, frame)?;
        for p in pixels.as_chunks_mut::<4>().0 {
            p.swap(0, 2);
        }
        let mut encoder = png::Encoder::new(std::fs::File::create(path)?, width, height);
        encoder.set_color(png::ColorType::Rgba);
        encoder.set_depth(png::BitDepth::Eight);
        let mut writer = encoder.write_header()?;
        writer.write_image_data(&pixels)?;
        writer.finish()?;
        Ok(true)
    })
}

#[cfg(test)]
mod tests;
#[cfg(any(test, feature = "demo"))]
mod demo;

#[cfg(feature = "demo")]
mod live {
    use super::*;
    use std::sync::{Arc, Mutex};

    static EVENTS: Mutex<Vec<f64>> = Mutex::new(Vec::new());

    /// Draws a demo frame through the same path as `loom_gpui_v2` and returns
    /// the milliseconds spent preparing and encoding it.
    #[ffi_export]
    pub fn loom_gpui_v2_demo(id: u64, seconds: f64, width: f32, height: f32, scene: i32) -> f64 {
        let frame = if scene < 0 {
            demo::grid(seconds as f32, width, height)
        } else {
            demo::single(scene as usize, seconds as f32, width, height)
        };
        thread_local! {
            static READY: RefCell<std::collections::HashSet<u64>> = Default::default();
        }
        let start = std::time::Instant::now();
        let ok = with_surface(id, |surface| {
            if READY.with_borrow_mut(|ready| ready.insert(id)) {
                surface.stage(&[&demo::setup()])?;
            }
            surface.renderer.observer = Some(Arc::new(|event| {
                use gpui_renderer_metal::FrameEvent;
                let record = match event {
                    FrameEvent::Encoded { waited, encoded } => [0., waited, encoded],
                    FrameEvent::Completed { started, ended } => [1., ended - started, 0.],
                    FrameEvent::Presented(at) => [2., at, 0.],
                };
                EVENTS.lock().unwrap().extend(record);
            }));
            surface.prepare(&[&frame])?;
            surface.draw_if_needed();
            Ok(())
        });
        if ok {
            start.elapsed().as_secs_f64() * 1000.
        } else {
            -1.
        }
    }

    #[ffi_export]
    pub fn loom_gpui_v2_demo_events(mut out: c_slice::Mut<'_, f64>) -> u32 {
        let mut events = EVENTS.lock().unwrap();
        let n = (out.len() / 3 * 3).min(events.len());
        out[..n].copy_from_slice(&events[..n]);
        events.drain(..n);
        n as u32
    }
}
