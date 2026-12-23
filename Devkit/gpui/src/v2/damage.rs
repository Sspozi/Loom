use super::list::{Area, Item, List, Run, is_group};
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

struct Dirty {
    width: i32,
    height: i32,
    viewport_area: u64,
    left: i32,
    top: i32,
    right: i32,
    bottom: i32,
}

impl Dirty {
    #[inline]
    fn new(viewport: Size<DevicePixels>) -> Self {
        let (width, height) = (viewport.width.0, viewport.height.0);
        Self {
            width,
            height,
            viewport_area: width as u64 * height as u64,
            left: width,
            top: height,
            right: 0,
            bottom: 0,
        }
    }

    #[inline]
    fn add_area(&mut self, r: &Area) {
        let l = (r[0].floor() as i32 - MARGIN_PX).max(0).min(self.width);
        let t = (r[1].floor() as i32 - MARGIN_PX).max(0).min(self.height);
        let right = ((r[0] + r[2]).ceil() as i32 + MARGIN_PX)
            .max(0)
            .min(self.width);
        let bottom = ((r[1] + r[3]).ceil() as i32 + MARGIN_PX)
            .max(0)
            .min(self.height);
        if right > l && bottom > t {
            self.left = self.left.min(l);
            self.top = self.top.min(t);
            self.right = self.right.max(right);
            self.bottom = self.bottom.max(bottom);
        }
    }

    #[inline]
    fn add(&mut self, area: Option<&Area>) {
        if let Some(r) = area {
            self.add_area(r);
        }
    }

    #[inline]
    fn is_full_nonempty(&self) -> bool {
        (self.right - self.left) as u64 * (self.bottom - self.top) as u64 * 2 >= self.viewport_area
    }

    #[inline]
    fn is_full(&self) -> bool {
        self.right > self.left && self.is_full_nonempty()
    }

    #[inline]
    fn damage(&self) -> Damage {
        if self.right <= self.left {
            Damage::None
        } else if self.is_full_nonempty() {
            Damage::Full
        } else {
            Damage::Rect(Bounds {
                origin: point(DevicePixels(self.left), DevicePixels(self.top)),
                size: size(
                    DevicePixels(self.right - self.left),
                    DevicePixels(self.bottom - self.top),
                ),
            })
        }
    }
}

enum Ranges {
    Empty,
    One(Range<usize>),
    Many(Vec<Range<usize>>),
}

impl Ranges {
    #[inline]
    fn push(&mut self, range: Range<usize>) {
        match self {
            Self::Empty => *self = Self::One(range),
            Self::One(first) => {
                if first.end >= range.start {
                    first.end = first.end.max(range.end);
                } else {
                    *self = Self::Many(vec![first.clone(), range]);
                }
            }
            Self::Many(ranges) => {
                if let Some(last) = ranges.last_mut()
                    && last.end >= range.start
                {
                    last.end = last.end.max(range.end);
                } else {
                    ranges.push(range);
                }
            }
        }
    }

    #[inline]
    fn as_slice(&self) -> &[Range<usize>] {
        match self {
            Self::Empty => &[],
            Self::One(range) => std::slice::from_ref(range),
            Self::Many(ranges) => ranges,
        }
    }
}

#[inline(always)]
fn stays(old: &Item, new: &Item) -> bool {
    is_group(new.op) || old.world == new.world
}

#[inline]
fn same(old: &List, i: usize, new: &List, j: usize) -> bool {
    let (old_item, new_item) = (&old.items[i], &new.items[j]);
    old_item.op == new_item.op && stays(old_item, new_item) && old.raw(i) == new.raw(j)
}

pub(super) fn between(
    old: &List,
    new: &List,
    runs: &[Run],
    viewport: Size<DevicePixels>,
) -> Damage {
    if (old.reads_below || new.reads_below) && old.bytes() == new.bytes() {
        return Damage::None;
    }
    between_changed(old, new, runs, viewport)
}

