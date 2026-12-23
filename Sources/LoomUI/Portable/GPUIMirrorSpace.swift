import Foundation
import LoomGeometry

struct GPUILayerGeometry {
    private final class Matrix {
        let value: LoomTransform3D
        init(_ value: LoomTransform3D) { self.value = value }
    }

    var bounds = CGRect.zero
    var anchor = CGPoint(x: 0.5, y: 0.5)
    var anchorZ: CGFloat = 0
    var position = CGPoint.zero
    var zPosition: CGFloat = 0
    var isFlipped = false
    var isDoubleSided = true
    var isTransformLayer = false
    private var own: Matrix?
    private var below: Matrix?

    var transformIsIdentity: Bool { own == nil }
    var sublayerTransformIsIdentity: Bool { below == nil }

    var transform: LoomTransform3D {
        get { own?.value ?? .identity }
        set { own = newValue.isIdentity ? nil : Matrix(newValue) }
    }

    var sublayerTransform: LoomTransform3D {
        get { below?.value ?? .identity }
        set { below = newValue.isIdentity ? nil : Matrix(newValue) }
    }
}

final class GPUIProjection {
    let matrix: LoomTransform3D
    let base: CGAffineTransform

    init(_ matrix: LoomTransform3D, base: CGAffineTransform) {
        self.matrix = matrix
        self.base = base
    }
}

struct GPUIMirrorSpace {
    var local = CGAffineTransform.identity
    var surface = CGAffineTransform.identity
    var clip: CGRect
    var flipped = true
    var projection: GPUIProjection?

    var upright: CGAffineTransform {
        flipped ? local : CGAffineTransform(a: local.a, b: local.b, c: -local.c, d: -local.d, tx: local.tx, ty: local.ty)
    }

    var scale: CGFloat { abs(local.a) }

    static func isAligned(_ upright: CGAffineTransform) -> Bool {
        let tolerance = 1e-7 * (abs(upright.a) + abs(upright.d))
        return upright.a > 0 && upright.d > 0 && abs(upright.b) <= tolerance && abs(upright.c) <= tolerance
    }

    func rect(_ value: CGRect) -> CGRect {
        guard local.b == 0, local.c == 0 else { return value.applying(local) }
        let width = value.size.width * local.a, height = value.size.height * local.d
        let x = value.origin.x * local.a + local.tx, y = value.origin.y * local.d + local.ty
        return CGRect(x: min(x, x + width), y: min(y, y + height), width: abs(width), height: abs(height))
    }

    func pushed() -> (transform: CGAffineTransform, space: GPUIMirrorSpace)? {
        let transform = upright
        guard abs(transform.a * transform.d - transform.b * transform.c) > 1e-9 else { return nil }
        var next = self
        next.local = CGAffineTransform(a: 1, b: 0, c: 0, d: flipped ? 1 : -1, tx: 0, ty: 0)
        next.surface = transform.concatenating(surface)
        next.clip = clip.applying(transform.inverted())
        return (transform, next)
    }

    func child(_ layer: GPUILayerGeometry, of parent: GPUILayerGeometry) -> (space: GPUIMirrorSpace, facesAway: Bool) {
        var next = self
        next.projection = nil
        let bounds = layer.bounds
        let anchor = layer.anchor
        let position = layer.position
        let flips = layer.isFlipped
        next.flipped = flipped != flips
        let transformLayer = layer.isTransformLayer
        let sublayersIdentity = parent.sublayerTransformIsIdentity
        let pivot = CGPoint(x: bounds.origin.x + anchor.x * bounds.size.width, y: bounds.origin.y + anchor.y * bounds.size.height)
        let plain = sublayersIdentity && projection == nil && !transformLayer
        if plain, layer.transformIsIdentity {
            let dx = position.x - pivot.x, dy = position.y - pivot.y
            if flips {
                let flip = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: 2 * bounds.origin.y + bounds.size.height)
                next.local = flip.concatenating(CGAffineTransform(translationX: dx, y: dy)).concatenating(local)
            } else {
                next.local = local
                next.local.tx += dx * local.a + dy * local.c
                next.local.ty += dx * local.b + dy * local.d
            }
            return (next, false)
        }
        let transform = layer.transform
        let flip = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: 2 * bounds.origin.y + bounds.size.height)
        if plain, transform.isAffine {
            var matrix = CGAffineTransform(a: transform.m11, b: transform.m12, c: transform.m21, d: transform.m22, tx: transform.m41, ty: transform.m42)
            matrix = CGAffineTransform(translationX: -pivot.x, y: -pivot.y).concatenating(matrix)
                .concatenating(CGAffineTransform(translationX: position.x, y: position.y))
            if flips { matrix = flip.concatenating(matrix) }
            next.local = matrix.concatenating(local)
            return (next, false)
        }
        var full = LoomTransform3D.translation(-pivot.x, -pivot.y, -layer.anchorZ).concatenating(transform)
            .concatenating(.translation(position.x, position.y, layer.zPosition))
        if flips { full = LoomTransform3D(affine: flip).concatenating(full) }
        if !sublayersIdentity {
            let area = parent.bounds
            let center = CGPoint(x: area.origin.x + parent.anchor.x * area.size.width, y: area.origin.y + parent.anchor.y * area.size.height)
            full = full.concatenating(.translation(-center.x, -center.y, -parent.anchorZ)).concatenating(parent.sublayerTransform)
                .concatenating(.translation(center.x, center.y, parent.anchorZ))
        }
        if let projection { full = full.concatenating(projection.matrix) }
        let base = projection?.base ?? local
        if transformLayer { next.projection = GPUIProjection(full, base: base) }
        next.local = Self.flattened(full, around: CGPoint(x: bounds.midX, y: bounds.midY)).concatenating(base)
        let facesAway = !layer.isDoubleSided && full.facesAway
        return (next, facesAway)
    }

    static func flattened(_ m: LoomTransform3D, around point: CGPoint) -> CGAffineTransform {
        let flat = m.flattened(around: point)
        return CGAffineTransform(a: flat.a, b: flat.b, c: flat.c, d: flat.d, tx: flat.tx, ty: flat.ty)
    }
}

private extension LoomTransform3D {
    static func translation(_ x: CGFloat, _ y: CGFloat, _ z: CGFloat) -> LoomTransform3D {
        LoomTransform3D.identity.translatedBy(x: x, y: y, z: z)
    }

    var isAffine: Bool {
        m13 == 0 && m14 == 0 && m23 == 0 && m24 == 0 && m31 == 0 && m32 == 0 && m33 == 1 && m34 == 0 && m43 == 0 && m44 == 1
    }
}
