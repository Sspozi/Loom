import Foundation
import LoomCore
import LoomGeometry

struct LoomGradientPlan: Equatable {
    enum Kind: Equatable {
        case axial
        case radial
        case conic
    }

    let kind: Kind
    let startPoint: CGPoint
    let endPoint: CGPoint
    let locations: [Double]?

    init(_ record: LoomRecord, colorCount: Int) {
        if case let .list(stops)? = record["stops"] ?? record["locations"], stops.count == colorCount {
            locations = stops.map { $0.asDouble ?? 0 }
        } else {
            locations = nil
        }
        switch record["type"]?.text {
        case "radial":
            kind = .radial
            (startPoint, endPoint) = Self.radialPoints(record)
        case "conic":
            kind = .conic
            let center = Self.unitPoint(record["center"]) ?? Self.unitPoint(record["start"]) ?? CGPoint(x: 0.5, y: 0.5)
            startPoint = center
            if record["startAngle"] == nil, let end = Self.unitPoint(record["end"]) {
                endPoint = end
            } else {
                endPoint = Self.conicEnd(center, angle: Self.number(record["startAngle"]) ?? 0)
            }
        default:
            kind = .axial
            if let a = Self.unitPoint(record["start"]), let b = Self.unitPoint(record["end"]) {
                startPoint = a
                endPoint = b
            } else {
                (startPoint, endPoint) = Self.gradientPoints(angle: Self.number(record["angle"]) ?? 90)
            }
        }
    }

    static func number(_ value: Value?) -> CGFloat? {
        value?.asDouble.map { CGFloat($0) }
    }

    static func unitPoint(_ value: Value?) -> CGPoint? {
        guard case let .list(xy)? = value, xy.count == 2,
              let x = xy[0].asDouble, let y = xy[1].asDouble,
              x.isFinite, y.isFinite else { return nil }
        return CGPoint(x: x, y: y)
    }

    static func radialPoints(_ record: LoomRecord) -> (CGPoint, CGPoint) {
        (unitPoint(record["start"]) ?? CGPoint(x: 0.5, y: 0.5), unitPoint(record["end"]) ?? CGPoint(x: 1, y: 1))
    }

    static func conicEnd(_ center: CGPoint, angle: CGFloat) -> CGPoint {
        CGPoint(x: center.x + cos(angle) / 2, y: center.y + sin(angle) / 2)
    }

    static func gradientPoints(angle: CGFloat) -> (CGPoint, CGPoint) {
        let r = angle * .pi / 180
        let dx = cos(r) / 2, dy = sin(r) / 2
        return (CGPoint(x: 0.5 - dx, y: 0.5 - dy), CGPoint(x: 0.5 + dx, y: 0.5 + dy))
    }
}
