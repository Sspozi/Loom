@testable import LoomDesktop
import LoomCompiler
import LoomCore
import XCTest

final class SliderTests: XCTestCase {
    private func shot(_ parts: String) throws -> Data {
        let body = "ZStack(alignment: .topLeading) { \(parts) }.frame(width: 120, height: 20).margin(10)"
        let screen = try Screen(document: LoomCompiler.compile(body), title: "", size: CGSize(width: 140, height: 40), state: [:])
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertTrue(try Desktop.run(screen, Options(["slider.loom", "--shot", file.path])))
        return try Data(contentsOf: file)
    }

    private func track(_ color: String, width: Int) -> String { "Rect().background(\(color)).cornerRadius(2).frame(width: \(width), height: 4).offset(x: 0, y: 8)" }

    func testAPlainSliderHasARoundKnobAsTallAsTheView() throws {
        let knob = "Circle().background(\"#ffffff\").frame(width: 20, height: 20).shadow(color: \"#000000\", opacity: 0.25, radius: 2, x: 0, y: 1).offset(x: 50, y: 0)"
        let drawn = try shot("\(track(".blue", width: 120)); \(track(".red", width: 60)); \(knob)")
        XCTAssertEqual(try shot("Slider(0.5).tint(.red).background(.blue).frame(width: 120, height: 20)"), drawn)
        XCTAssertEqual(try shot("Slider(0.5).foreground(.red).background(.blue).frame(width: 120, height: 20)"), drawn)
        XCTAssertNotEqual(try shot("Slider(0.6).tint(.red).background(.blue).frame(width: 120, height: 20)"), drawn)
    }

    func testATrackSliderHasAFlatKnobWithARing() throws {
        let knob = "Circle().background(.black).frame(width: 20, height: 20).offset(x: 50, y: 0); Circle().background(.green).frame(width: 18, height: 18).offset(x: 51, y: 1)"
        let slider = "Slider(0.5, lineWidth: 4).tint(.red).background(.blue).foreground(.green).borderColor(.black).frame(width: 120, height: 20)"
        XCTAssertEqual(try shot(slider), try shot("\(track(".blue", width: 120)); \(track(".red", width: 60)); \(knob)"))
    }

    func testAClickOnAPaddedSliderFollowsItsTrack() throws {
        for (option, track) in [("", 200.0), (", knob: 20", 180), (", lineWidth: 3", 200)] {
            for rtl in [false, true] {
                let (padding, inset) = rtl ? ("h: 25", 25.0) : ("leading: 40, trailing: 10", 40.0)
                let source = "state v = 50.0\nSlider(value: $v, min: 0, max: 100\(option)).padding(\(padding)).frame(width: 250, height: 22)"
                let screen = try Screen(document: LoomCompiler.compile(source), title: "", size: CGSize(width: 250, height: 22), state: [:], rightToLeft: rtl)
                screen.frame(CGSize(width: 250, height: 22), scale: 1, time: 0)
                let start = inset + (200 - track) / 2 + track / 4, point = CGPoint(x: rtl ? 250 - start : start, y: 11)
                screen.down(point, button: 0, clicks: 1, modifiers: 0)
                screen.up(point, button: 0, clicks: 1, modifiers: 0)
                var value = -1.0
                screen.change(0) { value = $0.value(of: "v")?.asDouble ?? -1 }
                XCTAssertEqual(value, 25, accuracy: 0.5, "\(option) rtl \(rtl)")
            }
        }
    }
}
