#[derive(Clone, Copy)]
pub(crate) struct Stop {
    pub location: f32,
    pub color: [f32; 4],
}

#[inline(always)]
fn mix(base: [f32; 4], delta: [f32; 4], f: f32) -> [f32; 4] {
    [
        base[0] + f * delta[0],
        base[1] + f * delta[1],
        base[2] + f * delta[2],
        base[3] + f * delta[3],
    ]
}

#[cfg(any(feature = "desktop", test))]
#[inline(always)]
fn lerp_stops(lo: &Stop, hi: &Stop, t: f32) -> [f32; 4] {
    let f = (t - lo.location) / (hi.location - lo.location);
    let delta = [
        hi.color[0] - lo.color[0],
        hi.color[1] - lo.color[1],
        hi.color[2] - lo.color[2],
        hi.color[3] - lo.color[3],
    ];
    mix(lo.color, delta, f)
}

#[cfg(any(feature = "desktop", test))]
pub(crate) fn interpolate(stops: &[Stop], t: f32) -> [f32; 4] {
    let len = stops.len();
    if len == 1 {
        return stops[0].color;
    }
    if len == 2 {
        let lo = &stops[0];
        let hi = &stops[1];
        return if t < hi.location {
            if lo.location <= t {
                lerp_stops(lo, hi, t)
            } else {
                lo.color
            }
        } else if hi.location <= t {
            hi.color
        } else {
            lo.color
        };
    }
    let first = &stops[0];
    if first.location <= t {
        let last = &stops[len - 1];
        if last.location <= t {
            return last.color;
        }
        let inner = &stops[1..len - 1];
        let offset = if inner.len() <= 16 {
            let mut i = 0;
            while i < inner.len() && inner[i].location <= t {
                i += 1;
            }
            i
        } else {
            inner.partition_point(|s| s.location <= t)
        };
        lerp_stops(&stops[offset], &stops[offset + 1], t)
    } else {
        first.color
    }
}

#[cfg(any(test, all(target_os = "macos", has_effects)))]
mod sampler {
    use super::{Stop, mix};

    #[derive(Clone, Copy)]
    struct Segment {
        start: f32,
        end: f32,
        span: f32,
        color: [f32; 4],
        delta: [f32; 4],
    }

    impl Segment {
        fn new(lo: Stop, hi: Stop) -> Self {
            Self {
                start: lo.location,
                end: hi.location,
                span: hi.location - lo.location,
                color: lo.color,
                delta: std::array::from_fn(|i| hi.color[i] - lo.color[i]),
            }
        }

        #[inline(always)]
        fn eval(&self, t: f32) -> [f32; 4] {
            mix(self.color, self.delta, (t - self.start) / self.span)
        }

        #[inline(always)]
        fn eval_unit(&self, t: f32) -> [f32; 4] {
            mix(self.color, self.delta, t)
        }
    }

    pub(crate) trait Eval {
        fn sample(&mut self, t: f32) -> [f32; 4];
    }

    pub(crate) struct Step {
        at: f32,
        before: [f32; 4],
        after: [f32; 4],
    }

    impl Eval for Step {
        #[inline(always)]
        fn sample(&mut self, t: f32) -> [f32; 4] {
            if self.at <= t {
                self.after
            } else {
                self.before
            }
        }
    }

    pub(crate) struct Unit {
        first: [f32; 4],
        last: [f32; 4],
        segment: Segment,
    }

    impl Eval for Unit {
        #[inline(always)]
        fn sample(&mut self, t: f32) -> [f32; 4] {
            if (0. ..1.).contains(&t) {
                self.segment.eval_unit(t)
            } else if 0. <= t {
                self.last
            } else {
                self.first
            }
        }
    }

    pub(crate) struct Single {
        first: [f32; 4],
        last: [f32; 4],
        segment: Segment,
    }

