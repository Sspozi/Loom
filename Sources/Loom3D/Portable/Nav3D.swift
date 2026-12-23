import Foundation
import LoomCore
import LoomGame

struct NavLimits3D {
    let cells: Int
    let shapes: Int
    let expanded: Int
    let queriesPerSecond: Double
    let workPerSecond: Double

    static func forTrust(_ trust: LoomTrust) -> NavLimits3D {
        switch trust {
        case .untrusted: return NavLimits3D(cells: 65_536, shapes: 512, expanded: 20_000, queriesPerSecond: 120, workPerSecond: 250_000)
        case .user: return NavLimits3D(cells: 262_144, shapes: 4096, expanded: 100_000, queriesPerSecond: 1200, workPerSecond: 2_500_000)
        case .app: return NavLimits3D(cells: 1 << 20, shapes: 16_384, expanded: 400_000, queriesPerSecond: 12_000, workPerSecond: 25_000_000)
        }
    }
}

struct NavBudget3D {
    var queries: Double = 0
    var work: Double = 0
    var last: Double = -1

    mutating func admit(_ limits: NavLimits3D, now: Double) -> Bool {
        if last < 0 {
            queries = limits.queriesPerSecond
            work = limits.workPerSecond
            last = now
        }
        let elapsed = max(0, min(1, now - last))
        last = max(last, now)
        queries = min(limits.queriesPerSecond, queries + elapsed * limits.queriesPerSecond)
        work = min(limits.workPerSecond, work + elapsed * limits.workPerSecond)
        guard queries >= 1, work > 0 else { return false }
        queries -= 1
        return true
    }
}

final class NavGrid3D {
    var spec: Value
    let grid: LoomNavGrid

    init(spec: Value, grid: LoomNavGrid) {
        self.spec = spec
        self.grid = grid
    }

    static func point(_ v: Value?) -> SIMD2<Float>? {
        guard let list = v?.asList, list.count == 2 || list.count == 3 else { return nil }
        guard let x = list[0].clampedFloat(limit: 1e6), let z = list[list.count - 1].clampedFloat(limit: 1e6) else { return nil }
        return SIMD2(x, z)
    }

    static func shape(_ v: Value) -> LoomNavShape? {
        func number(_ v: Value?) -> Float? { v?.clampedFloat(limit: 1e6) }
        if let list = v.asList {
            let n = list.compactMap { number($0) }
            guard n.count == list.count else { return nil }
            switch n.count {
            case 3: return LoomNavShape(circleX: n[0], z: n[1], radius: n[2])
            case 4: return LoomNavShape(boxX: n[0], z: n[1], width: n[2], depth: n[3])
            case 5: return LoomNavShape(boxX: n[0], z: n[1], width: n[2], depth: n[3], degrees: n[4])
            default: return nil
            }
        }
        guard case let .record(r) = v, let x = number(r["x"]), let z = number(r["z"]) else { return nil }
        if let radius = number(r["r"] ?? r["radius"]) { return LoomNavShape(circleX: x, z: z, radius: radius) }
        guard let w = number(r["w"] ?? r["width"]), let d = number(r["d"] ?? r["depth"]) else { return nil }
        return LoomNavShape(boxX: x, z: z, width: w, depth: d, degrees: number(r["rot"] ?? r["rotation"]) ?? 0)
    }

    static func shapes(_ v: Value?, limit: Int) -> [LoomNavShape] {
        guard let list = v?.asList else { return [] }
        var out: [LoomNavShape] = []
        for item in list where out.count < limit {
            if let s = shape(item) { out.append(s) }
        }
        return out
    }

    static func frame(_ r: LoomRecord) -> (origin: SIMD2<Float>, size: SIMD2<Float>, cell: Float)? {
        let origin = point(r["origin"]) ?? SIMD2(0, 0)
        guard let size = point(r["size"]), size.x > 0, size.y > 0 else { return nil }
        let cell = r["cell"]?.clampedFloat(in: 0.05...10) ?? 0.5
        return (origin, size, cell)
    }
}
