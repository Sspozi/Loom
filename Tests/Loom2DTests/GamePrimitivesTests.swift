import LoomCompiler
import LoomCore
import LoomUI
import XCTest
@testable import Loom2D

final class GamePrimitivesTests: XCTestCase {
    private func makeView(_ source: String) throws -> LoomView {
        Loom2D.install()
        let view = LoomView(document: try LoomCompiler.compile(source), frame: NSRect(x: 0, y: 0, width: 400, height: 400), trust: .app)
        view.updateNow()
        return view
    }

    func testBoxCastStopsOnSolidsAndOptionallyOnOneWayPlatforms() throws {
        let view = try makeView("""
        import p2d
        Physics(gravity: [0, 0], bounds: false, layers: ["ground", "hero"]) {
            Rect().frame(width: 300, height: 20).offset(x: 0, y: 300).body(.static, layer: "ground").id("floor")
            Rect().frame(width: 20, height: 20).offset(x: 100, y: 100).body(.kinematic, layer: "hero").id("hero")
        }.frame(width: 400, height: 400)
        """)
        let plugin = try XCTUnwrap(view.plugin(LoomPhysicsPlugin.self))
        plugin.tick(1 / 60)
        guard case let .record(hit) = plugin.query("p2d.boxCast", [.int(20), .int(30), .int(110), .int(0), .int(110), .int(390), .list([.string("ground")]), .string("hero")]) else { return XCTFail("no hit") }
        XCTAssertEqual(hit["id"], .string("floor"))
        XCTAssertEqual(hit["y"]?.asDouble ?? 0, 285, accuracy: 1.5)
        XCTAssertEqual(hit["ny"]?.asDouble ?? 0, -1, accuracy: 0.01)
        XCTAssertEqual(plugin.query("p2d.boxCast", [.int(20), .int(30), .int(350), .int(0), .int(350), .int(390)]), .null)
        guard case let .record(own) = plugin.query("p2d.boxCast", [.int(10), .int(10), .int(110), .int(0), .int(110), .int(200)]) else { return XCTFail("no hit on hero") }
        XCTAssertEqual(own["id"], .string("hero"))
        XCTAssertEqual(plugin.query("p2d.keys", []), .list([]))
    }
}
