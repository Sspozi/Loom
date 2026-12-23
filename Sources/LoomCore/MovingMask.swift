import Foundation

public struct LoomPendingSweep: Equatable {
    public enum Curve: String {
        case linear, easeOut, easeInOut
    }

    public static let band: CGFloat = 80

    public var band: CGFloat
    public var alpha: CGFloat
    public var period: Double
    public var curve: Curve

    public init(band: CGFloat = LoomPendingSweep.band, alpha: CGFloat = 0.3, period: Double = 1, curve: Curve = .easeOut) {
        self.band = band
        self.alpha = alpha
        self.period = period
        self.curve = curve
    }

    public init?(_ mask: Value, width: CGFloat) {
        switch LoomMovingMask.name(mask) {
        case "pending": self.init()
        case "thinking": self.init(band: max(Self.band, width), alpha: 0.6, curve: .easeInOut)
        default: return nil
        }
        guard case let .record(fields) = mask else { return }
        if let value = fields["period"]?.asDouble, value.isFinite { period = value }
        if let value = fields["alpha"]?.asDouble, value.isFinite { alpha = CGFloat(value) }
        if let value = fields["band"]?.asDouble, value.isFinite, value > 0 { band = CGFloat(value) }
    }

    public var duration: Double { max(0.05, min(60, period)) }
    public var middle: CGFloat { max(0, min(1, alpha)) }
}

public enum LoomTextShimmer {
    public static let rest: CGFloat = 0.35
    public static let reach: CGFloat = 0.15
    public static let from: CGFloat = -0.3
    public static let to: CGFloat = 1.3
    public static let duration: Double = 1.6
}

public struct LoomMovingMask: Equatable {
    public let center: CGFloat
    public let reach: CGFloat
    public let middle: CGFloat
    public let rest: CGFloat


    static func name(_ mask: Value) -> String? {
        switch mask {
        case let .string(name): return name
        case let .record(fields): return fields["value"]?.text
        default: return nil
        }
    }

    public static func isShimmer(_ mask: Value) -> Bool { name(mask) == "shimmer" }

    public init?(_ mask: Value, width: CGFloat, at time: Double) {
        func way(_ duration: Double, _ curve: LoomPendingSweep.Curve) -> CGFloat {
            let passed = time.truncatingRemainder(dividingBy: duration)
            return CGFloat(LoomTimingCurve(.named(curve.rawValue)).value(at: (passed < 0 ? passed + duration : passed) / duration))
        }
        if Self.isShimmer(mask) {
            center = width * (LoomTextShimmer.from + (LoomTextShimmer.to - LoomTextShimmer.from) * way(LoomTextShimmer.duration, .easeInOut))
            (reach, middle, rest) = (width * LoomTextShimmer.reach, 1, LoomTextShimmer.rest)
        } else if let sweep = LoomPendingSweep(mask, width: width) {
            let band = max(1, sweep.band)
            center = (width + band) * way(sweep.duration, sweep.curve) - band / 2
            (reach, middle, rest) = (band / 2, sweep.middle, 1)
        } else {
            return nil
        }
    }

    public func alpha(at x: CGFloat) -> CGFloat {
        guard reach > 0 else { return rest }
        return middle + (rest - middle) * min(1, abs(x - center) / reach)
    }
}
