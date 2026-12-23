import LoomCore
import LoomCoreAnimation
import LoomGeometry

extension LoomStoryRing {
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

struct StoryRingFade {
    enum Progress { case show, fadeOut, remove }

    let shows: Bool
    let animated: Bool

    var ringTarget: Float { shows ? 0 : 1 }
    var progress: Progress { shows ? .show : animated ? .fadeOut : .remove }

    func track(from: Float, to: Float) -> LoomScalarTrack? {
        guard animated, from != to else { return nil }
        return LoomScalarTrack(.opacity, .tween(Double(from), Double(to)), duration: 0.2, curve: .easeOut)
    }
}

struct StoryRingOverlay {
    static let transition = 0.3
    private(set) var model: LoomStrokeLayer?
    private var started = 0.0
    private var change: (time: Double, track: LoomScalarTrack)?

    static func unsupported<Color>(_ next: LoomStrokeLayer, bounds: LoomRect, scale: CGFloat, paint: LoomLinearGradient<[Color]>) -> String? {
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

    mutating func apply(_ next: LoomStrokeLayer, at now: Double, animated: Bool, failed: Bool) {
        if model == nil || next.replicas != model?.replicas || failed {
            started = now
            change = nil
        } else if let old = model, next.end != old.end {
            let from = end(at: now, default: old.end)
            change = animated ? (now, LoomScalarTrack(.strokeEnd, .tween(from, next.end), duration: Self.transition, curve: .easeInOut)) : nil
        }
        model = next
    }

    func end(at time: Double, default value: Double) -> Double {
        guard let change else { return value }
        return change.track.sample(elapsed: time - change.time) ?? value
    }

    func elapsed(at time: Double) -> Double { time - started }
}
