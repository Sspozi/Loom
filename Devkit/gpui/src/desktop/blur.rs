use std::f32::consts::PI;

pub const REACH: f32 = 3.;
const CELLS_PER_SIGMA: f32 = 4.;
const MAX_CELLS: f32 = 512.;

pub const SOURCE_SIDE: u32 = 512;

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Shape {
    pub frame: [f32; 2],
    pub picture: [f32; 4],
}

pub struct Blurred {
    pub width: u32,
    pub height: u32,
    pub pixels: Vec<u8>,
}

impl Shape {
    pub fn new(frame: [f32; 2], picture: [f32; 4], sigma: f32) -> Option<Self> {
        let rounded = |v: f32| (v / sigma * 256.).round() / 256.;
        let shape = Self { frame: frame.map(rounded), picture: picture.map(rounded) };
        let sizes = [shape.frame[0], shape.frame[1], shape.picture[2], shape.picture[3]];
        let drawable = sigma > 0. && sizes.iter().all(|v| *v > 0.) && shape.picture.iter().chain(&shape.frame).all(|v| v.is_finite());
        (drawable && shape.frame[0].max(shape.frame[1]) + 2. * REACH <= 2. * MAX_CELLS).then_some(shape)
    }
}

pub fn reduce(source: &[[u8; 4]], size: (u32, u32), premultiplied: bool) -> (u32, u32, Vec<u8>) {
    reduce_to(SOURCE_SIDE, source, size, premultiplied)
}

pub fn reduce_to(most: u32, source: &[[u8; 4]], size: (u32, u32), premultiplied: bool) -> (u32, u32, Vec<u8>) {
    let shrink = |side: u32| ((u64::from(side) * u64::from(most) / u64::from(size.0.max(size.1).max(most))) as u32).max(1);
    let (width, height) = (shrink(size.0), shrink(size.1));
    let span = |index: u32, count: u32, side: u32| {
        let at = |i: u32| (u64::from(i) * u64::from(side) / u64::from(count)) as usize;
        at(index)..at(index + 1)
    };
    let mut out = Vec::with_capacity(width as usize * height as usize * 4);
    for y in 0..height {
        for x in 0..width {
            let (mut sum, mut count) = ([0_u32; 4], 0);
            for row in span(y, height, size.1) {
                for pixel in &source[row * size.0 as usize..][span(x, width, size.0)] {
                    let alpha = u32::from(pixel[3]);
                    let weight = if premultiplied { 255 } else { alpha };
                    for (total, channel) in sum.iter_mut().zip(&pixel[..3]) {
                        *total += (u32::from(*channel) * weight + 127) / 255;
                    }
                    sum[3] += alpha;
                    count += 1;
                }
            }
            out.extend(sum.map(|total| ((total + count / 2) / count.max(1)) as u8));
        }
    }
    (width, height, out)
}

fn overlap(low: f32, high: f32, index: usize) -> f32 {
    (high.min(index as f32 + 1.) - low.max(index as f32)).max(0.)
}

fn kernel(sigma: f32) -> Vec<f32> {
    let radius = (sigma * REACH).ceil() as i32;
    let weight = |i: i32| (-((i * i) as f32) / (2. * sigma * sigma)).exp() / ((2. * PI).sqrt() * sigma);
    let weights: Vec<f32> = (-radius..=radius).map(weight).collect();
    let sum: f32 = weights.iter().sum();
    weights.iter().map(|w| w / sum).collect()
}

fn smooth(cells: &[[f32; 4]], width: usize, height: usize, kernel: &[f32], across: bool) -> Vec<[f32; 4]> {
    let radius = (kernel.len() / 2) as isize;
    let mut out = vec![[0.; 4]; cells.len()];
    for y in 0..height {
        for x in 0..width {
            let mut sum = [0.; 4];
            for (i, weight) in kernel.iter().enumerate() {
                let offset = i as isize - radius;
                let (sx, sy) = if across { (x as isize + offset, y as isize) } else { (x as isize, y as isize + offset) };
                if sx < 0 || sy < 0 || sx >= width as isize || sy >= height as isize {
                    continue;
                }
                let cell = cells[sy as usize * width + sx as usize];
                for (total, channel) in sum.iter_mut().zip(cell) {
                    *total += channel * weight;
                }
            }
            out[y * width + x] = sum;
        }
    }
    out
}

