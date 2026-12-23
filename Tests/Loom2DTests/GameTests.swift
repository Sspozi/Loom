import XCTest
import AppKit
@testable import Loom2D
@testable import LoomUI
import LoomCompiler
import LoomCore
import LoomGalleryDemos
import LoomTools

final class GameTests: XCTestCase {
    override func setUp() {
        Loom2D.install()
    }

    func view(_ source: String, trust: LoomTrust = .app, size: CGSize = CGSize(width: 400, height: 600)) throws -> LoomView {
        let doc = try LoomCompiler.compile(source)
        let v = LoomView(document: doc, frame: NSRect(origin: .zero, size: size), trust: trust)
        v.startSources()
        v.updateNow()
        return v
    }

    func testShardBreakerKeepsLivesAfterTheWallIsCleared() throws {
        let page = try XCTUnwrap(LoomGallery.page("game-breaker"))
        let v = try view(page.source)
        v.runtime.set("shards", .list([["id": "s0", "x": 16, "y": 56, "hue": 190]]))
        v.runtime.set("ready", .bool(false))
        v.handle("collide", [.string("ball"), .string("s0"), .double(100)])
        XCTAssertEqual(v.runtime.value(of: "won"), .bool(true))
        v.handle("sensor", [.string("pit"), .string("ball")])
        XCTAssertEqual(v.runtime.value(of: "lives"), .int(3))
    }

    func testDemoResetReturnsTheMotorSlidersToTheMotors() throws {
        for (id, button, state, start) in [("native2d-controls", "n2d.reset", "motor", 90.0), ("p2d-joints", "joints.reset", "lift", 60.0)] {
            let v = try view(try XCTUnwrap(LoomGallery.page(id)).source, size: CGSize(width: 700, height: 700))
            v.runtime.set(state, .double(-100))
            v.updateNow()
            let reset = try XCTUnwrap(v.elements(where: { $0.style.id == button }, limit: 1).first)
            v.activate(reset)
            XCTAssertEqual(v.runtime.value(of: state)?.asDouble, start, id)
        }
    }

    func run(_ p: LoomPhysicsPlugin, seconds: Double, fps: Double = 60) {
        for _ in 0..<Int(seconds * fps) { p.tick(1 / fps) }
    }

    func rec(_ v: Value?) -> LoomRecord? {
        if case let .record(r)? = v { return r }
        return nil
    }

    func center(_ p: LoomPhysicsPlugin, _ id: String) -> CGPoint {
        let b = p.bodies.first { $0.element.style.id == id }!
        let v = p.world.position(b.id) * p.config.scale
        return CGPoint(x: CGFloat(v.x), y: CGFloat(v.y))
    }

    func testJointSyntaxCompilesToAListAndChecksLabels() throws {
        let doc = try LoomCompiler.compile("""
        Physics {
            Rect().frame(width: 20, height: 20).body(.static).id("hook")
            Rect().frame(width: 20, height: 20).offset(x: 0, y: 100).body(.dynamic).joint(to: "hook", kind: .distance).joint(kind: .spring, hertz: 2).id("bob")
        }
        """)
        let node = try XCTUnwrap(doc.nodes.first { n in n.props.contains { $0.key == .joint } })
        guard case let .constant(v)? = node.props.first(where: { $0.key == .joint })?.value, case let .list(items) = v else { return XCTFail("joints are one constant list") }
        XCTAssertEqual(items.count, 2)
        XCTAssertEqual(rec(items[0])?["kind"], .string("distance"))
        XCTAssertEqual(rec(items[1])?["hertz"], .int(2))
        XCTAssertEqual(try Document(data: doc.encoded()).nodes, doc.nodes, "a joint survives the binary format")
        XCTAssertThrowsError(try LoomCompiler.compile("Physics { Rect().body(.dynamic).joint(kind: .elastic) }"))
        XCTAssertThrowsError(try LoomCompiler.compile("Physics { Rect().body(.dynamic).joint(to: \"a\", springiness: 3) }"))
        XCTAssertNoThrow(try LoomCompiler.compile("state t = \"a\"\nPhysics { Rect().body(.dynamic).joint(to: t, kind: .rope, links: 8, width: 3, color: .accent) }"))
    }

