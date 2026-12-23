import XCTest
import Foundation
import LoomTiledImport
import LoomSIMD
#if canImport(LoomBenchSupport)
import LoomBenchSupport
#endif
@testable import LoomGame

final class TilemapTests: XCTestCase {
    static let sampleJSON = """
    {
      "type": "map", "version": "1.10", "orientation": "orthogonal", "renderorder": "right-down", "infinite": false,
      "width": 6, "height": 4, "tilewidth": 16, "tileheight": 16,
      "tilesets": [{
        "firstgid": 1, "name": "tiles", "image": "../art/tiles.png", "imagewidth": 70, "imageheight": 70,
        "tilewidth": 16, "tileheight": 16, "margin": 1, "spacing": 2, "columns": 4, "tilecount": 16,
        "tiles": [
          {"id": 0, "properties": [{"name": "collision", "type": "string", "value": "solid"}]},
          {"id": 1, "type": "oneWay"},
          {"id": 2, "properties": [{"name": "collision", "type": "string", "value": "slope-right"}]},
          {"id": 3, "objectgroup": {"type": "objectgroup", "name": "", "objects": [
            {"id": 1, "x": 0, "y": 8, "width": 0, "height": 0, "polygon": [{"x": 0, "y": 0}, {"x": 16, "y": 0}, {"x": 16, "y": 8}, {"x": 0, "y": 8}, {"x": 8, "y": 4}]}
          ]}},
          {"id": 4, "class": "decor", "properties": [{"name": "solid", "type": "bool", "value": true}]},
          {"id": 5, "properties": [{"name": "trigger", "type": "string", "value": "exit"}]},
          {"id": 6, "properties": [{"name": "oneWay", "type": "bool", "value": true}]}
        ]
      }],
      "layers": [
        {"id": 1, "type": "tilelayer", "name": "ground", "width": 6, "height": 4, "x": 0, "y": 0, "opacity": 1, "visible": true,
         "properties": [{"name": "collides", "type": "bool", "value": true}],
         "data": [0, 0, 0, 0, 0, 6,
                  0, 0, 2, 2, 0, 6,
                  0, 3, 0, 0, 4, 0,
                  1, 1, 1, 1, 1, 1]},
        {"id": 2, "type": "tilelayer", "name": "decor", "width": 6, "height": 4, "opacity": 0.5, "visible": true, "parallaxx": 0.5,
         "data": [1, 1, 1, 0, 0, 0,
                  0, 0, 0, 0, 0, 0,
                  0, 0, 0, 0, 0, 0,
                  0, 0, 0, 0, 0, 0]},
        {"id": 3, "type": "group", "name": "fg", "offsetx": 2, "offsety": 3, "visible": false, "layers": [
          {"id": 4, "type": "tilelayer", "name": "walls", "width": 6, "height": 4, "offsetx": 1, "offsety": 1, "visible": true,
           "properties": [{"name": "collides", "type": "bool", "value": true}],
           "data": [2147483651, 0, 0, 0, 0, 0,
                    0, 0, 0, 0, 0, 0,
                    0, 0, 0, 0, 0, 0,
                    0, 0, 0, 0, 0, 0]}
        ]},
        {"id": 5, "type": "imagelayer", "name": "sky", "image": "sky.png"},
        {"id": 6, "type": "objectgroup", "name": "objects", "offsetx": 0, "offsety": 0, "objects": [
          {"id": 1, "name": "spawn", "type": "player", "x": 24, "y": 40, "width": 0, "height": 0, "point": true,
           "properties": [{"name": "facing", "type": "string", "value": "left"}, {"name": "lives", "type": "int", "value": 3}, {"name": "boss", "type": "bool", "value": false}]},
          {"id": 2, "name": "coin", "class": "pickup", "gid": 6, "x": 32, "y": 48, "width": 16, "height": 16},
          {"id": 3, "name": "zone", "x": 10, "y": 12, "width": 20, "height": 10, "ellipse": true}
        ]}
      ]
    }
    """

