import Foundation

let p2LinearSlop: Float = 0.005
let p2SpeculativeDistance: Float = 4 * p2LinearSlop
let p2AABBMargin: Float = 0.1

struct P2Vertices {
    var x = SIMD8<Float>()
    var y = SIMD8<Float>()

    subscript(_ i: Int) -> V2 {
        @inline(__always) get { V2(x[i], y[i]) }
        @inline(__always) set { x[i] = newValue.x; y[i] = newValue.y }
    }

    @inline(__always) func rotated(_ q: V2) -> P2Vertices {
        P2Vertices(x: q.x * x - q.y * y, y: q.y * x + q.x * y)
    }

    @inline(__always) func transformed(_ xf: P2Transform) -> P2Vertices {
        let r = rotated(xf.q)
        return P2Vertices(x: xf.p.x + r.x, y: xf.p.y + r.y)
    }
}

struct P2Poly {
    var v = P2Vertices()
    var n = P2Vertices()
    var count: Int
    var radius: Float
}

struct P2ManifoldPoint {
    var anchorA: V2 = .zero
    var anchorB: V2 = .zero
    var separation: Float = 0
    var normalImpulse: Float = 0
    var tangentImpulse: Float = 0
    var maxNormalImpulse: Float = 0
    var id: UInt16 = 0
    @inline(__always) var worldPoint: V2 {
        get { anchorA }
        set { anchorA = newValue }
    }
}

struct P2Manifold {
    var normal: V2 = .zero
    var p0 = P2ManifoldPoint()
    var p1 = P2ManifoldPoint()
    var count: Int32 = 0
}

@inline(__always) func makeID(_ a: Int, _ b: Int) -> UInt16 { UInt16(truncatingIfNeeded: (a & 0xFF) << 8 | (b & 0xFF)) }

enum P2Collide {
    @inline(__always) static func circles(_ a: P2Poly, _ xfA: P2Transform, _ b: P2Poly, _ xfB: P2Transform) -> P2Manifold {
        var m = P2Manifold()
        let cA = xfA.apply(a.v[0]), cB = xfB.apply(b.v[0])
        let d = cB - cA
        let dist = length(d)
        let sep = dist - a.radius - b.radius
        guard sep <= p2SpeculativeDistance else { return m }
        let n = dist > 1e-9 ? d / dist : V2(0, 1)
        let pA = cA + a.radius * n, pB = cB - b.radius * n
        m.normal = n
        m.p0.worldPoint = (pA + pB) * 0.5
        m.p0.separation = sep
        m.count = 1
        return m
    }

    @inline(__always) static func polygonCircle(_ a: P2Poly, _ xfA: P2Transform, _ b: P2Poly, _ xfB: P2Transform) -> P2Manifold {
        var m = P2Manifold()
        let c = xfA.invApply(xfB.apply(b.v[0]))
        let rA = a.radius, rB = b.radius
        var sep = -Float.infinity
        var ni = 0
        for i in 0..<a.count {
            let s = dot(a.n[i], c - a.v[i])
            if s > sep { sep = s; ni = i }
        }
        guard sep - rA - rB <= p2SpeculativeDistance else { return m }
        let v1 = a.v[ni], v2 = a.v[ni + 1 < a.count ? ni + 1 : 0]
        let u1 = dot(c - v1, v2 - v1), u2 = dot(c - v2, v1 - v2)
        var normal: V2
        var cA: V2
        if u1 < 0 && sep > 1e-6 {
            normal = normalize(c - v1)
            sep = dot(c - v1, normal)
            guard sep - rA - rB <= p2SpeculativeDistance else { return m }
            cA = v1 + rA * normal
        } else if u2 < 0 && sep > 1e-6 {
            normal = normalize(c - v2)
            sep = dot(c - v2, normal)
            guard sep - rA - rB <= p2SpeculativeDistance else { return m }
            cA = v2 + rA * normal
        } else {
            normal = a.n[ni]
            cA = c + (rA - dot(c - v1, normal)) * normal
        }
        let cB = c - rB * normal
        m.normal = rotate(xfA.q, normal)
        m.p0.worldPoint = xfA.apply((cA + cB) * 0.5)
        m.p0.separation = dot(cB - cA, normal)
        m.count = 1
        return m
    }

