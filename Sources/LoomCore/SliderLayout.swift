import Foundation

public struct LoomSliderLayout: Equatable {
    public enum Form: Equatable {
        case bar
        case plain
        case line(CGFloat)
        case knob(CGFloat)

        public init(_ slider: ElementStyle) {
            if let width = slider.lineWidth {
                self = .line(max(0, width))
            } else if let diameter = slider.knob {
                self = .knob(diameter)
            } else {
                self = .plain
            }
        }
    }

    public let track: CGRect
    public let fill: CGRect
    public let tick: CGRect?
    public let knob: CGRect?

    public init(_ form: Form, in size: CGSize, fraction: CGFloat, origin: CGFloat? = nil, scale: CGFloat = 1) {
        switch form {
        case .bar, .plain:
            let height = form == .bar ? size.height : 4
            track = CGRect(x: 0, y: (size.height - height) / 2, width: size.width, height: height)
            fill = CGRect(x: 0, y: track.minY, width: size.width * fraction, height: height)
            tick = nil
            knob = form == .bar ? nil : Self.fullKnob(at: fill.width, in: size)
        case let .line(height):
            let scale = max(1, scale)
            track = CGRect(x: 0, y: floor((size.height - height) / 2 * scale) / scale, width: size.width, height: height)
            fill = CGRect(x: 0, y: track.minY, width: floor(size.width * fraction * scale) / scale, height: height)
            tick = nil
            knob = Self.fullKnob(at: fill.width, in: size)
        case let .knob(diameter):
            track = CGRect(x: diameter / 2, y: floor((size.height - 2) / 2), width: max(1, size.width - diameter), height: 2)
            let current = track.minX + track.width * fraction, start = track.minX + track.width * (origin ?? 0)
            fill = CGRect(x: min(start, current), y: track.minY, width: abs(current - start), height: 2)
            tick = origin == nil ? nil : CGRect(x: start - 2, y: floor((size.height - 12) / 2), width: 4, height: 12)
            knob = CGRect(x: current - diameter / 2, y: floor((size.height - diameter) / 2), width: diameter, height: diameter)
        }
    }

    public static func fraction(of value: Double, from low: Double, to high: Double) -> CGFloat {
        CGFloat(high > low ? max(0, min(1, (value - low) / (high - low))) : 0)
    }

    public static func fraction(atX x: CGFloat, width: CGFloat, knob: CGFloat? = nil) -> CGFloat {
        let inset = (knob ?? 0) / 2
        return max(0, min(1, (x - inset) / max(1, width - 2 * inset)))
    }

    private static func fullKnob(at x: CGFloat, in size: CGSize) -> CGRect {
        CGRect(x: max(0, min(size.width - size.height, x - size.height / 2)), y: 0, width: size.height, height: size.height)
    }
}
