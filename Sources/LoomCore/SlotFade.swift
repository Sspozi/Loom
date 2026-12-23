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

public struct LoomSlotSurfacePlan: Equatable {
    public let corners: LoomCornerGeometry?
    public let cornerRadius: CGFloat
    public let masksToBounds: Bool
    public let continuousCorners: Bool
    public let fade: LoomSlotFade?

    public init(corners value: Value, cornerRadius fallback: CGFloat, mask: Value) {
        if case let .record(record) = value, let geometry = LoomCornerGeometry(value, fallback: fallback) {
            corners = geometry
            let radius = max(geometry.topLeading, geometry.topTrailing, geometry.bottomLeading, geometry.bottomTrailing)
            cornerRadius = radius
            masksToBounds = radius > 0
            continuousCorners = record["curve"]?.text == "continuous"
        } else {
            corners = nil
            cornerRadius = fallback
            masksToBounds = fallback > 0
            continuousCorners = false
        }
        fade = LoomSlotFade(mask)
    }

    public init(_ style: ElementStyle) {
        self.init(corners: style.corners, cornerRadius: style.cornerRadius, mask: style.mask)
    }
}