    @inline(__always) static func maxSeparation(_ v1: P2Vertices, _ n1: P2Vertices, _ c1: Int, _ v2: P2Vertices, _ c2: Int) -> (Int, Float) {
        var best = 0
        var maxSep = -Float.infinity
        if (c1 == 4 || c1 == 2) && (c2 == 4 || c2 == 2) {
            let x = v1.x.lowHalf, y = v1.y.lowHalf
            let nx = n1.x.lowHalf, ny = n1.y.lowHalf
            @inline(__always) func project(_ j: Int) -> FW {
                nx * (v2.x[j] - x) + ny * (v2.y[j] - y)
            }
            var sep = vmin(project(0), project(1))
            if c2 == 4 { sep = vmin(sep, vmin(project(2), project(3))) }
            maxSep = sep.x
            if sep.y > maxSep { maxSep = sep.y; best = 1 }
            if c1 == 4 {
                if sep.z > maxSep { maxSep = sep.z; best = 2 }
                if sep.w > maxSep { maxSep = sep.w; best = 3 }
            }
            return (best, maxSep)
        }
        for i in 0..<c1 {
            let n = n1[i], p = v1[i]
            var si = Float.infinity
            for j in 0..<c2 { si = min(si, dot(n, v2[j] - p)) }
            if si > maxSep { maxSep = si; best = i }
        }
        return (best, maxSep)
    }

    @inline(__always) static func polygons(_ a: P2Poly, _ xfA: P2Transform, _ b: P2Poly, _ xfB: P2Transform) -> P2Manifold {
        let xf = invMulTransforms(xfA, xfB)
        let bv = b.v.transformed(xf)
        let bn = b.n.rotated(xf.q)
        return polygonsLocal(a.v, a.n, a.count, a.radius, bv, bn, b.count, b.radius, xfA)
    }

    @inline(__always) static func polygonsLocal(_ av: P2Vertices, _ an: P2Vertices, _ ac: Int, _ ar: Float, _ bv: P2Vertices, _ bn: P2Vertices, _ bc: Int, _ br: Float, _ xfA: P2Transform) -> P2Manifold {
        var m = P2Manifold()
        let (edgeA, sepA) = maxSeparation(av, an, ac, bv, bc)
        let radius = ar + br
        if sepA > p2SpeculativeDistance + radius { return m }
        let (edgeB, sepB) = maxSeparation(bv, bn, bc, av, ac)
        if sepB > p2SpeculativeDistance + radius { return m }
        let flip: Bool
        let v1: P2Vertices, n1: P2Vertices, c1: Int, r1: Float
        let v2: P2Vertices, n2: P2Vertices, c2: Int, r2: Float
        let edge1: Int
        if sepB > 0.1 * p2LinearSlop + sepA {
            flip = true
            v1 = bv; n1 = bn; c1 = bc; r1 = br; v2 = av; n2 = an; c2 = ac; r2 = ar; edge1 = edgeB
        } else {
            flip = false
            v1 = av; n1 = an; c1 = ac; r1 = ar; v2 = bv; n2 = bn; c2 = bc; r2 = br; edge1 = edgeA
        }
        let refN = n1[edge1]
        var edge2 = 0
        var minDot = Float.infinity
        for i in 0..<c2 {
            let d = dot(refN, n2[i])
            if d < minDot { minDot = d; edge2 = i }
        }
        let separation = max(sepA, sepB)
        if separation > 0.1 * p2LinearSlop && radius > 0 {
            let i11 = edge1, i12 = edge1 + 1 < c1 ? edge1 + 1 : 0
            let i21 = edge2, i22 = edge2 + 1 < c2 ? edge2 + 1 : 0
            let v11 = v1[i11], v12 = v1[i12], v21 = v2[i21], v22 = v2[i22]
            let r = segmentDistance(v11, v12, v21, v22)
            let corner1: V2?, corner2: V2?
            var ids = (0, 0)
            if r.f1 == 0 && r.f2 == 0 { corner1 = v11; corner2 = v21; ids = (i11, i21) }
            else if r.f1 == 0 && r.f2 == 1 { corner1 = v11; corner2 = v22; ids = (i11, i22) }
            else if r.f1 == 1 && r.f2 == 0 { corner1 = v12; corner2 = v21; ids = (i12, i21) }
            else if r.f1 == 1 && r.f2 == 1 { corner1 = v12; corner2 = v22; ids = (i12, i22) }
            else { corner1 = nil; corner2 = nil }
            if let p1 = corner1, let p2 = corner2 {
                let dist = r.distanceSquared.squareRoot()
                if dist > p2SpeculativeDistance + radius { return m }
                var normal = normalize(p2 - p1)
                if lengthSquared(normal) == 0 { normal = refN }
                let cA = p1 + r1 * normal, cB = p2 - r2 * normal
                if flip { normal = -normal }
                m.normal = rotate(xfA.q, normal)
                m.p0.worldPoint = xfA.apply((cA + cB) * 0.5)
                m.p0.separation = dist - radius
                m.p0.id = flip ? makeID(ids.1, ids.0) : makeID(ids.0, ids.1)
                m.count = 1
                return m
            }
        }
        return clip(v1, n1, c1, r1, v2, c2, r2, edge1, edge2, flip, xfA)
    }

