import LoomSIMD

enum TerrainVisibility {
    case unknown, hidden, shadow, color

    init(planes: [F4], lo: F3, hi: F3, margin: Float) {
        let center = (lo + hi) * 0.5, extent = (hi - lo) * 0.5
        self = .color
        for plane in planes {
            let n = F3(plane.x, plane.y, plane.z)
            let distance = (simd_dot(n, center) + plane.w) + simd_dot(simd_abs(n), extent)
            if distance < -margin { self = .hidden; return }
            if distance < 0 { self = .shadow }
        }
    }
}

struct TerrainShadowRect: Equatable {
    var lo = SIMD2<Int>(repeating: 0)
    var hi = SIMD2<Int>(repeating: 0)

    var empty: Bool { hi.x <= lo.x || hi.y <= lo.y }

    func overlaps(_ other: Self) -> Bool {
        !empty && !other.empty && lo.x < other.hi.x && lo.y < other.hi.y && hi.x > other.lo.x && hi.y > other.lo.y
    }

    mutating func include(_ rect: Self) {
        guard !rect.empty else { return }
        if empty { self = rect; return }
        lo = SIMD2(min(lo.x, rect.lo.x), min(lo.y, rect.lo.y))
        hi = SIMD2(max(hi.x, rect.hi.x), max(hi.y, rect.hi.y))
    }

    static func projected(_ lo: F3, _ hi: F3, light: M4, size: Int) -> Self {
        let (a, b) = M3D.transformBounds(light, lo, hi)
        let half = Float(size) * 0.5
        func pixel(_ value: Float, lower: Bool) -> Int {
            guard value.isFinite else { return lower ? 0 : size }
            let rounded = lower ? value.rounded(.down) - 1 : value.rounded(.up) + 1
            return Int(max(0, min(Float(size), rounded)))
        }
        return Self(lo: SIMD2(pixel((1 + a.x) * half, lower: true), pixel((1 - b.y) * half, lower: true)),
                    hi: SIMD2(pixel((1 + b.x) * half, lower: false), pixel((1 - a.y) * half, lower: false)))
    }
}

final class TerrainShadows {
    private struct Caster {
        let node: ObjectIdentifier
        let transform: M4
        let rect: TerrainShadowRect
        let batch: Int
    }

    private var casters: [Caster] = []
    private var light: M4?
    private var size = 0

    func invalidate() { light = nil }

    func update(main: [Node3D], fringe: [Node3D], light: M4, size: Int, scene: Scene3DModel) -> TerrainShadowRect? {
        var full = self.light.map { !simd_equal($0, light) } ?? true
        full = full || size != self.size
        var dirty = TerrainShadowRect()
        var index = 0
        func visit(_ n: Node3D) {
            guard n.castShadow else { return }
            defer { index += 1 }
            let id = ObjectIdentifier(n)
            if index < casters.count {
                let old = casters[index]
                if !full && old.node == id && old.batch == n.batch && simd_equal(old.transform, n.instance) { return }
                dirty.include(old.rect)
            }
            let rect = TerrainShadowRect.projected(n.lo, n.hi, light: light, size: size)
            dirty.include(rect)
            let state = Caster(node: id, transform: n.instance, rect: rect, batch: n.batch)
            if index == casters.count { casters.append(state) } else { casters[index] = state }
        }
        for n in main { visit(n) }
        for n in fringe { visit(n) }
        if index < casters.count {
            for old in casters[index...] { dirty.include(old.rect) }
            casters.removeLast(casters.count - index)
        }
        self.light = light
        self.size = size
        if full || (dirty.hi.x - dirty.lo.x) * (dirty.hi.y - dirty.lo.y) > size * size / 2 { return nil }
        if !dirty.empty {
            for caster in casters where dirty.overlaps(caster.rect) { scene.batches[caster.batch].shadowDirty = true }
        }
        return dirty
    }
}
