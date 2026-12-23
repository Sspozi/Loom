use super::{blend::area, stage::rect};
use gpui::{
    BackdropEffect, Bounds, EffectBinding, EffectBlend, EffectImage, EffectShader, EffectStep, EffectTarget, Pixels, Window, px,
};
use std::rc::Rc;
use tiny_skia::Transform;

pub const MAX_CLIPS: usize = 4;

const SHADER: EffectShader = EffectShader { label: "turn", source: include_str!("turn.wgsl"), half_source: None };

pub struct Turned {
    pub place: Transform,
    pub picture: Rc<EffectImage>,
    pub clips: Vec<(Bounds<Pixels>, [f32; 4])>,
    pub opacity: f32,
}

impl PartialEq for Turned {
    fn eq(&self, other: &Self) -> bool {
        self.place == other.place && self.clips == other.clips && self.opacity == other.opacity && Rc::ptr_eq(&self.picture, &other.picture)
    }
}

impl Turned {
    pub fn corners(&self) -> [[f32; 2]; 4] {
        let [w, h] = self.picture.texture.size.map(|side| side as f32);
        let t = self.place;
        [[0., 0.], [w, 0.], [w, h], [0., h]].map(|[x, y]| [t.sx * x + t.kx * y + t.tx, t.ky * x + t.sy * y + t.ty])
    }

    pub fn bounds(&self) -> Bounds<Pixels> {
        let corners = self.corners();
        let span = |axis: usize| corners.iter().fold((f32::INFINITY, f32::NEG_INFINITY), |(low, high), p| (low.min(p[axis]), high.max(p[axis])));
        let ((left, right), (top, bottom)) = (span(0), span(1));
        rect(left, top, right - left, bottom - top)
    }

    pub fn paint(&self, window: &mut Window) {
        let scale = window.scale_factor();
        let [w, h] = self.picture.texture.size.map(|side| side as f32);
        let Some(back) = self.place.post_scale(scale, scale).invert().map(|t| t.post_scale(1. / w, 1. / h)) else { return };
        let Some(area) = area(self.bounds().dilate(px(1. / scale)), scale) else { return };
        let mut params = vec![back.sx, back.kx, back.tx, self.clips.len() as f32, back.ky, back.sy, back.ty, self.opacity];
        for (clip, radii) in &self.clips {
            params.extend([clip.left(), clip.top(), clip.right(), clip.bottom()].map(|edge| f32::from(edge) * scale));
            params.extend(radii.map(|radius| radius * scale));
        }
        params.resize(8 + 8 * MAX_CLIPS, 0.);
        window.paint_backdrop_effect(Rc::new(BackdropEffect {
            bounds: area,
            textures: Vec::new(),
            steps: vec![EffectStep::Draw {
                shader: SHADER,
                vertex: "turn_vert",
                fragment: "turn_frag",
                bindings: vec![EffectBinding::Uniform(params.into()), EffectBinding::Image(Rc::clone(&self.picture)), EffectBinding::LinearSampler],
                target: EffectTarget::Frame,
                blend: EffectBlend::SourceOver,
                vertices: 0..3,
                area: Some(area),
            }],
        }));
    }
}

#[cfg(all(test, feature = "capture"))]
mod tests {
    use super::super::{
        blend::capture::{near, quad, shot},
        stage::{loom_blend, loom_clip_pop, loom_clip_push, loom_path_begin, loom_path_close, loom_path_fill, loom_path_line, loom_path_move, loom_quad, loom_round_pop, loom_round_push, soft::{loom_mix_end, loom_turn_begin, loom_turn_clip, loom_turn_end}},
    };

    fn corner(turn: fn() -> bool) {
        quad(0., 0., 60., 0xffffffff);
        assert!(loom_turn_begin());
        loom_clip_push(10., 10., 20., 20.);
        quad(10., 10., 20., 0xff0000ff);
        quad(20., 10., 10., 0x0000ffff);
        loom_clip_pop();
        assert!(turn());
    }

