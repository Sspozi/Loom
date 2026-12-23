import Foundation
import LoomGeometry

public enum LoomParabola {
    public static func points(from a: CGPoint, to b: CGPoint, elevation: CGFloat, count: Int = 10) -> [CGPoint] {
        let mid = CGPoint(x: (a.x + b.x) / 2, y: a.y + (a.y > b.y ? elevation : -elevation))
        let straight = abs(a.y - b.y) < 5 && abs(a.x - b.x) < 5
        return (0..<count).map { i in
            let k = CGFloat(i) / CGFloat(count - 1)
            let x = a.x * (1 - k) + b.x * k
            if straight { return CGPoint(x: x, y: a.y * (1 - k) + b.y * k) }
            let y = a.y * 2 * (k - 0.5) * (k - 1) - mid.y * 4 * k * (k - 1) + b.y * 2 * k * (k - 0.5)
            return CGPoint(x: x, y: y)
        }
    }
}

public struct LoomOverlayOptions: Equatable {
    public var then: String?
    public var elevation: CGFloat = 50
    public var scale = 2.0
    private var size: Value?
    private var anchor = "center"
    private var inset: CGFloat = 0
    private var duration: Double?

    public init(_ value: Value) {
        guard case let .record(fields) = value else { return }
        if let name = fields["then"]?.asString, !name.isEmpty { then = name }
        elevation = CGFloat(fields["elevation"]?.asFiniteDouble ?? 50)
        scale = fields["scale"]?.asFiniteDouble ?? 2
        size = fields["size"]
        anchor = fields["anchor"]?.asString ?? "center"
        inset = CGFloat(fields["inset"]?.asFiniteDouble ?? 0)
        duration = fields["duration"]?.asDouble
    }

    public func duration(fallback: Double) -> Double { max(0, duration ?? fallback) }

    public func size(fallback: CGSize) -> CGSize {
        guard let size else { return fallback }
        if case let .list(sides) = size {
            let width = sides.first?.asFiniteDouble ?? Double(fallback.width), height = sides.dropFirst().first?.asFiniteDouble ?? width
            return CGSize(width: max(0, width), height: max(0, height))
        }
        return size.asFiniteDouble.map { CGSize(width: max(0, $0), height: max(0, $0)) } ?? fallback
    }

    public func center(in rect: CGRect, rightToLeft: Bool) -> CGPoint {
        switch anchor {
        case "leading": return CGPoint(x: rightToLeft ? rect.maxX - inset : rect.minX + inset, y: rect.midY)
        case "trailing": return CGPoint(x: rightToLeft ? rect.minX + inset : rect.maxX - inset, y: rect.midY)
        case "top": return CGPoint(x: rect.midX, y: rect.minY + inset)
        case "bottom": return CGPoint(x: rect.midX, y: rect.maxY - inset)
        default: return CGPoint(x: rect.midX, y: rect.midY)
        }
    }

    public static func rect(_ value: Value) -> CGRect? {
        guard let sides = value.asList, sides.count == 4 else { return nil }
        let n = sides.compactMap { $0.asDouble }
        guard n.count == 4, n.allSatisfy(\.isFinite) else { return nil }
        return CGRect(x: n[0], y: n[1], width: n[2], height: n[3])
    }
}