pub(super) fn between_changed(
    old: &List,
    new: &List,
    runs: &[Run],
    viewport: Size<DevicePixels>,
) -> Damage {
    if old.reads_below || new.reads_below {
        return Damage::Full;
    }
    let mut dirty = Dirty::new(viewport);
    let mut gone = Ranges::Empty;
    let mut fresh = Ranges::Empty;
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
        for item in &old.items[i..last] {
            if let Some(world) = &item.world {
                dirty.add_area(world);
                if dirty.is_full() {
                    return Damage::Full;
                }
            }
        }
        for item in &new.items[j..until] {
            if let Some(world) = &item.world {
                dirty.add_area(world);
                if dirty.is_full() {
                    return Damage::Full;
                }
            }
        }
        if old.casts && i < last {
            gone.push(i..last);
        }
        if new.casts && j < until {
            fresh.push(j..until);
        }
        if run.count > 0 {
            let old_run = &old.items[run.old..run.old + run.count];
            let new_run = &new.items[run.new..run.new + run.count];
            for (k, (old_item, new_item)) in old_run.iter().zip(new_run).enumerate() {
                if !stays(old_item, new_item) {
                    dirty.add(old_item.world.as_ref());
                    dirty.add(new_item.world.as_ref());
                    if dirty.is_full() {
                        return Damage::Full;
                    }
                    if old.casts {
                        gone.push(run.old + k..run.old + k + 1);
                    }
                    if new.casts {
                        fresh.push(run.new + k..run.new + k + 1);
                    }
                }
            }
        }
        (a, b) = (run.old + run.count, run.new + run.count);
    }
    if spread_shadows(&mut dirty, old, gone.as_slice())
        || spread_shadows(&mut dirty, new, fresh.as_slice())
    {
        return Damage::Full;
    }
    dirty.damage()
}

fn spread_shadows(dirty: &mut Dirty, list: &List, changed: &[Range<usize>]) -> bool {
    if !list.casts {
        return false;
    }
    let Some(last) = changed.last() else {
        return false;
    };
    let limit = last.end.min(list.items.len());
    let items = &list.items[..limit];
    let mut i = 0;
    let mut k = 0;
    let mut next_start = changed[0].start;
    while i < items.len() {
        let item = &items[i];
        if item.end > i {
            if changed[k].end <= i {
                while k < changed.len() && changed[k].end <= i {
                    k += 1;
                }
                if k == changed.len() {
                    break;
                }
                next_start = changed[k].start;
            }
            if item.end <= next_start {
                i = item.end + 1;
                continue;
            }
            if item.op == 70
                && let Some(world) = &item.world
            {
                dirty.add_area(world);
                if dirty.is_full() {
                    return true;
                }
            }
        }
        i += 1;
    }
    false
}

