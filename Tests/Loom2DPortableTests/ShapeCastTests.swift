import XCTest
@testable import Loom2D

final class ShapeCastTests: XCTestCase {
    @discardableResult
    private func obstacle(_ world: P2World, _ geometry: P2Geometry, at position: V2 = .zero,
                          angle: Float = 0, type: P2BodyType = .static, def: P2ShapeDef = P2ShapeDef()) -> Int32 {
        let body = world.createBody(P2BodyDef(type: type, position: position, angle: angle))
        world.addShape(body, geometry, def)
        return body
    }

    func testShallowSweepChoosesFloorBeforeLaterWall() throws {
        let world = P2World()
        let floor = obstacle(world, .box(200, 1), at: V2(0, 0.5))
        let wall = obstacle(world, .box(1, 10), at: V2(30, 0), type: .dynamic)
        let start = V2(-50, -1.5), motion = V2(100, 2)
        let hit = try XCTUnwrap(world.shapeCast(.circle(0.5), from: P2Transform(p: start), translation: motion))
        XCTAssertEqual(hit.body, floor)
        XCTAssertEqual(hit.fraction, 0.5, accuracy: 1e-6)
        let box = try XCTUnwrap(world.castBox(halfSize: V2(1, 0.5), from: start, translation: motion,
                                              ignore: wall, category: 1, mask: 1, oneWay: false))
        XCTAssertEqual(box.body, floor)
        XCTAssertEqual(box.fraction, hit.fraction, accuracy: 1e-6)
        XCTAssertEqual(box.normal, V2(0, -1))
    }

    func testTangentAndNearMissAtRoundedCorner() throws {
        let world = P2World()
        obstacle(world, .circle(0.75))
        func sweep(_ y: Float) -> Float? {
            world.shapeCast(.circle(0.25), from: P2Transform(p: V2(-2000, y)), translation: V2(4000, 0))?.fraction
        }
        XCTAssertNil(sweep(1.001))
        XCTAssertEqual(try XCTUnwrap(sweep(1)), 0.5, accuracy: 1e-7)
        XCTAssertEqual(try XCTUnwrap(sweep(0.8)), 1999.4 / 4000, accuracy: 1e-7)
    }

    func testRoundedBoxHitsCapsuleEndWithRadialNormal() throws {
        let world = P2World()
        obstacle(world, .capsule(.zero, V2(3, 0), radius: 0.75))
        let hit = try XCTUnwrap(world.castBox(halfSize: V2(1, 1), radius: 0.25, from: V2(-5, -1.8),
                                              translation: V2(10, 0), ignore: -1, category: 1, mask: 1, oneWay: false))
        XCTAssertEqual(hit.fraction, 0.34, accuracy: 1e-6)
        XCTAssertEqual(hit.normal.x, -0.6, accuracy: 1e-6)
        XCTAssertEqual(hit.normal.y, -0.8, accuracy: 1e-6)
    }

    func testOneWayUsesFaceNormalNotOppositeTravel() throws {
        let world = P2World()
        var def = P2ShapeDef()
        def.oneWay = true
        obstacle(world, .segment(V2(-100, 0), V2(100, 0)), def: def)
        func sweep(_ y: Float, _ dy: Float, enabled: Bool = true) -> V2? {
            world.castBox(halfSize: V2(0.5, 0.5), from: V2(-50, y), translation: V2(100, dy),
                          ignore: -1, category: 1, mask: 1, oneWay: enabled)?.normal
        }
        XCTAssertEqual(sweep(-1.5, 2), V2(0, -1))
        XCTAssertNil(sweep(1.5, -2))
        XCTAssertNil(sweep(-1.5, 2, enabled: false))
        XCTAssertNil(sweep(-0.4, 2))
    }

    func testParallelSegmentsAndInitialOverlap() throws {
        let world = P2World()
        obstacle(world, .segment(V2(2, 0), V2(-2, 0)))
        let segment = P2Geometry.segment(V2(-1, 0), V2(1, 0))
        func sweep(_ start: V2, _ motion: V2) -> Float? {
            world.shapeCast(segment, from: P2Transform(p: start), translation: motion)?.fraction
        }
        XCTAssertEqual(sweep(V2(-5, 0), V2(8, 0)), 0.25)
        XCTAssertEqual(sweep(.zero, V2(0, 1)), 0)
        XCTAssertNil(sweep(V2(-5, 0.001), V2(8, 0)))
        XCTAssertNil(sweep(.zero, .zero))
        XCTAssertNil(sweep(V2(-5, 0), V2(2, 0)))
    }

    func testBoxSweepsAgainstIndependentSlabIntervals() {
        let world = P2World()
        obstacle(world, .box(4, 2))
        let half = V2(0.5, 0.25)
        let extent = V2(2, 1) + half
        for x in -5...5 {
            for y in -4...4 {
                let start = V2(Float(x), Float(y))
                for dx in -3...3 {
                    for dy in -3...3 where dx != 0 || dy != 0 {
                        let delta = V2(Float(dx), Float(dy))
                        var enter: Float = 0, exit: Float = 1
                        for axis in 0..<2 {
                            if delta[axis] == 0 {
                                if abs(start[axis]) > extent[axis] { exit = -1 }
                            } else {
                                let a = (-extent[axis] - start[axis]) / delta[axis]
                                let b = (extent[axis] - start[axis]) / delta[axis]
                                enter = max(enter, min(a, b))
                                exit = min(exit, max(a, b))
                            }
                        }
                        let hit = world.shapeCast(.box(1, 0.5), from: P2Transform(p: start), translation: delta)
                        if enter <= exit && enter < 1 {
                            XCTAssertEqual(hit?.fraction ?? -1, enter, accuracy: 1e-6, "\(start) + \(delta)")
                        } else {
                            XCTAssertNil(hit, "\(start) + \(delta)")
                        }
                    }
                }
            }
        }
    }
}
