use crate::gradient::{Eval, Sampler, SamplerBuilder, Stop};
use std::f32::consts::TAU;

const HALF_DOWN: f32 = 0.5_f32.next_down();

pub(crate) struct Packet<'a>(pub &'a [u8]);

impl Packet<'_> {
    pub fn word(&mut self) -> Option<u32> {
        let (bytes, tail) = self.0.split_first_chunk()?;
        self.0 = tail;
        Some(u32::from_le_bytes(*bytes))
    }

    pub fn scalar(&mut self) -> Option<f32> {
        let value = f32::from_bits(self.word()?);
        value.is_finite().then_some(value)
    }
}

pub(crate) const MAX_PIXELS: usize = 16_777_216;

#[inline(always)]
fn round_u8(channel: f32) -> u8 {
    (channel + HALF_DOWN) as u8
}

#[inline(always)]
fn wrap_turn(delta: f32) -> f32 {
    let wrapped = if (0. ..TAU).contains(&delta) {
        delta
    } else if delta > -TAU && delta < 0. {
        delta + TAU
    } else {
        delta.rem_euclid(TAU)
    };
    wrapped / TAU
}

#[inline(always)]
fn bgra<const OPAQUE: bool>([r, g, b, a]: [f32; 4]) -> [u8; 4] {
    if OPAQUE {
        [round_u8(b), round_u8(g), round_u8(r), 255]
    } else {
        let alpha = a / 255.;
        [
            round_u8(b * alpha),
            round_u8(g * alpha),
            round_u8(r * alpha),
            round_u8(a),
        ]
    }
}

struct Geometry {
    width: u32,
    height: u32,
    sx: f32,
    sy: f32,
    dx: f32,
    dy: f32,
    first_loc: f32,
    last_loc: f32,
    first_color: [f32; 4],
    last_color: [f32; 4],
}

fn fill_solid(pixel: [u8; 4], pixels: usize) -> Vec<u8> {
    vec![pixel; pixels].into_flattened()
}

fn raster_linear<const OPAQUE: bool, E: Eval>(geom: &Geometry, eval: &mut E) -> Vec<u8> {
    let length_sq = geom.dx * geom.dx + geom.dy * geom.dy;
    let pixels = geom.width as usize * geom.height as usize;
    if length_sq <= 0. || length_sq.is_nan() {
        return fill_solid(bgra::<OPAQUE>(eval.sample(0.)), pixels);
    }
    let (wf, hf) = (geom.width as f32, geom.height as f32);
    if geom.dy == 0. {
        let mut row = Vec::with_capacity(geom.width as usize);
        for x in 0..geom.width {
            let u = (x as f32 + 0.5) / wf - geom.sx;
            let t = (u * geom.dx) / length_sq;
            row.push(bgra::<OPAQUE>(eval.sample(t)));
        }
        let mut out = Vec::with_capacity(pixels);
        for _ in 0..geom.height {
            out.extend_from_slice(&row);
        }
        return out.into_flattened();
    }
    if geom.dx == 0. {
        let mut out = Vec::with_capacity(pixels);
        for y in 0..geom.height {
            let v = (y as f32 + 0.5) / hf - geom.sy;
            let t = (v * geom.dy) / length_sq;
            out.resize(
                out.len() + geom.width as usize,
                bgra::<OPAQUE>(eval.sample(t)),
            );
        }
        return out.into_flattened();
    }
    let u_dx: Vec<f32> = (0..geom.width)
        .map(|x| ((x as f32 + 0.5) / wf - geom.sx) * geom.dx)
        .collect();
    let mut out = vec![[0u8; 4]; pixels];
    let unit_len = length_sq == 1.;
    for (y, row) in out.chunks_exact_mut(geom.width as usize).enumerate() {
        let v_dy = ((y as f32 + 0.5) / hf - geom.sy) * geom.dy;
        if unit_len {
            for (&ux, pixel) in u_dx.iter().zip(row) {
                *pixel = bgra::<OPAQUE>(eval.sample(ux + v_dy));
            }
        } else {
            for (&ux, pixel) in u_dx.iter().zip(row) {
                *pixel = bgra::<OPAQUE>(eval.sample((ux + v_dy) / length_sq));
            }
        }
    }
    out.into_flattened()
}

