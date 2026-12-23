@testable import LoomDesktop
import CLoomHost
import LoomCompiler
import XCTest

final class ViewMaskTests: XCTestCase {
    private func shot(_ body: String, state: String = "", then change: ((Screen) -> Void)? = nil) throws -> Data {
        let screen = try Screen(document: LoomCompiler.compile(state + "ZStack { \(body) }.fillWidth().fillHeight().background(\"#ffffff\")"), title: "", size: CGSize(width: 120, height: 80), state: [:])
        change?(screen)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertTrue(try Desktop.run(screen, Options(["mask.loom", "--shot", file.path])))
        return try Data(contentsOf: file)
    }

    private func box(_ color: String, _ width: Int, _ height: Int) -> String { "Rect().fill(\"\(color)\").frame(width: \(width), height: \(height))" }

    private func masked(_ content: String, _ mask: String, _ modifiers: String = "") -> String {
        "ZStack { \(content) }.frame(width: 60, height: 40).mask { \(mask) }\(modifiers)"
    }

    func testAMaskCutsAStackByItsAlpha() throws {
        try XCTSkipUnless(loom_glass_supported())
        let stack = box("#ff0000", 60, 40)
        XCTAssertEqual(try shot(masked(stack, box("#00ff00", 60, 40))), try shot(stack))
        XCTAssertEqual(try shot(masked(stack, box("#000000", 20, 20))), try shot(masked(stack, "ZStack { \(box("#ffffff", 20, 20)) }")))
        XCTAssertEqual(try shot(masked(stack, "ZStack { }")), try shot("ZStack { }"))
        XCTAssertNotEqual(try shot(masked(stack, "Circle().fill(\"#000000\").frame(width: 40, height: 40)")), try shot(stack))
    }

    func testTextTurnsFadesAndMixesUnderAMask() throws {
        try XCTSkipUnless(loom_glass_supported())
        let text = "Text(\"Fade\").font(24)", fade = "Rect().gradient(colors: [\"#ffffff\", \"#ffffff00\"], start: [0, 0.5], end: [1, 0.5]).frame(width: 60, height: 40)"
        for modifiers in ["", ".rotation(30)", ".opacity(0.5)", ".cornerRadius(8).clip()"] {
            XCTAssertNotEqual(try shot(masked(text, fade, modifiers)), try shot("ZStack { \(text) }.frame(width: 60, height: 40)\(modifiers)"), modifiers)
        }
    }

    func testAMaskThatAppearsLaterIsApplied() throws {
        try XCTSkipUnless(loom_glass_supported())
        let source = "ZStack { \(box("#ff0000", 60, 40)) }.frame(width: 60, height: 40).mask { if small { \(box("#000000", 20, 20)) } else { \(box("#000000", 60, 40)) } }"
        let whole = try shot(source, state: "state small = false\n"), small = try shot(source, state: "state small = false\n") { $0.show(["small": .bool(true)]) }
        XCTAssertNotEqual(whole, small)
        XCTAssertEqual(small, try shot(source, state: "state small = true\n"))
    }

    func testAMaskThatCannotBeDrawnLeavesTheView() throws {
        let stack = box("#ff0000", 60, 40)
        XCTAssertEqual(try shot(masked(stack, "\(box("#000000", 20, 20)) Rect().fill(\"#ffffff\").frame(width: 9, height: 9).blend(\"multiply\")")), try shot(stack))
    }
}
