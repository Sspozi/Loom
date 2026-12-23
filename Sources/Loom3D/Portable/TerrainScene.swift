import Foundation
import Loom3DPhysics
import LoomCore
import LoomSIMD

final class TerrainAsset {
    let value: Value
    let grid: TerrainGrid
    private static let queue = DispatchQueue(label: "loom.terrain.heights", qos: .userInitiated)
    private let lock = NSLock()
    private var started = false
    private var heights: [Float]?
    private var ranges: [SIMD2<Float>]?
    var initialRanges: [SIMD2<Float>]? { lock.withLock { ranges } }
    var meshes: [Int: MeshEntry] = [:]

    init(_ value: Value, _ record: LoomRecord, trust: LoomTrust) {
        self.value = value
        grid = TerrainGrid(record, trust: trust, prepare: false)
    }

    func preparedHeights(forPhysics: Bool) -> [Float]? {
        if !started {
            started = true
            if grid.preparesInBackground {
                Self.queue.async { [weak self] in
                    guard let self else { return }
                    let result = self.grid.makeHeights()
                    var grid = self.grid
                    grid.useHeights(result)
                    let ranges = forPhysics ? grid.samples?.patchHeightRanges() : nil
                    self.lock.withLock {
                        self.ranges = ranges
                        self.heights = result
                    }
                }
            } else {
                heights = grid.makeHeights()
            }
        }
        return lock.withLock { heights }
    }
}

private final class TerrainMeshBatch {
    typealias Tile = (index: Int, entry: MeshEntry)
    private static let queue = DispatchQueue(label: "loom.terrain.meshes", qos: .userInitiated, attributes: .concurrent)
    private static let slots = DispatchSemaphore(value: 2)
    private static let pageSize = 16
    static let capacity = pageSize * 2
    private let lock = NSLock()
    private var pages: [[Tile]]
    private var remaining: Int

    private init(lanes: Int) {
        pages = Array(repeating: [], count: lanes)
        remaining = lanes
    }

    static func start(grid: TerrainGrid, indices: [Int], bases: [Int: TerrainBaseVertices], original: [Float]?) -> TerrainMeshBatch? {
        guard let samples = grid.samples, !indices.isEmpty, indices.count <= capacity,
              indices.allSatisfy({ $0 >= 0 && $0 < grid.chunksX * grid.chunksZ }),
              slots.wait(timeout: .now()) == .success else { return nil }
        let lanes = (indices.count + pageSize - 1) / pageSize
        let batch = TerrainMeshBatch(lanes: lanes)
        let original = original.flatMap { $0.count == samples.heights.count ? $0 : nil }
        let bases = bases.filter { _, base in
            Int(base.offset) <= base.upload.vertexBytes / MemoryLayout<UInt32>.stride - TerrainTile.smoothWordCount
        }
        var snapshot = grid
        snapshot.useHeights(samples.heights)
        let immutable = snapshot
        queue.async {
            func build(_ lane: Int) {
                let start = lane * pageSize
                let tiles = makePage(immutable, indices[start..<min(start + pageSize, indices.count)], bases: bases, original: original)
                batch.lock.withLock {
                    batch.pages[lane] = tiles
                    batch.remaining -= 1
                }
            }
            if immutable.width * immutable.depth <= 256 * 256 {
                for lane in 0..<lanes { build(lane) }
            } else {
                DispatchQueue.concurrentPerform(iterations: lanes, execute: build)
            }
            slots.signal()
        }
        return batch
    }

    private static func makePage(_ grid: TerrainGrid, _ indices: ArraySlice<Int>, bases: [Int: TerrainBaseVertices], original: [Float]?) -> [Tile] {
        if let original, indices.contains(where: { bases[$0] != nil }) {
            var remaining = Array(indices)
            var result: [Tile] = []
            while let first = remaining.first {
                let base = bases[first]
                let group = remaining.filter { bases[$0]?.upload === base?.upload }
                remaining.removeAll { bases[$0]?.upload === base?.upload }
                result += buildPage(grid, group[...], base: base, bases: bases, original: original)
            }
            return result
        }
        return buildPage(grid, indices, base: nil, bases: [:], original: nil)
    }

