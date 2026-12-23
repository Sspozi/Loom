import Foundation

public let p2MaxPolygonVertices = 8

public enum P2Geometry: Equatable {
    case circle(center: V2, radius: Float)
    case capsule(V2, V2, radius: Float)
    case box(halfWidth: Float, halfHeight: Float, center: V2, angle: Float, radius: Float)
    case polygon([V2], radius: Float)
    case segment(V2, V2)

    public static func box(_ w: Float, _ h: Float) -> P2Geometry { .box(halfWidth: w / 2, halfHeight: h / 2, center: .zero, angle: 0, radius: 0) }
    public static func circle(_ r: Float) -> P2Geometry { .circle(center: .zero, radius: r) }
}

struct P2Hull {
    var points: [V2] = []
    var normals: [V2] = []
    var radius: Float = 0
    var centroid: V2 = .zero
}

enum P2GeometryBuilder {
    static func hull(_ g: P2Geometry) -> P2Hull? {
        switch g {
        case let .circle(c, r):
            guard r > 0, p2Valid(r), p2Valid(c) else { return nil }
            return P2Hull(points: [c], normals: [V2(0, 1)], radius: r, centroid: c)
        case let .capsule(a, b, r):
            return segmentHull(a, b, r)
        case let .segment(a, b):
            return segmentHull(a, b, 0)
        case let .box(hw, hh, c, ang, r):
            guard hw > 0, hh > 0, p2Valid(hw), p2Valid(hh), p2Valid(c), p2Valid(ang), p2Valid(r) else { return nil }
            let q = rotation(ang)
            let local = [V2(-hw, -hh), V2(hw, -hh), V2(hw, hh), V2(-hw, hh)]
            let pts = local.map { c + rotate(q, $0) }
            let ns = [V2(0, -1), V2(1, 0), V2(0, 1), V2(-1, 0)].map { rotate(q, $0) }
            return P2Hull(points: pts, normals: ns, radius: max(0, r), centroid: c)
        case let .polygon(points, r):
            guard points.count <= 256, points.allSatisfy({ p2Valid($0) }), p2Valid(r) else { return nil }
            let h = convexHull(points)
            guard h.count >= 3 else {
                if h.count == 2 { return segmentHull(h[0], h[1], r) }
                return nil
            }
            var ns: [V2] = []
            for i in 0..<h.count {
                let e = h[(i + 1) % h.count] - h[i]
                ns.append(normalize(rightPerp(e)))
            }
            return P2Hull(points: h, normals: ns, radius: max(0, r), centroid: centroid(h))
        }
    }

    static func segmentHull(_ a: V2, _ b: V2, _ r: Float) -> P2Hull? {
        guard p2Valid(a), p2Valid(b), r >= 0, p2Valid(r) else { return nil }
        let d = b - a
        guard lengthSquared(d) > 1e-10 else {
            return r > 0 ? P2Hull(points: [a], normals: [V2(0, 1)], radius: r, centroid: a) : nil
        }
        let n = normalize(rightPerp(d))
        return P2Hull(points: [a, b], normals: [n, -n], radius: r, centroid: (a + b) * 0.5)
    }

    static func centroid(_ v: [V2]) -> V2 {
        var c = V2.zero
        var area: Float = 0
        let o = v[0]
        for i in 1..<(v.count - 1) {
            let e1 = v[i] - o, e2 = v[i + 1] - o
            let a = 0.5 * cross(e1, e2)
            c += a * (e1 + e2) / 3
            area += a
        }
        return area > 0 ? o + c / area : o
    }

