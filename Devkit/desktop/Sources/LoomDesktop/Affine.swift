import Foundation
import LoomGeometry

struct Area {
    static let nowhere = Area(left: .infinity, top: .infinity, right: -.infinity, bottom: -.infinity)
    static let everywhere = Area(left: -.infinity, top: -.infinity, right: .infinity, bottom: .infinity)

    var left: Double, top: Double, right: Double, bottom: Double

    init(left: Double, top: Double, right: Double, bottom: Double) {
        (self.left, self.top, self.right, self.bottom) = (left, top, right, bottom)
    }

    init(_ r: CGRect) {
        let x = r.origin.x.native, y = r.origin.y.native, w = r.size.width.native, h = r.size.height.native
        (left, right) = w < 0 ? (x + w, x) : (x, x + w)
        (top, bottom) = h < 0 ? (y + h, y) : (y, y + h)
    }

    var width: Double { right - left }
    var height: Double { bottom - top }
    var isEmpty: Bool { !(width > 0 && height > 0) }
    var rect: CGRect { CGRect(x: left, y: top, width: width, height: height) }

    func touches(_ o: Area, within margin: Double = 0) -> Bool {
        left - margin <= o.right && right + margin >= o.left && top - margin <= o.bottom && bottom + margin >= o.top
    }

    func shared(_ o: Area) -> Area {
        guard touches(o) else { return .nowhere }
        return Area(left: max(left, o.left), top: max(top, o.top), right: min(right, o.right), bottom: min(bottom, o.bottom))
    }
}

struct Affine {
    var a = 1.0, b = 0.0, c = 0.0, d = 1.0, tx = 0.0, ty = 0.0

    static func translation(_ x: Double, _ y: Double) -> Affine { Affine(tx: x, ty: y) }
    static func scale(_ x: Double, _ y: Double) -> Affine { Affine(a: x, d: y) }
    static func rotation(_ angle: Double) -> Affine { Affine(a: cos(angle), b: sin(angle), c: -sin(angle), d: cos(angle)) }

    func then(_ t: Affine) -> Affine {
        Affine(a: a * t.a + b * t.c, b: a * t.b + b * t.d, c: c * t.a + d * t.c, d: c * t.b + d * t.d,
               tx: tx * t.a + ty * t.c + t.tx, ty: tx * t.b + ty * t.d + t.ty)
    }

    func apply(_ x: Double, _ y: Double) -> (x: Double, y: Double) { (a * x + c * y + tx, b * x + d * y + ty) }

    func apply(_ p: CGPoint) -> CGPoint {
        let q = apply(Double(p.x), Double(p.y))
        return CGPoint(x: q.x, y: q.y)
    }

    var isStraight: Bool { abs(b) < 1e-9 && abs(c) < 1e-9 && a > 0 && d > 0 }
    var isMirrored: Bool { a * d < b * c }
    var magnitude: Double { abs(a * d - b * c).squareRoot() }

    func line(_ x: Double, _ y: Double, width: Double, rise: Double) -> (x: Double, y: Double, scale: Double) {
        let across = hypot(a, b), down = hypot(c, d)
        guard isMirrored || abs(across - down) > 1e-9 * max(across, down) else {
            let p = apply(x, y)
            return (p.x, p.y, magnitude)
        }
        let scale = min(across, down), middle = apply(x + width / 2, y - rise)
        return (middle.x - scale * width / 2, middle.y + scale * rise, scale)
    }

    var inverse: Affine? {
        let k = a * d - b * c
        guard abs(k) > 1e-12 else { return nil }
        return Affine(a: d / k, b: -b / k, c: -c / k, d: a / k, tx: (c * ty - d * tx) / k, ty: (b * tx - a * ty) / k)
    }

    func moved(_ x: Double, _ y: Double) -> Affine {
        var t = self
        (t.tx, t.ty) = (x * a + y * c + tx, x * b + y * d + ty)
        return t
    }

    func area(_ r: CGRect) -> Area {
        let r = Area(r)
        if b == 0, c == 0, a >= 0, d >= 0 { return Area(left: a * r.left + tx, top: d * r.top + ty, right: a * r.right + tx, bottom: d * r.bottom + ty) }
        let p = apply(r.left, r.top), q = apply(r.right, r.top), u = apply(r.left, r.bottom), v = apply(r.right, r.bottom)
        return Area(left: min(p.x, q.x, u.x, v.x), top: min(p.y, q.y, u.y, v.y), right: max(p.x, q.x, u.x, v.x), bottom: max(p.y, q.y, u.y, v.y))
    }

    func bounds(_ r: CGRect) -> CGRect { area(r).rect }
}

extension Affine {
    init(flat t: LoomTransform) {
        self.init(a: Double(t.a), b: Double(t.b), c: Double(t.c), d: Double(t.d), tx: Double(t.tx), ty: Double(t.ty))
    }
}
