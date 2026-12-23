import LoomGame
import XCTest
@testable import Loom2D

final class OneWayPlatformTests: XCTestCase {
    private let halfSize = V2(0.3, 0.4)

    private func world(oneWay: Bool, slope: Float? = nil, type: P2BodyType = .static) -> P2World {
        let world = P2World()
        let ground = world.createBody(P2BodyDef(type: type))
        var platform = P2ShapeDef()
        platform.oneWay = oneWay
        world.addShape(ground, .box(halfWidth: 20, halfHeight: 0.1, center: V2(21, 1.1), angle: 0, radius: 0), platform)
        if let slope { world.addShape(ground, .polygon([V2(1, 1), V2(-9, 1 - 10 * slope), V2(-9, 1)], radius: 0)) }
        return world
    }

    private func run(_ world: P2World, from position: V2, standingOn normal: V2? = nil, move: Float, steps: Int) -> LoomPlatformerState {
        var state = LoomPlatformerState(position: position)
        if let normal {
            state.grounded = true
            state.groundNormal = normal
        }
        let queries = P2PlatformerWorld(world: world, body: -1, category: 1, mask: .max)
        for _ in 0..<steps {
            LoomPlatformer.step(&state, input: LoomPlatformerInput(move: move), tuning: LoomPlatformerTuning(), gravity: 30,
                                halfSize: halfSize, dt: 1 / 60, world: queries)
        }
        return state
    }

    func testWalkingDownASlopeReachesTheOneWayPlatformAtItsFoot() {
        for slope: Float in [0.1, 1.0 / 3, 0.6, 1] {
            let ramp = world(oneWay: true, slope: slope), normal = normalize(V2(slope, -1))
            for offset in 0..<100 {
                let corner = -3 - Float(offset) * 0.0011
                let start = V2(corner + halfSize.x, 1 - (1 - corner) * slope - halfSize.y) + normal * 0.01
                let state = run(ramp, from: start, standingOn: normal, move: 1, steps: 90)
                XCTAssertTrue(state.groundOneWay, "\(slope) \(offset)")
                XCTAssertEqual(state.position.y, 1 - halfSize.y - 0.005, accuracy: 0.0061, "\(slope) \(offset)")
                XCTAssertGreaterThan(state.position.x, 2, "\(slope) \(offset)")
            }
        }
    }

    func testFallingBodiesLandOnAOneWayPlatformFromAnyHeight() {
        let flat = world(oneWay: true)
        for offset in 0..<400 {
            let start = V2(5, -1 + Float(offset) * 0.0007)
            let state = run(flat, from: start, move: 0, steps: 90)
            XCTAssertTrue(state.groundOneWay, "\(offset)")
            XCTAssertEqual(state.position.y, 1 - halfSize.y - 0.005, accuracy: 0.0061, "\(offset)")
        }
    }

    func testABoxJustAboveAOneWayPlatformTouchesItAndAnOverlappingOnePasses() throws {
        let flat = world(oneWay: true, type: .kinematic)
        func cast(gap: Float, by motion: V2 = V2(0, 0.25)) -> LoomCastHit? {
            flat.castBox(halfSize: halfSize, from: V2(5, 1 - halfSize.y - gap), translation: motion, ignore: -1, category: 1, mask: .max, oneWay: true)
        }
        let touching = try XCTUnwrap(cast(gap: 0.003))
        XCTAssertEqual(touching.fraction, 0)
        XCTAssertEqual(touching.normal.y, -1, accuracy: 0.001)
        XCTAssertNil(cast(gap: 0.003, by: V2(0, -0.25)))
        XCTAssertNil(cast(gap: 0.003, by: V2(1, 0)))
        XCTAssertNil(cast(gap: -0.003))
        XCTAssertNil(cast(gap: -0.1))
        XCTAssertNil(cast(gap: -0.5))
    }