    #[test]
    fn the_whole_picture_turns_and_mirrors_under_the_clip() {
        let quarter = shot("quarter", 60., || corner(|| loom_turn_end(0., 1., -1., 0., 60., 0., 1.)));
        for (x, y, color) in [(45., 25., 0x0000ff), (35., 25., 0xff0000), (45., 15., 0xff0000), (25., 25., 0xffffff), (55., 15., 0xffffff)] {
            near(&quarter, x, y, color, 1).unwrap();
        }
        let mirrored = shot("mirrored", 60., || corner(|| loom_turn_end(-1., 0., 0., 1., 60., 0., 1.)));
        for (x, y, color) in [(35., 15., 0x0000ff), (45., 15., 0xff0000), (35., 25., 0xff0000), (25., 15., 0xffffff)] {
            near(&mirrored, x, y, color, 1).unwrap();
        }
        let clipped = shot("clipped", 60., || {
            loom_clip_push(0., 0., 40., 60.);
            corner(|| loom_turn_end(-1., 0., 0., 1., 60., 0., 1.));
            loom_clip_pop();
        });
        near(&clipped, 35., 15., 0x0000ff, 1).unwrap();
        near(&clipped, 45., 15., 0xff0000, 100).unwrap_err();
    }

    #[test]
    fn a_rounded_clip_around_the_view_cuts_the_picture() {
        let round = || {
            quad(0., 0., 60., 0xffffffff);
            assert!(loom_turn_begin());
            loom_clip_push(0., 0., 60., 60.);
            quad(0., 0., 60., 0xff0000ff);
            loom_clip_pop();
            loom_turn_clip(0., 0., 60., 60., 20., 0., 30., 0.);
            assert!(loom_turn_end(0., 1., -1., 0., 60., 0., 1.));
        };
        let flat = shot("rounded", 60., round);
        for (x, y, color) in [(1., 1., 0xffffff), (59., 1., 0xff0000), (55., 55., 0xffffff), (1., 59., 0xff0000), (7., 7., 0xff0000), (45., 45., 0xff0000)] {
            near(&flat, x, y, color, 1).unwrap();
        }
        let nested = shot("nested", 60., || {
            quad(0., 0., 60., 0xffffffff);
            assert!(loom_turn_begin());
            assert!(loom_turn_begin());
            loom_clip_push(0., 0., 60., 60.);
            quad(0., 0., 60., 0xff0000ff);
            loom_clip_pop();
            loom_turn_clip(0., 0., 60., 60., 20., 0., 0., 0.);
            assert!(loom_turn_end(0., 1., -1., 0., 60., 0., 1.));
            assert!(loom_turn_end(-1., 0., 0., 1., 60., 0., 1.));
        });
        for (x, y, color) in [(59., 1., 0xffffff), (1., 1., 0xff0000), (59., 59., 0xff0000)] {
            near(&nested, x, y, color, 1).unwrap();
        }
    }

    fn card(opacity: f32) {
        quad(0., 0., 60., 0xffffffff);
        let faded = opacity < 1.;
        assert!(!faded || loom_turn_begin());
        loom_quad(10.3, 10.3, 30., 30., 8., 8., 8., 8., 0xff0000ff, 1.2, 0x00ff00ff);
        quad(20.2, 20.7, 30., 0x0000ffff);
        assert!(!faded || loom_turn_end(1., 0., 0., 1., 0., 0., opacity));
    }

    #[test]
    fn a_faded_picture_hides_what_its_parts_cover() {
        let faded = shot("faded", 60., || card(0.5));
        for (x, y, color) in [(5., 5., 0xffffff), (15., 15., 0xff8080), (30., 30., 0x8080ff), (45., 45., 0x8080ff), (10.6, 25., 0x80ff80)] {
            near(&faded, x, y, color, 1).unwrap();
        }
    }

