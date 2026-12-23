import XCTest
import AppKit
import simd
@testable import Loom3D
@testable import LoomUI
import Loom3DPhysics
import LoomCompiler
import LoomCore

final class Physics3DFlowTests: XCTestCase {
    override func setUp() {
        Loom3D.install()
        Loom3D.headless = true
    }

    override func tearDown() {
        Loom3D.headless = false
    }

    func view(_ source: String, trust: LoomTrust = .app) throws -> (LoomView, LoomScenePlugin) {
        let doc = try LoomCompiler.compile(source)
        let v = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 400, height: 300), trust: trust)
        v.startSources()
        v.updateNow()
        let p = try XCTUnwrap(v.plugin(LoomScenePlugin.self))
        return (v, p)
    }

    func run(_ p: LoomScenePlugin, seconds: Double) {
        for _ in 0..<Int(seconds * 120) { p.tick(1 / 120) }
    }

    static let drop = """
    import g3d
    state hits = []
    state settled = 0
    state entered = []
    state showBall = true
    on collide3d(a, b, speed) { hits = hits + [a + ":" + b] }
    on sensor3d(s, o) { entered = entered + [s + ":" + o] }
    on settle3d() { settled += 1 }
    Scene3D(camera: .perspective(fov: 50, position: [0, 6, 10])) {
        Mesh(.plane).size([20, 1, 20]).body3d(.static).id("floor")
        Mesh(.box).size([2, 0.2, 2]).position([0, 1.5, 0]).body3d(.static, sensor: true).visible(false).id("gate")
        if showBall { Mesh(.sphere).size(1).position([0, 4, 0]).body3d(.dynamic, restitution: 0.2).id("ball") }
    }.frame(height: 300)
    """

    func testCompilerStoresBodyAndJointsInTheNodeRecord() throws {
        let doc = try LoomCompiler.compile("""
        Scene3D(camera: .ortho(size: 8), gravity: [0, -5, 0]) {
            Mesh(.box).body3d(.kinematic, shape: .capsule, friction: 0.2).joint3d(to: "a", kind: .hinge, motor: 90).joint3d(kind: .spring, hertz: 3).id("b")
        }.frame(height: 100)
        """)
        let records = doc.nodes.flatMap { $0.props }.compactMap { p -> LoomRecord? in
            guard p.key == .node3d, case let .constant(.record(r)) = p.value else { return nil }
            return r
        }
        let r = try XCTUnwrap(records.first)
        let body = try XCTUnwrap(r["body"]?.asRecord)
        XCTAssertEqual(body["type"], .string("kinematic"))
        XCTAssertEqual(body["shape"], .string("capsule"))
        let joints = try XCTUnwrap(r["joints"]?.asList)
        XCTAssertEqual(joints.count, 2)
        XCTAssertEqual(joints[0].asRecord?["kind"], .string("hinge"))
        XCTAssertEqual(joints[0].asRecord?["to"], .string("a"))
        XCTAssertEqual(joints[1].asRecord?["kind"], .string("spring"))
        XCTAssertEqual(try Document(data: doc.encoded()), doc)
        XCTAssertThrowsError(try LoomCompiler.compile("Scene3D(camera: .ortho(size: 4)) { Mesh(.box).body3d(.floating) }"))
        XCTAssertThrowsError(try LoomCompiler.compile("Scene3D(camera: .ortho(size: 4)) { Mesh(.box).body3d(.dynamic, shape: .cone) }"))
        XCTAssertThrowsError(try LoomCompiler.compile("Scene3D(camera: .ortho(size: 4)) { Mesh(.box).body3d(.dynamic, wobble: 2) }"))
        XCTAssertThrowsError(try LoomCompiler.compile("Scene3D(camera: .ortho(size: 4)) { Mesh(.box).joint3d(to: \"a\", kind: .unknown) }"))
    }

    func testBallFallsRestsOnTheFloorAndTheClockStops() throws {
        let (v, p) = try view(Physics3DFlowTests.drop)
        let ball = try XCTUnwrap(p.scene.node("ball"))
        XCTAssertTrue(ball.driven)
        XCTAssertTrue(p.wantsClock)
        let evaluations = v.runtime.stats.evaluations
        run(p, seconds: 0.4)
        XCTAssertLessThan(ball.worldPosition.y, 4, "the ball falls on the scene clock")
        run(p, seconds: 5)
        XCTAssertEqual(ball.worldPosition.y, 0.5, accuracy: 0.03, "rests on the plane's top face")
        XCTAssertEqual(v.runtime.value(of: "settled"), .int(1))
        XCTAssertFalse(p.wantsClock, "a world at rest stops the clock")
        let hits = (v.runtime.value(of: "hits")?.asList ?? []).compactMap { $0.asString }
        XCTAssertTrue(hits.contains("floor:ball") || hits.contains("ball:floor"), "collide3d names both bodies: \(hits)")
        let entered = (v.runtime.value(of: "entered")?.asList ?? []).compactMap { $0.asString }
        XCTAssertEqual(entered.first, "gate:ball")
        XCTAssertLessThan(v.runtime.stats.evaluations - evaluations, 12, "only the event handlers evaluate; bodies move without document work")
        let g = p.query("g3d.position", [.string("ball")]).asList?.compactMap { $0.asDouble } ?? []
        XCTAssertEqual(g.count, 3)
        XCTAssertEqual(g[1], 0.5, accuracy: 0.03)
    }

    func testActionsQueriesAndRemoval() throws {
        let (v, p) = try view(Physics3DFlowTests.drop)
        run(p, seconds: 4)
        XCTAssertFalse(p.wantsClock)
        p.perform("g3d.push", [.string("ball"), .int(0), .int(6), .int(0)])
        XCTAssertTrue(p.wantsClock, "an action wakes the world")
        run(p, seconds: 0.25)
        let up = try XCTUnwrap(p.scene.node("ball")).worldPosition.y
        XCTAssertGreaterThan(up, 1)
        let vel = p.query("g3d.velocity", [.string("ball")]).asList?.compactMap { $0.asDouble } ?? []
        XCTAssertEqual(vel.count, 3)
        p.perform("g3d.place", [.string("ball"), .int(3), .int(2), .int(0)])
        XCTAssertEqual(try XCTUnwrap(p.scene.node("ball")).bodyPos.x, 3, accuracy: 1e-4)
        let down = p.query("g3d.raycast", [.int(0), .int(5), .int(0), .int(0), .int(-5), .int(0)]).asRecord
        XCTAssertEqual(down?["id"], .string("floor"))
        XCTAssertEqual(down?["y"]?.asDouble ?? -1, 0, accuracy: 1e-3)
        let sweep = p.query("g3d.shapeCast", [.double(0.5), .int(-3), .int(5), .int(0), .int(-3), .int(-5), .int(0)]).asRecord
        XCTAssertEqual(sweep?["id"], .string("floor"))
        XCTAssertEqual(sweep?["y"]?.asDouble ?? -1, 0.5, accuracy: 0.02)
        XCTAssertEqual(sweep?["ny"]?.asDouble ?? 0, 1, accuracy: 0.02)
        run(p, seconds: 3)
        XCTAssertEqual(p.physicsStats?.bodies, 3)
        v.runtime.set("showBall", .bool(false))
        v.updateNow()
        XCTAssertEqual(p.physicsStats?.bodies, 2, "removing the element destroys its body")
        v.runtime.set("showBall", .bool(true))
        v.updateNow()
        XCTAssertEqual(p.physicsStats?.bodies, 3)
        XCTAssertEqual(try XCTUnwrap(p.scene.node("ball")).bodyPos.y, 4, accuracy: 1e-4, "a new element starts where the document places it")
        p.perform("g3d.gravity", [.int(0), .int(0), .int(0)])
        run(p, seconds: 1)
        XCTAssertEqual(try XCTUnwrap(p.scene.node("ball")).worldPosition.y, 4, accuracy: 1e-3, "no gravity, no fall")
        p.perform("g3d.reset", [])
        XCTAssertEqual(try XCTUnwrap(p.scene.node("ball")).bodyPos.y, 4, accuracy: 1e-4)
    }

    func testPositiveMotorsAndLimitsMoveTheBodyAlongItsOwnAxis() throws {
        let (_, p) = try view("""
        import g3d
        Scene3D(camera: .ortho(size: 10), gravity: [0, 0, 0]) {
            Mesh(.box).size([1, 4, 1]).position([-3, 0, 0]).body3d(.static).id("rail")
            Mesh(.box).size(0.5).position([-3, 0, 0]).body3d(.dynamic).joint3d(to: "rail", kind: .slider, axis: [0, 1, 0], lower: -0.5, upper: 1.5, motor: 1, force: 500).id("lift")
            Mesh(.box).size(0.5).position([0, 0, 0]).body3d(.dynamic).joint3d(kind: .slider, axis: [1, 0, 0], motor: 1, force: 500).id("cart")
            Mesh(.box).size([3, 0.2, 0.5]).position([3, 0, 0]).body3d(.dynamic).joint3d(kind: .hinge, axis: [0, 0, 1], lower: -30, upper: 45, motor: 90, force: 500).id("arm")
            Mesh(.box).size([3, 0.2, 0.5]).position([3, 4, 0]).body3d(.dynamic).joint3d(kind: .motor, axis: [0, 0, 1], lower: -30, upper: 45, motor: 90, force: 500).id("motorArm")
        }.frame(height: 300)
        """)
        run(p, seconds: 0.5)
        XCTAssertEqual(try XCTUnwrap(p.scene.node("lift")).worldPosition.y, 0.5, accuracy: 0.05, "a positive slider motor moves the body up its axis")
        XCTAssertEqual(try XCTUnwrap(p.scene.node("cart")).worldPosition.x, 0.5, accuracy: 0.05)
        let turning = try XCTUnwrap(p.scene.node("arm")).bodyRot
        XCTAssertGreaterThan(turning.imag.z * turning.real, 0, "a positive hinge motor turns the body counterclockwise about its axis")
        let motorTurning = try XCTUnwrap(p.scene.node("motorArm")).bodyRot
        XCTAssertGreaterThan(motorTurning.imag.z * motorTurning.real, 0, "a motor joint turns the body the same way as a hinge")
        run(p, seconds: 2)
        XCTAssertEqual(try XCTUnwrap(p.scene.node("lift")).worldPosition.y, 1.5, accuracy: 0.05, "upper is the furthest the body goes along its axis")
        let arm = try XCTUnwrap(p.scene.node("arm")).bodyRot
        XCTAssertEqual(2 * atan2(arm.imag.z, arm.real), .pi / 4, accuracy: 0.05, "upper is the hinge's furthest angle")
        let motorArm = try XCTUnwrap(p.scene.node("motorArm")).bodyRot
        XCTAssertEqual(2 * atan2(motorArm.imag.z, motorArm.real), .pi / 4, accuracy: 0.05, "upper is the motor joint's furthest angle")
        p.perform("g3d.motor", [.string("lift"), .int(-1)])
        p.perform("g3d.motor", [.string("arm"), .int(-90)])
        p.perform("g3d.motor", [.string("motorArm"), .int(-90)])
        run(p, seconds: 3)
        XCTAssertEqual(try XCTUnwrap(p.scene.node("lift")).worldPosition.y, -0.5, accuracy: 0.05, "lower stops it going back")
        let back = try XCTUnwrap(p.scene.node("arm")).bodyRot
        XCTAssertEqual(2 * atan2(back.imag.z, back.real), -.pi / 6, accuracy: 0.05)
        let motorBack = try XCTUnwrap(p.scene.node("motorArm")).bodyRot
        XCTAssertEqual(2 * atan2(motorBack.imag.z, motorBack.real), -.pi / 6, accuracy: 0.05)
    }

    func testHingeMotorTurnsAndJointsWaitForTheirTarget() throws {
        let (v, p) = try view("""
        import g3d
        state hasHub = false
        Scene3D(camera: .ortho(size: 10), gravity: [0, 0, 0]) {
            Mesh(.box).size([3, 0.2, 0.5]).position([0, 2, 0]).body3d(.dynamic).joint3d(kind: .hinge, axis: [0, 0, 1], motor: 90, force: 500).id("blade")
            Mesh(.sphere).size(0.4).position([5, 2, 0]).body3d(.dynamic).joint3d(to: "hub", kind: .distance).id("bob")
            if hasHub { Mesh(.box).size(0.5).position([3, 2, 0]).body3d(.static).id("hub") }
        }.frame(height: 300)
        """)
        let ph = try XCTUnwrap(p.physics)
        XCTAssertEqual(ph.world.jointCount, 1, "the distance joint waits for hub")
        run(p, seconds: 1)
        let blade = try XCTUnwrap(p.scene.node("blade"))
        XCTAssertEqual(blade.worldPosition.x, 0, accuracy: 0.02, "the hinge holds the pivot")
        let angle = 2 * acos(min(1, abs(blade.bodyRot.real)))
        XCTAssertEqual(angle, .pi / 2, accuracy: 0.15, "90 degrees per second for one second")
        v.runtime.set("hasHub", .bool(true))
        v.updateNow()
        XCTAssertEqual(ph.world.jointCount, 2, "built once hub exists")
        p.perform("g3d.push", [.string("bob"), .int(0), .int(3), .int(0)])
        run(p, seconds: 1)
        let bob = try XCTUnwrap(p.scene.node("bob")).worldPosition
        XCTAssertEqual(simd_distance(bob, F3(3, 2, 0)), 2, accuracy: 0.05, "the distance joint keeps its length")
        p.perform("g3d.motor", [.string("blade"), .int(0)])
        v.runtime.set("hasHub", .bool(false))
        v.updateNow()
        XCTAssertEqual(ph.world.jointCount, 1, "a joint dies with its target")
        v.runtime.set("hasHub", .bool(true))
        v.updateNow()
        XCTAssertEqual(ph.world.jointCount, 2)
        p.perform("g3d.reset", [])
        XCTAssertEqual(ph.world.jointCount, 2, "reset rebuilds every joint")
        XCTAssertEqual(ph.live.count, 3)
        XCTAssertEqual(Set(ph.live.map { $0.liveIndex }), [0, 1, 2])
        XCTAssertEqual(ph.jointBodies.count, 2)
    }

    func playPebbleMill(frames: Int) throws -> [String: Value] {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../Fixtures/demos/games/pebblemill.loom").standardized
        let (v, p) = try view(try String(contentsOf: url, encoding: .utf8))
        let keys: [(UInt16, String)] = [(49, " "), (123, ""), (49, " "), (124, ""), (124, ""), (49, " "), (126, ""), (49, " ")]
        for f in 0..<frames {
            if f % 40 == 0, let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, characters: keys[(f / 40) % keys.count].1, charactersIgnoringModifiers: keys[(f / 40) % keys.count].1, isARepeat: false, keyCode: keys[(f / 40) % keys.count].0) {
                _ = p.keyDown(v, event: e)
                _ = p.keyUp(v, event: e)
            }
            p.tick(1 / 120)
        }
        var out: [String: Value] = [:]
        for name in ["knocked", "caught", "bumps", "next", "aim", "power"] { out[name] = v.runtime.value(of: name) ?? .null }
        let mill = try XCTUnwrap(p.scene.node("mill"))
        out["mill"] = .double(Double(mill.bodyRot.angle))
        out["millX"] = .double(Double(mill.worldPosition.x))
        return out
    }

    func testPebbleMillPlaysTheSameWayTwice() throws {
        let a = try playPebbleMill(frames: 900)
        let b = try playPebbleMill(frames: 900)
        XCTAssertEqual(a, b)
        XCTAssertEqual(a["next"], .int(11))
        XCTAssertFalse((a["knocked"]?.asList ?? []).isEmpty, "pebbles knock crates off the ledge: \(a)")
        XCTAssertGreaterThan(a["bumps"]?.asInt ?? 0, 0, "pebbles hit things: \(a)")
        XCTAssertEqual(a["millX"]?.asDouble ?? 0, 4.5, accuracy: 0.05, "the hinge keeps the wheel on its post")
        XCTAssertGreaterThan(a["mill"]?.asDouble ?? 0, 0.1, "the motor turns the wheel")
    }
}

final class Scene3DPhysicsLeakTests: XCTestCase {
    func testPhysicsWorldIsFreedWithTheView() throws {
        Loom3D.install()
        Loom3D.headless = true
        defer { Loom3D.headless = false }
        weak var weakPlugin: LoomScenePlugin?
        weak var weakPhysics: ScenePhysics?
        weak var weakWorld: P3World?
        try autoreleasepool {
            let doc = try LoomCompiler.compile(Physics3DFlowTests.drop)
            let v = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 300, height: 300), trust: .app)
            v.startSources()
            v.updateNow()
            let p = try XCTUnwrap(v.plugin(LoomScenePlugin.self))
            for _ in 0..<60 { p.tick(1 / 120) }
            weakPlugin = p
            weakPhysics = p.physics
            weakWorld = p.physics?.world
            XCTAssertNotNil(weakPhysics)
        }
        XCTAssertNil(weakPlugin)
        XCTAssertNil(weakPhysics)
        XCTAssertNil(weakWorld)
    }
}
