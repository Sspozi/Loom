import Foundation

public struct LoomSlotFade: Equatable {
    public let start: Double
    public let end: Double
    public let curve: LoomCurve?

    public init?(_ mask: Value?) {
        guard case let .record(mask)? = mask, let stops = mask["verticalFade"]?.asList, stops.count == 2,
              let top = stops[0].asFiniteDouble, let bottom = stops[1].asFiniteDouble else { return nil }
        start = max(0, min(1, top))
        end = max(start, min(1, bottom))
        if let duration = mask["duration"]?.asFiniteDouble, duration > 0 {
            curve = LoomCurve(kind: .timing(mask["curve"]?.asString ?? "linear"), duration: duration, delay: 0)
        } else {
            curve = nil
        }
    }

    public var locations: [Double] { [0, Double(Float(start)), Double(Float(end)), 1] }
}
