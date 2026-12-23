import Foundation

public enum LoomRippleGeometry {
    public static let growDuration: Double = 0.65
    public static let fadeDuration: Double = 0.2
    public static let growControlPoints: (Double, Double, Double, Double) = (0.22, 1, 0.36, 1)

    public static func radius(from point: LoomPoint, in bounds: LoomRect) -> CGFloat {
        let corners = [
            LoomPoint(x: bounds.minX, y: bounds.minY),
            LoomPoint(x: bounds.maxX, y: bounds.minY),
            LoomPoint(x: bounds.minX, y: bounds.maxY),
            LoomPoint(x: bounds.maxX, y: bounds.maxY)
        ]
        return corners.map { hypot($0.x - point.x, $0.y - point.y) }.max() ?? 0
    }

    public static func waveFrame(from point: LoomPoint, in bounds: LoomRect) -> LoomRect? {
        guard bounds.width > 0, bounds.height > 0 else { return nil }
        let r = max(1, radius(from: point, in: bounds))
        return LoomRect(x: point.x - r, y: point.y - r, width: r * 2, height: r * 2)
    }
}