    impl Eval for Single {
        #[inline(always)]
        fn sample(&mut self, t: f32) -> [f32; 4] {
            if (self.segment.start..self.segment.end).contains(&t) {
                self.segment.eval(t)
            } else if self.segment.start <= t {
                self.last
            } else {
                self.first
            }
        }
    }

    pub(crate) struct Many {
        first_loc: f32,
        last_loc: f32,
        first: [f32; 4],
        last: [f32; 4],
        segments: Vec<Segment>,
        index: usize,
    }

    impl Many {
        #[cold]
        #[inline(never)]
        fn locate(&mut self, t: f32) -> [f32; 4] {
            if self.first_loc <= t {
                if self.last_loc <= t {
                    self.index = self.segments.len() - 1;
                    return self.last;
                }
                let cur = &self.segments[self.index];
                let next = if t >= cur.end {
                    let right = self.index + 1;
                    if t < self.segments[right].end {
                        right
                    } else {
                        let tail = &self.segments[right + 1..];
                        right + 1 + tail.partition_point(|s| s.end <= t)
                    }
                } else {
                    let left = self.index - 1;
                    if self.segments[left].start <= t {
                        left
                    } else {
                        self.segments[..left].partition_point(|s| s.end <= t)
                    }
                };
                self.index = next;
                self.segments[next].eval(t)
            } else {
                self.index = 0;
                self.first
            }
        }
    }

    impl Eval for Many {
        #[inline(always)]
        fn sample(&mut self, t: f32) -> [f32; 4] {
            let seg = &self.segments[self.index];
            if (seg.start..seg.end).contains(&t) {
                seg.eval(t)
            } else if t >= seg.end && self.index + 1 == self.segments.len() {
                self.last
            } else if t < seg.start && self.index == 0 {
                self.first
            } else {
                self.locate(t)
            }
        }
    }

    pub(crate) enum Sampler {
        Constant([f32; 4]),
        Step(Step),
        Unit(Unit),
        Single(Single),
        Many(Many),
    }

    #[derive(Default)]
    pub(crate) struct SamplerBuilder {
        first: Option<Stop>,
        prev: Option<Stop>,
        all_same: bool,
        single: Option<Segment>,
        many: Vec<Segment>,
    }

    impl SamplerBuilder {
        pub(crate) fn push(&mut self, stop: Stop) {
            let Some(first) = self.first else {
                self.first = Some(stop);
                self.prev = Some(stop);
                self.all_same = true;
                return;
            };
            if stop.color != first.color {
                self.all_same = false;
            }
            if let Some(prev) = self.prev
                && stop.location > prev.location
            {
                let seg = Segment::new(prev, stop);
                if !self.many.is_empty() {
                    self.many.push(seg);
                } else if let Some(first_seg) = self.single.take() {
                    self.many.push(first_seg);
                    self.many.push(seg);
                } else {
                    self.single = Some(seg);
                }
            }
            self.prev = Some(stop);
        }

        pub(crate) fn finish(self) -> Option<Sampler> {
            let first = self.first?;
            let prev = self.prev?;
            if self.all_same {
                return Some(Sampler::Constant(first.color));
            }
            if !self.many.is_empty() {
                return Some(Sampler::Many(Many {
                    first_loc: first.location,
                    last_loc: prev.location,
                    first: first.color,
                    last: prev.color,
                    segments: self.many,
                    index: 0,
                }));
            }
            if let Some(segment) = self.single {
                return Some(if segment.start == 0. && segment.end == 1. {
                    Sampler::Unit(Unit {
                        first: first.color,
                        last: prev.color,
                        segment,
                    })
                } else {
                    Sampler::Single(Single {
                        first: first.color,
                        last: prev.color,
                        segment,
                    })
                });
            }
            Some(Sampler::Step(Step {
                at: first.location,
                before: first.color,
                after: prev.color,
            }))
        }
    }
}

#[cfg(any(test, all(target_os = "macos", has_effects)))]
pub(crate) use sampler::{Eval, Sampler, SamplerBuilder};

