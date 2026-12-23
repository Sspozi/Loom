use super::frame::{Glyph, Record, Texture, floats, scalar, word};
use anyhow::{Context, Result, ensure};
use gpui::{CornerCurve, DevicePixels, Size};
use std::rc::Rc;
use tiny_skia::Transform;

pub(super) type Area = [f32; 4];

const DEPTH: usize = 128;
const LIMIT: usize = 500_000;

#[derive(Clone)]
pub(super) struct Item {
    pub op: u32,
    at: usize,
    len: usize,
    curve: Option<CornerCurve>,
    pub end: usize,
    pub split: usize,
    pub image: Option<Rc<Texture>>,
    pub path: Option<Rc<[u8]>>,
    pub text: Option<Rc<[Glyph]>>,
    local: Option<Area>,
    pub world: Option<Area>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(super) struct Run {
    pub old: usize,
    pub new: usize,
    pub count: usize,
}

#[derive(Default)]
pub(super) struct List {
    pub sequence: u64,
    pub items: Vec<Item>,
    pub casts: bool,
    pub reads_below: bool,
    below_count: usize,
    bytes: Vec<u8>,
    stack: Vec<Open>,
}

#[derive(Clone, Copy)]
struct Space {
    matrix: Transform,
    clip: Option<Area>,
}

struct Open {
    start: usize,
    outer: Space,
    bounds: Option<Area>,
}

pub(super) fn map(m: Transform, [x, y, w, h]: Area) -> Option<Area> {
    if w <= 0. || h <= 0. {
        return None;
    }
    let span = |a: f32, b: f32, origin: f32| {
        let (p, q) = (a * x, a * (x + w));
        let (r, s) = (b * y, b * (y + h));
        (p.min(q) + r.min(s) + origin, p.max(q) + r.max(s) + origin)
    };
    let (left, right) = span(m.sx, m.kx, m.tx);
    let (top, bottom) = span(m.ky, m.sy, m.ty);
    [left, top, right, bottom]
        .iter()
        .all(|v| v.is_finite())
        .then_some([left, top, right - left, bottom - top])
}

pub(super) fn intersection(a: Area, b: Area) -> Option<Area> {
    let (left, top) = (a[0].max(b[0]), a[1].max(b[1]));
    let right = (a[0] + a[2]).min(b[0] + b[2]);
    let bottom = (a[1] + a[3]).min(b[1] + b[3]);
    (right > left && bottom > top).then_some([left, top, right - left, bottom - top])
}

fn union(a: Option<Area>, b: Option<Area>) -> Option<Area> {
    let (Some(a), Some(b)) = (a, b) else {
        return a.or(b);
    };
    let (left, top) = (a[0].min(b[0]), a[1].min(b[1]));
    let right = (a[0] + a[2]).max(b[0] + b[2]);
    let bottom = (a[1] + a[3]).max(b[1] + b[3]);
    Some([left, top, right - left, bottom - top])
}

pub(super) fn dilate([x, y, w, h]: Area, by: f32) -> Area {
    [x - by, y - by, w + 2. * by, h + 2. * by]
}

fn stretch(m: Transform) -> f32 {
    (m.sx.abs() + m.kx.abs()).max(m.ky.abs() + m.sy.abs())
}

fn path_area(p: &[u8], commands: &[u8]) -> Option<Area> {
    let mut edges: Option<[f32; 4]> = None;
    for command in commands.as_chunks::<28>().0 {
        let points = match word(command, 0) {
            0 | 1 => 1,
            2 => 2,
            3 => 3,
            _ => 0,
        };
        for j in 0..points {
            let [x, y] = floats(command, 4 + 8 * j);
            let e = edges.get_or_insert([x, y, x, y]);
            *e = [e[0].min(x), e[1].min(y), e[2].max(x), e[3].max(y)];
        }
    }
    let [left, top, right, bottom] = edges?;
    let margin = if word(p, 16) == 1 {
        scalar(p, 24).abs() * scalar(p, 40).max(1.)
    } else {
        0.
    };
    Some(dilate([left, top, right - left, bottom - top], margin + 1.))
}

fn local_area(op: u32, p: &[u8]) -> Option<Area> {
    match op {
        3 => {
            let area = floats::<4>(p, 0);
            if word(p, 60) & 255 == 0 {
                return Some(area);
            }
            let [dx, dy, blur, spread] = floats::<4>(p, 44);
            let [x, y, w, h] = area;
            let shadow = dilate([x + dx, y + dy, w, h], spread.max(0.) + 3. * blur.max(0.));
            union(Some(area), Some(shadow))
        }
        4 | 64 | 65 | 69 | 76 => Some(floats::<4>(p, 0)),
        5 | 21 => Some(floats::<4>(p, 16)),
        _ => None,
    }
}

pub(super) fn opens(op: u32) -> bool {
    matches!(op, 7 | 9 | 11 | 66 | 70 | 72 | 74)
}

pub(super) fn is_group(op: u32) -> bool {
    matches!(op, 7..=12 | 66..=68 | 70..=75)
}

impl List {
    pub fn bytes(&self) -> &[u8] {
        &self.bytes
    }

