import Foundation
import LoomGeometry

public struct LoomRotation3D: Equatable, Sendable {
    public var degrees = SIMD3<Double>.zero
    public var depth = 0.0

    public init() {}

    public init?(_ value: Value) {
        var fields: LoomRecord?
        if case let .record(record) = value { fields = record }
        let angle = (fields?["value"] ?? fields?["angle"] ?? value).asDouble ?? 0
        guard angle != 0, angle.isFinite else { return nil }
        switch fields?["axis"]?.text.lowercased() {
        case "x": degrees.x = angle
        case "z": degrees.z = angle
        default: degrees.y = angle
        }
        let perspective = fields?["perspective"]?.asDouble ?? 500
        if perspective.isNormal, perspective > 0 { depth = -1 / perspective }
    }

    public var isZero: Bool { degrees == .zero }

    public var transform: LoomTransform3D {
        var transform = LoomTransform3D.identity
        transform.m34 = CGFloat(depth)
        let angle = hypot(hypot(degrees.x, degrees.y), degrees.z)
        return transform.rotatedBy(angle: CGFloat(angle / 180 * .pi), x: CGFloat(degrees.x), y: CGFloat(degrees.y), z: CGFloat(degrees.z))
    }
}