    func testABoxBesideTheCornerOfAOneWayPlatformPasses() {
        let flat = world(oneWay: true, type: .kinematic)
        func cast(from start: V2 = V2(0.698, 0.597), by motion: V2, halfSize: V2 = V2(0.3, 0.4)) -> LoomCastHit? {
            flat.castBox(halfSize: halfSize, from: start, translation: motion, ignore: -1, category: 1, mask: .max, oneWay: true)
        }
        XCTAssertNil(cast(by: V2(-0.1, 0.014)))
        XCTAssertNil(cast(by: V2(0.01, 0.25)))
        XCTAssertNil(cast(from: V2(0.75, 0.5), by: V2(-0.05, 0.1), halfSize: V2(0.25, 0.5)))
        XCTAssertNil(cast(from: V2(0.6968, 0.5976), by: V2(0.1, 0.05)))
        for motion in [V2(-0.1, 0.075), V2(0.1, 0.075)] {
            XCTAssertEqual(cast(from: V2(0.8125, 0.5), by: motion, halfSize: V2(0.25, 0.5))?.normal, V2(0, -1))
        }
        for x: Float in [0.7001, 0.71, 41.29, 41.2999] {
            for side: Float in [-0.1, 0, 0.1] {
                XCTAssertEqual(cast(from: V2(x, 0.5976), by: V2(side, 0.05))?.normal.y ?? 0, -1, accuracy: 0.001, "\(x) \(side)")
            }
        }
    }
    func testABoxBesideTheRoundedEndOfAOneWayPlatformPasses() {
        let world = P2World()
        var platform = P2ShapeDef()
        platform.oneWay = true
        world.addShape(world.createBody(P2BodyDef(type: .static)), .capsule(V2(1.1, 1.1), V2(4.9, 1.1), radius: 0.1), platform)
        func cast(from x: Float, by motion: V2) -> LoomCastHit? {
            world.castBox(halfSize: halfSize, from: V2(x, 0.599), translation: motion, ignore: -1, category: 1, mask: .max, oneWay: true)
        }
        XCTAssertNil(cast(from: 0.78, by: V2(-0.1, 0.014)))
        XCTAssertNil(cast(from: 5.22, by: V2(0.1, 0.014)))
        XCTAssertEqual(cast(from: 0.82, by: V2(0, 0.014))?.normal, V2(0, -1))
        XCTAssertEqual(cast(from: 3, by: V2(0.1, 0.014))?.normal, V2(0, -1))
    }
    private func tiltedWorld(direction: Float, type: P2BodyType = .static) -> (P2World, Int32, V2) {
        let world = P2World()
        var platform = P2ShapeDef()
        platform.oneWay = true
        let c = cos(Float.pi / 9), s = sin(Float.pi / 9)
        let body = world.createBody(P2BodyDef(type: type, angle: direction * Float.pi / 9))
        world.addShape(body, .box(halfWidth: 2, halfHeight: 0.1, center: V2(direction * (2 + s), c + 0.1), angle: 0, radius: 0), platform)
        return (world, body, V2(direction * s, -c))
    }

    func testABoxJustAboveATiltedOneWayPlatformKeepsItsNormal() throws {
        for direction: Float in [-1, 1] {
            for type: P2BodyType in [.static, .kinematic, .dynamic] {
                let (world, body, normal) = tiltedWorld(direction: direction, type: type)
                let velocity = type == .static ? .zero : V2(2, 0.5)
                if type != .static {
                    world.gravity = .zero
                    world.setLinearVelocity(body, velocity)
                    world.step(0.1)
                    XCTAssertGreaterThan(world.position(body).x, 0.1)
                }
                let start = world.position(body) + V2(2 * direction, 1.216)
                func cast(from: V2 = start, by motion: V2 = V2(0, 0.1), oneWay: Bool = true) -> LoomCastHit? {
                    world.castBox(halfSize: halfSize, from: from, translation: motion, ignore: -1, category: 1, mask: .max, oneWay: oneWay)
                }
                guard let hit = cast() else {
                    XCTFail("Нет контакта над склоном: \(direction), \(type)")
                    continue
                }
                XCTAssertEqual(hit.fraction, 0)
                XCTAssertEqual(hit.normal.x, normal.x, accuracy: 0.0001)
                XCTAssertEqual(hit.normal.y, normal.y, accuracy: 0.0001)
                XCTAssertEqual(hit.body, body)
                XCTAssertEqual(hit.velocity, velocity)
                XCTAssertTrue(hit.oneWay)
                XCTAssertNil(cast(from: start + V2(0, 0.006)))
                XCTAssertNil(cast(from: start + V2(0, 0.1)))
                XCTAssertNil(cast(by: V2(0, -0.1)))
                XCTAssertNil(cast(by: V2(0.1 * direction, 0.01)))
                XCTAssertNil(cast(oneWay: false))
                let swept = try XCTUnwrap(cast(from: start - V2(0, 0.05)))
                XCTAssertGreaterThan(swept.fraction, 0)
                XCTAssertEqual(swept.normal.x, normal.x, accuracy: 0.0001)
                XCTAssertEqual(swept.normal.y, normal.y, accuracy: 0.0001)
            }
        }
    }