    pub fn raw(&self, i: usize) -> &[u8] {
        let item = &self.items[i];
        &self.bytes[item.at..item.at + item.len]
    }

    pub fn payload(&self, i: usize) -> &[u8] {
        &self.raw(i)[8..]
    }

    pub fn clear(&mut self) {
        self.items.clear();
        self.bytes.clear();
        self.reads_below = false;
        self.below_count = 0;
    }

    pub fn push(
        &mut self,
        op: u32,
        raw: &[u8],
        curve: Option<CornerCurve>,
        image: Option<Rc<Texture>>,
        path: Option<Rc<[u8]>>,
        text: Option<Rc<[Glyph]>>,
    ) -> Result<()> {
        ensure!(self.items.len() < LIMIT, "too many records");
        if matches!(op, 69 | 72) {
            self.below_count += 1;
            self.reads_below = true;
        }
        self.items.push(Item {
            op,
            at: self.bytes.len(),
            len: raw.len(),
            curve,
            end: 0,
            split: 0,
            local: None,
            world: None,
            image,
            path,
            text,
        });
        self.bytes.extend_from_slice(raw);
        Ok(())
    }

    pub fn keep(&mut self, from: &List, old: usize, count: usize) -> Result<Run> {
        let new = self.items.len();
        let end = old.checked_add(count).context("invalid kept range")?;
        ensure!(new + count <= LIMIT, "too many records");
        let kept = from.items.get(old..end).context("invalid kept range")?;
        let (Some(first), Some(last)) = (kept.first(), kept.last()) else {
            anyhow::bail!("empty kept range");
        };
        let (start, base) = (first.at, self.bytes.len());
        self.bytes
            .extend_from_slice(&from.bytes[start..last.at + last.len]);
        let whole = old == 0 && count == from.items.len();
        let scan_below = from.reads_below && !whole;
        let mut below = if whole { from.below_count } else { 0 };
        self.items.extend(kept.iter().map(|item| {
            if scan_below && matches!(item.op, 69 | 72) {
                below += 1;
            }
            Item {
                at: item.at - start + base,
                ..item.clone()
            }
        }));
        if below != 0 {
            self.below_count += below;
            self.reads_below = true;
        }
        Ok(Run { old, new, count })
    }

    pub fn link(&mut self, viewport: Size<DevicePixels>, scale: f32) -> Result<()> {
        let mut stack = std::mem::take(&mut self.stack);
        stack.clear();
        let result = if self.reads_below {
            self.link_with_stack::<false>(viewport, scale, &mut stack)
        } else {
            self.link_with_stack::<true>(viewport, scale, &mut stack)
        };
        stack.clear();
        self.stack = stack;
        result
    }