fn raster_radial<const OPAQUE: bool, E: Eval>(geom: &Geometry, eval: &mut E) -> Vec<u8> {
    let pixels = geom.width as usize * geom.height as usize;
    if geom.dx == 0. || geom.dy == 0. {
        return fill_solid(bgra::<OPAQUE>(eval.sample(0.)), pixels);
    }
    let (wf, hf) = (geom.width as f32, geom.height as f32);
    let ux_row: Vec<(f32, f64)> = (0..geom.width)
        .map(|x| {
            let ux = ((x as f32 + 0.5) / wf - geom.sx) / geom.dx;
            (ux, f64::from(ux) * f64::from(ux))
        })
        .collect();
    let first_bgra = bgra::<OPAQUE>(geom.first_color);
    let last_bgra = bgra::<OPAQUE>(geom.last_color);
    let last_guard = f64::from(geom.last_loc.next_up());
    let last_sq = last_guard * last_guard;
    let first_sq = if geom.first_loc > 0. {
        let g = f64::from(geom.first_loc.next_down());
        g * g
    } else {
        0.
    };
    let mut out = vec![[0u8; 4]; pixels];
    for (y, row) in out.chunks_exact_mut(geom.width as usize).enumerate() {
        let vy = ((y as f32 + 0.5) / hf - geom.sy) / geom.dy;
        if vy.abs() >= geom.last_loc {
            row.fill(last_bgra);
            continue;
        }
        let vy_sq = f64::from(vy) * f64::from(vy);
        for (&(ux, ux_sq), pixel) in ux_row.iter().zip(row) {
            if ux.abs() >= geom.last_loc || ux_sq + vy_sq >= last_sq {
                *pixel = last_bgra;
            } else if geom.first_loc > 0. && ux_sq + vy_sq < first_sq {
                *pixel = first_bgra;
            } else {
                *pixel = bgra::<OPAQUE>(eval.sample(ux.hypot(vy)));
            }
        }
    }
    out.into_flattened()
}

fn raster_conic<const OPAQUE: bool, E: Eval>(geom: &Geometry, eval: &mut E) -> Vec<u8> {
    let pixels = geom.width as usize * geom.height as usize;
    let (wf, hf) = (geom.width as f32, geom.height as f32);
    let angle = geom.dy.atan2(geom.dx);
    let u_row: Vec<f32> = (0..geom.width)
        .map(|x| (x as f32 + 0.5) / wf - geom.sx)
        .collect();
    let mut out = vec![[0u8; 4]; pixels];
    for (y, row) in out.chunks_exact_mut(geom.width as usize).enumerate() {
        let v = (y as f32 + 0.5) / hf - geom.sy;
        for (&u, pixel) in u_row.iter().zip(row) {
            let t = wrap_turn(v.atan2(u) - angle);
            *pixel = bgra::<OPAQUE>(eval.sample(t));
        }
    }
    out.into_flattened()
}

fn raster_kind<const OPAQUE: bool, E: Eval>(kind: u32, geom: &Geometry, eval: &mut E) -> Vec<u8> {
    match kind {
        4 => raster_linear::<OPAQUE, _>(geom, eval),
        64 => raster_radial::<OPAQUE, _>(geom, eval),
        _ => raster_conic::<OPAQUE, _>(geom, eval),
    }
}

