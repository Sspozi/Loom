import Foundation
import LoomCore
@_exported import enum LoomCore.LoomGlideFollow
@_exported import struct LoomCore.LoomRowMotionPlan
@_exported import struct LoomCore.LoomRowMotionPolicy
@_exported import enum LoomCore.LoomRowMotionRuntimePlan

public enum LoomScrollElasticity { case automatic, none }

public enum LoomLayerScrolling {
    static let unboundedEdge: CGFloat = 1e8
    static let lineScroll: CGFloat = 24
    static let stripLineScroll: CGFloat = 12
    static let liveEndDelay: Double = 0.05
    static let scrollSettle = LoomScrollNavigationPlan.settle
    static let logsMomentum = ProcessInfo.processInfo.environment["LOOM_MOMENTUM_LOG"] == "1"
    public static var glideLookahead: CGFloat = 0.25
    static var projectionInterval: TimeInterval { max(1.0 / 60, glideLookahead.isFinite ? glideLookahead : 0.25) }
    static let glideRampStart: Double = 0.1
    static let glideRampStep: Double = 0.1

    @_spi(LoomTools) public static func wheelDistance(_ event: LoomInputEvent, strip: Element? = nil) -> CGFloat {
        var delta = event.scrollingDeltaY
        if let strip, strip.style.stripWheel || strip.style.pager || delta == 0 { delta = event.scrollingDeltaX }
        return -(event.hasPreciseScrollingDeltas ? delta : delta * (strip == nil ? lineScroll : stripLineScroll))
    }
}

extension Element {
    var overscrollY: CGFloat {
        let y = scrollOffset.y
        if y < 0 { return y }
        let maxY = maxScrollOffset
        return y > maxY ? y - maxY : 0
    }

    var pageDistance: CGFloat {
        max(1, frame.height - contentInsetTop - contentInsetBottom - 24)
    }

    func scrollOffset(turning page: LoomScrollPage) -> CGFloat? {
        guard page.isHorizontal == (kind == .hscroll) else { return nil }
        if page.isHorizontal {
            let distance = max(1, frame.width - 24)
            return scrollOffset.x + (page == .left ? -distance : distance)
        }
        return scrollOffset.y + (page == .up ? -pageDistance : pageDistance)
    }
}

enum LoomScrollPage {
    case left, right, up, down

    var isHorizontal: Bool { self == .left || self == .right }
}

struct LoomGlideFrames: Equatable {
    static let fallbackPeriod: TimeInterval = 1.0 / 60

    let phase: TimeInterval
    let period: TimeInterval

    init(phase: TimeInterval, period: TimeInterval) {
        self.phase = phase
        self.period = period.isFinite && period > 0 ? period : Self.fallbackPeriod
    }

    func frame(_ index: Double) -> TimeInterval {
        phase + index * period
    }

    func nearestIndex(to t: TimeInterval) -> Double {
        ((t - phase) / period).rounded()
    }
}

struct LoomGlidePlan {
    static let hold: TimeInterval = 1.0 / 240
    static let replayFramePeriod: TimeInterval = 1.0 / 120

    let anchorTime: TimeInterval
    let maxY: CGFloat
    let clipHeight: CGFloat
    let bounceTop: Bool
    let bounceBottom: Bool
    let scale: CGFloat
    let frames: LoomGlideFrames
    let momentum: LoomScrollMomentum
    let finish: TimeInterval
    let rest: CGFloat
    let bounceTime: TimeInterval?
    private let lower: Double?
    private let upper: Double?

    init(at time: TimeInterval, from anchor: CGFloat, velocity v: CGFloat, maxY: CGFloat, clipHeight: CGFloat, bounceTop: Bool, bounceBottom: Bool, scale: CGFloat, frames: LoomGlideFrames? = nil) {
        let scale = max(1, scale)
        let geometry = Self.geometry(maxY: maxY, clipHeight: clipHeight, bounceTop: bounceTop, bounceBottom: bounceBottom)
        let momentum = LoomScrollMomentum(
            initialOrigin: Double(anchor),
            velocity: Double(v),
            documentHeight: geometry.documentHeight,
            clipHeight: geometry.clipHeight,
            constrainedMinOrigin: geometry.constrainedClipOriginY,
            documentOrigin: geometry.documentOriginY,
            tolerance: Double(1 / scale),
            roundsToPoints: true
        )
        self.init(at: time, momentum: momentum, maxY: maxY, clipHeight: clipHeight, bounceTop: bounceTop, bounceBottom: bounceBottom, scale: scale,
                  frames: frames ?? LoomGlideFrames(phase: time, period: Self.replayFramePeriod))
    }

