@testable import Loom3D
import Loom3DPhysics
import LoomCore
import LoomSIMD
import XCTest

final class ScenePhysics3DTests: XCTestCase {
    func testStaticBodiesFollowTheDocumentAndKinematicBodiesPush() throws {
        let stage = try SceneStage("""
        state wall = 0
        state paddle = -3
        Scene3D(camera: .ortho(size: 10), gravity: [0, 0, 0]) {
            Mesh(.box).size([1, 2, 4]).position([wall, 1, 0]).body3d(.static).id("wall")
            Mesh(.box).size([0.5, 1, 1]).position([paddle, 0.5, 0]).animation(0.5).body3d(.kinematic).id("paddle")
            Mesh(.sphere).size(1).position([-1.5, 0.5, 0]).body3d(.dynamic).id("ball")
        }.frame(height: 300)
        """)
        let wall = try stage.node("wall")
        XCTAssertFalse(wall.driven)
        try stage.set("wall", .int(5))
        let w = try XCTUnwrap(stage.physics).world.position(wall.body)
        XCTAssertEqual(w.x, 5, accuracy: 1e-4, "a static body moves with its node")
        try stage.set("paddle", .int(-1))
        stage.run(1)
        let ball = try stage.node("ball")
        XCTAssertGreaterThan(ball.worldPosition.x, -1, "the kinematic paddle, tweened by the document, pushes the ball")
    }

    func testStaticBodiesFollowTheirAnimatedNode() throws {
        let stage = try SceneStage("""
        state wall = 0
        Scene3D(camera: .ortho(size: 10), gravity: [0, 0, 0]) {
            Mesh(.box).size([1, 2, 4]).position([wall, 1, 0]).animation(0.5).body3d(.static).id("wall")
        }.frame(height: 300)
        """)
        let wall = try stage.node("wall")
        let world = try XCTUnwrap(stage.physics).world
        try stage.set("wall", .int(5))
        stage.run(0.25)
        XCTAssertGreaterThan(wall.worldPosition.x, 0.5)
        XCTAssertLessThan(wall.worldPosition.x, 4.5)
        XCTAssertEqual(world.position(wall.body).x, wall.worldPosition.x, accuracy: 1e-3, "the collider moves with the drawn node")
        stage.run(0.75)
        XCTAssertEqual(wall.worldPosition.x, 5, accuracy: 1e-3)
        XCTAssertEqual(world.position(wall.body).x, 5, accuracy: 1e-3, "the collider ends where the node ends")
        XCTAssertEqual(try XCTUnwrap(stage.physics).staticTweens, 0)
    }

    func testStaticBodyRecreatedDuringAnimationFollowsItsNode() throws {
        let stage = try SceneStage("""
        state open = false
        Scene3D(camera: .ortho(size: 10), gravity: [0, 0, 0]) {
            Mesh(.box).size([1, 2, open ? 6 : 4]).position([open ? 5 : 0, 1, 0]).animation(0.5).body3d(.static).id("door")
        }.frame(height: 300)
        """)
        try stage.set("open", .bool(true))
        stage.run(1)
        let door = try stage.node("door")
        XCTAssertEqual(door.worldPosition.x, 5, accuracy: 1e-3)
        XCTAssertEqual(try XCTUnwrap(stage.physics).world.position(door.body).x, 5, accuracy: 1e-3)
    }

    func testMissingJointTargetKeepsTheBodysOtherJoints() throws {
        let stage = try SceneStage("""
        import g3d
        state hasHook = true
        state hasExtra = false
        Scene3D(camera: .ortho(size: 12), gravity: [0, 0, 0]) {
            if hasHook { Mesh(.box).size(0.4).position([-3, 2, 0]).body3d(.static).id("hook") }
            Mesh(.box).size(0.4).position([3, 2, 0]).body3d(.static).id("post")
            if hasExtra { Mesh(.box).size(0.4).position([0, 4, 0]).body3d(.static).id("extra") }
            Mesh(.sphere).size(0.4).position([0, 2, 0]).body3d(.dynamic)
                .joint3d(to: "nobody", kind: .distance)
                .joint3d(to: "hook", kind: .distance)
                .joint3d(to: "post", kind: .distance)
                .id("bob")
        }.frame(height: 300)
        """)
        let ph = try XCTUnwrap(stage.physics)
        XCTAssertEqual(ph.world.jointCount, 2, "the joints with existing targets build while the missing one waits")
        let bob = try stage.node("bob")
        let post = try stage.node("post")
        let built = bob.joints
        XCTAssertEqual(built.count, 2)
        try stage.set("hasExtra", .bool(true))
        XCTAssertEqual(bob.joints, built, "a missing target leaves the built joints in place")
        try stage.set("hasExtra", .bool(false))
        XCTAssertEqual(bob.joints, built)
        try stage.set("hasHook", .bool(false))
        XCTAssertEqual(ph.world.jointCount, 1, "removing one target keeps the body's other joint")
        XCTAssertEqual(bob.joints, [built[1]], "the joint to post stays")
        XCTAssertEqual(ph.jointBodies[bob.joints[0]]?.b, post.body)
        try stage.set("hasHook", .bool(true))
        XCTAssertEqual(ph.world.jointCount, 2, "a returning target builds its joint again")
    }

    func testGroupBodiesAreCompoundsAndTrustCapsBodies() throws {
        let stage = try SceneStage("""
        Scene3D(camera: .ortho(size: 10)) {
            Mesh(.plane).size([20, 1, 20]).body3d(.static)
            Group {
                Mesh(.box).size([2, 0.4, 0.4])
                Mesh(.box).size([0.4, 0.4, 2])
            }.position([0, 3, 0]).body3d(.dynamic).id("cross")
        }.frame(height: 300)
        """)
        stage.run(4)
        let cross = try stage.node("cross")
        XCTAssertEqual(cross.worldPosition.y, 0.2, accuracy: 0.03, "both arms land flat on the floor")
        let capped = try SceneStage("Scene3D(camera: .ortho(size: 8)) { for i in range(300) key i { Mesh(.box).position([i, 0, 0]).body3d(.static) } }.frame(height: 100)", trust: .untrusted)
        XCTAssertEqual(capped.physics?.world.bodyCount, P3Limits.untrusted.maxBodies)
    }

    func testSameStepsGiveTheSameResult() throws {
        func play() throws -> [F3] {
            let stage = try SceneStage("""
            Scene3D(camera: .ortho(size: 10)) {
                Mesh(.plane).size([20, 1, 20]).body3d(.static)
                for i in range(15) key i { Mesh(.box).size(0.6).position([(i % 5) * 0.7 - 1.4, 1 + floor(i / 5) * 0.8, (i % 3) * 0.3]).body3d(.dynamic) }
                for i in range(15) key i { Mesh(.sphere).size(0.6).position([(i % 5) * 0.7 - 1.2, 4 + floor(i / 5) * 0.8, (i % 3) * 0.3]).body3d(.dynamic) }
            }.frame(height: 300)
            """)
            try XCTUnwrap(stage.physics).world.watchdog.enabled = false
            stage.run(3)
            let out = stage.scene.nodes.filter { $0.driven }.map { $0.worldPosition }
            XCTAssertEqual(out.count, 30)
            return out
        }
        XCTAssertEqual(try play(), try play())
    }
}