    func testTogglingBoundsFromStateAddsAndRemovesTheWalls() throws {
        let v = try view("""
        state walls = false
        Physics(gravity: [0, 1000], bounds: walls) {
            Rect().frame(width: 40, height: 40).offset(x: 100, y: 100).body(.dynamic).id("box")
        }.frame(width: 400, height: 600)
        """)
        let p = try XCTUnwrap(v.plugin(LoomPhysicsPlugin.self))
        for walls in [true, false, true] {
            v.runtime.set("walls", .bool(walls))
            v.updateNow()
            XCTAssertEqual(p.boundsBody >= 0, walls)
        }
        run(p, seconds: 3)
        XCTAssertLessThanOrEqual(center(p, "box").y, 600)
    }

    func testSpringAttachedElementReturnsToItsPlace() throws {
        let v = try view("""
        import p2d
        Physics(gravity: [0, 0]) {
            Rect().frame(width: 120, height: 60).offset(x: 140, y: 200).body(.dynamic, fixedRotation: true).joint(kind: .spring, hertz: 1.5, damping: 0.4).id("card")
        }.frame(width: 400, height: 600)
        """)
        let p = try XCTUnwrap(v.plugin(LoomPhysicsPlugin.self))
        XCTAssertEqual(p.records.count, 1)
        let home = center(p, "card")
        p.perform("p2d.push", [.string("card"), .int(900), .int(-400)])
        run(p, seconds: 0.15)
        XCTAssertGreaterThan(center(p, "card").x - home.x, 30, "the push moves it away")
        run(p, seconds: 6)
        XCTAssertEqual(center(p, "card").x, home.x, accuracy: 2, "the spring pulls it back")
        XCTAssertEqual(center(p, "card").y, home.y, accuracy: 2)
        XCTAssertFalse(p.stats.running, "and the world sleeps")
    }

    func testJointsToBodiesFollowIdsAndDieWithThem() throws {
        let v = try view("""
        state on = true
        Physics(gravity: [0, 1000]) {
            Rect().frame(width: 20, height: 20).offset(x: 190, y: 40).body(.static).id("hook")
            if on {
                Circle().frame(width: 30, height: 30).offset(x: 290, y: 40).body(.dynamic).joint(to: "hook", kind: .distance).id("bob")
            }
            Rect().frame(width: 20, height: 20).offset(x: 40, y: 300).body(.dynamic).joint(to: "nobody").id("orphan")
        }.frame(width: 400, height: 600)
        """)
        let p = try XCTUnwrap(v.plugin(LoomPhysicsPlugin.self))
        XCTAssertEqual(p.records.count, 1, "the joint to a missing id waits")
        XCTAssertTrue(p.pendingJoints)
        run(p, seconds: 0.5)
        let hook = center(p, "hook"), bob = center(p, "bob")
        XCTAssertEqual(hypot(bob.x - hook.x, bob.y - hook.y), hypot(105, 5), accuracy: 2, "a rigid distance joint keeps the laid-out distance")
        XCTAssertGreaterThan(bob.y, hook.y + 20, "the pendulum swings down")
        v.runtime.set("on", .bool(false))
        v.updateNow()
        XCTAssertEqual(p.records.count, 0)
        XCTAssertEqual(p.stats.joints, 0)
        v.runtime.set("on", .bool(true))
        v.updateNow()
        XCTAssertEqual(p.records.count, 1, "a respawned body gets its joint again")
    }

