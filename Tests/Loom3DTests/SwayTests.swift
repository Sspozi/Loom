import AppKit
import simd
import XCTest
@testable import Loom3D
import LoomCompiler
import LoomCore
import LoomUI

final class SwayTests: XCTestCase {
    override func setUp() {
        super.setUp()
        Loom3D.install()
    }

    func scene(_ nodes: String, states: String = "") throws -> (LoomView, LoomScenePlugin) {
        let doc = try LoomCompiler.compile("""
        \(states)
        Scene3D(camera: .perspective(fov: 50, position: [0, 6, 10], target: [0, 0, 0]), background: "#000", shadows: false) {
        \(nodes)
        }.frame(width: 300, height: 200)
        """)
        let view = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 300, height: 200), trust: .app)
        view.startSources()
        view.updateNow()
        return (view, try XCTUnwrap(view.plugin(LoomScenePlugin.self)))
    }

    func testCompilerChecksSway() {
        XCTAssertNoThrow(try LoomCompiler.compile("Scene3D(background: \"#000\") { Mesh(.box).sway(wind: true, push: [\"hero\"], radius: 1.5, stiffness: 8, damping: 0.5, amount: 2, kick: 1) }.frame(height: 100)"))
        XCTAssertThrowsError(try LoomCompiler.compile("Scene3D(background: \"#000\") { Mesh(.box).sway(stiffness: 100) }.frame(height: 100)"))
        XCTAssertThrowsError(try LoomCompiler.compile("Scene3D(background: \"#000\") { Mesh(.box).sway(gust: 1) }.frame(height: 100)"))
        XCTAssertNoThrow(try LoomCompiler.compile("Scene3D(background: \"#000\") { GlyphGrass(area: [4, 4], push: [\"hero\"], pushRadius: 1.4) }.frame(height: 100)"))
    }

    func testOffscreenWindNodesWaitAndGrassPushersReachTheShader() throws {
        let (_, p) = try scene("""
            Mesh(.box).size([0.2, 1, 0.2]).position([0, 0.5, -400]).sway().id("far")
            Mesh(.box).size(0.4).position([1, 0.2, 0]).id("hero")
            GlyphGrass(area: [6, 6], density: 4, push: ["hero"], pushRadius: 1.3)
        """)
        for _ in 0..<30 { p.tick(1 / 60) }
        XCTAssertEqual(try XCTUnwrap(p.scene.node("far")).sway.tilt, .zero, "nodes outside the view aren't simulated")
        XCTAssertEqual(p.uniforms.pushers[0], 1, accuracy: 1e-4)
        XCTAssertEqual(p.uniforms.pushers[3], 1.3, accuracy: 1e-4)
    }
}
