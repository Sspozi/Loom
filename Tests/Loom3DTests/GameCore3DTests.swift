import XCTest
import AppKit
import simd
@testable import Loom3D
@testable import LoomUI
import LoomCompiler
import LoomCore
import LoomGame
import LoomTools
@testable import Loom2D
import LoomGalleryDemos

final class GameCore3DTests: XCTestCase {
    override func setUp() {
        Loom3D.install()
        Loom3D.headless = true
    }

    override func tearDown() {
        Loom3D.headless = false
    }

    func make(_ source: String, trust: LoomTrust = .user) throws -> (LoomView, LoomScenePlugin) {
        let doc = try LoomCompiler.compile(source)
        let v = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 400, height: 300), trust: trust)
        v.startSources()
        v.updateNow()
        return (v, try XCTUnwrap(v.plugin(LoomScenePlugin.self)))
    }

    func pos(_ p: LoomScenePlugin, _ id: String) -> F3 { p.scene.node(id)?.bodyPos ?? F3(repeating: .nan) }

    static let stack = """
    import g3d
    state ticks = 0
    on fixedTick(dt) { ticks += 1 }
    Scene3D(timeScale: 1, tickHz: 30) {
        Mesh(.plane).size([20, 1, 20]).body3d(.static)
        Mesh(.box).size([1, 1, 1]).position([0, 3, 0]).rotation([10, 20, 30]).body3d(.dynamic).id("a")
        Mesh(.box).size([1, 1, 1]).position([0.3, 5, 0.2]).body3d(.dynamic).id("b")
    }.frame(height: 300)
    """

    func testIdenticalResultsAt60And120Hz() throws {
        let (v60, p60) = try make(GameCore3DTests.stack)
        let (v120, p120) = try make(GameCore3DTests.stack)
        for _ in 0..<180 { p60.tick(1 / 60) }
        for _ in 0..<360 { p120.tick(1 / 120) }
        XCTAssertEqual(p60.physics?.clock.steps, 180)
        XCTAssertEqual(p120.physics?.clock.steps, 180)
        XCTAssertEqual(pos(p60, "a"), pos(p120, "a"))
        XCTAssertEqual(pos(p60, "b"), pos(p120, "b"))
        XCTAssertEqual(v60.runtime.value(of: "ticks"), .int(90))
        XCTAssertEqual(v120.runtime.value(of: "ticks"), .int(90))
        XCTAssertEqual(p60.query("g3d.fixedTime", []).asDouble ?? 0, 3, accuracy: 1e-6)
    }

    func testTimeScaleSlowsPhysics() throws {
        let (_, p) = try make(GameCore3DTests.stack.replacingOccurrences(of: "timeScale: 1", with: "timeScale: 0.5"))
        for _ in 0..<120 { p.tick(1 / 60) }
        XCTAssertEqual(p.physics?.clock.steps, 60)
        XCTAssertEqual(p.query("g3d.fixedTime", []).asDouble ?? 0, 1, accuracy: 1e-6)
    }

    func testCollisionLayersMasksAndSensors() throws {
        let source = """
        import g3d
        state seen = ""
        on sensor3d(a, b) { seen = seen + a + ":" + b + ";" }
        Scene3D(layers: ["player", "enemy", "ground", "trigger"]) {
            Mesh(.box).size([20, 1, 20]).position([0, -0.5, 0]).body3d(.static, layer: "ground").id("floor")
            Mesh(.box).size([1, 1, 1]).position([-3, 2, 0]).body3d(.dynamic, layer: "player", collidesWith: ["ground"]).id("p")
            Mesh(.box).size([1, 1, 1]).position([-3, 4, 0]).body3d(.dynamic, layer: "player", collidesWith: ["ground"]).id("p2")
            Mesh(.box).size([1, 1, 1]).position([3, 2, 0]).body3d(.dynamic, layer: "enemy", collidesWith: ["trigger"]).id("ghost")
            Mesh(.box).size([2, 2, 2]).position([-3, 1, 0]).body3d(.sensor, layer: "trigger", collidesWith: ["enemy", "player"]).id("zone")
            Mesh(.box).size([2, 2, 2]).position([3, 1, 0]).body3d(.sensor, layer: "trigger", collidesWith: ["enemy", "player"]).id("zone2")
        }.frame(height: 300)
        """
        let (v, p) = try make(source)
        for _ in 0..<120 { p.tick(1 / 60) }
        XCTAssertEqual(pos(p, "p").y, 0.5, accuracy: 0.05)
        XCTAssertEqual(pos(p, "p2").y, 0.5, accuracy: 0.05, "players don't collide with each other")
        XCTAssertLessThan(pos(p, "ghost").y, -2)
        let seen = v.runtime.value(of: "seen")?.asString ?? ""
        XCTAssertTrue(seen.contains("zone2:ghost"), seen)
        XCTAssertFalse(seen.contains("zone:p"), seen)
        func ray(_ layers: Value) -> String? {
            guard case let .record(r) = p.query("g3d.raycast", [.double(-3), .double(5), .double(0), .double(-3), .double(-5), .double(0), layers]) else { return nil }
            return r["id"]?.asString
        }
        XCTAssertEqual(ray(.list([.string("ground")])), "floor")
        XCTAssertTrue(["p", "p2"].contains(ray(.string("player")) ?? ""))
        XCTAssertNil(ray(.string("trigger")), "sensors don't stop rays")
    }

    func testCharacterRespectsCollidesWith() throws {
        let source = """
        import g3d
        Scene3D(layers: ["hero", "ground", "glass"]) {
            Mesh(.plane).size([40, 1, 40]).body3d(.static, layer: "ground")
            Mesh(.box).size([1, 3, 4]).position([3, 1.5, 0]).body3d(.static, layer: "glass").id("glass")
            Mesh(.box).size([0.6, 1.8, 0.6]).position([0, 1, 0]).body3d(.character, layer: "hero", collidesWith: ["ground"]).id("hero")
        }.frame(height: 300)
        """
        let (_, p) = try make(source)
        for _ in 0..<60 { p.tick(1 / 60) }
        p.perform("g3d.walk", [.string("hero"), .int(3), .int(0)])
        for _ in 0..<180 { p.tick(1 / 60) }
        XCTAssertGreaterThan(pos(p, "hero").x, 5, "walks through the glass layer")
        XCTAssertEqual(pos(p, "hero").y, 0.9, accuracy: 0.08)
    }

    func testCharacterEntersStaticSensorsOfItsLayers() throws {
        let source = """
        import g3d
        state hits = ""
        on sensor3d(a, b) { hits = hits + a + ":" + b + ";" }
        Scene3D(layers: ["hero", "ground", "trap", "secret"]) {
            Mesh(.plane).size([40, 1, 40]).body3d(.static, layer: "ground")
            Mesh(.box).size([1, 1, 4]).position([2, 0.5, 0]).body3d(.sensor, layer: "trap", collidesWith: ["hero"]).id("trap")
            Mesh(.box).size([1, 1, 4]).position([4, 0.5, 0]).body3d(.sensor, layer: "secret", collidesWith: ["hero"]).id("secret")
            Mesh(.box).size([0.6, 1.8, 0.6]).position([0, 1, 0]).body3d(.character, layer: "hero", collidesWith: ["ground", "trap"]).id("hero")
        }.frame(height: 300)
        """
        let (v, p) = try make(source)
        for _ in 0..<30 { p.tick(1 / 60) }
        p.perform("g3d.walk", [.string("hero"), .int(3), .int(0)])
        for _ in 0..<150 { p.tick(1 / 60) }
        XCTAssertGreaterThan(pos(p, "hero").x, 5)
        let hits = v.runtime.value(of: "hits")?.asString ?? ""
        XCTAssertTrue(hits.contains("trap:hero"), hits)
        XCTAssertFalse(hits.contains("secret"), hits)
    }

    func testFollowCameraDeadZoneBoundsAndShake() throws {
        let source = """
        import g3d
        Scene3D(camera: .follow("hero", offset: [0, 5, 5], smoothing: 0, deadZone: [2, 0, 2], bounds: [[-5, 0, -5], [5, 0, 5]])) {
            Mesh(.box).size([1, 1, 1]).position([0, 0, 0]).id("hero")
        }.frame(height: 300)
        """
        let (_, p) = try make(source)
        p.tick(1 / 60)
        XCTAssertEqual(p.eye, F3(0, 5, 5))
        p.game.rig.step(target: F3(0.5, 0, 0), velocity: .zero, dt: 1 / 60)
        XCTAssertEqual(p.game.rig.position.x, 0, accuracy: 1e-5, "inside the dead zone")
        p.game.rig.step(target: F3(3, 0, 0), velocity: .zero, dt: 1 / 60)
        XCTAssertEqual(p.game.rig.position.x, 2, accuracy: 1e-5)
        p.game.rig.step(target: F3(30, 0, 0), velocity: .zero, dt: 1 / 60)
        XCTAssertEqual(p.game.rig.position.x, 5, accuracy: 1e-5, "clamped to bounds")
        for _ in 0..<60 { p.tick(1 / 60) }
        XCTAssertEqual(p.eye.x, 1, accuracy: 1e-4, "the dead zone keeps the camera 1 unit behind the target")
        let before = p.eye
        p.perform("g3d.cameraShake", [.double(1)])
        XCTAssertFalse(p.followSettled)
        for _ in 0..<3 { p.tick(1 / 60) }
        XCTAssertNotEqual(p.eye, before)
        for _ in 0..<120 { p.tick(1 / 60) }
        XCTAssertTrue(p.followSettled)
    }

    func testShakeWorksOnAFixedCamera() throws {
        let source = """
        import g3d
        Scene3D(camera: .perspective(fov: 50, position: [0, 6, 10])) {
            Mesh(.box).id("a")
        }.frame(height: 300)
        """
        let (_, p) = try make(source)
        p.tick(1 / 60)
        let eye = p.eye
        p.perform("g3d.cameraShake", [.double(1)])
        for _ in 0..<2 { p.tick(1 / 60) }
        XCTAssertNotEqual(p.eye, eye)
        for _ in 0..<120 { p.tick(1 / 60) }
        XCTAssertEqual(p.eye, eye)
    }

    static let level = """
    import g3d
    state arrived = ""
    on arrive3d(id) { arrived = id }
    Scene3D(gravity: [0, -9.81, 0]) {
        Mesh(.box).size([6, 1, 6]).position([0, -0.5, 0]).body3d(.static).navmesh()
        Mesh(.box).size([2, 1, 6]).position([4, -0.5, 0]).body3d(.static).navmesh()
        Mesh(.box).size([6, 1, 6]).position([8, -0.5, 0]).body3d(.static).navmesh()
        Mesh(.box).size([6, 1, 6]).position([0, -0.5, 12]).body3d(.static).navmesh()
        Mesh(.box).size([0.6, 1.8, 0.6]).position([-2, 1, -2]).body3d(.character).id("hero")
    }.frame(height: 300)
    """

    func testNavmeshPathNearestAndNavigate() throws {
        let (v, p) = try make(GameCore3DTests.level)
        for _ in 0..<60 { p.tick(1 / 60) }
        let path = p.query("g3d.navPath", [.double(-2), .double(0), .double(-2), .double(9), .double(0), .double(2)]).asList ?? []
        XCTAssertGreaterThanOrEqual(path.count, 2)
        let last = path.last?.asList?.compactMap { $0.asDouble } ?? []
        XCTAssertEqual(last.count, 3)
        XCTAssertEqual(last[0], 9, accuracy: 0.01)
        XCTAssertEqual(p.query("g3d.navPath", [.double(0), .double(0), .double(0), .double(0), .double(0), .double(12)]), .null)
        let near = p.query("g3d.navNearest", [.double(20), .double(3), .double(0)]).asList?.compactMap { $0.asDouble } ?? []
        XCTAssertEqual(near.count, 3)
        XCTAssertEqual(near[0], 11, accuracy: 0.01)
        XCTAssertEqual(near[1], 0, accuracy: 0.01)
        p.perform("g3d.navigate", [.string("hero"), .double(9), .double(0), .double(2), .double(4)])
        for _ in 0..<300 { p.tick(1 / 60) }
        XCTAssertEqual(v.runtime.value(of: "arrived"), .string("hero"))
        XCTAssertEqual(pos(p, "hero").x, 9, accuracy: 0.2)
        XCTAssertEqual(pos(p, "hero").z, 2, accuracy: 0.2)
    }

    func testResetStopsANavigationWalk() throws {
        let (v, p) = try make(GameCore3DTests.level)
        for _ in 0..<60 { p.tick(1 / 60) }
        p.perform("g3d.navigate", [.string("hero"), .double(9), .double(0), .double(2), .double(4)])
        for _ in 0..<30 { p.tick(1 / 60) }
        XCTAssertGreaterThan(pos(p, "hero").x, -1)
        p.perform("g3d.reset", [])
        for _ in 0..<300 { p.tick(1 / 60) }
        XCTAssertEqual(pos(p, "hero").x, -2, accuracy: 0.05)
        XCTAssertEqual(pos(p, "hero").z, -2, accuracy: 0.05)
        XCTAssertEqual(v.runtime.value(of: "arrived"), .string(""))
    }

    func testNavigateToAnUnreachablePointStopsTheWalk() throws {
        let (_, p) = try make(GameCore3DTests.level)
        for _ in 0..<60 { p.tick(1 / 60) }
        p.perform("g3d.navigate", [.string("hero"), .double(9), .double(0), .double(2), .double(4)])
        for _ in 0..<30 { p.tick(1 / 60) }
        p.perform("g3d.navigate", [.string("hero"), .double(0), .double(0), .double(12), .double(4)])
        for _ in 0..<30 { p.tick(1 / 60) }
        let stopped = pos(p, "hero")
        for _ in 0..<60 { p.tick(1 / 60) }
        XCTAssertEqual(pos(p, "hero").x, stopped.x, accuracy: 0.05)
        XCTAssertEqual(pos(p, "hero").z, stopped.z, accuracy: 0.05)
    }

    func testCompilerRejectsBad3DGameSyntax() {
        let bad = [
            "import g3d\nScene3D(camera: .follow(\"a\", wobble: 1)) { }",
            "import g3d\nScene3D { Mesh(.box).body3d(.platformer) }",
            "import g3d\nScene3D { Mesh(.box).body3d(.dynamic, layers: \"a\") }",
        ]
        for src in bad { XCTAssertThrowsError(try LoomCompiler.compile(src), src) }
    }

    func testNavmeshFollowsAMeshThatChangesItsShape() throws {
        let (v, p) = try make("""
        import g3d
        state tall = true
        Scene3D(gravity: [0, -9.81, 0]) {
            if tall { Mesh(.box).size([6, 2, 6]).navmesh() } else { Mesh(.plane).size([6, 2, 6]).navmesh() }
        }.frame(height: 300)
        """)
        func height() -> Double? {
            p.query("g3d.navNearest", [.double(0), .double(3), .double(0)]).asList?.compactMap { $0.asDouble }.dropFirst().first
        }
        XCTAssertEqual(try XCTUnwrap(height()), 1, accuracy: 0.01)
        v.runtime.set("tall", .bool(false))
        v.updateNow()
        p.scene.update()
        XCTAssertEqual(try XCTUnwrap(height()), 0, accuracy: 0.01)
    }
}