    private static func buildPage(_ grid: TerrainGrid, _ indices: ArraySlice<Int>, base: TerrainBaseVertices?,
                                  bases: [Int: TerrainBaseVertices], original: [Float]?) -> [Tile] {
        var tiles: [Tile] = []
        var words: [UInt32] = []
        if !grid.blocks {
            words.reserveCapacity(indices.count * TerrainTile.smoothWordCount)
        }
        var slices: [MeshEntry] = []
        var edits: [UInt32] = [], editOffsets: [UInt32] = []
        for index in indices {
            let tile = TerrainTile(grid, chunk: index)
            let entry: MeshEntry
            if tile.fullSmooth {
                let offset = UInt32(words.count)
                entry = tile.appendSmooth(to: &words)
                entry.vertexOffset = offset
                if let original, let source = bases[index] {
                    editOffsets.append(UInt32(edits.count))
                    tile.appendEdit(original: original, source: source.offset, packed: words, offset: Int(offset), to: &edits)
                }
                slices.append(entry)
            } else if grid.blocks {
                entry = tile.blockEntry()
            } else {
                entry = MeshEntry(tile.mesh())
                entry.geometry = .terrain
            }
            tiles.append((index, entry))
        }
        if !slices.isEmpty {
            let page = MeshEntry(lo: .zero, hi: .zero, triangles: TerrainGrid.chunkSide * TerrainGrid.chunkSide * 2)
            page.terrainWords = words
            page.geometry = .smoothPage
            if let base, editOffsets.count == slices.count && edits.count < words.count * 3 / 4 {
                page.terrainBase = base
                page.terrainWords = edits
                for (slice, offset) in zip(slices, editOffsets) { slice.vertexOffset = offset }
            }
            for slice in slices { slice.terrainPage = page }
        }
        return tiles
    }

    var completed: [[Tile]]? { lock.withLock { remaining == 0 ? pages : nil } }
}

final class TerrainInstance {
    let asset: TerrainAsset
    var grid: TerrainGrid
    var chunks: [Node3D] = []
    var pending: [Int] = []
    var edited = Set<Int>()
    private var batch: TerrainMeshBatch?
    var hasWork: Bool { !pending.isEmpty || batch != nil }
    var colliderShapes: [Int32] = []
    var colliderScale = F3.zero
    var boundsTransform: M4?
    var boundsShown = true
    private var worldBounds: (F3, F3)?

    init(_ asset: TerrainAsset) {
        self.asset = asset
        grid = asset.grid
    }

    func cancelMeshes() {
        pending.removeAll()
        batch = nil
    }

    func invalidate(_ indices: Set<Int>) {
        edited.formUnion(indices)
        let added = indices.subtracting(pending).sorted(by: >)
        pending.insert(contentsOf: added, at: 0)
    }

    func advanceMeshes() -> Bool {
        var changed = false
        if let batch {
            guard let pages = batch.completed else { return false }
            for tiles in pages {
                for (index, entry) in tiles {
                    if edited.contains(index) {
                        chunks[index].setTerrainMesh(entry)
                    } else {
                        let shared = asset.meshes[index] ?? entry
                        asset.meshes[index] = shared
                        chunks[index].setTerrainMesh(shared)
                    }
                }
            }
            self.batch = nil
            changed = true
        }
        var requested: [Int] = []
        for _ in 0..<min(pending.count, TerrainMeshBatch.capacity) {
            let index = pending.removeLast()
            if !edited.contains(index), let shared = asset.meshes[index] {
                chunks[index].setTerrainMesh(shared)
                changed = true
            } else {
                requested.append(index)
            }
        }
        if !requested.isEmpty {
            var bases: [Int: TerrainBaseVertices] = [:]
            if !grid.blocks && !edited.isEmpty {
                for index in requested where edited.contains(index) {
                    if let tile = asset.meshes[index], let upload = tile.terrainPage?.upload as? TerrainUpload3D {
                        bases[index] = .init(upload: upload, offset: tile.vertexOffset)
                    }
                }
            }
            let original = bases.isEmpty ? nil : asset.preparedHeights(forPhysics: false)
            batch = TerrainMeshBatch.start(grid: grid, indices: requested, bases: bases, original: original)
            if batch == nil { pending.append(contentsOf: requested.reversed()) }
        }
        if changed { boundsTransform = nil }
        return changed
    }

