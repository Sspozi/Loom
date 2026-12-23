import XCTest
@testable import Loom2D

final class JointedSweepTests: XCTestCase {
    private func distanceAfterOneStep(collideConnected: Bool?) -> Float {
        let world = P2World(P2WorldDef(gravity: .zero))
        let wall = world.createBody(P2BodyDef(type: .static))
        world.addShape(wall, .box(0.2, 2))
        let bead = world.createBody(P2BodyDef(position: V2(-0.6, 0)))
        world.addShape(bead, .circle(0.1))
        if let collideConnected {
            var rail = P2JointDef(type: .prismatic, bodyA: wall, bodyB: bead)
            rail.collideConnected = collideConnected
            XCTAssertGreaterThanOrEqual(world.createJoint(rail), 0)
        }
        world.setLinearVelocity(bead, V2(60, 0))
        world.step(1 / 60)
        return world.position(bead).x
    }

    func testFastBodyPassesTheBodyItsJointKeepsItFromTouching() {
        XCTAssertEqual(distanceAfterOneStep(collideConnected: false), 0.4, accuracy: 0.01)
    }

    func testFastBodyStillStopsAtBodiesItCollidesWith() {
        XCTAssertEqual(distanceAfterOneStep(collideConnected: nil), -0.2, accuracy: 0.02)
        XCTAssertEqual(distanceAfterOneStep(collideConnected: true), -0.2, accuracy: 0.02)
    }
}