    func testAMissingOrRemovedJointTargetKeepsTheBodysOtherJoints() throws {
        let v = try view("""
        state hasHook = true
        Physics(gravity: [0, 0]) {
            if hasHook { Rect().frame(width: 20, height: 20).offset(x: 40, y: 40).body(.static).id("hook") }
            Rect().frame(width: 20, height: 20).offset(x: 200, y: 40).body(.static).id("post")
            Rect().frame(width: 20, height: 20).offset(x: 120, y: 200).body(.dynamic)
                .joint(to: "nobody", kind: .distance)
                .joint(to: "hook", kind: .distance)
                .joint(to: "post", kind: .distance)
                .id("bob")
        }.frame(width: 400, height: 600)
        """)
        let p = try XCTUnwrap(v.plugin(LoomPhysicsPlugin.self))
        let post = try XCTUnwrap(p.bodies.first { $0.element.style.id == "post" }).id
        XCTAssertEqual(p.records.count, 2, "the joints with existing targets build while the missing one waits")
        v.runtime.set("hasHook", .bool(false))
        v.updateNow()
        XCTAssertEqual(p.records.count, 1, "removing one target keeps the body's other joint")
        XCTAssertEqual(try XCTUnwrap(p.records.first?.target), post)
        v.runtime.set("hasHook", .bool(true))
        v.updateNow()
        XCTAssertEqual(p.records.count, 2, "a returning target builds its joint again")
    }

    func testEveryJointKindBuilds() throws {
        let kinds = ["spring", "distance", "revolute", "weld", "rope", "prismatic", "wheel"]
        var rows = ""
        for (i, k) in kinds.enumerated() {
            rows += "Rect().frame(width: 30, height: 30).offset(x: \(20 + i * 50), y: 300).body(.dynamic).joint(to: \"base\", kind: .\(k), lower: -20, upper: 20, motor: 90).id(\"k\(i)\")\n"
        }
        let v = try view("Physics {\nRect().frame(width: 400, height: 20).offset(x: 0, y: 200).body(.static).id(\"base\")\n\(rows)}.frame(width: 400, height: 600)")
        let p = try XCTUnwrap(v.plugin(LoomPhysicsPlugin.self))
        XCTAssertEqual(p.records.count, kinds.count)
        XCTAssertEqual(p.world.jointCount, kinds.count)
        run(p, seconds: 2)
        for b in p.bodies { XCTAssertTrue(p.world.position(b.id).x.isFinite) }
    }

    func testWheelRoverDrivesUprightWhicheverBodyDeclaresTheJoints() throws {
        let wheels = """
            Rect().frame(width: 120, height: 24).offset(x: 140, y: 300).body(.dynamic, density: 2).id("chassis")
            Circle().frame(width: 36, height: 36).offset(x: 140, y: 318).body(.dynamic, friction: 1).joint(to: "chassis", kind: .wheel, motor: 360).id("wl")
            Circle().frame(width: 36, height: 36).offset(x: 224, y: 318).body(.dynamic, friction: 1).joint(to: "chassis", kind: .wheel, motor: 360).id("wr")
        """
        let chassis = """
            Rect().frame(width: 120, height: 24).offset(x: 140, y: 300).body(.dynamic, density: 2).joint(to: "wl", kind: .wheel, motor: 360).joint(to: "wr", kind: .wheel, motor: 360).id("chassis")
            Circle().frame(width: 36, height: 36).offset(x: 140, y: 318).body(.dynamic, friction: 1).id("wl")
            Circle().frame(width: 36, height: 36).offset(x: 224, y: 318).body(.dynamic, friction: 1).id("wr")
        """
        for rover in [wheels, chassis] {
            let v = try view("Physics(gravity: [0, 1200]) {\nRect().frame(width: 1200, height: 20).offset(x: 0, y: 380).body(.static, friction: 0.9)\n\(rover)\n}.frame(width: 1200, height: 400)", size: CGSize(width: 1200, height: 400))
            let p = try XCTUnwrap(v.plugin(LoomPhysicsPlugin.self))
            XCTAssertEqual(p.world.jointCount, 2)
            let body = try XCTUnwrap(p.bodies.first { $0.element.style.id == "chassis" }).id
            let start = center(p, "chassis")
            var tilt: Float = 0
            for _ in 0..<120 {
                p.tick(1 / 60)
                tilt = max(tilt, abs(p.world.angle(body)))
                let c = center(p, "chassis"), l = center(p, "wl"), r = center(p, "wr")
                XCTAssertLessThan(max(l.y, r.y) - c.y, 30, "the wheels stay on their suspension below the chassis")
                XCTAssertEqual(r.x - l.x, 84, accuracy: 4, "the wheels keep their places along the chassis")
            }
            XCTAssertLessThan(tilt, 0.3, "the rover never flips")
            XCTAssertGreaterThan(center(p, "chassis").x - start.x, 100, "a positive motor drives it forward")
        }
    }