    fn link_with_stack<const TRACK_BOUNDS: bool>(
        &mut self,
        viewport: Size<DevicePixels>,
        scale: f32,
        stack: &mut Vec<Open>,
    ) -> Result<()> {
        let mut space = Space {
            matrix: Transform::from_scale(scale, scale),
            clip: Some([0., 0., viewport.width.0 as f32, viewport.height.0 as f32]),
        };
        self.casts = false;
        for n in 0..self.items.len() {
            let op = self.items[n].op;
            let m = space.matrix;
            if opens(op) {
                ensure!(stack.len() < DEPTH, "group nesting");
                stack.push(Open {
                    start: n,
                    outer: space,
                    bounds: None,
                });
                self.items[n].split = 0;
                if !TRACK_BOUNDS {
                    continue;
                }
                let p = self.payload(n);
                match op {
                    7 => {
                        let area = map(m, floats(p, 0));
                        space.clip = area.zip(space.clip).and_then(|(a, b)| intersection(a, b));
                    }
                    11 => {
                        let [a, b, c, d, x, y] = floats(p, 0);
                        space.matrix = m.pre_concat(Transform::from_row(a, b, c, d, x, y));
                    }
                    70 => {
                        let [dx, dy, blur] = floats::<3>(p, 0);
                        let reach = (3. * blur + dx.abs().max(dy.abs())) * stretch(m);
                        space.clip = space.clip.map(|clip| dilate(clip, reach.ceil() + 4.));
                        self.casts = true;
                    }
                    _ => {}
                }
                continue;
            }
            if op == 67 {
                let start = stack.last().context("orphan mask content")?.start;
                let parent = &mut self.items[start];
                ensure!(parent.op == 66 && parent.split == 0, "invalid mask");
                parent.split = n;
                self.items[n].end = n;
                continue;
            }
            if is_group(op) {
                let open = stack.pop().context("orphan pop")?;
                let parent = &self.items[open.start];
                ensure!(
                    if op == 68 {
                        parent.op == 66 && parent.split != 0
                    } else {
                        parent.op + 1 == op
                    },
                    "unbalanced group"
                );
                self.items[open.start].end = n;
                self.items[n].end = n;
                if !TRACK_BOUNDS {
                    continue;
                }
                let mut bounds = open.bounds;
                if op == 71
                    && let Some(content) = bounds
                {
                    let [dx, dy, blur] = floats::<3>(self.payload(open.start), 0);
                    let o = open.outer.matrix;
                    let by = [o.sx * dx + o.kx * dy, o.ky * dx + o.sy * dy];
                    let [x, y, w, h] = content;
                    let shadow = dilate(
                        [x + by[0], y + by[1], w, h],
                        (3. * blur * stretch(o)).ceil() + 4.,
                    );
                    bounds = union(bounds, Some(shadow))
                        .zip(open.outer.clip)
                        .and_then(|(a, b)| intersection(a, b));
                }
                let split = self.items[open.start].split;
                if op == 68 {
                    self.items[split].world = bounds;
                }
                self.items[open.start].world = bounds;
                self.items[n].world = bounds;
                if let Some(parent) = stack.last_mut() {
                    parent.bounds = union(parent.bounds, bounds);
                }
                space = open.outer;
                continue;
            }
            let item = &mut self.items[n];
            item.end = n;
            if !TRACK_BOUNDS {
                continue;
            }
            let p = &self.bytes[item.at + 8..item.at + item.len];
            let local = if op == 6 {
                if let Some(area) = item.local {
                    Some(area)
                } else {
                    let area = item
                        .path
                        .as_deref()
                        .and_then(|commands| path_area(p, commands));
                    item.local = area;
                    area
                }
            } else {
                local_area(op, p)
            };
            item.world = local
                .and_then(|area| map(m, area))
                .zip(space.clip)
                .and_then(|(a, b)| intersection(a, b));
            if let Some(parent) = stack.last_mut() {
                parent.bounds = union(parent.bounds, item.world);
            }
        }
        ensure!(stack.is_empty(), "missing pop");
        Ok(())
    }

    pub fn leaf_rect(&self, index: usize) -> Option<Area> {
        let item = &self.items[index];
        match item.op {
            6 => None,
            3 if word(self.payload(index), 60) & 255 != 0 => None,
            _ => item.local,
        }
    }

