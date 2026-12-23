use super::*;

const RED: u32 = 0xff0000ff;
const GREEN: u32 = 0x00ff00ff;
const BLUE: u32 = 0x0000ffff;
const WHITE: u32 = 0xffffffff;
const F: fn(f32) -> u32 = f32::to_bits;

fn body(frame: &[u8]) -> &[u8] {
    &frame[32..frame.len() - 8]
}

struct List(Vec<u8>);

impl List {
    fn new() -> Self {
        let mut list = Self(Vec::new());
        list.push(1, &[2, 2, 1, 0, 0, 0]);
        list
    }

    fn push(&mut self, op: u32, p: &[u32]) {
        for w in [op, 8 + p.len() as u32 * 4].iter().chain(p) {
            self.0.extend(w.to_le_bytes());
        }
    }

    fn quad(&mut self, [x, y, w, h]: [f32; 4], color: u32) {
        self.push(
            3,
            &[
                F(x),
                F(y),
                F(w),
                F(h),
                0,
                0,
                0,
                0,
                color,
                0,
                0,
                0,
                0,
                0,
                0,
                0,
            ],
        )
    }

    fn upload(&mut self, generation: u32) {
        self.push(
            13,
            &[
                1, 0, generation, 0, 2, 1, 12, 0xffff0000, 0x80008000, 0xdeadbeef,
            ],
        );
    }

    fn image(&mut self, generation: u32, x: f32, y: f32) {
        self.push(
            5,
            &[
                1,
                0,
                generation,
                0,
                F(x),
                F(y),
                F(16.),
                F(16.),
                0,
                0,
                0,
                0,
                F(0.5),
                0,
                F(0.5),
                F(1.),
                F(1.),
            ],
        );
    }

    fn finish(mut self) -> Vec<u8> {
        self.push(2, &[]);
        self.0
    }
}

fn surface(w: u32, h: u32) -> Surface {
    Surface::new(
        MetalRenderer::new_headless(Default::default()).unwrap(),
        w,
        h,
        1.,
    )
    .unwrap()
}

fn check(pixels: &[u8], width: usize, x: usize, y: usize, rgba: [u8; 4]) {
    let i = (y * width + x) * 4;
    let actual = [pixels[i + 2], pixels[i + 1], pixels[i], pixels[i + 3]];
    assert!(
        actual.iter().zip(rgba).all(|(a, b)| a.abs_diff(b) <= 4),
        "at ({x},{y}) expected {rgba:?}, got {actual:?}"
    );
}

#[test]
fn fixed_list_to_png() {
    let mut list = List::new();
    list.push(
        3,
        &[
            F(8.),
            F(8.),
            F(64.),
            F(48.),
            F(12.),
            F(4.),
            F(8.),
            0,
            RED,
            F(3.),
            WHITE,
            F(4.),
            F(5.),
            F(2.),
            F(2.),
            0x000000cc,
        ],
    );
    list.push(
        4,
        &[
            F(88.),
            F(8.),
            F(100.),
            F(48.),
            0,
            0,
            0,
            0,
            0,
            0,
            F(1.),
            0,
            3,
            0,
            RED,
            F(0.5),
            GREEN,
            F(1.),
            BLUE,
        ],
    );
    list.push(
        7,
        &[
            F(8.),
            F(72.),
            F(48.),
            F(48.),
            F(20.),
            F(20.),
            F(20.),
            F(20.),
        ],
    );
    list.quad([0., 64., 64., 64.], BLUE);
    list.quad([24., 90., 16., 12.], WHITE);
    list.push(8, &[]);
    list.push(9, &[F(0.5)]);
    list.quad([72., 72., 32., 48.], RED);
    list.quad([88., 72., 32., 48.], BLUE);
    list.push(10, &[]);
    list.upload(1);
    list.image(1, 136., 72.);
    list.push(11, &[0, F(1.), F(-1.), 0, F(184.), F(80.)]);
    list.quad([0., 0., 32., 16.], GREEN);
    list.push(12, &[]);
    let frame = list.finish();
    std::fs::create_dir_all("target").unwrap();
    let file = std::path::Path::new("target/gpui-v2.png");
    assert!(render_png(200, 128, 1., &frame, file));
    let pixels = headless(200, 128, 1., &frame).unwrap();
    let at = |x, y, rgba| check(&pixels, 200, x, y, rgba);
    at(8, 8, [0; 4]);
    at(32, 9, [255; 4]);
    at(32, 22, [255, 0, 0, 255]);
    assert!(pixels[(59 * 200 + 40) * 4 + 3] > 64);
    at(88, 28, [252, 3, 0, 255]);
    at(138, 28, [0, 252, 3, 255]);
    at(187, 28, [0, 3, 252, 255]);
    at(9, 73, [0; 4]);
    at(32, 96, [255; 4]);
    at(32, 82, [0, 0, 255, 255]);
    at(80, 90, [255, 0, 0, 128]);
    at(92, 90, [0, 0, 255, 128]);
    at(144, 80, [0, 255, 0, 128]);
    at(172, 108, [0, 255, 0, 255]);
    at(186, 108, [0; 4]);
}

#[test]
fn mask_transform_and_diagonal_gradient() {
    let mut list = List::new();
    list.push(11, &[F(1.), 0, 0, F(1.), F(4.), F(2.)]);
    list.push(66, &[]);
    list.quad([0., 0., 16., 16.], 0xffffff80);
    list.push(67, &[]);
    list.quad([8., 0., 16., 16.], RED);
    list.push(68, &[]);
    list.push(12, &[]);
    list.push(
        4,
        &[
            0,
            F(20.),
            F(80.),
            F(40.),
            0,
            0,
            0,
            0,
            0,
            0,
            F(1.),
            F(1.),
            2,
            0,
            RED,
            F(1.),
            BLUE,
        ],
    );
    list.push(
        4,
        &[
            0,
            F(60.),
            F(80.),
            F(40.),
            0,
            0,
            0,
            0,
            0,
            0,
            F(1.),
            F(1.),
            3,
            0,
            RED,
            F(0.5),
            GREEN,
            F(1.),
            BLUE,
        ],
    );
    list.push(11, &[F(1.), 0, F(0.5), F(1.), F(96.), F(8.)]);
    list.quad([0., 0., 8., 32.], WHITE);
    list.push(12, &[]);
    let pixels = headless(128, 100, 1., &list.finish()).unwrap();
    let at = |x, y, rgba| check(&pixels, 128, x, y, rgba);
    at(10, 3, [0; 4]);
    at(13, 3, [255, 0, 0, 128]);
    at(21, 3, [0; 4]);
    at(20, 49, [128, 0, 128, 255]);
    at(20, 89, [0, 255, 0, 255]);
    at(20, 69, [128, 127, 0, 255]);
    at(100, 36, [0; 4]);
    at(114, 36, [255; 4]);
}

#[test]
fn scaled_translucent_pictures_keep_the_colour_of_their_edges() {
    let bytes = picture(16, 16, 0, |x, y| {
        let alpha = [255u8, 0, 32, 128][(x / 2 + y / 2) % 4];
        [alpha, alpha, alpha, alpha]
    });
    for side in [16., 23., 37.] {
        let mut list = List::new();
        list.quad([0., 0., 40., 40.], WHITE);
        upload_picture(&mut list, 16, 16, &bytes);
        let mut words = vec![1, 0, 1, 0];
        words.extend([1.4, 1.7, side, side].map(f32::to_bits));
        words.extend([0f32; 4].map(f32::to_bits));
        words.extend([0f32, 0., 1., 1., 1.].map(f32::to_bits));
        list.push(5, &words);
        let pixels = headless(40, 40, 1., &list.finish()).unwrap();
        let darkest = pixels.iter().min().unwrap();
        assert!(*darkest >= 253, "white on white shows {darkest} at {side} points");
    }
}

#[test]
fn a_frame_cut_before_its_pixels_draws_like_a_whole_one() {
    let bytes = picture(24, 20, 0, |x, y| [x as u8 * 9, y as u8 * 9, 200, 255]);
    let frame = |w: u32, h: u32| {
        let mut list = List::new();
        upload_picture(&mut list, w, h, &bytes);
        list.image(1, 4., 4.);
        list.finish()
    };
    let whole = frame(24, 20);
    let start = 32 + 36;
    let (opening, rest) = whole.split_at(start);
    let (pixels, end) = rest.split_at(bytes.len());
    let mut cut = surface(32, 32);
    cut.prepare(&[opening, pixels, end]).unwrap();
    assert!(cut.resources.images.contains_key(&1));
    let mut uncut = surface(32, 32);
    uncut.prepare(&[&whole]).unwrap();
    let mut still = List::new();
    still.image(1, 4., 4.);
    let still = still.finish();
    assert_eq!(cut.read(&still).unwrap(), uncut.read(&still).unwrap());
    let wrong: [&[&[u8]]; 6] = [
        &[],
        &[opening],
        &[opening, pixels],
        &[opening, &pixels[4..], end],
        &[opening, pixels, end, end],
        &[&whole[..start - 4], &whole[start - 4..start], pixels, end],
    ];
    for parts in wrong {
        let mut surface = surface(32, 32);
        assert!(surface.stage(parts).is_err());
        assert!(surface.resources.images.is_empty());
    }
}

#[test]
fn resource_lifetime_and_atomic_validation() {
    let mut s = surface(32, 32);
    let mut first = List::new();
    first.upload(1);
    first.image(1, 0., 0.);
    s.prepare(&[&first.finish()]).unwrap();
    let old = Rc::downgrade(&s.resources.images[&1].1);
    let mut failed = List::new();
    failed.upload(2);
    failed.push(8, &[]);
    assert!(s.prepare(&[&failed.finish()]).is_err());
    assert_eq!(s.resources.images[&1].0, 1);
    let mut second = List::new();
    second.upload(2);
    second.push(14, &[1, 0, 1, 0]);
    second.image(2, 0., 0.);
    s.prepare(&[&second.finish()]).unwrap();
    assert!(old.upgrade().is_none());
    let mut stale = List::new();
    stale.image(1, 0., 0.);
    assert!(s.prepare(&[&stale.finish()]).is_err());
    let mut release = List::new();
    release.push(14, &[1, 0, 2, 0]);
    let current = Rc::downgrade(&s.resources.images[&1].1);
    s.prepare(&[&release.finish()]).unwrap();
    assert!(s.resources.images.is_empty() && current.upgrade().is_none());
    let mut invalid = List::new();
    invalid.push(9, &[F(f32::NAN)]);
    invalid.push(10, &[]);
    assert!(s.prepare(&[&invalid.finish()]).is_err());
    let mut malformed = List::new().finish();
    malformed[8] = 3;
    assert!(s.prepare(&[&malformed]).is_err());
    for len in 0..malformed.len() {
        assert!(s.prepare(&[&malformed[..len]]).is_err());
    }
}

#[test]
fn a_refused_frame_leaves_every_resource_as_it_was() {
    let mut s = surface(32, 32);
    let mut first = List::new();
    first.upload(1);
    first.image(1, 0., 0.);
    s.prepare(&[&first.finish()]).unwrap();
    let mut refused = List::new();
    refused.push(14, &[1, 0, 1, 0]);
    refused.push(8, &[]);
    assert!(s.prepare(&[&refused.finish()]).is_err());
    assert_eq!(s.resources.images[&1].0, 1);
    let mut replaced = List::new();
    replaced.push(14, &[1, 0, 1, 0]);
    replaced.upload(1);
    replaced.image(1, 0., 0.);
    s.prepare(&[&replaced.finish()]).unwrap();
    assert_eq!(s.resources.images.len(), 1);
    assert_eq!(s.resources.uploaded().0, 2);
    let mut gone = List::new();
    gone.push(14, &[1, 0, 1, 0]);
    gone.image(1, 0., 0.);
    assert!(s.prepare(&[&gone.finish()]).is_err());
    assert_eq!(s.resources.images.len(), 1);
}

fn picture(w: usize, h: usize, corners: u8, dot: impl Fn(usize, usize) -> [u8; 4]) -> Vec<u8> {
    let mut bytes: Vec<u8> = (0..w * h).flat_map(|i| dot(i % w, i / w)).collect();
    for i in [0, w - 1, w * (h - 1), w * h - 1] {
        bytes[i * 4 + 3] = bytes[i * 4 + 3].max(corners);
    }
    bytes
}

fn upload_picture(list: &mut List, w: u32, h: u32, bgra: &[u8]) {
    let mut words = vec![1, 0, 1, 0, w, h, w * 4];
    words.extend(bgra.as_chunks::<4>().0.iter().map(|p| u32::from_le_bytes(*p)));
    list.push(13, &words);
}

#[test]
fn only_the_visible_part_of_a_picture_is_kept() {
    let kept = |w: usize, h: usize, dots: &[(usize, usize)]| {
        let bytes = picture(w, h, 0, |x, y| if dots.contains(&(x, y)) { [9; 4] } else { [0; 4] });
        let mut list = List::new();
        upload_picture(&mut list, w as u32, h as u32, &bytes);
        let mut s = surface(8, 8);
        s.prepare(&[&list.finish()]).unwrap();
        let image = &s.resources.images[&1].1;
        let size = image.tile.bounds.size;
        (
            image.kept.as_ref().map(|k| (k.x.clone(), k.y.clone())),
            (size.width.0, size.height.0),
        )
    };
    assert_eq!(kept(40, 30, &[(17, 9)]), (Some((16..19, 8..11)), (3, 3)));
    assert_eq!(kept(40, 30, &[(0, 0), (20, 4)]), (Some((0..22, 0..6)), (22, 6)));
    assert_eq!(kept(37, 30, &[(36, 29)]), (Some((35..37, 28..30)), (2, 2)));
    assert_eq!(kept(37, 30, &[(15, 3), (16, 20)]), (Some((14..18, 2..22)), (4, 20)));
    assert_eq!(kept(40, 30, &[(0, 0), (39, 29)]), (None, (40, 30)));
    assert_eq!(kept(40, 30, &[]), (None, (40, 30)));
}

#[test]
fn a_trimmed_picture_draws_like_the_whole_one() {
    let (w, h) = (48usize, 40usize);
    let dot = |x: usize, y: usize| {
        let (dx, dy) = (x as f32 - 20., y as f32 - 22.);
        let cover = (13.5 - dx.hypot(dy)).clamp(0., 1.);
        let alpha = (cover * if (x + y) % 5 == 0 { 140. } else { 255. }) as u8;
        let shade = |part: usize| (alpha as usize * part / 48) as u8;
        [shade(x), shade(y), alpha, alpha]
    };
    let places = [
        ([3., 4., 48., 40.], 0., [0., 0., 1., 1.]),
        ([3.3, 4.6, 62.4, 52.], 0., [0., 0., 1., 1.]),
        ([5.5, 2.25, 28.8, 24.], 0., [0., 0., 1., 1.]),
        ([4., 4., 60., 50.], 25., [0., 0., 1., 1.]),
        ([2., 3., 50., 44.], 9., [0.25, 0.3, 0.5, 0.45]),
        ([2., 3., 50., 44.], 0., [0.9, 0.9, 0.1, 0.1]),
    ];
    for (rect, radius, source) in places {
        let draw = |corners: u8| {
            let mut list = List::new();
            list.quad([0., 0., 40., 64.], 0x3366ccff);
            upload_picture(&mut list, w as u32, h as u32, &picture(w, h, corners, dot));
            let mut words = vec![1, 0, 1, 0];
            words.extend(rect.map(f32::to_bits));
            words.extend([radius; 4].map(f32::to_bits));
            words.extend(source.map(f32::to_bits));
            words.push(f32::to_bits(0.8));
            list.push(5, &words);
            let mut s = surface(72, 64);
            let pixels = s.read(&list.finish()).unwrap();
            (pixels, s.resources.images[&1].1.kept.is_some())
        };
        let (trimmed, whole) = (draw(0), draw(1));
        assert!(trimmed.1 && !whole.1);
        let premultiplied = |bytes: &[u8]| -> Vec<f32> {
            let pixels = bytes.as_chunks::<4>().0.iter();
            pixels
                .flat_map(|&[b, g, r, a]| [b, g, r, 255].map(|c| c as f32 * a as f32 / 255.))
                .collect()
        };
        let worst = premultiplied(&trimmed.0)
            .into_iter()
            .zip(premultiplied(&whole.0))
            .fold(0f32, |worst, (a, b)| worst.max((a - b).abs()));
        assert!(worst <= 2., "differs by {worst} at {rect:?}");
    }
}

