use super::{Fill, Group, Item, LoomSpeck, Shape, Stage, corners, group::MAX_DEPTH, loom_glass_supported, on_pixels, rect, stage, text};
use crate::desktop::{blend::Blend, blur::REACH};
use gpui::{Bounds, CornerCurve, Corners, Edges, Hsla, Pixels, px};
use safer_ffi::prelude::*;

const MAX_COMPARED: usize = 32;

#[derive(Default)]
pub(super) struct Open {
    fades: Vec<usize>,
    rounds: Vec<usize>,
}

impl Open {
    pub(super) fn clear(&mut self) {
        self.fades.clear();
        self.rounds.clear();
    }
}

struct Reach {
    drawn: Bounds<Pixels>,
    ink: Bounds<Pixels>,
}

fn reach(item: &Item) -> Option<Reach> {
    let same = |bounds: Bounds<Pixels>| Some(Reach { drawn: bounds, ink: bounds });
    let Reach { drawn, ink } = match &item.shape {
        Shape::Quad(bounds, ..) => same(*bounds)?,
        Shape::Specks(specks) => same(specks.iter().map(LoomSpeck::bounds).reduce(|whole, speck| whole.union(&speck))?)?,
        Shape::Shadow(bounds, _, shadow) if shadow.inset => same(*bounds)?,
        Shape::Shadow(bounds, _, shadow) => same((*bounds + shadow.offset).dilate(shadow.spread_radius + shadow.blur_radius * REACH))?,
        Shape::Path(outline, _) => same(outline.area)?,
        Shape::Text(id, line, x, baseline, scale, ..) => {
            let block = text::block(*id)?;
            Reach { drawn: block.area(*line as usize, *x, *baseline, *scale)?, ink: block.ink(*line as usize, *x, *baseline, *scale)? }
        }
        Shape::Image(draw) => same(draw.bounds.intersect(&draw.image))?,
        Shape::Turned(turned) => same(turned.bounds())?,
        Shape::Masked(..) | Shape::Pattern(_) | Shape::Glass(_) | Shape::Blend(..) | Shape::Backdrop(_) | Shape::Group(..) => return None,
    };
    Some(Reach { drawn: drawn.intersect(&item.clip), ink: ink.intersect(&item.clip) })
}

fn is_bordered(shape: &Shape) -> bool {
    matches!(shape, Shape::Quad(_, _, fill, border, color) if *border != Edges::default() && color.a > 0. && !matches!(fill, Fill::Solid(fill) if fill.a == 0.))
}

fn covered(items: &[Item]) -> Option<(Bounds<Pixels>, bool)> {
    let (mut overlaps, mut whole, mut inks) = (false, None::<Bounds<Pixels>>, Vec::new());
    let mut meets = |ink: Bounds<Pixels>| {
        let met = inks.len() == MAX_COMPARED || inks.iter().any(|other: &Bounds<Pixels>| other.intersects(&ink));
        inks.push(ink);
        met
    };
    for item in items {
        if let Shape::Group(group, bounds) = &item.shape {
            if matches!(group, Group::Mix(..)) {
                return None;
            }
            overlaps = true;
            whole = Some(whole.map_or(*bounds, |whole| whole.union(bounds)));
            continue;
        }
        if matches!(item.shape, Shape::Text(..)) && reach(item).is_none() {
            continue;
        }
        let Reach { drawn, ink } = reach(item)?;
        if drawn.is_empty() {
            continue;
        }
        whole = Some(whole.map_or(drawn, |whole| whole.union(&drawn)));
        if !overlaps && !ink.is_empty() {
            overlaps = match &item.shape {
                Shape::Specks(specks) => specks.iter().any(|speck| meets(speck.bounds().intersect(&item.clip))),
                shape => is_bordered(shape) || meets(ink),
            };
        }
    }
    whole.map(|whole| (whole, overlaps))
}

fn corner_squares(clip: &Bounds<Pixels>, radii: &Corners<Pixels>) -> impl Iterator<Item = (Bounds<Pixels>, fn(&Corners<Pixels>) -> Pixels)> {
    let [l, t, r, b] = [clip.left(), clip.top(), clip.right(), clip.bottom()].map(f32::from);
    let [tl, tr, br, bl] = [radii.top_left, radii.top_right, radii.bottom_right, radii.bottom_left].map(f32::from);
    let squares: [(f32, f32, f32, fn(&Corners<Pixels>) -> Pixels); 4] =
        [(l, t, tl, |c| c.top_left), (r - tr, t, tr, |c| c.top_right), (r - br, b - br, br, |c| c.bottom_right), (l, b - bl, bl, |c| c.bottom_left)];
    squares.into_iter().filter(|square| square.2 > 0.).map(|(x, y, side, radius)| (rect(x, y, side, side), radius))
}

