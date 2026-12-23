import Foundation
import LoomCoreAnimation
import LoomGeometry

public extension LoomStoryRing {
    func animatesUpload(from previous: Self?, animated: Bool, reduceMotion: @autoclosure () -> Bool) -> Bool {
        animated && previous?.upload != nil && upload != nil && previous?.upload != upload && !reduceMotion()
    }

    func progressMask(diameter: CGFloat) -> (mask: LoomStrokeLayer, rotation: LoomScalarTrack, trim: LoomScalarTrack?) {
        let frame = LoomRect(x: 0, y: 0, width: diameter, height: diameter)
        let inset = lineWidth * 0.5
        let stroke = LoomEllipseStroke(rect: frame.insetBy(dx: inset, dy: inset), width: progressWidth)
        let loading = upload == nil
        let mask = LoomStrokeLayer(bounds: frame, stroke: stroke, end: progressValue.map(Double.init) ?? LoomStoryRingMotion.dashLength,
                                   replicas: loading ? LoomStoryRingMotion.copies : nil)
        return (mask, loading ? LoomStoryRingMotion.sweep : LoomStoryRingMotion.spin, loading ? LoomStoryRingMotion.trim : nil)
    }
}

public struct StoryRingFade: Equatable, Sendable {
    public enum Progress: Equatable, Sendable { case show, fadeOut, remove }

    public static let duration = 0.2
    public static let curve = LoomCurve(kind: .timing("easeOut"), duration: duration, delay: 0)

    public let shows: Bool
    public let animated: Bool

    public init(shows: Bool, animated: Bool) {
        self.shows = shows
        self.animated = animated
    }

    public var ringTarget: Float { shows ? 0 : 1 }
    public var overlayTarget: Double { shows ? 1 : 0 }
    public var progress: Progress { shows ? .show : animated ? .fadeOut : .remove }

    public func track(from: Float, to: Float) -> LoomScalarTrack? {
        guard animated, from != to else { return nil }
        return LoomScalarTrack(.opacity, .tween(Double(from), Double(to)), duration: Self.duration, curve: .easeOut)
    }
}

public struct StoryRingOverlay {
    public static let transition = 0.3
    public private(set) var model: LoomStrokeLayer?
    private var started = 0.0
    private var change: (time: Double, track: LoomScalarTrack)?

    public init() {}

    public static func unsupported<Color>(_ next: LoomStrokeLayer, bounds: LoomRect, scale: CGFloat, paint: LoomLinearGradient<[Color]>) -> String? {
        let side = (bounds.width * scale).rounded()
        let rect = next.stroke.rect
        guard (1...1024).contains(side), bounds.width == bounds.height, rect.size.width > 0,
              rect.width == rect.height, rect.midX == bounds.midX, rect.midY == bounds.midY,
              next.stroke.width >= 0, next.stroke.width <= bounds.width else {
            return "circular stroke outside 1...1024 pixels"
        }
        guard paint.start == .zero, paint.end == .init(x: 0, y: 1), paint.colors.count == 2 else {
            return "expected a vertical two-stop gradient, got \(paint.colors.count) stops"
        }
        return nil
    }

    public mutating func reset() {
        model = nil
        started = 0
        change = nil
    }

    public mutating func apply(_ next: LoomStrokeLayer, at now: Double, animated: Bool, failed: Bool) {
        if model == nil || next.replicas != model?.replicas || failed {
            started = now
            change = nil
        } else if let old = model, next.end != old.end {
            let from = end(at: now, default: old.end)
            change = animated ? (now, LoomScalarTrack(.strokeEnd, .tween(from, next.end), duration: Self.transition, curve: .easeInOut)) : nil
        }
        model = next
    }

    public func end(at time: Double, default value: Double) -> Double {
        guard let change else { return value }
        return change.track.sample(elapsed: time - change.time) ?? value
    }

    public func elapsed(at time: Double) -> Double { time - started }
}
