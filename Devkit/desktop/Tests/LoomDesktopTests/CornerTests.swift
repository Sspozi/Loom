@testable import LoomDesktop
import CLoomHost
import LoomCompiler
import XCTest

final class CornerTests: XCTestCase {
    private func shot(_ body: String) throws -> Data {
        let screen = try Screen(document: LoomCompiler.compile("ZStack { \(body) }.fillWidth().fillHeight().background(\"#ffffff\")"), title: "", size: CGSize(width: 120, height: 80), state: [:])
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertTrue(try Desktop.run(screen, Options(["corner.loom", "--shot", file.path])))
        return try Data(contentsOf: file)
    }

    private func clipped(_ content: String, _ radius: Int) -> String {
        "ZStack { ZStack { \(content) }.frame(width: 80, height: 40).cornerRadius(\(radius)).clip() }"
    }

    func testARoundedClipCutsEveryKindOfContent() throws {
        try XCTSkipUnless(loom_glass_supported())
        let contents = [
            "Path(\"M0 0 L80 0 L80 40 L0 40 Z\").fill(\"#2060c0\").frame(width: 80, height: 40)",
            "Rect().gradient(type: \"radial\", colors: [\"#ffff00\", \"#c03020\"]).frame(width: 80, height: 40)",
            "Rect().frame(width: 80, height: 40).border(\"#2060c0\", 6, dash: [500, 1])",
            "Text(\"🙂\").font(50).offset(x: -24)", "Text(\"M\").font(40).weight(.bold).offset(x: -28)",
            "Circle().fill(\"#2060c0\").frame(width: 20, height: 20).shadow(color: \"#000000\", radius: 14, x: 30, y: 10, opacity: 1)",
        ]
        for content in contents {
            XCTAssertNotEqual(try shot(clipped(content, 20)), try shot(clipped(content, 0)), content)
        }
    }

    func testContentAwayFromTheCornersIsDrawnAsBefore() throws {
        let inside = "Text(\"abc\").font(12)"
        XCTAssertEqual(try shot(clipped(inside, 6)), try shot(clipped(inside, 0)))
    }
}
