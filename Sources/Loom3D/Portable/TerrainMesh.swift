import LoomSIMD

struct TerrainTile {
    let grid: TerrainGrid
    let x: Range<Int>
    let z: Range<Int>
    private let stride: Int
    private let halo: [Float]

    init(_ grid: TerrainGrid, chunk: Int) {
        self.grid = grid
        let side = TerrainGrid.chunkSide
        let left = (chunk % grid.chunksX) * side, back = (chunk / grid.chunksX) * side
        x = left..<min(left + side, grid.width)
        z = back..<min(back + side, grid.depth)
        stride = x.count + 3
        var samples: [Float] = []
        samples.reserveCapacity(stride * (z.count + 3))
        if grid.blocks {
            for j in (back - 1)...(z.upperBound + 1) {
                for i in (left - 1)...(x.upperBound + 1) {
                    samples.append(grid.sample(min(max(i, 0), grid.width), min(max(j, 0), grid.depth)))
                }
            }
        } else {
            let heights = grid.samples!.heights
            let first = max(0, left - 1)
            let last = min(grid.width, x.upperBound + 1)
            for j in (back - 1)...(z.upperBound + 1) {
                let row = min(max(j, 0), grid.depth) * (grid.width + 1)
                if left == 0 { samples.append(heights[row]) }
                samples.append(contentsOf: heights[(row + first)...(row + last)])
                if x.upperBound == grid.width { samples.append(heights[row + grid.width]) }
            }
        }
        halo = samples
    }

    func height(_ i: Int, _ j: Int) -> Float {
        halo[(j - z.lowerBound + 1) * stride + i - x.lowerBound + 1]
    }

    func mesh() -> MeshData {
        var mesh = grid.blocks ? blocks() : smooth()
        mesh.computeBounds()
        return mesh
    }

    static let fullIndices = smoothIndices(width: TerrainGrid.chunkSide, depth: TerrainGrid.chunkSide)

    static let stripIndices: [UInt16] = {
        let side = TerrainGrid.chunkSide
        var indices: [UInt16] = []
        for x in Swift.stride(from: 0, to: side, by: 8) {
            for z in 0..<side {
                for i in x...min(side, x + 8) {
                    let a = UInt16(z * (side + 1) + i)
                    indices.append(a)
                    indices.append(a + UInt16(side + 1))
                }
                indices.append(UInt16.max)
            }
        }
        return indices
    }()

    private static func smoothIndices(width: Int, depth: Int) -> [UInt32] {
        var indices: [UInt32] = []
        indices.reserveCapacity(width * depth * 6)
        let row = UInt32(width + 1)
        for z in 0..<depth {
            for x in 0..<width {
                let a = UInt32(z * (width + 1) + x)
                indices.append(contentsOf: [a, a + row, a + 1, a + 1, a + row, a + row + 1])
            }
        }
        return indices
    }

    var fullSmooth: Bool {
        !grid.blocks && x.count == TerrainGrid.chunkSide && z.count == TerrainGrid.chunkSide
    }

    static let quadIndices: [UInt16] = {
        var indices: [UInt16] = []
        let capacity = TerrainGrid.chunkSide * TerrainGrid.chunkSide * 5
        indices.reserveCapacity(capacity * 6)
        for quad in 0..<capacity {
            let a = UInt16(quad * 4)
            indices.append(contentsOf: [a, a + 1, a + 2, a, a + 2, a + 3])
        }
        return indices
    }()

    private static let aoBytes = VoxelMesher.aoLevels.map { UInt32($0 * 255) }
    private enum Face: UInt32 {
        case top, right, left, front, back

        var normal: F3 {
            switch self {
            case .top: return F3(0, 1, 0)
            case .right: return F3(1, 0, 0)
            case .left: return F3(-1, 0, 0)
            case .front: return F3(0, 0, 1)
            case .back: return F3(0, 0, -1)
            }
        }
    }

    private struct Quad {
        let x0: Int, z0: Int, x1: Int, z1: Int
        let top: Float, bottom: Float
        let face: Face
        let levels: UInt8

        func append(to mesh: inout MeshData, grid: TerrainGrid) {
            let a = grid.point(x0, top, z0)
            let b = grid.point(face == .top ? x0 : x1, top, z1)
            let c = grid.point(x1, bottom, z1)
            let d = grid.point(face == .top ? x1 : x0, bottom, z0)
            let rgb = grid.color(top, up: face == .top ? 1 : 0)
            func color(_ shift: Int) -> UInt32 {
                (rgb & 0xFFFFFF) | TerrainTile.aoBytes[Int(levels >> shift & 3)] << 24
            }
            mesh.quad(a, b, c, d, face.normal, (color(0), color(2), color(4), color(6)))
        }
    }