    private init(at time: TimeInterval, momentum: LoomScrollMomentum, maxY: CGFloat, clipHeight: CGFloat, bounceTop: Bool, bounceBottom: Bool, scale: CGFloat, frames: LoomGlideFrames) {
        anchorTime = time
        self.maxY = maxY
        self.clipHeight = clipHeight
        self.bounceTop = bounceTop
        self.bounceBottom = bounceBottom
        self.scale = scale
        self.frames = frames
        self.momentum = momentum
        let high = Double(max(0, maxY))
        lower = bounceTop ? nil : 0
        upper = bounceBottom ? nil : high
        var duration = momentum.durationUntilStop
        if let hit = Self.stiffEdgeHit(momentum, lower: lower, upper: upper) { duration = min(duration, hit) }
        finish = time + duration
        let edge = min(max(momentum.destinationOrigin, lower ?? -.infinity), upper ?? .infinity)
        rest = min(max(CGFloat(edge), 0), CGFloat(high))
        bounceTime = momentum.durationUntilRubberBand >= 0 ? time + momentum.durationUntilRubberBand : nil
    }

    private static func geometry(maxY: CGFloat, clipHeight: CGFloat, bounceTop: Bool, bounceBottom: Bool) -> ScrollRubberBandModel.Geometry {
        let far = Double(LoomLayerScrolling.unboundedEdge)
        let high = Double(max(0, maxY))
        return ScrollRubberBandModel.Geometry(
            minimumOffset: bounceTop ? 0 : -far,
            maximumOffset: bounceBottom ? high : high + far,
            clipHeight: Double(clipHeight)
        )
    }

    private static func stiffEdgeHit(_ momentum: LoomScrollMomentum, lower: Double?, upper: Double?) -> Double? {
        let origin = momentum.initialOrigin
        let destination = momentum.destinationOrigin
        let edge: Double
        if let upper, destination > upper {
            edge = upper
        } else if let lower, destination < lower {
            edge = lower
        } else {
            return nil
        }
        let direction: Double = destination >= origin ? 1 : -1
        let distance = (edge - origin) * direction
        guard distance > 0 else { return 0 }
        let displacement = momentum.freeFlightDisplacement
        guard displacement > distance else { return momentum.freeFlightDuration }
        let remaining = (displacement - max(distance - 0.5, 0)) / momentum.momentumConstant
        return momentum.freeFlightDuration - pow(remaining, 0.25)
    }

    var anchor: CGFloat { CGFloat(momentum.initialOrigin) }

    func translated(by moved: CGFloat, maxY newMaxY: CGFloat) -> LoomGlidePlan {
        let geometry = Self.geometry(maxY: newMaxY, clipHeight: clipHeight, bounceTop: bounceTop, bounceBottom: bounceBottom)
        let resynchronized = LoomScrollMomentum(
            initialOrigin: momentum.initialOrigin + Double(moved),
            velocity: momentum.initialVelocity,
            documentHeight: geometry.documentHeight,
            clipHeight: geometry.clipHeight,
            constrainedMinOrigin: geometry.constrainedClipOriginY,
            documentOrigin: geometry.documentOriginY,
            tolerance: momentum.tolerance,
            decelerationRate: momentum.decelerationRate,
            roundsToPoints: momentum.roundsToPoints
        )
        return LoomGlidePlan(at: anchorTime, momentum: resynchronized, maxY: newMaxY, clipHeight: clipHeight, bounceTop: bounceTop, bounceBottom: bounceBottom, scale: scale, frames: frames)
    }

    func isBouncing(at t: TimeInterval) -> Bool {
        guard let bounceTime else { return false }
        return t >= bounceTime
    }

