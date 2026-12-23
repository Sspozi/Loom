@testable import Loom3D
import Loom3DPhysics
import LoomCore
import LoomGame
import LoomSIMD
import XCTest

final class GameCore3DPortableTests: XCTestCase {
    private func numbers(_ value: [Double]) -> Value { .list(value.map(Value.double)) }

    func testCharacterStepsUpStopsAtTheWallAndJumps() throws {
        let stage = try SceneStage("""
        Scene3D(camera: .ortho) {
            Mesh(.plane).size([40, 1, 40]).body3d(.static)
            Mesh(.box).size([2, 0.2, 4]).position([3, 0.1, 0]).body3d(.static)
            Mesh(.box).size([1, 3, 4]).position([9, 1.5, 0]).body3d(.static)
            Mesh(.box).size([0.6, 1.8, 0.6]).position([0, 2, 0]).body3d(.character, step: 0.3, jump: 5).id("hero")
        }
        """)
        let physics = try XCTUnwrap(stage.physics), hero = try stage.node("hero").body
        stage.run(1.5)
        XCTAssertEqual(try stage.body("hero").y, 0.9, accuracy: 0.06)
        physics.walkCharacter(hero, F3(3, 0, 0))
        stage.run(1.2)
        XCTAssertEqual(try stage.body("hero").y, 1.1, accuracy: 0.08, "stepped onto the 0.2 step")
        stage.run(3)
        XCTAssertEqual(try stage.body("hero").x, 8.2, accuracy: 0.2, "the wall stops it")
        physics.walkCharacter(hero, .zero)
        physics.jumpCharacter(hero, nil)
        stage.run(0.3)
        XCTAssertGreaterThan(try stage.body("hero").y, 1.6)
        stage.run(2)
        XCTAssertEqual(try stage.body("hero").y, 0.9, accuracy: 0.06)
    }

    func testCharacterClimbsGentleGroundAndStopsOnSteepGround() throws {
        let row = "[0, 0, 0, 0.25, 0.5, 0.75, 1, 3, 5]"
        let stage = try SceneStage(nodes: """
            Terrain(height: .grid([\(row), \(row), \(row), \(row), \(row)])).body3d().id("ground")
            Mesh(.box).size([0.6, 1.8, 0.6]).position([-2.5, 2, 0]).body3d(.character, step: 0, slope: 40).id("hero")
            """)
        stage.run(1.5)
        try XCTUnwrap(stage.physics).walkCharacter(stage.node("hero").body, F3(2, 0, 0))
        stage.run(4)
        XCTAssertEqual(try stage.body("hero").x, 1.9, accuracy: 0.3)
        XCTAssertEqual(try stage.body("hero").y, 1.9, accuracy: 0.12)
    }

    func testVehicleDrivesOnItsWheelsAndBrakes() throws {
        let stage = try SceneStage("""
        Scene3D(camera: .ortho) {
            Mesh(.plane).size([200, 1, 200]).body3d(.static)
            Mesh(.box).size([1.6, 0.5, 3]).position([0, 1, 0]).body3d(.vehicle, engine: 8, steer: 30).id("car")
            for i in range(4) key i {
                Mesh(.cylinder).size([0.7, 0.3, 0.7]).rotation([0, 0, 90]).position([i % 2 == 0 ? -0.9 : 0.9, 0.75, i < 2 ? -1.1 : 1.1]).body3d(.wheel, vehicle: "car").id("w\\(i)")
            }
        }
        """)
        let physics = try XCTUnwrap(stage.physics), car = try stage.node("car").body
        stage.run(2)
        XCTAssertEqual(physics.vehicles[car]?.wheels.count, 4)
        XCTAssertEqual(try stage.body("w0").y, 0.35, accuracy: 0.06, "the wheel sits on the ground")
        physics.driveVehicle(car, throttle: 1, steer: 0, brake: 0)
        stage.run(2)
        XCTAssertLessThan(try stage.body("car").z, -3, "throttle drives forward along -z")
        physics.driveVehicle(car, throttle: 0, steer: 0, brake: 1)
        stage.run(3)
        XCTAssertEqual(simd_length(physics.world.linearVelocity(car)), 0, accuracy: 0.2)
    }

