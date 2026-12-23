use gpui::{
    BackdropEffect, Bounds, Corners, EffectBinding, EffectBlend, EffectImage, EffectShader,
    EffectStep, EffectTarget, Hsla, Pixels, Rgba, ScaledPixels, Window,
};
use std::rc::Rc;

const SHADER: EffectShader = EffectShader {
    label: "blend",
    source: include_str!("blend.wgsl"),
    half_source: None,
};
const PATTERN: EffectShader = EffectShader {
    label: "pattern",
    source: concat!(include_str!("blend.wgsl"), include_str!("pattern.wgsl")),
    half_source: None,
};
pub const MIX: EffectShader = EffectShader {
    label: "mix",
    source: concat!(include_str!("blend.wgsl"), include_str!("mix.wgsl")),
    half_source: None,
};
const MODES: u32 = 19;
pub const MAX_STOPS: usize = 16;

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Blend {
    mode: u32,
    linear: bool,
}

pub struct Pattern {
    pub blend: Blend,
    pub bounds: Bounds<Pixels>,
    pub radii: Corners<Pixels>,
    pub tile: Bounds<Pixels>,
    pub columns: u32,
    pub opacity: f32,
    pub picture: Rc<EffectImage>,
}

impl PartialEq for Pattern {
    fn eq(&self, other: &Self) -> bool {
        self.blend == other.blend
            && self.bounds == other.bounds
            && self.radii == other.radii
            && self.tile == other.tile
            && self.columns == other.columns
            && self.opacity == other.opacity
            && Rc::ptr_eq(&self.picture, &other.picture)
    }
}

impl Pattern {
    pub fn paint(&self, window: &mut Window) {
        let scale = window.scale_factor();
        let Some(area) = area(self.bounds, scale) else {
            return;
        };
        let radii = self.radii.map(|radius| f32::from(*radius) * scale);
        let mut params = self.blend.params(area.map(|v| v.as_f32()), radii, 0., &[]);
        let tile = [
            self.tile.origin.x,
            self.tile.origin.y,
            self.tile.size.width,
            self.tile.size.height,
        ];
        for (slot, side) in params[16..].iter_mut().zip(tile) {
            *slot = f32::from(side) * scale;
        }
        params[20] = self.columns as f32;
        params[21] = self.opacity;
        let extra = [
            EffectBinding::Image(Rc::clone(&self.picture)),
            EffectBinding::LinearSampler,
        ];
        draw(PATTERN, "pattern_frag", area, params, extra, window);
    }
}

pub fn area(bounds: Bounds<Pixels>, scale: f32) -> Option<Bounds<ScaledPixels>> {
    let edge = |v: Pixels| ScaledPixels::from(super::stage::snapped(v, scale));
    let area = Bounds::from_corners(
        gpui::point(edge(bounds.left()), edge(bounds.top())),
        gpui::point(edge(bounds.right()), edge(bounds.bottom())),
    );
    (!area.is_empty()).then_some(area)
}

fn draw(
    shader: EffectShader,
    fragment: &'static str,
    area: Bounds<ScaledPixels>,
    params: Vec<f32>,
    extra: impl IntoIterator<Item = EffectBinding>,
    window: &mut Window,
) {
    let mut bindings = vec![EffectBinding::Frame, EffectBinding::Uniform(params.into())];
    bindings.extend(extra);
    window.paint_backdrop_effect(Rc::new(BackdropEffect {
        bounds: area,
        textures: Vec::new(),
        steps: vec![EffectStep::Draw {
            shader,
            vertex: "blend_vert",
            fragment,
            bindings,
            target: EffectTarget::Frame,
            blend: EffectBlend::SourceOver,
            vertices: 0..3,
            area: Some(area),
        }],
    }));
}

impl Blend {
    pub fn new(mode: u32, linear: bool) -> Option<Self> {
        (1..=MODES).contains(&mode).then_some(Self { mode, linear })
    }

    pub fn over(self, area: Bounds<f32>, opacity: f32) -> Vec<f32> {
        let mut params = self.params(area, Corners::default(), 0., &[]);
        params[11] = opacity;
        params
    }