fn mixed() -> Vec<u8> {
    let mut list = List::new();
    list.push(11, &[F(1.), 0, 0, F(1.), 0, 0]);
    for i in 0..2000 {
        let x = (i % 50) as f32 * 40. + 4.;
        let y = (i / 50) as f32 * 36. + 4.;
        match i % 5 {
            0 => list.image(1, x, y),
            1 => list.push(
                4,
                &[
                    F(x),
                    F(y),
                    F(32.),
                    F(28.),
                    F(4.),
                    F(4.),
                    F(4.),
                    F(4.),
                    0,
                    0,
                    0,
                    F(1.),
                    2,
                    0,
                    BLUE,
                    F(1.),
                    GREEN,
                ],
            ),
            2 => list.push(
                3,
                &[
                    F(x),
                    F(y),
                    F(32.),
                    F(28.),
                    F(4.),
                    F(4.),
                    F(4.),
                    F(4.),
                    BLUE,
                    F(1.),
                    WHITE,
                    0,
                    F(2.),
                    F(2.),
                    0,
                    0x00000080,
                ],
            ),
            _ => list.quad([x, y, 32., 28.], 0x468accff),
        }
    }
    list.push(12, &[]);
    list.finish()
}

#[test]
#[ignore]
fn studio_2000() {
    use objc2_metal::MTLCommandBuffer;
    use std::time::Instant;
    let mut s = surface(2000, 1440);
    let mut upload = List::new();
    upload.upload(1);
    s.prepare(&[&upload.finish()]).unwrap();
    let mut frame = mixed();
    for changed in [false, true] {
        let mut cpu = Vec::new();
        let mut total = Vec::new();
        for seq in 0..330u64 {
            frame[16..24].copy_from_slice(&seq.to_le_bytes());
            if changed {
                frame[60..64].copy_from_slice(&((seq % 5) as f32).to_le_bytes());
            }
            let start = Instant::now();
            s.prepare(&[&frame]).unwrap();
            let command = s.renderer.render_scene(&s.scene, s.viewport).unwrap();
            let submit = start.elapsed().as_secs_f64() * 1000.;
            command.waitUntilCompleted();
            let complete = start.elapsed().as_secs_f64() * 1000.;
            assert!(command.error().is_none());
            if seq >= 30 {
                cpu.push(submit);
                total.push(complete);
            }
        }
        assert_eq!(s.scene.quads.len(), 1600);
        assert_eq!(s.scene.polychrome_sprites.len(), 400);
        assert_eq!(s.scene.shadows.len(), 400);
        for (stage, mut values) in [("submit", cpu), ("complete", total)] {
            values.sort_by(f64::total_cmp);
            println!(
                "2000 items changed={changed} {stage} ms mean={:.3} p50={:.3} p95={:.3} p99={:.3} max={:.3}",
                values.iter().sum::<f64>() / 300.,
                values[149],
                values[284],
                values[296],
                values[299]
            );
        }
    }
}

#[test]
#[ignore]
fn studio_layer_2000() {
    use std::time::Instant;
    let layer = CAMetalLayer::new();
    let hz = std::env::var("LOOM_GPUI_BENCH_HZ")
        .ok()
        .and_then(|v| v.parse::<u32>().ok())
        .unwrap_or(0);
    let id = loom_gpui_v2_attach((&*layer).into(), 2000, 1440, 1.);
    assert_ne!(id, 0);
    objc2::rc::autoreleasepool(|_| assert!(layer.nextDrawable().is_some()));
    let mut upload = List::new();
    upload.upload(1);
    let registration = upload.finish();
    assert!(loom_gpui_v2_stage(id, [registration.as_slice().into()][..].into()));
    let mut frame = mixed();
    for changed in [false, true] {
        use gpui_renderer_metal::FrameEvent;
        use std::sync::{Arc, Mutex};
        let mut times = Vec::new();
        let events = Arc::new(Mutex::new(Vec::new()));
        let epoch = Instant::now();
        for seq in 0..330u64 {
            frame[16..24].copy_from_slice(&seq.to_le_bytes());
            if changed {
                frame[60..64].copy_from_slice(&((seq % 5) as f32).to_le_bytes());
            }
            if hz > 0 {
                let target = std::time::Duration::from_secs_f64(seq as f64 / hz as f64);
                std::thread::sleep(target.saturating_sub(epoch.elapsed()));
            }
            let sink = events.clone();
            let counted = seq >= 30;
            SURFACES.with_borrow_mut(|surfaces| {
                surfaces.get_mut(&id).unwrap().renderer.observer =
                    Some(Arc::new(move |event| {
                        if counted {
                            sink.lock().unwrap().push(match event {
                                FrameEvent::Encoded { waited, encoded } => (0, waited, encoded),
                                FrameEvent::Completed { started, ended } => (1, ended - started, 0.),
                                FrameEvent::Presented(at) => (2, at, 0.),
                            });
                        }
                    }))
            });
            let start = Instant::now();
            objc2::rc::autoreleasepool(|_| assert!(loom_gpui_v2(id, [frame.as_slice().into()][..].into())));
            let elapsed = start.elapsed().as_secs_f64() * 1000.;
            assert!(elapsed < 500., "drawable timeout");
            if counted {
                times.push(elapsed);
            }
        }
        std::thread::sleep(std::time::Duration::from_millis(100));
        let events = events.lock().unwrap();
        let pick = |kind, second: bool| {
            let mut v: Vec<f64> = events
                .iter()
                .filter(|e| e.0 == kind)
                .map(|e| 1000. * if second { e.2 } else { e.1 })
                .collect();
            v.sort_by(f64::total_cmp);
            v
        };
        let pct = |v: &[f64], q: f64| v.get(((v.len() as f64 - 1.) * q) as usize).copied().unwrap_or(f64::NAN);
        let (waited, encoded, gpu) = (pick(0, false), pick(0, true), pick(1, false));
        times.sort_by(f64::total_cmp);
        println!(
            "layer hz={hz} changed={changed} call ms p50={:.3} p95={:.3} max={:.3} | drawable wait p50={:.3} p95={:.3} | encode p50={:.3} p95={:.3} | gpu p50={:.3} p95={:.3} max={:.3}",
            times[149], times[284], times[299],
            pct(&waited, 0.5), pct(&waited, 0.95),
            pct(&encoded, 0.5), pct(&encoded, 0.95),
            pct(&gpu, 0.5), pct(&gpu, 0.95), pct(&gpu, 1.),
        );
    }
    assert!(loom_gpui_v2_resize(id, 256, 256, 2.));
    assert_eq!(layer.drawableSize().width, 256.);
    loom_gpui_v2_destroy(id);
    assert!(SURFACES.with_borrow(|surfaces| !surfaces.contains_key(&id)));
}

#[test]
fn retained_groups_survive_translation_but_not_resize() {
    let frame = |offset: f32, alpha: f32| {
        let mut list = List::new();
        list.push(11, &[F(1.), 0, 0, F(1.), F(offset), 0]);
        list.push(9, &[F(alpha)]);
        list.quad([0., 0., 12., 12.], RED);
        list.quad([4., 0., 12., 12.], BLUE);
        list.push(10, &[]);
        list.push(12, &[]);
        list.finish()
    };
    let mut s = surface(64, 32);
    let first = frame(0., 0.5);
    s.prepare(&[&first]).unwrap();
    assert_eq!(s.scene.customs.len(), 1);
    assert_eq!(s.cache.rasters, 1);
    let mut next = first.clone();
    next[16] = 2;
    next[24..32].copy_from_slice(&12f64.to_le_bytes());
    assert_eq!(s.list.bytes(), body(&next));
    s.prepare(&[&next]).unwrap();
    // The first frame drew the group in a scratch page. Seen again, it gets a
    // texture of its own, which whole-pixel moves and new opacities reuse.
    assert_eq!(s.cache.layer_count(), 0);
    let changed = frame(8., 0.25);
    let pixels = s.read(&changed).unwrap();
    assert_eq!(s.cache.rasters, 2);
    assert_eq!(s.cache.layer_count(), 1);
    check(&pixels, 64, 1, 1, [0; 4]);
    check(&pixels, 64, 14, 1, [0, 0, 255, 64]);
    assert!(pixels == surface(64, 32).read(&changed).unwrap());
    let moved = frame(16., 0.75);
    let pixels = s.read(&moved).unwrap();
    assert_eq!(s.cache.rasters, 2);
    assert!(pixels == surface(64, 32).read(&moved).unwrap());
    s.resize(64, 32, 2.).unwrap();
    assert_eq!(s.pending, Damage::Full);
    let pixels = s.read(&changed).unwrap();
    assert_eq!(s.cache.rasters, 3);
    check(&pixels, 64, 14, 1, [0; 4]);
    check(&pixels, 64, 28, 1, [0, 0, 255, 64]);
}

#[test]
fn skipped_frame_preserves_resource_updates() {
    let mut s = surface(32, 32);
    let mut first = List::new();
    first.upload(1);
    first.image(1, 0., 0.);
    s.stage(&[&first.finish()]).unwrap();
    assert!(s.scene.polychrome_sprites.is_empty());
    let mut second = List::new();
    second.image(1, 8., 8.);
    let second = second.finish();
    let pixels = s.read(&second).unwrap();
    check(&pixels, 32, 12, 12, [0, 255, 0, 128]);
    let mut release = List::new();
    release.push(14, &[1, 0, 1, 0]);
    s.stage(&[&release.finish()]).unwrap();
    assert!(s.prepare(&[&second]).is_err());
}

#[test]
fn a_skipped_frame_releases_only_the_pictures_it_drops() -> Result<()> {
    let mut s = surface(32, 32);
    let mut first = List::new();
    upload_picture(&mut first, 1024, 4, &[255; 1024 * 4 * 4]);
    first.image(1, 0., 0.);
    s.read(&first.finish())?;
    let old = Rc::downgrade(&s.resources.images[&1].1);

    let mut both = List::new();
    both.upload(2);
    both.push(frame::KEEP, &[1, 0, 0, 1]);
    both.image(2, 16., 16.);
    s.resize(32, 32, 1.)?;
    let pixels = s.read(&both.finish())?;
    check(&pixels, 32, 8, 8, [255; 4]);
    check(&pixels, 32, 24, 24, [0, 255, 0, 128]);
    assert!(old.upgrade().is_some());

    let mut skipped = List::new();
    skipped.push(14, &[1, 0, 2, 0]);
    skipped.push(frame::KEEP, &[1, 0, 1, 1]);
    s.stage(&[&skipped.finish()])?;
    assert!(s.resources.images.is_empty());
    assert!(old.upgrade().is_none());

    let mut next = List::new();
    next.push(frame::KEEP, &[1, 0, 0, 1]);
    s.resize(32, 32, 1.)?;
    let pixels = s.read(&next.finish())?;
    check(&pixels, 32, 8, 8, [0; 4]);
    check(&pixels, 32, 24, 24, [0, 255, 0, 128]);
    Ok(())
}

#[test]
fn a_refused_list_drops_its_unpublished_pictures() -> Result<()> {
    let mut s = surface(32, 32);
    let mut first = List::new();
    first.upload(1);
    first.image(1, 0., 0.);
    let first = first.finish();
    let expected = s.read(&first)?;
    for op in [0, 8] {
        let mut refused = List::new();
        refused.upload(2);
        refused.image(2, 16., 16.);
        refused.push(op, &[]);
        assert!(s.stage(&[&refused.finish()]).is_err());
        assert!(s.spare.items.is_empty());
        assert_eq!(s.resources.images[&1].0, 1);
        s.resize(32, 32, 1.)?;
        assert_eq!(s.read(&first)?, expected);
    }
    Ok(())
}

#[test]
fn color_glyphs_keep_paint_order_when_a_picture_page_is_reused() -> Result<()> {
    let color_glyph = |list: &mut List, id, bgra| {
        let mut glyph = vec![id, 0, 1, 0, 640, 4];
        glyph.resize(6 + 640 * 4, bgra);
        list.push(22, &glyph);
    };
    let mut s = surface(16, 4);
    let mut first = List::new();
    upload_picture(&mut first, 640, 4, &[255; 640 * 4 * 4]);
    first.image(1, 0., 0.);
    color_glyph(&mut first, 1, 0xffff0000);
    s.read(&first.finish())?;
    let mut skipped = List::new();
    skipped.push(14, &[1, 0, 1, 0]);
    s.stage(&[&skipped.finish()])?;

    let mut next = List::new();
    color_glyph(&mut next, 2, 0xff0000ff);
    next.push(17, &[3, 0, 1, 0, 4, 4, WHITE, WHITE, WHITE, WHITE]);
    let mut text = vec![1, 0, 1, 0, 4];
    for (id, x, ink) in [(1, 0., WHITE), (2, 0., WHITE), (1, 8., WHITE), (3, 8., GREEN)] {
        text.extend([id, 0, F(x), 0, ink]);
    }
    next.push(19, &text);
    next.push(21, &[1, 0, 1, 0, 0, 0, F(648.), F(4.), F(648.), F(4.), F(1.)]);
    let pixels = s.read(&next.finish())?;
    check(&pixels, 16, 4, 2, [0, 0, 255, 255]);
    check(&pixels, 16, 10, 2, [255, 0, 0, 255]);
    Ok(())
}

#[cfg(all(has_paths, has_effects))]
#[test]
fn path_mask_over_radial_gradient() {
    let mut list = List::new();
    let mut path = vec![7, 0, 1, 0, 4];
    for (op, x, y) in [(0, 0., 0.), (1, 32., 0.), (1, 0., 32.), (4, 0., 0.)] {
        path.extend([op, F(x), F(y), 0, 0, 0, 0]);
    }
    list.push(15, &path);
    list.push(66, &[]);
    list.push(
        6,
        &[
            7,
            0,
            1,
            0,
            0,
            0xffffff80,
            0,
            0,
            0,
            0,
            F(10.),
            0,
            F(1.),
            0,
            0,
        ],
    );
    list.push(67, &[]);
    list.push(
        64,
        &[
            0,
            0,
            F(32.),
            F(32.),
            0,
            0,
            0,
            0,
            F(0.2),
            F(0.2),
            F(0.8),
            F(0.8),
            2,
            0,
            RED,
            F(1.),
            BLUE,
        ],
    );
    list.push(68, &[]);
    list.push(16, &[7, 0, 1, 0]);
    let pixels = headless(32, 32, 1., &list.finish()).unwrap();
    check(&pixels, 32, 6, 6, [253, 0, 2, 128]);
    check(&pixels, 32, 27, 2, [0, 0, 255, 128]);
    check(&pixels, 32, 27, 27, [0; 4]);
}

#[test]
fn oversized_gradients_do_not_refuse_the_frame() {
    let header = |count| {
        vec![
            0,
            0,
            F(100.),
            F(20000.),
            0,
            0,
            0,
            0,
            0,
            0,
            F(1.),
            F(1.),
            count,
        ]
    };
    let mut many = header(300);
    for i in 0..300 {
        many.extend([F(i as f32 / 299.), GREEN]);
    }
    let mut two = header(2);
    two.extend([0, RED, F(1.), BLUE]);
    let mut list = List::new();
    list.push(64, &many);
    list.push(64, &two);
    let pixels = headless(64, 64, 1., &list.finish()).unwrap();
    check(&pixels, 64, 32, 32, [172, 0, 83, 255]);
}

#[test]
fn nonuniform_scale_preserves_an_elliptical_clip() {
    let mut list = List::new();
    list.push(11, &[F(3.), 0, 0, F(1.), F(3.), F(2.)]);
    list.push(7, &[0, 0, F(20.), F(20.), F(10.), F(10.), F(10.), F(10.)]);
    list.quad([0., 0., 20., 20.], WHITE);
    list.push(8, &[]);
    list.push(12, &[]);
    let pixels = headless(66, 24, 1., &list.finish()).unwrap();
    check(&pixels, 66, 13, 3, [0; 4]);
    check(&pixels, 66, 33, 3, [255; 4]);
    check(&pixels, 66, 8, 12, [255; 4]);
}

// Geometry and opacity change every frame. In the second workload a subset
// of the gradients also changes color, forcing real atlas updates.
fn swarm(frame: u32, recolor: bool) -> Vec<u8> {
    let mut list = List::new();
    let t = frame as f32 * 0.043;
    for i in 0..192 {
        let phase = i as f32 * 2.4 + t * (1. + (i % 7) as f32 * 0.1);
        let (sin, cos) = phase.sin_cos();
        let x = 8. + (i % 16) as f32 * 64. + sin * 22.;
        let y = 8. + (i / 16) as f32 * 64. + cos * 22.;
        let radius = F(12. + 11. * sin);
        let color = if recolor && i % 8 == 0 {
            0xff0080ff | ((frame + i) % 256) << 16
        } else {
            0xf03c90ff
        };
        list.push(9, &[F(0.7 + 0.29 * cos)]);
        list.push(
            64 + i % 2,
            &[
                F(x),
                F(y),
                F(48.),
                F(48.),
                radius,
                radius,
                radius,
                radius,
                F(0.5),
                F(0.5),
                F(1.),
                F(1.),
                3,
                0,
                color,
                F(0.45),
                0x3747e8ff,
                F(1.),
                0x18edd5a0,
            ],
        );
        list.push(10, &[]);
    }
    list.finish()
}

