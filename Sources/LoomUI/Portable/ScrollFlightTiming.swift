import Foundation
import LoomCore

enum LoomScrollFlightTiming {
    static let minSpringDuration: Double = 0.05
    static let counterKeyPruneThreshold = 32
    static let glidePinHoldDuration: TimeInterval = 3600

    struct CriticalSpring: Equatable {
        let mass: CGFloat
        let stiffness: CGFloat
        let damping: CGFloat
        let initialVelocity: CGFloat
    }

    struct GlideKeyframes: Equatable {
        let span: TimeInterval
        let offsets: [CGFloat]
        let keyTimes: [Double]
    }

    static func pinTrack(from: CGFloat, begin: TimeInterval, end: TimeInterval, progress: (TimeInterval) -> Double) -> (times: [TimeInterval], offsets: [CGFloat]) {
        let span = end - begin
        let steps = max(1, Int((span * 120).rounded(.up)))
        let times = (0 ... steps).map { begin + span * Double($0) / Double(steps) }
        return (times, times.map { -from * CGFloat(1 - progress($0 - begin)) })
    }

    static func criticalSpring(duration: Double, settle: Double = LoomLayerScrolling.scrollSettle) -> CriticalSpring {
        let w = settle / max(minSpringDuration, duration)
        return CriticalSpring(mass: 1, stiffness: CGFloat(w * w), damping: CGFloat(2 * w), initialVelocity: 0)
    }

    static func glideKeyframes(_ track: LoomGlideTrack, hold: TimeInterval = LoomGlidePlan.hold) -> GlideKeyframes? {
        guard let first = track.times.first, let last = track.times.last else { return nil }
        let span = max(last - first, 0) + hold
        let offsets = track.offsets.map { -$0 - track.position }
        let keyTimes = track.times.map { ($0 - first) / span } + [1]
        return GlideKeyframes(span: span, offsets: offsets, keyTimes: keyTimes)
    }

    static func trackingBlendFrom(moved: CGFloat, existing: LoomTrackingBlend?, at start: TimeInterval) -> CGFloat {
        moved + (existing?.remaining(at: start) ?? 0)
    }

    static func shouldPruneCounterKeys(count: Int) -> Bool {
        count > counterKeyPruneThreshold
    }

    static func revealDisplacement(from p0: CGFloat, target: CGFloat, scale: CGFloat) -> CGFloat {
        let s = max(1, scale)
        return (p0 * s).rounded() / s - (-target * s).rounded() / s
    }
}