    fn params(
        self,
        bounds: Bounds<f32>,
        radii: Corners<f32>,
        angle: f32,
        stops: &[(f32, Hsla)],
    ) -> Vec<f32> {
        let (sin, cos) = angle.to_radians().sin_cos();
        let length = (sin * bounds.size.width).abs() + (cos * bounds.size.height).abs();
        let mut out = vec![
            bounds.origin.x,
            bounds.origin.y,
            bounds.size.width,
            bounds.size.height,
            radii.top_left,
            radii.top_right,
            radii.bottom_right,
            radii.bottom_left,
            self.mode as f32,
            f32::from(u8::from(self.linear)),
            stops.len() as f32,
            0.,
            sin,
            -cos,
            length,
            0.,
        ];
        out.extend((0..MAX_STOPS).map(|i| stops.get(i).map_or(0., |stop| stop.0)));
        out.extend((0..MAX_STOPS).flat_map(|i| {
            let color = stops.get(i).map_or(Rgba::default(), |stop| stop.1.into());
            [color.r, color.g, color.b, color.a]
        }));
        out
    }

    pub fn paint(
        self,
        bounds: Bounds<Pixels>,
        radii: Corners<Pixels>,
        angle: f32,
        stops: &[(f32, Hsla)],
        window: &mut Window,
    ) {
        let scale = window.scale_factor();
        let Some(area) = area(bounds, scale) else {
            return;
        };
        let params = self.params(
            area.map(|v| v.as_f32()),
            radii.map(|radius| f32::from(*radius) * scale),
            angle,
            &stops[..stops.len().min(MAX_STOPS)],
        );
        draw(SHADER, "blend_frag", area, params, [], window);
    }
}

#[cfg(all(test, feature = "capture"))]
pub mod capture {
    use super::super::stage::loom_quad;
    use std::{cell::Cell, ffi::CString};

    thread_local! {
        static DRAW: Cell<fn()> = const { Cell::new(|| {}) };
    }

    extern "C" fn frame(_: f32, _: f32, _: f32, _: f64) {
        DRAW.get()();
    }
    extern "C" fn mouse(_: u32, _: f32, _: f32, _: u32, _: u32, _: u32) {}
    extern "C" fn scroll(_: f32, _: f32, _: f32, _: f32, _: bool) {}
    extern "C" fn key(_: u32, _: u32, _: u32) {}
    extern "C" fn step(_: u32) -> bool {
        false
    }

    pub fn shot(name: &str, side: f32, draw: fn()) -> image::RgbaImage {
        let _guard = crate::desktop::media::tests::exclusive();
        DRAW.set(draw);
        let file = format!("loom-blend-{name}-{}.png", std::process::id());
        let path = std::env::temp_dir().join(file);
        let target = CString::new(path.to_str().unwrap()).unwrap();
        assert!(crate::desktop::window::loom_host_capture(
            target.as_c_str().into(),
            side,
            side,
            2.,
            frame,
            mouse,
            scroll,
            key,
            step,
        ));
        let shot = image::open(&path).unwrap().to_rgba8();
        std::fs::remove_file(&path).unwrap();
        shot
    }

    pub fn quad(x: f32, y: f32, side: f32, color: u32) {
        loom_quad(x, y, side, side, 0., 0., 0., 0., color, 0., 0);
    }

    pub fn near(shot: &image::RgbaImage, x: f32, y: f32, expected: u32, by: u8) -> Result<(), String> {
        let pixel = shot.get_pixel((x * 2.) as u32, (y * 2.) as u32).0;
        let [_, r, g, b] = expected.to_be_bytes();
        let close = [r, g, b].iter().zip(pixel).all(|(a, b)| a.abs_diff(b) <= by);
        let message = format!("{pixel:?} at {x} {y}, not {expected:06x}");
        if close { Ok(()) } else { Err(message) }
    }
}

#[cfg(all(test, feature = "capture"))]
mod tests {
    use super::capture::{near, quad, shot};
    use super::super::stage::{loom_blend, loom_gradient, loom_gradient_stop, loom_quad};

    const BASE_AND_COLOR: [(u32, u32); 4] = [
        (0x3366ccff, 0x808080ff),
        (0xe0a040ff, 0x2060c0ff),
        (0x204010ff, 0xf0c0a080),
        (0xd0d0d0ff, 0xc03020ff),
    ];