fn pinwheels(frame: u32) -> Vec<u8> {
    let mut list = List::new();
    for i in 0..24 {
        let (sin, cos) = (frame as f32 * 0.04 + 0.01 + i as f32).sin_cos();
        let x = 96. + (i % 6) as f32 * 164.;
        let y = 96. + (i / 6) as f32 * 192.;
        list.push(11, &[F(cos), F(sin), F(-sin), F(cos), F(x), F(y)]);
        for j in 0..12 {
            let (v, u) = (j as f32 * std::f32::consts::TAU / 12.).sin_cos();
            list.quad(
                [u * 30. - 12., v * 30. - 12., 24., 24.],
                0x1030ffa0 + (i << 26) + (j << 20),
            );
        }
        list.quad([-16., -16., 32., 32.], WHITE);
        list.push(12, &[]);
    }
    list.finish()
}

#[test]
#[ignore]
fn animation_swarm() {
    use objc2_metal::MTLCommandBuffer;
    use std::time::Instant;

    for mode in ["motion", "recolor", "rotation"] {
        let mut s = surface(1024, 768);
        let mut cpu = Vec::new();
        let mut total = Vec::new();
        for seq in 0..330 {
            let frame = if mode == "rotation" {
                pinwheels(seq)
            } else {
                swarm(seq, mode == "recolor")
            };
            let start = Instant::now();
            s.prepare(&[&frame]).unwrap();
            let command = s.renderer.render_scene(&s.scene, s.viewport).unwrap();
            let submit = start.elapsed();
            command.waitUntilCompleted();
            let complete = start.elapsed();
            assert!(command.error().is_none());
            assert_eq!(
                s.scene.polychrome_sprites.len() + s.scene.customs.len(),
                if mode == "rotation" { 24 } else { 192 }
            );
            if seq >= 30 {
                cpu.push(submit.as_secs_f64() * 1000.);
                total.push(complete.as_secs_f64() * 1000.);
            }
            if matches!(seq, 30 | 179 | 329) {
                let pixels = s.read(&frame).unwrap();
                if let Some(dir) = std::env::var_os("LOOM_GPUI_FRAMES") {
                    let path = std::path::Path::new(&dir).join(format!("{mode}-{seq}.bgra"));
                    std::fs::write(path, &pixels).unwrap();
                }
                let hash = pixels.iter().fold(0xcbf29ce484222325u64, |h, &b| {
                    (h ^ b as u64).wrapping_mul(0x100000001b3)
                });
                println!("{mode} frame={seq} BGRA={hash:016x}");
            }
        }
        for (stage, mut values) in [("submit", cpu), ("complete", total)] {
            values.sort_by(f64::total_cmp);
            let misses = values.iter().filter(|&&v| v > 1000. / 120.).count();
            println!(
                "swarm {mode} {stage} ms p50={:.3} p95={:.3} p99={:.3} max={:.3} over120={misses}",
                values[149], values[284], values[296], values[299]
            );
        }
    }
}

// Compares readbacks after premultiplying, where nearly transparent pixels
// cannot amplify rounding differences. A resampled bitmap and an exact shader
// may disagree along hard edges such as a sweep's seam, so 1% may differ.
fn close(a: &[u8], b: &[u8], tolerance: u8) -> bool {
    let premultiplied = |p: &[u8; 4]| {
        let a = p[3] as u16;
        [0, 1, 2].map(|i| ((p[i] as u16 * a + 127) / 255) as u8).into_iter().chain([p[3]])
    };
    let pixels = a.as_chunks::<4>().0;
    let differ = pixels
        .iter()
        .zip(b.as_chunks::<4>().0)
        .filter(|(x, y)| {
            premultiplied(x).zip(premultiplied(y)).any(|(p, q)| p.abs_diff(q) > tolerance)
        })
        .count();
    a.len() == b.len() && differ * 100 <= pixels.len()
}

#[test]
fn changing_gradients_use_a_shader_and_stable_ones_a_bitmap() {
    let mut warm = surface(1024, 768);
    warm.prepare(&[&swarm(0, false)]).unwrap();
    // New gradients are drawn by the shader in their first frame.
    assert_eq!(warm.scene.customs.len(), 192);
    for seq in 1..4 {
        let frame = swarm(seq, true);
        let pixels = warm.read(&frame).unwrap();
        let cold = surface(1024, 768).read(&frame).unwrap();
        // Shader and bitmap evaluate the same stops within rounding.
        if !close(&pixels, &cold, 2) {
            let mut over2 = 0usize;
            let mut over8 = 0usize;
            let mut max = 0u8;
            let mut warm_only = 0usize;
            let mut cold_only = 0usize;
            let mut both = 0usize;
            let mut first = None;
            let mut min_x = 1024usize;
            let mut min_y = 768usize;
            let mut max_x = 0usize;
            let mut max_y = 0usize;
            for (i, (x, y)) in pixels
                .as_chunks::<4>()
                .0
                .iter()
                .zip(cold.as_chunks::<4>().0)
                .enumerate()
            {
                let delta = x
                    .iter()
                    .zip(y.iter())
                    .map(|(p, q)| p.abs_diff(*q))
                    .max()
                    .unwrap_or(0);
                if delta > max {
                    max = delta;
                    first = Some((i % 1024, i / 1024, *x, *y, delta));
                }
                over2 += usize::from(delta > 2);
                over8 += usize::from(delta > 8);
                if delta > 2 {
                    let px = i % 1024;
                    let py = i / 1024;
                    min_x = min_x.min(px);
                    min_y = min_y.min(py);
                    max_x = max_x.max(px);
                    max_y = max_y.max(py);
                    warm_only += usize::from(x[3] != 0 && y[3] == 0);
                    cold_only += usize::from(x[3] == 0 && y[3] != 0);
                    both += usize::from(x[3] != 0 && y[3] != 0);
                }
            }
            let at = |buf: &[u8], px: usize, py: usize| {
                let i = (py * 1024 + px) * 4;
                [buf[i], buf[i + 1], buf[i + 2], buf[i + 3]]
            };
            panic!(
                "seq {seq} over2 {over2} over8 {over8} max {max} first {first:?} warm_only {warm_only} cold_only {cold_only} both {both} box {min_x},{min_y}-{max_x},{max_y} warm138 {:?} cold138 {:?} warm974 {:?} cold974 {:?}",
                at(&pixels, 138, 35),
                at(&cold, 138, 35),
                at(&pixels, 974, 108),
                at(&cold, 974, 108),
            );
        }
        // The 24 recolored gradients stay on the shader, the rest are cached.
        assert_eq!(warm.scene.customs.len(), 24);
        assert_eq!(warm.scene.polychrome_sprites.len(), 168);
        assert_eq!(warm.cache.tile_count(), 2);
        assert_eq!(warm.cache.rasters, 0);
    }
}

#[test]
fn rotation_reuses_one_texture_and_keeps_draw_order() {
    // A rotated group drawn between two overlapping quads stays between them.
    let frame = |angle: f32| {
        let (sin, cos) = angle.sin_cos();
        let mut list = List::new();
        list.quad([0., 0., 64., 64.], RED);
        list.push(11, &[F(cos), F(sin), F(-sin), F(cos), F(32.), F(32.)]);
        list.quad([-12., -12., 24., 24.], GREEN);
        list.quad([-6., -6., 12., 12.], BLUE);
        list.push(12, &[]);
        list.quad([30., 30., 4., 4.], WHITE);
        list.finish()
    };
    let mut warm = surface(64, 64);
    for step in 0..6 {
        let angle = 0.3 + step as f32 * 0.2;
        let pixels = warm.read(&frame(angle)).unwrap();
        assert!(pixels == surface(64, 64).read(&frame(angle)).unwrap());
        check(&pixels, 64, 2, 2, [255, 0, 0, 255]);
        check(&pixels, 64, 32, 32, [255; 4]);
        check(&pixels, 64, 32, 27, [0, 0, 255, 255]);
        check(&pixels, 64, 32, 21, [0, 255, 0, 255]);
    }
    // One scratch render, then one texture reused for every later angle.
    assert_eq!(warm.cache.rasters, 2);
    assert_eq!(warm.cache.layer_count(), 1);
}

#[test]
fn warped_source_tracks_nested_opacity_and_clip() {
    let mut warm = surface(96, 96);
    for (offset, opacity) in [(48., 0.5), (50., 0.5), (50., 0.25), (4., 0.25)] {
        let mut list = List::new();
        list.push(11, &[0, F(1.), F(-1.), 0, F(offset), F(48.)]);
        list.push(9, &[F(opacity)]);
        list.quad([-20., -20., 40., 40.], RED);
        list.push(10, &[]);
        list.push(12, &[]);
        let frame = list.finish();
        let mut cold = surface(96, 96);
        assert!(warm.read(&frame).unwrap() == cold.read(&frame).unwrap());
        // New children start in a scratch page and keep one texture after.
        assert!(warm.cache.layer_count() <= 1);
    }
    warm.prepare(&[&List::new().finish()]).unwrap();
    assert_eq!(warm.cache.layer_count(), 0);
}

#[cfg(has_paths)]
#[test]
fn a_ring_paints_its_arcs_with_a_vertical_gradient() {
    let ring = |arcs: &[f32]| {
        let mut p = vec![0, 0, F(32.), F(32.), F(12.), F(4.), RED, BLUE, arcs.len() as u32 / 2];
        p.extend(arcs.iter().map(|v| F(*v)));
        let mut list = List::new();
        list.push(76, &p);
        list.finish()
    };
    use std::f32::consts::{PI, TAU};
    let mut s = surface(32, 32);
    let whole = s.read(&ring(&[0., TAU])).unwrap();
    check(&whole, 32, 16, 16, [0; 4]);
    check(&whole, 32, 3, 16, [124, 0, 131, 255]);
    check(&whole, 32, 28, 16, [124, 0, 131, 255]);
    check(&whole, 32, 16, 3, [227, 0, 28, 255]);
    let right = s.read(&ring(&[-PI / 4., PI / 2.])).unwrap();
    check(&right, 32, 28, 16, [124, 0, 131, 255]);
    check(&right, 32, 3, 16, [0; 4]);
    check(&s.read(&ring(&[0., 0.])).unwrap(), 32, 28, 16, [0; 4]);
    let mut broken = ring(&[0., TAU]);
    broken.truncate(broken.len() - 12);
    assert!(s.read(&broken).is_err());
}

#[test]
fn arcs_of_a_ring_end_in_half_circles_and_scale_with_it() {
    use std::f32::consts::PI;
    let ring = |factor: f32, arcs: &[f32]| {
        let mut p = vec![0, 0, F(32. / factor), F(32. / factor), F(12. / factor), F(4. / factor), RED, RED];
        p.push(arcs.len() as u32 / 2);
        p.extend(arcs.iter().map(|v| F(*v)));
        let mut list = List::new();
        list.push(11, &[F(factor), 0, 0, F(factor), 0, 0]);
        list.push(76, &p);
        list.push(12, &[]);
        list.finish()
    };
    let mut s = surface(32, 32);
    let plain = s.read(&ring(1., &[0., PI / 2.])).unwrap();
    let alpha = |x: usize, y: usize| plain[(y * 32 + x) * 4 + 3];
    assert_eq!([alpha(27, 17), alpha(17, 27), alpha(27, 12)], [255, 255, 0]);
    assert!(alpha(27, 14) > 200 && alpha(25, 14) < 60);
    let turned = s.read(&ring(1., &[-4. * PI, PI / 4., 2.25 * PI, PI / 4.])).unwrap();
    let close = |other: &[u8]| plain.iter().zip(other).all(|(a, b)| a.abs_diff(*b) <= 3);
    assert!(close(&turned));
    assert!(close(&s.read(&ring(2., &[0., PI / 2.])).unwrap()));
}

#[cfg(has_paths)]
#[test]
fn cached_paths_follow_new_generations() {
    let frame = |generation: u32, right: bool| {
        let mut list = List::new();
        let x = if right { 32. } else { 0. };
        let mut path = vec![7, 0, generation, 0, 4];
        for (op, px, py) in [(0, x, 0.), (1, x + 32., 0.), (1, x + 32., 32.), (4, 0., 0.)] {
            path.extend([op, F(px), F(py), 0, 0, 0, 0]);
        }
        list.push(15, &path);
        list.push(6, &[7, 0, generation, 0, 0, WHITE, 0, 0, 0, 0, F(10.), 0, F(1.), 0, 0]);
        list.finish()
    };
    let mut s = surface(64, 32);
    for _ in 0..2 {
        let pixels = s.read(&frame(1, false)).unwrap();
        check(&pixels, 64, 28, 4, [255; 4]);
        check(&pixels, 64, 60, 4, [0; 4]);
    }
    let pixels = s.read(&frame(2, true)).unwrap();
    check(&pixels, 64, 28, 4, [0; 4]);
    check(&pixels, 64, 60, 4, [255; 4]);
}

// Every group's children move by a fraction of a pixel each frame, so each
// opacity group renders offscreen again.
fn churn(frame: u32) -> Vec<u8> {
    let mut list = List::new();
    let t = frame as f32 * 0.37;
    for i in 0..64 {
        let x = (i % 8) as f32 * 120. + 10.;
        let y = (i / 8) as f32 * 90. + 10.;
        list.push(9, &[F(0.6)]);
        list.quad([x + t.sin() * 10., y, 60., 40.], RED);
        list.quad([x + 20., y + 20. + t.cos() * 10., 60., 40.], BLUE);
        list.push(10, &[]);
    }
    list.finish()
}

#[test]
#[ignore]
fn churn_bench() {
    use objc2_metal::MTLCommandBuffer;
    use std::time::Instant;
    let mut s = surface(1024, 768);
    let (mut cpu, mut total) = (Vec::new(), Vec::new());
    for seq in 0..330 {
        let frame = churn(seq);
        let start = Instant::now();
        s.prepare(&[&frame]).unwrap();
        let command = s.renderer.render_scene(&s.scene, s.viewport).unwrap();
        let submit = start.elapsed().as_secs_f64() * 1000.;
        command.waitUntilCompleted();
        if seq >= 30 {
            cpu.push(submit);
            total.push(start.elapsed().as_secs_f64() * 1000.);
        }
    }
    for (stage, mut v) in [("submit", cpu), ("complete", total)] {
        v.sort_by(f64::total_cmp);
        println!("churn {stage} p50={:.3} p95={:.3} max={:.3} rasters={}", v[149], v[284], v[299], s.cache.rasters);
    }
}

#[test]
fn group_opacity_fades_a_bordered_fill_as_one_picture() {
    let mut list = List::new();
    list.quad([0., 0., 32., 32.], 0x000000ff);
    list.push(9, &[F(0.5)]);
    list.push(
        3,
        &[
            0,
            0,
            F(32.),
            F(32.),
            0,
            0,
            0,
            0,
            RED,
            F(4.),
            WHITE,
            0,
            0,
            0,
            0,
            0,
        ],
    );
    list.push(10, &[]);
    let pixels = surface(32, 32).read(&list.finish()).unwrap();
    check(&pixels, 32, 1, 16, [128, 128, 128, 255]);
    check(&pixels, 32, 16, 16, [128, 0, 0, 255]);
}

#[test]
fn nested_changing_groups_share_leveled_scratch_pages() {
    // A mask inside a rotation inside a fading group, all changing each frame.
    let frame = |step: u32| {
        let t = step as f32 * 0.25;
        let (sin, cos) = t.sin_cos();
        let mut list = List::new();
        list.quad([0., 0., 96., 96.], WHITE);
        list.push(9, &[F(0.75)]);
        list.quad([4. + t, 4., 40., 40.], RED);
        list.push(11, &[F(cos), F(sin), F(-sin), F(cos), F(48.), F(48.)]);
        list.push(66, &[]);
        list.quad([-20., -20., 40., 30. + t], WHITE);
        list.push(67, &[]);
        list.quad([-20., -20., 40., 40.], BLUE);
        list.quad([-6., -6., 12., 12.], GREEN);
        list.push(68, &[]);
        list.push(12, &[]);
        list.push(10, &[]);
        list.finish()
    };
    let mut warm = surface(96, 96);
    for step in 0..6 {
        let pixels = warm.read(&frame(step)).unwrap();
        assert!(pixels == surface(96, 96).read(&frame(step)).unwrap());
        // The green square at the rotation center shows through the mask,
        // faded over white.
        check(&pixels, 96, 48, 48, [64, 255, 64, 255]);
        assert_eq!(warm.cache.layer_count(), 0);
        assert_eq!(warm.cache.pooled_pages(256), 2);
        assert_eq!(warm.cache.target_bytes().1, 4 * 1024 * 1024);
    }
}

fn large_group(width: f32, height: f32, step: u32) -> Vec<u8> {
    large_group_beside(width, height, step, 0.)
}

