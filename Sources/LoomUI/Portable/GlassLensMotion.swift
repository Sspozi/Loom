import Foundation
import LoomCore

enum GlassLensMotion {
    static func startTime(receipt: Double, replaying: Bool, grid: MetalGlassSegmentedLens.FrameGrid?, timerTime: @autoclosure () -> Double?) -> Double? {
        if replaying { return receipt }
        guard let grid else { return timerTime() }
        let target = grid.target(after: receipt, frames: 0)
        return grid.delivered(target) ? target : nil
    }

    static func spring(centerDelta: Double, from: Double, to: Double) -> MetalGlassSpring {
        if abs(centerDelta) > 1 { return .move }
        if to > from { return .lift }
        if to < from { return .drop }
        return .move
    }

    struct Springs {
        let position: MetalGlassSpring
        let size: MetalGlassSpring
        let optics: MetalGlassSpring
    }

    static let tabHold = 0.22

    static func tab(from: Double, to: Double) -> Springs {
        let lift = MetalGlassSpring(response: 0.25, dampingFraction: 1)
        return Springs(position: from > 0 && to > 0 ? MetalGlassSpring(response: 0.29, dampingFraction: 0.77) : MetalGlassSpring(response: 0.4, dampingFraction: 0.85),
                       size: lift, optics: to < from ? MetalGlassSpring(response: 0.4, dampingFraction: 1) : lift)
    }
}

struct GlassLensFlex {
    private struct Limits {
        let width: ClosedRange<Double>
        let height: ClosedRange<Double>
        let acceleration: Double
        let spring: MetalGlassSpring

        init(_ size: CGSize) {
            let width = max(1, Double(size.width)), height = max(1, Double(size.height))
            let part = min(1, max(0, (min(width, height) - 37) / 33))
            func mix(_ small: Double, _ large: Double) -> Double { small + (large - small) * part }
            let points = mix(10, 100), low = mix(0.9, 0.75), high = mix(1.1, 1.15)
            func range(_ side: Double) -> ClosedRange<Double> { max(low, (side - points) / side)...min(high, (side + points) / side) }
            self.width = range(width)
            self.height = range(height)
            acceleration = mix(2000, 2500)
            spring = MetalGlassSpring(response: mix(0.444, 0.5), dampingFraction: mix(0.56, 0.9))
        }
    }

    private struct Tracker {
        static let gap = 0.05
        static let share = 0.3
        private var last: (time: Double, position: Double)?
        private(set) var velocity: Double?
        private(set) var acceleration: Double?

        private func blend(_ value: Double, into average: Double?) -> Double { average.map { $0 + (value - $0) * Self.share } ?? value }

        mutating func add(_ position: Double, at time: Double) -> Bool {
            if let last, time - last.time > Self.gap { self = Tracker() }
            guard let last else {
                self.last = (time, position)
                return true
            }
            let elapsed = time - last.time
            guard elapsed >= 0.0001 else { return false }
            let shown = blend(position, into: last.position), speed = blend((shown - last.position) / elapsed, into: velocity)
            acceleration = blend((abs(speed) - abs(velocity ?? 0)) / elapsed, into: acceleration)
            velocity = speed
            self.last = (time, shown)
            return true
        }
    }

    private var tracker = Tracker()
    private var width = MetalGlassSpringValue(1)
    private var height = MetalGlassSpringValue(1)
    private var drift = MetalGlassSpringValue(0)
    private var isActive = false
    private var shown = 0.0

    static func soft(_ value: Double, in range: ClosedRange<Double>) -> Double {
        let room = (range.upperBound - range.lowerBound) / 3
        let edge = min(range.upperBound, max(range.lowerBound, value))
        return room > 0 ? edge + room * tanh(0.55 * (value - edge) / room) : edge
    }

    func isSettled(at time: Double) -> Bool {
        !isActive || abs(tracker.acceleration ?? 0) < 2 && [width, height, drift].allSatisfy { $0.isSettled(at: time) }
    }

    mutating func reset() { self = GlassLensFlex() }

    mutating func follow(_ center: Double, from start: Double, size: CGSize, lifted: Bool, at time: Double, period: Double) {
        if !lifted, isSettled(at: time) { reset() }
        if !isActive {
            guard lifted else { return }
            isActive = true
            shown = center
            _ = tracker.add(start, at: time - min(period, Tracker.gap))
        }
        guard tracker.add(shown, at: time) else { return }
        shown = center
        let limits = Limits(size), push = (tracker.acceleration ?? 0) / limits.acceleration
        let wide = Self.soft(1 + (limits.width.upperBound - 1) * push, in: limits.width)
        let tall = Self.soft(1 + (limits.height.lowerBound - 1) * push, in: limits.height)
        width.retarget(wide, spring: limits.spring, at: time)
        height.retarget(tall, spring: limits.spring, at: time)
        drift.retarget((1 - wide) / 2 * Double(size.width) * ((tracker.velocity ?? 0) < 0 ? -1 : 1), spring: limits.spring, at: time)
    }

