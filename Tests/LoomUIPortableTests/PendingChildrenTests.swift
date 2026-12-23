@testable import LoomCore
@testable import LoomUI
import XCTest

final class PendingChildrenTests: XCTestCase {
    private final class Control {}

    private func element() -> Element { Element(node: 0, kind: .media, scope: .empty) }

    func testAHeldControlIsTakenOnce() {
        var children = LoomPendingChildren<Control>()
        let shown = element(), other = element(), control = Control()
        XCTAssertNil(children.control(for: shown))
        children.hold(control, for: shown)
        XCTAssertTrue(children.control(for: shown) === control)
        XCTAssertNil(children.take(for: other))
        XCTAssertTrue(children.take(for: shown) === control)
        XCTAssertNil(children.take(for: shown))
        XCTAssertEqual(children.count, 0)
    }

    func testControlsOfGoneElementsAreLetGo() {
        var children = LoomPendingChildren<Control>()
        weak var left: Control?
        do {
            let gone = element(), control = Control()
            left = control
            children.hold(control, for: gone)
        }
        XCTAssertNotNil(left)
        let kept = element()
        children.hold(Control(), for: kept)
        XCTAssertNil(left)
        XCTAssertEqual(children.count, 1)
        XCTAssertNotNil(children.control(for: kept))
    }
}
