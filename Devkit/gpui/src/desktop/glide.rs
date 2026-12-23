use std::collections::VecDeque;

const FRICTION: f64 = 2.;
const WINDOW: f64 = 0.1;
const REST: f64 = 0.05;
const SLOWEST_START: f64 = 50.;
const SLOWEST: f64 = 20.;

#[derive(Default)]
pub struct Glide {
    samples: VecDeque<(f64, f64, f64)>,
    motion: Option<Motion>,
}

#[derive(Clone, Copy)]
struct Motion {
    velocity: (f64, f64),
    start: f64,
    travelled: f64,
}

impl Glide {
    pub fn track(&mut self, dx: f32, dy: f32, now: f64) {
        self.motion = None;
        if self.samples.back().is_some_and(|last| now - last.0 > WINDOW) {
            self.samples.clear();
        }
        self.samples.push_back((now, dx.into(), dy.into()));
        while self.samples.front().is_some_and(|first| now - first.0 > WINDOW) {
            self.samples.pop_front();
        }
    }

    pub fn lift(&mut self, now: f64) -> bool {
        let samples = std::mem::take(&mut self.samples);
        let (Some(first), Some(last)) = (samples.front(), samples.back()) else { return false };
        let elapsed = last.0 - first.0;
        if elapsed <= 0. || now - last.0 > REST {
            return false;
        }
        let (x, y) = samples.iter().skip(1).fold((0., 0.), |sum, s| (sum.0 + s.1, sum.1 + s.2));
        let velocity = (x / elapsed, y / elapsed);
        if velocity.0.hypot(velocity.1) < SLOWEST_START {
            return false;
        }
        self.motion = Some(Motion { velocity, start: now, travelled: 0. });
        true
    }

    pub fn step(&mut self, now: f64) -> Option<(f32, f32)> {
        let motion = self.motion.as_mut()?;
        let decay = (-FRICTION * (now - motion.start).max(0.)).exp();
        let travelled = (1. - decay) / FRICTION;
        let moved = travelled - motion.travelled;
        motion.travelled = travelled;
        let (x, y) = motion.velocity;
        if x.hypot(y) * decay < SLOWEST {
            self.motion = None;
        }
        Some(((x * moved) as f32, (y * moved) as f32))
    }

    pub fn is_moving(&self) -> bool {
        self.motion.is_some()
    }

    pub fn stop(&mut self) {
        *self = Self::default();
    }
}

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub enum Momentum {
    #[default]
    Fingers,
    Waits(f64),
    Moves(f64),
    Dropped(f64),
}

impl Momentum {
    const GAP: f64 = 0.25;

    pub fn lifted(taken: bool, time: f64) -> Self {
        if taken { Self::Dropped(time) } else { Self::Waits(time) }
    }

    pub fn continues(self, time: f64) -> bool {
        match self {
            Self::Fingers => false,
            Self::Waits(last) | Self::Moves(last) | Self::Dropped(last) => (0. ..=Self::GAP).contains(&(time - last)),
        }
    }

    pub fn next(self, is_zero: bool, time: f64, step: impl FnOnce() -> bool) -> Self {
        match self {
            Self::Fingers => self,
            Self::Dropped(_) => Self::Dropped(time),
            Self::Waits(_) if is_zero => Self::Waits(time),
            Self::Waits(_) | Self::Moves(_) => {
                if step() && !is_zero { Self::Moves(time) } else { Self::Dropped(time) }
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn flicked(rate: f64) -> Glide {
        let mut glide = Glide::default();
        for i in 0..10 {
            glide.track(0., (-1200. / rate) as f32, f64::from(i) / rate);
        }
        assert!(glide.lift(9. / rate + 0.005));
        glide
    }

    fn distance(glide: &mut Glide, from: f64, rate: f64) -> f64 {
        let mut total = 0.;
        for i in 1..10_000 {
            let Some((_, y)) = glide.step(from + f64::from(i) / rate) else { return total };
            total += f64::from(y);
        }
        panic!("never came to rest");
    }

    #[test]
    fn glides_from_the_speed_of_the_fingers_at_any_frame_rate() {
        for rate in [60., 144.] {
            let total = distance(&mut flicked(125.), 9. / 125. + 0.005, rate);
            assert!((total + 1200. / FRICTION).abs() < 12., "{total}");
        }
    }

    #[test]
    fn fingers_that_rest_before_lifting_do_not_glide() {
        let mut glide = Glide::default();
        for i in 0..10 {
            glide.track(0., -10., f64::from(i) / 100.);
        }
        assert!(!glide.lift(0.3));
        assert_eq!(glide.step(0.31), None);
    }

    #[test]
    fn a_slow_or_single_movement_does_not_glide() {
        let mut glide = Glide::default();
        glide.track(0., -40., 0.);
        assert!(!glide.lift(0.01));
        for i in 0..10 {
            glide.track(0., -0.2, 1. + f64::from(i) / 100.);
        }
        assert!(!glide.lift(1.1));
    }

    #[test]
    fn touching_again_stops_the_glide() {
        let mut glide = flicked(125.);
        assert!(glide.step(0.1).is_some());
        glide.track(0., 1., 0.12);
        assert_eq!(glide.step(0.13), None);
        let mut glide = flicked(125.);
        glide.stop();
        assert_eq!(glide.step(0.1), None);
    }

    #[test]
    fn a_second_axis_that_stops_later_keeps_the_glide() {
        let mut glide = flicked(125.);
        assert!(!glide.lift(0.09));
        assert!(glide.is_moving());
        assert!(glide.step(0.1).is_some());
    }
}