fn dispatch<const OPAQUE: bool>(kind: u32, geom: &Geometry, sampler: Sampler) -> Vec<u8> {
    match sampler {
        Sampler::Constant(color) => fill_solid(
            bgra::<OPAQUE>(color),
            geom.width as usize * geom.height as usize,
        ),
        Sampler::Step(mut eval) => raster_kind::<OPAQUE, _>(kind, geom, &mut eval),
        Sampler::Unit(mut eval) => raster_kind::<OPAQUE, _>(kind, geom, &mut eval),
        Sampler::Single(mut eval) => raster_kind::<OPAQUE, _>(kind, geom, &mut eval),
        Sampler::Many(mut eval) => raster_kind::<OPAQUE, _>(kind, geom, &mut eval),
    }
}

pub(crate) fn gradient(kind: u32, payload: &[u8], width: u32, height: u32) -> Option<Vec<u8>> {
    let pixels = width.checked_mul(height)?;
    if !(1..=MAX_PIXELS).contains(&(pixels as usize)) || !matches!(kind, 4 | 64 | 65) {
        return None;
    }
    let mut input = Packet(payload.get(32..)?);
    let (sx, sy) = (input.scalar()?, input.scalar()?);
    let (dx, dy) = (input.scalar()? - sx, input.scalar()? - sy);
    let count = input.word()? as usize;
    if !(2..=4096).contains(&count) || input.0.len() != count * 8 {
        return None;
    }
    let mut builder = SamplerBuilder::default();
    let mut opaque = true;
    let mut first_loc = 0.;
    let mut last_loc = 0.;
    let mut first_color = [0.; 4];
    let mut last_color = [0.; 4];
    let mut previous = 0.;
    for i in 0..count {
        let location = input.scalar()?;
        if !(previous..=1.).contains(&location) {
            return None;
        }
        previous = location;
        let color = input.word()?.to_be_bytes().map(f32::from);
        opaque &= color[3] == 255.;
        if i == 0 {
            first_loc = location;
            first_color = color;
        }
        last_loc = location;
        last_color = color;
        builder.push(Stop { location, color });
    }
    let sampler = builder.finish()?;
    let geom = Geometry {
        width,
        height,
        sx,
        sy,
        dx,
        dy,
        first_loc,
        last_loc,
        first_color,
        last_color,
    };
    let out = if opaque {
        dispatch::<true>(kind, &geom, sampler)
    } else {
        dispatch::<false>(kind, &geom, sampler)
    };
    Some(out)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::gradient::reference_interpolate;

    fn sample(stops: &[Stop], t: f32) -> [u8; 4] {
        let [r, g, b, a] = reference_interpolate(stops, t);
        let premul = |channel: f32| (channel * (a / 255.)).round() as u8;
        [premul(r), premul(g), premul(b), a.round() as u8]
    }

    fn reference_raster(
        kind: u32,
        [sx, sy, ex, ey]: [f32; 4],
        raw_stops: &[(f32, u32)],
        [width, height]: [u32; 2],
    ) -> Vec<u8> {
        let stops: Vec<Stop> = raw_stops
            .iter()
            .map(|&(location, color)| Stop {
                location,
                color: color.to_be_bytes().map(f32::from),
            })
            .collect();
        let (dx, dy) = (ex - sx, ey - sy);
        let length_sq = dx * dx + dy * dy;
        let angle = dy.atan2(dx);
        let mut out = Vec::with_capacity(width as usize * height as usize * 4);
        for y in 0..height {
            let v = (y as f32 + 0.5) / height as f32 - sy;
            for x in 0..width {
                let u = (x as f32 + 0.5) / width as f32 - sx;
                let t = match kind {
                    4 if length_sq > 0. => (u * dx + v * dy) / length_sq,
                    64 if dx != 0. && dy != 0. => (u / dx).hypot(v / dy),
                    65 => (v.atan2(u) - angle).rem_euclid(TAU) / TAU,
                    _ => 0.,
                };
                let [r, g, b, a] = sample(&stops, t);
                out.extend_from_slice(&[b, g, r, a]);
            }
        }
        out
    }

    fn payload(sx: f32, sy: f32, ex: f32, ey: f32, stops: &[(f32, u32)]) -> Vec<u8> {
        let mut out = vec![0u8; 32];
        for v in [sx, sy, ex, ey] {
            out.extend_from_slice(&v.to_le_bytes());
        }
        out.extend_from_slice(&(stops.len() as u32).to_le_bytes());
        for &(loc, color) in stops {
            out.extend_from_slice(&loc.to_le_bytes());
            out.extend_from_slice(&color.to_le_bytes());
        }
        out
    }

    #[test]
    fn hard_stops_and_alpha() {
        let stop = |location, color: u32| Stop {
            location,
            color: color.to_be_bytes().map(f32::from),
        };
        let stops = [
            stop(0.2, 0xff0000ff),
            stop(0.5, 0x0000ff00),
            stop(0.5, 0xffffff80),
        ];
        assert_eq!(sample(&stops, 0.), [255, 0, 0, 255]);
        assert_eq!(sample(&stops, 0.35), [64, 0, 64, 128]);
        assert_eq!(sample(&stops, 0.5), [128; 4]);
        assert_eq!(sample(&stops, 1.), [128; 4]);
    }

    #[test]
    fn reject_invalid_gradients() {
        assert!(gradient(64, &[0; 32], 8, 8).is_none());
        assert!(gradient(65, &[0; 68], u32::MAX, 2).is_none());
        let mut data = [0; 68];
        data[48] = 2;
        data[52..56].copy_from_slice(&f32::NAN.to_le_bytes());
        assert!(gradient(4, &data, 1, 1).is_none());
    }

    #[test]
    fn optimized_gradients_match_reference_byte_for_byte() {
        let two_opaque = [(0., 0xff3366ff), (1., 0x11aaeeff)];
        let two_inset_alpha = [(0.15, 0xff102080), (0.85, 0x2080ffc0)];
        let multi_hard = [
            (0.1, 0xff0000ff),
            (0.3, 0x00ff00c0),
            (0.5, 0x0000ff40),
            (0.5, 0xffffff80),
            (0.75, 0x8040c0e0),
            (0.95, 0x102030ff),
        ];
        let eight_hard = [
            (0., 0xff2040ff),
            (0.15, 0xffaa00c0),
            (0.32, 0x40ee60ff),
            (0.5, 0x10a0ff80),
            (0.5, 0x8030ffe0),
            (0.68, 0xff40b0ff),
            (0.84, 0xffffff90),
            (1., 0x202020ff),
        ];
        let step_only = [(0.5, 0xff000080), (0.5, 0x00ff00ff)];
        let constant = [(0., 0x12345699), (1., 0x12345699)];
        let stop_sets: [&[(f32, u32)]; 6] = [
            &two_opaque,
            &two_inset_alpha,
            &multi_hard,
            &eight_hard,
            &step_only,
            &constant,
        ];
        let cases = [
            (4, 0., 0.5, 1., 0.5, 37, 29),
            (4, 0.5, 0., 0.5, 1., 37, 29),
            (4, 0.1, 0.2, 0.9, 0.8, 37, 29),
            (4, 0.5, 0.5, 0.5, 0.5, 17, 13),
            (64, 0.5, 0.5, 1., 1., 41, 33),
            (64, 0.3, 0.6, 0.7, 0.9, 41, 33),
            (64, 0.5, 0.5, 0.5, 1., 17, 13),
            (65, 0.5, 0.5, 1., 0.5, 41, 33),
            (65, 0.35, 0.65, 0.1, 0.2, 41, 33),
        ];
        for stops in stop_sets {
            for (kind, sx, sy, ex, ey, w, h) in cases {
                let data = payload(sx, sy, ex, ey, stops);
                assert_eq!(
                    gradient(kind, &data, w, h),
                    Some(reference_raster(kind, [sx, sy, ex, ey], stops, [w, h])),
                    "mismatch kind={kind} stops={}",
                    stops.len()
                );
            }
        }
    }
}
