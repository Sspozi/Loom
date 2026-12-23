@testable import Loom3D
import LoomCore
import LoomSIMD
import XCTest

final class TerrainStage3DTests: XCTestCase {
    func testSceneAdmissionAtLowerRuntimeTrust() throws {
        let stage = try SceneStage(nodes: """
            Terrain(size: [256, 256]).id("first")
            Terrain(size: [32, 32]).id("second")
            """, trust: .untrusted)
        let grid = try XCTUnwrap(stage.scene.terrainNode("first")?.terrain?.grid)
        XCTAssertEqual(grid.width, 128)
        XCTAssertEqual(grid.depth, 128)
        XCTAssertNil(stage.scene.terrainNode("second"))
        XCTAssertEqual(stage.scene.terrains.count, 1)
    }

    func testSculptDuringMeshingMatchesTheLatestSamplesAtRuntimeCap() throws {
        for style in ["smooth", "blocks"] {
            let stage = try SceneStage("""
                Scene3D(camera: .ortho) {
                    Terrain(size: [200, 111], height: .flat(1), style: .\(style)).id("ridge")
                }.frame(height: 300)
                """, trust: .untrusted)
            let terrain = try XCTUnwrap(stage.scene.node("ridge")?.terrain)
            XCTAssertEqual(terrain.grid.width, 128)
            XCTAssertEqual(terrain.chunks.count, 16)
            stage.step(0)
            for amount in [2, -1, 3] {
                try stage.sculpt("ridge", x: -32, z: -23.5, radius: 3, by: Float(amount))
            }
            stage.finishMeshing()
            for (index, chunk) in terrain.chunks.enumerated() {
                let expected = TerrainTile(terrain.grid, chunk: index).mesh()
                let entry = try XCTUnwrap(chunk.mesh)
                let storage = entry.terrainPage ?? entry
                if storage.sharedTerrainIndices, let words = storage.terrainWords {
                    let side = TerrainGrid.chunkSide + 1
                    let base = Int(entry.vertexOffset)
                    let packed = expected.vertices.enumerated().map { i, vertex -> Vertex3D in
                        let offset = base + 2 * side + 5 * (i / 2)
                        var decoded = vertex
                        decoded.x = Float(bitPattern: words[base + i % side])
                        decoded.z = Float(bitPattern: words[base + side + i / side])
                        let first = words[offset + 1], second = words[offset + 2]
                        let middle = words[offset + 3], last = words[offset + 4]
                        decoded.y = Float(bitPattern: i.isMultiple(of: 2) ? words[offset] : second >> 16 | middle << 16)
                        decoded.normal = i.isMultiple(of: 2) ? first & 0xffffff : middle >> 16 | (last & 255) << 16
                        let color = i.isMultiple(of: 2) ? first >> 24 | second << 8 : last >> 8
                        decoded.color = color | 0xff000000
                        return decoded
                    }
                    XCTAssertEqual(packed, expected.vertices)
                } else if entry.packedQuads, let words = entry.terrainWords {
                    for (index, vertex) in expected.vertices.enumerated() {
                        let corner = index % 4
                        let offset = 68 + index / 4 * 2
                        let face = words[offset] >> 24
                        let oppositeX = face == 0 ? corner >= 2 : [1, 2].contains(corner)
                        let x = Int(words[offset] >> (oppositeX ? 12 : 0) & 63)
                        let z = Int(words[offset] >> ([1, 2].contains(corner) ? 18 : 6) & 63)
                        XCTAssertEqual(vertex.x.bitPattern, words[x])
                        XCTAssertEqual(vertex.z.bitPattern, words[33 + z])
                        let levels = words[offset + 1]
                        let top = Int(levels & 2047), bottom = Int(levels >> 11 & 2047)
                        let palette = Int(words[67])
                        XCTAssertEqual(vertex.y.bitPattern, words[palette + 3 * (corner >= 2 ? bottom : top)])
                        XCTAssertEqual(vertex.normal, [0x7F00, 0x7F, 0x81, 0x7F0000, 0x810000][Int(face)])
                        let level = (levels >> (24 + 2 * corner)) & 3
                        let alpha = words[66] >> (8 * level) & 255
                        XCTAssertEqual(vertex.color, words[palette + 3 * top + (face == 0 ? 1 : 2)] & 0xFFFFFF | alpha << 24)
                    }
                    XCTAssertEqual(expected.indices, TerrainTile.quadIndices.prefix(expected.indices.count).map(UInt32.init))
                } else {
                    let data = try XCTUnwrap(storage.data)
                    XCTAssertEqual(data.vertices, expected.vertices)
                    XCTAssertEqual(data.indices, expected.indices)
                }
                XCTAssertEqual(entry.lo, expected.lo)
                XCTAssertEqual(entry.hi, expected.hi)
                XCTAssertEqual(entry.triangles, expected.triangles)
            }
        }
    }

