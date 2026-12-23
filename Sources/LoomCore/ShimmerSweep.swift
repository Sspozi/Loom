import Foundation

public struct LoomShimmerSweep: Equatable {
    public var area: CGSize
    public var origin: CGPoint
    public var band: CGFloat
    public var duration: Double
    public var isStatic: Bool
    public var vertical: Bool

    public init(area: CGSize, origin: CGPoint, band: CGFloat, duration: Double, isStatic: Bool, vertical: Bool) {
        self.area = area
        self.origin = origin
        self.band = band
        self.duration = duration
        self.isStatic = isStatic
        self.vertical = vertical
    }

    public init(_ fields: LoomRecord, size: CGSize) {
        vertical = fields["vertical"]?.isTruthy ?? false
        isStatic = fields["static"]?.isTruthy ?? false
        band = max(1, fields["band"]?.asDouble.map { CGFloat($0) } ?? (vertical ? 250 : 320))
        duration = max(0.05, fields["duration"]?.asDouble ?? (isStatic ? 0.7 : 1.5))
        if case let .list(sides)? = fields["within"], sides.count == 2, let width = sides[0].asDouble, let height = sides[1].asDouble, width > 0, height > 0 {
            area = CGSize(width: min(width, 16384), height: min(height, 16384))
        } else {
            area = size
        }
        if case let .list(place)? = fields["at"], place.count == 2 {
            origin = CGPoint(x: place[0].asDouble ?? 0, y: place[1].asDouble ?? 0)
        } else {
            origin = .zero
        }
    }

    public var frame: CGRect {
        vertical
            ? CGRect(x: -origin.x, y: -origin.y - band, width: area.width, height: band)
            : CGRect(x: -origin.x - band, y: -origin.y, width: band, height: area.height)
    }

    public var motion: LoomShimmerMotion {
        let travel = (vertical ? area.height : area.width) + band
        return LoomShimmerMotion(travel: travel, duration: duration, isStatic: isStatic, vertical: vertical)
    }
}

public struct LoomShimmerMotion: Hashable {
    public static let staticPeriod: Double = 2
    private static let curve = LoomTimingCurve(.named("easeOut"))

    public var travel: CGFloat
    public var duration: Double
    public var isStatic: Bool
    public var vertical: Bool

    public init(travel: CGFloat, duration: Double, isStatic: Bool, vertical: Bool) {
        self.travel = travel
        self.duration = duration
        self.isStatic = isStatic
        self.vertical = vertical
    }

    public enum Moment: Equatable {
        case moving(CGFloat)
        case resting(Double)
    }

    public func moment(at time: Double) -> Moment {
        let period = isStatic ? max(Self.staticPeriod, duration) : duration
        let passed = (time - 1).truncatingRemainder(dividingBy: period), local = passed < 0 ? passed + period : passed
        guard local < duration else { return .resting(period - local) }
        return .moving(travel * CGFloat(Self.curve.value(at: local / duration)))
    }
}
