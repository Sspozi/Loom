@testable import LoomDesktop
import CLoomHost
import LoomCompiler
import XCTest

final class OpacityTests: XCTestCase {
    private func shot(_ body: String) throws -> Data {
        let screen = try Screen(document: LoomCompiler.compile("ZStack { \(body) }.fillWidth().fillHeight().background(\"#ffffff\")"), title: "", size: CGSize(width: 120, height: 80), state: [:])
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertTrue(try Desktop.run(screen, Options(["opacity.loom", "--shot", file.path])))
        return try Data(contentsOf: file)
    }

    private func square(_ color: String, _ side: Int = 40) -> String { "Rect().fill(\"\(color)\").frame(width: \(side), height: \(side))" }

    func testACoveredChildDoesNotShowThrough() throws {
        try XCTSkipUnless(loom_glass_supported())
        let top = square("#0000ff"), covered = "\(square("#ff0000")) \(top)", same = "\(top) \(top)"
        XCTAssertEqual(try shot("ZStack { \(covered) }.opacity(0.5)"), try shot("ZStack { \(same) }.opacity(0.5)"))
        XCTAssertEqual(try shot("ZStack { \(covered) }.offset(x: 5, y: 3).opacity(0.5)"), try shot("ZStack { \(same) }.offset(x: 5, y: 3).opacity(0.5)"))
        XCTAssertEqual(try shot("ZStack { \(covered) Text(\"🙂\") }.opacity(0.5)"), try shot("ZStack { \(same) Text(\"🙂\") }.opacity(0.5)"))
        XCTAssertEqual(try shot("ZStack { ZStack { \(covered) }.opacity(0.5) \(top) }.rotation(20)"), try shot("ZStack { ZStack { \(same) }.opacity(0.5) \(top) }.rotation(20)"))
        XCTAssertNotEqual(try shot("ZStack { \(square("#ff0000")).opacity(0.5) \(top).opacity(0.5) }"), try shot("ZStack { \(covered) }.opacity(0.5)"))
    }

    func testAChildWithABlendFadesWithItsPart() throws {
        let mixed = "ZStack { \(square("#ff8000")) \(square("#808080", 20)).blend(\"multiply\") }"
        XCTAssertNotEqual(try shot(mixed + ".opacity(0.5)"), try shot("\(square("#ff8000")).opacity(0.5)"))
        XCTAssertNotEqual(try shot(mixed + ".opacity(0.5)"), try shot(mixed))
    }

    func testGlassRefusesToBeCaptured() {
        let glass = GlassRenderer()
        var sent = 0
        glass.send = { _ in
            sent += 1
            return true
        }
        let id = GlassCacheID(element: ObjectIdentifier(self), part: 0), key = GlassKey(numbers: [1], text: [])
        XCTAssertFalse(glass.capture {
            XCTAssertTrue(glass.capture {})
            XCTAssertFalse(glass.draw(id, key) { [1] })
            XCTAssertTrue(glass.capture {})
        })
        XCTAssertFalse(glass.capture { XCTAssertFalse(glass.capture { XCTAssertFalse(glass.draw(id, key) { [1] }) }) })
        XCTAssertTrue(glass.capture {})
        XCTAssertEqual(sent, 0)
        XCTAssertTrue(glass.draw(id, key) { [1] })
        XCTAssertEqual(sent, 1)
    }
}