    const CORE_ANIMATION_AND_CORE_IMAGE: [(u32, bool, [u32; 4]); 38] = [
        (1, false, [0x1a3366, 0x1c3c30, 0x1f380d, 0x9d271a]),
        (1, true, [0x142f65, 0x1b392e, 0x1f380b, 0x9c2518]),
        (2, false, [0x99b3e6, 0xe4c4d0, 0x89885b, 0xf3d9d6]),
        (2, true, [0x8799d8, 0xe0afc4, 0xb19575, 0xead2d1]),
        (3, false, [0x3366cc, 0xc98860, 0x2e5012, 0xe8b3ad]),
        (3, true, [0x2044a5, 0xbb5142, 0x26410e, 0xd3918e]),
        (4, false, [0x336680, 0x206040, 0x204010, 0xc03020]),
        (4, true, [0x336680, 0x206040, 0x204010, 0xc03020]),
        (5, false, [0x8080cc, 0xe0a0c0, 0x888058, 0xd0d0d0]),
        (5, true, [0x8080cc, 0xe0a0c0, 0xb19275, 0xd0d0d0]),
        (6, false, [0x66cdff, 0xffffff, 0x90a01e, 0xffffee]),
        (6, true, [0x3a72e3, 0xe1a95d, 0x455013, 0xffd3d1]),
        (7, false, [0x000099, 0x080301, 0x192100, 0xc10600]),
        (7, true, [0x000000, 0x000000, 0x142c09, 0x950000]),
        (8, false, [0x3366cc, 0xcc9158, 0x2c4c12, 0xe3b8b3]),
        (8, true, [0x2149b6, 0xc57544, 0x30420e, 0xd1acaa]),
        (9, false, [0x3467cc, 0x3878a1, 0x83702f, 0xe84e34]),
        (9, true, [0x20448c, 0x28515a, 0xa54c0e, 0xd33625]),
        (10, false, [0x4d1a4c, 0xc04080, 0x786050, 0x10a0b0]),
        (10, true, [0x7651a7, 0xde85b7, 0xb08c74, 0x5bccce]),
        (11, false, [0x80807f, 0xc887a0, 0x7a7056, 0x57b2bc]),
        (11, true, [0x8593c5, 0xdfa7c0, 0xb09275, 0xbacfcf]),
        (12, false, [0x626262, 0x7bb0ff, 0x343514, 0xd0d0d0]),
        (12, true, [0x6e6e6e, 0x90adfc, 0x363817, 0xd0d0d0]),
        (13, false, [0x626262, 0xe0a040, 0x1c4408, 0xd0d0d0]),
        (13, true, [0x6e6e6e, 0xd5a56d, 0x1e4109, 0xd0d0d0]),
        (14, false, [0x626262, 0x7bb0ff, 0x3b330b, 0xffbdb6]),
        (14, true, [0x6e6e6e, 0x99aeeb, 0x3a3609, 0xfdb9b6]),
        (15, false, [0x5184ea, 0x855000, 0x6d8d5d, 0x595959]),
        (15, true, [0x577ad5, 0x865a00, 0x959d93, 0x757575]),
        (16, false, [0x00004d, 0x010101, 0x192000, 0x910100]),
        (16, true, [0x000000, 0x000000, 0x142c09, 0x6f0000]),
        (17, false, [0xb3e6ff, 0xffffff, 0x99a060, 0xfffff0]),
        (17, true, [0x899fea, 0xe2b6c8, 0xb29876, 0xffd4d2]),
        (18, false, [0x4d1a00, 0x000080, 0x786050, 0x000000]),
        (18, true, [0x0000a7, 0xde8500, 0x142c09, 0x5bccce]),
        (19, false, [0xffffa0, 0x2499ff, 0xffffff, 0xeb3b27]),
        (19, true, [0x6dceff, 0xffff58, 0x214d1a, 0xffffff]),
    ];