    func testResultsDoNotDependOnTheFrameRate() throws {
        let source = """
        Scene3D(camera: .ortho) {
            Mesh(.plane).size([20, 1, 20]).body3d(.static)
            Mesh(.box).position([0, 3, 0]).rotation([10, 20, 30]).body3d(.dynamic).id("a")
            Mesh(.box).position([0.3, 5, 0.2]).body3d(.dynamic).id("b")
        }
        """
        let slow = try SceneStage(source), fast = try SceneStage(source)
        slow.run(3, rate: 60)
        fast.run(3, rate: 120)
        XCTAssertEqual(slow.physics?.clock.steps, fast.physics?.clock.steps)
        XCTAssertEqual(try slow.body("a"), try fast.body("a"))
        XCTAssertEqual(try slow.body("b"), try fast.body("b"))
    }

    func testGearAndPulleyKeepTheirRatio() throws {
        let stage = try SceneStage("""
        Scene3D(gravity: [0, 0, 0]) {
            Mesh(.sphere).size(0.5).position([-2, 2, 0]).body3d(.dynamic).joint3d(kind: .wheel, axis: [0, 1, 0], motor: 60, force: 15, hertz: 5).id("driver")
            Mesh(.sphere).size(0.5).position([-1, 2, 0]).body3d(.dynamic).joint3d(kind: .hinge, axis: [0, 1, 0]).joint3d(to: "driver", kind: .gear, axis: [0, 1, 0], ratio: 2).id("driven")
            Mesh(.sphere).size(0.4).position([1, 2, 0]).body3d(.dynamic, velocity: [0, -0.3, 0]).id("left")
            Mesh(.sphere).size(0.4).position([3, 2, 0]).body3d(.dynamic).joint3d(to: "left", kind: .pulley, anchor: [1, 4, 0], pulleyAnchor: [3, 4, 0], ratio: 2).id("right")
        }
        """)
        let world = try XCTUnwrap(stage.physics?.world)
        stage.run(2, rate: 60)
        let driver = world.angularVelocity(try stage.node("driver").body).y, driven = world.angularVelocity(try stage.node("driven").body).y
        XCTAssertGreaterThan(abs(driver), 0.5)
        XCTAssertEqual(driver + 2 * driven, 0, accuracy: 0.2)
        XCTAssertEqual(try stage.body("left").y + 2 * stage.body("right").y, 6, accuracy: 0.04)
    }

    func testNavigationMeshRoutesAnAgentAndFollowsItsMeshes() throws {
        let stage = try SceneStage("""
        state gap = 0
        Scene3D(camera: .ortho) {
            Mesh(.box).size([6, 1, 6]).position([0, -0.5, 0]).body3d(.static).navmesh()
            Mesh(.box).size([2, 1, 6]).position([4, -0.5 - gap, 0]).body3d(.static).navmesh()
            Mesh(.box).size([6, 1, 6]).position([8, -0.5, 0]).body3d(.static).navmesh()
            Mesh(.box).size([0.6, 1.8, 0.6]).position([-2, 1, -2]).body3d(.character).id("hero")
        }
        """)
        stage.run(1, rate: 60)
        let physics = try XCTUnwrap(stage.physics), hero = try stage.node("hero").body
        let path = try XCTUnwrap(stage.game.navPath(stage.scene, try stage.body("hero"), F3(9, 0, 2)))
        XCTAssertEqual(path.last, F3(9, 0, 2))
        XCTAssertTrue(stage.game.navMesh(stage.scene) === stage.game.navMesh(stage.scene), "an unchanged scene keeps its mesh")
        physics.navAgents[hero] = P3NavAgent(path: path, index: 0, speed: 4, id: "hero")
        stage.run(5, rate: 60)
        XCTAssertEqual(try stage.body("hero").x, 9, accuracy: 0.2)
        XCTAssertEqual(try stage.body("hero").z, 2, accuracy: 0.2)
        XCTAssertTrue(physics.navAgents.isEmpty)
        try stage.set("gap", .int(5))
        XCTAssertNil(stage.game.navPath(stage.scene, F3(0, 0, 0), F3(9, 0, 2)), "a sunken bridge breaks the route")
    }