    func testRopeWithLinksIsAChainDrawnByOneLayer() throws {
        let v = try view("""
        Physics(gravity: [0, 1000], bounds: false) {
            Rect().frame(width: 10, height: 10).offset(x: 100, y: 20).body(.static).id("hook")
            Circle().frame(width: 30, height: 30).offset(x: 300, y: 20).body(.dynamic).joint(to: "hook", kind: .rope, links: 12, width: 3).id("ball")
        }.frame(width: 400, height: 600)
        """)
        let p = try XCTUnwrap(v.plugin(LoomPhysicsPlugin.self))
        let rec = try XCTUnwrap(p.records.first)
        XCTAssertEqual(rec.links.count, 12)
        XCTAssertEqual(rec.joints.count, 14, "12 links + 1 end + 1 max-length rope")
        let rope = try XCTUnwrap(rec.rope).layer
        XCTAssertNotNil(rope.superlayer)
        let start = hypot(center(p, "ball").x - center(p, "hook").x, center(p, "ball").y - center(p, "hook").y)
        var lowest: CGFloat = 0, longest: CGFloat = 0
        for _ in 0..<120 {
            p.tick(1 / 60)
            let hook = center(p, "hook"), ball = center(p, "ball")
            lowest = max(lowest, ball.y - hook.y)
            longest = max(longest, hypot(ball.x - hook.x, ball.y - hook.y))
        }
        XCTAssertNotNil(rope.path)
        XCTAssertGreaterThan(lowest, 150, "the ball swings down on the chain")
        XCTAssertLessThan(longest, start * 1.03, "the chain doesn't stretch")
        let bodies = p.world.bodyCount
        p.perform("p2d.reset", [])
        XCTAssertEqual(p.world.bodyCount, bodies, "a reset rebuilds the chain without leaking links")
        XCTAssertNil(rope.superlayer, "the old rope layer is gone")
    }

    func testReadBackUsesRegistrationOrderAcrossCallbackEdits() throws {
        let v = try view("""
        import p2d
        Physics(gravity: [0, 0], bounds: false) {
            Circle().frame(width: 20, height: 20).body(.dynamic).id("ball")
        }.frame(width: 80, height: 80)
        """)
        let p = try XCTUnwrap(v.plugin(LoomPhysicsPlugin.self))
        let args: [Value] = [.string("ball"), .int(0)]
        var delivered: [Int] = []
        var recording = false
        var removeSecond: (() -> Void)?
        var removeNew: (() -> Void)?
        let removeFirst = p.watch("p2d.position", args) { _ in
            guard recording else { return }
            delivered.append(1)
            removeSecond?()
            if removeNew == nil {
                removeNew = p.watch("p2d.position", args) { _ in delivered.append(4) }
            }
        }
        removeSecond = p.watch("p2d.position", args) { _ in
            if recording { delivered.append(2) }
        }
        let removeThird = p.watch("p2d.position", args) { _ in
            if recording { delivered.append(3) }
        }
        recording = true
        p.readBack(final: true)
        XCTAssertEqual(delivered, [1, 4, 3])
        delivered.removeAll()
        p.readBack(final: true)
        XCTAssertEqual(delivered, [1, 3, 4])
        removeFirst()
        removeSecond?()
        removeThird()
        removeNew?()
        XCTAssertTrue(p.watchers.isEmpty)
    }

