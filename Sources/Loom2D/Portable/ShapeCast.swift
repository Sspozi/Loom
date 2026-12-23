private typealias CastVector = SIMD2<Double>

private func castDot(_ a: CastVector, _ b: CastVector) -> Double { a.x * b.x + a.y * b.y }
private func castCross(_ a: CastVector, _ b: CastVector) -> Double { a.x * b.y - a.y * b.x }

private struct CastBoundary {
    let vertices: P2Vertices
    let count: Int
    private var index = 0
    private(set) var remaining: Int

    init(_ vertices: P2Vertices, _ count: Int) {
        self.vertices = vertices
        self.count = count
        remaining = count > 1 ? count : 0
        for i in 1..<count {
            let a = vertices[i], b = vertices[index]
            if a.y < b.y || (a.y == b.y && a.x < b.x) { index = i }
        }
    }

    var point: CastVector { CastVector(vertices[index]) }
    var edge: CastVector { CastVector(vertices[(index + 1) % count]) - point }

    func precedes(_ other: CastBoundary) -> Bool {
        if remaining == 0 { return false }
        if other.remaining == 0 { return true }
        let a = edge, b = other.edge
        let first = a.y > 0 || (a.y == 0 && a.x >= 0)
        let second = b.y > 0 || (b.y == 0 && b.x >= 0)
        return first != second ? first : castCross(a, b) >= 0
    }

    mutating func advance() {
        index = (index + 1) % count
        remaining -= 1
    }
}

struct P2ShapeCast {
    private let reflected: CastBoundary
    private let origin: CastVector
    private let radius: Double
    private let motion: CastVector
    private let speedSquared: Double

    init(_ vertices: P2Vertices, count: Int, radius: Float, from: V2, translation: V2) {
        reflected = CastBoundary(P2Vertices(x: -vertices.x, y: -vertices.y), count)
        origin = CastVector(from)
        self.radius = Double(radius)
        motion = CastVector(translation)
        speedSquared = castDot(motion, motion)
    }

    func hit(_ obstacle: P2Poly, at transform: P2Transform, limit: Float) -> (fraction: Float, normal: V2)? {
        var a = CastBoundary(obstacle.v.rotated(transform.q), obstacle.count)
        var b = reflected
        let offset = CastVector(transform.p) - origin
        let r = radius + Double(obstacle.radius)
        var best = Double(limit)
        var normal = CastVector.zero
        var inside = true
        var hasEdge = false
        var closest = CastVector.zero
        var closestFaceNormal: CastVector?
        var distanceSquared = Double.infinity
        var p = offset + a.point + b.point
        repeat {
            let lateral = castCross(motion, p)
            let discriminant = r * r * speedSquared - lateral * lateral
            if discriminant >= 0 {
                let t = (castDot(motion, p) - discriminant.squareRoot()) / speedSquared
                if t >= 0 && t < best {
                    best = t
                    normal = r > 0 ? (motion * t - p) / r : -motion / speedSquared.squareRoot()
                }
            }
            let vertexDistance = castDot(p, p)
            if vertexDistance < distanceSquared {
                closest = p
                closestFaceNormal = nil
                distanceSquared = vertexDistance
            }
            if a.remaining + b.remaining == 0 { break }
            if a.precedes(b) { a.advance() } else { b.advance() }
            let next = offset + a.point + b.point
            let edge = next - p
            let lengthSquared = castDot(edge, edge)
            if lengthSquared > 0 {
                hasEdge = true
                let outward = CastVector(edge.y, -edge.x) / lengthSquared.squareRoot()
                let plane = castDot(outward, p)
                if plane <= 0 { inside = false }
                let projection = -castDot(p, edge)
                if projection >= 0 && projection <= lengthSquared && plane * plane < distanceSquared {
                    closest = plane * outward
                    closestFaceNormal = outward
                    distanceSquared = plane * plane
                }
                let speed = castDot(outward, motion)
                if speed < 0 {
                    let t = (plane + r) / speed
                    if t >= 0 && t < best {
                        let along = castDot(motion * t - p, edge)
                        if along >= 0 && along <= lengthSquared {
                            best = t
                            normal = outward
                        }
                    }
                }
            }
            p = next
        } while a.remaining + b.remaining > 0
        let initialReach = r + Double(p2LinearSlop)
        let touching = distanceSquared <= initialReach * initialReach
        if touching, let closestFaceNormal { return (0, V2(closestFaceNormal)) }
        if (inside && hasEdge) || touching {
            let n = (!inside || !hasEdge) && distanceSquared > 1e-12 ? -closest / distanceSquared.squareRoot() : -motion / speedSquared.squareRoot()
            return (0, V2(n))
        }
        guard Float(best) < limit else { return nil }
        return (Float(best), V2(normal))
    }
}