fn sticks_out(item: &Item, clip: &Bounds<Pixels>, radii: &Corners<Pixels>) -> bool {
    match &item.shape {
        Shape::Quad(..) | Shape::Specks(_) | Shape::Glass(_) | Shape::Blend(..) | Shape::Backdrop(_) | Shape::Pattern(_) | Shape::Group(..) => return false,
        Shape::Turned(turned) if !turned.clips.is_empty() => return false,
        _ => {}
    }
    let Some(Reach { ink, .. }) = reach(item) else { return false };
    corner_squares(clip, radii).any(|(square, radius)| {
        square.intersects(&ink) && !matches!(&item.shape, Shape::Image(draw) if radius(&draw.radii) > Pixels::ZERO)
    })
}

fn placed(group: Group, bounds: Bounds<Pixels>) -> Item {
    Item { clip: bounds, shape: Shape::Group(group, bounds), curve: CornerCurve::Circular }
}

impl Stage {
    fn depth(&self) -> usize {
        self.layering.fades.len() + self.layering.rounds.len() + self.groups.len()
    }

    fn keep(&mut self, start: usize, clears: bool, bounds: Bounds<Pixels>) {
        self.frame.items.insert(start, placed(Group::Keep { clears }, bounds));
        self.layers.shift(start);
    }

    fn close(&mut self, opacity: f32, group: impl FnOnce(bool) -> Option<Group>) -> bool {
        let Some(start) = self.layering.fades.pop() else { return false };
        let is_valid = opacity > 0. && opacity <= 1.;
        if start >= self.frame.items.len() {
            return is_valid;
        }
        let covered = if is_valid { covered(&self.frame.items[start..]) } else { None };
        let placing = covered.and_then(|(whole, overlaps)| Some((group(overlaps)?, self.region(whole)?)));
        let Some((group, region)) = placing else {
            self.frame.items.truncate(start);
            self.layers.forget(start);
            return false;
        };
        self.keep(start, true, region);
        self.frame.items.push(placed(group, region));
        true
    }

    fn region(&self, bounds: Bounds<Pixels>) -> Option<Bounds<Pixels>> {
        let margin = px(1. / self.scale.max(1.));
        let region = on_pixels(bounds.dilate(margin), self.scale.max(1.)).intersect(self.clips.last()?);
        (!region.is_empty()).then_some(region)
    }
}

#[ffi_export]
pub fn loom_fade_begin() -> bool {
    stage(|s| {
        let opens = loom_glass_supported() && s.depth() < MAX_DEPTH;
        if opens {
            s.layering.fades.push(s.frame.items.len());
        }
        opens
    })
}

#[ffi_export]
pub fn loom_fade_end(opacity: f32) -> bool {
    stage(|s| {
        s.close(opacity, |overlaps| overlaps.then_some(Group::Over(opacity)))
    })
}

#[ffi_export]
pub fn loom_mix_end(mode: u32, linear: bool, opacity: f32) -> bool {
    stage(|s| {
        let blend = Blend::new(mode, linear);
        s.close(opacity, |_| blend.map(|blend| Group::Mix(blend, opacity)))
    })
}

#[ffi_export]
pub fn loom_round_begin() {
    stage(|s| {
        let start = s.frame.items.len();
        s.layering.rounds.push(start);
    });
}

#[ffi_export]
pub fn loom_round_end(x: f32, y: f32, w: f32, h: f32, a: f32, b: f32, c: f32, d: f32, smooth: bool) {
    stage(|s| {
        let Some(start) = s.layering.rounds.pop() else { return };
        let (clip, radii) = (rect(x, y, w, h), corners(a, b, c, d));
        if !loom_glass_supported() || s.depth() >= MAX_DEPTH || !s.frame.items[start.min(s.frame.items.len())..].iter().any(|item| sticks_out(item, &clip, &radii)) {
            return;
        }
        let Some(region) = s.region(clip) else { return };
        s.keep(start, false, region);
        let black = Fill::Solid(Hsla { h: 0., s: 0., l: 0., a: 1. });
        let curve = if smooth { CornerCurve::Continuous } else { CornerCurve::Circular };
        let shape = Item { clip: region, shape: Shape::Quad(clip, radii, black, Edges::default(), Hsla::transparent_black()), curve };
        s.frame.items.extend([placed(Group::Keep { clears: true }, region), shape, placed(Group::Mask, region)]);
    });
}

