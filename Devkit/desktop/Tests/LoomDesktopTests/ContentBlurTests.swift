@testable import LoomDesktop
import LoomCompiler
import XCTest

final class ContentBlurTests: XCTestCase {
    private func shot(_ body: String) throws -> Data {
        let screen = try Screen(document: LoomCompiler.compile("ZStack { \(body) }.fillWidth().fillHeight()"), title: "", size: CGSize(width: 160, height: 100), state: [:])
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertTrue(try Desktop.run(screen, Options(["blur.loom", "--shot", file.path])))
        return try Data(contentsOf: file)
    }

    func testEveryKindOfContentIsBlurred() throws {
        let views = [
            "Text(\"Hidden\").font(24)", "Text(\"Hidden\").underline().color(\"red\")", "Rect().fill(\"red\").frame(width: 60, height: 40).cornerRadius(8)", "Circle().fill(\"red\").frame(width: 40, height: 40)",
            "Rect().gradient(colors: [\"red\", \"blue\"]).frame(width: 60, height: 40)", "Path(\"M0 0 L60 0 L30 50 Z\").fill(\"red\").frame(width: 60, height: 50)",
            "Path(\"M4 25 L60 20\").fill(\"clear\").border(\"red\", width: 5).frame(width: 64, height: 50)",
            "Text(spans: [[\"text\": \"Name\", \"background\": \"red\", \"color\": \"clear\", \"pill\": true]])",
            "HStack { Circle().fill(\"red\").frame(width: 20, height: 20) Text(\"Name\") }.background(\"card\")",
        ]
        for view in views {
            let sharp = try shot(view), soft = try shot(view + ".blur(4)")
            XCTAssertNotEqual(sharp, soft, view)
            XCTAssertNotEqual(soft, try shot(view + ".blur(2)"), view)
            XCTAssertEqual(sharp, try shot(view + ".blur(0)"), view)
        }
    }

    func testABlurKeepsTheOpacityAndDrawsWhatItCannotBlur() throws {
        let square = "Rect().fill(\"red\").frame(width: 60, height: 40)"
        XCTAssertNotEqual(try shot(square + ".blur(4)"), try shot(square + ".blur(4).opacity(0.5)"))
        let mixed = "ZStack { \(square).blend(\"multiply\") }"
        if GlassSetting.supported() {
            XCTAssertEqual(try shot(mixed), try shot(mixed + ".blur(4)"))
        } else {
            let plain = "ZStack { \(square) }"
            XCTAssertEqual(try shot(mixed), try shot(plain))
            XCTAssertEqual(try shot(mixed + ".blur(4)"), try shot(plain + ".blur(4)"))
            XCTAssertNotEqual(try shot(mixed), try shot(mixed + ".blur(4)"))
        }
        let shadowed = "ZStack { \(square).shadow(radius: 6) }"
        XCTAssertNotEqual(try shot(shadowed), try shot(shadowed + ".blur(4)"))
    }
}