    func blockEntry() -> MeshEntry {
        let side = TerrainGrid.chunkSide + 1
        var words: [UInt32] = []
        for i in 0..<side { words.append(grid.point(x.lowerBound + i, 0, 0).x.bitPattern) }
        for j in 0..<side { words.append(grid.point(0, 0, z.lowerBound + j).z.bitPattern) }
        let ao = Self.aoBytes
        words.append(ao[0] | ao[1] << 8 | ao[2] << 16 | ao[3] << 24)
        words.append(0)
        var palette: [UInt32] = []
        var levels: [UInt32: UInt32] = [:]
        func index(of height: Float) -> UInt32 {
            if let index = levels[height.bitPattern] { return index }
            let index = UInt32(levels.count)
            levels[height.bitPattern] = index
            palette.append(height.bitPattern)
            palette.append(grid.color(height, up: 1))
            palette.append(grid.color(height, up: 0))
            return index
        }
        var tiny = MeshData(), quads = 0
        var low = Float.infinity, high = -Float.infinity
        visitQuads { q in
            if quads < 3 { q.append(to: &tiny, grid: grid) }
            let a = UInt32((q.x0 - x.lowerBound) | (q.z0 - z.lowerBound) << 6)
            let c = UInt32((q.x1 - x.lowerBound) | (q.z1 - z.lowerBound) << 6)
            words.append(a | c << 12 | q.face.rawValue << 24)
            words.append(index(of: q.top) | index(of: q.bottom) << 11 | UInt32(q.levels) << 24)
            low = min(low, q.bottom)
            high = max(high, q.top)
            quads += 1
        }
        if quads <= 3 {
            tiny.computeBounds()
            let entry = MeshEntry(tiny)
            entry.geometry = .terrain
            return entry
        }
        let entry = MeshEntry(lo: grid.point(x.lowerBound, low, z.lowerBound), hi: grid.point(x.upperBound, high, z.upperBound), triangles: quads * 2)
        words[2 * side + 1] = UInt32(words.count)
        words.append(contentsOf: palette)
        entry.geometry = .blockQuads
        entry.terrainWords = words
        return entry
    }

    private func smooth() -> MeshData {
        var m = MeshData()
        let row = UInt32(x.count + 1)
        m.vertices.reserveCapacity(Int(row) * (z.count + 1))
        m.indices = fullSmooth ? Self.fullIndices : Self.smoothIndices(width: x.count, depth: z.count)
        visitSmoothVertices { m.vertices.append($0) }
        return m
    }

    static let smoothWordCount: Int = {
        let side = TerrainGrid.chunkSide + 1
        let pairs = (side * side + 1) / 2
        return 2 * side + 5 * pairs
    }()

    func appendSmooth(to words: inout [UInt32]) -> MeshEntry {
        for i in x.lowerBound...x.upperBound { words.append(grid.point(i, 0, 0).x.bitPattern) }
        for j in z.lowerBound...z.upperBound { words.append(grid.point(0, 0, j).z.bitPattern) }
        var low = Float.infinity, high = -Float.infinity
        var first: Vertex3D?
        func appendPair(_ a: Vertex3D, _ b: Vertex3D) {
            words.append(a.y.bitPattern)
            words.append(a.normal | a.color << 24)
            words.append((a.color >> 8 & 0xFFFF) | b.y.bitPattern << 16)
            words.append(b.y.bitPattern >> 16 | b.normal << 16)
            words.append(b.normal >> 16 | b.color << 8)
        }
        visitSmoothVertices { vertex in
            low = min(low, vertex.y)
            high = max(high, vertex.y)
            if let a = first {
                appendPair(a, vertex)
                first = nil
            } else {
                first = vertex
            }
        }
        if let first { appendPair(first, first) }
        return MeshEntry(lo: grid.point(x.lowerBound, low, z.lowerBound), hi: grid.point(x.upperBound, high, z.upperBound),
                         triangles: x.count * z.count * 2)
    }

    func changedSmoothRows(original: [Float], _ visit: (Range<Int>) -> Void) {
        let columns = grid.width + 1
        let current = grid.samples!.heights
        let side = TerrainGrid.chunkSide + 1
        for j in z.lowerBound...z.upperBound {
            let row = j * columns
            let back = max(0, j - 1) * columns, front = min(grid.depth, j + 1) * columns
            var first = x.upperBound + 1, last = x.lowerBound - 1
            for i in x.lowerBound...x.upperBound {
                let index = row + i, left = row + max(0, i - 1), right = row + min(grid.width, i + 1)
                if current[index] != original[index] || current[left] != original[left] || current[right] != original[right] ||
                    current[back + i] != original[back + i] || current[front + i] != original[front + i] {
                    first = min(first, i)
                    last = i
                }
            }
            if first <= last {
                let start = (j - z.lowerBound) * side + first - x.lowerBound
                visit(start..<(start + 1 + last - first))
            }
        }
    }

