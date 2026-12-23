use super::list::{Area, List, Run, is_group};
use gpui::{Bounds, DevicePixels, Size, point, size};
use std::ops::Range;

pub(super) const MARGIN_PX: i32 = 2;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(super) enum Damage {
    None,
    Rect(Bounds<DevicePixels>),
    Full,
}

impl Damage {
    pub fn join(self, other: Self, viewport: Size<DevicePixels>) -> Self {
        match (self, other) {
            (Self::None, damage) | (damage, Self::None) => damage,
            (Self::Rect(a), Self::Rect(b)) => limited(a.union(&b), viewport),
            _ => Self::Full,
        }
    }
}

fn limited(rect: Bounds<DevicePixels>, viewport: Size<DevicePixels>) -> Damage {
    let area = |s: Size<DevicePixels>| s.width.0 as u64 * s.height.0 as u64;
    if area(rect.size) * 2 >= area(viewport) {
        Damage::Full
    } else {
        Damage::Rect(rect)
    }
}

fn device_rect(r: Area, viewport: Size<DevicePixels>) -> Option<Bounds<DevicePixels>> {
    let (width, height) = (viewport.width.0, viewport.height.0);
    let l = (r[0].floor() as i32 - MARGIN_PX).clamp(0, width);
    let t = (r[1].floor() as i32 - MARGIN_PX).clamp(0, height);
    let right = ((r[0] + r[2]).ceil() as i32 + MARGIN_PX).clamp(0, width);
    let bottom = ((r[1] + r[3]).ceil() as i32 + MARGIN_PX).clamp(0, height);
    (right > l && bottom > t).then(|| Bounds {
        origin: point(DevicePixels(l), DevicePixels(t)),
        size: size(DevicePixels(right - l), DevicePixels(bottom - t)),
    })
}

struct Dirty {
    viewport: Size<DevicePixels>,
    rect: Option<Bounds<DevicePixels>>,
}

impl Dirty {
    fn add(&mut self, area: Option<Area>) {
        let Some(next) = area.and_then(|area| device_rect(area, self.viewport)) else {
            return;
        };
        self.rect = Some(self.rect.map_or(next, |rect| rect.union(&next)));
    }

    fn damage(&self) -> Damage {
        self.rect
            .map_or(Damage::None, |rect| limited(rect, self.viewport))
    }
}

fn same(old: &List, i: usize, new: &List, j: usize) -> bool {
    old.raw(i) == new.raw(j) && stays(old, i, new, j)
}

fn stays(old: &List, i: usize, new: &List, j: usize) -> bool {
    is_group(new.items[j].op) || old.items[i].world == new.items[j].world
}

pub(super) fn between(
    old: &List,
    new: &List,
    runs: &[Run],
    viewport: Size<DevicePixels>,
) -> Damage {
    if old.reads_below || new.reads_below {
        return if old.bytes() == new.bytes() { Damage::None } else { Damage::Full };
    }
    let mut dirty = Dirty {
        viewport,
        rect: None,
    };
    let mut gone = Vec::<Range<usize>>::new();
    let mut fresh = Vec::<Range<usize>>::new();
    let end = Run {
        old: old.items.len(),
        new: new.items.len(),
        count: 0,
    };
    let (mut a, mut b) = (0, 0);
    for run in runs.iter().chain([&end]) {
        if run.old < a {
            continue;
        }
        let (mut i, mut j) = (a, b);
        let (mut last, mut until) = (run.old, run.new);
        while i < last && j < until && same(old, i, new, j) {
            (i, j) = (i + 1, j + 1);
        }
        while i < last && j < until && same(old, last - 1, new, until - 1) {
            (last, until) = (last - 1, until - 1);
        }
        old.items[i..last].iter().for_each(|item| dirty.add(item.world));
        new.items[j..until].iter().for_each(|item| dirty.add(item.world));
        if i < last || j < until {
            if dirty.damage() == Damage::Full {
                return Damage::Full;
            }
            if old.casts && i < last {
                gone.push(i..last);
            }
            if new.casts && j < until {
                fresh.push(j..until);
            }
        }
        for k in 0..run.count {
            let (i, j) = (run.old + k, run.new + k);
            if !stays(old, i, new, j) {
                dirty.add(old.items[i].world);
                dirty.add(new.items[j].world);
                if dirty.damage() == Damage::Full {
                    return Damage::Full;
                }
                if old.casts {
                    gone.push(i..i + 1);
                }
                if new.casts {
                    fresh.push(j..j + 1);
                }
            }
        }
        (a, b) = (run.old + run.count, run.new + run.count);
    }
    spread_shadows(&mut dirty, old, &gone);
    spread_shadows(&mut dirty, new, &fresh);
    dirty.damage()
}