    func testPositionsReadBackIsThrottledAndFinalOnSettle() throws {
        let v = try view("""
        import p2d
        state pos = [0, 0] from p2d.position("ball", 100)
        state tilt = 0 from p2d.angle("ball")
        state all = [:] from p2d.positions()
        Physics(gravity: [0, 1000]) {
            Circle().frame(width: 30, height: 30).offset(x: 185, y: 20).body(.dynamic).id("ball")
        }.frame(width: 400, height: 600)
        Text("\\(pos[1])")
        """)
        let p = try XCTUnwrap(v.plugin(LoomPhysicsPlugin.self))
        run(p, seconds: 1, fps: 120)
        XCTAssertLessThanOrEqual(p.stats.readBacks, 3 * 11 + 3, "100 ms / 100 ms / 250 ms sources over one second at 120 fps")
        XCTAssertGreaterThan(v.runtime.value(of: "pos")?.asList?[1].asDouble ?? 0, 100)
        run(p, seconds: 5)
        XCTAssertFalse(p.stats.running)
        let y = try XCTUnwrap(v.runtime.value(of: "pos")?.asList?[1].asDouble)
        XCTAssertEqual(y, 585, accuracy: 1, "the value at rest is delivered")
        XCTAssertEqual(rec(v.runtime.value(of: "all"))?["ball"]?.asList?[1].asDouble ?? 0, 585, accuracy: 1)
    }

    func testPointQueryAndRaycastInActions() throws {
        let v = try view("""
        import p2d
        state picked = "none"
        state ray = [:]
        on tap(x, y) { picked = p2d.pointQuery(x, y) ?? "nothing"; ray = p2d.raycast(10, 300, 390, 300) ?? [:] }
        Physics(gravity: [0, 0]) {
            Rect().frame(width: 60, height: 60).offset(x: 170, y: 270).body(.dynamic).id("box")
        }.frame(width: 400, height: 600)
        """)
        let p = try XCTUnwrap(v.plugin(LoomPhysicsPlugin.self))
        XCTAssertEqual(p.query("p2d.pointQuery", [.int(200), .int(300)]), .string("box"))
        XCTAssertEqual(p.query("p2d.pointQuery", [.int(20), .int(20)]), .null)
        let hit = try XCTUnwrap(rec(p.query("p2d.raycast", [.int(10), .int(300), .int(390), .int(300)])))
        XCTAssertEqual(hit["id"], .string("box"))
        XCTAssertEqual(hit["x"]?.asDouble ?? 0, 170, accuracy: 0.5)
        XCTAssertEqual(hit["nx"]?.asDouble ?? 0, -1, accuracy: 0.01)
        _ = v.handle("tap", [.int(200), .int(300)])
        XCTAssertEqual(v.runtime.value(of: "picked"), .string("box"))
        XCTAssertEqual(rec(v.runtime.value(of: "ray"))?["id"], .string("box"))
    }

    func testBodyQueryReadsPositionAngleAndVelocity() throws {
        let v = try view("""
        import p2d
        state seen = [:]
        on tap(x, y) { seen = p2d.body("box") ?? [:] }
        Physics(gravity: [0, 0], bounds: false) {
            Rect().frame(width: 60, height: 60).offset(x: 170, y: 270).body(.dynamic, velocity: [120, -60]).id("box")
        }.frame(width: 400, height: 600)
        """)
        let p = try XCTUnwrap(v.plugin(LoomPhysicsPlugin.self))
        XCTAssertEqual(p.query("p2d.body", [.string("missing")]), .null)
        run(p, seconds: 0.5, fps: 120)
        let b = try XCTUnwrap(rec(p.query("p2d.body", [.string("box")])))
        XCTAssertEqual(b["vx"]?.asDouble ?? 0, 120, accuracy: 1)
        XCTAssertEqual(b["vy"]?.asDouble ?? 0, -60, accuracy: 1)
        XCTAssertEqual(b["x"]?.asDouble ?? 0, 200 + 60, accuracy: 3)
        XCTAssertEqual(b["y"]?.asDouble ?? 0, 300 - 30, accuracy: 3)
        XCTAssertEqual(b["angle"]?.asDouble ?? 1, 0, accuracy: 0.1)
        _ = v.handle("tap", [.int(1), .int(1)])
        XCTAssertEqual(rec(v.runtime.value(of: "seen"))?["vx"]?.asDouble ?? 0, 120, accuracy: 1)
    }

