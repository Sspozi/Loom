import XCTest
@testable import Loom2D

final class SlowKinematicTests: XCTestCase {
    private func platform(_ world: P2World) -> Int32 {
        let body = world.createBody(P2BodyDef(type: .kinematic))
        world.addShape(body, .box(2, 1))
        return body
    }

    private func run(_ world: P2World, seconds: Int) {
        for _ in 0..<(seconds * 60) { world.step(1 / 60) }
    }

    func testSlowPlatformKeepsMovingWithItsRider() {
        let world = P2World()
        let lift = platform(world)
        let rider = world.createBody(P2BodyDef(position: V2(0, 1)))
        world.addShape(rider, .box(1, 1))
        world.setLinearVelocity(lift, V2(0, 0.04))
        run(world, seconds: 5)
        XCTAssertEqual(world.position(lift).y, 0.2, accuracy: 0.005)
        XCTAssertEqual(world.position(rider).y, world.position(lift).y + 1, accuracy: 0.03)
    }

    func testSlowTurntableKeepsTurning() {
        let world = P2World()
        let table = platform(world)
        world.setAngularVelocity(table, 0.01)
        run(world, seconds: 10)
        XCTAssertEqual(world.angle(table), 0.1, accuracy: 0.002)
        XCTAssertTrue(world.isAwake(table))
    }

    func testMotionTooSmallToMoveThePlatformFallsAsleep() {
        let world = P2World()
        let table = world.createBody(P2BodyDef(type: .kinematic, position: V2(1, 1), angle: 1))
        world.addShape(table, .box(2, 1))
        world.setLinearVelocity(table, V2(1e-8, 0))
        world.setAngularVelocity(table, 1e-8)
        run(world, seconds: 2)
        XCTAssertFalse(world.isAwake(table))
        XCTAssertTrue(world.isSleeping)
    }

    func testStoppedPlatformFallsAsleep() {
        let world = P2World()
        let lift = platform(world)
        world.setLinearVelocity(lift, V2(0, 0.04))
        run(world, seconds: 2)
        world.setLinearVelocity(lift, .zero)
        run(world, seconds: 2)
        XCTAssertFalse(world.isAwake(lift))
        XCTAssertTrue(world.isSleeping)
    }
}