pub fn blur(source: &[[u8; 4]], size: (u32, u32), premultiplied: bool, shape: Shape) -> Option<Blurred> {
    let Shape { frame: [w, h], picture: [px, py, pw, ph] } = shape;
    let (columns, rows) = (size.0 as usize, size.1 as usize);
    if columns == 0 || rows == 0 || source.len() < columns * rows {
        return None;
    }
    let reach = REACH;
    let cell = (1. / CELLS_PER_SIGMA).max((w.max(h) + 2. * reach) / MAX_CELLS);
    let (width, height) = (((w + 2. * reach) / cell).ceil() as usize, ((h + 2. * reach) / cell).ceil() as usize);
    let (step_x, step_y) = ((w + 2. * reach) / width as f32, (h + 2. * reach) / height as f32);
    let (scale_x, scale_y) = (columns as f32 / pw, rows as f32 / ph);
    let span = |index: usize, step: f32, limit: f32, start: f32, length: f32, scale: f32, count: usize| {
        let low = (index as f32 * step - reach).max(0.).max(start);
        let high = ((index as f32 + 1.) * step - reach).min(limit).min(start + length);
        (high > low).then(|| {
            let (low, high) = ((low - start) * scale, ((high - start) * scale).min(count as f32));
            (low, high, (high - low) / (step * scale))
        })
    };
    let mut cells = vec![[0.; 4]; width * height];
    for y in 0..height {
        let Some((top, bottom, part_y)) = span(y, step_y, h, py, ph, scale_y, rows) else { continue };
        for x in 0..width {
            let Some((left, right, part_x)) = span(x, step_x, w, px, pw, scale_x, columns) else { continue };
            let (mut sum, mut total) = ([0.; 4], 0.);
            for sy in top as usize..(bottom.ceil() as usize).min(rows) {
                let row = overlap(top, bottom, sy);
                for sx in left as usize..(right.ceil() as usize).min(columns) {
                    let weight = row * overlap(left, right, sx);
                    let pixel = source[sy * columns + sx].map(f32::from);
                    let alpha = if premultiplied { 1. } else { pixel[3] / 255. };
                    for i in 0..3 {
                        sum[i] += pixel[i] * alpha * weight;
                    }
                    sum[3] += pixel[3] * weight;
                    total += weight;
                }
            }
            if total > 0. {
                cells[y * width + x] = sum.map(|v| v / total * part_x * part_y);
            }
        }
    }
    let cells = smooth(&cells, width, height, &kernel(1. / step_x), true);
    let cells = smooth(&cells, width, height, &kernel(1. / step_y), false);
    let pixels = cells.into_iter().flat_map(|cell| {
        let alpha = cell[3].round().clamp(0., 255.);
        cell.map(|v| v.round().clamp(0., alpha) as u8)
    }).collect();
    Some(Blurred { width: width as u32, height: height as u32, pixels })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn at(b: &Blurred, x: f32, y: f32, sigma: f32) -> [u8; 4] {
        let reach = REACH * sigma;
        let across = |v: f32, count: u32| (((v + reach) / (100. + 2. * reach) * count as f32) as u32).min(count - 1);
        let i = (across(y, b.height) * b.width + across(x, b.width)) as usize * 4;
        [b.pixels[i], b.pixels[i + 1], b.pixels[i + 2], b.pixels[i + 3]]
    }

    #[test]
    fn a_flat_picture_keeps_its_color_and_fades_at_the_edge() {
        let source = vec![[200, 100, 50, 255]; 64];
        let shape = Shape::new([100., 100.], [0., 0., 100., 100.], 10.).unwrap();
        let b = blur(&source, (8, 8), false, shape).unwrap();
        assert_eq!(at(&b, 50., 50., 10.), [200, 100, 50, 255]);
        let edge = at(&b, 0.1, 50., 10.)[3];
        assert!((110..=145).contains(&edge), "{edge}");
        assert!(at(&b, -28., 50., 10.)[3] < 4);
        assert!(at(&b, 20., 50., 10.)[3] > 245);
    }

    #[test]
    fn two_halves_meet_softly_and_the_crop_is_kept() {
        let source: Vec<_> = (0..256).map(|i| if i % 16 < 8 { [255, 0, 0, 255] } else { [0, 0, 255, 255] }).collect();
        let whole = Shape::new([100., 100.], [0., 0., 100., 100.], 5.).unwrap();
        let b = blur(&source, (16, 16), false, whole).unwrap();
        let middle = at(&b, 50., 50., 5.);
        assert!((100..=155).contains(&middle[0]) && (100..=155).contains(&middle[2]), "{middle:?}");
        assert_eq!(at(&b, 25., 50., 5.), [255, 0, 0, 255]);
        let cropped = blur(&source, (16, 16), false, Shape::new([100., 100.], [-200., -100., 300., 300.], 5.).unwrap()).unwrap();
        assert_eq!(at(&cropped, 50., 50., 5.), [0, 0, 255, 255]);
    }

    #[test]
    fn clear_pixels_do_not_darken_their_neighbors() {
        let source: Vec<_> = (0..256).map(|i| if i % 16 < 8 { [255, 255, 255, 255] } else { [0, 0, 0, 0] }).collect();
        let b = blur(&source, (16, 16), false, Shape::new([100., 100.], [0., 0., 100., 100.], 5.).unwrap()).unwrap();
        for pixel in b.pixels.as_chunks::<4>().0 {
            assert!(pixel[0].abs_diff(pixel[3]) <= 1, "{pixel:?}");
        }
    }

    #[test]
    fn the_result_stays_small_and_bad_shapes_are_refused() {
        let source = vec![[1, 2, 3, 255]; 4];
        let shape = Shape::new([900., 40.], [0., 0., 900., 40.], 1.).unwrap();
        let b = blur(&source, (2, 2), false, shape).unwrap();
        assert!(b.width <= 513 && b.height <= 513);
        assert!(blur(&source, (3, 2), false, shape).is_none());
        for (frame, sigma) in [([90., 40.], 0.), ([90., 40.], f32::NAN), ([0., 5.], 1.), ([f32::INFINITY, 5.], 1.), ([9000., 5.], 1.)] {
            assert_eq!(Shape::new(frame, [0., 0., 90., 40.], sigma), None);
        }
    }

    #[test]
    fn a_scaled_view_asks_for_the_same_blur() {
        let shape = Shape::new([380., 380.], [-10., 0., 400., 380.], 44.);
        for scale in [0.5, 1.03, 2., 2.7] {
            assert_eq!(Shape::new([380. * scale; 2], [-10. * scale, 0., 400. * scale, 380. * scale], 44. * scale), shape);
        }
    }

    #[test]
    fn a_large_picture_is_reduced_evenly() {
        let source: Vec<_> = (0..1500 * 700).map(|i| if i % 1500 < 750 { [200, 0, 0, 200] } else { [0, 0, 100, 255] }).collect();
        let (width, height, pixels) = reduce(&source, (1500, 700), true);
        assert_eq!((width, height, pixels.len()), (512, 238, 512 * 238 * 4));
        assert_eq!(pixels[..4], [200, 0, 0, 200]);
        assert_eq!(pixels[511 * 4..512 * 4], [0, 0, 100, 255]);
        assert_eq!(reduce(&source[..6], (3, 2), true).2, source[..6].as_flattened());
        assert_eq!(reduce(&[[255, 100, 0, 128]], (1, 1), false).2, [128, 50, 0, 128]);
    }
}