#[cfg(test)]
mod tests {
    use super::*;
    use super::super::{STAGE, begin, loom_blend, loom_clip_pop, loom_clip_push, loom_path_begin, loom_path_close, loom_path_fill, loom_path_line, loom_path_move, loom_quad, loom_specks, reset};
    use crate::desktop::media::tests::exclusive;

    fn start() {
        begin(rect(0., 0., 400., 400.), 1.);
    }

    fn square(x: f32, y: f32) {
        loom_quad(x, y, 40., 40., 0., 0., 0., 0., 0xff0000ff, 0., 0);
    }

    fn block(x: f32, y: f32) {
        loom_path_begin();
        loom_path_move(x, y);
        for (x, y) in [(x + 40., y), (x + 40., y + 40.), (x, y + 40.)] {
            loom_path_line(x, y);
        }
        loom_path_close();
        loom_path_fill(0x00ff00ff, false);
    }

    fn groups() -> Vec<(usize, Group, Bounds<Pixels>)> {
        STAGE.with_borrow(|s| {
            s.frame.items.iter().enumerate().filter_map(|(i, item)| if let Shape::Group(group, bounds) = item.shape { Some((i, group, bounds)) } else { None }).collect()
        })
    }

    fn count() -> usize {
        STAGE.with_borrow(|s| s.frame.items.len())
    }

    #[test]
    fn only_overlapping_parts_fade_as_one_picture() {
        let _guard = exclusive();
        reset();
        start();
        square(200., 200.);
        for (second, opacity) in [(50., 0.5), (30., 0.), (30., f32::NAN), (30., 2.)] {
            assert!(loom_fade_begin());
            square(10., 10.);
            square(second, 10.);
            assert!(!loom_fade_end(opacity));
            assert_eq!(count(), 1);
        }
        assert!(loom_fade_begin());
        square(10., 10.);
        square(30., 20.);
        assert!(loom_fade_end(0.5));
        let area = rect(9., 9., 62., 52.);
        assert_eq!(groups(), [(1, Group::Keep { clears: true }, area), (4, Group::Over(0.5), area)]);
        assert!(!loom_fade_end(0.5));
        reset();
    }

    #[test]
    fn a_border_over_a_fill_fades_as_one_and_a_blend_is_taken_back() {
        let _guard = exclusive();
        reset();
        start();
        assert!(loom_fade_begin());
        loom_quad(10., 10., 40., 40., 0., 0., 0., 0., 0xff0000ff, 2., 0xffffffff);
        assert!(loom_fade_end(0.5));
        assert_eq!(groups().len(), 2);
        assert!(loom_fade_begin());
        square(10., 10.);
        loom_blend(1, false);
        square(10., 10.);
        assert!(!loom_fade_end(0.5));
        assert_eq!(count(), 3);
        assert!(loom_fade_begin());
        assert!(loom_fade_end(0.5));
        reset();
    }

    #[test]
    fn a_mix_takes_a_view_without_overlaps_and_refuses_another_mix() {
        let _guard = exclusive();
        reset();
        start();
        assert!(loom_fade_begin());
        block(10., 10.);
        assert!(loom_mix_end(1, false, 1.));
        let mix = Group::Mix(Blend::new(1, false).unwrap(), 1.);
        assert_eq!(groups().iter().map(|group| group.1).collect::<Vec<_>>(), [Group::Keep { clears: true }, mix]);
        for (mode, opacity) in [(0, 1.), (1, 0.)] {
            assert!(loom_fade_begin());
            square(10., 10.);
            assert!(!loom_mix_end(mode, false, opacity));
        }
        assert!(loom_fade_begin());
        assert!(loom_fade_begin());
        square(10., 10.);
        assert!(loom_mix_end(1, false, 1.));
        assert!(!loom_mix_end(1, false, 1.));
        assert_eq!(count(), 3);
        reset();
    }