pub(super) fn include(damage: Damage, areas: &[Area], viewport: Size<DevicePixels>) -> Damage {
    if areas.is_empty() || damage == Damage::Full {
        return damage;
    }
    let mut dirty = Dirty::new(viewport);
    for area in areas {
        dirty.add_area(area);
        if dirty.is_full() {
            return Damage::Full;
        }
    }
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

    #[test]
    fn between_changed_matches_between_for_distinct_lists() {
        let viewport = size(DevicePixels(500), DevicePixels(500));
        let glass = enc(
            69,
            &[
                0, 0, 100f32.to_bits(), 40f32.to_bits(), 0, 0, 0, 0, 20f32.to_bits(), 1f32.to_bits(), 0,
                1f32.to_bits(), 0, 0, 0xffffffff, 0, 0,
            ],
        );
        let mut prev = list(&concat(&[quad(10., 50., 10., 10., 0xff0000ff), glass.clone()]));
        let mut curr = list(&concat(&[quad(12., 50., 10., 10., 0xff0000ff), glass]));
        prev.link(viewport, 1.).unwrap();
        curr.link(viewport, 1.).unwrap();
        assert_eq!(between(&prev, &curr, &[], viewport), Damage::Full);
        assert_eq!(between_changed(&prev, &curr, &[], viewport), Damage::Full);
        assert_eq!(between(&curr, &curr, &[], viewport), Damage::None);
    }

    #[test]
    fn nested_shadows_merged_runs_and_damage_boundaries() {
        let viewport = size(DevicePixels(500), DevicePixels(500));
        let shadow = |body: &[Vec<u8>]| {
            concat(&[
                enc(70, &[0, 0, 4f32.to_bits(), 0x000000ff, 0]),
                concat(body),
                enc(71, &[]),
            ])
        };
        let left_shadow = shadow(&[quad(10., 10., 10., 10., 0xff0000ff)]);
        let right_shadow = shadow(&[quad(400., 400., 10., 10., 0x0000ffff)]);
        let inner_unchanged = shadow(&[quad(100., 100., 10., 10., 0x00ff00ff)]);
        let inner_changed = |color: u32| shadow(&[quad(200., 200., 10., 10., color)]);
        let prev_body = concat(&[
            left_shadow.clone(),
            shadow(&[inner_unchanged.clone(), inner_changed(0x112233ff)]),
            right_shadow.clone(),
        ]);
        let curr_body = concat(&[
            left_shadow,
            shadow(&[inner_unchanged, inner_changed(0x445566ff)]),
            right_shadow,
        ]);
        let (mut prev, mut curr) = (list(&prev_body), list(&curr_body));
        prev.link(viewport, 1.).unwrap();
        curr.link(viewport, 1.).unwrap();
        assert_eq!(
            between_changed(&prev, &curr, &[], viewport),
            Damage::Rect(Bounds {
                origin: point(DevicePixels(66), DevicePixels(66)),
                size: size(DevicePixels(178), DevicePixels(178)),
            })
        );

        let mut base = List::default();
        let sh_open = enc(70, &[0, 0, 4f32.to_bits(), 0x000000ff, 0]);
        let sh_close = enc(71, &[]);
        let shift_open = enc(
            11,
            &[1f32.to_bits(), 0, 0, 1f32.to_bits(), 10f32.to_bits(), 0],
        );
        let shift_close = enc(12, &[]);
        base.push(70, &sh_open, None, None, None, None).unwrap();
        base.push(
            3,
            &quad(40., 40., 10., 10., 0xff0000ff),
            None,
            None,
            None,
            None,
        )
        .unwrap();
        base.push(
            3,
            &quad(60., 40., 10., 10., 0x00ff00ff),
            None,
            None,
            None,
            None,
        )
        .unwrap();
        base.push(71, &sh_close, None, None, None, None).unwrap();
        base.link(viewport, 1.).unwrap();

        let mut shifted = List::default();
        shifted.push(70, &sh_open, None, None, None, None).unwrap();
        shifted
            .push(11, &shift_open, None, None, None, None)
            .unwrap();
        let run = shifted.keep(&base, 1, 2).unwrap();
        shifted
            .push(12, &shift_close, None, None, None, None)
            .unwrap();
        shifted.push(71, &sh_close, None, None, None, None).unwrap();
        shifted.link(viewport, 1.).unwrap();
        assert_eq!(
            between_changed(&base, &shifted, &[run], viewport),
            Damage::Rect(Bounds {
                origin: point(DevicePixels(22), DevicePixels(22)),
                size: size(DevicePixels(76), DevicePixels(46)),
            })
        );

        assert_eq!(
            include(Damage::None, &[[-50., -50., 20., 20.]], viewport),
            Damage::None
        );
        assert_eq!(
            include(
                Damage::None,
                &[[0., 0., 10., 10.]],
                size(DevicePixels(0), DevicePixels(500))
            ),
            Damage::None
        );
        assert_eq!(
            include(Damage::None, &[[2., 2., 246., 496.]], viewport),
            Damage::Full
        );
        assert_eq!(
            include(Damage::None, &[[2., 2., 245., 496.]], viewport),
            Damage::Rect(Bounds {
                origin: point(DevicePixels(0), DevicePixels(0)),
                size: size(DevicePixels(249), DevicePixels(500)),
            })
        );
    }
}