    @inline(__always) static func clip(_ v1: P2Vertices, _ n1: P2Vertices, _ c1: Int, _ r1: Float, _ v2: P2Vertices, _ c2: Int, _ r2: Float, _ edge1: Int, _ edge2: Int, _ flip: Bool, _ xfA: P2Transform) -> P2Manifold {
        var m = P2Manifold()
        let i11 = edge1, i12 = edge1 + 1 < c1 ? edge1 + 1 : 0
        let i21 = edge2, i22 = edge2 + 1 < c2 ? edge2 + 1 : 0
        let v11 = v1[i11], v12 = v1[i12], v21 = v2[i21], v22 = v2[i22]
        let normal = n1[i11]
        let tangent = leftPerp(normal)
        let lower1: Float = 0, upper1 = dot(v12 - v11, tangent)
        let upper2 = dot(v21 - v11, tangent), lower2 = dot(v22 - v11, tangent)
        var vLower: V2, vUpper: V2
        if lower2 < lower1 && upper2 - lower2 > Float.ulpOfOne {
            vLower = v22 + (v21 - v22) * ((lower1 - lower2) / (upper2 - lower2))
        } else {
            vLower = v22
        }
        if upper2 > upper1 && upper2 - lower2 > Float.ulpOfOne {
            vUpper = v22 + (v21 - v22) * ((upper1 - lower2) / (upper2 - lower2))
        } else {
            vUpper = v21
        }
        let sepLower = dot(vLower - v11, normal), sepUpper = dot(vUpper - v11, normal)
        vLower += 0.5 * (r1 - r2 - sepLower) * normal
        vUpper += 0.5 * (r1 - r2 - sepUpper) * normal
        let radius = r1 + r2
        let wn = rotate(xfA.q, flip ? -normal : normal)
        m.normal = wn
        let firstP: V2, firstS: Float, firstID: UInt16, secondP: V2, secondS: Float, secondID: UInt16
        if !flip {
            firstP = vLower; firstS = sepLower - radius; firstID = makeID(i11, i22)
            secondP = vUpper; secondS = sepUpper - radius; secondID = makeID(i12, i21)
        } else {
            firstP = vUpper; firstS = sepUpper - radius; firstID = makeID(i21, i12)
            secondP = vLower; secondS = sepLower - radius; secondID = makeID(i22, i11)
        }
        if firstS <= p2SpeculativeDistance {
            m.p0.worldPoint = xfA.apply(firstP)
            m.p0.separation = firstS
            m.p0.id = firstID
            m.count = 1
        }
        if secondS <= p2SpeculativeDistance {
            if m.count == 0 {
                m.p0.worldPoint = xfA.apply(secondP)
                m.p0.separation = secondS
                m.p0.id = secondID
            } else {
                m.p1.worldPoint = xfA.apply(secondP)
                m.p1.separation = secondS
                m.p1.id = secondID
            }
            m.count += 1
        }
        return m
    }

