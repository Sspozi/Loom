import Foundation

extension LoomTransform3D {
    package static func scale(_ factor: CGFloat, about pivot: CGPoint) -> LoomTransform3D {
        let scaled = LoomTransform3D.identity.translatedBy(x: pivot.x, y: pivot.y, z: 0).scaledBy(x: factor, y: factor, z: 1)
        return scaled.translatedBy(x: -pivot.x, y: -pivot.y, z: 0)
    }
}

package struct PixelPivot: Equatable {
    package private(set) var point = CGPoint.zero

    package init() {}

    package init(size: CGSize, scale: CGFloat) {
        point = CGPoint(x: (size.width / 2 * scale).rounded(.down) / scale, y: (size.height / 2 * scale).rounded(.down) / scale)
    }

    package func scaled(_ s: CGFloat) -> LoomTransform3D { .scale(s, about: point) }
}