fn large_group_beside(width: f32, height: f32, step: u32, x: f32) -> Vec<u8> {
    let mut list = List::new();
    list.quad([0., 0., 2800., 700.], WHITE);
    list.push(9, &[F(0.5)]);
    list.quad([0., 0., width, height], RED);
    list.quad([10. + step as f32, 10., 40., 40.], BLUE);
    list.push(10, &[]);
    list.quad([x, 650., 20., 20.], GREEN);
    list.finish()
}

#[test]
fn a_group_that_grows_and_shrinks_keeps_its_textures() {
    let widths = (0..40).map(|step| if step < 20 { 2310 + step * 2 } else { 2388 - step * 2 });
    let mut warm = surface(2800, 700);
    let mut most = 0;
    for (step, width) in widths.enumerate() {
        let frame = large_group(width as f32, 600., step as u32);
        let pixels = warm.read(&frame).unwrap();
        assert!(pixels == surface(2800, 700).read(&frame).unwrap(), "step {step}");
        check(&pixels, 2800, width as usize - 1, 300, [255, 128, 128, 255]);
        check(&pixels, 2800, width as usize, 300, [255; 4]);
        let (layers, pool) = warm.cache.target_bytes();
        most = most.max(layers + pool);
    }
    assert_eq!(warm.cache.rasters, 40);
    assert!(warm.cache.targets <= 4, "{} textures", warm.cache.targets);
    assert!(most <= 2 * 2560 * 640 * 4, "{most} bytes");
    for _ in 0..4 {
        warm.painted = false;
        warm.pending = Damage::Full;
        let mut list = List::new();
        list.quad([0., 0., 2800., 700.], WHITE);
        warm.read(&list.finish()).unwrap();
    }
    assert_eq!(warm.cache.target_bytes(), (0, 0));
}

#[test]
fn a_masked_group_that_changes_size_matches_a_new_one() {
    let mut warm = surface(2800, 700);
    for step in 0..12 {
        let width = 2300. + step as f32 * 3.;
        let mut list = List::new();
        list.quad([0., 0., 2800., 700.], WHITE);
        list.push(66, &[]);
        list.quad([0., 0., width, 600.], WHITE);
        list.push(67, &[]);
        list.quad([0., 0., 2800., 600.], BLUE);
        list.quad([step as f32, 0., 30., 30.], GREEN);
        list.push(68, &[]);
        let frame = list.finish();
        let pixels = warm.read(&frame).unwrap();
        assert!(pixels == surface(2800, 700).read(&frame).unwrap(), "step {step}");
        check(&pixels, 2800, width as usize - 1, 300, [0, 0, 255, 255]);
        check(&pixels, 2800, width as usize, 300, [255; 4]);
    }
    assert!(warm.cache.targets <= 8, "{} textures", warm.cache.targets);
}

fn page_sized_group(width: f32, small: f32, step: u32) -> Vec<u8> {
    let mut list = List::new();
    list.quad([0., 0., 2100., 1700.], WHITE);
    list.push(66, &[]);
    list.quad([0., 0., width, 980.], WHITE);
    list.push(67, &[]);
    list.quad([0., 0., 2100., 980.], BLUE);
    list.quad([step as f32, 0., 30., 30.], RED);
    list.push(68, &[]);
    list.push(9, &[F(0.5)]);
    list.quad([0., 1000., 40., small], RED);
    list.quad([step as f32, 1000., 8., 8.], GREEN);
    list.push(10, &[]);
    list.finish()
}

#[test]
fn a_changing_group_as_large_as_a_scratch_page_keeps_its_textures() {
    let mut warm = surface(2100, 1700);
    for step in 0..12 {
        let frame = page_sized_group(1930. + step as f32 * 3., 40., step);
        let pixels = warm.read(&frame).unwrap();
        assert!(pixels == surface(2100, 1700).read(&frame).unwrap(), "step {step}");
    }
    assert!(warm.cache.targets <= 10, "{} textures", warm.cache.targets);
}

#[test]
fn a_steady_group_leaves_the_scratch_pages_alone() {
    let mut warm = surface(2100, 1700);
    for step in 0..20 {
        warm.read(&page_sized_group(1930., 600., step)).unwrap();
    }
    assert!(warm.cache.targets <= 5, "{} textures", warm.cache.targets);
}

#[test]
fn a_still_group_in_a_changing_group_is_drawn_as_often_as_before() {
    let mut warm = surface(2800, 700);
    let mut rasters = 0;
    for step in 0..60 {
        let mut list = List::new();
        list.quad([0., 0., 2800., 700.], WHITE);
        let inside = step > 7;
        if inside {
            list.push(9, &[F(0.9)]);
            list.quad([0., 610., 2500., 40.], GREEN);
            list.quad([step as f32, 620., 20., 20.], BLUE);
        }
        list.push(9, &[F(0.5)]);
        list.quad([0., 0., 2300. + step.min(5) as f32, 600.], RED);
        list.quad([20., 20., 60., 60.], BLUE);
        list.push(10, &[]);
        if inside {
            list.push(10, &[]);
        }
        let frame = list.finish();
        let pixels = warm.read(&frame).unwrap();
        assert!(pixels == surface(2800, 700).read(&frame).unwrap(), "step {step}");
        if step == 7 {
            rasters = warm.cache.rasters;
        }
    }
    assert_eq!(warm.cache.rasters, rasters + 52);
}

#[test]
fn a_group_that_crosses_a_rounding_step_holds_two_textures() {
    for frames in 1..=3 {
        let mut warm = surface(2800, 700);
        let mut most = 0;
        for step in 0..60 * frames {
            let frame = large_group(2480. + (step / frames) as f32 * 3., 600., step);
            let pixels = warm.read(&frame).unwrap();
            assert!(pixels == surface(2800, 700).read(&frame).unwrap(), "step {step}");
            if step >= 6 * frames {
                let (layers, pool) = warm.cache.target_bytes();
                most = most.max(layers + pool);
            }
        }
        assert!(warm.cache.targets <= 8, "{} textures", warm.cache.targets);
        assert!(most <= 2 * 2816 * 640 * 4, "{most} bytes for {frames}");
    }
}

#[test]
fn sizes_that_take_turns_keep_their_textures() {
    let mut warm = surface(2800, 1000);
    let mut settled = 0;
    for step in 0..90 {
        let width = 2470. + (step / 3 % 2) as f32 * 2.;
        warm.read(&large_group_beside(width, 980., step / 3, step as f32)).unwrap();
        if step == 29 {
            settled = warm.cache.targets;
        }
    }
    assert_eq!(warm.cache.targets, settled);
}

#[test]
fn a_large_group_that_slides_between_pixels_keeps_its_textures() {
    let mut warm = surface(2800, 1000);
    for step in 0..120 {
        let x = 10. + step as f32 * 0.5;
        let mut list = List::new();
        list.quad([0., 0., 2800., 1000.], WHITE);
        list.push(9, &[F(0.5)]);
        list.quad([x, 10. + step as f32 * 0.75, 2400., 700.], RED);
        list.quad([x + 20., 30., 40., 40.], BLUE);
        list.push(10, &[]);
        let frame = list.finish();
        let pixels = warm.read(&frame).unwrap();
        assert!(pixels == surface(2800, 1000).read(&frame).unwrap(), "step {step}");
    }
    assert!(warm.cache.targets <= 16, "{} textures", warm.cache.targets);
}

#[test]
fn a_stretched_group_matches_a_new_one() {
    let mut warm = surface(2800, 900);
    for step in 0..30 {
        let mut list = List::new();
        list.quad([0., 0., 2800., 900.], WHITE);
        list.push(11, &[F(1. + step as f32 * 0.002), 0, 0, F(1.), F(3.3), 0]);
        list.quad([0., 0., 2300., 600.], RED);
        for i in 0..100 {
            list.quad([i as f32 * 23.7, 40.6, 9.4, 300.2], if i % 2 == 0 { BLUE } else { GREEN });
        }
        list.push(12, &[]);
        let frame = list.finish();
        let pixels = warm.read(&frame).unwrap();
        assert!(pixels == surface(2800, 900).read(&frame).unwrap(), "step {step}");
    }
}

#[test]
fn a_group_that_stops_changing_gets_an_exact_texture() {
    let mut warm = surface(2800, 700);
    for step in 0..6 {
        warm.read(&large_group(2300. + step as f32, 600., step)).unwrap();
    }
    assert_eq!(warm.cache.target_bytes().0, 2560 * 640 * 4);
    let rasters = warm.cache.rasters;
    for step in 1..40 {
        let frame = large_group_beside(2305., 600., 5, step as f32);
        let pixels = warm.read(&frame).unwrap();
        assert!(pixels == surface(2800, 700).read(&frame).unwrap(), "step {step}");
        if step > 4 {
            assert_eq!(warm.cache.target_bytes().1, 0, "step {step}");
        }
    }
    assert_eq!(warm.cache.rasters, rasters + 1);
    assert_eq!(warm.cache.target_bytes(), (2309 * 604 * 4, 0));
    let targets = warm.cache.targets;
    for step in 0..12 {
        warm.read(&large_group(2305., 600., 20 + step)).unwrap();
    }
    assert_eq!(warm.cache.target_bytes().0, 2309 * 604 * 4);
    assert!(warm.cache.targets <= targets + 1);
}

#[test]
fn a_group_that_stops_growing_frees_its_rounded_textures() {
    let mut warm = surface(2800, 700);
    for step in 0..16 {
        let width = 2300. + step.min(5) as f32;
        let frame = large_group(width, 600., step);
        let pixels = warm.read(&frame).unwrap();
        assert!(pixels == surface(2800, 700).read(&frame).unwrap(), "step {step}");
        let (layers, pool) = warm.cache.target_bytes();
        assert!(layers + pool <= 2 * 2560 * 640 * 4, "step {step}: {layers} and {pool}");
    }
    assert_eq!(warm.cache.target_bytes(), (2309 * 604 * 4, 2309 * 604 * 4));
}

#[test]
fn a_group_that_changes_size_once_keeps_an_exact_texture() {
    let mut warm = surface(2800, 700);
    warm.read(&large_group(2300., 600., 0)).unwrap();
    warm.read(&large_group(2303., 600., 0)).unwrap();
    assert_eq!(warm.cache.target_bytes().0, 2307 * 604 * 4);
}

#[test]
fn a_group_that_changes_in_every_other_frame_keeps_its_textures() {
    let mut warm = surface(2800, 700);
    for step in 0..40 {
        let frame = large_group_beside(2300. + (step / 2) as f32, 600., step / 2, step as f32);
        let pixels = warm.read(&frame).unwrap();
        assert!(pixels == surface(2800, 700).read(&frame).unwrap(), "step {step}");
    }
    assert_eq!(warm.cache.rasters, 20);
    assert!(warm.cache.targets <= 4, "{} textures", warm.cache.targets);
}

#[test]
fn glass_in_a_group_that_changes_size_matches_a_new_one() {
    let mut warm = surface(2800, 700);
    for step in 0..6 {
        let width = 2300. + step as f32 * 2.;
        let mut list = List::new();
        list.quad([0., 0., 2800., 700.], WHITE);
        list.push(9, &[F(0.5)]);
        list.quad([0., 0., width, 600.], RED);
        backdrop(&mut list, [0., 200., width, 100.], [40., 1., 0.], 0, BLUE, 0);
        list.push(10, &[]);
        let frame = list.finish();
        let pixels = warm.read(&frame).unwrap();
        assert!(pixels == surface(2800, 700).read(&frame).unwrap(), "step {step}");
    }
}

#[test]
fn a_rotated_group_that_changes_size_matches_a_new_one() {
    let mut warm = surface(2800, 900);
    let (sin, cos) = 0.03f32.sin_cos();
    for step in 0..8 {
        let mut list = List::new();
        list.quad([0., 0., 2800., 900.], WHITE);
        list.push(11, &[F(cos), F(sin), F(-sin), F(cos), F(60.), F(20.)]);
        list.quad([0., 0., 2300. + step as f32 * 3., 600.], RED);
        list.quad([step as f32, 40., 300., 40.], BLUE);
        list.push(12, &[]);
        let frame = list.finish();
        let pixels = warm.read(&frame).unwrap();
        let cold = surface(2800, 900).read(&frame).unwrap();
        assert!(pixels == cold, "step {step}");
    }
}

#[test]
fn a_group_that_scales_between_pixels_matches_a_new_one() {
    let mut warm = surface(2800, 900);
    for step in 0..24 {
        let scale = 1. + step as f32 * 0.0037;
        let mut list = List::new();
        list.quad([0., 0., 2800., 900.], WHITE);
        list.push(11, &[F(scale), 0, 0, F(scale), F(20.3 + step as f32 * 0.41), F(30.7)]);
        list.push(9, &[F(0.7)]);
        list.quad([0., 0., 2300.5, 600.25], RED);
        for i in 0..40 {
            list.quad([i as f32 * 57.3, 40.6, 20.4, 300.2], if i % 2 == 0 { BLUE } else { GREEN });
        }
        list.push(10, &[]);
        list.push(12, &[]);
        let frame = list.finish();
        let pixels = warm.read(&frame).unwrap();
        assert!(pixels == surface(2800, 900).read(&frame).unwrap(), "step {step}");
    }
    assert!(warm.cache.targets <= 10, "{} textures", warm.cache.targets);
}

#[test]
fn a_large_group_of_one_size_keeps_an_exact_texture() {
    let mut warm = surface(2800, 700);
    for step in 0..6 {
        warm.read(&large_group(2300., 600., step)).unwrap();
        assert_eq!(warm.cache.target_bytes().0, 2304 * 604 * 4);
    }
    assert_eq!(warm.cache.targets, 2);
}

#[test]
fn changing_nested_rows_only_need_two_targets_per_row() {
    check_nested_rows(3, 223);
    check_nested_rows(5, 247);
}

fn check_nested_rows(depth: usize, faded: u8) {
    let mut warm = surface(1200, 630);
    for step in 0..4 {
        let mut list = List::new();
        list.quad([0., 0., 1200., 630.], WHITE);
        for (row, color) in [RED, GREEN, BLUE].into_iter().enumerate() {
            let y = row as f32 * 210.;
            for _ in 0..depth {
                list.push(9, &[F(0.5)]);
            }
            list.quad([0., y, 1200., 200.], color);
            list.quad([step as f32, y, 24., 24.], WHITE);
            for _ in 0..depth {
                list.push(10, &[]);
            }
        }
        let frame = list.finish();
        let pixels = warm.read(&frame).unwrap();
        assert!(pixels == surface(1200, 630).read(&frame).unwrap());
        check(&pixels, 1200, 600, 100, [255, faded, faded, 255]);
        check(&pixels, 1200, 600, 310, [faded, 255, faded, 255]);
        check(&pixels, 1200, 600, 520, [faded, faded, 255, 255]);
        assert_eq!(warm.cache.pooled_pages(256), 6);
    }
}

#[test]
fn narrow_group_reuses_the_previous_scratch_shelf() {
    check_previous_scratch_shelf(false);
}

#[test]
fn nested_group_does_not_hide_the_previous_scratch_shelf() {
    check_previous_scratch_shelf(true);
}

fn check_previous_scratch_shelf(nested: bool) {
    let mut warm = surface(2048, 630);
    for step in 0..4 {
        let mut list = List::new();
        list.quad([0., 0., 2048., 630.], WHITE);
        for (i, width) in [1200., 2000., 800.].into_iter().enumerate() {
            let y = i as f32 * 210.;
            list.push(9, &[F(0.5)]);
            list.quad([0., y, width, 200.], RED);
            list.quad([step as f32, y, 24., 24.], BLUE);
            if nested && i == 0 {
                list.push(9, &[F(0.5)]);
                list.quad([0., y, 24., 24.], GREEN);
                list.quad([step as f32, y, 12., 12.], BLUE);
                list.push(10, &[]);
            }
            list.push(10, &[]);
        }
        let frame = list.finish();
        let pixels = warm.read(&frame).unwrap();
        assert!(pixels == surface(2048, 630).read(&frame).unwrap());
        check(&pixels, 2048, 1199, 100, [255, 128, 128, 255]);
        check(&pixels, 2048, 799, 520, [255, 128, 128, 255]);
        check(&pixels, 2048, 800, 520, [255, 255, 255, 255]);
        assert_eq!(warm.cache.pooled_pages(256), 2 + usize::from(nested));
    }
}