    func testShadowDamageCoversPreviousAndCurrentCasterBounds() throws {
        let stage = try SceneStage(nodes: "Mesh(.box).id(\"a\")\nMesh(.box).id(\"b\")")
        let scene = stage.scene
        scene.rebuildBatches()
        let a = try XCTUnwrap(scene.node("a")), b = try XCTUnwrap(scene.node("b"))
        let cache = TerrainShadows()
        let light = M3D.identity
        a.lo = F3(-0.6, 0.2, -1)
        a.hi = F3(-0.5, 0.3, 1)
        b.lo = F3(-0.4, 0.1, -1)
        b.hi = F3(-0.3, 0.2, 1)
        let old = TerrainShadowRect.projected(a.lo, a.hi, light: light, size: 100)
        XCTAssertLessThanOrEqual(old.lo.x, 19)
        XCTAssertGreaterThanOrEqual(old.hi.y, 41)
        XCTAssertNil(cache.update(main: [a, b], fringe: [], light: light, size: 100, scene: scene))
        XCTAssertEqual(cache.update(main: [a, b], fringe: [], light: light, size: 100, scene: scene), TerrainShadowRect())
        a.instance.columns.3.x += 0.4
        a.lo.x += 0.4
        a.hi.x += 0.4
        var expected = old
        expected.include(.projected(a.lo, a.hi, light: light, size: 100))
        XCTAssertEqual(cache.update(main: [a, b], fringe: [], light: light, size: 100, scene: scene), expected)
        XCTAssertTrue(scene.batches[b.batch].shadowDirty)
        b.castShadow = false
        XCTAssertEqual(cache.update(main: [a], fringe: [b], light: light, size: 100, scene: scene),
                       TerrainShadowRect.projected(b.lo, b.hi, light: light, size: 100))
        XCTAssertNil(cache.update(main: [a], fringe: [], light: light, size: 128, scene: scene))
        cache.invalidate()
        XCTAssertNil(cache.update(main: [a], fringe: [], light: light, size: 128, scene: scene))
        let outside = TerrainShadowRect.projected(F3(2, 3, 0), F3(4, 5, 1), light: light, size: 100)
        XCTAssertTrue(outside.empty)
    }

    func testContinuousBrushDoesNotStarveAnotherTerrain() throws {
        let stage = try SceneStage(nodes: """
            Terrain(size: [64, 64]).id("a")
            Terrain(size: [64, 64]).id("b")
            """)
        let b = try XCTUnwrap(stage.scene.node("b")?.terrain)
        let old = try XCTUnwrap(b.chunks.first?.mesh)
        try stage.sculpt("b", x: 0, z: 0, radius: 3, by: 1)
        let deadline = Date().addingTimeInterval(5)
        while b.chunks.first?.mesh === old && Date() < deadline {
            try stage.sculpt("a", x: 0, z: 0, radius: 3, by: 0.02)
            stage.step(1 / 120)
            Thread.sleep(forTimeInterval: 0.001)
        }
        XCTAssertFalse(b.chunks.first?.mesh === old)
        stage.finishMeshing()
    }

    func testTerrainPicksAndQueriesAfterReleasingMeshData() throws {
        let stage = try SceneStage(nodes: "Terrain(size: [65, 33], height: .flat(3)).id(\"ridge\")")
        let ridge = try stage.node("ridge")
        let terrain = try XCTUnwrap(ridge.terrain)
        for chunk in terrain.chunks {
            let entry = try XCTUnwrap(chunk.mesh)
            let storage = entry.terrainPage ?? entry
            storage.data = nil
            storage.terrainWords = nil
        }
        XCTAssertEqual(stage.scene.terrainSurface(ridge, x: 0, z: 0)?.point.y, 3)
        let hit = try XCTUnwrap(stage.scene.pick(origin: F3(1, 8, 0), direction: F3(0, -1, 0)))
        XCTAssertEqual(hit.point, F3(1, 3, 0))
        XCTAssertEqual(hit.id, "ridge")
        try stage.sculpt("ridge", x: 0.5, z: 0.5, radius: 1, by: 2)
        XCTAssertEqual(stage.scene.terrainSurface(ridge, x: 0.5, z: 0.5)?.point.y, 5)
        stage.finishMeshing()
    }
}
