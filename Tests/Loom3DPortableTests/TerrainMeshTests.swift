import XCTest
import LoomSIMD
@testable import Loom3D
import LoomCore

final class TerrainMeshTests: XCTestCase {
    func grid(_ rows: [[Int]], blocks: Bool = false) -> TerrainGrid {
        TerrainGrid(LoomRecord(["height": .record(LoomRecord(["case": .string("grid"), "_0": .list(rows.map { .list($0.map(Value.int)) })])),
                                "style": .string(blocks ? "blocks" : "smooth")]), trust: .app)
    }

    func testNoiseBitPatterns() {
        let noise = TerrainNoise(seed: 7, amplitude: 6, scale: 24, octaves: 4)
        XCTAssertEqual([(0, 0), (0.5, 1), (7, 11), (34.5, 16)].map { noise.height($0.0, $0.1).bitPattern },
                       [0x405ed172, 0x4060a9ed, 0x406054b5, 0x3fe2214a])
    }

    func testNoiseRowsMatchPointEvaluation() {
        for cell: Float in [0.01, 0.0625, 0.31, 100] {
            for scale: Float in [0.01, 8, 19.7, 65536] {
                let noise = TerrainNoise(seed: 0xDEADBEEF, amplitude: 13, scale: scale, octaves: 8)
                let heights = noise.heights(width: 67, depth: 33, cell: cell)
                for z in 0...33 {
                    for x in 0...67 {
                        XCTAssertEqual(heights[z * 68 + x].bitPattern, noise.height(Float(x) * cell, Float(z) * cell).bitPattern)
                    }
                }
            }
        }
    }

    func testSharedStripHasEveryOriginalTriangleWithItsWinding() {
        func key(_ a: UInt32, _ b: UInt32, _ c: UInt32) -> UInt64 {
            let vertices = [a, b, c]
            let first = vertices.firstIndex(of: vertices.min()!)!
            return UInt64(vertices[first]) << 32 | UInt64(vertices[(first + 1) % 3]) << 16 | UInt64(vertices[(first + 2) % 3])
        }
        let indices = TerrainTile.fullIndices
        let expected = stride(from: 0, to: indices.count, by: 3).map { key(indices[$0], indices[$0 + 1], indices[$0 + 2]) }
        var actual: [UInt64] = []
        for strip in TerrainTile.stripIndices.split(separator: .max) {
            let vertices = strip.map(UInt32.init)
            for i in 2..<vertices.count {
                actual.append(i.isMultiple(of: 2) ? key(vertices[i - 2], vertices[i - 1], vertices[i])
                              : key(vertices[i - 1], vertices[i - 2], vertices[i]))
            }
        }
        guard actual.count == expected.count else { return XCTFail("Unexpected triangle count in the terrain strip") }
        for (primitive, face) in actual.enumerated() {
            let x = primitive / 512 * 8 + primitive % 16 / 2
            let z = primitive / 16 % 32
            XCTAssertEqual(face, expected[(z * 32 + x) * 2 + primitive % 2])
            let ids = [Int(face >> 32), Int(face >> 16 & 0xffff), Int(face & 0xffff)]
            let corners = ids.map { ($0 % 33 + 2 * ($0 / 33)) % 3 }
            XCTAssertEqual(Set(corners), [0, 1, 2])
        }
    }

    func testTerrainVisibilityKeepsTheShadowMarginAndClipsOnlyColor() {
        let planes = M3D.frustumPlanes(M3D.identity)
        func visibility(_ x: Float, _ margin: Float) -> TerrainVisibility {
            TerrainVisibility(planes: planes, lo: F3(x, 0, 0), hi: F3(x + 0.5, 0.5, 0.5), margin: margin)
        }
        XCTAssertEqual(visibility(0, 2), .color)
        XCTAssertEqual(visibility(1, 2), .color)
        XCTAssertEqual(visibility(1.1, 0), .hidden)
        XCTAssertEqual(visibility(2.5, 2), .shadow)
        XCTAssertEqual(visibility(3.1, 2), .hidden)
    }

