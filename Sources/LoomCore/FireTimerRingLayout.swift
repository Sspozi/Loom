import Foundation

public enum FireTimerRingLayout {
    public static func normalizeDisc(_ inset: CGFloat) -> CGFloat {
        inset.isFinite ? max(0, min(inset, 4096)) : 0
    }

    public static func normalizeLineWidth(_ lineWidth: CGFloat?) -> CGFloat {
        min(lineWidth ?? 2, 64)
    }

    public static func discFrame(in size: CGSize, disc: CGFloat) -> CGRect {
        let x = ((size.width - disc) / 2).rounded()
        let y = ((size.height - disc) / 2).rounded()
        return CGRect(x: x, y: y, width: disc, height: disc)
    }
}

public struct FireTimerRingBox: Equatable {
    public let geometry: FireTimerGeometry
    public let box: CGRect

    public init?(size: CGSize, lineWidth: CGFloat, stateTimed: Bool) {
        guard stateTimed, lineWidth.isFinite, lineWidth > 0 else { return nil }
        let geometry = FireTimerGeometry.make(size, lineWidth: lineWidth)
        guard geometry.side > lineWidth else { return nil }
        self.geometry = geometry
        box = CGRect(origin: geometry.origin, size: CGSize(width: geometry.side, height: geometry.side))
    }
}