    #[test]
    fn a_picture_lies_on_the_pixels_of_its_parts() {
        let (plain, faded) = (shot("plain", 60., || card(1.)), shot("nearly", 60., || card(0.999)));
        let most = plain.pixels().zip(faded.pixels()).flat_map(|(a, b)| a.0.into_iter().zip(b.0)).map(|(a, b)| a.abs_diff(b)).max().unwrap();
        assert!(most <= 48, "{most}");
        let changed = plain.pixels().zip(faded.pixels()).filter(|(a, b)| a.0.into_iter().zip(b.0).any(|(a, b)| a.abs_diff(b) > 2)).count();
        assert!(changed < 200, "{changed}");
    }

    #[test]
    fn a_path_under_a_round_clip_looks_like_a_round_box() {
        let boxed = shot("boxed", 60., || {
            quad(0., 0., 60., 0xffffffff);
            loom_quad(10., 10., 40., 40., 20., 12., 6., 0., 0xff0000ff, 0., 0);
        });
        let cut = shot("cut", 60., || {
            quad(0., 0., 60., 0xffffffff);
            loom_round_push(10., 10., 40., 40., 20., 12., 6., 0.);
            loom_path_begin();
            loom_path_move(10., 10.);
            for (x, y) in [(50., 10.), (50., 50.), (10., 50.)] {
                loom_path_line(x, y);
            }
            loom_path_close();
            loom_path_fill(0xff0000ff, false);
            loom_round_pop();
        });
        let most = boxed.pixels().zip(cut.pixels()).flat_map(|(a, b)| a.0.into_iter().zip(b.0)).map(|(a, b)| a.abs_diff(b)).max().unwrap();
        assert!(most <= 8, "{most}");
    }

    #[test]
    fn a_captured_view_is_mixed_like_a_box_and_keeps_the_round_clip() {
        fn base() {
            quad(0., 0., 60., 0xffcc00ff);
        }
        let boxed = shot("mixed-box", 60., || {
            base();
            loom_blend(1, false);
            quad(10., 10., 40., 0x00a0ff80);
        });
        near(&boxed, 30., 30., 0x7f_a600, 3).unwrap();
        let whole = shot("mixed-view", 60., || {
            base();
            assert!(loom_turn_begin());
            quad(10., 10., 40., 0xff0000ff);
            quad(10., 10., 40., 0x00a0ffff);
            loom_turn_clip(10., 10., 40., 40., 20., 0., 0., 0.);
            assert!(loom_mix_end(1, false, 128. / 255.));
        });
        for (x, y) in [(30., 30.), (48., 12.), (12., 48.), (5., 5.)] {
            let [r, g, b, _] = boxed.get_pixel((x * 2.) as u32, (y * 2.) as u32).0;
            near(&whole, x, y, u32::from_be_bytes([0, r, g, b]), 2).unwrap();
        }
        near(&whole, 11., 11., 0xffcc00, 1).unwrap();
        let refused = shot("mixed-refused", 60., || {
            base();
            for (mode, opacity) in [(0, 1.), (1, 0.), (1, f32::NAN)] {
                assert!(loom_turn_begin());
                quad(10., 10., 40., 0x00a0ffff);
                assert!(!loom_mix_end(mode, false, opacity));
            }
            assert!(!loom_mix_end(1, false, 1.));
        });
        near(&refused, 30., 30., 0xffcc00, 1).unwrap();
    }

    #[test]
    fn a_slanted_edge_is_smooth() {
        let slanted = shot("slanted", 60., || corner(|| loom_turn_end(0.8, 0.6, -0.6, 0.8, 18., -10., 1.)));
        near(&slanted, 18., 15., 0xff0000, 1).unwrap();
        let mixed = slanted.pixels().filter(|p| p[0] == 255 && (20..235).contains(&p[1])).count();
        assert!(mixed > 20, "{mixed}");
    }
}