    func testNavigationGridAnswersCachesAndLimitsQueries() throws {
        let stage = try SceneStage("""
        state layout = [[0, 0, 12, 1], [6, 6, 1.5]]
        Scene3D(camera: .ortho) {
            NavGrid("farm", origin: [-10, -10], size: [20, 20], cell: 0.5, blocked: layout, open: [[0, 0, 1.6, 3]])
        }
        """)
        func query(_ name: String, _ args: [Value], trust: LoomTrust = .app, now: Double = 0) -> Value? {
            stage.game.queryNav(name, [.string("farm")] + args, scene: stage.scene, trust: trust, now: now)
        }
        let start = numbers([-8, -8]), end = numbers([-2, 8])
        let route = try XCTUnwrap(query("g3d.path", [start, end, .double(0.3)])?.asList)
        XCTAssertEqual(route.first, start)
        XCTAssertEqual(route.last, end)
        XCTAssertEqual(query("g3d.reachable", [start, end]), .bool(true))
        XCTAssertEqual(query("g3d.nearestFree", [end, .double(0.3)]), end)
        XCTAssertNil(query("g3d.height", []))
        let grid = try XCTUnwrap(stage.game.navGrids["farm"]?.grid)
        try stage.set("layout", .list([numbers([0, 0, 20, 1])]))
        XCTAssertNotEqual(query("g3d.path", [start, end, .double(0.3)]), .null, "the open doorway stays")
        XCTAssertTrue(stage.game.navGrids["farm"]?.grid === grid, "a new layout updates the same grid")
        stage.game.navBudget = NavBudget3D()
        let answered = (0..<200).filter { _ in query("g3d.reachable", [start, start], trust: .untrusted, now: 10) != .null }.count
        XCTAssertGreaterThan(answered, 0)
        XCTAssertLessThanOrEqual(answered, 120)
    }

    func testTickBudgetFreezesAfterRepeatedOverruns() {
        var budget = LoomTickBudget()
        budget.budgetMs = 2
        XCTAssertFalse((0..<LoomTickBudget.warmupTicks).contains { _ in budget.record(50) }, "the first ticks only warm up")
        XCTAssertEqual((0..<LoomTickBudget.overrunsToFreeze).map { _ in budget.record(3) }.firstIndex(of: true), LoomTickBudget.overrunsToFreeze - 1)
        XCTAssertTrue(budget.frozen)
        XCTAssertTrue(budget.diagnostic.contains("3.00 ms"))
    }

    func testMeshUploadBelongsToItsData() {
        final class Upload: TerrainUpload3D { let vertexBytes = 0 }
        let mesh = MeshEntry(Primitives.box())
        mesh.upload = Upload()
        mesh.update(Primitives.sphere())
        XCTAssertNil(mesh.upload)
        XCTAssertGreaterThan(mesh.triangles, 12)
    }

    func testColoursMultiplyPerChannel() {
        XCTAssertEqual(SceneColor3D.multiplied(0xFFFF_FFFF, 0x8040_2010), 0x8040_2010)
        XCTAssertEqual(SceneColor3D.multiplied(0xFF80_40FF, 0xFFFF_8080), 0xFF80_2080)
    }

    func testNamedRedColorAndShortHex() {
        XCTAssertEqual(SceneColor3D.packed(.string("red"), 0), 0xFF4D_48E5)
        XCTAssertEqual(SceneColor3D.packed(.string("blue"), 0), 0xFFFF_9100)
        XCTAssertEqual(SceneColor3D.packed(.string("#f0a"), 0), 0xFFAA_00FF)
        XCTAssertEqual(SceneColor3D.packed(.string("xyz"), 123), 123)
    }

    func testRayBoxRejectsNonFiniteInputs() {
        let lo = F3(-1, -1, -1), hi = F3(1, 1, 1)
        XCTAssertEqual(M3D.rayBox(F3(-3, 0, 0), F3(1, 0, 0), lo, hi), 2)
        XCTAssertNil(M3D.rayBox(F3(.nan, 0, 0), F3(1, 0, 0), lo, hi))
        XCTAssertNil(M3D.rayBox(F3(0, .infinity, 0), F3(1, 0, 0), lo, hi))
        XCTAssertNil(M3D.rayBox(F3(-3, 0, 0), F3(.nan, 0, 0), lo, hi))
        XCTAssertNil(M3D.rayBox(F3(-3, 0, 0), F3(1, 0, .infinity), lo, hi))
        XCTAssertNil(M3D.rayBox(F3(-3, 0, 0), F3(1, 0, 0), F3(.nan, -1, -1), hi))
        XCTAssertNil(M3D.rayBox(F3(-3, 0, 0), F3(1, 0, 0), lo, F3(1, .infinity, 1)))
    }
}