fn spread_shadows(dirty: &mut Dirty, list: &List, changed: &[Range<usize>]) {
    if !list.casts {
        return;
    }
    for (i, item) in list.items.iter().enumerate().filter(|(_, item)| item.op == 70) {
        if changed.iter().any(|c| c.start < item.end && c.end > i && !c.is_empty()) {
            dirty.add(item.world);
        }
    }
}

pub(super) fn include(damage: Damage, areas: &[Area], viewport: Size<DevicePixels>) -> Damage {
    let mut dirty = Dirty {
        viewport,
        rect: None,
    };
    areas.iter().for_each(|&area| dirty.add(Some(area)));
    damage.join(dirty.damage(), viewport)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::v2::frame::{self, Resources};
    use gpui_renderer_metal::MetalRenderer;

    fn list(body: &[u8]) -> List {
        let renderer = MetalRenderer::new_headless(Default::default()).unwrap();
        let mut frame = enc(1, &[2, 2, 1, 0, 0, 0]);
        frame.extend_from_slice(body);
        frame.extend(enc(2, &[]));
        let mut list = List::default();
        let resources = Resources::default();
        frame::read(&[&frame], &List::default(), &mut list, &renderer, &resources, &mut Default::default()).unwrap();
        list
    }

    fn diff(prev: &[u8], curr: &[u8], width: i32, height: i32, scale: f32) -> Damage {
        let viewport = size(DevicePixels(width), DevicePixels(height));
        let (mut prev, mut curr) = (list(prev), list(curr));
        prev.link(viewport, scale).unwrap();
        curr.link(viewport, scale).unwrap();
        between(&prev, &curr, &[], viewport)
    }

    fn enc(op: u32, payload: &[u32]) -> Vec<u8> {
        let len = 8 + payload.len() as u32 * 4;
        let mut out = Vec::with_capacity(len as usize);
        out.extend_from_slice(&op.to_le_bytes());
        out.extend_from_slice(&len.to_le_bytes());
        for w in payload {
            out.extend_from_slice(&w.to_le_bytes());
        }
        out
    }

    fn quad(x: f32, y: f32, w: f32, h: f32, color: u32) -> Vec<u8> {
        enc(
            3,
            &[
                x.to_bits(),
                y.to_bits(),
                w.to_bits(),
                h.to_bits(),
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

    fn shadow_quad(x: f32, y: f32, w: f32, h: f32, dx: f32, dy: f32, blur: f32, spread: f32) -> Vec<u8> {
        enc(
            3,
            &[
                x.to_bits(),
                y.to_bits(),
                w.to_bits(),
                h.to_bits(),
                0,
                0,
                0,
                0,
                0xffffffff,
                0,
                0,
                dx.to_bits(),
                dy.to_bits(),
                blur.to_bits(),
                spread.to_bits(),
                0x00000080,
            ],
        )
    }

    fn concat(parts: &[Vec<u8>]) -> Vec<u8> {
        let mut out = Vec::new();
        for p in parts {
            out.extend_from_slice(p);
        }
        out
    }

    #[test]
    fn identical_frame_returns_none() {
        let body = quad(10., 10., 11., 11., 0xff0000ff);
        assert_eq!(diff(&body, &body, 2160, 1600, 2.), Damage::None);
    }

    #[test]
    fn moving_spinner_returns_union_with_two_px_margin() {
        let bg = quad(0., 0., 1080., 800., 0x18222cff);
        let prev = concat(&[bg.clone(), quad(100., 20., 11., 11., 0xffffffff)]);
        let curr = concat(&[bg, quad(104., 20., 11., 11., 0xffffffff)]);
        assert_eq!(
            diff(&prev, &curr, 2160, 1600, 2.),
            Damage::Rect(Bounds {
                origin: point(DevicePixels(198), DevicePixels(38)),
                size: size(DevicePixels(34), DevicePixels(26)),
            })
        );
    }

    #[test]
    fn appearing_and_disappearing_items() {
        let bg = quad(0., 0., 500., 500., 0x000000ff);
        let item = quad(50., 60., 20., 30., 0xff00ffff);
        let with_item = concat(&[bg.clone(), item]);
        let expected = Damage::Rect(Bounds {
            origin: point(DevicePixels(48), DevicePixels(58)),
            size: size(DevicePixels(24), DevicePixels(34)),
        });
        assert_eq!(diff(&bg, &with_item, 500, 500, 1.), expected);
        assert_eq!(diff(&with_item, &bg, 500, 500, 1.), expected);
    }

    #[test]
    fn clipped_item_stays_within_clip_bounds() {
        let clip_push = enc(
            7,
            &[
                100f32.to_bits(),
                100f32.to_bits(),
                40f32.to_bits(),
                40f32.to_bits(),
                0,
                0,
                0,
                0,
            ],
        );
        let clip_pop = enc(8, &[]);
        let prev = concat(&[clip_push.clone(), quad(80., 80., 100., 100., 0xff0000ff), clip_pop.clone()]);
        let curr = concat(&[clip_push, quad(80., 80., 100., 100., 0x00ff00ff), clip_pop]);
        assert_eq!(
            diff(&prev, &curr, 500, 500, 1.),
            Damage::Rect(Bounds {
                origin: point(DevicePixels(98), DevicePixels(98)),
                size: size(DevicePixels(44), DevicePixels(44)),
            })
        );
    }

    #[test]
    fn shadow_bounds_expand_damage() {
        let prev = shadow_quad(100., 100., 20., 20., 2., 4., 5., 1.);
        let curr = shadow_quad(100., 100., 20., 20., 2., 4., 5., 2.);
        let Damage::Rect(rect) = diff(&prev, &curr, 500, 500, 1.) else {
            panic!("expected rect damage");
        };
        assert!(rect.origin.x.0 <= 84);
        assert!(rect.origin.y.0 <= 86);
        assert!(rect.size.width.0 >= 58);
        assert!(rect.size.height.0 >= 58);
    }

    #[test]
    fn a_change_outside_the_window_still_moves_its_shadow() {
        let group = |x: f32| {
            concat(&[
                enc(70, &[0, 0, 8f32.to_bits(), 0x000000ff, 0]),
                quad(x, 20., 20., 20., 0xff0000ff),
                enc(71, &[]),
            ])
        };
        assert!(matches!(
            diff(&group(-40.), &group(-30.), 500, 500, 1.),
            Damage::Rect(rect) if rect.origin.x.0 == 0 && rect.size.width.0 >= 14
        ));
        assert_eq!(diff(&group(-40.), &group(-40.), 500, 500, 1.), Damage::None);
    }

    #[test]
    fn a_change_below_a_backdrop_redraws_what_it_blurs() {
        let glass = enc(
            69,
            &[
                0, 0, 100f32.to_bits(), 40f32.to_bits(), 0, 0, 0, 0, 20f32.to_bits(), 1f32.to_bits(), 0,
                1f32.to_bits(), 0, 0, 0xffffffff, 0, 0,
            ],
        );
        let prev = concat(&[quad(10., 50., 10., 10., 0xff0000ff), glass.clone()]);
        let curr = concat(&[quad(12., 50., 10., 10., 0xff0000ff), glass]);
        assert_eq!(diff(&prev, &curr, 500, 500, 1.), Damage::Full);
        assert_eq!(diff(&curr, &curr, 500, 500, 1.), Damage::None);
        let plain = quad(12., 50., 10., 10., 0xff0000ff);
        assert_eq!(diff(&curr, &plain, 500, 500, 1.), Damage::Full);
        assert_eq!(diff(&plain, &curr, 500, 500, 1.), Damage::Full);
    }

    #[test]
    fn a_group_that_closes_elsewhere_changes_what_it_left_out() {
        let faded = |inside: &[Vec<u8>]| {
            concat(&[enc(9, &[0.5f32.to_bits()]), concat(inside), enc(10, &[])])
        };
        let (a, b) = (quad(0., 0., 10., 10., 0xff0000ff), quad(200., 200., 10., 10., 0x0000ffff));
        let prev = faded(&[a.clone(), b.clone()]);
        let curr = concat(&[faded(&[a]), b]);
        let Damage::Rect(rect) = diff(&prev, &curr, 500, 500, 1.) else {
            panic!("expected rect damage");
        };
        assert!(rect.origin.x.0 + rect.size.width.0 >= 210);
    }

    #[test]
    fn resources_cost_nothing_and_large_damage_falls_back_to_full() {
        let base = quad(0., 0., 100., 100., 0xffffffff);
        let upload = enc(14, &[1, 0, 1, 0]);
        assert_eq!(diff(&base, &concat(&[upload, base.clone()]), 500, 500, 1.), Damage::None);
        let big = quad(0., 0., 400., 400., 0xff0000ff);
        assert_eq!(diff(&base, &big, 500, 500, 1.), Damage::Full);
    }
}