    func testTickIsBudgetedByTrust() throws {
        for (trust, rate) in [(LoomTrust.untrusted, 15), (.user, 30), (.app, 60)] {
            let v = try view("""
            state n = 0
            state total = 0
            on tick(dt) { n += 1; total += dt }
            Physics { }.frame(width: 100, height: 100)
            """, trust: trust)
            let p = try XCTUnwrap(v.plugin(LoomPhysicsPlugin.self))
            XCTAssertTrue(p.stats.running, "a document with on tick runs the clock without bodies")
            run(p, seconds: 2, fps: 120)
            let n = v.runtime.value(of: "n")?.asInt ?? 0
            XCTAssertEqual(Double(n), Double(rate * 2), accuracy: 2, "\(trust)")
            XCTAssertEqual(v.runtime.value(of: "total")?.asDouble ?? 0, 2, accuracy: 0.1)
        }
    }

    func testKeysDragAndDrop() throws {
        let v = try view("""
        state keys = []
        state drags = 0
        state dropped = ""
        state flung = 0
        on key(code, down) { keys = keys + ["\\(code):\\(down)"] }
        on drag(id, x, y) { drags += 1 }
        on drop(id, x, y, vx, vy) { dropped = id; flung = vx }
        Physics(gravity: [0, 0]) {
            Rect().frame(width: 60, height: 60).offset(x: 170, y: 270).body(.dynamic, drag: true).id("box")
        }.frame(width: 400, height: 600)
        """)
        let p = try XCTUnwrap(v.plugin(LoomPhysicsPlugin.self))
        func key(_ type: NSEvent.EventType, _ code: UInt16, _ chars: String) -> NSEvent {
            NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code)!
        }
        XCTAssertTrue(p.keyDown(v, event: key(.keyDown, 123, "\u{F702}")))
        XCTAssertTrue(p.keyUp(v, event: key(.keyUp, 123, "\u{F702}")))
        XCTAssertTrue(p.keyDown(v, event: key(.keyDown, 0, "a")))
        XCTAssertEqual(v.runtime.value(of: "keys"), .list([.string("left:true"), .string("left:false"), .string("a:true")]))
        let down = NSEvent.mouseEvent(with: .leftMouseDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        XCTAssertTrue(p.mouseDown(v, at: CGPoint(x: 200, y: 300), event: down))
        XCTAssertGreaterThanOrEqual(p.mouseJoint, 0)
        for i in 1...10 {
            _ = p.mouseDragged(v, at: CGPoint(x: 200 + i * 10, y: 300))
            p.tick(1 / 60)
        }
        XCTAssertGreaterThanOrEqual(v.runtime.value(of: "drags")?.asInt ?? 0, 9)
        _ = p.mouseUp(v, at: CGPoint(x: 300, y: 300))
        XCTAssertEqual(v.runtime.value(of: "dropped"), .string("box"))
        XCTAssertGreaterThan(v.runtime.value(of: "flung")?.asDouble ?? 0, 0)
    }