    func appendEdit(original: [Float], source: UInt32, packed: [UInt32], offset: Int, to edits: inout [UInt32]) {
        let side = TerrainGrid.chunkSide + 1
        let header = edits.count
        edits.append(source)
        edits.append(contentsOf: repeatElement(0, count: side))
        changedSmoothRows(original: original) { range in
            let x = range.lowerBound % side, z = range.lowerBound / side, end = x + range.count
            edits[header + 1 + z] = UInt32(x | end << 6 | (edits.count - header) << 12)
            let start = offset + 2 * side
            let first = start + range.lowerBound / 2 * 5
            let last = start + ((range.upperBound + 1) / 2) * 5
            edits.append(contentsOf: packed[first..<last])
        }
    }

    private func visitSmoothVertices(_ visit: (Vertex3D) -> Void) {
        for j in z.lowerBound...z.upperBound {
            let dz = grid.cell * (j == 0 || j == grid.depth ? 1 : 2)
            for i in x.lowerBound...x.upperBound {
                let dx = grid.cell * (i == 0 || i == grid.width ? 1 : 2)
                let h = height(i, j)
                let n = simd_normalize(F3((height(i - 1, j) - height(i + 1, j)) / dx, 1,
                                          (height(i, j - 1) - height(i, j + 1)) / dz))
                visit(Vertex3D(grid.point(i, h, j), n, grid.color(h, up: n.y)))
            }
        }
    }

    private func column(_ i: Int, _ j: Int) -> Float {
        guard i >= 0, j >= 0, i < grid.width, j < grid.depth else { return -.infinity }
        return height(i, j)
    }

    private func occlusion(_ i: Int, _ j: Int, _ h: Float, dx: Int, dz: Int) -> UInt8 {
        let a = column(i + dx, j) > h, b = column(i, j + dz) > h
        return level(a, b, column(i + dx, j + dz) > h)
    }

    private func level(_ a: Bool, _ b: Bool, _ diagonal: Bool) -> UInt8 {
        if a && b { return 0 }
        return 3 - (a ? 1 : 0) - (b ? 1 : 0) - (diagonal ? 1 : 0)
    }

    private func blocks() -> MeshData {
        var mesh = MeshData()
        visitQuads { $0.append(to: &mesh, grid: grid) }
        return mesh
    }

    private func visitQuads(_ visit: (Quad) -> Void) {
        var keys = [UInt8](repeating: 0, count: x.count * z.count)
        var used = [Bool](repeating: false, count: keys.count)
        func index(_ i: Int, _ j: Int) -> Int { (j - z.lowerBound) * x.count + i - x.lowerBound }
        for j in z {
            for i in x {
                let h = height(i, j)
                keys[index(i, j)] = occlusion(i, j, h, dx: -1, dz: -1)
                    | occlusion(i, j, h, dx: -1, dz: 1) << 2
                    | occlusion(i, j, h, dx: 1, dz: 1) << 4
                    | occlusion(i, j, h, dx: 1, dz: -1) << 6
                func wall(_ x0: Int, _ z0: Int, _ x1: Int, _ z1: Int, _ dx: Int, _ dz: Int, _ face: Face) {
                    let low = column(i + dx, j + dz)
                    guard low.isFinite, low < h else { return }
                    func corner(_ end: Int, top: Bool) -> UInt8 {
                        let neighbour = column(i + dx - end * dz, j + dz + end * dx)
                        return top ? level(neighbour >= h, false, neighbour > h)
                                   : level(neighbour > low, true, neighbour >= low)
                    }
                    let levels = corner(-1, top: true) | corner(1, top: true) << 2 | corner(1, top: false) << 4 | corner(-1, top: false) << 6
                    visit(Quad(x0: x0, z0: z0, x1: x1, z1: z1, top: h, bottom: low, face: face, levels: levels))
                }
                wall(i, j + 1, i, j, -1, 0, .left)
                wall(i + 1, j, i + 1, j + 1, 1, 0, .right)
                wall(i, j, i + 1, j, 0, -1, .back)
                wall(i + 1, j + 1, i, j + 1, 0, 1, .front)
            }
        }
        for j in z {
            for i in x where !used[index(i, j)] {
                let h = height(i, j), key = keys[index(i, j)]
                func matches(_ a: Int, _ b: Int) -> Bool {
                    let n = index(a, b)
                    return !used[n] && height(a, b) == h && keys[n] == key
                }
                var endX = i + 1, endZ = j + 1
                while endX < x.upperBound && matches(endX, j) { endX += 1 }
                while endZ < z.upperBound && (i..<endX).allSatisfy({ matches($0, endZ) }) { endZ += 1 }
                for b in j..<endZ { for a in i..<endX { used[index(a, b)] = true } }
                visit(Quad(x0: i, z0: j, x1: endX, z1: endZ, top: h, bottom: h, face: .top, levels: key))
            }
        }
    }
}
