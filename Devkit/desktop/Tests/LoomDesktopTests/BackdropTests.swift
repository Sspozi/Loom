@testable import LoomDesktop
import LoomCompiler
import LoomCore
import LoomGeometry
import XCTest

final class BackdropTests: XCTestCase {
    private func backdrop(_ fields: [String: Value], dark: Bool = false) throws -> Backdrop? {
        Backdrop(.record(LoomRecord(fields)), try Palette(file: nil, name: dark ? "Night" : "Day"))
    }

    private func shot(_ modifiers: String, under content: String = "Text(\"Behind\").font(30)") throws -> Data {
        let body = "ZStack { Rect().gradient(colors: [\"#ff0000\", \"#0000ff\"], angle: 0).frame(width: 160, height: 100) \(content) Rect().frame(width: 120, height: 80)\(modifiers) }.fillWidth().fillHeight()"
        let screen = try Screen(document: LoomCompiler.compile(body), title: "", size: CGSize(width: 160, height: 100), state: [:])
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertTrue(try Desktop.run(screen, Options(["backdrop.loom", "--shot", file.path])))
        return try Data(contentsOf: file)
    }

    func testMaterialsReadTheirBlurAndTones() throws {
        let window = try XCTUnwrap(try backdrop(["material": "window"]))
        XCTAssertEqual([window.blur, window.saturation, window.brightness], [30, 2.2, 0])
        XCTAssertEqual(window.tint, Ink(0, 0, 0, 0.2))
        XCTAssertEqual(try backdrop(["material": "window", "appearance": "dark"])?.saturation, 2.4)
        XCTAssertEqual(try backdrop(["material": "window", "tint": "clear"])?.tint.a, 0)
        let light = try XCTUnwrap(try backdrop(["material": "light"]))
        XCTAssertEqual([light.tone, light.darken, light.tint], [Ink(1, 1, 1, 0.3), Ink(rgb: 0xf0f0f0), .clear])
        for other in ["glass", "unknown"] { XCTAssertNil(try backdrop(["material": .string(other)]), other) }
        let day = try Palette(file: nil, name: "Day")
        XCTAssertNil(Backdrop(.null, day))
        XCTAssertNil(Backdrop("glass", day))
    }

    func testAPlainBlurReadsItsNumbers() throws {
        let plain = try XCTUnwrap(try backdrop(["blur": .int(900), "saturation": .double(1.8), "brightness": .double(-0.1)]))
        XCTAssertEqual([plain.blur, plain.saturation, plain.brightness], [200, 1.8, -0.1])
        XCTAssertEqual(plain.tint.a, 0)
        XCTAssertEqual(try backdrop(["saturation": .int(2)])?.blur, 20)
        XCTAssertEqual(Backdrop(.int(6), try Palette(file: nil, name: "Day"))?.blur, 6)
    }

    func testAVariableBlurFadesWithTheSharedCurve() throws {
        let bottom = try XCTUnwrap(try backdrop(["material": "variableBlur", "blur": .int(3), "fade": "bottom", "edgeSize": .int(40)]))
        XCTAssertEqual(bottom.edge, 40)
        XCTAssertFalse(bottom.fadesUp)
        XCTAssertEqual(try backdrop(["material": "variableBlur", "fade": "top"])?.fadesUp, true)
        XCTAssertEqual(try backdrop(["material": "variableBlur"])?.edge, .infinity)
        XCTAssertEqual(Backdrop.levels.count, 32)
        XCTAssertEqual(Backdrop.levels.first, 1)
        XCTAssertEqual(try XCTUnwrap(Backdrop.levels.last), 0, accuracy: 1e-6)
        XCTAssertTrue(zip(Backdrop.levels, Backdrop.levels.dropFirst()).allSatisfy { $0 >= $1 })
        let middle = try XCTUnwrap(LoomVariableBlurMask.gradientStops.min { abs($0.location - 15 / 31) < abs($1.location - 15 / 31) })
        XCTAssertEqual(CGFloat(Backdrop.levels[15]), middle.alpha, accuracy: 0.02)
    }

    func testWhatIsBehindShowsThroughAndIsBlurred() throws {
        let bare = try shot(".hidden(true)")
        for look in ["blur: 6", "material: \"window\"", "material: \"ultraDark\"", "material: \"light\"", "material: \"menu\"", "material: \"variableBlur\", blur: 6, edgeSize: 30"] {
            let drawn = try shot(".backdrop(\(look))")
            XCTAssertNotEqual(drawn, bare, look)
            XCTAssertNotEqual(drawn, try shot(".backdrop(\(look))", under: "Rect().fill(\"#00ff00\").frame(width: 40, height: 40)"), look)
        }
        XCTAssertNotEqual(try shot(".backdrop(material: \"variableBlur\", blur: 6, fade: \"top\", edgeSize: 40)"), try shot(".backdrop(material: \"variableBlur\", blur: 6, fade: \"bottom\", edgeSize: 40)"))
        XCTAssertNotEqual(try shot(".backdrop(blur: 6)"), try shot(".backdrop(blur: 6).cornerRadius(30)"))
        XCTAssertNotEqual(try shot(".backdrop(blur: 6)"), try shot(".backdrop(blur: 6).opacity(0.5)"))
    }
}