    func testResetWhileDraggingKeepsTheJointsOfTheNewBody() throws {
        let v = try view("""
        import p2d
        Physics(bounds: false) {
            Rect().frame(width: 60, height: 60).offset(x: 170, y: 270).body(.dynamic, drag: true).joint(kind: .spring).id("box")
        }.frame(width: 400, height: 600)
        """)
        let p = try XCTUnwrap(v.plugin(LoomPhysicsPlugin.self))
        let down = NSEvent.mouseEvent(with: .leftMouseDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        XCTAssertTrue(p.mouseDown(v, at: CGPoint(x: 200, y: 300), event: down))
        XCTAssertGreaterThanOrEqual(p.mouseJoint, 0)
        p.perform("p2d.reset", [])
        XCTAssertEqual(p.mouseJoint, -1)
        _ = p.mouseDragged(v, at: CGPoint(x: 220, y: 300))
        _ = p.mouseUp(v, at: CGPoint(x: 220, y: 300))
        for _ in 0..<180 { p.tick(1 / 60) }
        let body = try XCTUnwrap(p.body(named: "box"))
        XCTAssertEqual(Double(p.world.position(p.bodies[body].id).y * p.config.scale), 300, accuracy: 60)
    }

    func testClickOnABodyRunsTapWhenTheDocumentAlsoHandlesDrag() throws {
        let v = try view("""
        import p2d
        state picked = ""
        state drags = 0
        on tap(x, y) { picked = p2d.pointQuery(x, y) ?? "none" }
        on drag(id, x, y) { drags += 1 }
        Physics(gravity: [0, 0]) {
            Rect().frame(width: 60, height: 60).offset(x: 170, y: 270).body(.dynamic).id("box")
            Rect().frame(width: 60, height: 60).offset(x: 20, y: 20).body(.dynamic, drag: true).id("grab")
            Rect().frame(width: 60, height: 60).offset(x: 300, y: 20).body(.static, drag: true).id("pinned")
        }.frame(width: 400, height: 600)
        """)
        let p = try XCTUnwrap(v.plugin(LoomPhysicsPlugin.self))
        let down = NSEvent.mouseEvent(with: .leftMouseDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        XCTAssertTrue(p.mouseDown(v, at: CGPoint(x: 200, y: 300), event: down))
        _ = p.mouseUp(v, at: CGPoint(x: 200, y: 300))
        XCTAssertEqual(v.runtime.value(of: "picked"), .string("box"))
        v.runtime.set("picked", .string(""))
        XCTAssertTrue(p.mouseDown(v, at: CGPoint(x: 200, y: 300), event: down))
        for i in 1...5 { _ = p.mouseDragged(v, at: CGPoint(x: 200 + i * 10, y: 300)) }
        _ = p.mouseUp(v, at: CGPoint(x: 250, y: 300))
        XCTAssertEqual(v.runtime.value(of: "picked"), .string(""), "a drag is not a tap")
        XCTAssertGreaterThan(v.runtime.value(of: "drags")?.asInt ?? 0, 0)
        XCTAssertTrue(p.mouseDown(v, at: CGPoint(x: 50, y: 50), event: down))
        _ = p.mouseUp(v, at: CGPoint(x: 50, y: 50))
        XCTAssertEqual(v.runtime.value(of: "picked"), .string(""), "a draggable body takes its own clicks")
        XCTAssertTrue(p.mouseDown(v, at: CGPoint(x: 330, y: 50), event: down))
        _ = p.mouseUp(v, at: CGPoint(x: 330, y: 50))
        XCTAssertEqual(v.runtime.value(of: "picked"), .string(""), "a body with drag: true is not tapped, even when it can't move")
    }

    func testHitTestingFollowsMovedBodies() throws {
        let v = try view("""
        import p2d
        state taps = 0
        Physics(gravity: [0, 0]) {
            Rect().frame(width: 60, height: 60).offset(x: 20, y: 20).body(.dynamic).onTap { taps += 1 }.id("box")
        }.frame(width: 400, height: 600)
        """)
        let p = try XCTUnwrap(v.plugin(LoomPhysicsPlugin.self))
        let box = try XCTUnwrap(v.element(withId: "box"))
        XCTAssertTrue(v.interactiveElement(at: CGPoint(x: 50, y: 50)) === box)
        p.perform("p2d.place", [.string("box"), .int(300), .int(400), .int(45)])
        run(p, seconds: 0.1)
        XCTAssertNil(v.interactiveElement(at: CGPoint(x: 50, y: 50)), "the old place is empty")
        XCTAssertTrue(v.interactiveElement(at: CGPoint(x: 300, y: 400)) === box, "the moved body takes the hit")
        XCTAssertTrue(v.interactiveElement(at: CGPoint(x: 300, y: 362)) === box, "inside the rotated square (corner reaches 42 pt)")
        XCTAssertNil(v.interactiveElement(at: CGPoint(x: 333, y: 367)), "outside the rotated square, inside its old axis-aligned box")
    }

    func testScrollInertiaShiftsSpringBodies() throws {
        let rows = (0..<30).map { "Text(\"Row \($0)\").frame(height: 44).fillWidth().body(.dynamic, gravityScale: 0, fixedRotation: true, collide: false).joint(kind: .spring, hertz: 4).id(\"r\($0)\")" }.joined(separator: "\n")
        let v = try view("ScrollView { Physics(gravity: [0, 0], bounds: false, inertia: 0.3) { VStack(spacing: 0) {\n\(rows)\n} } }.frame(width: 400, height: 600)")
        let p = try XCTUnwrap(v.plugin(LoomPhysicsPlugin.self))
        XCTAssertEqual(p.records.count, 30)
        run(p, seconds: 0.5)
        let before = center(p, "r3").y
        var found: Element?
        if v.runtime.root.kind.isScroll { found = v.runtime.root }
        v.runtime.root.forEachDescendant { if found == nil, $0.kind.isScroll { found = $0 } }
        let scroll = try XCTUnwrap(found)
        p.didScroll(v, scroll)
        scroll.scrollOffset.y = 100
        p.didScroll(v, scroll)
        XCTAssertEqual(center(p, "r3").y - before, 30, accuracy: 0.5, "the row keeps 30 % of its place on screen")
        XCTAssertTrue(p.stats.running)
        run(p, seconds: 5)
        XCTAssertEqual(center(p, "r3").y, before, accuracy: 1, "and springs back")
    }

    func testRandomJointSpecsNeverCrash() throws {
        var rng: UInt64 = 0x9E37_79B9_7F4A_7C15
        func next() -> Int {
            rng ^= rng << 13; rng ^= rng >> 7; rng ^= rng << 17
            return Int(rng % 1000)
        }
        let kinds = [".spring", ".distance", ".revolute", ".weld", ".rope", ".prismatic", ".wheel", "\"bogus\"", "nil", "3"]
        let values = ["0", "-5", "1e30", "-1e30", "true", "nil", "[1, 2]", "[\"a\"]", "0.000001", "64", "1000", "\"x\""]
        let labels = ["at", "anchor", "length", "min", "max", "hertz", "damping", "lower", "upper", "motor", "torque", "axis", "collide", "links", "width", "color"]
        for round in 0..<40 {
            var rows = ""
            for i in 0..<6 {
                var joints = ""
                for _ in 0..<(next() % 3) {
                    var args = ["to: \(["\"r\(next() % 7)\"", "\"\"", "nil", "\"anchor\""][next() % 4])", "kind: \(kinds[next() % kinds.count])"]
                    for _ in 0..<(next() % 4) { args.append("\(labels[next() % labels.count]): \(values[next() % values.count])") }
                    joints += ".joint(\(args.joined(separator: ", ")))"
                }
                let type = [".dynamic", ".static", ".kinematic"][next() % 3]
                rows += "Rect().frame(width: \([0, 1, 20, 300][next() % 4]), height: \([0, 2, 30][next() % 3])).offset(x: \(next() - 300), y: \(next() - 300)).body(\(type))\(joints).id(\"r\(i)\")\n"
            }
            let src = "state n = 0\nPhysics(gravity: [\(next() - 500), \(next())]) {\nRect().frame(width: 5, height: 5).id(\"anchor\")\n\(rows)}.frame(width: 300, height: 300)"
            guard let v = try? view(src, trust: round % 2 == 0 ? .untrusted : .app) else { continue }
            guard let p = v.plugin(LoomPhysicsPlugin.self) else { continue }
            run(p, seconds: 0.4)
            p.perform("p2d.reset", [])
            run(p, seconds: 0.2)
            for b in p.bodies {
                let t = p.world.transform(b.id)
                if !(t.p.x.isFinite && t.p.y.isFinite) { try? src.write(toFile: NSTemporaryDirectory() + "loom-physics-fuzz.loom", atomically: true, encoding: .utf8) }
                XCTAssertTrue(t.p.x.isFinite && t.p.y.isFinite)
            }
        }
    }
}
