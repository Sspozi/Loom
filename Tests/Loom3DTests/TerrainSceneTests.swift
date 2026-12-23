import AppKit
import XCTest
import simd
import LoomCompiler
import LoomCore
@testable import LoomUI
@testable import Loom3D

final class TerrainSceneTests: XCTestCase {
    override func setUp() {
        Loom3D.install()
        Loom3D.headless = true
    }

    override func tearDown() { Loom3D.headless = false }

    func finishMeshing(_ plugin: LoomScenePlugin, file: StaticString = #filePath, line: UInt = #line) {
        let deadline = Date().addingTimeInterval(5)
        while plugin.scene.hasTerrainWork && Date() < deadline {
            plugin.tick(1 / 120)
            if plugin.scene.hasTerrainWork { Thread.sleep(forTimeInterval: 0.001) }
        }
        XCTAssertFalse(plugin.scene.hasTerrainWork, file: file, line: line)
    }

    func scene(_ nodes: String, prefix: String = "", trust: LoomTrust = .app) throws -> (LoomView, LoomScenePlugin) {
        let source = """
        import g3d
        \(prefix)
        Scene3D(camera: .perspective(position: [0, 8, 12], target: [0, 0, 0])) {
            \(nodes)
        }.frame(height: 300)
        """
        let doc = try LoomCompiler.compile(source)
        let view = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 400, height: 300), trust: trust)
        view.updateNow()
        let plugin = try XCTUnwrap(view.plugin(LoomScenePlugin.self))
        finishMeshing(plugin)
        return (view, plugin)
    }

    func testValidatesLiteralArgumentsAndWarnsForMovingBodies() throws {
        for args in ["size: [129, 1]", "cell: 0", "step: -1", "style: .voxel", "height: .flat(2000)",
                     "height: .noise(seed: 1, octaves: 9)", "height: .noise(amplitude: -1)", "height: .noise(scale: 0)",
                     "height: .grid([[0], [0, 2]])", "size: [2, 2], height: .grid([[0, 0], [1, 0]])",
                     "colors: [[0, \"nope\"]]", "steep: \"x\"", "width: 2", "cell: 1, cell: 3"] {
            XCTAssertThrowsError(try LoomCompiler.compile("Scene3D(camera: .ortho) { Terrain(\(args)) }", trust: .untrusted), args)
        }
        for args in ["size: [n, 129]", "height: .grid([[0, n], [0, 1025]])",
                     "colors: [[0, n], [1, \"bad colour\"]]", "height: true ? .flat(1025) : .flat(0)"] {
            XCTAssertThrowsError(try LoomCompiler.compile("state n = 1\nScene3D(camera: .ortho) { Terrain(\(args)) }", trust: .untrusted), args)
        }
        var warnings: [String] = []
        let doc = try LoomCompiler.compile("""
        Scene3D(camera: .ortho) {
            Terrain(size: [128, 128], cell: 0.5, height: .noise(seed: 7, amplitude: 6, scale: 24, octaves: 4),
                    style: .smooth, colors: [[0, "#3a7d44"], [4, "#ffffff"]], steep: "#7a6a58").body3d(.dynamic)
            Terrain(height: .grid([[0, 0], [1, 0]]), style: .blocks).body3d()
        }
        """, trust: .untrusted, warnings: { warnings.append($0.message) })
        XCTAssertEqual(warnings.count, 1)
        XCTAssertTrue(warnings.first?.contains("static heightfield") == true)
        XCTAssertEqual(try Document(data: doc.encoded()), doc)
    }

    func testChunkCacheSculptIsolationAndArgumentReset() throws {
        let (view, plugin) = try scene("""
            Terrain(size: [96, 64], height: .flat(level)).position([offset, 0, 0]).id("a")
            Terrain(size: [96, 64], height: .flat(level)).position([110, 0, 0]).id("b")
            """, prefix: "state level = 0\nstate offset = 0")
        let first = try XCTUnwrap(plugin.scene.node("a")?.terrain)
        let second = try XCTUnwrap(plugin.scene.node("b")?.terrain)
        let owner = try XCTUnwrap(plugin.scene.node("a"))
        XCTAssertEqual(owner.lo.x, -48, accuracy: 0.001)
        let before = try first.chunks.map { try XCTUnwrap($0.mesh) }
        XCTAssertTrue(zip(before, second.chunks).allSatisfy { $0 === $1.mesh })
        plugin.perform("g3d.sculpt", [.string("a"), .int(-16), .int(-16), .double(0.3), .int(2)])
        XCTAssertEqual(Set(first.pending), [0, 1])
        XCTAssertEqual(plugin.query("g3d.height", [.int(-16), .int(-16)]).asDouble ?? -1, 2, accuracy: 1e-4)
        finishMeshing(plugin)
        XCTAssertEqual(owner.hi.y, 2, accuracy: 0.001)
        XCTAssertEqual(first.chunks[0].hi.y, owner.hi.y, accuracy: 0.001)
        XCTAssertEqual(first.chunks.indices.filter { first.chunks[$0].mesh !== before[$0] }, [0, 1])
        XCTAssertTrue(zip(before, second.chunks).allSatisfy { $0 === $1.mesh })
        view.runtime.set("offset", .int(3))
        view.updateNow()
        plugin.tick(0)
        XCTAssertEqual(owner.lo.x, -45, accuracy: 0.001)
        XCTAssertEqual(first.chunks[0].instance.columns.3.x, 3, accuracy: 0.001)
        XCTAssertEqual(plugin.query("g3d.height", [.int(-13), .int(-16), .string("a")]).asDouble ?? -1, 2, accuracy: 1e-4)
        view.runtime.set("level", .int(1))
        view.updateNow()
        finishMeshing(plugin)
        XCTAssertEqual(owner.hi.y, 1, accuracy: 0.001)
        XCTAssertEqual(plugin.query("g3d.height", [.int(-13), .int(-16), .string("a")]).asDouble ?? -1, 1, accuracy: 1e-4)
    }

    func testEditorCatalogAndHeightSourceCompletion() throws {
        let entry = try XCTUnwrap(LoomDocCatalog.viewEntries.first { $0.name == "Terrain" })
        XCTAssertEqual(entry.sourceLocation, .languageDoc(topic: "scene3d", section: "Terrain"))
        for (prefix, expected) in [("Scene3D(camera: .ortho) { Ter", ["Terrain"]),
                                   ("Scene3D(camera: .ortho) { Terrain(style: .", ["smooth", "blocks"]),
                                   ("Scene3D(camera: .ortho) { Terrain(height: .", ["noise", "grid", "flat"])] {
            let items = LoomCompletion.complete(prefix, cursor: prefix.utf16.count, data: LoomCompletionData()).items.map(\.label)
            XCTAssertTrue(Set(expected).isSubset(of: Set(items)), "\(prefix): \(items)")
        }
    }

    func testWorldQueriesAndPicking() throws {
        let (view, plugin) = try scene("""
            Terrain(height: .grid([[0, 1], [0, 1]])).position([2, 3, -2]).scale([2, 3, 2]).id("bank")
            """, prefix: "state clicked = []\non tap3d(id, x, y, z) { clicked = [id, x, y, z] }")
        defer { withExtendedLifetime(view) {} }
        XCTAssertEqual(plugin.query("g3d.height", [.int(2), .int(-2)]).asDouble ?? -1, 4.5, accuracy: 1e-4)
        let normal = try XCTUnwrap(plugin.query("g3d.normal", [.int(2), .int(-2)]).asList?.compactMap(\.asDouble))
        XCTAssertEqual(normal[1], 2 / sqrt(13), accuracy: 1e-5)
        XCTAssertEqual(plugin.query("g3d.normal", [.int(20), .int(-2)]), .null)
        XCTAssertEqual(plugin.query("g3d.height", [.int(2), .int(-2), .string("other")]), .null)
        let hit = try XCTUnwrap(plugin.scene.pick(origin: F3(2, 10, -2), direction: F3(0, -1, 0)))
        XCTAssertEqual(hit.id, "bank")
        XCTAssertLessThan(simd_distance(hit.point, F3(2, 4.5, -2)), 1e-5)
        let clip = plugin.uniforms.viewProj * F4(hit.point, 1)
        let sx = Double((clip.x / clip.w + 1) * 0.5) * plugin.size.width
        let sy = Double((1 - clip.y / clip.w) * 0.5) * plugin.size.height
        let args: [Value] = [.double(sx), .double(sy)]
        XCTAssertEqual(plugin.query("g3d.pick", args), .string("bank"))
        let point = try XCTUnwrap(plugin.query("g3d.pick", args + [.bool(true)]).asRecord)
        XCTAssertEqual(point["y"]?.asDouble ?? -1, 4.5, accuracy: 0.002)
        let location = CGPoint(x: sx, y: sy)
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: location, modifierFlags: [],
            timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        XCTAssertTrue(plugin.mouseDown(view, at: location, event: event))
        XCTAssertEqual(view.runtime.value(of: "clicked")?.asList?.count, 0, "a press alone doesn't tap")
        _ = plugin.mouseUp(view, at: location)
        let clicked = try XCTUnwrap(view.runtime.value(of: "clicked")?.asList)
        XCTAssertEqual(clicked.first, .string("bank"))
        XCTAssertEqual(clicked.count, 4)
        if clicked.count == 4 { XCTAssertEqual(clicked[2].asDouble ?? -1, 4.5, accuracy: 0.002) }
    }

    func testCharacterClimbsGentleGroundAndStopsOnSteepGround() throws {
        let row = "[0, 0, 0, 0.25, 0.5, 0.75, 1, 3, 5]"
        let (view, plugin) = try scene("""
            Terrain(height: .grid([\(row), \(row), \(row), \(row), \(row)])).body3d().id("ground")
            Mesh(.box).size([0.6, 1.8, 0.6]).position([-2.5, 2, 0]).body3d(.character, step: 0, slope: 40).id("hero")
            """)
        defer { withExtendedLifetime(view) {} }
        for _ in 0..<180 { plugin.tick(1 / 120) }
        plugin.perform("g3d.walk", [.string("hero"), .int(2), .int(0)])
        for _ in 0..<480 { plugin.tick(1 / 120) }
        let hero = try XCTUnwrap(plugin.scene.node("hero"))
        XCTAssertGreaterThan(hero.bodyPos.x, 1.6)
        XCTAssertLessThan(hero.bodyPos.x, 2.2)
        XCTAssertEqual(hero.bodyPos.y, 1.9, accuracy: 0.12)
    }

    func testVehicleDrivesOnNativeHeightfield() throws {
        let source = Vehicle3DTests.car.replacingOccurrences(of: "Mesh(.plane).size([200, 1, 200])", with: "Terrain(size: [64, 64], cell: 3)")
        let view = LoomView(document: try LoomCompiler.compile(source), frame: NSRect(x: 0, y: 0, width: 400, height: 300), trust: .user)
        view.updateNow()
        let plugin = try XCTUnwrap(view.plugin(LoomScenePlugin.self))
        defer { withExtendedLifetime(view) {} }
        for _ in 0..<240 { plugin.tick(1 / 120) }
        XCTAssertEqual(plugin.query("g3d.vehicle", [.string("car")]).asRecord?["contacts"], .int(4))
        plugin.perform("g3d.drive", [.string("car"), .int(1)])
        for _ in 0..<240 { plugin.tick(1 / 120) }
        XCTAssertLessThan(try XCTUnwrap(plugin.scene.node("car")).bodyPos.z, -3)
    }

    func testWatchdogStopsRenderingPendingTerrain() throws {
        let (view, plugin) = try scene("Terrain(size: [96, 96]).id(\"ridge\")")
        defer { withExtendedLifetime(view) {} }
        let terrain = try XCTUnwrap(plugin.scene.terrains.first?.terrain)
        terrain.invalidate(Set(terrain.chunks.indices))
        plugin.scene.hasTerrainWork = true
        plugin.slowFrames = LoomScenePlugin.slowFramesToPause - 1
        plugin.scene.limits.frameBudgetMs = 0
        plugin.tick(1 / 120)
        XCTAssertTrue(plugin.stats.paused)
        let pending = terrain.pending
        XCTAssertTrue(terrain.hasWork)
        plugin.needsDraw = true
        plugin.schedule()
        plugin.tick(1 / 120)
        XCTAssertFalse(plugin.stats.running)
        XCTAssertTrue(plugin.needsDraw)
        XCTAssertEqual(terrain.pending, pending)
    }

    func testDenseHeightsAdmitAllCollisionBeforeTheFirstStep() throws {
        let doc = try LoomCompiler.compile("""
            Scene3D(camera: .ortho) {
                Terrain(size: [256, 256], height: .noise(seed: 2, amplitude: 0)).body3d().id("ridge")
                Mesh(.sphere).size(1).position([100, 2, 100]).body3d(.dynamic).id("ball")
            }.frame(height: 300)
            """)
        let view = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 400, height: 300), trust: .app)
        view.updateNow()
        let plugin = try XCTUnwrap(view.plugin(LoomScenePlugin.self))
        defer { withExtendedLifetime(view) {} }
        let world = try XCTUnwrap(plugin.physics?.world)
        let ground = try XCTUnwrap(plugin.scene.node("ridge"))
        let terrain = try XCTUnwrap(ground.terrain)
        let deadline = Date().addingTimeInterval(5)
        repeat {
            if ground.body < 0 { XCTAssertEqual(world.stepCount, 0) }
            plugin.tick(1 / 60)
            if ground.body < 0 { Thread.sleep(forTimeInterval: 0.001) }
        } while ground.body < 0 && Date() < deadline
        XCTAssertEqual(terrain.colliderShapes.count, 64)
        XCTAssertTrue(terrain.hasWork)
        let ball = try XCTUnwrap(plugin.scene.node("ball"))
        XCTAssertLessThan(world.position(ball.body).y, 2)
        let ray: [Value] = [.int(112), .int(5), .int(112), .int(112), .int(-5), .int(112)]
        XCTAssertEqual(plugin.query("g3d.raycast", ray).asRecord?["y"]?.asDouble, 0)
        let ids = terrain.colliderShapes
        plugin.perform("g3d.sculpt", [.string("ridge"), .int(112), .int(112), .int(1), .int(2)])
        XCTAssertEqual(plugin.query("g3d.raycast", ray).asRecord?["y"]?.asDouble ?? -1, 2, accuracy: 0.001)
        XCTAssertEqual(ids, terrain.colliderShapes)
    }

    func testStaticHeightfieldSettlesAndSculptWakesBall() throws {
        let multi = try LoomCompiler.compile("""
            state ticks = 0
            on tick(dt) { ticks += 1 }
            Scene3D(camera: .ortho) { Terrain(size: [128, 64]).body3d().id("tiles") }
            """)
        let loading = LoomView(document: multi, frame: NSRect(x: 0, y: 0, width: 320, height: 240), trust: .app)
        loading.updateNow()
        let partial = try XCTUnwrap(loading.plugin(LoomScenePlugin.self))
        let tiles = try XCTUnwrap(partial.scene.node("tiles")?.terrain)
        let ray: [Value] = [.int(62), .int(5), .int(30), .int(62), .int(-5), .int(30)]
        XCTAssertEqual(partial.query("g3d.raycast", ray).asRecord?["id"], .string("tiles"))
        XCTAssertEqual(partial.query("g3d.shapeCast", [.double(0.25)] + ray).asRecord?["y"]?.asDouble ?? 0, 0.25, accuracy: 0.01)
        XCTAssertEqual(partial.query("g3d.pointQuery", [.int(62), .int(0), .int(30)]), .string("tiles"))
        XCTAssertTrue(tiles.chunks.allSatisfy { $0.mesh == nil })
        finishMeshing(partial)
        XCTAssertTrue(tiles.chunks.allSatisfy { $0.mesh != nil })
        withExtendedLifetime(loading) {}
        let (view, plugin) = try scene("""
            Terrain(size: [8, 8], height: .flat(1), style: .blocks).body3d(.kinematic).id("ground")
            Mesh(.sphere).size(1).position([0, 4, 0]).body3d(.dynamic).id("ball")
            """)
        defer { withExtendedLifetime(view) {} }
        let ball = try XCTUnwrap(plugin.scene.node("ball"))
        for _ in 0..<420 { plugin.tick(1 / 120) }
        XCTAssertEqual(ball.worldPosition.y, 1.5, accuracy: 0.03)
        XCTAssertFalse(plugin.physics?.world.isAwake(ball.body) ?? true)
        plugin.perform("g3d.sculpt", [.string("ground"), .int(0), .int(0), .int(5), .int(-1)])
        for _ in 0..<420 { plugin.tick(1 / 120) }
        XCTAssertEqual(ball.worldPosition.y, 0.5, accuracy: 0.06)
        plugin.perform("g3d.sculpt", [.string("ground"), .int(0), .int(0), .int(5), .int(2)])
        for _ in 0..<420 { plugin.tick(1 / 120) }
        XCTAssertEqual(ball.worldPosition.y, 2.5, accuracy: 0.08)
        let ground = try XCTUnwrap(plugin.scene.terrains.first)
        XCTAssertEqual(ground.bodyType, .static)
        XCTAssertGreaterThanOrEqual(ground.body, 0)
        XCTAssertEqual(plugin.physics?.world.bodyCount, 2)
    }
}