    pub fn record(&self, index: usize) -> Record<'_> {
        let item = &self.items[index];
        Record {
            op: item.op,
            p: &self.bytes[item.at + 8..item.at + item.len - 4 * item.curve.is_some() as usize],
            curve: item.curve.unwrap_or_default(),
            end: item.end,
            split: item.split,
            image: item.image.as_ref(),
            path: item.path.as_ref(),
            text: item.text.as_ref(),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use gpui::size;

    fn raw(op: u32, payload: &[u32]) -> Vec<u8> {
        let len = 8 + payload.len() as u32 * 4;
        let mut out = Vec::with_capacity(len as usize);
        out.extend_from_slice(&op.to_le_bytes());
        out.extend_from_slice(&len.to_le_bytes());
        for word in payload {
            out.extend_from_slice(&word.to_le_bytes());
        }
        out
    }

    #[test]
    fn record_borrows_kept_payload_and_resources_without_the_curve_word() {
        let mut original = List::default();
        let commands: Rc<[u8]> = Rc::from([1, 2, 3, 4]);
        let glyphs: Rc<[Glyph]> = Rc::from([]);
        let mut words = [0; 17];
        words[16] = 1;
        original.push(3, &raw(3, &words), Some(CornerCurve::Continuous), None, None, None).unwrap();
        original.push(6, &raw(6, &[0; 12]), None, None, Some(commands.clone()), None).unwrap();
        original.push(21, &raw(21, &[0; 8]), None, None, None, Some(glyphs.clone())).unwrap();
        let mut kept = List::default();
        kept.push(9, &raw(9, &[1f32.to_bits()]), None, None, None, None).unwrap();
        kept.keep(&original, 0, 3).unwrap();
        kept.push(10, &raw(10, &[]), None, None, None, None).unwrap();
        kept.link(size(DevicePixels(64), DevicePixels(64)), 1.).unwrap();

        let record = kept.record(1);
        assert_eq!(kept.record(0).end, 4);
        assert_eq!(record.op, 3);
        assert_eq!(record.curve, CornerCurve::Continuous);
        assert!(std::ptr::eq(record.p, &kept.payload(1)[..64]));
        assert!(Rc::ptr_eq(kept.record(2).path.unwrap(), &commands));
        assert!(Rc::ptr_eq(kept.record(3).text.unwrap(), &glyphs));
    }

    #[test]
    fn kept_blends_still_link_and_validate_mask_groups() {
        let viewport = size(DevicePixels(64), DevicePixels(64));
        let mut original = List::default();
        for op in [72, 66, 67, 68, 73] {
            original.push(op, &raw(op, &[]), None, None, None, None).unwrap();
        }
        original.link(viewport, 1.).unwrap();
        let mut next = List::default();
        next.keep(&original, 0, 5).unwrap();
        next.link(viewport, 2.).unwrap();
        assert!(next.reads_below);
        assert_eq!(next.items[0].end, 4);
        assert_eq!(next.items[1].split, 2);
        assert_eq!(next.items[1].end, 3);

        next.clear();
        next.keep(&original, 1, 3).unwrap();
        next.link(viewport, 1.).unwrap();
        assert!(!next.reads_below);
        assert_eq!(next.items[0].split, 1);

        next.clear();
        next.keep(&original, 0, 2).unwrap();
        next.keep(&original, 3, 2).unwrap();
        assert!(next.link(viewport, 1.).is_err());
    }

    #[test]
    fn link_reuses_stack_across_calls_and_errors() {
        let viewport = size(DevicePixels(64), DevicePixels(64));
        let mut list = List::default();
        list.push(9, &raw(9, &[0.5f32.to_bits()]), None, None, None, None)
            .unwrap();
        list.push(10, &raw(10, &[]), None, None, None, None)
            .unwrap();
        list.link(viewport, 1.).unwrap();
        let cap = list.stack.capacity();
        let ptr = list.stack.as_ptr();
        assert!(cap > 0);
        assert!(list.stack.is_empty());

        list.link(viewport, 1.).unwrap();
        assert_eq!(list.stack.capacity(), cap);
        assert_eq!(list.stack.as_ptr(), ptr);
        assert!(list.stack.is_empty());

        list.push(9, &raw(9, &[0.5f32.to_bits()]), None, None, None, None)
            .unwrap();
        assert!(list.link(viewport, 1.).is_err());
        assert_eq!(list.stack.capacity(), cap);
        assert_eq!(list.stack.as_ptr(), ptr);
        assert!(list.stack.is_empty());
    }

    #[test]
    fn reads_below_tracks_push_keep_and_clear_incrementally() {
        let viewport = size(DevicePixels(64), DevicePixels(64));
        let mut list = List::default();
        assert!(!list.reads_below);
        assert_eq!(list.below_count, 0);

        list.push(69, &raw(69, &[]), None, None, None, None).unwrap();
        assert!(list.reads_below);
        assert_eq!(list.below_count, 1);

        list.push(72, &raw(72, &[]), None, None, None, None).unwrap();
        list.push(73, &raw(73, &[]), None, None, None, None).unwrap();
        assert_eq!(list.below_count, 2);

        let mut kept_all = List::default();
        kept_all.keep(&list, 0, 3).unwrap();
        assert!(kept_all.reads_below);
        assert_eq!(kept_all.below_count, 2);

        let mut kept_none = List::default();
        kept_none.keep(&list, 2, 1).unwrap();
        assert!(!kept_none.reads_below);
        assert_eq!(kept_none.below_count, 0);

        let mut kept_one = List::default();
        kept_one.keep(&list, 1, 2).unwrap();
        assert!(kept_one.reads_below);
        assert_eq!(kept_one.below_count, 1);
        kept_one.link(viewport, 1.).unwrap();
        assert!(kept_one.reads_below);

        kept_all.clear();
        assert!(!kept_all.reads_below);
        assert_eq!(kept_all.below_count, 0);
    }

    #[test]
    fn path_local_area_is_deferred_when_tracking_bounds_is_skipped() {
        let viewport = size(DevicePixels(100), DevicePixels(100));
        let mut commands = Vec::new();
        for (op, x, y) in [(0u32, 10f32, 12f32), (1, 30., 12.), (1, 30., 40.)] {
            commands.extend_from_slice(&op.to_le_bytes());
            commands.extend_from_slice(&x.to_le_bytes());
            commands.extend_from_slice(&y.to_le_bytes());
            commands.extend_from_slice(&[0u8; 16]);
        }
        let path: Rc<[u8]> = Rc::from(commands);
        let mut path_payload = vec![0u32; 15];
        path_payload[4] = 1;
        path_payload[6] = 2f32.to_bits();
        path_payload[10] = 1f32.to_bits();
        let quad_payload = [
            4f32.to_bits(),
            6f32.to_bits(),
            20f32.to_bits(),
            10f32.to_bits(),
            0,
            0,
            0,
            0,
            0xffffffff,
            0,
            0,
            0,
            0,
            0,
            0,
            0,
        ];

        let mut with_backdrop = List::default();
        with_backdrop
            .push(3, &raw(3, &quad_payload), None, None, None, None)
            .unwrap();
        with_backdrop
            .push(6, &raw(6, &path_payload), None, None, Some(path), None)
            .unwrap();
        with_backdrop
            .push(69, &raw(69, &[0; 17]), None, None, None, None)
            .unwrap();
        assert!(with_backdrop.items[0].local.is_none());
        assert!(with_backdrop.items[1].local.is_none());

        with_backdrop.link(viewport, 1.).unwrap();
        assert!(with_backdrop.items[0].local.is_none());
        assert!(with_backdrop.items[1].local.is_none());
        assert!(with_backdrop.items[0].world.is_none());
        assert!(with_backdrop.items[1].world.is_none());

        let mut without_backdrop = List::default();
        without_backdrop.keep(&with_backdrop, 0, 2).unwrap();
        assert!(!without_backdrop.reads_below);
        assert!(without_backdrop.items[1].local.is_none());
        without_backdrop.link(viewport, 1.).unwrap();
        assert_eq!(without_backdrop.items[0].world, Some([4., 6., 20., 10.]));
        assert_eq!(without_backdrop.items[1].local, Some([7., 9., 26., 34.]));
        assert_eq!(without_backdrop.items[1].world, Some([7., 9., 26., 34.]));
    }
}
