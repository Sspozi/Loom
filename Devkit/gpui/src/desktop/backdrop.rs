use super::{
    blend::area,
    glass::loom_glass_supported,
    stage::{self, corners, rect},
};
use gpui::{
    BackdropEffect, Bounds, Corners, EffectBinding, EffectBlend, EffectFormat, EffectShader, EffectStep, EffectTarget, EffectTexture, Pixels, Window,
};
use safer_ffi::prelude::*;
use std::rc::Rc;

const SHADER: EffectShader = EffectShader { label: "backdrop", source: include_str!("backdrop.wgsl"), half_source: None };
const LEVELS: usize = 32;
const MAX_SIGMA: f32 = 400.;
const MAX_STEP: f32 = 32.;

#[derive_ReprC]
#[repr(C)]
#[derive(Clone, Copy, Default, PartialEq)]
pub struct LoomBackdrop {
    pub blur: f32,
    pub saturation: f32,
    pub brightness: f32,
    pub edge: f32,
    pub opacity: f32,
    pub tone: u32,
    pub darken: u32,
    pub tint: u32,
}

#[derive(PartialEq)]
pub struct Backdrop {
    pub bounds: Bounds<Pixels>,
    radii: Corners<Pixels>,
    look: LoomBackdrop,
    levels: [f32; LEVELS],
}

fn step(sigma: f32) -> f32 {
    let mut step = 1.;
    while sigma / step >= 4. && step < MAX_STEP {
        step *= 2.;
    }
    step
}

impl Backdrop {
    fn params(&self, bounds: Bounds<f32>, scale: f32) -> [f32; 28 + LEVELS] {
        let sigma = (self.look.blur * scale).clamp(0.01, MAX_SIGMA);
        let mut out = [0.; 28 + LEVELS];
        out[..4].copy_from_slice(&[bounds.origin.x, bounds.origin.y, bounds.size.width, bounds.size.height]);
        let radii = [self.radii.top_left, self.radii.top_right, self.radii.bottom_right, self.radii.bottom_left];
        out[4..8].copy_from_slice(&radii.map(|radius| f32::from(radius) * scale));
        out[8..12].copy_from_slice(&[sigma, self.look.saturation, self.look.brightness, self.look.edge * scale]);
        out[12..16].copy_from_slice(&[step(sigma), 0., 0., self.look.opacity]);
        for (i, color) in [self.look.tint, self.look.tone, self.look.darken].into_iter().enumerate() {
            let start = 16 + i * 4;
            out[start..start + 4].copy_from_slice(&color.to_be_bytes().map(|channel| f32::from(channel) / 255.));
        }
        out[28..].copy_from_slice(&self.levels);
        out
    }

    pub fn paint(&self, window: &mut Window) {
        let scale = window.scale_factor();
        let Some(area) = area(self.bounds, scale) else { return };
        let params = self.params(area.map(|v| v.as_f32()), scale);
        let step = params[12];
        let size = [area.size.width, area.size.height].map(|side| (side.as_f32() / step).ceil().max(1.) as u32);
        let texture = EffectTexture { size, format: EffectFormat::Rgba16Float, mip_levels: 1 };
        let draw = |fragment, source, along: [f32; 2], target| {
            let mut params = params;
            params[13..15].copy_from_slice(&along);
            let frame = matches!(target, EffectTarget::Frame);
            let mut bindings = Vec::with_capacity(if along == [0., 0.] { 3 } else { 2 });
            bindings.push(source);
            bindings.push(EffectBinding::Uniform(params.as_slice().into()));
            if along == [0., 0.] {
                bindings.push(EffectBinding::LinearSampler);
            }
            EffectStep::Draw {
                shader: SHADER,
                vertex: "backdrop_vert",
                fragment,
                bindings,
                target,
                blend: if frame { EffectBlend::SourceOver } else { EffectBlend::Replace },
                vertices: 0..3,
                area: frame.then_some(area),
            }
        };
        let texel = |index| EffectTarget::Texture { index, mip: 0 };
        window.paint_backdrop_effect(Rc::new(BackdropEffect {
            bounds: area,
            textures: vec![texture; 2],
            steps: vec![
                draw("backdrop_shrink", EffectBinding::Frame, [0., 0.], texel(0)),
                draw("backdrop_blur", EffectBinding::Texture(0), [1., 0.], texel(1)),
                draw("backdrop_blur", EffectBinding::Texture(1), [0., 1.], texel(0)),
                draw("backdrop_frag", EffectBinding::Texture(0), [0., 0.], EffectTarget::Frame),
            ],
        }));
    }
}