#[test]
fn nested_rows_reuse_a_scratch_shelf_older_than_two_pages() {
    let rows = [
        (1200, RED, [255, 223, 223, 255]),
        (2000, GREEN, [223, 255, 223, 255]),
        (2000, BLUE, [223, 223, 255, 255]),
        (800, 0xffff00ff, [255, 255, 223, 255]),
    ];
    let white = [255; 4];
    let mut warm = surface(2048, 840);
    for step in 0..4 {
        let mut list = List::new();
        list.quad([0., 0., 2048., 840.], WHITE);
        for (row, (width, color, _)) in rows.into_iter().enumerate() {
            let y = row as f32 * 210.;
            for _ in 0..3 {
                list.push(9, &[F(0.5)]);
            }
            list.quad([0., y, width as f32, 200.], color);
            list.quad([step as f32 * 8., y, 24., 24.], WHITE);
            for _ in 0..3 {
                list.push(10, &[]);
            }
        }
        let frame = list.finish();
        let pixels = warm.read(&frame).unwrap();
        assert!(pixels == surface(2048, 840).read(&frame).unwrap());
        for (row, (width, _, faded)) in rows.into_iter().enumerate() {
            let y = row * 210;
            let left = if step == 0 { white } else { faded };
            check(&pixels, 2048, 4, y + 12, left);
            check(&pixels, 2048, width - 1, y + 100, faded);
            check(&pixels, 2048, width, y + 100, white);
            check(&pixels, 2048, width - 1, y + 205, white);
        }
        assert_eq!(warm.cache.pooled_pages(256), 6);
        assert_eq!(
            warm.cache.target_bytes(),
            (0, 6 * crate::budget::scratch_page_bytes(256))
        );
    }
}

#[test]
fn a_widening_row_does_not_take_the_following_tall_groups_target() {
    let mut warm = surface(2048, 2048);
    for step in 0..4 {
        let mut list = List::new();
        let widths = if step == 0 {
            [1200., 2000., 2000., 800.]
        } else {
            [2000.; 4]
        };
        for (row, width) in widths.into_iter().chain([2000.]).enumerate() {
            let (y, height) = if row < 4 {
                (row as f32 * 210., 200.)
            } else {
                (0., 2044.)
            };
            list.push(9, &[F(0.5)]);
            list.quad([0., y, width, height], RED);
            list.quad([step as f32 * 8., y, 24., 24.], BLUE);
            list.push(10, &[]);
        }
        let frame = list.finish();
        let pixels = warm.read(&frame).unwrap();
        assert!(pixels == surface(2048, 2048).read(&frame).unwrap());
        let short = if step == 0 { 3 } else { 4 };
        assert_eq!(warm.cache.pooled_pages(256), short);
        assert_eq!(warm.cache.pooled_pages(2048), 1);
        assert_eq!(warm.cache.targets, short + 1);
    }
}

#[test]
fn overflowing_short_groups_keep_short_scratch_pages() {
    let frame = |step: u32| {
        let mut list = List::new();
        list.quad([0., 0., 2048., 420.], WHITE);
        for i in 0..2 {
            list.push(9, &[F(0.45 + step as f32 * 0.01)]);
            list.quad([0., i as f32 * 210., 2000., 200.], RED);
            list.quad([step as f32, i as f32 * 210., 24., 24.], BLUE);
            list.push(10, &[]);
        }
        list.finish()
    };
    let mut warm = surface(2048, 420);
    for step in 0..4 {
        let pixels = warm.read(&frame(step)).unwrap();
        assert!(pixels == surface(2048, 420).read(&frame(step)).unwrap());
        assert_eq!(warm.cache.pooled_pages(256), 2);
        assert_eq!(warm.cache.pooled_pages(1024), 0);
        assert_eq!(warm.cache.pooled_pages(2048), 0);
        assert_eq!(
            warm.cache.target_bytes().1,
            crate::budget::scratch_page_bytes(256) * 2
        );
    }
}

#[test]
fn short_slots_leave_a_reused_tall_page() {
    let medium = |step: u32| {
        let mut list = List::new();
        list.quad([0., 0., 2400., 700.], WHITE);
        list.push(9, &[F(0.45 + step as f32 * 0.01)]);
        list.quad([10., 10., 390., 580.], RED);
        list.quad([20. + step as f32, 20., 24., 24.], BLUE);
        list.push(10, &[]);
        list.finish()
    };
    let short = |step: u32| {
        let mut list = List::new();
        list.quad([0., 0., 2400., 700.], WHITE);
        for i in 0..6 {
            list.push(9, &[F(0.45 + step as f32 * 0.01)]);
            let x = i as f32 * 400.;
            list.quad([x, 10., 390., 200.], RED);
            list.quad([x + step as f32, 20., 24., 24.], BLUE);
            list.push(10, &[]);
        }
        list.finish()
    };
    let mut warm = surface(2400, 700);
    for step in 0..3 {
        let pixels = warm.read(&medium(step)).unwrap();
        assert!(pixels == surface(2400, 700).read(&medium(step)).unwrap());
        assert_eq!(warm.cache.pooled_pages(1024), 1);
    }
    for step in 3..8 {
        let pixels = warm.read(&short(step)).unwrap();
        assert!(pixels == surface(2400, 700).read(&short(step)).unwrap());
        let short_pages = if step == 3 { 0 } else { 2 };
        assert_eq!(warm.cache.pooled_pages(256), short_pages);
        assert_eq!(
            warm.cache.target_bytes().1,
            crate::budget::scratch_page_bytes(256) * short_pages
        );
    }
}

#[test]
fn overflowing_medium_groups_keep_medium_scratch_pages() {
    let frame = |step: u32| {
        let mut list = List::new();
        list.quad([0., 0., 2400., 600.], WHITE);
        for i in 0..6 {
            list.push(9, &[F(0.45 + step as f32 * 0.01)]);
            let x = i as f32 * 400.;
            list.quad([x, 10., 390., 580.], RED);
            list.quad([x + step as f32, 20., 24., 24.], BLUE);
            list.push(10, &[]);
        }
        list.finish()
    };
    let mut warm = surface(2400, 600);
    for step in 0..4 {
        let pixels = warm.read(&frame(step)).unwrap();
        assert!(pixels == surface(2400, 600).read(&frame(step)).unwrap());
        assert_eq!(warm.cache.pooled_pages(1024), 2);
        assert_eq!(warm.cache.pooled_pages(2048), 0);
        assert_eq!(
            warm.cache.target_bytes().1,
            crate::budget::scratch_page_bytes(1024) * 2
        );
    }
}

#[test]
fn short_groups_release_tall_scratch_pages_after_resize() {
    let tall = |step: u32| {
        let mut list = List::new();
        list.quad([0., 0., 128., 1200.], WHITE);
        list.push(9, &[F(0.4 + step as f32 * 0.01)]);
        list.quad([8., 8., 96., 1100.], RED);
        list.quad([16. + step as f32, 24., 20., 20.], BLUE);
        list.push(10, &[]);
        list.finish()
    };
    let short = |step: u32| {
        let mut list = List::new();
        list.quad([0., 0., 128., 200.], WHITE);
        list.push(9, &[F(0.4 + step as f32 * 0.01)]);
        list.quad([8., 8., 96., 80.], RED);
        list.quad([16. + step as f32, 24., 20., 20.], BLUE);
        list.push(10, &[]);
        list.finish()
    };
    let mut warm = surface(128, 1200);
    for step in 0..3 {
        let pixels = warm.read(&tall(step)).unwrap();
        assert!(pixels == surface(128, 1200).read(&tall(step)).unwrap());
        assert_eq!(warm.cache.pooled_pages(2048), 1);
        assert_eq!(
            warm.cache.target_bytes().1,
            crate::budget::scratch_page_bytes(2048)
        );
    }
    warm.resize(128, 200, 1.).unwrap();
    for step in 3..7 {
        let pixels = warm.read(&short(step)).unwrap();
        assert!(pixels == surface(128, 200).read(&short(step)).unwrap());
        assert_eq!(warm.cache.pooled_pages(2048), 0);
        if step > 3 {
            assert_eq!(warm.cache.pooled_pages(256), 1);
            assert_eq!(
                warm.cache.target_bytes().1,
                crate::budget::scratch_page_bytes(256)
            );
        }
    }
}

#[test]
fn shadowed_offscreen_groups_stay_pixel_identical_across_frames() {
    let frame = |step: u32| {
        let mut list = List::new();
        list.quad([0., 0., 160., 120.], WHITE);
        list.push(9, &[F(0.55 + step as f32 * 0.01)]);
        list.push(
            3,
            &[
                F(20.),
                F(16.),
                F(80.),
                F(48.),
                F(8.),
                F(8.),
                F(8.),
                F(8.),
                RED,
                0,
                0,
                F(2.),
                F(4.),
                F(6.),
                F(1.),
                0x000000cc,
            ],
        );
        list.quad([28. + step as f32, 24., 24., 16.], BLUE);
        list.push(10, &[]);
        list.finish()
    };
    let mut warm = surface(160, 120);
    for step in 0..6 {
        let pixels = warm.read(&frame(step)).unwrap();
        assert!(pixels == surface(160, 120).read(&frame(step)).unwrap());
    }
}

#[test]
fn tall_group_after_short_group_keeps_its_bottom_edge() {
    let mut surface = surface(128, 600);
    for step in 0..6 {
        let mut list = List::new();
        list.quad([0., 0., 128., 600.], WHITE);
        list.push(9, &[F(0.5)]);
        list.quad([0., 0., 60., 32.], RED);
        list.quad([step as f32, 20., 48., 12.], BLUE);
        list.push(10, &[]);
        list.push(9, &[F(0.5)]);
        for _ in 0..2 {
            list.push(66, &[]);
            list.quad([64., 0., 60., 580.], WHITE);
            list.push(67, &[]);
        }
        list.quad([64., 0., 60., 580.], RED);
        list.quad([64. + step as f32, 568., 48., 12.], BLUE);
        list.push(68, &[]);
        list.push(68, &[]);
        list.push(10, &[]);
        let pixels = surface.read(&list.finish()).unwrap();
        check(&pixels, 128, 24, 28, [128, 128, 255, 255]);
        check(&pixels, 128, 88, 578, [128, 128, 255, 255]);
        check(&pixels, 128, 88, 582, [255, 255, 255, 255]);
        if step == 0 {
            assert_eq!(surface.cache.pooled_pages(256), 1);
            assert_eq!(surface.cache.pooled_pages(1024), 2);
        }
    }
    assert_eq!(surface.cache.pooled_pages(1024), 2);
    assert_eq!(surface.cache.pooled_pages(256), 1);
    assert_eq!(
        surface.cache.target_bytes().1,
        crate::budget::scratch_page_bytes(256) + crate::budget::scratch_page_bytes(1024) * 2
    );
}

#[test]
fn scratch_page_height_includes_both_gutters() {
    for (height, page) in [(1020, 1024), (1021, 2048)] {
        let mut surface = surface(64, 1040);
        let mut list = List::new();
        list.quad([0., 0., 64., 1040.], WHITE);
        list.push(9, &[F(0.5)]);
        list.quad([0., 0., 48., height as f32], BLUE);
        list.quad([0., 0., 12., 12.], RED);
        list.push(10, &[]);
        let pixels = surface.read(&list.finish()).unwrap();
        check(&pixels, 64, 24, height - 1, [128, 128, 255, 255]);
        check(&pixels, 64, 24, height, [255, 255, 255, 255]);
        assert_eq!(surface.cache.pooled_pages(page), 1);
    }
}

#[test]
fn large_groups_keep_spares_for_recurring_sizes() {
    let mut s = surface(64, 2700);
    for heights in [[2050, 2051, 2052], [2050, 2350, 2650]] {
        let mut settled = 0;
        for step in 0..36 {
            let height = heights[step % 3];
            let mut list = List::new();
            list.push(9, &[F(0.5)]);
            list.quad([0., 0., 64., height as f32], RED);
            list.quad([step as f32, 0., 8., 8.], BLUE);
            list.push(10, &[]);
            let frame = list.finish();
            let pixels = s.read(&frame).unwrap();
            assert!(pixels == surface(64, 2700).read(&frame).unwrap());
            check(&pixels, 64, 32, height - 1, [255, 0, 0, 128]);
            check(&pixels, 64, 32, height, [0; 4]);
            if step == 17 {
                settled = s.cache.targets;
            }
        }
        assert_eq!(s.cache.targets, settled, "{heights:?}");
        let spares: usize = heights[..2].iter().map(|height| (64 + 4) * (height + 4) * 4).sum();
        assert_eq!(s.cache.target_bytes().1, spares);
    }
}

#[test]
fn idle_nested_mask_spares_are_evicted_after_outer_group_caches() {
    let frame = |step: u32| {
        let mut list = List::new();
        list.quad([step as f32, 0., 4., 4.], RED);
        list.push(66, &[]);
        list.quad([0., 0., 128., 128.], WHITE);
        list.push(67, &[]);
        list.push(66, &[]);
        list.quad([16., 16., 96., 96.], WHITE);
        list.push(67, &[]);
        list.quad([16., 16., 96., 96.], BLUE);
        list.push(68, &[]);
        list.push(68, &[]);
        list.finish()
    };
    let mut s = surface(128, 128);
    let _ = s.read(&frame(0)).unwrap();
    let _ = s.read(&frame(1)).unwrap();
    assert_eq!(s.cache.layer_count(), 1);
    assert!(s.cache.target_bytes().1 > 0);
    let rasters_after_cache = s.cache.rasters;
    for step in 2..6 {
        let pixels = s.read(&frame(step)).unwrap();
        check(&pixels, 128, 64, 64, [0, 0, 255, 255]);
    }
    assert_eq!(s.cache.rasters, rasters_after_cache);
    assert_eq!(s.cache.target_bytes().1, 0);
    assert_eq!(s.cache.layer_count(), 1);
}

#[test]
fn unchanged_frames_retire_only_targets_from_older_paints() -> Result<()> {
    let frame = |rows: u32| {
        let mut list = List::new();
        list.quad([0., 0., 1200., 420.], WHITE);
        for i in 0..rows {
            let y = i as f32 * 210.;
            list.push(9, &[F(0.5)]);
            list.quad([0., y, 1200., 200.], RED);
            list.quad([rows as f32, y, 24., 24.], BLUE);
            list.push(10, &[]);
        }
        list.finish()
    };
    let mut s = surface(1200, 420);
    let bytes = crate::budget::scratch_page_bytes(crate::budget::SHORT_PAGE_HEIGHT);
    let both = frame(2);
    let before = s.read(&both)?;
    assert_eq!(s.cache.target_bytes().1, 2 * bytes);
    for rows in [1, 0] {
        let next = frame(rows);
        let pixels = s.read(&next)?;
        assert!(pixels == surface(1200, 420).read(&next)?);
        let rasters = s.cache.rasters;
        assert!(s.read(&next)? == pixels);
        assert_eq!(s.cache.target_bytes().1, (rows as usize + 1) * bytes);
        assert!(s.read(&next)? == pixels);
        assert_eq!(s.cache.target_bytes().1, rows as usize * bytes);
        assert_eq!(s.cache.rasters, rasters);
    }
    assert!(s.read(&both)? == before);
    Ok(())
}

#[test]
fn unchanged_frame_skips_redraw_until_resize_or_change() {
    let mut list = List::new();
    list.quad([10., 10., 40., 40.], BLUE);
    let frame = list.finish();

    let mut moved = List::new();
    moved.quad([14., 10., 40., 40.], BLUE);
    let frame_moved = moved.finish();

    let mut s = surface(128, 128);
    let mut damage = |frame: Option<&[u8]>| {
        match frame {
            Some(frame) => s.prepare(&[frame]).unwrap(),
            None => s.resize(128, 128, 1.).unwrap(),
        }
        std::mem::replace(&mut s.pending, Damage::None)
    };
    assert_eq!(damage(Some(&frame)), Damage::Full);
    assert_eq!(damage(Some(&frame)), Damage::None);
    assert!(matches!(damage(Some(&frame_moved)), Damage::Rect(_)));
    assert_eq!(damage(Some(&frame_moved)), Damage::None);
    assert_eq!(damage(None), Damage::Full);
}

#[test]
fn surfaces_use_two_drawables_after_resize_settles() {
    let layer = CAMetalLayer::new();
    let renderer = MetalRenderer::from_layer(Default::default(), &layer, true).unwrap();
    let mut surface = Surface::new(renderer, 640, 480, 1.).unwrap();
    assert_eq!(layer.maximumDrawableCount(), 2);
    for width in 641..644 {
        surface.resize(width, 480, 1.).unwrap();
        assert_eq!(layer.maximumDrawableCount(), 3);
    }
    for x in 0..12 {
        let mut list = List::new();
        list.quad([x as f32, 0., 40., 40.], BLUE);
        surface.prepare(&[&list.finish()]).unwrap();
        surface.draw_if_needed();
    }
    assert_eq!(layer.maximumDrawableCount(), 2);
}

