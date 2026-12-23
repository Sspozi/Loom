import CLoomHost
import PlatformServices
import XCTest
@testable import HostInput

final class HostCursorTests: XCTestCase {
    private final class Base: PlatformCursor {
        var calls: [String] = []
        func set(_ shape: PlatformCursorShape) { calls.append("set") }
        func push(_ shape: PlatformCursorShape) { calls.append("push") }
        func pop() { calls.append("pop") }
        func hide() { calls.append("hide") }
        func unhide() { calls.append("unhide") }
    }

    private let open = UInt32(LOOM_CURSOR_OPEN_HAND), closed = UInt32(LOOM_CURSOR_CLOSED_HAND), arrow = UInt32(LOOM_CURSOR_ARROW)

    func testAPushedCursorIsHeldUntilTheLastPop() {
        var changes: [HostCursor.Change] = []
        let cursor = HostCursor(base: Base()) { changes.append($0) }
        cursor.set(.openHand)
        cursor.push(.closedHand)
        cursor.push(.crosshair)
        cursor.pop()
        cursor.pop()
        cursor.pop()
        XCTAssertEqual(changes, [.ask(open), .hold(closed), .hold(UInt32(LOOM_CURSOR_CROSSHAIR)), .hold(closed), .release])
    }

    func testACursorSetDuringAPushReplacesThePushedOne() {
        var changes: [HostCursor.Change] = []
        let cursor = HostCursor(base: Base()) { changes.append($0) }
        cursor.push(.closedHand)
        cursor.set(.arrow)
        cursor.push(.openHand)
        cursor.pop()
        XCTAssertEqual(changes, [.hold(closed), .hold(arrow), .hold(open), .hold(arrow)])
    }

    func testHidingComesFromTheCursorUnderneath() {
        let base = Base()
        let cursor = HostCursor(base: base) { _ in XCTFail("no change") }
        cursor.hide()
        cursor.unhide()
        XCTAssertEqual(base.calls, ["hide", "unhide"])
    }

    func testFrameEdgesUseTheResizeCursorOfTheirDirection() {
        XCTAssertEqual([.topLeft, .bottomRight].map { HostCursor.kind(.frameResize($0)) }, [UInt32(LOOM_CURSOR_RESIZE_NWSE), UInt32(LOOM_CURSOR_RESIZE_NWSE)])
        XCTAssertEqual([.topRight, .bottomLeft].map { HostCursor.kind(.frameResize($0)) }, [UInt32(LOOM_CURSOR_RESIZE_NESW), UInt32(LOOM_CURSOR_RESIZE_NESW)])
        XCTAssertEqual(HostCursor.kind(.frameResize(.left)), HostCursor.kind(.resizeLeftRight))
        XCTAssertEqual(HostCursor.kind(.frameResize(.top)), HostCursor.kind(.resizeUpDown))
    }
}