    struct SegmentDistance { var c1: V2; var c2: V2; var f1: Float; var f2: Float; var distanceSquared: Float }

    @inline(__always) static func segmentDistance(_ p1: V2, _ q1: V2, _ p2: V2, _ q2: V2) -> SegmentDistance {
        let d1 = q1 - p1, d2 = q2 - p2, r = p1 - p2
        let dd1 = dot(d1, d1), dd2 = dot(d2, d2), rd1 = dot(r, d1), rd2 = dot(r, d2)
        let eps = Float.ulpOfOne * Float.ulpOfOne
        var f1: Float = 0, f2: Float = 0
        if dd1 < eps || dd2 < eps {
            if dd1 >= eps { f1 = min(max(-rd1 / dd1, 0), 1) }
            else if dd2 >= eps { f2 = min(max(rd2 / dd2, 0), 1) }
        } else {
            let d12 = dot(d1, d2)
            let denom = dd1 * dd2 - d12 * d12
            if denom != 0 { f1 = min(max((d12 * rd2 - rd1 * dd2) / denom, 0), 1) }
            f2 = (d12 * f1 + rd2) / dd2
            if f2 < 0 {
                f2 = 0
                f1 = min(max(-rd1 / dd1, 0), 1)
            } else if f2 > 1 {
                f2 = 1
                f1 = min(max((d12 - rd1) / dd1, 0), 1)
            }
        }
        let c1 = p1 + f1 * d1, c2 = p2 + f2 * d2
        return SegmentDistance(c1: c1, c2: c2, f1: f1, f2: f2, distanceSquared: lengthSquared(c1 - c2))
    }
}

struct P2SimplexVertex {
    var wA: V2 = .zero
    var wB: V2 = .zero
    var w: V2 = .zero
    var a: Float = 0
    var iA = 0
    var iB = 0
}

enum P2Distance {
    @inline(__always) static func support(_ v: P2Vertices, _ c: Int, _ d: V2) -> Int {
        var best = 0
        var bestValue = dot(v[0], d)
        for i in 1..<max(c, 1) where i < c {
            let x = dot(v[i], d)
            if x > bestValue { best = i; bestValue = x }
        }
        return best
    }

