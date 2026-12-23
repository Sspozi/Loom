import Foundation
import LoomCore
import LoomGame
import LoomSIMD

extension Scene3DGame {
    func navMesh(_ scene: Scene3DModel) -> LoomNavMesh? {
        let nodes = scene.navigationNodes()
        var hasher = Hasher()
        var count = 0
        let box = MeshLibrary.primitive("box"), plane = MeshLibrary.primitive("plane")
        for n in nodes where n.hasBounds {
            count += 1
            for column in 0..<4 {
                let v = n.instance[column]
                hasher.combine(v.x.bitPattern)
                hasher.combine(v.y.bitPattern)
                hasher.combine(v.z.bitPattern)
                hasher.combine(v.w.bitPattern)
            }
            hasher.combine(n.mesh === box)
            hasher.combine(n.mesh === plane)
            hasher.combine(n.lo)
            hasher.combine(n.hi)
        }
        hasher.combine(count)
        let signature = hasher.finalize()
        if count == 0 {
            nav = nil
            navSignature = 0
            return nil
        }
        if let nav, signature == navSignature { return nav }
        navPolygons.removeAll(keepingCapacity: true)
        for n in nodes where n.hasBounds && navPolygons.count < LoomNavMesh.maxPolygons {
            let corners: [F3]
            if n.mesh === box || n.mesh === plane {
                let y: Float = n.mesh === box ? 0.5 : 0
                corners = [F3(-0.5, y, 0.5), F3(0.5, y, 0.5), F3(0.5, y, -0.5), F3(-0.5, y, -0.5)].map { c in
                    let w = n.instance * F4(c, 1)
                    return F3(w.x, w.y, w.z)
                }
            } else {
                corners = [F3(n.lo.x, n.hi.y, n.hi.z), F3(n.hi.x, n.hi.y, n.hi.z), F3(n.hi.x, n.hi.y, n.lo.z), F3(n.lo.x, n.hi.y, n.lo.z)]
            }
            navPolygons.append(corners)
        }
        let built = LoomNavMesh(polygons: navPolygons, climb: 0.35, weld: 0.05)
        nav = built
        navSignature = signature
        return built
    }

    func navPath(_ scene: Scene3DModel, _ a: F3, _ b: F3) -> [F3]? {
        guard let nav = navMesh(scene), nav.findPath(from: a, to: b, into: &path) else { return nil }
        return path
    }

    func navGrid(_ id: String, scene: Scene3DModel, limits: NavLimits3D) -> LoomNavGrid? {
        guard let node = scene.node(id), case let .record(r) = node.spec, r["kind"]?.asString == "navgrid",
              case let .record(spec)? = r["navgrid"] else {
            navGrids[id] = nil
            return nil
        }
        let value = Value.record(spec)
        if let cached = navGrids[id], cached.spec == value { return cached.grid }
        guard let frame = NavGrid3D.frame(spec) else {
            navGrids[id] = nil
            return nil
        }
        let blocked = NavGrid3D.shapes(spec["blocked"], limit: limits.shapes)
        let open = NavGrid3D.shapes(spec["open"], limit: max(0, limits.shapes - blocked.count))
        if let cached = navGrids[id], cached.grid.originX == frame.origin.x, cached.grid.originZ == frame.origin.y,
           cached.grid.sizeX == frame.size.x, cached.grid.sizeZ == frame.size.y, cached.grid.cell == frame.cell {
            cached.grid.update(blocked: blocked, open: open)
            cached.spec = value
            return cached.grid
        }
        guard let grid = LoomNavGrid(originX: frame.origin.x, originZ: frame.origin.y, sizeX: frame.size.x, sizeZ: frame.size.y, cell: frame.cell, maxCells: limits.cells) else {
            navGrids[id] = nil
            return nil
        }
        grid.update(blocked: blocked, open: open)
        if navGrids[id] == nil && navGrids.count >= 8 {
            for key in Array(navGrids.keys) where scene.node(key) == nil { navGrids[key] = nil }
            if navGrids.count >= 8 { navGrids.removeAll() }
        }
        navGrids[id] = NavGrid3D(spec: value, grid: grid)
        return grid
    }

    func queryNav(_ name: String, _ args: [Value], scene: Scene3DModel, trust: LoomTrust, now: Double) -> Value? {
        guard name == "g3d.path" || name == "g3d.reachable" || name == "g3d.nearestFree" else { return nil }
        let limits = NavLimits3D.forTrust(trust)
        guard let id = args.first?.asString, navBudget.admit(limits, now: now) else { return .null }
        let previous = navGrids[id]?.grid
        let before = previous?.work ?? 0
        guard let grid = navGrid(id, scene: scene, limits: limits) else { return .null }
        let base = previous === grid ? before : 0
        defer { navBudget.work -= Double(max(0, grid.work - base)) }
        func radius(_ i: Int) -> Float { args.count > i ? args[i].clampedFloat(limit: 1e6) ?? 0 : 0 }
        func pair(_ p: SIMD2<Float>) -> Value { .list([Scene3DModel.rounded(p.x), Scene3DModel.rounded(p.y)]) }
        switch name {
        case "g3d.path":
            guard args.count >= 3, let from = NavGrid3D.point(args[1]), let to = NavGrid3D.point(args[2]),
                  let path = grid.path(from: from, to: to, radius: radius(3), maxExpanded: limits.expanded, smoothingWork: limits.expanded * 2) else { return .null }
            return .list(path.points.map(pair))
        case "g3d.reachable":
            guard args.count >= 3, let from = NavGrid3D.point(args[1]), let to = NavGrid3D.point(args[2]) else { return .null }
            return .bool(grid.reachable(from: from, to: to, radius: radius(3)))
        default:
            guard args.count >= 2, let point = NavGrid3D.point(args[1]), let free = grid.nearestFree(point, radius: radius(2)) else { return .null }
            return pair(free)
        }
    }
}
