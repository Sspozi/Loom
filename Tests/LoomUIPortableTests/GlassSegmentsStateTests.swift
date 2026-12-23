import XCTest
import LoomCore
@testable import LoomUI

final class GlassSegmentsStateTests: XCTestCase {
    private func state(width: CGFloat = 306, labels: [CGFloat] = [40, 40, 40], change: (inout LoomSegmentsLayout) -> Void = { _ in }) -> LoomSegmentsState {
        var state = LoomSegmentsState()
        state.layout.bounds = CGRect(x: 0, y: 0, width: width, height: 40)
        state.layout.labelSizes = labels.map { CGSize(width: $0, height: 16) }
        change(&state.layout)
        return state
    }

    private var compactStyle: LoomCompactSegmentStyle {
        LoomCompactSegmentStyle(height: 28, fontSize: 12, minimumSlotWidth: 50, titleInset: 5, selectionInset: 2, springDuration: 0.2,
                                track: .token("a"), selection: .token("b"), inactiveText: .token("c"))
    }

    func testATallControlKeepsItsHeightUnlessItFillsTheFrame() {
        for (fills, height) in [(false, 34), (true, 94)] as [(Bool, CGFloat)] {
            let tall = state {
                $0.bounds.size.height = 100
                $0.fillsHeight = fills
            }
            XCTAssertEqual(tall.slots.map(\.height), [height, height, height])
        }
    }

    func testFirstSelectionIsPlacedAndLaterOnesSpring() {
        var state = state()
        XCTAssertEqual(state.apply(index: 0, position: nil, count: 3, resets: false), .selection(0, animated: false))
        XCTAssertEqual(state.apply(index: 2, position: nil, count: 3, resets: false), .selection(2, animated: true))
        XCTAssertEqual(state.apply(index: 2, position: nil, count: 3, resets: false), .layout(.immediate))
        XCTAssertEqual(state.apply(index: nil, position: nil, count: 3, resets: false), .layout(.immediate))
        XCTAssertEqual(state.selectedIndex, 2)
    }

    func testPagerPositionMovesThePillBetweenSlots() {
        var state = state()
        _ = state.apply(index: 0, position: 0, count: 3, resets: false)
        XCTAssertEqual(state.apply(index: 0, position: 0.4, count: 3, resets: false), .selection(0.4, animated: false))
        XCTAssertEqual(state.apply(index: 0, position: 0.4, count: 3, resets: false), .layout(.immediate))
        XCTAssertEqual(state.apply(index: 1, position: 9, count: 3, resets: false), .selection(2, animated: false))
        XCTAssertEqual(state.apply(index: 1, position: 1, count: 3, resets: false), .selection(1, animated: true))
    }

    func testSlotsMirrorForRightToLeft() {
        let plain = state(), mirrored = state { $0.elementRightToLeft = true }
        XCTAssertEqual(plain.slots.map(\.minX), [3, 103, 203])
        XCTAssertEqual(mirrored.slots.map(\.minX), [203, 103, 3])
        XCTAssertEqual(mirrored.layout.textFrame(size: CGSize(width: 30, height: 10), label: CGSize(width: 50, height: 18), scale: 2),
                       CGRect(x: 20, y: 4, width: 30, height: 10))
        XCTAssertEqual(mirrored.layout.iconFrame(at: 0, textWidth: 30, label: CGSize(width: 50, height: 18), scale: 2),
                       CGRect(x: 0, y: 0, width: 18, height: 18))
        XCTAssertEqual(plain.layout.iconFrame(at: 0, textWidth: 30, label: CGSize(width: 50, height: 18), scale: 2).minX, 32)
    }

    func testLabelsSitOnWholePixels() {
        let layout = state().layout
        let slot = CGRect(x: 3, y: 3, width: 100, height: 34)
        XCTAssertEqual(layout.labelFrame(size: CGSize(width: 40.7, height: 16), slot: slot, scale: 2).minX, 32.5)
        XCTAssertEqual(layout.labelFrame(size: CGSize(width: 40.7, height: 16), slot: slot, scale: 0).minX, 32)
    }

    func testPressDragAndReleasePickTheNearestSegment() {
        var state = state()
        _ = state.apply(index: 0, position: nil, count: 3, resets: false)
        XCTAssertTrue(state.press(at: CGPoint(x: 20, y: 20)))
        XCTAssertEqual(state.lift(permitted: true), .selection(0, animated: true))
        XCTAssertTrue(state.lifted)
        XCTAssertEqual(state.drag(to: CGPoint(x: 21, y: 20)), .none)
        XCTAssertEqual(state.drag(to: CGPoint(x: 170, y: 20)), .selection(1.5, animated: false))
        let (pick, change) = state.release(at: CGPoint(x: 170, y: 20))
        XCTAssertEqual(pick, LoomSegmentsState.Pick(index: 2, changed: true))
        XCTAssertEqual(change, .selection(2, animated: true))
        XCTAssertFalse(state.lifted)
        XCTAssertFalse(state.isTracking)
    }