    func sampleObject() throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(Self.sampleJSON.utf8)) as? [String: Any])
    }

    func parseObject(_ object: [String: Any]) throws -> LoomTilemap {
        try LoomTiled.parse(JSONSerialization.data(withJSONObject: object))
    }

    func assertRejects(_ object: [String: Any], containing fragment: String, file: StaticString = #filePath, line: UInt = #line) {
        do {
            _ = try parseObject(object)
            XCTFail("expected rejection containing \(fragment)", file: file, line: line)
        } catch let error as LoomTilemapError {
            XCTAssertTrue(error.message.contains(fragment), "\(error.message) does not contain \(fragment)", file: file, line: line)
        } catch {
            XCTFail("unexpected error \(error)", file: file, line: line)
        }
    }

    func map(_ rows: [String], legend: [Character: UInt32], tiles: [UInt32: LoomTileInfo]) throws -> LoomTilemap {
        let grid = try LoomTilemap.ascii(rows: rows, legend: legend)
        let tileset = LoomTileset(image: "t.png", tileWidth: 16, tileHeight: 16, columns: 8, tileCount: 64, tiles: tiles)
        return LoomTilemap(width: grid.width, height: grid.height, tileWidth: 16, tileHeight: 16, tilesets: [tileset], layers: [LoomTileLayer(name: "main", width: grid.width, height: grid.height, gids: grid.gids)])
    }

    func boundingBox(_ points: [SIMD2<Float>]) -> (SIMD2<Float>, SIMD2<Float>) {
        points.dropFirst().reduce((points[0], points[0])) { (simd_min($0.0, $1), simd_max($0.1, $1)) }
    }

    func testAsciiBuilder() throws {
        let grid = try LoomTilemap.ascii(rows: ["#.#", "##", " =#."], legend: ["#": 1, "=": 2])
        XCTAssertEqual(grid.width, 4)
        XCTAssertEqual(grid.height, 3)
        XCTAssertEqual(grid.gids, [1, 0, 1, 0, 1, 1, 0, 0, 0, 2, 1, 0])
        let dotted = try LoomTilemap.ascii(rows: ["."], legend: [".": 7])
        XCTAssertEqual(dotted.gids, [7])
    }

    func testAsciiLegendMatchesCharacterSemanticsAndPadding() throws {
        let legend: [Character: UInt32] = ["K": .max, " ": 17, ".": 9, "\r\n": 3, "é": 5]
        let bytes = try LoomTilemap.ascii(rows: ["K.", " "], legend: legend)
        XCTAssertEqual(bytes.gids, [.max, 9, 17, 0])
        let clusters = try LoomTilemap.ascii(rows: ["K\r\n", "e\u{301}."], legend: legend)
        XCTAssertEqual(clusters.gids, [.max, 3, 5, 9])
        for rows in [["K.", " ?"], ["é.", " ?"]] {
            XCTAssertThrowsError(try LoomTilemap.ascii(rows: rows, legend: legend)) {
                XCTAssertEqual(($0 as? LoomTilemapError)?.message, "unknown ascii tile '?' at 1,1")
            }
        }
    }

    func testCellPathBlockingMatchesTheBlockedGridAfterEdits() {
        let kinds: [LoomTileCollision] = [.none, .solid, .oneWay, .slopeRight, .slopeLeft, .custom]
        var tiles: [UInt32: LoomTileInfo] = [:]
        for local in 0..<8 { tiles[UInt32(local)] = LoomTileInfo(collision: kinds[local % kinds.count], trigger: local == 6 ? "door" : nil) }
        let tilesets = [
            LoomTileset(firstGid: 1, image: "a", tileWidth: 8, tileHeight: 8, columns: 8, tileCount: 8, tiles: tiles),
            LoomTileset(firstGid: 6, image: "b", tileWidth: 8, tileHeight: 8, columns: 4, tileCount: 4,
                        tiles: [0: LoomTileInfo(collision: .none), 1: LoomTileInfo(collision: .solid), 2: LoomTileInfo(collision: .oneWay)]),
            LoomTileset(firstGid: 50_000, image: "c", tileWidth: 8, tileHeight: 8, columns: 4, tileCount: 4,
                        tiles: [2: LoomTileInfo(collision: .custom), 3: LoomTileInfo(collision: .slopeLeft)]),
        ]
        var seed: UInt64 = 0x9E37_79B9_7F4A_7C15
        func next(_ bound: Int) -> Int {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int((seed >> 33) % UInt64(bound))
        }
        let choices: [UInt32] = [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 12, 50_002, 50_003, 50_009, 0x8000_0002, 0x4000_0007, 0x2000_0005]
        func randomGid() -> UInt32 { choices[next(choices.count)] }
        let width = 13, height = 9
        let shapes: [(width: Int, height: Int, collides: Bool, valid: Bool)] = [(13, 9, true, true), (7, 4, true, true), (20, 12, true, true), (13, 9, false, true), (13, 9, true, false)]
        let layers = shapes.enumerated().map { index, shape in
            LoomTileLayer(name: "layer\(index)", width: shape.width, height: shape.height,
                          gids: (0..<(shape.width * shape.height - (shape.valid ? 0 : 1))).map { _ in randomGid() }, collides: shape.collides)
        }
        var map = LoomTilemap(width: width, height: height, tileWidth: 8, tileHeight: 8, tilesets: tilesets, layers: layers)
        for round in 0..<40 {
            let grid = map.blockedGrid()
            XCTAssertEqual(grid.count, width * height)
            var blocked = 0
            for y in 0..<height {
                for x in 0..<width {
                    let expected = grid[y * width + x] != 0
                    if expected { blocked += 1 }
                    XCTAssertEqual(map.cellBlocksPath(x, y), expected, "round \(round) cell \(x),\(y)")
                }
            }
            XCTAssertGreaterThan(blocked, 0)
            XCTAssertLessThan(blocked, width * height)
            for _ in 0..<6 {
                let layer = next(shapes.count)
                map.setGid(layer: layer, x: next(shapes[layer].width), y: next(shapes[layer].height), gid: randomGid())
            }
        }
        XCTAssertFalse(map.cellBlocksPath(-1, 0))
        XCTAssertFalse(map.cellBlocksPath(width, 0))
        XCTAssertFalse(map.cellBlocksPath(0, height))
    }

    func testAsciiRejectsUnknownAndLimits() {
        XCTAssertThrowsError(try LoomTilemap.ascii(rows: ["#?"], legend: ["#": 1]))
        XCTAssertThrowsError(try LoomTilemap.ascii(rows: [], legend: [:]))
        XCTAssertThrowsError(try LoomTilemap.ascii(rows: [""], legend: [:]))
        XCTAssertThrowsError(try LoomTilemap.ascii(rows: [String(repeating: ".", count: LoomTilemap.maxSide + 1)], legend: [:]))
        XCTAssertThrowsError(try LoomTilemap.ascii(rows: Array(repeating: String(repeating: ".", count: 2048), count: 1024), legend: [:]))
    }

    func testGidRoundTrip() throws {
        let flipped = 5 | LoomTilemap.flipHorizontal | LoomTilemap.flipDiagonal
        var gids: [UInt32] = [0, 0, 1, flipped, flipped, UInt32.max, LoomTilemap.gidMask, 3]
        gids += Array(repeating: 9 | LoomTilemap.flipVertical, count: 300_000)
        gids += (0..<1000).map { UInt32($0 % 7) }
        let map = LoomTilemap(width: gids.count, height: 1, tileWidth: 1, tileHeight: 1, layers: [LoomTileLayer(name: "a", width: gids.count, height: 1, gids: gids)])
        let encoded = map.encodedGids(layer: 0)
        XCTAssertLessThan(encoded.utf8.count, 5000)
        XCTAssertEqual(LoomTilemap.decodeGids(encoded, count: gids.count), gids)

        let full = Array(repeating: UInt32(1), count: LoomTilemap.maxCells)
        let fullMap = LoomTilemap(width: 1024, height: 1024, tileWidth: 1, tileHeight: 1, layers: [LoomTileLayer(name: "a", width: 1024, height: 1024, gids: full)])
        let fullEncoded = fullMap.encodedGids(layer: 0)
        XCTAssertEqual(LoomTilemap.decodeGids(fullEncoded, count: full.count), full)
        XCTAssertEqual(map.encodedGids(layer: 3), "")
        XCTAssertEqual(LoomTilemap.decodeGids("", count: 0), [])
    }

    func testDecodeRejectsGarbage() throws {
        let gids: [UInt32] = [1, 1, 2, 3, 3, 3]
        let map = LoomTilemap(width: 6, height: 1, tileWidth: 1, tileHeight: 1, layers: [LoomTileLayer(name: "a", width: 6, height: 1, gids: gids)])
        let encoded = map.encodedGids(layer: 0)
        XCTAssertNil(LoomTilemap.decodeGids(encoded, count: 5))
        XCTAssertNil(LoomTilemap.decodeGids(encoded, count: 7))
        XCTAssertNil(LoomTilemap.decodeGids(encoded, count: -1))
        XCTAssertNil(LoomTilemap.decodeGids(encoded, count: LoomTilemap.maxCells + 1))
        XCTAssertNil(LoomTilemap.decodeGids("!!!not base64", count: 6))
        XCTAssertNil(LoomTilemap.decodeGids(Data([0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF]).base64EncodedString(), count: 6))
        XCTAssertNil(LoomTilemap.decodeGids(Data([0x00, 0x01]).base64EncodedString(), count: 1))
        XCTAssertNil(LoomTilemap.decodeGids(Data([0x01]).base64EncodedString(), count: 1))
        XCTAssertNil(LoomTilemap.decodeGids(Data([0xFF, 0xFF, 0xFF, 0xFF, 0x7F, 0x01]).base64EncodedString(), count: 1))
        XCTAssertNil(LoomTilemap.decodeGids(String(repeating: "A", count: 1 << 20), count: 1))
        XCTAssertNil(LoomTilemap.decodeGids("AQ==", count: 0))
        var bytes = [UInt8](Data(base64Encoded: encoded)!)
        bytes.removeLast()
        XCTAssertNil(LoomTilemap.decodeGids(Data(bytes).base64EncodedString(), count: 6))
        var rng = SplitMix64(seed: 7)
        for _ in 0..<2000 {
            let length = Int(rng.next() % 24)
            let junk = Data((0..<length).map { _ in UInt8(truncatingIfNeeded: rng.next()) })
            if let decoded = LoomTilemap.decodeGids(junk.base64EncodedString(), count: 16) {
                XCTAssertEqual(decoded.count, 16)
            }
        }
    }

    func testSourceRect() {
        let tileset = LoomTileset(image: "t.png", imageWidth: 70, imageHeight: 70, tileWidth: 16, tileHeight: 16, columns: 4, tileCount: 16, margin: 1, spacing: 2)
        XCTAssertTrue(tileset.sourceRect(local: 0) == (1, 1, 16, 16))
        XCTAssertTrue(tileset.sourceRect(local: 5) == (19, 19, 16, 16))
        XCTAssertTrue(tileset.sourceRect(local: 15) == (55, 55, 16, 16))
    }

    func testCollisionPriorityAcrossLayers() {
        let tiles: [UInt32: LoomTileInfo] = [
            0: LoomTileInfo(collision: .oneWay),
            1: LoomTileInfo(collision: .solid),
            2: LoomTileInfo(collision: .slopeRight),
            3: LoomTileInfo(collision: .custom, shapes: [LoomTilePolygon([SIMD2(0, 0), SIMD2(1, 0), SIMD2(0, 1)])]),
        ]
        let tileset = LoomTileset(image: "t.png", tileWidth: 8, tileHeight: 8, columns: 4, tileCount: 4, tiles: tiles)
        let first = LoomTileLayer(name: "a", width: 5, height: 1, gids: [1, 1, 4, 4, 0])
        let second = LoomTileLayer(name: "b", width: 5, height: 1, gids: [2, 4, 3, 1, 3 | LoomTilemap.flipHorizontal])
        let ghost = LoomTileLayer(name: "c", width: 5, height: 1, gids: [0, 0, 0, 0, 2], collides: false)
        let map = LoomTilemap(width: 5, height: 1, tileWidth: 8, tileHeight: 8, tilesets: [tileset], layers: [first, second, ghost])
        XCTAssertEqual(map.collision(0, 0), .solid)
        XCTAssertEqual(map.collision(1, 0), .custom)
        XCTAssertEqual(map.collision(2, 0), .slopeRight)
        XCTAssertEqual(map.collision(3, 0), .custom)
        XCTAssertEqual(map.collision(4, 0), .slopeLeft)
        XCTAssertEqual(map.collision(-1, 0), .none)
        XCTAssertEqual(map.collision(5, 0), .none)
        XCTAssertEqual(map.collision(0, 1), .none)
        XCTAssertNil(map.tileset(for: 0))
        XCTAssertNil(map.tileset(for: 5))
        XCTAssertEqual(map.tileset(for: 4 | LoomTilemap.flipVertical)?.local, 3)
        XCTAssertEqual(map.info(for: 2 | LoomTilemap.flipDiagonal)?.collision, .solid)
    }

    func testBlockedGrid() throws {
        let tiles: [UInt32: LoomTileInfo] = [0: LoomTileInfo(collision: .solid), 1: LoomTileInfo(collision: .oneWay), 2: LoomTileInfo(collision: .slopeLeft), 3: LoomTileInfo(collision: .custom), 4: LoomTileInfo(trigger: "t")]
        let map = try map(["#-\\c", "t..#"], legend: ["#": 1, "-": 2, "\\": 3, "c": 4, "t": 5], tiles: tiles)
        XCTAssertEqual(map.blockedGrid(), [1, 0, 1, 1, 0, 0, 0, 1])
        var decorative = map
        decorative.layers[0].collides = false
        XCTAssertEqual(decorative.blockedGrid(), Array(repeating: 0, count: 8))
    }

    func testCollidersFullMapIsOneRect() {
        let side = 1024
        let tileset = LoomTileset(image: "t.png", tileWidth: 8, tileHeight: 8, columns: 1, tileCount: 1, tiles: [0: LoomTileInfo(collision: .solid)])
        let map = LoomTilemap(width: side, height: side, tileWidth: 8, tileHeight: 8, tilesets: [tileset], layers: [LoomTileLayer(name: "a", width: side, height: side, gids: Array(repeating: 1, count: side * side))])
        let colliders = map.colliders()
        XCTAssertEqual(colliders.solids, [LoomTileRect(x: 0, y: 0, width: side, height: side)])
        XCTAssertEqual(colliders.tileCount, side * side)
    }

    func testCollidersLShapeAndCheckerboard() throws {
        let solid: [UInt32: LoomTileInfo] = [0: LoomTileInfo(collision: .solid)]
        let shape = try map(["#....", "#....", "#####"], legend: ["#": 1], tiles: solid)
        let colliders = shape.colliders()
        XCTAssertEqual(colliders.solids, [LoomTileRect(x: 0, y: 0, width: 1, height: 3), LoomTileRect(x: 1, y: 2, width: 4, height: 1)])
        XCTAssertEqual(colliders.tileCount, 7)

        let block = try map(["##.", "###", "##."], legend: ["#": 1], tiles: solid)
        XCTAssertEqual(block.colliders().solids, [LoomTileRect(x: 0, y: 0, width: 2, height: 3), LoomTileRect(x: 2, y: 1, width: 1, height: 1)])

        let rows = (0..<8).map { y in String((0..<8).map { x -> Character in (x + y) % 2 == 0 ? "#" : "." }) }
        let checker = try map(rows, legend: ["#": 1], tiles: solid).colliders()
        XCTAssertEqual(checker.solids.count, 32)
        XCTAssertTrue(checker.solids.allSatisfy { $0.width == 1 && $0.height == 1 })
        XCTAssertEqual(checker.solids.first, LoomTileRect(x: 0, y: 0, width: 1, height: 1))
        XCTAssertEqual(checker.solids.last, LoomTileRect(x: 7, y: 7, width: 1, height: 1))
    }

    func testCollidersOneWayRuns() throws {
        let tiles: [UInt32: LoomTileInfo] = [0: LoomTileInfo(collision: .oneWay), 1: LoomTileInfo(collision: .solid)]
        var shape = try map(["--.-", "---.", "-#--"], legend: ["-": 1, "#": 2], tiles: tiles)
        shape.layers.append(LoomTileLayer(name: "over", width: 4, height: 3, gids: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 2]))
        let colliders = shape.colliders()
        XCTAssertEqual(colliders.oneWays, [
            LoomTileRect(x: 0, y: 0, width: 2, height: 1), LoomTileRect(x: 3, y: 0, width: 1, height: 1),
            LoomTileRect(x: 0, y: 1, width: 3, height: 1),
            LoomTileRect(x: 0, y: 2, width: 1, height: 1), LoomTileRect(x: 2, y: 2, width: 1, height: 1),
        ])
        XCTAssertEqual(colliders.solids, [LoomTileRect(x: 1, y: 2, width: 1, height: 1), LoomTileRect(x: 3, y: 2, width: 1, height: 1)])
        XCTAssertEqual(colliders.tileCount, 10)
    }

    func testCollidersTriggersPerName() throws {
        let tiles: [UInt32: LoomTileInfo] = [0: LoomTileInfo(trigger: "a"), 1: LoomTileInfo(trigger: "b"), 2: LoomTileInfo(collision: .solid, trigger: "a")]
        let shape = try map(["aabb", "aab.", "AA.."], legend: ["a": 1, "b": 2, "A": 3], tiles: tiles)
        let colliders = shape.colliders()
        let triggers = colliders.triggers.map { "\($0.name) \($0.rect.x),\($0.rect.y) \($0.rect.width)x\($0.rect.height)" }
        XCTAssertEqual(triggers, ["a 0,0 2x3", "b 2,0 2x1", "b 2,1 1x1"])
        XCTAssertEqual(colliders.solids, [LoomTileRect(x: 0, y: 2, width: 2, height: 1)])
        XCTAssertEqual(colliders.tileCount, 2)
        XCTAssertEqual(colliders, shape.colliders())
    }

    func testCollidersSlopesAndFlips() throws {
        let tiles: [UInt32: LoomTileInfo] = [0: LoomTileInfo(collision: .slopeRight), 1: LoomTileInfo(collision: .slopeLeft)]
        let tileset = LoomTileset(image: "t.png", tileWidth: 8, tileHeight: 8, columns: 2, tileCount: 2, tiles: tiles)
        let gids: [UInt32] = [1, 1 | LoomTilemap.flipHorizontal, 2, 1 | LoomTilemap.flipVertical, 2 | LoomTilemap.flipHorizontal]
        let map = LoomTilemap(width: 5, height: 1, tileWidth: 8, tileHeight: 8, tilesets: [tileset], layers: [LoomTileLayer(name: "a", width: 5, height: 1, gids: gids)])
        let colliders = map.colliders()
        XCTAssertEqual(colliders.polygons, [
            [SIMD2(0, 1), SIMD2(1, 0), SIMD2(1, 1)],
            [SIMD2(1, 1), SIMD2(1, 0), SIMD2(2, 1)],
            [SIMD2(2, 0), SIMD2(3, 1), SIMD2(2, 1)],
            [SIMD2(4, 0), SIMD2(4, 1), SIMD2(3, 0)],
            [SIMD2(5, 1), SIMD2(4, 1), SIMD2(5, 0)],
        ])
        for polygon in colliders.polygons {
            XCTAssertGreaterThan(LoomTilemap.signedArea(polygon), 0, "polygons wind with positive shoelace area: clockwise on screen with y down")
        }
        XCTAssertEqual(map.collision(1, 0), .slopeLeft)
        XCTAssertEqual(map.collision(3, 0), .slopeRight, "a vertically flipped slope becomes the ceiling triangle and keeps its horizontal direction")
        XCTAssertEqual(map.collision(4, 0), .slopeRight)
        XCTAssertTrue(colliders.solids.isEmpty)
        XCTAssertEqual(colliders.tileCount, 5)
    }

    func testCollidersCustomShapesFromFlippedTiles() {
        let shape = LoomTilePolygon([SIMD2(0, 0), SIMD2(0.5, 0), SIMD2(0.5, 0.25), SIMD2(0, 0.25)])
        let tileset = LoomTileset(image: "t.png", tileWidth: 8, tileHeight: 8, columns: 1, tileCount: 1, tiles: [0: LoomTileInfo(collision: .custom, shapes: [shape, LoomTilePolygon([SIMD2(0, 0), SIMD2(1, 1)])])])
        let gids: [UInt32] = [1, 1 | LoomTilemap.flipHorizontal, 1 | LoomTilemap.flipDiagonal, 1 | LoomTilemap.flipDiagonal | LoomTilemap.flipHorizontal, 1 | LoomTilemap.flipVertical]
        let map = LoomTilemap(width: 5, height: 1, tileWidth: 8, tileHeight: 8, tilesets: [tileset], layers: [LoomTileLayer(name: "a", width: 5, height: 1, gids: gids)])
        let polygons = map.colliders().polygons
        XCTAssertEqual(polygons.count, 5)
        let expected: [(SIMD2<Float>, SIMD2<Float>)] = [
            (SIMD2(0, 0), SIMD2(0.5, 0.25)),
            (SIMD2(1.5, 0), SIMD2(2, 0.25)),
            (SIMD2(2, 0), SIMD2(2.25, 0.5)),
            (SIMD2(3.75, 0), SIMD2(4, 0.5)),
            (SIMD2(4, 0.75), SIMD2(4.5, 1)),
        ]
        for (polygon, box) in zip(polygons, expected) {
            XCTAssertEqual(polygon.count, 4)
            let bounds = boundingBox(polygon)
            XCTAssertEqual(bounds.0, box.0)
            XCTAssertEqual(bounds.1, box.1)
            XCTAssertGreaterThan(LoomTilemap.signedArea(polygon), 0)
        }
    }

    func rasterise(_ rects: [LoomTileRect], width: Int, height: Int) -> [UInt8] {
        var grid = [UInt8](repeating: 0, count: width * height)
        for rect in rects {
            for y in rect.y..<(rect.y + rect.height) {
                for x in rect.x..<(rect.x + rect.width) {
                    XCTAssertEqual(grid[y * width + x], 0, "rects overlap at \(x),\(y)")
                    grid[y * width + x] = 1
                }
            }
        }
        return grid
    }

    func testCollidersPerChunkMatchWholeMap() {
        let width = 70
        let height = 45
        var rng = SplitMix64(seed: 99)
        let gids = (0..<width * height).map { _ -> UInt32 in
            let roll = rng.next() % 10
            return roll < 6 ? 1 : roll < 7 ? 2 : roll < 8 ? 3 | LoomTilemap.flipHorizontal : roll < 9 ? 4 : 0
        }
        let tiles: [UInt32: LoomTileInfo] = [0: LoomTileInfo(collision: .solid), 1: LoomTileInfo(collision: .oneWay), 2: LoomTileInfo(collision: .slopeRight), 3: LoomTileInfo(trigger: "t")]
        let tileset = LoomTileset(image: "t.png", tileWidth: 8, tileHeight: 8, columns: 4, tileCount: 4, tiles: tiles)
        var map = LoomTilemap(width: width, height: height, tileWidth: 8, tileHeight: 8, tilesets: [tileset], layers: [LoomTileLayer(name: "a", width: width, height: height, gids: gids)])
        map.setGid(layer: 0, x: 3, y: 4, gid: 1)
        map.setGid(layer: 0, x: 3, y: 5, gid: 0)
        map.setGid(layer: 0, x: width, y: 0, gid: 1)
        map.setGid(layer: 5, x: 0, y: 0, gid: 1)
        map.setGid(layer: 0, x: -1, y: 0, gid: 1)
        XCTAssertEqual(map.layers[0].gid(3, 4), 1)
        XCTAssertEqual(map.layers[0].gid(3, 5), 0)
        XCTAssertEqual(map.layers[0].gids.count, width * height)

        let whole = map.colliders()
        var chunkSolids: [LoomTileRect] = []
        var chunkOneWays: [LoomTileRect] = []
        var chunkTriggers: [LoomTileRect] = []
        var chunkPolygons = 0
        var chunkTiles = 0
        for chunkY in stride(from: 0, to: height, by: 16) {
            for chunkX in stride(from: 0, to: width, by: 16) {
                let chunk = map.colliders(region: LoomTileRect(x: chunkX, y: chunkY, width: 16, height: 16))
                for rect in chunk.solids + chunk.oneWays + chunk.triggers.map(\.rect) {
                    XCTAssertTrue(rect.x >= chunkX && rect.y >= chunkY && rect.x + rect.width <= chunkX + 16 && rect.y + rect.height <= chunkY + 16)
                }
                chunkSolids += chunk.solids
                chunkOneWays += chunk.oneWays
                chunkTriggers += chunk.triggers.map(\.rect)
                chunkPolygons += chunk.polygons.count
                chunkTiles += chunk.tileCount
            }
        }
        XCTAssertEqual(rasterise(chunkSolids, width: width, height: height), rasterise(whole.solids, width: width, height: height))
        XCTAssertEqual(rasterise(chunkOneWays, width: width, height: height), rasterise(whole.oneWays, width: width, height: height))
        XCTAssertEqual(rasterise(chunkTriggers, width: width, height: height), rasterise(whole.triggers.map(\.rect), width: width, height: height))
        XCTAssertEqual(rasterise(whole.solids, width: width, height: height), map.blockedGrid().enumerated().map { $0.element == 1 && map.collision($0.offset % width, $0.offset / width) == .solid ? 1 : 0 })
        XCTAssertEqual(chunkPolygons, whole.polygons.count)
        XCTAssertEqual(chunkTiles, whole.tileCount)

        XCTAssertEqual(map.colliders(region: LoomTileRect(x: -10, y: -10, width: Int.max, height: Int.max)), whole)
        XCTAssertEqual(map.colliders(region: LoomTileRect(x: Int.max, y: 0, width: Int.max, height: 4)), LoomTileColliders())
        XCTAssertEqual(map.colliders(region: LoomTileRect(x: 0, y: 0, width: -3, height: 4)), LoomTileColliders())
        let offset = map.colliders(region: LoomTileRect(x: 64, y: 40, width: 100, height: 100))
        XCTAssertTrue(offset.solids.allSatisfy { $0.x >= 64 && $0.y >= 40 && $0.x + $0.width <= width && $0.y + $0.height <= height })
        for polygon in offset.polygons {
            XCTAssertTrue(polygon.allSatisfy { $0.x >= 64 && $0.y >= 40 })
        }
    }

    func testTileCodeTableRemainsValidAfterTileEdits() throws {
        var terrain = try map(["#.=#", "s.##"], legend: ["#": 1, "=": 2, "s": 3], tiles: [
            0: LoomTileInfo(collision: .solid),
            1: LoomTileInfo(collision: .oneWay),
            2: LoomTileInfo(collision: .slopeRight, trigger: "step"),
        ])
        let codes = LoomTileCodeTable(terrain, cells: 4)
        let left = LoomTileRect(x: 0, y: 0, width: 2, height: 2)
        let right = LoomTileRect(x: 2, y: 0, width: 2, height: 2)
        XCTAssertEqual(terrain.colliders(region: left, codeTable: codes), terrain.colliders(region: left))
        let original = terrain.colliders(region: right, codeTable: codes)
        XCTAssertEqual(original, terrain.colliders(region: right))

        terrain.setGid(layer: 0, x: 2, y: 0, gid: 3)
        let rebuilt = terrain.colliders(region: right, codeTable: codes)
        XCTAssertNotEqual(rebuilt, original)
        XCTAssertEqual(rebuilt, terrain.colliders(region: right))
        XCTAssertEqual(rebuilt.triggers.map(\.name), ["step"])
    }

    #if canImport(LoomBenchSupport)
    func testCollidersPerformance() throws {
        try XCTSkipIf(LoomBenchCounters.counters() == nil, "thread instruction counters are unavailable")
        func instructions(_ work: () -> Void) -> UInt64 {
            let start = LoomBenchCounters.counters()?.instructions ?? 0
            work()
            return (LoomBenchCounters.counters()?.instructions ?? 0) - start
        }
        let side = 512
        var rng = SplitMix64(seed: 42)
        let gids = (0..<side * side).map { _ -> UInt32 in
            let roll = rng.next() % 100
            return roll < 45 ? 1 : roll < 50 ? 2 : roll < 52 ? 3 : roll < 53 ? 4 : 0
        }
        let tiles: [UInt32: LoomTileInfo] = [0: LoomTileInfo(collision: .solid), 1: LoomTileInfo(collision: .oneWay), 2: LoomTileInfo(collision: .slopeRight), 3: LoomTileInfo(trigger: "zone")]
        let tileset = LoomTileset(image: "t.png", tileWidth: 8, tileHeight: 8, columns: 4, tileCount: 4, tiles: tiles)
        let map = LoomTilemap(width: side, height: side, tileWidth: 8, tileHeight: 8, tilesets: [tileset], layers: [LoomTileLayer(name: "a", width: side, height: side, gids: gids)])
        _ = map.colliders()
        var best = UInt64.max
        var colliders = LoomTileColliders()
        for _ in 0..<3 {
            best = min(best, instructions { colliders = map.colliders() })
        }
        var chunk = LoomTileColliders()
        let chunkInstructions = instructions { chunk = map.colliders(region: LoomTileRect(x: 256, y: 256, width: 16, height: 16)) }
        print("colliders 16x16 chunk: \(chunkInstructions / 1_000) K instructions, solids \(chunk.solids.count)")
        var grid: [UInt8] = []
        let gridInstructions = instructions { grid = map.blockedGrid() }
        print("colliders 512x512 random: \(best / 1_000_000) M instructions, solids \(colliders.solids.count), oneWays \(colliders.oneWays.count), polygons \(colliders.polygons.count), triggers \(colliders.triggers.count), tiles \(colliders.tileCount); blockedGrid \(gridInstructions / 1_000_000) M instructions")
        XCTAssertEqual(grid.count, side * side)
        XCTAssertLessThan(colliders.solids.count, colliders.tileCount)
        XCTAssertLessThan(best, UInt64(side * side) * 2_000, "colliders for a random 512x512 map stay under 2000 instructions per tile")
    }
    #endif

    func testTiledSample() throws {
        let map = try LoomTiled.parse(Self.sampleJSON)
        XCTAssertEqual(map.width, 6)
        XCTAssertEqual(map.height, 4)
        XCTAssertEqual(map.tileWidth, 16)
        let tileset = try XCTUnwrap(map.tilesets.first)
        XCTAssertEqual(tileset.image, "tiles.png")
        XCTAssertEqual(tileset.columns, 4)
        XCTAssertEqual(tileset.tileCount, 16)
        XCTAssertEqual(tileset.margin, 1)
        XCTAssertEqual(tileset.spacing, 2)
        XCTAssertEqual(tileset.tiles[0]?.collision, .solid)
        XCTAssertEqual(tileset.tiles[1]?.collision, .oneWay)
        XCTAssertEqual(tileset.tiles[2]?.collision, .slopeRight)
        XCTAssertEqual(tileset.tiles[4]?.collision, .solid)
        XCTAssertEqual(tileset.tiles[5], LoomTileInfo(trigger: "exit"))
        XCTAssertEqual(tileset.tiles[6]?.collision, .oneWay)
        let custom = try XCTUnwrap(tileset.tiles[3])
        XCTAssertEqual(custom.collision, .custom)
        XCTAssertEqual(custom.shapes, [LoomTilePolygon([SIMD2(0, 0.5), SIMD2(1, 0.5), SIMD2(1, 1), SIMD2(0, 1)])])

        XCTAssertEqual(map.layers.map(\.name), ["ground", "decor", "fg/walls"])
        XCTAssertEqual(map.layers.map(\.collides), [true, false, true])
        XCTAssertEqual(map.layers[1].opacity, 0.5)
        XCTAssertEqual(map.layers[1].parallax, SIMD2(0.5, 1))
        XCTAssertEqual(map.layers[2].offset, SIMD2(3, 4))
        XCTAssertFalse(map.layers[2].visible)
        XCTAssertEqual(map.layers[2].gid(0, 0), 3 | LoomTilemap.flipHorizontal)

        XCTAssertEqual(map.objects.count, 3)
        XCTAssertEqual(map.objects[0], LoomMapObject(id: 1, name: "spawn", type: "player", x: 24, y: 40, properties: ["facing": "left", "lives": "3", "boss": "false"]))
        XCTAssertEqual(map.objects[1], LoomMapObject(id: 2, name: "coin", type: "pickup", x: 32, y: 32, width: 16, height: 16))
        XCTAssertEqual(map.objects[2].width, 20)

        XCTAssertEqual(map.collision(0, 0), .slopeLeft)
        XCTAssertEqual(map.collision(1, 0), .none)
        XCTAssertEqual(map.collision(2, 1), .oneWay)
        XCTAssertEqual(map.collision(1, 2), .slopeRight)
        XCTAssertEqual(map.collision(4, 2), .custom)
        XCTAssertEqual(map.collision(0, 3), .solid)
        XCTAssertEqual(map.blockedGrid(), [1, 0, 0, 0, 0, 0,
                                           0, 0, 0, 0, 0, 0,
                                           0, 1, 0, 0, 1, 0,
                                           1, 1, 1, 1, 1, 1])
        let colliders = map.colliders()
        XCTAssertEqual(colliders.solids, [LoomTileRect(x: 0, y: 3, width: 6, height: 1)])
        XCTAssertEqual(colliders.oneWays, [LoomTileRect(x: 2, y: 1, width: 2, height: 1)])
        XCTAssertEqual(colliders.polygons.count, 3)
        XCTAssertEqual(colliders.triggers.count, 1)
        XCTAssertEqual(colliders.triggers.first?.name, "exit")
        XCTAssertEqual(colliders.triggers.first?.rect, LoomTileRect(x: 5, y: 0, width: 1, height: 2))
        XCTAssertEqual(colliders.tileCount, 11)
    }

    func testTiledCollidesDefaultsToAllLayers() throws {
        var object = try sampleObject()
        var layers = try XCTUnwrap(object["layers"] as? [[String: Any]])
        layers[0].removeValue(forKey: "properties")
        var group = layers[2]
        var children = try XCTUnwrap(group["layers"] as? [[String: Any]])
        children[0].removeValue(forKey: "properties")
        group["layers"] = children
        layers[2] = group
        object["layers"] = layers
        let map = try parseObject(object)
        XCTAssertEqual(map.layers.map(\.collides), [true, true, true])
    }

    func testTiledCollidesFalseOnOneLayerKeepsTheOthersColliding() throws {
        var object = try sampleObject()
        var layers = try XCTUnwrap(object["layers"] as? [[String: Any]])
        layers[0].removeValue(forKey: "properties")
        layers[1]["properties"] = [["name": "collides", "type": "bool", "value": false]]
        var group = layers[2]
        var children = try XCTUnwrap(group["layers"] as? [[String: Any]])
        children[0].removeValue(forKey: "properties")
        group["layers"] = children
        layers[2] = group
        object["layers"] = layers
        let map = try parseObject(object)
        XCTAssertEqual(map.layers.map(\.collides), [true, false, true])
    }

    func layerData(_ gids: [UInt32]) -> Data {
        var bytes = Data(capacity: gids.count * 4)
        for gid in gids { withUnsafeBytes(of: gid.littleEndian) { bytes.append(contentsOf: $0) } }
        return bytes
    }

    func zlib(_ data: Data) -> Data {
        let input = [UInt8](data)
        var output: [UInt8] = [0x78, 0x9C]
        var pending = 0
        var pendingCount = 0
        func put(_ code: Int, _ count: Int) {
            for bit in (0..<count).reversed() {
                pending |= (code >> bit & 1) << pendingCount
                pendingCount += 1
                if pendingCount == 8 {
                    output.append(UInt8(pending))
                    pending = 0
                    pendingCount = 0
                }
            }
        }
        put(0b110, 3)
        var index = 0
        while index < input.count {
            if index > 0, input.count - index >= 258, input[index..<(index + 258)].allSatisfy({ $0 == input[index - 1] }) {
                put(0b11000101, 8)
                put(0, 5)
                index += 258
            } else {
                let byte = Int(input[index])
                if byte < 144 { put(0x30 + byte, 8) } else { put(0x190 + byte - 144, 9) }
                index += 1
            }
        }
        put(0, 7)
        while pendingCount > 0 { put(0, 1) }
        var a: UInt32 = 1
        var b: UInt32 = 0
        for byte in input {
            a = (a + UInt32(byte)) % 65521
            b = (b + a) % 65521
        }
        let adler = (b << 16) | a
        var result = Data(output)
        result.append(contentsOf: [UInt8(adler >> 24), UInt8((adler >> 16) & 0xFF), UInt8((adler >> 8) & 0xFF), UInt8(adler & 0xFF)])
        return result
    }

    func sampleWithGround(_ configure: (inout [String: Any]) -> Void) throws -> [String: Any] {
        var object = try sampleObject()
        var layers = try XCTUnwrap(object["layers"] as? [[String: Any]])
        configure(&layers[0])
        object["layers"] = layers
        return object
    }

    func testTiledBase64Uncompressed() throws {
        let gids: [UInt32] = (0..<24).map { UInt32($0 % 7) | ($0 == 5 ? LoomTilemap.flipVertical : 0) }
        let object = try sampleWithGround { layer in
            layer["encoding"] = "base64"
            layer["data"] = layerData(gids).base64EncodedString()
        }
        XCTAssertEqual(try parseObject(object).layers[0].gids, gids)
        let compressedEmpty = try sampleWithGround { layer in
            layer["encoding"] = "base64"
            layer["compression"] = ""
            layer["data"] = layerData(gids).base64EncodedString()
        }
        XCTAssertEqual(try parseObject(compressedEmpty).layers[0].gids, gids)
    }

    func testTiledZlib() throws {
        let gids: [UInt32] = (0..<24).map { UInt32(($0 * 3) % 8) | ($0 == 2 ? LoomTilemap.flipHorizontal : 0) }
        let object = try sampleWithGround { layer in
            layer["encoding"] = "base64"
            layer["compression"] = "zlib"
            layer["data"] = zlib(layerData(gids)).base64EncodedString()
        }
        XCTAssertEqual(try parseObject(object).layers[0].gids, gids)

        let short = try sampleWithGround { layer in
            layer["encoding"] = "base64"
            layer["compression"] = "zlib"
            layer["data"] = zlib(layerData(Array(gids.prefix(20)))).base64EncodedString()
        }
        assertRejects(short, containing: "inflate")
        let bomb = try sampleWithGround { layer in
            layer["encoding"] = "base64"
            layer["compression"] = "zlib"
            layer["data"] = zlib(Data(count: 1 << 22)).base64EncodedString()
        }
        assertRejects(bomb, containing: "inflate")
        let badHeader = try sampleWithGround { layer in
            layer["encoding"] = "base64"
            layer["compression"] = "zlib"
            var data = zlib(layerData(gids))
            data[1] = 0x00
            layer["data"] = data.base64EncodedString()
        }
        assertRejects(badHeader, containing: "zlib header")
    }

    func testTiledRejections() throws {
        var object = try sampleObject()
        var tilesets = try XCTUnwrap(object["tilesets"] as? [[String: Any]])
        tilesets.append(["firstgid": 100, "source": "../sets/forest.tsx"])
        object["tilesets"] = tilesets
        assertRejects(object, containing: "external tileset forest.tsx; embed it in the map")

        object = try sampleObject()
        object["infinite"] = true
        assertRejects(object, containing: "infinite")

        object = try sampleObject()
        object["orientation"] = "isometric"
        assertRejects(object, containing: "isometric")

        assertRejects(try sampleWithGround { $0["encoding"] = "base64"; $0["compression"] = "gzip"; $0["data"] = "AAAA" }, containing: "gzip")
        assertRejects(try sampleWithGround { $0["encoding"] = "base64"; $0["compression"] = "zstd"; $0["data"] = "AAAA" }, containing: "zstd")
        assertRejects(try sampleWithGround { $0["data"] = [1, 2, 3] }, containing: "expected 24")
        assertRejects(try sampleWithGround { $0["encoding"] = "base64"; $0["data"] = "AAAA" }, containing: "expected 96")
        assertRejects(try sampleWithGround { $0["data"] = Array(repeating: "1", count: 24) }, containing: "invalid gid")
        assertRejects(try sampleWithGround { $0["data"] = Array(repeating: -1, count: 24) }, containing: "invalid gid")
        assertRejects(try sampleWithGround { $0["data"] = Array(repeating: 1.5, count: 24) }, containing: "invalid gid")
        assertRejects(try sampleWithGround { $0["data"] = "nope" }, containing: "must be an array")
        assertRejects(try sampleWithGround { $0["name"] = 7 }, containing: "name must be a string")
        assertRejects(try sampleWithGround { $0["name"] = String(repeating: "x", count: 300) }, containing: "longer than")
        assertRejects(try sampleWithGround { $0["properties"] = (0..<65).map { ["name": "p\($0)", "type": "int", "value": $0] } }, containing: "properties")

        object = try sampleObject()
        object["width"] = -6
        assertRejects(object, containing: "width")
        object = try sampleObject()
        object["width"] = "6"
        assertRejects(object, containing: "width")
        object = try sampleObject()
        object["height"] = LoomTilemap.maxSide + 1
        assertRejects(object, containing: "height")
        object = try sampleObject()
        object["width"] = 4096
        object["height"] = 4096
        assertRejects(object, containing: "cells")
        object = try sampleObject()
        object["tilewidth"] = 0
        assertRejects(object, containing: "tilewidth")
        object = try sampleObject()
        object["layers"] = ["not a layer"]
        assertRejects(object, containing: "layer must be an object")
        object = try sampleObject()
        object["layers"] = (0..<17).map { ["type": "tilelayer", "name": "l\($0)", "data": Array(repeating: 0, count: 24)] }
        assertRejects(object, containing: "tile layers")
        object = try sampleObject()
        object["width"] = 1024
        object["height"] = 1024
        object["layers"] = (0..<2).map { ["type": "tilelayer", "name": "l\($0)", "encoding": "base64", "compression": "zlib", "data": zlib(Data(count: 4 << 20)).base64EncodedString()] }
        assertRejects(object, containing: "cells in total")
        object = try sampleObject()
        object["tilesets"] = (0..<33).map { ["firstgid": $0 * 16 + 1, "image": "a.png", "tilecount": 16, "columns": 4] }
        assertRejects(object, containing: "tilesets")
        object = try sampleObject()
        object["layers"] = [["type": "objectgroup", "objects": Array(repeating: ["x": 1, "y": 1], count: LoomTilemap.maxObjects + 1)]]
        assertRejects(object, containing: "objects")

        var nested: [String: Any] = ["type": "tilelayer", "name": "deep", "data": Array(repeating: 0, count: 24)]
        for _ in 0..<9 { nested = ["type": "group", "name": "g", "layers": [nested]] }
        object = try sampleObject()
        object["layers"] = [nested]
        assertRejects(object, containing: "deeper")

        object = try sampleObject()
        tilesets = try XCTUnwrap(object["tilesets"] as? [[String: Any]])
        tilesets[0]["tiles"] = [["id": 99]]
        object["tilesets"] = tilesets
        assertRejects(object, containing: "outside the tileset")
        tilesets[0]["tiles"] = [["id": 1, "properties": [["name": "collision", "type": "string", "value": "bouncy"]]]]
        object["tilesets"] = tilesets
        assertRejects(object, containing: "unknown collision bouncy")
        tilesets[0]["tiles"] = [["id": 1, "objectgroup": ["objects": [["x": "a"]]]]]
        object["tilesets"] = tilesets
        assertRejects(object, containing: "x must be")

        XCTAssertThrowsError(try LoomTiled.parse("[1, 2]"))
        XCTAssertThrowsError(try LoomTiled.parse("{"))
        XCTAssertThrowsError(try LoomTiled.parse(Data(count: LoomTiled.maxBytes + 1)))
        XCTAssertThrowsError(try LoomTiled.parse(String(repeating: "[", count: 100_000)))
    }

    func testTiledFuzz() throws {
        var rng = SplitMix64(seed: 0x5EED)
        let base = [UInt8](Self.sampleJSON.utf8)
        let alphabet = [UInt8]("{}[]\",:0123456789-.eE truefalsn".utf8)
        let inserts = ["-1", "1e309", "99999999999", "4096", "null", "true", "\"\"", "[]", "{}", "0.5", "\"base64\"", "\"zlib\"", "4294967295", "\"group\""].map { [UInt8]($0.utf8) }
        var parsed = 0
        for _ in 0..<2000 {
            var bytes = base
            let mutations = 1 + Int(rng.next() % 4)
            for _ in 0..<mutations where !bytes.isEmpty {
                let position = Int(rng.next() % UInt64(bytes.count))
                switch rng.next() % 5 {
                case 0:
                    bytes[position] = alphabet[Int(rng.next() % UInt64(alphabet.count))]
                case 1:
                    let length = min(bytes.count - position, 1 + Int(rng.next() % 16))
                    bytes.removeSubrange(position..<(position + length))
                case 2:
                    let length = min(bytes.count - position, 1 + Int(rng.next() % 64))
                    let target = Int(rng.next() % UInt64(bytes.count))
                    bytes.insert(contentsOf: bytes[position..<(position + length)], at: target)
                case 3:
                    var end = position
                    while end < bytes.count, (bytes[end] >= 0x30 && bytes[end] <= 0x39) || bytes[end] == 0x2D { end += 1 }
                    bytes.replaceSubrange(position..<end, with: inserts[Int(rng.next() % UInt64(inserts.count))])
                default:
                    bytes.insert(contentsOf: inserts[Int(rng.next() % UInt64(inserts.count))], at: position)
                }
            }
            do {
                let map = try LoomTiled.parse(Data(bytes))
                parsed += 1
                _ = map.colliders()
                _ = map.blockedGrid()
                _ = map.collision(Int(rng.next() % 8), Int(rng.next() % 8))
                for index in map.layers.indices {
                    let encoded = map.encodedGids(layer: index)
                    XCTAssertEqual(LoomTilemap.decodeGids(encoded, count: map.layers[index].gids.count), map.layers[index].gids)
                }
            } catch is LoomTilemapError {
            } catch {
                XCTFail("unexpected error type \(error)")
            }
        }
        print("tiled fuzz: \(parsed) of 2000 byte mutations parsed")
        XCTAssertGreaterThan(parsed, 0)

        let sample = try sampleObject()
        let replacements: [Any] = [-1, 0, 1, 2.5, 4096, 1e12, 4294967295, "x", "", true, false, NSNull(), [Any](), [String: Any](), [1, 2], ["name": "collides", "value": "yes"]]
        var structuralParsed = 0
        for _ in 0..<2000 {
            var object: Any = sample
            for _ in 0..<(1 + Int(rng.next() % 3)) {
                object = mutate(object, rng: &rng, replacements: replacements, depth: 0)
            }
            guard JSONSerialization.isValidJSONObject(object), let data = try? JSONSerialization.data(withJSONObject: object) else { continue }
            do {
                let map = try LoomTiled.parse(data)
                structuralParsed += 1
                _ = map.colliders()
                _ = map.colliders(region: LoomTileRect(x: 1, y: 1, width: 3, height: 2))
                _ = map.blockedGrid()
            } catch is LoomTilemapError {
            } catch {
                XCTFail("unexpected error type \(error)")
            }
        }
        print("tiled fuzz: \(structuralParsed) of 2000 structural mutations parsed")
        XCTAssertGreaterThan(structuralParsed, 0)
    }

    func mutate(_ value: Any, rng: inout SplitMix64, replacements: [Any], depth: Int) -> Any {
        let descend = depth < 6 && rng.next() % 5 != 0
        if var dictionary = value as? [String: Any], descend, !dictionary.isEmpty {
            let keys = dictionary.keys.sorted()
            let key = keys[Int(rng.next() % UInt64(keys.count))]
            if rng.next() % 8 == 0 {
                dictionary.removeValue(forKey: key)
            } else {
                dictionary[key] = mutate(dictionary[key]!, rng: &rng, replacements: replacements, depth: depth + 1)
            }
            return dictionary
        }
        if var array = value as? [Any], descend, !array.isEmpty {
            let index = Int(rng.next() % UInt64(array.count))
            array[index] = mutate(array[index], rng: &rng, replacements: replacements, depth: depth + 1)
            return array
        }
        return replacements[Int(rng.next() % UInt64(replacements.count))]
    }
}

struct SplitMix64 {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