#[cfg(test)]
pub(crate) fn reference_interpolate(stops: &[Stop], t: f32) -> [f32; 4] {
    let upper = stops.partition_point(|s| s.location <= t);
    let lo = &stops[upper.saturating_sub(1)];
    let hi = &stops[upper.min(stops.len() - 1)];
    let f = if hi.location > lo.location {
        (t - lo.location) / (hi.location - lo.location)
    } else {
        0.
    };
    std::array::from_fn(|i| lo.color[i] + f * (hi.color[i] - lo.color[i]))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn stop(location: f32, color: u32) -> Stop {
        Stop {
            location,
            color: color.to_be_bytes().map(f32::from),
        }
    }

    fn sample_with(sampler: &mut Sampler, t: f32) -> [f32; 4] {
        match sampler {
            Sampler::Constant(color) => *color,
            Sampler::Step(eval) => eval.sample(t),
            Sampler::Unit(eval) => eval.sample(t),
            Sampler::Single(eval) => eval.sample(t),
            Sampler::Many(eval) => eval.sample(t),
        }
    }

    fn assert_same_bits(a: [f32; 4], b: [f32; 4]) {
        assert_eq!(a.map(f32::to_bits), b.map(f32::to_bits));
    }

    #[test]
    fn interpolate_and_sampler_match_reference_bit_for_bit() {
        let sets: Vec<Vec<Stop>> = vec![
            vec![stop(0.3, 0xff102080)],
            vec![stop(0., 0xff3366ff), stop(1., 0x11aaeeff)],
            vec![stop(0.2, 0xff000080), stop(0.8, 0x00ff00c0)],
            vec![stop(0.5, 0xff000080), stop(0.5, 0x0000ffff)],
            vec![
                stop(0.2, 0xff0000ff),
                stop(0.2, 0x00ff0080),
                stop(0.8, 0x0000ffc0),
            ],
            vec![
                stop(0.2, 0xff0000ff),
                stop(0.5, 0x0000ff00),
                stop(0.5, 0xffffff80),
            ],
            vec![
                stop(0., 0xff2040ff),
                stop(0.15, 0xffaa00c0),
                stop(0.32, 0x40ee60ff),
                stop(0.5, 0x10a0ff80),
                stop(0.5, 0x8030ffe0),
                stop(0.68, 0xff40b0ff),
                stop(0.84, 0xffffff90),
                stop(1., 0x202020ff),
            ],
            (0..24)
                .map(|i| {
                    let loc = if i == 11 || i == 12 {
                        0.5
                    } else {
                        i as f32 / 23.
                    };
                    let clamped = loc.min(1.);
                    stop(
                        clamped,
                        ((i * 11) as u32) << 24
                            | ((255 - i * 9) as u32) << 16
                            | ((i * 7) as u32) << 8
                            | 0xc0,
                    )
                })
                .collect(),
        ];

        let mut ts = vec![
            -0.25,
            -0.0,
            0.0,
            0.2,
            0.5,
            0.8,
            1.0,
            1.25,
            f32::NAN,
            f32::NEG_INFINITY,
            f32::INFINITY,
        ];
        for i in 0..=200 {
            ts.push(-0.1 + i as f32 * 0.006);
        }
        for i in (0..=200).rev() {
            ts.push(-0.1 + i as f32 * 0.006);
        }
        for i in [0, 199, 50, 150, 100, 101, 99, 25, 175, 10, 190] {
            ts.push(-0.1 + i as f32 * 0.006);
        }

        for stops in &sets {
            let mut builder = SamplerBuilder::default();
            for &s in stops {
                builder.push(s);
            }
            let mut sampler = builder.finish().unwrap();
            for &t in &ts {
                let expected = reference_interpolate(stops, t);
                assert_same_bits(interpolate(stops, t), expected);
                assert_same_bits(sample_with(&mut sampler, t), expected);
            }
        }
    }
}