    func updateBounds(of owner: Node3D) {
        let transform = owner.terrainMatrix
        if boundsTransform.map({ simd_equal($0, transform) }) != true || boundsShown != owner.shown {
            boundsTransform = transform
            boundsShown = owner.shown
            worldBounds = nil
            for chunk in chunks {
                chunk.terrainVisibility = .unknown
                chunk.world = owner.world
                chunk.instance = transform
                chunk.hasBounds = owner.shown && chunk.visible && chunk.mesh != nil
                guard chunk.hasBounds, let mesh = chunk.mesh else { continue }
                (chunk.lo, chunk.hi) = M3D.transformBounds(transform, mesh.lo, mesh.hi)
                if let (lo, hi) = worldBounds {
                    worldBounds = (simd_min(lo, chunk.lo), simd_max(hi, chunk.hi))
                } else {
                    worldBounds = (chunk.lo, chunk.hi)
                }
            }
        }
        if let (lo, hi) = worldBounds {
            owner.lo = lo
            owner.hi = hi
            owner.hasBounds = true
        }
    }
}

extension Scene3DModel {
    func applyTerrain(_ n: Node3D, _ value: Value) {
        guard n.terrain?.asset.value != value, case let .record(record) = value else { return }
        let asset: TerrainAsset
        if let cached = terrainAssets[value] {
            asset = cached
        } else {
            asset = TerrainAsset(value, record, trust: trust)
            if terrainAssets.count >= 4 { terrainAssets.removeAll() }
            terrainAssets[value] = asset
        }
        n.terrain = TerrainInstance(asset)
        n.bodyDirty = true
        bodiesChanged = true
        structureDirty = true
    }

    func appendTerrain(_ n: Node3D, parent: Int, out: inout [Node3D], cellBudget: inout Int) {
        guard let terrain = n.terrain, let element = n.element else { return }
        let grid = terrain.grid
        let count = grid.chunksX * grid.chunksZ
        guard grid.width * grid.depth <= cellBudget, count <= limits.nodes - out.count else {
            droppedNodes += count
            terrain.chunks.removeAll()
            terrain.boundsTransform = nil
            terrain.cancelMeshes()
            return
        }
        cellBudget -= grid.width * grid.depth
        terrains.append(n)
        if terrain.grid.samples == nil, let heights = terrain.asset.preparedHeights(forPhysics: n.bodySpec != .null) {
            terrain.grid.useHeights(heights)
        }
        if terrain.chunks.isEmpty {
            terrain.chunks = (0..<count).map { _ in Node3D(element) }
            terrain.pending = Array((0..<count).reversed())
        }
        if let first = terrain.chunks.first, first.kind != .mesh || first.parent != parent || first.id != n.id ||
            first.size != n.size || first.visible != n.visible || first.color != n.color || first.material != n.material || first.glyph != n.glyph ||
            first.roughness != n.roughness || first.metalness != n.metalness || first.castShadow != n.castShadow ||
            first.receiveShadow != n.receiveShadow || first.asciiStyle != n.asciiStyle || first.asciiExposure != n.asciiExposure || first.asciiFill != n.asciiFill || first.asciiEdges != n.asciiEdges {
            terrain.boundsTransform = nil
            for chunk in terrain.chunks {
                chunk.kind = .mesh
                chunk.id = n.id
                chunk.parent = parent
                chunk.size = n.size
                chunk.visible = n.visible
                chunk.color = n.color
                chunk.material = n.material
                chunk.glyph = n.glyph
                chunk.roughness = n.roughness
                chunk.metalness = n.metalness
                chunk.castShadow = n.castShadow
                chunk.receiveShadow = n.receiveShadow
                chunk.asciiStyle = n.asciiStyle
                chunk.asciiExposure = n.asciiExposure
                chunk.asciiFill = n.asciiFill
                chunk.asciiEdges = n.asciiEdges
            }
        }
        out.append(contentsOf: terrain.chunks)
        hasTerrainWork = hasTerrainWork || terrain.hasWork
    }

    func prepareTerrainHeights() -> Bool {
        var ready = true
        for owner in terrains {
            guard let terrain = owner.terrain, terrain.grid.samples == nil else { continue }
            if let heights = terrain.asset.preparedHeights(forPhysics: owner.bodySpec != .null) {
                terrain.grid.useHeights(heights)
                if owner.bodySpec != .null { bodiesChanged = true }
            } else {
                ready = false
            }
        }
        return ready
    }