    func testPressWithoutALensKeepsTheSelectedSegmentStill() {
        var state = state()
        _ = state.apply(index: 1, position: nil, count: 3, resets: false)
        XCTAssertTrue(state.press(at: CGPoint(x: 150, y: 20)))
        XCTAssertEqual(state.lift(permitted: false), .none)
        XCTAssertEqual(state.release(at: CGPoint(x: 150, y: 20)).pick, LoomSegmentsState.Pick(index: 1, changed: false))
    }

    func testReleaseOutsideReturnsToTheSelection() {
        var state = state()
        _ = state.apply(index: 0, position: nil, count: 3, resets: false)
        _ = state.press(at: CGPoint(x: 250, y: 20))
        let (pick, change) = state.release(at: CGPoint(x: 250, y: 90))
        XCTAssertNil(pick)
        XCTAssertEqual(change, .selection(0, animated: true))

        var empty = self.state()
        _ = empty.press(at: CGPoint(x: 250, y: 20))
        XCTAssertEqual(empty.release(at: CGPoint(x: 250, y: 90)).change, .layout(.immediate))
        XCTAssertNil(empty.position)
    }

    func testARequestedEmptySelectionHidesThePill() {
        var state = state()
        _ = state.apply(index: 1, position: nil, count: 3, resets: false)
        _ = state.apply(index: nil, position: nil, count: 3, resets: false)
        XCTAssertEqual(state.selectedIndex, 1)
        XCTAssertEqual(state.apply(index: nil, position: nil, count: 3, resets: false, clears: true), .layout(.immediate))
        XCTAssertNil(state.selectedIndex)
        XCTAssertNil(state.position)
        _ = state.press(at: CGPoint(x: 20, y: 20))
        XCTAssertEqual(state.release(at: CGPoint(x: 20, y: 20)).pick, LoomSegmentsState.Pick(index: 0, changed: true))
    }

    func testWideStripScrollsInsteadOfMovingThePill() {
        var state = state(width: 150, labels: [60, 60, 60])
        let maximum = state.layout.maximumScrollOffset
        XCTAssertEqual(maximum, 132)
        _ = state.apply(index: 0, position: nil, count: 3, resets: false)
        _ = state.press(at: CGPoint(x: 100, y: 20))
        XCTAssertEqual(state.lift(permitted: true), .none)
        XCTAssertFalse(state.lifted)
        XCTAssertEqual(state.drag(to: CGPoint(x: 60, y: 20)), .layout(.immediate))
        XCTAssertEqual(state.scrollOffset, 40)
        XCTAssertEqual(state.drag(to: CGPoint(x: -500, y: 20)), .layout(.immediate))
        XCTAssertEqual(state.scrollOffset, maximum)
        XCTAssertNil(state.release(at: CGPoint(x: -500, y: 20)).pick)
        XCTAssertEqual(state.selectedIndex, 0)
    }

    func testWheelNeedsRoomAndAHorizontalDirection() {
        var fitting = state()
        XCTAssertNil(fitting.wheel(deltaX: -10, deltaY: 0, shift: false))
        var state = state(width: 150, labels: [60, 60, 60])
        XCTAssertNil(state.wheel(deltaX: -4, deltaY: 9, shift: false))
        XCTAssertEqual(state.wheel(deltaX: -10, deltaY: 0, shift: false), .layout(.immediate))
        XCTAssertEqual(state.wheel(deltaX: 0, deltaY: -10, shift: true), .layout(.immediate))
        XCTAssertEqual(state.scrollOffset, 20)
        XCTAssertEqual(state.wheel(deltaX: 50, deltaY: 0, shift: false), .layout(.immediate))
        XCTAssertEqual(state.wheel(deltaX: 50, deltaY: 0, shift: false), LoomSegmentsState.Change.none)
        state.layout.elementRightToLeft = true
        _ = state.wheel(deltaX: 10, deltaY: 0, shift: false)
        XCTAssertEqual(state.scrollOffset, 10)
    }

    func testSelectionIsRevealedAndKeptAfterAResize() {
        var state = state(width: 150, labels: [60, 60, 60])
        _ = state.apply(index: 2, position: nil, count: 3, resets: false)
        XCTAssertEqual(state.scrollOffset, 132)
        _ = state.fitViewport()
        state.layout.bounds.size.width = 120
        XCTAssertEqual(state.fitViewport(), 162)
        XCTAssertEqual(state.scrollOffset, 162)
        state.layout.bounds.size.width = 400
        XCTAssertEqual(state.fitViewport(), 0)
        XCTAssertEqual(state.scrollOffset, 0)
    }

