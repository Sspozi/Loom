use super::*;

const LONGEST: usize = 64;
const SHORTEST_CUT: f32 = 16.;
const KEY_STEPS: f32 = 256.;

/// What a shadow needs to know about the only path that casts it.
pub(super) struct Outline {
    pub bounds: Rect,
    pub slices: Option<Slices>,
}

/// A path whose straight middle is taken out. Its shadow is the shadow of the
/// whole path with the columns and rows after `at` repeated `cut` times.
pub(super) struct Slices {
    pub path: Vec<u8>,
    pub matrix: Transform,
    pub key: Vec<u8>,
    at: [f32; 2],
    cut: [f32; 2],
}

impl Slices {
    pub fn shrink(&self, area: Rect) -> Rect {
        let [width, height] = self.cut;
        rect(
            area.left().0,
            area.top().0,
            area.size.width.0 - width,
            area.size.height.0 - height,
        )
    }

    /// Where the repeated middle of `area` starts and how long it is, in
    /// parts of the shrunk area.
    pub fn repeated(&self, area: Rect) -> [f32; 4] {
        let size = self.shrink(area).size;
        [
            (self.at[0] - area.left().0) / size.width.0,
            (self.at[1] - area.top().0) / size.height.0,
            self.cut[0] / size.width.0,
            self.cut[1] / size.height.0,
        ]
    }
}

struct Edge {
    points: [[f32; 2]; 4],
    count: usize,
}

fn edges(commands: &[u8], m: Transform) -> Option<Vec<Edge>> {
    let mut out = Vec::new();
    let (mut from, mut start) = ([0f32; 2], [0f32; 2]);
    let line = |a, b| Edge {
        points: [a, b, a, b],
        count: 2,
    };
    for command in commands.as_chunks::<28>().0 {
        let point = |n: usize| {
            let [x, y] = floats(command, 4 + 8 * n);
            [x * m.sx + m.tx, y * m.sy + m.ty]
        };
        match word(command, 0) {
            0 => {
                if !out.is_empty() {
                    out.push(line(from, start));
                }
                (from, start) = (point(0), point(0));
            }
            1 => {
                out.push(line(from, point(0)));
                from = point(0);
            }
            2 => {
                out.push(Edge {
                    points: [from, point(0), point(1), from],
                    count: 3,
                });
                from = point(1);
            }
            3 => {
                out.push(Edge {
                    points: [from, point(0), point(1), point(2)],
                    count: 4,
                });
                from = point(2);
            }
            4 => {
                out.push(line(from, start));
                from = start;
            }
            _ => return None,
        }
    }
    out.push(line(from, start));
    Some(out)
}

fn widest_gap(edges: &[Edge], axis: usize) -> Option<(f32, f32)> {
    let mut stops: Vec<f32> = edges
        .iter()
        .flat_map(|edge| edge.points[..edge.count].iter().map(|p| p[axis]))
        .collect();
    stops.sort_by(f32::total_cmp);
    stops
        .windows(2)
        .map(|pair| (pair[0], pair[1]))
        .filter(|&(low, high)| {
            edges.iter().all(|edge| {
                let points = &edge.points[..edge.count];
                points.iter().all(|p| p[axis] <= low)
                    || points.iter().all(|p| p[axis] >= high)
                    || points.iter().all(|p| p[1 - axis] == points[0][1 - axis])
            })
        })
        .max_by(|a, b| (a.1 - a.0).total_cmp(&(b.1 - b.0)))
}

/// Takes whole pixels out of a filled path drawn with the scale of `m`, so far
/// from its corners that a blur reaching `reach` pixels can't tell.
pub(super) fn slices(item: &Record, m: Transform, reach: f32) -> Option<Slices> {
    let commands = item.path?;
    if item.op != 6
        || word(item.p, 16) == 1
        || commands.len() > LONGEST * 28
        || m.kx != 0.
        || m.ky != 0.
        || m.sx <= 0.
        || m.sx != m.sy
    {
        return None;
    }
    let edges = edges(commands, m)?;
    let (mut at, mut cut) = ([0f32; 2], [0f32; 2]);
    for axis in 0..2 {
        let Some((low, high)) = widest_gap(&edges, axis) else {
            continue;
        };
        let kept = low.ceil() + reach + 1.;
        let length = (high.floor() - reach - 1. - kept).floor();
        if length >= SHORTEST_CUT {
            (at[axis], cut[axis]) = (kept, length);
        }
    }
    if cut == [0.; 2] {
        return None;
    }
    let mut path = commands.to_vec();
    let mut key = item.p[16..].to_vec();
    for command in path.as_chunks_mut::<28>().0 {
        let count = match word(command, 0) {
            0 | 1 => 1,
            2 => 2,
            3 => 3,
            _ => 0,
        };
        key.extend_from_slice(&command[..4]);
        for n in 0..count {
            let mut point = floats::<2>(command, 4 + 8 * n);
            for (axis, origin) in [m.tx, m.ty].into_iter().enumerate() {
                if point[axis] * m.sx + origin > at[axis] {
                    point[axis] -= cut[axis] / m.sx;
                }
                let place = 4 + 8 * n + 4 * axis;
                command[place..place + 4].copy_from_slice(&point[axis].to_le_bytes());
                let pixels = point[axis] * m.sx + origin;
                key.extend(((pixels * KEY_STEPS).round() as i32).to_le_bytes());
            }
        }
    }
    Some(Slices {
        path,
        matrix: m,
        key,
        at,
        cut,
    })
}