    static func convexHull(_ input: [V2]) -> [V2] {
        let pts = input.filter { $0.x.isFinite && $0.y.isFinite }
        guard pts.count >= 3 else { return pts }
        let sorted = pts.sorted { $0.x < $1.x || ($0.x == $1.x && $0.y < $1.y) }
        var lower: [V2] = []
        for p in sorted {
            while lower.count >= 2 && cross(lower[lower.count - 1] - lower[lower.count - 2], p - lower[lower.count - 2]) <= 1e-9 { lower.removeLast() }
            lower.append(p)
        }
        var upper: [V2] = []
        for p in sorted.reversed() {
            while upper.count >= 2 && cross(upper[upper.count - 1] - upper[upper.count - 2], p - upper[upper.count - 2]) <= 1e-9 { upper.removeLast() }
            upper.append(p)
        }
        var h = Array(lower.dropLast()) + Array(upper.dropLast())
        if h.count > p2MaxPolygonVertices {
            while h.count > p2MaxPolygonVertices {
                var best = 0
                var bestArea = Float.infinity
                for i in 0..<h.count {
                    let a = h[(i + h.count - 1) % h.count], b = h[i], c = h[(i + 1) % h.count]
                    let area = abs(cross(b - a, c - a))
                    if area < bestArea { bestArea = area; best = i }
                }
                h.remove(at: best)
            }
        }
        return h
    }

    struct Mass { var mass: Float; var center: V2; var inertia: Float }

    static func mass(_ h: P2Hull, density: Float) -> Mass {
        let r = h.radius
        if h.points.count == 1 {
            let rr = r * r
            let m = density * Float.pi * rr
            let c = h.points[0]
            return Mass(mass: m, center: c, inertia: m * (0.5 * rr + dot(c, c)))
        }
        if h.points.count == 2 {
            let p1 = h.points[0], p2 = h.points[1]
            let len = length(p2 - p1)
            let boxMass = density * (2 * r * len)
            let circleMass = density * Float.pi * r * r
            let m = boxMass + circleMass
            let c = (p1 + p2) * 0.5
            let lc = 4 * r / (3 * Float.pi)
            let hl = 0.5 * len
            let circleInertia = circleMass * (0.5 * r * r + hl * hl + 2 * hl * lc)
            let boxInertia = boxMass * (4 * r * r + len * len) / 12
            return Mass(mass: m, center: c, inertia: circleInertia + boxInertia + m * dot(c, c))
        }
        var v = h.points
        let n = v.count
        if r > 0 {
            let s = Float(2).squareRoot() * r
            for i in 0..<n {
                let n1 = h.normals[(i + n - 1) % n], n2 = h.normals[i]
                v[i] += s * normalize(n1 + n2)
            }
        }
        var center = V2.zero
        var area: Float = 0
        var rotI: Float = 0
        let o = v[0]
        for i in 1..<(n - 1) {
            let e1 = v[i] - o, e2 = v[i + 1] - o
            let d = cross(e1, e2)
            let tri = 0.5 * d
            area += tri
            center += tri / 3 * (e1 + e2)
            let intx2 = e1.x * e1.x + e2.x * e1.x + e2.x * e2.x
            let inty2 = e1.y * e1.y + e2.y * e1.y + e2.y * e2.y
            rotI += (0.25 / 3 * d) * (intx2 + inty2)
        }
        guard area > 0 else { return Mass(mass: 0, center: h.centroid, inertia: 0) }
        let m = density * area
        center /= area
        let abs = o + center
        let iCentroid = density * rotI - m * dot(center, center)
        return Mass(mass: m, center: abs, inertia: iCentroid + m * dot(abs, abs))
    }

    static func extents(_ h: P2Hull, localCenter: V2) -> (min: Float, max: Float) {
        var maxE: Float = 0
        for p in h.points { maxE = max(maxE, length(p - localCenter)) }
        if h.points.count <= 2 { return (h.radius > 0 ? h.radius : 0, maxE + h.radius) }
        var minE = Float.infinity
        for i in 0..<h.points.count { minE = min(minE, dot(h.normals[i], h.points[i] - h.centroid)) }
        return (minE + h.radius, maxE + h.radius)
    }
}