    func testExactContactWithATiltedOneWayPlatformIsDistinctFromOverlap() throws {
        for direction: Float in [1, -1] {
            let world = P2World()
            var platform = P2ShapeDef()
            platform.oneWay = true
            let body = world.createBody(P2BodyDef(type: .static))
            let x = 7 * direction
            world.addShape(body, .polygon([V2(0, 0), V2(x, 2), V2(x, 3), V2(0, 1)], radius: 0), platform)
            let contactY: Float = 0.125
            func cast(at y: Float) -> LoomCastHit? {
                world.castBox(halfSize: V2(0.25, 0.375), from: V2(2 * direction, y), translation: V2(0, 0.1),
                              ignore: -1, category: 1, mask: .max, oneWay: true)
            }
            for overlapY in [contactY.nextUp, contactY + 0.00001, contactY + 0.001] {
                XCTAssertNil(cast(at: overlapY))
            }
            XCTAssertEqual(cast(at: contactY.nextDown)?.fraction, 0)
            let hit = try XCTUnwrap(cast(at: contactY))
            let normal = normalize(V2(2 * direction, -7))
            XCTAssertEqual(hit.fraction, 0)
            XCTAssertEqual(hit.normal.x, normal.x, accuracy: 0.000001)
            XCTAssertEqual(hit.normal.y, normal.y, accuracy: 0.000001)
        }
    }

    func testPlatformerLandsAndWalksDownATiltedOneWayPlatform() {
        for direction: Float in [-1, 1] {
            let (world, body, normal) = tiltedWorld(direction: direction)
            let start = V2(2 * direction, 1.216)
            let landed = run(world, from: start, move: 0, steps: 1)
            XCTAssertTrue(landed.landed)
            XCTAssertTrue(landed.groundOneWay)
            XCTAssertEqual(landed.groundBody, body)
            XCTAssertEqual(landed.position, start)
            let walking = run(world, from: landed.position, standingOn: landed.groundNormal, move: direction, steps: 12)
            XCTAssertTrue(walking.groundOneWay)
            XCTAssertEqual(walking.groundNormal.x, normal.x, accuracy: 0.0001)
            XCTAssertEqual(walking.groundNormal.y, normal.y, accuracy: 0.0001)
            XCTAssertGreaterThan(walking.position.x * direction, 2.5)
            XCTAssertEqual(dot(walking.position - start, normal), 0, accuracy: 0.005)
        }
    }

    func testDropFromATiltedOneWayPlatformLandsOnTheOneBelow() {
        for direction: Float in [-1, 1] {
            for move: Float in [-1, 0, 1] {
                let (world, tilted, _) = tiltedWorld(direction: direction)
                var platform = P2ShapeDef()
                platform.oneWay = true
                let flat = world.createBody(P2BodyDef(type: .static))
                world.addShape(flat, .box(halfWidth: 20, halfHeight: 0.1, center: V2(0, 3.1), angle: 0, radius: 0), platform)
                var state = run(world, from: V2(2 * direction, 1.1), move: 0, steps: 30)
                XCTAssertEqual(state.groundBody, tilted)
                let queries = P2PlatformerWorld(world: world, body: -1, category: 1, mask: .max)
                var landings: [Int32] = []
                for i in 0..<45 {
                    LoomPlatformer.step(&state, input: LoomPlatformerInput(move: move, jump: i == 0, down: true), tuning: LoomPlatformerTuning(),
                                        gravity: 30, halfSize: halfSize, dt: 1 / 60, world: queries)
                    if state.landed { landings.append(state.groundBody) }
                }
                XCTAssertEqual(landings, [flat], "direction \(direction), move \(move)")
            }
        }
    }

    func testABoxBesideEitherEndOfATiltedOneWayPlatformPasses() {
        for direction: Float in [-1, 1] {
            let (world, _, normal) = tiltedWorld(direction: direction)
            let lowEnd = V2(-4 * normal.y * direction, 1 + 4 * abs(normal.x))
            let casts: [(V2, V2)] = [
                (V2(-0.304 * direction, 0.599), V2(0, 0.1)),
                (V2(-0.302 * direction, 0.597), V2(-0.1 * direction, 0.05)),
                (lowEnd + V2(0.304 * direction, -0.401), V2(0, 0.1))
            ]
            for (from, motion) in casts {
                XCTAssertNil(world.castBox(halfSize: halfSize, from: from, translation: motion, ignore: -1, category: 1, mask: .max, oneWay: true))
            }
        }
    }
}
