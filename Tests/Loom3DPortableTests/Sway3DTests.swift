@testable import Loom3D
import LoomCore
import LoomSIMD
import XCTest

final class Sway3DTests: XCTestCase {
    func testWindRipplesAFieldAsAWave() throws {
        let stage = try SceneStage(nodes: """
            for i in range(6) key i { Mesh(.box).size([0.2, 1, 0.2]).position([i * 1.0 - 3, 0.5, 0]).sway().id("stalk\\(i)") }
        """)
        for _ in 0..<90 { stage.step(1 / 60) }
        let tilts = (0..<6).compactMap { stage.scene.node("stalk\($0)")?.sway.tilt }
        XCTAssertEqual(tilts.count, 6)
        XCTAssertTrue(tilts.allSatisfy { simd_length($0) > 0.01 && $0.x > 0 }, "the default breeze leans every stalk downwind")
        XCTAssertGreaterThan(Set(tilts.map { Int($0.x * 1000) }).count, 3, "the phase follows position, so the field ripples")
        XCTAssertTrue(stage.scene.swaying)
        let stalk = try stage.node("stalk0")
        let top = stalk.world * F4(0, 1, 0, 0)
        XCTAssertGreaterThan(top.x, 0.005, "the tilt reaches the drawn transform")
    }

    func testMoversPushPlantsAwayAndTheySpringBack() throws {
        let stage = try SceneStage(nodes: """
            Mesh(.box).size([0.2, 1, 0.2]).position([0, 0.5, 0]).sway(wind: false, push: ["hero"], radius: 1.5, stiffness: 6, damping: 0.4).id("plant")
            Mesh(.box).size(0.4).position([x, 0.2, 0]).id("hero")
        """, states: "state x = -0.6")
        for _ in 0..<40 { stage.step(1 / 60) }
        let plant = try stage.node("plant")
        XCTAssertGreaterThan(plant.sway.tilt.x, 0.05, "the plant leans right, away from the hero on its left")
        try stage.set("x", .double(-6))
        var crossed = false
        for _ in 0..<240 {
            stage.step(1 / 60)
            if plant.sway.tilt.x < -0.002 { crossed = true }
        }
        XCTAssertTrue(crossed, "it springs back past upright before settling")
        XCTAssertLessThan(simd_length(plant.sway.tilt), 0.002)
        XCTAssertFalse(stage.scene.swaying, "a settled plant with no wind stops the clock")
    }

    func testKickShakesDeterministically() throws {
        func run() throws -> SIMD2<Float> {
            let stage = try SceneStage(nodes: "Mesh(.box).size([0.2, 1, 0.2]).position([0, 0.5, 0]).sway(wind: false, kick: k).id(\"plant\")", states: "state k = 0")
            for _ in 0..<10 { stage.step(1 / 60) }
            let plant = try stage.node("plant")
            XCTAssertEqual(plant.sway.tilt, .zero, "the first value is no kick")
            try stage.set("k", .int(1))
            for _ in 0..<6 { stage.step(1 / 60) }
            return plant.sway.tilt
        }
        let a = try run(), b = try run()
        XCTAssertGreaterThan(simd_length(a), 0.02, "changing kick shakes the node")
        XCTAssertEqual(a, b, "the same id and kick count shake the same way")
    }
}