    static func distance(_ a: P2Vertices, _ ac: Int, _ b: P2Vertices, _ bc: Int) -> (pA: V2, pB: V2, distance: Float) {
        var s0 = P2SimplexVertex(), s1 = P2SimplexVertex(), s2 = P2SimplexVertex()
        s0.wA = a[0]; s0.wB = b[0]; s0.w = s0.wB - s0.wA; s0.a = 1
        var count = 1
        var saveA = (0, 0, 0), saveB = (0, 0, 0)
        for _ in 0..<20 {
            let saveCount = count
            saveA = (s0.iA, s1.iA, s2.iA)
            saveB = (s0.iB, s1.iB, s2.iB)
            if count == 2 {
                solve2(&s0, &s1, &count)
            } else if count == 3 {
                solve3(&s0, &s1, &s2, &count)
            }
            if count == 3 { break }
            let d: V2
            if count == 1 {
                d = -s0.w
            } else {
                let e = s1.w - s0.w
                d = cross(e, -s0.w) > 0 ? leftPerp(e) : rightPerp(e)
            }
            if lengthSquared(d) < Float.ulpOfOne * Float.ulpOfOne { break }
            var nv = P2SimplexVertex()
            nv.iA = support(a, ac, -d)
            nv.wA = a[nv.iA]
            nv.iB = support(b, bc, d)
            nv.wB = b[nv.iB]
            nv.w = nv.wB - nv.wA
            var dup = false
            for k in 0..<saveCount {
                let ia = k == 0 ? saveA.0 : (k == 1 ? saveA.1 : saveA.2)
                let ib = k == 0 ? saveB.0 : (k == 1 ? saveB.1 : saveB.2)
                if ia == nv.iA && ib == nv.iB { dup = true; break }
            }
            if dup { break }
            if count == 1 { s1 = nv } else { s2 = nv }
            count += 1
        }
        var pA: V2, pB: V2
        switch count {
        case 1:
            pA = s0.wA; pB = s0.wB
        case 2:
            pA = s0.a * s0.wA + s1.a * s1.wA
            pB = s0.a * s0.wB + s1.a * s1.wB
        default:
            pA = s0.a * s0.wA + s1.a * s1.wA + s2.a * s2.wA
            pB = pA
        }
        return (pA, pB, length(pB - pA))
    }

    @inline(__always) static func solve2(_ s0: inout P2SimplexVertex, _ s1: inout P2SimplexVertex, _ count: inout Int) {
        let w1 = s0.w, w2 = s1.w
        let e12 = w2 - w1
        let d12_2 = -dot(w1, e12)
        if d12_2 <= 0 { s0.a = 1; count = 1; return }
        let d12_1 = dot(w2, e12)
        if d12_1 <= 0 { s1.a = 1; count = 1; s0 = s1; return }
        let inv = 1 / (d12_1 + d12_2)
        s0.a = d12_1 * inv
        s1.a = d12_2 * inv
        count = 2
    }

    @inline(__always) static func solve3(_ s0: inout P2SimplexVertex, _ s1: inout P2SimplexVertex, _ s2: inout P2SimplexVertex, _ count: inout Int) {
        let w1 = s0.w, w2 = s1.w, w3 = s2.w
        let e12 = w2 - w1
        let d12_1 = dot(w2, e12), d12_2 = -dot(w1, e12)
        let e13 = w3 - w1
        let d13_1 = dot(w3, e13), d13_2 = -dot(w1, e13)
        let e23 = w3 - w2
        let d23_1 = dot(w3, e23), d23_2 = -dot(w2, e23)
        let n123 = cross(e12, e13)
        let d123_1 = n123 * cross(w2, w3), d123_2 = n123 * cross(w3, w1), d123_3 = n123 * cross(w1, w2)
        if d12_2 <= 0 && d13_2 <= 0 { s0.a = 1; count = 1; return }
        if d12_1 > 0 && d12_2 > 0 && d123_3 <= 0 {
            let inv = 1 / (d12_1 + d12_2)
            s0.a = d12_1 * inv; s1.a = d12_2 * inv; count = 2; return
        }
        if d13_1 > 0 && d13_2 > 0 && d123_2 <= 0 {
            let inv = 1 / (d13_1 + d13_2)
            s0.a = d13_1 * inv; s2.a = d13_2 * inv; count = 2; s1 = s2; return
        }
        if d12_1 <= 0 && d23_2 <= 0 { s1.a = 1; count = 1; s0 = s1; return }
        if d13_1 <= 0 && d23_1 <= 0 { s2.a = 1; count = 1; s0 = s2; return }
        if d23_1 > 0 && d23_2 > 0 && d123_1 <= 0 {
            let inv = 1 / (d23_1 + d23_2)
            s1.a = d23_1 * inv; s2.a = d23_2 * inv; count = 2; s0 = s2; return
        }
        let inv = 1 / (d123_1 + d123_2 + d123_3)
        s0.a = d123_1 * inv; s1.a = d123_2 * inv; s2.a = d123_3 * inv
        count = 3
    }
}
