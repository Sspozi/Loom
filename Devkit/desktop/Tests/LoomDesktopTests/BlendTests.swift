@testable import LoomDesktop
import CLoomHost
import LoomCompiler
import XCTest

final class BlendTests: XCTestCase {
    private func shot(_ body: String) throws -> Data {
        let screen = try Screen(document: LoomCompiler.compile(body), title: "", size: CGSize(width: 60, height: 40), state: [:])
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertTrue(try Desktop.run(screen, Options(["blend.loom", "--shot", file.path])))
        return try Data(contentsOf: file)
    }

    private func over(_ base: String, _ top: String) -> String {
        "ZStack { Rect().fill(\"\(base)\").frame(width: 60, height: 40)\n\(top) }.frame(width: 60, height: 40)"
    }

    func testNamesOfCoreAnimationMixInDisplayColors() {
        XCTAssertEqual(Blend("multiply")?.linear, true)
        XCTAssertEqual(Blend("multiplyBlendMode")?.linear, false)
        XCTAssertEqual(Blend("multiply")?.mode, Blend("multiplyBlendMode")?.mode)
        XCTAssertEqual(Blend("plusL"), Blend("linearDodgeBlendMode"))
        XCTAssertEqual(Blend("plusD"), Blend("linearBurnBlendMode"))
        for name in ["", "normal", "sourceOver", "plusLBlendMode", "BlendMode"] { XCTAssertNil(Blend(name), name) }
    }

    func testAViewIsMixedWithWhatIsBehindIt() throws {
        let half = "Rect().fill(\"#ff0000\").frame(width: 30, height: 20)"
        let expected = try shot(over("#0000ff", "Rect().fill(\"#ff00ff\").frame(width: 30, height: 20)"))
        XCTAssertEqual(try shot(over("#0000ff", half + ".blend(\"plusL\")")), expected)
        XCTAssertEqual(try shot(over("#0000ff", half + ".blend(\"screen\")")), expected)
        XCTAssertNotEqual(try shot(over("#0000ff", half)), expected)
        XCTAssertEqual(try shot(over("#0000ff", half + ".blend(\"normal\")")), try shot(over("#0000ff", half)))
    }

    func testAViewIsMixedWithItsContent() throws {
        try XCTSkipUnless(loom_glass_supported())
        let views = ["Text(\"Mix\").font(20).color(\"#ff0000\")", "Path(\"M0 0 L30 0 L15 20 Z\").fill(\"#ff0000\").frame(width: 30, height: 20)",
                     "ZStack { Circle().fill(\"#ff0000\").frame(width: 20, height: 20) }.frame(width: 30, height: 20)"]
        for view in views {
            let mixed = try shot(over("#0000ff", view + ".blend(\"plusL\")")), solid = view.replacingOccurrences(of: "#ff0000", with: "#ff00ff")
            XCTAssertNotEqual(mixed, try shot(over("#0000ff", view)), view)
            if !view.hasPrefix("Text") { XCTAssertEqual(mixed, try shot(over("#0000ff", solid + ".blend(\"plusL\")")), view) }
            XCTAssertNotEqual(mixed, try shot(over("#0000ff", view + ".opacity(0.5).blend(\"plusL\")")), view)
        }
    }

    func testAViewWithAnotherBlendInsideMixesOnlyItsFill() throws {
        let child = "Rect().fill(\"#00ff00\").frame(width: 10, height: 10) Circle().fill(\"#00ff00\").frame(width: 4, height: 4).blend(\"multiply\")"
        let mixed = "ZStack { \(child) }.frame(width: 30, height: 20).background(\"#ff0000\").blend(\"plusL\")"
        let plain = "ZStack { \(child) }.frame(width: 30, height: 20).background(\"#ff00ff\")"
        XCTAssertEqual(try shot(over("#0000ff", mixed)), try shot(over("#0000ff", plain)))
    }

    func testACutoutLeavesAHoleOfItsShape() throws {
        let empty = try shot(over("#0000ff", ""))
        for name in ["destinationOut", "sourceOut"] {
            func cut(_ color: String, _ blend: String) throws -> Data { try shot(over("#0000ff", "Circle().fill(\"\(color)\").frame(width: 20, height: 20)\(blend)")) }
            let hole = try cut("#ff0000", ".blend(\"\(name)\")")
            let dynamic = "state effect = \"\(name)\"\n" + over("#0000ff", "Circle().fill(\"#ff0000\").frame(width: 20, height: 20).blend(effect)")
            XCTAssertEqual(try shot(dynamic), hole, name)
            XCTAssertNotEqual(hole, empty, name)
            XCTAssertEqual(hole, try cut("#00ff00", ".blend(\"\(name)\")"), name)
            XCTAssertNotEqual(hole, try cut("#ff0000", ""), name)
        }
    }

    func testAMixedViewIsCutByTheCornersOfItsParent() throws {
        func rows(_ heights: [Int], _ blend: String) -> String {
            let rows = heights.map { "Rect().fill(\"#ff0000\").frame(width: 40, height: \($0))\(blend)" }.joined(separator: "\n")
            return over("#0000ff", "VStack(spacing: 0) { \(rows) }.frame(width: 40, height: 30).cornerRadius(15).clip()")
        }
        let whole = try shot(over("#0000ff", "Rect().fill(\"#ff0000\").frame(width: 40, height: 30).cornerRadius(15).blend(\"plusL\")"))
        for heights in [[30], [12, 18]] { XCTAssertEqual(try shot(rows(heights, ".blend(\"plusL\")")), whole, "\(heights)") }
        XCTAssertNotEqual(try shot(rows([30], "")), whole)
    }

    func testAGradientIsMixed() throws {
        let gradient = "Rect().frame(width: 60, height: 40).gradient(colors: [\"#000000\", \"#ff0000\"], angle: 90)"
        let mixed = try shot(over("#0000ff", gradient + ".blend(\"plusL\")"))
        XCTAssertNotEqual(mixed, try shot(over("#0000ff", gradient)))
        XCTAssertNotEqual(mixed, try shot(over("#0000ff", "")))
    }
}