    func momentumEndSampleTime(at time: TimeInterval) -> TimeInterval {
        let index = frames.nearestIndex(to: time)
        let nearest = frames.frame(index)
        let target = nearest < time ? frames.frame(index + 1) : nearest
        return isBouncing(at: target) ? time : target
    }

    func speed(at t: TimeInterval) -> CGFloat {
        guard t < finish else { return 0 }
        return CGFloat(abs(momentum.speed(at: max(0, t - anchorTime))))
    }

    func offset(at t: TimeInterval) -> CGFloat {
        if t >= finish { return rest }
        var position = momentum.position(at: max(0, t - anchorTime))
        if let lower, position < lower { position = lower }
        if let upper, position > upper { position = upper }
        return CGFloat(position)
    }

    func samples(from start: TimeInterval, until limit: TimeInterval? = nil) -> (times: [TimeInterval], offsets: [CGFloat]) {
        let done = max(min(finish, limit ?? finish), start)
        let half = frames.period / 2
        var index = frames.nearestIndex(to: start)
        var value = offset(at: frames.frame(index))
        var times: [TimeInterval] = [start]
        var offsets: [CGFloat] = [value]
        while true {
            index += 1
            let frame = frames.frame(index)
            let key = frame - half
            guard key < done else { break }
            let y = offset(at: frame)
            guard y != value else { continue }
            value = y
            if key <= start {
                offsets[0] = y
                continue
            }
            times.append(key)
            offsets.append(y)
        }
        times.append(done)
        offsets.append(done >= finish ? rest : offset(at: frames.frame(frames.nearestIndex(to: done))))
        return (times, offsets)
    }
}

@_spi(LoomBench) public struct LoomGlidePlanProbe {
    let plan: LoomGlidePlan
    public let shifted: CGFloat

    public var phase: TimeInterval { plan.frames.phase }
    public var period: TimeInterval { plan.frames.period }
    public var anchorTime: TimeInterval { plan.anchorTime }
    public var finish: TimeInterval { plan.finish }
    public func offset(at t: TimeInterval) -> CGFloat { plan.offset(at: t) }
}

struct LoomTrackingBlend {
    let from: CGFloat
    let begin: TimeInterval
    let duration: TimeInterval

    var end: TimeInterval { begin + duration }

    func remaining(at t: TimeInterval) -> CGFloat {
        guard duration > 0 else { return 0 }
        return from * CGFloat(1 - min(max((t - begin) / duration, 0), 1))
    }
}

struct LoomGlideTrack {
    var times: [TimeInterval]
    var offsets: [CGFloat]
    var position: CGFloat
    var translation: CGFloat = 0

    func offset(at t: TimeInterval) -> CGFloat {
        guard let first = times.first, let last = offsets.last else { return -position }
        if t < first { return offsets[0] + translation }
        if t >= times[times.count - 1] { return last + translation }
        var lo = 0, hi = times.count - 1
        while hi - lo > 1 {
            let mid = (lo + hi) / 2
            if times[mid] <= t { lo = mid } else { hi = mid }
        }
        return translation + offsets[lo]
    }

    func residualPositionY(at t: TimeInterval, lead: CGFloat) -> CGFloat {
        lead - offset(at: t) - position
    }
}

final class LoomLayerGlide {
    weak var element: Element?
    var owned = false
    var settingModel = false
    var based = false
    var plan: LoomGlidePlan?
    var base: CGFloat = 0
    var lastModel: CGFloat = 0
    var lastMaxY: CGFloat = 0
    var issued = false
    var reason = "release"
    var projectsLazyRows = false
    var reachFraction: Double = 1
    var projectedUntil: TimeInterval?
    var releaseAfterImpact = false
    var issuedEnd: CGFloat?
    var now: (() -> TimeInterval)?
    private(set) var issues = 0
    private(set) var shifted: CGFloat = 0

    var wantsFrame: Bool { owned }

    func noteIssue() { issues += 1 }

    func noteShift(_ d: CGFloat) { shifted += d }

    func release() {
        owned = false
        based = false
        plan = nil
        issued = false
        issuedEnd = nil
        projectedUntil = nil
        reachFraction = 1
        releaseAfterImpact = false
        LoomTraceClock.glideActive = false
    }
}