    func testSmoothTrianglesBoundsAndNormalsMatchQueries() throws {
        let terrain = grid([[0, 1, 3], [2, 5, 2], [0, 3, 4]])
        let mesh = TerrainTile(terrain, chunk: 0).mesh()
        XCTAssertEqual(mesh.vertices.count, 9)
        XCTAssertEqual(mesh.triangles, 8)
        XCTAssertEqual(mesh.lo, F3(-1, 0, -1))
        XCTAssertEqual(mesh.hi, F3(1, 5, 1))
        for i in stride(from: 0, to: mesh.indices.count, by: 3) {
            let a = mesh.vertices[Int(mesh.indices[i])].position
            let b = mesh.vertices[Int(mesh.indices[i + 1])].position
            let c = mesh.vertices[Int(mesh.indices[i + 2])].position
            let p = (a + b + c) / 3
            let hit = try XCTUnwrap(terrain.surface(p.x, p.z))
            XCTAssertEqual(hit.height, p.y, accuracy: 1e-5)
            XCTAssertLessThan(simd_distance(hit.normal, simd_normalize(simd_cross(b - a, c - a))), 1e-5)
            let ray = try XCTUnwrap(terrain.ray(p + F3(0.2, 3, -0.1), F3(-0.2, -3, 0.1)))
            XCTAssertEqual(ray.distance, 1, accuracy: 1e-5)
        }
        XCTAssertNil(terrain.surface(1.01, 0))
    }

    func testBlocksMergeTopFacesAndOnlyExposeLowerNeighbours() throws {
        let plateau = grid([[1, 1, 1], [1, 1, 1], [1, 1, 1]], blocks: true)
        let merged = TerrainTile(plateau, chunk: 0).mesh()
        XCTAssertEqual(merged.triangles, 2)
        XCTAssertEqual(merged.vertices.count, 4)
        let terrain = grid([[0, 1, 1], [0, 1, 1]], blocks: true)
        let m = TerrainTile(terrain, chunk: 0).mesh()
        XCTAssertEqual(m.triangles, 6)
        XCTAssertEqual(m.vertices.count, 12)
        XCTAssertEqual(m.lo, F3(-1, 0, -0.5))
        XCTAssertEqual(m.hi, F3(1, 1, 0.5))
        XCTAssertGreaterThan(Set(m.vertices.map { $0.color >> 24 }).count, 1)
        let wall = try XCTUnwrap(terrain.ray(F3(-2, 0.6, 0), F3(1, 0, 0)))
        XCTAssertEqual(wall.distance, 2, accuracy: 1e-5)
        XCTAssertEqual(wall.normal, F3(-1, 0, 0))
        XCTAssertEqual(terrain.surface(0.3, 0)?.height, 1)
    }

    func testEditedRowsReconstructFullPagesAcrossAChunkSeam() {
        var grid = TerrainGrid(LoomRecord(["size": .list([.int(64), .int(32)]), "cell": .double(0.5),
            "height": .record(LoomRecord(["case": .string("noise"), "seed": .int(93)])),
            "colors": .list([.list([.int(0), .string("#111111")]), .list([.int(1), .string("#eeeeee")])])]), trust: .app)
        let original = grid.samples!.heights
        let before = [0, 1].map { index -> [UInt32] in
            var words: [UInt32] = []
            _ = TerrainTile(grid, chunk: index).appendSmooth(to: &words)
            return words
        }
        for center: Float in [0, 0.5, -1.5] {
            _ = grid.sculpt(x: center, z: 7, radius: 2, amount: 0.1, transform: M3D.identity)
        }
        for index in 0..<2 {
            let tile = TerrainTile(grid, chunk: index)
            var expected: [UInt32] = []
            _ = tile.appendSmooth(to: &expected)
            var patch: [UInt32] = [1, 2, 3]
            tile.appendEdit(original: original, source: 9, packed: [0] + expected, offset: 1, to: &patch)
            XCTAssertEqual(patch[3], 9)
            func vertex(_ words: [UInt32], start: Int, index: Int) -> [UInt32] {
                let pair = start + index / 2 * 5
                let first = words[pair + 1], second = words[pair + 2], middle = words[pair + 3], last = words[pair + 4]
                let normal = index.isMultiple(of: 2) ? first & 0xffffff : middle >> 16 | (last & 255) << 16
                let color = index.isMultiple(of: 2) ? first >> 24 | second << 8 : last >> 8
                let height = index.isMultiple(of: 2) ? words[pair] : second >> 16 | middle << 16
                return [height, normal, color | 0xff000000]
            }
            var changed = 0
            for z in 0..<33 {
                let header = patch[4 + z]
                let first = Int(header & 63), end = Int(header >> 6 & 63), row = 3 + Int(header >> 12)
                for x in 0..<33 {
                    let i = z * 33 + x
                    let value: [UInt32]
                    if x >= first && x < end {
                        value = vertex(patch, start: row, index: i - ((z * 33 + first) / 2) * 2)
                        changed += 1
                    } else {
                        value = vertex(before[index], start: 66, index: i)
                    }
                    XCTAssertEqual(value, vertex(expected, start: 66, index: i))
                }
            }
            XCTAssertGreaterThan(changed, 0)
            XCTAssertLessThan(changed, 33 * 33 / 4)
        }
    }

