@testable import Loom3D
import LoomCore
import LoomSIMD
import XCTest

final class SceneTween3DTests: XCTestCase {
    private func x(_ stage: SceneStage) -> Float { stage.scene.node("a")?.worldPosition.x ?? .nan }

    func testDefaultCurveIsUnchanged() throws {
        let stage = try SceneStage("""
        state x = 0
        Scene3D(camera: .ortho(size: 8)) { Mesh(.box).position([x, 0, 0]).animation(0.5).id("a") }.frame(height: 200)
        """)
        try stage.set("x", .int(4))
        for _ in 0 ..< 16 { stage.step(1 / 128) }
        XCTAssertEqual(x(stage), 4 * Scene3DModel.ease(0.25), accuracy: 1e-4, "the default tween keeps the cubic ease in and out")
        for _ in 0 ..< 16 { stage.step(1 / 128) }
        XCTAssertEqual(x(stage), 2, accuracy: 1e-4)
        for _ in 0 ..< 40 { stage.step(1 / 128) }
        XCTAssertEqual(x(stage), 4, accuracy: 1e-5)
    }

    func testCurvesFollowTheAnimationModifier() throws {
        func position(_ animation: String, after seconds: Double) throws -> Float {
            let stage = try SceneStage("""
            state x = 0
            Scene3D(camera: .ortho(size: 8)) { Mesh(.box).position([x, 0, 0]).animation(\(animation)).id("a") }.frame(height: 200)
            """)
            try stage.set("x", .int(4))
            for _ in 0 ..< Int(seconds * 128) { stage.step(1 / 128) }
            return x(stage)
        }
        XCTAssertEqual(try position("duration: 1, curve: \"linear\"", after: 0.25), 1, accuracy: 1e-3)
        XCTAssertEqual(try position("duration: 1, curve: \"easeIn\"", after: 0.5), 4 * Float(LoomCurve.bezier(0.42, 0, 1, 1, 0.5)), accuracy: 1e-3)
        XCTAssertEqual(try position("duration: 1, curve: \"linear\", delay: 0.5", after: 0.75), 1, accuracy: 1e-3, "a delay holds the start")
        var peak: Float = 0
        let stage = try SceneStage("""
        state x = 0
        Scene3D(camera: .ortho(size: 8)) { Mesh(.box).position([x, 0, 0]).animation(spring: 0.4, bounce: 0.4).id("a") }.frame(height: 200)
        """)
        try stage.set("x", .int(4))
        for _ in 0 ..< 512 {
            stage.step(1 / 128)
            peak = max(peak, x(stage))
        }
        XCTAssertGreaterThan(peak, 4.1, "a bouncy spring overshoots like in 2D")
        XCTAssertEqual(x(stage), 4, accuracy: 1e-4, "and settles on the target")
    }

    func testRetargetMidTweenStartsFromTheShownPosition() throws {
        for curve in ["duration: 1, curve: \"linear\"", "1"] {
            let stage = try SceneStage("""
            state x = 0
            Scene3D(camera: .ortho(size: 8)) { Mesh(.box).position([x, 0, 0]).animation(\(curve)).id("a") }.frame(height: 200)
            """)
            try stage.set("x", .int(4))
            for _ in 0 ..< 64 { stage.step(1 / 128) }
            let before = x(stage)
            try stage.set("x", .int(-4))
            XCTAssertEqual(x(stage), before, accuracy: 1e-5, "\(curve): a new target doesn't jump")
            stage.step(1 / 128)
            XCTAssertLessThan(abs(x(stage) - before), 0.08, "\(curve): it turns around from where it was")
            XCTAssertLessThanOrEqual(x(stage), before)
            for _ in 0 ..< 200 { stage.step(1 / 128) }
            XCTAssertEqual(x(stage), -4, accuracy: 1e-4)
        }
    }
}