#[test]
fn two_drawables_wait_for_the_last_frame_to_be_shown() {
    use std::{sync::Arc, time::Instant};
    let layer = CAMetalLayer::new();
    let renderer = MetalRenderer::from_layer(Default::default(), &layer, true).unwrap();
    let mut surface = Surface::new(renderer, 2048, 2048, 1.).unwrap();
    let draw = |surface: &mut Surface, x: f32| {
        let mut list = List::new();
        list.quad([x, 0., 40., 40.], BLUE);
        surface.prepare(&[&list.finish()]).unwrap();
        let started = Instant::now();
        surface.draw_if_needed();
        started.elapsed()
    };
    draw(&mut surface, 0.);
    assert!(surface.shown.is_some());

    surface.shown = Some(Arc::new(Shown::default()));
    assert!(draw(&mut surface, 1.) >= Shown::LIMIT);

    let late = Arc::new(Shown::default());
    late.set();
    let started = Instant::now();
    late.wait();
    assert!(started.elapsed() < Shown::LIMIT);

    layer.setMaximumDrawableCount(3);
    surface.shown = Some(Arc::new(Shown::default()));
    assert!(draw(&mut surface, 2.) < Shown::LIMIT);
}

#[test]
fn failed_draw_is_retried_on_next_identical_frame() {
    use gpui_renderer_metal::FrameEvent;
    use objc2_quartz_core::CAMetalLayer;
    use std::sync::atomic::{AtomicUsize, Ordering};
    use std::sync::Arc;

    let layer = CAMetalLayer::new();
    let renderer = MetalRenderer::from_layer(Default::default(), &layer, true).unwrap();
    let device = layer.device().unwrap();
    let mut s = Surface::new(renderer, 128, 128, 1.).unwrap();

    let mut a = List::new();
    a.quad([0., 0., 128., 128.], WHITE);
    let frame_a = a.finish();

    let mut b = List::new();
    b.quad([10., 10., 40., 40.], BLUE);
    let frame_b = b.finish();

    let submit = |s: &mut Surface, frame: &[u8]| -> usize {
        let count = Arc::new(AtomicUsize::new(0));
        let flag = count.clone();
        s.renderer.observer = Some(Arc::new(move |event| {
            if matches!(event, FrameEvent::Encoded { .. }) {
                flag.fetch_add(1, Ordering::Relaxed);
            }
        }));
        s.prepare(&[frame]).unwrap();
        s.draw_if_needed();
        count.load(Ordering::Relaxed)
    };

    assert_eq!(submit(&mut s, &frame_a), 1);
    assert_eq!(submit(&mut s, &frame_a), 0);

    layer.setDevice(None);
    assert_eq!(submit(&mut s, &frame_b), 0);

    layer.setDevice(Some(&device));
    assert_eq!(submit(&mut s, &frame_b), 1);
    assert_eq!(submit(&mut s, &frame_b), 0);
}

fn assert_partial_matches_full(first: &[u8], second: &[u8], w: u32, h: u32) {
    let mut warm = surface(w, h);
    let _ = warm.read(first).unwrap();
    let partial = warm.read(second).unwrap();
    let full = surface(w, h).read(second).unwrap();
    assert_eq!(partial, full);
}

#[test]
fn partial_frame_matches_full_redraw_for_moving_appearing_and_disappearing_items() {
    let mut bg = List::new();
    bg.quad([0., 0., 128., 128.], WHITE);
    let background = bg.finish();

    let mut first = List::new();
    first.quad([0., 0., 128., 128.], WHITE);
    first.quad([20., 24., 11., 11.], BLUE);
    let frame_a = first.finish();

    let mut moved = List::new();
    moved.quad([0., 0., 128., 128.], WHITE);
    moved.quad([28., 26., 11., 11.], BLUE);
    let frame_b = moved.finish();

    assert_partial_matches_full(&frame_a, &frame_b, 128, 128);
    assert_partial_matches_full(&background, &frame_a, 128, 128);
    assert_partial_matches_full(&frame_a, &background, 128, 128);

    let mut warm = surface(128, 128);
    warm.read(&frame_a).unwrap();
    warm.prepare(&[&frame_b]).unwrap();
    assert!(matches!(warm.pending, Damage::Rect(_)));
}

#[test]
fn partial_frame_matches_full_redraw_for_clips_masks_and_shadows() {
    let clip_frame = |color: u32| {
        let mut list = List::new();
        list.quad([0., 0., 128., 128.], WHITE);
        list.push(7, &[F(16.), F(16.), F(40.), F(40.), 0, 0, 0, 0]);
        list.quad([8., 8., 64., 64.], color);
        list.push(8, &[]);
        list.finish()
    };
    assert_partial_matches_full(&clip_frame(RED), &clip_frame(BLUE), 128, 128);

    let mask_frame = |x: f32| {
        let mut list = List::new();
        list.quad([0., 0., 128., 128.], WHITE);
        list.push(66, &[]);
        list.quad([24., 24., 32., 32.], WHITE);
        list.push(67, &[]);
        list.quad([x, 28., 20., 20.], RED);
        list.push(68, &[]);
        list.finish()
    };
    assert_partial_matches_full(&mask_frame(20.), &mask_frame(30.), 128, 128);

    let shadow_frame = |spread: f32| {
        let mut list = List::new();
        list.quad([0., 0., 128., 128.], WHITE);
        list.push(
            3,
            &[
                F(40.),
                F(40.),
                F(24.),
                F(24.),
                0,
                0,
                0,
                0,
                BLUE,
                0,
                0,
                F(2.),
                F(3.),
                F(4.),
                F(spread),
                0x00000080,
            ],
        );
        list.finish()
    };
    assert_partial_matches_full(&shadow_frame(1.), &shadow_frame(3.), 128, 128);
}

#[test]
fn partial_frame_matches_full_redraw_when_a_quad_moves_over_a_gradient() {
    let frame = |x: f32| {
        let mut list = List::new();
        list.push(
            64,
            &[
                F(0.),
                F(0.),
                F(128.),
                F(128.),
                0,
                0,
                0,
                0,
                F(0.5),
                F(0.5),
                F(1.),
                F(1.),
                2,
                0,
                RED,
                F(1.),
                BLUE,
            ],
        );
        list.quad([x, 48., 16., 16.], WHITE);
        list.finish()
    };
    let first = frame(20.);
    let second = frame(36.);
    let mut warm = surface(128, 128);
    let _ = warm.read(&first).unwrap();
    let partial = warm.read(&second).unwrap();
    let mut full = surface(128, 128);
    full.prepare(&[&first]).unwrap();
    let redraw = full.read(&second).unwrap();
    assert_eq!(partial, redraw);
}

#[cfg(has_effects)]
fn radial_swatch(list: &mut List, x: f32, y: f32) {
    list.push(
        65,
        &[
            F(x), F(y), F(63.), F(63.), 0, 0, 0, 0, F(0.5), F(0.5), F(1.), F(1.), 2, 0,
            RED, F(1.), BLUE,
        ],
    );
}

#[cfg(has_effects)]
fn redrawn(surface: &mut Surface, frame: &[u8]) -> (gpui::Bounds<DevicePixels>, Vec<u8>) {
    surface.prepare(&[frame]).unwrap();
    let Damage::Rect(area) = surface.pending else {
        panic!("expected a partial redraw");
    };
    (area, surface.read(frame).unwrap())
}

#[cfg(has_effects)]
#[test]
fn partial_redraw_covers_all_placements_of_a_promoted_gradient() {
    let repeated = |list: &mut List| {
        radial_swatch(list, 16., 16.);
        radial_swatch(list, 400., 300.);
    };
    let masked = |list: &mut List| {
        list.push(66, &[]);
        list.quad([400., 300., 63., 63.], WHITE);
        list.push(67, &[]);
        radial_swatch(list, 400., 300.);
        list.push(68, &[]);
    };
    let rotated = |list: &mut List| {
        for (x, y) in [(80., 80.), (463., 363.)] {
            list.push(11, &[F(-1.), 0, 0, F(-1.), F(x), F(y)]);
            radial_swatch(list, 0., 0.);
            list.push(12, &[]);
        }
    };
    let placements: [(&dyn Fn(&mut List), usize); 3] =
        [(&repeated, 0), (&masked, 2), (&rotated, 1)];
    for (draw, rasters) in placements {
        let frame = |x| {
            let mut list = List::new();
            draw(&mut list);
            list.quad([x, 8., 4., 4.], WHITE);
            list.finish()
        };
        let first = frame(8.);
        let second = frame(12.);
        let mut warm = surface(768, 512);
        warm.read(&first).unwrap();
        let before = warm.cache.rasters;
        let (area, partial) = redrawn(&mut warm, &second);
        assert_eq!(warm.cache.rasters - before, rasters);
        assert!(area.origin.x.0 <= 8 && area.origin.y.0 <= 8);
        assert!(area.origin.x.0 + area.size.width.0 >= 463);
        assert!(area.origin.y.0 + area.size.height.0 >= 363);
        let mut full = surface(768, 512);
        full.prepare(&[&first]).unwrap();
        assert_eq!(partial, full.read(&second).unwrap());
        let (area, _) = redrawn(&mut warm, &frame(16.));
        assert!(warm.cache.gradient_damage().is_empty());
        assert!(area.origin.x.0 + area.size.width.0 < 400);
    }
}

#[cfg(has_effects)]
#[test]
fn partial_redraw_covers_a_group_rebuilt_after_gradient_eviction() {
    let grouped = |x, color| {
        let mut list = List::new();
        list.push(9, &[F(0.75)]);
        radial_swatch(&mut list, 400., 300.);
        list.quad([16., 16., 4., 4.], color);
        list.push(10, &[]);
        list.quad([x, 8., 4., 4.], WHITE);
        list.finish()
    };
    let mut warm = surface(768, 512);
    let mut full = surface(768, 512);
    for x in [8., 12., 16.] {
        let list = grouped(x, RED);
        warm.read(&list).unwrap();
        full.prepare(&[&list]).unwrap();
    }
    assert_eq!(warm.cache.tile_count(), 0);
    let changed = grouped(16., BLUE);
    let (area, partial) = redrawn(&mut warm, &changed);
    assert!(area.origin.x.0 + area.size.width.0 >= 463);
    assert!(area.origin.y.0 + area.size.height.0 >= 363);
    assert_eq!(partial, full.read(&changed).unwrap());
}

#[cfg(has_effects)]
#[test]
fn partial_redraw_covers_a_rebuilt_parent_with_a_retained_gradient_child() {
    let child = |list: &mut List, y| {
        list.push(11, &[F(-1.), 0, 0, F(-1.), F(2150.), F(y)]);
        radial_swatch(list, 0., 0.);
        list.quad([2132., 0., 8., 8.], WHITE);
        list.push(12, &[]);
    };
    let frame = |color, second| {
        let mut list = List::new();
        list.push(9, &[F(0.75)]);
        child(&mut list, 72.);
        list.quad([20., 20., 4., 4.], color);
        list.push(10, &[]);
        if second {
            child(&mut list, 184.);
        }
        list.finish()
    };
    let mut warm = surface(2200, 256);
    let mut full = surface(2200, 256);
    for list in [frame(RED, false), frame(RED, true)] {
        warm.read(&list).unwrap();
        full.prepare(&[&list]).unwrap();
    }
    assert_eq!(warm.cache.layer_count(), 2);
    let before = warm.cache.rasters;
    let changed = frame(BLUE, true);
    let (area, partial) = redrawn(&mut warm, &changed);
    assert_eq!(warm.cache.rasters - before, 1);
    assert!(area.origin.x.0 + area.size.width.0 >= 2150);
    assert!(area.origin.y.0 + area.size.height.0 < 120);
    assert_eq!(partial, full.read(&changed).unwrap());
}

#[test]
fn resize_and_missing_previous_frame_match_a_full_redraw() {
    let mut list = List::new();
    list.quad([10., 10., 40., 40.], BLUE);
    let frame = list.finish();

    let mut warm = surface(128, 128);
    warm.read(&frame).unwrap();
    warm.resize(160, 96, 1.).unwrap();
    assert_eq!(warm.pending, Damage::Full);
    let after_resize = warm.read(&frame).unwrap();
    let fresh = surface(160, 96).read(&frame).unwrap();
    assert_eq!(after_resize, fresh);

    let first = surface(128, 128).read(&frame).unwrap();
    let again = surface(128, 128).read(&frame).unwrap();
    assert_eq!(first, again);
}

fn records(frame: &[u8]) -> Vec<&[u8]> {
    let mut body = body(frame);
    let mut out = Vec::new();
    while !body.is_empty() {
        let (record, rest) = body.split_at(frame::word(body, 4) as usize);
        out.push(record);
        body = rest;
    }
    out
}

fn delta(base: u32, last: &[u8], sequence: u32, next: &[u8]) -> Vec<u8> {
    let (old, new) = (records(last), records(next));
    let mut list = List(Vec::new());
    list.push(1, &[2, 2, sequence, 0, 0, 0]);
    let (mut from, mut i) = (0, 0);
    while i < new.len() {
        let found = (from..old.len()).find(|&k| old[k] == new[i]);
        let Some(start) = found.or_else(|| old.iter().position(|record| *record == new[i])) else {
            list.0.extend_from_slice(new[i]);
            i += 1;
            continue;
        };
        let count = (0..(old.len() - start).min(new.len() - i))
            .take_while(|&k| old[start + k] == new[i + k])
            .count();
        list.push(frame::KEEP, &[base, 0, start as u32, count as u32]);
        (from, i) = (start + count, i + count);
    }
    list.finish()
}

#[test]
fn kept_records_need_the_frame_they_name() {
    let mut first = List::new();
    first.quad([0., 0., 32., 32.], BLUE);
    first.quad([4., 4., 8., 8.], RED);
    let first = first.finish();
    let mut s = surface(32, 32);
    assert!(s.prepare(&[&delta(1, &first, 2, &first)]).is_err());
    s.read(&first).unwrap();
    let keep = |payload: [u32; 4]| {
        let mut list = List(Vec::new());
        list.push(1, &[2, 2, 2, 0, 0, 0]);
        list.push(frame::KEEP, &payload);
        list.finish()
    };
    for wrong in [[7, 0, 0, 1], [1, 0, 1, 2], [1, 0, 0, 0], [1, 0, u32::MAX, u32::MAX]] {
        assert!(s.prepare(&[&keep(wrong)]).is_err());
    }
    let pixels = s.read(&keep([1, 0, 0, 1])).unwrap();
    check(&pixels, 32, 6, 6, [0, 0, 255, 255]);
    assert!(s.prepare(&[&keep([1, 0, 0, 1])]).is_err());
    assert_eq!(s.read(&keep([2, 0, 0, 1])).unwrap(), pixels);
}

#[test]
fn random_deltas_match_a_full_redraw() {
    let seed = std::cell::Cell::new(7u64);
    let random = |n: u64| {
        let mut x = seed.get();
        x ^= x << 13;
        x ^= x >> 7;
        x ^= x << 17;
        seed.set(x);
        (x % n) as u32
    };
    type Node = (u32, Vec<u32>, Vec<usize>);
    let mut partial = 0;
    for _ in 0..40 {
        let mut nodes: Vec<Node> = vec![(0, Vec::new(), Vec::new())];
        let mut warm = surface(160, 120);
        let mut last = Vec::new();
        for frame in 1..=14u32 {
            for _ in 0..if frame == 1 { 14 } else { 1 + random(3) } {
                let at = || F(random(150) as f32 - 10.);
                let payload = |op: u32| match op {
                    3 => {
                        let mut quad = vec![at(), at()];
                        quad.extend([F(4. + random(40) as f32), F(4. + random(30) as f32)]);
                        quad.extend([0; 4]);
                        quad.push([RED, GREEN, BLUE, WHITE][random(4) as usize] - random(2) * 128);
                        quad.extend([0; 7]);
                        quad
                    }
                    7 => vec![at(), at(), F(60.), F(50.), 0, 0, 0, 0],
                    9 => vec![F(0.25 + random(3) as f32 / 4.)],
                    11 => vec![F(1.), 0, 0, F(1.), F(random(30) as f32), F(random(20) as f32)],
                    70 => vec![
                        F(random(12) as f32 - 6.),
                        F(random(12) as f32 - 6.),
                        F(random(6) as f32),
                        0x000000a0,
                        random(2),
                    ],
                    _ => vec![],
                };
                let pick = random(nodes.len() as u64) as usize;
                match random(4) {
                    0 if frame > 1 && nodes[pick].0 != 0 => {
                        let op = nodes[pick].0;
                        nodes[pick].1 = payload(op);
                    }
                    1 if frame > 1 && !nodes[pick].2.is_empty() => {
                        let n = nodes[pick].2.len() as u64;
                        nodes[pick].2.remove(random(n) as usize);
                    }
                    2 if frame > 1 && nodes[pick].2.len() > 1 => nodes[pick].2.rotate_left(1),
                    _ => {
                        let op = [3, 3, 3, 3, 3, 7, 9, 11, 70][random(9) as usize];
                        let parent = if nodes[pick].0 == 3 { 0 } else { pick };
                        nodes.push((op, payload(op), Vec::new()));
                        let child = nodes.len() - 1;
                        let n = nodes[parent].2.len() as u64 + 1;
                        nodes[parent].2.insert(random(n) as usize, child);
                    }
                }
            }
            fn emit(nodes: &[Node], i: usize, list: &mut List) {
                let (op, payload, children) = &nodes[i];
                if *op != 0 {
                    list.push(*op, payload);
                }
                for &child in children {
                    emit(nodes, child, list);
                }
                if !matches!(op, 0 | 3) {
                    list.push(op + 1, &[]);
                }
            }
            let mut list = List(Vec::new());
            list.push(1, &[2, 2, frame, 0, 0, 0]);
            list.quad([0., 0., 160., 120.], WHITE);
            emit(&nodes, 0, &mut list);
            let full = list.finish();
            let sent = if frame == 1 {
                full.clone()
            } else {
                delta(frame - 1, &last, frame, &full)
            };
            last = full;
            if random(4) == 0 {
                warm.stage(&[&sent]).unwrap();
                continue;
            }
            warm.prepare(&[&sent]).unwrap();
            assert_eq!(warm.list.bytes(), body(&last));
            partial += matches!(warm.pending, Damage::Rect(_)) as u32;
            let skip = frame + 1;
            let mut same = delta(frame, &last, skip, &last);
            same[16] = frame as u8;
            let pixels = warm.read(&same).unwrap();
            let fresh = surface(160, 120).read(&last).unwrap();
            let off = pixels
                .iter()
                .zip(&fresh)
                .map(|(a, b)| a.abs_diff(*b))
                .max()
                .unwrap();
            assert!(off <= 1, "frame {frame} is off by {off}");
        }
    }
    assert!(partial > 60, "only {partial} partial frames");
}