final class GameCoreGalleryTests: XCTestCase {
    override func setUp() {
        Loom2D.install()
        Loom3D.install()
        Loom3D.headless = true
    }

    override func tearDown() {
        Loom3D.headless = false
    }

    func testEveryGameCorePageCompilesAndRuns() throws {
        let pages = LoomGallery.pages.filter { $0.section == "Game core" }
        XCTAssertEqual(pages.count, 8)
        for page in pages {
            let doc: Document
            do { doc = try LoomCompiler.compile(page.source) } catch { XCTFail("\(page.id): \(error)"); continue }
            let v = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 720, height: 900), trust: .user)
            v.startSources()
            v.updateNow()
            let p2 = v.plugin(LoomPhysicsPlugin.self)
            let p3 = v.plugin(LoomScenePlugin.self)
            XCTAssertTrue(p2 != nil || p3 != nil, page.id)
            var worst: Double = 0
            for _ in 0..<180 {
                let t0 = DispatchTime.now().uptimeNanoseconds
                p2?.tick(1 / 60)
                p3?.tick(1 / 60)
                worst = max(worst, Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e6)
            }
            print("gamecore-gallery \(page.id) worst=\(worst) ms")
        }
    }

    func testCanyonGlideRestartClearsTheSteering() throws {
        Loom3D.install()
        Loom3D.headless = true
        defer { Loom3D.headless = false }
        let page = try XCTUnwrap(LoomGallery.page("game-glide"))
        let v = LoomView(document: try LoomCompiler.compile(page.source), frame: NSRect(x: 0, y: 0, width: 640, height: 500), trust: .app)
        v.updateNow()
        v.handle("tap3d", [.string("glider"), .double(3), .double(2), .double(0)])
        v.handle("key", [.string("up"), .bool(true)])
        XCTAssertEqual(v.runtime.value(of: "sx"), .int(1))
        XCTAssertEqual(v.runtime.value(of: "sy"), .int(1))
        v.handle("key", [.string("r"), .bool(true)])
        XCTAssertEqual(v.runtime.value(of: "sx"), .int(0))
        XCTAssertEqual(v.runtime.value(of: "sy"), .int(0))
    }

    func testJointsDemoResetReturnsTheMotorValues() throws {
        Loom3D.install()
        Loom3D.headless = true
        defer { Loom3D.headless = false }
        let page = try XCTUnwrap(LoomGallery.page("g3d-joints"))
        let v = LoomView(document: try LoomCompiler.compile(page.source), frame: NSRect(x: 0, y: 0, width: 640, height: 600), trust: .app)
        v.updateNow()
        v.handle("key", [.string("right"), .bool(true)])
        v.handle("key", [.string("down"), .bool(true)])
        XCTAssertEqual(v.runtime.value(of: "speed")?.asDouble, 90)
        v.handle("key", [.string("r"), .bool(true)])
        XCTAssertEqual(v.runtime.value(of: "speed")?.asDouble, 60)
        XCTAssertEqual(v.runtime.value(of: "lift")?.asDouble, 0.8)
    }

    func testPlatformerPageHeroRunsAndCollectsCoins() throws {
        let page = try XCTUnwrap(LoomGallery.page("gamecore-platformer"))
        let v = LoomView(document: try LoomCompiler.compile(page.source), frame: NSRect(x: 0, y: 0, width: 720, height: 600), trust: .user)
        v.startSources()
        v.updateNow()
        let p = try XCTUnwrap(v.plugin(LoomPhysicsPlugin.self))
        for _ in 0..<60 { p.tick(1 / 60) }
        XCTAssertEqual(p.query("p2d.controller", [.string("hero")]).recordValue?["grounded"], .bool(true))
        for i in 0..<240 {
            p.perform("p2d.input", [.string("hero"), .int(1), .bool(i % 40 < 20)])
            p.tick(1 / 60)
        }
        let x = p.query("p2d.controller", [.string("hero")]).recordValue?["x"]?.asDouble ?? 0
        XCTAssertGreaterThan(x, 300)
        p.perform("p2d.place", [.string("hero"), .double(184), .double(90)])
        p.perform("p2d.velocity", [.string("hero"), .double(0), .double(0)])
        for _ in 0..<40 {
            p.perform("p2d.input", [.string("hero"), .int(1), .bool(false)])
            p.tick(1 / 60)
        }
        XCTAssertEqual(v.runtime.value(of: "coins"), .int(1))
        XCTAssertEqual(p.query("p2d.tile", [.double(200), .double(104)]), .int(0))
        XCTAssertNotEqual(p.game.cameraShown.x, 360 / 1.25)
    }

    func testPathfindingPageFindsARoute() throws {
        let page = try XCTUnwrap(LoomGallery.page("gamecore-pathfinding"))
        let v = LoomView(document: try LoomCompiler.compile(page.source), frame: NSRect(x: 0, y: 0, width: 720, height: 600), trust: .user)
        v.startSources()
        v.updateNow()
        let p = try XCTUnwrap(v.plugin(LoomPhysicsPlugin.self))
        let route = p.query("p2d.path", [.double(24), .double(24), .double(440), .double(140), .bool(true)]).asList ?? []
        XCTAssertGreaterThan(route.count, 2)
    }
}

private extension Value {
    var recordValue: LoomRecord? {
        if case let .record(r) = self { return r }
        return nil
    }
}
