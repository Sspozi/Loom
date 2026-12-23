import Foundation
import LoomSIMD
import LoomGame

extension P2World {
    public func castBox(halfSize: V2, radius: Float = 0, from: V2, translation d: V2, ignore: Int32, category: UInt32, mask: UInt32, oneWay: Bool) -> LoomCastHit? {
        castBox(halfSize: halfSize, radius: radius, from: from, translation: d, ignore: ignore, category: category, mask: mask, oneWay: oneWay, ignoringSeparatingInitialHits: false)
    }

    func castBox(halfSize: V2, radius: Float = 0, from: V2, translation d: V2, ignore: Int32, category: UInt32, mask: UInt32, oneWay: Bool, ignoringSeparatingInitialHits: Bool) -> LoomCastHit? {
        let move = length(d)
        guard p2Valid(from), p2Valid(d), move > 1e-9,
              p2Valid(halfSize), halfSize.x >= 0, halfSize.y >= 0,
              p2Valid(radius), radius >= 0 else { return nil }
        let inflate = halfSize + V2(radius, radius)
        let lo = vmin(from, from + d) - inflate, hi = vmax(from, from + d) + inflate
        queryResults.removeAll()
        let box = P2AABB(lower: lo, upper: hi)
        staticTree.query(box, into: &queryResults)
        dynamicTree.query(box, into: &queryResults)
        var best: LoomCastHit?
        var limit: Float = 1
        var vertices = P2Vertices()
        vertices[0] = -halfSize
        let count: Int
        if halfSize.x == 0 || halfSize.y == 0 {
            vertices[1] = halfSize
            count = halfSize == .zero ? 1 : 2
        } else {
            vertices[1] = V2(halfSize.x, -halfSize.y)
            vertices[2] = halfSize
            vertices[3] = V2(-halfSize.x, halfSize.y)
            count = 4
        }
        let cast = P2ShapeCast(vertices, count: count, radius: radius, from: from, translation: d)
        for k in 0..<queryResults.count {
            let s = queryResults[k]
            let sh = shapes[s]
            guard sh.body != ignore, sh.flags & ShapeFlags.sensor == 0, sh.category & mask != 0, category & sh.mask != 0 else { continue }
            let isOneWay = sh.flags & ShapeFlags.oneWay != 0
            if isOneWay && !oneWay { continue }
            guard var hit = castHit(cast, against: s, limit: limit) else { continue }
            if isOneWay {
                if hit.fraction == 0 {
                    guard d.y > 0 else { continue }
                    if let normal = slopedOneWayNormal(s, halfSize: halfSize, radius: radius, from: from, translation: d) {
                        hit.normal = normal
                    } else {
                        let bounds = shapeAABB(s, sims[sh.body].transform)
                        guard hit.normal.y <= -0.5, dot(d, hit.normal) < 0, from.y + inflate.y <= bounds.lower.y,
                              from.x + halfSize.x > bounds.lower.x + sh.radius, from.x - halfSize.x < bounds.upper.x - sh.radius else { continue }
                        hit.normal = V2(0, -1)
                    }
                } else if hit.normal.y > -0.5 {
                    continue
                }
            }
            if ignoringSeparatingInitialHits && hit.fraction == 0 && dot(d, hit.normal) >= -1e-5 * move { continue }
            limit = hit.fraction
            best = LoomCastHit(fraction: hit.fraction, normal: hit.normal, body: sh.body, velocity: sims[sh.body].type == .static ? .zero : states[sh.body].v, oneWay: isOneWay)
            if limit == 0 { break }
        }
        return best
    }

    private func slopedOneWayNormal(_ shape: Int32, halfSize: V2, radius: Float, from: V2, translation: V2) -> V2? {
        let data = shapes[shape]
        let count = Int(data.count)
        guard count > 1 else { return nil }
        let transform = sims[data.body].transform
        let vertices = worldPoly(shape, P2Transform(q: transform.q))
        let center = SIMD2<Double>(from) - SIMD2<Double>(transform.p)
        let halfExtent = SIMD2<Double>(halfSize)
        let combinedRadius = Double(radius) + Double(data.radius)
        let approachTolerance = max(abs(translation.x), abs(translation.y)).ulp
        var nearest = Double(p2LinearSlop)
        var result: V2?
        for i in 0..<count {
            let a = SIMD2<Double>(vertices[i])
            let edge = SIMD2<Double>(vertices[(i + 1) % count]) - a
            guard edge.x > 0, edge.y != 0 else { continue }
            let edgeLengthSquared = (edge * edge).sum()
            let edgeLength = edgeLengthSquared.squareRoot()
            let outward = SIMD2(edge.y, -edge.x)
            let normal = V2(outward / edgeLength)
            guard normal.y <= -0.5, dot(translation, normal) < -approachTolerance else { continue }
            let corner = SIMD2(outward.x > 0 ? -halfExtent.x : halfExtent.x, halfExtent.y)
            let relative = (center - a) + corner
            let separation = ((relative * outward).sum() - combinedRadius * edgeLength) / edgeLength
            guard separation >= 0, separation <= nearest else { continue }
            let along = (relative * edge).sum()
            guard along > 0, along < edgeLengthSquared else { continue }
            nearest = separation
            result = normal
        }
        return result
    }
}

struct P2PlatformerWorld: LoomPlatformerWorld {
    unowned let world: P2World
    let body: Int32
    let category: UInt32
    let mask: UInt32

    func cast(halfSize: SIMD2<Float>, from: SIMD2<Float>, by: SIMD2<Float>, oneWay: Bool) -> LoomCastHit? {
        world.castBox(halfSize: halfSize, from: from, translation: by, ignore: body, category: category, mask: mask, oneWay: oneWay, ignoringSeparatingInitialHits: true)
    }
}