#[ffi_export]
pub fn loom_backdrop(x: f32, y: f32, w: f32, h: f32, a: f32, b: f32, c: f32, d: f32, look: LoomBackdrop, levels: c_slice::Ref<'_, f32>) -> bool {
    let numbers = [look.blur, look.saturation, look.brightness, look.edge, look.opacity];
    if !loom_glass_supported() || numbers.iter().chain(levels.iter()).any(|v| !v.is_finite()) {
        return false;
    }
    let mut kept = [1.; LEVELS];
    if look.edge != 0. {
        let Ok(levels) = <[f32; LEVELS]>::try_from(levels.as_slice()) else { return false };
        kept = levels;
    }
    let look = LoomBackdrop { opacity: look.opacity.clamp(0., 1.), ..look };
    stage::backdrop(Backdrop { bounds: rect(x, y, w, h), radii: corners(a, b, c, d), look, levels: kept });
    true
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_large_blur_works_on_fewer_pixels() {
        for (sigma, expected) in [(0.01, 1.), (3.9, 1.), (4., 2.), (30., 8.), (60., 16.), (400., 32.)] {
            assert_eq!(step(sigma), expected, "{sigma}");
        }
    }
}

#[cfg(all(test, feature = "capture"))]
mod picture_tests {
    use super::super::{
        blend::capture::{near, quad, shot},
        stage::loom_quad,
    };
    use super::*;

    fn plain() -> LoomBackdrop {
        LoomBackdrop { blur: 4., saturation: 1., opacity: 1., ..Default::default() }
    }

    fn drop(x: f32, y: f32, w: f32, h: f32, radius: f32, look: LoomBackdrop, levels: &[f32]) -> bool {
        loom_backdrop(x, y, w, h, radius, radius, radius, radius, look, levels.into())
    }

    fn halves() {
        quad(0., 0., 64., 0xff0000ff);
        loom_quad(32., 0., 32., 64., 0., 0., 0., 0., 0x0000ffff, 0., 0);
    }

    #[test]
    fn colors_meet_softly_inside_the_bounds_only() {
        let shot = shot("backdrop-soft", 64., || {
            halves();
            assert!(drop(8., 8., 48., 40., 0., plain(), &[]));
        });
        let all = [
            (32., 28., 0x800080),
            (12., 28., 0xff0000),
            (52., 28., 0x0000ff),
            (31., 4., 0xff0000),
            (33., 4., 0x0000ff),
            (31., 56., 0xff0000),
        ]
        .map(|(x, y, color)| near(&shot, x, y, color, 10));
        assert_eq!(all, [const { Ok(()) }; 6]);
    }

    #[test]
    fn nothing_outside_the_bounds_leaks_in() {
        let shot = shot("backdrop-edge", 64., || {
            quad(0., 0., 64., 0xff0000ff);
            quad(16., 16., 32., 0x00ff00ff);
            assert!(drop(16., 16., 32., 32., 0., LoomBackdrop { blur: 12., ..plain() }, &[]));
        });
        for (x, y) in [(17., 17.), (32., 32.), (47., 20.), (20., 47.)] {
            near(&shot, x, y, 0x00ff00, 2).unwrap();
        }
    }

    #[test]
    fn colors_tones_corners_and_opacity_apply() {
        let shot = shot("backdrop-look", 64., || {
            quad(0., 0., 64., 0x804040ff);
            assert!(drop(0., 0., 16., 16., 8., LoomBackdrop { tint: 0x000000ff, ..plain() }, &[]));
            assert!(drop(16., 0., 16., 16., 0., LoomBackdrop { tone: 0xffffff80, darken: 0x909090ff, ..plain() }, &[]));
            assert!(drop(32., 0., 16., 16., 0., LoomBackdrop { saturation: 0., ..plain() }, &[]));
            assert!(drop(48., 0., 16., 16., 0., LoomBackdrop { tint: 0x0000ffff, opacity: 0.5, ..plain() }, &[]));
            assert!(drop(0., 32., 16., 16., 0., LoomBackdrop { brightness: 0.25, ..plain() }, &[]));
        });
        let all = [
            (8., 8., 0x000000),
            (0.5, 0.5, 0x804040),
            (24., 8., 0x909090),
            (40., 8., 0x4e4e4e),
            (56., 8., 0x4020a0),
            (8., 40., 0xc08080),
        ]
        .map(|(x, y, color)| near(&shot, x, y, color, 3));
        assert_eq!(all, [const { Ok(()) }; 6]);
    }

    #[test]
    fn an_edge_fades_toward_its_side() {
        let shot = shot("backdrop-fade", 64., || {
            quad(0., 0., 64., 0xffffffff);
            let levels: Vec<f32> = (0..LEVELS).map(|i| 1. - i as f32 / (LEVELS - 1) as f32).collect();
            let look = LoomBackdrop { tint: 0x000000ff, edge: 32., ..plain() };
            assert!(drop(0., 0., 24., 64., 0., look, &levels));
            assert!(drop(32., 0., 24., 64., 0., LoomBackdrop { edge: -32., ..look }, &levels));
            assert!(!drop(0., 0., 8., 8., 0., look, &levels[1..]));
            assert!(!drop(0., 0., 8., 8., 0., LoomBackdrop { blur: f32::NAN, ..look }, &levels));
        });
        let all = [(12., 16., 0x000000), (12., 48., 0x808080), (12., 63., 0xfafafa), (44., 48., 0x000000), (44., 16., 0x808080), (44., 1., 0xfafafa)]
            .map(|(x, y, color)| near(&shot, x, y, color, 8));
        assert_eq!(all, [const { Ok(()) }; 6]);
    }
}
