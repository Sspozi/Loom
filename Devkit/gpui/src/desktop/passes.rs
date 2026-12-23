use super::shader::Color;
use std::{array::from_fn, sync::OnceLock};

pub const VALUES: usize = 7;
const EXTENDS: u32 = 1;
const LINEAR: u32 = 2;
const WITHIN: u32 = 4;
const SMALLEST: f32 = 0.01;
const SHARPEST: f32 = 8.;
const SOFTEST: f32 = 16.;
const LEVELS: usize = 4096;

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Pass {
    sigma: [f32; 2],
    extends: bool,
    linear: bool,
    within: Option<[f32; 4]>,
}

pub fn read(values: &[f32]) -> Vec<Pass> {
    values.as_chunks::<VALUES>().0.iter().map(|[across, down, flags, x, y, w, h]| {
        let flags = *flags as u32;
        Pass { sigma: [*across, *down], extends: flags & EXTENDS != 0, linear: flags & LINEAR != 0, within: (flags & WITHIN != 0).then_some([*x, *y, *w, *h]) }
    }).collect()
}

pub fn finest(passes: &[Pass], sharp: bool) -> f32 {
    let widest: [f32; 2] = from_fn(|axis| passes.iter().map(|pass| pass.sigma[axis]).fold(0., f32::max));
    let [least, most] = [widest[0].min(widest[1]), widest[0].max(widest[1])];
    let limit = |cells: f32, sigma: f32| if sigma > 0. { cells / sigma } else { f32::INFINITY };
    limit(SOFTEST, most).min(if sharp { f32::INFINITY } else { limit(SHARPEST, least) })
}

fn table(curve: impl Fn(f32) -> f32) -> Vec<f32> {
    (0..=LEVELS + 1).map(|level| curve(level.min(LEVELS) as f32 / LEVELS as f32)).collect()
}

fn read_table(table: &[f32], value: f32) -> f32 {
    let at = value.clamp(0., 1.) * LEVELS as f32;
    let level = at as usize;
    table[level] + (table[level + 1] - table[level]) * (at - level as f32)
}

fn relight(cells: &mut [Color], table: &[f32]) {
    for [r, g, b, a] in cells {
        if *a > 0. {
            [*r, *g, *b] = [*r, *g, *b].map(|channel| read_table(table, channel / *a) * *a);
        }
    }
}

fn to_linear() -> &'static [f32] {
    static TABLE: OnceLock<Vec<f32>> = OnceLock::new();
    TABLE.get_or_init(|| table(|v| if v <= 0.04045 { v / 12.92 } else { ((v + 0.055) / 1.055).powf(2.4) }))
}

fn to_gamma() -> &'static [f32] {
    static TABLE: OnceLock<Vec<f32>> = OnceLock::new();
    TABLE.get_or_init(|| table(|v| if v <= 0.003_130_8 { v * 12.92 } else { 1.055 * v.powf(1. / 2.4) - 0.055 }))
}

fn kernel(sigma: f32) -> Vec<f32> {
    if sigma <= SMALLEST {
        return vec![1.];
    }
    let reach = ((sigma * 3.).ceil() as i32).max(1);
    let weights: Vec<f32> = (-reach..=reach).map(|i| (-((i * i) as f32) / (2. * sigma * sigma)).exp()).collect();
    let total: f32 = weights.iter().sum();
    weights.into_iter().map(|weight| weight / total).collect()
}

fn add(sums: &mut [Color], cells: &[Color], weight: f32) {
    for (sum, cell) in sums.as_flattened_mut().iter_mut().zip(cells.as_flattened()) {
        *sum += cell * weight;
    }
}

fn across(cells: &mut [Color], columns: usize, kernel: &[f32], extends: bool) {
    let reach = kernel.len() / 2;
    let mut padded = vec![[0.; 4]; columns + 2 * reach];
    for row in cells.chunks_exact_mut(columns) {
        padded[reach..reach + columns].copy_from_slice(row);
        if extends {
            padded[..reach].fill(row[0]);
            padded[reach + columns..].fill(row[columns - 1]);
        }
        row.fill([0.; 4]);
        for (i, weight) in kernel.iter().enumerate() {
            add(row, &padded[i..], *weight);
        }
    }
}

fn down(cells: &mut Vec<Color>, columns: usize, kernel: &[f32], extends: bool) {
    let (reach, rows) = (kernel.len() / 2, cells.len() / columns);
    let mut out = vec![[0.; 4]; cells.len()];
    for (y, row) in out.chunks_exact_mut(columns).enumerate() {
        for (i, weight) in kernel.iter().enumerate() {
            let from = (y + i) as isize - reach as isize;
            let near = from.clamp(0, rows as isize - 1);
            if extends || near == from {
                add(row, &cells[near as usize * columns..], *weight);
            }
        }
    }
    *cells = out;
}

fn hold(cells: &mut Vec<Color>, columns: usize, [left, top, right, bottom]: [f32; 4]) {
    let span = |low: f32, high: f32, count: usize| {
        let low = low.round().clamp(0., count as f32 - 1.) as usize;
        (low, ((high - 0.5).floor().clamp(0., count as f32 - 1.) as usize).max(low))
    };
    let ((left, right), (top, bottom)) = (span(left, right, columns), span(top, bottom, cells.len() / columns));
    *cells = (0..cells.len()).map(|i| cells[(i / columns).clamp(top, bottom) * columns + (i % columns).clamp(left, right)]).collect();
}

