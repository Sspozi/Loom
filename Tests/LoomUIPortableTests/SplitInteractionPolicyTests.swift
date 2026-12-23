import XCTest
@testable import LoomUI

final class SplitInteractionPolicyTests: XCTestCase {
    private typealias Policy = SplitInteractionPolicy

    func testTransitionOrder() {
        var events = [String]()
        func next() -> LoomSplitState { events.append("next"); return .dual }
        func change(_ minimize: Bool) {
            Policy.transition(minimize: minimize, prepare: { events.append("prepare \($0)") }, next: next(), current: .dual,
                              notice: { events.append("notice \($0)") }, setState: { events.append("state \($0)") })
        }
        change(false)
        XCTAssertEqual(events, ["prepare false", "next", "notice true", "state dual"])
        events = []
        change(true)
        XCTAssertEqual(events, ["prepare true", "state minimisize", "notice true"])
    }

    func testSlide() {
        var calls = 0
        func reduced() -> Bool { calls += 1; return true }
        XCTAssertFalse(Policy.slides(animated: false, visible: true, resizing: false, reduced: reduced()))
        XCTAssertFalse(Policy.slides(animated: true, visible: false, resizing: false, reduced: reduced()))
        XCTAssertFalse(Policy.slides(animated: true, visible: true, resizing: true, reduced: reduced()))
        XCTAssertEqual(calls, 0)
        XCTAssertFalse(Policy.slides(animated: true, visible: true, resizing: false, reduced: reduced()))
        XCTAssertEqual(calls, 1)
        XCTAssertTrue(Policy.slides(animated: true, visible: true, resizing: false, reduced: false))
        let p = CGPoint(x: 10, y: 7)
        XCTAssertNil(Policy.previous(single: true, origin: p, presentation: nil, oldLeading: 2, leading: 2, position: p))
        XCTAssertEqual(Policy.previous(single: true, origin: p, presentation: .zero, oldLeading: 8, leading: 2, position: p), CGPoint(x: 6, y: 7))
    }

    func testSidebarAndResizeCursor() {
        let p = CGPoint(x: 5, y: 3)
        XCTAssertEqual(Policy.sidebar(p, right: true, maxX: 90, fixed: 20, accessory: 4), CGPoint(x: 101, y: 3))
        XCTAssertEqual(Policy.sidebar(p, right: false, maxX: 90, fixed: 20, accessory: 4), p)
        var cursors = 0
        func custom() -> String? { cursors += 1; return "custom" }
        XCTAssertEqual(Policy.resize(custom: custom(), minimized: true, right: true, leftCursor: "L", rightCursor: "R"), "custom")
        XCTAssertEqual(cursors, 1)
        XCTAssertEqual(Policy.resize(custom: nil, minimized: true, right: true, leftCursor: "L", rightCursor: "R"), "L")
        XCTAssertEqual(Policy.resize(custom: nil, minimized: false, right: true, leftCursor: "L", rightCursor: "R"), "R")
    }

    func testTrailing() {
        var events = [String]()
        func visible() -> Bool { events.append("visible"); return true }
        func change(_ target: CGFloat, resizing: Bool) -> Bool? {
            Policy.trailing(target: target, requested: true, resizing: resizing, clear: { events.append("clear") },
                            current: 0, setTarget: { _ in events.append("set") }, visible: visible())
        }
        XCTAssertNil(change(0, resizing: false))
        XCTAssertEqual(events, ["clear"])
        XCTAssertEqual(change(2, resizing: true), false)
        XCTAssertEqual(change(2, resizing: false), true)
        XCTAssertEqual(events, ["clear", "clear", "set", "clear", "set", "visible"])
        var scheduled = 0
        XCTAssertNil(Policy.apply(inLayout: true, needsLayout: true, pane: 1) { scheduled += 1 })
        XCTAssertNil(Policy.apply(inLayout: false, needsLayout: true, pane: 1) { scheduled += 1 })
        XCTAssertEqual(Policy.apply(inLayout: false, needsLayout: false, pane: 1) { scheduled += 1 }, 1)
        XCTAssertEqual(scheduled, 1)
    }

    func testVisibility() {
        var calls = 0
        func window(_ present: Bool) -> Int? { calls += 1; return present ? 1 : nil }
        func visible(_ clock: Bool, _ present: Bool, _ assumed: Bool) -> Bool {
            Policy.visible(clock: clock, window: window(present), assumed: assumed, showing: { _ in false },
                           minimized: { _ in false }, hidden: false, empty: false)
        }
        XCTAssertTrue(visible(true, false, false))
        XCTAssertEqual(calls, 0)
        XCTAssertFalse(visible(false, false, true))
        XCTAssertTrue(visible(false, true, true))
        XCTAssertFalse(visible(false, true, false))
        XCTAssertEqual(calls, 3)
    }
}
