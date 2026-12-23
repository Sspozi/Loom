import XCTest
@testable import LoomCore
import LoomGame

final class ValueAndGameValuesTests: XCTestCase {
    func testWholeDoublesPrintWithoutAFractionUpToTheIntegerRange() {
        XCTAssertEqual(Value.double(999_999_500_000_000).text, "999999500000000")
        XCTAssertEqual(Value.double(1_000_000_500_000_000).text, "1000000500000000")
        XCTAssertEqual(Value.double(-1_500_000_500_000_000).text, "-1500000500000000")
        XCTAssertEqual(Value.double(12_000_000_500_000_000).text, "12000000500000000")
        XCTAssertEqual(Value.double(9_007_199_254_740_992).text, "9007199254740992")
        XCTAssertEqual(Value.double(1e18).text, "1000000000000000000")
        XCTAssertEqual(Value.double(1e19).text, "1e+19")
        XCTAssertEqual(Value.double(-1e19).text, "-1e+19")
        XCTAssertEqual(Value.double(1.5).text, "1.5")
        XCTAssertEqual(Value.double(40).text, "40")
    }

    func testValueAsDoubleCoversNumericBoolStringAndNonFiniteCases() {
        XCTAssertEqual(Value.int(42).asDouble, 42.0)
        XCTAssertEqual(Value.double(-3.5).asDouble, -3.5)
        XCTAssertEqual(Value.bool(true).asDouble, 1.0)
        XCTAssertEqual(Value.bool(false).asDouble, 0.0)
        XCTAssertEqual(Value.string("12.25").asDouble, 12.25)
        XCTAssertNil(Value.string("abc").asDouble)
        XCTAssertNil(Value.null.asDouble)
        XCTAssertNil(Value.list([]).asDouble)
        XCTAssertNil(Value.record([:]).asDouble)
        XCTAssertEqual(Value.double(.nan).asDouble?.isNaN, true)
        XCTAssertEqual(Value.double(.infinity).asDouble, .infinity)
        XCTAssertEqual(Value.double(-.infinity).asDouble, -.infinity)
        XCTAssertEqual(Value.string("nan").asDouble?.isNaN, true)
        XCTAssertEqual(Value.string("inf").asDouble, .infinity)
    }

    func testGameValuesTilemapRoundTripSortsTileIdsAndClampsFloats() throws {
        XCTAssertEqual(LoomGameValues.float(.double(2e8), 7), 1e7)
        XCTAssertEqual(LoomGameValues.float(.double(-2e8), 7), -1e7)
        XCTAssertEqual(LoomGameValues.float(.double(.nan), 7), 7)
        XCTAssertEqual(LoomGameValues.float(.double(.infinity), 7), 7)
        XCTAssertEqual(LoomGameValues.float(nil, 7), 7)
        XCTAssertEqual(LoomGameValues.float(.string("4.5"), 7), 4.5)

        let tiles: [UInt32: LoomTileInfo] = [
            9: LoomTileInfo(collision: .solid, shapes: [], trigger: "exit"),
            2: LoomTileInfo(collision: .oneWay, shapes: [LoomTilePolygon([SIMD2(0, 0), SIMD2(1, 0), SIMD2(1, 1)])], trigger: nil),
            5: LoomTileInfo(collision: .none, shapes: [], trigger: "coin")
        ]
        let tileset = LoomTileset(firstGid: 1, image: "sheet.png", imageWidth: 64, imageHeight: 64, tileWidth: 16, tileHeight: 16, columns: 4, tileCount: 16, margin: 0, spacing: 0, tiles: tiles)
        let layer = LoomTileLayer(name: "ground", width: 2, height: 2, gids: [1, 2, 0, 5], visible: true, opacity: 0.75, collides: true, offset: SIMD2(1, 2), parallax: SIMD2(1, 1))
        let object = LoomMapObject(id: 3, name: "spawn", type: "player", x: 10, y: 20, width: 16, height: 16, properties: ["role": "hero"])
        let map = LoomTilemap(width: 2, height: 2, tileWidth: 16, tileHeight: 16, tilesets: [tileset], layers: [layer], objects: [object])

        let encoded = LoomGameValues.tilemap(map)
        guard case let .record(root) = encoded,
              let encodedTilesets = root["tilesets"]?.asList,
              case let .record(firstSet)? = encodedTilesets.first,
              let encodedTiles = firstSet["tiles"]?.asList else {
            return XCTFail("expected encoded tileset tiles")
        }
        XCTAssertEqual(encodedTiles.compactMap { $0.asList?.first?.asInt }, [2, 5, 9])

        let decoded = try XCTUnwrap(LoomGameValues.tilemap(encoded))
        XCTAssertEqual(decoded.map.width, 2)
        XCTAssertEqual(decoded.map.height, 2)
        XCTAssertEqual(decoded.map.tilesets.count, 1)
        XCTAssertEqual(decoded.map.tilesets[0].tiles.keys.sorted(), [2, 5, 9])
        XCTAssertEqual(decoded.map.tilesets[0].tiles[9]?.trigger, "exit")
        XCTAssertEqual(decoded.map.tilesets[0].tiles[2]?.shapes.count, 1)
        XCTAssertEqual(decoded.map.layers.count, 1)
        XCTAssertEqual(decoded.map.layers[0].gids, [1, 2, 0, 5])
        XCTAssertEqual(decoded.map.objects.first?.properties["role"], "hero")
    }

