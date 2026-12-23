import LoomCompiler
import LoomCore
import XCTest

final class ToggleChoiceTests: XCTestCase {
    private func open(_ toggle: String) throws -> LoomRuntime {
        let runtime = LoomRuntime(document: try LoomCompiler.compile("state on = false\nstate busy = false\n\(toggle)"))
        _ = runtime.flush()
        XCTAssertEqual(runtime.root.kind, .toggle)
        return runtime
    }

    func testAChoiceLastsUntilTheSwitchIsRenderedAgain() throws {
        let runtime = try open("Toggle(value: on).tint(busy ? .red : .green)")
        for (name, value) in [("busy", true), ("on", true)] {
            var choice = LoomToggleChoice(runtime.root, side: true)
            XCTAssertTrue(choice.outlivesRender())
            _ = runtime.flush()
            XCTAssertTrue(choice.outlivesRender(), "nothing was rendered")
            runtime.set(name, .bool(value))
            _ = runtime.flush()
            XCTAssertFalse(choice.outlivesRender(), name)
        }
    }

    func testAChoiceThatIsAlreadyRenderedEndsAtOnce() throws {
        let runtime = try open("Toggle(value: on).tint(busy ? .red : .green)")
        var same = LoomToggleChoice(runtime.root, side: false)
        XCTAssertFalse(same.outlivesRender())
        var answered = LoomToggleChoice(runtime.root, side: true)
        runtime.set("on", .bool(true))
        _ = runtime.flush()
        XCTAssertFalse(answered.outlivesRender())
        var late = LoomToggleChoice(runtime.root, side: false)
        runtime.set("busy", .bool(true))
        _ = runtime.flush()
        XCTAssertTrue(late.outlivesRender(), "the press itself may change another property of the switch")
    }

    func testAControlledOrDisabledSwitchKeepsNoChoice() throws {
        let plain = try open("Toggle(value: on)"), off = try open("Toggle(value: on).disabled(true)"), controlled = try open("Toggle(value: on).controlled()")
        XCTAssertTrue(LoomToggleChoice.isKept(by: plain.root, in: plain.root))
        XCTAssertFalse(LoomToggleChoice.isKept(by: plain.root, in: off.root))
        XCTAssertFalse(LoomToggleChoice.isKept(by: off.root, in: plain.root))
        XCTAssertFalse(LoomToggleChoice.isKept(by: controlled.root, in: plain.root))
    }
}
