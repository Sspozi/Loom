import LoomSIMD

extension TerrainGrid {
    func ray(_ o: F3, _ d: F3) -> (distance: Float, normal: F3)? {
        guard o.x.isFinite, o.y.isFinite, o.z.isFinite, d.x.isFinite, d.y.isFinite, d.z.isFinite else { return nil }
        if d.x == 0 && d.z == 0 {
            guard d.y != 0, let hit = surface(o.x, o.z) else { return nil }
            let t = (hit.height - o.y) / d.y
            return t >= 0 && t.isFinite ? (t, hit.normal) : nil
        }
        var start: Float = 0, end = Float.greatestFiniteMagnitude
        for (p, v, low, high) in [(o.x, d.x, originX, -originX), (o.z, d.z, originZ, -originZ)] {
            if v == 0 {
                if p < low || p > high { return nil }
            } else {
                let a = (low - p) / v, b = (high - p) / v
                start = max(start, min(a, b))
                end = min(end, max(a, b))
            }
        }
        guard start <= end, start.isFinite else { return nil }
        let entry = o + d * start
        func index(_ p: Float, _ origin: Float, _ count: Int) -> Int? {
            guard p.isFinite else { return nil }
            return Int(max(0, min(Float(count - 1), (p - origin) / cell)))
        }
        guard var i = index(entry.x, originX, width), var j = index(entry.z, originZ, depth) else { return nil }
        let dx = d.x > 0 ? 1 : -1, dz = d.z > 0 ? 1 : -1
        var previous: Float?
        var wallNormal = F3.zero
        while i >= 0 && i < width && j >= 0 && j < depth {
            let a = point(i, sample(i, j), j)
            let tx = d.x == 0 ? Float.infinity : (originX + Float(i + (dx > 0 ? 1 : 0)) * cell - o.x) / d.x
            let tz = d.z == 0 ? Float.infinity : (originZ + Float(j + (dz > 0 ? 1 : 0)) * cell - o.z) / d.z
            let next = min(tx, tz, end)
            if blocks {
                let y = o.y + d.y * start
                if let previous, previous != a.y, y >= min(previous, a.y), y <= max(previous, a.y) {
                    return (start, previous < a.y ? wallNormal : -wallNormal)
                }
                if d.y != 0 {
                    let t = (a.y - o.y) / d.y
                    if t >= start && t <= next { return (t, F3(0, 1, 0)) }
                }
                previous = a.y
            } else {
                let b = sample(i + 1, j), c = sample(i, j + 1), far = sample(i + 1, j + 1)
                var best: (Float, F3)?
                for upper in [false, true] {
                    let n = upper ? F3(c - far, cell, b - far) : F3(a.y - b, cell, a.y - c)
                    let dot = simd_dot(d, n)
                    guard dot != 0 else { continue }
                    let anchor = upper ? point(i + 1, far, j + 1) : a
                    let t = simd_dot(anchor - o, n) / dot
                    guard t >= start, t <= next else { continue }
                    let p = o + d * t
                    let diagonal = (p.x - a.x) + (p.z - a.z)
                    if (upper ? diagonal >= cell : diagonal <= cell), best == nil || t < best!.0 {
                        best = (t, simd_normalize(n))
                    }
                }
                if let best { return best }
            }
            if next >= end { break }
            if tx <= tz { i += dx; wallNormal = F3(-Float(dx), 0, 0) }
            if tz <= tx { j += dz; wallNormal = F3(0, 0, -Float(dz)) }
            start = next
        }
        return nil
    }
}