    func buildTerrainChunks() {
        hasTerrainWork = false
        var installed = false
        let start = nextTerrainMesh
        for offset in terrains.indices {
            let i = (start + offset) % terrains.count
            guard let terrain = terrains[i].terrain else { continue }
            if !installed && terrain.hasWork {
                installed = terrain.advanceMeshes()
                if installed {
                    batchesDirty = true
                    nextTerrainMesh = (i + 1) % terrains.count
                }
            }
            hasTerrainWork = hasTerrainWork || terrain.hasWork
        }
    }

    func terrainNode(_ id: String?) -> Node3D? {
        if let id { return node(id).flatMap { $0.terrain?.chunks.isEmpty == false ? $0 : nil } }
        return terrains.first
    }

    func terrainSurface(_ n: Node3D, x: Float, z: Float) -> (point: F3, normal: F3)? {
        guard let grid = n.terrain?.grid, grid.samples != nil, x.isFinite, z.isFinite else { return nil }
        let matrix = n.terrainMatrix
        let inv = matrix.inverse
        let d = -inv.columns.1.xyz
        let local: F3
        let faceNormal: F3
        if d.x == 0 && d.z == 0 {
            let o = (inv * F4(x, 0, z, 1)).xyz
            guard let hit = grid.surface(o.x, o.z) else { return nil }
            local = F3(o.x, hit.height, o.z)
            faceNormal = hit.normal
        } else {
            let bounds = M3D.transformBounds(matrix, F3(grid.originX, -1100, grid.originZ), F3(-grid.originX, 1100, -grid.originZ))
            let y = bounds.1.y + max(1, abs(bounds.1.y) * Float.ulpOfOne * 2)
            let o = (inv * F4(x, y, z, 1)).xyz
            guard let hit = grid.ray(o, d) else { return nil }
            local = o + d * hit.distance
            faceNormal = hit.normal
        }
        let p = matrix * F4(local, 1)
        let normal = simd_normalize((inv.transpose * F4(faceNormal, 0)).xyz)
        return (p.xyz, normal)
    }

    func sculpt(_ n: Node3D, x: Float, z: Float, radius: Float, amount: Float) -> Set<Int> {
        guard let terrain = n.terrain, terrain.grid.samples != nil else { return [] }
        let changed = terrain.grid.sculpt(x: x, z: z, radius: radius, amount: amount, transform: n.terrainMatrix)
        guard !changed.isEmpty else { return [] }
        terrain.invalidate(changed)
        hasTerrainWork = true
        return changed
    }
}

extension Node3D {
    fileprivate func setTerrainMesh(_ entry: MeshEntry) {
        mesh = entry
        meshOffset = entry.vertexOffset
        if let page = entry.terrainPage {
            meshFlags = page.terrainBase == nil ? 64 : 64 | (1 << 25)
        } else {
            meshFlags = entry.packedQuads ? 1 << 24 : 1 << 26
        }
    }

    var terrainMatrix: M4 {
        var m = world
        m.columns.0 *= size.x
        m.columns.1 *= size.y
        m.columns.2 *= size.z
        return m
    }
}

private extension SIMD4 where Scalar == Float {
    var xyz: F3 { F3(x, y, z) }
}

extension ScenePhysics {
    func terrainSupports(_ node: Node3D, x: Float, z: Float, radius: Float, scene: Scene3DModel) -> [Int32: F3] {
        guard node.body >= 0 else { return [:] }
        var supports: [Int32: F3] = [:]
        world.visitTouching(node.body) { body, normal, p, _ in
            guard normal.y < 0, self.world.bodyType(body) == .dynamic, supports[body] == nil,
                  simd_length_squared(SIMD2(p.x - x, p.z - z)) <= radius * radius,
                  let surface = scene.terrainSurface(node, x: p.x, z: p.z) else { return }
            supports[body] = surface.point
        }
        return supports
    }

    func wakeTerrainSupports(_ supports: [Int32: F3], on node: Node3D, scene: Scene3DModel) {
        for (body, p) in supports {
            if let new = scene.terrainSurface(node, x: p.x, z: p.z), new.point.y > p.y, let n = owner(body) {
                var pose = world.transform(body)
                pose.p.y += new.point.y - p.y
                place(n, pose)
            }
            world.wake(body)
        }
        kicked = true
    }
}
