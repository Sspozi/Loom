import LoomCompiler
import LoomCore
import XCTest

final class PointerControlsTests: XCTestCase {
    private func runtime(_ views: String) throws -> LoomRuntime {
        let runtime = LoomRuntime(document: try LoomCompiler.compile("""
        state v = 0.5
        state name = ""
        ZStack {
            \(views)
        }
        """), trust: .app)
        _ = runtime.flush()
        return runtime
    }

    func testWhichViewsTakeThePointerAndTheWheelFromTheViewBelow() throws {
        let table: [(view: String, pointer: Bool, wheel: Bool)] = [
            ("Rect()", false, false),
            ("Rect().onHover { }", false, false),
            ("Rect().onTap { }", true, false),
            ("Rect().onPress { }", true, false),
            ("Slider(v)", false, false),
            ("Slider(value: $v)", true, false),
            ("TextField(\"Name\", text: $name).disabled(true)", true, false),
            ("ScrollView { Rect() }", true, true),
            ("List { Rect() }", true, true),
        ]
        for (view, pointer, wheel) in table {
            let runtime = try runtime(view), e = try XCTUnwrap(runtime.root.children.first, view)
            XCTAssertEqual(e.isPointerControl { $0.isInteractive }, pointer, view)
            XCTAssertEqual(e.isPointerControl(scrollOnly: true) { $0.isInteractive }, wheel, view)
        }
    }

    func testAViewIsBelowAControlThatIsFoundFirst() throws {
        let runtime = try runtime("VStack { Rect().onTap { } }\nRect().onTap { }\nRect()"), views = runtime.root.children
        guard views.count == 3, let inside = views[0].children.first else { return XCTFail("\(views.count)") }
        let below = views[0], control = views[1], plain = views[2]
        func isBelow(_ found: Element..., scrollOnly: Bool = false) -> Bool {
            below.isBelowControl(scrollOnly: scrollOnly, isInteractive: { $0.isInteractive }) { found.first(where: $0) }
        }
        XCTAssertTrue(isBelow(control, below))
        XCTAssertFalse(isBelow(control, below, scrollOnly: true))
        XCTAssertFalse(isBelow(plain, below))
        XCTAssertFalse(isBelow(inside, control))
        XCTAssertFalse(isBelow(below, control))
        XCTAssertFalse(isBelow(plain))
    }
}