    func testCompactDragOutsideReturnsAndComesBack() {
        var state = state(width: 150) { $0.compact = true; $0.compactStyle = self.compactStyle }
        XCTAssertEqual(state.slots.map(\.width), [50, 50, 50])
        XCTAssertFalse(state.press(at: CGPoint(x: 151, y: 10)))
        _ = state.apply(index: 0, position: nil, count: 3, resets: false)
        _ = state.press(at: CGPoint(x: 75, y: 10))
        XCTAssertEqual(state.drag(to: CGPoint(x: 75, y: 100)), .selection(0, animated: true))
        XCTAssertEqual(state.drag(to: CGPoint(x: 75, y: 101)), .none)
        XCTAssertEqual(state.drag(to: CGPoint(x: 100, y: 10)), .selection(1.5, animated: false))
        XCTAssertEqual(state.release(at: CGPoint(x: 100, y: 100)).change, .selection(0, animated: true))
    }

    func testCompactMotionRespectsReduceMotion() {
        var state = state(width: 150) { $0.compact = true; $0.compactStyle = self.compactStyle }
        XCTAssertEqual(state.select(1, animated: true, now: 5, reduceMotion: true),
                       LoomSegmentsState.Movement(transition: .immediate, fadesLabels: false))
        XCTAssertFalse(state.keepsSettling(now: 5))
        XCTAssertEqual(state.select(1, animated: true, now: 5, reduceMotion: false),
                       LoomSegmentsState.Movement(transition: .spring(0.2), fadesLabels: true))
        XCTAssertTrue(state.keepsSettling(now: 5.1))
        XCTAssertFalse(state.keepsSettling(now: 5.3))
        _ = state.press(at: CGPoint(x: 25, y: 10))
        _ = state.drag(to: CGPoint(x: 60, y: 10))
        XCTAssertEqual(state.select(0.7, animated: false, now: 5.1, reduceMotion: false).transition, .easeOut(0.1))
        XCTAssertEqual(state.select(0.7, animated: false, now: 5.3, reduceMotion: false).transition, .immediate)
        var regular = self.state()
        XCTAssertEqual(regular.select(1, animated: true, now: 5, reduceMotion: true).transition, .spring(0.4))
    }

    func testOnlyCompactLabelsAreHighlighted() throws {
        var regular = state()
        _ = regular.select(1, animated: false, now: 0, reduceMotion: false)
        XCTAssertNil(regular.highlight())
        var state = state(width: 150) { $0.compactStyle = self.compactStyle }
        _ = state.select(0.6, animated: false, now: 0, reduceMotion: false)
        let first = try XCTUnwrap(state.highlight())
        XCTAssertNil(first.previous)
        XCTAssertEqual(first.current, 1)
        XCTAssertNil(state.highlight())
        _ = state.select(0.4, animated: false, now: 0, reduceMotion: false)
        let second = try XCTUnwrap(state.highlight())
        XCTAssertEqual(second.previous, 1)
        XCTAssertEqual(second.current, 0)
    }

    func testOverlappingItemsLeaveTheSelectionToTheDocument() {
        var state = state { $0.overlapping = true }
        XCTAssertEqual(state.layout.maximumScrollOffset, 0)
        XCTAssertEqual(state.apply(index: 0, position: nil, count: 3, resets: true), .selection(0, animated: false))
        _ = state.press(at: CGPoint(x: 80, y: 20))
        let (pick, change) = state.release(at: CGPoint(x: 80, y: 300))
        XCTAssertEqual(pick, LoomSegmentsState.Pick(index: 1, changed: true))
        XCTAssertEqual(change, .selection(1, animated: true))
        XCTAssertEqual(state.selectedIndex, 0)
        _ = state.press(at: CGPoint(x: 20, y: 20))
        _ = state.drag(to: CGPoint(x: 24, y: 20))
        XCTAssertNil(state.release(at: CGPoint(x: 24, y: 20)).pick)
        XCTAssertEqual(state.apply(index: nil, position: nil, count: 3, resets: false), .layout(.immediate))
        XCTAssertNil(state.position)
    }

    func testCancelAndAccessibilityRequest() {
        var state = state()
        _ = state.apply(index: 1, position: nil, count: 3, resets: false)
        XCTAssertEqual(state.cancel(), .none)
        _ = state.press(at: CGPoint(x: 20, y: 20))
        XCTAssertEqual(state.cancel(), .selection(1, animated: true))
        state.request("x")
        XCTAssertTrue(state.isSelected(id: "x", index: 0))
        XCTAssertFalse(state.isSelected(id: "y", index: 1))
        _ = state.apply(index: 2, position: nil, count: 3, resets: false)
        XCTAssertTrue(state.isSelected(id: "y", index: 2))
        state.reset()
        XCTAssertNil(state.selectedIndex)
        XCTAssertEqual(state.layout.labelSizes.count, 3)
    }
}