    #[test]
    fn every_mode_matches_core_animation_and_core_image() {
        let shot = shot("modes", 320., || {
            for (i, (mode, linear, _)) in CORE_ANIMATION_AND_CORE_IMAGE.iter().enumerate() {
                for (j, (base, color)) in BASE_AND_COLOR.iter().enumerate() {
                    let (x, y) = ((j * 8) as f32, (i * 8) as f32);
                    quad(x, y, 8., *base);
                    loom_blend(*mode, *linear);
                    quad(x + 2., y + 2., 4., *color);
                }
            }
        });
        let mut wrong = Vec::new();
        for (i, (mode, linear, colors)) in CORE_ANIMATION_AND_CORE_IMAGE.iter().enumerate() {
            for (j, color) in colors.iter().enumerate() {
                let (x, y) = ((j * 8) as f32, (i * 8) as f32);
                if let Err(message) = near(&shot, x + 4., y + 4., *color, 3) {
                    wrong.push(format!("mode {mode} linear {linear} case {j}: {message}"));
                }
                near(&shot, x + 1., y + 1., BASE_AND_COLOR[j].0 >> 8, 0).unwrap();
            }
        }
        assert!(wrong.is_empty(), "{}", wrong.join("\n"));
    }

    #[test]
    fn corners_gradients_and_clips_shape_the_blend() {
        let shot = shot("shapes", 64., || {
            loom_quad(0., 0., 64., 64., 0., 0., 0., 0., 0x808080ff, 0., 0);
            loom_blend(17, false);
            loom_quad(0., 0., 20., 20., 10., 10., 0., 10., 0x400000ff, 2., 0x00ff00ff);
            loom_gradient(90.);
            loom_gradient_stop(0., 0x000000ff);
            loom_gradient_stop(1., 0x7f7f7fff);
            loom_blend(17, false);
            loom_quad(0., 32., 64., 8., 0., 0., 0., 0., 0, 0., 0);
            super::super::stage::loom_clip_push(32., 0., 8., 8.);
            loom_blend(1, false);
            quad(24., 0., 32., 0x000000ff);
            super::super::stage::loom_clip_pop();
            quad(48., 0., 8., 0xff0000ff);
        });
        let all = [
            (10., 10., 0xc08080),
            (0.5, 0.5, 0x808080),
            (17., 17., 0xc08080),
            (19.5, 19.5, 0x00ff00),
            (1., 36., 0x828282),
            (32., 36., 0xc0c0c0),
            (62., 36., 0xfbfbfb),
            (36., 4., 0x000000),
            (28., 4., 0x808080),
            (36., 12., 0x808080),
            (52., 4., 0xff0000),
        ]
        .map(|(x, y, color)| near(&shot, x, y, color, 2));
        assert_eq!(all, [const { Ok(()) }; 11]);
    }

    #[test]
    fn a_tiled_picture_is_mixed_like_a_color_and_keeps_to_its_tiles() {
        let shot = shot("pattern", 64., || {
            use super::super::stage::{corners, pattern, rect};
            use gpui::{EffectContents, EffectFormat, EffectImage, EffectTexture};
            quad(0., 0., 64., 0x3366ccff);
            loom_quad(0., 32., 64., 32., 0., 0., 0., 0., 0xe0a040ff, 0., 0);
            let left = [0x20, 0x60, 0xc0, 0xff];
            let pixels = (0..64).flat_map(|i| if i % 8 < 4 { left } else { [0; 4] }).collect();
            let texture = EffectTexture { size: [8, 8], format: EffectFormat::Rgba8Unorm, mip_levels: 1 };
            pattern(super::Pattern {
                blend: super::Blend::new(8, false).unwrap(),
                bounds: rect(0., 0., 64., 64.),
                radii: corners(0., 0., 0., 0.),
                tile: rect(8., 16., 16., 40.),
                columns: 2,
                opacity: 1.,
                picture: std::rc::Rc::new(EffectImage { texture, contents: EffectContents::Pixels(pixels) }),
            });
        });
        let all = [
            (11., 40., 0xcc9158),
            (27., 40., 0xcc9158),
            (20., 40., 0xe0a040),
            (43., 40., 0xe0a040),
            (4., 40., 0xe0a040),
            (11., 60., 0xe0a040),
            (11., 8., 0x3366cc),
        ]
        .map(|(x, y, color)| near(&shot, x, y, color, 3));
        assert_eq!(all, [const { Ok(()) }; 7]);
    }
}