    #[test]
    fn a_round_clip_cuts_only_what_reaches_a_corner() {
        let _guard = exclusive();
        reset();
        start();
        let clipped = |x: f32, y: f32| {
            loom_clip_push(100., 100., 100., 80.);
            loom_round_begin();
            block(x, y);
            loom_round_end(100., 100., 100., 80., 20., 0., 0., 0., false);
            loom_clip_pop();
        };
        clipped(130., 100.);
        clipped(170., 150.);
        loom_round_begin();
        square(100., 100.);
        loom_round_end(100., 100., 100., 80., 20., 0., 0., 0., false);
        assert_eq!((count(), groups().len()), (3, 0));
        clipped(90., 90.);
        let area = rect(100., 100., 100., 80.);
        assert_eq!(groups(), [(3, Group::Keep { clears: false }, area), (5, Group::Keep { clears: true }, area), (7, Group::Mask, area)]);
        STAGE.with_borrow(|s| assert!(s.layering.rounds.is_empty() && s.layering.fades.is_empty()));
        reset();
    }

    #[test]
    fn specks_overlap_like_single_quads() {
        let _guard = exclusive();
        let row = |count: usize, step: f32| (0..count).map(|i| LoomSpeck { x: 5. + i as f32 * step, y: 7., w: 1., h: 1., color: 0xffffffff }).collect::<Vec<_>>();
        for (specks, meet) in [(row(2, 3.), false), (row(2, 0.5), true), (row(MAX_COMPARED, 3.), false), (row(MAX_COMPARED + 1, 3.), true)] {
            let whole = |record: &dyn Fn()| {
                reset();
                start();
                record();
                STAGE.with_borrow(|s| covered(&s.frame.items).filter(|covered| covered.1).map(|covered| covered.0))
            };
            let single = whole(&|| for s in &specks {
                loom_quad(s.x, s.y, s.w, s.h, 0., 0., 0., 0., s.color, 0., 0);
            });
            assert_eq!(single.is_some(), meet);
            assert_eq!(whole(&|| loom_specks(specks.as_slice().into())), single);
        }
        reset();
    }

    #[test]
    fn nested_layers_stop_at_the_deepest_level() {
        let _guard = exclusive();
        reset();
        start();
        for _ in 0..MAX_DEPTH {
            assert!(loom_fade_begin());
        }
        assert!(!loom_fade_begin());
        reset();
    }
}

#[cfg(all(test, feature = "capture"))]
mod shots {
    use super::*;
    use super::super::{loom_blend, loom_path_begin, loom_path_close, loom_path_fill, loom_path_line, loom_path_move, loom_quad};
    use crate::desktop::blend::capture::{near, quad, shot};

    #[test]
    fn a_view_is_mixed_like_a_box() {
        fn base() {
            quad(0., 0., 60., 0xffcc00ff);
        }
        let boxed = shot("mixed-box", 60., || {
            base();
            loom_blend(1, true);
            quad(10., 10., 40., 0x00a0ff80);
        });
        let whole = shot("mixed-view", 60., || {
            base();
            assert!(loom_fade_begin());
            quad(10., 10., 40., 0xff0000ff);
            quad(10., 10., 40., 0x00a0ffff);
            assert!(loom_mix_end(1, true, 128. / 255.));
        });
        let most = boxed.pixels().zip(whole.pixels()).flat_map(|(a, b)| a.0.into_iter().zip(b.0)).map(|(a, b)| a.abs_diff(b)).max().unwrap();
        assert!(most <= 3, "{most}");
        near(&whole, 5., 5., 0xffcc00, 1).unwrap();
    }

    #[test]
    fn a_faded_view_hides_what_its_parts_cover_under_a_round_clip() {
        let shot = shot("layers", 60., || {
            quad(0., 0., 60., 0xffffffff);
            loom_round_begin();
            assert!(loom_fade_begin());
            quad(10., 10., 30., 0xff0000ff);
            loom_path_begin();
            loom_path_move(20., 20.);
            for (x, y) in [(50., 20.), (50., 50.), (20., 50.)] {
                loom_path_line(x, y);
            }
            loom_path_close();
            loom_path_fill(0x0000ffff, false);
            assert!(loom_fade_end(0.5));
            loom_quad(0., 0., 5., 5., 0., 0., 0., 0., 0x00ff00ff, 0., 0);
            loom_round_end(10., 10., 40., 40., 0., 0., 20., 0., false);
        });
        for (x, y, color) in [(12., 12., 0xff8080), (30., 30., 0x8080ff), (48., 30., 0x8080ff), (49., 49., 0xffffff), (5., 30., 0xffffff), (2., 2., 0x00ff00)] {
            near(&shot, x, y, color, 2).unwrap();
        }
    }
}