#[test]
fn the_damage_overlay_shows_what_a_frame_redraws() {
    let frame = |x: f32| {
        let mut list = List::new();
        list.quad([0., 0., 64., 64.], WHITE);
        list.quad([x, 8., 8., 8.], BLUE);
        list.finish()
    };
    let mut s = surface(64, 64);
    s.read(&frame(8.)).unwrap();
    s.prepare(&[&frame(12.)]).unwrap();
    s.mark_damage();
    let marked = s.read(&frame(12.)).unwrap();
    assert!(marked == surface(64, 64).read(&frame(12.)).unwrap());
    s.prepare(&[&frame(8.)]).unwrap();
    s.mark_damage();
    s.painted = true;
    let marked = s.read(&frame(8.)).unwrap();
    check(&marked, 64, 7, 7, [0, 200, 83, 255]);
    check(&marked, 64, 40, 40, [255; 4]);
}

fn at(pixels: &[u8], width: usize, x: usize, y: usize) -> [u8; 3] {
    let i = (y * width + x) * 4;
    [pixels[i + 2], pixels[i + 1], pixels[i]]
}

fn begin_shadow(list: &mut List, x: f32, y: f32, blur: f32, color: u32) {
    list.push(70, &[F(x), F(y), F(blur), color, 0]);
}

fn moved(list: &mut List, x: f32, y: f32) {
    list.push(11, &[F(1.), 0, 0, F(1.), F(x), F(y)]);
}

fn below(distance: f32, sigma: f32) -> f32 {
    let steps = 4000;
    let low = -5. * sigma;
    let step = (distance - low) / steps as f32;
    let density = |x: f32| (-0.5 * (x / sigma).powi(2)).exp() / (sigma * std::f32::consts::TAU.sqrt());
    (0..steps).map(|i| density(low + (i as f32 + 0.5) * step) * step).sum()
}

#[test]
fn group_shadow_follows_the_gaussian_and_every_child() {
    let mut list = List::new();
    list.quad([0., 0., 400., 200.], WHITE);
    begin_shadow(&mut list, 0., 0., 10., 0x000000ff);
    list.quad([200., -200., 100., 600.], RED);
    list.quad([290., -200., 400., 600.], GREEN);
    list.push(71, &[]);
    let pixels = surface(400, 200).read(&list.finish()).unwrap();
    for x in (150..200).step_by(5) {
        let expected = 255. * (1. - below(x as f32 + 0.5 - 200., paint::shadow_sigma(10.)));
        let [red, green, blue] = at(&pixels, 400, x, 100);
        assert_eq!(red, blue);
        assert!((green as f32 - expected).abs() < 2.5, "at {x}: {green}, not {expected}");
    }
    check(&pixels, 400, 250, 100, [255, 0, 0, 255]);
    check(&pixels, 400, 350, 100, [0, 255, 0, 255]);
}

#[test]
fn a_moving_shadow_is_blurred_once() {
    let frame = |x: f32, y: f32, color: u32| {
        let mut list = List::new();
        list.quad([0., 0., 300., 300.], WHITE);
        moved(&mut list, x, y);
        begin_shadow(&mut list, 0., 6., 12., 0x00000080);
        list.quad([0., 0., 60., 40.], color);
        list.quad([40., 20., 60., 60.], color);
        list.push(71, &[]);
        list.push(12, &[]);
        list.finish()
    };
    let mut moving = surface(300, 300);
    for step in 0..20 {
        let list = frame(30.25 + step as f32 * 3.5, 40. + step as f32 * 7., RED);
        let pixels = moving.read(&list).unwrap();
        let fresh = surface(300, 300).read(&list).unwrap();
        assert!(close(&pixels, &fresh, 1), "step {step}");
    }
    assert_eq!(moving.cache.blurs, 1);
    moving.read(&frame(30.25, 40., BLUE)).unwrap();
    assert_eq!(moving.cache.blurs, 2);
}

#[cfg(has_paths)]
fn bubble(list: &mut List, id: u32, [w, h]: [f32; 2], tail: f32) {
    let mut path = vec![id, 0, 1, 0, 10];
    let mut add = |op: u32, points: [f32; 6]| {
        path.push(op);
        path.extend(points.map(F));
    };
    let (r, k) = (17.3, 7.8);
    add(0, [r, 0., 0., 0., 0., 0.]);
    add(1, [w - r, 0., 0., 0., 0., 0.]);
    add(3, [w - k, 0., w, k, w, r]);
    add(1, [w, h - tail, 0., 0., 0., 0.]);
    add(3, [w, h, w, h, w - tail, h]);
    add(1, [r, h, 0., 0., 0., 0.]);
    add(3, [k, h, 0., h - k, 0., h - r]);
    add(1, [0., r, 0., 0., 0., 0.]);
    add(3, [0., k, k, 0., r, 0.]);
    add(4, [0.; 6]);
    list.push(15, &path);
}

#[cfg(has_paths)]
fn card(list: &mut List, id: u32, [w, h]: [f32; 2], r: f32, noise: f32, slant: f32) {
    let mut path = vec![id, 0, 1, 0, 11];
    let mut add = |op: u32, points: [f32; 6]| {
        path.push(op);
        path.extend(points.map(F));
    };
    let k = r * 0.45;
    let (across, down) = ((w - 2. * r) / 3., (h - 2. * r) / 3.);
    add(0, [w, h / 2., 0., 0., 0., 0.]);
    add(3, [w, h / 2. + down / 2., w, h / 2. + down, w, h - r]);
    add(3, [w, h - k, w - k, h, w - r, h]);
    add(3, [w - r - across, h, r + across, h, r, h]);
    add(3, [k, h, noise, h - k, 0., h - r]);
    add(3, [noise, h - r - down, noise / 2., r + down, noise * 3. + slant, r]);
    add(3, [noise * 3. + slant, k, k, -noise, r, 0.]);
    add(3, [r + across, 0., w - r - across, noise * 4., w - r, 0.]);
    add(3, [w - k, noise, w, k, w, r]);
    add(1, [w, h / 2., 0., 0., 0., 0.]);
    add(4, [0.; 6]);
    list.push(15, &path);
}

#[cfg(has_paths)]
fn bubble_frame(sizes: &[[f32; 2]], tail: f32, blur: f32, whole: bool) -> Vec<u8> {
    outline_frame(sizes, blur, whole, |list, id, size| bubble(list, id, size, tail))
}

#[cfg(has_paths)]
fn outline_frame(
    sizes: &[[f32; 2]],
    blur: f32,
    whole: bool,
    outline: impl Fn(&mut List, u32, [f32; 2]),
) -> Vec<u8> {
    let mut list = List::new();
    list.quad([0., 0., 700., 900.], WHITE);
    let mut top = 20.;
    for (n, size) in sizes.iter().enumerate() {
        let id = (n + 1) as u32 * 1_000_000 + (size[0] * 100.) as u32;
        outline(&mut list, id, *size);
        moved(&mut list, 12.5, top);
        begin_shadow(&mut list, 0., 2., blur, 0x000000ff);
        moved(&mut list, 0., 0.);
        list.push(6, &[id, 0, 1, 0, 0, RED, 0, 0, 0, 0, F(10.), 0, F(1.), 0, 0]);
        list.push(12, &[]);
        if whole {
            list.quad([1., 1., 1., 1.], 0);
        }
        list.push(71, &[]);
        list.push(12, &[]);
        top += size[1] + 30.;
    }
    list.finish()
}

#[cfg(has_paths)]
#[test]
fn bubbles_of_every_size_share_one_small_shadow() {
    let sizes = [[300., 150.], [421., 150.], [512.5, 233.], [640., 180.]];
    for (tail, blur) in [(2.2, 3.), (17.3, 2.), (30., 5.)] {
        let mut sliced = surface(700, 900);
        let mut whole = surface(700, 900);
        let pixels = sliced.read(&bubble_frame(&sizes, tail, blur, false)).unwrap();
        let expected = whole.read(&bubble_frame(&sizes, tail, blur, true)).unwrap();
        assert!(close(&pixels, &expected, 1), "tail {tail}, blur {blur}");
        assert_eq!(sliced.cache.blurs, 2);
        assert_eq!(whole.cache.blurs, 4);
        assert!(sliced.cache.target_bytes().0 * 8 < whole.cache.target_bytes().0);
    }
}

#[cfg(has_paths)]
#[test]
fn a_resized_bubble_keeps_its_shadow() {
    let mut resized = surface(700, 900);
    for step in 0..20 {
        let size = [400. + step as f32 * 11., 120. + step as f32 * 7.];
        let list = bubble_frame(&[size], 4., 3., false);
        let pixels = resized.read(&list).unwrap();
        let fresh = surface(700, 900).read(&list).unwrap();
        assert!(close(&pixels, &fresh, 1), "step {step}");
    }
    assert_eq!(resized.cache.blurs, 1);
}

#[cfg(has_paths)]
#[test]
fn a_growing_card_keeps_its_wide_shadow() {
    for (blur, radius, grown) in [
        (8.5, 16., [7.37, 13.29]),
        (10., 17.3, [7.37, 13.29]),
        (10., 16., [0.5, 0.5]),
        (24., 16.4, [0.7, 0.7]),
        (40., 16., [7.37, 13.29]),
    ] {
        let frame = |step: usize, whole: bool| {
            let size = [470. + step as f32 * grown[0], 420. + step as f32 * grown[1]];
            outline_frame(&[size], blur, whole, |list, id, size| {
                card(list, id, size, radius, 7.7e-15, 0.)
            })
        };
        let mut growing = surface(700, 900);
        for step in 0..20 {
            let pixels = growing.read(&frame(step, false)).unwrap();
            let expected = surface(700, 900).read(&frame(step, true)).unwrap();
            assert!(close(&pixels, &expected, 2), "blur {blur}, step {step}");
        }
        assert_eq!(growing.cache.blurs, 1, "blur {blur}, radius {radius}");
        assert!(growing.cache.target_bytes().0 < 700 * 900 * 4 / 2);
    }
}

#[cfg(has_paths)]
#[test]
fn nearly_straight_sides_are_sliced_both_ways() {
    let sizes = [[300., 150.], [421., 250.], [512., 333.]];
    let list = |noise, whole| {
        outline_frame(&sizes, 3., whole, |list, id, size| card(list, id, size, 16., noise, 0.))
    };
    let expected = surface(700, 900).read(&list(0., true)).unwrap();
    for noise in [0., 7.7e-15, -2.4e-14, 1e-6] {
        let mut sliced = surface(700, 900);
        let pixels = sliced.read(&list(noise, false)).unwrap();
        assert!(close(&pixels, &expected, 1), "noise {noise}");
        assert_eq!(sliced.cache.blurs, 1, "noise {noise}");
    }
}

#[cfg(has_paths)]
#[test]
fn a_slanted_side_is_not_sliced() {
    for slant in [0.5, 6.] {
        let list = |whole| {
            outline_frame(&[[300., 250.], [300., 333.]], 3., whole, |list, id, size| {
                card(list, id, size, 16., 0., slant)
            })
        };
        let mut sliced = surface(700, 900);
        let pixels = sliced.read(&list(false)).unwrap();
        assert!(close(&pixels, &surface(700, 900).read(&list(true)).unwrap(), 1), "slant {slant}");
        assert_eq!(sliced.cache.blurs, 2);
    }
}

#[cfg(has_paths)]
#[test]
fn a_small_bubble_is_not_sliced() {
    let list = |whole| bubble_frame(&[[70., 60.]], 4., 3., whole);
    let pixels = surface(700, 900).read(&list(false)).unwrap();
    assert!(pixels == surface(700, 900).read(&list(true)).unwrap());
}

#[test]
fn a_growing_shadow_reuses_its_blur() {
    let frame = |matrix: f32, k: f32| {
        let mut list = List::new();
        list.quad([0., 0., 300., 300.], WHITE);
        list.push(11, &[F(matrix), 0, 0, F(matrix), F(60.), F(50.)]);
        begin_shadow(&mut list, 0., 4. * k, 6. * k, 0x00000080);
        list.quad([0., 0., 60. * k, 40. * k], WHITE);
        list.quad([40. * k, 20. * k, 60. * k, 60. * k], WHITE);
        list.push(71, &[]);
        list.push(12, &[]);
        list.finish()
    };
    let mut growing = surface(300, 300);
    for step in 0..=15 {
        let scale = 0.85 + step as f32 * 0.01;
        let pixels = growing.read(&frame(scale, 1.)).unwrap();
        if step % 5 == 0 {
            let exact = surface(300, 300).read(&frame(1., scale)).unwrap();
            assert!(close(&pixels, &exact, 2), "scale {scale}");
        }
    }
    assert_eq!(growing.cache.blurs, 1);
}

#[test]
fn a_panel_keeps_its_shadow_while_its_content_changes() {
    let frame = |inner: f32| {
        let mut list = List::new();
        list.quad([0., 0., 300., 300.], WHITE);
        begin_shadow(&mut list, 0., 8., 14., 0x00000099);
        list.push(7, &[F(80.), F(80.), F(120.), F(100.), F(16.), F(16.), F(16.), F(16.)]);
        list.quad([80., 80., 120., 100.], GREEN);
        list.quad([90. + inner, 90., 20., 20.], RED);
        list.push(8, &[]);
        list.push(71, &[]);
        list.finish()
    };
    let mut panel = surface(300, 300);
    for step in 0..10 {
        panel.read(&frame(step as f32 * 4.)).unwrap();
    }
    assert_eq!(panel.cache.blurs, 1);
    let pixels = panel.read(&frame(0.)).unwrap();
    check(&pixels, 300, 95, 95, [255, 0, 0, 255]);
    check(&pixels, 300, 140, 160, [0, 255, 0, 255]);
    let [below, _, _] = at(&pixels, 300, 140, 185);
    assert!((110..=190).contains(&below), "{below}");
    check(&pixels, 300, 140, 10, [255, 255, 255, 255]);
}

#[test]
fn a_shadow_from_outside_the_window_reaches_into_it() {
    let mut list = List::new();
    list.quad([0., 0., 200., 200.], WHITE);
    begin_shadow(&mut list, 0., 0., 20., 0x000000ff);
    list.quad([-100., 0., 90., 200.], RED);
    list.push(71, &[]);
    let pixels = surface(200, 200).read(&list.finish()).unwrap();
    assert!(at(&pixels, 200, 1, 100)[0] < 200);
    assert_eq!(at(&pixels, 200, 150, 100), [255, 255, 255]);
}

fn backdrop(list: &mut List, rect: [f32; 4], values: [f32; 3], tint: u32, flat: u32, linear: u32) {
    let mut payload = rect.map(F).to_vec();
    payload.extend([0; 4]);
    payload.extend(values.map(F));
    payload.extend([F(1.), 0]);
    payload.extend([tint, flat, linear]);
    payload.push(F(0.));
    list.push(69, &payload);
}