pub fn draw(pixels: &[[u8; 4]], columns: usize, origin: [f32; 2], density: [f32; 2], size: [f32; 2], passes: &[Pass]) -> Vec<u8> {
    let mut cells: Vec<Color> = pixels.iter().map(|pixel| pixel.map(|v| f32::from(v) / 255.)).collect();
    for pass in passes {
        let sigma: [f32; 2] = from_fn(|axis| pass.sigma[axis] * density[axis]);
        if sigma[0].max(sigma[1]) <= SMALLEST {
            continue;
        }
        if pass.linear {
            relight(&mut cells, to_linear());
        }
        if let Some([x, y, w, h]) = pass.within.or(pass.extends.then_some([0., 0., size[0], size[1]])) {
            let at = |v: f32, axis: usize| v * density[axis] + origin[axis];
            hold(&mut cells, columns, [at(x, 0), at(y, 1), at(x + w, 0), at(y + h, 1)]);
        }
        across(&mut cells, columns, &kernel(sigma[0]), pass.extends);
        down(&mut cells, columns, &kernel(sigma[1]), pass.extends);
        if pass.linear {
            relight(&mut cells, to_gamma());
        }
    }
    cells.into_iter().flat_map(|cell| {
        let [r, g, b, a] = cell.map(|v| (v * 255. + 0.5) as u8);
        [r.min(a), g.min(a), b.min(a), a]
    }).collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    const RED: [u8; 4] = [255, 0, 0, 255];
    const WHITE: [u8; 4] = [255; 4];
    const BLACK: [u8; 4] = [0, 0, 0, 255];
    const EMPTY: [u8; 4] = [0; 4];

    fn shown(side: usize, values: &[f32], pixel: impl Fn(usize, usize) -> [u8; 4]) -> Vec<[u8; 4]> {
        let pixels: Vec<_> = (0..side * side).map(|i| pixel(i % side, i / side)).collect();
        draw(&pixels, side, [0.; 2], [1.; 2], [side as f32; 2], &read(values)).as_chunks::<4>().0.to_vec()
    }

    #[test]
    fn a_clear_edge_fades_and_an_extended_one_stays() {
        let faded = shown(40, &[4., 4., 0., 0., 0., 0., 0.], |_, _| RED);
        assert_eq!(faded[20 * 40 + 20], RED);
        assert!((120..=150).contains(&faded[20 * 40][3]) && (55..=80).contains(&faded[0][3]), "{:?} {:?}", faded[20 * 40], faded[0]);
        assert_eq!(shown(40, &[4., 4., 1., 0., 0., 0., 0.], |_, _| RED), [RED; 1600]);
    }

    #[test]
    fn each_direction_has_its_own_radius() {
        let half = |x: usize, _: usize| if x < 20 { WHITE } else { BLACK };
        let upright = shown(40, &[0., 6., 1., 0., 0., 0., 0.], half);
        assert_eq!((upright[19], upright[20]), (WHITE, BLACK));
        let level = shown(40, &[6., 0., 1., 0., 0., 0., 0.], half);
        assert!(level[19][0] < 150 && level[20][0] > 105 && level[0][0] > 250, "{:?}", &level[..40]);
    }

    #[test]
    fn content_outside_the_band_is_replaced_by_its_edge() {
        let pixel = |_: usize, y: usize| if y < 10 { WHITE } else if y < 20 { RED } else { EMPTY };
        assert_eq!(shown(40, &[2., 2., 5., 0., 10., 40., 10.], pixel), [RED; 1600]);
    }

    #[test]
    fn linear_light_keeps_the_middle_of_an_edge_brighter() {
        let half = |x: usize, _: usize| if x < 20 { WHITE } else { BLACK };
        let middle = |flags: f32| {
            let row = shown(40, &[5., 5., flags, 0., 0., 0., 0.], half);
            (u32::from(row[19][0]) + u32::from(row[20][0])) / 2
        };
        assert!((126..=129).contains(&middle(1.)), "{}", middle(1.));
        assert!((185..=190).contains(&middle(3.)), "{}", middle(3.));
    }

    #[test]
    fn a_small_radius_changes_nothing() {
        let grid = |x: usize, y: usize| if (x + y) % 2 == 0 { RED } else { EMPTY };
        let plain: Vec<_> = (0..64).map(|i| grid(i % 8, i / 8)).collect();
        assert_eq!(shown(8, &[0.005, 0., 7., 0., 0., 1., 1.], grid), plain);
        assert_eq!(shown(8, &[], grid), plain);
    }

    #[test]
    fn a_wide_blur_needs_fewer_pixels() {
        let limit = |across: f32, down: f32, sharp: bool| finest(&read(&[across, down, 0., 0., 0., 0., 0.]), sharp);
        assert_eq!((limit(40., 40., false), limit(40., 40., true)), (0.2, 0.4));
        assert_eq!((limit(20., 0., false), limit(0., 0., false)), (0.8, f32::INFINITY));
    }
}