    func testCustomCollidersFollowTheTileSizeInsideMapCells() {
        func polygon(tileWidth: Int, tileHeight: Int, shape: [SIMD2<Float>]) -> [SIMD2<Float>] {
            let tileset = LoomTileset(image: "tiles.png", tileWidth: tileWidth, tileHeight: tileHeight, columns: 1, tileCount: 1, tiles: [0: LoomTileInfo(collision: .custom, shapes: [LoomTilePolygon(shape)])])
            let map = LoomTilemap(width: 1, height: 1, tileWidth: 16, tileHeight: 16, tilesets: [tileset], layers: [LoomTileLayer(name: "ground", width: 1, height: 1, gids: [1])])
            return map.colliders().polygons.first ?? []
        }
        let lowerHalf = [SIMD2<Float>(0, 0.5), SIMD2(1, 0.5), SIMD2(1, 1), SIMD2(0, 1)]
        XCTAssertEqual(polygon(tileWidth: 16, tileHeight: 32, shape: lowerHalf), [SIMD2(0, 0), SIMD2(1, 0), SIMD2(1, 1), SIMD2(0, 1)])
        let fullTile = [SIMD2<Float>(0, 0), SIMD2(1, 0), SIMD2(1, 1), SIMD2(0, 1)]
        XCTAssertEqual(polygon(tileWidth: 32, tileHeight: 16, shape: fullTile), [SIMD2(0, 0), SIMD2(2, 0), SIMD2(2, 1), SIMD2(0, 1)])
        XCTAssertEqual(polygon(tileWidth: 8, tileHeight: 8, shape: fullTile), [SIMD2(0, 0.5), SIMD2(0.5, 0.5), SIMD2(0.5, 1), SIMD2(0, 1)])
    }

    func testGameValuesLayerBitsHandlesNumbersStringsListsAndInvalidInputs() {
        var names = ["player", "enemy"]
        XCTAssertEqual(LoomGameValues.layerBits(.int(5), names: &names, limit: 8), 5)
        XCTAssertEqual(LoomGameValues.layerBits(.double(-10), names: &names, limit: 8), 0)
        XCTAssertNil(LoomGameValues.layerBits(.double(.nan), names: &names, limit: 8))
        XCTAssertEqual(LoomGameValues.layerBits(.string("enemy"), names: &names, limit: 8), 0b10)
        XCTAssertEqual(LoomGameValues.layerBits(.list([.string("player"), .string("coin")]), names: &names, limit: 8), 0b101)
        XCTAssertEqual(names, ["player", "enemy", "coin"])
    }

    func testValueAndArrayFiniteNumericHelpers() {
        let args: [Value] = [
            .int(10),
            .double(2.5),
            .string("-5000000"),
            .bool(true),
            .double(.nan),
            .double(.infinity),
            .double(-.infinity),
            .string("invalid"),
            .null
        ]

        XCTAssertEqual(args.finiteDouble(at: 0), 10.0)
        XCTAssertEqual(args.finiteFloat(at: 1), 2.5)
        XCTAssertEqual(args.clampedFloat(at: 2, limit: 1e6), -1e6)
        XCTAssertEqual(args.clampedFloat(at: 0, in: 1...8), 8)
        XCTAssertEqual(args.clampedFloat(at: 3, in: 2...5), 2)
        XCTAssertNil(args.finiteDouble(at: 4))
        XCTAssertNil(args.finiteFloat(at: 5))
        XCTAssertNil(args.clampedFloat(at: 6, limit: 1e6))
        XCTAssertNil(args.finiteFloat(at: 7))
        XCTAssertNil(args.finiteFloat(at: 8))
        XCTAssertNil(args.finiteFloat(at: -1))
        XCTAssertNil(args.finiteFloat(at: args.count))
    }

    func testFiniteFloatRejectsOverflowAfterNarrowing() {
        let maximum = Double(Float.greatestFiniteMagnitude)
        let args: [Value] = [.double(maximum), .double(-maximum), .double(1e100), .double(-1e100), .string("1e100"), .string("-1e100")]
        XCTAssertEqual(args.finiteFloat(at: 0), Float.greatestFiniteMagnitude)
        XCTAssertEqual(args.finiteFloat(at: 1), -Float.greatestFiniteMagnitude)
        for value in args.dropFirst(2) {
            XCTAssertNotNil(value.asFiniteDouble)
            XCTAssertNil(value.asFiniteFloat)
        }
        XCTAssertNil(args.finiteFloat(at: 2))
        XCTAssertNil(args.finiteFloat(at: 3))
        XCTAssertEqual(args.clampedFloat(at: 2, limit: 1e6), 1e6)
        XCTAssertEqual(args.clampedFloat(at: 3, limit: 1e6), -1e6)
    }

}
