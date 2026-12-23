import Foundation
import LoomGeometry

public struct OverlayEffectPlan: Equatable {
    public struct Flight: Equatable {
        public let from: CGPoint
        public let to: CGPoint
        public let elevation: CGFloat
        public let scale: Double
    }

    public let frame: CGRect
    public let duration: Double
    public let flight: Flight?

    private init?(size: CGSize, center: CGPoint, duration: Double, flight: Flight? = nil) {
        guard size.width > 0, size.height > 0 else { return nil }
        frame = CGRect(x: center.x - size.width / 2, y: center.y - size.height / 2, width: size.width, height: size.height)
        self.duration = duration
        self.flight = flight
    }

    public static func play(at target: CGRect, _ options: LoomOverlayOptions, rightToLeft: Bool) -> OverlayEffectPlan? {
        OverlayEffectPlan(size: options.size(fallback: target.size), center: options.center(in: target, rightToLeft: rightToLeft), duration: options.duration(fallback: 3))
    }

    public static func fly(from start: CGRect, to target: CGRect, _ options: LoomOverlayOptions) -> OverlayEffectPlan? {
        let duration = options.duration(fallback: 0.2), end = CGPoint(x: target.midX, y: target.midY)
        guard duration > 0 else { return nil }
        return OverlayEffectPlan(size: options.size(fallback: target.size), center: end, duration: duration,
                                 flight: Flight(from: CGPoint(x: start.midX, y: start.midY), to: end, elevation: options.elevation, scale: options.scale))
    }

    public static func limit(for trust: LoomTrust) -> Int { trust == .app ? 64 : 8 }

    public func frame(at elapsed: Double) -> CGRect {
        guard let flight, duration > 0 else { return frame }
        let progress = min(1, max(0, elapsed / duration)), path = LoomParabola.points(from: flight.from, to: flight.to, elevation: flight.elevation)
        let place = progress * Double(path.count - 1), leg = min(path.count - 2, Int(place)), along = CGFloat(place - Double(leg))
        let center = CGPoint(x: path[leg].x + (path[leg + 1].x - path[leg].x) * along, y: path[leg].y + (path[leg + 1].y - path[leg].y) * along)
        let scale = CGFloat(1 + (flight.scale - 1) * (1 - abs(progress * 2 - 1)))
        let size = CGSize(width: frame.width * scale, height: frame.height * scale)
        return CGRect(x: center.x - size.width / 2, y: center.y - size.height / 2, width: size.width, height: size.height)
    }
}
