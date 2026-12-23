import Foundation

extension LoomTransform3D {
    public func flattened(around point: CGPoint) -> LoomTransform {
        let w = m14 * point.x + m24 * point.y + m44
        guard m14 != 0 || m24 != 0 || m44 != 1, w > 1e-9 else {
            return LoomTransform(a: m11, b: m12, c: m21, d: m22, tx: m41, ty: m42)
        }
        let x = (m11 * point.x + m21 * point.y + m41) / w
        let y = (m12 * point.x + m22 * point.y + m42) / w
        let a = (m11 - x * m14) / w, b = (m12 - y * m14) / w
        let c = (m21 - x * m24) / w, d = (m22 - y * m24) / w
        return LoomTransform(a: a, b: b, c: c, d: d, tx: x - a * point.x - c * point.y, ty: y - b * point.x - d * point.y)
    }

    public var facesAway: Bool {
        let normal = m11 * m22 - m12 * m21
        let determinant = m11 * (m22 * m33 - m23 * m32) - m12 * (m21 * m33 - m23 * m31) + m13 * (m21 * m32 - m22 * m31)
        return normal * (determinant < 0 ? -1 : 1) < 0
    }
}
