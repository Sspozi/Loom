import XCTest
import AppKit
import simd
@testable import Loom3D
@testable import LoomUI
import LoomCompiler
import LoomCore

final class Tween3DTests: XCTestCase {
    override func setUp() {
        Loom3D.install()
        DemoRig3D.register(named: "rig.glb")
    }

    func view(_ source: String) throws -> (LoomView, LoomScenePlugin) {
        let doc = try LoomCompiler.compile(source)
        let v = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 300, height: 200), trust: .app)
        v.startSources()
        v.updateNow()
        return (v, try XCTUnwrap(v.plugin(LoomScenePlugin.self)))
    }

    func x(_ p: LoomScenePlugin, _ id: String = "a") -> Float { p.scene.node(id)?.worldPosition.x ?? .nan }

    static let legs = """
    state leg = 0
    state legStart = 0.0
    state clock = 0.0
    state late = 0.0
    on tick(dt) {
        clock += dt
        if clock - legStart >= 0.5 + late {
            legStart += 0.5
            leg += 1
        }
    }
    """

    func testLinearLegsKeepAConstantSpeedAcrossBoundaries() throws {
        for late in [0.0, 0.0625, 0.125] {
            let (v, p) = try view("""
            \(Self.legs)
            Scene3D(camera: .ortho(size: 8)) { Mesh(.box).position([leg, 0, 0]).animation(duration: 0.5, curve: "linear").id("a") }.frame(height: 200)
            """)
            v.runtime.set("late", .double(late))
            v.updateNow()
            var last = x(p)
            var steps: [Float] = []
            for frame in 0 ..< 96 {
                p.tick(1 / 16)
                let now = x(p)
                if frame > 12 { steps.append(now - last) }
                last = now
            }
            XCTAssertGreaterThan(steps.count, 60)
            for (i, step) in steps.enumerated() {
                XCTAssertEqual(step, 0.125, accuracy: 1e-4, "frame \(i): legs arriving \(late) s after the previous ends keep 2 m/s")
            }
        }
    }

    func testLocomotionMeasuresTheShownTweenSpeed() throws {
        let (_, p) = try view("""
        \(Self.legs)
        Scene3D(camera: .ortho(size: 8)) {
            Model("rig.glb").position([leg, 0, 0]).rotation([0, 90, 0]).animation(duration: 0.5, curve: "linear").play("idle").locomotion(walk: "walk", idle: "idle", speeds: [1.2, 2.8]).id("hero")
        }.frame(height: 200)
        """)
        var speeds: [Float] = []
        for frame in 0 ..< 160 {
            p.tick(1 / 16)
            if frame > 64, let speed = p.scene.node("hero")?.rig?.speed { speeds.append(speed) }
        }
        XCTAssertGreaterThan(speeds.count, 80)
        for speed in speeds { XCTAssertEqual(speed, 2, accuracy: 2e-3, "a linear tween reads as an exact 2 m/s") }
        XCTAssertEqual(p.scene.node("hero")?.animPlayer?.clipName, "walk")
    }
}