#[test]
fn backdrop_blurs_saturates_and_tints_what_is_below() {
    let frame = |linear: u32, tint: u32| {
        let mut list = List::new();
        list.quad([0., 0., 200., 200.], WHITE);
        list.quad([200., 0., 200., 200.], 0x000000ff);
        backdrop(&mut list, [0., 50., 400., 100.], [10., 1., 0.], tint, RED, linear);
        list.finish()
    };
    let pixels = surface(400, 200).read(&frame(0, 0)).unwrap();
    let encode = |v: f32| if v <= 0.0031308 { v * 12.92 } else { 1.055 * v.powf(1. / 2.4) - 0.055 };
    let light = surface(400, 200).read(&frame(1, 0)).unwrap();
    for x in (170..230).step_by(4) {
        let share = 1. - below(x as f32 + 0.5 - 200., 10.);
        let gamma = at(&pixels, 400, x, 100)[0] as f32;
        assert!((gamma - 255. * share).abs() < 3., "at {x}: {gamma}");
        let linear = at(&light, 400, x, 100)[0] as f32;
        assert!((linear - 255. * encode(share)).abs() < 5., "at {x}: {linear}");
    }
    assert_eq!(at(&pixels, 400, 199, 20), [255, 255, 255]);
    let tinted = surface(400, 200).read(&frame(0, 0x0000ff80)).unwrap();
    check(&tinted, 400, 20, 100, [127, 127, 255, 255]);

    let mut list = List::new();
    list.quad([0., 0., 100., 100.], 0xcc6633ff);
    backdrop(&mut list, [20., 20., 60., 60.], [0., 1.8, 0.], 0, RED, 1);
    let pixels = surface(100, 100).read(&list.finish()).unwrap();
    check(&pixels, 100, 50, 50, [244, 68, 0, 255]);
}

#[test]
fn partial_frame_matches_full_redraw_below_backdrops_shadows_and_blends() {
    let frame = |x: f32| {
        let mut list = List::new();
        list.quad([0., 0., 128., 128.], WHITE);
        list.quad([x, 50., 20., 20.], BLUE);
        backdrop(&mut list, [0., 0., 128., 40.], [12., 1., 0.], 0xffffff40, 0xffffffff, 0);
        begin_shadow(&mut list, 0., 4., 8., 0x00000080);
        list.quad([x, 80., 12., 12.], RED);
        list.push(71, &[]);
        list.push(72, &[0, F(0.5)]);
        list.quad([90., 60., 30., 30.], GREEN);
        list.push(73, &[]);
        list.finish()
    };
    assert_partial_matches_full(&frame(20.), &frame(23.), 128, 128);
    assert_partial_matches_full(&frame(23.), &frame(80.), 128, 128);
}

#[test]
fn backdrop_with_nothing_below_is_flat() {
    let mut list = List::new();
    list.push(9, &[F(0.5)]);
    backdrop(&mut list, [0., 0., 100., 100.], [10., 1., 0.], 0, 0x336699ff, 0);
    list.quad([0., 0., 10., 10.], RED);
    list.push(10, &[]);
    let pixels = surface(100, 100).read(&list.finish()).unwrap();
    assert_eq!(pixels[(50 * 100 + 50) * 4 + 3], 128);
}

fn blended(base: u32, top: u32, mode: u32, opacity: f32) -> [u8; 3] {
    let mut list = List::new();
    list.quad([0., 0., 64., 64.], base);
    list.push(72, &[mode, F(opacity)]);
    list.quad([16., 16., 32., 32.], top);
    list.push(73, &[]);
    let pixels = surface(64, 64).read(&list.finish()).unwrap();
    let edge = at(&pixels, 64, 4, 4);
    let [red, green, blue, _] = base.to_be_bytes();
    assert_eq!(edge, [red, green, blue]);
    at(&pixels, 64, 32, 32)
}

#[test]
fn soft_light_matches_core_animation_and_core_image() {
    let gray = |v: u32| v << 24 | v << 16 | v << 8 | 255;
    for (base, top, opacity, animation, image) in [
        (26, 0, 1., 3, 0),
        (26, 191, 1., 37, 27),
        (26, 255, 1., 48, 55),
        (77, 64, 1., 50, 29),
        (77, 255, 0.5, 103, 110),
        (153, 0, 1., 92, 90),
        (153, 191, 1., 184, 155),
        (153, 255, 1., 214, 198),
        (153, 0, 0.5, 122, 126),
        (230, 64, 1., 218, 208),
        (230, 255, 0.5, 241, 235),
    ] {
        for (mode, expected) in [(0, animation), (1, image)] {
            let actual = blended(gray(base), gray(top), mode, opacity);
            assert!(
                actual.iter().all(|v| v.abs_diff(expected) <= 1 + mode as u8),
                "{base} under {top} at {opacity} in mode {mode}: {actual:?}, not {expected}"
            );
        }
    }
}

#[test]
fn a_still_blended_wallpaper_is_kept_while_content_moves_over_it() {
    let frame = |y: f32, tone: u32| {
        let mut list = List::new();
        list.push(74, &[]);
        list.quad([0., 0., 200., 200.], 0x999999ff);
        list.push(72, &[0, F(0.5)]);
        list.quad([20., 20., 100., 100.], tone);
        list.push(73, &[]);
        list.push(75, &[]);
        list.quad([50., y, 40., 20.], RED);
        list.finish()
    };
    let mut scrolling = surface(200, 200);
    for step in 0..3 {
        scrolling.read(&frame(step as f32, 0xffffffff)).unwrap();
    }
    let settled = scrolling.cache.rasters;
    for step in 3..30 {
        let list = frame(step as f32 * 4., 0xffffffff);
        let pixels = scrolling.read(&list).unwrap();
        assert!(close(&pixels, &surface(200, 200).read(&list).unwrap(), 1));
    }
    assert_eq!(scrolling.cache.rasters, settled);
    let pixels = scrolling.read(&frame(150., 0xffffffff)).unwrap();
    check(&pixels, 200, 40, 40, [184, 184, 184, 255]);
    check(&pixels, 200, 180, 180, [153, 153, 153, 255]);
    check(&pixels, 200, 60, 160, [255, 0, 0, 255]);
}

#[test]
#[ignore]
fn glass_bars_gpu_time() {
    use objc2_metal::MTLCommandBuffer;
    let frame = |step: u32, blur: f32, bars: bool| {
        let mut list = List::new();
        list.quad([0., 0., 2160., 1600.], 0x6ba587ff);
        for row in 0..60 {
            let y = row as f32 * 90. - (step % 90) as f32;
            list.quad([60. + (row % 3) as f32 * 300., y, 900., 72.], 0xffffffff);
            for word in 0..12 {
                list.quad([90. + word as f32 * 70., y + 20., 54., 24.], 0x222222ff);
            }
        }
        for rect in [[24., 20., 2112., 112.], [24., 1464., 2112., 112.], [24., 1330., 900., 100.]] {
            if bars {
                backdrop(&mut list, rect, [blur, 1.8, 0.], 0xffffff73, WHITE, 0);
            } else {
                list.quad(rect, 0xffffffff);
            }
        }
        list.finish()
    };
    for blur in [11., 60.] {
        let mut p95 = [0.; 2];
        for (index, bars) in [false, true].into_iter().enumerate() {
            let mut s = surface(2160, 1600);
            let mut times = Vec::new();
            for step in 0..330 {
                s.prepare(&[&frame(step * 7, blur, bars)]).unwrap();
                let command = s.renderer.render_scene(&s.scene, s.viewport).unwrap();
                command.waitUntilCompleted();
                assert!(command.error().is_none());
                if step >= 30 {
                    times.push((command.GPUEndTime() - command.GPUStartTime()) * 1000.);
                }
            }
            times.sort_by(f64::total_cmp);
            p95[index] = times[284];
            println!(
                "MEASURE glass bars blur={blur} bars={bars} gpu ms p50={:.3} p95={:.3} p99={:.3}",
                times[149], times[284], times[296]
            );
        }
        println!("MEASURE glass bars blur={blur} adds {:.3} ms at p95", p95[1] - p95[0]);
    }
}

const CIRCULAR: Option<u32> = None;
const CONTINUOUS: Option<u32> = Some(1);

fn rounded(op: u32, curve: Option<u32>) -> Vec<u8> {
    const SIDE: u32 = 120f32.to_bits();
    const RADIUS: u32 = 40f32.to_bits();
    let shape = [0, 0, SIDE, SIDE, RADIUS, RADIUS, RADIUS, RADIUS];
    let rest: &[u32] = match op {
        3 => &[WHITE, 0, 0, 0, 0, 0, 0, 0],
        4 => &[0, 0, F(1.), 0, 2, 0, WHITE, F(1.), WHITE],
        64 => &[F(0.5), F(0.5), F(1.), F(1.), 2, 0, WHITE, F(1.), WHITE],
        5 => &[0, 0, F(1.), F(1.), F(1.)],
        69 => &[0, F(1.), 0, F(1.), 0, WHITE, WHITE, 0, 0],
        _ => &[],
    };
    let resource: &[u32] = if op == 5 { &[1, 0, 1, 0] } else { &[] };
    let payload: Vec<u32> = [resource, &shape, rest]
        .concat()
        .into_iter()
        .chain(curve)
        .collect();
    let mut list = List::new();
    if op == 5 {
        list.push(13, &[1, 0, 1, 0, 1, 1, 4, WHITE]);
    }
    list.push(op, &payload);
    if op == 7 {
        list.quad([0., 0., 60., 120.], WHITE);
        list.quad([60., 0., 60., 120.], WHITE);
        list.push(8, &[]);
    }
    list.finish()
}

fn alpha_where_the_arc_begins(pixels: &[u8]) -> u8 {
    pixels[40 * 4 + 3]
}

#[test]
fn every_rounded_record_follows_its_corner_curve() {
    let is_continuous = |pixels: &[u8]| (60..200).contains(&alpha_where_the_arc_begins(pixels));
    for op in [3, 4, 5, 7, 64, 69] {
        let mut warm = surface(120, 120);
        let circular = warm.read(&rounded(op, CIRCULAR)).unwrap();
        assert!(alpha_where_the_arc_begins(&circular) >= 254, "opcode {op}");
        let explicit = surface(120, 120).read(&rounded(op, Some(0))).unwrap();
        assert!(circular == explicit, "opcode {op}");
        let continuous = warm.read(&rounded(op, CONTINUOUS)).unwrap();
        assert!(is_continuous(&continuous), "opcode {op}");
        let cold = surface(120, 120).read(&rounded(op, CONTINUOUS)).unwrap();
        assert!(is_continuous(&cold), "opcode {op}");
    }
}

#[test]
fn a_new_corner_curve_repaints_a_retained_group() {
    let frame = |opacity: f32, curve| {
        let mut list = List::new();
        list.push(9, &[F(opacity)]);
        let quad = rounded(3, Some(curve));
        list.0.extend(&quad[32..quad.len() - 8]);
        list.quad([50., 50., 20., 20.], RED);
        list.push(10, &[]);
        list.finish()
    };
    let mut warm = surface(120, 120);
    let mut matches_a_cold_surface = |opacity, curve| {
        let frame = frame(opacity, curve);
        assert!(warm.read(&frame).unwrap() == surface(120, 120).read(&frame).unwrap());
        warm.cache.layer_count()
    };
    matches_a_cold_surface(0.5, 0);
    matches_a_cold_surface(0.6, 0);
    assert_eq!(matches_a_cold_surface(0.7, 0), 1);
    matches_a_cold_surface(0.7, 1);
    assert_eq!(matches_a_cold_surface(0.6, 1), 1);
    matches_a_cold_surface(0.6, 0);
}

#[test]
fn a_child_keeps_its_own_curve_inside_a_clip_of_the_same_size() {
    let frame = |clip: Option<u32>, child: Option<u32>| {
        let clip = rounded(7, clip);
        let child = rounded(3, child);
        let mut list = List::new();
        list.0.extend(&clip[32..32 + frame::word(&clip, 36) as usize]);
        list.0.extend(&child[32..child.len() - 8]);
        list.push(8, &[]);
        list.finish()
    };
    let alpha = |clip, child| {
        let pixels = headless(120, 120, 1., &frame(clip, child)).unwrap();
        alpha_where_the_arc_begins(&pixels)
    };
    assert_eq!(alpha(CIRCULAR, CIRCULAR), 255);
    for (clip, child) in [
        (CIRCULAR, CONTINUOUS),
        (CONTINUOUS, CIRCULAR),
        (CONTINUOUS, CONTINUOUS),
    ] {
        assert!((60..200).contains(&alpha(clip, child)));
    }
}

#[test]
fn an_unknown_corner_curve_is_rejected() {
    for op in [3, 4, 5, 7, 64, 69] {
        assert!(surface(120, 120).read(&rounded(op, Some(2))).is_err());
    }
}

#[test]
fn a_group_shadow_follows_the_corner_curve() {
    let frame = |op: u32, curve: Option<u32>, extra: bool| {
        let shape = rounded(op, curve);
        let mut list = List::new();
        list.quad([0., 0., 200., 200.], WHITE);
        moved(&mut list, 40., 40.);
        begin_shadow(&mut list, 0., 0., 4., 0x000000ff);
        list.0.extend(&shape[32..shape.len() - 8]);
        if extra {
            list.quad([50., 50., 20., 20.], WHITE);
        }
        list.push(71, &[]);
        list.push(12, &[]);
        surface(200, 200).read(&list.finish()).unwrap()
    };
    for op in [3, 7] {
        let continuous = frame(op, CONTINUOUS, false);
        assert!(!close(&continuous, &frame(op, CIRCULAR, false), 8), "opcode {op}");
        assert!(close(&continuous, &frame(op, CONTINUOUS, true), 1), "opcode {op}");
    }
}

#[test]
fn draw_if_needed_restores_observer_without_chaining() {
    let mut s = surface(64, 64);
    let observer: gpui_renderer_metal::FrameObserver = Arc::new(|_| {});
    let weak = Arc::downgrade(&observer);
    s.renderer.observer = Some(observer.clone());
    let mut list = List::new();
    list.quad([0., 0., 16., 16.], BLUE);
    s.prepare(&[&list.finish()]).unwrap();
    for _ in 0..5 {
        s.pending = Damage::Full;
        s.draw_if_needed();
        assert_eq!(weak.strong_count(), 2);
        assert!(
            s.renderer
                .observer
                .as_ref()
                .is_some_and(|current| Arc::ptr_eq(current, &observer))
        );
    }
    s.pending = Damage::None;
    s.draw_if_needed();
    assert_eq!(weak.strong_count(), 2);
    assert!(
        s.renderer
            .observer
            .as_ref()
            .is_some_and(|current| Arc::ptr_eq(current, &observer))
    );
    drop(observer);
    s.renderer.observer = None;
    assert_eq!(weak.strong_count(), 0);
}

#[test]
fn offscreen_primitives_and_text_are_culled_by_clip() {
    let mut list = List::new();
    list.upload(1);
    list.push(
        17,
        &[1, 0, 1, 0, 4, 4, WHITE, WHITE, WHITE, WHITE],
    );
    list.push(19, &[1, 0, 1, 0, 1, 1, 0, F(0.), F(0.), WHITE]);
    list.quad([200., 200., 24., 24.], RED);
    list.push(
        3,
        &[
            F(200.), F(200.), F(24.), F(24.),
            0, 0, 0, 0,
            0, F(4.), WHITE,
            F(0.), F(0.), F(0.), F(0.), 0x000000ff,
        ],
    );
    list.push(
        3,
        &[
            F(200.), F(200.), F(24.), F(24.),
            0, 0, 0, 0,
            0, 0, 0,
            F(0.), F(0.), F(10.), F(0.), 0x000000ff,
        ],
    );
    list.image(1, 200., 200.);
    list.push(21, &[1, 0, 1, 0, F(200.), F(200.), F(4.), F(4.), F(4.), F(4.), F(1.)]);
    let mut s = surface(64, 64);
    s.prepare(&[&list.finish()]).unwrap();
    assert!(s.scene.quads.is_empty());
    assert!(s.scene.shadows.is_empty());
    assert!(s.scene.polychrome_sprites.is_empty());
    assert!(s.scene.monochrome_sprites.is_empty());

    let mut reaching = List::new();
    reaching.push(
        3,
        &[
            F(70.), F(10.), F(20.), F(20.),
            0, 0, 0, 0,
            RED, 0, 0,
            F(0.), F(0.), F(20.), F(0.), 0x000000ff,
        ],
    );
    reaching.push(17, &[1, 0, 1, 0, 4, 4, WHITE, WHITE, WHITE, WHITE]);
    reaching.push(19, &[1, 0, 1, 0, 1, 1, 0, F(0.), F(0.), WHITE]);
    reaching.push(21, &[1, 0, 1, 0, F(8.), F(8.), F(4.), F(4.), F(4.), F(4.), F(1.)]);
    let mut s = surface(64, 64);
    s.prepare(&[&reaching.finish()]).unwrap();
    assert!(s.scene.quads.is_empty());
    assert_eq!(s.scene.shadows.len(), 1);
    assert_eq!(s.scene.monochrome_sprites.len(), 1);
}
