import Foundation
import LoomCompiler
import LoomCore
import XCTest

final class FocusedControlKeyTests: XCTestCase {
    private final class Measurer: TextMeasurer {
        func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize { .zero }
        func imageSize(_ element: Element) -> CGSize { .zero }
    }

    private func control(_ source: String, rightToLeft: Bool = false) throws -> Element {
        let runtime = LoomRuntime(document: try LoomCompiler.compile("state level = 0.5\nVStack { \(source) }"), trust: .app)
        _ = runtime.flush()
        let engine = LayoutEngine(measurer: Measurer())
        engine.rightToLeft = rightToLeft
        engine.layout(runtime.root, in: CGSize(width: 100, height: 100))
        return try XCTUnwrap(runtime.root.children.first)
    }

    func testHostReturnNamesActivateAndEscapeClears() throws {
        let button = try control("Button(\"Save\") { }")
        for name in ["space", "return", "enter"] {
            XCTAssertEqual(LoomFocusedControlKey.action(for: name, on: button), .activate)
        }
        XCTAssertEqual(LoomFocusedControlKey.action(for: "escape", on: button), .clear)
        for name in ["tab", "left", "up", "home"] {
            XCTAssertNil(LoomFocusedControlKey.action(for: name, on: button))
        }
    }

    func testHorizontalSliderKeysFollowTheDirectionOfTheControl() throws {
        for source in ["Slider(value: $level)", "StepSlider(value: 1, steps: [\"S\", \"L\"])"] {
            let control = try control(source)
            XCTAssertEqual(LoomFocusedControlKey.action(for: "left", on: control), .adjust(-1))
            XCTAssertEqual(LoomFocusedControlKey.action(for: "right", on: control), .adjust(1))
            let flipped = try self.control(source, rightToLeft: true)
            XCTAssertEqual(LoomFocusedControlKey.action(for: "left", on: flipped), .adjust(1))
            XCTAssertEqual(LoomFocusedControlKey.action(for: "right", on: flipped), .adjust(-1))
        }
    }

    func testOnlyVerticalSlidersClaimUpAndDown() throws {
        let horizontal = try control("Slider(value: $level)")
        let vertical = try control("Slider(value: $level).vertical().flipsForRightToLeft()", rightToLeft: true)
        let step = try control("StepSlider(value: 1, steps: [\"S\", \"L\"])")
        XCTAssertNil(LoomFocusedControlKey.action(for: "up", on: horizontal))
        XCTAssertEqual(LoomFocusedControlKey.action(for: "up", on: vertical), .adjust(1))
        XCTAssertEqual(LoomFocusedControlKey.action(for: "down", on: vertical), .adjust(-1))
        XCTAssertNil(LoomFocusedControlKey.action(for: "up", on: step))
    }
}