    func apply(to frame: CGRect, at time: Double) -> CGRect {
        guard !isSettled(at: time) else { return frame }
        let scale = width.value(at: time), w = Double(frame.width) * scale, h = Double(frame.height) * height.value(at: time)
        return CGRect(x: Double(frame.midX) + drift.value(at: time) * scale - w / 2, y: Double(frame.midY) - h / 2, width: w, height: h)
    }
}

struct LoomGlassLensSprings {
    private var x = MetalGlassSpringValue(0)
    private var y = MetalGlassSpringValue(0)
    private var width = MetalGlassSpringValue(0)
    private var height = MetalGlassSpringValue(0)
    private var progress = MetalGlassSpringValue(0)
    private var optics = MetalGlassSpringValue(0)
    private var lifted = -Double.infinity
    var followsTabs = false
    private var queued: [(receipt: Double, frame: CGRect, progress: Double)] = []
    private(set) var isPlaced = false

    mutating func place(_ frame: CGRect, progress: Double) {
        x = MetalGlassSpringValue(anchor(frame).x)
        y = MetalGlassSpringValue(anchor(frame).y)
        width = MetalGlassSpringValue(Double(frame.width))
        height = MetalGlassSpringValue(Double(frame.height))
        self.progress = MetalGlassSpringValue(progress)
        optics = MetalGlassSpringValue(progress)
        queued = []
        isPlaced = true
    }

    mutating func move(to frame: CGRect, progress: Double, receipt: Double) {
        let last = queued.last?.progress ?? self.progress.target
        if progress > last { lifted = receipt }
        queued.append((followsTabs && progress < last ? max(receipt, lifted + GlassLensMotion.tabHold) : receipt, frame, progress))
    }

    mutating func startQueued(replaying: Bool, grid: @autoclosure () -> MetalGlassSegmentedLens.FrameGrid?, timerTime: @autoclosure () -> Double?) {
        while let next = queued.first,
              let start = GlassLensMotion.startTime(receipt: next.receipt, replaying: replaying, grid: grid(), timerTime: timerTime()) {
            queued.removeFirst()
            retarget(next.frame, progress: next.progress, at: start)
        }
    }

    private mutating func retarget(_ frame: CGRect, progress goal: Double, at time: Double) {
        let quantum = MetalGlassPress.clockStep
        let springs: GlassLensMotion.Springs
        if followsTabs {
            springs = GlassLensMotion.tab(from: progress.target, to: goal)
        } else {
            let center = x.value(at: time) + width.value(at: time) / 2
            let one = GlassLensMotion.spring(centerDelta: center - (Double(frame.minX) + Double(frame.width) / 2), from: progress.target, to: goal)
            springs = GlassLensMotion.Springs(position: one, size: one, optics: one)
        }
        x.retarget(anchor(frame).x, spring: springs.position, at: time, quantum: quantum)
        y.retarget(anchor(frame).y, spring: springs.position, at: time, quantum: quantum)
        width.retarget(Double(frame.width), spring: springs.size, at: time, quantum: quantum)
        height.retarget(Double(frame.height), spring: springs.size, at: time, quantum: quantum)
        progress.retarget(goal, spring: springs.size, at: time, quantum: quantum)
        optics.retarget(goal, spring: springs.optics, at: time, quantum: quantum)
    }

    func frame(at time: Double, grid: MetalGlassSegmentedLens.FrameGrid?) -> CGRect {
        let w = max(0, value(width, at: time, grid: grid)), h = max(0, value(height, at: time, grid: grid))
        let part: Double = followsTabs ? 0.5 : 0
        return CGRect(x: value(x, at: time, grid: grid) - w * part, y: value(y, at: time, grid: grid) - h * part, width: w, height: h)
    }

    var goal: CGRect {
        let part: Double = followsTabs ? 0.5 : 0
        return CGRect(x: x.target - width.target * part, y: y.target - height.target * part, width: width.target, height: height.target)
    }

    private func anchor(_ frame: CGRect) -> (x: Double, y: Double) {
        followsTabs ? (Double(frame.midX), Double(frame.midY)) : (Double(frame.minX), Double(frame.minY))
    }

    func progress(at time: Double, grid: MetalGlassSegmentedLens.FrameGrid?) -> Double {
        min(1, max(0, value(progress, at: time, grid: grid)))
    }

    func optics(at time: Double, grid: MetalGlassSegmentedLens.FrameGrid?) -> Double {
        min(1, max(0, value(optics, at: time, grid: grid)))
    }

    private func value(_ spring: MetalGlassSpringValue, at time: Double, grid: MetalGlassSegmentedLens.FrameGrid?) -> Double {
        spring.value(at: time, steps: spring.quantum > 0 ? grid?.linkSteps(from: spring.startTime, to: time, rate: 300) : nil)
    }

    func isSettled(at time: Double) -> Bool {
        queued.isEmpty && [x, y, width, height, progress, optics].allSatisfy { $0.isSettled(at: time) }
    }

    mutating func remove() {
        queued = []
        isPlaced = false
    }
}