    func testChunkEdgesShareIdenticalVerticesAndColors() {
        let terrain = TerrainGrid(LoomRecord(["size": .list([.int(64), .int(32)]),
            "height": .record(LoomRecord(["case": .string("noise"), "seed": .int(93)])),
            "colors": .list([.list([.int(0), .string("#111111")]), .list([.int(1), .string("#eeeeee")])]),
            "steep": .string("#ffaa00")]), trust: .app)
        let left = TerrainTile(terrain, chunk: 0).mesh()
        let right = TerrainTile(terrain, chunk: 1).mesh()
        for j in 0...32 { XCTAssertEqual(left.vertices[j * 33 + 32], right.vertices[j * 33]) }
    }

    func testSmoothTileHaloClampsAtEveryEdgeOfThinTerrain() {
        for (width, depth) in [(1, 37), (37, 1)] {
            let terrain = TerrainGrid(LoomRecord([
                "size": .list([.int(width), .int(depth)]),
                "height": .record(LoomRecord(["case": .string("noise"), "seed": .int(93)])),
            ]), trust: .app)
            for index in 0..<(terrain.chunksX * terrain.chunksZ) {
                let tile = TerrainTile(terrain, chunk: index)
                for j in (tile.z.lowerBound - 1)...(tile.z.upperBound + 1) {
                    for i in (tile.x.lowerBound - 1)...(tile.x.upperBound + 1) {
                        let corner = terrain.sample(min(max(i, 0), width), min(max(j, 0), depth))
                        XCTAssertEqual(tile.height(i, j).bitPattern, corner.bitPattern)
                    }
                }
            }
        }
    }

    func testTrustAndNonFiniteRuntimeValues() {
        for trust in LoomTrust.allCases {
            let g = TerrainGrid(LoomRecord(["size": .list([.double(1e300), .int(-5)]), "cell": .double(.nan), "step": .double(-1),
                "height": .record(LoomRecord(["case": .string("noise"), "scale": .double(0), "octaves": .int(Int.max),
                                             "amplitude": .double(.infinity), "seed": .double(1e300)]))]), trust: trust)
            XCTAssertEqual(g.width, LoomTerrainLimits.cells(trust))
            XCTAssertEqual(g.depth, 1)
            XCTAssertEqual(g.cell, 1)
            XCTAssertEqual(g.step, 0.01)
            XCTAssertTrue(g.sample(g.width, 1).isFinite)
            XCTAssertNil(g.surface(.infinity, .nan))
        }
    }

    func testReleaseBuildTimes() throws {
        guard ProcessInfo.processInfo.environment["LOOM_TERRAIN_BENCH"] != nil else { return }
        for trust in LoomTrust.allCases {
            for style in ["smooth", "blocks"] {
                let n = LoomTerrainLimits.cells(trust)
                let start = DispatchTime.now().uptimeNanoseconds
                let grid = TerrainGrid(LoomRecord(["size": .list([.int(n), .int(n)]), "cell": .double(0.5), "style": .string(style),
                    "height": .record(LoomRecord(["case": .string("noise"), "seed": .int(7), "amplitude": .int(6), "scale": .int(24), "octaves": .int(4)])),
                    "colors": .list([.list([.int(0), .string("#3a7d44")]), .list([.int(4), .string("#8b8b8b")]), .list([.double(5.5), .string("#ffffff")])])]), trust: trust)
                let preparation = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
                var durations: [Double] = []
                var triangles = 0
                for i in 0..<(grid.chunksX * grid.chunksZ) {
                    let start = DispatchTime.now().uptimeNanoseconds
                    let tile = TerrainTile(grid, chunk: i)
                    if tile.fullSmooth {
                        var words: [UInt32] = []
                        words.reserveCapacity(TerrainTile.smoothWordCount)
                        triangles += tile.appendSmooth(to: &words).triangles
                        withExtendedLifetime(words) {}
                    } else {
                        triangles += tile.blockEntry().triangles
                    }
                    durations.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6)
                }
                print("terrain-mesh \(trust.name) \(style) heightsMs \(preparation) triangles \(triangles) totalMs \(durations.reduce(0, +)) maxChunkMs \(durations.max() ?? 0)")
            }
        }
    }
}
