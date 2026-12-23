@testable import LoomDesktop
import LoomCompiler
import XCTest

final class ContentShadowTests: XCTestCase {
    private func shot(_ body: String) throws -> Data {
        let screen = try Screen(document: LoomCompiler.compile("ZStack { \(body) }.fillWidth().fillHeight().background(\"#ffffff\")"), title: "", size: CGSize(width: 120, height: 80), state: [:])
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertTrue(try Desktop.run(screen, Options(["shadow.loom", "--shot", file.path])))
        return try Data(contentsOf: file)
    }

    private func shadow(_ path: String = "", opacity: Double = 1) -> String { ".shadow(color: \"#000000\", radius: 3, x: 0, y: 4, opacity: \(opacity)\(path))" }

    func testAShadowFollowsTheContentOnlyWhereAsked() throws {
        for view in ["Text(\"Glow\").font(24)", "ZStack { Circle().fill(\"red\").frame(width: 20, height: 20) }.frame(width: 60, height: 40)"] {
            let plain = try shot(view), box = try shot(view + shadow()), content = try shot(view + shadow(", path: false"))
            XCTAssertEqual(Set([plain, box, content]).count, 3, view)
            XCTAssertEqual(box, try shot(view + shadow(", path: true")), view)
            XCTAssertEqual(plain, try shot(view + shadow(", path: false", opacity: 0)), view)
        }
    }

    func testAPathCastsItsOwnShape() throws {
        let path = "Path(\"M0 40 L30 0 L60 40 Z\").fill(\"#ff9500\").frame(width: 60, height: 40)"
        XCTAssertEqual(try shot(path + shadow()), try shot(path + shadow(", path: false")))
        XCTAssertNotEqual(try shot(path + shadow()), try shot(path))
        XCTAssertNotEqual(try shot(path + shadow()), try shot("ZStack { Rect().frame(width: 60, height: 40)\(shadow()) \(path) }"))
    }

    func testAnEmptyViewCastsNothing() throws {
        let empty = "ZStack { }.frame(width: 60, height: 40)"
        XCTAssertEqual(try shot(empty + shadow(", path: false")), try shot(empty))
    }
}
